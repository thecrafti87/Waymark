local ADDON, ns = ...

-- Character (0.8.0): die linke Spalte des Hauptfensters, "Dein Charakter". Ein drehbares 3D-Modell des Spielers, die Ausrüstungsplätze links
-- und rechts davon (mit dünnem Rand in der Farbe der Qualität), darunter Name, Stufe und Klasse, der Erfahrungsbalken mit Erholung und der
-- Abschnitt "EXP-Buffs" (dieselben Daten wie in der Leiste, Reminders/XpBuffs.lua).
--
-- Hat GoalHub für einen Platz bessere Ausrüstung gefunden (Schatz "Bessere Ausrüstung", Treasures/GearUpgrade.lua), steht an dem Platz ein
-- kleiner grüner Pfeil; ein leerer Platz mit Schatz pulsiert. Ein Klick öffnet den Reiter "Schätze".
--
-- Im Kampf liest die Seite nichts: das Fenster ist dann zu, aktualisiert wird nur bei sichtbarem Fenster und außerhalb des Kampfes.
-- Annahmen, im Spiel prüfen: CreateFrame("PlayerModel") mit SetUnit (erst nach OnShow), RefreshUnit, SetRotation, SetPortraitZoom (0 bis 0,6);
-- GetInventoryItemTexture/-Quality, GetInventorySlotInfo; GameTooltip:SetInventoryItem; die Ereignisse UNIT_MODEL_CHANGED und
-- PLAYER_EQUIPMENT_CHANGED; GetCursorPosition (zum Drehen).

local Compat = ns.Compat
local L = ns.L
local Theme = ns.Theme
local Skin = ns.Skin
local Hub = ns.Hub
local Treasures = ns.Treasures

local Page = {}
ns.CharacterPage = Page

local ui = { slots = {}, buffRows = {} }
Page.ui = ui

-- 0.10.1: alles liegt in der Innenfläche der linken Spalte (Skin.INNER.left): Plätze links und rechts bündig mit ihren Kanten, das Modell dazwischen
local W = Skin.INNER.left.x2 - Skin.INNER.left.x1 -- Breite des Inhalts der Seite
local X0 = 0 -- Abstand vom linken Rand der Seite (die Seite beginnt an der linken Kante der Innenfläche)
local SLOT, GAP = 30, 3 -- Größe eines Platzes und Abstand
local COL_H = 6 * SLOT + 5 * GAP -- Höhe einer Spalte mit sechs Plätzen
local MODEL_W = W - 2 * (SLOT + 8)
local ROW_H = Skin.METRIC.compact -- Höhe einer Zeile der EXP-Buffs (kompakte Zeile)
local MAX_BUFF_ROWS = 3
local ZOOM_MAX, ZOOM_STEP = 0.6, 0.1
local TURN_SPEED = 0.012 -- Bogenmaß je Punkt Mausweg

-- Plätze: Nummer, Name für GetInventorySlotInfo, Schlüssel in Locale.lua. Annahme, im Spiel prüfen: Nummern wie in GearUpgrade.lua.
local SLOT_DEFS = {
  [1] = { "HeadSlot", "slotHead" }, [2] = { "NeckSlot", "slotNeck" }, [3] = { "ShoulderSlot", "slotShoulder" },
  [15] = { "BackSlot", "slotBack" }, [5] = { "ChestSlot", "slotChest" }, [9] = { "WristSlot", "slotWrist" },
  [10] = { "HandsSlot", "slotHands" }, [6] = { "WaistSlot", "slotWaist" }, [7] = { "LegsSlot", "slotLegs" },
  [8] = { "FeetSlot", "slotFeet" }, [11] = { "Finger0Slot", "slotFinger" }, [12] = { "Finger1Slot", "slotFinger" },
  [13] = { "Trinket0Slot", "slotTrinket" }, [14] = { "Trinket1Slot", "slotTrinket" },
  [16] = { "MainHandSlot", "slotMainHand" }, [17] = { "SecondaryHandSlot", "slotOffHand" }, [18] = { "RangedSlot", "slotRanged" },
}
local LEFT_SLOTS = { 1, 2, 3, 15, 5, 9 }
local RIGHT_SLOTS = { 10, 6, 7, 8, 11, 12 }
local BOTTOM_SLOTS = { 13, 14, 16, 17, 18 }

