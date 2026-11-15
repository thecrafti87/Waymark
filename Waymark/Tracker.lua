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

local function makeText(parent, font)
  local ok, fs = pcall(parent.CreateFontString, parent, nil, "OVERLAY", font or "GameFontHighlightSmall")
  if not ok or type(fs) ~= "table" then
    fs = parent:CreateFontString(nil, "OVERLAY")
  end
  fs:SetJustifyH("LEFT")
  return fs
end

local function setBackground(frame)
  local ok, tex = pcall(frame.CreateTexture, frame, nil, "BACKGROUND")
  if ok and type(tex) == "table" then
    tex:SetAllPoints(frame)
    if not pcall(tex.SetColorTexture, tex, 0.04, 0.04, 0.07, 0.9) then
      pcall(tex.SetTexture, tex, "Interface\\Buttons\\WHITE8X8")
      pcall(tex.SetVertexColor, tex, 0.04, 0.04, 0.07, 0.9)
    end
  end
end

local function newButton(parent, width, label, onClick)
  local ok, button = pcall(CreateFrame, "Button", nil, parent, "UIPanelButtonTemplate")
  local custom = false
  if not ok or type(button) ~= "table" then
    button = CreateFrame("Button", nil, parent)
    custom = true
  end
  button:SetSize(width, 20)
  if custom then
    button.waymarkLabel = makeText(button, "GameFontNormal")
    button.waymarkLabel:SetPoint("CENTER", button, "CENTER", 0, 0)
  end
  button:SetScript("OnClick", function(...)
    ns.safe("tracker:click", onClick, ...)
  end)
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
  frame:SetSize(260, 70)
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
  setBackground(frame)
  ui.caption = makeText(frame)
  ui.caption:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -6)
  ui.caption:SetWidth(244)
  -- Klick auf den Titel öffnet das Hauptfenster
  ui.titleButton = CreateFrame("Button", nil, frame)
  ui.titleButton:SetSize(244, 16)
  ui.titleButton:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -20)
  ui.title = makeText(ui.titleButton, "GameFontNormal")
  ui.title:SetPoint("LEFT", ui.titleButton, "LEFT", 0, 0)
  ui.title:SetWidth(244)
  ui.titleButton:SetScript("OnClick", function()
    ns.safe("tracker:open", function()
      ns.Hub.show()
    end)
  end)
  ui.time = makeText(frame)
  ui.time:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -40)
  ui.done = newButton(frame, 96, "", function()
    local active = ns.Planner.active()
    if active and active.goneAt then
      ns.Planner.confirmDone()
    else
      ns.Planner.finish(true)
    end
  end)
  ui.done:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -108, 6)
  ui.cancel = newButton(frame, 96, "", function()
    local active = ns.Planner.active()
    if active and active.goneAt then
      ns.Planner.denyGone()
    else
      ns.Planner.finish(false)
    end
  end)
  ui.cancel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 6)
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
