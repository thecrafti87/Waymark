local ADDON, ns = ...

-- ShareWindow (0.15.0): das Fenster "Ziele teilen" und das kleine Feld "Wowhead-Link".
--
-- "Ziele teilen" hat zwei Seiten: "Weitergeben" (Ziele mit Häkchen wählen, daraus einen Text zum Kopieren erzeugen) und "Einlesen" (einen Text
-- einfügen, eine Vorschau sehen, übernehmen). Die Logik steht in Goals/Share.lua; hier ist nur das Fenster. Im Kampf öffnet es nicht und ein
-- offenes schließt sich bei Kampfbeginn (es liest dort nichts). Texte der Spieler (Namen von Zielen und Listen) gehen nie durch L.
--
-- "Wowhead-Link": Addons dürfen keine Webseiten öffnen. Das Feld zeigt den Link markiert zum Kopieren (Strg+C), den man im Browser einfügt.

local Compat = ns.Compat
local L = ns.L
local Theme = ns.Theme
local Hub = ns.Hub
local Share = ns.Share
local kit = Hub.kit

local makeText = kit.makeText
local newButton, newEdit, newCheck, setChecked, setButtonText, attachTip = kit.newButton, kit.newEdit, kit.newCheck, kit.setChecked, kit.setButtonText, kit.attachTip
local markSelected = kit.markSelected

local Window = {}
ns.ShareWindow = Window

local ui = {}
Window.ui = ui

local WIN_W, WIN_H = 560, 620
local PAD = 16
local CONTENT_W = WIN_W - 2 * PAD
local ROWS = 7 -- Ziele je Seite in der Auswahl
local PREVIEW_ROWS = 9
local MAX_SHARE = 24000

local state = {
  mode = "give", picked = {}, page = 1, title = nil, message = nil, parsed = nil, preview = nil,
}
Window.state = state

local function inCombat()
  return ns.inCombat()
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
  if select("#", unpack(message.args)) == 0 then
    return pattern
  end
  return string.format(pattern, unpack(message.args))
end

---------------------------------------------------------------------------
-- Weitergeben
---------------------------------------------------------------------------

-- Die teilbaren Ziele (nicht im Kampf)
local function goalsList()
  if inCombat() then
    return {}
  end
  return Share.shareable()
end

local function pickedCount(list)
  local n = 0
  for _, item in ipairs(list) do
    if state.picked[item.uid] then
      n = n + 1
    end
  end
  return n
end

-- Alle wählen oder keines (nur die Ziele, die es gibt)
function Window.pickAll(on)
  state.picked = {}
  if on then
    for _, item in ipairs(goalsList()) do
      state.picked[item.uid] = true
    end
  end
end

