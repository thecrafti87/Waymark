local ADDON, ns = ...

-- Tracker (0.3.0): das kleine, verschiebbare Fenster "Jetzt dran" mit Titel, laufender Zeit und den Schaltflächen
-- "Erledigt" und "Abbrechen". Es bleibt im Kampf sichtbar, liest dort aber nichts und rechnet nur mit time().
-- Die Zeitanzeige wird höchstens alle 10 Sekunden aktualisiert.

local Compat = ns.Compat
local L = ns.L

local Tracker = {}
ns.Tracker = Tracker

local ui = {}
Tracker.ui = ui

local UPDATE_SECONDS = 10

local function settings()
  return ns.db and ns.db.settings or { showTracker = true }
end

local Theme = ns.Theme

local function makeText(parent, kind)
  return Theme.text(parent, kind)
end

local function newButton(parent, width, label, onClick, kind)
  local button = Theme.button(parent, width, 20, function(...)
    ns.safe("tracker:click", onClick, ...)
  end, kind or "small")
  button.setText = function(text)
    if button.waymarkLabel then
      button.waymarkLabel:SetText(text)
    else
      button:SetText(text)
    end
  end
  return button
end

-- Wie lange der Vorschlag läuft, in Alltagssprache (rechnet nur mit time())
function Tracker.elapsedText(active)
  local minutes = math.max(0, math.floor(ns.Planner.elapsedSeconds(active) / 60))
  if minutes < 1 then
    return L.trackerJustNow
  elseif minutes == 1 then
    return L.trackerMinute
  end
  return string.format(L.trackerMinutes, minutes)
end

-- Zeigt die laufende Zeit neu (ohne etwas aus dem Spiel zu lesen)
function Tracker.update()
  local active = ns.Planner and ns.Planner.active()
  if not ui.frame or not active then
    return
  end
  ui.title:SetText(active.title or "")
  -- Ist der Schritt verschwunden, fragt Waymark nach: gemessen wird nie ohne Bestätigung
  ui.time:SetText(active.goneAt and L.planAsk or Tracker.elapsedText(active))
  -- Ein langer Schritt bricht um (bis zu zwei Zeilen): Höhe aus dem Text, Zeit und Knöpfe darunter (0.7.0)
  local height = ui.title:GetStringHeight()
  if type(height) ~= "number" or height ~= height or height <= 0 then
    height = 14
  end
  height = math.max(14, math.ceil(height))
  ui.titleButton:SetHeight(height)
  ui.time:ClearAllPoints()
  if ns.Theme.book() then
    -- Zauberbuch (0.10.1): Kopfleiste mit dem Titel (26), darunter der Schritt, die Zeit und die Knöpfe mit etwas Luft zum Rahmen
    ui.time:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", 14, -(36 + height + 4))
    ui.frame:SetHeight(36 + height + 4 + 14 + 8 + 22 + 12)
  else
    ui.time:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", 8, -(22 + height + 3))
    ui.frame:SetHeight(22 + height + 3 + 14 + 6 + 20 + 8)
  end
end

local function savePosition()
  local ok, point, _, _, x, y = pcall(ui.frame.GetPoint, ui.frame)
  if ok and type(point) == "string" and type(x) == "number" and type(y) == "number" and ns.db then
    ns.db.settings.trackerPosition = { point = point, x = x, y = y }
  end
end

local function build()
  local frame = CreateFrame("Frame", "WaymarkTrackerFrame", UIParent)
  ui.frame = frame
  local book = ns.Theme.book()
  frame:SetSize(260, book and 128 or 70) -- Zauberbuch: Kopfleiste mit dem Titel, Platz für den Rahmen
  pcall(frame.SetFrameStrata, frame, "MEDIUM")
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetClampedToScreen(true)
  frame:ClearAllPoints()
  local position = settings().trackerPosition
  if type(position) == "table" and type(position.point) == "string" then
    frame:SetPoint(position.point, UIParent, position.point, position.x or 0, position.y or 0)
  else
    frame:SetPoint("TOP", UIParent, "TOP", 0, -140)
  end
  local win = Theme.window(frame, { alpha = 0.9, dark = true, head = book, title = book }) -- Zauberbuch: Pergament mit Kopfleiste und Rahmen wie alle Fenster
  if book then
    ui.caption = win.title
  else
    ui.caption = makeText(frame, "section")
    ui.caption:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -7)
    ui.caption:SetWidth(244)
  end
  local x0, yTitle, yTime = 8, -22, -40
  if book then
    x0, yTitle, yTime = 14, -36, -80
  end
  -- Klick auf den Titel öffnet das Hauptfenster
  ui.titleButton = CreateFrame("Button", nil, frame)
  ui.titleButton:SetSize(book and 228 or 244, book and 34 or 16)
  ui.titleButton:SetPoint("TOPLEFT", frame, "TOPLEFT", x0, yTitle)
  ui.title = makeText(ui.titleButton, "rowTitle")
  ui.title:SetPoint("TOPLEFT", ui.titleButton, "TOPLEFT", 0, 0)
  ui.title:SetWidth(book and 228 or 244)
  pcall(ui.title.SetWordWrap, ui.title, true)
  pcall(ui.title.SetMaxLines, ui.title, 2)
  ui.titleButton:SetScript("OnClick", function()
    ns.safe("tracker:open", function()
      ns.Hub.show()
    end)
  end)
  ui.time = makeText(frame, "line")
  ui.time:SetPoint("TOPLEFT", frame, "TOPLEFT", x0, yTime)
  ui.done = newButton(frame, 96, "", function()
    local active = ns.Planner.active()
    if active and active.goneAt then
      ns.Planner.confirmDone()
    else
      ns.Planner.finish(true)
    end
  end, "primary")
  ui.done:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", book and -112 or -108, book and 12 or 6)
  ui.cancel = newButton(frame, 96, "", function()
    local active = ns.Planner.active()
    if active and active.goneAt then
      ns.Planner.denyGone()
    else
      ns.Planner.finish(false)
    end
  end)
  ui.cancel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", book and -12 or -8, book and 12 or 6)
  frame:SetScript("OnDragStart", function(self)
    self:StartMoving()
  end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    savePosition()
  end)
  -- Die Zeitanzeige höchstens alle 10 Sekunden aktualisieren
  local waited = 0
  frame:SetScript("OnUpdate", function(_, elapsed)
    waited = waited + (elapsed or 0)
    if waited >= UPDATE_SECONDS then
      waited = 0
      ns.safe("tracker:update", Tracker.update)
    end
  end)
  frame:Hide()
end

-- Zeigt oder verbirgt das Fenster je nach laufendem Vorschlag und Einstellung; setzt die Texte
function Tracker.refresh()
  local active = ns.Planner and ns.Planner.active()
  if not (active and settings().showTracker ~= false) then
    if ui.frame then
      ui.frame:Hide()
    end
    return
  end
  if not ui.frame then
    build()
  end
  ui.caption:SetText(L.trackerCaption)
  ui.done.setText(active.goneAt and L.btnYesDone or L.btnDone)
  ui.cancel.setText(active.goneAt and L.btnNoRunning or L.btnCancelRun)
  Tracker.update()
  ui.frame:Show()
end

ns.addHook("init", Tracker.refresh)
ns.addHook("language", Tracker.refresh)
