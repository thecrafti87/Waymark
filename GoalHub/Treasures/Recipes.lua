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
local lineCacheSize = 0

local function cachedLines(bag, slot, item)
  local key = tostring(bag) .. ":" .. tostring(slot) .. ":" .. tostring(item.id) .. ":" .. tostring(item.link)
  local lines = lineCache[key]
  if lines then
    return lines
  end
  lines = Compat.tooltipLines(bag, slot)
  if lines then
    if lineCacheSize > 300 then
      lineCache, lineCacheSize = {}, 0
    end
    lineCache[key] = lines
    lineCacheSize = lineCacheSize + 1
  end
  return lines
end

ns.addHook("language", function()
  lineCache, lineCacheSize = {}, 0
end)

local function run(ctx)
  local me = ctx.me
  if not me then
    return {}, { unavailable = "reasonNoData" }
  end
  local finds, done = {}, {}
  local noTooltip = false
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
        local lines = cachedLines(where.bag, where.slot, item)
        if not lines then
          noTooltip = true
          return
        end
        if isKnown(lines) then
          return
        end
        done[item.id] = true
        local needed = requiredSkill(lines)
        if needed and mine.rank and needed > mine.rank then
          finds[#finds + 1] = Treasures.newFind(RULE, item.id, item.link, where, {
            title = details.name, score = 35, tooltipLink = item.link, action = "keep",
            reason = string.format(L.recipeNotYet, needed, mine.rank, profession),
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