-- Erzeugt den Text zu den gewählten Zielen und gibt ihn zurück (oder nil und einen Fehler-Schlüssel)
function Window.make()
  if inCombat() then
    return nil, "goalErrCombat"
  end
  local uids = {}
  for _, item in ipairs(goalsList()) do
    if state.picked[item.uid] then
      uids[#uids + 1] = item.uid
    end
  end
  if #uids == 0 then
    say("shareErrNone")
    return nil, "shareErrNone"
  end
  local title = state.title
  if type(title) ~= "string" or title == "" then
    title = L.shareDefaultTitle
  end
  local text, count, skipped = Share.exportText(uids, title)
  if skipped > 0 then
    say("shareMsgMadeSkip", count, skipped)
  else
    say("shareMsgMade", count)
  end
  return text, count, skipped
end

---------------------------------------------------------------------------
-- Einlesen
---------------------------------------------------------------------------

-- Zerlegt den Text im Feld und zeigt die Vorschau. Liefert true, wenn es eine Vorschau gibt.
function Window.previewText(text)
  state.parsed, state.preview = nil, nil
  if inCombat() then
    say("goalErrCombat")
    return false
  end
  local parsed, err = Share.parse(text)
  if not parsed then
    say(err or "shareErrEmpty")
    return false
  end
  if #parsed.items == 0 then
    say("shareErrNoGoals")
    return false
  end
  local preview, previewErr = Share.preview(parsed)
  if not preview then
    say(previewErr or "goalErrKind")
    return false
  end
  state.parsed, state.preview = parsed, preview
  say(nil)
  return true
end

-- Legt die neuen Ziele an (nur nach einer Vorschau). Liefert das Ergebnis von Share.apply oder nil und einen Fehler-Schlüssel.
function Window.apply()
  if inCombat() then
    say("goalErrCombat")
    return nil, "goalErrCombat"
  end
  if not state.parsed then
    say("shareErrNoPreview")
    return nil, "shareErrNoPreview"
  end
  local result, err = Share.apply(state.parsed)
  if not result then
    say(err or "goalErrKind")
    return nil, err
  end
  say("shareMsgApplied", result.created, result.exists, result.unknown)
  state.preview = Share.preview(state.parsed) -- die Vorschau zeigt nun "schon vorhanden"
  return result
end

---------------------------------------------------------------------------
-- Zeichnen
---------------------------------------------------------------------------

local function setEnabled(button, enabled)
  Compat.callMethod(button, "SetEnabled", enabled)
end

local ROW_TEXT = { new = "shareRowNew", exists = "shareRowExists" }
local ROW_ROLE = { new = "doneText", exists = "dim", unknown = "error" }

local render

local function previewLines()
  local lines = {}
  local preview = state.preview
  if not preview then
    return lines
  end
  for _, row in ipairs(preview.rows) do
    local text
    if row.status == "unknown" then
      if row.why and L[row.why] then
        text = string.format(L.shareRowUnknownWhy, row.label, L[row.why])
      else
        text = string.format(L.shareRowUnknown, row.label)
      end
    else
      text = string.format(L[ROW_TEXT[row.status]], row.label)
    end
    lines[#lines + 1] = { text = text, role = ROW_ROLE[row.status] or "body2" }
  end
  return lines
end

render = function()
  if not (ui.frame and ui.frame:IsShown()) then
    return
  end
  local combat = inCombat()
  local give = state.mode == "give"
  ui.title:SetText(L.shareTitle)
  ui.intro:SetText(L.shareIntro)
  setButtonText(ui.modeGive, L.shareModeGive)
  setButtonText(ui.modeTake, L.shareModeTake)
  markSelected(ui.modeGive, give)
  markSelected(ui.modeTake, not give)
  setButtonText(ui.close, L.shareClose)
  -- Seite "Weitergeben"
  local list = (give and not combat) and goalsList() or {}
  local pages = math.max(1, math.ceil(#list / ROWS))
  state.page = math.max(1, math.min(state.page, pages))
  ui.whichLabel:SetShown(give)
  ui.whichLabel:SetText(L.shareWhichLabel)
  for index, row in ipairs(ui.rows) do
    local item = list[(state.page - 1) * ROWS + index]
    row.item = item
    if give and item then
      row.label:SetText(item.label) -- Name des Ziels: Nutzerinhalt
      setChecked(row.check, state.picked[item.uid] == true)
      setEnabled(row.check, not combat)
      row.frame:Show()
    else
      row.frame:Hide()
    end
  end
  ui.nothing:SetText((give and #list == 0) and L.shareNothing or "")
  setButtonText(ui.pickAll, L.shareAll)
  setButtonText(ui.pickNone, L.shareNone)
  ui.pickAll:SetShown(give and #list > 0)
  ui.pickNone:SetShown(give and #list > 0)
  ui.prev:SetShown(give and state.page > 1)
  ui.next:SetShown(give and state.page < pages)
  setButtonText(ui.prev, L.glyphPrev)
  setButtonText(ui.next, L.glyphNext)
  ui.pageText:SetText((give and pages > 1) and string.format(L.wizPickPage, state.page, pages) or "")
  ui.titleLabel:SetShown(give)
  ui.titleLabel:SetText(L.shareTitleLabel)
  ui.titleEdit:SetShown(give)
  setButtonText(ui.make, L.shareMake)
  ui.make:SetShown(give)
  setEnabled(ui.make, not combat and #list > 0)
  ui.outLabel:SetShown(give)
  ui.outLabel:SetText(L.shareOutLabel)
  ui.outHint:SetText(give and L.shareOutHint or "")
  -- Seite "Einlesen"
  ui.takeIntro:SetText(give and "" or L.shareTakeIntro)
  setButtonText(ui.previewButton, L.sharePreview)
  ui.previewButton:SetShown(not give)
  setEnabled(ui.previewButton, not combat)
  local preview = state.preview
  local lines = (not give) and previewLines() or {}
  for index, fs in ipairs(ui.previewRows) do
    local line = lines[index]
    if line then
      fs:SetText(line.text) -- enthält Namen aus dem Text: Nutzerinhalt
      Theme.textColor(fs, line.role)
      fs:Show()
    else
      fs:SetText("")
      fs:Hide()
    end
  end
  if (not give) and preview then
    local summary = string.format(L.shareSummary, preview.new, preview.exists, preview.unknown)
    if state.parsed and state.parsed.tooMany then
      summary = summary .. " " .. string.format(L.shareTooMany, Share.MAX_GOALS)
    end
    ui.summary:SetText(summary)
    ui.more:SetText(#lines > PREVIEW_ROWS and string.format(L.shareMore, #lines - PREVIEW_ROWS) or "")
  else
    ui.summary:SetText("")
    ui.more:SetText("")
  end
  setButtonText(ui.apply, L.shareApply)
  ui.apply:SetShown(not give)
  setEnabled(ui.apply, not combat and preview ~= nil and preview.new > 0)
  ui.applyHint:SetText((not give) and (preview and (preview.new == 0 and L.shareApplyNothing or "") or L.shareApplyFirst) or "")
  -- das gemeinsame Textfeld sitzt je Seite an einer anderen Stelle
  ui.shareScroll:ClearAllPoints()
  ui.shareScroll:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", PAD, give and -420 or -162)
  ui.inLabel:SetShown(not give)
  ui.inLabel:SetText(L.shareInLabel)
  -- Meldung
  local text = messageText()
  ui.message:SetText(text)
  local isError = state.message and string.find(state.message.key, "^shareErr") or (state.message and state.message.key == "goalErrCombat")
  Theme.textColor(ui.message, isError and "error" or "doneText")
end
Window.render = render

---------------------------------------------------------------------------
-- Bauen
---------------------------------------------------------------------------

local function build()
  ui.editBoxes = {}
  local frame, _, win = Theme.newWindow("GoalHubShareWindow", UIParent, { head = true, title = true, close = true, alpha = 0.97, titleY = -12,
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
  ui.intro:SetHeight(32)
  pcall(ui.intro.SetWordWrap, ui.intro, true)
  pcall(ui.intro.SetMaxLines, ui.intro, 2)

  -- die zwei Seiten
  ui.modeGive = newButton(frame, 200, 24, function()
    state.mode = "give"
    state.message, state.parsed, state.preview = nil, nil, nil
    ui.share:SetText("")
    render()
  end)
  ui.modeGive:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -72)
  ui.modeTake = newButton(frame, 200, 24, function()
    state.mode = "take"
    state.message, state.parsed, state.preview = nil, nil, nil
    ui.share:SetText("")
    render()
  end)
  ui.modeTake:SetPoint("LEFT", ui.modeGive, "RIGHT", 6, 0)
  attachTip(ui.modeGive, function()
    return L.shareModeGiveWhy
  end)
  attachTip(ui.modeTake, function()
    return L.shareModeTakeWhy
  end)

  -- Weitergeben: die Auswahl
  ui.whichLabel = makeText(frame, "label")
  ui.whichLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -108)
  ui.whichLabel:SetWidth(CONTENT_W)
  ui.rows = {}
  for index = 1, ROWS do
    local holder = CreateFrame("Frame", nil, frame)
    holder:SetSize(CONTENT_W, 22)
    holder:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -128 - (index - 1) * 24)
    local row = { frame = holder }
    row.check = newCheck(holder, function()
      local item = row.item
      if item and not inCombat() then
        state.picked[item.uid] = not state.picked[item.uid]
        render()
      end
    end)
    row.check:SetPoint("LEFT", holder, "LEFT", 2, 0)
    row.label = makeText(holder, "line")
    row.label:SetPoint("LEFT", holder, "LEFT", 26, 0)
    row.label:SetWidth(CONTENT_W - 30)
    pcall(row.label.SetWordWrap, row.label, false)
    pcall(row.label.SetMaxLines, row.label, 1)
    holder:Hide()
    ui.rows[index] = row
  end
  ui.nothing = makeText(frame, "rowTitle")
  ui.nothing:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -132)
  ui.nothing:SetWidth(CONTENT_W)
  ui.nothing:SetHeight(60)
  pcall(ui.nothing.SetWordWrap, ui.nothing, true)
  Theme.textColor(ui.nothing, "hint")
  local pagerY = -128 - ROWS * 24 - 4
  ui.pickAll = newButton(frame, 100, 22, function()
    Window.pickAll(true)
    render()
  end, "small")
  ui.pickAll:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, pagerY)
  ui.pickNone = newButton(frame, 112, 22, function()
    Window.pickAll(false)
    render()
  end, "small")
  ui.pickNone:SetPoint("LEFT", ui.pickAll, "RIGHT", 6, 0)
  ui.next = newButton(frame, 100, 22, function()
    state.page = state.page + 1
    render()
  end, "small")
  ui.next:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, pagerY)
  ui.prev = newButton(frame, 100, 22, function()
    state.page = math.max(1, state.page - 1)
    render()
  end, "small")
  ui.prev:SetPoint("RIGHT", ui.next, "LEFT", -6, 0)
  ui.pageText = makeText(frame, "note")
  ui.pageText:SetPoint("RIGHT", ui.prev, "LEFT", -8, 0)
  ui.pageText:SetWidth(110)
  ui.pageText:SetJustifyH("RIGHT")

  ui.titleLabel = makeText(frame, "label")
  ui.titleLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, pagerY - 34)
  ui.titleLabel:SetWidth(130)
  ui.titleEdit = newEdit(frame, 300, 40, function(text, byUser)
    if byUser then
      state.title = text
    end
  end)
  ui.titleEdit:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 132, pagerY - 30)
  ui.editBoxes[#ui.editBoxes + 1] = ui.titleEdit
  ui.make = newButton(frame, 220, 24, function()
    local text = Window.make()
    if text then
      ui.share:SetText(text)
      Compat.callMethod(ui.share, "SetFocus")
      Compat.callMethod(ui.share, "HighlightText")
    end
    render()
  end, "primary")
  ui.make:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, pagerY - 62)
  attachTip(ui.make, function()
    return L.shareMakeWhy
  end)
  ui.outLabel = makeText(frame, "label")
  ui.outLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -400)
  ui.outLabel:SetWidth(CONTENT_W)

  -- das gemeinsame Textfeld (mehrzeilig in einem Scroll-Feld, wie im Ausrüstungsplaner)
  ui.inLabel = makeText(frame, "label")
  ui.inLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -142)
  ui.inLabel:SetWidth(CONTENT_W)
  ui.shareScroll = CreateFrame("ScrollFrame", nil, frame)
  ui.shareScroll:SetSize(CONTENT_W, 76)
  ui.shareScroll:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -420)
  ui.share = newEdit(ui.shareScroll, CONTENT_W, MAX_SHARE, function(_, byUser)
    if byUser and state.mode == "take" and (state.parsed or state.preview) then
      state.parsed, state.preview = nil, nil -- der Text hat sich geändert: die Vorschau gilt nicht mehr
      render()
    end
  end)
  ui.share:SetHeight(76)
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
  ui.outHint = makeText(frame, "note")
  ui.outHint:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -502)
  ui.outHint:SetWidth(CONTENT_W)
  ui.outHint:SetHeight(28)
  pcall(ui.outHint.SetWordWrap, ui.outHint, true)
  pcall(ui.outHint.SetMaxLines, ui.outHint, 2)

  -- Einlesen
  ui.takeIntro = makeText(frame, "note")
  ui.takeIntro:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -106)
  ui.takeIntro:SetWidth(CONTENT_W)
  ui.takeIntro:SetHeight(32)
  pcall(ui.takeIntro.SetWordWrap, ui.takeIntro, true)
  pcall(ui.takeIntro.SetMaxLines, ui.takeIntro, 2)
  ui.previewButton = newButton(frame, 200, 24, function()
    Window.previewText(ui.share:GetText())
    render()
  end, "normal")
  ui.previewButton:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -246)
  attachTip(ui.previewButton, function()
    return L.sharePreviewWhy
  end)
  ui.summary = makeText(frame, "rowTitle")
  ui.summary:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -278)
  ui.summary:SetWidth(CONTENT_W)
  ui.summary:SetHeight(34)
  pcall(ui.summary.SetWordWrap, ui.summary, true)
  pcall(ui.summary.SetMaxLines, ui.summary, 2)
  ui.previewRows = {}
  for index = 1, PREVIEW_ROWS do
    local fs = makeText(frame, "line")
    fs:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 6, -316 - (index - 1) * 16)
    fs:SetWidth(CONTENT_W - 6)
    fs:SetHeight(14)
    pcall(fs.SetWordWrap, fs, false)
    pcall(fs.SetMaxLines, fs, 1)
    fs:Hide()
    ui.previewRows[index] = fs
  end
  ui.more = makeText(frame, "note")
  ui.more:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 6, -316 - PREVIEW_ROWS * 16)
  ui.more:SetWidth(CONTENT_W - 6)
  ui.apply = newButton(frame, 220, 24, function()
    Window.apply()
    render()
  end, "primary")
  ui.apply:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -498)
  attachTip(ui.apply, function()
    return L.shareApplyWhy
  end)
  ui.applyHint = makeText(frame, "note")
  ui.applyHint:SetPoint("LEFT", ui.apply, "RIGHT", 10, 0)
  ui.applyHint:SetWidth(CONTENT_W - 232)

  ui.message = makeText(frame, "rowTitle")
  ui.message:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -538)
  ui.message:SetWidth(CONTENT_W)
  ui.message:SetHeight(32)
  pcall(ui.message.SetWordWrap, ui.message, true)
  pcall(ui.message.SetMaxLines, ui.message, 2)
  ui.close = newButton(frame, 130, 24, function()
    frame:Hide()
  end)
  ui.close:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 14)

  frame:SetScript("OnHide", function()
    Compat.callMethod(ui.share, "ClearFocus")
    Compat.callMethod(ui.titleEdit, "ClearFocus")
    kit.hideTip()
  end)
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "GoalHubShareWindow")
  end
  frame:Hide()
