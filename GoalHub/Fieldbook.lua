local ADDON, ns = ...

-- Gemeinsame Zeichenmittel für das Feldbuch. Alle Maße sind Punkte der Oberfläche.
-- Inhalte nutzen dieselben Datensätze und Aktionen wie die bisherigen Seiten.
local Theme, Compat, L, Hub, Farm = ns.Theme, ns.Compat, ns.L, ns.Hub, ns.Farm
local kit = Hub.kit
local Book = {}
ns.Fieldbook = Book

function Book.at(region, parent, x, y, w, h)
  region:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
  region:SetSize(w, h)
  return region
end

function Book.panel(parent, x, y, w, h, surface)
  local p = Book.at(CreateFrame("Frame", nil, parent), parent, x, y, w, h)
  p.goalhubSurface = surface or "leather"
  return p
end

function Book.box(parent, x, y, w, h, role, top, depth)
  local t = Book.at(parent:CreateTexture(nil, "BACKGROUND", nil, depth or -3), parent, x, y, w, h)
  if top then
    Theme.gradient(t, "VERTICAL", role, top)
  else
    Theme.fill(t, role)
  end
  return t
end

function Book.icon(parent, name, x, y, w, h, layer)
  local t = Book.at(parent:CreateTexture(nil, layer or "ARTWORK"), parent, x, y, w, h)
  if name then t:SetTexture(Theme.MEDIA .. name) end
  return t
end

