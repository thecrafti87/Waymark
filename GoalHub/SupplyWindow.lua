local ADDON, ns = ...

-- SupplyWindow (0.16.1, ab 0.20.0 "Sammel- und Bastelliste"): das Fenster zu Goals/Supply.lua. Je Ding der Liste: Menge, und die Art "sammeln" oder "herstellen";
-- bei "herstellen" rechnet GoalHub die Zutaten aus (Zutatenbereich oben, wenn der Raid-Teil eingeklappt ist) und fragt nach dem Rezept, wenn es keines kennt.
-- Ursprünglich "Raid-Vorrat": In drei Schritten von oben nach unten: 1. wofür (Ereignis aus dem Kalender oder ohne Termin), 2. als wer
-- (Tank, Heiler, Schaden: vorbelegte Mengen), 3. die Liste mit Haken und Mengen. Darunter "Vorrat anlegen" (oder "Änderungen speichern"). Das Ergebnis ist
-- ein Ziel der Art "supply" (Goals/Supply.lua); es steht im Reiter Stand bei den Zielen, und seine fehlenden Dinge sind dort die Schritte.
-- Die Vorschläge sind GoalHubs eigene Liste (Data/Calendar.lua, "üblich in Raids, Annahme"); eine Nummer, die das Spiel nicht kennt, fehlt in der Liste.
-- Das Fenster liest im Kampf nichts: es öffnet dort nicht, und ein offenes sperrt die Knöpfe. Namen des Vorrats und der Gegenstände sind Nutzerinhalt.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals
local Hub = ns.Hub
local Theme = ns.Theme
local GearSet = ns.GearSet
local Supply = ns.Supply
local Calendar = ns.Calendar
local kit = Hub.kit

local makeText = kit.makeText
local newButton, newEdit, newCheck, setChecked, setButtonText, attachTip = kit.newButton, kit.newEdit, kit.newCheck, kit.setChecked, kit.setButtonText, kit.attachTip
local markSelected = kit.markSelected

local Win = {}
ns.SupplyWindow = Win

local ui = {}
Win.ui = ui

local WIN_W, WIN_H = 580, 780 -- 0.17.0: 30 mehr für den Knopf "Alles in Besorgen ansehen" unter der Meldung
local PAD = 16
local CONTENT_W = WIN_W - 2 * PAD
local ROWS = 8
local ROW_H = 38 -- Name und darunter der Satz "warum"

-- touched: der Spieler hat die Liste angefasst (dann ersetzt nichts sie mehr von allein); suspended: bei Kampfbeginn geschlossen, der Entwurf bleibt
-- modes: Art je Ding ("craft" oder nichts = sammeln); sel: das Ding, dessen Zutaten oben stehen; showEvent: Raid-Teil (Termin, Rolle) aufgeklappt; editRecipe: das Rezept von Hand ändern
local state = { uid = nil, name = "", nameEdited = false, event = nil, role = "dps", items = {}, modes = {}, sel = nil, showEvent = true, editRecipe = false, page = 1, message = nil, touched = false, suspended = false }
Win.state = state

local render

local function inCombat()
  return ns.inCombat()
end

local function setEnabled(button, enabled)
  Compat.callMethod(button, "SetEnabled", enabled)
end

local function say(key, ...)
  state.message = key and { key = key, args = { ... } } or nil
end

local function messageText()
  local message = state.message
  if not message then
    return ""
  end
  local pattern = L[message.key]
  if #message.args == 0 then
    return pattern
  end
  return string.format(pattern, unpack(message.args))
end
Win.messageText = messageText

---------------------------------------------------------------------------
-- Entwurf
---------------------------------------------------------------------------

local function defaultName()
  if state.event then
    return string.format(L.supDefaultName, Calendar.titleOf(state.event) or "")
  end
  return L.supDefaultNameNone
end

local function applyDefaults()
  state.items, state.modes = {}, {}
  for _, entry in ipairs(Calendar.suggestions(state.event, state.role)) do
    if not entry.optional and Compat.itemDetails(entry.id) then
      state.items[entry.id] = entry.qty
    end
  end
  state.page = 1
end

-- Wechsel von Ereignis oder Rolle: ein unberührter neuer Entwurf wird neu vorbelegt; sonst (Ändern oder schon angefasst) bleibt alles stehen, die Vorschläge der
-- neuen Wahl erscheinen nur zusätzlich in der Liste (nicht angehakt)
local function refreshDefaults()
  if state.uid or state.touched then
    state.page = 1
  else
    applyDefaults()
  end
end

-- Die Rückfrage wird nur über ihre eigenen Knöpfe geschlossen, sonst beim Laden, Schließen und bei Kampfbeginn (kein Rest beim nächsten Öffnen)
local function closeConfirm()
  state.confirmAction = nil
  if ui.confirm then
    ui.confirm:Hide()
  end
end

-- Lädt einen gespeicherten Vorrat (uid) zum Ändern, sonst einen neuen Entwurf (Ereignis: das nächste mit Datum, Rolle: Schaden)
function Win.load(uid, blank)
  closeConfirm() -- eine offene Rückfrage gehört zum alten Entwurf und verschwindet mit ihm
  state.message = nil
  state.page = 1
  state.touched, state.suspended = false, false
  state.sel, state.editRecipe = nil, false
  local goal = uid and Supply.byUid(uid) or nil
  if goal then
    state.uid, state.name, state.nameEdited = goal.uid, goal.param or "", true
    state.event = Supply.cleanEvent(goal.event)
    state.items = Supply.cleanItems(goal.items)
    state.modes = Supply.cleanModes(goal.modes, state.items)
    state.showEvent = state.event ~= nil
    return true
  end
  if blank then
    -- eine freie Liste (0.20.0): kein Termin, nichts vorbelegt; der Raid-Teil ist eingeklappt
    state.uid, state.nameEdited, state.role = nil, false, "dps"
    state.event = nil
    state.name = L.supDefaultNameList
    state.items, state.modes = {}, {}
    state.showEvent = false
    return true
  end
  state.showEvent = true
  state.uid, state.nameEdited, state.role = nil, false, "dps"
  local upcoming = Calendar.upcoming()
  state.event = upcoming[1] and upcoming[1].event.key or nil
  state.name = defaultName()
  applyDefaults()
  return true
