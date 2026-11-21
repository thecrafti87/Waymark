local ADDON, ns = ...

-- Ziel "Gegenstände" (0.6.0) für den aktuellen Charakter: einen Gegenstand besitzen (langfristig) oder ein Stück mehr
-- davon bekommen als beim Anlegen (heute). Gezählt wird aus dem Bestand: Taschen, Bank und Post (nur das, was GoalHub
-- zuletzt gelesen hat). Die Bank kennt GoalHub erst, wenn sie einmal offen war.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local MAX_COUNT = 10000

-- Anzeigename: aus dem Spiel gelesen (nie übersetzt), sonst ein neutraler Ersatz
local function itemName(goal)
  local details = Compat.itemDetails(goal.param)
  if details and details.name then
    return details.name
  end
  return goal.text or string.format(L.itemN, tostring(goal.param))
end

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local have, info = Goals.countItem(rec, goal.param)
  if not info.bagsKnown then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local target = goal.target or 1
  local name = itemName(goal)
  local shown, result = have, nil
  if goal.span == "today" then
    if type(goal.base) ~= "number" then
      return { progress = 0, unavailable = "reasonGoalNoData" }
    end
    -- Post, die beim Anlegen noch nie gelesen war: Beim ersten Lesen des Briefkastens gehört sie zum Startwert (kein "heute gesammelt")
    if goal.mailKnown == false and type(rec.mail) == "table" then
      goal.base = goal.base + info.mail
      goal.mailKnown = true
    end
    shown = Goals.gain(goal, have)
    result = { title = string.format(L.goalItemsToday, target, name) }
  else
    result = { title = string.format(L.goalItemsLong, target, name) }
  end
  result.progress = clamp01(shown / target)
  result.done = shown >= target
  result.steps = {}
  result.summary = string.format(L.itemsSummary, shown, target, info.bags, info.bank, info.mail)
  result.valueText = Goals.numberText(shown, target)
  result.current, result.target = shown, target
  if not info.bankKnown then
    result.detail = L.itemsBankUnknown
  end
  if not result.done then
    result.steps[1] = {
      key = "items", kind = "gather", done = false, benefit = 30,
      title = string.format(L.stepItems, target - shown, name), hint = L.stepItemsHint,
    }
  end
  return result
end

Goals.register({
  id = "items",
  order = 70,
  titleKey = "goalItemsTitle",
  explainKey = "goalItemsExplain",
  scope = "char",
  category = "items",
  spans = { long = true, today = true },
  icon = "Interface\\Icons\\INV_Misc_Bag_07", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluate,
  onlyCurrent = true,
  range = function()
    return 1, MAX_COUNT
  end,
  offer = function(ctx)
    if not ctx.me or type(ctx.me.bags) ~= "table" then
      return false, "reasonGoalNoData"
    end
    return true
  end,
  validate = function(draft)
    if type(draft.param) ~= "number" or draft.param ~= math.floor(draft.param) or draft.param <= 0 then
      return "goalErrParam"
    end
  end,
  capture = function(draft, ctx)
    local rec = ctx.chars[draft.char]
    if type(rec) ~= "table" or type(rec.bags) ~= "table" then
      return nil
    end
    return (Goals.countItem(rec, draft.param))
  end,
  -- Merkt, ob der Briefkasten beim Anlegen schon gelesen war (nur Heute-Ziele; siehe evaluate)
  init = function(goal, _, ctx)
    if goal.span == "today" then
      local rec = ctx.chars[goal.char]
      goal.mailKnown = type(rec) == "table" and type(rec.mail) == "table"
    end
  end,
  fields = function()
    return {
      { key = "param", kind = "item" },
      { key = "target", kind = "number", default = 1, min = 1, max = MAX_COUNT },
    }
  end,
  -- Live-Stand: Anzahl insgesamt und { bags, bank, mail, bankKnown }
  current = function(goal, ctx)
    local rec = ctx.chars[goal.char or ctx.myKey]
    if type(rec) ~= "table" then
      return nil
    end
    return Goals.countItem(rec, goal.param)
  end,
})
