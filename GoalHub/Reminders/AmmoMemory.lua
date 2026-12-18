local ADDON, ns = ...

-- Gemerkte Munitionshändler: Öffnet der Spieler das Fenster eines Händlers, der Pfeile oder Kugeln führt, merkt sich GoalHub ihn
-- kontoweit (GoalHubDB.vendorsSeen). Das sind eigene, im Spiel gesehene Daten; sie gehen der Datendatei und Questie vor.
-- Regeln: Im Kampf wird nichts gelesen. Gemerkt wird für alle Klassen (ein späterer Jäger hat etwas davon), gemeldet nur beim Jäger.
-- Händlername und Kartenname sind Inhalt des Spiels und werden nie übersetzt.
-- Ein Eintrag: { name, map, mapName, x, y (0 bis 100), arrows, bullets, A, H (welche Fraktion ihn besucht hat), seen (Zeitpunkt) }
-- Vergessene Händler stehen in GoalHubDB.vendorsForgotten und bleiben aus, bis der Spieler sie wieder besucht.
-- Annahme, im Spiel prüfen: "npc" ist beim offenen Händlerfenster der Händler, seine GUID trägt die NPC-Nummer an sechster Stelle,
-- Munition hat die Gegenstandsklasse 6 (Unterklasse 2 Pfeil, 3 Kugel).

local Compat = ns.Compat
local L = ns.L
local Ammo = ns.Ammo

local Memory = { open = false, generation = 0 }
ns.AmmoMemory = Memory

local PROJECTILE_CLASS = 6
local SUBCLASS_KIND = { [2] = "arrows", [3] = "bullets" }
local RETRY_DELAY = 0.5 -- die Waren kommen manchmal erst einen Augenblick nach dem Öffnen
local MAX_ITEMS = 200

-- Der Bereich in den gespeicherten Daten; fehlt er oder hat er eine andere Form, wird er sauber angelegt
local function area(name)
  local db = ns.db
  if type(db) ~= "table" then
    return {}
  end
  if type(db[name]) ~= "table" then
    db[name] = {}
  end
  return db[name]
end

local function valid(entry)
  return type(entry) == "table" and type(entry.name) == "string" and type(entry.map) == "number"
    and type(entry.x) == "number" and type(entry.y) == "number" and (entry.arrows == true or entry.bullets == true)
end

-- Alle brauchbaren Einträge: { [npcID] = Eintrag }
function Memory.seen()
  local out = {}
  for id, entry in pairs(area("vendorsSeen")) do
    if type(id) == "number" and valid(entry) then
      out[id] = entry
    end
  end
  return out
end

function Memory.isForgotten(id)
  return area("vendorsForgotten")[id] == true
end

local function changed()
  if ns.Reminders then
    ns.Reminders.invalidate()
  end
  Ammo.refresh()
  if ns.Hub and ns.Hub.refresh then
    ns.Hub.refresh()
  end
end

-- Falschen Händler vergessen (auch einen aus der Datendatei oder aus Questie)
function Memory.forget(id)
  if type(id) ~= "number" or ns.inCombat() then
    return
  end
  area("vendorsSeen")[id] = nil
  area("vendorsForgotten")[id] = true
  if ns.Waypoint and ns.Waypoint.isOwn({ kind = "vendor", id = id }) then
    ns.Waypoint.clear()
  end
  changed()
end