end

function Win.setEvent(key)
  if key ~= nil and not (Calendar.byKey[key] and not Calendar.byKey[key].later) then
    return false
  end
  if key ~= nil and key ~= state.event and (Calendar.daysUntil(key) or 0) < 0 then
    return false -- ein vergangener Anlass lässt sich nicht neu wählen
  end
  state.event = key
  if not state.nameEdited then
    state.name = defaultName()
  end
  refreshDefaults()
  return true
end

function Win.setRole(role)
  if not Calendar.ROLE_KEYS[role] then
    return false
  end
  state.role = role
  refreshDefaults()
  return true
end

function Win.setName(text)
  state.name = text
  state.nameEdited = true
end

local function defaultQty(id)
  for _, entry in ipairs(Calendar.suggestions(state.event, state.role)) do
    if entry.id == id then
      return entry.qty
    end
  end
  return 1
end

function Win.toggle(id)
  state.touched = true
  if state.items[id] then
    state.items[id], state.modes[id] = nil, nil
    if state.sel == id then
      state.sel, state.editRecipe = nil, false
    end
    return true
  end
  if Supply.count(state.items) >= Supply.MAX_ITEMS then
    say("supMsgFull", Supply.MAX_ITEMS)
    return false
  end
  state.items[id] = defaultQty(id)
  return true
end

-- Die Art eines Dings der Liste: "gather" (sammeln) oder "craft" (herstellen). "herstellen" wählt das Ding gleich aus: oben stehen seine Zutaten.
function Win.setMode(id, mode)
  if not state.items[id] or (mode ~= "gather" and mode ~= "craft") then
    return false
  end
  state.touched = true
  state.modes[id] = mode == "craft" and "craft" or nil
  if mode == "craft" then
    Win.select(id)
  end
  return true
end

-- Wählt das Ding, dessen Zutaten oben stehen (und klappt dafür den Raid-Teil ein). nil wählt ab.
function Win.select(id)
  if id ~= nil and not state.items[id] then
    return false
  end
  if state.sel ~= id then
    state.editRecipe = false
  end
  state.sel = id
  if id ~= nil then
    state.showEvent = false
  end
  return true
end

-- Menge aus einem Eingabefeld: streng, nur ganze Zahlen von 1 bis 999 (0, negativ, Bruch und zu groß werden mit einem Satz abgelehnt, die Menge bleibt)
function Win.setQtyText(id, text)
  if not state.items[id] then
    return false
  end
  local qty = Supply.parseQty(text)
  if not qty then
    say("supMsgQtyBad")
    return false
  end
  if qty ~= state.items[id] then
    state.touched = true
    state.items[id] = qty
  end
  return true
end

function Win.setQty(id, qty)
  qty = tonumber(qty)
  if not state.items[id] or not qty then
    return false
  end
  qty = math.max(1, math.min(Supply.MAX_QTY, math.floor(qty)))
  state.touched = true
  state.items[id] = qty
  return true
end

function Win.adjust(id, delta)
  if not state.items[id] then
    return false
  end
  return Win.setQty(id, state.items[id] + delta)
end

