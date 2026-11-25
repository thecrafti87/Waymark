local ADDON, ns = ...

-- Gear (0.14.0): gemeinsame Hilfe zu Ausrüstung. Hier liegen die Tabellen, welche Klasse welche Rüstung und Waffen trägt, welcher
-- Gegenstandstyp in welchen Platz passt und wie die Plätze heißen. Die Regel "Bessere Ausrüstung" (Treasures/GearUpgrade.lua) und der
-- Ausrüstungsplaner (GearSet.lua, GearPlanner.lua) benutzen dieselben Tabellen, damit sie nie auseinanderlaufen.
-- Alle Arten und Klassen sind Annahmen aus Classic-Wissen (im Spiel prüfen), siehe die Hinweise an den Tabellen.

local Compat = ns.Compat

local function enum(path, default)
  return Compat.num(Compat.resolve(path)) or default
end

-- Gegenstandsarten über Zahlen (nicht über übersetzte Namen).
-- Annahme, im Spiel prüfen: Enum.ItemClass / ItemArmorSubclass / ItemWeaponSubclass gibt es, sonst gelten die bekannten Zahlen.
local ARMOR = enum("Enum.ItemClass.Armor", 4)
local WEAPON = enum("Enum.ItemClass.Weapon", 2)
local CLOTH = enum("Enum.ItemArmorSubclass.Cloth", 1)
local LEATHER = enum("Enum.ItemArmorSubclass.Leather", 2)
local MAIL = enum("Enum.ItemArmorSubclass.Mail", 3)
local PLATE = enum("Enum.ItemArmorSubclass.Plate", 4)
local SHIELD = enum("Enum.ItemArmorSubclass.Shield", 6)

local WS = {
  Axe1H = enum("Enum.ItemWeaponSubclass.Axe1H", 0),
  Axe2H = enum("Enum.ItemWeaponSubclass.Axe2H", 1),
  Bows = enum("Enum.ItemWeaponSubclass.Bows", 2),
  Guns = enum("Enum.ItemWeaponSubclass.Guns", 3),
  Mace1H = enum("Enum.ItemWeaponSubclass.Mace1H", 4),
  Mace2H = enum("Enum.ItemWeaponSubclass.Mace2H", 5),
  Polearm = enum("Enum.ItemWeaponSubclass.Polearm", 6),
  Sword1H = enum("Enum.ItemWeaponSubclass.Sword1H", 7),
  Sword2H = enum("Enum.ItemWeaponSubclass.Sword2H", 8),
  Staff = enum("Enum.ItemWeaponSubclass.Staff", 10),
  Unarmed = enum("Enum.ItemWeaponSubclass.Unarmed", 13),
  Dagger = enum("Enum.ItemWeaponSubclass.Dagger", 15),
  Thrown = enum("Enum.ItemWeaponSubclass.Thrown", 16),
  Crossbow = enum("Enum.ItemWeaponSubclass.Crossbow", 18),
  Wand = enum("Enum.ItemWeaponSubclass.Wand", 19),
}

-- Annahme, im Spiel prüfen: Welche Klasse trägt was, ab welcher Stufe (aus Classic-Wissen, kein Abgleich mit dem Spiel).
-- Rüstungsart -> ab welcher Stufe. Fehlt eine Art, trägt die Klasse sie nicht.
local ARMOR_BY_CLASS = {
  WARRIOR = { [CLOTH] = 1, [LEATHER] = 1, [MAIL] = 1, [PLATE] = 40, [SHIELD] = 1 },
  PALADIN = { [CLOTH] = 1, [LEATHER] = 1, [MAIL] = 1, [PLATE] = 40, [SHIELD] = 1 },
  HUNTER = { [CLOTH] = 1, [LEATHER] = 1, [MAIL] = 40 },
  SHAMAN = { [CLOTH] = 1, [LEATHER] = 1, [MAIL] = 40, [SHIELD] = 1 },
  ROGUE = { [CLOTH] = 1, [LEATHER] = 1 },
  DRUID = { [CLOTH] = 1, [LEATHER] = 1 },
  PRIEST = { [CLOTH] = 1 },
  MAGE = { [CLOTH] = 1 },
  WARLOCK = { [CLOTH] = 1 },
}

