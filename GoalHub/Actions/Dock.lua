local ADDON, ns = ...

-- Dock (0.4.0): die gemeinsame Schicht für alles, was im Spiel etwas verändert (ns.Act), und das kleine Feld
-- neben Händler, Bank und Briefkasten (ns.Dock).
--
-- Grundsätze: Nichts geschieht von selbst. Jede Handlung, die etwas im Spiel verändert, läuft über ns.Act.run und braucht
-- (1) keinen Kampf, (2) einen Klick (der Merker wird nur von der Klick-Hülle gesetzt, siehe ns.Act.click), (3) einen eingeschalteten Schalter.
-- Briefe schickt immer der Spieler selbst ab.

local Compat = ns.Compat
local L = ns.L

local Act = { clicking = false, refused = 0 }
ns.Act = Act

local SWITCHES = { "sellJunk", "mailToAlt", "bankList", "shopping", "tooltip", "toast" }
Act.switches = SWITCHES

local listeners = {}

-- Ist die Hilfe eingeschaltet? Vorgabe: an.
function Act.enabled(name)
  local actions = ns.db and ns.db.settings.actions
  if type(actions) ~= "table" then
    return true
  end
  return actions[name] ~= false
end

function Act.setEnabled(name, on)
  if not ns.db then
    return
  end
  if type(ns.db.settings.actions) ~= "table" then
    ns.db.settings.actions = {}
  end
  ns.db.settings.actions[name] = on and true or false
  for _, fn in ipairs(listeners) do
    ns.safe("act:switch", fn, name, on and true or false)
  end
end

-- Module melden sich an, um bei einem Schalterwechsel ihre Ereignisse neu anzumelden
function Act.onSwitch(fn)
  table.insert(listeners, fn)
end

-- Die Klick-Hülle: setzt den Merker "das stammt aus einem Klick" nur für die Dauer des Behandlers
function Act.click(fn)
  return function(...)
    local previous = Act.clicking
    Act.clicking = true
    local ok, err = pcall(fn, ...)
    Act.clicking = previous
    if not ok then
      ns.safe("act:click", error, err, 0)
    end
  end
end

-- Eine Folge-Aktion zu späterer Zeit (z. B. weitere Gegenstände verkaufen): gilt als vom selben Klick ausgelöst
function Act.later(seconds, fn)
  local derived = Act.clicking
  local scheduled = ns.after(seconds, function()
    local previous = Act.clicking
    Act.clicking = derived
    ns.safe("act:later", fn)
    Act.clicking = previous
  end)
  if not scheduled then
    ns.safe("act:later", fn)
  end
end

-- Führt eine Handlung aus, die etwas im Spiel verändert. Liefert wie ns.safe: Erfolg und Ergebnis, oder false.
-- name: Bezeichnung für Fehlerberichte; switchName: der Schalter der Hilfe (oder nil)
Act.depth = 0

function Act.run(name, switchName, fn, ...)
  if ns.inCombat() then
    ns.print(L.actNoCombat)
    return false
  end
  if not Act.clicking then
    Act.refused = Act.refused + 1 -- eine Handlung ohne Klick wird nie ausgeführt
    return false
  end
  if switchName and not Act.enabled(switchName) then
    return false
  end
  Act.depth = Act.depth + 1
  local ok, result = ns.safe("act:" .. name, fn, ...)
  Act.depth = Act.depth - 1
  return ok, result
end

---------------------------------------------------------------------------
-- Sitzungen, Wächter, Abbruch
---------------------------------------------------------------------------

Act.epoch = 0 -- zählt hoch, wenn alles Laufende abgebrochen wird (Fenster zu, Kampf)
Act.locks = {}

