local ADDON, ns = ...

-- Ziel "Ruf verbessern". Zwei Zeiträume:
--   langfristig: bei einer gemerkten Fraktion eine Ziel-Stufe (Freundlich bis Ehrfürchtig, wie bisher) oder ein Gesamtwert in Punkten
--   heute: der Zuwachs an Rufpunkten seit dem Anlegen (Gesamtwert jetzt minus Gesamtwert beim Anlegen)
-- Gemessen wird der Gesamtwert (value aus dem Bestand: bei beiden Schnittstellen absolut über alle Stufen).
-- 0.11.3: Wählbar sind auch Fraktionen, die das Ruffenster nicht listet (Katalog in Data/Factions.lua, "noch nicht getroffen").
-- Dazu zeigt jeder offene Schritt, wie man den Ruf bekommt (die Wege des Katalogs, eigene Daten, im Spiel ungeprüft).

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local MAX_STANDING = 8 -- Annahme, im Spiel prüfen: die Stufen sind 1 (Hasserfüllt) bis 8 (Ehrfürchtig)
local MIN_NEW_STANDING = 5 -- neue Ziele: ab "Freundlich"
local MAX_POINTS = 100000

-- Größe der Stufen in Punkten, Classic-Wissen, Annahme für Forever (im Spiel prüfen):
-- Hasserfüllt bis Neutral je 3000, Freundlich 6000, Wohlwollend 12000, Respektvoll 21000, Ehrfürchtig 999.
-- Dient als Ersatz, wenn das Spiel Anfang und Ende der Stufe nicht liefert.
local STAGE_SIZE = { 3000, 3000, 3000, 3000, 6000, 12000, 21000, 999 }

-- Name einer Stufe, wie das Spiel ihn kennt (Globale FACTION_STANDING_LABELn), sonst "Stufe n"
local function standingName(number)
  local label = Compat.resolve("FACTION_STANDING_LABEL" .. number)
  if type(label) == "string" and label ~= "" then
    return label
  end
  return string.format(L.repStandingN, number)
end
Goals.standingName = standingName

local function findFaction(rec, goal)
  for _, faction in ipairs(rec.reputations or {}) do
    if faction.factionID == goal.param then
      return faction
    end
  end
  return nil
end

-- Katalogeintrag (Data/Factions.lua) zu einer Fraktionsnummer; nil ohne Katalog oder wenn die Nummer fehlt
local function catalogEntry(id)
  local catalog = ns.Factions
  return catalog and type(id) == "number" and catalog.byId[id] or nil
end

-- Seite des Charakters ("Alliance" oder "Horde"), sonst nil (unbekannt: dann wird nichts nach Seite gefiltert)
local function sideOf(rec)
  local side = type(rec) == "table" and rec.faction or nil
  if side == "Alliance" or side == "Horde" then
    return side
  end
  return nil
end

-- Eine Katalog-Fraktion der Gegenseite (Seite gesetzt und anders als die des Charakters)? Ohne Katalogeintrag oder Seite: nein.
local function wrongSide(id, side)
  local entry = catalogEntry(id)
  return entry ~= nil and entry.side ~= nil and side ~= nil and entry.side ~= side
end

-- Hat das Lesen des Rufs für diesen Charakter wirklich geklappt (gelesen und mindestens eine Fraktion)? Nur dann heißt "fehlt im Bestand"
-- auch "noch nicht getroffen". Sonst ist unbekannt, ob die Fraktion fehlt, und es gilt der Hinweis "Ruf nicht lesbar".
local function repWasRead(rec)
  return type(rec) == "table" and type(rec.seen) == "table" and rec.seen.reputations ~= nil
    and type(rec.reputations) == "table" and #rec.reputations > 0
end

