local ADDON, ns = ...

-- Regel "Bessere Ausrüstung": Gegenstände in Tasche oder Bank des aktuellen Charakters, die besser sind
-- als das Angelegte, und ungebundene, die ein anderer eigener Charakter besser gebrauchen kann.

local Compat = ns.Compat
local L = ns.L
local Treasures = ns.Treasures

local RULE = "gearUpgrade"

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

-- Annahme, im Spiel prüfen: Waffen-Schaden pro Sekunde steht in den Werten unter diesem Namen
local DPS_KEY = "ITEM_MOD_DAMAGE_PER_SECOND_SHORT"

local MIN_GAIN = 1.05 -- mindestens 5 % besser

local function linkOf(item)
  return item.link or ("item:" .. tostring(item.id))
end

-- Zeichen für "Pawn hat dazu nichts geliefert": dann gilt für diesen Vergleich die eigene Bewertung von GoalHub
local NOPAWN = {}

-- Bewertung eines Gegenstands. mode "weights": einfache Gewichtung der Rolle (Weights.lua); mode "pawn": Wert aus Pawn;
-- mode "ilvl": Gegenstandsstufe. nil, wenn sich der Gegenstand nicht bewerten lässt (Werte unbekannt: dann wird nichts verglichen)
local function measure(role, mode, details, link)
  if mode == "ilvl" then
    return details.itemLevel
  end
  if mode == "pawn" then
    local pawn = ns.Bridges and ns.Bridges.pawn()
    local value = pawn and pawn.value(link) or nil
    if value == nil then
      return NOPAWN
    end
    return value
  end
  -- Der Gegenstand ist geladen (details gibt es). Liefert das Spiel trotzdem keine Werte, gilt die Bewertung 0.
  -- (Ein noch nicht geladener Gegenstand wird schon vorher über Compat.itemDetails vorgemerkt.)
  local stats = Compat.itemStats(link) or {}
  local value = 0
  for key, weight in pairs(role.weights) do
    value = value + ns.Weights.statValue(stats, key) * weight -- bei Alias-Namen zählt der größte Wert, nie die Summe
  end
  if details.classID == WEAPON and role.weaponDps then
    value = value + (stats[DPS_KEY] or 0)
  end
  return value
end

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

-- Mindestgewinn gegenüber dem Angelegten
local LIGHT_ARMOR_GAIN = 1.15 -- Jäger: leichtere Rüstungsart als die höchste tragbare nur ab 15 % besser (Annahme, im Spiel prüfen)

-- Ist die Rüstungsart leichter als die höchste, die die Klasse auf dieser Stufe trägt? (ohne Schild, ohne freie Plätze)
local function isLighterArmor(details, classToken, level)
  return details.classID == ARMOR and not FREE_LOC[details.equipLoc] and details.subclassID ~= SHIELD
    and type(details.subclassID) == "number" and details.subclassID < heaviestArmor(classToken, level)
end

