local ADDON, ns = ...

-- Gewichtungen für "Bessere Ausrüstung": je Klasse eine oder mehrere Rollen mit einfachen Gewichten je Wert.
--
-- EHRLICH GESAGT: Das sind EIGENE, EINFACHE FAUSTWERTE. Sie sind keine Berechnung nach Spielmechanik, nicht aus anderen
-- Addons oder von Webseiten übernommen und nicht geprüft. Sie sind nur gut genug, um zu sagen "dieses Stück sieht für diese
-- Aufgabe besser aus". Annahme, im Spiel prüfen: die Namen der Werte (ITEM_MOD_..._SHORT), die das Spiel liefert.
-- Die Daten stehen hier als Tabellen, damit sie leicht zu ändern sind; die Regeln stehen in GearUpgrade.lua.

local Weights = {}
ns.Weights = Weights

local AGI, STR, INT, SPI, STA = "ITEM_MOD_AGILITY_SHORT", "ITEM_MOD_STRENGTH_SHORT", "ITEM_MOD_INTELLECT_SHORT", "ITEM_MOD_SPIRIT_SHORT", "ITEM_MOD_STAMINA_SHORT"
local AP, RAP, FAP = "ITEM_MOD_ATTACK_POWER_SHORT", "ITEM_MOD_RANGED_ATTACK_POWER_SHORT", "ITEM_MOD_FERAL_ATTACK_POWER_SHORT"
local SP, SDMG, HEAL = "ITEM_MOD_SPELL_POWER_SHORT", "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", "ITEM_MOD_HEALING_DONE_SHORT"
local MP5 = "ITEM_MOD_MANA_REGENERATION_SHORT"
local CRIT, HIT = "ITEM_MOD_CRIT_RATING_SHORT", "ITEM_MOD_HIT_RATING_SHORT"
local DEF, DODGE, PARRY, BLOCK = "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT", "ITEM_MOD_DODGE_RATING_SHORT", "ITEM_MOD_PARRY_RATING_SHORT", "ITEM_MOD_BLOCK_VALUE_SHORT"

-- Mögliche Namen desselben Werts (das Spiel nennt manche Werte je Fassung anders). Gezählt wird der GRÖSSTE vorhandene Wert
-- der Gruppe, nie die Summe. Annahme, im Spiel prüfen: welcher Name in Forever gilt (die Diagnose sammelt die Namen).
Weights.aliases = {
  [HEAL] = { "ITEM_MOD_HEALING_DONE_SHORT", "ITEM_MOD_SPELL_HEALING_DONE_SHORT" },
  [MP5] = { "ITEM_MOD_MANA_REGENERATION_SHORT", "ITEM_MOD_POWER_REGEN0_SHORT" },
  [SDMG] = { "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT" },
}

-- Der Wert eines Gewichts-Schlüssels in einer Werte-Tabelle (größter Wert der Alias-Gruppe)
function Weights.statValue(stats, key)
  local names = Weights.aliases[key]
  if not names then
    return stats[key] or 0
  end
  local best = 0
  for _, name in ipairs(names) do
    local value = stats[name]
    if type(value) == "number" and value > best then
      best = value
    end
  end
  return best
end

-- Wiederverwendete Gewichtssätze
local MELEE = { [STR] = 1.0, [AGI] = 0.5, [AP] = 0.45, [STA] = 0.3, [CRIT] = 0.6, [HIT] = 0.6 }
local TANK = { [STA] = 1.0, [DEF] = 1.2, [DODGE] = 0.9, [PARRY] = 0.9, [BLOCK] = 0.4, [STR] = 0.3, [AGI] = 0.4 }
local HEALER = { [INT] = 1.0, [HEAL] = 0.8, [SP] = 0.8, [SPI] = 0.4, [MP5] = 1.4, [STA] = 0.3 }
local CASTER = { [INT] = 1.0, [SDMG] = 0.8, [SP] = 0.8, [CRIT] = 0.6, [HIT] = 0.7, [STA] = 0.3, [SPI] = 0.15 }

