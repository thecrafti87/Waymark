local ADDON, ns = ...

-- Ziel "Raid" (0.6.0, nur langfristig, nur für den aktuellen Charakter): einen Raid diese Woche schaffen.
-- Erledigt heißt: Der Charakter hat eine gültige Raid-ID mit diesem Namen (Daten aus 0.5.0, rec.lockouts). Sonst ist das Ziel offen.
-- Die Namen zur Auswahl kommen aus GoalHubDB.raidNames (alle je gesehenen Raid-Namen).

local L = ns.L
local Goals = ns.Goals

local DAY_KEYS = { "daySun", "dayMon", "dayTue", "dayWed", "dayThu", "dayFri", "daySat" }

-- Die gültige Raid-ID mit diesem Namen oder nil
local function lockoutOf(rec, name)
  local now = (type(time) == "function") and time() or 0
  for _, entry in ipairs(type(rec.lockouts) == "table" and rec.lockouts or {}) do
    if type(entry) == "table" and entry.name == name and entry.raid == true and type(entry.resetAt) == "number" and entry.resetAt > now then
      return entry
    end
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
  local result = {
    title = string.format(L.goalRaidCard, name), progress = entry and 1 or 0, done = entry ~= nil, steps = {},
  }
  if entry then
    local okDate, stamp = pcall(date, "*t", entry.resetAt)
    local day = okDate and type(stamp) == "table" and DAY_KEYS[stamp.wday] or nil
    result.summary = day and string.format(L.raidDoneSummary, L[day]) or L.raidDoneNoDay
  else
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
    return (type(rec) == "table" and lockoutOf(rec, tostring(goal.param))) and 1 or 0
  end,
})
