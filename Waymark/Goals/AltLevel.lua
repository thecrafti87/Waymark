local ADDON, ns = ...

-- Ziel "Twink nachziehen": ein anderer gemerkter Charakter unter Stufe 60 auf Stufe 20, 40 oder 60.

local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local TARGETS = { 20, 40, 60 }
local MAX_LEVEL = 60
-- Annahme, im Spiel prüfen: grobe Faustregel für den Zeitbedarf je Stufe
local MINUTES_PER_LEVEL = 45

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" or type(rec.level) ~= "number" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local target = goal.target or MAX_LEVEL
  local level = rec.level
  local result = {
    title = string.format(L.goalAltCard, target), progress = clamp01(level / target), done = level >= target,
    steps = {}, summary = string.format(L.altSummary, level, target),
  }
  if level < target then
    result.steps[1] = {
      key = "level", kind = "level", done = false, benefit = 40, estMinutes = (target - level) * MINUTES_PER_LEVEL,
      title = string.format(L.stepAlt, target, level), hint = L.stepAltHint,
    }
  end
  return result
end

local function options(ctx)
  local list = {}
  for _, other in ipairs(ctx.others) do
    local level = other.rec.level
    if type(level) == "number" and level < MAX_LEVEL then
      for _, target in ipairs(TARGETS) do
        if target > level then
          list[#list + 1] = {
            label = string.format(L.optAlt, other.rec.name or other.key, target),
            goal = { id = "altlevel", char = other.key, target = target },
          }
        end
      end
    end
  end
  return list
end

Goals.register({
  id = "altlevel",
  order = 50,
  titleKey = "goalAltTitle",
  explainKey = "goalAltExplain",
  scope = "char",
  options = options,
  evaluate = evaluate,
})
