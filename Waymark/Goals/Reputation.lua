local ADDON, ns = ...

-- Ziel "Ruf verbessern": bei einer gemerkten Fraktion die nächsthöhere Stufe, höchstens "Ehrfürchtig".

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local MAX_STANDING = 8 -- Annahme, im Spiel prüfen: die Stufen sind 1 (Hasserfüllt) bis 8 (Ehrfürchtig)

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
  local from = goal.from or (target - 1)
  local standing = faction.standing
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
  }
  if standing < target then
    -- Wie man den Ruf bekommt, weiß Waymark nicht: ein ehrlicher Schritt ohne Zeitangabe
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

Goals.register({
  id = "reputation",
  order = 40,
  titleKey = "goalRepTitle",
  explainKey = "goalRepExplain",
  scope = "char",
  options = options,
  evaluate = evaluate,
})
