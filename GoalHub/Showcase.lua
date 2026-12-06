local ADDON, ns = ...

-- Showcase (0.15.1): der Vorführmodus. Öffnet nacheinander jedes GoalHub-Fenster mit den echten Daten des Charakters und macht von jedem ein
-- Bildschirmfoto in den Ordner Screenshots des Spiels. Zweck: Darstellungsfehler lassen sich so melden und außerhalb des Spiels ansehen.
-- Es wird nur angesehen: nichts wird gespeichert, kein Ziel angelegt, nichts verändert (nur GoalHubDB.showcase.last bekommt eine Zeile je Station).
-- Ablauf je Station: öffnen, 1,2 Sekunden warten, Bildschirmfoto, 0,8 Sekunden warten, schließen, nächste.
-- Im Kampf startet es nicht und bricht bei Kampfbeginn sofort ab (im Kampf liest GoalHub nichts).
--
-- Annahme, im Spiel prüfen: ob ein Addon Screenshot() aufrufen darf und das Spiel danach SCREENSHOT_SUCCEEDED / SCREENSHOT_FAILED meldet.
-- Rückfall "von Hand": fehlt die Funktion, kommt nach 3 Sekunden keine Bestätigung oder meldet das Spiel einen Fehler, zeigt die kleine Leiste
-- "Station N von M: ... Drück jetzt die Druck-Taste". Es geht weiter bei SCREENSHOT_SUCCEEDED oder mit dem Knopf "Weiter".

local Compat = ns.Compat
local L = ns.L
local Hub = ns.Hub
local Theme = ns.Theme
local kit = Hub.kit

local Showcase = {}
ns.Showcase = Showcase

local ui = {}
Showcase.ui = ui

local SETTLE = 1.2 -- so lange darf sich das Fenster zeichnen, bevor fotografiert wird
local GAP = 0.8 -- Pause nach dem Foto
local TIMEOUT = 3 -- so lange wartet der automatische Weg auf die Bestätigung des Spiels
local DEFAULT_ITEM = 6948 -- Fallback für den Link-Station, wenn der Charakter nichts in den Taschen hat (der Ruhestein)

local run -- der laufende Durchgang oder nil
local runSerial = 0
local eventFrame
local EVENTS = { "SCREENSHOT_SUCCEEDED", "SCREENSHOT_FAILED" }

---------------------------------------------------------------------------
-- Stationen
---------------------------------------------------------------------------

local function hubShown()
  return Hub.ui.frame ~= nil and Hub.ui.frame:IsShown() == true
end

local function hideHub()
  Hub.closeMenus()
  if Hub.ui.frame then
    Hub.ui.frame:Hide()
  end
end

local function savedFit()
  return run and run.saved and run.saved.libFit or false
end

local function savedPage()
  return run and run.saved and run.saved.libPage or 1
end

local function hubTab(key, tab, labelKey)
  return {
    key = key, hub = true,
    title = function()
      return string.format(L.showStHub, L[labelKey])
    end,
    open = function()
      Hub.openTab(tab)
    end,
    shown = function()
      return hubShown() and Hub.currentTab() == tab
    end,
  }
end

-- Eine Gegenstandsnummer für den Wowhead-Link: der erste Gegenstand aus den Taschen des Charakters, sonst der Ruhestein
local function linkItem()
  local rec = ns.db and ns.db.chars and ns.db.chars[ns.charKey() or ""]
  local bags = rec and rec.bags
  if type(bags) == "table" then
    for _, item in ipairs(bags) do
      if type(item) == "table" and type(item.id) == "number" then
        return item.id
      end
    end
  end
  return DEFAULT_ITEM
end