-- Frames des Spiels nur lesend und geschützt: true/false, oder nil, wenn es das Fenster nicht gibt oder nichts zu lesen ist.
-- IsShown sagt nur den eigenen Zustand eines Fensters (ein Unterfenster wie SendMailFrame bleibt "gezeigt", wenn das Elternfenster
-- zugeht). Darum zählt IsVisible; fehlt es, gilt IsShown UND das Elternfenster (GetParent, höchstens 5 Ebenen bis zur Wurzel).
function Act.gameShown(name)
  local frame = Compat.rawPath(name)
  if type(frame) ~= "table" then
    return nil
  end
  local okVisible, visible = Compat.callMethod(frame, "IsVisible")
  if okVisible and not Compat.isSecret(visible) and type(visible) == "boolean" then
    return visible
  end
  local okShown, shown = Compat.callMethod(frame, "IsShown")
  if not okShown or Compat.isSecret(shown) or type(shown) ~= "boolean" then
    return nil
  end
  if not shown then
    return false
  end
  local current = frame
  for _ = 1, 5 do
    local okParent, parent = Compat.callMethod(current, "GetParent")
    if not okParent or type(parent) ~= "table" or Compat.isSecret(parent) then
      break
    end
    local okParentShown, parentShown = Compat.callMethod(parent, "IsShown")
    if okParentShown and parentShown == false then
      return false
    end
    current = parent
  end
  return true
end

-- Freie Plätze in den Taschen (live gelesen)
function Act.freeBagSlots()
  local free = 0
  for bag = 0, Compat.globalNumber("NUM_BAG_SLOTS", 4) do
    local slots = Compat.numSlots(bag)
    for slot = 1, slots or 0 do
      if not Compat.itemInfo(bag, slot) then
        free = free + 1
      end
    end
  end
  return free
end

-- Ist die Sitzung dieses Moduls (Händler, Bank, Briefkasten) offen und gehört sie dem aktuellen Charakter?
function Act.sessionOpen(module)
  return module.open == true and module.char ~= nil and module.char == ns.charKey()
end

-- Ein Fenster, das die Bedeutung von UseContainerItem ändert, ist offen (außer dem eigenen): Name oder nil.
-- Händler (verkauft), Bank (lagert um), Brief (hängt an), Handel und Auktionshaus (legen ein).
-- Unabhängig von den Schaltern der Hilfen: die Module melden ihren Stand, und alle bekannten Fenster des Spiels
-- werden über IsShown (geschützt) gefragt. Zum eigenen Vorgang gehörende Fenster zählen nicht.
local OWN_FRAMES = { merchant = { MerchantFrame = true }, bank = { BankFrame = true }, mail = { MailFrame = true, SendMailFrame = true } }
local WATCHED_FRAMES = { "MerchantFrame", "BankFrame", "MailFrame", "SendMailFrame", "GuildBankFrame", "AuctionFrame",
  "AuctionHouseFrame", "TradeFrame", "CraftFrame" }

function Act.blockingWindow(own)
  local modules = { merchant = ns.Merchant, bank = ns.Bank, mail = ns.Mail }
  for name, module in pairs(modules) do
    if name ~= own and type(module) == "table" and module.open then
      return name
    end
  end
  local mine = OWN_FRAMES[own] or {}
  for _, frame in ipairs(WATCHED_FRAMES) do
    if not mine[frame] and Act.gameShown(frame) == true then
      return frame
    end
  end
  return nil
end

-- Baut den Wächter einer Sitzung. spec = { module = ns.Merchant usw. (mit .open und .generation), frame = "MerchantFrame",
-- own = "merchant", sendTab = true (der Senden-Reiter muss gezeigt werden) }.
-- Der Wächter liefert true nur, wenn: das Fenster nach eigenem Stand offen ist UND die Sitzungsnummer dieselbe ist UND das Spiel
-- es bestätigt (soweit lesbar) UND derselbe Charakter UND kein Kampf UND kein anderes Fenster dazwischen UND nichts abgebrochen wurde.
function Act.sessionGuard(spec)
  local generation = spec.module.generation
  local epoch = Act.epoch
  local char = spec.module.char -- der Charakter, der das Fenster geöffnet hat
  return function()
    if epoch ~= Act.epoch or not spec.module.open or generation ~= spec.module.generation then
      return false
    end
    if ns.inCombat() or char == nil or ns.charKey() ~= char then
      return false
    end
    if spec.frame and Act.gameShown(spec.frame) == false then
      return false
    end
    if spec.sendTab and Act.gameShown("SendMailFrame") == false then
      return false
    end
    if Act.blockingWindow(spec.own) then
      return false
    end
    return true
  end