end

-- Öffnet das Fenster; mode "give" (Weitergeben) oder "take" (Einlesen). Im Kampf öffnet es nicht.
function Window.open(mode)
  if inCombat() then
    ns.print(L.restsInCombat)
    return false
  end
  if not ui.frame then
    build()
  end
  if mode == "give" or mode == "take" then
    state.mode = mode
  end
  if not ui.frame:IsShown() then
    -- neu geöffnet: alle Ziele gewählt, Name vorbelegt, Text und Vorschau leer
    Window.pickAll(true)
    state.page, state.message, state.parsed, state.preview = 1, nil, nil, nil
    state.title = L.shareDefaultTitle
    ui.titleEdit:SetText(state.title)
    ui.share:SetText("")
  end
  ui.frame:Show()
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

-- 0.15.1 (Vorführmodus): die gewählte Seite ("give" oder "take"), lesen und ohne Öffnen zurücksetzen
function Window.getMode()
  return state.mode
end

function Window.setMode(mode)
  if mode == "give" or mode == "take" then
    state.mode = mode
  end
end

function Window.isOpen()
  return ui.frame ~= nil and ui.frame:IsShown() == true
end

function Window.hide()
  if ui.frame then
    ui.frame:Hide()
  end
end

ns.addHook("language", function()
  if Window.isOpen() then
    render() -- ein vom Spieler getippter Name der Liste bleibt; nur die Texte des Fensters wechseln die Sprache
  end
end)

