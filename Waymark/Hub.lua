local ADDON, ns = ...

-- Hub: das Fenster mit den Reitern "Schätze" und "Bestand", das Menü "…" und der Knopf an der Minikarte.
-- Das Fenster baut sich erst beim ersten Öffnen auf. Vorlagen des Spiels werden nur über pcall(CreateFrame, ...)
-- genutzt; gibt es sie nicht, entsteht ein schlichtes eigenes Fenster. Im Kampf öffnet nichts.

local L = ns.L
local Compat = ns.Compat
local Treasures = ns.Treasures

local Hub = {}
ns.Hub = Hub

-- Die gebauten Teile (auch für den Probelauf erreichbar)
local ui = { rows = {}, menuItems = {} }
Hub.ui = ui

local WIDTH, HEIGHT = 520, 480
local ROW_HEIGHT, ROW_COUNT, MAX_SHOWN = 54, 5, 200
local LIST_TOP = -100
local MIN_VALUES = { 1000, 5000, 10000, 50000, 200000 } -- 10 Silber, 50 Silber, 1 Gold, 5 Gold, 20 Gold
local LANGUAGES = { { "auto", "langAuto" }, { "de", "langDe" }, { "en", "langEn" } }
local MINIMAP_RADIUS = 80 -- Annahme, im Spiel prüfen: Abstand des Knopfes vom Mittelpunkt der Minikarte

local state = { tab = "treasures", offset = 0, entries = {}, searchText = nil, forgetKey = nil }

---------------------------------------------------------------------------
-- Kleine Bausteine
---------------------------------------------------------------------------

-- Baut einen Frame, probiert der Reihe nach Vorlagen des Spiels, sonst ohne Vorlage
local function makeFrame(kind, name, parent, templates)
  for _, template in ipairs(templates or {}) do
    local ok, frame = pcall(CreateFrame, kind, name, parent, template)
    if ok and type(frame) == "table" then
      return frame, template
    end
  end
  return CreateFrame(kind, name, parent), nil
end

local function makeText(parent, font)
  local ok, fs = pcall(parent.CreateFontString, parent, nil, "OVERLAY", font or "GameFontHighlightSmall")
  if not ok or type(fs) ~= "table" then
    fs = parent:CreateFontString(nil, "OVERLAY")
  end
  fs:SetJustifyH("LEFT")
  return fs
end

-- Ein einfacher Hintergrund (für das Ersatzfenster und Menüs)
local function makeBackground(frame, r, g, b, a)
  local ok, tex = pcall(frame.CreateTexture, frame, nil, "BACKGROUND")
  if ok and type(tex) == "table" then
    tex:SetAllPoints(frame)
    -- Ohne SetColorTexture: eine weiße Standard-Textur einfärben
    if not pcall(tex.SetColorTexture, tex, r, g, b, a) then
      pcall(tex.SetTexture, tex, "Interface\\Buttons\\WHITE8X8")
      pcall(tex.SetVertexColor, tex, r, g, b, a)
    end
    return tex
  end
  return nil
end

local function setButtonText(button, text)
  if button.waymarkLabel then
    button.waymarkLabel:SetText(text)
  else
    button:SetText(text)
  end
end

function Hub.buttonText(button)
  if button.waymarkLabel then
    return button.waymarkLabel:GetText()
  end
  return button:GetText()
end

-- Eine Schaltfläche mit der Vorlage des Spiels, sonst mit eigenem Aussehen
local function newButton(parent, width, height, onClick)
  local button, template = makeFrame("Button", nil, parent, { "UIPanelButtonTemplate" })
  button:SetSize(width, height)
  if not template then
    makeBackground(button, 0.2, 0.2, 0.25, 0.9)
    button.waymarkLabel = makeText(button, "GameFontNormal")
    button.waymarkLabel:SetPoint("CENTER", button, "CENTER", 0, 0)
  end
  button:SetScript("OnClick", onClick)
  return button
end

