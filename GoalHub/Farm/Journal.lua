local ADDON, ns = ...

-- Laufende und pausierte Runde im Feldbuch. Es gibt keine zweite Buchführung:
-- Farm.stats bleibt die Quelle für Beute, Verkäufe und die aktive Zeit.
local Book, Theme, Farm, Page, Hub, L = ns.Fieldbook, ns.Theme, ns.Farm, ns.FarmPage, ns.Hub, ns.L
local kit, controls = Hub.kit, Page.controls
local at, label, icon, box, button, write, text = Book.at, Book.label, Book.icon, Book.box, Book.button, Book.write, Book.text
local Journal = {}
ns.FarmJournal = Journal
local ui = { rows = {}, list = {}, sort = "value" }
Journal.ui = ui
local ROWS = 6

local function money(copper, signed, gold)
  local sign = copper < 0 and "-" or ((signed and copper > 0) and "+" or "")
  local value = math.abs(copper)
  local unit, key = 10000, "moneyGold"
  if not gold and value < 10000 then
    unit, key = 100, "moneySilver"
    if value < 100 then unit, key = 1, "moneyCopper" end
  end
  local digits = math.floor(value / unit * 100 + 0.5)
  local number = tostring(math.floor(digits / 100))
  if digits % 100 ~= 0 or gold then
    number = number .. (ns.lang == "en" and "." or ",") .. string.format("%02d", digits % 100)
  end
  return sign .. string.format(L[key], number)
end

Journal.money = money

function Journal.rateText(rate)
  return rate and string.format(L.fbPerHour, money(rate, false, true)) or L.fbWaitRate
end

-- Ein einzelner seltener Fund darf als Vergleich aus der Stundenrate herausgerechnet
-- werden. Keine Änderung an der Sitzung, am Inventar oder am gespeicherten Preis.
local compare = {}
local function outlier(stats)
  if compare.items == stats.items then return compare.rare end
  local rare
  for _, item in ipairs(stats.items) do
    if (item.quality or 0) >= 3 and item.net > 0 and item.unit > 0 and not item.pending
      and item.unit * 4 >= stats.lootValue and (not rare or item.unit > rare.unit) then
      rare = item
    end
  end
  compare.items, compare.rare = stats.items, rare
  return rare
end

function Journal.summary(session)
  local stats = Farm.stats(session)
  local rare = outlier(stats)
  if compare.session ~= session or not rare or compare.id ~= rare.id then
    compare.session, compare.id, compare.exclude = session, rare and rare.id, false
  end
  -- In der Live-Ansicht wird der Geldbeutel immer nach Ausgaben gezeigt.
  -- Die bisherige Option für die Auswertung unter Gold bleibt unangetastet.
  local cash = stats.coins + stats.vendor - stats.spent
  local total = cash + stats.lootValue
  local factor = stats.seconds >= 60 and 3600 / stats.seconds or nil
  local rate = factor and total * factor
  local without = factor and rare and (total - rare.unit) * factor
  return { seconds = stats.seconds, stats = stats, cash = cash, total = total, rare = rare,
    rate = (compare.exclude and without) or rate, normal = rate, without = without, excluded = compare.exclude }
end

local function toggleRare()
  if not ui.session or Farm.current() ~= ui.session then return end
  local sum = Journal.summary(ui.session)
  if sum.without then
    compare.exclude = not compare.exclude
    Hub.refresh()
    ns.FarmTiny.refreshNow()
  end
end

