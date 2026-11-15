local ADDON, ns = ...

-- Einkaufsliste (0.4.0): was dir fehlt und du beim Händler kaufen willst.
-- Gespeichert wird WaymarkDB.shopping[itemID] = { count = Zahl, note = Text oder nil }, dazu zwei Hilfsfelder:
--   seen = Vorrat in Taschen und Bank, als die Menge zuletzt abgeglichen wurde
--   char = der Charakter, für den der Eintrag gilt (der Vorrat ist je Charakter verschieden)
-- Mengen sinken von selbst, wenn der Gegenstand im Bestand auftaucht; bei 0 fällt der Eintrag weg.
-- Die Liste ändert nie etwas im Spiel: Kaufen löst der Spieler beim Händler selbst aus (Merchant.lua).

local Compat = ns.Compat
local Act = ns.Act
local Treasures = ns.Treasures

local Shopping = {}
ns.Shopping = Shopping

local MAX_ENTRIES = 50

local function store()
  if not ns.db then
    return nil
  end
  if type(ns.db.shopping) ~= "table" then
    ns.db.shopping = {}
  end
  return ns.db.shopping
end

local function validCount(count)
  return type(count) == "number" and count == count and count >= 1 and count < 100000
end

-- Vorrat des aktuellen Charakters in Taschen und Bank (Stand der letzten Messung)
local function stockOf(id)
  local rec = ns.db and ns.db.chars[ns.charKey() or ""]
  if type(rec) ~= "table" then
    return nil
  end
  local total = 0
  for _, container in ipairs({ "bags", "bank" }) do
    for _, item in ipairs(rec[container] or {}) do
      if item.id == id then
        total = total + (item.count or 1)
      end
    end
  end
  return total
end

function Shopping.enabled()
  return Act.enabled("shopping")
end

-- Ist der Gegenstand für den aktuellen Charakter auf der Liste?
function Shopping.get(id)
  local list = store()
  local entry = list and list[id]
  if type(entry) == "table" and validCount(entry.count) and (entry.char == nil or entry.char == ns.charKey()) then
    return entry
  end
  return nil
end

function Shopping.count(id)
  local entry = Shopping.get(id)
  return entry and entry.count or 0
end

-- Die Einträge des aktuellen Charakters, sortiert nach Namen: { id, count, note, name }
function Shopping.list()
  local out = {}
  local list = store()
  if not list then
    return out
  end
  for id, entry in pairs(list) do
    if type(id) == "number" and Shopping.get(id) then
      local details = Compat.itemDetails(id)
      out[#out + 1] = { id = id, count = entry.count, note = entry.note, name = details and details.name or nil }
    end
  end
  table.sort(out, function(a, b)
    local na, nb = string.lower(a.name or ""), string.lower(b.name or "")
    if na ~= nb then
      return na < nb
    end
    return a.id < b.id
  end)
  return out
end

-- Setzt oder erhöht den Eintrag. Liefert true, wenn etwas auf der Liste steht.
function Shopping.add(id, count, note)
  local list = store()
  if not list or type(id) ~= "number" or not validCount(count) then
    return false
  end
  local n = 0
  for _ in pairs(list) do
    n = n + 1
  end
  if not list[id] and n >= MAX_ENTRIES then
    return false
  end
  local mine = Shopping.get(id)
  list[id] = {
    count = mine and math.max(mine.count, count) or count, -- dieselbe Zutat für zwei Rezepte: die größere Menge zählt, nicht die Summe
    note = note or (mine and mine.note) or nil,
    seen = stockOf(id) or 0,
    char = ns.charKey(),
  }
  Treasures.invalidate()
  return true
end

-- Gekauft: den Bedarf sofort senken. Der Vorrat, den der nächste Abgleich sieht, gilt schon als erhöht (seen),
-- damit dieselben Stücke beim Neu-Lesen des Bestands nicht noch einmal abgezogen werden.
function Shopping.bought(id, count)
  local list = store()
  local entry = list and Shopping.get(id)
  if not entry or not validCount(count) then
    return
  end
  entry.count = entry.count - count
  entry.seen = (type(entry.seen) == "number" and entry.seen or 0) + count
  entry.pendingUntil = GetTime() + 8 -- bis dahin darf der Abgleich "seen" nicht wieder senken (die Ware kommt erst an)
  if entry.count <= 0 then
    list[id] = nil
  end
  Treasures.invalidate()
end

function Shopping.remove(id)
  local list = store()
  if list and list[id] then
    list[id] = nil
    Treasures.invalidate()
  end
end

-- Gleicht die Mengen mit dem Vorrat ab. Gibt true zurück, wenn sich etwas geändert hat.
function Shopping.sync()
  local list = store()
  if not list then
    return false
  end
  local changed = false
  for id, entry in pairs(list) do
    if type(entry) ~= "table" or not validCount(entry.count) then
      list[id] = nil -- kaputter Eintrag
      changed = true
    elseif entry.char == ns.charKey() then
      local stock = stockOf(id)
      if stock then
        local seen = type(entry.seen) == "number" and entry.seen or stock
        if stock > seen then
          entry.count = entry.count - (stock - seen)
          changed = true
        end
        local waiting = type(entry.pendingUntil) == "number" and entry.pendingUntil > GetTime() and stock < seen
        if stock ~= entry.seen and not waiting then
          entry.seen = stock
        end
        if entry.count <= 0 then
          list[id] = nil
          changed = true
        end
      end
    end
  end
  return changed
end

-- Nach jeder Neuauswertung der Funde (also nach jeder Bestandsänderung) die Mengen nachziehen.
-- Der Abgleich ändert die Liste still; wer sie zeigt, wird über invalidate nicht erneut angestoßen (keine Schleife).
Treasures.addListener(function()
  if ns.inCombat() or not Shopping.enabled() then
    return
  end
  Shopping.sync()
end)

-- Ein- und Ausschalten ändert die Funde ("Dir fehlen ..." kommt oder geht)
Act.onSwitch(function(name)
  if name == "shopping" then
    Treasures.invalidate()
  end
end)