local function inCombat()
  return ns.inCombat()
end

-- Zahl mit der Tausendertrennung der gewählten Sprache (L.thousandsSeparator): 12340 wird "12.340" bzw. "12,340"
local xpTipLines -- weiter unten (0.24.0)

local function formatNumber(value)
  local text = string.format("%d", math.floor(value + 0.5))
  local separator = L.thousandsSeparator
  local out = text
  repeat
    local replaced
    out, replaced = string.gsub(out, "^(-?%d+)(%d%d%d)", "%1" .. separator .. "%2")
  until replaced == 0
  return out
end

local function bookShown()
  return Hub.ui.frame ~= nil and Hub.ui.frame:IsShown() and (not Theme.refined() or Hub.currentTab() == "stock")
end

---------------------------------------------------------------------------
-- Ausrüstungsplätze
---------------------------------------------------------------------------

local function slotName(slot)
  return L[SLOT_DEFS[slot][2]]
end

-- Eine Zeile im Tooltip in einer Rolle des Satzes aus Theme.lua (tipText, tipMuted, tipBetter)
local function tipLine(text, role)
  local r, g, b = Theme.rgba(role)
  Compat.callMethod(GameTooltip, "AddLine", text, r, g, b, true)
end

-- Tooltip eines Platzes: der echte Gegenstands-Tooltip, sonst der Name des Platzes; dazu der Hinweis auf bessere Ausrüstung
local function showSlotTip(button)
  if not GameTooltip then
    return
  end
  local call = Compat.callMethod
  call(GameTooltip, "SetOwner", button, "ANCHOR_RIGHT")
  local done = false
  if button.hasItem then
    done = call(GameTooltip, "SetInventoryItem", "player", button.slot)
  end
  if not done then
    call(GameTooltip, "ClearLines")
    tipLine(slotName(button.slot), "tipText")
    if not button.hasItem then
      tipLine(L.bookSlotEmpty, "tipMuted")
    end
  end
  local better = button.better
  if better then
    tipLine(string.format(L.bookSlotBetter, better.title or "?", Hub.whereText(better.where)), "tipBetter")
    tipLine(L.bookSlotBetterClick, "tipMuted")
  end
  call(GameTooltip, "Show")
end

local function hideSlotTip()
  if GameTooltip then
    pcall(GameTooltip.Hide, GameTooltip)
  end
end

local function newSlot(parent, slot)
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(SLOT, SLOT)
  button.slot = slot
  button.icon = parent:CreateTexture(nil, "ARTWORK", nil, 0)
  button.icon:SetPoint("TOPLEFT", button, "TOPLEFT", 3, -3)
  button.icon:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -3, 3)
  pcall(button.icon.SetTexCoord, button.icon, 0.07, 0.93, 0.07, 0.93)
  -- 0.11.1: schlichter 1-Punkt-Rand in der Farbe der Qualität (leerer Platz: gedämpftes Gold), in einem eigenen Frame (pulsiert bei einem Schatz)
  button.rimFrame = CreateFrame("Frame", nil, button)
  button.rimFrame:SetAllPoints(button)
  button.rim = Theme.ring(button.rimFrame, button.icon, "OVERLAY", 3, "goldEdge", 1, 0.35)
  button.pulse = Skin.pulse(button.rimFrame)
  button.arrow = Skin.arrow(button.rimFrame, 14)
  button.arrow:SetPoint("TOPRIGHT", button, "TOPRIGHT", -1, -1) -- 0.11.1: innerhalb des Platzes, nicht über die Innenfläche hinaus
  button.arrow:Hide()
  button:SetScript("OnEnter", function(self)
    self.hover = true
    Theme.paintQuality(self.rim, self.quality, true) -- unter der Maus: gedämpftes Gold wird heller, der Rand in Qualitätsfarbe bleibt voll
    showSlotTip(self)
  end)
  button:SetScript("OnLeave", function(self)
    self.hover = false
    Theme.paintQuality(self.rim, self.quality, false)
    hideSlotTip()
  end)
  button:SetScript("OnClick", function(self)
    ns.safe("character:slot", function()
      if self.better then
        Hub.showFind(self.better) -- 0.11.1: der Reiter "Schätze" rollt zum Fund und hebt ihn kurz hervor (es gibt keinen Filter nach Platz)
      end
    end)
  end)
  return button
