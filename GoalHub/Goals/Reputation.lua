local ADDON, ns = ...

-- Ziel "Ruf verbessern". Zwei Zeiträume:
--   langfristig: bei einer gemerkten Fraktion eine Ziel-Stufe (Freundlich bis Ehrfürchtig, wie bisher) oder ein Gesamtwert in Punkten
--   heute: der Zuwachs an Rufpunkten seit dem Anlegen (Gesamtwert jetzt minus Gesamtwert beim Anlegen)
-- Gemessen wird der Gesamtwert (value aus dem Bestand: bei beiden Schnittstellen absolut über alle Stufen).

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

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local faction = findFaction(rec, goal)
  if not faction or type(faction.standing) ~= "number" then
    return { progress = 0, unavailable = "reasonGoalNoRep" }
  end
  local target = goal.target or MAX_STANDING
  local standing = faction.standing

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
      result.steps[1] = {
        key = "rep", kind = "other", done = false, benefit = 30,
        title = string.format(L.stepRepToday, ns.formatNumber(target - gained), faction.name), hint = L.stepRepHint,
      }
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
      result.steps[1] = {
        key = "rep", kind = "other", done = false, benefit = 30,
        title = string.format(L.stepRepToday, ns.formatNumber(target - have), faction.name), hint = L.stepRepHint,
      }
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
    -- Wie man den Ruf bekommt, weiß GoalHub nicht: ein ehrlicher Schritt ohne Zeitangabe
    result.steps[1] = {
      key = "rep", kind = "other", done = false, benefit = 30,
      title = string.format(L.stepRep, faction.name, standingName(target)), hint = L.stepRepHint,
    }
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
    for _, faction in ipairs(rec.reputations or {}) do
      -- Nur die nächsthöhere Stufe, nie über "Ehrfürchtig" hinaus
      if type(faction.standing) == "number" and faction.factionID and faction.standing < MAX_STANDING then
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
  for _, faction in ipairs(ctx.me and ctx.me.reputations or {}) do
    if faction.factionID and type(faction.standing) == "number" and (span ~= "today" or type(faction.value) == "number") then
      out[#out + 1] = faction
    end
  end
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
    if #factionsOf(ctx, span) == 0 then
      return false, (span == "today") and "reasonOfferNoRepValue" or "reasonGoalNoRep"
    end
    return true
  end,
  validate = function(draft, ctx, span)
    if not findFaction(ctx.me or {}, draft) then
      return "goalErrParam"
    end
    if draft.mode ~= nil and draft.mode ~= "points" and draft.mode ~= "standing" then
      return "goalErrParam"
    end
    local faction = findFaction(ctx.me, draft)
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