-- Die fest gesetzten Schriften folgen nicht automatisch ihrem FontObject.
local fieldFonts = {}
local function setSize(fs, size)
  if fs.fieldSize == size and fs.fieldLang == ns.lang then return end
  local files = Theme.fontCandidates(fs.fieldFont)
  for i, path in ipairs(files) do
    local ok, worked = pcall(fs.SetFont, fs, path, size, "")
    if ok and worked ~= false and (i == #files or worked) then
      fs.fieldSize, fs.fieldLang = size, ns.lang
      fieldFonts[fs] = true
      return
    end
  end
end

ns.addHook("language", function()
  if ns.inCombat() then return end
  for fs in pairs(fieldFonts) do setSize(fs, fs.fieldSize) end
end)

function Book.label(parent, x, y, w, h, size, role, right, wrap, serif)
  local fs = Book.at(Theme.text(parent, "note"), parent, x, y, w, h)
  fs.fieldFont = (serif or size > 15) and "Fonts\\FRIZQT__.TTF" or "Fonts\\ARIALN.TTF"
  fs.fieldBase = size
  setSize(fs, size)
  fs:SetJustifyH(right and "RIGHT" or "LEFT")
  fs:SetJustifyV("MIDDLE")
  pcall(fs.SetWordWrap, fs, wrap == true)
  pcall(fs.SetMaxLines, fs, wrap and math.max(2, math.floor(h / size)) or 1)
  Theme.textColor(fs, role or "text")
  return fs
end

-- Volle Namen im Hinweis lassen. Textgrößen bleiben auch bei langen Übersetzungen lesbar.
function Book.write(fs, text, minimum)
  fs:SetText(text or "")
  if minimum then
    local size = fs.fieldBase
    setSize(fs, size)
    while size > minimum and Theme.textWidth(fs, 0) > fs:GetWidth() do
      size = math.max(minimum, size - 1)
      setSize(fs, size)
    end
  end
end

function Book.button(parent, x, y, w, h, click, kind, tip)
  local b = Theme.button(parent, w, h, function()
    if not ns.inCombat() then ns.safe("fieldbook:click", click) end
  end, kind or "quiet")
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
  if tip then
    kit.attachTip(b, function()
      if not ns.inCombat() then return tip() end
    end)
  end
  return b
end

function Book.text(b, text)
  local fs = b.goalhubLabel
  if fs and b:GetHeight() >= 26 and b:GetWidth() >= 88 then
    fs.fieldFont, fs.fieldBase = "Fonts\\FRIZQT__.TTF", 12
    Book.write(fs, text, 11)
  else
    kit.setButtonText(b, text or "")
  end
end

-- Illustrationen, keine Karte. Das Motiv ist unabhängig von der Sprache.
local dry = { [1411] = true, [1413] = true, [1418] = true, [1427] = true, [1428] = true,
  [1441] = true, [1443] = true, [1446] = true, [1451] = true, [1454] = true }
function Book.landscape(tex, map, side)
  local motif = (dry[map] and "savanne" or "wald") .. (side and "-seite" or "")
  if tex.fieldMotif ~= motif then
    tex:SetTexture(Theme.MEDIA .. motif)
    tex.fieldMotif = motif
  end
end

function Book.character()
  local rec = ns.db and ns.db.chars[ns.charKey() or ""]
  return rec and rec.name or "", Compat.playerLevel() or (rec and rec.level), rec and rec.class
end

local side = {}
Book.ui = side
local function goFarm()
  ns.FarmPage.state.viewId, ns.FarmPage.state.scope = nil, "this"
  Hub.setTab("farm")
end

local function build()
  local main = Hub.ui.frame
  side.level = Book.label(main, 784, 11, 94, 29, 13, "coin", true, true)
  side.version = Book.label(main, 784, 40, 94, 17, 11, "muted", true)
  local f = Book.panel(main, 10, 69, 306, 521)
  side.frame = f
  Book.box(f, 0, 0, 306, 521, "pine", "pineLight", -7)
  side.scene = Book.icon(f, nil, 1, 1, 304, 166, "BACKGROUND")
  Theme.ring(f, f, "BORDER", 1, "frameGold", 1, 0.6)
  side.place = Book.label(f, 16, 128, 274, 32, 21, "coin")
  side.name = Book.label(f, 16, 161, 274, 21, 14, "text")
  Book.box(f, 16, 195, 274, 1, "rowLine")
  side.topic = Book.label(f, 16, 205, 274, 24, 16, "coin")
  side.detail = Book.label(f, 16, 231, 274, 36, 14, "text", false, true)
  side.sub = Book.label(f, 16, 269, 274, 30, 13, "muted", false, true)
  Book.box(f, 16, 312, 274, 1, "rowLine")
  Book.icon(f, "raute-an", 146, 305, 14, 14)
  side.run = Book.label(f, 16, 326, 175, 21, 14, "coin", false, false, true)
  side.time = Book.label(f, 195, 326, 95, 21, 14, "mint", true)
  side.rate = Book.label(f, 16, 351, 274, 35, 24, "coin")
  side.hint = Book.label(f, 16, 388, 274, 34, 13, "muted", false, true)
  side.open = Book.button(f, 16, 434, 274, 32, function()
    if side.tab == "farm" and not Farm.current() then
      Hub.setTab("gold")
    else
      goFarm()
    end
  end)
  side.action = Book.button(f, 16, 473, 274, 32, function()
    if side.tab == "today" then
      ns.SupplyWindow.open(nil, { blank = true })
    elseif side.tab == "farm" or side.tab == "gold" then
      ns.FarmPage.openSettings()
    else
      Hub.setTab("stock")
    end
  end)
end

function Book.tick()
  if not side.frame or not side.frame:IsShown() or ns.inCombat() then return end
  local current = Farm.current()
  if current ~= side.session or (current and current.state ~= side.sessionState) then
    Hub.refresh()
    return
  end
  if current then
    local stats = ns.FarmJournal.summary(current)
    side.time:SetText(Farm.clockHMS(stats.seconds))
    Book.write(side.rate, ns.FarmJournal.rateText(stats.rate), 16)
    side.hint:SetText(stats.excluded and L.fbCompared or L.fbLiveNet)
  end
end

local function writeSidebar(tab, entries, name)
  local current = Farm.current()
  side.tab = tab
  side.session, side.sessionState = current, current and current.state
  Book.landscape(side.scene, Compat.bestMap(), true)
  Book.write(side.place, Compat.zoneName() or (current and current.zcur) or L.farmZoneUnknown, 14)
  Book.write(side.name, name, 12)
  local free = Compat.freeBagSlots()
  local bags = free and string.format(L.farmSpaceFree, free) or ""
  local summary, detail, note
  if tab == "today" then
    local unfinished = 0
    for _, e in ipairs(ns.Goals.list()) do
      if e.result and not e.result.done then unfinished = unfinished + 1 end
    end
    summary = L.fbDay
    detail = string.format(L.fbOpenGoals, unfinished)
    note = bags
  elseif tab == "treasures" then
    local count = 0
    for _, e in ipairs(entries) do
      if e.kind == "find" then count = count + 1 end
    end
    summary, detail, note = L.tabTreasures, string.format(L.fbTreasures, count), bags
  elseif tab == "gold" then
    summary, detail = L.fbMarket, ns.GoldPage.statusLine()
    note = string.format(L.fbSessions, #Farm.list())
  else
    summary, detail, note = L.fbPrep, bags, ns.GoldPage.statusLine()
  end
  Book.write(side.topic, summary, 13)
  side.detail:SetText(detail)
  side.sub:SetText(note)
  side.run:SetText(current and (current.state == "paused" and L.farmStatePause or L.farmStateRun) or L.tabFarm)
  if current then
    Book.tick()
  else
    side.time:SetText("")
    Book.write(side.rate, L.fbNoSession, 15)
    side.hint:SetText(tab == "farm" and L.fbReview or L.fbStartHelp)
  end
  Book.text(side.open, current and L.fbToSession or (tab == "farm" and L.fbToGold or L.fbToFarm))
  Book.text(side.action, tab == "today" and L.supNewTitle or (tab == "treasures" and L.bookCharTitle or L.farmSetHeading))
end

function Book.refresh(tab, entries)
  if ns.inCombat() then return false end
  if not side.frame then build() end
  local ui = Hub.ui
  local name, level, token = Book.character()
  Book.write(side.level, string.format(L.bookLevelClass, tostring(level or "?"), Hub.className(token)), 11)
  side.version:SetText(string.format(L.hubVersion, ns.version))
  ui.version:Hide()
  local stock = tab == "stock"
  local hadStock = ui.leftPage:IsShown()
  local active = ns.FarmJournal.refresh(tab, entries, name)
  ui.sheet:SetShown(not active)
  for _, w in ipairs({ui.leftTitle, ui.leftHelp, ui.leftDivider, ui.leftPage}) do w:SetShown(stock) end
  if ns.CharacterPage and stock ~= hadStock then
    if stock then ns.CharacterPage.onShow() else ns.CharacterPage.onHide() end
  end
  side.frame:SetShown(not stock and not active)
  if side.frame:IsShown() then writeSidebar(tab, entries, name) end
  return active
end