end

-- Setzt Symbol, Rahmen und Pfeil eines Platzes nach dem, was am Charakter hängt und was GoalHub gefunden hat
local function fillSlot(button, find)
  local slot = button.slot
  local texture = Compat.inventoryTexture(slot)
  local quality = texture and Compat.inventoryQuality(slot) or nil
  button.hasItem = texture ~= nil
  button.quality = quality
  button.better = find
  if texture then
    button.icon:SetTexture(texture)
    pcall(button.icon.SetDesaturated, button.icon, false)
    button.icon:SetAlpha(1)
  else
    -- leer: die Leer-Textur des Platzes, entsättigt und blass, der Rand gedämpft
    local empty = Compat.inventoryEmptyTexture(SLOT_DEFS[slot][1])
    button.icon:SetTexture(empty)
    pcall(button.icon.SetDesaturated, button.icon, true)
    button.icon:SetAlpha(0.55)
  end
  Theme.paintQuality(button.rim, quality, button.hover)
  if find then
    button.arrow:Show()
    -- ein leerer Platz mit Schatz pulsiert (Effekt, nur mit "Effekte"), ein belegter zeigt nur den Pfeil
    button.pulse(not button.hasItem)
  else
    button.arrow:Hide()
    button.pulse(false)
  end
end

-- Für jeden Platz der beste Fund "Bessere Ausrüstung" für diesen Charakter (die Funde sind nach Wert sortiert)
local lastCompute -- wann gearFinds zuletzt selbst gerechnet hat (GetTime)
local function gearFinds()
  local bySlot = {}
  -- Dieselbe Liste wie im Reiter "Schätze", sonst die schon ausgewertete; nur wenn es noch keine gibt, wird einmal gerechnet
  local finds = Hub.shownFinds() or Treasures.cached()
  -- höchstens alle 30 Sekunden selbst rechnen (Hub.refresh läuft auch im 10-s-Takt)
  local now = type(GetTime) == "function" and GetTime() or 0
  if finds == nil and (lastCompute == nil or now - lastCompute >= 30) then
    lastCompute = now
    local ok, computed = pcall(Treasures.find)
    finds = ok and computed or nil
  end
  if type(finds) == "table" then
    for _, find in ipairs(finds) do
      if type(find.slot) == "number" and find.forMe == true and not bySlot[find.slot] then
        bySlot[find.slot] = find
      end
    end
  end
  return bySlot
end

---------------------------------------------------------------------------
-- 3D-Modell
---------------------------------------------------------------------------

local function cursorX()
  if type(GetCursorPosition) ~= "function" then
    return nil
  end
  local ok, x = pcall(GetCursorPosition)
  if ok and type(x) == "number" then
    return x
  end
  return nil
end

local function applyModel()
  local model = ui.model
  if not model then
    return
  end
  Compat.callMethod(model, "SetUnit", "player") -- erst nach OnShow
  Compat.callMethod(model, "SetPortraitZoom", ui.zoom or 0)
  Compat.callMethod(model, "SetRotation", ui.rotation or 0)
end

local function stopTurning()
  if ui.model then
    ui.model:SetScript("OnUpdate", nil) -- nur beim Drehen läuft ein OnUpdate
  end
  ui.turnX = nil
end

local function turn()
  local x = cursorX()
  if x and ui.turnX then
    ui.rotation = (ui.rotation or 0) + (x - ui.turnX) * TURN_SPEED
    ui.turnX = x
    Compat.callMethod(ui.model, "SetRotation", ui.rotation)
  end
end

