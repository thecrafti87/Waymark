local ADDON, ns = ...

-- Ziel "Gold sparen": 100, 500 oder 1000 Gold, für den aktuellen Charakter oder das ganze Konto.

local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local TARGETS = { 1000000, 5000000, 10000000 } -- 100, 500, 1000 Gold in Kupfer

-- Gold des Charakters oder (char = "*") des Kontos: der aktuelle Charakter plus alle erreichbaren
-- (gleicher Realm, gleiche Fraktion); nil, wenn nichts bekannt ist
local function goldOf(ctx, charKey)
  if charKey ~= "*" then
    local rec = ctx.chars[charKey]
    return rec and type(rec.money) == "number" and rec.money or nil
  end
  local account = Goals.accountGold(ctx)
  return account.known and account.sum or nil
end
Goals.goldOf = goldOf

local function evaluate(goal, ctx)
  local have = goldOf(ctx, goal.char)
  if not have then
    return { progress = 0, unavailable = "reasonGoalNoMoney" }
  end
  local target = goal.target or TARGETS[1]
  local title = (goal.char == "*") and string.format(L.goalGoldCardAccount, ns.formatMoney(target))
    or string.format(L.goalGoldCard, ns.formatMoney(target))
  local result = {
    title = title, progress = clamp01(have / target), done = have >= target, steps = {},
    summary = string.format(L.goldSummary, ns.formatMoney(have), ns.formatMoney(target)),
  }
  if have >= target then
    return result
  end
  -- Was laut "Schätze" zum Verkaufen bereitliegt (gilt nur für den aktuellen Charakter und das Konto)
  if goal.char == "*" or goal.char == ctx.myKey then
    local total, keys = 0, {}
    for _, find in ipairs(ctx.finds()) do
      if find.rule == "valuables" and type(find.value) == "number" then
        total = total + find.value
        keys[#keys + 1] = ns.Planner and ns.Planner.findKey(find) or ("sell:" .. tostring(find.key or find.itemID))
      end
    end
    if total > 0 then
      result.steps[1] = {
        key = "sell", kind = "sell", done = false, treasureKeys = keys,
        benefit = math.min(100, math.floor(total / (target - have) * 100)),
        title = string.format(L.stepSell, ns.formatMoney(total)), hint = L.stepSellHint,
      }
    end
  end
  return result
end

local function options(ctx)
  local list = {}
  local scopes = {}
  if ctx.myKey and ctx.me then
    scopes[#scopes + 1] = { char = ctx.myKey, labelKey = "optGoldChar" }
  end
  scopes[#scopes + 1] = { char = "*", labelKey = "optGoldAccount" }
  for _, scope in ipairs(scopes) do
    local have = goldOf(ctx, scope.char)
    for _, target in ipairs(TARGETS) do
      -- Nur Beträge über dem, was schon da ist
      if have == nil or target > have then
        list[#list + 1] = { label = string.format(L[scope.labelKey], ns.formatMoney(target)),
          goal = { id = "gold", char = scope.char, target = target } }
      end
    end
  end
  return list
end

Goals.register({
  id = "gold",
  order = 30,
  titleKey = "goalGoldTitle",
  explainKey = "goalGoldExplain",
  scope = "account",
  options = options,
  evaluate = evaluate,
})