-- Im Kampf liest das Fenster nichts: es schließt bei Kampfbeginn
ns.addHook("combatStart", function()
  if Window.isOpen() then
    Window.hide()
  end
end)

-- Die Ziele haben sich geändert: die Auswahl zeigt den neuen Stand
if ns.Goals and ns.Goals.addListener then
  ns.Goals.addListener(function()
    if Window.isOpen() and not inCombat() then
      render()
    end
  end)
end

---------------------------------------------------------------------------
-- Wowhead-Link (0.15.0)
---------------------------------------------------------------------------

local LinkBox = {}
ns.LinkBox = LinkBox
local box = {}
LinkBox.ui = box
LinkBox.state = { kind = nil, id = nil, url = nil }

local function renderLink()
  if not (box.frame and box.frame:IsShown()) then
    return
  end
  box.title:SetText(L.linkTitle)
  box.hint:SetText(L.linkHint)
  box.unchecked:SetText(LinkBox.state.kind == "item" and "" or L.linkUnchecked) -- Gegenstands-Links sind geprüft, Quest- und Gegner-Links nicht
  setButtonText(box.close, L.shareClose)
end

local function buildLink()
  local frame, _, win = Theme.newWindow("GoalHubLinkBox", UIParent, { head = true, title = true, close = true, alpha = 0.98, titleY = -12,
    onClose = function()
      box.frame:Hide()
    end })
  box.frame, box.win, box.title = frame, win, win.title
  frame:SetSize(440, 200)
  frame:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
  pcall(frame.SetFrameStrata, frame, "FULLSCREEN_DIALOG")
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
  box.edit = newEdit(frame, 408, 300, function(text, byUser)
    -- Der Link ist nur zum Kopieren da: ändert jemand ihn, kommt der Link wieder
    if byUser and LinkBox.state.url and text ~= LinkBox.state.url then
      box.edit:SetText(LinkBox.state.url)
      Compat.callMethod(box.edit, "HighlightText")
    end
  end)
  box.edit:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -44)
  box.hint = makeText(frame, "note")
  box.hint:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -76)
  box.hint:SetWidth(408)
  box.hint:SetHeight(44)
  pcall(box.hint.SetWordWrap, box.hint, true)
  pcall(box.hint.SetMaxLines, box.hint, 3)
  box.unchecked = makeText(frame, "note")
  box.unchecked:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -122)
  box.unchecked:SetWidth(408)
  box.unchecked:SetHeight(32)
  pcall(box.unchecked.SetWordWrap, box.unchecked, true)
  pcall(box.unchecked.SetMaxLines, box.unchecked, 2)
  Theme.textColor(box.unchecked, "dim")
  box.close = newButton(frame, 120, 24, function()
    frame:Hide()
  end)
  box.close:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -16, 14)
  frame:SetScript("OnHide", function()
    Compat.callMethod(box.edit, "ClearFocus")
  end)
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "GoalHubLinkBox")
  end
  frame:Hide()