-- Einen Gegenstand aufnehmen: Link (Umschalt-Klick), "item:123", Nummer oder ein Teil des Namens (gesucht wird im Bestand und in den gemerkten Rezepten).
-- Liefert true oder false und setzt einen Satz.
function Win.addItem(input)
  local ids = GearSet.idsFromText(input, false)
  local id = ids[1]
  if not id then
    local hits = Supply.searchByName(input)
    if hits and #hits > 1 then
      local wanted = string.lower(string.gsub(string.gsub(input, "^%s+", ""), "%s+$", ""))
      for _, hit in ipairs(hits) do
        if string.lower(hit.name) == wanted then
          hits = { hit } -- ein ganz genauer Name gewinnt
          break
        end
      end
    end
    if hits and #hits == 1 then
      id = hits[1].id
    elseif hits and #hits > 1 then
      local names = {}
      for i = 1, math.min(3, #hits) do
        names[i] = hits[i].name -- Name aus dem Spiel
      end
      say("supMsgSearchMany", #hits, table.concat(names, ", "))
      return false
    end
  end
  if not id then
    say("supMsgNoItem")
    return false
  end
  if state.items[id] then
    say("supMsgHave", Supply.itemName(id))
    return false
  end
  if Supply.count(state.items) >= Supply.MAX_ITEMS then
    say("supMsgFull", Supply.MAX_ITEMS)
    return false
  end
  state.touched = true
  state.items[id] = 1
  if Supply.recipeFor(id) then
    state.modes[id] = "craft" -- ein Gegenstand mit bekanntem Rezept wird meist hergestellt; mit einem Klick auf die Art ist das änderbar
  end
  say("supMsgAdded", Supply.itemName(id))
  return true
end

-- Die Zeilen der Liste: erst die Vorschläge (nur, wenn das Spiel den Gegenstand kennt), dann eigene Gegenstände
function Win.rows()
  local out, seen = {}, {}
  local rec = ns.db and ns.db.chars and ns.db.chars[ns.charKey() or ""] or nil
  local function add(id, entry)
    if seen[id] then
      return
    end
    seen[id] = true
    local details = Compat.itemDetails(id)
    local have = 0
    for _, other in pairs(ns.db and ns.db.chars or {}) do
      if type(other) == "table" then
        have = have + (Goals.countItem(other, id))
      end
    end
    out[#out + 1] = {
      id = id, name = details and details.name or string.format(L.itemN, tostring(id)), qty = state.items[id], checked = state.items[id] ~= nil,
      why = entry and entry.why or nil, optional = entry and entry.optional or false, official = entry and entry.official or false,
      prof = entry and entry.prof or nil, have = have, known = details ~= nil, own = entry == nil, hasRecipe = Supply.recipeFor(id) ~= nil,
      mode = state.modes[id] == "craft" and "craft" or "gather", selected = state.sel == id,
    }
  end
  -- Vorschläge gibt es nur im Raid-Teil (ausgeklappt); eine freie Liste zeigt nur die eigenen Gegenstände
  if state.showEvent then
    for _, entry in ipairs(Calendar.suggestions(state.event, state.role)) do
      if Compat.itemDetails(entry.id) or state.items[entry.id] then
        add(entry.id, entry)
      end
    end
  end
  for _, id in ipairs(Supply.sortedIds(state.items)) do
    add(id, nil)
  end
  return out
end

function Win.isDirty()
  if not state.uid then
    return Supply.count(state.items) > 0 and (state.nameEdited or state.touched)
  end
  local goal = Supply.byUid(state.uid)
  if not goal then
    return false
  end
  if goal.param ~= state.name or Supply.cleanEvent(goal.event) ~= state.event then
    return true
  end
  local saved = Supply.cleanItems(goal.items)
  if Supply.count(saved) ~= Supply.count(state.items) then
    return true
  end
  for id in pairs(saved) do
    if Supply.modeOf(goal, id) ~= (state.modes[id] == "craft" and "craft" or "gather") then
      return true
    end
  end
  for id, qty in pairs(state.items) do
    if saved[id] ~= qty then
      return true
    end
  end
  return false
end

function Win.save()
  if inCombat() then
    say("goalErrCombat")
    return nil, "goalErrCombat"
  end
  local goal, err = Supply.save(state.uid, state.name, state.event, state.items, state.modes)
  if not goal then
    say(err or "goalErrParam")
    return nil, err
  end
  state.uid = goal.uid
  state.name, state.nameEdited = goal.param, true
  say("supMsgSaved", goal.param)
  if Hub.refreshGoals then
    Hub.refreshGoals()
  end
  return goal
end

function Win.toShopping()
  if not state.uid then
    say("supMsgSaveFirst")
    return nil
  end
  local added, err = Supply.toShopping(state.uid)
  if not added then
    say(err or "goalErrParam")
    return nil, err
  end
  -- 0.23.0: kennt GoalHub einen Händler für etwas von der Liste, steht er gleich in der Meldung (Places.lua)
  local itemName, sentence
  if added > 0 and ns.Places and ns.Shopping and ns.Shopping.list and not ns.inCombat() then
    for _, item in ipairs(ns.Shopping.list()) do
      sentence = ns.Places.vendorSentence(item.id)
      if sentence then
        itemName = Supply.itemName(item.id)
        break
      end
    end
  end
  if sentence then
    say("supMsgShopAt", added, itemName, sentence)
  else
    say(added > 0 and "supMsgShop" or "supMsgShopNone", added)
  end
  return added
end

---------------------------------------------------------------------------
-- Zutaten und Rezept
---------------------------------------------------------------------------

local DETAIL_LINES = 7

-- Der Zutatenbereich für das gewählte Ding: { id, name, want, mode, source ("manual", "book" oder nil), lines = { Texte }, more, tree } oder nil.
-- Gerechnet wird aus den gespeicherten Daten (nie im Kampf), mit der Menge aus dem Entwurf.
function Win.detail()
  local id = state.sel
  if not id or not state.items[id] or inCombat() or not ns.db then
    return nil
  end
  local want = state.items[id]
  local mode = state.modes[id] == "craft" and "craft" or "gather"
  local out = { id = id, name = Supply.itemName(id), want = want, mode = mode, source = Supply.recipeSource(id), lines = {}, more = 0 }
  local tree = Supply.tree(id, want, ns.db.chars, ns.charKey())
  out.tree = tree
  if mode == "craft" and tree.children then
    local nodes = Supply.treeLines(tree)
    for index = 2, #nodes do
      local node = nodes[index]
      if #out.lines >= DETAIL_LINES then
        out.more = out.more + 1
      else
        local text = string.format(L.supTreeLine, string.rep("  ", node.depth - 1), Supply.itemName(node.id), node.have, node.need)
        if node.lack > 0 then
          text = text .. string.format(L.supTreeLack, node.lack)
        end
        if node.children then
          text = text .. string.format(L.supTreeMake, node.batches)
        end
        out.lines[#out.lines + 1] = text
      end
    end
  end
  return out
end

-- Das Rezept wird von Hand eingetragen: wenn der Spieler es will oder wenn ein Ding zum Herstellen gar kein Rezept hat
function Win.editing()
  local detail = Win.detail()
  if not detail then
    return false
  end
  return state.editRecipe or (detail.mode == "craft" and detail.source == nil)
end

function Win.toggleEditRecipe()
  if not state.sel then
    return false
  end
  state.editRecipe = not state.editRecipe
  return true
end

-- Merkt das Rezept des gewählten Dings von Hand: Stück je Herstellung und der Text der Zutaten
function Win.saveRecipe(makesText, reagentText)
  local id = state.sel
  if not id then
    return false
  end
  if inCombat() then
    say("goalErrCombat")
    return false
  end
  local reagents, err = Supply.parseReagents(reagentText)
  if not reagents then
    say(err)
    return false
  end
  local ok, saveErr = Supply.saveRecipe(id, makesText, reagents)
  if not ok then
    say(saveErr or "goalErrParam")
    return false
  end
  state.editRecipe = false
  say("supRecipeSaved", Supply.itemName(id))
  return true
end

-- Löscht das von Hand eingetragene Rezept des gewählten Dings
function Win.forgetRecipe()
  local id = state.sel
  if not id then
    return false
  end
  local ok = Supply.forgetRecipe(id)
  if ok then
    state.editRecipe = false
    say("supRecipeForgot", Supply.itemName(id))
  end
  return ok == true
end

-- Raid-Teil (Termin und Rolle) auf- oder einklappen; beim Einklappen zeigt der Platz die Zutaten des gewählten Dings
function Win.toggleEvent()
  state.showEvent = not state.showEvent
  return state.showEvent
end

---------------------------------------------------------------------------
-- Fenster
---------------------------------------------------------------------------

local function laterNames()
  local names = {}
  for _, event in ipairs(Calendar.events) do
    if event.later then
      names[#names + 1] = L[event.title]
    end
  end
  return table.concat(names, ", ")
end

local function rowTip(row)
  local lines = { row.name }
  if row.why then
    lines[#lines + 1] = L[row.why]
  end
  if row.official then
    lines[#lines + 1] = L.supTipOfficial
  elseif row.why and not row.own then
    lines[#lines + 1] = L.supTipGuess
  end
  if row.optional then
    lines[#lines + 1] = L.supTipOptional
  end
  if not row.known then
    lines[#lines + 1] = L.supTipUnknown
  end
  lines[#lines + 1] = row.hasRecipe and L.supTipRecipe or L.supTipNoRecipe
  return lines
end

local function build()
  ui.rowWidgets = {}
  ui.eventButtons = {}
  ui.roleButtons = {}
  local frame, _, win = Theme.newWindow("GoalHubSupplyWindow", UIParent, { sheet = true, head = true, title = true, close = true, alpha = 0.97, titleY = -12,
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

  ui.intro = makeText(frame, "intro")
  ui.intro:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -36)
  ui.intro:SetWidth(CONTENT_W)
  ui.intro:SetHeight(44)
  pcall(ui.intro.SetWordWrap, ui.intro, true)
  pcall(ui.intro.SetMaxLines, ui.intro, 3)

  ui.nameLabel = makeText(frame, "label")
  ui.nameLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -88)
  ui.nameLabel:SetWidth(110)
  ui.nameEdit = newEdit(frame, 270, 40, function(text, byUser)
    if byUser then
      Win.setName(text)
    end
  end)
  ui.nameEdit:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 112, -84)
  -- 0.20.0: der Raid-Teil (Termin und Rolle) ist einklappbar; eingeklappt stehen an seiner Stelle die Zutaten
  ui.eventToggle = newButton(frame, 144, 24, function()
    Win.toggleEvent()
    render()
  end, "normal")
  ui.eventToggle:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 404, -84)
  ui.editBoxes = { ui.nameEdit }

  -- 1. Wofür
  ui.eventLabel = makeText(frame, "label")
  ui.eventLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -118)
  ui.eventLabel:SetWidth(CONTENT_W)
  local x = PAD
  for index = 1, 4 do
    local button = newButton(frame, 134, 24, function()
      local choice = ui.eventButtons[index].choice
      if choice ~= nil and choice ~= false then
        Win.setEvent(choice)
      elseif choice == false then
        Win.setEvent(nil)
      end
      render()
    end, "normal")
    button:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -136)
    x = x + 138
    ui.eventButtons[index] = button
  end
  ui.eventDate = makeText(frame, "note")
  ui.eventDate:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -164)
  ui.eventDate:SetWidth(CONTENT_W)
  ui.eventDate:SetHeight(14)
  ui.later = makeText(frame, "note")
  ui.later:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -180)
  ui.later:SetWidth(CONTENT_W)
  ui.later:SetHeight(28)
  pcall(ui.later.SetWordWrap, ui.later, true)
  pcall(ui.later.SetMaxLines, ui.later, 2)

  -- Zutaten des gewählten Dings (steht an der Stelle des Raid-Teils, wenn der eingeklappt ist)
  ui.dHead = makeText(frame, "label")
  ui.dHead:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -120)
  ui.dHead:SetWidth(CONTENT_W - 172)
  ui.dHead:SetHeight(14)
  ui.dEditBtn = newButton(frame, 166, 20, function()
    Win.toggleEditRecipe()
    render()
  end, "small")
  ui.dEditBtn:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + CONTENT_W - 166, -116)
  ui.dLines = {}
  for index = 1, DETAIL_LINES do
    local line = makeText(frame, "line")
    line:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -136 - (index - 1) * 13)
    line:SetWidth(CONTENT_W)
    line:SetHeight(13)
    pcall(line.SetWordWrap, line, false)
    ui.dLines[index] = line
  end
  ui.dNote = makeText(frame, "note")
  ui.dNote:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -229)
  ui.dNote:SetWidth(CONTENT_W)
  ui.dNote:SetHeight(28)
  pcall(ui.dNote.SetWordWrap, ui.dNote, true)
  pcall(ui.dNote.SetMaxLines, ui.dNote, 2)
  ui.dMakesLabel = makeText(frame, "label")
  ui.dMakesLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -142)
  ui.dMakesLabel:SetWidth(170)
  ui.dMakesEdit = newEdit(frame, 60, 3, nil)
  ui.dMakesEdit:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 176, -138)
  ui.dReagLabel = makeText(frame, "label")
  ui.dReagLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -166)
  ui.dReagLabel:SetWidth(CONTENT_W)
  ui.dReagEdit = newEdit(frame, 380, 200, nil)
  ui.dReagEdit:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -184)
  ui.dSave = newButton(frame, 160, 22, function()
    Win.saveRecipe(ui.dMakesEdit:GetText(), ui.dReagEdit:GetText())
    render()
  end, "primary")
  ui.dSave:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 388, -182)
  ui.dForget = newButton(frame, 160, 20, function()
    Win.forgetRecipe()
    render()
  end, "small")
  ui.dForget:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 388, -208)
  ui.editBoxes[#ui.editBoxes + 1] = ui.dMakesEdit
  ui.editBoxes[#ui.editBoxes + 1] = ui.dReagEdit

  -- 2. Als wer
  ui.roleLabel = makeText(frame, "label")
  ui.roleLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -214)
  ui.roleLabel:SetWidth(CONTENT_W)
  x = PAD
  for index, role in ipairs(Calendar.ROLES) do
    local button = newButton(frame, 134, 24, function()
      Win.setRole(role)
      render()
    end, "normal")
    button:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -232)
    x = x + 138
    button.role = role
    ui.roleButtons[index] = button
  end

  -- 3. Die Liste
  ui.listLabel = makeText(frame, "label")
  ui.listLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -262)
  ui.listLabel:SetWidth(CONTENT_W)
  for index = 1, ROWS do
    local y = -282 - (index - 1) * ROW_H
    local w = {}
    w.check = newCheck(frame, function()
      if w.id then
        Win.toggle(w.id)
        render()
      end
    end)
    w.check:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, y)
    w.name = makeText(frame, "line")
    w.name:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 30, y - 4)
    w.name:SetWidth(190)
    -- der Satz "warum" steht sichtbar unter dem Namen (nicht nur im Tooltip)
    w.why = makeText(frame, "note")
    w.why:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 30, y - 24)
    w.why:SetWidth(336)
    w.why:SetHeight(12)
    pcall(w.why.SetWordWrap, w.why, false)
    w.zut = newButton(frame, 150, 16, function()
      if w.id then
        Win.select(w.id)
        render()
      end
    end, "small")
    w.zut:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 372, y - 21)
    w.have = makeText(frame, "note")
    w.have:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 224, y - 5)
    w.have:SetWidth(78)
    w.mode = newButton(frame, 96, 22, function()
      if w.id and w.row then
        Win.setMode(w.id, w.row.mode == "craft" and "gather" or "craft")
        render()
      end
    end, "small")
    w.mode:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 306, y)
    w.minus = newButton(frame, 24, 22, function()
      if w.id then
        Win.adjust(w.id, -1)
        render()
      end
    end, "small")
    w.minus:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 408, y)
    -- die Menge ist ein Eingabefeld (0.20.0): getippt wird streng geprüft, + und - bleiben für Einzelschritte
    w.qty = newEdit(frame, 44, 3, nil)
    w.qty:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 436, y)
    local function commitQty()
      if w.id and state.items[w.id] and not inCombat() then
        local text = w.qty:GetText()
        if text ~= tostring(state.items[w.id]) then
          Win.setQtyText(w.id, text)
        end
        render()
      end
    end
    w.qty:SetScript("OnEnterPressed", function(self)
      commitQty()
      Compat.callMethod(self, "ClearFocus")
    end)
    w.qty:SetScript("OnEditFocusLost", function()
      ns.safe("supply:qty", commitQty)
    end)
    w.plus = newButton(frame, 24, 22, function()
      if w.id then
        Win.adjust(w.id, 1)
        render()
      end
    end, "small")
    w.plus:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 486, y)
    setButtonText(w.minus, "-")
    setButtonText(w.plus, "+")
    attachTip(w.check, function()
      return w.row and rowTip(w.row) or nil
    end)
    attachTip(w.mode, function()
      if not w.row then
        return nil
      end
      return { w.row.mode == "craft" and L.supModeCraft or L.supModeGather, w.row.mode == "craft" and L.supModeTipCraft or L.supModeTipGather }
    end)
    attachTip(w.zut, function()
      return L.supBtnIngredientsWhy
    end)
    attachTip(w.qty, function()
      return L.supQtyTip
    end)
    ui.rowWidgets[index] = w
    ui.editBoxes[#ui.editBoxes + 1] = w.qty
  end
  ui.empty = makeText(frame, "note")
  ui.empty:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 4, -286)
  ui.empty:SetWidth(CONTENT_W - 8)
  ui.empty:SetHeight(40)
  pcall(ui.empty.SetWordWrap, ui.empty, true)
  local pagerY = -282 - ROWS * ROW_H - 2
  ui.prev = newButton(frame, 90, 20, function()
    state.page = math.max(1, state.page - 1)
    render()
  end, "small")
  ui.prev:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, pagerY)
  ui.next = newButton(frame, 90, 20, function()
    state.page = state.page + 1
    render()
  end, "small")
  ui.next:SetPoint("LEFT", ui.prev, "RIGHT", 6, 0)
  ui.pageText = makeText(frame, "note")
  ui.pageText:SetPoint("LEFT", ui.next, "RIGHT", 8, 0)
  ui.pageText:SetWidth(120)

  -- Eigenen Gegenstand dazu
  ui.addLabel = makeText(frame, "label")
  ui.addLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, pagerY - 26)
  ui.addLabel:SetWidth(CONTENT_W)
  ui.addEdit = newEdit(frame, 360, 300, nil)
  ui.addEdit:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, pagerY - 44)
  ui.addButton = newButton(frame, 150, 22, function()
    if Win.addItem(ui.addEdit:GetText()) then
      ui.addEdit:SetText("")
    end
    render()
  end, "small")
  ui.addButton:SetPoint("LEFT", ui.addEdit, "RIGHT", 8, 0)
  ui.editBoxes[#ui.editBoxes + 1] = ui.addEdit

  ui.message = makeText(frame, "rowTitle")
  ui.message:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -WIN_H + 108)
  ui.message:SetWidth(CONTENT_W)
  ui.message:SetHeight(30)
  pcall(ui.message.SetWordWrap, ui.message, true)
  pcall(ui.message.SetMaxLines, ui.message, 2)
  ui.close = newButton(frame, 130, 24, function()
    frame:Hide()
  end)
  ui.close:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 14)
  ui.shop = newButton(frame, 190, 24, function()
    Win.toShopping()
    render()
  end, "normal")
  ui.shop:SetPoint("LEFT", ui.close, "RIGHT", 8, 0)
  -- 0.17.0: das Fenster zeigt EINEN Vorrat; was alle Ziele zusammen brauchen, steht in Heute unter "Besorgen"
  ui.needs = newButton(frame, 190, 24, function()
    frame:Hide()
    ns.Hub.showNeeds()
  end, "normal")
  ui.needs:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 46)
  ui.save = newButton(frame, 200, 24, function()
    Win.save()
    render()
  end, "primary")
  ui.save:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 14)

  attachTip(ui.addButton, function()
    return L.supAddWhy
  end)
  attachTip(ui.eventToggle, function()
    return L.supEventToggleWhy
  end)
  attachTip(ui.dEditBtn, function()
    return L.supRecipeEditWhy
  end)
  attachTip(ui.dSave, function()
    return L.supRecipeSaveWhy
  end)
  attachTip(ui.dForget, function()
    return L.supRecipeForgetWhy
  end)
  attachTip(ui.shop, function()
    return L.supShopWhy
  end)
  attachTip(ui.needs, function()
    return L.supNeedsWhy
  end)
  attachTip(ui.save, function()
    return L.supSaveWhy
  end)
  attachTip(ui.close, function()
    return L.supCloseWhy
  end)
  -- Rückfrage bei ungespeichertem Entwurf (Verwerfen / Zurück), eigenes kleines Fenster wie im Ausrüstungsplaner
  ui.confirm = CreateFrame("Frame", nil, frame)
  ui.confirm:SetSize(400, 120)
  ui.confirm:SetPoint("CENTER", frame, "CENTER", 0, 0)
  pcall(ui.confirm.SetFrameStrata, ui.confirm, "FULLSCREEN_DIALOG")
  ui.confirm:EnableMouse(true)
  Theme.window(ui.confirm, { popup = true, alpha = 0.99 })
  ui.confirmText = makeText(ui.confirm, "rowTitle")
  ui.confirmText:SetPoint("TOP", ui.confirm, "TOP", 0, -16)
  ui.confirmText:SetWidth(360)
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
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "GoalHubSupplyWindow")
  end
  frame:SetScript("OnHide", function()
    closeConfirm()
    Compat.callMethod(ui.nameEdit, "ClearFocus")
    Compat.callMethod(ui.addEdit, "ClearFocus")
    Compat.callMethod(ui.dMakesEdit, "ClearFocus")
    Compat.callMethod(ui.dReagEdit, "ClearFocus")
    kit.hideTip()
  end)
  frame:Hide()
