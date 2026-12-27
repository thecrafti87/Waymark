local ADDON, ns = ...

-- Verkaufsbilanz je Charakter und Markt. stats(id) und list() liefern Kopien mit
-- id, name, sold/returned (Briefe), lastPrice (Brutto je Stück in Kupfer oder nil).
-- lastExpires: Ablauf der letzten Verkaufsmail in Unix-Sekunden, kein Verkaufszeitpunkt.
-- net: Summe der Verkäufe nach Gebühr ohne Kaution (nil bei unklarer Rechnung).
-- streak: Retouren sicher nach dem letzten möglichen Verkauf (Ablaufzeit als Näherung).
-- Namen ohne Link bleiben unter "name:<Name>", außer bei bestätigter Stapelware
-- mit exakter Rückprüfung und ohne bekannte Namenskollision. Kein globaler Itemkatalog.
-- Nur offene Post, keine Brieftexte oder Spielernamen. In Forever noch zu prüfen.
-- Ohne Brief-ID zählt die höchste gleichzeitig sichtbare Anzahl gleicher Belege
-- mit gleichem Ablaufzeitpunkt (2 Minuten Toleranz). Ersatz kann unterzählen.
-- Max. 500 Belege je Markt, aktive Briefe werden nie verdrängt.

local C = ns.Compat
local Ledger = {}
ns.Ledger = Ledger
local LIMIT, TOLERANCE = 500, 120

local function records(create)
  local chars = ns.db and ns.db.chars
  local char = type(chars) == "table" and chars[ns.charKey()]
  if type(char) ~= "table" then return end
  local market = ns.Prices.marketKey()
  if not market or string.find(market, "?", 1, true) then return end
  if char.ledger ~= nil and type(char.ledger) ~= "table" then return end
  if create then
    char.ledger = char.ledger or {}
    char.ledger[market] = char.ledger[market] or {}
  end
  local rows = char.ledger and char.ledger[market]
  if type(rows) == "table" then return rows end
end

local function integer(v)
  return C.num(v) and v >= 0 and v < 1e15 and v == math.floor(v)
end

local function stackID(name)
  local ok, id = C.try("C_Item.GetItemInfoInstant", name)
  if not ok or not integer(id) or id == 0 then return end
  local found, title, link, _, _, _, _, _, stack, equip = C.try("C_Item.GetItemInfo", id)
  if found and C.str(title) == name and C.idFromLink(C.str(link)) == id
      and integer(stack) and stack > 1 and C.str(equip) == "" then return id end
end

local function returned(subject, name)
  for _, key in ipairs({ "AUCTION_EXPIRED_MAIL_SUBJECT", "AUCTION_REMOVED_MAIL_SUBJECT" }) do
    local fmt = C.globalString(key)
    if fmt and string.find(fmt, "%s", 1, true) then
      local ok, text = pcall(string.format, fmt, name)
      if ok and text == subject then return true end
    end
  end
end

local function read(i, now)
  local ok, _, _, sender, subject, money, cod, days, items, _, bounced, _, reply = C.try("GetInboxHeaderInfo", i)
  if not ok or not integer(money) or not integer(cod) or cod ~= 0 or not C.num(days)
      or not (days > 0 and days <= 31) or C.flag(bounced) ~= false or C.flag(reply) ~= false then return end
  local expires = math.floor(now + days * 86400)
  -- C.try stellt den Erfolgswert voran. Rechnung: 4 Gebot, 5 Sofortkauf,
  -- 6 Kaution, 7 Gebühr, 8 ausstehendes Geld, 11 Stückzahl, 12 Warenauktion.
  local valid, kind, title, _, bid, _, deposit, fee, delay, _, _, count, commerce = C.try("GetInboxInvoiceInfo", i)
  if not valid or C.isSecret(kind) or C.isSecret(items) then return end
  if kind == "seller" and money > 0 and (not items or items == 0) then
    local name = C.str(title)
    if not name or name == "" or #name > 512 then return end
    local id = string.match(name, "|Hitem:(%d+)[:|]")
    if id then
      id = tonumber(id)
      name = string.match(name, "|h%[(.-)%]|h")
      if not name or not integer(id) or id <= 0 then return end
    else
      id = "name:" .. name
    end
    if C.isSecret(delay) or (delay ~= nil and delay ~= 0) then return end
    local price, net, candidate
    if integer(bid) and bid > 0 and integer(deposit) and integer(fee) then
      if fee > bid or bid - fee + deposit ~= money then return end
      net = bid - fee
      if integer(count) and count > 0 and bid % count == 0 then price = bid / count end
    end
    if type(id) == "string" and C.flag(commerce) then candidate = stackID(name) end
    return { id = id, name = name, expires = expires, money = money, price = price, net = net, candidate = candidate }
  end
  if kind ~= nil or money ~= 0 or items ~= 1 or not C.str(sender) or sender == ""
      or (sender ~= C.globalString("AUCTION_HOUSE") and sender ~= "Auktionshaus" and sender ~= "Auction House") then return end
  local found, name, id = C.try("GetInboxItem", i, 1)
  if found and integer(id) and id > 0 and C.str(name) and name ~= "" and #name <= 512 and returned(C.str(subject), name) then
    return { id = id, name = name, expires = expires, money = 0 }
  end
