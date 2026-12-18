local ADDON, ns = ...

-- GearPlanner (0.14.0): das Fenster "Ausrüstungsplaner". Man legt Platz für Platz fest, welchen Gegenstand man tragen will, und speichert das als
-- Ziel "Ausrüstungsset" (Goals/GearSet.lua). Die Figur ist wie das Charakterfenster aufgebaut: links Kopf bis Handgelenke, rechts Hände bis
-- Schmuck, in der Mitte der gewählte Platz mit Auswahl aus dem eigenen Bestand, darunter Waffenhand, Nebenhand und Fernkampf.
--
-- Belegen: einen Gegenstand auf den Platz ziehen, einen Platz wählen und einen Link mit Umschalt-Klick einsetzen (oder eine Gegenstandsnummer
-- tippen), oder aus dem eigenen Bestand wählen. "Aktuelle Ausrüstung übernehmen" ist der schnelle Anfang. Rechtsklick leert einen Platz, Strg-Klick
-- probiert ihn an (DressUpItemLink; Annahme, im Spiel prüfen). Geprüft wird, ob der Gegenstand an den Platz passt und ob die Klasse ihn tragen kann
-- (Gear.fits). Teilen: ein Textfeld zum Kopieren und Einlesen (Format "GH1:set:..."; auch eine beliebige Liste mit Links oder Nummern).
-- Das Fenster liest im Kampf nichts: es öffnet dort nicht, und ein offenes zeigt nur "Im Kampf geht das nicht". Namen von Sets und Gegenständen
-- sind Nutzerinhalt und gehen nie durch L.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals
local Hub = ns.Hub
local Theme = ns.Theme
local Gear = ns.Gear
local GearSet = ns.GearSet
local kit = Hub.kit

local makeText = kit.makeText
local newButton, newEdit, setButtonText, attachTip = kit.newButton, kit.newEdit, kit.setButtonText, kit.attachTip
local markSelected = kit.markSelected

local Planner = {}
ns.GearPlanner = Planner

local ui = {}
Planner.ui = ui

local WIN_W, WIN_H = 620, 764
local PAD = 16
local BTN, GAP = 40, 4
local LIST_ROWS = 6
local CENTER_X = PAD + BTN + 14
local CENTER_W = WIN_W - 2 * CENTER_X
local CONTENT_W = WIN_W - 2 * PAD
local FIGURE_Y = -122
local MAX_SHARE = 4000

local state = {
  uid = nil, name = "", slots = {}, saved = nil, suspended = false, allowHide = false, selected = nil, page = 1, message = nil, notes = {}, unchecked = {}, pendingIds = {}, pendingSince = {},
}
Planner.state = state

-- Der Name des Platzes für GetInventorySlotInfo (Annahme, im Spiel prüfen: liefert Platznummer und das Platzhalter-Symbol)
local SLOT_API = {
  [1] = "HeadSlot", [2] = "NeckSlot", [3] = "ShoulderSlot", [4] = "ShirtSlot", [5] = "ChestSlot", [6] = "WaistSlot", [7] = "LegsSlot",
  [8] = "FeetSlot", [9] = "WristSlot", [10] = "HandsSlot", [11] = "Finger0Slot", [12] = "Finger1Slot", [13] = "Trinket0Slot",
  [14] = "Trinket1Slot", [15] = "BackSlot", [16] = "MainHandSlot", [17] = "SecondaryHandSlot", [18] = "RangedSlot", [19] = "TabardSlot",
}

-- Farbrolle (Theme.lua) je Stand eines Platzes
local STATE_ROLE = { worn = "doneTo", bags = "hint", bank = "hint", mail = "hint", missing = "error", na = "dim", empty = "cardBorder", pending = "dim" }
local STATE_TEXT_ROLE = { worn = "doneText", bags = "hint", bank = "hint", mail = "hint", missing = "error", na = "dim", empty = "dim", pending = "dim" }

---------------------------------------------------------------------------
-- Hilfen
---------------------------------------------------------------------------

local function inCombat()
  return ns.inCombat()
end

local function myRec()
  local key = ns.charKey()
  return key and ns.db and ns.db.chars[key] or nil, key
end

local function classToken()
  local rec = myRec()
  return rec and type(rec.class) == "string" and rec.class or nil
end

local function className(token)
  local names = _G.LOCALIZED_CLASS_NAMES_MALE
  if type(token) == "string" and type(names) == "table" and type(names[token]) == "string" then
    return names[token]
  end
  return (type(token) == "string" and token ~= "") and string.lower(token) or L.gearClassFallback
end

local function setEnabled(button, enabled)
  Compat.callMethod(button, "SetEnabled", enabled)
end

-- Meldung (Text mit Muster, wird bei jedem Zeichnen neu in der Sprache gebaut)
local function say(key, ...)
  state.message = key and { key = key, args = { ... } } or nil
end

local function messageText()
  local message = state.message
  if not message then
    return ""
  end
  local pattern = L[message.key]
  if select("#", unpack(message.args)) == 0 then
    return pattern
  end
  return string.format(pattern, unpack(message.args))
end
Planner.messageText = messageText

-- Der Satz zu einem Ablehnungsgrund von Gear.fits (oder GearSet.distribute): Name des Gegenstands, Platz, Klasse
local function reasonText(reason, name, slot)
  if reason == "gearErrSlot" then
    return string.format(L.gearErrSlot, name, Gear.slotName(slot))
  elseif reason == "gearErrClass" then
    return string.format(L.gearErrClass, name, className(classToken()))
  elseif reason == "gearErrDual" or reason == "gearErrNotEquip" or reason == "gearErrFull" or reason == "gearErrUnique" then
    return string.format(L[reason], name)
  end
  return L.gearErrNoItem
end

-- Eine Gegenstandsnummer aus der Eingabe: Zahl, Link oder "item:123" (hier genügt jede Zahl)
local function parseInput(input)
  if type(input) == "number" then
    return GearSet.validID(input) and input or nil
  end
  if type(input) ~= "string" then
    return nil
  end
  local plain = string.match(input, "^%s*(%d+)%s*$")
  if plain then
    local id = tonumber(plain)
    return GearSet.validID(id) and id or nil
  end
  return GearSet.idsFromText(input, true)[1]
end

local function itemName(id)
  return GearSet.itemName(id)
end

-- Ist die Hauptwaffe eine Zweihandwaffe, bleibt die Nebenhand leer (Wunsch zu viel). Liefert true, wenn etwas geleert wurde.
local function normalizeHands()
  if state.slots[16] and state.slots[17] and Gear.isTwoHand(Compat.itemDetails(state.slots[16])) then
    state.slots[17] = nil
    state.unchecked[17] = nil
    return true
  end
  return false