-- Die Stationen in der Reihenfolge der Vorführung. Jede: key, title(), open(), close() (optional), shown(), available() (optional),
-- hub = true, wenn das Hauptfenster zur Station gehört (sonst wird es vorher zugeklappt, damit es nicht ins Foto ragt).
local STATIONS = {
  hubTab("hub_today", "today", "tabToday"),
  hubTab("hub_treasures", "treasures", "tabTreasures"),
  hubTab("hub_stock", "stock", "tabStock"),
  hubTab("hub_farm", "farm", "tabFarm"),
  (function()
    -- 0.16.2: der Reiter "Gold" ist der Ort für alles, was über mehrere Sitzungen geht (Ausbeute, Plätze, Gegnertypen, beste Zeiten, Sitzungen), danach der Markt;
    -- Heute zeigt auch "Gestern offen" und "Besorgen", Schätze das Wertvolle (jeweils eine Station je Reiter genügt, der Rundgang zeigt die Reiter von oben)
    local station = hubTab("hub_gold", "gold", "tabGold")
    station.title = function()
      return L.showStGold
    end
    return station
  end)(),
  {
    key = "bar",
    title = function()
      return L.showStBar
    end,
    open = function()
      ns.GoalBar.preview(true)
    end,
    close = function()
      ns.GoalBar.preview(false) -- danach gilt wieder die Einstellung des Spielers
    end,
    shown = function()
      return ns.GoalBar.ui.frame ~= nil and ns.GoalBar.ui.frame:IsShown() == true
    end,
  },
  {
    key = "wizard",
    title = function()
      return L.showStWizard
    end,
    open = function()
      ns.GoalWizard.open()
    end,
    close = function()
      ns.GoalWizard.hide()
    end,
    shown = function()
      return ns.GoalWizard.isOpen()
    end,
  },
  {
    key = "library",
    title = function()
      return L.showStLib
    end,
    open = function()
      ns.GoalWizard.openLibrary()
      ns.GoalWizard.setLibraryFit(false)
    end,
    close = function()
      ns.GoalWizard.hide()
      ns.GoalWizard.setLibraryFit(savedFit(), savedPage())
    end,
    shown = function()
      return ns.GoalWizard.isOpen()
    end,
  },
  {
    key = "library_fit",
    title = function()
      return L.showStLibFit
    end,
    open = function()
      ns.GoalWizard.openLibrary()
      ns.GoalWizard.setLibraryFit(true)
    end,
    close = function()
      ns.GoalWizard.hide()
      ns.GoalWizard.setLibraryFit(savedFit(), savedPage())
    end,
    shown = function()
      return ns.GoalWizard.isOpen()
    end,
  },
  {
    key = "planner",
    title = function()
      return L.showStPlanner
    end,
    open = function()
      ns.GearPlanner.open() -- ein neues Set, nichts wird gespeichert
    end,
    close = function()
      ns.GearPlanner.hide()
    end,
    shown = function()
      return ns.GearPlanner.isOpen()
    end,
  },
  {
    key = "share_give",
    title = function()
      return L.showStShareGive
    end,
    open = function()
      ns.ShareWindow.open("give")
    end,
    close = function()
      ns.ShareWindow.hide()
    end,
    shown = function()
      return ns.ShareWindow.isOpen()
    end,
  },
  {
    key = "share_take",
    title = function()
      return L.showStShareTake
    end,
    open = function()
      ns.ShareWindow.open("take")
    end,
    close = function()
      ns.ShareWindow.hide()
    end,
    shown = function()
      return ns.ShareWindow.isOpen()
    end,
  },
  {
    key = "link",
    title = function()
      return L.showStLink
    end,
    open = function()
      ns.LinkBox.open("item", linkItem())
    end,
    close = function()
      ns.LinkBox.hide()
    end,
    shown = function()
      return ns.LinkBox.isOpen()
    end,
  },
  {
    key = "tiny",
    title = function()
      return L.showStTiny
    end,
    available = function()
      return ns.FarmTiny.canPreview()
    end,
    open = function()
      run.tinyToken = ns.FarmTiny.preview()
    end,
    close = function()
      if run and run.tinyToken then
        ns.FarmTiny.previewEnd(run.tinyToken)
        run.tinyToken = nil
      end
    end,
    shown = function()
      return ns.FarmTiny.ui.frame ~= nil and ns.FarmTiny.ui.frame:IsShown() == true
    end,
  },
  {
    key = "menu", hub = true,
    title = function()
      return L.showStMenu
    end,
    open = function()
      Hub.openMenu()
    end,
    close = function()
      Hub.closeMenus()
    end,
    shown = function()
      return Hub.ui.menu ~= nil and Hub.ui.menu:IsShown() == true
    end,
  },
  {
    key = "goal_menu", hub = true,
    title = function()
      return L.showStGoalMenu
    end,
    open = function()
      Hub.closeMenus()
      Hub.openGoalMenu()
    end,
    close = function()
      Hub.closeMenus()
    end,
    shown = function()
      return Hub.ui.goalMenu ~= nil and Hub.ui.goalMenu:IsShown() == true
    end,
  },
  (function() -- ganz am Ende: so verschieben sich die Nummern der anderen Stationen nicht
    -- 0.17.0: "Besorgen" (die Materialübersicht) ist ein Abschnitt in Heute; der Rundgang zeigt ihn mit einer eigenen Station
    local station = hubTab("hub_needs", "today", "tabToday")
    station.title = function()
      return L.showStNeeds
    end
    station.open = function()
      Hub.showNeeds()
    end
    return station
  end)(),
  {
    -- "Veredelt": das zweite Lesezeichen der Einstellungen
    key = "menu_helps", hub = true, optional = true, -- gibt es nur in "Veredelt": sonst gar nicht erst in der Liste
    title = function()
      return string.format(L.setPageHelps, 17)
    end,
    available = function()
      return Theme.refined()
    end,
    open = function()
      Hub.openMenu()
      Hub.showSettingsPage(2)
    end,
    close = function()
      Hub.showSettingsPage(1)
      Hub.closeMenus()
    end,
    shown = function()
      return Hub.ui.menu ~= nil and Hub.ui.menu:IsShown() == true
    end,
  },
}
Showcase.stations = STATIONS

