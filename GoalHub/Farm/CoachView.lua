local ADDON, ns = ...
-- Ein eigener Bogen im Reiter Farmen. Die kurze Entscheidung steht bereits
-- in der normalen Ansicht; erst der Vergleich öffnet diese Detailansicht.
local Book, Theme, Hub, L, C = ns.Fieldbook, ns.Theme, ns.Hub, ns.L, ns.Compat
local Coach, Journey, Market, Farm = ns.FarmCoach, ns.Journey, ns.FarmMarket, ns.Farm
local money, text, write, button = ns.FarmJournal.money, Book.text, Book.write, Book.button
local fmt, max, min = string.format, math.max, math.min
local ui = { rows = {}, choices = {}, panels = {}, tabs = {}, edits = {} }
local View = { ui = ui }
ns.FarmCoachView = View
local paint, switch, journey, prices, selectEntry
local CREDIT = "Data by Umbral Market"
local WEBSITE = "https://umbralmarket.com/forever"
local SIZE = 3

local titles = { over="fcOver", stay="fcStay", switch="fcSwitch", target="fcTarget", test="fcTest",
  sell="fcSell", ammo="fcAmmo", new="fcNew", measure="fcMeasure", far="fcFar",
  locate="fcLocate", weak="fcWeak" }
local reasons = { over="fcOverWhy", sell="fcSellWhy", ammo="fcAmmoWhy", new="fcNewWhy", measure="fcMeasureWhy",
  far="fcFarWhy", locate="fcLocateWhy", weak="fcWeakWhy" }
local confidence = { low="fcLow", medium="fcMid", high="fcHigh" }
local sources = { ledger="fcPaid", scan="fcAuction", own="fcUser", public="fcPublic", vendor="fcVendor" }

local function short(row)
  return row.sub or row.name or row.zone
end

local function duration(seconds)
  if seconds < 60 then return L.farmUnderMinute end
  if seconds % 60 == 0 then return fmt(L.fcMinute, seconds/60) end
  return Farm.clockHMS(seconds)
end

-- Leere, unklare und knappe Zustände haben jeweils einen nächsten Schritt.
function View.summary(plan)
  local best, what = plan.best, plan.decision
  if reasons[what] then return L[titles[what]], L[reasons[what]] end
  local name, amount = short(best.row), money(best.net)
  local title = fmt(L[titles[what]], name)
  if what == "stay" then
    local nextTrip = plan.nextSwitch
    if nextTrip and not nextTrip.uncertain and nextTrip.breakEven <= Coach.MAX and nextTrip.breakEven > plan.minutes then
      return title, fmt(L.fcStayBreak, amount, short(nextTrip.row), nextTrip.breakEven)
    end
    return title, fmt(L.fcStayWhy, amount, plan.minutes)
  elseif what == "target" then
    return title, fmt(L.fcTargetWhy, amount)
  end
  return title, fmt(L.fcAhead, amount, money(best.delta), what == "test" and L.fcProbe or "")
end

local function mainTip()
  if not ui.summary then return {L.fcTitle, L.fcPeriod} end
  return { L.fcTitle, ui.summary, ui.why, L.fcPeriod, L.fcOpen }
end

local function recommendation(plan)
  local name, why = View.summary(plan)
  ui.summary, ui.why = name, why
  return name, why
end

function View.entry(entries)
  if ns.inCombat() then return end
  local p = Coach.current()
  local name, why = recommendation(p)
  entries[#entries+1] = {
    kind = "gold", icon = "Interface\\Icons\\INV_Misc_Coin_01", coach = true,
    title = fmt(L.fcQuick,fmt(L.fcMinute,p.minutes).." · "..name), where = why, reason = "", cardSub = why,
    action = View.open, actionText = L.fcOpen, actionTip = L.fcPeriod, tip = mainTip(),
  }
end

function View.banner(parent)
  ui.banner = button(parent, 602, 8, 320, 28, View.open, "normal", mainTip)
  Book.box(parent,603,36,318,22,"pine",nil,2):SetAlpha(.91)
  ui.advice = Book.label(parent, 607, 37, 307, 21, 14, "coin", true)
  return ui.banner
end

function View.updateBanner()
  if ns.inCombat() or not ui.banner then return end
  local p = Coach.current()
  local name = recommendation(p)
  text(ui.banner, fmt(L.fcQuick, name))
  local live = Journey.pending()
  local line = live and fmt(L.fcTimerTo,live.name)
  if not line and p.best and not reasons[p.decision] then
    line = fmt(L.fcNetTime, p.minutes) .. "  ≈ " .. money(p.best.net)
    if p.best.delta and p.best.delta > 0 then line = line .. "  (+" .. money(p.best.delta) .. ")" end
    if p.best.uncertain then line = line .. " · " .. L.fcLow end
  end
  write(ui.advice, line or L.fcOpen, 11)
