local ADDON, ns = ...

-- Reiter "Farmen" im Hauptfenster (0.9.0). Oben ein fester Kopf (Zusammenfassung, drei Kacheln, Knöpfe, Filter), darunter die gewohnte Liste
-- des Hauptfensters mit dem Abschnitt "Beute" (Zeilenart "loot", gezeichnet von Hub.lua mit Hilfe dieser Datei). Der Reiter zeigt EINE Sitzung (die laufende,
-- eine aus Gold geöffnete oder, über "Deine Ausbeute", die Beute aller Sitzungen zusammen). Seit 0.16.2 stehen Gegnertypen (typeEntries, gezeichnet in Gold),
-- die Liste der Sitzungen und die Auswertung im Reiter Gold; hier steht nur ein Verweis. Dazu: das Rechtsklick-Menü der Beute (nicht mitzählen, eigener Preis),
-- die Einstellungen des Reiters und die Rückfragen (umbenennen, löschen), die das Eingabefeld der Leiste "Meine Ziele" nutzen (GoalBar.dialog).
-- Im Kampf öffnet das Hauptfenster nicht; die Zahlen kommen aus der Sitzung (Farm.stats), nichts wird aus dem Spiel gelesen.

local Compat = ns.Compat
local L = ns.L
local Theme = ns.Theme
local Hub = ns.Hub
local Farm = ns.Farm
local kit = Hub.kit

local makeText, newButton, newCheck, setChecked = kit.makeText, kit.newButton, kit.newCheck, kit.setChecked
local setButtonText, markSelected, attachTip = kit.setButtonText, kit.markSelected, kit.attachTip

local Page = { state = { viewId = nil, scope = "this" } }
ns.FarmPage = Page

local ui = {}
Page.ui = ui

local GENERIC_ICON = "Interface\\Icons\\INV_Misc_Bag_07" -- Annahme, im Spiel prüfen: dieses Symbol gibt es
local SESSION_ICON = "Interface\\Icons\\INV_Misc_Note_01"
local SOURCE_KEYS = {
  vendor = "farmSrcVendor", auction = "farmSrcAuction", own = "farmSrcOwn", none = "farmSrcNone",
  scan = "farmSrcScan", auctionator = "farmSrcAuctionator", -- 0.11.1: die Quelle genau
}
local QUALITY_FILTERS = { { 0, "farmQAll" }, { 2, "farmQGreen" }, { 3, "farmQBlue" } }

local function set()
  return Farm.settings()
end

---------------------------------------------------------------------------
-- Was gerade gezeigt wird
---------------------------------------------------------------------------

-- Die gezeigte Sitzung: eine frühere, die der Spieler angeklickt hat, sonst die laufende. Liefert Sitzung und "ist die laufende".
function Page.viewed()
  local current = Farm.current()
  local id = Page.state.viewId
  if id then
    local past = Farm.byId(id)
    if past and (not current or past.id ~= current.id) then
      return past, false
    end
    Page.state.viewId = nil
  end
  return current, current ~= nil
end

local function scope()
  return Page.state.scope == "all" and "all" or "this" -- nur Seitenzustand (0.16.2): wird nie gespeichert
end

-- Zahlen, Beschriftung und Sitzung für Kopf und Liste. Liefert stats, label, session (die Sitzung ist bei "Alle zusammen" nur Beispiel).
function Page.data()
  local session, isCurrent = Page.viewed()
  if scope() == "all" then
    if not session and #Farm.list() == 0 then
      return nil, nil, nil, false -- noch keine Sitzung: der leere Zustand mit dem großen Startknopf
    end
    local stats = Farm.statsAll()
    return stats, L.farmLblAll, session, isCurrent
  end
  if not session then
    return nil, nil, nil, false
  end
  local stats = Farm.stats(session)
  local label
  if isCurrent then
    label = session.state == "paused" and L.farmLblFarmedPaused or L.farmLblFarmed
  else
    label = Farm.displayName(session) -- der Name gehört dem Spieler
  end
  return stats, label, session, isCurrent
end

local function qualityOf(item)
  return item.quality or 1
end

-- Zeigt der Filter diese Beute?
local function shown(item)
  local s = set()
  local q = qualityOf(item)
  if s.hideGrey and q <= 0 then
    return false
  end
  if (s.quality or 0) > 0 and q < s.quality then
    return false
  end
  return true
end

---------------------------------------------------------------------------
-- Liste (Einträge für Hub.collect)
---------------------------------------------------------------------------

