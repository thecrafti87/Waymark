local ADDON, ns = ...

-- Ziel "Raid-Vorrat" (0.16.1): ein Vorrat ist ein Ziel. "Vorrat für Onyxia: 3 von 5 Dingen bereit". Je Ding eine Menge; der Bestand zählt über ALLE
-- eigenen Charaktere (Taschen, Bank, Post), mit der Angabe, wo es liegt. Jedes Ding, das fehlt, ist ein Schritt des Ziels ("Was fehlt mir?"):
-- der Schritt sagt, was kaufen kostet und was herstellen braucht (Zutaten, ob man sie sammeln kann, was auf der Einkaufsliste steht).
--
-- Gespeichert: { id = "supply", char, param = Name des Vorrats (Text des Spielers), text, event = Schlüssel eines Ereignisses (Data/Calendar.lua) oder nil,
--   items = { [Gegenstandsnummer] = Menge } }. Höchstens 40 Dinge, Menge 1 bis 999. (Abweichung vom Plan: der Name steht in param, Ereignis und Dinge
--   daneben, wie beim Ausrüstungsset; eine Tabelle als param hätte keine brauchbare Identität gegen Doppelte.)
-- Rezepte kommen NUR aus dem eigenen Berufsfenster (Snapshot.lua, readers.recipeBook -> GoalHubDB.recipes); es gibt keine fremden Rezeptdaten.
-- Ausgewertet wird aus gespeicherten Daten; live gelesen werden nur Gegenstandsdetails (nie im Kampf: Goals.list rechnet dort nichts neu).
-- Was ein Vorrat noch braucht (bis zur Menge, dazu Zutaten für fehlende Stücke mit bekanntem Rezept), meldet Supply.reserveMap: "Wertvolles", "Das hast du
-- schon" und "Kann weg" bieten es nicht zum Verkauf an. Überschuss darüber bleibt anbietbar.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals
local GearSet = ns.GearSet
local Calendar = ns.Calendar
local Materials = ns.Materials

local clamp01 = Goals.clamp01

local Supply = {}
ns.Supply = Supply

Supply.MAX_ITEMS = 40
Supply.MAX_SUPPLIES = 10 -- Vorräte je Charakter
Supply.MAX_QTY = 999
Supply.MAX_REAGENTS = 12 -- Zutaten je gemerktem Rezept
Supply.MAX_MANUAL = 300 -- von Hand eingetragene Rezepte (0.20.0)
Supply.MAX_DEPTH = 2 -- Zwischenprodukte werden so viele Ebenen tief aufgelöst (0.20.0)
local MAX_HINT_PARTS = 4

---------------------------------------------------------------------------
-- Prüfen
---------------------------------------------------------------------------

local function validQty(qty)
  return type(qty) == "number" and qty == math.floor(qty) and qty >= 1 and qty <= Supply.MAX_QTY
end