---------------------------------------------------------------------------
-- Die kleine Leiste (Fortschritt, Abbrechen, Weiter)
---------------------------------------------------------------------------

-- Zwei Lagen: "top" (Auto-Weg: oben, zwei Zeilen; vor dem Foto unsichtbar) und "bottom" (von Hand: eine schmale Zeile ganz unten,
-- damit sie kein Fenster auf dem Foto verdeckt)
local function layoutBar(kind)
  if not ui.frame or ui.layout == kind then
    return
  end
  ui.layout = kind
  local frame = ui.frame
  frame:ClearAllPoints()
  ui.title:ClearAllPoints()
  ui.hint:ClearAllPoints()
  ui.cancel:ClearAllPoints()
  ui.next:ClearAllPoints()
  if kind == "bottom" then
    frame:SetSize(640, 34)
    frame:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 0)
    ui.title:SetPoint("LEFT", frame, "LEFT", 12, 0)
    ui.title:SetWidth(420)
    ui.hint:Hide()
    ui.cancel:SetSize(90, 22)
    ui.cancel:SetPoint("RIGHT", frame, "RIGHT", -8, 0)
    ui.next:SetSize(80, 22)
    ui.next:SetPoint("RIGHT", ui.cancel, "LEFT", -6, 0)
  else
    frame:SetSize(480, 98)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -10)
    ui.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -12)
    ui.title:SetWidth(452)
    ui.hint:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -34)
    ui.hint:SetWidth(452)
    ui.hint:Show()
    ui.cancel:SetSize(120, 22)
    ui.cancel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 10)
    ui.next:SetSize(120, 22)
    ui.next:SetPoint("RIGHT", ui.cancel, "LEFT", -8, 0)
  end
end