end

local function wash(f, x, y, w, h, key, top, depth)
  local t = Book.at(f:CreateTexture(nil, "BACKGROUND", nil, depth or -3), f, x,y,w,h)
  Theme.coachTint(t,key,top)
  return t
end

local function label(f,x,y,w,h,size,ink,right,wrap,serif)
  local fs = Book.label(f,x,y,w,h,size,"text",right,wrap,serif)
  Theme.coachText(fs,ink or "white")
  if (ink=="ink" or ink=="dim" or ink=="rust") and fs.SetShadowOffset then fs:SetShadowOffset(0,0) end
  return fs
end

local function enable(b, ok)
  C.callMethod(b,"SetEnabled",not not ok)
end

local function panel(id, paper)
  local f = Book.panel(ui.frame,0,139,940,316,paper and "paper" or "leather")
  ui.panels[id] = f
  f:Hide()
  return f
end

local function section(f,x,y,icon,key)
  Book.icon(f,icon,x,y,21,21)
  local fs = label(f,x+28,y,400,22,16,"honey")
  write(fs,L[key],13)
  return fs
end

local function edit(f,x,y,w,limit,enter)
  local b = Theme.edit(f,w)
  b:SetPoint("TOPLEFT",f,"TOPLEFT",x,-y)
  b:SetHeight(26)
  b:SetAutoFocus(false)
  C.callMethod(b,"SetMaxLetters",limit)
  b:SetScript("OnEscapePressed",function() b:ClearFocus() end)
  b:SetScript("OnEnterPressed",function()
    b:ClearFocus()
    if not ns.inCombat() and enter then ns.safe("coach:edit",enter) end
  end)
  ui.edits[#ui.edits+1] = b
  return b
end

local function selectAll(box)
  box:SetFocus()
  box:HighlightText()
end

local function unFocus()
  for _, b in ipairs(ui.edits) do b:ClearFocus() end
end

local function number(box)
  local value = C.str(box:GetText())
  if value and value:match("^%d%d?%d?$") then return tonumber(value) end
end

local function goBack()
  if ui.mode == "trip" or ui.mode == "details" then switch("list",true)
  else View.hide() end
end

local function planMinutes(n)
  if not Coach.setMinutes(n) then
    write(ui.explain,L.fcMinHelp,12)
    selectAll(ui.minutes)
    return
  end
  ui.minutes:ClearFocus()
  ui.page = 1
  if ui.mode=="details" or ui.mode=="trip" then switch("list") else paint() end
  Hub.refresh()
end

local function actionFor(p)
  if p.decision == "sell" or p.decision == "ammo" then return p.decision end
  return Farm.current() and "return" or "start"
end

local function main()
  if ns.inCombat() or not ui.plan then return end
  -- Ein Beutefund kann die Taschen auch zwischen zwei Zeichentakten füllen.
  -- Nie eine andere als die beschriftete Aktion mit diesem Klick ausführen.
  Coach.refreshSupply()
  local p = Coach.current()
  if not p or actionFor(p) ~= ui.intent then paint() return end
  local decision = p.decision
  View.hide()
  if decision == "sell" then
    Hub.openTab("treasures")
  elseif decision == "ammo" then
    Hub.openTab("stock")
    for index,entry in ipairs(Hub.entries()) do
      if entry.ammo and entry.kind=="heading" then
        Hub.scrollTo(index-1)
        break
      end
    end
  elseif not Farm.current() then
    ns.FarmPage.controls.start()
  else
    ns.FarmPage.state.viewId, ns.FarmPage.state.scope = nil, "this"
    Hub.refresh()
  end
end

local function buildFrame()
  local parent = Hub.ui.frame
  local f = Book.panel(parent,10,68,940,522)
  ui.frame = f
  f:Hide()
  if not Theme.refined() then
    f:ClearAllPoints()
    f:SetPoint("CENTER",parent,"CENTER",0,0)
    local scale = min(1, (parent:GetWidth()-14)/940, (parent:GetHeight()-30)/522)
    C.callMethod(f,"SetScale",max(.5,scale))
  end
  f:EnableMouse(true)
  C.callMethod(f,"SetFrameLevel",(parent:GetFrameLevel() or 0)+32)
  C.callMethod(f,"EnableMouseWheel",true)
  f:SetScript("OnMouseWheel",function(_,d)
    if not ns.inCombat() then View.turn(d>0 and -1 or 1) end
  end)
  wash(f,0,0,940,522,"forest","green",-7)
  wash(f,0,0,940,91,"dark","green",-6)
  ui.land = Book.icon(f,nil,485,0,455,91,"BACKGROUND")
  Book.icon(f,"zeichen-farm",17,12,22,22)
  ui.title = label(f,45,11,490,22,14,"honey",false,false,true)
  ui.verdict = label(f,17,32,552,32,23,"white")
  ui.explain = label(f,18,60,568,29,13,"soft",false,true)
  ui.available = label(f,605,8,312,24,14,"white",false,false,true)
  for i, n in ipairs({15,30,60}) do
    ui.choices[n]=button(f,604+(i-1)*60,37,55,28,function() planMinutes(n) end,"quiet")
  end
  ui.minutes = edit(f,789,38,53,4,function() planMinutes(number(ui.minutes)) end)
  ui.apply = button(f,849,37,75,28,function() planMinutes(number(ui.minutes)) end,"normal",function() return {L.fcMinHelp} end)
  ui.minutesHint = label(f,604,67,320,19,12,"soft")
  wash(f,0,91,940,48,"forest","green")
  wash(f,0,91,940,1,"gold")
  ui.tabs.list = button(f,16,101,149,28,function() switch("list") end)
  ui.tabs.ideas = button(f,172,101,151,28,function() switch("ideas") end,"quiet",function() return {L.fcExplore,L.fcFirstTest} end)
  ui.tabs.market = button(f,330,101,152,28,function() switch("market") end,"quiet",function() return {L.fcImport,L.fcPublicHint} end)
  ui.localNet = label(f,493,100,263,30,14,"mint",true)
  ui.back = button(f,768,101,156,28,goBack,"normal")
  wash(f,0,454,940,68,"forest","dark")
  wash(f,0,454,940,1,"line")
  ui.foot = label(f,18,458,477,31,14,"white",false,true)
  ui.source = label(f,18,491,478,21,12,"soft")
  ui.stop = button(f,508,472,201,30,function() Journey.cancel() paint() end,"normal")
  ui.timer = button(f,508,472,201,30,function()
    Coach.countdown()
    if ui.mode=="details" or ui.mode=="trip" then switch("list") else paint() end
    Hub.refresh()
  end,"normal",function() return {L.fcTicker,L.fcTickWhy} end)
  ui.action = button(f,722,472,201,30,main,"primary")
  Theme.ring(f,f,"BORDER",1,"frameGold",1,.86)
end

local function selected(r)
  return r.item and (r.idea and r.item or r.item.row)
end

local function setPin(r)
  local place = selected(r)
  if not place or not ns.Waypoint.spotState(place).enabled then return end
  -- Ein vorhandener fremder Punkt hat Vorrang. Die normale Rückfrage bleibt
  -- vor dem Hub und darf nicht hinter dem Vergleich liegen.
  local labelText = r.idea and (place.name .. " · " .. place.item) or place.name
  if ns.Waypoint.needsConfirm() and not ns.Waypoint.isOwn({kind="spot",id=place.key}) then View.hide() end
  ns.Waypoint.toggleSpot(place,labelText)
  if ui.frame:IsShown() then paint() end
end

local function buildList()
  local f = panel("list",true)
  ui.panels.ideas = f
  wash(f,0,0,940,316,"paper","cream",-7)
  ui.column1 = label(f,48,1,242,28,13,"dim",false,false,true)
  ui.column2 = label(f,303,1,158,28,13,"dim",false,false,true)
  ui.column3 = label(f,466,1,155,28,13,"dim",true,false,true)
  ui.blank = label(f,120,88,700,95,18,"ink",false,true)
  for i=1,SIZE do
    local y = 30+(i-1)*77
    local row = Book.panel(f,0,y,940,77,"paper")
    local r = { frame = row }
    ui.rows[i] = r
    r.tint = wash(row,1,0,938,77,"highlight")
    wash(row,15,0,910,1,"hr")
    r.band = wash(row,6,6,4,65,"rust")
    r.num = label(row,10,19,29,30,18,"rust",true)
    r.name = label(row,49,5,243,29,18,"ink")
    r.sub = label(row,49,33,240,19,13,"dim")
    r.note = label(row,49,52,244,20,13,"rust")
    r.way = label(row,303,9,158,28,16,"ink")
    r.origin = label(row,303,37,156,32,13,"dim",false,true)
    r.net = label(row,463,7,158,32,20,"ink",true)
    r.rate = label(row,463,38,158,27,14,"dim",true)
    r.details = button(row,641,11,91,27,function() selectEntry(r.item,"details") end,"normal")
    r.route = button(row,738,11,89,27,function() selectEntry(r.item,"trip") end,"normal")
    r.pin = button(row,834,11,90,27,function() setPin(r) end,"quiet",function()
      local place = selected(r)
      local info = ns.Waypoint.spotState(place)
      if place and place.center and info.enabled then return {L.wpShow,L.fcCenterNote} end
      return info.tip
    end)
    r.cutoff = label(row,640,40,284,32,13,"rust",true,true)
    Hub.kit.attachTip(row,function()
      local place = selected(r)
      return place and {place.name, r.idea and place.item or place.top or L.fcPeriod}
    end)
  end
  wash(f,15,261,910,1,"hr")
  ui.fine = label(f,19,266,693,43,14,"dim",false,true)
  ui.missing = button(f,541,273,181,27,function()
    for i, t in ipairs(ui.plan.list) do
      if not t.trip then
        ui.page = math.ceil(i/SIZE)
        selectEntry(t,"trip")
        return
      end
    end
  end,"normal",function() return {L.fcSkip,L.fcRoutePick} end)
  ui.prev = button(f,738,273,48,27,function() View.turn(-1) end)
  ui.pageText = label(f,787,272,73,28,14,"ink")
  ui.pageText:SetJustifyH("CENTER")
  ui.next = button(f,862,273,48,27,function() View.turn(1) end)
  text(ui.prev,"<")
  text(ui.next,">")
end

local function tripSource(t)
  if t.here then return L.fcNoTravel end
  if t.source=="learned" then return fmt(L.fcMeasured,t.samples) end
  if t.source=="manual" then return L.fcManual end
  if t.source=="distance" then return L.fcDistance end
  return L.fcUnknown
end

local function unavailable(p)
  if p.seconds == 0 then return L.fcOver end
  if p.limit == 0 then return p.decision=="sell" and L.farmSpaceFull or L.fcAmmo end
end

local function drawRow(r,item,index,idea)
  r.item, r.idea = item,idea
  local place = selected(r)
  local top = (not idea and not unavailable(ui.plan) and ui.plan.best == item)
  r.tint:SetShown(top or (idea and index==1))
  r.band:SetShown(top or (idea and index==1))
  r.details:SetShown(not idea)
  r.route:SetShown(not (idea or item.here))
  write(r.num,tostring(index),12)
  local state = ns.Waypoint.spotState(place)
  local own = ns.Waypoint.isOwn({kind="spot",id=place.key})
  text(r.pin,own and L.fcOff or L.fcMap)
  enable(r.pin,state.enabled)
  if idea then
    write(r.name,place.name,12)
    write(r.sub,place.center and L.fcZoneCenter or L.fcSpawn,11)
    write(r.note,place.item,11)
    write(r.way,place.kind=="skin" and L.fcSkin or place.kind=="fish" and L.fcFish or fmt(L.fcMob,place.npc or "?"),11)
    write(r.origin,place.map and place.mx and place.my and fmt("%.1f / %.1f",100*place.mx,100*place.my) or "",12)
    write(r.net,(place.unit or 0)>0 and money(math.floor(place.unit)) or L.fcNoPrice,12)
    write(r.rate,sources[place.source] and L[sources[place.source]] or "",11)
    local here = ui.plan.here
    if here and here.net > 0 and (place.unit or 0) > 0 then
      local amount = math.floor(here.net / place.unit) + 1
      write(r.cutoff,fmt(L.fcGoal,tostring(amount)),11)
      ui.hasThreshold = true
    else
      write(r.cutoff,place.center and L.fcCenterNote or L.fcTrialHelp,11)
    end
    return
  end
  write(r.name,short(place),12)
  write(r.sub,place.legacy and L.fcLegacy or (place.sub and place.zone) or place.top or "",11)
  write(r.note,fmt(L.fcRuns,place.runs,L[confidence[place.confidence]]),11)
  write(r.way,item.here and L.fcHere or item.trip and duration(item.trip) or L.fcNoTrip,12)
  write(r.origin,tripSource(item),11)
  local reason = unavailable(ui.plan)
  write(r.net,reason and "—" or item.net and ("≈ "..money(item.net)) or (item.trip and L.fcNoWork or "—"),12)
  write(r.rate,fmt(L.fbPerHour,money(place.perHour)),11)
  text(r.details,L.fcDetails)
  text(r.route,L.fcTrip)
  enable(r.route,ui.plan.origin ~= nil)
  local note = ""
  if reason then note = reason
  elseif not item.trip then note = L.fcUnknown
  elseif place.slower then note = L.fcSlower
  elseif item.here then note = L.fcSame
  elseif item.breakEven then note = fmt(L.fcWin,item.breakEven)
  elseif item.delta then note = fmt(L.fcVsHere,money(ui.plan.here.net)) .. "  ("..money(item.delta,true)..")"
  elseif item.work == 0 then note = L.fcTripOver
  else note = fmt(L.fcTravelNet,duration(item.work)) end
  write(r.cutoff,note,11)
end

local function drawList()
  local ideas = ui.mode == "ideas"
  local p = ui.plan
  local list = ideas and Coach.trials() or p.list
  ui.pages = max(1,math.ceil(#list/SIZE))
  ui.page = min(max(1,ui.page),ui.pages)
  write(ui.column1,ideas and L.fcTrialTitle or L.fcSpot,11)
  write(ui.column2,ideas and L.fcMethod or L.fcTravel,10)
  write(ui.column3,ideas and L.fcUnit or fmt(L.fcNetTime,p.minutes),11)
  ui.blank:SetShown(#list==0)
  write(ui.blank,ideas and L.fcNoTrial or L.fcEmpty,14)
  ui.hasThreshold = false
  for i,r in ipairs(ui.rows) do
    local index = (ui.page-1)*SIZE+i
    local item = list[index]
    r.frame:SetShown(item ~= nil)
    if item then drawRow(r,item,index,ideas) else r.item = nil end
  end
  local missing = not ideas and p.unknown > 0 and p.origin ~= nil and p.seconds>0
  local message = ideas and (ui.hasThreshold and L.fcMore or L.fcTrialHelp) or missing and fmt(L.fcNoRoute,p.unknown) or L.fcTrust
  ui.missing:SetShown(missing)
  text(ui.missing,L.fcSkip)
  ui.fine:SetWidth(missing and 505 or 693)
  write(ui.fine,message,12)
  ui.prev:SetShown(ui.pages>1)
  ui.next:SetShown(ui.pages>1)
  ui.pageText:SetShown(ui.pages>1)
  enable(ui.prev,ui.page>1)
  enable(ui.next,ui.page<ui.pages)
  write(ui.pageText,ui.page.." / "..ui.pages,11)
end

function View.turn(offset)
  if ns.inCombat() or (ui.mode~="list" and ui.mode~="ideas") then return end
  ui.page = min(max(1,ui.page+offset),ui.pages)
  drawList()
end

local function buildDetails()
  local f = panel("details")
  ui.place = section(f,18,8,"zeichen-pin","fcLedger")
  ui.method = section(f,475,8,"zeichen-gold","fcLedger")
  wash(f,454,9,1,292,"line")
  ui.rates, ui.history = {}, {}
  for i=1,4 do
    local y=38+(i-1)*27
    ui.rates[i]={ tag=label(f,18,y,285,26,14,"soft"),value=label(f,307,y,128,26,i==4 and 19 or 16,i==4 and "mint" or "white",true) }
  end
  wash(f,18,118,417,1,"line")
  ui.rare = label(f,18,149,415,36,14,"honey",false,true)
  ui.split = label(f,18,185,415,36,14,"soft",false,true)
  ui.pace = label(f,18,221,415,32,14,"mint",false,true)
  ui.last = label(f,18,253,415,57,15,"white",false,true)
  for i=1,6 do
    ui.history[i] = label(f,475,35+(i-1)*34,446,34,14,i==1 and "mint" or "white",false,true)
  end
  ui.approx = label(f,475,246,446,60,13,"soft",false,true)
end

local function drawDetails()
  local t = ui.selected
  local row = t.row
  write(ui.place,row.name,12)
  write(ui.method,L.fcLedger,13)
  local provider = {L.fcBase,L.fcLoot,L.fcCosts,L.fcAfter}
  for i,n in ipairs({row.cashHour,row.lootHour,-row.costHour,row.perHour}) do
    write(ui.rates[i].tag,provider[i],11)
    write(ui.rates[i].value,money(n),12)
  end
  write(ui.rare,row.rareHour>0 and fmt(L.fcWithout,row.rareName or "?",money(row.rareHour)) or L.fcNoRare,12)
  write(ui.split,(row.costEstimated and L.fcShared.." " or "")..(row.pending>0 and fmt(L.fcUnclear,row.pending) or ""),12)
  write(ui.pace,row.paceNow and fmt(L.fcPace,row.paceNow,row.paceOther) or "",11)
  local last = ui.review
  write(ui.last,last and fmt(L.fcHistory,money(last.last),money(last.typical)) or L.fcFirst,12)
  local msg = {
    unavailable(ui.plan) or t.net and (fmt(L.fcNetTime,ui.plan.minutes).."   ≈ "..money(t.net)) or (t.trip and L.fcTripOver or L.fcNoTrip),
    fmt(L.fcStats,math.floor(row.seconds/60),math.floor(row.idle/60),row.kills),
    row.probes>0 and fmt(L.fcRivals,row.withOthers,row.probes) or "",
    row.top and fmt(L.fcMain,row.top) or "",
    fmt(L.fcPrizes,row.saleCount,row.scanCount,row.publicCount,row.ownCount,row.vendorCount),
    row.publicAt and fmt(L.fcReady,max(0,math.floor((time()-row.publicAt)/60))) or "",
  }
  local j = 1
  for _, s in ipairs(msg) do
    if s ~= "" then write(ui.history[j],s,11) j=j+1 end
  end
  for i=j,6 do ui.history[i]:SetText("") end
  write(ui.approx,L.fcApprox,12)
end

local function changeTrip(kind)
  local o, now = ui.start, Journey.origin()
  if not now or not o or o.key ~= now.key or o.map ~= now.map or o.inside ~= now.inside then
    write(ui.tripState,L.fcChanged,12)
    return
  end
  local t = ui.selected
  if kind == "begin" then
    if not Journey.begin(now,t.row,time()) then
      write(ui.tripState,L.fcBlocked,12)
      return
    end
  else
    local n
    if kind=="save" then
      n = number(ui.input)
      if not n or n<1 or n>180 then
        write(ui.tripState,L.fcEditWhy,12)
        selectAll(ui.input)
        return
      end
    end
    if not Journey.setMinutes(o,t.row,n) then
      write(ui.tripState,L.fcBlocked,12)
      return
    end
  end
  switch("list")
  Hub.refresh()
end

local function buildTrip()
  local f = panel("trip")
  ui.direction = section(f,18,14,"zeichen-pin","fcTrip")
  ui.direction:SetWidth(876)
  ui.prompt = label(f,22,59,413,27,17,"white")
  ui.input = edit(f,23,98,90,4,function() changeTrip("save") end)
  ui.save = button(f,124,96,123,30,function() changeTrip("save") end,"primary")
  ui.reset = button(f,259,96,173,30,function() changeTrip("clear") end,"normal")
  ui.how = label(f,22,139,407,58,14,"soft",false,true)
  ui.observed = label(f,22,204,407,48,14,"honey",false,true)
  wash(f,456,57,1,185,"line")
  ui.manual = label(f,480,59,428,27,17,"white")
  ui.learn = button(f,481,96,211,30,function() changeTrip("begin") end,"normal")
  ui.learnText = label(f,480,136,421,74,14,"soft",false,true)
  ui.tripState = label(f,22,256,880,49,15,"peach",false,true)
end

journey = function()
  local o, t = ui.start, ui.selected
  write(ui.direction,fmt(L.fcEnter,o.sub or o.zone,short(t.row)),12)
  write(ui.prompt,L.fcGiven,13)
  text(ui.save,L.btnSave)
  text(ui.reset,L.fcClear)
  enable(ui.reset,t.source=="manual")
  write(ui.how,L.fcEditWhy,12)
  write(ui.observed,t.trip and (duration(t.trip).." · "..tripSource(t)) or L.fcNoTrip,12)
  write(ui.manual,L.fcTiming,13)
  text(ui.learn,L.fcBegin)
  local measurable = Journey.canTime(t.row)
  ui.learn:SetShown(measurable)
  enable(ui.learn,measurable and not Journey.pending())
  write(ui.learnText,measurable and L.fcLearnWhy or L.fcOldArea,12)
  local gain = t.breakEven and fmt(L.fcWin,t.breakEven) or (t.work and t.work>0 and fmt(L.fcTravelNet,duration(t.work)))
  write(ui.tripState,t.source=="distance" and L.fcAir or gain or L.fcRoutePick,12)
end

local regions = { "eu", "us" }
local groupNames = {pve="PvE",pvp="PvP",rp="RP",rppvp="RP-PvP"}

local function marketError(reason)
  if reason=="market" then return L.fcWrong end
  if reason=="older" or reason=="stale" then return L.fcOutdated end
  if reason=="empty" then return L.fcNoItems end
  return L.fcInvalid
end

local function prepare()
  ui.exchange, ui.confirmClear, ui.seedKey, ui.requestText = nil,nil,nil,nil
  ui.export:SetText("")
  ui.import:SetText("")
  local state = Market.status()
  ui.marketNote = not state and L.fcNoMarket or L.fcChoice
  if state and ui.rule and ui.region then
    local raw, ids = Market.request(ui.region,ui.rule,ns.FarmTrials.seeds())
    if raw then
      ui.exchange, ui.seedKey, ui.requestText = ids,state.key,raw
      ui.export:SetText(raw)
      C.callMethod(ui.export,"SetCursorPosition",0)
      ui.marketNote = L.fcCopyTip
    else
      ui.marketNote = marketError(ids)
    end
  end
end

local function import()
  local state = Market.status()
  if not state or state.key ~= ui.seedKey or not ui.exchange then
    ui.marketNote = L.fcWrong
  else
    local count, why = Market.accept(C.str(ui.import:GetText()),ui.region,ui.rule,ui.exchange)
    if count then
      ui.import:SetText("")
      ui.marketNote = fmt(L.fcDone,count)
      Hub.refresh()
    else
      ui.marketNote = marketError(why)
    end
  end
  ui.confirmClear = nil
  paint()
end

local function toggleMarket(key, value)
  ui[key] = value
  unFocus()
  prepare()
  paint()
end

local function buildMarket()
  local f = panel("market")
  ui.read = section(f,18,7,"zeichen-gold","fcRead")
  ui.refresh = label(f,440,7,482,24,14,"mint",true)
  ui.choice = label(f,18,36,888,23,14,"soft")
  ui.regions, ui.rules = {}, {}
  for i,key in ipairs(regions) do
    ui.regions[key] = button(f,18+(i-1)*65,65,58,26,function() toggleMarket("region",key) end)
    text(ui.regions[key],string.upper(key))
  end
  for i,key in ipairs({"pve","pvp","rp","rppvp"}) do
    ui.rules[key] = button(f,166+(i-1)*88,65,82,26,function() toggleMarket("rule",key) end)
    text(ui.rules[key],groupNames[key])
  end
  ui.realm = label(f,524,61,396,32,14,"white",true)
  ui.read1 = label(f,18,102,885,24,15,"white")
  ui.export = edit(f,20,131,688,2501)
  ui.export:SetScript("OnEditFocusGained",function(b) b:HighlightText() end)
  -- Damit im Browser genau die in GoalHub gewählte Anfrage ankommt, ist das
  -- obere Feld nur zum Kopieren gedacht. Das Feld darunter nimmt die Antwort an.
  ui.export:SetScript("OnTextChanged",function(b,edited)
    if ns.inCombat() or C.isSecret(edited) or not edited then return end
    b:SetText(ui.requestText or "")
    b:HighlightText()
  end)
  ui.select = button(f,722,130,200,28,function()
    if ui.exchange then selectAll(ui.export) end
  end,"normal")
  ui.read2 = label(f,18,165,885,24,15,"white")
  ui.import = edit(f,20,193,688,6401,import)
  ui.take = button(f,722,192,200,28,import,"primary")
  ui.marketMsg = label(f,18,224,888,34,14,"honey",false,true)
  ui.offer = label(f,18,263,683,44,13,"soft",false,true)
  ui.clear = button(f,722,266,200,28,function()
    if ui.confirmClear then
      Market.clear()
      ui.confirmClear, ui.rule = nil,nil
      prepare()
      Hub.refresh()
    else
      ui.confirmClear = true
    end
    paint()
  end,"normal")
end

prices = function()
  local state = Market.status()
  write(ui.read,L.fcRead,12)
  local age = L.fcNoCode
  if state and state.stamp then
    age = state.fresh and fmt(L.fcFresh,state.count,string.upper(state.region).." · "..groupNames[state.rule],
      max(0,math.floor((time()-state.stamp)/60))) or L.fcExpired
  end
  write(ui.refresh,age,11)
  write(ui.choice,L.fcChoice,12)
  for key,b in pairs(ui.regions) do
    enable(b,state and (not state.fixed or state.region == key))
    Theme.markSelected(b,ui.region==key)
  end
  for key,b in pairs(ui.rules) do
    enable(b,state)
    Theme.markSelected(b,ui.rule==key)
  end
  write(ui.realm,state and (state.key:match("^([^|]+)").." · "..(state.faction=="alliance" and L.fcFactionA or L.fcFactionH)) or L.fcNoMarket,11)
  write(ui.read1,L.fcToPage,12)
  write(ui.read2,L.fcToGame,12)
  text(ui.take,L.fcTake)
  text(ui.select,L.fcCode)
  enable(ui.select,ui.exchange)
  enable(ui.take,ui.exchange)
  enable(ui.import,ui.exchange)
  enable(ui.export,ui.exchange)
  write(ui.marketMsg,ui.marketNote,12)
  write(ui.offer,L.fcQuote.." "..L.fcProgram,11)
  text(ui.clear,ui.confirmClear and L.fcClearConfirm or L.fcWipe)
  ui.clear:SetShown(state and state.stamp ~= nil or false)
end

local function footer(p)
  local s, active = p.supply, Journey.pending()
  local note = L.fcAllTimes
  if ui.mode=="ideas" then note = L.fcFirstTest
  elseif ui.mode=="market" then note = L.fcImport
  elseif ui.mode=="trip" then note = L.fcLearned
  elseif p.unknown>0 and ui.mode=="list" then note = L.fcRoutePick
  elseif p.best and p.best.uncertain then note = L.fcUncertain end
  if s.bagSeconds and p.limit==s.bagSeconds and s.bagSeconds>120 and s.bagSeconds<p.seconds then
    note = fmt(L.fcTally,math.floor(s.bagSeconds/60))
  elseif s.ammoSeconds and p.limit==s.ammoSeconds and s.ammoSeconds>120 and s.ammoSeconds<p.seconds then
    note = fmt(L.fcReadyAmmo,math.floor(s.ammoSeconds/60))
  end
  ui.stop:SetShown(active~=nil)
  text(ui.stop,L.fcStop)
  ui.timer:SetShown(not active)
  text(ui.timer,p.countdown and (p.seconds==0 and L.fcAgain or fmt(L.fcTickLeft,Farm.clockHMS(p.seconds))) or L.fcTicker)
  write(ui.foot,active and fmt(L.fcWatch,active.name) or note,11)
  write(ui.source,L.fcWithMarket.."  ·  "..CREDIT.."  ·  "..WEBSITE,11)
  ui.intent = actionFor(p)
  text(ui.action,ui.intent=="sell" and L.fcSellLink or ui.intent=="ammo" and L.fcAmmoLink or
    (ui.intent=="return" and L.fcReturn or L.fcStart))
end

paint = function(tick)
  if ns.inCombat() or not ui.frame or not ui.frame:IsShown() then return end
  local p = Coach.current()
  ui.plan, ui.stamp, ui.travel = p,time(),Journey.rev
  local title,why = recommendation(p)
  Book.landscape(ui.land,p.origin and p.origin.map,false)
  write(ui.title,L.fcTitle.."   ·   "..fmt(L.fcMinute,p.minutes),12)
  write(ui.verdict,title,15)
  write(ui.explain,why,11)
  write(ui.available,L.fcClock,12)
  for n,b in pairs(ui.choices) do
    text(b,fmt(L.fcMinute,n))
    Theme.markSelected(b,n==p.duration)
  end
  if not ui.minutes:HasFocus() then ui.minutes:SetText(tostring(p.duration)) end
  text(ui.apply,L.fcSet)
  write(ui.minutesHint,L.fcMinHelp,10)
  text(ui.tabs.list,L.fcOwn)
  text(ui.tabs.ideas,L.fcExplore)
  text(ui.tabs.market,L.fcImport)
  for key,b in pairs(ui.tabs) do Theme.markSelected(b,ui.mode==key) end
  write(ui.localNet,not unavailable(p) and p.here and fmt(L.fcVsHere,money(p.here.net)) or "",12)
  local child = ui.mode=="details" or ui.mode=="trip"
  text(ui.back,child and L.fcList or L.fcClose)
  if ui.mode=="details" then
    local entry
    for _,candidate in ipairs(p.list) do
      if candidate.row.key == ui.selected.row.key then entry=candidate break end
    end
    if not entry then switch("list") return end
    ui.selected=entry
    drawDetails()
  elseif ui.mode=="trip" then
    if not tick then journey() end
  elseif ui.mode=="market" then
    if not tick or not ui.import:HasFocus() then prices() end
  else drawList() end
  footer(p)
end

switch = function(mode,keep)
  unFocus()
  if not keep then ui.page=1 end
  if mode~="market" then
    ui.exchange,ui.confirmClear,ui.seedKey,ui.requestText = nil,nil,nil,nil
    ui.import:SetText("")
    ui.export:SetText("")
  elseif ui.mode~="market" then
    local status = Market.status() or {}
    ui.region, ui.rule = status.region, status.rule
    prepare()
  end
  ui.mode=mode
  for key,f in pairs(ui.panels) do
    if key~="ideas" then f:SetShown(f==ui.panels[mode]) end
  end
  paint()
end

selectEntry = function(entry,mode)
  if not entry then return end
  if mode=="trip" then
    if not ui.plan.origin or entry.here then return end
    ui.start=ui.plan.origin
    ui.input:SetText(entry.source=="manual" and tostring(math.floor(entry.trip/60)) or "")
  else
    ui.review=Coach.review(entry.row.key)
  end
  ui.selected=entry
  switch(mode,true)
end

function View.open(mode)
  if ns.inCombat() or not ns.db then return end
  if not Hub.ui.frame or not Hub.ui.frame:IsShown() or Hub.currentTab()~="farm" then Hub.openTab("farm") end
  if not Hub.ui.frame or not Hub.ui.frame:IsShown() then return end
  Hub.closeMenus()
  if not ui.frame then
    buildFrame()
    buildList()
    buildDetails()
    buildTrip()
    buildMarket()
  end
  Coach.refreshSupply()
  local p = Coach.current(true)
  ui.frame:Show()
  switch(mode=="market" and "market" or (#p.list>0 and "list" or "ideas"))
end

function View.hide()
  if not ui.frame or not ui.frame:IsShown() then return end
  ui.frame:Hide()
  ui.mode,ui.selected,ui.exchange,ui.review,ui.plan=nil,nil,nil,nil,nil
  ui.start,ui.seedKey,ui.confirmClear,ui.requestText = nil,nil,nil,nil
  unFocus()
  ui.import:SetText("")
  ui.export:SetText("")
end

-- Neuzeichnen nur bei sichtbarer Ansicht. Laufende Eingaben bleiben erhalten.
function View.tick()
  if ns.inCombat() then return end
  local now=time()
  if ui.banner and Hub.ui.fieldActive and (not ui.last or now-ui.last>=5 or ui.lastRev~=Journey.rev) then
    ui.last,ui.lastRev=now,Journey.rev
    View.updateBanner()
  end
  if not ui.frame or not ui.frame:IsShown() then return end
  if now-ui.stamp>=5 or (ui.plan.countdown and now~=ui.stamp) or Journey.rev~=ui.travel then
    paint(true)
  end
end
ns.addHook("language",View.hide)
ns.addHook("combatStart",View.hide)
