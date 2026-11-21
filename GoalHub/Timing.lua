local ADDON, ns = ...

-- Timing: Schätzwerte für die Dauer von Schritten, Messung und Lernen.
-- Reihenfolge der Schätzung: eigener Wert des Schritts, sonst bei dir gelernter Durchschnitt (ab 2 Messungen),
-- sonst unsere Vorgabe je Art. Alles in Minuten.

local L = ns.L

local Timing = {}
ns.Timing = Timing

-- Annahme, im Spiel prüfen: eigene, grobe Schätzwerte je Art (Minuten)
Timing.defaults = { quest = 15, dungeon = 45, craft = 10, gather = 20, travel = 10, buy = 5, sell = 5, level = 30, other = 2 }
Timing.kinds = { "quest", "dungeon", "craft", "gather", "travel", "buy", "sell", "level", "other" }

local MIN_MEASURE = 0.5 -- kürzere Messungen sind Ausreißer (aus Versehen gestartet)
local MAX_MEASURE = 240 -- längere auch (vergessen zu beenden)
local NEW_WEIGHT = 0.3 -- ein neuer Wert zählt 30 % im gleitenden Durchschnitt
local MIN_SAMPLES = 2 -- erst ab so vielen Messungen gilt der gelernte Wert

local function store()
  if not ns.db then
    return nil
  end
  if type(ns.db.timing) ~= "table" then
    ns.db.timing = {}
  end
  return ns.db.timing
end

-- Minuten für eine Art: eigener Wert (wenn eine positive Zahl), sonst gelernt, sonst Vorgabe.
-- Ein berechneter eigener Wert (z. B. Berufspunkte x Zeit je Punkt) wird mit dem Verhältnis gelernt/Vorgabe skaliert
-- (begrenzt auf 0,5 bis 2), sobald es gelernte Messungen der Art gibt. fixed = true lässt den eigenen Wert unverändert.
function Timing.estimate(kind, own, fixed)
  local entry = store() and store()[kind]
  local learnedOk = type(entry) == "table" and type(entry.avg) == "number" and (entry.n or 0) >= MIN_SAMPLES
  if type(own) == "number" and own == own and own > 0 then
    if learnedOk and not fixed and Timing.defaults[kind] then
      local ratio = math.max(0.5, math.min(2, entry.avg / Timing.defaults[kind]))
      return own * ratio
    end
    return own
  end
  if learnedOk then
    return entry.avg
  end
  return Timing.defaults[kind] or Timing.defaults.other
end

-- Merkt eine gemessene Dauer. Liefert true, wenn sie zählt, false, wenn sie als Ausreißer verworfen wurde.
function Timing.record(kind, minutes)
  local all = store()
  if not all or not Timing.defaults[kind] or type(minutes) ~= "number" or minutes ~= minutes then
    return false
  end
  if minutes < MIN_MEASURE or minutes > MAX_MEASURE then
    return false
  end
  local entry = all[kind]
  if type(entry) ~= "table" or type(entry.avg) ~= "number" or (entry.n or 0) <= 0 then
    all[kind] = { avg = minutes, n = 1 }
  else
    all[kind] = { avg = entry.avg * (1 - NEW_WEIGHT) + minutes * NEW_WEIGHT, n = entry.n + 1 }
  end
  if ns.Planner then
    ns.Planner.invalidate()
  end
  return true
end

-- Die gelernten Werte für die Anzeige: Liste { kind, avg, n }
function Timing.learned()
  local out = {}
  for _, kind in ipairs(Timing.kinds) do
    local entry = store() and store()[kind]
    if type(entry) == "table" and type(entry.avg) == "number" and (entry.n or 0) > 0 then
      out[#out + 1] = { kind = kind, avg = entry.avg, n = entry.n }
    end
  end
  return out
end