-- Nur gültige Gegenstandsnummern mit gültiger Menge, höchstens 40 (die kleinsten Nummern gewinnen: immer dieselbe Antwort). Eine neue Tabelle und die Zahl.
function Supply.cleanItems(items)
  local ids = {}
  for id, qty in pairs(type(items) == "table" and items or {}) do
    if GearSet.validID(id) and validQty(qty) then
      ids[#ids + 1] = id
    end
  end
  table.sort(ids)
  local out, n = {}, 0
  for _, id in ipairs(ids) do
    if n >= Supply.MAX_ITEMS then
      break
    end
    out[id] = items[id]
    n = n + 1
  end
  return out, n
end

function Supply.count(items)
  local n = 0
  for _ in pairs(type(items) == "table" and items or {}) do
    n = n + 1
  end
  return n
end

-- Art je Ding (0.20.0): "gather" (sammeln, Standard) oder "craft" (herstellen). Gespeichert wird nur "craft" in goal.modes[Nummer]; was kein Ding der Liste
-- ist, fällt weg. Eine neue Tabelle.
function Supply.cleanModes(modes, items)
  local out = {}
  for id, mode in pairs(type(modes) == "table" and modes or {}) do
    if mode == "craft" and type(items) == "table" and items[id] ~= nil then
      out[id] = "craft"
    end
  end
  return out
end

function Supply.modeOf(goal, id)
  return (type(goal) == "table" and type(goal.modes) == "table" and goal.modes[id] == "craft") and "craft" or "gather"
end

-- Ganze Zahl von 1 bis 999 (Text oder Zahl), sonst nil. Strenge Prüfung für Eingaben des Spielers: 0, negativ, Bruch, zu groß und Text fallen durch.
function Supply.parseQty(value)
  if type(value) == "string" then
    local trimmed = string.gsub(string.gsub(value, "^%s+", ""), "%s+$", "")
    if not string.find(trimmed, "^%d+$") then
      return nil
    end
    value = tonumber(trimmed)
  end
  if validQty(value) then
    return value
  end
  return nil
end

local function sortedIds(items)
  local ids = {}
  for id in pairs(type(items) == "table" and items or {}) do
    ids[#ids + 1] = id
  end
  table.sort(ids)
  return ids
end
Supply.sortedIds = sortedIds

-- Ein Ereignis-Schlüssel, den es gibt, sonst nil
local function cleanEvent(event)
  if type(event) == "string" and Calendar.byKey[event] and not Calendar.byKey[event].later then
    return event
  end
  return nil
end
Supply.cleanEvent = cleanEvent

---------------------------------------------------------------------------
-- Bestand und Rezepte
---------------------------------------------------------------------------

-- Bekannte Grenze (0.17.0): holdings, recipeNeeds und craftFor rechnen mit dem vollen Bestand ALLER Charaktere. Braucht ein anderer Charakter die Ware für ein
-- eigenes Ziel, kann das Vorratsfenster "gedeckt" zeigen, wo "Besorgen" (Goals/Needs.lua, freier Bestand) "fehlt" zeigt. Umstellung auf Needs.freeStock in einer
-- späteren Fassung.
-- Wie viel von einem Gegenstand alle eigenen Charaktere haben, und wo: Summe und Liste { key, name, bags, bank, mail, n } (der aktuelle zuerst)
local function holdings(id, chars, me)
  local total, list = 0, {}
  for key, rec in pairs(chars or {}) do
    if type(rec) == "table" then
      local n, info = Goals.countItem(rec, id)
      if n > 0 then
        total = total + n
        list[#list + 1] = { key = key, name = rec.name or key, bags = info.bags, bank = info.bank, mail = info.mail, n = n }
      end
    end
  end
  table.sort(list, function(a, b)
    if (a.key == me) ~= (b.key == me) then
      return a.key == me
    end
    return tostring(a.key) < tostring(b.key)
  end)
  return total, list
end

-- Ein Rezept aus einer gespeicherten Tabelle prüfen: { makes, reagents } mit gültigen Nummern und Mengen, sonst nil
local function checkedRecipe(recipe)
  if type(recipe) ~= "table" or type(recipe.reagents) ~= "table" or next(recipe.reagents) == nil then
    return nil
  end
  local makes = tonumber(recipe.makes) or 1
  if makes < 1 then
    makes = 1
  end
  return recipe, math.floor(makes)
end

-- Das Rezept, das der Spieler von Hand eingetragen hat (0.20.0), oder nil. Es geht dem Rezeptbuch aus dem Berufsfenster vor.
function Supply.manualRecipe(id)
  local book = ns.db and ns.db.recipesManual
  local recipe = type(book) == "table" and book[id] or nil
  if type(recipe) ~= "table" then
    return nil
  end
  local clean, makes = checkedRecipe(recipe)
  if not clean then
    return nil
  end
  for rid, per in pairs(clean.reagents) do
    if not (GearSet.validID(rid) and validQty(per)) then
      return nil -- ein beschädigter Eintrag rechnet nie falsch
    end
  end
  return clean, makes
end

-- Das Rezept für einen Gegenstand: { by, makes, reagents = { [Nummer] = Menge } } und Stück je Herstellung, oder nil. Erst das von Hand eingetragene, dann das
-- gemerkte aus dem eigenen Berufsfenster (Snapshot.lua).
function Supply.recipeFor(id)
  local manual, manualMakes = Supply.manualRecipe(id)
  if manual then
    return manual, manualMakes
  end
  local book = ns.db and ns.db.recipes
  return checkedRecipe(type(book) == "table" and book[id] or nil)
end

-- Woher das Rezept stammt: "manual", "book" oder nil
function Supply.recipeSource(id)
  if Supply.manualRecipe(id) then
    return "manual"
  end
  local book = ns.db and ns.db.recipes
  if checkedRecipe(type(book) == "table" and book[id] or nil) then
    return "book"
  end
  return nil
end

-- Liest Zutaten aus einem Text des Spielers: Stücke durch Komma, Semikolon oder Zeilenumbruch getrennt; jedes Stück ist ein Link oder eine Nummer, danach die Menge
-- ("13463 x 3", "[Link] x3", "3x [Link]"; ohne Menge zählt 1). Liefert { [Nummer] = Menge } oder nil und einen Fehler-Schlüssel.
function Supply.parseReagents(text)
  if type(text) ~= "string" then
    return nil, "supErrRecipeText"
  end
  local reagents, count = {}, 0
  local flat = string.gsub(text, "\195\151", "x") -- das Malzeichen
  -- Links zuerst durch "@Nummer" ersetzen: ein Name im Link darf Kommas enthalten
  flat = string.gsub(flat, "|c%x%x%x%x%x%x%x%x(|Hitem:%d+[^|]*|h%[[^|]*%]|h)|r", "%1")
  flat = string.gsub(flat, "|Hitem:(%d+)[^|]*|h%[[^|]*%]|h", " @%1 ")
  for piece in string.gmatch(flat, "[^,;\n]+") do
    local id, rest
    local linkId = string.match(piece, "@(%d+)")
    if linkId then
      id = tonumber(linkId)
      rest = string.gsub(piece, "@%d+", "")
    else
      local first, tail = string.match(piece, "^%s*(%d+)(.*)$")
      id, rest = tonumber(first), tail
    end
    if not id or not GearSet.validID(id) then
      if string.find(piece, "%S") then
        return nil, "supErrRecipeText"
      end
    else
      local qty = 1
      if rest and string.find(rest, "%d") then
        if string.find(rest, "[%-%.]%s*%d") then
          return nil, "supErrRecipeQty" -- negativ oder ein Bruch
        end
        qty = Supply.parseQty(string.match(rest, "^%D*(%d+)%D*$") or "")
        if not qty then
          return nil, "supErrRecipeQty"
        end
      end
      if not reagents[id] then
        count = count + 1
      end
      reagents[id] = (reagents[id] or 0) + qty
      if reagents[id] > Supply.MAX_QTY then
        return nil, "supErrRecipeQty"
      end
    end
  end
  if count == 0 then
    return nil, "supErrRecipeText"
  end
  if count > Supply.MAX_REAGENTS then
    return nil, "supErrRecipeMany"
  end
  return reagents
end

-- Merkt ein Rezept von Hand: makes = Stück je Herstellung (1 bis 999), reagents = { [Nummer] = Menge }. Liefert true oder nil und einen Fehler-Schlüssel.
function Supply.saveRecipe(id, makes, reagents)
  if ns.inCombat() then
    return nil, "goalErrCombat"
  end
  if not GearSet.validID(id) then
    return nil, "supMsgNoItem"
  end
  makes = Supply.parseQty(makes)
  if not makes then
    return nil, "supErrRecipeMakes"
  end
  local clean, count = {}, 0
  for rid, per in pairs(type(reagents) == "table" and reagents or {}) do
    if not (GearSet.validID(rid) and validQty(per)) then
      return nil, "supErrRecipeQty"
    end
    if rid == id then
      return nil, "supErrRecipeSelf" -- ein Gegenstand ist nicht seine eigene Zutat
    end
    clean[rid] = per
    count = count + 1
  end
  if count == 0 then
    return nil, "supErrRecipeText"
  end
  if count > Supply.MAX_REAGENTS then
    return nil, "supErrRecipeMany"
  end
  if not ns.db then
    return nil, "goalErrParam"
  end
  if type(ns.db.recipesManual) ~= "table" then
    ns.db.recipesManual = {}
  end
  local book = ns.db.recipesManual
  if book[id] == nil then
    local size = 0
    for _ in pairs(book) do
      size = size + 1
    end
    if size >= Supply.MAX_MANUAL then
      return nil, "supErrRecipeBook"
    end
  end
  book[id] = { makes = makes, reagents = clean }
  Goals.invalidate()
  if ns.Treasures then
    ns.Treasures.invalidate()
  end
  return true
end

-- Löscht ein von Hand eingetragenes Rezept (das aus dem Berufsfenster bleibt)
function Supply.forgetRecipe(id)
  if ns.inCombat() then
    return nil, "goalErrCombat"
  end
  local book = ns.db and ns.db.recipesManual
  if type(book) == "table" and book[id] ~= nil then
    book[id] = nil
    Goals.invalidate()
    if ns.Treasures then
      ns.Treasures.invalidate()
    end
    return true
  end
  return false
end

-- Der beste Stand je Sammelberuf über alle bekannten Charaktere: Beruf -> { rank, char }
function Supply.gatherSkills()
  local best = {}
  for key, rec in pairs(ns.db and ns.db.chars or {}) do
    for _, profession in ipairs(type(rec) == "table" and type(rec.professions) == "table" and rec.professions or {}) do
      local prof = Materials.professionOf(profession)
      if prof and type(profession.rank) == "number" and (not best[prof] or profession.rank > best[prof].rank) then
        best[prof] = { rank = profession.rank, char = key }
      end
    end
  end
  return best
end

local materialById
-- Kann man das sammeln? { prof, skill, can } oder nil (kein Rohstoff der kleinen Liste)
function Supply.gatherInfo(id, skills)
  if not materialById then
    materialById = {}
    for _, material in ipairs(Materials.list) do
      materialById[material.id] = material
    end
  end
  local material = materialById[id]
  if not material or not material.prof then
    return nil
  end
  skills = skills or Supply.gatherSkills()
  local have = skills[material.prof]
  return { prof = material.prof, skill = material.skill, can = have ~= nil and have.rank >= material.skill }
end

-- Marktpreis je Stück (Kupfer) mit Trend und Zahl der Scans, oder nil
function Supply.priceInfo(id)
  local price, _, _, entry = Compat.auctionPrice(id)
  if type(price) == "number" and price > 0 then
    return { price = price, trend = entry and entry.trend or nil, scans = ns.Prices and ns.Prices.scanCount and ns.Prices.scanCount(id) or 0 }
  end
  return nil
end

---------------------------------------------------------------------------
-- Auswerten: Dinge, Herstellung, Hinweise
---------------------------------------------------------------------------

-- Die Dinge eines Vorrats mit Menge, Bestand und Fundorten: rows = Liste { id, need, have, lack, done, places }, dazu "bereit" und "gesamt" (Dinge),
-- und die Stücke (haveSum bis zur Menge, needSum)
function Supply.analyse(goal, chars, me)
  local items = type(goal.items) == "table" and goal.items or {}
  local rows = {}
  local ready, pieces, needSum = 0, 0, 0
  for _, id in ipairs(sortedIds(items)) do
    local need = items[id]
    local have, places = holdings(id, chars, me)
    local row = { id = id, need = need, have = have, lack = math.max(0, need - have), done = have >= need, places = places, mode = Supply.modeOf(goal, id) }
    if row.done then
      ready = ready + 1
    end
    pieces = pieces + math.min(have, need)
    needSum = needSum + need
    rows[#rows + 1] = row
  end
  return rows, ready, #rows, pieces, needSum
end

-- Was Herstellen braucht, wenn das Rezept bekannt ist: { batches, makes, reagents = { { id, need, have, lack, price, gather } }, cost }
-- cost = was die fehlenden Zutaten zu Marktpreisen kosten (nur wenn von allen fehlenden ein Preis bekannt ist)
function Supply.craftFor(id, lack, chars, me)
  local recipe, makes = Supply.recipeFor(id)
  if not recipe or lack <= 0 then
    return nil
  end
  local batches = math.ceil(lack / makes)
  local out = { batches = batches, makes = makes, reagents = {} }
  local skills = Supply.gatherSkills()
  local cost, costKnown = 0, true
  for _, rid in ipairs(sortedIds(recipe.reagents)) do
    local per = recipe.reagents[rid]
    local need = per * batches
    local have = holdings(rid, chars, me)
    local entry = { id = rid, need = need, have = have, lack = math.max(0, need - have) }
    if entry.lack > 0 then
      entry.price = Supply.priceInfo(rid)
      entry.gather = Supply.gatherInfo(rid, skills)
      entry.recipe = Supply.recipeFor(rid) ~= nil -- die Zutat lässt sich selbst herstellen (eine Ebene tief)
      if entry.price then
        cost = cost + entry.price.price * entry.lack
      else
        costKnown = false
      end
    end
    out.reagents[#out.reagents + 1] = entry
  end
  out.cost = costKnown and cost or nil
  return out
end

-- Was die Herstellung von lack Stück braucht, ohne Preisabfragen: { [Zutat] = Menge } (Zutaten, die man selbst herstellen kann und die fehlen, bringen
-- ihre eigenen Zutaten bis Supply.MAX_DEPTH Ebenen tief mit, nie im Kreis). nil ohne bekanntes Rezept.
function Supply.recipeNeeds(id, lack, chars, me)
  local recipe = Supply.recipeFor(id)
  if not recipe or lack <= 0 then
    return nil
  end
  local out, path = {}, { [id] = true }
  local function expand(itemId, itemLack, depth)
    local rec, makes = Supply.recipeFor(itemId)
    if not rec then
      return
    end
    local batches = math.ceil(itemLack / makes)
    for rid, per in pairs(rec.reagents) do
      local need = per * batches
      out[rid] = (out[rid] or 0) + need
      if depth < Supply.MAX_DEPTH and not path[rid] then
        local sublack = need - holdings(rid, chars, me)
        if sublack > 0 then
          path[rid] = true
          expand(rid, sublack, depth + 1)
          path[rid] = nil
        end
      end
    end
  end
  expand(id, lack, 0)
  return out
end

-- Der Zutatenbaum eines Dings (0.20.0): want Stück von id; was schon da ist (alle Charaktere, jedes Stück nur einmal gezählt), zählt ab. Fehlt etwas und es gibt ein
-- Rezept, hängen die Zutaten für die fehlenden Stücke als children darunter, und fehlende Zwischenprodukte lösen sich weiter auf (Supply.MAX_DEPTH Ebenen, nie
-- im Kreis). Knoten: { id, need, have, lack, depth, recipe, makes, batches, children }. Ohne Preisabfragen.
function Supply.tree(id, want, chars, me)
  local left, path = {}, {}
  local function take(itemId, need)
    local stock = left[itemId]
    if stock == nil then
      stock = holdings(itemId, chars, me)
    end
    local used = math.min(stock, need)
    left[itemId] = stock - used
    return used
  end
  local function build(itemId, need, depth)
    local have = take(itemId, need)
    local node = { id = itemId, need = need, have = have, lack = need - have, depth = depth }
    local recipe, makes = Supply.recipeFor(itemId)
    node.recipe = recipe ~= nil
    if recipe and node.lack > 0 and depth <= Supply.MAX_DEPTH and not path[itemId] then
      path[itemId] = true
      node.makes = makes
      node.batches = math.ceil(node.lack / makes)
      node.children = {}
      for _, rid in ipairs(sortedIds(recipe.reagents)) do
        node.children[#node.children + 1] = build(rid, recipe.reagents[rid] * node.batches, depth + 1)
      end
      path[itemId] = nil
    end
    return node
  end
  return build(id, want, 0)
end

-- Alle Knoten des Baums von oben nach unten (der Baum selbst zuerst), für die Anzeige
function Supply.treeLines(node, out)
  out = out or {}
  out[#out + 1] = node
  for _, child in ipairs(node.children or {}) do
    Supply.treeLines(child, out)
  end
  return out
end

-- Was am Ende wirklich besorgt werden muss: die Blätter des Baums, die noch fehlen (gleiche Dinge zusammengezählt), nach Nummer geordnet.
-- Ein Ding ohne Rezept ist selbst ein Blatt. Je Blatt { id, need, lack, recipe } (recipe: man könnte es selbst herstellen, ist aber zu tief).
function Supply.leaves(node)
  local byId, order = {}, {}
  local function walk(n)
    if n.children then
      for _, child in ipairs(n.children) do
        walk(child)
      end
    elseif n.lack > 0 then
      local entry = byId[n.id]
      if not entry then
        entry = { id = n.id, need = 0, lack = 0, recipe = n.recipe }
        byId[n.id] = entry
        order[#order + 1] = n.id
      end
      entry.need = entry.need + n.need
      entry.lack = entry.lack + n.lack
    end
  end
  walk(node)
  table.sort(order)
  local out = {}
  for _, id in ipairs(order) do
    out[#out + 1] = byId[id]
  end
  return out
end

-- Sucht Gegenstände nach einem Teil des Namens (0.20.0): im Bestand aller Charaktere und in den gemerkten Rezepten (Ergebnisse und Zutaten). Das Spiel bietet keine
-- Namenssuche für beliebige Gegenstände; was GoalHub nie gesehen hat, findet es so nicht (dann hilft ein Link). Liefert { { id, name } } nach Name geordnet,
-- höchstens 20, oder nil bei zu kurzem Text.
function Supply.searchByName(text)
  if type(text) ~= "string" or ns.inCombat() or not ns.db then
    return nil
  end
  local needle = string.lower(string.gsub(string.gsub(text, "^%s+", ""), "%s+$", ""))
  if #needle < 2 then
    return nil
  end
  local seen, hits = {}, {}
  local function consider(id)
    if type(id) ~= "number" or seen[id] then
      return
    end
    seen[id] = true
    local details = Compat.itemDetails(id)
    local name = details and details.name
    if type(name) == "string" and string.find(string.lower(name), needle, 1, true) then
      hits[#hits + 1] = { id = id, name = name }
    end
  end
  for _, rec in pairs(ns.db.chars or {}) do
    if type(rec) == "table" then
      for _, container in ipairs({ "bags", "bank", "mail", "keyring" }) do
        for _, item in ipairs(type(rec[container]) == "table" and rec[container] or {}) do
          consider(type(item) == "table" and item.id or nil)
        end
      end
    end
  end
  for _, book in ipairs({ type(ns.db.recipes) == "table" and ns.db.recipes or {}, type(ns.db.recipesManual) == "table" and ns.db.recipesManual or {} }) do
    for id, recipe in pairs(book) do
      consider(id)
      for rid in pairs(type(recipe) == "table" and type(recipe.reagents) == "table" and recipe.reagents or {}) do
        consider(rid)
      end
    end
  end
  table.sort(hits, function(a, b)
    if a.name ~= b.name then
      return a.name < b.name
    end
    return a.id < b.id
  end)
  while #hits > 20 do
    hits[#hits] = nil
  end
  return hits
end

local function itemName(id)
  local details = Compat.itemDetails(id)
  if details and details.name then
    return details.name
  end
  return string.format(L.itemN, tostring(id))
end
Supply.itemName = itemName

local function trendSuffix(trend)
  if trend == "up" then
    return L.supTrendUp
  elseif trend == "down" then
    return L.supTrendDown
  end
  return ""
end
Supply.trendSuffix = trendSuffix

local function onShoppingList(id)
  return ns.Shopping and ns.Shopping.get and ns.Shopping.get(id) ~= nil
end

-- Ein Teil des Hinweises zu einer fehlenden Zutat
local function reagentPart(entry)
  local name = itemName(entry.id)
  if onShoppingList(entry.id) then
    return string.format(L.supPartListed, entry.lack, name)
  elseif entry.recipe and not entry.gather then
    return string.format(L.supPartCraft, entry.lack, name)
  elseif entry.gather then
    return string.format(L.supPartGather, entry.lack, name, L[Materials.PROFESSION_KEYS[entry.gather.prof]], entry.gather.skill)
  elseif entry.price then
    return string.format(L.supPartBuy, entry.lack, name, ns.formatMoney(entry.price.price))
  end
  return string.format(L.supPartOther, entry.lack, name)
end

-- Der Hinweis zu einem fehlenden Ding: was fehlt, kaufen, herstellen (Sätze aus Mustern, nie aus Bruchstücken zusammengeklebt)
function Supply.hintFor(row, chars, me)
  local parts = { string.format(L.supHintLack, row.lack) }
  local buy = Supply.priceInfo(row.id)
  local craft = Supply.craftFor(row.id, row.lack, chars, me)
  row.buy, row.craft = buy, craft
  if buy then
    parts[#parts + 1] = string.format(L.supHintBuy, ns.formatMoney(buy.price), trendSuffix(buy.trend))
  else
    parts[#parts + 1] = L.supHintNoPrice
  end
  if craft then
    local lacking = {}
    for _, entry in ipairs(craft.reagents) do
      if entry.lack > 0 then
        lacking[#lacking + 1] = reagentPart(entry)
      end
    end
    if #lacking == 0 then
      parts[#parts + 1] = L.supHintCraftReady
    else
      local shown = {}
      for i = 1, math.min(#lacking, MAX_HINT_PARTS) do
        shown[i] = lacking[i]
      end
      parts[#parts + 1] = string.format(L.supHintCraft, craft.batches, table.concat(shown, "; "))
      if #lacking > MAX_HINT_PARTS then
        parts[#parts + 1] = string.format(L.supHintMore, #lacking - MAX_HINT_PARTS)
      end
    end
    if craft.cost and buy then
      parts[#parts + 1] = string.format(L.supHintCost, ns.formatMoney(craft.cost), ns.formatMoney(buy.price * row.lack))
    end
  else
    local info = Calendar.itemInfo(row.id)
    local profKey = info and Calendar.PROF_KEYS[info.prof] or nil
    if profKey then
      parts[#parts + 1] = string.format(L.supHintNoRecipe, L[profKey])
    else
      parts[#parts + 1] = L.supHintNoRecipeAny
    end
  end
  return table.concat(parts, " ")
end

-- Der Hinweis zu einem Ding, das hergestellt wird (0.20.0): was fehlt und welche Zutaten noch zu besorgen sind (alle Ebenen zusammengezählt). Liefert den Satz
-- und den Zutatenbaum; ohne bekanntes Rezept sagt der Satz, wie GoalHub es kennenlernt.
function Supply.craftHint(row, chars, me)
  local tree = Supply.tree(row.id, row.need, chars, me)
  row.tree = tree
  local parts = { string.format(L.supHintLack, row.lack) }
  if not tree.children then
    parts[#parts + 1] = L.supHintCraftNoRecipe
    return table.concat(parts, " "), tree
  end
  local skills = Supply.gatherSkills()
  local lacking = {}
  for _, leaf in ipairs(Supply.leaves(tree)) do
    leaf.price = Supply.priceInfo(leaf.id)
    leaf.gather = Supply.gatherInfo(leaf.id, skills)
    lacking[#lacking + 1] = reagentPart(leaf)
  end
  if #lacking == 0 then
    parts[#parts + 1] = L.supHintCraftReady
  else
    local shown = {}
    for i = 1, math.min(#lacking, MAX_HINT_PARTS) do
      shown[i] = lacking[i]
    end
    parts[#parts + 1] = string.format(L.supHintCraft, tree.batches or 1, table.concat(shown, "; "))
    if #lacking > MAX_HINT_PARTS then
      parts[#parts + 1] = string.format(L.supHintMore, #lacking - MAX_HINT_PARTS)
    end
  end
  return table.concat(parts, " "), tree
end

-- "Taschen 3, Bank 2 · Alt: 5": wo ein Ding liegt (leer, wenn nirgends)
function Supply.whereText(row, me)
  local out = {}
  for _, place in ipairs(row.places) do
    local bits = {}
    if place.bags > 0 then
      bits[#bits + 1] = string.format(L.goldPlaceBags, place.bags)
    end
    if place.bank > 0 then
      bits[#bits + 1] = string.format(L.goldPlaceBank, place.bank)
    end
    if place.mail > 0 then
      bits[#bits + 1] = string.format(L.supPlaceMail, place.mail)
    end
    local text = table.concat(bits, ", ")
    if place.key ~= me then
      text = string.format(L.goldPlaceChar, place.name, text) -- Name des Charakters gehört dem Spieler
    end
    out[#out + 1] = text
    if #out >= 3 then
      break
    end
  end
  return table.concat(out, " · ")
end

local function eventPhrase(goal)
  local key = cleanEvent(goal.event)
  local days = key and Calendar.daysUntil(key)
  if days and days >= 0 then
    return string.format(L.supEventLine, L[Calendar.byKey[key].title], Calendar.inText(days), Calendar.dateText(key)), days, key
  end
  return nil, nil, key
end
Supply.eventPhrase = eventPhrase

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local name = type(goal.param) == "string" and goal.param or "?"
  local rows, ready, total, pieces, needSum = Supply.analyse(goal, ctx.chars, ctx.myKey)
  local result = { title = string.format(cleanEvent(goal.event) and L.supTitle or L.supTitleList, name), steps = {} }
  if total == 0 then
    result.progress, result.summary = 0, L.supEmpty
    result.steps[1] = { key = "empty", kind = "other", info = true, title = L.supEmptyStep }
    return result
  end
  result.progress = clamp01(needSum > 0 and pieces / needSum or 0)
  result.done = ready == total
  result.summary = string.format(L.supSummary, ready, total)
  result.valueText = Goals.numberText(ready, total)
  result.current, result.target = ready, total
  result.detail = eventPhrase(goal)
  local days = select(2, eventPhrase(goal))
  for _, row in ipairs(rows) do
    local itemTitle = itemName(row.id)
    local step = { key = "item" .. row.id, kind = "other", benefit = 0, itemID = row.id, lack = row.lack, row = row }
    local where = Supply.whereText(row, ctx.myKey)
    if row.done then
      step.done = true
      step.title = string.format(L.supStepDone, itemTitle, row.have, row.need)
      step.detail = where ~= "" and where or nil
    else
      step.title = string.format(L.supStepOpen, itemTitle, row.have, row.need)
      step.detail = where ~= "" and where or nil
      step.benefit = (days and days <= 7) and 60 or 40
      if row.mode == "craft" then
        -- Art "herstellen" (0.20.0): die Zutaten aller Ebenen, nicht der Kaufpreis
        local tree
        step.hint, tree = Supply.craftHint(row, ctx.chars, ctx.myKey)
        if tree.children then
          step.kind = "craft"
          step.reagents, step.reagentNeeds = {}, {}
          for _, leaf in ipairs(Supply.leaves(tree)) do
            step.reagents[leaf.id] = leaf.lack
            step.reagentNeeds[leaf.id] = leaf.need
          end
        end
      else
        step.hint = Supply.hintFor(row, ctx.chars, ctx.myKey)
      end
      if step.kind ~= "craft" and row.craft then
        step.kind = "craft"
        step.reagents, step.reagentNeeds = {}, {} -- fehlende Menge und gebrauchte Menge je Zutat (für den Tooltip)
        for _, entry in ipairs(row.craft.reagents) do
          step.reagentNeeds[entry.id] = entry.need
          if entry.lack > 0 then
            step.reagents[entry.id] = entry.lack
          end
        end
      elseif step.kind ~= "craft" and row.buy then
        step.kind = "buy"
      end
    end
    result.steps[#result.steps + 1] = step
  end
  return result
end

---------------------------------------------------------------------------
-- Vorräte anlegen, ändern, finden
---------------------------------------------------------------------------

function Supply.byUid(uid)
  local goal = uid and Goals.byUid(uid)
  if goal and goal.id == "supply" then
    return goal
  end
  return nil
end

-- Die Vorräte eines Charakters (Liste gespeicherter Ziele)
function Supply.listFor(charKey)
  local out = {}
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "supply" and (charKey == nil or goal.char == charKey) then
      out[#out + 1] = goal
    end
  end
  return out
end

-- Legt einen Vorrat an (uid nil) oder ändert ihn: Name, Ereignis (oder nil), Dinge, dazu die Art je Ding (0.20.0; nil lässt die gespeicherte Art stehen).
-- Liefert das gespeicherte Ziel oder nil und einen Fehler-Schlüssel.
function Supply.save(uid, name, event, items, modes)
  if ns.inCombat() then
    return nil, "goalErrCombat"
  end
  local clean, err = GearSet.cleanName(name)
  if not clean then
    return nil, err
  end
  local cleanItems = Supply.cleanItems(items)
  if Supply.count(cleanItems) == 0 then
    return nil, "supErrEmpty"
  end
  event = cleanEvent(event)
  local goal = uid and Supply.byUid(uid) or nil
  if not goal then
    if #Supply.listFor(ns.charKey()) >= Supply.MAX_SUPPLIES then
      return nil, "supErrMany"
    end
    local created, createErr = Goals.create({ id = "supply", span = "long", param = clean, title = clean, event = event, items = cleanItems, modes = modes })
    if not created then
      return nil, (createErr == "goalErrDuplicate") and "supErrDuplicate" or createErr
    end
    if ns.Treasures then
      ns.Treasures.invalidate()
    end
    return created
  end
  for _, other in ipairs(Supply.listFor(goal.char)) do
    if other ~= goal and other.param == clean then
      return nil, "supErrDuplicate"
    end
  end
  goal.param, goal.text, goal.event, goal.items = clean, clean, event, cleanItems
  if modes ~= nil then
    local kept = Supply.cleanModes(modes, cleanItems)
    goal.modes = next(kept) ~= nil and kept or nil
  elseif type(goal.modes) == "table" then
    goal.modes = Supply.cleanModes(goal.modes, cleanItems)
    if next(goal.modes) == nil then
      goal.modes = nil
    end
  end
  goal.announced, goal.announcedAt, goal.doneAt, goal.lastDone = nil, nil, nil, nil
  goal.eta = nil
  Goals.invalidate()
  if ns.Treasures then
    ns.Treasures.invalidate()
  end
  return goal
end

---------------------------------------------------------------------------
-- Was noch gebraucht wird (für "Wertvolles", "Das hast du schon", "Kann weg")
---------------------------------------------------------------------------

local reserveMemo

-- Wie viel von jedem Gegenstand die Vorräte noch brauchen: { [Nummer] = Stück }. Gezählt wird die volle Menge jedes Dings sowie die Zutaten für die noch
-- fehlenden Stücke, wenn das Rezept bekannt ist. Bestand und Rechnung stammen aus den gespeicherten Daten (nichts wird live gelesen).
function Supply.reserveMap()
  if reserveMemo then
    return reserveMemo
  end
  local chars = ns.db and ns.db.chars or {}
  local me = ns.charKey()
  -- erst den Bedarf aller Vorräte je Gegenstand summieren, dann gegen den Besitz rechnen (zwei Vorräte mit demselben Gegenstand zählen zusammen)
  local sum = {}
  for _, goal in ipairs(Supply.listFor(nil)) do
    for id, qty in pairs(type(goal.items) == "table" and goal.items or {}) do
      if validQty(qty) then
        sum[id] = (sum[id] or 0) + qty
      end
    end
  end
  local need = {}
  for id, total in pairs(sum) do
    need[id] = (need[id] or 0) + total
    local lack = total - (holdings(id, chars, me))
    if lack > 0 then
      for rid, n in pairs(Supply.recipeNeeds(id, lack, chars, me) or {}) do
        need[rid] = (need[rid] or 0) + n
      end
    end
  end
  reserveMemo = need
  return need
end

function Supply.reserveOf(id)
  return Supply.reserveMap()[id] or 0
end

-- Wie viel davon gehört dem aktuellen Charakter zurückgelegt? Der Bedarf, den andere eigene Charaktere schon decken, zählt ab.
-- others: Liste von Charakter-Datensätzen (nicht der aktuelle)
function Supply.reserveHere(id, others)
  local need = Supply.reserveOf(id)
  if need <= 0 then
    return 0
  end
  for _, rec in ipairs(others or {}) do
    local n = Goals.countItem(type(rec) == "table" and rec or {}, id)
    need = need - n
    if need <= 0 then
      return 0
    end
  end
  return need
end

Goals.addListener(function()
  reserveMemo = nil
end)

---------------------------------------------------------------------------
-- Das wichtigste fehlende Ding (für "Was farme ich heute?")
---------------------------------------------------------------------------

-- Der Vorrat des aktuellen Charakters, dessen Termin am nächsten ist (sonst der erste), und darin das Ding mit dem größten Anteil, der fehlt.
-- Unabhängig von Preisen (so bleibt der Plan stabil). Liefert { goal, row, days, event, rows, chars, me } oder nil.
function Supply.topStep()
  if ns.inCombat() or not ns.db then
    return nil
  end
  local me = ns.charKey()
  if not me then
    return nil
  end
  local best
  for index, goal in ipairs(ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "supply" and goal.char == me then
      local rows = Supply.analyse(goal, ns.db.chars, me)
      local key = cleanEvent(goal.event)
      local days = key and Calendar.daysUntil(key) or nil
      if days and days < 0 then
        days = nil -- der Termin ist vorbei: kein Terminbezug mehr
      end
      local pick
      for _, row in ipairs(rows) do
        if not row.done then
          local share = row.lack / row.need
          if not pick or share > pick.share or (share == pick.share and row.id < pick.row.id) then
            pick = { row = row, share = share }
          end
        end
      end
      if pick then
        local candidate = { goal = goal, row = pick.row, days = days, event = days and key or nil, index = index, share = pick.share }
        local better = not best
        if best then
          local a, b = candidate.days or 1e9, best.days or 1e9
          better = a < b or (a == b and candidate.index < best.index)
        end
        if better then
          best = candidate
        end
      end
    end
  end
  if best then
    best.chars, best.me = ns.db.chars, me
  end
  return best
end

-- Welcher Schritt eines Ziels ist als Vorschlag "Für deinen Vorrat" belegt? (Planner und Vorschlag zeigen nie dasselbe)
function Supply.claimed()
  local top = Supply.topStep()
  if top then
    return top.goal.uid, "item" .. top.row.id
  end
  return nil
end

---------------------------------------------------------------------------
-- Einkaufsliste
---------------------------------------------------------------------------

-- Setzt auf die vorhandene Einkaufsliste (Actions/Shopping.lua), was dem Vorrat fehlt: bei bekanntem Rezept die fehlenden Zutaten, sonst das Ding selbst.
-- Beim Händler markiert GoalHub dann, was dort zu kaufen ist. Liefert die Zahl der Einträge oder nil und einen Fehler-Schlüssel.
function Supply.toShopping(uid)
  local goal = Supply.byUid(uid)
  if not goal then
    return nil, "goalErrParam"
  end
  if ns.inCombat() then
    return nil, "goalErrCombat"
  end
  if not (ns.Shopping and ns.Shopping.enabled()) then
    return nil, "supErrShopOff"
  end
  local chars, me = ns.db.chars, ns.charKey()
  local rows = Supply.analyse(goal, chars, me)
  local added = 0
  for _, row in ipairs(rows) do
    if not row.done then
      -- Auf die Liste kommen nur fehlende Zutaten (bei bekanntem Rezept), die man weder sammeln noch selbst herstellen kann: das ist, was ein Händler
      -- haben kann. Die Tränke selbst und Rohstoffe stehen nicht darauf (GoalHub weiß nicht, was ein Händler verkauft).
      local entries
      if row.mode == "craft" then
        -- Art "herstellen" (0.20.0): die Blätter des Zutatenbaums (alle Ebenen)
        entries = {}
        local skills = Supply.gatherSkills()
        for _, leaf in ipairs(Supply.leaves(Supply.tree(row.id, row.need, chars, me))) do
          if leaf.id ~= row.id then
            leaf.gather = Supply.gatherInfo(leaf.id, skills)
            entries[#entries + 1] = leaf
          end
        end
      else
        local craft = Supply.craftFor(row.id, row.lack, chars, me)
        entries = craft and craft.reagents or {}
      end
      for _, entry in ipairs(entries) do
        if entry.lack > 0 and not entry.gather and not entry.recipe and ns.Shopping.add(entry.id, entry.lack, goal.param) then
          added = added + 1
        end
      end
    end
  end
  return added
end

---------------------------------------------------------------------------
-- Teilen: Text zum Kopieren und Einlesen
---------------------------------------------------------------------------

local function encodeName(name)
  return (string.gsub(name, "[%%:,=|%c]", function(ch)
    return string.format("%%%02X", string.byte(ch))
  end))
end

local function decodeName(text)
  return (string.gsub(text, "%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

-- "GH1:supply:<Name>:<Ereignis>:<Nummer>=<Menge>,..." (Nummern aufsteigend)
function Supply.exportText(name, event, items)
  local clean = GearSet.cleanName(name) or ""
  local parts = {}
  for _, id in ipairs(sortedIds(items)) do
    local qty = items[id]
    if GearSet.validID(id) and validQty(qty) then
      parts[#parts + 1] = id .. "=" .. qty
    end
  end
  return "GH1:supply:" .. encodeName(clean) .. ":" .. (cleanEvent(event) or "") .. ":" .. table.concat(parts, ",")
end

-- Die Zeilen für einen Vorrat, jede höchstens maxLen Bytes lang: passt er nicht in eine Zeile, wird er auf zwei (oder mehr) Vorräte verteilt, der zweite
-- heißt "<Name> 2". So geht beim Teilen nichts still verloren.
function Supply.exportLines(name, event, items, maxLen)
  local whole = Supply.exportText(name, event, items)
  if #whole + 1 <= maxLen then
    return { whole }
  end
  local lines, chunk = {}, {}
  local function partName()
    if #lines == 0 then
      return name
    end
    return ns.textCut(name, 36) .. " " .. (#lines + 1)
  end
  for _, id in ipairs(sortedIds(items)) do
    local trial = {}
    for k, v in pairs(chunk) do
      trial[k] = v
    end
    trial[id] = items[id]
    if next(chunk) ~= nil and #Supply.exportText(partName(), event, trial) + 1 > maxLen then
      lines[#lines + 1] = Supply.exportText(partName(), event, chunk)
      chunk = {}
    end
    chunk[id] = items[id]
  end
  if next(chunk) ~= nil then
    lines[#lines + 1] = Supply.exportText(partName(), event, chunk)
  end
  return lines
end

-- Eine Zeile im eigenen Format. Liefert { name, event, items, skipped } oder nil, wenn sie nicht so aussieht.
function Supply.parseExport(text)
  if type(text) ~= "string" then
    return nil
  end
  local trimmed = string.gsub(string.gsub(text, "^%s+", ""), "%s+$", "")
  local name, event, rest = string.match(trimmed, "^GH1:supply:([^:]*):([^:]*):(.*)$")
  if not name then
    return nil
  end
  local items, skipped, n = {}, 0, 0
  for piece in string.gmatch(rest, "[^,]+") do
    local id, qty = string.match(piece, "^%s*(%d+)%s*=%s*(%d+)%s*$")
    id, qty = tonumber(id), tonumber(qty)
    if id and GearSet.validID(id) and validQty(qty) and not items[id] and n < Supply.MAX_ITEMS then
      items[id] = qty
      n = n + 1
    else
      skipped = skipped + 1
    end
  end
  return { name = GearSet.cleanName(decodeName(name)), event = cleanEvent(event ~= "" and event or nil), items = items, skipped = skipped }
end

---------------------------------------------------------------------------
-- Die Ziel-Art
---------------------------------------------------------------------------

Goals.register({
  id = "supply",
  order = 73,
  titleKey = "goalSupplyTitle",
  explainKey = "goalSupplyExplain",
  scope = "char",
  category = "supply",
  spans = { long = true },
  icon = "Interface\\Icons\\INV_Potion_54", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluate,
  onlyCurrent = true,
  noTarget = true,
  offer = function(ctx)
    if not ctx.me then
      return false, "reasonGoalNoData"
    end
    return true
  end,
  validate = function(draft)
    if not GearSet.cleanName(draft.param) then
      return "gearErrName"
    end
  end,
  init = function(goal, fields)
    if #Supply.listFor(goal.char) >= Supply.MAX_SUPPLIES then
      return "supErrMany" -- auch über den Katalog und das Einlesen: höchstens 10 je Charakter
    end
    goal.lib = (type(fields.lib) == "string" and #fields.lib <= 40) and fields.lib or nil
    if goal.lib then
      for _, other in ipairs(Supply.listFor(goal.char)) do
        if other.lib == goal.lib then
          return "goalErrDuplicate" -- derselbe Katalog-Eintrag, auch wenn die Sprache gewechselt wurde
        end
      end
    end
    goal.event = cleanEvent(fields.event)
    local items = fields.items
    if (type(items) ~= "table" or next(items) == nil) and fields.role and Calendar.byKey[fields.event or ""] ~= nil then
      -- Katalog-Eintrag: der Vorschlag des Ereignisses für diese Rolle (ohne die Wahlfreien)
      items = {}
      for _, entry in ipairs(Calendar.suggestions(goal.event, fields.role)) do
        if not entry.optional then
          items[entry.id] = entry.qty
        end
      end
    end
    goal.items = Supply.cleanItems(items)
    local modes = Supply.cleanModes(fields.modes, goal.items)
    goal.modes = next(modes) ~= nil and modes or nil
    goal.param = GearSet.cleanName(goal.param) or goal.param
    if Supply.count(goal.items) == 0 then
      return "supErrEmpty"
    end
  end,
  fields = function()
    return {}
  end,
})

-- Ändert sich ein Vorrat (anlegen, ändern, entfernen), gilt die Fundliste der Schätze nicht mehr (was "Wertvolles" anbietet, hängt davon ab).
-- Der Merker verhindert eine Schleife: Treasures.invalidate ruft Goals.invalidate, und das ruft diesen Hörer noch einmal.
local lastSignature = ""

local function signature()
  local parts = {}
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "supply" then
      local list = {}
      for _, id in ipairs(sortedIds(goal.items)) do
        list[#list + 1] = id .. "=" .. tostring(goal.items[id])
      end
      parts[#parts + 1] = tostring(goal.uid) .. "@" .. tostring(goal.char) .. ":" .. table.concat(list, ",")
    end
  end
  return table.concat(parts, ";")
end

Goals.addListener(function()
  local current = signature()
  if current ~= lastSignature then
    lastSignature = current
    if ns.Treasures then
      ns.Treasures.invalidate()
    end
  end
end)
