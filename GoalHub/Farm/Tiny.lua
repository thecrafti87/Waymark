local ADDON, ns = ...

-- Fenster "Farm-Sitzung" (0.9.2, vorher das kleine Fenster aus 0.9.0). Dunkler Grund, verschiebbar, einklappbar, merkt Platz und Zustand.
-- Von oben nach unten: Kopf (Symbol, Titel, Einklappen, Schließen), Gebiet, Zustand und Uhr, Zahlenblock (Gegenstände, Gegenstände pro
-- Stunde, Wert der Beute, Gold pro Stunde, aufgehobenes Gold, Verkauf beim Händler), Beuteliste (10 Zeilen, Mausrad) und vier Knöpfe
-- (Start/Stopp, Pause/Weiter, Zurücksetzen, Gebiete). "Gebiete" schaltet die Liste auf eine Aufstellung je Gebiet um.
-- Eingeklappt bleibt eine Zeile "41 G/h · 63 G · 1:32".
-- Es erscheint, sobald eine Sitzung läuft oder pausiert ist, bleibt nach "Stopp" mit dem Zustand "Beendet" stehen und lässt sich mit × schließen
-- (kommt bei der nächsten Sitzung wieder; /goalhub farm fenster holt es zurück).
-- Im Kampf liest es keine Spielwerte: nur die Uhr und die Raten laufen, Zahlen und Liste kommen nach dem Kampf. Jede Sekunde rechnet es nur Uhr,
-- Raten und Zeiten je Gebiet; Zahlen und Liste nur bei einer Änderung der Sitzung (Farm.rev), gebündelt höchstens alle 0,5 Sekunden.

local Compat = ns.Compat
local L = ns.L
local Theme = ns.Theme
local Skin = ns.Skin

local Tiny = {}
ns.FarmTiny = Tiny

local ui = { offset = 0 }
Tiny.ui = ui

local WIDTH, FOLDED_HEIGHT, PAD = 300, 28, 10
local ROW_H, VISIBLE = 22, 10
local LIST_W, LIST_H = WIDTH - 2 * PAD, ROW_H * VISIBLE
local BAG_ICON = "Interface\\Icons\\INV_Misc_Bag_07" -- Annahme, im Spiel prüfen: dieses Symbol gibt es (der Reiter Farmen nutzt es auch)
local GENERIC_ICON = BAG_ICON
local SOURCE = {
  vendor = { "farmSrcVendor", "farmSrcLetterVendor", "farmSrcVendor" },
  auction = { "farmSrcAuction", "farmSrcLetterAuction", "farmSrcAuction" }, -- Sitzungen aus 0.10.x
  scan = { "farmSrcScan", "farmSrcLetterScan", "farmSrcAuction" }, -- 0.11.1: die Quelle genau: eigener Scan
  auctionator = { "farmSrcAuctionator", "farmSrcLetterAuctionator", "farmSrcAuction" }, -- und Auctionator
  own = { "farmSrcOwn", "farmSrcLetterOwn", "farmSrcOwn" }, -- 0.10.1 Feinschliff: eigene Rollen, im Aussehen Dunkel hell (Kontrast mindestens 4,5 : 1)
}
local ZERO = { total = 0, coins = 0, vendor = 0, lootValue = 0, itemCount = 0, items = {}, seconds = 0 }
local cached = { stats = ZERO } -- die letzten Zahlen der Sitzung; Raten rechnet jede Sekunde aus Summe und Zeit

local function settings()
  return ns.Farm.settings()
end

local function savePosition()
  local ok, point, _, _, x, y = pcall(ui.frame.GetPoint, ui.frame)
  if ok and type(point) == "string" and type(x) == "number" and type(y) == "number" and ns.db then
    settings().tinyPos = { point = point, x = x, y = y }
  end
end

local function setLabel(button, text)
  if button.goalhubLabel then
    button.goalhubLabel:SetText(text)
  else
    button:SetText(text)
  end
end

-- Die gezeigte Sitzung: die laufende oder pausierte, sonst die, die dieses Fenster zuletzt gezeigt hat und die jetzt beendet ist. Liefert
-- Sitzung und "ist live".
local function pick()
  local current = ns.Farm.current()
  if current then
    ui.endedId = current.id
    return current, true
  end
  local past = ui.endedId and ns.Farm.byId(ui.endedId) or nil
  if past and past.state == "ended" then
    return past, false
  end
  return nil, false
end