-- Vergleicht einen Gegenstand mit der Ausrüstung eines Charakters.
-- Liefert eine Antwort { slot, empty, worthless, gain, kind, value, ilvl, role, alts = { ... } } oder nil (kein Fund).
-- "alts" sind ALLE Plätze, in die der Gegenstand besser passt, der schwächste Platz zuerst; die Antwort selbst ist der erste (0.11.1: jeder
-- Platz soll nur einmal vergeben werden, darum kennt die Auswahl in run() die Alternativen, z. B. den zweiten Ringplatz).
-- Ist etwas nicht geladen, wird nicht verglichen. Hat das neue Stück Werte, aber keinen für die Rolle (Bewertung 0), wird es nicht empfohlen
-- (außer für einen leeren Platz). Hat es gar keine Werte (und das Angelegte auch keinen für die Rolle), zählt die Gegenstandsstufe, nie aber für
-- eine leichtere Rüstungsart.
local function compareMode(details, link, char, mode)
  local classToken, level, equipped = char.class, char.level, char.equipped
  if type(classToken) ~= "string" or type(level) ~= "number" or type(equipped) ~= "table" then
    return nil
  end
  if (details.minLevel or 0) > level then
    return nil
  end
  local slots = slotsFor(details, classToken, level)
  if not slots then
    return nil
  end
  -- Zweihandwaffe gegen Einhand + Nebenhand wird nicht verglichen (kein Fund), ebenso umgekehrt
  local mainHand = equipped[16] and Compat.itemDetails(equipped[16].id) or nil
  if equipped[16] and not mainHand then
    return nil
  end
  local mainIsTwoHand = mainHand and mainHand.equipLoc == "INVTYPE_2HWEAPON"
  if details.equipLoc == "INVTYPE_2HWEAPON" and equipped[17] then
    return nil
  end
  local role = ns.Weights.roleOf(char)
  local newValue = measure(role, mode, details, link)
  if newValue == NOPAWN then
    return NOPAWN
  end
  if not newValue then
    return nil
  end
  -- Hat das neue Stück überhaupt Werte? (Ein Stück mit Werten, die für die Rolle nichts bringen, ist "ohne passende Werte": nicht empfehlen.)
  local newStats = Compat.itemStats(link)
  local hasStats = type(newStats) == "table" and next(newStats) ~= nil
  -- "Einzigartig anlegbar": ein solches Stück lässt sich nicht noch einmal anlegen, wenn es schon an einem Platz der Gruppe steht
  local itemID = Compat.idFromLink(link)
  local unique = itemID ~= nil and Compat.itemUnique(itemID) == true
  if unique then
    for _, slot in ipairs(slots) do
      if equipped[slot] and equipped[slot].id == itemID then
        return nil
      end
    end
  end
  -- Schutz-Rollen: ein angelegter Schild wird nie durch eine Waffe ersetzt
  local protection = role and role.id == "protection"
  local entries = {}
  for _, slot in ipairs(slots) do
    local skip = false
    local current = equipped[slot]
    local currentDetails = current and ((slot == 16) and mainHand or Compat.itemDetails(current.id)) or nil
    if slot == 17 and mainIsTwoHand then
      skip = true -- Nebenhand ist mit einer Zweihandwaffe nicht nutzbar
    elseif slot == 16 and mainIsTwoHand and details.equipLoc ~= "INVTYPE_2HWEAPON" then
      skip = true -- Einhandwaffe gegen angelegte Zweihandwaffe: nicht vergleichen
    elseif slot == 17 and protection and details.classID == WEAPON and currentDetails
      and (currentDetails.subclassID == SHIELD or currentDetails.equipLoc == "INVTYPE_SHIELD") then
      skip = true
    end
    if not skip then
      if not current then
        entries[#entries + 1] = { slot = slot, old = 0, empty = true }
      else
        local old = currentDetails and measure(role, mode, currentDetails, linkOf(current)) or nil
        if old == NOPAWN then
          return NOPAWN
        end
        if not old then
          return nil -- ohne Vergleichswert lieber kein Fund
        end
        entries[#entries + 1] = { slot = slot, old = old, empty = false, oldIlvl = currentDetails and currentDetails.itemLevel or nil }
      end
    end
  end
  if #entries == 0 then
    return nil
  end
  -- Schwächster Platz zuerst, bei Gleichstand der niedrigere Platz
  table.sort(entries, function(a, b)
    if a.old ~= b.old then
      return a.old < b.old
    end
    return a.slot < b.slot
  end)
  if mode == "pawn" and not entries[1].empty and entries[1].old <= 0 then
    return NOPAWN -- ohne brauchbaren Vergleichswert von Pawn gilt die eigene Bewertung von GoalHub
  end
  -- Die Rüstungsart-Regel gilt immer (0.11.1): eine leichtere Art als die höchste tragbare (z. B. Stoff statt Kette) gewinnt nie bei Wert 0 gegen 0
  -- und sonst nur bei deutlich mehr (gilt nur für Rollen, bei denen schwere Rüstung zählt; Heiler und Zauberer wechseln frei)
  local lighter = role and role.heavyArmor and isLighterArmor(details, classToken, level)
  local alts = {}
  for _, entry in ipairs(entries) do
    local base = { slot = entry.slot, kind = mode, value = newValue, ilvl = details.itemLevel or 0, role = role and role.nameKey or nil }
    if entry.empty then
      -- Ein leerer Platz wird immer gemeldet, auch bei Bewertung 0
      base.empty = true
      alts[#alts + 1] = base
    elseif mode == "weights" and entry.old <= 0 then
      if newValue > 0 then
        -- Das Angelegte bringt dieser Rolle nichts, das neue schon: ohne Prozentangabe, die 15-%-Regel gilt hier nicht (außer eine leichtere Rüstungsart)
        if not lighter then
          base.worthless = true
          alts[#alts + 1] = base
        end
      elseif not hasStats and not lighter and (details.itemLevel or 0) > 0 and (entry.oldIlvl or 0) > 0
        and details.itemLevel >= entry.oldIlvl * MIN_GAIN then
        -- Beide ohne Wert für die Rolle und das neue Stück ganz ohne Werte: es zählt die Gegenstandsstufe (nie bei einer leichteren Rüstungsart)
        base.kind = "ilvl"
        base.value = details.itemLevel
        base.gain = (details.itemLevel - entry.oldIlvl) / entry.oldIlvl
        alts[#alts + 1] = base
      end
      -- Das neue Stück hat Werte, aber keinen für die Rolle (Bewertung 0): nicht empfehlen (0.11.1)
    elseif newValue > 0 and entry.old > 0 and not (lighter and mode == "ilvl") then
      local needed = lighter and LIGHT_ARMOR_GAIN or MIN_GAIN
      if newValue >= entry.old * needed then
        base.gain = (newValue - entry.old) / entry.old
        alts[#alts + 1] = base
      end
    end
  end
  if #alts == 0 then
    return nil
  end
  local result = alts[1]
  result.alts = alts
  return result
end

-- Der Vergleich. Ist Pawn eingeschaltet und geladen, zählt dessen Wert; liefert es für eines der beiden Stücke nichts,
-- gilt für diesen Vergleich die eigene Bewertung von GoalHub.
local function compare(details, link, char)
  local startMode = ns.Weights.roleOf(char) and "weights" or "ilvl"
  -- Pawn gilt nur für den aktuellen Charakter (seine Skala); für andere gilt deren Rolle in der Gewichtung von GoalHub
  local isMe = ns.db and char == ns.db.chars[ns.charKey() or ""]
  if isMe and ns.db.settings.usePawn and ns.Bridges and ns.Bridges.pawn() then
    local result = compareMode(details, link, char, "pawn")
    if result ~= NOPAWN then
      return result
    end
  end
  return compareMode(details, link, char, startMode)
end

local function kindText(result)
  if result.kind == "weights" and result.role then
    return string.format(L.gearKindRole, L[result.role])
  elseif result.kind == "pawn" then
    return L.gearKindPawn
  end
  return L.gearKindIlvl
end

-- Der Klassenname, wie ihn das Spiel in der Sprache des Clients nennt (Gegenstück zu Hub.className, das erst später geladen wird)
local function className(token)
  local names = _G.LOCALIZED_CLASS_NAMES_MALE
  if type(token) == "string" and type(names) == "table" and type(names[token]) == "string" then
    return names[token]
  end
  return L.gearClassFallback
end

local function reasonFor(candidate, ownClass)
  local result = candidate.result
  local slotName = L[SLOT_KEYS[result.slot]]
  local text
  if candidate.who then
    if result.empty then
      text = string.format(L.gearSendEmpty, candidate.who, slotName)
    elseif result.worthless then
      text = string.format(L.gearSendWorthless, candidate.who, slotName, className(candidate.otherClass)) -- 0.11.1-f: die Klasse des anderen Charakters, nicht die eigene
    else
      text = string.format(L.gearSendBetter, candidate.who, slotName, math.floor(result.gain * 100))
    end
  elseif result.empty then
    text = string.format(L.gearEmpty, slotName)
  elseif result.worthless then
    text = string.format(L.gearWorthless, slotName, className(ownClass))
  else
    text = string.format(L.gearBetter, slotName, math.floor(result.gain * 100))
  end
  return text .. " " .. kindText(result)
end

local function scoreFor(result, forOther)
  if result.empty then
    return forOther and 60 or 80
  elseif result.worthless then
    return forOther and 60 or 70
  elseif forOther then
    return 50 + math.min(20, math.floor(result.gain * 20))
  end
  return 60 + math.min(25, math.floor(result.gain * 25))
end

local function run(ctx)
  local me = ctx.me
  if not me then
    return {}, { unavailable = "reasonNoData" }
  end
  if type(me.equipped) ~= "table" or type(me.class) ~= "string" or type(me.level) ~= "number" then
    return {}, { unavailable = "reasonGearUnknown" }
  end
  local candidates, done = {}, {}
  ctx.eachItem(me, function(item, where)
    if where.container == "mail" or done[item.id] then
      return
    end
    local details = Compat.itemDetails(item.id)
    if not details then
      return
    end
    done[item.id] = true
    local link = linkOf(item)
    local mine = compare(details, link, me)
    if mine then
      ctx.shared.upgrades[item.id] = true
      candidates[#candidates + 1] = { item = item, details = details, where = where, result = mine,
        owner = "me", score = scoreFor(mine, false) }
      return
    end
    -- Für andere eigene Charaktere: nur Ungebundenes (bound == false), nie Gebundenes oder Unbekanntes
    if item.bound ~= false then
      return
    end
    local best
    for _, other in ipairs(ctx.others) do
      local result = ctx.reachable(other.rec) and compare(details, link, other.rec) or nil
      if result then
        local score = scoreFor(result, true)
        if not best or score > best.score then
          best = { score = score, result = result, other = other }
        end
      end
    end
    if best then
      ctx.shared.upgrades[item.id] = true
      candidates[#candidates + 1] = { item = item, details = details, where = where, result = best.result,
        owner = best.other.key, who = best.other.rec.name or best.other.key, otherClass = best.other.rec.class, score = best.score }
    end
  end)
  -- Je Platz nur das beste Stück (Doppelplätze: höchstens zwei): erst Wert, dann Bewertung, dann Gegenstandsstufe
  table.sort(candidates, function(a, b)
    if a.score ~= b.score then
      return a.score > b.score
    end
    if a.result.value ~= b.result.value then
      return a.result.value > b.result.value
    end
    return a.result.ilvl > b.result.ilvl
  end)
  local finds, taken, twoHanded = {}, {}, {}
  for _, candidate in ipairs(candidates) do
    -- Jeder Platz wird je Charakter nur einmal vergeben (0.11.1): das nächstbeste noch freie Platzangebot dieses Stücks nehmen
    local chosen
    for _, alt in ipairs(candidate.result.alts or { candidate.result }) do
      if not taken[candidate.owner .. ":" .. alt.slot] then
        chosen = alt
        break
      end
    end
    if chosen then
      taken[candidate.owner .. ":" .. chosen.slot] = true
      candidate.result = chosen
      candidate.score = scoreFor(chosen, candidate.owner ~= "me")
      if candidate.details.equipLoc == "INVTYPE_2HWEAPON" and chosen.slot == 16 then
        twoHanded[candidate.owner] = true
      end
      finds[#finds + 1] = Treasures.newFind(RULE, candidate.item.id, candidate.item.link, candidate.where, {
        title = candidate.details.name, score = candidate.score, reason = reasonFor(candidate, me.class),
        tooltipLink = candidate.item.link,
        slot = chosen.slot, forMe = (candidate.owner == "me"),
        action = (candidate.owner == "me") and "equip" or "send",
        owner = (candidate.owner ~= "me") and candidate.owner or nil, who = candidate.who,
      })
    end
  end
  -- 0.11.1-f: Wird für einen Charakter eine Zweihandwaffe empfohlen, bekommt er keine Nebenhand-Empfehlung (mit Zweihandwaffe nicht nutzbar)
  local kept = {}
  for _, find in ipairs(finds) do
    local owner = find.owner or "me"
    if not (find.slot == 17 and twoHanded[owner]) then
      kept[#kept + 1] = find
    end
  end
  return kept
end

-- Fürs Tooltip (Tooltip.lua): dieselbe Bewertung wie in "Schätze" für einen beliebigen Gegenstand-Link.
-- Liefert { mine = "Platzname" } (besser für den aktuellen Charakter), { other = "Name", slot = "Platzname" }
-- (besser für einen anderen erreichbaren Charakter) oder nil.
function Treasures.gearVerdict(link)
  if type(link) ~= "string" or ns.inCombat() then
    return nil
  end
  local ctx = Treasures.context()
  local me = ctx.me
  if type(me) ~= "table" then
    return nil
  end
  local details = Compat.itemDetails(link)
  if not details then
    return nil
  end
  local mine = compare(details, link, me)
  if mine then
    return { mine = L[SLOT_KEYS[mine.slot]] }
  end
  for _, other in ipairs(ctx.others) do
    local result = ctx.reachable(other.rec) and compare(details, link, other.rec) or nil
    if result then
      return { other = other.rec.name or other.key, slot = L[SLOT_KEYS[result.slot]] }
    end
  end
  return nil
end

Treasures.register({
  id = RULE,
  order = 20,
  titleKey = "ruleGearTitle",
  explainKey = "ruleGearExplain",
  run = run,
})