-- Zeigt den Tooltip; mit link zuerst der Tooltip des Gegenstands, darunter die eigenen Zeilen
local function showTip(owner, lines, link)
  if not GameTooltip then
    return
  end
  local call = Compat.callMethod
  call(GameTooltip, "SetOwner", owner, "ANCHOR_RIGHT")
  call(GameTooltip, "ClearLines")
  if link then
    call(GameTooltip, "SetHyperlink", link)
  end
  for _, line in ipairs(lines) do
    call(GameTooltip, "AddLine", line, 1, 1, 1, true)
  end
  call(GameTooltip, "Show")
end

local function hideTip()
  if GameTooltip then
    pcall(GameTooltip.Hide, GameTooltip)
  end
end

-- Hängt einen Tooltip an ein Teil; textFn liefert die Zeilen (Liste oder Text)
local function attachTip(widget, textFn)
  widget:SetScript("OnEnter", function(self)
    local text, link = textFn()
    if type(text) == "string" then
      text = { text }
    end
    if text then
      showTip(self, text, link)
    end
  end)
  widget:SetScript("OnLeave", hideTip)
end

---------------------------------------------------------------------------
-- Texte
---------------------------------------------------------------------------

-- "gerade eben", "vor 3 Tagen" ... oder neverKey (Schlüssel in Locale.lua), wenn es keine Zeit gibt
function Hub.ageText(timestamp, neverKey)
  if type(timestamp) ~= "number" then
    return L[neverKey]
  end
  local seconds = math.max(0, time() - timestamp)
  if seconds < 60 then
    return L.ageNow
  end
  local minutes = math.floor(seconds / 60)
  if minutes < 60 then
    if minutes == 1 then
      return L.ageMinute
    end
    return string.format(L.ageMinutes, minutes)
  end
  local hours = math.floor(minutes / 60)
  if hours < 24 then
    if hours == 1 then
      return L.ageHour
    end
    return string.format(L.ageHours, hours)
  end
  local days = math.floor(hours / 24)
  if days == 1 then
    return L.ageDay
  end
  return string.format(L.ageDays, days)
end

-- Wo ein Fund liegt: "Rucksack, Platz 5", "Tasche 2, Platz 1", "Bank", "Post"; bei anderen Charakteren mit Namen davor
function Hub.whereText(where)
  if not where then
    return ""
  end
  local text
  if where.container == "bank" then
    text = L.whereBank
  elseif where.container == "mail" then
    text = L.whereMail
  elseif where.bag == 0 then
    text = string.format(L.whereBackpack, where.slot or 0)
  else
    text = string.format(L.whereBag, where.bag or 0, where.slot or 0)
  end
  if where.char and where.char ~= ns.charKey() then
    local rec = ns.db and ns.db.chars[where.char]
    text = string.format(L.whereOther, (rec and rec.name) or where.char, text)
  end
  return text
end

local function className(token)
  if type(token) ~= "string" then
    return "?"
  end
  local names = _G.LOCALIZED_CLASS_NAMES_MALE
  if type(names) == "table" and type(names[token]) == "string" then
    return names[token]
  end
  return token
end

local function languageName(mode)
  for _, entry in ipairs(LANGUAGES) do
    if entry[1] == mode then
      return L[entry[2]]
    end
  end
  return L.langAuto
end

---------------------------------------------------------------------------
-- Suche in den Taschen
---------------------------------------------------------------------------

function Hub.clearSearch()
  if state.searchText then
    Compat.setItemSearch("")
    state.searchText = nil
  end
end

function Hub.showItem(find)
  local text = find.searchText or find.title
  if not text then
    return
  end
  if state.searchText == text then
    Hub.clearSearch()
    return
  end
  if Compat.setItemSearch(text) then
    state.searchText = text
    -- Annahme, im Spiel prüfen: OpenAllBags öffnet alle Taschen
    if Compat.has("OpenAllBags") then
      pcall(OpenAllBags)
    end
  end
end

---------------------------------------------------------------------------
-- Daten für die Liste
---------------------------------------------------------------------------

local function settings()
  return ns.db and ns.db.settings or { minValue = 10000, language = "auto", minimap = { angle = 200, hide = false } }
end

local function sortedChars()
  local keys = {}
  local myKey = ns.charKey()
  for key in pairs(ns.db and ns.db.chars or {}) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    if (a == myKey) ~= (b == myKey) then
      return a == myKey
    end
    return a < b
  end)
  return keys
end