-- Der Schritt zum Ruf, dazu die Wege des Katalogs (0.11.3). Der erste Schritt behält seinen Titel; sein Hinweis nennt, dass darunter die
-- Wege stehen. Jeder Weg ist ein eigener reiner Hinweisschritt (info = true): er zählt nicht als offener Schritt der Leiste und des Plans.
-- Ohne Wege im Katalog bleibt der alte Hinweis.
local function withWays(first, factionID)
  local entry = catalogEntry(factionID)
  local steps = { first }
  if not entry or #entry.ways == 0 then
    first.hint = L.stepRepHint
    return steps
  end
  first.hint = L.stepRepWaysHint
  for index, text in ipairs(ns.Factions.wayTexts(entry)) do
    steps[#steps + 1] = { key = "repway" .. index, kind = "other", done = false, info = true, benefit = 10, title = text }
  end
  return steps
end

-- Stufengröße: aus Anfang und Ende der Stufe, wenn lesbar, sonst aus der Tabelle
local function stageSize(faction)
  if type(faction.min) == "number" and type(faction.max) == "number" and faction.max > faction.min then
    return faction.max - faction.min
  end
  return STAGE_SIZE[faction.standing]
end

-- "Wohlwollend 3.400 / 12.000" (Punkte in der Stufe), oder nur der Stufenname, wenn die Punkte nicht lesbar sind
local function standingText(faction)
  if type(faction.value) == "number" and type(faction.min) == "number" and type(faction.max) == "number" and faction.max > faction.min then
    return standingName(faction.standing) .. " " .. Goals.numberText(faction.value - faction.min, faction.max - faction.min)
  end
  return standingName(faction.standing)
end

Goals.repStandingText = standingText

-- Punkte bis zum Beginn der Ziel-Stufe (0.27.0): der Rest der aktuellen Stufe plus die ganzen Stufen dazwischen.
-- value, max und standing sind im Spiel absolut über alle Stufen. 0, wenn die Stufe schon erreicht ist; nil, wenn etwas nicht lesbar ist.
function Goals.repMissing(faction, target)
  if type(faction) ~= "table" or type(target) ~= "number" or type(faction.standing) ~= "number" then
    return nil
  end
  if faction.standing >= target then
    return 0
  end
  if type(faction.value) ~= "number" or type(faction.max) ~= "number" then
    return nil
  end
  local missing = math.max(0, faction.max - faction.value)
  for stage = faction.standing + 1, target - 1 do
    missing = missing + (STAGE_SIZE[stage] or 0)
  end
  return missing
end

-- Für die Rechnung "wie viel Ruf fehlt noch" (0.27.0 Schlachtfelder, 0.28.0 Gegner und Abgaben): der Datensatz des Charakters, die Fraktion
-- aus dem Bestand, die fehlenden Rufpunkte und die Ziel-Stufe (nil bei den Zielen "heute" und in Punkten). Liest nichts live: alles kommt aus dem
-- Bestand und aus dem Ergebnis des Ziels. nil, wenn das Ziel nicht passt oder der Ruf nicht lesbar ist.
-- Bei "heute" und in Punkten ist es Ziel minus Stand aus dem Ergebnis, sonst der Rest bis zum Beginn der Ziel-Stufe (Goals.repMissing).
function Goals.repGoalState(goal, result)
  if type(goal) ~= "table" or goal.id ~= "reputation" or type(result) ~= "table" then
    return nil
  end
  local rec = ns.db and type(ns.db.chars) == "table" and ns.db.chars[goal.char] or nil
  if type(rec) ~= "table" or type(rec.reputations) ~= "table" then
    return nil
  end
  local faction
  for _, entry in ipairs(rec.reputations) do
    if type(entry) == "table" and entry.factionID == goal.param then
      faction = entry
      break
    end
  end
  if not faction then
    return nil
  end
  local isNumber = function(value)
    return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
  end
  local missing, target
  if goal.span == "today" or goal.mode == "points" then
    if isNumber(result.current) and isNumber(result.target) then
      missing = result.target - result.current
    end
  else
    target = isNumber(result.target) and result.target or nil
    missing = Goals.repMissing(faction, target)
  end
  return rec, faction, missing, target
end

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local faction = findFaction(rec, goal)
  if not faction or type(faction.standing) ~= "number" then
    -- Noch nicht getroffen: nur wenn der Ruf gelesen wurde und die Fraktion im Bestand ganz fehlt (steht sie dort ohne lesbare
    -- Stufe, ist es "Ruf nicht lesbar"). Bei einem Ziel nach Stufe zählt der Balken erst, wenn die Fraktion im Ruffenster steht.
    local entry = catalogEntry(goal.param)
    if not faction and entry and repWasRead(rec) and goal.span ~= "today" and goal.mode ~= "points" then
      local want = goal.target or MAX_STANDING
      local name = ns.Factions.name(entry)
      return {
        title = string.format(L.goalRepCard, name, standingName(want)),
        progress = 0, done = false, summary = L.repUnmetSummary, target = want,
        steps = withWays({ key = "rep", kind = "other", done = false, benefit = 30, title = string.format(L.stepRep, name, standingName(want)) }, goal.param),
      }
    end
    return { progress = 0, unavailable = "reasonGoalNoRep" }
  end
  local target = goal.target or MAX_STANDING
  local standing = faction.standing

  -- Ein Ziel nach Stufe, das auf "noch nicht getroffen" angelegt wurde, hat keinen Start. Beim ersten Treffen wird er einmal
  -- nachgetragen (die Stufe jetzt, höchstens eine unter dem Ziel), damit der Balken von dort läuft und nicht bei 0 hängt.
  -- Das Ziel ist der gespeicherte Eintrag; wie bei den anderen Zielen schreibt die Auswertung hier ein Merkfeld hinein.
  if goal.span ~= "today" and goal.mode ~= "points" and goal.from == nil then
    goal.from = math.min(standing, target - 1)
  end

  if goal.span == "today" then
    -- Zuwachs seit dem Anlegen; ohne lesbaren Gesamtwert lässt sich nichts messen
    if type(faction.value) ~= "number" or type(goal.base) ~= "number" then
      return { progress = 0, unavailable = "reasonGoalNoRep" }
    end
    local gained = Goals.gain(goal, faction.value)
    local result = {
      title = string.format(L.goalRepToday, ns.formatNumber(target), faction.name),
      progress = clamp01(gained / target), done = gained >= target, steps = {},
      summary = string.format(L.repTodaySummary, ns.formatNumber(gained), ns.formatNumber(target), standingName(standing)),
      valueText = Goals.numberText(gained, target), current = gained, target = target,
    }
    if not result.done then
      result.steps = withWays({
        key = "rep", kind = "other", done = false, benefit = 30,
        title = string.format(L.stepRepToday, ns.formatNumber(target - gained), faction.name),
      }, faction.factionID)
    end
    return result
  end

  if goal.mode == "points" then
    -- Gesamtwert in Punkten als Ziel; der Balken läuft vom Wert beim Anlegen bis zum Ziel
    if type(faction.value) ~= "number" then
      return { progress = 0, unavailable = "reasonGoalNoRep" }
    end
    local have = faction.value
    local base = type(goal.base) == "number" and goal.base or have
    local progress
    if have >= target then
      progress = 1
    elseif target > base then
      progress = clamp01((have - base) / (target - base))
    else
      progress = 0
    end
    local result = {
      title = string.format(L.goalRepPoints, faction.name, ns.formatNumber(target)),
      progress = progress, done = have >= target, steps = {},
      summary = string.format(L.repPointsSummary, standingName(standing), ns.formatNumber(have), ns.formatNumber(target)),
      valueText = standingText(faction), current = have, target = target,
    }
    if not result.done then
      result.steps = withWays({
        key = "rep", kind = "other", done = false, benefit = 30,
        title = string.format(L.stepRepToday, ns.formatNumber(target - have), faction.name),
      }, faction.factionID)
    end
    return result
  end

  local from = goal.from or (target - 1)
  local fraction = 0
  -- Fortschritt innerhalb der Stufe, wenn lesbar
  if type(faction.value) == "number" and type(faction.min) == "number" and type(faction.max) == "number" and faction.max > faction.min then
    fraction = clamp01((faction.value - faction.min) / (faction.max - faction.min))
  end
  local progress
  if standing >= target then
    progress = 1
  else
    progress = clamp01(((standing - from) + fraction) / math.max(target - from, 1))
  end
  local result = {
    title = string.format(L.goalRepCard, faction.name, standingName(target)),
    progress = progress, done = standing >= target, steps = {},
    summary = string.format(L.repSummary, standingName(standing), standingName(target)),
    valueText = standingText(faction), target = target,
  }
  if standing < target then
    -- Ein Schritt ohne Zeitangabe; die Wege dahinter stammen aus dem Katalog, ohne Eintrag gibt es den ehrlichen Hinweis
    result.steps = withWays({
      key = "rep", kind = "other", done = false, benefit = 30,
      title = string.format(L.stepRep, faction.name, standingName(target)),
    }, faction.factionID)
  end
  return result
end

local function options(ctx)
  local list = {}
  local keys = {}
  for key in pairs(ctx.chars) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    if (a == ctx.myKey) ~= (b == ctx.myKey) then
      return a == ctx.myKey
    end
    return a < b
  end)
  for _, key in ipairs(keys) do
    local rec = ctx.chars[key]
    local side = sideOf(rec)
    for _, faction in ipairs(rec.reputations or {}) do
      -- Nur die nächsthöhere Stufe, nie über "Ehrfürchtig" hinaus; Fraktionen der Gegenseite nie
      if type(faction.standing) == "number" and faction.factionID and faction.standing < MAX_STANDING
        and not wrongSide(faction.factionID, side) then
        local target = faction.standing + 1
        local label = string.format(L.optRep, faction.name, standingName(target))
        if key ~= ctx.myKey then
          label = label .. " " .. string.format(L.optForChar, rec.name or key)
        end
        list[#list + 1] = { label = label, goal = { id = "reputation", char = key, param = faction.factionID, target = target, from = faction.standing } }
      end
    end
  end
  return list
end

-- Fraktionen des aktuellen Charakters; für "heute" nur die mit lesbarem Gesamtwert
local function factionsOf(ctx, span)
  local out = {}
  local side = sideOf(ctx.me)
  for _, faction in ipairs(ctx.me and ctx.me.reputations or {}) do
    if faction.factionID and type(faction.standing) == "number" and (span ~= "today" or type(faction.value) == "number")
      and not wrongSide(faction.factionID, side) then
      out[#out + 1] = faction
    end
  end
  return out
end

-- Fraktionen des Katalogs für die Seite des Charakters, die in seinem Bestand fehlen (0.11.3). Nur wenn der Ruf gelesen wurde;
-- sonst weiß GoalHub nicht, ob sie fehlen. Ist die Seite unbekannt, kommen alle. Alphabetisch nach Name.
local function unmetFactions(ctx)
  local catalog = ns.Factions
  if not catalog or not repWasRead(ctx.me) then
    return {}
  end
  local have = {}
  for _, faction in ipairs(ctx.me.reputations) do
    if faction.factionID then
      have[faction.factionID] = true -- auch eine Fraktion im Bestand ohne lesbare Stufe ist nicht "noch nicht getroffen"
    end
  end
  local side = sideOf(ctx.me)
  local out = {}
  for _, entry in ipairs(catalog.list) do
    if not have[entry.id] and (entry.side == nil or side == nil or entry.side == side) then
      out[#out + 1] = { entry = entry, name = catalog.name(entry) }
    end
  end
  table.sort(out, function(a, b)
    local x, y = string.lower(a.name), string.lower(b.name)
    if x ~= y then
      return x < y
    end
    return a.entry.id < b.entry.id
  end)
  return out
end

Goals.register({
  id = "reputation",
  order = 40,
  titleKey = "goalRepTitle",
  explainKey = "goalRepExplain",
  scope = "char",
  category = "reputation",
  spans = { long = true, today = true },
  icon = "Interface\\Icons\\INV_Misc_Note_01", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = options,
  evaluate = evaluate,
  onlyCurrent = true,
  range = function(fields, span)
    if span == "today" then
      return 1, MAX_POINTS
    end
    if fields.mode == "points" then
      return 1, 43000 -- Annahme, im Spiel prüfen: Gesamtwert bis "Ehrfürchtig" liegt unter 43.000 Punkten
    end
    return MIN_NEW_STANDING, MAX_STANDING
  end,
  offer = function(ctx, span)
    if #factionsOf(ctx, span) == 0 and (span == "today" or #unmetFactions(ctx) == 0) then
      return false, (span == "today") and "reasonOfferNoRepValue" or "reasonGoalNoRep"
    end
    return true
  end,
  validate = function(draft, ctx, span)
    local me = ctx.me or {}
    local faction = findFaction(me, draft)
    -- Eine Fraktion der Gegenseite wird nie angelegt, auch wenn sie im Bestand steht
    if wrongSide(draft.param, sideOf(me)) then
      return "goalErrParam"
    end
    if not faction and not (catalogEntry(draft.param) and repWasRead(me)) then
      return "goalErrParam"
    end
    if draft.mode ~= nil and draft.mode ~= "points" and draft.mode ~= "standing" then
      return "goalErrParam"
    end
    if not faction then
      -- Noch nicht getroffen (nur im Katalog): ohne lesbaren Wert geht nur ein langfristiges Ziel nach Stufe
      if span == "today" or draft.mode == "points" then
        return "goalErrRepUnmet"
      end
      return nil
    end
    if (span == "today" or draft.mode == "points") and type(faction.value) ~= "number" then
      return "goalErrNoValue"
    end
    -- Eine Ziel-Stufe, die schon erreicht ist (oder darunter liegt), ist kein Ziel
    if span == "long" and draft.mode ~= "points" and type(draft.target) == "number" and type(faction.standing) == "number"
      and draft.target <= faction.standing then
      return "goalErrRepStage"
    end
  end,
  -- Startwert: der Gesamtwert (bei "heute" und bei Zielen in Punkten)
  capture = function(draft, ctx)
    local faction = findFaction(ctx.chars[draft.char] or {}, draft)
    return faction and type(faction.value) == "number" and faction.value or nil
  end,
  init = function(goal, fields, ctx)
    local faction = findFaction(ctx.chars[goal.char] or {}, goal)
    if goal.span == "long" and goal.mode ~= "points" and faction then
      goal.from = faction.standing -- die Stufe beim Anlegen: der Balken läuft von dort bis zur Ziel-Stufe
    end
  end,
  fields = function(ctx, span)
    local list = factionsOf(ctx, span)
    local values = {}
    for _, faction in ipairs(list) do
      values[#values + 1] = { key = faction.factionID, name = faction.name, standing = faction.standing }
    end
    if span ~= "today" then
      -- Danach die Fraktionen, die der Charakter noch nicht getroffen hat (ohne lesbaren Wert gibt es für "heute" nichts zu messen)
      for _, unmet in ipairs(unmetFactions(ctx)) do
        values[#values + 1] = { key = unmet.entry.id, name = unmet.name, unmet = true }
      end
    end
    if span == "today" then
      return {
        { key = "param", kind = "faction", values = values, default = values[1] and values[1].key },
        { key = "target", kind = "number", default = 1000, min = 1, max = MAX_POINTS, suggestions = { 1000, 3000 } },
      }
    end
    -- Vorbelegung: die Stufe über der aktuellen der ersten Fraktion (eine schon erreichte Stufe wird nicht angenommen)
    local first = values[1] and values[1].standing
    local default = (type(first) == "number") and math.max(MIN_NEW_STANDING, math.min(MAX_STANDING, first + 1)) or MIN_NEW_STANDING
    return {
      { key = "param", kind = "faction", values = values, default = values[1] and values[1].key },
      { key = "target", kind = "standing", default = default, min = MIN_NEW_STANDING, max = MAX_STANDING },
    }
  end,
  -- Live-Stand: Gesamtwert und Info (Stufe, Punkte in der Stufe, Stufengröße, Ende der Stufe als Gesamtwert)
  current = function(goal, ctx)
    local rec = ctx.chars[goal.char or ctx.myKey]
    local faction = rec and findFaction(rec, goal)
    if not faction then
      return nil
    end
    local size = stageSize(faction)
    local info = { standing = faction.standing, name = faction.name, stageSize = size, text = standingText(faction) }
    if type(faction.value) == "number" and type(faction.min) == "number" then
      info.inStage = faction.value - faction.min
      info.stageEnd = faction.max
    end
    return (type(faction.value) == "number") and faction.value or nil, info
  end,
})