end

-- Zeigt den Wowhead-Link zu einem Gegenstand, einer Quest oder einem Gegner (kind "item", "quest", "npc") markiert zum Kopieren.
-- Liefert true, oder false, wenn es keinen Link gibt (unbekannte Art oder Nummer) oder gerade Kampf ist.
function LinkBox.open(kind, id)
  if ns.inCombat() then
    ns.print(L.restsInCombat)
    return false
  end
  local url = ns.Bridges.wowheadUrl(kind, id)
  if not url then
    return false
  end
  if not box.frame then
    buildLink()
  end
  LinkBox.state.kind, LinkBox.state.id, LinkBox.state.url = kind, id, url
  box.frame:Show()
  box.edit:SetText(url)
  Compat.callMethod(box.edit, "SetFocus")
  Compat.callMethod(box.edit, "HighlightText")
  renderLink()
  return true
end

function LinkBox.isOpen()
  return box.frame ~= nil and box.frame:IsShown() == true
end

-- 0.15.1 (Vorführmodus)
function LinkBox.hide()
  if box.frame then
    box.frame:Hide()
  end
end

ns.addHook("language", function()
  if LinkBox.isOpen() then
    renderLink()
  end
end)

ns.addHook("combatStart", function()
  if LinkBox.isOpen() then
    box.frame:Hide()
  end
end)