local function buildModel(parent)
  ui.zoom, ui.rotation = 0, 0
  ui.modelBox = CreateFrame("Frame", nil, parent)
  ui.modelBox:SetSize(MODEL_W, COL_H)
  ui.modelBox:SetPoint("TOPLEFT", parent, "TOPLEFT", X0 + SLOT + 8, 0)
  ui.modelBack = ui.modelBox:CreateTexture(nil, "BACKGROUND", nil, -3)
  ui.modelBack:SetAllPoints(ui.modelBox)
  Theme.ramp(ui.modelBack, "VERTICAL", "toneDark", 0.05, 0.22)
  local made, model = pcall(CreateFrame, "PlayerModel", nil, ui.modelBox)
  if made and type(model) == "table" then
    ui.model = model
    model:SetPoint("TOPLEFT", ui.modelBox, "TOPLEFT", 2, -2)
    model:SetPoint("BOTTOMRIGHT", ui.modelBox, "BOTTOMRIGHT", -2, 2)
    pcall(model.SetFrameLevel, model, (select(2, pcall(ui.modelBox.GetFrameLevel, ui.modelBox)) or 1) + 1)
    model:EnableMouse(true)
    model:EnableMouseWheel(true)
    model:SetScript("OnShow", function()
      ns.safe("character:model", applyModel)
    end)
    model:SetScript("OnMouseDown", function(self, button)
      if button == "LeftButton" then
        ui.turnX = cursorX()
        self:SetScript("OnUpdate", function()
          ns.safe("character:turn", turn)
        end)
      end
    end)
    model:SetScript("OnMouseUp", stopTurning)
    model:SetScript("OnHide", stopTurning)
    model:SetScript("OnMouseWheel", function(_, delta)
      ui.zoom = math.max(0, math.min(ZOOM_MAX, (ui.zoom or 0) + (delta > 0 and ZOOM_STEP or -ZOOM_STEP)))
      Compat.callMethod(model, "SetPortraitZoom", ui.zoom)
    end)
    model:Hide() -- OnShow setzt das Modell (Page.onShow zeigt es, wenn das Fenster offen ist)
  else
    -- Ohne PlayerModel: das große Porträt
    ui.portrait = ui.modelBox:CreateTexture(nil, "ARTWORK", nil, 0)
    ui.portrait:SetSize(120, 120)
    ui.portrait:SetPoint("CENTER", ui.modelBox, "CENTER", 0, 0)
  end
  -- Zierrahmen darüber (eigener Frame über dem Modell)
  ui.rim = CreateFrame("Frame", nil, ui.modelBox)
  ui.rim:SetAllPoints(ui.modelBox)
  pcall(ui.rim.SetFrameLevel, ui.rim, (select(2, pcall(ui.modelBox.GetFrameLevel, ui.modelBox)) or 1) + 6)
  ui.ornate = Theme.ornate(ui.rim, "OVERLAY", 1)
  for _, corner in ipairs(ui.ornate.corners) do
    corner:Hide() -- 0.10.1: ruhiger Rahmen, nur die feine Linie (keine selbst gezeichneten Eckwinkel)
  end
end

---------------------------------------------------------------------------
-- Aufbau
---------------------------------------------------------------------------

local function buildBuffRow(parent, index)
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(W, ROW_H)
  row:SetPoint("TOPLEFT", parent, "TOPLEFT", X0, -(ui.buffTop + (index - 1) * ROW_H))
  row.icon = Theme.icon(row, Skin.METRIC.iconCompact)
  row.icon:SetPoint("LEFT", row, "LEFT", 2, 0)
  row.text = Theme.text(row, "line")
  row.text:SetPoint("LEFT", row, "LEFT", 28, 0)
  row.text:SetWidth(W - 32)
  pcall(row.text.SetWordWrap, row.text, false)
  pcall(row.text.SetMaxLines, row.text, 1)
  Hub.kit.attachTip(row, function()
    if row.info then
      return { row.info.name, row.info.explain }
    end
    return nil
  end)
  row:Hide()
  return row
end

