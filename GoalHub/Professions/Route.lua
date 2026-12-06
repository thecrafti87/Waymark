local ADDON, ns = ...

-- Skillrouten: wo und womit der Charakter seinen Beruf jetzt am besten steigert (Kürschnerei, Lederverarbeitung, Kochen, Angeln).
-- Reine Logik über Data/ProfessionRoutes.lua: liefert Schlüssel und Werte, keine Sätze. Die Oberfläche bildet die Texte aus Mustern.
-- Im Kampf liest sie nichts (ns.inCombat). Daten mit sicher = false sind Annahmen; die Antwort sagt das in "assumed".

local Route = {}
ns.ProfessionRoute = Route

local LEVEL_SLACK = 5 -- Gebiete, deren Stufenbereich mehr als so viele Stufen über dem Charakter beginnt, gelten als zu hoch
local MAX_RANK = 300
local SOON = 10 -- so viele Punkte vor einer Trainergrenze kommt der Hinweis "bald"
local MAX_ALTS = 2

local function data()
  return ns.ProfessionRouteData
end

-- Beruf-Schlüssel ("fishing" ...) aus Schlüssel, Fertigkeitsnummer oder Namen (deutsch oder englisch)
function Route.keyOf(what)
  local professions = data().professions
  if type(what) == "string" and professions[what] then
    return what
  end
  for key, p in pairs(professions) do
    if what == p.skill then
      return key
    end
    if type(what) == "string" then
      local lower = string.lower(what)
      if lower == string.lower(p.de) or lower == string.lower(p.en) then
        return key
      end
      for _, alias in ipairs(p.alias or {}) do
        if lower == string.lower(alias) then
          return key
        end
      end
    end
  end
  return nil
end

local function factionOf(value)
  if type(value) ~= "string" then
    return nil
  end
  local lower = string.lower(value)
  if lower == "a" or lower == "alliance" then
    return "A"
  elseif lower == "h" or lower == "horde" then
    return "H"
  end
  return nil
end

-- Bei unbekannter Fraktion (nil) zählen zuerst nur Gebiete für beide; reicht das nicht, sucht die Logik in allen
-- und merkt es sich in "factionUnknown" (siehe Route.next)
local function factionFits(f, faction, any)
  return f == "N" or f == faction or (any == true and faction == nil)
end

-- Nähe zum aktuellen Gebiet: 0 dort, 1 Nachbargebiet (Karte aus Data/Vendors.lua), 2 sonst oder unbekannt
local function distance(map, here)
  if type(here) ~= "number" then
    return 2
  end
  if map == here then
    return 0
  end
  local zones = ns.VendorData and ns.VendorData.zones
  local zone = zones and zones[here]
  if zone then
    for _, other in ipairs(zone.n or {}) do
      if other == map then
        return 1
      end
    end
  end
  return 2
end

