local ADDON, ns = ...

-- Ziel "Ehre" (0.6.0, nur heute, nur für den aktuellen Charakter): ehrenhafte Siege sammeln.
-- Annahme, im Spiel prüfen: GetPVPSessionStats liefert als ersten Wert die ehrenhaften Siege der Sitzung. Snapshot.lua führt
-- daraus eine eigene Gesamtzahl (honorTotal), die über Sitzungen hinweg weiterzählt. Fehlt die Funktion, wird die Art nicht angeboten;
-- liefert sie in Forever nichts, sagt das Ziel "gerade nicht möglich".

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local MAX_KILLS = 1000

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" or type(rec.honorTotal) ~= "number" or type(goal.base) ~= "number" then
    return { progress = 0, unavailable = "reasonGoalNoHonor" }
  end
  local target = goal.target or 1
  local gained = Goals.gain(goal, rec.honorTotal)
  local result = {
    title = string.format(L.goalHonorCard, target), progress = clamp01(gained / target), done = gained >= target, steps = {},
    summary = string.format(L.honorSummary, gained, target), valueText = Goals.numberText(gained, target),
    current = gained, target = target,
  }
  if not result.done then
    result.steps[1] = {
      key = "honor", kind = "other", done = false, benefit = 30,
      title = string.format(L.stepHonor, target - gained), hint = L.stepHonorHint,
    }
  end
  return result
end

Goals.register({
  id = "honor",
  order = 90,
  titleKey = "goalHonorTitle",
  explainKey = "goalHonorExplain",
  scope = "char",
  category = "honor",
  spans = { today = true },
  icon = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluate,
  onlyCurrent = true,
  range = function()
    return 1, MAX_KILLS
  end,
  offer = function()
    if not Compat.has("GetPVPSessionStats") then
      return false, "reasonOfferNoHonor"
    end
    return true
  end,
  capture = function(draft, ctx)
    local rec = ctx.chars[draft.char]
    return type(rec) == "table" and type(rec.honorTotal) == "number" and rec.honorTotal or nil
  end,
  fields = function()
    return { { key = "target", kind = "number", default = 10, min = 1, max = MAX_KILLS, suggestions = { 10, 25, 50 } } }
  end,
  current = function(goal, ctx)
    local rec = ctx.chars[goal.char or ctx.myKey]
    return type(rec) == "table" and type(rec.honorTotal) == "number" and rec.honorTotal or nil
  end,
})
