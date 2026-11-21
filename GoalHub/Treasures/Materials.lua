local ADDON, ns = ...

-- Regel "Material": aus den gemerkten Rezepten (recipesSeen) die orangen und gelben, für die alle Zutaten
-- in Taschen und Bank des aktuellen Charakters liegen. Je Beruf höchstens die drei besten Funde.
-- Zwei Rezepte, die um dieselben Zutaten konkurrieren, dürfen beide erscheinen (wird nicht verrechnet).

local Compat = ns.Compat
local L = ns.L
local Treasures = ns.Treasures

local RULE = "materials"
local MAX_PER_PROFESSION = 3
local SCORE = { orange = 55, yellow = 45 }
local MAX_MISSING_PER_PROFESSION = 2
local MISSING_SCORE = 20
local RANK = { orange = 1, yellow = 2 }

-- Vorrat: itemID -> { bags = n, bank = n, first = { item, where } }
local function countSupplies(ctx, me)
  local supplies = {}
  ctx.eachItem(me, function(item, where)
    if where.container == "mail" then
      return
    end
    local entry = supplies[item.id]
    if not entry then
      entry = { bags = 0, bank = 0 }
      supplies[item.id] = entry
    end
    entry[where.container] = entry[where.container] + (item.count or 1)
    if not entry.first or (entry.first.where.container == "bank" and where.container == "bags") then
      entry.first = { item = item, where = where }
    end
  end)
  return supplies
end

-- Gemerkt wird { rank = Rang beim Merken, list = { Rezepte } }; ältere Daten sind nur die Liste (ohne Rang)
local function listOf(entry)
  if type(entry) ~= "table" then
    return {}, nil
  end
  if type(entry.list) == "table" then
    return entry.list, entry.rank
  end
  return entry, nil
end

local function hasRecipes(me)
  if type(me.recipesSeen) ~= "table" then
    return false
  end
  for _, entry in pairs(me.recipesSeen) do
    if #(listOf(entry)) > 0 then
      return true
    end
  end
  return false
end

-- Ab so viel gestiegener Fertigkeit gilt die gemerkte Rezeptliste als veraltet
local STALE_RANK_GAIN = 5

local function currentRank(me, profession)
  for _, entry in ipairs(me.professions or {}) do
    if entry.name == profession then
      return entry.rank
    end
  end
  return nil
end