end

-- Alles Laufende endet sofort und endgültig (Fenster zu, Kampfbeginn). Hängt ein Gegenstand am Mauszeiger,
-- den GoalHub dort hingelegt hat, geht er zurück (ClearCursor löscht nie etwas).
function Act.abortAll()
  Act.epoch = Act.epoch + 1
  Act.locks = {}
  Act.cleanupCursor()
end

-- Annahme, im Spiel prüfen: ClearCursor legt den Gegenstand an seinen Platz zurück
function Act.cleanupCursor()
  if not Act.cursorMine then
    return
  end
  Act.cursorMine = false
  local fn = Compat.rawPath("ClearCursor")
  if type(fn) == "function" then
    pcall(fn)
  end
end

-- Sperre je Vorgang: false, wenn er schon läuft (oder gerade gelaufen ist und noch nicht abgeglichen wurde)
function Act.lock(key, seconds)
  local now = GetTime()
  local until_ = Act.locks[key]
  if until_ and until_ > now then
    return false
  end
  Act.locks[key] = now + (seconds or 3)
  return true
end

function Act.unlock(key)
  Act.locks[key] = nil
end

-- Arbeitet eine Liste in kleinen Schüben ab (je Schub höchstens perBatch Schritte, dazwischen 0,1 Sekunden),
-- damit das Spiel schnelle Folgen von Aufrufen nicht drosselt. Jeder Schub ist eine eigene Act.run-Handlung.
-- guard() ist PFLICHT und wird vor JEDEM einzelnen Schritt (und vor jedem Schub) gefragt; liefert sie nicht true,
-- endet der Schub sofort und endgültig (doneFn(false)). Ohne guard wirft Act.batch einen Fehler.
-- stepFn(eintrag) liefert "stop", um abzubrechen. doneFn(abgeschlossen) kommt am Ende (false = abgebrochen).
function Act.batch(name, switchName, list, perBatch, guard, stepFn, doneFn)
  if type(guard) ~= "function" then
    error("Act.batch braucht eine Wächter-Funktion (guard)", 2)
  end
  local index = 0
  local ended = false
  local function finish(completed)
    if not ended then
      ended = true
      doneFn(completed)
    end
  end
  local function run()
    if ended then
      return
    end
    if not guard() then
      finish(false)
      return
    end
    local aborted = false
    local ok = Act.run(name, switchName, function()
      local count = 0
      while index < #list and count < perBatch do
        if not guard() then
          aborted = true
          return "aborted"
        end
        index = index + 1
        local verdict = stepFn(list[index])
        if verdict == "stop" then
          index = #list + 1
          return "stopped"
        end
        count = count + 1
      end
      return "ok"
    end)
    if not ok or aborted then
      finish(false)
    elseif index >= #list then
      finish(true)
    else
      Act.later(0.1, run)
    end
  end
  run()
end

---------------------------------------------------------------------------
-- Spiel-Funktionen, die etwas verändern. Jede einzeln geschützt, jede nur innerhalb von Act.run.
-- Alle Annahmen: im Spiel prüfen. Liefert true, wenn der Aufruf lief; false, wenn es sie nicht gibt oder sie scheiterte.
---------------------------------------------------------------------------

local function gameCall(path, altPath, ...)
  if Act.depth <= 0 then
    return false -- außerhalb von Act.run wird nie etwas verändert
  end
  local fn = Compat.rawPath(path) -- fremde/optionale Tabellen nur über rawget
  if type(fn) ~= "function" and altPath then
    fn = Compat.rawPath(altPath)
  end
  if type(fn) ~= "function" then
    return false
  end
  local ok = pcall(fn, ...)
  return ok
end

Act.game = {}

-- Annahme, im Spiel prüfen: ein Rechtsklick auf einen Taschenplatz verkauft beim offenen Händler und
-- legt bei offener Bank den Bankinhalt in die Taschen
function Act.game.use(bag, slot)
  return gameCall("C_Container.UseContainerItem", "UseContainerItem", bag, slot)