-- Kürzt einen Text auf die Breite (mit "…"); der volle Name steht im Tooltip
local function fitText(fs, text, width)
  fs:SetText(text)
  if fs:GetStringWidth() <= width then
    return
  end
  local chars = {}
  for ch in string.gmatch(text, "[^\128-\191][\128-\191]*") do
    chars[#chars + 1] = ch
  end
  local lo, hi = 1, #chars
  while lo < hi do
    local mid = math.ceil((lo + hi) / 2)
    fs:SetText(table.concat(chars, "", 1, mid) .. "…")
    if fs:GetStringWidth() <= width then
      lo = mid
    else
      hi = mid - 1
    end
  end
  fs:SetText(table.concat(chars, "", 1, lo) .. "…")
end

local function goldLabel(parent, kind)
  local fs = Theme.text(parent, kind or "note")
  Theme.textColor(fs, "title")
  return fs
end

---------------------------------------------------------------------------
-- Bauen
---------------------------------------------------------------------------

local function newButton(parent, width, tipFn, onClick)
  local button = Theme.button(parent, width, 22, function(...)
    ns.safe("farmwin:click", onClick, ...)
  end, "small")
  ns.Hub.kit.attachTip(button, tipFn)
  return button
end

local function newBlock(parent, x, y, w, tipFn, money)
  local block = CreateFrame("Frame", nil, parent)
  block:SetSize(w, 34)
  block:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
  block:EnableMouse(true)
  block.label = goldLabel(block)
  block.label:SetPoint("TOPLEFT", block, "TOPLEFT", 0, 0)
  block.label:SetWidth(w)
  pcall(block.label.SetMaxLines, block.label, 1)
  if money then
    block.money = Theme.money(block, "heading", 14)
    block.value = block.money.text
  else
    block.value = Theme.text(block, "heading")
  end
  block.value:SetPoint("TOPLEFT", block, "TOPLEFT", 0, -14)
  block.value:SetWidth(w)
  pcall(block.value.SetMaxLines, block.value, 1)
  ns.Hub.kit.attachTip(block, tipFn)
  return block
end

local function lootRowTip(row)
  local item = row.item
  if not item and not row.other then
    return nil
  end
  local page = ns.FarmPage
  if not page then
    return nil
  end
  local lines, link = page.tooltip({ kind = "loot", item = item, other = row.other })
  if item and not item.pending and SOURCE[item.src or ""] then
    local source = SOURCE[item.src]
    table.insert(lines, math.max(1, #lines), string.format(L.farmWinTipSrc, L[source[2]], L[source[1]]))
  end
  return lines, link
end

local function buildRows(list)
  ui.rows = {}
  for index = 1, VISIBLE do
    local row = CreateFrame("Button", nil, list)
    row:SetSize(LIST_W - 8, ROW_H)
    row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(index - 1) * ROW_H)
    pcall(row.RegisterForClicks, row, "LeftButtonUp", "RightButtonUp")
    row.alt = row:CreateTexture(nil, "BACKGROUND", nil, -4)
    row.alt:SetAllPoints(row)
    Theme.fill(row.alt, "listAlt")
    row.alt:SetShown(index % 2 == 0)
    row.icon = Theme.icon(row, 18)
    row.icon:SetPoint("LEFT", row, "LEFT", 2, 0)
    row.name = Theme.text(row, "line")
    row.name:SetPoint("LEFT", row, "LEFT", 26, 0)
    row.name:SetWidth(88)
    pcall(row.name.SetMaxLines, row.name, 1)
    row.count = Theme.text(row, "note")
    row.count:SetJustifyH("RIGHT")
    row.count:SetPoint("LEFT", row, "LEFT", 114, 0)
    row.count:SetWidth(44) -- 0.10.0: breit genug für "x1000"; 0.11.1: auch für "2 übrig"
    row.money = Theme.money(row, "line", 12)
    row.money.text:SetJustifyH("RIGHT")
    row.money.text:SetPoint("LEFT", row, "LEFT", 160, 0)
    row.money.text:SetWidth(84)
    pcall(row.money.text.SetMaxLines, row.money.text, 1)
    pcall(row.money.text.SetWordWrap, row.money.text, false)
    row.src = Theme.text(row, "note")
    row.src:SetJustifyH("CENTER")
    row.src:SetPoint("LEFT", row, "LEFT", 248, 0)
    row.src:SetWidth(16)
    Theme.rowHover(row)
    ns.Hub.kit.attachTip(row, function()
      return lootRowTip(row)
    end)
    row:SetScript("OnClick", function(_, button)
      ns.safe("farmwin:row", function()
        if button == "RightButton" and row.item and ns.FarmPage then
          ns.FarmPage.openMenu(row.item)
        end
      end)
    end)
    row:Hide()
    ui.rows[index] = row
  end
  -- Aufstellung je Gebiet: eine Kopfzeile und Zeilen mit Gebiet, Zeit, Wert und Gold pro Stunde
  ui.zrows = {}
  local function columns(row)
    row.name = Theme.text(row, "line")
    row.name:SetPoint("LEFT", row, "LEFT", 4, 0)
    row.name:SetWidth(86)
    pcall(row.name.SetMaxLines, row.name, 1)
    row.time = Theme.text(row, "line")
    row.time:SetJustifyH("RIGHT")
    row.time:SetPoint("LEFT", row, "LEFT", 90, 0)
    row.time:SetWidth(52)
    row.value = Theme.money(row, "line", 12)
    row.value.text:SetJustifyH("RIGHT")
    row.value.text:SetPoint("LEFT", row, "LEFT", 144, 0)
    row.value.text:SetWidth(66)
    row.rate = Theme.money(row, "line", 12)
    row.rate.text:SetJustifyH("RIGHT")
    row.rate.text:SetPoint("LEFT", row, "LEFT", 212, 0)
    row.rate.text:SetWidth(56)
  end
  ui.zhead = CreateFrame("Frame", nil, list)
  ui.zhead:SetSize(LIST_W - 8, ROW_H)
  ui.zhead:SetPoint("TOPLEFT", list, "TOPLEFT", 0, 0)
  ui.zhead.name = goldLabel(ui.zhead)
  ui.zhead.name:SetPoint("LEFT", ui.zhead, "LEFT", 4, 0)
  ui.zhead.name:SetWidth(86)
  ui.zhead.time = goldLabel(ui.zhead)
  ui.zhead.time:SetJustifyH("RIGHT")
  ui.zhead.time:SetPoint("LEFT", ui.zhead, "LEFT", 90, 0)
  ui.zhead.time:SetWidth(52)
  ui.zhead.value = goldLabel(ui.zhead)
  ui.zhead.value:SetJustifyH("RIGHT")
  ui.zhead.value:SetPoint("LEFT", ui.zhead, "LEFT", 144, 0)
  ui.zhead.value:SetWidth(66)
  ui.zhead.rate = goldLabel(ui.zhead)
  ui.zhead.rate:SetJustifyH("RIGHT")
  ui.zhead.rate:SetPoint("LEFT", ui.zhead, "LEFT", 212, 0)
  ui.zhead.rate:SetWidth(56)
  ui.zhead.line = ui.zhead:CreateTexture(nil, "BORDER")
  ui.zhead.line:SetPoint("BOTTOMLEFT", ui.zhead, "BOTTOMLEFT", 0, 0)
  ui.zhead.line:SetPoint("BOTTOMRIGHT", ui.zhead, "BOTTOMRIGHT", 0, 0)
  ui.zhead.line:SetHeight(1)
  Theme.fill(ui.zhead.line, "listLine")
  ui.zhead:Hide()
  for index = 1, VISIBLE - 1 do
    local row = CreateFrame("Frame", nil, list)
    row:SetSize(LIST_W - 8, ROW_H)
    row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -index * ROW_H)
    row:EnableMouse(true)
    row.alt = row:CreateTexture(nil, "BACKGROUND", nil, -4)
    row.alt:SetAllPoints(row)
    Theme.fill(row.alt, "listAlt")
    row.alt:SetShown((index + 1) % 2 == 0)
    columns(row)
    Theme.rowHover(row)
    ns.Hub.kit.attachTip(row, function()
      return row.entry and { row.entry.unknown and L.farmTipWinUnknown or L.farmTipWinArea } or nil
    end)
    row:Hide()
    ui.zrows[index] = row
  end
end

local function build()
  local frame = CreateFrame("Frame", "GoalHubFarmFrame", UIParent)
  ui.frame = frame
  frame:SetSize(WIDTH, 460)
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
    frame:SetPoint("TOP", UIParent, "TOP", 0, -150)
  end
  ui.parts = Theme.window(frame, {
    alpha = 0.95, head = true, title = true, close = true, titleX = 34,
    onClose = function()
      Tiny.dismiss()
    end,
  })
  ns.Hub.kit.attachTip(ui.parts.close, function()
    return L.farmTipWinClose
  end)
  -- Kopf: Symbol (Klick öffnet den Reiter Farmen), Titel, Einklappen
  local center = Theme.book() and ui.parts.headCenter or -13 -- Mitte der Kopfleiste: Symbol, Titel und Knöpfe sitzen auf einer Linie
  ui.bag = Theme.refined() and ns.Fieldbook.icon(frame, "kompass", 9, -center - 10, 20, 20) or Theme.icon(frame, 20, BAG_ICON)
  local bagX = 9
  if not Theme.refined() then ui.bag:SetPoint("TOPLEFT", frame, "TOPLEFT", bagX, center + 10) end
  ui.bagButton = CreateFrame("Button", nil, frame)
  ui.bagButton:SetSize(22, 22)
  ui.bagButton:SetPoint("TOPLEFT", frame, "TOPLEFT", bagX - 1, center + 11)
  ui.bagButton:SetScript("OnClick", function()
    ns.safe("farmwin:open", function()
      ns.Hub.openTab("farm")
    end)
  end)
  ns.Hub.kit.attachTip(ui.bagButton, function()
    return L.farmTipWinOpen
  end)
  ui.line = Theme.text(frame, "bodyStrong")
  ui.line:SetPoint("LEFT", frame, "TOPLEFT", 34, center)
  ui.line:SetWidth(WIDTH - 34 - 60)
  pcall(ui.line.SetMaxLines, ui.line, 1)
  ui.fold = Theme.button(frame, 20, 18, function()
    ns.safe("farmwin:fold", function()
      settings().tinyCollapsed = settings().tinyCollapsed ~= true
      Tiny.layout()
    end)
  end, "icon")
  ui.fold.setText = function(text)
    setLabel(ui.fold, text)
  end
  if Theme.book() then
    -- 0.10.1: im Aussehen Dunkel ein Symbol statt eines Zeichens (Plus = ausklappen, Minus = einklappen), gleich groß wie der Schließen-Knopf
    ui.fold:SetSize(22, 22)
    ui.fold.setText = function(text)
      Skin.glyph(ui.fold, (text == Theme.NEXT or text == "+") and "plus" or "minus")
    end
    ui.fold:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -29, center + 11)
    Skin.raise(ui.fold, frame)
  else
    ui.fold:SetPoint("TOPRIGHT", frame, "TOPRIGHT", Theme.warm() and -26 or -30, -4)
  end
  ns.Hub.kit.attachTip(ui.fold, function()
    return settings().tinyCollapsed == true and L.farmTipWinUnfold or L.farmTipWinFold
  end)
  -- Körper (wird beim Einklappen versteckt)
  local body = CreateFrame("Frame", nil, frame)
  ui.body = body
  body:SetAllPoints(frame)
  ui.zone = Theme.text(body, "bodyStrong")
  ui.zone:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, -33)
  ui.zone:SetWidth(WIDTH - 2 * PAD)
  pcall(ui.zone.SetMaxLines, ui.zone, 1)
  ui.state = Theme.text(body, "bodyStrong")
  ui.state:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, -56)
  ui.state:SetWidth(120)
  ui.clock = Theme.text(body, "clock") -- 0.10.1 Feinschliff: im Aussehen Dunkel die größte Zahl des Fensters
  ui.clock:SetJustifyH("RIGHT")
  ui.clock:SetPoint("TOPRIGHT", body, "TOPRIGHT", -PAD, -50)
  ui.clock:SetWidth(160)
  local half = math.floor((WIDTH - 2 * PAD - 8) / 2)
  local x2 = PAD + half + 8
  ui.items = newBlock(body, PAD, 78, half, function()
    return L.farmTipTileItems
  end)
  ui.itemsHour = newBlock(body, x2, 78, half, function()
    return L.farmTipTileItemsHour
  end)
  ui.lootValue = newBlock(body, PAD, 116, half, function()
    return L.farmTipTileLoot
  end, true)
  ui.goldHour = newBlock(body, x2, 116, half, function()
    local tip = string.format(L.farmTipWinGoldHour, settings().spend and L.farmSpendOnSentence or L.farmSpendOffSentence)
    if (cached.stats.lootValue or 0) > 0 then
      return { tip, L.farmTipWinEstimated } -- 0.11.1: der Beutewert steckt drin, er ist geschätzt
    end
    return tip
  end, true)
  local function moneyRow(y, tipKey)
    local row = CreateFrame("Frame", nil, body)
    row:SetSize(WIDTH - 2 * PAD, 16)
    row:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, -y)
    row:EnableMouse(true)
    row.label = goldLabel(row, "line")
    row.label:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.label:SetWidth(150)
    pcall(row.label.SetMaxLines, row.label, 1)
    row.money = Theme.money(row, "line", 12)
    row.money.text:SetJustifyH("RIGHT")
    row.money.text:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.money.text:SetWidth(120)
    ns.Hub.kit.attachTip(row, function()
      return L[tipKey]
    end)
    return row
  end
  ui.coins = moneyRow(158, "farmTipTileCoins")
  ui.vendor = moneyRow(176, "farmTipTileVendor")
  ui.space, ui.ammo = Theme.text(body, "line"), Theme.text(body, "line")
  for _, line in ipairs({ ui.space, ui.ammo }) do
    line:SetWidth(LIST_W)
    pcall(line.SetWordWrap, line, true)
    pcall(line.SetMaxLines, line, 2)
    line:Hide()
  end
  -- Trennlinie zwischen Zahlenblock und Liste (Dunkel: eine schlichte Goldlinie, die zu den Enden ausläuft; Tiny.layout verankert sie)
  if Theme.book() then
    ui.divider = Skin.divider(body, WIDTH - 2 * PAD, 6)
  end
  -- Liste
  local list = CreateFrame("Frame", nil, body)
  ui.list = list
  list:SetSize(LIST_W, LIST_H)
  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, delta)
    ns.safe("farmwin:wheel", function()
      Tiny.scroll(-(tonumber(delta) or 0))
    end)
  end)
  ui.back = list:CreateTexture(nil, "BACKGROUND", nil, -5)
  ui.back:SetAllPoints(list)
  Theme.fill(ui.back, "listTrack")
  buildRows(list)
  ui.empty = Theme.text(list, "line")
  ui.empty:SetPoint("TOPLEFT", list, "TOPLEFT", 10, -10)
  ui.empty:SetWidth(LIST_W - 28)
  pcall(ui.empty.SetWordWrap, ui.empty, true)
  ui.sbTrack = list:CreateTexture(nil, "BORDER")
  ui.sbTrack:SetSize(3, LIST_H - 4)
  ui.sbTrack:SetPoint("TOPRIGHT", list, "TOPRIGHT", -2, -2)
  Theme.fill(ui.sbTrack, "listLine")
  ui.sbThumb = list:CreateTexture(nil, "ARTWORK")
  ui.sbThumb:SetSize(3, 20)
  ui.sbThumb:SetPoint("TOPRIGHT", list, "TOPRIGHT", -2, -2)
  Theme.fill(ui.sbThumb, "listThumb")
  ui.footer = Theme.text(body, "note")
  ui.footer:SetWidth(WIDTH - 2 * PAD)
  pcall(ui.footer.SetMaxLines, ui.footer, 1)
  -- 0.16.0: der Live-Tipp unter den Knöpfen (höchstens zwei Zeilen, nur solange er gilt)
  ui.tip = Theme.text(body, "note")
  ui.tip:SetWidth(WIDTH - 2 * PAD)
  pcall(ui.tip.SetWordWrap, ui.tip, true)
  pcall(ui.tip.SetMaxLines, ui.tip, 2)
  ui.tip:Hide()
  -- Knöpfe
  local bw = math.floor((WIDTH - 2 * PAD - 3 * 4) / 4)
  ui.start = newButton(body, bw, function()
    return Tiny.isLive() and L.farmTipEnd or L.farmTipStart
  end, function()
    local s, live = pick()
    if live then
      local stopped = ns.Farm.stop()
      if stopped and ns.FarmPage and ns.FarmPage.askRename then
        ns.FarmPage.askRename(stopped.id)
      end
    else
      local started, err = ns.Farm.start()
      if not started then
        ns.print(L[err] or L.farmErrNoData)
      end
    end
    Tiny.refreshNow()
  end)
  ui.pause = newButton(body, bw, function()
    local s, live = pick()
    if not live then
      return L.farmTipWinPauseOff
    end
    return s.state == "paused" and L.farmTipResume or L.farmTipPause
  end, function()
    local s, live = pick()
    if live and s.state == "running" then
      ns.Farm.pause()
    elseif live then
      ns.Farm.resume()
    end
    Tiny.refreshNow() -- ein Klick zeigt sich sofort (nicht erst im nächsten Takt)
  end)
  ui.reset = newButton(body, bw, function()
    return Tiny.isLive() and L.farmTipWinReset or L.farmTipWinResetOff
  end, function()
    local s, live = pick()
    if not (s and live) then
      return
    end
    local id = s.id
    if ns.GoalBar and ns.GoalBar.dialog then
      ns.GoalBar.dialog({
        text = L.farmDlgWinReset, hint = L.farmDlgWinResetHint, edit = false, yes = L.farmBtnResetYes,
        onYes = function()
          ns.Farm.reset(id)
          ui.offset = 0
          Tiny.refreshNow()
        end,
      })
    end
  end)
  ui.areasButton = newButton(body, bw, function()
    return ui.areas and L.farmTipWinLootBtn or L.farmTipWinAreas
  end, function()
    ui.areas = not ui.areas
    ui.offset = 0
    Tiny.refreshNow()
  end)
  for index, button in ipairs({ ui.start, ui.pause, ui.reset, ui.areasButton }) do
    button.goalhubX = PAD + (index - 1) * (bw + 4)
    button:SetPoint("TOPLEFT", body, "TOPLEFT", button.goalhubX, 0) -- die Höhe setzt Tiny.layout
  end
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

