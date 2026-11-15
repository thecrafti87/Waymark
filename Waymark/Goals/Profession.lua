local ADDON, ns = ...

-- Ziel "Beruf ausbauen": ein gespeicherter Beruf eines Charakters auf 150, 225 oder 300.

local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local TARGETS = { 150, 225, 300 }
-- Annahme, im Spiel prüfen: grobe Faustregel für den Zeitbedarf je Fertigkeitspunkt
local MINUTES_PER_SKILL = 3

local function findProfession(rec, name)
  for _, profession in ipairs(rec.professions or {}) do
    if profession.name == name then
      return profession
    end
  end
  return nil
end

-- Die Rezeptliste des Berufs, wie gemerkt (neue Fassung { rank, list }, ältere Daten nur die Liste)
local function recipesOf(rec, name)
  local entry = type(rec.recipesSeen) == "table" and rec.recipesSeen[name] or nil
  if type(entry) ~= "table" then
    return {}
  end
  return entry.list or entry
end

-- Das erste Rezept in Orange oder Gelb, für das laut "Material" genug im Besitz liegt (nur für den aktuellen Charakter)
local function craftableRecipe(ctx, goal)
  if goal.char ~= ctx.myKey then
    return nil
  end
  for _, find in ipairs(ctx.finds()) do
    if find.rule == "materials" and type(find.key) == "string" and string.sub(find.key, 1, #goal.param + 1) == goal.param .. ":" then
      return find
    end
  end
  return nil
end

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local profession = findProfession(rec, goal.param)
  if not profession or type(profession.rank) ~= "number" then
    return { progress = 0, unavailable = "reasonGoalNoProfession" }
  end
  local target = goal.target or 300
  local rank = profession.rank
  local progress = clamp01(rank / target)
  local result = {
    title = string.format(L.goalProfCard, goal.param, target),
    progress = progress, done = rank >= target, steps = {},
    summary = string.format(L.profSummary, rank, target),
  }
  if rank >= target then
    return result
  end
  local step = {
    key = "prof", kind = "craft", done = false, benefit = 40,
    estMinutes = (target - rank) * MINUTES_PER_SKILL,
    title = string.format(L.stepProf, goal.param, target, rank),
  }
  local find = craftableRecipe(ctx, goal)
  if find then
    step.hint = string.format(L.stepCraftHint, find.title)
    step.detail = find.reason
  elseif goal.char ~= ctx.myKey then
    step.hint = string.format(L.stepLoginProfession, rec.name or goal.char)
  elseif #recipesOf(rec, goal.param) == 0 then
    step.hint = L.stepOpenProfession
  else
    step.hint = L.stepProfHint
  end
  result.steps[1] = step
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
    for _, profession in ipairs(rec.professions or {}) do
      if type(profession.rank) == "number" then
        -- Nur Zielwerte über dem aktuellen Rang: was schon erreicht ist, wird nicht angeboten
        for _, target in ipairs(TARGETS) do
          if target > profession.rank then
            local label = string.format(L.optProf, profession.name, target)
            if key ~= ctx.myKey then
              label = label .. " " .. string.format(L.optForChar, rec.name or key)
            end
            list[#list + 1] = { label = label, goal = { id = "profession", char = key, param = profession.name, target = target } }
          end
        end
      end
    end
  end
  return list
end

Goals.register({
  id = "profession",
  order = 20,
  titleKey = "goalProfTitle",
  explainKey = "goalProfExplain",
  scope = "char",
  options = options,
  evaluate = evaluate,
})