-- Baut die Liste der Zeilen und die Hinweise unter der Liste
local function collect()
  local entries, hints = {}, {}
  ui.emptyKey = nil
  if state.tab == "treasures" then
    local finds, states = Treasures.find()
    for i = 1, math.min(#finds, MAX_SHOWN) do
      entries[#entries + 1] = { kind = "find", find = finds[i] }
    end
    if #finds > MAX_SHOWN then
      entries[#entries + 1] = { kind = "more", count = #finds - MAX_SHOWN }
    end
    -- Gleiche Hinweise mehrerer Regeln stehen nur einmal da, mit allen betroffenen Regeln davor
    local byText, order = {}, {}
    for _, st in ipairs(states) do
      if st.reasonText or st.reasonKey then
        local text = st.reasonText or L[st.reasonKey]
        if not byText[text] then
          byText[text] = {}
          order[#order + 1] = text
        end
        if st.titleKey then
          table.insert(byText[text], L[st.titleKey])
        end
      end
    end
    for _, text in ipairs(order) do
      if #byText[text] == 0 then
        hints[#hints + 1] = text -- allgemeiner Hinweis ohne Regelnamen
      else
        hints[#hints + 1] = string.format(L.hintLine, table.concat(byText[text], ", "), text)
      end
    end
    if #finds == 0 then
      local me = ns.db and ns.db.chars[ns.charKey() or ""]
      if not me or not me.seen or not me.seen.bank or not me.seen.mail then
        ui.emptyKey = "emptyOpen"
      else
        ui.emptyKey = "emptyNothing"
      end
    end
  else
    for _, key in ipairs(sortedChars()) do
      entries[#entries + 1] = { kind = "char", key = key }
    end
  end
  return entries, hints
end

---------------------------------------------------------------------------
-- Zeilen
---------------------------------------------------------------------------

local function hideRow(row)
  row:Hide()
end

local function fillFindRow(row, find)
  row.icon:Show()
  if find.icon then
    row.icon:SetTexture(find.icon)
  else
    row.icon:SetTexture(nil)
  end
  row.title:SetText(find.title or "")
  row.where:SetText(Hub.whereText(find.where))
  row.reason:SetText(find.reason or "")
  row.show:SetShown(find.canShow == true and (find.searchText or find.title) ~= nil)
  setButtonText(row.show, L.btnShow)
  row.hide:SetWidth(100)
  setButtonText(row.hide, L.btnHide)
  row.hide:Show()
  row.hideMode = "ignore"
end

local function fillMoreRow(row, entry)
  row.icon:Hide()
  row.title:SetText(string.format(L.moreEntries, entry.count))
  row.where:SetText("")
  row.reason:SetText("")
  row.show:Hide()
  row.hide:Hide()
end

local function ageLine(rec, key, neverKey)
  return Hub.ageText(rec.seen and rec.seen[key], neverKey)
end

local function fillCharRow(row, entry)
  local rec = ns.db and ns.db.chars[entry.key]
  if not rec then
    fillMoreRow(row, { count = 0 })
    return
  end
  local isMe = entry.key == ns.charKey()
  row.icon:Hide()
  local head = string.format(L.stockHead, rec.name or entry.key, tostring(rec.level or "?"), className(rec.class),
    rec.money and ns.formatMoney(rec.money) or "?")
  if isMe then
    head = head .. " " .. L.stockCurrent
  end
  row.title:SetText(head)
  row.where:SetText(string.format(L.stockAges, ageLine(rec, "equipped", "ageNeverSeen"), ageLine(rec, "bags", "ageNeverSeen"),
    ageLine(rec, "bank", "ageNeverOpened"), ageLine(rec, "mail", "ageNeverOpened")))
  row.reason:SetText("")
  row.show:Hide()
  row.hide:SetWidth(170)
  setButtonText(row.hide, L.btnForget)
  row.hide:SetShown(not isMe) -- den aktuellen Charakter kann man nicht vergessen
  row.hideMode = "forget"
end

local function fillRow(row, entry)
  row.entry = entry
  row:Show()
  if entry.kind == "find" then
    fillFindRow(row, entry.find)
  elseif entry.kind == "char" then
    fillCharRow(row, entry)
  else
    fillMoreRow(row, entry)
  end
end

local function rowTooltip(row)
  local entry = row.entry
  if not entry then
    return nil
  end
  if entry.kind == "find" then
    local find = entry.find
    local lines = {}
    if not find.tooltipLink then
      -- Der Fund meint nicht genau einen Gegenstand (Material, Plunder): der Fundtitel ist die Kopfzeile
      lines[1] = find.title or ""
    end
    local rule = Treasures.rules[find.rule]
    if rule then
      lines[#lines + 1] = L[rule.titleKey] .. ": " .. L[rule.explainKey]
    end
    lines[#lines + 1] = find.reason or ""
    lines[#lines + 1] = Hub.whereText(find.where)
    return lines, find.tooltipLink
  elseif entry.kind == "char" then
    local rec = ns.db and ns.db.chars[entry.key]
    if rec then
      return { string.format(L.stockTipAges, ageLine(rec, "equipped", "ageNeverSeen"), ageLine(rec, "bags", "ageNeverSeen"),
        ageLine(rec, "bank", "ageNeverOpened"), ageLine(rec, "mail", "ageNeverOpened"),
        ageLine(rec, "professions", "ageNeverSeen"), ageLine(rec, "reputations", "ageNeverSeen")) }
    end
  end
  return nil
end

local function askForget(key)
  if key == ns.charKey() then
    return -- den aktuellen Charakter kann man nicht vergessen
  end
  state.forgetKey = key
  local rec = ns.db and ns.db.chars[key]
  ui.confirmText:SetText(string.format(L.confirmForget, (rec and rec.name) or key))
  ui.confirm:Show()
end

local function buildRow(index)
  local row = makeFrame("Button", nil, ui.frame, nil)
  row:SetSize(WIDTH - 52, ROW_HEIGHT)
  row:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", 16, LIST_TOP - (index - 1) * ROW_HEIGHT)
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(30, 30)
  row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 4, -12)
  row.title = makeText(row, "GameFontNormal")
  row.title:SetPoint("TOPLEFT", row, "TOPLEFT", 42, -3)
  row.title:SetWidth(250)
  row.where = makeText(row)
  row.where:SetPoint("TOPLEFT", row, "TOPLEFT", 42, -17)
  row.where:SetWidth(250)
  -- Der Grund darf über zwei Zeilen umbrechen; was dann noch übersteht, steht im Tooltip
  row.reason = makeText(row)
  row.reason:SetPoint("TOPLEFT", row, "TOPLEFT", 42, -30)
  row.reason:SetWidth(250)
  row.reason:SetHeight(22)
  pcall(row.reason.SetWordWrap, row.reason, true)
  pcall(row.reason.SetMaxLines, row.reason, 2)
  row.show = newButton(row, 60, 20, function()
    if row.entry and row.entry.kind == "find" then
      Hub.showItem(row.entry.find)
    end
  end)
  row.show:SetPoint("RIGHT", row, "RIGHT", -110, 0)
  row.hide = newButton(row, 100, 20, function()
    local entry = row.entry
    if not entry then
      return
    end
    if row.hideMode == "forget" and entry.kind == "char" then
      askForget(entry.key)
    elseif entry.kind == "find" then
      hideTip()
      Treasures.ignore(entry.find)
    end
  end)
  row.hide:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  attachTip(row.show, function()
    return L.tipShow
  end)
  attachTip(row.hide, function()
    if row.hideMode == "forget" then
      return L.tipForget
    end
    return L.tipHide
  end)
  attachTip(row, function()
    return rowTooltip(row)
  end)
  row:EnableMouseWheel(true)
  row:SetScript("OnMouseWheel", function(_, delta)
    Hub.scrollBy(-delta)
  end)
  row:Hide()
  return row
end

---------------------------------------------------------------------------
-- Aktualisieren
---------------------------------------------------------------------------

function Hub.renderRows()
  for i = 1, ROW_COUNT do
    local row = ui.rows[i]
    local entry = state.entries[state.offset + i]
    if entry then
      fillRow(row, entry)
    else
      hideRow(row)
      row.entry = nil
    end
  end
  local overflow = #state.entries > ROW_COUNT
  if ui.slider then
    Compat.callMethod(ui.slider, "SetMinMaxValues", 0, math.max(0, #state.entries - ROW_COUNT))
    Compat.callMethod(ui.slider, "SetValue", state.offset)
    Compat.callMethod(ui.slider, "SetShown", overflow)
  end
  -- "N von M – mit dem Mausrad blättern", nur wenn es mehr gibt als Zeilen
  if ui.position then
    if overflow then
      local total, shown = 0, 0
      for _, entry in ipairs(state.entries) do
        if entry.kind == "more" then
          total = total + entry.count
        else
          total = total + 1
          shown = shown + 1
        end
      end
      ui.position:SetText(string.format(L.listPosition, math.min(state.offset + ROW_COUNT, shown), total))
    else
      ui.position:SetText("")
    end
  end
end

function Hub.scrollTo(offset)
  local maxOffset = math.max(0, #state.entries - ROW_COUNT)
  offset = math.floor(offset)
  if offset < 0 then
    offset = 0
  elseif offset > maxOffset then
    offset = maxOffset
  end
  state.offset = offset
  Hub.renderRows()
end

function Hub.scrollBy(delta)
  Hub.scrollTo(state.offset + delta)
end

-- Setzt alle festen Texte (auch nach einem Sprachwechsel)
function Hub.applyTexts()
  if not ui.frame then
    return
  end
  ui.title:SetText(L.hubTitle)
  ui.version:SetText(string.format(L.hubVersion, ns.version))
  setButtonText(ui.tabTreasures, L.tabTreasures)
  setButtonText(ui.tabStock, L.tabStock)
  ui.intro:SetText(state.tab == "treasures" and L.treasuresIntro or L.stockIntro)
  setButtonText(ui.confirmYes, L.btnForgetYes)
  setButtonText(ui.confirmNo, L.btnCancel)
  Hub.refreshMenu()
end

function Hub.refresh()
  if not ui.frame or not ui.frame:IsShown() or ns.inCombat() then
    return
  end
  local entries, hints = collect()
  state.entries = entries
  if state.offset > math.max(0, #entries - ROW_COUNT) then
    state.offset = math.max(0, #entries - ROW_COUNT)
  end
  ui.intro:SetText(state.tab == "treasures" and L.treasuresIntro or L.stockIntro)
  ui.hints:SetText(table.concat(hints, "\n"))
  if ui.emptyKey then
    ui.empty:SetText(L[ui.emptyKey])
    ui.empty:Show()
  else
    ui.empty:SetText("")
    ui.empty:Hide()
  end
  Hub.renderRows()
  Hub.refreshMenu()
end

local refreshWaiting = false

-- Nach invalidate(): das offene Fenster aktualisieren (entprellt)
function Hub.scheduleRefresh()
  if not ui.frame or not ui.frame:IsShown() or refreshWaiting then
    return
  end
  refreshWaiting = true
  local scheduled = ns.after(0.3, function()
    refreshWaiting = false
    Hub.refresh()
  end)
  if not scheduled then
    refreshWaiting = false
    Hub.refresh()
  end
end

Treasures.addListener(Hub.scheduleRefresh)

function Hub.setTab(name)
  state.tab = name
  state.offset = 0
  if ui.tabTreasures then
    Compat.callMethod(ui.tabTreasures, "SetEnabled", name ~= "treasures")
    Compat.callMethod(ui.tabStock, "SetEnabled", name ~= "stock")
  end
  Hub.refresh()
end

---------------------------------------------------------------------------
-- Menü "…"
---------------------------------------------------------------------------

local function cycleLanguage()
  local current = settings().language or "auto"
  local nextMode = LANGUAGES[1][1]
  for i, entry in ipairs(LANGUAGES) do
    if entry[1] == current then
      nextMode = LANGUAGES[(i % #LANGUAGES) + 1][1]
    end
  end
  settings().language = nextMode
  ns.setLanguage(nextMode) -- der Haken "language" beschriftet das Fenster neu
end

local function cycleMinValue()
  local current = settings().minValue or 10000
  local index = 0
  for i, value in ipairs(MIN_VALUES) do
    if value == current then
      index = i
    end
  end
  settings().minValue = MIN_VALUES[(index % #MIN_VALUES) + 1]
  Treasures.invalidate()
  Hub.refreshMenu()
end

local function toggleMinimap()
  local minimap = settings().minimap
  minimap.hide = not minimap.hide
  Hub.initMinimap()
  Hub.refreshMenu()
end

local MENU = {
  {
    text = function()
      return string.format(L.menuLanguage, languageName(settings().language))
    end,
    tip = "menuLanguageTip",
    click = cycleLanguage,
  },
  {
    text = function()
      return string.format(L.menuMinValue, ns.formatMoney(settings().minValue or 10000))
    end,
    tip = "menuMinValueTip",
    click = cycleMinValue,
  },
  {
    text = function()
      return string.format(L.menuUnhide, Treasures.ignoredCount())
    end,
    tip = "menuUnhideTip",
    click = function()
      Treasures.unignoreAll()
      Hub.refresh()
    end,
  },
  {
    text = function()
      return settings().minimap.hide and L.menuMinimapShow or L.menuMinimapHide
    end,
    tip = "menuMinimapTip",
    click = toggleMinimap,
  },
  {
    text = function()
      return L.menuDiagnose
    end,
    tip = "menuDiagnoseTip",
    click = function()
      ui.menu:Hide()
      ns.Diagnose.run()
    end,
  },
}

function Hub.refreshMenu()
  if not ui.menu then
    return
  end
  for i, entry in ipairs(MENU) do
    setButtonText(ui.menuItems[i], entry.text())
  end
end

local function buildMenu()
  ui.menu = CreateFrame("Frame", nil, ui.frame)
  ui.menu:SetSize(300, #MENU * 24 + 12)
  ui.menu:SetPoint("TOPRIGHT", ui.menuButton, "BOTTOMRIGHT", 0, -2)
  pcall(ui.menu.SetFrameStrata, ui.menu, "DIALOG")
  makeBackground(ui.menu, 0.05, 0.05, 0.08, 0.97)
  for i, entry in ipairs(MENU) do
    local item = newButton(ui.menu, 288, 22, entry.click)
    item:SetPoint("TOPLEFT", ui.menu, "TOPLEFT", 6, -6 - (i - 1) * 24)
    attachTip(item, function()
      return L[entry.tip]
    end)
    ui.menuItems[i] = item
  end
  ui.menu:Hide()
end

---------------------------------------------------------------------------
-- Fenster bauen
---------------------------------------------------------------------------

local function savePosition()
  local ok, point, _, _, x, y = pcall(ui.frame.GetPoint, ui.frame)
  if ok and type(point) == "string" and type(x) == "number" and type(y) == "number" then
    settings().position = { point = point, x = x, y = y }
  end
end

local function restorePosition()
  local position = settings().position
  ui.frame:ClearAllPoints()
  if type(position) == "table" and type(position.point) == "string" then
    ui.frame:SetPoint(position.point, UIParent, position.point, position.x or 0, position.y or 0)
  else
    ui.frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  end
end

local function buildConfirm()
  ui.confirm = CreateFrame("Frame", nil, ui.frame)
  ui.confirm:SetSize(340, 110)
  ui.confirm:SetPoint("CENTER", ui.frame, "CENTER", 0, 0)
  pcall(ui.confirm.SetFrameStrata, ui.confirm, "DIALOG")
  makeBackground(ui.confirm, 0.05, 0.05, 0.08, 0.98)
  ui.confirmText = makeText(ui.confirm, "GameFontNormal")
  ui.confirmText:SetPoint("TOP", ui.confirm, "TOP", 0, -16)
  ui.confirmText:SetWidth(300)
  ui.confirmYes = newButton(ui.confirm, 130, 24, function()
    local key = state.forgetKey
    state.forgetKey = nil
    ui.confirm:Hide()
    if key and key ~= ns.charKey() and ns.db and ns.db.chars[key] then
      ns.db.chars[key] = nil
      Treasures.invalidate()
      Hub.refresh()
    end
  end)
  ui.confirmYes:SetPoint("BOTTOMLEFT", ui.confirm, "BOTTOMLEFT", 20, 14)
  ui.confirmNo = newButton(ui.confirm, 130, 24, function()
    state.forgetKey = nil
    ui.confirm:Hide()
  end)
  ui.confirmNo:SetPoint("BOTTOMRIGHT", ui.confirm, "BOTTOMRIGHT", -20, 14)
  ui.confirm:Hide()
end

local function build()
  local frame, template = makeFrame("Frame", "WaymarkHubFrame", UIParent, { "BasicFrameTemplateWithInset", "BackdropTemplate" })
  ui.frame = frame
  ui.template = template
  frame:SetSize(WIDTH, HEIGHT)
  pcall(frame.SetFrameStrata, frame, "HIGH")
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:EnableMouseWheel(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetClampedToScreen(true)
  restorePosition()
  if template ~= "BasicFrameTemplateWithInset" then
    -- Ersatzfenster: Hintergrund und eigene Schließen-Schaltfläche
    makeBackground(frame, 0.04, 0.04, 0.07, 0.95)
    ui.close = newButton(frame, 22, 22, function()
      frame:Hide()
    end)
    ui.close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -4, -4)
    setButtonText(ui.close, "X")
  end

  ui.title = makeText(frame, "GameFontNormal")
  ui.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -8)
  ui.version = makeText(frame)
  ui.version:SetPoint("LEFT", ui.title, "RIGHT", 8, 0)

  ui.menuButton = newButton(frame, 34, 20, function()
    ui.menu:SetShown(not ui.menu:IsShown())
    Hub.refreshMenu()
  end)
  ui.menuButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -34, -4)
  setButtonText(ui.menuButton, "...")
  attachTip(ui.menuButton, function()
    return L.menuTip
  end)

  ui.tabTreasures = newButton(frame, 110, 24, function()
    Hub.setTab("treasures")
  end)
  ui.tabTreasures:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -34)
  ui.tabStock = newButton(frame, 110, 24, function()
    Hub.setTab("stock")
  end)
  ui.tabStock:SetPoint("LEFT", ui.tabTreasures, "RIGHT", 4, 0)

  ui.intro = makeText(frame)
  ui.intro:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -64)
  ui.intro:SetWidth(WIDTH - 40)
  ui.empty = makeText(frame, "GameFontNormal")
  ui.empty:SetPoint("TOP", frame, "TOP", 0, LIST_TOP - 70)
  ui.empty:SetWidth(WIDTH - 80)
  ui.position = makeText(frame)
  ui.position:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, LIST_TOP - ROW_COUNT * ROW_HEIGHT - 4)
  ui.position:SetWidth(WIDTH - 40)
  ui.hints = makeText(frame)
  ui.hints:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, LIST_TOP - ROW_COUNT * ROW_HEIGHT - 22)
  ui.hints:SetWidth(WIDTH - 40)

  for i = 1, ROW_COUNT do
    ui.rows[i] = buildRow(i)
  end

  -- Schieberegler rechts neben der Liste (fehlt er, geht das Scrollen weiter mit dem Mausrad)
  local made, slider = pcall(CreateFrame, "Slider", nil, frame)
  if made and type(slider) == "table" then
    local call = Compat.callMethod
    ui.slider = slider
    call(slider, "SetOrientation", "VERTICAL")
    call(slider, "SetSize", 12, ROW_COUNT * ROW_HEIGHT)
    call(slider, "SetPoint", "TOPRIGHT", frame, "TOPRIGHT", -12, LIST_TOP)
    call(slider, "SetMinMaxValues", 0, 0)
    call(slider, "SetValueStep", 1)
    -- sichtbar machen: dunkle halbtransparente Fläche und ein eigener Griff
    ui.sliderBg = makeBackground(slider, 0.1, 0.1, 0.12, 0.7)
    local okThumb, thumb = call(slider, "CreateTexture", nil, "OVERLAY")
    if okThumb and type(thumb) == "table" then
      call(thumb, "SetSize", 12, 24)
      if not call(thumb, "SetColorTexture", 0.6, 0.6, 0.7, 0.9) then
        call(thumb, "SetTexture", "Interface\\Buttons\\WHITE8X8")
        call(thumb, "SetVertexColor", 0.6, 0.6, 0.7, 0.9)
      end
      call(slider, "SetThumbTexture", thumb)
    end
    call(slider, "SetScript", "OnValueChanged", function(_, value)
      if type(value) == "number" and math.floor(value) ~= state.offset then
        Hub.scrollTo(value)
      end
    end)
  end

  buildMenu()
  buildConfirm()

  frame:SetScript("OnMouseWheel", function(_, delta)
    Hub.scrollBy(-delta)
  end)
  frame:SetScript("OnDragStart", function(self)
    self:StartMoving()
  end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    savePosition()
  end)
  frame:SetScript("OnHide", function()
    Hub.clearSearch()
    ui.menu:Hide()
    ui.confirm:Hide()
    state.forgetKey = nil
    hideTip()
  end)
  -- Esc schließt das Fenster
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "WaymarkHubFrame")
  end
  Hub.applyTexts()
  Hub.setTab("treasures")
end

function Hub.show()
  if ns.inCombat() then
    ns.print(L.restsInCombat)
    return
  end
  if not ui.frame then
    build()
  end
  ui.frame:Show()
  Hub.applyTexts()
  Hub.refresh()
end

-- Öffnet oder schließt das Fenster. Im Kampf öffnet es nicht, es kommt nur eine Chat-Zeile.
function Hub.toggle()
  if ns.inCombat() then
    ns.print(L.restsInCombat)
    return
  end
  if ui.frame and ui.frame:IsShown() then
    ui.frame:Hide()
  else
    Hub.show()
  end
end

ns.addHook("combatStart", function()
  if ui.frame then
    ui.frame:Hide()
  end
end)

---------------------------------------------------------------------------
-- Knopf an der Minikarte
---------------------------------------------------------------------------

local atan2 = math.atan2 or function(y, x)
  return math.atan(y, x)
end

function Hub.placeMinimapButton()
  local button = ui.minimapButton
  if not button then
    return
  end
  local angle = settings().minimap.angle or 200
  local radians = math.rad(angle)
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", math.cos(radians) * MINIMAP_RADIUS, math.sin(radians) * MINIMAP_RADIUS)
end

local function dragMinimapButton()
  if type(GetCursorPosition) ~= "function" then
    return
  end
  local centerX, centerY = Minimap:GetCenter()
  local cursorX, cursorY = GetCursorPosition()
  local scale = Minimap:GetEffectiveScale()
  if type(centerX) ~= "number" or type(cursorX) ~= "number" or type(scale) ~= "number" or scale == 0 then
    return
  end
  local angle = math.deg(atan2(cursorY / scale - centerY, cursorX / scale - centerX))
  if angle < 0 then
    angle = angle + 360
  end
  settings().minimap.angle = angle
  Hub.placeMinimapButton()
end

-- Legt den Knopf an (oder zeigt/verbirgt ihn je nach Einstellung). Ohne Minikarte passiert nichts.
function Hub.initMinimap()
  if not ns.db or type(Minimap) ~= "table" then
    return
  end
  if settings().minimap.hide then
    if ui.minimapButton then
      ui.minimapButton:Hide()
    end
    return
  end
  if not ui.minimapButton then
    local ok, button = pcall(CreateFrame, "Button", "WaymarkMinimapButton", Minimap)
    if not ok or type(button) ~= "table" then
      return
    end
    ui.minimapButton = button
    button:SetSize(31, 31)
    pcall(button.SetFrameStrata, button, "MEDIUM")
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetSize(20, 20)
    button.icon:SetPoint("CENTER", button, "CENTER", 0, 0)
    -- Annahme, im Spiel prüfen: dieses Symbol gibt es
    button.icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
    button:RegisterForClicks("LeftButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetScript("OnClick", function()
      ns.safe("minimap", Hub.toggle)
    end)
    button:SetScript("OnDragStart", function(self)
      self:SetScript("OnUpdate", function()
        ns.safe("minimap:drag", dragMinimapButton)
      end)
    end)
    button:SetScript("OnDragStop", function(self)
      self:SetScript("OnUpdate", nil)
    end)
    attachTip(button, function()
      return { L.minimapTip, L.minimapTipDrag }
    end)
  end
  Hub.placeMinimapButton()
  ui.minimapButton:Show()
end

ns.addHook("init", Hub.initMinimap)

-- Sprachwechsel: Fenster neu beschriften und die Funde neu auswerten (der Zwischenspeicher wurde schon verworfen)
ns.addHook("language", function()
  if ui.frame then
    Hub.applyTexts()
    Hub.refresh()
  end
end)