end

-- Annahme, im Spiel prüfen: nimmt den Gegenstand auf den Mauszeiger
function Act.game.pickup(bag, slot)
  local ok = gameCall("C_Container.PickupContainerItem", "PickupContainerItem", bag, slot)
  if ok then
    Act.cursorMine = true -- liegt etwas am Mauszeiger, geht es bei Abbruch zurück
  end
  return ok
end

-- Annahme, im Spiel prüfen: legt den Gegenstand vom Mauszeiger in den Anhang Nummer n des Briefs
function Act.game.attach(n)
  return gameCall("ClickSendMailItemButton", nil, n)
end

-- Liegt etwas am Mauszeiger? true/false, oder nil, wenn das Spiel es nicht sagt
function Act.game.cursorHasItem()
  local ok, has = Compat.try("CursorHasItem")
  if not ok or Compat.isSecret(has) or type(has) ~= "boolean" then
    return nil
  end
  return has
end

-- Annahme, im Spiel prüfen: legt den Gegenstand vom Mauszeiger zurück (löscht nie etwas)
function Act.game.clearCursor()
  Act.cursorMine = false
  return gameCall("ClearCursor", nil)
end

-- Annahme, im Spiel prüfen: kauft menge Stück an Händlerplatz index
function Act.game.buy(index, quantity)
  return gameCall("BuyMerchantItem", nil, index, quantity)
end

-- Annahme, im Spiel prüfen: wechselt im Briefkasten zum Reiter "Senden" (Reiter 2)
function Act.game.mailSendTab()
  if gameCall("MailFrameTab_OnClick", nil, nil, 2) then
    return true
  end
  local tab = Compat.rawPath("MailFrameTab2")
  if type(tab) == "table" then
    local ok = pcall(tab.Click, tab)
    return ok
  end
  return false
end

-- Annahme, im Spiel prüfen: trägt den Empfänger im Feld des Briefs ein
function Act.game.mailRecipient(name)
  if Act.depth <= 0 then
    return false
  end
  local box = Compat.rawPath("SendMailNameEditBox")
  if type(box) ~= "table" then
    return false
  end
  local ok = pcall(box.SetText, box, name)
  return ok
end

-- Ereignisse an einem Frame an- oder abmelden (nur die, die die Hilfe im Moment braucht)
function Act.setEvents(frame, events, wanted)
  if not frame then
    return
  end
  for _, event in ipairs(events) do
    if wanted then
      pcall(frame.RegisterEvent, frame, event) -- Annahme, im Spiel prüfen: nicht jedes Ereignis gibt es in Forever
    else
      pcall(frame.UnregisterEvent, frame, event)
    end
  end
end

-- Ein Frame mit Ereignis-Behandler. handlers[event] = function(...)
function Act.newEventFrame(label, handlers)
  local ok, frame = pcall(CreateFrame, "Frame")
  if not ok or type(frame) ~= "table" then
    return nil
  end
  frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then
      ns.safe(label .. ":" .. event, handler, ...)
    end
  end)
  return frame
end

---------------------------------------------------------------------------
-- Das kleine Feld
---------------------------------------------------------------------------

local Dock = { docks = {}, hostHooked = {}, closedByUser = {} }
ns.Dock = Dock

local MAX_ROWS = 8
local WIDTH = 280
local ROW_HEIGHT = 32

-- Das Fenster des Spiels, an das sich das Feld hängt
local HOST_FRAMES = { merchant = "MerchantFrame", bank = "BankFrame", mail = "MailFrame" }

local Theme = ns.Theme

local function makeText(parent, kind)
  return Theme.text(parent, kind)
end

local function newButton(parent, width, onClick)
  -- Jeder Klick läuft durch die Klick-Hülle: nur so darf eine Handlung etwas im Spiel verändern
  local button
  button = Theme.button(parent, width, 20, Act.click(function(...)
    onClick(...)
    -- Während des Vorgangs gesperrt; das nächste Auffrischen des Feldes macht die Schaltfläche wieder frei
    Compat.callMethod(button, "SetEnabled", false)
  end), "small")
  button.setText = function(text)
    if button.goalhubLabel then
      button.goalhubLabel:SetText(text)
    else
      button:SetText(text)
    end
  end
  button.getText = function()
    if button.goalhubLabel then
      return button.goalhubLabel:GetText()
    end
    return button:GetText()
  end
  return button
