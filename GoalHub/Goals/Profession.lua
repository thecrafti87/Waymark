local ADDON, ns = ...

-- Ziel "Beruf ausbauen": ein gespeicherter Beruf eines Charakters auf einen frei gewählten Rang (die Stufen 150, 225 und 300
-- sind nur Vorschläge) oder heute um einige Punkte weiter (Zuwachs seit dem Anlegen).

local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local TARGETS = { 150, 225, 300 }
-- Annahme, im Spiel prüfen: die Obergrenze für den Rang ist in Forever 300
local MAX_RANK = 300
-- Annahme, im Spiel prüfen: grobe Faustregel für den Zeitbedarf je Fertigkeitspunkt
local MINUTES_PER_SKILL = 3

-- Den Beruf finden: zuerst über die sprachunabhängige Nummer (skill, wenn das Spiel sie liefert), sonst über den Namen.
-- Der Name ist übersetzt und ändert sich mit der Spielsprache, die Nummer nicht.
local function findProfession(rec, name, skill)
  if type(skill) == "number" then
    for _, profession in ipairs(rec.professions or {}) do
      if profession.id == skill then
        return profession
      end
    end
  end
  for _, profession in ipairs(rec.professions or {}) do
    if profession.name == name then
      return profession
    end
  end
  return nil
end

-- Hält das Ziel an der Nummer fest: Ein Ziel ohne Nummer (aus einer älteren Fassung) übernimmt sie beim ersten Auswerten; der gespeicherte
-- Name folgt der Spielsprache.
local function adopt(goal, profession)
  if type(profession.id) ~= "number" then
    return
  end
  if goal.skill == nil then
    goal.skill = profession.id
  end
  if goal.skill == profession.id and type(profession.name) == "string" and goal.param ~= profession.name then
    goal.param = profession.name
  end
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
  local profession = findProfession(rec, goal.param, goal.skill)
  if not profession or type(profession.rank) ~= "number" then
    return { progress = 0, unavailable = "reasonGoalNoProfession" }
  end
  adopt(goal, profession)
  local target = goal.target or 300
  local rank = profession.rank
  local result
  if goal.span == "today" then
    -- Zuwachs seit dem Anlegen; goalRank ist der Rang, den der Beruf am Ende haben soll
    if type(goal.base) ~= "number" then
      return { progress = 0, unavailable = "reasonGoalNoProfession" }
    end
    local gained = Goals.gain(goal, rank)
    result = {
      title = string.format(L.goalProfToday, goal.param, target),
      progress = clamp01(gained / target), done = gained >= target, steps = {},
      summary = string.format(L.profTodaySummary, gained, target, rank),
      valueText = Goals.numberText(gained, target), current = gained, target = target,
    }
    if result.done then
      return result
    end
    target, rank = goal.base + target, rank -- unten: Schritt mit dem Ziel-Rang
  else
    result = {
      title = string.format(L.goalProfCard, goal.param, target),
      progress = clamp01(rank / target), done = rank >= target, steps = {},
      summary = string.format(L.profSummary, rank, target),
      valueText = Goals.numberText(rank, target), current = rank, target = target,
    }
    if rank >= target then
      return result
    end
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
  elseif ns.RouteToday and ns.RouteToday.hint(profession.id or goal.param) then
    -- die Skillroute (Professions/Today.lua) nennt, wo und womit der Beruf jetzt am besten steigt
    step.hint = ns.RouteToday.hint(profession.id or goal.param)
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
  category = "profession",
  spans = { long = true, today = true },
  icon = "Interface\\Icons\\Trade_BlackSmithing", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = options,
  evaluate = evaluate,
  onlyCurrent = true,
  range = function()
    return 1, MAX_RANK
  end,
  offer = function(ctx)
    for _, profession in ipairs(ctx.me and ctx.me.professions or {}) do
      if type(profession.rank) == "number" then
        return true
      end
    end
    return false, "reasonGoalNoProfession"
  end,
  validate = function(draft, ctx)
    if not findProfession(ctx.me or {}, draft.param) then
      return "goalErrParam"
    end
  end,
  capture = function(draft, ctx)
    local profession = findProfession(ctx.chars[draft.char] or {}, draft.param)
    return profession and type(profession.rank) == "number" and profession.rank or nil
  end,
  init = function(goal, _, ctx)
    -- die sprachunabhängige Nummer des Berufs merken (fehlt sie im Spiel, bleibt es beim Namen)
    local profession = findProfession(ctx.chars[goal.char] or {}, goal.param)
    if profession and type(profession.id) == "number" then
      goal.skill = profession.id
    end
  end,
  fields = function(ctx, span)
    local values, best = {}, nil
    for _, profession in ipairs(ctx.me and ctx.me.professions or {}) do
      if type(profession.rank) == "number" then
        values[#values + 1] = { key = profession.name, name = profession.name, rank = profession.rank, secondary = profession.secondary }
        if not profession.secondary and (not best or profession.rank > best.rank) then
          best = profession -- der höchste Hauptberuf steht oben
        end
      end
    end
    table.sort(values, function(a, b)
      return (a.rank > b.rank)
    end)
    if span == "today" then
      return {
        { key = "param", kind = "profession", values = values, default = best and best.name },
        { key = "target", kind = "number", default = 5, min = 1, max = MAX_RANK, suggestions = { 5, 15 } },
      }
    end
    return {
      { key = "param", kind = "profession", values = values, default = best and best.name },
      { key = "target", kind = "number", default = TARGETS[1], min = 1, max = MAX_RANK, suggestions = TARGETS },
    }
  end,
  current = function(goal, ctx)
    local rec = ctx.chars[goal.char or ctx.myKey]
    local profession = rec and findProfession(rec, goal.param, goal.skill)
    return profession and type(profession.rank) == "number" and profession.rank or nil
  end,
})