-- NPC-Nummer und Name des Händlers, oder nil. "target" zählt nur, wenn das Spiel "npc" nicht kennt.
local function merchantUnit()
  for _, unit in ipairs({ "npc", "target" }) do
    local okGuid, guid = Compat.try("UnitGUID", unit)
    if okGuid and Compat.isSecret(guid) then
      return nil -- das Spiel verbirgt den Händler: nicht auf das Ziel ausweichen (es könnte jemand anderes sein)
    end
    guid = okGuid and Compat.str(guid) or nil
    if guid then
      local kind, id = string.match(guid, "^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
      if kind ~= "Creature" and kind ~= "Vehicle" then
        return nil
      end
      local okName, name = Compat.try("UnitName", unit)
      name = okName and Compat.str(name) or nil
      if not name or name == "" then
        return nil
      end
      return tonumber(id), name
    end
  end
  return nil
end

-- "arrows", "bullets" oder nil
local function ammoKind(id)
  local classID, subclassID = Compat.itemClass(id)
  if classID then
    return classID == PROJECTILE_CLASS and SUBCLASS_KIND[subclassID] or nil
  end
  return Ammo.kindByItem[id] -- ohne Gegenstands-Info: nur die bekannte Munition
end

-- Die allgemeinen Merker bleiben wie bisher bestehen. Für die Farmansicht merken wir zusätzlich je Fraktion,
-- welche konkrete Sorte beim letzten Besuch für Geld im Angebot war. Aus "Pfeile" allein folgt das nie.
local function merchantStock()
  local ok, count = Compat.try("GetMerchantNumItems")
  count = ok and Compat.num(count) or nil
  local found, stock = {}, {}
  local complete = count and count > 0 and count <= MAX_ITEMS
  for index = 1, math.min(count or 0, MAX_ITEMS) do
    local id = Compat.merchantItemID(index)
    if not id then complete = false end
    local kind = id and ammoKind(id)
    if kind then
      found[kind] = true
      if id == Ammo.supplyID[kind] then
        local item = Compat.merchantItem(index)
        if item and item.itemID == id and item.price and item.price > 0 and item.extendedCost == false
          and item.available ~= 0 and item.purchasable ~= false then
          stock[kind] = id
        end
      end
    end
  end
  return found.arrows, found.bullets, (complete or next(stock)) and stock or nil
end

local function side()
  local ok, value = Compat.try("UnitFactionGroup", "player")
  value = ok and Compat.str(value) or nil
  return (value == "Alliance" and "A") or (value == "Horde" and "H") or nil
end

-- Schaut in das offene Händlerfenster und merkt sich den Händler, wenn er Munition führt
function Memory.learn()
  if ns.inCombat() or type(ns.db) ~= "table" then
    return
  end
  local arrows, bullets, stock = merchantStock()
  if not (arrows or bullets or stock) then
    return
  end
  local id, name = merchantUnit()
  local mine = side()
  if not id or not mine then
    return
  end
  local list = area("vendorsSeen")
  local old = valid(list[id]) and list[id] or nil
  local prior = old and type(old.stock) == "table" and old.stock[mine]
  if not (arrows or bullets) then
    if prior and stock then
      old.stock[mine] = nil
      changed()
    end
    return
  end
  local map, x, y = Compat.playerMapPosition()
  if map then
    x, y = math.floor(x * 1000 + 0.5) / 10, math.floor(y * 1000 + 0.5) / 10
  elseif old then
    map, x, y = old.map, old.x, old.y -- ohne Position (Instanz, fehlende Funktion) bleibt der alte Ort
  else
    return -- ein Händler ohne Ort nützt niemandem
  end
  local entry = old or {}
  local different = not old or old.name ~= name or old.map ~= map or old.x ~= x or old.y ~= y or (arrows and not old.arrows)
    or (bullets and not old.bullets) or not old[mine]
  entry.name, entry.map, entry.x, entry.y = name, map, x, y
  entry.mapName = Compat.mapInfo(map) or entry.mapName
  -- was einmal gesehen wurde, bleibt: eine noch nicht geladene Ware nimmt dem Händler nichts weg
  entry.arrows = (entry.arrows or arrows) and true or false
  entry.bullets = (entry.bullets or bullets) and true or false
  entry[mine] = true
  if stock then
    if type(entry.stock) ~= "table" then entry.stock = {} end
    if type(prior) ~= "table" or prior.arrows ~= stock.arrows or prior.bullets ~= stock.bullets then
      different = true
    end
    entry.stock[mine] = stock
  end
  entry.seen = (type(time) == "function") and time() or 0
  list[id] = entry
  area("vendorsForgotten")[id] = nil
  if not old and Ammo.isHunter() then
    ns.printNamed(string.format(L.ammoLearned, name, entry.mapName or Ammo.zoneName(map)))
  end
  if different then
    changed()
  end
end

-- Nur besuchte Händler mit der konkreten Sorte. Erst filtern, dann die Entfernung bestimmen:
-- ein näherer Händler mit Anfängerware darf den passenden Händler in der Nachbarzone nicht verdrängen.
function Memory.nearestStock(kind)
  if ns.inCombat() or not Ammo.supplyID[kind] then return nil end
  local mine, vendors = side(), {}
  if not mine then return nil end
  for id, v in pairs(Memory.seen()) do
    local stock = type(v.stock) == "table" and v.stock[mine]
    if v[mine] and type(stock) == "table" and stock[kind] == Ammo.supplyID[kind] and not Memory.isForgotten(id) then
      vendors[#vendors + 1] = {
        id = id, name = v.name, map = v.map, mapName = v.mapName, x = v.x, y = v.y, confirmed = true,
      }
    end
  end
  if #vendors > 0 then
    return Ammo.measure(vendors, function() return true end).nearest
  end
end

-- 0.23.0: Places.lua nutzt dieselbe Erkennung des Händlers (NPC-Nummer und Name aus dem offenen Fenster)
Memory.npcUnit = merchantUnit

local handlers = {}

function handlers.MERCHANT_SHOW()
  Memory.open = true
  Memory.generation = Memory.generation + 1
  if ns.inCombat() then
    return
  end
  if ns.Places then
    ns.Places.onOpen("merchant") -- Händler und Trainer für Handwerkswaren und Rezepte merken (Places.lua)
  end
  local generation = Memory.generation
  ns.safe("ammo:learn", Memory.learn)
  ns.after(RETRY_DELAY, function()
    if Memory.open and generation == Memory.generation then
      ns.safe("ammo:learn", Memory.learn)
    end
  end)
end

function handlers.MERCHANT_CLOSED()
  Memory.open = false
  Memory.generation = Memory.generation + 1
  if ns.Places then
    ns.Places.onClose("merchant")
  end
end

function handlers.TRAINER_SHOW()
  if ns.Places then
    ns.Places.onOpen("trainer")
  end
end

function handlers.TRAINER_CLOSED()
  if ns.Places then
    ns.Places.onClose("trainer")
  end
end

local frame

ns.addHook("init", function()
  if not frame then
    frame = ns.Act.newEventFrame("ammoseen", handlers)
    ns.Act.setEvents(frame, { "MERCHANT_SHOW", "MERCHANT_CLOSED", "TRAINER_SHOW", "TRAINER_CLOSED" }, true)
  end
end)
