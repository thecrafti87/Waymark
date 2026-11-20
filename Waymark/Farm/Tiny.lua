local ADDON, ns = ...

-- Kleines Fenster "Farm-Sitzung" (0.9.0): dunkler Grund, verschiebbar, einklappbar, merkt Platz und Zustand. Zeigt während einer Sitzung
-- "41 G/h · 63 G · 1:32" und einen Knopf "Pause" bzw. "Weiter". Es bleibt im Kampf sichtbar, aktualisiert dort aber nur die Uhr (es liest
-- keine Spielwerte; die Zahlen vom letzten Mal bleiben stehen). Die Anzeige läuft höchstens einmal je Sekunde und nur, solange das Fenster
-- zu sehen ist.

local Compat = ns.Compat
local L = ns.L
local Theme = ns.Theme

local Tiny = {}
ns.FarmTiny = Tiny

local ui = {}
Tiny.ui = ui

local WIDTH, FULL_HEIGHT, FOLDED_HEIGHT = 250, 74, 28
local cached = { total = 0 } -- die letzten Zahlen der Sitzung (Kupfer); die Rate rechnet jede Sekunde aus Summe und Zeit

local function settings()
  return ns.Farm.settings()
end

local function currentSession()
  return ns.Farm.current()
end

local function savePosition()
  local ok, point, _, _, x, y = pcall(ui.frame.GetPoint, ui.frame)
  if ok and type(point) == "string" and type(x) == "number" and type(y) == "number" and ns.db then
    settings().tinyPos = { point = point, x = x, y = y }
  end
end

local function applyFold()
  local folded = settings().tinyCollapsed == true
  ui.frame:SetHeight(folded and FOLDED_HEIGHT or FULL_HEIGHT)
  ui.caption:SetShown(not folded)
  ui.pause:SetShown(not folded)
  ui.open:SetShown(not folded)
  ui.line:ClearAllPoints()
  ui.line:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", 8, folded and -7 or -25)
  ui.fold.setText(folded and (Theme.warm() and Theme.NEXT or "+") or (Theme.warm() and Theme.PREV or "-"))
end

local function build()
  local frame = CreateFrame("Frame", "WaymarkFarmFrame", UIParent)
  ui.frame = frame
  frame:SetSize(WIDTH, FULL_HEIGHT)
  pcall(frame.SetFrameStrata, frame, "MEDIUM")
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetClampedToScreen(true)
  frame:ClearAllPoints()
  local position = settings().tinyPos
  if type(position) == "table" and type(position.point) == "string" then
    frame:SetPoint(position.point, UIParent, position.point, position.x or 0, position.y or 0)
  else
    frame:SetPoint("TOP", UIParent, "TOP", 0, -230)
  end
  Theme.window(frame, { alpha = 0.9, dark = true }) -- Zauberbuch: dunkler Grund, helle Schrift
  ui.caption = Theme.text(frame, "section")
  ui.caption:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -8)
  ui.caption:SetWidth(200)
  ui.line = Theme.text(frame, "bodyStrong")
  ui.line:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -25)
  ui.line:SetWidth(200)
  pcall(ui.line.SetMaxLines, ui.line, 1)
  ui.fold = Theme.button(frame, 20, 18, function()
    ns.safe("farmtiny:fold", function()
      settings().tinyCollapsed = settings().tinyCollapsed ~= true
      applyFold()
    end)
  end, "icon")
  ui.fold.setText = function(text)
    if ui.fold.waymarkLabel then
      ui.fold.waymarkLabel:SetText(text)
    else
      ui.fold:SetText(text)
    end
  end
  ui.fold:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -5)
  ui.pause = Theme.button(frame, 110, 20, function()
    ns.safe("farmtiny:pause", function()
      local s = currentSession()
      if s and s.state == "running" then
        ns.Farm.pause()
      elseif s then
        ns.Farm.resume()
      end
      Tiny.refreshNow() -- ein Klick zeigt sich sofort (nicht erst im nächsten Takt)
    end)
  end, "small")
  ui.pause:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 8, 7)
  ui.open = Theme.button(frame, 110, 20, function()
    ns.safe("farmtiny:open", function()
      ns.Hub.openTab("farm")
    end)
  end, "small")
  ui.open:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 7)
  frame:SetScript("OnDragStart", function(self)
    self:StartMoving()
  end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    savePosition()
  end)
  -- Die Uhr höchstens einmal je Sekunde (nur solange das Fenster zu sehen ist: ein verstecktes Fenster ruft OnUpdate nicht auf)
  local waited = 0
  frame:SetScript("OnUpdate", function(_, elapsed)
    waited = waited + (elapsed or 0)
    if waited >= 1 then
      waited = 0
      ns.safe("farmtiny:tick", Tiny.tick)
    end
  end)
  frame:Hide()
