local ADDON, ns = ...

-- Regel "Rezepte": Rezepte in Tasche, Bank oder Post des aktuellen Charakters.
-- Für den aktuellen Charakter (Rezept in den Taschen): bekannte Rezepte werden nicht gemeldet.
-- Für andere eigene Charaktere mit passendem Beruf: ein Hinweis, ehrlich mit dem Zusatz, dass GoalHub nicht weiß,
-- ob der andere Charakter es schon kennt.

local Compat = ns.Compat
local L = ns.L
local Treasures = ns.Treasures

local RULE = "recipes"

local RECIPE = Compat.num(Compat.resolve("Enum.ItemClass.Recipe")) or 9

-- Baut aus einer Spiel-Textvorlage wie "Erfordert %s (%d)" ein Suchmuster. nil, wenn es sie nicht gibt.
local function patternFromFormat(format)
  if type(format) ~= "string" then
    return nil
  end
  local escaped = string.gsub(format, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
  escaped = string.gsub(escaped, "%%%%s", "(.+)")
  escaped = string.gsub(escaped, "%%%%d", "(%%d+)")
  if not string.find(escaped, "(%d+)", 1, true) then
    return nil
  end
  return "^" .. escaped .. "$"
end

-- Geforderte Fertigkeit aus den Tooltip-Zeilen, nur wenn sie sich sicher lesen lässt (sonst nil).
-- Annahme, im Spiel prüfen: die Zeile entspricht der Globalen ITEM_MIN_SKILL ("Erfordert %s (%d)").
local function requiredSkill(lines)
  local pattern = patternFromFormat(_G.ITEM_MIN_SKILL)
  if not pattern then
    return nil
  end
  for _, line in ipairs(lines) do
    local a, b = string.match(line, pattern)
    local number = tonumber(b) or tonumber(a)
    if number then
      return number
    end
  end
  return nil
end

-- Geforderte Charakterstufe aus den Tooltip-Zeilen (Globale ITEM_MIN_LEVEL, "Benötigt Stufe %d"), nur wenn sie sich sicher lesen lässt, sonst nil.
-- Annahme, im Spiel prüfen: die Zeile entspricht ITEM_MIN_LEVEL.
local function requiredLevel(lines)
  local pattern = patternFromFormat(_G.ITEM_MIN_LEVEL)
  if not pattern then
    return nil
  end
  for _, line in ipairs(lines) do
    local number = tonumber(string.match(line, pattern))
    if number then
      return number
    end
  end
  return nil
end

local function isKnown(lines)
  local known = _G.ITEM_SPELL_KNOWN
  if type(known) ~= "string" then
    return false
  end
  for _, line in ipairs(lines) do
    if string.find(line, known, 1, true) then
      return true
    end
  end
  return false
end

local function professionOf(rec, name)
  for _, profession in ipairs(rec.professions or {}) do
    if profession.name == name then
      return profession
    end
  end
  return nil
end

-- Die Tooltip-Auslese eines Rezepts im Beutel ist teuer: je Taschenplatz und Gegenstand gemerkt, bis sich der Platz ändert
-- (anderer Gegenstand oder anderer Link = anderer Schlüssel). Nicht Gelesenes (nil) wird nie gemerkt.
local lineCache = {}
local redCache = {}
local lineCacheSize = 0

-- 0.11.1-f: Die gemerkten roten Zeilen hängen an Stufe und Berufsfertigkeit des Charakters: beides steht im Schlüssel (stamp), ändert es sich, wird neu gelesen
local function stampOf(me)
  local parts = { tostring(me.level) }
  for _, profession in ipairs(me.professions or {}) do
    parts[#parts + 1] = tostring(profession.name) .. "=" .. tostring(profession.rank)
  end
  return table.concat(parts, ",")
end

local function cachedLines(bag, slot, item, stamp)
  local key = tostring(bag) .. ":" .. tostring(slot) .. ":" .. tostring(item.id) .. ":" .. tostring(item.link) .. ":" .. tostring(stamp)
  local lines, reds = lineCache[key], redCache[key]
  if lines then
    return lines, reds or {}
  end
  lines, reds = Compat.tooltipLines(bag, slot)
  if lines then
    if lineCacheSize > 300 then
      lineCache, redCache, lineCacheSize = {}, {}, 0
    end
    lineCache[key] = lines
    redCache[key] = reds or {}
    lineCacheSize = lineCacheSize + 1
  end
  return lines, reds or {}
end

ns.addHook("language", function()
  lineCache, redCache, lineCacheSize = {}, {}, 0
end)

local function run(ctx)
  local me = ctx.me
  if not me then
    return {}, { unavailable = "reasonNoData" }
  end
  local finds, done = {}, {}
  local noTooltip = false
  local stamp = stampOf(me)
  ctx.eachItem(me, function(item, where)
    if done[item.id] then
      return
    end
    local details = Compat.itemDetails(item.id)
    if not details or details.classID ~= RECIPE then
      return
    end
    -- Annahme, im Spiel prüfen: das Spiel nennt in subType den (übersetzten) Berufsnamen des Rezepts,
    -- gleiche Client-Sprache wie beim Merken der Berufe vorausgesetzt
    local profession = details.subType
    if not profession or profession == "" then
      return
    end
    local mine = professionOf(me, profession)
    if mine then
      if where.container == "bags" then
        local lines, reds = cachedLines(where.bag, where.slot, item, stamp)
        if not lines then
          noTooltip = true
          return
        end
        if isKnown(lines) then
          done[item.id] = true -- schon bekannt: weitere Stapel nicht noch einmal lesen und nie als "lernbar" melden (0.11.1)
          return
        end
        done[item.id] = true
        local needed = requiredSkill(lines)
        local neededLevel = requiredLevel(lines)
        if needed and mine.rank and needed > mine.rank then
          finds[#finds + 1] = Treasures.newFind(RULE, item.id, item.link, where, {
            title = details.name, score = 35, tooltipLink = item.link, action = "keep",
            reason = string.format(L.recipeNotYet, needed, mine.rank, profession),
          })
        elseif neededLevel and type(me.level) == "number" and neededLevel > me.level then
          -- 0.11.1: "Benötigt Stufe N" mit höherer Stufe: noch nicht lernbar
          finds[#finds + 1] = Treasures.newFind(RULE, item.id, item.link, where, {
            title = details.name, score = 35, tooltipLink = item.link, action = "keep",
            reason = string.format(L.recipeNotYetLevel, neededLevel, me.level),
          })
        elseif reds and reds[1] then
          -- 0.11.1: das Spiel färbt eine nicht erfüllte Voraussetzung rot (z. B. Ruf): noch nicht lernbar
          finds[#finds + 1] = Treasures.newFind(RULE, item.id, item.link, where, {
            title = details.name, score = 35, tooltipLink = item.link, action = "keep",
            reason = string.format(L.recipeNotYetRed, reds[1]),
          })
        else
          finds[#finds + 1] = Treasures.newFind(RULE, item.id, item.link, where, {
            title = details.name, score = 65, tooltipLink = item.link, action = "learn", reason = string.format(L.recipeLearnable, profession),
          })
        end
      else
        -- Bank und Post: der Tooltip ist hier nicht lesbar, also ehrlich melden
        done[item.id] = true
        finds[#finds + 1] = Treasures.newFind(RULE, item.id, item.link, where, {
          title = details.name, score = 50, tooltipLink = item.link, action = "check", reason = string.format(L.recipeUnsure, profession),
        })
      end
      return
    end
    -- Anderer eigener Charakter mit diesem Beruf (gebundene Rezepte lassen sich nicht weitergeben)
    -- (Post-Anhänge sind handelbar; bei Taschen und Bank muss "ungebunden" sicher bekannt sein)
    if item.bound ~= false and where.container ~= "mail" then
      return
    end
    for _, other in ipairs(ctx.others) do
      -- Annahme, im Spiel prüfen: Weitergeben geht nur an Charaktere mit gleichem Realm und gleicher Fraktion
      if ctx.reachable(other.rec) and professionOf(other.rec, profession) then
        done[item.id] = true
        local who = other.rec.name or other.key
        finds[#finds + 1] = Treasures.newFind(RULE, item.id, item.link, where, {
          title = details.name, score = 50, tooltipLink = item.link, action = "send", owner = other.key, who = who, reason = string.format(L.recipeForOther, who, profession, who),
        })
        return
      end
    end
  end)
  if noTooltip and #finds == 0 then
    return finds, { unavailable = "reasonNoTooltip" }
  end
  return finds
end

Treasures.register({
  id = RULE,
  order = 30,
  titleKey = "ruleRecipesTitle",
  explainKey = "ruleRecipesExplain",
  run = run,
})