end

local function build(context)
  local frame = CreateFrame("Frame", "GoalHubDock" .. context, UIParent)
  frame:SetSize(WIDTH, 120)
  pcall(frame.SetFrameStrata, frame, "HIGH")
  frame:EnableMouse(true)
  local win = Theme.window(frame, { alpha = 0.95 }) -- "Dunkel": dunkle Fläche mit schlichtem Metallrahmen
  -- "Dunkel" (0.10.1 nach Prüfung): derselbe Innenabstand wie am Feld des Auktionshauses (14 seitlich, 6 oben und unten); der Rahmen sitzt außen
  local book = Theme.book()
  local px, py = book and 14 or 8, book and 6 or 0
  local dock = { frame = frame, rows = {}, win = win, px = px, py = py }
  dock.title = makeText(frame, "rowTitle")
  dock.title:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -6 - py)
  dock.title:SetWidth(WIDTH - 90 - (px - 8))
  dock.close = newButton(frame, 76, function()
    Dock.closedByUser[context] = true
    frame:Hide()
  end)
  dock.close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -4 - (px - 8), -4 - py)
  dock.sentence = makeText(frame, "line")
  dock.sentence:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -26 - py)
  dock.sentence:SetWidth(WIDTH - 2 * px)
  dock.sentence:SetHeight(26)
  pcall(dock.sentence.SetWordWrap, dock.sentence, true)
  for i = 1, MAX_ROWS do
    local row = {}
    if book then
      row.icon = Theme.icon(frame, 22) -- "Dunkel" (0.11.1): schlichter dünner Rand in gedämpftem Gold statt eines Rahmens aus dem Spiel
    else
      row.icon = frame:CreateTexture(nil, "ARTWORK")
      row.icon:SetSize(24, 24)
    end
    row.text = makeText(frame, "line")
    row.text:SetWidth(WIDTH - 130 - 2 * (px - 8) - (book and 6 or 0))
    row.text:SetHeight(28)
    pcall(row.text.SetWordWrap, row.text, true)
    pcall(row.text.SetMaxLines, row.text, 2)
    row.button = newButton(frame, 90, function()
      if row.onClick then
        row.onClick()
      end
    end)
    dock.rows[i] = row
  end
  dock.more = makeText(frame, "note")
  dock.all = newButton(frame, WIDTH - 2 * px, function()
    if dock.onAll then
      dock.onAll()
    end
  end)
  frame:Hide()
  return dock
end

-- Hängt das Feld rechts neben das Spiel-Fenster, sonst in die Bildschirmmitte
local function anchor(dock, context)
  local frame = dock.frame
  frame:ClearAllPoints()
  local host = rawget(_G, HOST_FRAMES[context])
  if type(host) == "table" then
    -- Dunkel (0.10.1 nach Prüfung): um die Breite des Metallrahmens (outer) nach rechts, damit Rahmen und Fläche nicht über dem Fenster
    -- des Spiels und seinem Schließen-Kreuz liegen
    local outer = (Theme.book() and dock.win and dock.win.metal and dock.win.metal.outer) or 0
    frame:SetPoint("TOPLEFT", host, "TOPRIGHT", 4 + outer, 0)
    if not Dock.hostHooked[context] then
      Dock.hostHooked[context] = true
      -- Es schließt mit dem Fenster des Spiels. Bewusst HookScript auf OnHide und nicht hooksecurefunc(host, "Hide"): Das Fenster kann sich auch
      -- anders schließen (über sein Elternfenster, SetShown, die Fensterverwaltung des Spiels); OnHide kommt in jedem Fall. HookScript hängt
      -- nur einen Nachlauf an und verändert die geschützte Funktion des Spiels nicht (kein Taint).
      Compat.callMethod(host, "HookScript", "OnHide", function()
        Dock.hide(context)
      end)
    end
  else
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  end
end

