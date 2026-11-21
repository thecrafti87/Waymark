local ADDON, ns = ...

-- Einkaufsliste (0.4.0): was dir fehlt und du beim Händler kaufen willst.
-- Gespeichert wird GoalHubDB.shopping["<Charakter>|<itemID>"] = { count = Zahl, note = Text oder nil, id = itemID, char = Charakter, seen = Vorrat }.
-- (0.11.1: je Charakter UND Gegenstand ein eigener Eintrag; vorher gab es nur einen Eintrag je Gegenstand, ein zweiter Charakter überschrieb den ersten.)
--   seen = Vorrat in Taschen und Bank, als die Menge zuletzt abgeglichen wurde
--   char = der Charakter, für den der Eintrag gilt (der Vorrat ist je Charakter verschieden)
-- Alte Einträge (Schlüssel = nur die itemID) werden beim Start übernommen: sie gehören dem Charakter, der sie zuletzt gesehen hat (Feld char), sonst
-- dem aktuellen.
-- Mengen sinken von selbst, wenn der Gegenstand im Bestand auftaucht; bei 0 fällt der Eintrag weg.
-- Die Liste ändert nie etwas im Spiel: Kaufen löst der Spieler beim Händler selbst aus (Merchant.lua).

local Compat = ns.Compat
local Act = ns.Act
local Treasures = ns.Treasures

local Shopping = {}
ns.Shopping = Shopping

local MAX_ENTRIES = 50

-- Schlüssel eines Eintrags: Charakter und Gegenstand
local function keyOf(charKey, id)
  return tostring(charKey) .. "|" .. tostring(id)
end

local function store()
  if not ns.db then
    return nil
  end
  if type(ns.db.shopping) ~= "table" then
    ns.db.shopping = {}
  end
  return ns.db.shopping
end