---------------------------------------------------------------------------
-- Anordnen und Schreiben
---------------------------------------------------------------------------

function Tiny.isLive()
  local _, live = pick()
  return live
end

-- Ordnet das Fenster an: eingeklappt oder offen, mit oder ohne Zeile "Verkauf beim Händler"
function Tiny.layout()
  if not ui.frame then
    return
  end
  local folded = settings().tinyCollapsed == true
  ui.body:SetShown(not folded)
  ui.parts.title:SetShown(not folded)
  ui.line:SetShown(folded)
  ui.fold.setText(folded and (Theme.warm() and Theme.NEXT or "+") or (Theme.warm() and Theme.PREV or "-"))
  if Theme.refined() then
    if ns.FarmJournal.mini(ui, folded) then return end
    ui.frame:SetWidth(WIDTH)
  end
  if folded then
    ui.frame:SetHeight(FOLDED_HEIGHT)
    return
  end
  local stats = cached.stats or ZERO
  local withVendor = (stats.vendor or 0) > 0
  ui.vendor:SetShown(withVendor)
  local listTop = (withVendor and 200 or 182) + (ui.divider and 4 or 0) -- Dunkel: Platz für die feine Trennlinie zwischen Zahlenblock und Liste
  local tiles = ns.FarmSupplies.tiles(ui.session)
  for i, line in ipairs({ ui.space, ui.ammo }) do
    local tile = tiles[i]
    line:SetShown(tile ~= nil)
    if tile then
      line:SetText(tile.label .. "  ·  " .. tile.value)
      Theme.textColor(line, tile.first and "farmPause" or "text")
      local height = math.min(34, math.max(16, math.ceil(line:GetStringHeight() or 0)))
      line:SetHeight(height)
      line:ClearAllPoints()
      line:SetPoint("TOPLEFT", ui.body, "TOPLEFT", PAD, -(listTop - (ui.divider and 10 or 5)))
      listTop = listTop + height + 2
    end
  end
  if ui.divider then
    ui.divider:ClearAllPoints()
    ui.divider:SetPoint("TOPLEFT", ui.body, "TOPLEFT", PAD, -(listTop - 9))
  end
  ui.list:ClearAllPoints()
  ui.list:SetPoint("TOPLEFT", ui.body, "TOPLEFT", PAD, -listTop)
  local footerY = listTop + LIST_H + 4
  ui.footer:ClearAllPoints()
  ui.footer:SetPoint("TOPLEFT", ui.body, "TOPLEFT", PAD, -footerY)
  local buttonY = footerY + 18
  for _, button in ipairs({ ui.start, ui.pause, ui.reset, ui.areasButton }) do
    button:ClearAllPoints()
    button:SetPoint("TOPLEFT", ui.body, "TOPLEFT", button.goalhubX, -buttonY)
  end
  local extra = 0
  local tip = ns.Farm.activeTip()
  if tip then
    ui.tip:SetText(string.format(L.farmTipLine, tip))
    ui.tip:SetHeight(28)
    ui.tip:ClearAllPoints()
    ui.tip:SetPoint("TOPLEFT", ui.body, "TOPLEFT", PAD, -(buttonY + 28))
    ui.tip:Show()
    extra = 30
  else
    ui.tip:SetText("")
    ui.tip:Hide()
  end
  ui.frame:SetHeight(buttonY + 22 + (Theme.book() and 16 or 10) + extra) -- Dunkel: etwas mehr Luft über dem unteren Rahmen
