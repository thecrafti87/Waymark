local ADDON, ns = ...

-- Ziel "Raid" (0.6.0, nur langfristig, nur für den aktuellen Charakter): einen Raid diese Woche schaffen.
-- Erledigt heißt: Der Charakter hat eine gültige Raid-ID mit diesem Namen (rec.lockouts) UND alle Bosse sind besiegt (0.11.1).
-- Liefert das Spiel keine Bossanzahl, gilt wie früher "im Raid gewesen", und der Text sagt das. Sonst ist das Ziel offen.
-- Die Namen zur Auswahl kommen aus GoalHubDB.raidNames (alle je gesehenen Raid-Namen).

local L = ns.L
local Goals = ns.Goals

local DAY_KEYS = { "daySun", "dayMon", "dayTue", "dayWed", "dayThu", "dayFri", "daySat" }

-- Die gültige Raid-ID mit diesem Namen oder nil. Gibt es mehrere (Schwierigkeiten), zählt die mit den meisten besiegten Bossen.
local function lockoutOf(rec, name)
  local now = (type(time) == "function") and time() or 0
  local best
  for _, entry in ipairs(type(rec.lockouts) == "table" and rec.lockouts or {}) do
    if type(entry) == "table" and entry.name == name and entry.raid == true and type(entry.resetAt) == "number" and entry.resetAt > now then
      local known = type(entry.bosses) == "number" and type(entry.defeated) == "number" and entry.bosses > 0
      local bestKnown = best and type(best.bosses) == "number" and type(best.defeated) == "number" and best.bosses > 0
      if not best or (known and (not bestKnown or entry.defeated / entry.bosses > best.defeated / best.bosses)) then
        best = entry
      end
    end
  end
  return best
end

-- Sind alle Bosse besiegt? true / false, oder nil, wenn das Spiel die Zahlen nicht geliefert hat
local function allDefeated(entry)
  if type(entry.bosses) == "number" and type(entry.defeated) == "number" and entry.bosses > 0 then
    return entry.defeated >= entry.bosses
  end
  return nil
end

local function raidNames()
  local out = {}
  for name in pairs(type(ns.db) == "table" and ns.db.raidNames or {}) do
    if type(name) == "string" then
      out[#out + 1] = name
    end
  end
  table.sort(out)
  return out
end

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local name = tostring(goal.param)
  local entry = lockoutOf(rec, name)
  local complete = entry and allDefeated(entry)
  local result = {
    title = string.format(L.goalRaidCard, name), steps = {},
  }
  local day
  if entry then
    local okDate, stamp = pcall(date, "*t", entry.resetAt)
    day = okDate and type(stamp) == "table" and DAY_KEYS[stamp.wday] or nil
  end
  if entry and complete == nil then
    -- Keine Bossanzahl vom Spiel: wie bisher "im Raid gewesen" (und das steht auch so da)
    result.progress, result.done = 1, true
    result.summary = day and string.format(L.raidSeenSummary, L[day]) or L.raidSeenNoDay
  elseif entry and complete then
    result.progress, result.done = 1, true
    result.valueText = Goals.numberText(entry.defeated, entry.bosses)
    result.summary = day and string.format(L.raidDoneSummary, L[day]) or L.raidDoneNoDay
  elseif entry then
    result.progress, result.done = entry.defeated / entry.bosses, false
    result.valueText = Goals.numberText(entry.defeated, entry.bosses)
    result.summary = string.format(L.raidBossProgress, entry.defeated, entry.bosses)
    result.steps[1] = {
      key = "raid", kind = "dungeon", done = false, benefit = 40,
      title = string.format(L.stepRaidRest, name, entry.bosses - entry.defeated, entry.bosses), hint = L.stepRaidRestHint,
    }
  else
    result.progress, result.done = 0, false
    result.summary = L.raidOpenSummary
    result.steps[1] = {
      key = "raid", kind = "dungeon", done = false, benefit = 40,
      title = string.format(L.stepRaid, name), hint = L.stepRaidHint,
    }
  end
  return result
end

Goals.register({
  id = "raid",
  order = 100,
  titleKey = "goalRaidIdTitle",
  explainKey = "goalRaidIdExplain",
  scope = "char",
  category = "raid",
  spans = { long = true },
  icon = "Interface\\Icons\\INV_Misc_Head_Dragon_01", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluate,
  onlyCurrent = true,
  noTarget = true,
  offer = function()
    if #raidNames() == 0 then
      return false, "reasonOfferNoRaid"
    end
    return true
  end,
  validate = function(draft)
    if type(draft.param) ~= "string" or not (type(ns.db) == "table" and ns.db.raidNames and ns.db.raidNames[draft.param]) then
      return "goalErrParam"
    end
  end,
  fields = function()
    local values = {}
    for _, name in ipairs(raidNames()) do
      values[#values + 1] = { key = name, name = name }
    end
    return { { key = "param", kind = "raid", values = values, default = values[1] and values[1].key } }
  end,
  current = function(goal, ctx)
    local rec = ctx.chars[goal.char or ctx.myKey]
    local entry = type(rec) == "table" and lockoutOf(rec, tostring(goal.param)) or nil
    return (entry and allDefeated(entry) ~= false) and 1 or 0
  end,
})
