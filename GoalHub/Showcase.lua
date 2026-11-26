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
  hubTab("hub_gold", "gold", "tabGold"), -- der Reiter "Gold" ist das Auktionshaus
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
      ns.GoalWizard.setLibraryFit(savedFit())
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
      ns.GoalWizard.setLibraryFit(savedFit())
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
}
Showcase.stations = STATIONS

---------------------------------------------------------------------------
-- Die kleine Leiste (Fortschritt, Abbrechen, Weiter)
---------------------------------------------------------------------------

local function buildBar()
  local frame = CreateFrame("Frame", "GoalHubShowcaseBar", UIParent)
  frame:SetSize(480, 98)
  frame:SetPoint("TOP", UIParent, "TOP", 0, -10)
  pcall(frame.SetFrameStrata, frame, "FULLSCREEN_DIALOG")
  frame:EnableMouse(true) -- fängt Klicks ab, sonst gehen sie zum Fenster darunter durch
  Theme.window(frame, { popup = true, alpha = 0.97 })
  ui.frame = frame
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

-- Schreibt die Leiste neu: Fortschritt, Hinweis, Knöpfe
local function refreshBar()
  if not ui.frame or not run then
    return
  end
  local station = run.list[run.index]
  local name = station and station.title() or ""
  local manual = run.stage == "manual"
  if manual then
    ui.title:SetText(string.format(L.showManualTitle, run.index, #run.list, name))
    ui.hint:SetText(L.showHintManual)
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

local function now()
  return (type(time) == "function") and time() or 0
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

-- Holt zurück, was vorher war (nach dem Durchgang oder nach dem Abbruch)
local function restore(r, combat)
  for _, station in ipairs(STATIONS) do
    if station.close then
      ns.safe("showcase:close", station.close)
    end
  end
  ns.safe("showcase:restore", function()
    ns.GoalWizard.setLibraryFit(r.saved.libFit)
    ns.GoalBar.preview(false)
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

local function finish(r, how)
  if run ~= r then
    return
  end
  setEvents(false)
  restore(r, how == "combat") -- noch mit run = r: manche close() brauchen den Stand des Durchgangs
  run = nil -- ab jetzt laufen alle noch anstehenden Zeitgeber ins Leere
  if ui.frame then
    ui.frame:Hide()
  end
  if how == "done" then
    if r.counts.ok == #r.list then
      ns.print(string.format(L.showDone, r.counts.ok))
    else
      ns.print(string.format(L.showDonePart, r.counts.ok, #r.list))
    end
  elseif how == "combat" then
    ns.print(L.showAbortedCombat)
  else
    ns.print(L.showAborted)
  end
end

local openStation

-- Das Foto (oder der Versuch) ist erledigt: festhalten, schließen, nach einer kurzen Pause die nächste Station
local function endStation(r, index, result)
  local station = r.list[index]
  r.stage = "gap"
  r.counts[result] = (r.counts[result] or 0) + 1
  record(station, result)
  if station.close then
    ns.safe("showcase:close", station.close)
  end
  later(r, "gap", index, GAP, function()
    openStation(r, index + 1)
  end)
end

-- Der automatische Weg hat nicht geklappt: ab jetzt von Hand
local function toManual(r)
  r.mode = "manual"
  r.stage = "manual"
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
    -- Annahme, im Spiel prüfen: Screenshot() darf von einem Addon aufgerufen werden
    local okShot = Compat.has("Screenshot") and pcall(Screenshot)
    if not okShot then
      toManual(r)
      return
    end
    later(r, "wait", index, TIMEOUT, function()
      if run == r and r.index == index and r.stage == "await" then
        toManual(r) -- keine Bestätigung des Spiels: von Hand
      end
    end)
  else
    r.stage = "manual"
  end
  refreshBar()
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
  if not station.hub then
    ns.safe("showcase:hide", hideHub) -- das Hauptfenster soll nicht ins Foto der anderen Fenster ragen
  end
  ns.safe("showcase:open", station.open)
  refreshBar()
  later(r, "settle", index, SETTLE, function()
    capture(r, index)
  end)
end

-- Ein Ereignis des Spiels zum Bildschirmfoto
local function onEvent(event)
  local r = run
  if not r or (r.stage ~= "await" and r.stage ~= "manual") then
    return
  end
  if event == "SCREENSHOT_SUCCEEDED" then
    endStation(r, r.index, "ok")
  elseif event == "SCREENSHOT_FAILED" and r.stage == "await" then
    toManual(r) -- der automatische Weg hat nicht geklappt; von Hand kann es noch gehen
  end
end

-- Der Knopf "Weiter" (nur im Weg von Hand): ohne Bestätigung des Spiels gilt die Station als nicht bestätigt
function Showcase.manualNext()
  local r = run
  if r and r.stage == "manual" then
    endStation(r, r.index, "failed")
  end
end

function Showcase.isRunning()
  return run ~= nil
end

-- Bricht ab (Knopf "Abbrechen" oder Kampfbeginn), schließt alles und stellt wieder her, was vorher offen war
function Showcase.abort(reason)
  if run then
    finish(run, reason == "combat" and "combat" or "user")
  end
end

-- Hält ein Fenster Eingaben des Spielers fest? Dann startet das Vorführen nicht (es würde sie überschreiben).
local function busy()
  return (ns.GoalWizard and ns.GoalWizard.isOpen())
    or (ns.GearPlanner and ns.GearPlanner.busy())
    or (ns.ShareWindow and ns.ShareWindow.isOpen())
    or (ns.LinkBox and ns.LinkBox.isOpen())
end

-- Startet das Vorführen (/goalhub vorführen, Knopf im Menü "…"). Liefert true, wenn es läuft.
function Showcase.start()
  if run then
    ns.print(L.showRunning)
    return false
  end
  if ns.inCombat() then
    ns.print(L.showInCombat)
    return false
  end
  if not ns.db or not Compat.has("CreateFrame") then
    return false
  end
  if busy() then
    ns.print(L.showBusy)
    return false
  end
  runSerial = runSerial + 1
  local r = { serial = runSerial, list = {}, counts = { ok = 0, failed = 0 }, index = 0, stage = "gap", saved = {} }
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
    else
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
  r.mode = Compat.has("Screenshot") and "auto" or "manual"
  run = r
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
    ns.safe("showcase:bar", buildBar)
  end
  if ui.frame then
    ui.frame:Show()
  end
  ns.print(string.format(L.showStart, #r.list))
  if r.mode == "manual" then
    r.notified = true
    ns.print(L.showManualNote)
  end
  openStation(r, 1)
  return true
end

-- Im Kampf liest GoalHub nichts: das Vorführen bricht sofort ab und schließt alles
ns.addHook("combatStart", function()
  if run then
    Showcase.abort("combat")
  end
end)