-- Waffenarten je Klasse (Annahme, im Spiel prüfen)
local function set(...)
  local out = {}
  for _, value in ipairs({ ... }) do
    out[value] = true
  end
  return out
end

local WEAPONS_BY_CLASS = {
  WARRIOR = set(WS.Axe1H, WS.Axe2H, WS.Bows, WS.Guns, WS.Mace1H, WS.Mace2H, WS.Polearm, WS.Sword1H, WS.Sword2H,
    WS.Staff, WS.Unarmed, WS.Dagger, WS.Thrown, WS.Crossbow),
  PALADIN = set(WS.Axe1H, WS.Axe2H, WS.Mace1H, WS.Mace2H, WS.Polearm, WS.Sword1H, WS.Sword2H),
  HUNTER = set(WS.Axe1H, WS.Axe2H, WS.Bows, WS.Guns, WS.Polearm, WS.Sword1H, WS.Sword2H, WS.Staff, WS.Unarmed,
    WS.Dagger, WS.Thrown, WS.Crossbow),
  ROGUE = set(WS.Mace1H, WS.Sword1H, WS.Unarmed, WS.Dagger, WS.Thrown, WS.Bows, WS.Guns, WS.Crossbow),
  PRIEST = set(WS.Mace1H, WS.Staff, WS.Dagger, WS.Wand),
  SHAMAN = set(WS.Axe1H, WS.Axe2H, WS.Mace1H, WS.Mace2H, WS.Staff, WS.Unarmed, WS.Dagger),
  MAGE = set(WS.Sword1H, WS.Staff, WS.Dagger, WS.Wand),
  WARLOCK = set(WS.Sword1H, WS.Staff, WS.Dagger, WS.Wand),
  DRUID = set(WS.Mace1H, WS.Mace2H, WS.Polearm, WS.Staff, WS.Unarmed, WS.Dagger),
}

-- Wer zwei Einhandwaffen führen kann, ab welcher Stufe (Annahme, im Spiel prüfen, aus Classic-Wissen):
-- Schurke ab 10, Krieger und Jäger ab 20, Schamane nicht (das kommt in Classic erst über ein Talent)
local DUAL_WIELD_FROM = { ROGUE = 10, WARRIOR = 20, HUNTER = 20 }

-- Plätze je Ausrüstungsart. Hemd und Wappenrock fehlen absichtlich.
local LOC_SLOTS = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 },
  INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 },
  INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 },
  INVTYPE_WEAPON = { 16, 17 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 },
  INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 }, INVTYPE_HOLDABLE = { 17 },
  INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 },
}

-- Diese Arten trägt jede Klasse (Schmuck, Ringe, Hals, Umhang, Nebenhand-Gegenstände)
local FREE_LOC = {
  INVTYPE_NECK = true, INVTYPE_FINGER = true, INVTYPE_TRINKET = true, INVTYPE_CLOAK = true, INVTYPE_HOLDABLE = true,
}

-- Namen der Plätze (Schlüssel in Locale.lua)
local SLOT_KEYS = {
  [1] = "slotHead", [2] = "slotNeck", [3] = "slotShoulder", [5] = "slotChest", [6] = "slotWaist", [7] = "slotLegs",
  [8] = "slotFeet", [9] = "slotWrist", [10] = "slotHands", [11] = "slotFinger", [12] = "slotFinger",
  [13] = "slotTrinket", [14] = "slotTrinket", [15] = "slotBack", [16] = "slotMainHand", [17] = "slotOffHand",
  [18] = "slotRanged",
}

