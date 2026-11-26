local ADDON, ns = ...

-- Ziel "Ausrüstungsset" (0.14.0): ein Set ist ein Ziel. Je Platz ein Wunschgegenstand; der Fortschritt kommt aus der angelegten Ausrüstung
-- und dem Bestand: "5 von 17 Plätzen". Jeder fehlende Platz sagt, wo es den Gegenstand gibt (Fundort laut Questie/AtlasLoot, wenn sie da sind)
-- und was er im Auktionshaus kostet. Das Fenster zum Planen steht in GearPlanner.lua.
--
-- Gespeichert: { id = "gearset", char, param = Name des Sets, text = Name, slots = { [Platz] = Gegenstandsnummer } }. Plätze sind die
-- Nummern des Charakterfensters (1 bis 19, siehe Gear.lua). Ringe (11/12) und Schmuck (13/14) sind untereinander tauschbar; zwei
-- gleiche Einhandwaffen in 16/17 auch. Eine Zweihandwaffe in 16 macht die Nebenhand (17) überflüssig: sie zählt dann nicht mit.
-- Ausgewertet wird nur aus gespeicherten Daten (rec.equipped, Taschen, Bank, Post); live gelesen werden nur die Gegenstandsdetails,
-- nie im Kampf (Goals.list rechnet dort nichts neu).
-- Dazu gehört die Schätze-Regel "gearSet": ein Gegenstand des Sets liegt in Tasche oder Bank und ist nicht angelegt -> Fund "anziehen".

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals
local Gear = ns.Gear
local Treasures = ns.Treasures

local clamp01 = Goals.clamp01

local GearSet = {}
ns.GearSet = GearSet

local MAX_NAME = 40
local MAX_ID = 99999999

---------------------------------------------------------------------------
-- Namen und Plätze prüfen
---------------------------------------------------------------------------

local function charCount(text)
  local _, count = string.gsub(text, "[^\128-\191]", "")
  return count
end

-- Der Name eines Sets (Text des Spielers): ohne Steuerzeichen und "|", Ränder gekürzt, höchstens 40 Zeichen.
-- Liefert den Namen oder nil und einen Fehler-Schlüssel ("gearErrName" leer, "gearErrNameLong" zu lang).
-- Ist der Text gültiges UTF-8? (ein eingelesener Name kann beliebige Bytes enthalten)
local function validUtf8(text)
  local i, n = 1, #text
  while i <= n do
    local c = string.byte(text, i)
    local len = (c < 128 and 1) or (c >= 194 and c <= 223 and 2) or (c >= 224 and c <= 239 and 3) or (c >= 240 and c <= 244 and 4) or nil
    if not len or i + len - 1 > n then
      return false
    end
    for k = i + 1, i + len - 1 do
      local b = string.byte(text, k)
      if b < 128 or b > 191 then
        return false
      end
    end
    i = i + len
  end
  return true
end

function GearSet.cleanName(text)
  if type(text) ~= "string" or not validUtf8(text) then
    return nil, "gearErrName"
  end
  text = string.gsub(text, "[%z\1-\31\127|]", "")
  text = string.gsub(string.gsub(text, "^%s+", ""), "%s+$", "")
  if text == "" then
    return nil, "gearErrName"
  end
  if charCount(text) > MAX_NAME then
    return nil, "gearErrNameLong"
  end
  return text
end

local function validID(id)
  return type(id) == "number" and id == math.floor(id) and id > 0 and id <= MAX_ID
end

-- Nur gültige Plätze mit gültigen Gegenstandsnummern; eine neue Tabelle
function GearSet.cleanSlots(slots)
  local out = {}
  for slot, id in pairs(type(slots) == "table" and slots or {}) do
    if Gear.isSlot(slot) and validID(id) then
      out[slot] = id
    end
  end
  return out
end

GearSet.validID = validID

function GearSet.count(slots)
  local n = 0
  for _ in pairs(type(slots) == "table" and slots or {}) do
    n = n + 1
  end
  return n
end

---------------------------------------------------------------------------
-- Stand je Platz
---------------------------------------------------------------------------