local function run(ctx)
  local me = ctx.me
  if not me then
    return {}, { unavailable = "reasonNoData" }
  end
  if not hasRecipes(me) then
    return {}, { unavailable = "reasonMatNeedWindow" }
  end
  local supplies = countSupplies(ctx, me)
  local finds = {}
  local notes = {}
  local professions = {}
  for name in pairs(me.recipesSeen) do
    professions[#professions + 1] = name
  end
  table.sort(professions)
  for _, profession in ipairs(professions) do
    local candidates = {}
    local shortOf = {} -- Rezepte, denen genau eine Zutat fehlt (für die Einkaufsliste)
    local recipeList, seenRank = listOf(me.recipesSeen[profession])
    local rankNow = currentRank(me, profession)
    local stale = type(seenRank) == "number" and type(rankNow) == "number" and rankNow >= seenRank + STALE_RANK_GAIN
    if stale then
      -- Die Fertigkeit ist gestiegen: die gemerkte Liste stimmt nicht mehr, also meldet Material hier nichts
      notes[#notes + 1] = string.format(L.matStale, profession)
      recipeList = {}
    end
    for _, recipe in ipairs(recipeList) do
      local rank = RANK[recipe.difficulty]
      if rank and type(recipe.reagents) == "table" and #recipe.reagents > 0 then
        local crafts
        for _, reagent in ipairs(recipe.reagents) do
          local have = supplies[reagent.id]
          local total = have and (have.bags + have.bank) or 0
          local possible = math.floor(total / math.max(reagent.count or 1, 1))
          if not crafts or possible < crafts then
            crafts = possible
          end
        end
        if crafts and crafts >= 1 then
          candidates[#candidates + 1] = { recipe = recipe, crafts = crafts, rank = rank }
        elseif crafts == 0 and #recipe.reagents >= 1 then
          -- Zweiter Fundtyp: fehlt genau eine Zutat, ist sie ein Kandidat für die Einkaufsliste.
          -- Von den übrigen Zutaten muss wenigstens eine ganz da sein (sonst wäre es ein ganz anderes Vorhaben).
          local missing, presentFull = nil, 0
          local single = true
          for _, reagent in ipairs(recipe.reagents) do
            local have = supplies[reagent.id]
            local total = have and (have.bags + have.bank) or 0
            local need = reagent.count or 1
            if total >= need then
              presentFull = presentFull + 1
            elseif missing then
              single = false
            else
              missing = { id = reagent.id, count = need - total }
            end
          end
          if single and missing and (#recipe.reagents == 1 or presentFull >= 1) then
            shortOf[#shortOf + 1] = { recipe = recipe, missing = missing, rank = rank }
          end
        end
      end
    end
    table.sort(candidates, function(a, b)
      if a.rank ~= b.rank then
        return a.rank < b.rank
      end
      if a.crafts ~= b.crafts then
        return a.crafts > b.crafts
      end
      return a.recipe.name < b.recipe.name
    end)
    for i = 1, math.min(#candidates, MAX_PER_PROFESSION) do
      local c = candidates[i]
      local inBank = 0
      for _, reagent in ipairs(c.recipe.reagents) do
        local need = (reagent.count or 1) * c.crafts
        inBank = inBank + math.max(0, need - supplies[reagent.id].bags)
      end
      -- Die Zutaten dieses Fundes werden behalten: "Wertvolles" bietet sie nicht zugleich zum Verkauf an (0.11.1)
      for _, reagent in ipairs(c.recipe.reagents) do
        ctx.shared.keep[reagent.id] = true
      end
      local reagentIDs = {}
      for _, reagent in ipairs(c.recipe.reagents) do
        reagentIDs[#reagentIDs + 1] = reagent.id
      end
      local reason = string.format(L.matReason, c.recipe.name, c.crafts)
      if inBank > 0 then
        reason = reason .. " " .. string.format(L.matInBank, inBank)
      end
      local first = supplies[c.recipe.reagents[1].id]
      local item, where = first.first.item, first.first.where
      finds[#finds + 1] = Treasures.newFind(RULE, item.id, item.link, where, {
        key = profession .. ":" .. c.recipe.name,
        title = c.recipe.name,
        reason = reason,
        score = SCORE[c.recipe.difficulty],
        action = "craft",
        reagents = reagentIDs, -- 0.11.1: die Bank holt bei "Mitnehmen" alle Stapel dieser Zutaten
        canShow = false,
      })
    end
    -- Fehlende Zutaten: höchstens zwei je Beruf, nur wenn die Einkaufsliste an ist und der Posten noch nicht draufsteht
    local act, shopping = ns.Act, ns.Shopping
    if act and shopping and act.enabled("shopping") then
      table.sort(shortOf, function(a, b)
        if a.rank ~= b.rank then
          return a.rank < b.rank
        end
        return a.recipe.name < b.recipe.name
      end)
      local shown = 0
      for _, entry in ipairs(shortOf) do
        if shown < MAX_MISSING_PER_PROFESSION then
          local details = Compat.itemDetails(entry.missing.id)
          if details and details.name and shopping.count(entry.missing.id) == 0 then
            shown = shown + 1
            finds[#finds + 1] = Treasures.newFind(RULE, entry.missing.id, details.link, nil, {
              key = "need:" .. profession .. ":" .. entry.recipe.name,
              title = entry.recipe.name,
              reason = string.format(L.matMissing, entry.missing.count, details.name, entry.recipe.name),
              score = MISSING_SCORE,
              action = "shopping",
              shop = { id = entry.missing.id, count = entry.missing.count },
              canShow = false,
            })
          end
        end
      end
    end
  end
  if #notes > 0 then
    return finds, { noteText = table.concat(notes, " ") }
  end
  return finds
end

Treasures.register({
  id = RULE,
  order = 40,
  titleKey = "ruleMaterialsTitle",
  explainKey = "ruleMaterialsExplain",
  run = run,
})