end

local function setMoney(block, copper, short)
  block.money.set(copper, short)
end

-- Schreibt Uhr und Raten (nur Zeit und die gemerkten Zahlen, nichts aus dem Spiel). Unter einer Minute gibt es noch keine Rate.
local function writeClock(s)
  local stats = cached.stats or ZERO
  local seconds = ns.Farm.seconds(s)
  local rate, itemRate
  if seconds >= 60 then
    rate = math.floor((stats.total or 0) / seconds * 3600) -- zuerst teilen: so läuft keine Ganzzahl über
    itemRate = math.floor((stats.itemCount or 0) / seconds * 3600)
  end
  ui.clock:SetText(ns.Farm.clockHMS(seconds))
  local estimated = (stats.lootValue or 0) > 0 -- 0.11.1: mit Beutewert ist die Rate geschätzt (eingeklappt ein "~" davor, im Block steht es dabei)
  if Theme.refined() and settings().tinyCollapsed and s.state ~= "ended" then
    if ns.inCombat() then return end -- letzten Wert halten, nicht zur alten Bruttorate springen
    local live = ns.FarmJournal.summary(s)
    ui.line:SetText(string.format(L.farmTinyLine, live.rate and ("~" .. ns.Farm.shortMoney(live.rate)) or L.farmDash, ns.Farm.shortMoney(live.total), ns.Farm.clockText(seconds)))
  else
    ui.line:SetText(string.format(L.farmTinyLine, rate and ((estimated and "~" or "") .. ns.Farm.shortMoney(rate)) or L.farmDash, ns.Farm.shortMoney(stats.total or 0), ns.Farm.clockText(seconds)))
  end
  if Theme.refined() then
    local cost = settings().spend and L.fbReportNet or L.fbReportGross
    ui.goldHour.label:SetText(string.format(L.fbDetailRate, estimated and "~" or "", cost))
  else
    ui.goldHour.label:SetText(estimated and string.format(L.farmWinGoldHourEst, L.farmWinGoldHour) or L.farmWinGoldHour)
  end
  if rate then
    setMoney(ui.goldHour, rate, true)
    ui.itemsHour.value:SetText(ns.formatNumber(itemRate))
  else
    ui.goldHour.money.text:SetText(L.farmDash)
    ui.itemsHour.value:SetText(L.farmDash)
  end