local function buildBar()
  local frame = CreateFrame("Frame", "GoalHubShowcaseBar", UIParent)
  frame:SetSize(480, 98)
  frame:SetPoint("TOP", UIParent, "TOP", 0, -10)
  pcall(frame.SetFrameStrata, frame, "FULLSCREEN_DIALOG")
  frame:EnableMouse(true) -- fängt Klicks ab, sonst gehen sie zum Fenster darunter durch
  Theme.window(frame, { popup = true, alpha = 0.97 })
  ui.frame = frame
  ui.layout = "top"
  ui.title = kit.makeText(frame, "rowTitle")
  ui.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -12)
  ui.title:SetWidth(452)
  ui.hint = kit.makeText(frame, "line")
  ui.hint:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -34)
  ui.hint:SetWidth(452)
  ui.hint:SetHeight(28)
  pcall(ui.hint.SetWordWrap, ui.hint, true)
  pcall(ui.hint.SetMaxLines, ui.hint, 2)
  ui.cancel = kit.newButton(frame, 120, 22, function()
    Showcase.abort("user")
  end)
  ui.cancel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 10)
  ui.next = kit.newButton(frame, 120, 22, function()
    Showcase.manualNext()
  end, "primary")
  ui.next:SetPoint("RIGHT", ui.cancel, "LEFT", -8, 0)
  frame:Hide()
end

-- Die Leiste sichtbar (1) oder unsichtbar (0, nur für den Augenblick des Fotos)
local function barAlpha(value)
  if ui.frame then
    Compat.callMethod(ui.frame, "SetAlpha", value)
    -- unsichtbar heißt auch: kein Klick darf an der Leiste hängen bleiben (sie liegt über den Fenstern)
    Compat.callMethod(ui.frame, "EnableMouse", value > 0)
    -- 0.16.0: auch die Knöpfe der Leiste fangen bei Alpha 0 keinen Klick (sie sind eigene Rahmen und erben das Abschalten nicht)
    if ui.cancel then
      Compat.callMethod(ui.cancel, "EnableMouse", value > 0)
    end
    if ui.next then
      Compat.callMethod(ui.next, "EnableMouse", value > 0)
    end
  end
end

