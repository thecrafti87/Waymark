local ADDON, ns = ...

-- Ziel "Gold sparen": ein frei wählbarer Betrag (1 bis 1.000.000 Gold), für den aktuellen Charakter oder das ganze Konto.
-- Die festen Beträge 100, 500 und 1000 Gold sind nur noch Vorschläge. Zeitraum: langfristig (zählt den Kontostand).

local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local COPPER_PER_GOLD = 10000
local TARGETS = { 1000000, 5000000, 10000000 } -- 100, 500, 1000 Gold in Kupfer (Vorschläge der alten Auswahl)
local SUGGESTIONS = { 10000000, 50000000, 100000000 } -- 1.000, 5.000, 10.000 Gold in Kupfer (Startvorschläge der Eingabe)
local MIN_TARGET = 1 * COPPER_PER_GOLD
local MAX_TARGET = 1000000 * COPPER_PER_GOLD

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

-- Der Schritt "Wertvolles aus Schätze verkaufen" (auch für "Gold farmen"): nur für den aktuellen Charakter und das Konto.
-- remaining = was noch fehlt (Kupfer). Liefert den Schritt oder nil, wenn nichts zum Verkaufen bereitliegt.
function Goals.sellStep(ctx, charKey, remaining)
  if charKey ~= "*" and charKey ~= ctx.myKey then
    return nil
  end
  local total, keys = 0, {}
  for _, find in ipairs(ctx.finds()) do
    if find.rule == "valuables" and type(find.value) == "number" then
      total = total + find.value
      keys[#keys + 1] = ns.Planner and ns.Planner.findKey(find) or ("sell:" .. tostring(find.key or find.itemID))
    end
  end
  if total <= 0 then
    return nil
  end
  return {
    key = "sell", kind = "sell", done = false, treasureKeys = keys,
    benefit = math.min(100, math.floor(total / math.max(remaining, 1) * 100)),
    title = string.format(L.stepSell, ns.formatMoney(total)), hint = L.stepSellHint,
  }
end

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
    valueText = ns.formatMoney(have) .. " / " .. ns.formatMoney(target), current = have, target = target,
  }
  if have >= target then
    return result
  end
  -- Was laut "Schätze" zum Verkaufen bereitliegt (gilt nur für den aktuellen Charakter und das Konto)
  local step = Goals.sellStep(ctx, goal.char, target - have)
  if step then
    result.steps[1] = step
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
  category = "gold",
  spans = { long = true },
  icon = "Interface\\Icons\\INV_Misc_Coin_01", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = options,
  evaluate = evaluate,
  -- Beträge in Kupfer (Teil B rechnet Gold mit 10.000 um); frei von 1 bis 1.000.000 Gold
  range = function()
    return MIN_TARGET, MAX_TARGET
  end,
  validate = function(draft, ctx)
    if draft.char ~= "*" and goldOf(ctx, draft.char) == nil then
      return "goalErrNoValue"
    end
  end,
  fields = function(ctx)
    return {
      { key = "char", kind = "character", default = ctx.myKey, allowAccount = true },
      { key = "target", kind = "money", default = SUGGESTIONS[1], min = MIN_TARGET, max = MAX_TARGET, suggestions = SUGGESTIONS },
    }
  end,
  current = function(goal, ctx)
    return goldOf(ctx, goal.char or ctx.myKey)
  end,
})
