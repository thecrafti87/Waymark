local ADDON, ns = ...

-- Ziel "Stufe" (0.6.0) für den aktuellen Charakter.
--   langfristig: eine Stufe erreichen (2 bis 60)
--   heute: Stufen aufsteigen (1 bis 59) oder Prozent Erfahrung sammeln (1 bis 1000, 100 Prozent sind eine Stufe)
-- Gemessen wird Gesamt = Stufe x 100 + Prozent der aktuellen Stufe (aus UnitLevel, UnitXP und UnitXPMax im Bestand).

local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

-- Annahme, im Spiel prüfen: die Höchststufe in Forever ist 60
local MAX_LEVEL = 60
-- Annahme, im Spiel prüfen: grobe Faustregel für den Zeitbedarf je Stufe
local MINUTES_PER_LEVEL = 45

-- Stufe x 100 + Prozent der Stufe (0 bis 99,99); ohne lesbare Erfahrung zählt nur die Stufe
local function totalOf(rec)
  if type(rec) ~= "table" or type(rec.level) ~= "number" then
    return nil
  end
  local percent = 0
  if type(rec.xp) == "number" and type(rec.xpMax) == "number" and rec.xpMax > 0 then
    percent = math.max(0, math.min(99.99, rec.xp / rec.xpMax * 100))
  end
  return rec.level * 100 + percent
end

-- Wie viel "Gesamt" für das Heute-Ziel nötig ist: Stufen mal 100 oder Prozent
local function needOf(goal)
  return (goal.param == "percent") and goal.target or goal.target * 100
end

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  local total = totalOf(rec)
  if not total then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local target = goal.target or MAX_LEVEL
  if goal.span == "today" then
    if type(goal.base) ~= "number" then
      return { progress = 0, unavailable = "reasonGoalNoData" }
    end
    local need = needOf(goal)
    local gained = Goals.gain(goal, total)
    local percentMode = goal.param == "percent"
    local shown = math.floor(percentMode and gained or gained / 100)
    local result = {
      title = string.format(percentMode and L.goalLevelPercent or L.goalLevelLevels, target),
      progress = clamp01(gained / need), done = gained >= need, steps = {},
      summary = string.format(percentMode and L.levelPercentSummary or L.levelLevelsSummary, shown, target),
      valueText = Goals.numberText(shown, target), current = shown, target = target,
    }
    if not result.done then
      local remaining = math.ceil(need - gained)
      result.steps[1] = {
        key = "level", kind = "level", done = false, benefit = 40, estMinutes = math.ceil(remaining / 100 * MINUTES_PER_LEVEL),
        title = string.format(L.stepLevelRemaining, remaining), hint = L.stepLevelGoalHint,
      }
    end
    return result
  end
  local level = rec.level
  local result = {
    title = string.format(L.goalLevelCard, target), progress = clamp01(level / target), done = level >= target, steps = {},
    summary = string.format(L.levelSummary, level, target), valueText = Goals.numberText(level, target),
    current = level, target = target,
  }
  if level < target then
    result.steps[1] = {
      key = "level", kind = "level", done = false, benefit = 40, estMinutes = (target - level) * MINUTES_PER_LEVEL,
      title = string.format(L.stepAlt, target, level), hint = L.stepLevelGoalHint,
    }
  end
  return result
end

Goals.register({
  id = "level",
  order = 25,
  titleKey = "goalLevelTitle",
  explainKey = "goalLevelExplain",
  scope = "char",
  category = "level",
  spans = { long = true, today = true },
  icon = "Interface\\Icons\\INV_Misc_Book_11", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluate,
  onlyCurrent = true,
  range = function(fields, span)
    if span == "today" then
      if fields.param == "percent" then
        return 1, 1000
      end
      return 1, MAX_LEVEL - 1
    end
    return 2, MAX_LEVEL
  end,
  offer = function(ctx)
    if not ctx.me or type(ctx.me.level) ~= "number" then
      return false, "reasonGoalNoData"
    end
    if ctx.me.level >= MAX_LEVEL then
      return false, "reasonOfferMaxLevel" -- auf der Höchststufe gibt es nichts mehr zu erreichen
    end
    return true
  end,
  validate = function(draft, ctx, span)
    if span == "today" and draft.param ~= "levels" and draft.param ~= "percent" then
      return "goalErrParam"
    end
    -- Prozent Erfahrung lassen sich nur messen, wenn das Spiel die Erfahrung liefert
    if span == "today" and draft.param == "percent" and not (type(ctx.me.xp) == "number" and type(ctx.me.xpMax) == "number") then
      return "goalErrNoValue"
    end
  end,
  capture = function(draft, ctx)
    return totalOf(ctx.chars[draft.char])
  end,
  fields = function(ctx, span)
    local level = ctx.me and ctx.me.level or 1
    if span == "today" then
      return {
        { key = "param", kind = "unit", values = { "levels", "percent" }, default = "levels" },
        { key = "target", kind = "level", default = 1, min = 1, max = MAX_LEVEL - 1, suggestions = { 1 } },
      }
    end
    return { { key = "target", kind = "level", default = math.min(level + 1, MAX_LEVEL), min = 2, max = MAX_LEVEL } }
  end,
  -- Live-Stand: das Gesamt (Stufe x 100 + Prozent) und { level, percent }
  current = function(goal, ctx)
    local rec = ctx.chars[goal.char or ctx.myKey]
    local total = totalOf(rec)
    if not total then
      return nil
    end
    return total, { level = rec.level, percent = total - rec.level * 100 }
  end,
})