-- Der Stand jedes Platzes eines Sets bei einem Charakter: Tabelle Platz -> { id, state, swapped }
--   state "worn"    der Gegenstand ist angelegt (swapped: an einem anderen Platz des Paars, z. B. der Ring am zweiten Finger)
--         "bags"    liegt in den Taschen (oder im Schlüsselbund)
--         "bank"    liegt in der Bank
--         "mail"    liegt in der Post
--         "missing" ist nirgends bekannt
--         "na"      wird nicht gebraucht (Nebenhand bei einer Zweihandwaffe)
-- Aus gespeicherten Daten; live gelesen werden nur die Gegenstandsdetails (Zweihandwaffe, Einhandwaffen tauschbar).
function GearSet.states(rec, slots)
  local out = {}
  if type(rec) ~= "table" or type(slots) ~= "table" then
    return out
  end
  local equipped = type(rec.equipped) == "table" and rec.equipped or {}
  local twoHand = slots[16] ~= nil and Gear.isTwoHand(Compat.itemDetails(slots[16]))
  local consumed = {} -- angelegte Plätze, die schon einen Wunschplatz erfüllen
  local order = {}
  for _, slot in ipairs(Gear.ALL_SLOTS) do
    if slots[slot] then
      order[#order + 1] = slot
    end
  end
  -- 1. genau am richtigen Platz
  for _, slot in ipairs(order) do
    local id = slots[slot]
    if slot == 17 and twoHand then
      out[slot] = { id = id, state = "na" }
    elseif type(equipped[slot]) == "table" and equipped[slot].id == id then
      out[slot] = { id = id, state = "worn" }
      consumed[slot] = true
    end
  end
  -- 2. am anderen Platz des Paars (Ringe, Schmuck), bei Einhandwaffen auch Waffenhand/Nebenhand
  for _, slot in ipairs(order) do
    if not out[slot] then
      local id = slots[slot]
      local pair = Gear.PAIR[slot]
      local other = pair and ((pair[1] == slot) and pair[2] or pair[1]) or nil
      if not other and (slot == 16 or slot == 17) and not twoHand then
        local details = Compat.itemDetails(id)
        if details and details.equipLoc == "INVTYPE_WEAPON" then
          other = (slot == 16) and 17 or 16
        end
      end
      if other and not consumed[other] and type(equipped[other]) == "table" and equipped[other].id == id then
        out[slot] = { id = id, state = "worn", swapped = true }
        consumed[other] = true
      end
    end
  end
  -- 3. Bestand: jedes Stück zählt nur einmal (zwei gleiche Ringe brauchen zwei Stück)
  local left = {}
  for _, slot in ipairs(order) do
    if not out[slot] then
      local id = slots[slot]
      local have = left[id]
      if not have then
        local _, info = Goals.countItem(rec, id)
        have = { bags = info.bags, bank = info.bank, mail = info.mail }
        left[id] = have
      end
      local state = "missing"
      for _, container in ipairs({ "bags", "bank", "mail" }) do
        if have[container] > 0 then
          have[container] = have[container] - 1
          state = container
          break
        end
      end
      out[slot] = { id = id, state = state }
    end
  end
  return out
end

-- Zählt: angelegt, liegt bereit (Taschen, Bank, Post), fehlt, gesamt (ohne "wird nicht gebraucht")
function GearSet.tally(states)
  local worn, ready, missing, total = 0, 0, 0, 0
  for _, entry in pairs(states) do
    if entry.state ~= "na" then
      total = total + 1
      if entry.state == "worn" then
        worn = worn + 1
      elseif entry.state == "missing" then
        missing = missing + 1
      else
        ready = ready + 1
      end
    end
  end
  return worn, ready, missing, total
end

---------------------------------------------------------------------------
-- Auswerten
---------------------------------------------------------------------------

local function itemName(id)
  local details = Compat.itemDetails(id)
  if details and details.name then
    return details.name
  end
  return string.format(L.itemN, tostring(id))
end
GearSet.itemName = itemName

-- Wo es den Gegenstand gibt: Fundort (Questie/AtlasLoot, wenn da) und Preis im Auktionshaus (Scan oder Auctionator), sonst ein Satz, dass nichts bekannt ist
function GearSet.sourceHint(id)
  local parts = {}
  if ns.Bridges and ns.Bridges.dropLine then
    local ok, line = ns.safe("gearset:drop", ns.Bridges.dropLine, id)
    if ok and type(line) == "string" and line ~= "" then
      parts[#parts + 1] = line
    end
  end
  local price = select(1, Compat.auctionPrice(id))
  if type(price) == "number" and price > 0 then
    parts[#parts + 1] = string.format(L.gearHintPrice, ns.formatMoney(price))
  end
  if #parts == 0 then
    return L.gearHintNoSource
  end
  return table.concat(parts, " ")
end

local READY_HINT = { bags = "gearHintBags", bank = "gearHintBank", mail = "gearHintMail" }

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  if type(rec.equipped) ~= "table" or type(rec.bags) ~= "table" then
    return { progress = 0, unavailable = "reasonGearUnknown" }
  end
  local slots = type(goal.slots) == "table" and goal.slots or {}
  local name = type(goal.param) == "string" and goal.param or "?"
  local result = { title = string.format(L.gearSetTitle, name), steps = {} }
  local states = GearSet.states(rec, slots)
  local worn, ready, missing, total = GearSet.tally(states)
  if total == 0 and GearSet.count(slots) == 0 then
    result.progress = 0
    result.summary = L.gearSetEmpty
    result.steps[1] = { key = "empty", kind = "other", info = true, title = L.gearSetEmptyStep }
    return result
  end
  result.progress = clamp01(total > 0 and worn / total or 0)
  result.done = total > 0 and worn == total
  result.summary = string.format(L.gearSetSummary, worn, total, ready, missing)
  result.valueText = Goals.numberText(worn, total)
  result.current, result.target = worn, total
  for _, slot in ipairs(Gear.ALL_SLOTS) do
    local entry = states[slot]
    if entry then
      local name1, slotName = itemName(entry.id), Gear.slotName(slot)
      local step = { key = "slot" .. slot, kind = "other", benefit = 0, itemID = entry.id, gearSlot = slot, gearState = entry.state }
      if entry.state == "worn" then
        step.done = true
        step.title = string.format(L.stepGearWorn, name1, slotName)
      elseif entry.state == "na" then
        step.info = true
        step.title = string.format(L.stepGearNa, name1, slotName)
      elseif entry.state == "missing" then
        step.title = string.format(L.stepGearGet, name1, slotName)
        step.hint = GearSet.sourceHint(entry.id)
      else
        step.title = string.format(L.stepGearEquip, name1, slotName)
        step.hint = L[READY_HINT[entry.state]]
      end
      result.steps[#result.steps + 1] = step
    end
  end
  return result
end

---------------------------------------------------------------------------
-- Sets anlegen, ändern, finden
---------------------------------------------------------------------------

-- Das gespeicherte Set mit dieser uid, oder nil
function GearSet.byUid(uid)
  local goal = uid and Goals.byUid(uid)
  if goal and goal.id == "gearset" then
    return goal
  end
  return nil
end

-- Alle Gegenstandsnummern der Sets: eines Charakters (charKey) oder, ohne Angabe, aller eigenen Charaktere. Tabelle id -> true.
function GearSet.wantedIds(charKey)
  local out = {}
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "gearset" and (charKey == nil or goal.char == charKey) then
      for _, id in pairs(type(goal.slots) == "table" and goal.slots or {}) do
        out[id] = true
      end
    end
  end
  return out
end

-- 0.14.1: alle Set-Gegenstände aller eigenen Charaktere in EINEM Durchlauf (statt je Gegenstand neu zu suchen):
-- { owners = { [Nummer] = { [charKey] = Name des ersten Sets dort } } }. Wer es je Durchlauf einmal baut, fragt danach nur noch nach.
function GearSet.wantedMap()
  local owners = {}
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "gearset" and goal.char ~= nil then
      for _, id in pairs(type(goal.slots) == "table" and goal.slots or {}) do
        local entry = owners[id]
        if not entry then
          entry = {}
          owners[id] = entry
        end
        if entry[goal.char] == nil then
          entry[goal.char] = goal.param or goal.text or ""
        end
      end
    end
  end
  return { owners = owners }
end

-- Gehört der Gegenstand zu einem Set eines anderen Charakters als charKey? Liefert dessen Schlüssel und den Namen des Sets, sonst nil.
-- (Der Schlüssel mit dem kleinsten Namen gewinnt: immer dieselbe Antwort.)
function GearSet.heldByOther(map, id, charKey)
  local entry = map and map.owners[id]
  if not entry then
    return nil
  end
  local pick
  for key in pairs(entry) do
    if key ~= charKey and (pick == nil or tostring(key) < tostring(pick)) then
      pick = key
    end
  end
  if pick then
    return pick, entry[pick]
  end
  return nil
end

-- Die Sets eines Charakters (Liste gespeicherter Ziele)
function GearSet.listFor(charKey)
  local out = {}
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "gearset" and goal.char == charKey then
      out[#out + 1] = goal
    end
  end
  return out
end

-- Legt ein Set an (uid nil) oder ändert es (uid): Name und Plätze. Liefert das gespeicherte Ziel oder nil und einen Fehler-Schlüssel.
function GearSet.save(uid, name, slots)
  if ns.inCombat() then
    return nil, "goalErrCombat"
  end
  local clean, err = GearSet.cleanName(name)
  if not clean then
    return nil, err
  end
  local cleanSlots = GearSet.cleanSlots(slots)
  if GearSet.count(cleanSlots) == 0 then
    return nil, "gearErrEmpty"
  end
  local goal = uid and GearSet.byUid(uid) or nil
  if not goal then
    local created, createErr = Goals.create({ id = "gearset", span = "long", param = clean, title = clean, slots = cleanSlots })
    if not created then
      return nil, (createErr == "goalErrDuplicate") and "gearErrDuplicate" or createErr
    end
    if ns.Treasures then
      ns.Treasures.invalidate()
    end
    return created
  end
  for _, other in ipairs(GearSet.listFor(goal.char)) do
    if other ~= goal and other.param == clean then
      return nil, "gearErrDuplicate"
    end
  end
  goal.param = clean
  goal.text = clean
  goal.slots = cleanSlots
  -- Das Set hat sich geändert: ein früher erreichtes Ziel meldet sich wieder, wenn es (neu) erreicht ist
  goal.announced, goal.announcedAt, goal.doneAt, goal.lastDone = nil, nil, nil, nil
  goal.eta = nil -- der Verlauf der Restzeit gilt für das alte Set
  Goals.invalidate()
  if ns.Treasures then
    ns.Treasures.invalidate()
  end
  return goal
end

---------------------------------------------------------------------------
-- Teilen: Text zum Kopieren und Einlesen
---------------------------------------------------------------------------

-- Zeichen, die im Namen nicht roh stehen dürfen, werden als %XX geschrieben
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

-- "GH1:set:<Name>:<Platz>=<Nummer>,<Platz>=<Nummer>,..." (Plätze aufsteigend)
function GearSet.exportText(name, slots)
  local clean = GearSet.cleanName(name) or ""
  local list = {}
  for _, slot in ipairs(Gear.ALL_SLOTS) do
    local id = type(slots) == "table" and slots[slot]
    if validID(id) then
      list[#list + 1] = { slot, id }
    end
  end
  table.sort(list, function(a, b)
    return a[1] < b[1]
  end)
  local parts = {}
  for _, entry in ipairs(list) do
    parts[#parts + 1] = entry[1] .. "=" .. entry[2]
  end
  return "GH1:set:" .. encodeName(clean) .. ":" .. table.concat(parts, ",")
end

-- Ein Text im eigenen Format. Liefert { name, slots, skipped } oder nil, wenn der Text nicht so aussieht.
-- skipped: wie viele Einträge unbrauchbar waren (kein Platz, keine Nummer).
function GearSet.parseExport(text)
  if type(text) ~= "string" then
    return nil
  end
  local trimmed = string.gsub(string.gsub(text, "^%s+", ""), "%s+$", "")
  local name, rest = string.match(trimmed, "^GH1:set:([^:]*):(.*)$")
  if not name then
    return nil
  end
  local slots, skipped = {}, 0
  for piece in string.gmatch(rest, "[^,]+") do
    local slot, id = string.match(piece, "^%s*(%d+)%s*=%s*(%d+)%s*$")
    slot, id = tonumber(slot), tonumber(id)
    if slot and Gear.isSlot(slot) and validID(id) then
      slots[slot] = id
    else
      skipped = skipped + 1
    end
  end
  return { name = GearSet.cleanName(decodeName(name)), slots = slots, skipped = skipped }
end

-- Gegenstandsnummern aus beliebigem Text, in der Reihenfolge des Auftretens: Links ("|Hitem:123:..."), "item:123" und
-- reine Zahlen mit mindestens drei Ziffern (alles andere, etwa "1." einer Aufzählung, gilt nicht als Nummer). Links anderer Art
-- (Zauber, Quests) und ihre Zahlen zählen nicht. strict: nur Links und "item:123", keine bloßen Zahlen (für ein einzelnes Feld).
function GearSet.idsFromText(text, strict)
  local found = {}
  if type(text) ~= "string" then
    return found
  end
  local masked = text
  local function take(pattern, record)
    local position = 1
    while true do
      local first, last, id = string.find(masked, pattern, position)
      if not first then
        break
      end
      if record then
        found[#found + 1] = { first, tonumber(id) }
      end
      masked = string.sub(masked, 1, first - 1) .. string.rep(" ", last - first + 1) .. string.sub(masked, last + 1)
      position = last + 1
    end
  end
  take("|Hitem:(%d+)[^|]*|h%[[^|]*%]|h", true) -- ein ganzer Gegenstandslink
  take("|H%a+:(%d+)[^|]*|h%[[^|]*%]|h", false) -- Links anderer Art: ihre Zahlen sind keine Gegenstände
  take("|Hitem:(%d+)", true)
  take("[iI]tem:(%d+)", true)
  if not strict then
    take("%f[%d](%d%d%d+)%f[%D]", true)
  end
  table.sort(found, function(a, b)
    return a[1] < b[1]
  end)
  local ids = {}
  for _, entry in ipairs(found) do
    if validID(entry[2]) then
      ids[#ids + 1] = entry[2]
    end
  end
  return ids
end

-- Ist der Gegenstand einzigartig anlegbar und schon in einem Platz (außer except)? Dann gehört er nicht noch einmal ins Set.
function GearSet.takenUnique(slots, id, except)
  if Compat.itemUnique(id) ~= true then
    return false
  end
  for slot, other in pairs(slots) do
    if other == id and slot ~= except then
      return true
    end
  end
  return false
end

-- Verteilt Gegenstände nach ihrer Art auf freie Plätze (Kopfstück auf Kopf, Ring auf den ersten freien Fingerplatz ...).
-- slots: schon belegte Plätze (wird verändert). Liefert { placed = n, pending = { Nummern, noch nicht geladen }, unclear = { { id, why } } }.
-- why: "gearErrNotEquip" (kein Ausrüstungsgegenstand), "gearErrClass" (nicht für diese Klasse), "gearErrFull" (alle passenden Plätze belegt).
function GearSet.distribute(ids, slots, classToken)
  local result = { placed = 0, pending = {}, unclear = {} }
  for _, id in ipairs(ids) do
    local details = Compat.itemDetails(id)
    if GearSet.takenUnique(slots, id) then
      result.unclear[#result.unclear + 1] = { id = id, why = "gearErrUnique" }
    elseif not details then
      result.pending[#result.pending + 1] = id
    else
      local candidates = Gear.candidateSlots(details, classToken)
      local free
      for _, slot in ipairs(candidates) do
        local blocked = slot == 17 and slots[16] and Gear.isTwoHand(Compat.itemDetails(slots[16]))
        if not slots[slot] and not blocked then
          free = slot
          break
        end
      end
      if free then
        slots[free] = id
        result.placed = result.placed + 1
        if free == 16 and Gear.isTwoHand(details) then
          if slots[17] then
            result.cleared17 = true
          end
          slots[17] = nil -- eine Zweihandwaffe macht die Nebenhand frei
        end
      else
        local why = "gearErrFull"
        if #candidates == 0 then
          -- Passt er für keine Klasse irgendwohin, ist es kein Ausrüstungsgegenstand; sonst kann nur diese Klasse ihn nicht tragen
          local anyClass = Gear.candidateSlots(details, nil)
          why = (anyClass and #anyClass > 0) and "gearErrClass" or "gearErrNotEquip"
        end
        result.unclear[#result.unclear + 1] = { id = id, why = why }
      end
    end
  end
  return result
end

---------------------------------------------------------------------------
-- Die Ziel-Art
---------------------------------------------------------------------------

Goals.register({
  id = "gearset",
  order = 72,
  titleKey = "goalGearSetTitle",
  explainKey = "goalGearSetExplain",
  scope = "char",
  category = "gearset",
  spans = { long = true },
  icon = "Interface\\Icons\\INV_Chest_Plate06", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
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
    goal.slots = GearSet.cleanSlots(fields.slots)
    goal.param = GearSet.cleanName(goal.param) or goal.param
    if GearSet.count(goal.slots) == 0 then
      return "gearErrEmpty"
    end
  end,
  fields = function()
    return {}
  end,
})

---------------------------------------------------------------------------
-- Schätze: ein Gegenstand des Sets liegt bereit und ist nicht angelegt
---------------------------------------------------------------------------

local RULE = "gearSet"

local function run(ctx)
  local me = ctx.me
  if not me then
    return {}, { unavailable = "reasonNoData" }
  end
  -- Teile aller Sets (auch anderer eigener Charaktere: ein ungebundenes Stück kann für ein Twink-Set gekauft sein) nie zum Verkauf anbieten
  for id in pairs(GearSet.wantedIds(nil)) do
    ctx.shared.keep[id] = true
  end
  local sets = GearSet.listFor(ctx.myKey)
  if #sets == 0 then
    return {}
  end
  if type(me.equipped) ~= "table" then
    return {}, { unavailable = "reasonGearUnknown" }
  end
  -- Wo liegt was (Taschen vor Bank): erster Fundort je Gegenstand
  local wanted = {}
  for _, goal in ipairs(sets) do
    for _, id in pairs(type(goal.slots) == "table" and goal.slots or {}) do
      wanted[id] = true
    end
  end
  local where = {}
  ctx.eachItem(me, function(item, place)
    if wanted[item.id] and (place.container == "bags" or place.container == "bank") then
      local known = where[item.id]
      if not known or (known.where.container == "bank" and place.container == "bags") then
        where[item.id] = { item = item, where = place }
      end
    end
  end)
  local finds, done = {}, {}
  for _, goal in ipairs(sets) do
    local slots = type(goal.slots) == "table" and goal.slots or {}
    local states = GearSet.states(me, slots)
    for _, slot in ipairs(Gear.ALL_SLOTS) do
      local entry = states[slot]
      if entry and (entry.state == "bags" or entry.state == "bank") and not done[entry.id] and not ctx.shared.upgradeReported[entry.id] then
        local location = where[entry.id]
        if location then
          done[entry.id] = true
          local details = Compat.itemDetails(entry.id)
          local slotName = Gear.slotName(slot)
          local reason = string.format(entry.state == "bags" and L.gearSetFindBags or L.gearSetFindBank, goal.param or "?", slotName)
          finds[#finds + 1] = Treasures.newFind(RULE, entry.id, location.item.link, location.where, {
            title = details and details.name or string.format(L.itemN, tostring(entry.id)), score = 75, reason = reason,
            tooltipLink = location.item.link, slot = slot, forMe = true, action = "equip",
          })
        end
      end
    end
  end
  return finds
end

Treasures.register({
  id = RULE,
  order = 21, -- nach "Bessere Ausrüstung" (20): was dort schon gemeldet ist, kommt hier nicht noch einmal
  titleKey = "ruleGearSetTitle",
  explainKey = "ruleGearSetExplain",
  run = run,
})

-- Ändert sich ein Set (anlegen, ändern, entfernen), gilt die Fundliste der Schätze nicht mehr. Der Merker verhindert eine Schleife:
-- Treasures.invalidate ruft Goals.invalidate, und das ruft diesen Hörer noch einmal (dann ist alles gleich).
local lastSignature = ""

local function signature()
  local parts = {}
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "gearset" then
      local list = {}
      for slot, id in pairs(type(goal.slots) == "table" and goal.slots or {}) do
        list[#list + 1] = slot .. "=" .. tostring(id)
      end
      table.sort(list)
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
