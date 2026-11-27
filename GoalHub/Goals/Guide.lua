local ADDON, ns = ...

-- Ziel "Anleitung" (0.12.0, nur langfristig): Schritt für Schritt zu einem Ziel aus der Zielbibliothek (Data/Library.lua).
-- param ist der Schlüssel des Eintrags; die Schritte kommen aus dem Katalog und werden aus dem gespeicherten Bestand geprüft:
--   level (Stufe), item (Besitz in Taschen, Bank, Post und angelegt), quest (erledigt), rep (Rufstufe), gold (Kontostand)
--   und manual (von Hand abgehakt: goal.ticks[Schrittschlüssel], siehe Goals.tickStep). Von Hand abhaken geht bei JEDEM Schritt.
-- Ein Schritt mit needs bleibt gesperrt (blocked = Text), bis die weitere Voraussetzung erfüllt ist. Gesperrte Schritte sind nie "dran".
-- Alle Daten sind Classic-Wissen und im Spiel nicht geprüft; das Ergebnis trägt deshalb den Hinweis "noch nicht geprüft".
-- Diese Art erscheint nicht als Kachel im Assistenten (Kategorie "library"): die Oberfläche legt sie über Library.add an.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local function equippedCount(rec, itemID)
  local count = 0
  for _, item in pairs(type(rec.equipped) == "table" and rec.equipped or {}) do
    if type(item) == "table" and item.id == itemID then
      count = count + 1
    end
  end
  return count
end

local function reputationOf(rec, factionID)
  for _, faction in ipairs(type(rec.reputations) == "table" and rec.reputations or {}) do
    if type(faction) == "table" and faction.factionID == factionID then
      return faction
    end
  end
  return nil
end

-- Ist diese Prüfung erfüllt? Fehlt ein Bestandsabschnitt (Taschen, Ruf ...), ist der Schritt offen, kein Fehler.
local function checkDone(check, rec, ticks, stepKey)
  local kind = check[1]
  if kind == "level" then
    return type(rec.level) == "number" and rec.level >= check[2]
  elseif kind == "item" then
    local have = Goals.countItem(rec, check[2]) + equippedCount(rec, check[2])
    return have >= (check[3] or 1)
  elseif kind == "quest" then
    return type(rec.questsDone) == "table" and rec.questsDone[check[2]] == true
  elseif kind == "rep" then
    local faction = reputationOf(rec, check[2])
    return faction ~= nil and type(faction.standing) == "number" and faction.standing >= check[3]
  elseif kind == "gold" then
    return type(rec.money) == "number" and rec.money >= check[2]
  elseif kind == "manual" then
    return ticks[stepKey] == true
  end
  return false
end

-- Name eines Gegenstands: aus dem Spiel gelesen (nie übersetzt), sonst der Name des Katalogs, sonst ein neutraler Ersatz.
-- Zweiter Wert: konnte das Spiel die Nummer nachschlagen?
local function itemName(step, itemID)
  local details = Compat.itemDetails(itemID)
  if details and details.name then
    return details.name, true
  end
  if step.name then
    return L[step.name], false
  end
  return string.format(L.itemN, tostring(itemID)), false
end

-- Name einer Fraktion: aus dem Bestand, sonst aus dem Katalog der Fraktionen
local function factionName(rec, factionID)
  local faction = reputationOf(rec, factionID)
  if faction and type(faction.name) == "string" and faction.name ~= "" then
    return faction.name
  end
  local entry = ns.Factions and ns.Factions.byId[factionID]
  if entry then
    return ns.Factions.name(entry)
  end
  return string.format(L.guideFactionN, tostring(factionID))
end