end

---------------------------------------------------------------------------
-- Das Set im Entwurf ändern (ohne Fenster: auch für die Prüfungen)
---------------------------------------------------------------------------

local render

-- Neuer Name für ein neues Set: "Mein Set", bei Bedarf "Mein Set 2" ...
local function freshName()
  local _, key = myRec()
  local taken = {}
  for _, goal in ipairs(GearSet.listFor(key)) do
    taken[goal.param] = true
  end
  local name, n = L.gearDefaultName, 1
  while taken[name] do
    n = n + 1
    name = L.gearDefaultName .. " " .. n
  end
  return name
end

-- Beginnt einen Entwurf: mit uid das gespeicherte Set, sonst ein leeres. Liefert true oder false und einen Fehlertext.
-- Was zuletzt gespeichert (oder geladen) war: damit erkennt der Planer ungespeicherte Änderungen
local function snapshot()
  local copy = {}
  for slot, id in pairs(state.slots) do
    copy[slot] = id
  end
  state.saved = { name = state.name, slots = copy }
end

function Planner.isDirty()
  local saved = state.saved
  if not saved then
    return false
  end
  if saved.name ~= state.name then
    return true
  end
  for slot, id in pairs(state.slots) do
    if saved.slots[slot] ~= id then
      return true
    end
  end
  for slot in pairs(saved.slots) do
    if state.slots[slot] == nil then
      return true
    end
  end
  return false
end

function Planner.load(uid)
  state.selected, state.page, state.message, state.notes, state.unchecked, state.pendingIds = nil, 1, nil, {}, {}, {}
  state.pendingSince = {}
  if uid then
    local goal = GearSet.byUid(uid)
    if not goal then
      state.uid, state.name, state.slots = nil, freshName(), {}
      snapshot()
      return false, L.gearErrGone
    end
    local _, key = myRec()
    if goal.char ~= key then
      local rec = ns.db and ns.db.chars[goal.char]
      return false, string.format(L.gearErrOtherChar, rec and rec.name or tostring(goal.char))
    end
    state.uid, state.name, state.slots = uid, goal.param or "", GearSet.cleanSlots(goal.slots)
    snapshot()
    return true
  end
  state.uid, state.name, state.slots = nil, freshName(), {}
  state.saved = { name = state.name, slots = {} } -- ein neues Set ist erst "geändert", wenn etwas drinsteht
  return true
end

-- Merkt eine Ablehnung: Meldung unten im Fenster (mit Muster, in der Sprache beim Zeichnen) und den Satz als Rückgabe
local function refuse(reason, name, slot)
  local args
  if reason == "gearErrSlot" then
    args = { name, Gear.slotName(slot) }
  elseif reason == "gearErrClass" then
    args = { name, className(classToken()) }
  elseif reason == "gearErrDual" or reason == "gearErrNotEquip" or reason == "gearErrFull" or reason == "gearErrUnique" then
    args = { name }
  elseif reason == "gearErrTwoHand" then
    args = {}
  else
    reason, args = "gearErrNoItem", {}
  end
  state.message = { key = reason, args = args }
  return false, string.format(L[reason], unpack(args))
end

-- Gegenstand an einen Platz setzen. input: Zahl, Link oder Text mit Nummer. Liefert true (und einen Hinweis, wenn nebenbei etwas geleert wurde),
-- oder false und einen Satz, warum es nicht geht.
function Planner.assign(slot, input)
  if inCombat() then
    return false, L.goalErrCombat
  end
  if not Gear.isSlot(slot) then
    return refuse("gearErrNoItem")
  end
  local id = parseInput(input)
  if not id then
    return refuse("gearErrNoItem")
  end
  local details = Compat.itemDetails(id)
  local fits, reason = Gear.fits(details, slot, classToken())
  local name = itemName(id)
  if fits == false then
    return refuse(reason, name, slot)
  end
  if slot == 17 and state.slots[16] and Gear.isTwoHand(Compat.itemDetails(state.slots[16])) then
    return refuse("gearErrTwoHand")
  end
  if GearSet.takenUnique(state.slots, id, slot) then
    return refuse("gearErrUnique", name)
  end
  state.slots[slot] = id
  state.unchecked[slot] = (fits == nil) and id or nil -- noch nicht geladen: wird geprüft, sobald das Spiel ihn liefert
  if fits == nil then
    Planner.watchPending()
  end
  state.selected = slot
  if slot == 16 and Gear.isTwoHand(details) and state.slots[17] then
    state.slots[17] = nil
    state.unchecked[17] = nil
    state.message = { key = "gearMsgSetTwoHand", args = { name, Gear.slotName(slot) } }
    return true, string.format(L.gearMsgSetTwoHand, name, Gear.slotName(slot))
  end
  state.message = { key = "gearMsgSet", args = { name, Gear.slotName(slot) } }
  return true
end

function Planner.clear(slot)
  if not state.slots[slot] then
    return false
  end
  state.slots[slot] = nil
  state.unchecked[slot] = nil
  say("gearMsgCleared", Gear.slotName(slot))
  return true
end

function Planner.clearAll()
  state.slots, state.unchecked, state.pendingIds, state.notes = {}, {}, {}, {}
  say("gearMsgClearedAll")
end

-- Die angelegte Ausrüstung als Start (ersetzt den Entwurf). Liefert die Anzahl der übernommenen Plätze.
function Planner.adoptEquipped()
  if inCombat() then
    return 0
  end
  local rec = myRec()
  if not rec or type(rec.equipped) ~= "table" then
    say("gearErrNoEquipped")
    return 0
  end
  state.slots, state.unchecked, state.pendingIds, state.notes = {}, {}, {}, {}
  local count = 0
  for slot = 1, 19 do
    local entry = rec.equipped[slot]
    if type(entry) == "table" and GearSet.validID(entry.id) then
      state.slots[slot] = entry.id
      count = count + 1
    end
  end
  normalizeHands()
  say("gearMsgAdopted", count)
  return count
end

-- Probiert einen Platz an (oder alle Plätze mit slot = nil). Annahme, im Spiel prüfen: DressUpItemLink(link) öffnet die Anprobe und legt
-- den Gegenstand dort an; der Gegenstand muss das Spiel schon kennen. Liefert, wie viele Aufrufe geschickt wurden.
function Planner.tryOn(slot)
  if inCombat() then
    return 0
  end
  if not Compat.has("DressUpItemLink") then
    say("gearMsgTryUnavailable")
    return 0
  end
  local sent = 0
  for _, s in ipairs(Gear.ALL_SLOTS) do
    if state.slots[s] and (slot == nil or slot == s) then
      if pcall(DressUpItemLink, "item:" .. state.slots[s]) then
        sent = sent + 1
      end
    end
  end
  if sent == 0 then
    say("gearMsgTryNone")
  else
    say("gearMsgTried", sent)
  end
  return sent
