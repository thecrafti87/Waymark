local ADDON, ns = ...

-- Ziel "Quest" (0.6.0): eine einzelne Quest aus dem Quest-Log. Erledigt, wenn der Bestand sie als erledigt kennt
-- (die Quest-Nummer meldet sich über wantedQuests). "Heute" heißt: erledigt, nachdem das Ziel angelegt wurde.
-- Grenze: Der Bestand merkt nur "einmal erledigt, immer erledigt"; tägliche Quests lassen sich so nicht jeden Tag neu zählen.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local function questName(goal)
  return Compat.questTitle(goal.param) or goal.text or string.format(L.questN, tostring(goal.param))
end

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local done = type(rec.questsDone) == "table" and rec.questsDone[goal.param] == true
  if goal.span == "today" and goal.base == 1 then
    done = false -- war schon vor dem Anlegen erledigt: zählt für heute nicht
  end
  local name = questName(goal)
  local result = {
    title = string.format(goal.span == "today" and L.goalQuestToday or L.goalQuestCard, name),
    progress = done and 1 or 0, done = done, steps = {},
    summary = done and L.questDoneSummary or L.questOpenSummary,
  }
  if not done then
    result.steps[1] = {
      key = "quest" .. tostring(goal.param), kind = "quest", done = false, benefit = 50, questID = goal.param,
      title = name, hint = L.stepQuestSingleHint,
    }
  end
  return result
end

-- Alle Quest-Nummern, nach denen ein Ziel dieser Art fragt
local function wantedQuests()
  local out = {}
  for _, goal in ipairs(type(ns.db) == "table" and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "quest" and type(goal.param) == "number" then
      out[#out + 1] = goal.param
    end
  end
  return out
end

Goals.register({
  id = "quest",
  order = 65,
  titleKey = "goalQuestTitle",
  explainKey = "goalQuestExplain",
  scope = "char",
  category = "quests",
  spans = { long = true, today = true },
  icon = "Interface\\Icons\\INV_Misc_Note_02", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluate,
  onlyCurrent = true,
  noTarget = true,
  wantedQuests = wantedQuests,
  offer = function(ctx)
    if not ctx.me then
      return false, "reasonGoalNoData"
    end
    return true
  end,
  validate = function(draft)
    if type(draft.param) ~= "number" or draft.param ~= math.floor(draft.param) or draft.param <= 0 then
      return "goalErrParam"
    end
  end,
  -- Startwert: war die Quest schon erledigt (1) oder nicht (0). Hier wird live gelesen; Goals.create legt nie im Kampf an.
  capture = function(draft, ctx)
    local rec = ctx.chars[draft.char]
    if type(rec) == "table" and type(rec.questsDone) == "table" and rec.questsDone[draft.param] == true then
      return 1
    end
    local done = Compat.questDone(draft.param)
    if done == nil then
      return nil
    end
    return done and 1 or 0
  end,
  init = function(goal)
    if goal.span == "today" and goal.base == 1 then
      return "goalErrAlreadyDone"
    end
  end,
  -- Die Auswahl kommt aus dem Quest-Log (nicht im Kampf)
  fields = function()
    return { { key = "param", kind = "quest", values = Compat.questLog() or {} } }
  end,
  current = function(goal, ctx)
    local rec = ctx.chars[goal.char or ctx.myKey]
    return (type(rec) == "table" and type(rec.questsDone) == "table" and rec.questsDone[goal.param] == true) and 1 or 0
  end,
})