-- Die höchste Rüstungsart, die die Klasse auf dieser Stufe trägt (ohne Schild)
local function heaviestArmor(classToken, level)
  local best = 0
  for armorType, from in pairs(ARMOR_BY_CLASS[classToken] or {}) do
    if armorType ~= SHIELD and level >= from and armorType > best then
      best = armorType
    end
  end
  return best
end

-- Plätze, in die der Gegenstand für diese Klasse und Stufe passt (oder nil, wenn nicht tragbar/unbekannt)
local function slotsFor(details, classToken, level)
  local loc = details.equipLoc
  local slots = loc and LOC_SLOTS[loc]
  if not slots then
    return nil
  end
  if details.classID == ARMOR then
    if not FREE_LOC[loc] then
      local from = ARMOR_BY_CLASS[classToken] and ARMOR_BY_CLASS[classToken][details.subclassID]
      if not from or level < from then
        return nil
      end
    end
  elseif details.classID == WEAPON then
    local allowed = WEAPONS_BY_CLASS[classToken]
    if not allowed or not allowed[details.subclassID] then
      return nil
    end
  else
    return nil
  end
  local dualFrom = DUAL_WIELD_FROM[classToken]
  if (loc == "INVTYPE_WEAPON" or loc == "INVTYPE_WEAPONOFFHAND") and not (dualFrom and level >= dualFrom) then
    if loc == "INVTYPE_WEAPONOFFHAND" then
      return nil
    end
    return { 16 }
  end
  if loc == "INVTYPE_SHIELD" and details.subclassID ~= SHIELD then
    return nil
  end
  return slots
end


-- Hemd und Wappenrock (0.14.0): kennt nur der Ausrüstungsplaner (die Regel "Bessere Ausrüstung" lässt sie absichtlich aus)
SLOT_KEYS[4] = "slotShirt"
SLOT_KEYS[19] = "slotTabard"

-- Platzpaare, deren zwei Plätze untereinander tauschbar sind: Ringe und Schmuck
local PAIR = { [11] = { 11, 12 }, [12] = { 11, 12 }, [13] = { 13, 14 }, [14] = { 13, 14 } }

-- Reihenfolge der Plätze im Planer: links, rechts, unten (wie im Charakterfenster des Spiels)
local LEFT_SLOTS = { 1, 2, 3, 15, 5, 4, 19, 9 }
local RIGHT_SLOTS = { 10, 6, 7, 8, 11, 12, 13, 14 }
local BOTTOM_SLOTS = { 16, 17, 18 }
local ALL_SLOTS = { 1, 2, 3, 15, 5, 4, 19, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }

-- Reliktplätze: Buchband, Götzenbild, Totem (Annahme, im Spiel prüfen: Unterart 7, 8, 9 der Rüstung, nur Paladin, Druide, Schamane)
local RELIC_BY_CLASS = { PALADIN = 7, DRUID = 8, SHAMAN = 9 }

local function contains(list, value)
  for _, entry in ipairs(list or {}) do
    if entry == value then
      return true
    end
  end
  return false
end

-- Die Plätze, an die diese Art von Gegenstand grundsätzlich gehört (ohne Klasse): Hemd, Wappenrock und Relikte kennt LOC_SLOTS nicht
local function locSlots(loc)
  if loc == "INVTYPE_BODY" then
    return { 4 }
  elseif loc == "INVTYPE_TABARD" then
    return { 19 }
  elseif loc == "INVTYPE_RELIC" then
    return { 18 }
  end
  return LOC_SLOTS[loc or ""]
end