end

local function scan()
  local ok, count = C.try("GetInboxNumItems")
  if not ok or not integer(count) or count == 0 then return end
  local rows = records(true)
  if not rows then return end
  local now, used = time(), {}
  for i = 1, math.min(count, 100) do
    local entry = read(i, now)
    if entry then
      local match, oldest
      for j, old in ipairs(rows) do
        if not used[j] and old.id == entry.id and old.money == entry.money
            and math.abs(old.expires - entry.expires) <= TOLERANCE then
          match = j
          break
        end
        if old.expires + TOLERANCE < now and (not oldest or old.expires < rows[oldest].expires) then
          oldest = j
        end
      end
      if match and entry.candidate then
        local old = rows[match]
        if old.candidate == nil then old.candidate = entry.candidate end
        if old.candidate ~= entry.candidate then old.candidate = false end
      end
      if not match then
        match = #rows < LIMIT and (#rows + 1) or oldest
        if match then rows[match] = entry end
      end
      if match then used[match] = true end
    end
  end
end

local function summary(filter)
  local result, byID, latest = {}, {}, {}
  if ns.inCombat() then return result end
  local rows = records(false) or {}
  local known, possible = {}, {}
  -- Rohschlüssel bleiben stabil, auch wenn der Itemcache erst später gefüllt ist.
  for _, row in ipairs(rows) do
    local id = type(row.id) == "number" and row.id or row.candidate
    if id ~= nil then
      if known[row.name] == nil then known[row.name] = id end
      if known[row.name] ~= id then known[row.name] = false end
    end
    if row.money > 0 and type(row.id) == "string" then
      possible[row.name] = math.max(possible[row.name] or 0, row.expires)
    end
  end
  for _, row in ipairs(rows) do
    local id = row.candidate and known[row.name] or row.id
    if not filter or filter == id then
      local s = byID[id]
      if not s then
        s = { id = id, name = row.name, sold = 0, returned = 0, streak = 0, net = 0 }
        byID[id], result[#result + 1] = s, s
      end
      if row.money == 0 then
        s.returned = s.returned + 1
      else
        s.sold = s.sold + 1
        s.net = s.net and row.net and s.net + row.net
        if not latest[id] or row.expires > latest[id] then
          latest[id], s.lastPrice = row.expires, row.price
          s.lastExpires = C.num(row.expires)
        elseif row.expires == latest[id] and row.price ~= s.lastPrice then
          s.lastPrice = nil
        end
      end
    end
  end
  for _, row in ipairs(rows) do
    local s = byID[row.id]
    if s and row.money == 0 then
      local last = math.max(latest[row.id] or 0, possible[row.name] or 0)
      if row.expires > last + TOLERANCE then s.streak = s.streak + 1 end
    end
  end
  return result
end

function Ledger.stats(id)
  if ns.inCombat() or C.isSecret(id) then return { sold = 0, returned = 0, streak = 0 } end
  if C.num(id) or C.str(id) then
    local s = summary(id)[1]
    if s then return s end
  end
  return { id = id, sold = 0, returned = 0, streak = 0, net = 0 }
end

function Ledger.list()
  return summary()
end

-- Snapshot erfasst auch das Öffnen per Interaktionsfenster und filtert
-- Posteingangsänderungen bei geschlossenem Briefkasten.
ns.addHook("mailUpdated", function()
  if ns.inCombat() or ns.dbReadOnly or not C.has("GetInboxInvoiceInfo") then return end
  -- Ein Interaktionsfenster allein meldet sich manchmal vor dem Briefkasten.
  if ns.Snapshot.state.mailOpen and ns.Act.gameShown("MailFrame") ~= false then scan() end
end)