function Page.build(parent)
  if ui.built then
    return
  end
  ui.built = true
  ui.parent = parent
  -- Plätze
  for index, slot in ipairs(LEFT_SLOTS) do
    local button = newSlot(parent, slot)
    button:SetPoint("TOPLEFT", parent, "TOPLEFT", X0, -((index - 1) * (SLOT + GAP)))
    ui.slots[slot] = button
  end
  for index, slot in ipairs(RIGHT_SLOTS) do
    local button = newSlot(parent, slot)
    button:SetPoint("TOPLEFT", parent, "TOPLEFT", X0 + W - SLOT, -((index - 1) * (SLOT + GAP)))
    ui.slots[slot] = button
  end
  local bottomWidth = #BOTTOM_SLOTS * SLOT + (#BOTTOM_SLOTS - 1) * 10
  for index, slot in ipairs(BOTTOM_SLOTS) do
    local button = newSlot(parent, slot)
    button:SetPoint("TOPLEFT", parent, "TOPLEFT", X0 + (W - bottomWidth) / 2 + (index - 1) * (SLOT + 10), -(COL_H + 6))
    ui.slots[slot] = button
  end
  buildModel(parent)
  -- Name (MORPHEUS, Gold), darunter eine normale Zeile "Stufe 42 - Jäger" mit einem kleinen Punkt in der Klassenfarbe (kein schwarzer Kasten)
  -- 0.11.1: etwas engere Abstände, damit am Seitenende mit drei Buff-Zeilen noch 12 Punkt Luft bleiben (die Seite ist 410 hoch)
  local y = COL_H + 8 + SLOT + 6
  -- Zierlinie zwischen dem Modell-Block (Plätze, Modell) und dem Daten-Block (Name, Balken, Buffs), 0.10.1 Feinschliff
  ui.blockDivider = Skin.divider(parent, W, 6, 0.25) -- 0.11.1: 1 Bildschirmpunkt, Gold mit Deckkraft 0,25
  ui.blockDivider:SetPoint("TOPLEFT", parent, "TOPLEFT", X0, -(y - 6))
  ui.name = Theme.text(parent, "displaySmall")
  Theme.textColor(ui.name, "title")
  ui.name:SetPoint("TOPLEFT", parent, "TOPLEFT", X0, -y)
  ui.name:SetWidth(W)
  pcall(ui.name.SetWordWrap, ui.name, false)
  pcall(ui.name.SetMaxLines, ui.name, 1)
  y = y + 20
  ui.level = CreateFrame("Frame", nil, parent)
  ui.level:SetSize(W, 16)
  ui.level:SetPoint("TOPLEFT", parent, "TOPLEFT", X0, -y)
  ui.level.dotEdge = ui.level:CreateTexture(nil, "ARTWORK", nil, 0)
  ui.level.dotEdge:SetSize(10, 10)
  ui.level.dotEdge:SetPoint("LEFT", ui.level, "LEFT", 0, 0)
  Theme.fill(ui.level.dotEdge, "outline")
  ui.level.dot = ui.level:CreateTexture(nil, "ARTWORK", nil, 1)
  ui.level.dot:SetSize(8, 8)
  ui.level.dot:SetPoint("CENTER", ui.level.dotEdge, "CENTER", 0, 0)
  ui.level.label = Theme.text(ui.level, "bodyStrong")
  ui.level.label:SetPoint("LEFT", ui.level, "LEFT", 16, 0)
  ui.level.label:SetWidth(W - 16)
  pcall(ui.level.label.SetWordWrap, ui.level.label, false)
  pcall(ui.level.label.SetMaxLines, ui.level.label, 1)
  ui.level.Set = function(self, text, token)
    self.label:SetText(text or "")
    local r, g, b = Theme.classColor(token)
    Compat.solidColor(self.dot, r, g, b)
  end
  y = y + 17
  -- Erfahrungsbalken (Gold) mit Erholung (Blau)
  ui.xp = Theme.bar(parent, W, 12)
  ui.xp:SetPoint("TOPLEFT", parent, "TOPLEFT", X0, -y)
  ui.xpRest = ui.xp:CreateTexture(nil, "ARTWORK", nil, 2)
  ui.xpRest:SetPoint("TOPLEFT", ui.xp.fill, "TOPRIGHT", 0, 0)
  ui.xpRest:SetHeight(10)
  ui.xpRest:SetWidth(1)
  Theme.gradient(ui.xpRest, "HORIZONTAL", "restFrom", "restTo")
  ui.xpRest:Hide()
  ui.xpHit = CreateFrame("Frame", nil, parent)
  ui.xpHit:SetAllPoints(ui.xp)
  ui.xpHit:EnableMouse(true)
  Hub.kit.attachTip(ui.xpHit, function()
    return xpTipLines()
  end)
  y = y + 14
  ui.xpText = Theme.text(parent, "note")
  ui.xpText:SetPoint("TOPLEFT", parent, "TOPLEFT", X0, -y)
  ui.xpText:SetWidth(W)
  pcall(ui.xpText.SetWordWrap, ui.xpText, false)
  pcall(ui.xpText.SetMaxLines, ui.xpText, 1)
  y = y + 12
  -- 0.24.0: Woher kommt die Erfahrung? Eine Zeile direkt unter dem Balken (Quests, Kills, Entdecken, Sonstiges); Tooltip mit Zahlen
  ui.xpSplit = Theme.text(parent, "note")
  ui.xpSplit:SetPoint("TOPLEFT", parent, "TOPLEFT", X0, -y)
  ui.xpSplit:SetWidth(W)
  pcall(ui.xpSplit.SetWordWrap, ui.xpSplit, false)
  pcall(ui.xpSplit.SetMaxLines, ui.xpSplit, 1)
  ui.xpSplitHit = CreateFrame("Frame", nil, parent)
  ui.xpSplitHit:SetPoint("TOPLEFT", parent, "TOPLEFT", X0, -y)
  ui.xpSplitHit:SetSize(W, 12)
  ui.xpSplitHit:EnableMouse(true)
  Hub.kit.attachTip(ui.xpSplitHit, function()
    return xpTipLines()
  end)
  y = y + 12
  -- EXP-Buffs
  ui.buffHead = Skin.section(parent, "", nil, "green")
  ui.buffHead:SetPoint("TOPLEFT", parent, "TOPLEFT", X0, -y)
  ui.buffHead:SetWidth(W)
  ui.buffHead:SetHeight(16)
  ui.buffHead:Hide()
  ui.buffTop = y + 18 -- Ende der letzten Zeile: 398 von 410 (0.24.0: Herkunftszeile 12 dazu, dafür Name, Stufe, Balken, Text und Buff-Kopf etwas enger)
  for index = 1, MAX_BUFF_ROWS do
    ui.buffRows[index] = buildBuffRow(parent, index)
  end
  -- Ereignisse: das Modell und die Plätze folgen der Ausrüstung (nur bei offenem Fenster und nie im Kampf)
  ui.events = CreateFrame("Frame")
  for _, event in ipairs({ "UNIT_MODEL_CHANGED", "PLAYER_EQUIPMENT_CHANGED" }) do
    pcall(ui.events.RegisterEvent, ui.events, event)
  end
  ui.events:SetScript("OnEvent", function(_, event, unit)
    if event == "UNIT_MODEL_CHANGED" and unit ~= "player" then
      return
    end
    ns.safe("character:event", Page.onChanged)
  end)