end

-- Der Text zum Teilen
function Planner.exportText()
  return GearSet.exportText(state.name, state.slots)
end

-- Liest einen Text ein: das eigene Format ersetzt Name und Plätze, jede andere Liste mit Links oder Nummern füllt die freien Plätze.
-- Liefert true, wenn etwas übernommen wurde oder noch geladen wird, sonst false.
function Planner.importText(text)
  if inCombat() then
    return false
  end
  state.notes = {}
  local class = classToken()
  local parsed = GearSet.parseExport(text)
  if parsed then
    local slots, rejected, count = {}, parsed.skipped, 0
    local unchecked = {}
    for _, slot in ipairs(Gear.ALL_SLOTS) do
      local id = parsed.slots[slot]
      if id then
        local fits, reason = Gear.fits(Compat.itemDetails(id), slot, class)
        if fits == false then
          rejected = rejected + 1
          state.notes[#state.notes + 1] = reasonText(reason, itemName(id), slot)
        elseif GearSet.takenUnique(slots, id, slot) then
          -- 0.14.1: ein einzigartiger Gegenstand gehört nur einmal ins Set (nur mit Auskunft des Spiels; unbekannt: zulassen, nicht raten)
          rejected = rejected + 1
          state.notes[#state.notes + 1] = reasonText("gearErrUnique", itemName(id), slot)
        else
          slots[slot] = id
          unchecked[slot] = (fits == nil) and id or nil
          count = count + 1
        end
      end
    end
    state.slots, state.unchecked, state.pendingIds = slots, unchecked, {}
    Planner.watchPending()
    if parsed.name then
      state.name = parsed.name
    end
    normalizeHands()
    say("gearMsgImported", count, rejected)
    return count > 0
  end
  local ids = GearSet.idsFromText(text)
  if #ids == 0 then
    say("gearMsgImportNone")
    return false
  end
  local result = GearSet.distribute(ids, state.slots, class)
  for _, entry in ipairs(result.unclear) do
    state.notes[#state.notes + 1] = reasonText(entry.why, itemName(entry.id), 1)
  end
  if result.cleared17 then
    state.notes[#state.notes + 1] = L.gearNoteTwoHandList
  end
  for _, id in ipairs(result.pending) do
    state.pendingIds[#state.pendingIds + 1] = id
  end
  Planner.watchPending()
  say("gearMsgImportList", result.placed, #result.unclear, #result.pending)
  return result.placed > 0 or #result.pending > 0
end

-- Steht derselbe einzigartige Gegenstand schon an einem früheren Platz? (nur mit Auskunft des Spiels)
local function earlierUnique(slot, id)
  if Compat.itemUnique(id) ~= true then
    return false
  end
  for _, other in ipairs(Gear.ALL_SLOTS) do
    if other == slot then
      return false
    end
    if state.slots[other] == id then
      return true
    end
  end
  return false
end

-- Das Spiel hat Gegenstände nachgeliefert: noch nicht geladene Einlesungen verteilen, ungeprüfte Plätze prüfen. Liefert true, wenn sich etwas geändert hat.
function Planner.revalidate()
  if inCombat() then
    return false
  end
  local changed = false
  local class = classToken()
  local removed = {}
  for _, slot in ipairs(Gear.ALL_SLOTS) do
    local id = state.unchecked[slot]
    if id then
      if state.slots[slot] ~= id then
        state.unchecked[slot] = nil
      else
        local details = Compat.itemDetails(id)
        if details then
          state.unchecked[slot] = nil
          local fits, reason = Gear.fits(details, slot, class)
          if fits == false then
            state.slots[slot] = nil
            removed[#removed + 1] = reasonText(reason, itemName(id), slot)
            changed = true
          elseif earlierUnique(slot, id) then
            -- 0.14.1: erst jetzt bekannt, dass er einzigartig ist: der spätere Platz fällt weg
            state.slots[slot] = nil
            removed[#removed + 1] = reasonText("gearErrUnique", itemName(id), slot)
            changed = true
          end
        end
      end
    end
  end
  for _, text in ipairs(removed) do
    state.notes[#state.notes + 1] = text
  end
  if #state.pendingIds > 0 then
    local result = GearSet.distribute(state.pendingIds, state.slots, class)
    if #result.pending < #state.pendingIds then
      changed = true
    end
    state.pendingIds = result.pending
    for _, entry in ipairs(result.unclear) do
      state.notes[#state.notes + 1] = reasonText(entry.why, itemName(entry.id), 1)
    end
    if changed then
      say("gearMsgImportList", result.placed, #result.unclear, #result.pending)
    end
  end
  if normalizeHands() then
    changed = true
  end
  return changed
end

-- Ein Gegenstand, den das Spiel nach etwa 30 Sekunden noch nicht geliefert hat, gibt es vermutlich nicht: er wird mit einem Hinweis entfernt.
-- 0.14.1: Die Frist läuft für jede Nummer einzeln ab ihrem Eintreffen (pendingSince), nicht für die ganze Liste: eine später dazugekommene
-- Nummer bekommt ihre vollen 30 Sekunden, und abgelaufen sind nur die, die wirklich so lange warten.
local PENDING_WAIT = 30

local function clock()
  return (type(GetTime) == "function") and GetTime() or nil
end

-- Schlüssel des Wartens: "s<Platz>:<Nummer>" für einen Platz, "i<Nummer>" für eine Nummer der Liste
local function pendingKeys()
  local keys = {}
  for slot, id in pairs(state.unchecked) do
    if state.slots[slot] == id then
      keys["s" .. slot .. ":" .. id] = id
    end
  end
  for _, id in ipairs(state.pendingIds) do
    keys["i" .. id] = id
  end
  return keys
end

-- Hält die Eintreffzeiten aktuell: neue Einträge bekommen jetzt, wer nicht mehr wartet, wird vergessen
local function stampPending()
  local keys, now = pendingKeys(), clock()
  state.pendingSince = state.pendingSince or {}
  for key in pairs(state.pendingSince) do
    if not keys[key] then
      state.pendingSince[key] = nil
    end
  end
  for key in pairs(keys) do
    if state.pendingSince[key] == nil then
      state.pendingSince[key] = now or 0
    end
  end
  return keys, now
end

function Planner.expirePending()
  if inCombat() then
    Planner.watchPending()
    return false
  end
  local keys, now = stampPending()
  -- Ohne Uhr (GetTime fehlt) gilt die alte Regel: alles Wartende ist abgelaufen
  local function expired(key)
    return now == nil or now - (state.pendingSince[key] or 0) >= PENDING_WAIT
  end
  local changed = false
  for slot, id in pairs(state.unchecked) do
    if state.slots[slot] == id and expired("s" .. slot .. ":" .. id) and not Compat.itemDetails(id) then
      state.slots[slot], state.unchecked[slot] = nil, nil
      state.notes[#state.notes + 1] = string.format(L.gearNoteUnknownId, id)
      changed = true
    end
  end
  local stay = {}
  for _, id in ipairs(state.pendingIds) do
    if not expired("i" .. id) and not Compat.itemDetails(id) then
      stay[#stay + 1] = id
    elseif not Compat.itemDetails(id) then
      state.notes[#state.notes + 1] = string.format(L.gearNoteUnknownId, id)
      changed = true
    end
  end
  state.pendingIds = stay
  stampPending()
  if changed then
    render()
  end
  Planner.watchPending() -- wer noch wartet, bekommt seine eigene Frist
  return changed
end

-- Merkt sich, dass noch Gegenstände geladen werden: jede Nummer wird nach 30 Sekunden ab ihrem Eintreffen als unbekannt gezeigt
function Planner.watchPending()
  if next(state.unchecked) == nil and #state.pendingIds == 0 then
    return
  end
  local keys, now = stampPending()
  local nextIn = PENDING_WAIT
  if now ~= nil then
    nextIn = nil
    for key in pairs(keys) do
      local left = PENDING_WAIT - (now - (state.pendingSince[key] or now))
      if nextIn == nil or left < nextIn then
        nextIn = left
      end
    end
    nextIn = math.max(1, math.min(PENDING_WAIT, nextIn or PENDING_WAIT))
  end
  ns.schedule("gearplanner:pending", nextIn, function()
    ns.safe("gearplanner:expire", Planner.expirePending)
  end)
end

-- Speichert den Entwurf: legt das Ziel an oder ändert es. Liefert das Ziel oder nil und einen Fehler-Schlüssel.
function Planner.save()
  if inCombat() then
    say("goalErrCombat")
    return nil, "goalErrCombat"
  end
  -- Ein Set, das inzwischen entfernt wurde, wird neu angelegt
  if state.uid and not GearSet.byUid(state.uid) then
    state.uid = nil
  end
  local goal, err = GearSet.save(state.uid, state.name, state.slots)
  if not goal then
    state.message = { key = (err and L[err]) and err or "goalErrParam", args = {} }
    return nil, err
  end
  state.uid = goal.uid
  state.name = goal.param
  snapshot()
  say("gearMsgSaved", goal.param)
  if Hub.refreshGoals then
    Hub.refreshGoals()
  end
  return goal
end

---------------------------------------------------------------------------
-- Ansicht eines Platzes
---------------------------------------------------------------------------

-- Was der Planer über einen Platz zeigt: { slot, name, id, itemName, state, lines }. state: "empty", "pending" (Gegenstand noch nicht geladen),
-- sonst der Stand aus GearSet.states ("worn", "bags", "bank", "mail", "missing", "na").
local function viewOf(slot, states)
  local view = { slot = slot, name = Gear.slotName(slot), id = state.slots[slot], state = "empty", lines = {} }
  if not view.id then
    view.lines[1] = L.gearSlotEmpty
    return view
  end
  view.itemName = itemName(view.id)
  local entry = states[slot]
  view.state = entry and entry.state or "missing"
  if state.unchecked[slot] and not Compat.itemDetails(view.id) then
    view.state = "pending"
  end
  local text = {
    worn = L.gearStateWorn, bags = L.gearStateBags, bank = L.gearStateBank, mail = L.gearStateMail, missing = L.gearStateMissing,
    na = L.gearStateNa, pending = L.gearStatePending,
  }
  view.lines[1] = text[view.state]
  if view.state == "missing" then
    view.lines[2] = GearSet.sourceHint(view.id)
  end
  return view
end

-- Gegenstände aus dem eigenen Bestand (angelegt, Taschen, Bank, Post), die an diesen Platz passen: Liste { id, label }
function Planner.candidates(slot)
  local rec = myRec()
  local out, seen = {}, {}
  if not rec or not slot then
    return out
  end
  local class = classToken()
  local function add(id, whereKey)
    if type(id) == "number" and not seen[id] then
      local details = Compat.itemDetails(id)
      if details and Gear.fits(details, slot, class) == true then
        seen[id] = true
        out[#out + 1] = { id = id, name = details.name or itemName(id), label = string.format(L.gearCandidate, details.name or itemName(id), L[whereKey]) }
      end
    end
  end
  for _, entry in pairs(type(rec.equipped) == "table" and rec.equipped or {}) do
    if type(entry) == "table" then
      add(entry.id, "gearWhereWorn")
    end
  end
  for _, container in ipairs({ "bags", "bank", "mail" }) do
    for _, item in ipairs(type(rec[container]) == "table" and rec[container] or {}) do
      if type(item) == "table" and #out < 300 then
        add(item.id, container == "bags" and "gearWhereBags" or (container == "bank" and "gearWhereBank" or "gearWhereMail"))
      end
    end
  end
  table.sort(out, function(a, b)
    return a.name < b.name
  end)
  return out
end

---------------------------------------------------------------------------
-- Fenster
---------------------------------------------------------------------------

local function slotTip(slot)
  local rec = myRec()
  local view = viewOf(slot, GearSet.states(rec or {}, state.slots))
  local lines = { view.name }
  if view.itemName then
    lines[#lines + 1] = view.itemName
  end
  for _, line in ipairs(view.lines) do
    lines[#lines + 1] = line
  end
  lines[#lines + 1] = L.gearSlotHowTo
  return lines, view.id and ("item:" .. view.id) or nil
end

local function onDrop(slot)
  if inCombat() or not Compat.has("GetCursorInfo") then
    return
  end
  local ok, kind, id = pcall(GetCursorInfo)
  if not ok or kind ~= "item" or type(id) ~= "number" then
    return
  end
  Planner.assign(slot, id)
  if Compat.has("ClearCursor") then
    pcall(ClearCursor)
  end
  render()
end

local function holdsItem()
  if not Compat.has("GetCursorInfo") then
    return false
  end
  local ok, kind = pcall(GetCursorInfo)
  return ok and kind == "item"
end

local function ctrlDown()
  if not Compat.has("IsControlKeyDown") then
    return false
  end
  local ok, down = pcall(IsControlKeyDown)
  return ok and down == true
end

local function onSlotClick(slot, mouse)
  if inCombat() then
    return
  end
  if holdsItem() then
    onDrop(slot) -- ein Gegenstand am Mauszeiger wird abgelegt
    return
  end
  if mouse == "RightButton" then
    Planner.clear(slot)
  elseif ctrlDown() then
    if state.slots[slot] then
      Planner.tryOn(slot)
    end
  else
    state.selected = slot
    state.page = 1
    -- Nur ein Umschalt-Klick auf den Platz setzt den Fokus ins Feld (dann landet der nächste Umschalt-Klick auf einen Gegenstand dort);
    -- ein normaler Klick wählt nur den Platz
    if ui.itemEdit and Compat.has("IsShiftKeyDown") then
      local okShift, shift = pcall(IsShiftKeyDown)
      if okShift and shift == true then
        Compat.callMethod(ui.itemEdit, "SetFocus")
      end
    end
  end
  render()
end

local function newSlotButton(slot)
  local button = newButton(ui.frame, BTN, BTN, function(_, mouse)
    onSlotClick(slot, mouse)
  end, "normal")
  pcall(button.RegisterForClicks, button, "LeftButtonUp", "RightButtonUp")
  button.slot = slot
  button.icon = Theme.icon(button, BTN - 12)
  button.icon:SetPoint("CENTER", button, "CENTER", 0, 2)
  local ok, bar = pcall(button.CreateTexture, button, nil, "OVERLAY")
  if ok and type(bar) == "table" then
    bar:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 3, 3)
    bar:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -3, 3)
    bar:SetHeight(4)
    button.bar = bar
  end
  button:SetScript("OnReceiveDrag", function()
    ns.safe("gearplanner:drop", onDrop, slot)
  end)
  attachTip(button, function()
    if inCombat() then
      return L.goalErrCombat
    end
    return slotTip(slot)
  end)
  return button
end

-- Das Platzhalter-Symbol eines leeren Platzes (Annahme, im Spiel prüfen: GetInventorySlotInfo liefert den Pfad als zweiten Wert)
local function placeholderIcon(slot)
  local name = SLOT_API[slot]
  if not name or not Compat.has("GetInventorySlotInfo") then
    return nil
  end
  local ok, _, texture = pcall(GetInventorySlotInfo, name)
  return (ok and type(texture) == "string") and texture or nil
end

-- Gegenstand per Link ins Feld einsetzen (Umschalt-Klick im Spiel), wenn eines unserer Felder den Fokus hat
local lastInserted, lastInsertedAt = nil, 0

local function onInsertLink(link)
  if type(link) ~= "string" then
    return
  end
  local now = (type(GetTime) == "function") and GetTime() or 0
  if link == lastInserted and now - lastInsertedAt < 0.2 then
    return
  end
  for _, box in ipairs(ui.editBoxes or {}) do
    local okFocus, focused = Compat.callMethod(box, "HasFocus")
    local okShown, visible = Compat.callMethod(box, "IsVisible")
    if okFocus and focused == true and okShown and visible == true then
      lastInserted, lastInsertedAt = link, now
      Compat.callMethod(box, "Insert", link)
      return
    end
  end
end

local function hookLinks()
  if not Compat.has("hooksecurefunc") then
    return
  end
  local function handler(link)
    ns.safe("gearplanner:link", onInsertLink, link)
  end
  if Compat.has("ChatEdit_InsertLink") then
    pcall(hooksecurefunc, "ChatEdit_InsertLink", handler)
  end
  if Compat.has("ChatFrameUtil.InsertLink") then
    pcall(hooksecurefunc, _G.ChatFrameUtil, "InsertLink", handler)
  end
end

local function applyItemEdit()
  if not ui.itemEdit then
    return
  end
  local text = ui.itemEdit:GetText()
  if text == "" then
    return
  end
  if not state.selected then
    say("gearMsgPickSlot")
    render()
    return
  end
  local ok = Planner.assign(state.selected, text)
  if ok then
    ui.itemEdit:SetText("")
  end
  render()
end

local function build()
  ui.editBoxes = {}
  ui.slotButtons = {}
  local frame, _, win = Theme.newWindow("GoalHubGearPlanner", UIParent, { sheet = true, head = true, title = true, close = true, alpha = 0.97, titleY = -12,
    onClose = function()
      ui.frame:Hide()
    end })
  ui.frame, ui.win, ui.title = frame, win, win.title
  frame:SetSize(WIN_W, WIN_H)
  frame:SetPoint("CENTER", UIParent, "CENTER", 0, 10)
  pcall(frame.SetFrameStrata, frame, "DIALOG")
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetClampedToScreen(true)
  frame:SetScript("OnDragStart", function(self)
    self:StartMoving()
  end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
  end)

  -- Kopf: Erklärung und Name
  ui.intro = makeText(frame, "intro")
  ui.intro:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -36)
  ui.intro:SetWidth(CONTENT_W)
  ui.intro:SetHeight(40)
  pcall(ui.intro.SetWordWrap, ui.intro, true)
  pcall(ui.intro.SetMaxLines, ui.intro, 3)
  ui.nameLabel = makeText(frame, "label")
  ui.nameLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -78)
  ui.nameLabel:SetWidth(110)
  ui.nameEdit = newEdit(frame, 260, 40, function(text, byUser)
    if byUser then
      state.name = text
    end
  end)
  ui.nameEdit:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 112, -74)
  ui.progress = makeText(frame, "line")
  ui.progress:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 112, -100)
  ui.progress:SetWidth(CONTENT_W - 112)

  -- Die Figur: links, rechts, unten
  for index, slot in ipairs(Gear.LEFT_SLOTS) do
    local button = newSlotButton(slot)
    button:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, FIGURE_Y - (index - 1) * (BTN + GAP))
    ui.slotButtons[slot] = button
  end
  for index, slot in ipairs(Gear.RIGHT_SLOTS) do
    local button = newSlotButton(slot)
    button:SetPoint("TOPLEFT", frame, "TOPLEFT", WIN_W - PAD - BTN, FIGURE_Y - (index - 1) * (BTN + GAP))
    ui.slotButtons[slot] = button
  end
  local bottomX = CENTER_X + (CENTER_W - (3 * BTN + 2 * GAP)) / 2
  for index, slot in ipairs(Gear.BOTTOM_SLOTS) do
    local button = newSlotButton(slot)
    button:SetPoint("TOPLEFT", frame, "TOPLEFT", bottomX + (index - 1) * (BTN + GAP), FIGURE_Y - 300)
    ui.slotButtons[slot] = button
  end

  -- Die Mitte: der gewählte Platz
  ui.slotTitle = makeText(frame, "rowTitle")
  ui.slotTitle:SetPoint("TOPLEFT", frame, "TOPLEFT", CENTER_X, FIGURE_Y)
  ui.slotTitle:SetWidth(CENTER_W)
  ui.slotItem = makeText(frame, "line")
  ui.slotItem:SetPoint("TOPLEFT", frame, "TOPLEFT", CENTER_X, FIGURE_Y - 18)
  ui.slotItem:SetWidth(CENTER_W)
  ui.slotHint = makeText(frame, "note")
  ui.slotHint:SetPoint("TOPLEFT", frame, "TOPLEFT", CENTER_X, FIGURE_Y - 34)
  ui.slotHint:SetWidth(CENTER_W)
  ui.slotHint:SetHeight(28)
  pcall(ui.slotHint.SetWordWrap, ui.slotHint, true)
  pcall(ui.slotHint.SetMaxLines, ui.slotHint, 2)
  ui.itemLabel = makeText(frame, "label")
  ui.itemLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", CENTER_X, FIGURE_Y - 68)
  ui.itemLabel:SetWidth(CENTER_W)
  ui.itemEdit = newEdit(frame, CENTER_W - 100, 300, function(text)
    if string.find(text, "|Hitem:", 1, true) then
      ns.safe("gearplanner:itemlink", applyItemEdit)
    end
  end)
  ui.itemEdit:SetPoint("TOPLEFT", frame, "TOPLEFT", CENTER_X, FIGURE_Y - 84)
  ui.itemEdit:HookScript("OnEnterPressed", function()
    ns.safe("gearplanner:itementer", applyItemEdit)
  end)
  ui.editBoxes[#ui.editBoxes + 1] = ui.itemEdit
  ui.itemSet = newButton(frame, 94, 22, applyItemEdit, "small")
  ui.itemSet:SetPoint("LEFT", ui.itemEdit, "RIGHT", 6, 0)
  ui.listLabel = makeText(frame, "label")
  ui.listLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", CENTER_X, FIGURE_Y - 116)
  ui.listLabel:SetWidth(CENTER_W)
  ui.listRows = {}
  for index = 1, LIST_ROWS do
    local row = newButton(frame, CENTER_W, 22, function()
      local entry = ui.listRows[index].entry
      if entry and state.selected then
        Planner.assign(state.selected, entry.id)
        render()
      end
    end, "small")
    row:SetPoint("TOPLEFT", frame, "TOPLEFT", CENTER_X, FIGURE_Y - 132 - (index - 1) * 24)
    ui.listRows[index] = row
  end
  ui.listEmpty = makeText(frame, "note")
  ui.listEmpty:SetPoint("TOPLEFT", frame, "TOPLEFT", CENTER_X + 4, FIGURE_Y - 136)
  ui.listEmpty:SetWidth(CENTER_W - 8)
  ui.listEmpty:SetHeight(40)
  pcall(ui.listEmpty.SetWordWrap, ui.listEmpty, true)
  ui.prev = newButton(frame, 90, 20, function()
    state.page = math.max(1, state.page - 1)
    render()
  end, "small")
  ui.prev:SetPoint("TOPLEFT", frame, "TOPLEFT", CENTER_X, FIGURE_Y - 132 - LIST_ROWS * 24 - 2)
  ui.next = newButton(frame, 90, 20, function()
    state.page = state.page + 1
    render()
  end, "small")
  ui.next:SetPoint("LEFT", ui.prev, "RIGHT", 6, 0)
  ui.pageText = makeText(frame, "note")
  ui.pageText:SetPoint("LEFT", ui.next, "RIGHT", 8, 0)
  ui.pageText:SetWidth(120)

  -- Unter der Figur: Aktionen
  local actionY = FIGURE_Y - 8 * (BTN + GAP) - 8
  ui.adopt = newButton(frame, 230, 24, function()
    Planner.adoptEquipped()
    render()
  end, "normal")
  ui.adopt:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, actionY)
  ui.tryAll = newButton(frame, 190, 24, function()
    Planner.tryOn(nil)
    render()
  end, "normal")
  ui.tryAll:SetPoint("LEFT", ui.adopt, "RIGHT", 6, 0)
  ui.clearAll = newButton(frame, 130, 24, function()
    Planner.clearAll()
    render()
  end, "normal")
  ui.clearAll:SetPoint("LEFT", ui.tryAll, "RIGHT", 6, 0)
  ui.howTo = makeText(frame, "note")
  ui.howTo:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, actionY - 30)
  ui.howTo:SetWidth(CONTENT_W)
  ui.howTo:SetHeight(28)
  pcall(ui.howTo.SetWordWrap, ui.howTo, true)
  pcall(ui.howTo.SetMaxLines, ui.howTo, 2)

  -- Teilen
  local shareY = actionY - 66
  ui.shareLabel = makeText(frame, "label")
  ui.shareLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, shareY)
  ui.shareLabel:SetWidth(CONTENT_W)
  -- Mehrzeilig in einem Scroll-Feld (Annahme, im Spiel prüfen: ein EditBox mit SetMultiLine als Kind eines ScrollFrame ohne Vorlage, wie bei
  -- Textfeldern anderer Addons; das Mausrad blättert)
  ui.shareScroll = CreateFrame("ScrollFrame", nil, frame)
  ui.shareScroll:SetSize(CONTENT_W, 44)
  ui.shareScroll:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, shareY - 16)
  ui.share = newEdit(ui.shareScroll, CONTENT_W, MAX_SHARE, nil)
  ui.share:SetHeight(44)
  pcall(ui.share.SetMultiLine, ui.share, true)
  pcall(ui.shareScroll.SetScrollChild, ui.shareScroll, ui.share)
  pcall(ui.shareScroll.EnableMouseWheel, ui.shareScroll, true)
  ui.shareScroll:SetScript("OnMouseWheel", function(self, delta)
    local okGet, current = pcall(self.GetVerticalScroll, self)
    if okGet and type(current) == "number" then
      pcall(self.SetVerticalScroll, self, math.max(0, current - delta * 14))
    end
  end)
  ui.editBoxes[#ui.editBoxes + 1] = ui.share
  ui.shareMake = newButton(frame, 170, 22, function()
    ui.share:SetText(Planner.exportText())
    Compat.callMethod(ui.share, "SetFocus")
    Compat.callMethod(ui.share, "HighlightText")
    say("gearMsgExported")
    render()
  end, "small")
  ui.shareMake:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, shareY - 66)
  ui.shareRead = newButton(frame, 170, 22, function()
    Planner.importText(ui.share:GetText())
    render()
  end, "small")
  ui.shareRead:SetPoint("LEFT", ui.shareMake, "RIGHT", 6, 0)
  ui.shareWhy = makeText(frame, "note")
  ui.shareWhy:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, shareY - 92)
  ui.shareWhy:SetWidth(CONTENT_W)
  ui.shareWhy:SetHeight(28)
  pcall(ui.shareWhy.SetWordWrap, ui.shareWhy, true)
  pcall(ui.shareWhy.SetMaxLines, ui.shareWhy, 2)

  -- Meldung, Hinweise zum Einlesen und Fuß
  ui.message = makeText(frame, "rowTitle")
  ui.message:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -678)
  ui.message:SetWidth(CONTENT_W)
  ui.notes = makeText(frame, "note")
  ui.notes:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -696)
  ui.notes:SetWidth(CONTENT_W)
  ui.notes:SetHeight(28)
  pcall(ui.notes.SetWordWrap, ui.notes, true)
  pcall(ui.notes.SetMaxLines, ui.notes, 2)
  ui.close = newButton(frame, 130, 24, function()
    frame:Hide()
  end)
  ui.close:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 14)
  ui.save = newButton(frame, 200, 24, function()
    Planner.save()
    render()
  end, "primary")
  ui.save:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 14)

  attachTip(ui.adopt, function()
    return L.gearAdoptWhy
  end)
  attachTip(ui.tryAll, function()
    return L.gearTryAllWhy
  end)
  attachTip(ui.clearAll, function()
    return L.gearClearAllWhy
  end)
  attachTip(ui.itemSet, function()
    return L.gearItemSetWhy
  end)
  attachTip(ui.shareMake, function()
    return L.gearShareMakeWhy
  end)
  attachTip(ui.shareRead, function()
    return L.gearShareReadWhy
  end)
  attachTip(ui.save, function()
    return L.gearSaveWhy
  end)
  attachTip(ui.close, function()
    return L.gearCloseWhy
  end)
  -- Rückfrage bei ungespeicherten Änderungen (Verwerfen / Zurück), eigenes kleines Fenster im Stil der anderen
  ui.confirm = CreateFrame("Frame", nil, frame)
  ui.confirm:SetSize(380, 120)
  ui.confirm:SetPoint("CENTER", frame, "CENTER", 0, 0)
  pcall(ui.confirm.SetFrameStrata, ui.confirm, "FULLSCREEN_DIALOG")
  ui.confirm:EnableMouse(true)
  Theme.window(ui.confirm, { popup = true, alpha = 0.99 })
  ui.confirmText = makeText(ui.confirm, "rowTitle")
  ui.confirmText:SetPoint("TOP", ui.confirm, "TOP", 0, -16)
  ui.confirmText:SetWidth(340)
  ui.confirmDiscard = newButton(ui.confirm, 150, 24, function()
    ui.confirm:Hide()
    local action = state.confirmAction
    state.confirmAction = nil
    if action then
      action()
    end
  end, "primary")
  ui.confirmDiscard:SetPoint("BOTTOMLEFT", ui.confirm, "BOTTOMLEFT", 20, 16)
  ui.confirmBack = newButton(ui.confirm, 150, 24, function()
    state.confirmAction = nil
    ui.confirm:Hide()
  end)
  ui.confirmBack:SetPoint("BOTTOMRIGHT", ui.confirm, "BOTTOMRIGHT", -20, 16)
  ui.confirm:Hide()
  frame:SetScript("OnHide", function()
    Compat.callMethod(ui.itemEdit, "ClearFocus")
    Compat.callMethod(ui.share, "ClearFocus")
    kit.hideTip()
    if state.allowHide then
      ui.confirm:Hide()
      return
    end
    if Planner.isDirty() then
      -- Esc oder Schließen mit ungespeicherten Änderungen: das Fenster bleibt, die Rückfrage kommt
      frame:Show()
      Planner.ask(function()
        Planner.hide()
      end)
    end
  end)
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "GoalHubGearPlanner")
  end
  hookLinks()
  frame:Hide()
end

local function rolesFor(view)
  return STATE_ROLE[view.state] or "cardBorder", STATE_TEXT_ROLE[view.state] or "dim"
end

render = function()
  if not (ui.frame and ui.frame:IsShown()) then
    return
  end
  local combat = inCombat()
  ui.title:SetText(L.gearPlannerTitle)
  ui.intro:SetText(L.gearPlannerIntro)
  ui.nameLabel:SetText(L.gearNameLabel)
  ui.itemLabel:SetText(L.gearItemLabel)
  setButtonText(ui.itemSet, L.gearItemSet)
  setButtonText(ui.adopt, L.gearAdopt)
  setButtonText(ui.tryAll, L.gearTryAll)
  setButtonText(ui.clearAll, L.gearClearAll)
  ui.howTo:SetText(L.gearHowTo)
  ui.shareLabel:SetText(L.gearShareLabel)
  setButtonText(ui.shareMake, L.gearShareMake)
  setButtonText(ui.shareRead, L.gearShareRead)
  ui.shareWhy:SetText(L.gearShareWhy)
  setButtonText(ui.close, L.btnClose)
  setButtonText(ui.save, state.uid and L.gearSaveChanges or L.gearSaveNew)
  setButtonText(ui.prev, L.glyphPrev)
  setButtonText(ui.next, L.glyphNext)
  if combat then
    -- Im Kampf wird nichts gelesen: nur sagen, dass es gleich weitergeht
    ui.message:SetText(L.goalErrCombat)
    Theme.textColor(ui.message, "error")
    for _, button in pairs(ui.slotButtons) do
      setEnabled(button, false)
    end
    for _, control in ipairs({ ui.itemSet, ui.adopt, ui.tryAll, ui.clearAll, ui.shareMake, ui.shareRead, ui.save, ui.prev, ui.next }) do
      setEnabled(control, false)
    end
    for _, row in ipairs(ui.listRows) do
      setEnabled(row, false)
    end
    return
  end
  for _, control in ipairs({ ui.itemSet, ui.adopt, ui.tryAll, ui.clearAll, ui.shareMake, ui.shareRead, ui.save, ui.prev, ui.next }) do
    setEnabled(control, true)
  end
  local rec = myRec()
  local states = GearSet.states(rec or {}, state.slots)
  if ui.nameEdit:GetText() ~= state.name then
    ui.nameEdit:SetText(state.name)
  end
  local worn, ready, missing, total = GearSet.tally(states)
  ui.progress:SetText(total > 0 and string.format(L.gearSetSummary, worn, total, ready, missing) or L.gearSetEmptyShort)
  for slot, button in pairs(ui.slotButtons) do
    local view = viewOf(slot, states)
    local role = rolesFor(view)
    setEnabled(button, true)
    button.icon:SetTexture(view.id and Compat.itemIcon(view.id) or placeholderIcon(slot))
    button.icon:SetDesaturated(view.state == "na")
    if button.bar then
      Theme.fill(button.bar, role)
    end
    markSelected(button, state.selected == slot)
  end
  -- Der gewählte Platz
  local selected = state.selected
  if selected then
    local view = viewOf(selected, states)
    local _, textRole = rolesFor(view)
    ui.slotTitle:SetText(view.name)
    ui.slotItem:SetText(view.itemName and (view.itemName .. " – " .. view.lines[1]) or view.lines[1])
    Theme.textColor(ui.slotItem, textRole)
    ui.slotHint:SetText(view.lines[2] or "")
    local list = Planner.candidates(selected)
    local pages = math.max(1, math.ceil(#list / LIST_ROWS))
    state.page = math.max(1, math.min(state.page, pages))
    ui.listLabel:SetText(L.gearListLabel)
    for index, row in ipairs(ui.listRows) do
      local entry = list[(state.page - 1) * LIST_ROWS + index]
      row.entry = entry
      if entry then
        setButtonText(row, entry.label) -- Name aus dem Spiel: Nutzerinhalt
        setEnabled(row, true)
        row:Show()
      else
        row:Hide()
      end
    end
    ui.listEmpty:SetText(#list == 0 and L.gearListEmpty or "")
    ui.prev:SetShown(state.page > 1)
    ui.next:SetShown(state.page < pages)
    ui.pageText:SetText(pages > 1 and string.format(L.wizPickPage, state.page, pages) or "")
  else
    ui.slotTitle:SetText(L.gearPickSlot)
    ui.slotItem:SetText("")
    ui.slotHint:SetText(L.gearPickSlotWhy)
    ui.listLabel:SetText("")
    for _, row in ipairs(ui.listRows) do
      row.entry = nil
      row:Hide()
    end
    ui.listEmpty:SetText("")
    ui.prev:Hide()
    ui.next:Hide()
    ui.pageText:SetText("")
  end
  local text = messageText()
  ui.message:SetText(text)
  local isError = state.message and (string.find(state.message.key, "^gearErr") or string.find(state.message.key, "^goalErr"))
  Theme.textColor(ui.message, isError and "error" or "doneText")
  ui.notes:SetText(table.concat(state.notes, "\n"))
end
Planner.render = render

---------------------------------------------------------------------------
-- Öffnen
---------------------------------------------------------------------------

-- Öffnet den Planer: mit uid das gespeicherte Set zum Ändern, ohne ein neues. Im Kampf öffnet er nicht.
function Planner.open(uid, forced)
  if inCombat() then
    ns.print(L.restsInCombat)
    return false
  end
  -- Ist schon ein anderes Set mit Änderungen offen, fragt der Planer erst
  if not forced and Planner.isOpen() then
    if uid == state.uid then
      render() -- dasselbe Set ist schon offen: nichts wird neu geladen
      return true
    end
    if Planner.isDirty() then
      Planner.ask(function()
        Planner.open(uid, true)
      end)
      return false
    end
  end
  -- 0.14.1: Ein Entwurf, der bei Kampfbeginn zurückgestellt wurde, geht nicht stillschweigend verloren, wenn danach ein anderes Set
  -- geöffnet wird: der Entwurf kommt zurück ins Fenster, und die Rückfrage "Verwerfen?" kommt wie beim normalen Schließen.
  if not forced and state.suspended and uid ~= state.uid and Planner.isDirty() and ui.frame then
    state.suspended = false
    ui.frame:Show()
    render()
    Planner.ask(function()
      Planner.open(uid, true)
    end)
    return false
  end
  local resume = state.suspended and uid == state.uid
  state.suspended = false
  if not resume then
    local ok, err = Planner.load(uid)
    if not ok then
      ns.print(err)
      return false
    end
  end
  if not ui.frame then
    build()
  end
  if not resume then
    ui.share:SetText("")
    ui.itemEdit:SetText("")
  end
  ui.confirm:Hide()
  ui.frame:Show()
  -- Ist der Bildschirm zu klein, wird das Fenster verkleinert (eigene Rechnung wie im Assistenten)
  local scale = 1
  pcall(function()
    local screenH = UIParent:GetHeight()
    if type(screenH) == "number" and screenH > 0 then
      scale = math.min(1, (screenH - 32) / WIN_H)
    end
  end)
  Compat.callMethod(ui.frame, "SetScale", (type(scale) == "number" and scale > 0.3) and scale or 1)
  render()
  return true
end

-- Fragt, ob ungespeicherte Änderungen verworfen werden sollen; bei "Verwerfen" läuft action
function Planner.ask(action)
  state.confirmAction = action
  if ui.confirm then
    ui.confirmText:SetText(L.gearConfirmText)
    setButtonText(ui.confirmDiscard, L.gearConfirmDiscard)
    setButtonText(ui.confirmBack, L.gearConfirmBack)
    ui.confirm:Show()
  end
end

-- Schließt das Fenster ohne Rückfrage (der Entwurf bleibt im Speicher, wenn suspend: so bei Kampfbeginn)
function Planner.hide(suspend)
  if not ui.frame then
    return
  end
  state.allowHide = true
  state.suspended = suspend == true
  ui.frame:Hide()
  state.allowHide = false
end

function Planner.isOpen()
  return ui.frame ~= nil and ui.frame:IsShown() == true
end

-- 0.15.1 (Vorführmodus): hält das Fenster Eingaben fest (offen, oder ein bei Kampfbeginn zurückgestellter Entwurf)?
function Planner.busy()
  return Planner.isOpen() or (state.suspended == true and Planner.isDirty())
end

-- Die Gegenstände sind da (oder neu geladen): ungeprüfte Plätze und Einlesungen nachholen
ns.addHook("itemInfo", function()
  if Planner.isOpen() and not inCombat() then
    Planner.revalidate()
    render()
  end
end)

ns.addHook("language", function()
  if Planner.isOpen() then
    render()
  end
end)

-- Bei Kampfbeginn schließt das Fenster (wie die anderen); der Entwurf bleibt, beim nächsten Öffnen nach dem Kampf ist er wieder da
ns.addHook("combatStart", function()
  if Planner.isOpen() then
    Planner.hide(true)
  end
end)

ns.addHook("combatEnd", function()
  if Planner.isOpen() then
    Planner.revalidate()
    render()
  end
end)

-- Der Bestand hat sich geändert: die Farben der Plätze stimmen nicht mehr
if Goals and Goals.addListener then
  Goals.addListener(function()
    if Planner.isOpen() and not inCombat() then
      render()
    end
  end)
end