function Page.collect(entries)
  local stats, _, session, isCurrent = Page.data()
  local viewing = stats ~= nil
  -- Beim Rückblick gehört die Beute nach oben. Der Tipp gilt immer für den aktuellen
  -- Standort und im laufenden Feldbuch hat er einen eigenen Platz im Kopf.
  local history = viewing and (not isCurrent or scope() == "all")
  if not viewing or (not history and not Theme.refined()) then
    ns.FarmCoachView.entry(entries)
  end
  if viewing then
    if isCurrent and scope() == "this" then
      local vendor = ns.FarmSupplies.vendorEntry(session)
      if vendor then entries[#entries + 1] = vendor end
      for _, tile in ipairs(ns.FarmSupplies.tiles(session)) do
        if tile.learning then
          entries[#entries + 1] = { kind = "note", text = L.farmSupplyWait }
          break
        end
      end
    end
    local list = {}
    for _, item in ipairs(stats.items) do
      if shown(item) then
        list[#list + 1] = item
      end
    end
    entries[#entries + 1] = { kind = "heading", tone = "green", text = Hub.headingText(L.farmLootHeading, L.farmLootHeadingCaps), count = #list }
    if #list == 0 and not stats.other then
      local filtered = #stats.items > 0
      entries[#entries + 1] = { kind = "note", text = filtered and L.farmLootFiltered or L.farmLootEmpty }
    end
    for _, item in ipairs(list) do
      entries[#entries + 1] = { kind = "loot", item = item }
    end
    if stats.other and (stats.other.count or 0) > 0 then
      entries[#entries + 1] = { kind = "loot", other = stats.other }
    end
    if history then ns.FarmCoachView.entry(entries) end
  end
  -- 0.16.2: Gegnertypen, frühere Sitzungen und die Auswertung (Ausbeute, Plätze, Zeiten) stehen im Reiter Gold, wo alles liegt, was über mehrere Sitzungen geht;
  -- hier der Verweis darauf. Ganz ohne Sitzung und ohne gespeicherte Sitzung fehlt er (der nächste Schritt ist dort der Startknopf).
  if viewing or #Farm.list() > 0 then
    Hub.moved(entries, { Hub.pointer("gold", "pointFarmTitle", "pointFarmWhere") })
  end
  return entries
end

-- Gegnertypen (0.12.2, seit 0.16.2 im Reiter Gold, Auction/Page.lua ruft das auf): welcher Typ aus deinen Sitzungen am meisten Gold pro Stunde gebracht hat
-- (über alle gespeicherten Sitzungen, zu den Preisen der Beuteliste)
function Page.typeEntries(entries)
  local ranking = Farm.creatureRanking()
  entries[#entries + 1] = { kind = "heading", tone = "ochre", text = Hub.headingText(L.farmTypeHeading, L.farmTypeHeadingCaps), count = #ranking }
  entries[#entries + 1] = { kind = "note", text = L.farmTypeExplain }
  if #ranking == 0 then
    entries[#entries + 1] = { kind = "note", text = L.farmTypeEmpty }
  end
  local rank = 0
  for _, row in ipairs(ranking) do
    local counted = row.enough and row.perHour ~= nil and not row.special -- die Sondergruppen haben keine Rangnummer
    if counted then
      rank = rank + 1
    end
    entries[#entries + 1] = { kind = "ctype", ctype = row, rank = counted and rank or nil }
  end
end

---------------------------------------------------------------------------
-- Zeilen (Hub.fillRow ruft das auf)
---------------------------------------------------------------------------

local function moneyOrDash(value)
  return value and Farm.shortMoney(value) or L.farmDash
end

local function sourceWord(item)
  if item.pending then
    return L.farmSrcPending
  end
  return L[SOURCE_KEYS[item.src or "none"] or "farmSrcNone"]
end

Page.sourceWord = sourceWord

local function fillLoot(row, entry)
  local item = entry.item
  row.icon:Show()
  Hub.placeButtons(row, "default")
  if item then
    row.icon:SetTexture(item.icon or Compat.itemIcon(item.id) or GENERIC_ICON)
    Theme.tintIcon(row.icon, item.quality)
    row.title:SetText(string.format(L.farmLootTitle, item.name or string.format(L.itemN, tostring(item.id)), item.count))
    local line = string.format(L.farmLootLine, Theme.moneyText(item.value, false, 11), sourceWord(item))
    if item.sold > 0 then
      line = line .. " · " .. string.format(L.farmLootSold, item.sold)
    end
    if (item.soldLater or 0) > 0 then
      line = line .. " · " .. string.format(L.farmLootSoldLater, item.soldLater)
    end
    row.where:SetText(line)
    if Theme.book() then
      -- 0.10.1: der Wert rechtsbündig in der Wertespalte, links Quelle und Verkäufe
      local sub = { sourceWord(item) }
      if item.sold > 0 then
        sub[#sub + 1] = string.format(L.farmLootSold, item.sold)
      end
      if (item.soldLater or 0) > 0 then
        sub[#sub + 1] = string.format(L.farmLootSoldLater, item.soldLater)
      end
      row.cardValue = Theme.moneyText(item.value, false, 11)
      row.cardSub = table.concat(sub, " · ")
    end
  else
    local other = entry.other
    row.icon:SetTexture(GENERIC_ICON)
    Theme.tintIcon(row.icon, nil)
    row.title:SetText(string.format(L.farmOtherTitle, other.count or 0))
    row.where:SetText(Theme.moneyText(other.value or 0, false, 11))
    if Theme.book() then
      row.cardValue = Theme.moneyText(other.value or 0, false, 11)
      row.cardSub = ""
    end
  end
  row.reason:SetText("")
  row.title:SetWidth(300)
  row.where:SetWidth(300)
  row.hideMode = "loot"
end

-- Name eines Gegnertyps zum Anzeigen: die beiden besonderen Gruppen in unserer Sprache, sonst der Typ des Spiels (steht schon in Spielsprache)
local function typeLabel(row)
  if row.key == Farm.TYPE_UNKNOWN then
    return L.farmTypeUnknown
  elseif row.key == Farm.TYPE_OBJECT then
    return L.farmTypeObject
  end
  return row.key
end

local function fillCreatureType(row, entry)
  local t = entry.ctype
  local isObject = t.key == Farm.TYPE_OBJECT
  row.icon:Show()
  Hub.placeButtons(row, "default")
  row.icon:SetTexture(GENERIC_ICON)
  Theme.tintIcon(row.icon, nil)
  local label = typeLabel(t)
  row.title:SetText(entry.rank and string.format(L.farmTypeTitle, entry.rank, label) or label)
  local line, value, sub
  if t.enough and t.perHour ~= nil then
    value = Theme.moneyText(t.perHour, false, 11)
    sub = string.format(isObject and L.farmTypeSubObject or L.farmTypeSub, moneyOrDash(t.perKill), t.n)
    line = string.format(L.farmTypeLine, value, sub)
  else
    sub = string.format(isObject and L.farmTypeFewObject or L.farmTypeFew, t.n, Farm.TYPE_MIN)
    line = sub
    value = ""
  end
  row.where:SetText(line)
  if Theme.book() then
    row.cardValue = value
    row.cardSub = sub
  end
  row.reason:SetText("")
  row.title:SetWidth(300)
  row.where:SetWidth(300)
  row.hideMode = "ctype"
end

function Page.fill(row, entry)
  if entry.kind == "loot" then
    fillLoot(row, entry)
    return true
  elseif entry.kind == "ctype" then
    fillCreatureType(row, entry)
    return true
  end
  return false
end

function Page.tooltip(entry)
  if entry.kind == "loot" and entry.item then
    local item = entry.item
    local lines = {}
    if not item.link then
      lines[1] = item.name or ""
    end
    lines[#lines + 1] = string.format(L.farmTipLoot, item.count, ns.formatMoney(item.unit), sourceWord(item))
    if item.at and item.src ~= "own" and item.src ~= "vendor" and item.src ~= "none" then
      lines[#lines + 1] = string.format(L.farmTipPriced, Farm.dateText(item.at)) -- 0.11.1: der Preis ist von damals; "Preise neu berechnen" holt den heutigen
    end
    if (item.sold or 0) > 0 then
      lines[#lines + 1] = string.format(L.farmTipSoldLeft, item.sold, item.net or 0) -- 0.11.1: "8 verkauft, 2 übrig"
    end
    if (item.soldLater or 0) > 0 then
      lines[#lines + 1] = string.format(L.farmTipSoldLater, item.soldLater)
    end
    lines[#lines + 1] = L.farmTipLootMenu
    return lines, item.link
  elseif entry.kind == "loot" then
    return { L.farmTipOther }
  elseif entry.kind == "ctype" then
    local t = entry.ctype
    local lines = { typeLabel(t) }
    if t.key == Farm.TYPE_UNKNOWN then
      lines[#lines + 1] = L.farmTipTypeUnknown
    elseif t.key == Farm.TYPE_OBJECT then
      lines[#lines + 1] = L.farmTipTypeObject
    end
    lines[#lines + 1] = string.format(L.farmTipTypeBasis, t.n, Farm.durationText(t.seconds))
    if t.pct then
      lines[#lines + 1] = string.format(L.farmTipTypeShare, t.pct)
    end
    if #t.names > 0 then
      local parts = {}
      for i = 1, math.min(3, #t.names) do
        parts[#parts + 1] = string.format(L.farmTypeNameCount, t.names[i].name, t.names[i].n) -- Namen der Gegner stammen aus dem Spiel
      end
      lines[#lines + 1] = string.format(L.farmTipTypeNames, table.concat(parts, ", "))
    end
    if t.enough and t.perHour ~= nil then
      lines[#lines + 1] = L.farmTipTypeEstimate
    else
      lines[#lines + 1] = string.format(L.farmTipTypeFew, Farm.TYPE_MIN)
    end
    lines[#lines + 1] = L.goldTipBasisLoot -- 0.16.2: dieselbe Rechenart wie bei den Plätzen und den Zeiten
    return lines
  end
  return nil
end

---------------------------------------------------------------------------
-- Rückfragen (Eingabefeld der Leiste "Meine Ziele")
---------------------------------------------------------------------------

local function dialog(opts)
  if ns.GoalBar and ns.GoalBar.dialog then
    ns.GoalBar.dialog(opts)
  end
end

local function askRename(id)
  local s = Farm.byId(id)
  if not s then
    return
  end
  dialog({
    text = L.farmDlgRename, hint = L.farmDlgRenameHint, edit = true, value = Farm.displayName(s), yes = L.btnSave,
    onYes = function(text)
      local ok, err = Farm.rename(id, text)
      if not ok then
        return err or "farmErrName"
      end
      Hub.refresh()
    end,
  })
end
Page.askRename = askRename

local function askDelete(id)
  local s = Farm.byId(id)
  if not s then
    return
  end
  dialog({
    text = string.format(L.farmDlgDelete, Farm.displayName(s)), hint = L.farmDlgDeleteHint, edit = false, yes = L.farmBtnDeleteYes,
    onYes = function()
      local wasShown = Page.state.viewId == id
      if wasShown then
        Page.state.viewId = nil
      end
      Farm.delete(id)
      if wasShown and Farm.current() == nil then
        Hub.setTab("gold") -- die Sitzung war aus Gold geöffnet: zurück zur Liste
      else
        Hub.refresh()
      end
    end,
  })
end

local function askPrice(item)
  dialog({
    text = string.format(L.farmDlgPrice, item.name or string.format(L.itemN, tostring(item.id))), hint = L.farmDlgPriceHint, edit = true,
    value = Farm.priceText(item.unit), yes = L.btnSave,
    onYes = function(text)
      local copper = Farm.parsePrice(text)
      if not copper then
        return "farmErrPrice"
      end
      Farm.setOwnPrice(item.id, copper)
      Hub.refresh()
    end,
  })
end

---------------------------------------------------------------------------
-- Rechtsklick-Menü der Beute
---------------------------------------------------------------------------

local menu

local function closeMenu()
  if menu then
    menu.frame:Hide()
    menu.catcher:Hide()
  end
end

local function buildMenu()
  local m = {}
  m.catcher = CreateFrame("Button", nil, UIParent)
  m.catcher:SetAllPoints(UIParent)
  pcall(m.catcher.SetFrameStrata, m.catcher, "DIALOG")
  m.catcher:EnableMouse(true)
  pcall(m.catcher.RegisterForClicks, m.catcher, "LeftButtonUp", "RightButtonUp")
  m.catcher:SetScript("OnClick", closeMenu)
  m.frame = CreateFrame("Frame", "GoalHubFarmMenu", UIParent)
  m.frame:SetSize(230, 104)
  pcall(m.frame.SetFrameStrata, m.frame, "FULLSCREEN_DIALOG")
  m.frame:EnableMouse(true)
  Theme.window(m.frame, { popup = true, alpha = 0.98 })
  m.frame:SetScript("OnHide", function()
    m.catcher:Hide()
  end)
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "GoalHubFarmMenu")
  end
  m.title = makeText(m.frame, "rowTitle")
  m.title:SetPoint("TOPLEFT", m.frame, "TOPLEFT", 8, -8)
  m.title:SetWidth(214)
  pcall(m.title.SetMaxLines, m.title, 1)
  m.items = {}
  local actions = {
    ignore = function(item)
      Farm.ignore(item.id, item.name, item.icon)
      Hub.refresh()
    end,
    price = askPrice,
    clear = function(item)
      Farm.setOwnPrice(item.id, nil)
      Hub.refresh()
    end,
  }
  local entries = { { "ignore", "farmMenuIgnoreTip" }, { "price", "farmMenuPriceTip" }, { "clear", "farmMenuClearTip" } }
  m.order = {}
  for index, entry in ipairs(entries) do
    local name, tipKey = entry[1], entry[2]
    local button = newButton(m.frame, 214, 22, function()
      local item = menu.item
      closeMenu()
      if item then
        actions[name](item)
      end
    end)
    button:SetPoint("TOPLEFT", m.frame, "TOPLEFT", 8, -26 - (index - 1) * 24)
    attachTip(button, function()
      return L[tipKey]
    end)
    m.items[name] = button
    m.order[index] = name
  end
  m.catcher:Hide()
  m.frame:Hide()
  return m
end

-- Öffnet das Menü zu einer Beutezeile an der Mauszeigerstelle
function Page.openMenu(item)
  if not item then
    return
  end
  if not menu then
    menu = buildMenu()
    ui.menu = menu
  end
  menu.item = item
  menu.title:SetText(item.name or string.format(L.itemN, tostring(item.id))) -- der Name kommt aus dem Spiel
  setButtonText(menu.items.ignore, L.farmMenuIgnore)
  setButtonText(menu.items.price, L.farmMenuPrice)
  setButtonText(menu.items.clear, L.farmMenuClear)
  local shownCount = 0
  for _, name in ipairs(menu.order) do
    local button = menu.items[name]
    local visible = name ~= "clear" or Farm.ownPrice(item.id) ~= nil
    button:SetShown(visible)
    if visible then
      button:ClearAllPoints()
      button:SetPoint("TOPLEFT", menu.frame, "TOPLEFT", 8, -26 - shownCount * 24)
      shownCount = shownCount + 1
    end
  end
  menu.frame:SetHeight(26 + shownCount * 24 + 8)
  menu.frame:ClearAllPoints()
  local x, y, scale = 500, 500, 1
  if Compat.has("GetCursorPosition") then
    local ok, cx, cy = pcall(GetCursorPosition)
    if ok and type(cx) == "number" and type(cy) == "number" then
      x, y = cx, cy
    end
  end
  local okScale, effective = pcall(UIParent.GetEffectiveScale, UIParent)
  if okScale and type(effective) == "number" and effective > 0 then
    scale = effective
  end
  menu.frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale, y / scale)
  menu.catcher:Show()
  menu.frame:Show()
end

-- Klick auf eine Zeile: Rechtsklick auf Beute öffnet das Menü (Sitzungen öffnet man in Gold: GoldPage.openSession)
function Page.onClick(entry, button)
  if entry.kind == "loot" and button == "RightButton" then
    Page.openMenu(entry.item)
  end
end

---------------------------------------------------------------------------
-- Einstellungen des Reiters
---------------------------------------------------------------------------

local function settingsChanged()
  Farm.invalidate() -- "Ausgaben abziehen" ändert die Summen
  Page.refreshSettings()
  if ns.FarmTiny then
    ns.FarmTiny.refresh()
  end
  Hub.refresh()
end

local CHECKS = {
  { "tiny", "farmSetTiny", "farmSetTinyWhy", true },
  { "auto", "farmSetAuto", "farmSetAutoWhy", false },
  { "spend", "farmSetSpend", "farmSetSpendWhy", false },
  { "tips", "farmSetTips", "farmSetTipsWhy", true }, -- 0.16.0: Tipps beim Farmen
}

local LIST_ROWS = 4 -- so viele Zeilen zeigt jede Liste; der Rest rückt nach, wenn oben welche wegfallen

-- Füllt eine Liste (Nicht mitgezählt / Eigene Preise): Symbol, Name, bei Preisen der Preis, ein Knopf je Zeile
local function fillList(list, entries, buttonText)
  for index, row in ipairs(list.rows) do
    local entry = entries[index]
    row.frame:SetShown(entry ~= nil)
    if entry then
      row.entry = entry
      row.icon:SetTexture(entry.icon or GENERIC_ICON)
      row.name:SetText(entry.name) -- der Name kommt aus dem Spiel
      row.price:SetText(entry.price and Farm.priceText(entry.price) or "")
      setButtonText(row.button, buttonText)
    end
  end
  list.empty:SetShown(#entries == 0)
  local more = #entries - #list.rows
  list.more:SetShown(more > 0)
  if more > 0 then
    list.more:SetText(string.format(L.farmSetMore, more))
  end
end

function Page.refreshSettings()
  local p = ui.settings
  if not p then
    return
  end
  p.heading:SetText(Hub.headingText(L.farmSetHeading, L.farmSetHeadingCaps))
  local journal = Theme.refined() and {tiny = "fbSmallWhy", spend = "fbCostSetting", tips = "fbTipsWhy"}
  for _, entry in ipairs(CHECKS) do
    p.labels[entry[1]]:SetText(L[entry[2]])
    local help = journal and journal[entry[1]] or entry[3]
    p.whys[entry[1]]:SetText(L[help])
    local value = set()[entry[1]]
    if value == nil then
      value = entry[4]
    end
    setChecked(p.checks[entry[1]], value == true)
  end
  local ignoredList, priceList = Farm.ignoredList(), Farm.priceList()
  p.ignored.label:SetText(string.format(L.farmSetIgnored, #ignoredList))
  p.ignored.why:SetText(L.farmSetIgnoredWhy)
  p.ignored.empty:SetText(L.farmSetIgnoredEmpty)
  fillList(p.ignored, ignoredList, L.farmBtnCountAgain)
  p.prices.label:SetText(string.format(L.farmSetPrices, #priceList))
  p.prices.why:SetText(L.farmSetPricesWhy)
  p.prices.empty:SetText(L.farmSetPricesEmpty)
  fillList(p.prices, priceList, L.farmBtnPriceRemove)
  setButtonText(p.market, L.fcImport)
  setButtonText(p.resetAll, L.farmSetResetAll)
  setButtonText(p.close, L.btnClose)
end

local function askResetAll()
  dialog({
    text = L.farmDlgResetAll, hint = L.farmDlgResetAllHint, edit = false, yes = L.farmBtnResetYes,
    onYes = function()
      Farm.clearIgnored()
      Farm.clearOwnPrices()
      settingsChanged()
    end,
  })
end

-- Baut eine Liste: Überschrift mit Zahl, Satz "wofür", leerer Zustand, bis zu LIST_ROWS Zeilen und ein Hinweis auf weitere. Liefert die Liste
-- und die Höhe, die sie braucht. onRemove(entry) läuft beim Klick auf den Knopf einer Zeile.
local function buildList(frame, top, withPrice, onRemove)
  local list = { rows = {} }
  list.label = makeText(frame, "bodyStrong")
  list.label:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, top)
  list.label:SetWidth(436)
  list.why = makeText(frame, "note")
  list.why:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, top - 18)
  list.why:SetWidth(436)
  list.why:SetHeight(28)
  pcall(list.why.SetWordWrap, list.why, true)
  pcall(list.why.SetMaxLines, list.why, 2)
  local rowsTop = top - 48
  list.empty = makeText(frame, "line")
  list.empty:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, rowsTop - 2)
  list.empty:SetWidth(436)
  for index = 1, LIST_ROWS do
    local row = { frame = CreateFrame("Frame", nil, frame) }
    row.frame:SetSize(436, 22)
    row.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, rowsTop - (index - 1) * 24)
    row.icon = row.frame:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(20, 20)
    row.icon:SetPoint("LEFT", row.frame, "LEFT", 0, 0)
    pcall(row.icon.SetTexCoord, row.icon, 0.08, 0.92, 0.08, 0.92)
    row.name = makeText(row.frame, "bodyStrong")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.name:SetWidth(withPrice and 180 or 290)
    pcall(row.name.SetMaxLines, row.name, 1)
    row.price = makeText(row.frame, "line")
    row.price:SetPoint("LEFT", row.name, "RIGHT", 4, 0)
    row.price:SetWidth(100)
    pcall(row.price.SetMaxLines, row.price, 1)
    row.button = newButton(row.frame, 124, 20, function()
      if row.entry then
        onRemove(row.entry)
      end
    end, "small")
    row.button:SetPoint("RIGHT", row.frame, "RIGHT", 0, 0)
    row.frame:Hide()
    list.rows[index] = row
  end
  list.more = makeText(frame, "note")
  list.more:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, rowsTop - LIST_ROWS * 24)
  list.more:SetWidth(436)
  return list, 48 + LIST_ROWS * 24 + 16
end

local function buildSettings()
  local frame = CreateFrame("Frame", "GoalHubFarmSettings", Hub.ui.frame)
  local p = { frame = frame, checks = {}, labels = {}, whys = {} }
  ui.settings = p
  frame:SetSize(460, 690)
  frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  pcall(frame.SetFrameStrata, frame, "DIALOG")
  frame:EnableMouse(true)
  Theme.window(frame, { popup = true, alpha = 0.97 })
  p.heading = makeText(frame, "section")
  p.heading:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -10)
  local y = -34
  for _, entry in ipairs(CHECKS) do
    local name, default = entry[1], entry[4]
    local box = newCheck(frame, function()
      local value = set()[name]
      if value == nil then
        value = default
      end
      set()[name] = not (value == true)
      if name == "auto" and set().auto then
        ns.safe("farm:instance", Farm.checkInstance)
      end
      settingsChanged()
    end)
    box:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, y)
    Compat.callMethod(box, "SetHitRectInsets", 0, -300, 0, 0)
    local label = makeText(frame, "bodyStrong")
    label:SetPoint("LEFT", box, "RIGHT", 6, 0)
    label:SetWidth(410)
    p.labels[name] = label
    p.checks[name] = box
    local why = makeText(frame, "note")
    why:SetPoint("TOPLEFT", frame, "TOPLEFT", 36, y - 22)
    why:SetWidth(410)
    why:SetHeight(30)
    pcall(why.SetWordWrap, why, true)
    pcall(why.SetMaxLines, why, 2)
    p.whys[name] = why
    y = y - 58
  end
  local used
  p.ignored, used = buildList(frame, y - 4, false, function(entry)
    Farm.unignore(entry.id)
    settingsChanged()
  end)
  y = y - 4 - used
  p.prices, used = buildList(frame, y - 4, true, function(entry)
    Farm.setOwnPrice(entry.id, nil)
    settingsChanged()
  end)
  p.market = newButton(frame,145,22,function()
    if ns.inCombat() then return end
    frame:Hide()
    ns.FarmCoachView.open("market")
  end)
  p.market:SetPoint("BOTTOMLEFT",frame,"BOTTOMLEFT",12,40)
  attachTip(p.market,function() return L.fcPublicHint end)
  p.source = makeText(frame,"note")
  p.source:SetPoint("LEFT",p.market,"RIGHT",7,0)
  p.source:SetWidth(286)
  p.source:SetHeight(32)
  p.source:SetText("Data by Umbral Market\nhttps://umbralmarket.com/forever")
  p.resetAll = newButton(frame, 160, 22, askResetAll)
  p.resetAll:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 12, 10)
  attachTip(p.resetAll, function()
    return L.farmTipResetAll
  end)
  p.close = newButton(frame, 120, 22, function()
    frame:Hide()
  end)
  p.close:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 10)
  frame:Hide()
end

function Page.openSettings()
  if not ui.settings then
    buildSettings()
  end
  ui.settings.frame:Show()
  Page.refreshSettings()
end

---------------------------------------------------------------------------
-- Kopf des Reiters
---------------------------------------------------------------------------

local function startSession()
  Page.state.scope = "this" -- eine neue Sitzung zeigt sich selbst, nicht "Alle Sitzungen zusammen"
  local s, err = Farm.start()
  if not s then
    ns.print(L[err] or L.farmErrNoData)
  end
  Page.state.viewId = nil
  Hub.refresh()
end

local function mainButton()
  local session, isCurrent = Page.viewed()
  if not session then
    return
  end
  if isCurrent then
    if session.state == "running" then
      Farm.pause()
    else
      Farm.resume()
    end
  else
    local ok, err = Farm.resumeSession(session.id)
    if not ok then
      ns.print(L[err] or L.farmErrGone)
    else
      Page.state.viewId = nil
    end
  end
  Hub.refresh()
end

-- Zurück (0.16.2): eine aus Gold geöffnete Sitzung oder "Alle Sitzungen zusammen" wieder verlassen. Läuft eine Sitzung, zeigt der Reiter sie wieder;
-- sonst führt der Knopf zurück zu Gold, woher man kam.
function Page.back()
  Page.state.viewId = nil
  Page.state.scope = "this"
  if Farm.current() == nil then
    Hub.setTab("gold")
  else
    Hub.refresh()
  end
end

local function endButton()
  local session, isCurrent = Page.viewed()
  if scope() == "all" or (session and not isCurrent) then
    Page.back()
    return
  end
  if not session then
    return
  end
  local stopped = Farm.stop()
  if stopped then
    -- Beim Beenden schlägt GoalHub einen Namen vor ("Zone · Datum"); er lässt sich gleich ändern
    askRename(stopped.id)
  end
  Hub.refresh()
end

-- Umbenennen und Löschen der gezeigten früheren Sitzung (früher Knöpfe in der Liste "Frühere Sitzungen")
local function renameButton()
  local session, isCurrent = Page.viewed()
  if session and not isCurrent then
    askRename(session.id)
  end
end

local function deleteButton()
  local session, isCurrent = Page.viewed()
  if session and not isCurrent then
    askDelete(session.id)
  end
end

-- "Preise neu berechnen" (0.11.1): holt für die gezeigte Sitzung (bei "Alle zusammen": für alle) die heutigen Preise
local function recalcClick()
  local session = (scope() ~= "all") and Page.viewed() or nil
  local changed = Farm.recalc(session)
  if changed == nil then
    ns.print(L.restsInCombat)
  else
    ns.print(string.format(L.farmRecalcDone, changed))
  end
  Hub.refresh()
end

local function setQuality(value)
  set().quality = value
  Hub.refresh()
end

-- Die beiden Darstellungen teilen alle Aktionen und denselben Sitzungszustand.
Page.controls = { start = startSession, main = mainButton, finish = endButton, recalc = recalcClick, quality = setQuality }

function Page.build(page)
  local layout = Hub.layout()
  local h = CreateFrame("Frame", nil, page)
  ui.head = h
  h:SetSize(layout.rowW, 140)
  h:Hide()
  -- Leerer Zustand: großer Knopf und ein Satz, was dann passiert
  ui.start = newButton(h, 230, 32, startSession, "primary")
  ui.start:SetPoint("TOPLEFT", h, "TOPLEFT", 0, 0)
  attachTip(ui.start, function()
    return L.farmTipStart
  end)
  ui.startWhy = makeText(h, "line")
  ui.startWhy:SetPoint("TOPLEFT", h, "TOPLEFT", 0, -40)
  ui.startWhy:SetWidth(layout.rowW)
  pcall(ui.startWhy.SetWordWrap, ui.startWhy, true)
  pcall(ui.startWhy.SetMaxLines, ui.startWhy, 3)
  -- Läuft eine Sitzung (oder wird eine frühere gezeigt)
  -- Die wichtigste Zahl der Seite: die größte Schrift (Art "hero")
  ui.summary = makeText(h, "hero")
  ui.summary:SetPoint("TOPLEFT", h, "TOPLEFT", 0, 0)
  ui.summary:SetWidth(layout.rowW)
  pcall(ui.summary.SetWordWrap, ui.summary, true)
  pcall(ui.summary.SetMaxLines, ui.summary, 2)
  ui.summaryTip = CreateFrame("Frame", nil, h)
  ui.summaryTip:SetSize(layout.rowW, 24)
  ui.summaryTip:SetPoint("TOPLEFT", h, "TOPLEFT", 0, 0)
  ui.summaryTip:EnableMouse(true)
  attachTip(ui.summaryTip, function()
    return L.farmTipSummary
  end)
  ui.tiles = {}
  local tileW = math.floor((layout.rowW - 12) / 3)
  for index = 1, 7 do
    local tile = CreateFrame("Frame", nil, h)
    tile:SetSize(tileW, 34)
    if Theme.book() then
      -- 0.10.1: keine Kästen in Kästen: eine dünne Linie unter der Kachel (Beschriftung gedämpft, darunter der Wert)
      local line = tile:CreateTexture(nil, "BORDER")
      line:SetPoint("BOTTOMLEFT", tile, "BOTTOMLEFT", 0, 0)
      line:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", -6, 0)
      line:SetHeight(1)
      Theme.fill(line, "rowLine")
      tile.card = { setShown = function(on)
        line:SetShown(on and true or false)
      end }
    else
      tile.card = Theme.card(tile)
    end
    tile.name = makeText(tile, "note")
    tile.name:SetPoint("TOPLEFT", tile, "TOPLEFT", 8, -4)
    tile.name:SetWidth(tileW - 14)
    pcall(tile.name.SetMaxLines, tile.name, 1)
    tile.value = makeText(tile, "bodyStrong")
    tile.value:SetPoint("TOPLEFT", tile, "TOPLEFT", 8, -17)
    tile.value:SetWidth(tileW - 14)
    pcall(tile.value.SetMaxLines, tile.value, 1)
    tile:EnableMouse(true)
    attachTip(tile, function()
      if index >= 6 then return L.farmSupplyWait end
      return L[({ "farmTipTileCoins", "farmTipTileLoot", "farmTipTileVendor", "farmTipTileItems", "farmTipTileItemsHour" })[index]]
    end)
    ui.tiles[index] = tile
  end
  ui.main = newButton(h, 84, 22, mainButton, "primary")
  ui.finish = newButton(h, 84, 22, endButton)
  ui.rename = newButton(h, 100, 22, renameButton)
  ui.delete = newButton(h, 100, 22, deleteButton)
  attachTip(ui.rename, function()
    return L.farmTipRename
  end)
  attachTip(ui.delete, function()
    return L.farmTipDelete
  end)
  attachTip(ui.main, function()
    local session, isCurrent = Page.viewed()
    if session and not isCurrent then
      return L.farmTipContinue
    end
    return session and session.state == "paused" and L.farmTipResume or L.farmTipPause
  end)
  attachTip(ui.finish, function()
    local _, isCurrent = Page.viewed()
    if scope() ~= "all" and isCurrent then
      return L.farmTipEnd
    end
    return Farm.current() and L.farmTipBackRun or L.farmTipBackGold
  end)
  ui.note = makeText(h, "note")
  ui.note:SetWidth(layout.rowW)
  pcall(ui.note.SetWordWrap, ui.note, true)
  pcall(ui.note.SetMaxLines, ui.note, 2)
  -- 0.16.0: der Live-Tipp (höchstens einer, nur während einer laufenden Sitzung)
  ui.tipLine = makeText(h, "bodyStrong")
  ui.tipLine:SetWidth(layout.rowW)
  pcall(ui.tipLine.SetWordWrap, ui.tipLine, true)
  pcall(ui.tipLine.SetMaxLines, ui.tipLine, 2)
  ui.tipLine:Hide()
  ui.quality = {}
  for index, entry in ipairs(QUALITY_FILTERS) do
    local button = newButton(h, 64, 20, function()
      setQuality(entry[1])
    end, "small")
    attachTip(button, function()
      return L.farmTipQuality
    end)
    ui.quality[index] = button
  end
  ui.greyBox = newCheck(h, function()
    set().hideGrey = not set().hideGrey
    Hub.refresh()
  end)
  ui.greyText = makeText(h, "bodyStrong")
  ui.greyText:SetWidth(130)
  attachTip(ui.greyBox, function()
    return L.farmTipGrey
  end)
  ui.settingsBtn = newButton(h, 120, 22, function()
    Page.openSettings()
  end, "small")
  attachTip(ui.settingsBtn, function()
    return L.farmTipSettings
  end)
  -- 0.11.1: "Preise neu berechnen" steht in der Knopfreihe neben Pause und Beenden; der Satz, was er tut, steht im Tooltip
  ui.reprice = newButton(h, 132, 22, recalcClick)
  attachTip(ui.reprice, function()
    return L.farmRecalcWhy
  end)
end

local function place(widget, x, y, point)
  widget:ClearAllPoints()
  widget:SetPoint(point or "TOPLEFT", ui.head, point or "TOPLEFT", x, -y)
end

local function textHeight(fs, min, max)
  local height = fs:GetStringHeight()
  if type(height) ~= "number" or height ~= height or height <= 0 then
    height = min
  end
  return math.max(min, math.min(max, math.ceil(height)))
end

-- Schreibt Texte und Zahlen des Kopfes (jede Sekunde, ohne neu anzuordnen)
function Page.updateHeader()
  if not ui.head or not ui.head:IsShown() then
    return
  end
  local stats, label, session, isCurrent = Page.data()
  if not stats then
    return
  end
  local rate = stats.perHour
  if rate then
    ui.summary:SetText(string.format(L.farmSummaryLine, label, Farm.shortMoney(stats.total), Farm.shortMoney(rate), Farm.durationText(stats.seconds)))
  else
    ui.summary:SetText(string.format(L.farmSummaryNoRate, label, Farm.shortMoney(stats.total), Farm.durationText(stats.seconds)))
  end
  ui.tiles[1].value:SetText(Theme.moneyText(stats.coins, false, 12))
  ui.tiles[2].value:SetText(Theme.moneyText(stats.lootValue, false, 12))
  ui.tiles[3].value:SetText(Theme.moneyText(stats.vendor, false, 12))
  ui.tiles[4].value:SetText(ns.formatNumber(stats.itemCount or 0))
  ui.tiles[5].value:SetText(stats.itemsPerHour and ns.formatNumber(stats.itemsPerHour) or L.farmDash)
end

-- Was das Spiel gerade nicht liefert (Liste von Namen); leer, wenn alles da ist. Annahme, im Spiel prüfen: GetMoney und die Textbausteine
-- der Beute (LOOT_ITEM_SELF) gibt es in Forever.
function Page.missing()
  local list = {}
  if not Compat.has("GetMoney") then
    list[#list + 1] = L.farmMissMoney
  end
  if type(rawget(_G, "LOOT_ITEM_SELF")) ~= "string" then
    list[#list + 1] = L.farmMissLoot
  end
  return list
end

-- Ordnet den Kopf an und liefert seine Höhe (Hub.refresh setzt die Liste darunter)
function Page.layout(top)
  local h = ui.head
  local stats, label, session, isCurrent = Page.data()
  h:ClearAllPoints()
  h:SetPoint("TOPLEFT", Hub.ui.page, "TOPLEFT", 16, top)
  h:Show()
  local live = stats ~= nil
  -- Drei Ansichten: die laufende Sitzung (Pause, Beenden), eine aus Gold geöffnete frühere Sitzung (Fortsetzen, Zurück, Umbenennen, Löschen) und
  -- "Alle Sitzungen zusammen" (Zurück; läuft keine Sitzung, auch der Startknopf)
  local all = live and scope() == "all"
  local past = live and not all and session ~= nil and not isCurrent
  local noSession = all and Farm.current() == nil
  ui.start:SetShown(not live or noSession)
  ui.startWhy:SetShown(not live)
  for _, widget in ipairs({ ui.summary, ui.summaryTip, ui.note, ui.greyBox, ui.greyText, ui.reprice }) do
    widget:SetShown(live)
  end
  ui.main:SetShown(live and not all)
  ui.finish:SetShown(live)
  ui.rename:SetShown(past)
  ui.delete:SetShown(past)
  for _, tile in ipairs(ui.tiles) do
    tile:SetShown(live)
    tile.card.setShown(live)
  end
  for _, button in ipairs(ui.quality) do
    button:SetShown(live)
  end
  setButtonText(ui.start, L.farmBtnStart)
  local missing = Page.missing()
  ui.startWhy:SetText(#missing > 0 and (L.farmStartWhy .. " " .. string.format(L.farmMissing, table.concat(missing, ", "))) or L.farmStartWhy)
  setButtonText(ui.settingsBtn, L.farmBtnSettings)
  local rowW = Hub.layout().rowW
  if not live then
    ui.start:SetSize(230, 32)
    place(ui.start, 0, 0)
    place(ui.settingsBtn, rowW - 120, 5)
    local why = textHeight(ui.startWhy, 14, 44)
    ui.startWhy:SetHeight(why)
    local height = 40 + why + 6
    h:SetHeight(height)
    ui.settingsBtn:Show()
    ui.tipLine:Hide()
    return height
  end
  -- Zusammenfassung, Kacheln, Knöpfe, Hinweis, Filter
  Page.updateHeader()
  local sumH = textHeight(ui.summary, 24, 46)
  ui.summary:SetHeight(sumH)
  ui.summaryTip:SetHeight(sumH)
  local y = sumH + 4
  local tileW = math.floor((rowW - 12) / 3)
  -- Die Vorräte teilen sich die zweite Zeile mit Stückzahl und Rate. Die Beuteliste behält ihre Höhe.
  local supply = isCurrent and not all and ns.FarmSupplies.tiles(session) or {}
  local cols = 2 + #supply
  local secondW = math.floor((rowW + 6) / cols) - 6
  for index, tile in ipairs(ui.tiles) do
    local extra = supply[index - 5]
    local show = index <= 5 or extra ~= nil
    tile:SetShown(show)
    tile.card.setShown(show)
    if index <= 5 then
      tile.name:SetText(L[({ "farmTileCoins", "farmTileLoot", "farmTileVendor", "farmTileItems", "farmTileItemsHour" })[index]])
    elseif extra then
      tile.name:SetText(extra.label)
      tile.value:SetText(extra.value)
      Theme.textColor(tile.value, extra.first and "farmPause" or "text")
    end
    if index <= 3 then
      place(tile, (index - 1) * (tileW + 6), y)
    elseif show then
      tile:SetSize(secondW, 34)
      tile.name:SetWidth(secondW - 14)
      tile.value:SetWidth(secondW - 14)
      -- Besonders bei Stundenwerten passt der volle Satz im klassischen Fenster nicht immer.
      if extra and extra.seconds and extra.seconds >= 60 and Theme.textWidth(tile.value, 0) > secondW - 14 then
        tile.value:SetText("~" .. Farm.durationText(extra.seconds))
      end
      place(tile, (index - 4) * (secondW + 6), y + 38)
    end
  end
  y = y + 34 + 4 + 38
  -- Knöpfe: links Pause/Weiter/Fortsetzen und Beenden/Zurück, rechts bei einer früheren Sitzung Umbenennen und Löschen
  local mainText
  if isCurrent then
    mainText = (session and session.state == "paused") and L.farmBtnResume or L.farmBtnPause
  else
    mainText = L.farmBtnContinue
  end
  setButtonText(ui.main, mainText)
  local current = isCurrent and not all
  setButtonText(ui.finish, current and L.farmBtnEnd or (Farm.current() and L.farmBtnBackRun or L.farmBtnBackGold))
  ui.finish:SetSize(current and 84 or 200, 22)
  setButtonText(ui.rename, L.farmBtnRename)
  setButtonText(ui.delete, L.farmBtnDelete)
  Compat.callMethod(ui.main, "SetEnabled", isCurrent or Farm.current() == nil)
  local x = 0
  if noSession then
    ui.start:SetSize(150, 22)
    place(ui.start, 0, y)
    x = 154
  end
  if not all then
    place(ui.main, 0, y)
    x = 88
  end
  place(ui.finish, x, y)
  x = x + (current and 88 or 204)
  setButtonText(ui.reprice, L.farmBtnRecalc)
  place(ui.reprice, x, y)
  place(ui.delete, rowW - 100, y)
  place(ui.rename, rowW - 204, y)
  y = y + 26
  -- Live-Tipp (0.16.0): eine Zeile, solange er gilt; er kommt nur aus der laufenden Sitzung
  local tip = (session and isCurrent and not all and session.state == "running") and Farm.activeTip() or nil
  if tip then
    ui.tipLine:SetText(string.format(L.farmTipLine, tip))
    local tipH = textHeight(ui.tipLine, 14, 30)
    ui.tipLine:SetHeight(tipH)
    place(ui.tipLine, 0, y)
    ui.tipLine:Show()
    y = y + tipH + 4
  else
    ui.tipLine:SetText("")
    ui.tipLine:Hide()
  end
  -- Hinweise: Ausgaben (zählen nicht mit), nicht lesbare Meldungen, Pause nach dem Ausloggen
  local notes = {}
  if session and isCurrent and not all and session.state == "running" and Farm.lootBlocked() then
    notes[#notes + 1] = L.farmLootBlocked -- 0.9.1: sonst wundert sich der Spieler, warum nichts zählt
  end
  if session and session.pausedBy == "logout" and isCurrent and not all then
    notes[#notes + 1] = L.farmPausedLogout
  end
  if stats.spent > 0 then
    notes[#notes + 1] = string.format(set().spend and L.farmSpentCounted or L.farmSpentNote, ns.formatMoney(stats.spent))
  end
  if stats.unread > 0 then
    notes[#notes + 1] = string.format(L.farmUnread, stats.unread)
  end
  local missing = Page.missing()
  if #missing > 0 then
    notes[#notes + 1] = string.format(L.farmMissing, table.concat(missing, ", "))
  end
  if #notes > 0 then
    ui.note:SetText(table.concat(notes, " · "))
    local noteH = textHeight(ui.note, 14, 28)
    ui.note:SetHeight(noteH)
    place(ui.note, 0, y)
    ui.note:Show()
    y = y + noteH + 2
  else
    ui.note:SetText("")
    ui.note:Hide()
  end
  -- Filter
  local s = set()
  for index, entry in ipairs(QUALITY_FILTERS) do
    local button = ui.quality[index]
    setButtonText(button, L[entry[2]])
    markSelected(button, (s.quality or 0) == entry[1])
    place(button, (index - 1) * 68, y)
  end
  place(ui.greyBox, 3 * 68 + 8, y + 3)
  setChecked(ui.greyBox, s.hideGrey == true)
  ui.greyText:SetText(L.farmHideGrey)
  ui.greyText:ClearAllPoints()
  ui.greyText:SetPoint("LEFT", ui.greyBox, "RIGHT", 5, 0)
  place(ui.settingsBtn, rowW - 120, y - 1)
  ui.settingsBtn:Show()
  y = y + 22
  h:SetHeight(y)
  return y
end

function Page.hideHeader()
  if ui.head then
    ui.head:Hide()
  end
end

-- Alle festen Texte neu setzen (Sprachwechsel)
function Page.applyTexts()
  Page.refreshSettings()
end

-- Eine Änderung an der Sitzung: ein offenes Fenster auf dem Reiter Farmen zeichnet sich neu (entprellt, nie im Kampf)
Farm.addListener(function()
  if Hub.currentTab() == "farm" then
    Hub.scheduleRefresh()
  end
end)