end

-- Zeichnet den Zutatenbereich (show = Raid-Teil ist eingeklappt). Aus, wenn nichts gewählt ist: dann steht ein Satz mit dem nächsten Schritt da.
function Win.renderDetail(show)
  local function hideAll()
    ui.dHead:Hide()
    ui.dEditBtn:Hide()
    ui.dNote:Hide()
    ui.dMakesLabel:Hide()
    ui.dMakesEdit:Hide()
    ui.dReagLabel:Hide()
    ui.dReagEdit:Hide()
    ui.dSave:Hide()
    ui.dForget:Hide()
    for _, line in ipairs(ui.dLines) do
      line:Hide()
    end
  end
  hideAll()
  if not show then
    return
  end
  local detail = Win.detail()
  ui.dHead:Show()
  ui.dNote:Show()
  if not detail then
    ui.dHead:SetText(L.supDetailNone)
    ui.dNote:SetText(L.supDetailNoneWhy)
    return
  end
  local editing = Win.editing()
  ui.dHead:SetText(string.format(detail.mode == "craft" and L.supDetailHead or L.supDetailHeadGather, detail.want, detail.name)) -- Name aus dem Spiel
  ui.dEditBtn:Show()
  setButtonText(ui.dEditBtn, detail.source and L.supRecipeEdit or L.supRecipeAdd)
  setEnabled(ui.dEditBtn, not inCombat())
  if editing then
    ui.dMakesLabel:Show()
    ui.dMakesEdit:Show()
    ui.dReagLabel:Show()
    ui.dReagEdit:Show()
    ui.dSave:Show()
    ui.dMakesLabel:SetText(L.supRecipeMakesLabel)
    ui.dReagLabel:SetText(L.supRecipeReagLabel)
    setButtonText(ui.dSave, L.supRecipeSave)
    setEnabled(ui.dSave, not inCombat())
    ui.dForget:SetShown(detail.source == "manual")
    setButtonText(ui.dForget, L.supRecipeForget)
    -- bei jedem Wechsel des Dings oder der Ansicht mit dem bekannten Rezept vorbelegen
    local key = tostring(detail.id) .. ":" .. tostring(state.editRecipe)
    if ui.dFilled ~= key then
      ui.dFilled = key
      local recipe, makes = Supply.recipeFor(detail.id)
      ui.dMakesEdit:SetText(recipe and tostring(makes) or "1")
      local parts = {}
      for _, rid in ipairs(Supply.sortedIds(recipe and recipe.reagents or {})) do
        parts[#parts + 1] = rid .. " x " .. recipe.reagents[rid]
      end
      ui.dReagEdit:SetText(table.concat(parts, ", "))
    end
    ui.dNote:SetText(detail.source == nil and string.format(L.supDetailNoRecipe, detail.name) or L.supRecipeFromHandNote)
  else
    ui.dFilled = nil
    for index, line in ipairs(ui.dLines) do
      local text = detail.lines[index]
      if text then
        line:SetText(text)
        line:Show()
      end
    end
    if detail.mode ~= "craft" then
      ui.dNote:SetText(L.supDetailGatherNote)
    elseif detail.more > 0 then
      ui.dNote:SetText(string.format(L.supDetailMore, detail.more))
    elseif detail.source == "manual" then
      ui.dNote:SetText(L.supRecipeFromHand)
    else
      ui.dNote:SetText(L.supRecipeFromBook)
    end
  end
end

render = function()
  if not (ui.frame and ui.frame:IsShown()) or inCombat() then
    return -- im Kampf wird nichts gezeichnet und nichts gelesen
  end
  local combat = false
  ui.title:SetText(state.uid and L.supWinTitleEdit or L.supWinTitle)
  ui.intro:SetText(L.supIntro)
  ui.nameLabel:SetText(L.supNameLabel)
  if ui.nameEdit:GetText() ~= state.name then
    ui.nameEdit:SetText(state.name)
  end
  ui.eventLabel:SetText(L.supStep1)
  -- Ereignisse mit Datum, dazu "Ohne Termin"
  local dated = {}
  for _, event in ipairs(Calendar.events) do
    if event.date then
      dated[#dated + 1] = event
    end
  end
  for index, button in ipairs(ui.eventButtons) do
    local event = dated[index]
    if event then
      button.choice = event.key
      setButtonText(button, L[event.title])
      markSelected(button, state.event == event.key)
      button:Show()
    elseif index == #dated + 1 then
      button.choice = false
      setButtonText(button, L.supNoEvent)
      markSelected(button, state.event == nil)
      button:Show()
    else
      button.choice = nil
      button:Hide()
    end
    -- ein vergangener Anlass ist ausgegraut (nur wählbar, solange er schon gewählt ist)
    local past = button.choice and button.choice ~= false and (Calendar.daysUntil(button.choice) or 0) < 0 or false
    setEnabled(button, not combat and not (past and state.event ~= button.choice))
  end
  if state.event then
    local days = Calendar.daysUntil(state.event)
    ui.eventDate:SetText(string.format((days and days < 0) and L.supEventWas or L.supEventOpens, Calendar.dateText(state.event) or ""))
  else
    ui.eventDate:SetText(L.supEventNone)
  end
  ui.later:SetText(string.format(L.supLater, laterNames()))
  ui.roleLabel:SetText(L.supStep2)
  for _, button in ipairs(ui.roleButtons) do
    setButtonText(button, L[Calendar.ROLE_KEYS[button.role]])
    markSelected(button, state.role == button.role)
    setEnabled(button, not combat)
  end
  -- Raid-Teil und Zutatenbereich teilen sich den Platz oben
  local showEvent = state.showEvent
  ui.eventLabel:SetShown(showEvent)
  ui.eventDate:SetShown(showEvent)
  ui.later:SetShown(showEvent)
  ui.roleLabel:SetShown(showEvent)
  if not showEvent then
    for _, button in ipairs(ui.eventButtons) do
      button:Hide()
    end
    for _, button in ipairs(ui.roleButtons) do
      button:Hide()
    end
  else
    for _, button in ipairs(ui.roleButtons) do
      button:Show()
    end
  end
  setButtonText(ui.eventToggle, L.supEventToggle)
  markSelected(ui.eventToggle, showEvent)
  setEnabled(ui.eventToggle, not combat)
  Win.renderDetail(not showEvent)
  ui.listLabel:SetText(showEvent and L.supStep3 or L.supItemsHeading)
  local rows = Win.rows()
  local pages = math.max(1, math.ceil(#rows / ROWS))
  state.page = math.max(1, math.min(state.page, pages))
  for index, w in ipairs(ui.rowWidgets) do
    local row = rows[(state.page - 1) * ROWS + index]
    w.row = row
    w.id = row and row.id or nil
    if row then
      setChecked(w.check, row.checked)
      w.name:SetText(row.name) -- Name aus dem Spiel
      w.why:SetText(row.why and L[row.why] or L.supWhyOwn)
      w.why:Show()
      w.have:SetText(string.format(L.supHave, row.have))
      local qtyText = row.qty and tostring(row.qty) or ""
      if w.qty:GetText() ~= qtyText then
        w.qty:SetText(qtyText)
      end
      w.check:Show()
      w.name:Show()
      w.have:Show()
      w.qty:SetShown(row.qty ~= nil)
      w.minus:SetShown(row.qty ~= nil)
      w.plus:SetShown(row.qty ~= nil)
      w.mode:SetShown(row.qty ~= nil)
      setButtonText(w.mode, row.mode == "craft" and L.supModeCraft or L.supModeGather)
      markSelected(w.mode, row.mode == "craft")
      w.zut:SetShown(row.qty ~= nil and row.mode == "craft")
      setButtonText(w.zut, L.supBtnIngredients)
      markSelected(w.zut, row.selected == true and not state.showEvent)
      setEnabled(w.check, not combat)
      setEnabled(w.minus, not combat)
      setEnabled(w.plus, not combat)
      setEnabled(w.mode, not combat)
      setEnabled(w.zut, not combat)
    else
      w.check:Hide()
      w.name:Hide()
      w.why:Hide()
      w.have:Hide()
      w.qty:Hide()
      w.minus:Hide()
      w.plus:Hide()
      w.mode:Hide()
      w.zut:Hide()
    end
  end
  ui.empty:SetText(state.event == nil and L.supListEmptyBlank or L.supListEmpty)
  ui.empty:SetShown(#rows == 0)
  setButtonText(ui.prev, L.glyphPrev)
  setButtonText(ui.next, L.glyphNext)
  ui.pageText:SetText(string.format(L.wizPickPage, state.page, pages))
  setEnabled(ui.prev, state.page > 1)
  setEnabled(ui.next, state.page < pages)
  ui.prev:SetShown(pages > 1)
  ui.next:SetShown(pages > 1)
  ui.pageText:SetShown(pages > 1)
  ui.addLabel:SetText(L.supAddLabel)
  setButtonText(ui.addButton, L.supAddButton)
  setEnabled(ui.addButton, not combat)
  setButtonText(ui.close, L.btnClose)
  setButtonText(ui.shop, L.supShop)
  setButtonText(ui.needs, L.supNeeds)
  setEnabled(ui.needs, not combat)
  setEnabled(ui.shop, not combat and state.uid ~= nil)
  setButtonText(ui.save, state.uid and L.supSaveEdit or L.supSave)
  setEnabled(ui.save, not combat)
  ui.message:SetText(messageText())
end
Win.render = render

---------------------------------------------------------------------------
-- Öffnen und Schließen
---------------------------------------------------------------------------

local hookLinks -- unten gesetzt (Haken auf das Einfügen von Links)

function Win.open(uid, opts)
  if inCombat() then
    ns.print(L.goalErrCombat)
    return false
  end
  if not ui.frame then
    build()
    hookLinks()
  end
  if state.suspended and Win.isDirty() and (uid == nil or uid == state.uid) then
    -- ein bei Kampfbeginn zurückgestellter Entwurf kommt zurück, er geht nicht still verloren
    state.suspended = false
    say("supMsgResume")
  elseif state.suspended and Win.isDirty() then
    -- ein anderer Vorrat wird verlangt: der Entwurf kommt zurück ins Fenster, und die Rückfrage kommt wie im Ausrüstungsplaner
    state.suspended = false
    ui.frame:Show()
    render()
    Win.ask(function()
      Win.load(uid)
      render()
    end)
    return false
  else
    Win.load(uid, opts and opts.blank or false)
  end
  ui.frame:Show()
  -- Ist der Bildschirm zu klein, wird das Fenster verkleinert (wie im Planer)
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
function Win.ask(action)
  state.confirmAction = action
  if ui.confirm then
    ui.confirmText:SetText(string.format(L.supConfirmText, state.name or ""))
    setButtonText(ui.confirmDiscard, L.supConfirmDiscard)
    setButtonText(ui.confirmBack, L.supConfirmBack)
    ui.confirm:Show()
  end
end

function Win.hide()
  if ui.frame then
    ui.frame:Hide()
  end
end

function Win.isOpen()
  return ui.frame ~= nil and ui.frame:IsShown()
end

-- Umschalt-Klick auf einen Gegenstand im Spiel setzt den Link in das Feld, das gerade den Fokus hat (wie im Planer und im Assistenten). Zwei Haken (alt und neu)
-- können denselben Klick melden: derselbe Link innerhalb von 0,2 Sekunden zählt einmal.
local lastLink, lastLinkAt = nil, 0

local function onInsertLink(link)
  if type(link) ~= "string" or not Win.isOpen() or inCombat() then
    return
  end
  local now = (type(GetTime) == "function") and GetTime() or 0
  if link == lastLink and now - lastLinkAt < 0.2 then
    return
  end
  for _, box in ipairs(ui.editBoxes or {}) do
    local okFocus, focused = Compat.callMethod(box, "HasFocus")
    local okShown, visible = Compat.callMethod(box, "IsVisible")
    if okFocus and focused == true and okShown and visible == true then
      lastLink, lastLinkAt = link, now
      Compat.callMethod(box, "Insert", link)
      return
    end
  end
end

-- Der Haken auf das Einfügen von Links wird erst beim ersten Bau des Fensters gesetzt (nicht beim Laden des Addons)
local linksHooked = false
hookLinks = function()
  if linksHooked or not Compat.has("hooksecurefunc") then
    return
  end
  linksHooked = true
  local function handler(link)
    ns.safe("supplywindow:link", onInsertLink, link)
  end
  if Compat.has("ChatEdit_InsertLink") then
    pcall(hooksecurefunc, "ChatEdit_InsertLink", handler)
  end
  if Compat.has("ChatFrameUtil.InsertLink") then
    pcall(hooksecurefunc, _G.ChatFrameUtil, "InsertLink", handler)
  end
end

-- Die Gegenstandsinfo ist da: ein noch unberührter neuer Entwurf wird mit den jetzt bekannten Vorschlägen angehakt. Im Kampf geschieht nichts.
ns.addHook("itemInfo", function()
  if Win.isOpen() and not inCombat() then
    if not state.uid and not state.touched then
      applyDefaults()
    end
    render()
  end
end)

ns.addHook("language", function()
  if ui.frame and not inCombat() then
    if not state.uid and not state.nameEdited then
      state.name = defaultName()
    end
    render()
  end
end)

-- Bei Kampfbeginn schließt das Fenster (wie der Planer und das Teilen-Fenster); der Entwurf bleibt, nach dem Kampf kommt er beim Öffnen zurück
ns.addHook("combatStart", function()
  closeConfirm()
  if Win.isOpen() then
    state.suspended = true
    ui.frame:Hide()
  end
end)
