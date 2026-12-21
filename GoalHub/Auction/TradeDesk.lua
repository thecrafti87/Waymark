local ADDON, ns = ...
local L, kit, Theme, Scan = ns.L, ns.Hub.kit, ns.Theme, ns.Scan
local fmt, money = string.format, Theme.moneyText
local Desk, ui = {}, { tabs = {}, rows = {}, options = {}, inputs = {} }
ns.TradeDesk, Desk.ui = Desk, ui
local tabs = {"deals", "undercuts", "alerts", "sales", "farm"}
local W, H, ROWS = 754, 586, 6
local tab, page, direction = "deals", 1, "down"
local report, data, message
local draw, refresh

local function shown()
  return ui.frame and ui.frame:IsShown() and not ns.inCombat()
end

-- Schwellen und die vor dem Scan gesperrten Posten gehören zum Charakter
-- und Markt. Bei gleicher Scanzeit bleibt die Vergleichsbasis unverändert.
local function profile(write)
  if ns.inCombat() or not ns.db or (write and ns.dbReadOnly) then return end
  local rec = ns.db.chars[ns.charKey()]
  if not rec then return end
  local key = ns.Prices.marketKey()
  if key:find("?",1,true) then return end
  if not rec.trade and write then rec.trade = {} end
  if rec.trade and not rec.trade[key] and write then rec.trade[key] = { targets = {} } end
  return rec.trade and rec.trade[key]
end

local function settings()
  return profile(false) or { targets = {} }
end

function Desk.target(id, mode, price)
  local p = profile(true)
  if not p then return false, L.petCliffReadOnly end
  if type(id) ~= "number" or id < 1 or id > 99999999 or id ~= math.floor(id) or
    (mode and ((mode ~= "up" and mode ~= "down") or not price or price < 1 or not ns.MarketWatch.comparable(id))) then
    return false, L.tdInvalid
  end
  p.targets[id] = mode and { direction = mode, price = price } or nil
  if p.hit then p.hit[id] = nil end
  return true
end

function Desk.evaluate(notify)
  if ns.inCombat() or not ns.db then return end
  local p = settings()
  local status = ns.Prices.status()
  local same = status and status.scanned == p.scanned
  local previous = same and (p.previous or {}) or p.protected
  local result = ns.MarketWatch.evaluate(p.targets, ns.Sell.list(), previous,
    { discount = p.discount or 50, alertsOnly = notify and not shown(), minSaving = p.minSaving or 1000 })
  if result.status == "ok" then
    local saved = profile(true)
    if saved then
      if not same then
        saved.previous, saved.scanned = previous, result.scanned
        saved.protected = result.protected
      end
      if notify and saved.notified ~= result.scanned then
        local hits, first, n = {}, nil, 0
        for _, row in ipairs(result.alerts) do
          hits[row.id] = true
          if not (saved.hit and saved.hit[row.id]) then
            n, first = n + 1, first or row
          end
        end
        saved.hit, saved.notified = hits, result.scanned
        if n > 0 then
          local d = ns.Compat.itemDetails(first.id)
          ns.print(fmt(L.tdHit, n, d and d.name or tostring(first.id), money(first.price)))
        end
        if #result.recovered > 0 then ns.print(fmt(L.tdRecovered, #result.recovered)) end
      end
    end
  end
  report = result
  return result
end