end

local function setLabel(button, text)
  if button.waymarkLabel then
    button.waymarkLabel:SetText(text)
  else
    button:SetText(text)
  end
end

-- Schreibt die Zeile "41 G/h · 63 G · 1:32": die Summe aus dem Zwischenspeicher, die Uhr und die Rate frisch gerechnet (nur Zeit und Summe,
-- nichts aus dem Spiel). Unter einer Minute gibt es noch keine Rate.
local function writeLine(s)
  local seconds = ns.Farm.seconds(s)
  local per = L.farmDash
  if seconds >= 60 then
    per = ns.Farm.shortMoney(math.floor(cached.total * 3600 / seconds))
  end
  ui.line:SetText(string.format(L.farmTinyLine, per, ns.Farm.shortMoney(cached.total), ns.Farm.clockText(seconds)))
end

-- Liest die Zahlen der Sitzung neu (nie im Kampf) und schreibt alles
function Tiny.update()
  local s = currentSession()
  if not ui.frame or not s then
    return
  end
  if not ns.inCombat() then
    cached.total = ns.Farm.stats(s).total
    ui.caption:SetText(s.state == "paused" and L.farmTinyCaptionPaused or L.farmTinyCaption)
    setLabel(ui.pause, s.state == "paused" and L.farmBtnResume or L.farmBtnPause)
  end
  writeLine(s)
end

-- Jede Sekunde nur die Uhr (und die Rate daraus); die Zahlen der Sitzung kommen bei einer Änderung (Tiny.refresh)
function Tiny.tick()
  local s = currentSession()
  if not ui.frame or not s or not ui.frame:IsShown() then
    return
  end
  writeLine(s)
end

-- Zeigt oder verbirgt das Fenster je nach Sitzung und Einstellung
function Tiny.refresh()
  local s = ns.db and currentSession() or nil
  if not (s and settings().tiny ~= false) then
    if ui.frame then
      ui.frame:Hide()
    end
    return
  end
  if not ui.frame then
    build()
  end
  applyFold()
  setLabel(ui.open, L.farmBtnOpen)
  Tiny.update()
  ui.frame:Show()
end

-- Änderungen der Sitzung kommen oft hintereinander (jede Beute, jede Münze): höchstens alle 0,5 Sekunden neu zeichnen. Die erste Änderung
-- zeichnet sofort, die folgenden warten gebündelt auf den nächsten Takt.
local REFRESH_GAP = 0.5
local lastRefresh

local function clock()
  if type(GetTime) == "function" then
    return GetTime()
  end
  return (type(time) == "function") and time() or 0
end

function Tiny.requestRefresh()
  local at = clock()
  if lastRefresh and at - lastRefresh < REFRESH_GAP then
    ns.schedule("farmTinyRefresh", REFRESH_GAP - (at - lastRefresh), function()
      if ns.inCombat() then
        ns.afterCombat(Tiny.requestRefresh)
        return
      end
      lastRefresh = clock()
      Tiny.refresh()
    end)
    return
  end
  lastRefresh = at
  Tiny.refresh()
end

function Tiny.refreshNow()
  lastRefresh = clock()
  Tiny.refresh()
end

ns.Farm.addListener(function()
  if ns.inCombat() then
    -- Im Kampf bleibt die Anzeige stehen, wie sie ist; nach dem Kampf wird sie neu gesetzt (ein Fenster, das neu entstehen müsste, kommt dann)
    ns.afterCombat(Tiny.requestRefresh)
    return
  end
  Tiny.requestRefresh()
end)
ns.addHook("enterWorld", function(start)
  if start then
    ns.schedule("farmTinyLogin", 1, Tiny.refresh) -- nach dem Einloggen oder Neuladen (die Sitzung kann pausiert worden sein); Ladebildschirme lesen nichts
  end
end)
ns.addHook("language", Tiny.refresh)