local Gear = {
  ARMOR = ARMOR, WEAPON = WEAPON, SHIELD = SHIELD, CLOTH = CLOTH, LEATHER = LEATHER, MAIL = MAIL, PLATE = PLATE, WS = WS,
  ARMOR_BY_CLASS = ARMOR_BY_CLASS, WEAPONS_BY_CLASS = WEAPONS_BY_CLASS, DUAL_WIELD_FROM = DUAL_WIELD_FROM,
  LOC_SLOTS = LOC_SLOTS, FREE_LOC = FREE_LOC, SLOT_KEYS = SLOT_KEYS, PAIR = PAIR,
  LEFT_SLOTS = LEFT_SLOTS, RIGHT_SLOTS = RIGHT_SLOTS, BOTTOM_SLOTS = BOTTOM_SLOTS, ALL_SLOTS = ALL_SLOTS,
  heaviestArmor = heaviestArmor, slotsFor = slotsFor,
}
ns.Gear = Gear

-- Der Name eines Platzes in der Sprache des Clients (aus Locale.lua); Nummern, die es nicht gibt, ergeben eine neutrale Zahl
function Gear.slotName(slot)
  local key = SLOT_KEYS[slot]
  return key and ns.L[key] or tostring(slot)
end

function Gear.isSlot(slot)
  return type(slot) == "number" and slot == math.floor(slot) and SLOT_KEYS[slot] ~= nil
end

function Gear.isTwoHand(details)
  return type(details) == "table" and details.equipLoc == "INVTYPE_2HWEAPON"
end

-- Passt dieser Gegenstand an diesen Platz, für diese Klasse? Für den Planer: Man plant voraus, darum zählt die Stufe nicht (Plattenrüstung
-- ist für einen Krieger auch mit Stufe 20 "tragbar"), und die Stufe des Gegenstands wird nicht geprüft.
-- Liefert true; oder false und einen Grund-Schlüssel ("gearErrNotEquip" kein Ausrüstungsgegenstand, "gearErrSlot" falscher Platz, "gearErrClass" die
-- Klasse kann ihn nicht tragen, "gearErrDual" zwei Einhandwaffen kann die Klasse nicht führen); oder nil und "pending", wenn der Gegenstand
-- noch nicht geladen ist (dann steht noch nichts fest). Ist die Klasse unbekannt, prüft nur der Platz.
function Gear.fits(details, slot, classToken)
  if type(details) ~= "table" then
    return nil, "pending"
  end
  local loc = details.equipLoc
  local byLoc = locSlots(loc)
  if not byLoc then
    return false, "gearErrNotEquip"
  end
  if not contains(byLoc, slot) then
    return false, "gearErrSlot"
  end
  if loc == "INVTYPE_BODY" or loc == "INVTYPE_TABARD" then
    return true
  end
  if loc == "INVTYPE_RELIC" then
    local wanted = RELIC_BY_CLASS[classToken or ""]
    if type(classToken) == "string" and (not wanted or (type(details.subclassID) == "number" and details.subclassID ~= wanted)) then
      return false, "gearErrClass"
    end
    return true
  end
  if type(classToken) ~= "string" or not ARMOR_BY_CLASS[classToken] then
    return true -- Klasse unbekannt: nur der Platz zählt
  end
  local allowed = slotsFor(details, classToken, 100)
  if not allowed then
    -- Eine Waffe nur für die Nebenhand: kann die Klasse die Waffenart führen, fehlt ihr nur die Beidhändigkeit
    local weapons = WEAPONS_BY_CLASS[classToken]
    if details.equipLoc == "INVTYPE_WEAPONOFFHAND" and details.classID == WEAPON and weapons and weapons[details.subclassID] then
      return false, "gearErrDual"
    end
    return false, "gearErrClass"
  end
  if not contains(allowed, slot) then
    return false, "gearErrDual"
  end
  return true
end

-- Alle Plätze, an die der Gegenstand für diese Klasse passt (leere Liste, wenn keiner; nil, wenn er nicht geladen ist), der erste zuerst
function Gear.candidateSlots(details, classToken)
  if type(details) ~= "table" then
    return nil
  end
  local out = {}
  for _, slot in ipairs(locSlots(details.equipLoc) or {}) do
    if Gear.fits(details, slot, classToken) == true then
      out[#out + 1] = slot
    end
  end
  return out
end