local function alarmList()
  local rows, hit = {}, {}
  for _, r in ipairs(report.recovered) do rows[#rows+1] = r end
  for _, r in ipairs(report.alerts) do hit[r.id] = true end
  local rest = {}
  for id, t in pairs(settings().targets) do
    local e = ns.Prices.fresh(id)
    rest[#rest+1] = { id = id, direction = t.direction, target = t.price, hit = hit[id],
      price = report.status == "ok" and e and e.seen == report.scanned and e.price or nil }
  end
  table.sort(rest, function(a,b)
    if a.hit ~= b.hit then return a.hit == true end
    return a.id < b.id
  end)
  for _, r in ipairs(rest) do rows[#rows+1] = r end
  return rows
end

local function sales()
  local rows = ns.Ledger.list()
  table.sort(rows, function(a,b)
    local x,y = a.streak or 0, b.streak or 0
    if x ~= y then return x > y end
    if a.sold ~= b.sold then return a.sold > b.sold end
    return tostring(a.id) < tostring(b.id)
  end)
  return rows
end

local function describe(r)
  if tab == "farm" then
    return r.name, fmt(L.tdFarmRate, money(r.perHour), money(r.cashHour)),
      fmt(L.tdBasis, r.runs, math.floor(r.seconds/60), r.weighted, r.top or "–")
  end
  local d = type(r.id) == "number" and ns.Compat.itemDetails(r.id)
  local name = (d and d.name) or r.name or ("#" .. r.id)
  local price = r.price and money(r.price) or "–"
  local line, note
  if tab == "deals" then
    line = fmt(L.tdDiscount, r.discountPct, price, money(r.reference))
    note = fmt(L.tdSpread, r.days, money(r.saving))
  elseif tab == "undercuts" then
    line = fmt(L.tdLower, price, money(r.ownPrice))
    note = fmt(L.tdDifference, money(r.difference))
  elseif tab == "alerts" and r.direction then
    line = fmt(L.tdTarget, r.direction == "up" and L.tdUp or L.tdDown, money(r.target), price)
    note = r.hit and L.tdReached or L.tdWaiting
  elseif tab == "alerts" then
    line, note = fmt(L.tdBack, r.count, price), L.tdBackNote
  else
    line = fmt(L.tdResults, r.sold, r.returned, r.lastPrice and money(r.lastPrice) or "–")
    note = (r.streak or 0) >= 3 and fmt(L.tdSlow, r.streak) or fmt(L.tdIncome, r.net and money(r.net) or "–")
  end
  return name, line, note, d and d.link
end

local function choose(newTab)
  local reuse = report and report.status=="ok" and report.ownedStatus~="skipped"
    and (tab=="deals" or tab=="undercuts" or tab=="alerts") and newTab=="alerts"
    and time()-report.scanned<=3600
  tab, page, message = newTab, 1, nil
  refresh(reuse)
end

local function edit(row)
  if not row then return end
  local t = settings().targets[row.id]
  direction = t and t.direction or (tab == "deals" and "down" or "up")
  ui.id:SetText(tostring(row.id))
  ui.price:SetText(ns.AmmoBuyer.formatMoney(t and t.price or row.price or row.lastPrice or 0))
  choose("alerts")
  ui.price:SetFocus()
  ui.price:HighlightText()
end

local function save()
  local text = ui.id:GetText()
  local id = tonumber(text:match("item:(%d+)") or text:match("^%s*(%d+)%s*$"))
  local ok, why = Desk.target(id, direction, ns.AmmoBuyer.parseMoney(ui.price:GetText()))
  message = ok and L.tdSaved or why
  if ok then page = 1 end
  refresh()
end

local function build()
  local f, _, win = Theme.newWindow("GoalHubTradeDesk", UIParent, {sheet=true, head=true, title=true, close=true,
    alpha=0.98, titleY=-12, onClose=function() ui.frame:Hide() end})
  ui.frame, ui.title = f, win.title
  f:SetSize(W,H)
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  f:SetFrameStrata("DIALOG")
  f:SetMovable(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) self:StartMoving() end)
  f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
  if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames,"GoalHubTradeDesk") end
  local function at(v,x,y,group)
    v:SetPoint("TOPLEFT",f,"TOPLEFT",x,-y)
    if group then group[#group+1]=v end
    return v
  end
  local function label(x,y,w,h,role,group)
    local v = at(kit.makeText(f,role or "note"),x,y,group)
    v:SetWidth(w)
    v:SetHeight(h)
    v:SetWordWrap(h > 22)
    v:SetMaxLines(h > 22 and 2 or 1)
    return v
  end
  local function btn(x,y,w,fn,group,kind)
    return at(kit.newButton(f,w,24,function() if not ns.inCombat() then fn() end end,kind or "normal"),x,y,group)
  end
  for i,key in ipairs(tabs) do
    ui.tabs[i] = btn(16+(i-1)*145,40,141,function() choose(key) end,nil,"tab")
  end
  ui.intro = label(18,70,718,36,"intro")
  ui.filter = label(18,113,144,20,"label",ui.options)
  ui.discount = btn(164,111,76,function()
    local p = profile(true)
    if not p then message = L.petCliffReadOnly else
      p.discount = ({[30]=50,[50]=70,[70]=90,[90]=30})[p.discount or 50]
      page, message = 1, nil
    end
    refresh()
  end,ui.options)
  ui.profit = label(252,113,224,20,"label",ui.options)
  ui.min = at(kit.newEdit(f,112,18),478,111,ui.options)
  ui.apply = btn(598,111,136,function()
    local p, amount = profile(true), ns.AmmoBuyer.parseMoney(ui.min:GetText())
    if not p then message = L.petCliffReadOnly
    elseif not amount then message = L.tdInvalid
    else p.minSaving, page, message = amount, 1, L.tdSaved end
    refresh()
  end,ui.options)
  ui.idLabel = label(18,113,144,20,"label",ui.inputs)
  ui.id = at(kit.newEdit(f,136,255),164,111,ui.inputs)
  ui.direction = btn(308,111,136,function()
    direction = direction == "up" and "down" or "up"
    draw()
  end,ui.inputs)
  ui.price = at(kit.newEdit(f,136,18),452,111,ui.inputs)
  ui.save = btn(598,111,136,save,ui.inputs,"primary")
  ui.summary = label(18,108,718,32,"line")
  ui.coach = btn(544,111,190,function()
    Desk.hide()
    ns.FarmCoachView.open()
  end,nil,"primary")
  kit.attachTip(ui.coach,function() return {L.fcTitle,L.fcSpotSummary} end)
  ui.status = label(18,142,718,20,"note")
  ui.empty = label(46,262,662,44,"line")
  for i=1,ROWS do
    local row, y = {}, 170+(i-1)*54
    ui.rows[i] = row
    row.name = label(18,y,241,20,"rowTitle")
    row.value = label(266,y,467,20,"line")
    row.note = label(18,y+22,464,20)
    row.edit = btn(490,y+21,118,function() edit(row.entry) end)
    row.remove = btn(616,y+21,118,function()
      local ok, why = Desk.target(row.entry.id)
      message = ok and L.tdRemoved or why
      refresh()
    end)
    row.copy = btn(616,y+21,118,function()
      ui.copy:SetText(row.full)
      ui.copy:Show()
      ui.copy:SetFocus()
      ui.copy:HighlightText()
      ui.foot:SetText(L.tdCopyHelp)
    end)
    kit.attachTip(row.edit,function() return {row.full or "",L.tdWatch},row.link end)
  end
  ui.prev = btn(16,499,52,function() page=page-1 draw() end)
  ui.pager = label(80,502,175,20,"label")
  ui.next = btn(256,499,52,function() page=page+1 draw() end)
  ui.refresh = btn(316,499,120,function() message=nil refresh() end)
  ui.scan = btn(444,499,140,function()
    if not Scan.isRunning() then Scan.start() end
    draw()
  end)
  ui.sell = btn(592,499,144,function() f:Hide() ns.SellWindow.open() end,nil,"primary")
  ui.foot = label(18,534,718,36)
  ui.copy = at(kit.newEdit(f,270,180),464,537)
  ui.copy:Hide()
  f:SetScript("OnHide",function()
    kit.hideTip()
    for _, box in ipairs({ui.id,ui.price,ui.min,ui.copy}) do box:ClearFocus() end
  end)
  f:Hide()
end

draw = function()
  if not shown() then return end
  local cfg = settings()
  local pages = math.max(1,math.ceil(#data/ROWS))
  page = math.max(1,math.min(page,pages))
  local text = kit.setButtonText
  ui.title:SetText(L.tradeDesk)
  local titles = {L.tdDeals,L.tdUnder,L.tdAlerts,L.tdSales,L.tdFarm}
  for i,key in ipairs(tabs) do
    text(ui.tabs[i],titles[i])
    kit.markSelected(ui.tabs[i],key==tab)
  end
  local intros = {deals=L.tdDealsWhy,undercuts=L.tdUnderWhy,alerts=L.tdAlertsWhy,sales=L.tdSalesWhy,farm=L.tdFarmWhy}
  ui.intro:SetText(intros[tab])
  ui.copy:Hide()
  for _,v in ipairs(ui.options) do v:SetShown(tab=="deals") end
  for _,v in ipairs(ui.inputs) do v:SetShown(tab=="alerts") end
  ui.summary:SetShown(tab~="deals" and tab~="alerts")
  ui.summary:SetWidth(tab=="farm" and 518 or 718)
  text(ui.coach,L.fcOpen)
  ui.coach:SetShown(tab=="farm")
  ui.filter:SetText(L.tdMinDiscount)
  text(ui.discount,(cfg.discount or 50).."%")
  ui.profit:SetText(L.tdMinSaving)
  text(ui.apply,L.tdApply)
  ui.idLabel:SetText(L.tdItem)
  text(ui.direction,direction=="up" and L.tdUp or L.tdDown)
  text(ui.save,L.tdWatch)
  local scan = report and report.status=="ok"
  local status = scan and fmt(L.tdScanAge,math.floor(report.ageSeconds/60)) or L.tdScanAgain
  local empty = L.tdEmpty
  local foot = L.tdCaution
  if tab=="sales" then
    local sold, back = 0,0
    for _,r in ipairs(data) do sold,back=sold+r.sold,back+r.returned end
    ui.summary:SetText(fmt(L.tdSummary,sold,back))
    status, empty, foot = L.tdMailbox, L.tdMailbox, L.tdLimits
  elseif tab=="farm" then
    ui.summary:SetText(data[1] and fmt(L.tdBest,data[1].name,money(math.floor(data[1].perHour/2))) or "")
    status, empty, foot = L.tdEst, L.tdStart, L.tdEstimate
  elseif tab=="alerts" then
    empty,foot=L.tdAdd,L.tdPriceHelp
  else
    if not scan then empty=L.tdScanAgain end
    if tab=="undercuts" then
      ui.summary:SetText(fmt(L.tdOwned,report.ownedCount or 0))
      if report.ownedStatus~="ok" then foot=L.tdLoad end
      if scan and #data==0 and report.ownedStatus~="ok" then empty=L.tdLoad end
    elseif scan and #data==0 then empty=L.tdHistory end
    if scan then status=status.."   ·   "..fmt(L.tdCount,#data,report.totals[tab]) end
  end
  ui.status:SetText(message or (Scan.isRunning() and Scan.progressText()) or status)
  ui.empty:SetText(#data==0 and empty or "")
  ui.foot:SetText(foot)
  for i,row in ipairs(ui.rows) do
    local r = data[(page-1)*ROWS+i]
    row.entry = r
    row.name:SetShown(r~=nil)
    row.value:SetShown(r~=nil)
    row.note:SetShown(r~=nil)
    local editable = r and type(r.id)=="number" and ns.MarketWatch.comparable(r.id)
    row.edit:SetShown(editable or false)
    local removable = r and tab=="alerts" and r.direction~=nil
    row.remove:SetShown(removable or false)
    row.copy:SetShown(r~=nil and tab~="farm" and not removable)
    if r then
      local name,line,note,link = describe(r)
      row.full,row.link = name,link
      row.name:SetText(name)
      row.value:SetText((r.hit or (r.discountPct or 0)>=70) and Theme.coloredText(line,"accent",row.value) or line)
      row.note:SetWidth(tab=="farm" and 710 or 464)
      row.note:SetText(note)
      text(row.edit,L.tdWatch)
      text(row.remove,L.tdRemove)
      text(row.copy,L.tdCopy)
    end
  end
  text(ui.prev,L.glyphPrev)
  text(ui.next,L.glyphNext)
  ui.prev:SetEnabled(page>1)
  ui.next:SetEnabled(page<pages)
  ui.pager:SetText(fmt(L.wizPickPage,page,pages))
  text(ui.refresh,L.tdRefresh)
  text(ui.scan,L.goldBtnScan)
  ui.scan:SetEnabled(not Scan.isRunning())
  text(ui.sell,L.sellTitle)
end

refresh = function(reuse)
  if not shown() then return end
  if tab=="farm" then data=ns.Advisor.rank()
  elseif tab=="sales" then data=sales()
  else
    if not reuse or not report then Desk.evaluate(false) end
    data = tab=="alerts" and alarmList() or report[tab]
  end
  draw()
end

function Desk.open()
  if ns.inCombat() or not ns.db then return end
  if ns.SellWindow.isOpen() then ns.SellWindow.hide() end
  if not ui.frame then build() end
  ui.frame:SetScale(math.max(0.35,math.min(1,((UIParent:GetHeight() or 768)-32)/H,((UIParent:GetWidth() or 1024)-32)/W)))
  ui.min:SetText(ns.AmmoBuyer.formatMoney(settings().minSaving or 1000))
  ui.frame:Show()
  choose("deals")
end

function Desk.hide()
  if ui.frame then ui.frame:Hide() end
end

local wasRunning = false
Scan.addListener(function()
  local running = Scan.isRunning()
  if wasRunning and not running and shown() then draw() end
  wasRunning = running
end)

function Desk.afterScan()
  if ns.inCombat() then ns.afterCombat(Desk.afterScan) return end
  message=nil
  Desk.evaluate(true)
  refresh(true)
end

ns.addHook("combatStart",Desk.hide)
ns.addHook("language",draw)
ns.addHook("itemInfo", function()
  if shown() and tab ~= "farm" then ns.schedule("deskNames",0.3,draw) end
end)
ns.addHook("mailUpdated",function()
  if shown() and tab=="sales" then ns.schedule("deskMail",0.3,refresh) end
end)
local events = CreateFrame("Frame")
pcall(events.RegisterEvent, events, "OWNED_AUCTIONS_UPDATED")
events:SetScript("OnEvent",function()
  if shown() and tab=="undercuts" then ns.schedule("deskOwned",0.5,refresh) end
end)