end

---------------------------------------------------------------------------
-- Zeigen und aktualisieren
---------------------------------------------------------------------------

-- Das Fenster wurde geöffnet: das Modell erscheint (OnShow setzt es) und die Spalte füllt sich
function Page.onShow()
  if ui.model and not ui.model:IsShown() then
    ui.model:Show()
  elseif ui.model then
    ui.model:Hide()
    ui.model:Show() -- neu zeigen: OnShow setzt den Spieler
  end
end

function Page.onHide()
  stopTurning()
  if ui.model then
    ui.model:Hide()
  end
end

-- Ausrüstung oder Modell haben sich geändert
function Page.onChanged()
  if not ui.built or not bookShown() or inCombat() then
    return
  end
  if ui.model then
    Compat.callMethod(ui.model, "RefreshUnit")
  end
  Page.refresh()
end

local function fillBuffs()
  local rows, active
  if ns.XpBuffs and Compat.playerLevel() ~= Compat.maxLevel() then
    rows, active = ns.XpBuffs.rows()
  end
  if not rows then
    ui.buffHead:Hide()
    for _, row in ipairs(ui.buffRows) do
      row:Hide()
      row.info = nil
    end
    return
  end
  ui.buffHead:Set(L.xpHeadCaps, string.format("%d/%d", active, #rows), "green")
  ui.buffHead:Show()
  for index, row in ipairs(ui.buffRows) do
    local info = rows[index]
    row.info = info
    if info then
      row.icon:SetTexture(info.icon)
      row.icon:Show()
      row.text:SetText(info.text)
      -- Zustand in hellen Tönen auf dunklem Grund: "fehlt" gelb (hint), "aktiv" hellgrün (doneText), Erholung hellblau (live)
      Theme.textColor(row.text, (info.id == "rested" and info.role == "doneText") and "live" or info.role)
      row:Show()
    else
      row:Hide()
    end
  end
end

-- 0.24.0: Herkunft der Erfahrung (Quests, Kills, Entdecken, Sonstiges), gemessen in XpSources.lua
local function splitLine(which)
  local totals = ns.XpSources and ns.XpSources.totals(which)
  if not totals then
    return nil
  end
  local pct = ns.XpSources.percents(totals)
  return totals, pct
end

xpTipLines = function()
  local lines = { ui.xpTip or L.bookXpTip }
  local total = splitLine("total")
  if total then
    lines[#lines + 1] = " "
    lines[#lines + 1] = L.bookXpSrcHead
    local session = splitLine("session")
    local function row(label, t)
      return string.format(label, formatNumber(t.sum), formatNumber(t.quests), formatNumber(t.kills), formatNumber(t.discover), formatNumber(t.other))
    end
    lines[#lines + 1] = row(L.bookXpSrcTotal, total)
    if session then
      lines[#lines + 1] = row(L.bookXpSrcSession, session)
    end
    if total.since and total.since > 0 and total.sum > 0 then
      local okDate, text = pcall(_G.date, "%x", total.since)
      if okDate and type(text) == "string" then
        lines[#lines + 1] = string.format(L.bookXpSrcSince, text)
      end
    end
    lines[#lines + 1] = L.bookXpSrcNote
  end
  return lines
end

Page.xpTipLines = function()
  return xpTipLines()
end

local function fillExperienceSplit(atMax)
  if atMax or not ns.XpSources then
    ui.xpSplit:SetText("")
    ui.xpSplitHit:Hide()
    return
  end
  ui.xpSplitHit:Show()
  local totals, pct = splitLine("total")
  if pct then
    ui.xpSplit:SetText(string.format(L.bookXpSplit, pct.quests, pct.kills, pct.discover, pct.other))
  else
    ui.xpSplit:SetText(L.bookXpSplitNone)
  end
end

local function fillExperience()
  local xp, xpMax = Compat.experience()
  local level, maxLevel = Compat.playerLevel(), Compat.maxLevel()
  local atMax = level ~= nil and maxLevel ~= nil and level >= maxLevel
  ui.xpRest:Hide()
  fillExperienceSplit(atMax)
  if atMax then
    ui.xp:Hide()
    ui.xpHit:Hide()
    ui.xpText:SetText(L.bookXpMax)
    ui.xpTip = nil
    return
  end
  ui.xp:Show()
  ui.xpHit:Show()
  if xp and xpMax and xpMax > 0 then
    local progress = math.max(0, math.min(1, xp / xpMax))
    ui.xp:SetProgress(progress, false)
    local rested = Compat.restedXP()
    local restFraction = (rested and rested > 0) and math.min(rested / xpMax, 1 - progress) or 0
    local text = string.format(L.bookXpLine, formatNumber(xp), formatNumber(xpMax))
    if rested and rested > 0 then
      local pct = math.floor(rested / xpMax * 100 + 0.5)
      text = text .. " · " .. string.format(L.bookXpRested, pct)
      if restFraction > 0 then
        ui.xpRest:SetWidth(math.max(1, math.floor((W - 2) * restFraction)))
        ui.xpRest:Show()
      end
    end
    ui.xpText:SetText(text)
    ui.xpTip = L.bookXpTip
  else
    ui.xp:SetProgress(0, false)
    ui.xpText:SetText("")
    ui.xpTip = nil
  end
end

function Page.refresh()
  if not ui.built or not bookShown() or inCombat() then
    return
  end
  local bySlot = gearFinds()
  for slot, button in pairs(ui.slots) do
    fillSlot(button, bySlot[slot])
  end
  if ui.portrait and type(_G.SetPortraitTexture) == "function" then
    pcall(_G.SetPortraitTexture, ui.portrait, "player")
  end
  local rec = ns.db and ns.db.chars[ns.charKey() or ""]
  ui.name:SetText((rec and rec.name) or "")
  local level = Compat.playerLevel() or (rec and rec.level)
  local token = rec and rec.class
  ui.level:Set(string.format(L.bookLevelClass, tostring(level or "?"), Hub.className(token)), token)
  fillExperience()
  fillBuffs()
end

-- Beschriftung nach einem Sprachwechsel
function Page.applyTexts()
  Page.refresh()
end