local function tipRate(s)
  if not s or ns.inCombat() then return end
  local t = Journal.summary(s)
  local a = t.stats
  local lines = { L.fbAfter, L.fbCalculation, L.farmTileCoins .. "  " .. ns.formatMoney(a.coins),
    L.farmTileVendor .. "  " .. ns.formatMoney(a.vendor), string.format(L.farmSpentCounted, ns.formatMoney(a.spent)),
    L.farmTileLoot .. "  " .. ns.formatMoney(a.lootValue), L.farmTileItemsHour .. "  " .. (a.itemsPerHour or L.farmDash) }
  if t.excluded then
    lines[#lines + 1] = L.fbCompareWhy
    lines[#lines + 1] = string.format(L.fbWith, t.rare.name or ("#" .. t.rare.id), Journal.rateText(t.normal))
  end
  return lines
end

local function hit(parent, x, y, w, h, content)
  local target = at(CreateFrame("Frame", nil, parent), parent, x, y, w, h)
  target:EnableMouse(true)
  kit.attachTip(target, function()
    if not ns.inCombat() then return content() end
  end)
  return target
end

-- Die Balken haben in beiden Größen dieselbe Zeitachse. Unbekannt ist kein leerer Vorrat.
local function meter(panel, x, y, w, small)
  local m = { small = small, width = w - 2 }
  local h, pos = small and 38 or 55, small and 25 or 40
  m.frame = Book.panel(panel, x, y, w, h)
  local dim = small and 19 or 27
  m.icon = icon(m.frame, nil, 0, small and 1 or 5, dim, dim)
  m.name = label(m.frame, dim + 6, 0, w - dim - 103, small and 22 or 36, small and 13 or 14, "text", false, not small)
  m.time = label(m.frame, w-95, 0, 95, small and 22 or 36, small and 15 or 17, "mint", true)
  m.track = box(m.frame, 0, pos, w, 8, "frameInner", nil, -7)
  box(m.frame, 1, pos+1, w-2, 6, "barBg", nil, -6)
  m.fill = box(m.frame, 1, pos+1, 1, 6, "mint", nil, -5)
  for j = 1, 11 do
    local tick = box(m.frame, math.floor(w*j/12), pos+1, 1, 6, "barBg")
    tick:SetAlpha(j == 6 and 0.95 or 0.65)
  end
  hit(m.frame, 0, 0, w, h, function()
    if m.data then return {m.data.label, m.data.value, L.fbScale, L.farmSupplyWait} end
  end)
  return m
end

local function supplyView(m, tile)
  m.data = tile
  m.frame:SetShown(tile ~= nil)
  if not tile then return end
  local sec = tile.seconds
  local caption = tile.value
  if sec and sec > 0 then
    caption = sec < 60 and L.farmUnderMinute or string.format(L.fbMinutes, math.floor(sec / 60))
  end
  m.icon:SetTexture(Theme.MEDIA .. (tile.kind == "bags" and "zeichen-bag" or "zeichen-arrows"))
  write(m.name, tile.label, 11)
  write(m.time, caption, 11)
  local role = not sec and "muted" or ((tile.first or sec < 600) and "amber" or "mint")
  Theme.textColor(m.time, role)
  m.fill:SetShown(sec ~= nil and sec > 0)
  m.fill:SetWidth(math.max(1, math.floor(m.width * math.min(1, (sec or 0) / 3600))))
  Theme.fill(m.fill, role)
end

local function drawSupplies(session)
  local tiles = ns.FarmSupplies.tiles(session)
  local first, learning
  for j, m in ipairs(ui.meters) do
    local tile = tiles[j]
    supplyView(m, tile)
    if tile and tile.first then first = tile end
    if tile and tile.learning then learning = true end
  end
  local paused = session.state == "paused"
  ui.receipt:SetShown(paused)
  if paused then
    local stats = Farm.stats(session)
    local captions = { L.fbIncome, L.fbSell, L.fbCost, L.fbItems }
    local values = { money(stats.coins), money(stats.vendor), money(stats.spent), ns.formatNumber(stats.itemCount) }
    for i, line in ipairs(ui.lines) do
      write(line.name, captions[i], 11)
      write(line.value, values[i], 11)
    end
  end
  ui.scale:SetShown(#tiles > 0)
  ui.limit:SetShown(first ~= nil)
  local hint = nil
  if paused then
    hint = session.pausedBy == "logout" and L.farmPausedLogout or L.fbPaused
  elseif not tiles[1] then
    hint = L.fbSupplyNone
  elseif learning and not first then
    hint = L.farmSupplyWait
  elseif first then
    hint = first.kind == "bags" and L.fbBagsFirst or L.fbAmmoFirst
  end
  ui.warning:SetText(hint or "")
  ui.warning:ClearAllPoints()
  ui.warning:SetPoint("TOPLEFT", ui.supplies, "TOPLEFT", first and 37 or 16, #tiles == 0 and -66 or -186)
  Theme.textColor(ui.warning, first and "amber" or "muted")
  local v = ui.vendorEntry
  local map = v and v.action ~= nil
  ui.store:SetShown(map)
  ui.map:SetShown(map)
  ui.vendor:SetShown(map)
  ui.route:SetShown(map)
  ui.missing:SetShown(not map)
  if map then
    write(ui.vendor, v.title, 11)
    ui.route:SetText(v.where or "")
    text(ui.map, v.actionText)
    ui.map:SetEnabled(not v.actionDisabled)
  else
    ui.missing:SetText(v and (v.text or v.where or v.title) or "")
  end
  ui.rule:SetShown(v ~= nil)
end

local function buildSupplies(parent)
  local f = Book.panel(parent, 624, 169, 316, 353)
  ui.supplies = f
  box(f, 0, 0, 316, 353, "pine", "pineLight", -7)
  Theme.ring(f, f, "BORDER", 1, "frameGold", 1, 0.65)
  ui.receipt = Book.panel(f, 16, 132, 284, 160)
  ui.lines = {}
  for i = 1, 4 do
    local y = (i-1)*38
    box(ui.receipt, 0, y, 284, 1, "rowLine")
    ui.lines[i] = { name = label(ui.receipt, 0, y+5, 162, 28, 14, "text"),
      value = label(ui.receipt, 169, y+5, 115, 28, 15, "coin", true, false, true) }
  end
  ui.supplyTitle = label(f, 16, 10, 248, 25, 20, "coin")
  ui.supplyHelp = label(f, 16, 37, 284, 18, 12, "muted")
  icon(f, "zeichen-info", 281, 15, 16, 16)
  ui.supplyInfo = hit(f, 270, 7, 37, 33, function()
    if ui.session and ui.session.state == "paused" then return tipRate(ui.session) end
    return {L.fbSupplies, L.farmSupplyWait, L.fbScale}
  end)
  ui.meters = {meter(f,16,61,284),meter(f,16,116,284)}
  ui.scale = label(f, 16, 164, 284, 18, 11, "muted")
  ui.scale:SetJustifyH("CENTER")
  ui.limit = icon(f, "zeichen-alert", 16, 194, 16, 16)
  ui.warning = label(f, 37, 186, 263, 36, 12.5, "amber", false, true)
  ui.rule = box(f, 16, 228, 284, 1, "rowLine")
  ui.store = icon(f, "markt", 15, 242, 38, 38)
  ui.vendor = label(f, 62, 233, 239, 34, 13, "text", false, true)
  ui.route = label(f, 62, 267, 239, 34, 12, "muted", false, true)
  ui.missing = label(f, 16, 239, 284, 89, 14, "text", false, true)
  ui.map = button(f, 16, 307, 284, 30, function()
    local v = ui.vendorEntry
    if v and v.action and not v.actionDisabled then v.action() end
  end, "normal", function()
    local v = ui.vendorEntry
    if v then return {v.title, v.where, v.actionTip} end
  end)
  kit.markSelected(ui.map, true)
end

local quality = {
  [0] = {0.33,0.31,0.28}, [1] = {0.19,0.13,0.08}, [2] = {0.13,0.37,0.10},
  [3] = {0.08,0.26,0.55}, [4] = {0.46,0.12,0.57}, [5] = {0.59,0.21,0.03}
}
local function rowAt(parent, index)
  local r = {}
  local f = at(CreateFrame("Button", nil, parent), parent, 16, 89 + (index-1)*34, 583, 34)
  r.frame = f
  f:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  f:SetScript("OnClick", function(_, key)
    if not ns.inCombat() and r.entry and r.entry.item then Page.onClick(r.entry, key) end
  end)
  kit.attachTip(f, function()
    if r.entry and not ns.inCombat() then return Page.tooltip(r.entry) end
  end)
  r.hover = box(f, 0, 0, 583, 33, "hover")
  r.hover:Hide()
  f:HookScript("OnEnter", function() r.hover:Show() end)
  f:HookScript("OnLeave", function() r.hover:Hide() end)
  box(f, 0, 33, 583, 1, "rowLine")
  r.icon = icon(f, nil, 2, 4, 25, 25)
  r.rim = Theme.ring(f, r.icon, "OVERLAY", 1, "sheetEdge", 1)
  r.name = label(f, 37, 0, 249, 33, 14, "text")
  r.count = label(f, 287, 0, 63, 33, 14, "text", true)
  r.source = label(f, 357, 0, 117, 33, 12.5, "muted", true)
  r.value = label(f, 480, 0, 102, 33, 13.5, "tealInk", true, false, true)
  return r
end

local function drawRow(r, e)
  r.entry = e
  r.frame:SetShown(e ~= nil)
  if not e then return end
  local item = e.item or e.other
  r.icon:SetTexture(item.icon or "Interface\\Icons\\INV_Misc_Bag_07")
  local color = quality[item.quality] or quality[1]
  r.name:SetTextColor(color[1], color[2], color[3])
  write(r.name, e.item and (item.name or ("#" .. item.id)) or string.format(L.farmOtherTitle, item.count), 11)
  r.count:SetText(ns.formatNumber(item.count))
  local src = e.item and Page.sourceWord(item) or L.farmDash
  if item.pending or item.src == "none" then src = L.fbPriceOpen end
  write(r.source, src, 11)
  local unknown = item.pending or (item.value == 0 and (item.src == "none" or item.src == nil))
  write(r.value, unknown and L.farmDash or money(item.value), 11)
end

function Journal.maxOffset()
  return math.max(0, #ui.list - ROWS)
end

function Journal.renderRows(offset)
  for i, row in ipairs(ui.rows) do drawRow(row, ui.list[i + offset]) end
  local scrollable = #ui.list > ROWS
  ui.up:SetShown(scrollable)
  ui.down:SetShown(scrollable)
  ui.up:SetEnabled(offset > 0)
  ui.down:SetEnabled(offset < Journal.maxOffset())
  ui.range:SetShown(scrollable)
  ui.range:SetText(string.format(L.fbRange, offset+1, math.min(offset+ROWS,#ui.list), #ui.list))
  return math.min(ROWS, #ui.list)
end

local function sortBy(field)
  ui.sort = field
  Hub.refresh()
  Hub.scrollTo(0)
end

local function filter(q)
  return function()
    controls.quality(q)
    Hub.scrollTo(0)
  end
end

local function buildList(parent)
  local paper = Book.panel(parent, 0, 169, 622, 353, "paper")
  ns.Skin.sheet(paper, paper, 0, 0, 0, 0)
  ui.loot = label(paper, 16, 6, 119, 30, 20, "paperInk")
  ui.count = label(paper, 136, 8, 177, 24, 12, "muted")
  ui.range = label(paper, 302, 8, 80, 24, 12, "muted", true)
  ui.up = button(paper, 390, 9, 23, 22, function() Hub.scrollBy(-ROWS) end)
  ui.down = button(paper, 416, 9, 23, 22, function() Hub.scrollBy(ROWS) end)
  text(ui.up, Theme.PREV or "<")
  text(ui.down, Theme.NEXT or ">")
  ui.byValue = button(paper, 450, 8, 72, 24, function() sortBy("value") end)
  ui.byCount = button(paper, 523, 8, 79, 24, function() sortBy("count") end)
  ui.quality = {}
  for i, q in ipairs({0,2,3}) do
    ui.quality[i] = button(paper, 16 + (i-1)*74, 40, 72, 21, filter(q), "quiet", function() return L.farmTipQuality end)
  end
  ui.grey = button(paper, 243, 40, 150, 21, function()
    local set = Farm.settings()
    set.hideGrey = not set.hideGrey
    Hub.refresh()
    Hub.scrollTo(0)
  end, "quiet", function() return L.farmTipGrey end)
  ui.price = button(paper, 402, 40, 200, 21, controls.recalc, "quiet", function() return L.farmRecalcWhy end)
  ui.headItem = label(paper, 16, 66, 255, 20, 12, "muted")
  ui.headCount = label(paper, 280, 66, 86, 20, 12, "muted", true)
  ui.headSource = label(paper, 375, 66, 115, 20, 12, "muted", true)
  ui.headValue = label(paper, 492, 66, 106, 20, 12, "muted", true)
  box(paper, 16, 87, 583, 1, "rowLine")
  for i = 1, ROWS do ui.rows[i] = rowAt(paper, i) end
  ui.empty = label(paper, 40, 120, 539, 112, 16, "muted", false, true)
  ui.empty:SetJustifyH("CENTER")
  ui.star = icon(paper, "zeichen-star", 17, 308, 23, 23)
  ui.comparison = label(paper, 48, 299, 369, 43, 13, "muted", false, true)
  ui.compare = button(paper, 427, 306, 175, 28, toggleRare, "quiet", function()
    local sum = Journal.summary(ui.session)
    if sum.rare then return {sum.rare.name or ("#" .. sum.rare.id), L.fbCompareWhy, L.fbCalculation} end
  end)
end

local function listContent(entries, stats)
  local list, vendor = {}, nil
  for _, e in ipairs(entries) do
    if e.kind == "loot" then
      list[#list+1] = e
    elseif e.farmSupply then
      vendor = e
    end
  end
  if ui.sort == "count" then
    table.sort(list, function(a,b)
      local x, y = a.item or a.other, b.item or b.other
      if x.count ~= y.count then return x.count > y.count end
      if x.value ~= y.value then return x.value > y.value end
      return (x.id or 0) < (y.id or 0)
    end)
  end
  ui.list, ui.vendorEntry = list, vendor
  local set = Farm.settings()
  ui.loot:SetText(L.farmLootHeading)
  local qty = 0
  for _, e in ipairs(list) do qty = qty + (e.item or e.other).count end
  write(ui.count, string.format(L.fbCount, qty, #list), 11)
  text(ui.byValue, L.farmWinColValue)
  text(ui.byCount, L.fbQty)
  kit.markSelected(ui.byValue, ui.sort == "value")
  kit.markSelected(ui.byCount, ui.sort == "count")
  for i,q in ipairs({0,2,3}) do
    text(ui.quality[i], ({L.farmQAll, L.farmQGreen, L.farmQBlue})[i])
    kit.markSelected(ui.quality[i], (set.quality or 0) == q)
  end
  text(ui.grey, L.farmHideGrey)
  kit.markSelected(ui.grey, set.hideGrey)
  text(ui.price, L.farmBtnRecalc)
  ui.headItem:SetText(L.farmTileItems)
  ui.headCount:SetText(L.fbQty)
  ui.headSource:SetText(L.fbSource)
  ui.headValue:SetText(L.fbTotal)
  ui.empty:SetText(#stats.items > 0 and L.farmLootFiltered or L.farmLootEmpty)
  ui.empty:SetShown(#list == 0)
end

local function openMini()
  local s, tiny = Farm.settings(), ns.FarmTiny
  s.tiny, s.tinyCollapsed = true, false
  tiny.ui.dismissedId, tiny.ui.details = nil, false
  tiny.refreshNow()
  if tiny.ui.frame and tiny.ui.frame:IsShown() then Hub.ui.frame:Hide() end
end

local function build()
  local f = Book.panel(Hub.ui.frame, 10, 68, 940, 522)
  ui.frame = f
  box(f, 0, 0, 940, 120, "pine", nil, -7)
  ui.land = icon(f, nil, 434, 0, 506, 120, "BACKGROUND")
  ui.headline = label(f, 20, 10, 267, 22, 14, "coin", false, false, true)
  ui.rate = label(f, 19, 32, 267, 48, 34, "coin")
  ui.estimate = label(f, 21, 83, 264, 29, 13, "muted", false, true)
  box(f, 287, 19, 1, 84, "rowLine")
  ui.sums = {}
  for i=1,3 do
    local y = 12 + (i-1)*32
    ui.sums[i] = {caption = label(f,308,y,140,28,14,"text"),
      value = label(f,450,y,130,28,i == 3 and 18 or 16, i == 3 and "coin" or "text",true)}
  end
  box(f, 307, 74, 273, 1, "rowLine")
  ui.rateInfo = hit(f, 14, 8, 574, 103, function() return tipRate(ui.session) end)
  -- Der Tipp bleibt auch in der laufenden und pausierten Runde im Blick.
  ui.advice = ns.FarmCoachView.banner(f)
  ui.pin = icon(f, "zeichen-pin", 0, 0, 17, 17)
  ui.zone = label(f, 635, 60, 284, 32, 21, "text", true)
  ui.name = label(f, 614, 91, 305, 20, 14, "text", true)
  box(f,0,120,940,48,"surfaceBottom","pineLight",-7)
  box(f,0,120,940,1,"frameGold")
  ui.status = label(f,15,128,64,32,14,"farmRun")
  ui.clock = label(f,83,128,77,32,15,"text",false,false,true)
  ui.main = button(f,165,130,88,28,controls.main,"quiet",function()
    return ui.session.state == "paused" and L.farmTipResume or L.farmTipPause
  end)
  ui.finish = button(f,260,130,95,28,controls.finish,"primary",function() return L.farmTipEnd end)
  ui.notice = label(f,369,124,274,40,12.5,"amber",false,true)
  hit(f,365,122,282,44,function() return ui.notes end)
  ui.options = button(f,650,130,120,28,Page.openSettings)
  ui.tiny = button(f,777,130,149,28,openMini,"normal",function() return L.fbSmallWhy end)
  buildList(f)
  buildSupplies(f)
end

local function messages(session, stats)
  local notes = {}
  if session.state == "running" and Farm.lootBlocked() then notes[#notes+1] = L.farmLootBlocked end
  if stats.unread > 0 then notes[#notes+1] = string.format(L.farmUnread, stats.unread) end
  local missing = Page.missing()
  if #missing > 0 then notes[#notes+1] = string.format(L.farmMissing, table.concat(missing,", ")) end
  local tip = session.state == "running" and Farm.activeTip()
  if tip then notes[#notes+1] = string.format(L.farmTipLine, tip) end
  notes[#notes+1] = string.format(L.farmSpentCounted, ns.formatMoney(stats.spent))
  ui.notes = notes
  ui.notice:SetText(notes[1])
  Theme.textColor(ui.notice, #notes > 1 and "amber" or "muted")
end

local function updateNumbers(t)
  write(ui.rate, Journal.rateText(t.rate), 17)
  ui.clock:SetText(Farm.clockHMS(t.seconds))
  local show = t.without ~= nil
  ui.star:SetShown(show)
  ui.compare:SetShown(show)
  ui.comparison:SetWidth(show and 369 or 540)
  ui.comparison:ClearAllPoints()
  ui.comparison:SetPoint("TOPLEFT", ui.comparison:GetParent(), "TOPLEFT", show and 48 or 16, -299)
  if show then
    local name = t.rare.name or ("#" .. t.rare.id)
    ui.comparison:SetText(string.format(t.excluded and L.fbWith or L.fbWithout, name,
      Journal.rateText(t.excluded and t.normal or t.without)))
    text(ui.compare, t.excluded and L.fbInclude or L.fbExclude)
    kit.markSelected(ui.compare, t.excluded)
  else
    ui.comparison:SetText(L.farmTipLootMenu)
  end
  ui.estimate:SetText(t.excluded and L.fbCompared or L.fbEstimate)
end

function Journal.tick()
  if ns.inCombat() or not ui.frame or not ui.frame:IsShown() or not ui.session then return end
  if Farm.current() ~= ui.session then Hub.refresh() return end
  updateNumbers(Journal.summary(ui.session))
end

function Journal.refresh(tab, entries, name)
  local s, current
  if tab == "farm" and Page.state.scope ~= "all" then s, current = Page.viewed() end
  if not s or not current then
    if ui.frame then ui.frame:Hide() end
    ui.session, ui.vendorEntry, ui.list = nil, nil, {}
    return false
  end
  if not ui.frame then build() end
  ui.frame:Show()
  ui.session = s
  local t = Journal.summary(s)
  ns.FarmCoachView.updateBanner()
  Book.landscape(ui.land, ns.Compat.bestMap(), false)
  write(ui.zone, s.zcur or s.zone or ns.Compat.zoneName() or L.farmZoneUnknown, 14)
  ui.pin:ClearAllPoints()
  ui.pin:SetPoint("RIGHT", ui.zone, "RIGHT", -math.min(284,Theme.textWidth(ui.zone, 0))-6, 0)
  write(ui.name, name, 12)
  ui.headline:SetText(L.fbAfter)
  for i, caption in ipairs({L.fbWallet, L.farmTileLoot, L.fbRound}) do
    write(ui.sums[i].caption, caption, 11)
    write(ui.sums[i].value, money(({t.cash, t.stats.lootValue, t.total})[i], i == 1), 12)
  end
  Theme.textColor(ui.sums[1].value, t.cash < 0 and "error" or "mint")
  local paused = s.state == "paused"
  write(ui.status, paused and L.farmStatePause or L.farmStateRun, 11)
  Theme.textColor(ui.status, paused and "farmPause" or "farmRun")
  text(ui.main, paused and L.farmBtnResume or L.farmBtnPause)
  text(ui.finish, L.farmBtnEnd)
  text(ui.options, L.farmBtnSettings)
  text(ui.tiny, L.fbSmall)
  write(ui.supplyTitle, paused and L.fbRound or L.fbSupplies, 15)
  ui.supplyHelp:SetText(paused and L.farmStatePause or L.fbSupplyHelp)
  ui.scale:SetText(L.fbScale)
  listContent(entries, t.stats)
  messages(s,t.stats)
  drawSupplies(s)
  updateNumbers(t)
  return true
end

-- Dieselbe Runde im verschiebbaren Fenster. Die ausführliche Ansicht behält
-- Gebiete, Verlauf, Stopp und die Rückfrage beim Zurücksetzen.
local function compactBuild(tiny)
  local m = {}
  tiny.compact = m
  local f = Book.panel(tiny.frame, 6, 32, 326, 202)
  m.frame = f
  m.zone = label(tiny.frame, 35, 3, 224, 25, 16, "coin")
  m.rate = label(f,10,5,205,36,26,"coin")
  m.clock = label(f,218,5,98,20,14,"text",true,false,true)
  m.status = label(f,220,25,96,18,13,"farmRun",true)
  m.caption = label(f,11,45,304,20,13,"muted")
  hit(f,7,3,308,64,function() return tipRate(tiny.session) end)
  m.meters = {meter(f,11,72,304,true),meter(f,11,110,304,true)}
  m.note = label(f,11,71,304,65,13,"muted",false,true)
  m.pause = button(f,10,157,92,30,function()
    local current = Farm.current()
    if current and current == tiny.session then
      if current.state == "paused" then Farm.resume() else Farm.pause() end
      ns.FarmTiny.refreshNow()
      Hub.refresh()
    end
  end, "quiet", function() return tiny.session.state == "paused" and L.farmTipResume or L.farmTipPause end)
  m.more = button(f,107,157,102,30,function()
    tiny.details = true
    ns.FarmTiny.refreshNow()
  end, "quiet", function() return L.fbMoreWhy end)
  m.large = button(f,214,157,102,30,function()
    Page.state.viewId, Page.state.scope = nil, "this"
    Hub.openTab("farm")
    if Hub.ui.frame and Hub.ui.frame:IsShown() then ns.FarmTiny.dismiss() end
  end,"normal",function() return L.farmTipWinOpen end)
  kit.markSelected(m.large, true)
  m.back = button(tiny.frame,157,6,86,20,function()
    tiny.details = false
    ns.FarmTiny.refreshNow()
  end)
end

function Journal.miniClock(tiny)
  local m = tiny.compact
  if not m or not m.frame:IsShown() or ns.inCombat() or not tiny.session then return end
  local t = Journal.summary(tiny.session)
  write(m.rate, Journal.rateText(t.rate), 14)
  m.clock:SetText(Farm.clockHMS(t.seconds))
  local line = string.format(L.fbMini, money(t.cash, true))
  write(m.caption, t.excluded and string.format(L.fbMiniWithout, money(t.cash, true)) or line, 11)
end

function Journal.mini(tiny, folded)
  if not tiny.compact then
    if ns.inCombat() then return false end
    compactBuild(tiny)
  end
  local m, s = tiny.compact, tiny.session
  local live = s and (s.state == "running" or s.state == "paused")
  local show = live and not folded and not tiny.details
  m.frame:SetShown(show == true)
  m.zone:SetShown(show == true)
  m.back:SetShown(live and not show and not folded or false)
  text(m.back, L.fbCompact)
  if not show then return false end
  tiny.body:Hide()
  tiny.parts.title:Hide()
  tiny.frame:SetSize(338,235)
  if ns.inCombat() then return true end
  write(m.zone, s.zcur or s.zone or L.farmZoneUnknown, 12)
  local paused = s.state == "paused"
  m.status:SetText(paused and L.farmStatePause or L.farmStateRun)
  Theme.textColor(m.status, paused and "farmPause" or "farmRun")
  local tiles = ns.FarmSupplies.tiles(s)
  for i, meterView in ipairs(m.meters) do supplyView(meterView, tiles[i]) end
  m.note:SetShown(#tiles == 0)
  m.note:SetText(paused and L.fbPaused or L.fbSupplyNone)
  text(m.pause, paused and L.farmBtnResume or L.farmBtnPause)
  text(m.more, L.fbMore)
  text(m.large, L.fbLarge)
  Journal.miniClock(tiny)
  return true
end