-- Zeigt das Feld für einen Zusammenhang ("merchant", "bank", "mail").
-- spec = { title, sentence, rows = { { icon, text, label, onClick } }, allLabel, onAll }
-- Liefert true, wenn es gezeigt wird. Im Kampf und nach "Schließen" bleibt es zu.
function Dock.open(context, spec)
  if ns.inCombat() or Dock.closedByUser[context] or #spec.rows == 0 then
    Dock.hide(context)
    return false
  end
  local dock = Dock.docks[context]
  if not dock then
    dock = build(context)
    Dock.docks[context] = dock
  end
  anchor(dock, context)
  dock.title:SetText(spec.title)
  dock.sentence:SetText(spec.sentence)
  dock.close.setText(L.dockClose)
  -- 0.11.1: jeder Klick sperrt seine Schaltfläche (newButton); "Schließen" muss beim nächsten Öffnen wieder frei sein, sonst bleibt es tot
  Compat.callMethod(dock.close, "SetEnabled", true)
  local shown = math.min(#spec.rows, MAX_ROWS)
  local px, py = dock.px or 8, dock.py or 0
  local y = -58 - py
  for i = 1, MAX_ROWS do
    local row = dock.rows[i]
    local item = spec.rows[i]
    if item and i <= shown then
      row.onClick = item.onClick
      row.icon:ClearAllPoints()
      row.icon:SetPoint("TOPLEFT", dock.frame, "TOPLEFT", px, y)
      if item.icon then
        row.icon:SetTexture(item.icon)
      else
        row.icon:SetTexture(nil)
      end
      row.icon:Show()
      row.text:ClearAllPoints()
      row.text:SetPoint("TOPLEFT", dock.frame, "TOPLEFT", px + (Theme.book() and 28 or 22), y - 2)
      row.text:SetText(item.text)
      row.text:Show()
      row.button:ClearAllPoints()
      row.button:SetPoint("TOPRIGHT", dock.frame, "TOPRIGHT", -(px - 2), y - 4)
      if item.label then
        row.button.setText(item.label)
        Compat.callMethod(row.button, "SetEnabled", true)
        row.button:Show()
      else
        row.button:Hide()
      end
      y = y - ROW_HEIGHT
    else
      row.onClick = nil
      row.icon:Hide()
      row.text:SetText("")
      row.text:Hide()
      row.button:Hide()
    end
  end
  if #spec.rows > shown then
    dock.more:ClearAllPoints()
    dock.more:SetPoint("TOPLEFT", dock.frame, "TOPLEFT", px, y - 2)
    dock.more:SetText(string.format(L.dockMore, #spec.rows - shown))
    dock.more:Show()
    y = y - 16
  else
    dock.more:SetText("")
    dock.more:Hide()
  end
  if spec.allLabel then
    dock.onAll = spec.onAll
    dock.all:ClearAllPoints()
    dock.all:SetPoint("TOPLEFT", dock.frame, "TOPLEFT", px, y - 4)
    dock.all.setText(spec.allLabel)
    Compat.callMethod(dock.all, "SetEnabled", true)
    dock.all:Show()
    y = y - 28
  else
    dock.onAll = nil
    dock.all:Hide()
  end
  dock.frame:SetHeight(-y + 8 + py)
  dock.frame:Show()
  return true
end

function Dock.hide(context)
  local dock = Dock.docks[context]
  if dock then
    dock.frame:Hide()
  end
end

-- Das Spiel-Fenster wurde neu geöffnet: "Schließen" gilt nur bis dahin
function Dock.reset(context)
  Dock.closedByUser[context] = nil
end

function Dock.isShown(context)
  local dock = Dock.docks[context]
  return dock ~= nil and dock.frame:IsShown()
end

-- Im Kampf schließen alle Felder
ns.addHook("combatStart", function()
  Act.abortAll() -- laufende Schübe enden sofort und endgültig
  for context in pairs(Dock.docks) do
    Dock.hide(context)
  end
end)