-- Rollen je Klasse. id: Kennung (wird je Charakter gespeichert), nameKey: Schlüssel in Locale.lua, weights: Gewicht je Wert,
-- weaponDps: zählt der Waffenschaden mit? heavyArmor: zählt schwere Rüstung (dann braucht eine leichtere Art 15 % mehr; für Heilung
-- und Zauberschaden entfällt die Regel). Die erste Rolle ist die Vorgabe.
Weights.roles = {
  WARRIOR = {
    { id = "damage", nameKey = "roleDamage", weights = MELEE, weaponDps = true, heavyArmor = true },
    { id = "protection", nameKey = "roleProtection", weights = TANK, weaponDps = false, heavyArmor = true },
  },
  PALADIN = {
    { id = "healing", nameKey = "roleHealing", weights = HEALER, weaponDps = false },
    { id = "protection", nameKey = "roleProtection", weights = TANK, weaponDps = false, heavyArmor = true },
    { id = "damage", nameKey = "roleDamage", weights = MELEE, weaponDps = true, heavyArmor = true },
  },
  HUNTER = {
    { id = "damage", nameKey = "roleDamage", weaponDps = true, heavyArmor = true,
      weights = { [AGI] = 1.0, [AP] = 0.45, [RAP] = 0.45, [STA] = 0.4, [INT] = 0.15, [STR] = 0.1, [CRIT] = 0.6, [HIT] = 0.6 } },
  },
  ROGUE = {
    { id = "damage", nameKey = "roleDamage", weaponDps = true, heavyArmor = true,
      weights = { [AGI] = 1.0, [STR] = 0.5, [AP] = 0.45, [STA] = 0.3, [CRIT] = 0.6, [HIT] = 0.7 } },
  },
  PRIEST = {
    { id = "healing", nameKey = "roleHealing", weights = HEALER, weaponDps = false },
    { id = "damage", nameKey = "roleDamage", weights = CASTER, weaponDps = false },
  },
  SHAMAN = {
    { id = "healing", nameKey = "roleHealing", weights = HEALER, weaponDps = false },
    { id = "spell", nameKey = "roleSpell", weights = CASTER, weaponDps = false },
    { id = "melee", nameKey = "roleMelee", weaponDps = true, heavyArmor = true,
      weights = { [STR] = 0.6, [AGI] = 0.8, [AP] = 0.45, [STA] = 0.3, [INT] = 0.2, [CRIT] = 0.6, [HIT] = 0.6 } },
  },
  MAGE = {
    { id = "spell", nameKey = "roleSpell", weights = CASTER, weaponDps = false },
  },
  WARLOCK = {
    { id = "spell", nameKey = "roleSpell", weights = CASTER, weaponDps = false },
  },
  DRUID = {
    { id = "healing", nameKey = "roleHealing", weights = HEALER, weaponDps = false },
    { id = "spell", nameKey = "roleSpell", weights = CASTER, weaponDps = false },
    { id = "cat", nameKey = "roleCat", weaponDps = false, heavyArmor = true,
      weights = { [AGI] = 1.0, [STR] = 0.7, [FAP] = 0.4, [AP] = 0.4, [STA] = 0.3, [CRIT] = 0.6, [HIT] = 0.6 } },
    { id = "bear", nameKey = "roleBear", weaponDps = false, heavyArmor = true,
      weights = { [STA] = 1.0, [AGI] = 0.8, [STR] = 0.3, [DEF] = 0.9, [DODGE] = 0.9, [FAP] = 0.2 } },
  },
}

-- Die Rollen einer Klasse (leere Liste bei einer unbekannten Klasse)
function Weights.rolesOf(classToken)
  return Weights.roles[classToken] or {}
end

-- Die Rolle eines Charakters: die gespeicherte, wenn sie zur Klasse passt, sonst die erste der Klasse. nil bei unbekannter Klasse.
function Weights.roleOf(rec)
  if type(rec) ~= "table" then
    return nil
  end
  local roles = Weights.rolesOf(rec.class)
  for _, role in ipairs(roles) do
    if role.id == rec.role then
      return role
    end
  end
  return roles[1]
end

-- Die nächste Rolle der Klasse nach der aktuellen (reihum)
function Weights.nextRole(rec)
  local roles = Weights.rolesOf(rec.class)
  local current = Weights.roleOf(rec)
  for i, role in ipairs(roles) do
    if role == current then
      return roles[(i % #roles) + 1]
    end
  end
  return roles[1]
end