-- Baut den Eingabe-Kontext aus dem gemerkten Charakter (rec wie in GoalHubDB.chars) und dem Berufsnamen oder -schlüssel.
-- Liefert nil, wenn der Charakter den Beruf nicht hat.
function Route.contextFor(rec, beruf, map)
  local key = Route.keyOf(beruf)
  if type(rec) ~= "table" or not key then
    return nil
  end
  local mine
  for _, p in ipairs(rec.professions or {}) do
    if Route.keyOf(p.id) == key or Route.keyOf(p.name) == key then
      mine = p
      break
    end
  end
  if not mine or type(mine.rank) ~= "number" then
    return nil
  end
  local known = {}
  local entry = type(rec.recipesSeen) == "table" and rec.recipesSeen[mine.name] or nil
  local list = type(entry) == "table" and (entry.list or entry) or {}
  for _, recipe in ipairs(list) do
    if type(recipe) == "table" and type(recipe.name) == "string" then
      known[#known + 1] = { name = recipe.name, difficulty = recipe.difficulty }
    end
  end
  return { rank = mine.rank, level = rec.level, faction = rec.faction, map = map, known = known }
end

-- Trainerhinweis: erreicht der Rang eine Stufengrenze (75, 150, 225), sagt er, welche Stufe als Nächstes zu lernen ist und wo
local function trainHint(key, ctx, faction)
  local tiers = data().tiers
  for i, tier in ipairs(tiers) do
    local nextTier = tiers[i + 1]
    if nextTier and ctx.rank <= tier.cap and tier.cap - ctx.rank <= SOON then
      local trainers = data().trainers[key] or {}
      local hint = {
        state = ctx.rank >= tier.cap and "blocked" or "soon",
        cap = tier.cap, tier = nextTier.id, needLevel = nextTier.level,
        levelMissing = type(ctx.level) == "number" and ctx.level < nextTier.level or false,
        maps = faction and trainers.cities and trainers.cities[faction] or nil,
        needBook = trainers.needBook and trainers.needBook[nextTier.id] or false,
        needQuest = trainers.needQuest and trainers.needQuest[nextTier.id] or false,
        sicher = nextTier.sicher and (trainers.sicher == true),
      }
      return hint
    end
  end
  return nil
end

local function sortCandidates(list)
  table.sort(list, function(a, b)
    if a.score ~= b.score then
      return a.score > b.score
    end
    return (a.step.map or 0) < (b.step.map or 0)
  end)
end

local function take(list)
  local alts = {}
  for i = 2, math.min(#list, MAX_ALTS + 1) do
    alts[#alts + 1] = list[i].step
  end
  return list[1].step, alts
end

-- Angeln: Gebiete, deren Rangband zum Rang passt, nicht weit über der eigenen Stufe, nah am aktuellen Gebiet
local function fishing(ctx, faction)
  local function collect(relaxLevel, any)
    local out = {}
    for _, z in ipairs(data().fishingZones) do
      local levelOk = relaxLevel or type(ctx.level) ~= "number" or ctx.level >= z.lvl[1] - LEVEL_SLACK
      if factionFits(z.f, faction, any) and ctx.rank >= z.from and ctx.rank < z.to and levelOk then
        local dist = distance(z.map, ctx.map)
        out[#out + 1] = {
          score = math.min(z.to - ctx.rank, 40) - dist * 12,
          step = { kind = "zone", map = z.map, from = z.from, to = z.to, lvl = z.lvl, near = dist, sicher = z.sicher },
        }
      end
    end
    sortCandidates(out)
    return out
  end
  local list, why = collect(false), "routeFishZone"
  if #list == 0 then
    list = collect(false, true)
  end
  if #list == 0 then
    list, why = collect(true, true), "routeFishZoneHigh"
  end
  if #list == 0 then
    return nil
  end
  local step, alts = take(list)
  return step, { key = why, vals = { rank = ctx.rank, from = step.from, to = step.to, left = step.to - ctx.rank } }, alts
end

-- Kürschnerei: Tiere der Stufe S geben Punkte, solange der Rang unter 5 x S liegt; gesucht sind Tiere knapp darüber
local function skinning(ctx, faction)
  local factor = data().skinningRule.factor
  local need = math.floor(ctx.rank / factor) + 1 -- niedrigste Tierstufe, die noch Punkte gibt
  local function collect(limited, any)
    local out = {}
    for _, z in ipairs(data().skinningZones) do
      local levelOk = type(ctx.level) ~= "number" or z.mob[1] <= ctx.level + LEVEL_SLACK
      if factionFits(z.f, faction, any) and levelOk and (limited or z.mob[2] >= need) then
        local dist = distance(z.map, ctx.map)
        local fit
        if need >= z.mob[1] and need <= z.mob[2] then
          fit = 30 + math.min(z.mob[2] - need, 10)
        elseif z.mob[2] < need then
          fit = z.mob[2] - need -- nur im Notfall: nichts passt, nimm das höchste
        else
          fit = 30 - (z.mob[1] - need) * 3
        end
        out[#out + 1] = {
          score = fit - dist * 12,
          step = { kind = "zone", map = z.map, mob = z.mob, mobNeed = need, lvl = z.lvl, near = dist, sicher = z.sicher },
        }
      end
    end
    sortCandidates(out)
    return out
  end
  local list, why = collect(false), "routeSkinZone"
  if #list == 0 then
    list = collect(false, true)
  end
  if #list == 0 then
    list, why = collect(true, true), "routeSkinZoneLimited"
  end
  if #list == 0 then
    return nil
  end
  local step, alts = take(list)
  return step, { key = why, vals = { rank = ctx.rank, mobNeed = need, factor = factor } }, alts
end

-- Rezeptfarbe nach der Regel orange, gelb, grün, grau
local function colorAt(rank, r)
  if rank < r.learn then
    return "red"
  elseif rank < r.yellow then
    return "orange"
  elseif rank < r.green then
    return "yellow"
  elseif rank < r.gray then
    return "green"
  end
  return "gray"
end

local function matchRecipe(list, name)
  local lower = string.lower(name)
  for _, r in ipairs(list) do
    if lower == string.lower(r.de) or lower == string.lower(r.en) then
      return r
    end
  end
  return nil
end

local function recipeStep(kind, r, name, color, source)
  return {
    kind = kind, name = name or r.de, de = r and r.de, en = r and r.en, color = color, src = r and r.src,
    mats = r and r.mats, learn = r and r.learn, gray = r and r.gray, from = source, sicher = r and r.sicher or false,
  }
end

-- Kochen und Lederverarbeitung: erst ein bekanntes orangenes Rezept, dann ein lernbares orangenes, dann gelb
local function crafting(key, ctx)
  local recipes = data().recipes[key]
  local knownByData = {}
  local orange, yellow = {}, {}
  for _, k in ipairs(ctx.known or {}) do
    local r = matchRecipe(recipes, k.name)
    if r then
      knownByData[r] = true
    end
    -- bekannte Rezepte: die Farbe des Spiels gilt; fehlt sie, nimmt die Logik die Farbe der Daten
    local color = k.difficulty or (r and colorAt(ctx.rank, r))
    if r and not k.difficulty then
      color = colorAt(ctx.rank, r)
    end
    local item = { score = r and r.learn or 0, step = recipeStep("craft", r, k.name, color, "known") }
    if color == "orange" then
      orange[#orange + 1] = item
    elseif color == "yellow" then
      yellow[#yellow + 1] = item
    end
  end
  local learnOrange, learnYellow = {}, {}
  for _, r in ipairs(recipes) do
    if not knownByData[r] and (r.src == "trainer" or r.src == "vendor" or r.src == "quest") then
      local color = colorAt(ctx.rank, r)
      local item = { score = r.learn, step = recipeStep("learn", r, nil, color, "data") }
      if color == "orange" then
        learnOrange[#learnOrange + 1] = item
      elseif color == "yellow" then
        learnYellow[#learnYellow + 1] = item
      end
    end
  end
  for _, group in ipairs({ orange, yellow, learnOrange, learnYellow }) do
    table.sort(group, function(a, b)
      if a.score ~= b.score then
        return a.score > b.score
      end
      return tostring(a.step.name) < tostring(b.step.name)
    end)
  end
  local ordered = {}
  for _, group in ipairs({ orange, learnOrange, yellow, learnYellow }) do
    for _, item in ipairs(group) do
      ordered[#ordered + 1] = item
    end
  end
  if #ordered == 0 then
    return { kind = "open" }, { key = "routeOpenProfession", vals = { rank = ctx.rank } }, {}
  end
  local first = ordered[1].step
  local key2
  if first.kind == "craft" then
    key2 = first.color == "orange" and "routeCraftOrange" or "routeCraftYellow"
  else
    key2 = first.color == "orange" and "routeLearnOrange" or "routeLearnYellow"
  end
  local step, alts = take(ordered)
  return step, { key = key2, vals = { rank = ctx.rank, noKnown = #(ctx.known or {}) == 0 } }, alts
end

-- Der beste nächste Schritt. beruf: Schlüssel, Fertigkeitsnummer oder Name.
-- ctx = { rank, level, faction ("Alliance"/"Horde"/"A"/"H"), map (aktuelles Gebiet), known = { { name, difficulty } } }
-- Liefert { beruf, rank, step, why = { key, vals }, alts = { Schritt, ... }, train = Hinweis oder nil, assumed } oder nil, Grund.
-- Gründe: "combat", "noProfession", "noData".
function Route.next(beruf, ctx)
  if ns.inCombat and ns.inCombat() then
    return nil, "combat"
  end
  local key = Route.keyOf(beruf)
  if not key or type(ctx) ~= "table" then
    return nil, "noProfession"
  end
  if type(ctx.rank) ~= "number" then
    return nil, "noProfession"
  end
  local faction = factionOf(ctx.faction)
  local result = { beruf = key, rank = ctx.rank, alts = {} }
  if ctx.rank >= MAX_RANK then
    result.done = true
    result.why = { key = "routeMaxed", vals = { rank = ctx.rank } }
    return result
  end
  local step, why, alts
  if key == "fishing" then
    step, why, alts = fishing(ctx, faction)
  elseif key == "skinning" then
    step, why, alts = skinning(ctx, faction)
  else
    step, why, alts = crafting(key, ctx)
  end
  if not step then
    return nil, "noData"
  end
  result.step, result.why, result.alts = step, why, alts
  result.train = trainHint(key, ctx, faction)
  result.assumed = step.sicher ~= true
  for _, a in ipairs(alts) do
    result.assumed = result.assumed or a.sicher ~= true
  end
  if not faction then
    result.factionUnknown = true
  end
  return result
end

-- Zählt die Einträge je Beruf: { total, unsure }
function Route.counts()
  local d = data()
  local function tally(list)
    local total, unsure = 0, 0
    for _, e in ipairs(list) do
      total = total + 1
      if e.sicher ~= true then
        unsure = unsure + 1
      end
    end
    return total, unsure
  end
  local out = {}
  out.fishing = {}
  out.fishing.total, out.fishing.unsure = tally(d.fishingZones)
  out.skinning = {}
  out.skinning.total, out.skinning.unsure = tally(d.skinningZones)
  out.cooking = {}
  out.cooking.total, out.cooking.unsure = tally(d.recipes.cooking)
  out.leatherworking = {}
  out.leatherworking.total, out.leatherworking.unsure = tally(d.recipes.leatherworking)
  return out
end