-- Übernimmt alte Einträge (Schlüssel = Zahl) in die neue Form. Idempotent; ohne bekannten Charakter bleibt der Eintrag liegen.
local function migrate()
  local list = store()
  local me = ns.charKey()
  if not list then
    return
  end
  local old = {}
  for key, entry in pairs(list) do
    if type(key) == "number" then
      old[#old + 1] = key
    end
  end
  for _, id in ipairs(old) do
    local entry = list[id]
    local owner = type(entry) == "table" and (entry.char or me) or nil
    if type(entry) ~= "table" then
      list[id] = nil -- kaputter Eintrag
    elseif owner then
      entry.char, entry.id = owner, id
      local key = keyOf(owner, id)
      if list[key] == nil then
        list[key] = entry
      end
      list[id] = nil
    end
  end
end
Shopping.migrate = migrate

-- Der Eintrag eines Charakters zu einem Gegenstand (Rohdaten) oder nil
local function entryOf(charKey, id)
  local list = store()
  return list and list[keyOf(charKey, id)] or nil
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
  local entry = entryOf(ns.charKey(), id)
  if type(entry) == "table" and validCount(entry.count) then
    return entry
  end
  return nil
end

-- Der Bedarf, der noch offen ist: die Menge laut Liste ohne das, was nach einem Kauf noch "unterwegs" ist
-- "Unterwegs" (gekauft, noch nicht angekommen) lebt nur im Arbeitsspeicher: id -> { count, untilTime (GetTime) }.
-- Nichts davon wird gespeichert (GetTime-Werte sind nach einem Neustart sinnlos).
local PENDING_SECONDS = 10
local pendingMem = {}

function Shopping.count(id)
  local entry = Shopping.get(id)
  if not entry then
    return 0
  end
  local mem = pendingMem[id]
  return math.max(0, entry.count - (mem and mem.count or 0))
end

-- Alte Fassungen haben "unterwegs" gespeichert: weg damit. Dazu die alten Einträge in die neue Form (je Charakter und Gegenstand) übernehmen.
ns.addHook("init", function()
  migrate()
  for _, entry in pairs(ns.db.shopping or {}) do
    if type(entry) == "table" then
      entry.pending, entry.pendingUntil = nil, nil
    end
  end
end)

-- Die Einträge des aktuellen Charakters, sortiert nach Namen: { id, count, note, name }
function Shopping.list()
  local out = {}
  local list = store()
  if not list then
    return out
  end
  for _, entry in pairs(list) do
    local id = type(entry) == "table" and entry.id or nil
    if type(id) == "number" and entry.char == ns.charKey() and Shopping.get(id) and Shopping.count(id) > 0 then
      local details = Compat.itemDetails(id)
      out[#out + 1] = { id = id, count = Shopping.count(id), note = entry.note, name = details and details.name or nil }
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
  local me = ns.charKey()
  if not me then
    return false
  end
  migrate()
  -- Die Obergrenze gilt je Charakter
  local n = 0
  for _, entry in pairs(list) do
    if type(entry) == "table" and entry.char == me then
      n = n + 1
    end
  end
  if not list[keyOf(me, id)] and n >= MAX_ENTRIES then
    return false
  end
  local mine = Shopping.get(id)
  list[keyOf(me, id)] = {
    count = mine and math.max(mine.count, count) or count, -- dieselbe Zutat für zwei Rezepte: die größere Menge zählt, nicht die Summe
    note = note or (mine and mine.note) or nil,
    seen = stockOf(id) or 0,
    char = me,
    id = id,
  }
  Treasures.invalidate()
  return true
end

-- Gekauft: die Menge gilt nur als "unterwegs" (zählt gegen einen Doppelkauf). Der Bedarf sinkt endgültig erst um das,
-- was wirklich im Bestand ankommt (sync). Kommt sie bis pendingUntil nicht an, wird sie zurückgebucht (expire).
function Shopping.bought(id, count)
  local entry = Shopping.get(id)
  if not entry or not validCount(count) then
    return
  end
  local mem = pendingMem[id] or { count = 0 }
  mem.count = math.min(entry.count, mem.count + count)
  mem.untilTime = GetTime() + PENDING_SECONDS
  pendingMem[id] = mem
  Treasures.invalidate()
  ns.after(PENDING_SECONDS + 0.5, Shopping.expire)
end

-- Unterwegs-Mengen, die nicht angekommen sind: zurückbuchen und es dem Spieler sagen
function Shopping.expire()
  local now = GetTime()
  for id, mem in pairs(pendingMem) do
    if mem.untilTime <= now then
      pendingMem[id] = nil
      if mem.count > 0 and Shopping.get(id) then
        local details = Compat.itemDetails(id)
        ns.print(string.format(ns.L.buyNotArrived, details and details.name or ns.L.unknownItem))
        Treasures.invalidate()
      end
    end
  end
end

function Shopping.remove(id)
  local list = store()
  local key = keyOf(ns.charKey(), id)
  if list and list[key] then
    list[key] = nil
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
  migrate()
  local keys = {}
  for key in pairs(list) do
    keys[#keys + 1] = key
  end
  for _, key in ipairs(keys) do
    local entry = list[key]
    local id = type(entry) == "table" and entry.id or nil
    if type(entry) ~= "table" or not validCount(entry.count) or (type(key) == "string" and type(id) ~= "number") then
      list[key] = nil -- kaputter Eintrag
      changed = true
    elseif type(key) == "string" and entry.char == ns.charKey() then
      local stock = stockOf(id)
      if stock then
        local seen = type(entry.seen) == "number" and entry.seen or stock
        if stock > seen then
          entry.count = entry.count - (stock - seen)
          changed = true
        end
        local mem = pendingMem[id]
        if stock > seen and mem then
          mem.count = math.max(0, mem.count - (stock - seen)) -- angekommen: nicht mehr unterwegs
          if mem.count == 0 then
            pendingMem[id] = nil
          end
        end
        if stock ~= entry.seen then
          entry.seen = stock
        end
        if entry.count <= 0 then
          list[key] = nil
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