end

local function writeAreas(s)
  local zones = ns.Farm.zones(s)
  local first = ui.offset + 1
  ui.zhead.name:SetText(L.farmWinColArea)
  ui.zhead.time:SetText(L.farmWinColTime)
  ui.zhead.value:SetText(L.farmWinColValue)
  ui.zhead.rate:SetText(L.farmWinColRate)
  for index, row in ipairs(ui.zrows) do
    local entry = zones[first + index - 1]
    row.entry = entry
    row:SetShown(entry ~= nil)
    if entry then
      fitText(row.name, entry.unknown and L.farmWinUnknown or entry.name, 84) -- der Name des Gebiets kommt aus dem Spiel
      row.time:SetText(ns.Farm.durationText(entry.seconds))
      row.value.set(entry.value, true)
      if entry.perHour then
        row.rate.set(entry.perHour, true)
      else
        row.rate.text:SetText(L.farmDash)
      end
    end
  end
  return #zones, VISIBLE - 1
end

local function writeLoot(s)
  local stats = cached.stats or ZERO
  local list = stats.items or {}
  local total = #list + ((stats.other and (stats.other.count or 0) > 0) and 1 or 0)
  local first = ui.offset + 1
  for index, row in ipairs(ui.rows) do
    local item = list[first + index - 1]
    local other = (not item and first + index - 1 == #list + 1) and stats.other or nil
    row.item, row.other = item, (other and (other.count or 0) > 0) and other or nil
    row:SetShown(item ~= nil or row.other ~= nil)
    if item then
      row.icon:SetTexture(item.icon or ((not ns.inCombat()) and Compat.itemIcon(item.id)) or GENERIC_ICON) -- im Kampf liest GoalHub kein Symbol
      Theme.tintIcon(row.icon, item.quality)
      fitText(row.name, item.name or string.format(L.itemN, tostring(item.id)), 86) -- der Name kommt aus dem Spiel
      row.name:SetTextColor(Theme.qualityTextRGB(item.quality))
      -- 0.11.1: Menge und Wert passen zusammen: ist etwas verkauft, steht "2 übrig" neben dem Restwert (nicht "x10"); der Tooltip sagt "8 verkauft, 2 übrig"
      if (item.sold or 0) > 0 then
        row.count:SetText(string.format(L.farmWinLeft, item.net or 0))
      else
        row.count:SetText(item.count > 1 and string.format(L.farmWinCount, item.count) or "")
      end
      if Theme.refined() and (item.pending or (item.value == 0 and (item.src == "none" or item.src == nil))) then
        row.money.text:SetText(L.farmDash)
      else
        row.money.set(item.value, item.value >= 10000) -- ab 1 Gold ohne Kupfer, damit nichts umbricht
      end
      local source = (not item.pending) and SOURCE[item.src or ""] or nil
      row.src:SetText(item.pending and "…" or (source and L[source[2]] or ""))
      Theme.textColor(row.src, source and source[3] or "farmSrcVendor")
    elseif row.other then
      row.icon:SetTexture(GENERIC_ICON)
      Theme.tintIcon(row.icon, nil)
      fitText(row.name, string.format(L.farmOtherTitle, row.other.count or 0), 86)
      Theme.textColor(row.name, "text")
      row.count:SetText("")
      row.money.set(row.other.value or 0, (row.other.value or 0) >= 10000)
      row.src:SetText("")
    end
  end
  return total, VISIBLE
end

-- Schreibt die Liste (Beute oder Gebiete) mit Bildlaufleiste und Fußzeile
function Tiny.drawList(s)
  if not ui.frame or not s then
    return
  end
  local total, visible
  local areas = ui.areas == true
  ui.zhead:SetShown(areas)
  if areas then
    for _, row in ipairs(ui.rows) do
      row:Hide()
    end
    total, visible = writeAreas(s)
  else
    for _, row in ipairs(ui.zrows) do
      row:Hide()
    end
    total, visible = writeLoot(s)
  end
  local maxOffset = math.max(0, total - visible)
  if ui.offset > maxOffset then
    ui.offset = maxOffset
    return Tiny.drawList(s)
  end
  ui.empty:SetShown(not areas and total == 0)
  ui.empty:SetText(L.farmWinEmpty)
  if areas then
    ui.footer:SetText(string.format(L.farmWinAreasNote, settings().spend and L.farmSpendOnTag or L.farmSpendOffTag))
  elseif total == 0 then
    ui.footer:SetText("")
  elseif total <= visible then
    ui.footer:SetText(string.format(L.farmWinListFew, total))
  else
    ui.footer:SetText(string.format(L.farmWinListInfo, ui.offset + 1, math.min(total, ui.offset + visible), total))
  end
  -- Bildlaufleiste
  local scrolls = total > visible
  ui.sbTrack:SetShown(scrolls)
  ui.sbThumb:SetShown(scrolls)
  if scrolls then
    local track = LIST_H - 4
    local thumb = math.max(14, math.floor(track * visible / total))
    ui.sbThumb:SetHeight(thumb)
    ui.sbThumb:ClearAllPoints()
    ui.sbThumb:SetPoint("TOPRIGHT", ui.list, "TOPRIGHT", -2, -2 - math.floor((track - thumb) * ui.offset / maxOffset))
  end
  ui.total, ui.visible = total, visible
end

-- Mausrad: step Zeilen (1 = nach unten)
function Tiny.scroll(step)
  if not ui.frame or not ui.session then
    return
  end
  local maxOffset = math.max(0, (ui.total or 0) - (ui.visible or VISIBLE))
  ui.offset = math.max(0, math.min(maxOffset, ui.offset + step))
  Tiny.drawList(ui.session)
end

-- Liest die Zahlen der Sitzung neu (nie im Kampf) und schreibt alles
function Tiny.update()
  local s, live = pick()
  ui.session = s
  if not ui.frame or not s then
    return
  end
  local inCombat = ns.inCombat()
  if not inCombat or cached.id ~= s.id then
    if not inCombat then
      cached.stats = ns.Farm.stats(s)
      cached.id = s.id
    else
      cached.stats, cached.id = ZERO, s.id
    end
  end
  local stats = cached.stats
  do -- 0.10.0: Zustand und Beschriftungen sind nur Addon-Daten und werden auch im Kampf geschrieben (sonst bleibt "Stopp" stehen)
    local state = (not live) and "farmStateEnd" or (s.state == "paused" and "farmStatePause" or "farmStateRun")
    ui.state:SetText(L[state])
    Theme.textColor(ui.state, (not live) and "farmEnd" or (s.state == "paused" and "farmPause" or "farmRun"))
    ui.zone:SetText(s.zcur or s.zone or ns.Farm.lastZone or L.farmZoneUnknown) -- der Name des Gebiets kommt aus dem Spiel
    ui.parts.title:SetText(L.farmWinTitle)
    ui.items.label:SetText(L.farmTileItems)
    ui.items.value:SetText(ns.formatNumber(stats.itemCount or 0))
    ui.itemsHour.label:SetText(L.farmTileItemsHour)
    ui.lootValue.label:SetText(L.farmTileLoot)
    setMoney(ui.lootValue, stats.lootValue or 0, true)
    ui.coins.label:SetText(L.farmWinCoins)
    ui.coins.money.set(stats.coins or 0, false)
    ui.vendor.label:SetText(L.farmTileVendor)
    ui.vendor.money.set(stats.vendor or 0, false)
    setLabel(ui.start, live and L.farmWinStop or L.farmWinStart)
    setLabel(ui.pause, (live and s.state == "paused") and L.farmBtnResume or L.farmBtnPause)
    setLabel(ui.reset, L.farmWinReset)
    setLabel(ui.areasButton, ui.areas and L.farmWinLootBtn or L.farmWinAreas)
    Compat.callMethod(ui.pause, "SetEnabled", live)
    Compat.callMethod(ui.reset, "SetEnabled", live)
    Tiny.layout()
    if not inCombat and ui.body:IsShown() then
      Tiny.drawList(s) -- nur die Liste liest die Zahlen der Sitzung
    end
  end
  writeClock(s)
end

-- Jede Sekunde nur die Uhr, die Raten und (bei "Gebiete") die Zeiten; die Zahlen der Sitzung kommen bei einer Änderung (Tiny.refresh)
function Tiny.tick()
  local s = ui.session
  if not ui.frame or not s or not ui.frame:IsShown() then
    return
  end
  if Theme.refined() and ui.compact and ui.compact.frame:IsShown() then
    ns.FarmJournal.miniClock(ui)
    return
  end
  writeClock(s)
  if ui.areas and settings().tinyCollapsed ~= true then
    writeAreas(s)
  end
end

-- Zurücksetzen gibt der Sitzung eine neue Nummer: ein weggeklicktes Fenster wandert mit
function Tiny.moveDismissed(oldId, newId)
  if oldId and ui.dismissedId == oldId then
    ui.dismissedId = newId
  end
  if oldId and ui.endedId == oldId then
    ui.endedId = newId
  end
end

-- Schließen mit × (kommt bei der nächsten Sitzung wieder)
function Tiny.dismiss()
  local s = ui.session
  ui.dismissedId = s and s.id or nil
  if ui.frame then
    ui.frame:Hide()
  end
end

-- /goalhub farm fenster: zeigt oder versteckt das Fenster. Liefert false, wenn es keine Sitzung zum Zeigen gibt.
function Tiny.toggle()
  if ui.frame and ui.frame:IsShown() then
    Tiny.dismiss()
    return true
  end
  ui.dismissedId = nil
  if settings().tiny == false then
    ns.print(L.farmWinOffNote) -- 0.10.0: sonst tut der Befehl scheinbar nichts
    return false
  end
  if not pick() then
    local newest = ns.Farm.list()[1] -- 0.10.0: gibt es nichts zu zeigen, die neueste Sitzung nehmen
    if newest and newest.state == "ended" then
      ui.endedId = newest.id
    end
  end
  if not pick() then
    ns.print(L.farmHelpWindow)
    return false
  end
  Tiny.refreshNow()
  return true
end

-- 0.15.1 (Vorführmodus): gibt es etwas zu zeigen (eine laufende oder die neueste beendete Sitzung, und das Fenster ist nicht ausgeschaltet)?
function Tiny.canPreview()
  if not ns.db or settings().tiny == false then
    return false
  end
  if pick() then
    return true
  end
  local newest = ns.Farm.list()[1]
  return newest ~= nil and newest.state == "ended"
end

-- Zeigt das Fenster zum Ansehen, ohne etwas zu ändern. Liefert einen Merker für Tiny.previewEnd (oder nil, wenn es nichts zu zeigen gibt).
function Tiny.preview()
  if not Tiny.canPreview() then
    return nil
  end
  local token = { dismissed = ui.dismissedId, ended = ui.endedId }
  ui.dismissedId = nil
  if not pick() then
    ui.endedId = ns.Farm.list()[1].id
  end
  Tiny.refreshNow()
  return token
end

-- Stellt den Zustand von vorher wieder her (weggeklickt oder nicht, welche beendete Sitzung)
function Tiny.previewEnd(token)
  if type(token) ~= "table" then
    return
  end
  ui.dismissedId, ui.endedId = token.dismissed, token.ended
  Tiny.refresh()
end

-- Zeigt oder verbirgt das Fenster je nach Sitzung und Einstellung
function Tiny.refresh()
  local s = ns.db and pick() or nil
  if not (s and settings().tiny ~= false) or ui.dismissedId == s.id then
    if ui.frame then
      ui.frame:Hide()
    end
    return
  end
  if not ui.frame then
    build()
  end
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