-- Der Text "Braucht noch ...", wenn die weitere Voraussetzung eines Schritts noch nicht erfüllt ist, sonst nil.
-- Voraussetzungen gibt es nur für Stufe, Ruf und Gegenstand.
local function blockedText(needs, rec, step)
  local kind = needs[1]
  if kind ~= "level" and kind ~= "rep" and kind ~= "item" then
    return nil
  end
  if checkDone(needs, rec, {}, "") then
    return nil
  end
  if kind == "level" then
    return string.format(L.guideNeedsLevel, needs[2])
  elseif kind == "rep" then
    return string.format(L.guideNeedsRep, Goals.standingName(needs[3]), factionName(rec, needs[2]))
  end
  return string.format(L.guideNeedsItem, (itemName(step, needs[2])))
end

-- Die Schritte einer Anleitung für einen Charakter. rec: sein Bestand (nil = leer), ticks: von Hand Abgehaktes (nil = nichts).
-- Liefert die Schritte (mit later bei ordered und blocked bei offener Voraussetzung), die Zahl der erledigten und die Zahl aller Schritte.
function Goals.guideSteps(entry, rec, ticks)
  rec = type(rec) == "table" and rec or {}
  ticks = type(ticks) == "table" and ticks or {}
  local steps, doneCount = {}, 0
  for _, def in ipairs(entry.steps or {}) do
    local check = def.check
    local kind = check[1]
    -- 0.12.0 (Fassung 2): jeder Schritt lässt sich von Hand abhaken (ticks), auch ein automatisch geprüfter: die Katalogdaten sind für
    -- Forever ungeprüft. Erledigt ist er, wenn die Prüfung erfüllt ist ODER ein Haken von Hand steht.
    local ticked = ticks[def.key] == true
    local autoDone = kind ~= "manual" and checkDone(check, rec, {}, def.key) or false
    local step = {
      key = def.key, kind = def.kind or "other", benefit = 40, estMinutes = def.estMinutes, hint = def.hint and L[def.hint] or nil,
      done = autoDone or ticked, ticked = ticked or nil, auto = (kind ~= "manual") or nil, autoDone = autoDone or nil,
      -- ohne "ordered" sind alle offenen Schritte gleich dran (die Oberfläche hebt alle einer Gruppe hervor)
      group = (not entry.ordered) and "guide" or nil,
    }
    if kind == "manual" then
      step.manual = true
      step.title = def.text and L[def.text] or ""
    elseif kind == "quest" then
      step.questID = check[2]
      step.title = string.format(L.guideStepQuest, def.text and L[def.text] or "")
    elseif def.text then
      step.title = L[def.text] -- ein Titel aus dem Katalog ersetzt den Standardtitel
    elseif kind == "level" then
      step.title = string.format(L.guideStepLevel, check[2])
    elseif kind == "rep" then
      step.title = string.format(L.guideStepRep, factionName(rec, check[2]), Goals.standingName(check[3]))
    elseif kind == "gold" then
      step.title = string.format(L.guideStepGold, ns.formatMoney(check[2]))
    end
    if kind == "item" then
      step.itemID = check[2] -- 0.15.0: für den Wowhead-Link am Schritt
      local name, known = itemName(def, check[2])
      local count = check[3] or 1
      if not def.text then
        step.title = (count > 1) and string.format(L.guideStepItemN, count, name) or string.format(L.guideStepItem, name)
      end
      if not known then
        step.detail = L.guideItemUnknown
      end
    end
    if step.title == nil then
      step.title = ""
    end
    if step.done then
      doneCount = doneCount + 1
    elseif def.needs then
      step.blocked = blockedText(def.needs, rec, def)
    end
    steps[#steps + 1] = step
  end
  -- ordered: nur der erste offene Schritt ist dran, die weiteren offenen stehen dahinter
  if entry.ordered then
    local first = false
    for _, step in ipairs(steps) do
      if not step.done then
        if first then
          step.later = true
        end
        first = true
      end
    end
  end
  return steps, doneCount, #steps
end

local function evaluate(goal, ctx)
  local Library = ns.Library
  local entry = Library and Library.byKey[goal.param]
  if not entry or not entry.steps then
    return { progress = 0, unavailable = "reasonGuideGone" }
  end
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local steps, doneCount, total = Goals.guideSteps(entry, rec, goal.ticks)
  return {
    title = Library.titleOf(entry), progress = total > 0 and clamp01(doneCount / total) or 0, done = total > 0 and doneCount == total,
    steps = steps, summary = string.format(L.guideSummary, doneCount, total), valueText = Goals.numberText(doneCount, total),
    current = doneCount, target = total, note = (not entry.verified) and "guideUnverified" or nil,
  }
end

-- Quest-Nummern aller Anleitungen, zu denen es Ziele gibt (der Bestand merkt für genau diese, ob sie erledigt sind)
local function wantedQuests()
  local out = {}
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "guide" then
      local entry = ns.Library and ns.Library.byKey[goal.param]
      for _, step in ipairs(entry and entry.steps or {}) do
        if step.check[1] == "quest" then
          out[#out + 1] = step.check[2]
        end
      end
    end
  end
  return out
end

-- Hakt einen Schritt eines Ziels "Anleitung" von Hand ab (value wahr) oder nimmt das Häkchen zurück (sonst).
-- Geht bei jedem Schritt der Anleitung (0.12.0, Fassung 2), nie im Kampf. Ein automatisch erfüllter Schritt bleibt erledigt, auch
-- wenn der Haken fehlt. Liefert true oder nil und einen Fehler-Schlüssel.
function Goals.tickStep(uid, stepKey, value)
  if ns.inCombat() then
    return nil, "goalErrCombat"
  end
  local goal = Goals.byUid(uid)
  if goal and goal.id == "social" then
    -- 0.17.0: ein soziales Ziel, das GoalHub hier nicht zählen kann, hat einen Schritt "social" zum Abhaken von Hand
    if stepKey ~= "social" then
      return nil, "goalErrKind"
    end
    if type(goal.ticks) ~= "table" then
      goal.ticks = {}
    end
    goal.ticks.social = value and true or nil
    goal.lastDone = nil
    Goals.invalidate()
    return true
  end
  if not goal or goal.id ~= "guide" then
    return nil, "goalErrKind"
  end
  local entry = ns.Library and ns.Library.byKey[goal.param]
  if not entry or not entry.steps then
    return nil, "reasonGuideGone"
  end
  local found = false
  for _, def in ipairs(entry.steps) do
    if def.key == stepKey then
      found = true
    end
  end
  if not found then
    return nil, "goalErrKind"
  end
  if type(goal.ticks) ~= "table" then
    goal.ticks = {}
  end
  goal.ticks[stepKey] = value and true or nil
  goal.lastDone = nil -- nach einer Änderung entscheidet der Tageswechsel nach dem Stand von jetzt (wie bei Goals.update)
  Goals.invalidate()
  return true
end

Goals.register({
  id = "guide",
  order = 130,
  titleKey = "goalGuideTitle",
  explainKey = "goalGuideExplain",
  scope = "char",
  category = "library", -- keine Kachel im Assistenten: Kacheln gibt es nur für die Kategorien der Liste dort
  spans = { long = true },
  icon = "Interface\\Icons\\INV_Misc_Book_09", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluate,
  noTarget = true,
  wantedQuests = wantedQuests,
  offer = function(ctx)
    if not ctx.me and next(ctx.chars) == nil then
      return false, "reasonGoalNoData"
    end
    return true
  end,
  validate = function(draft, ctx)
    local Library = ns.Library
    local entry = Library and type(draft.param) == "string" and Library.byKey[draft.param] or nil
    if not entry or not entry.steps or not Library.fits(entry, ctx.chars[draft.char]) then
      return "goalErrParam"
    end
  end,
  init = function(goal)
    goal.ticks = {} -- von Hand abgehakte Schritte: { [Schrittschlüssel] = true }
  end,
  fields = function()
    return {}
  end,
})