-- Schreibt die Leiste neu: Fortschritt, Hinweis, Knöpfe
local function refreshBar()
  if not ui.frame or not run then
    return
  end
  local station = run.list[run.index]
  local name = station and station.title() or ""
  local manual = run.stage == "manual"
  -- Die Lage folgt dem Weg (Auto: oben, von Hand: unten), nicht dem Schritt: im Weg von Hand springt die Leiste nie
  layoutBar(run.mode == "manual" and "bottom" or "top")
  if manual then
    ui.title:SetText(string.format(L.showManualLine, run.index, #run.list, name))
  else
    ui.title:SetText(string.format(L.showProgress, run.index, #run.list, name))
    ui.hint:SetText(L.showHintAuto)
  end
  kit.setButtonText(ui.cancel, L.btnCancel)
  kit.setButtonText(ui.next, L.showBtnNext)
  ui.next:SetShown(manual)
end

ns.addHook("language", refreshBar)

---------------------------------------------------------------------------
-- Ablauf
---------------------------------------------------------------------------

local STALE = 300 -- so lange darf ein Durchgang ohne Fortschritt stehen, dann gilt er als hängend
local WATCH = 30 -- so oft schaut der Wächter nach

local function now()
  return (type(time) == "function") and time() or 0
end

-- Hängt der Durchgang? Nur automatische Schritte zählen: wer auf den Spieler wartet (Stadium "manual"), darf beliebig lange warten.
local function stale(r)
  return r.stage ~= "manual" and now() - (r.progressAt or 0) > STALE
end

local function record(station, result)
  if not ns.db then
    return
  end
  if type(ns.db.showcase) ~= "table" then
    ns.db.showcase = {}
  end
  if type(ns.db.showcase.last) ~= "table" then
    ns.db.showcase.last = {}
  end
  local last = ns.db.showcase.last
  last[#last + 1] = { key = station.key, at = now(), result = result }
end

-- Ein Zeitgeber dieses Durchgangs: der Name ist je Durchgang, Schritt und Station eigen, damit sich nichts gegenseitig abdeckt
local function later(r, tag, index, seconds, fn)
  ns.schedule("showcase:" .. r.serial .. ":" .. tag .. ":" .. index, seconds, fn)
end

local function setEvents(on)
  if not eventFrame then
    return
  end
  for _, event in ipairs(EVENTS) do
    if on then
      pcall(eventFrame.RegisterEvent, eventFrame, event)
    else
      pcall(eventFrame.UnregisterEvent, eventFrame, event)
    end
  end
end

-- Holt zurück, was vorher war (nach dem Durchgang oder nach dem Abbruch). Jeder Teil läuft für sich geschützt.
local function restore(r, combat)
  for _, station in ipairs(STATIONS) do
    if station.close then
      ns.safe("showcase:close", station.close)
    end
  end
  ns.safe("showcase:restore:wizard", function()
    ns.GoalWizard.setLibraryFit(r.saved.libFit, r.saved.libPage)
  end)
  ns.safe("showcase:restore:share", function()
    ns.ShareWindow.setMode(r.saved.shareMode)
  end)
  ns.safe("showcase:restore:bar", function()
    ns.GoalBar.preview(false)
  end)
  ns.safe("showcase:restore:hub", function()
    Hub.closeMenus()
    if combat or not r.saved.hubOpen then
      hideHub()
      return
    end
    Hub.openTab(r.saved.hubTab or "today")
    if r.saved.menuOpen then
      Hub.openMenu()
    elseif r.saved.goalMenuOpen then
      Hub.openGoalMenu()
    end
  end)
end

-- Beendet den Durchgang in jedem Fall: wiederherstellen, Leiste weg, Meldung. how: "done", "user", "combat", "error"
local function finish(r, how)
  if run ~= r then
    return
  end
  ns.safe("showcase:events", setEvents, false)
  ns.safe("showcase:restore", restore, r, how == "combat") -- noch mit run = r: manche close() brauchen den Stand des Durchgangs
  run = nil -- ab jetzt laufen alle noch anstehenden Zeitgeber ins Leere
  if ui.frame then
    ns.safe("showcase:bar", function()
      barAlpha(1)
      ui.frame:Hide()
    end)
  end
  if how == "done" then
    if r.counts.ok == #r.list then
      ns.print(string.format(L.showDone, r.counts.ok))
    else
      ns.print(string.format(L.showDonePart, r.counts.ok, #r.list))
    end
  elseif how == "combat" then
    ns.print(L.showAbortedCombat)
  elseif how == "error" then
    ns.print(L.showAbortedError)
  else
    ns.print(L.showAborted)
  end
end

-- Ein Schritt des Ablaufs als Ganzes geschützt: geht etwas schief, endet der Durchgang mit Wiederherstellung (er hängt nie)
local function guarded(r, fn, ...)
  if run ~= r then
    return
  end
  local ok = ns.safe("showcase:step", fn, ...)
  if not ok and run == r then
    finish(r, "error")
  end
end

local openStation

-- Der Wächter: ohne Fortschritt länger als STALE bricht der Durchgang ab
local function watch(r)
  if run ~= r then
    return
  end
  if stale(r) then
    finish(r, "error")
    return
  end
  r.watchCount = (r.watchCount or 0) + 1
  later(r, "watch", r.watchCount, WATCH, function()
    watch(r)
  end)
end

-- Das Foto (oder der Versuch) ist erledigt: festhalten, schließen, nach einer kurzen Pause die nächste Station
local function endStation(r, index, result)
  local station = r.list[index]
  r.stage = "gap"
  r.progressAt = now()
  barAlpha(1)
  r.counts[result] = (r.counts[result] or 0) + 1
  record(station, result)
  if station.close then
    ns.safe("showcase:close", station.close)
  end
  refreshBar()
  later(r, "gap", index, GAP, function()
    guarded(r, openStation, r, index + 1)
  end)
end

-- Der automatische Weg hat nicht geklappt: ab jetzt von Hand
local function toManual(r)
  r.mode = "manual"
  r.stage = "manual"
  r.progressAt = now()
  barAlpha(1)
  if not r.notified then
    r.notified = true
    ns.print(L.showManualNote)
  end
  refreshBar()
end

local function capture(r, index)
  if run ~= r or r.index ~= index or r.stage ~= "settle" then
    return
  end
  if ns.inCombat() then
    Showcase.abort("combat")
    return
  end
  local station = r.list[index]
  local okShown, shown = ns.safe("showcase:shown", station.shown)
  if not (okShown and shown) then
    endStation(r, index, "failed") -- das Fenster ist gar nicht aufgegangen: kein Foto
    return
  end
  if r.mode == "auto" then
    r.stage = "await"
    r.progressAt = now()
    -- die Leiste soll kein Fenster auf dem Foto verdecken: für den Augenblick des Fotos unsichtbar
    barAlpha(0)
    -- Annahme, im Spiel prüfen: Screenshot() darf von einem Addon aufgerufen werden
    local okShot = Compat.has("Screenshot") and pcall(Screenshot)
    if not okShot then
      toManual(r)
      return
    end
    r.unanswered, r.unansweredAt = index, now()
    later(r, "wait", index, TIMEOUT, function()
      guarded(r, function()
        if run == r and r.index == index and r.stage == "await" then
          toManual(r) -- keine Bestätigung des Spiels: von Hand
        end
      end)
    end)
  else
    r.stage = "manual"
    r.progressAt = now()
    refreshBar()
  end
end

openStation = function(r, index)
  if run ~= r then
    return
  end
  if index > #r.list then
    finish(r, "done")
    return
  end
  if ns.inCombat() then
    Showcase.abort("combat")
    return
  end
  local station = r.list[index]
  r.index = index
  r.stage = "settle"
  r.progressAt = now()
  -- eine Antwort auf ein altes Foto, die lange nicht kam, kommt nicht mehr
  if r.unanswered and now() - (r.unansweredAt or 0) > 10 then
    r.unanswered = nil
  end
  if not station.hub then
    ns.safe("showcase:hide", hideHub) -- das Hauptfenster soll nicht ins Foto der anderen Fenster ragen
  end
  ns.safe("showcase:open", station.open)
  refreshBar()
  later(r, "settle", index, SETTLE, function()
    guarded(r, capture, r, index)
  end)
end

-- Ein Ereignis des Spiels zum Bildschirmfoto
local function handleEvent(r, event)
  if r.stage ~= "await" and r.stage ~= "manual" then
    return
  end
  local late = r.unanswered ~= nil
  if late and r.unanswered ~= r.index then
    -- die verspätete Antwort auf das Foto einer früheren Station: gehört nicht zu dieser
    r.unanswered = nil
    return
  end
  if event == "SCREENSHOT_SUCCEEDED" then
    if late and r.stage == "manual" then
      r.mode = "auto" -- das Spiel antwortet doch, nur spät: der automatische Weg geht weiter
    end
    r.unanswered = nil
    endStation(r, r.index, "ok")
  elseif event == "SCREENSHOT_FAILED" and r.stage == "await" then
    r.unanswered = nil
    toManual(r) -- der automatische Weg hat nicht geklappt; von Hand kann es noch gehen
  end
end

local function onEvent(event)
  if run then
    guarded(run, handleEvent, run, event)
  end
end

-- Der Knopf "Weiter" (nur im Weg von Hand): ohne Bestätigung des Spiels gilt die Station als nicht bestätigt
function Showcase.manualNext()
  local r = run
  if r and r.stage == "manual" then
    guarded(r, endStation, r, r.index, "failed")
  end
end

-- Läuft ein Durchgang (und hängt er nicht)? Auch die Riegel in anderen Dateien fragen das.
function Showcase.isRunning()
  return run ~= nil and not stale(run)
end

-- Bricht ab (Knopf "Abbrechen", zweiter Befehl, Kampfbeginn), schließt alles und stellt wieder her, was vorher offen war
function Showcase.abort(reason)
  if run then
    finish(run, (reason == "combat" or reason == "error") and reason or "user")
  end
end

-- Die Namen der Fenster, die Eingaben festhalten und gerade offen sind (leer: nichts hindert den Start)
local function busyNames()
  local names = {}
  local function add(name)
    names[#names + 1] = string.format(L.showQuoted, name)
  end
  if ns.GoalWizard and ns.GoalWizard.isOpen() then
    add(L.showStWizard)
  end
  if ns.GearPlanner and ns.GearPlanner.busy() then
    add(L.showStPlanner)
  end
  if ns.ShareWindow and ns.ShareWindow.isOpen() then
    add(L.shareTitle)
  end
  if ns.LinkBox and ns.LinkBox.isOpen() then
    add(L.showStLink)
  end
  return names
end

-- Startet das Vorführen (/goalhub vorführen, Knopf im Menü "…"). Ein zweiter Aufruf bricht den laufenden Durchgang ab.
-- Liefert true, wenn ein neuer Durchgang läuft.
function Showcase.start()
  if run then
    Showcase.abort("user")
    return false
  end
  if ns.inCombat() then
    ns.print(L.showInCombat)
    return false
  end
  if not ns.db or not Compat.has("CreateFrame") then
    return false
  end
  local busy = busyNames()
  if #busy > 0 then
    ns.print(string.format(L.showBusy, table.concat(busy, ", ")))
    return false
  end
  runSerial = runSerial + 1
  local r = { serial = runSerial, list = {}, counts = { ok = 0, failed = 0 }, index = 0, stage = "gap", saved = {}, progressAt = now() }
  if type(ns.db.showcase) ~= "table" then
    ns.db.showcase = {}
  end
  ns.db.showcase.last = {}
  for _, station in ipairs(STATIONS) do
    local okAvail, available = true, true
    if station.available then
      okAvail, available = ns.safe("showcase:available", station.available)
    end
    if okAvail and available then
      r.list[#r.list + 1] = station
    elseif not station.optional then
      record(station, "skipped")
    end
  end
  if #r.list == 0 then
    return false
  end
  -- Merken, was vorher offen war
  local hubOpen = hubShown()
  r.saved.hubOpen = hubOpen
  r.saved.hubTab = hubOpen and Hub.currentTab() or nil
  r.saved.menuOpen = hubOpen and Hub.ui.menu ~= nil and Hub.ui.menu:IsShown() == true
  r.saved.goalMenuOpen = hubOpen and Hub.ui.goalMenu ~= nil and Hub.ui.goalMenu:IsShown() == true
  r.saved.libFit = ns.GoalWizard.libraryFit()
  r.saved.libPage = ns.GoalWizard.libraryPage()
  r.saved.shareMode = ns.ShareWindow.getMode()
  r.mode = Compat.has("Screenshot") and "auto" or "manual"
  run = r
  -- Ab hier endet jeder Fehler mit Wiederherstellung
  guarded(r, function()
    if not eventFrame then
      local ok, frame = pcall(CreateFrame, "Frame")
      if ok and type(frame) == "table" then
        eventFrame = frame
        eventFrame:SetScript("OnEvent", function(_, event)
          ns.safe("showcase:event", onEvent, event)
        end)
      end
    end
    setEvents(true)
    if not ui.frame then
      buildBar()
    end
    barAlpha(1)
    ui.layout = nil
    layoutBar("top")
    ui.frame:Show()
    ns.print(string.format(L.showStart, #r.list))
    if r.mode == "manual" then
      r.notified = true
      ns.print(L.showManualNote)
    end
    watch(r)
    openStation(r, 1)
  end)
  return run == r
end

-- Der Befehl: ohne Zusatz starten (oder, wenn es läuft, abbrechen); "stop" oder "stopp" bricht nur ab
function Showcase.command(arg)
  arg = string.lower(arg or "")
  if arg == "stop" or arg == "stopp" then
    if run then
      Showcase.abort("user")
    end
    return
  end
  Showcase.start()
end

-- Im Kampf liest GoalHub nichts: das Vorführen bricht sofort ab und schließt alles
ns.addHook("combatStart", function()
  if run then
    Showcase.abort("combat")
  end
end)
