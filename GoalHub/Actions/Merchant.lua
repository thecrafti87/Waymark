local ADDON, ns = ...

-- Händler (0.4.0): Plunder verkaufen und Einkaufsliste abarbeiten.
-- GoalHub schaut erst 0,5 Sekunden nach dem Öffnen nach (hat ein anderes Addon den Plunder da schon verkauft,
-- bietet GoalHub nichts an). Verkauft und gekauft wird nur auf Klick, nie im Kampf, nie ungefragt.

local Compat = ns.Compat
local L = ns.L
local Act = ns.Act
local Dock = ns.Dock
local Shopping = ns.Shopping

local Merchant = { open = false, generation = 0 }
ns.Merchant = Merchant

local OPEN_DELAY = 0.5 -- Verträglichkeit mit anderen Addons
local PER_BATCH = 12 -- so viele Verkäufe je Schub, sonst drosselt das Spiel
local MAX_BUY_CALLS = 12
local EVENTS = { "MERCHANT_SHOW", "MERCHANT_CLOSED" }
local QUEST_CLASS = 12 -- Annahme, im Spiel prüfen: Gegenstandsklasse 12 sind Quest-Gegenstände

local session = nil -- laufender Verkauf

---------------------------------------------------------------------------
-- Plunder suchen (liest live aus den Taschen, nicht aus dem Gedächtnis)
---------------------------------------------------------------------------

-- Ist das hier sicher verkäuflicher Plunder? Liefert { bag, slot, id, count, value, link } oder nil.
-- Nur Qualität 0 (grau) mit Händlerwert über 0; Quest-Gegenstände nie, bei Unklarheit auch nicht.
local function junkAt(bag, slot)
  local info = Compat.itemInfo(bag, slot)
  if not info or info.quality ~= 0 then
    return nil
  end
  local details = Compat.itemDetails(info.id)
  if not details or details.quality ~= 0 or not details.sellPrice or details.sellPrice <= 0 then
    return nil
  end
  if details.classID == QUEST_CLASS then
    return nil
  end
  local quest = Compat.questInfo(bag, slot)
  if quest and quest.isQuestItem == true then
    return nil
  end
  local count = info.count or 1
  return { bag = bag, slot = slot, id = info.id, count = count, value = details.sellPrice * count, link = info.link }
end

function Merchant.scanJunk()
  local list, total = {}, 0
  for bag = 0, Compat.globalNumber("NUM_BAG_SLOTS", 4) do
    local slots = Compat.numSlots(bag)
    for slot = 1, slots or 0 do
      local entry = junkAt(bag, slot)
      if entry then
        list[#list + 1] = entry
        total = total + entry.value
      end
    end
  end
  return list, total
end

---------------------------------------------------------------------------
-- Verkaufen
---------------------------------------------------------------------------

local function moneyNow()
  local ok, money = Compat.try("GetMoney")
  return ok and Compat.num(money) or nil
end

local function finishSale(s, completed)
  session = nil
  -- Annahme, im Spiel prüfen: das Spiel meldet den Geldzuwachs erst einen Augenblick später
  ns.after(0.5, function()
    local after = moneyNow()
    if s.sold == 0 then
      ns.print(L.sellNothing)
    elseif s.before and after then
      local gain = after - s.before
      if gain > 0 then
        ns.print(string.format(L.sellDone, s.sold, ns.formatMoney(gain)))
      else
        ns.print(L.sellNoGain)
      end
    else
      ns.print(string.format(L.sellDoneNoSum, s.sold))
    end
    if s.failed then
      ns.print(L.sellFailed)
    elseif not completed then
      ns.print(L.sellStopped)
    end
    Merchant.recheck(1)
  end)
end

-- Der Wächter der laufenden Sitzung (siehe Act.sessionGuard)
function Merchant.guard()
  return Act.sessionGuard({ module = Merchant, frame = "MerchantFrame", own = "merchant" })
end

function Merchant.sell()
  if ns.inCombat() then
    ns.print(L.actNoCombat) -- im Kampf wird nichts gelesen und nichts getan
    return
  end
  if session then
    return -- es läuft schon einer
  end
  if not Act.sessionOpen(Merchant) then
    return -- der Händler ist zu (oder gehört einem anderen Charakter): ein altes Feld verkauft nichts
  end
  if Act.blockingWindow("merchant") then
    ns.print(L.actOtherWindow) -- Bank, Brief, Handel oder Auktionshaus würden dem Rechtsklick eine andere Bedeutung geben
    return
  end
  local list = Merchant.scanJunk()
  if #list == 0 then
    ns.print(L.sellNothing)
    return
  end
  local s = { sold = 0, before = moneyNow(), failed = false }
  session = s
  Act.batch("sell", "sellJunk", list, PER_BATCH, Merchant.guard(), function(entry)
    -- Kurz vor dem Verkauf noch einmal live prüfen: dasselbe Stück, immer noch Plunder
    local live = junkAt(entry.bag, entry.slot)
    if not live or live.id ~= entry.id then
      return nil
    end
    if not Act.game.use(entry.bag, entry.slot) then
      s.failed = true
      return "stop"
    end
    s.sold = s.sold + 1
    return nil
  end, function(completed)
    finishSale(s, completed)
  end)
end

---------------------------------------------------------------------------
-- Einkaufsliste beim Händler
---------------------------------------------------------------------------

-- Was der Händler von der Liste verkauft: { index, id, link, name, need, bundle, price, available, stack, canBuy }
-- canBuy ist nur true, wenn sicher feststeht: kaufbar, Preis lesbar und über 0, KEIN Sondertausch (Marken, Ehre ...).
-- Sonst gibt es nur den Hinweis "Hier gibt es: X".
function Merchant.scanShopping()
  local out = {}
  if not Shopping.enabled() then
    return out
  end
  local okCount, count = Compat.try("GetMerchantNumItems")
  count = okCount and Compat.num(count) or nil
  if not count then
    return out
  end
  for index = 1, math.min(count, 200) do
    local data = Compat.merchantItem(index)
    local id = data and data.itemID
    local need = id and Shopping.count(id) or 0
    if need > 0 then
      local details = Compat.itemDetails(id)
      local bundle = data.stackSize
      local canBuy = data.price ~= nil and data.price > 0 and bundle ~= nil and bundle >= 1
        and data.extendedCost == false and data.purchasable ~= false and (data.available == nil or data.available ~= 0)
      out[#out + 1] = {
        index = index, id = id, link = data.link, name = details and details.name or data.name or L.unknownItem,
        need = need, bundle = bundle or 1, price = data.price or 0, available = data.available,
        stack = details and details.stackCount or 1, canBuy = canBuy,
      }
    end
  end
  return out
end

function Merchant.buy(offer)
  if ns.inCombat() then
    ns.print(L.actNoCombat) -- im Kampf wird nichts gelesen und nichts getan
    return
  end
  if not Act.sessionOpen(Merchant) or not offer.canBuy then
    return
  end
  if Act.blockingWindow("merchant") then
    ns.print(L.actOtherWindow)
    return
  end
  local live = Merchant.scanShopping()
  local current
  for _, entry in ipairs(live) do
    if entry.id == offer.id then
      current = entry
    end
  end
  if not current or not current.canBuy then
    ns.print(L.buyGone)
    Merchant.recheck(0.1)
    return
  end
  -- Sperre je Gegenstand: ein zweiter Klick, bevor der Bestand neu gelesen ist, kauft nichts
  local lockKey = "buy:" .. tostring(current.id)
  if not Act.lock(lockKey, 3) then
    return
  end
  local quantity = current.need -- nie mehr als der Bedarf laut Einkaufsliste
  if current.available and current.available >= 0 then
    quantity = math.min(quantity, current.available)
  end
  -- Platz in den Taschen: mindestens ein freier Platz, sonst nichts kaufen; nie mehr, als in die freien Plätze passt
  local free = Act.freeBagSlots()
  if free <= 0 then
    Act.unlock(lockKey)
    ns.print(L.buyNoRoom)
    return
  end
  quantity = math.min(quantity, free * math.max(current.stack or 1, 1))
  local cost = current.price * math.ceil(quantity / current.bundle)
  local money = moneyNow()
  if not money then
    Act.unlock(lockKey)
    ns.print(L.buyMoneyUnknown)
    return
  end
  if money < cost then
    Act.unlock(lockKey)
    ns.print(string.format(L.buyNoMoney, ns.formatMoney(cost), current.name))
    return
  end
  local bought, failed = 0, false
  local guard = Merchant.guard()
  local ran = Act.run("buy", "shopping", function()
    local left, calls = quantity, 0
    local stack = math.max(current.stack or 1, 1)
    while left > 0 and calls < MAX_BUY_CALLS do
      if not guard() then
        return
      end
      local piece = math.min(left, stack) -- je Aufruf höchstens ein Stapel
      calls = calls + 1
      if not Act.game.buy(current.index, piece) then
        failed = true
        return
      end
      bought = bought + piece
      left = left - piece
    end
  end)
  if not ran or bought == 0 then
    Act.unlock(lockKey)
  end
  if failed then
    ns.print(L.buyFailed)
  end
  if bought > 0 then
    Shopping.bought(current.id, bought) -- unterwegs; endgültig sinkt der Bedarf erst mit dem, was ankommt
    ns.print(string.format(L.buyDone, bought, current.name))
    Merchant.recheck(1.5)
  end
end

---------------------------------------------------------------------------
-- Feld
---------------------------------------------------------------------------

function Merchant.check()
  if not Merchant.open then
    return
  end
  Merchant.shownOnce = true -- ab jetzt darf eine Bestandsänderung das Feld auffrischen
  if ns.inCombat() then
    Dock.hide("merchant")
    return
  end
  local rows = {}
  if Act.enabled("sellJunk") and not session then
    local list, total = Merchant.scanJunk()
    if #list > 0 then
      rows[#rows + 1] = {
        icon = Compat.itemIcon(list[1].id),
        text = (#list == 1) and string.format(L.sellRowOne, ns.formatMoney(total)) or string.format(L.sellRow, #list, ns.formatMoney(total)),
        label = L.btnSell,
        onClick = function()
          Merchant.sell()
        end,
      }
    end
  end
  for _, offer in ipairs(Merchant.scanShopping()) do
    rows[#rows + 1] = {
      icon = Compat.itemIcon(offer.id),
      text = string.format(L.buyRow, offer.name, offer.need),
      label = offer.canBuy and L.btnBuy or nil, -- nicht sicher kaufbar: nur der Hinweis
      onClick = function()
        Merchant.buy(offer)
      end,
    }
  end
  Dock.open("merchant", {
    title = L.dockMerchantTitle,
    sentence = L.dockMerchantSentence,
    rows = rows,
  })
end

-- Nach einer Handlung noch einmal hinschauen (das Spiel braucht einen Augenblick)
function Merchant.recheck(delay)
  local generation = Merchant.generation
  ns.after(delay, function()
    if generation == Merchant.generation then
      Merchant.check()
    end
  end)
end

local handlers = {}

function handlers.MERCHANT_SHOW()
  Merchant.open = true
  Merchant.char = ns.charKey()
  Merchant.shownOnce = false
  Merchant.generation = Merchant.generation + 1
  session = nil
  Dock.reset("merchant")
  Merchant.recheck(OPEN_DELAY)
end

function handlers.MERCHANT_CLOSED()
  Merchant.open = false
  Merchant.generation = Merchant.generation + 1
  session = nil
  Act.abortAll() -- ein laufender Verkauf endet sofort und endgültig
  Dock.hide("merchant")
end

local frame

-- Ereignisse nur, solange mindestens eine der beiden Hilfen an ist
local function applySwitches()
  local wanted = Act.enabled("sellJunk") or Act.enabled("shopping")
  if wanted and not frame then
    frame = Act.newEventFrame("merchant", handlers)
  end
  Act.setEvents(frame, EVENTS, wanted)
  Merchant.registered = wanted and frame ~= nil
  if not wanted then
    Merchant.open = false
    Merchant.generation = Merchant.generation + 1
    Dock.hide("merchant")
  end
end

Act.onSwitch(function(name)
  if name == "sellJunk" or name == "shopping" then
    applySwitches()
    if Merchant.open then
      Merchant.check()
    end
  end
end)

ns.addHook("init", applySwitches)

-- Ändert sich der Bestand (die Funde werden neu gerechnet), während das Fenster offen ist: Feld auffrischen.
-- Das fängt auch den Fall ab, dass das Lesen von Bank oder Post erst nach dem ersten Hinsehen fertig wird.
ns.Treasures.addListener(function()
  -- Der Bestand wurde neu gelesen: die Kauf-Sperren fallen (sonst nach 3 Sekunden von selbst)
  local read = ns.Snapshot and ns.Snapshot.lastChanged
  if read and read.bags then
    for key in pairs(Act.locks) do
      if string.find(key, "^buy:") then
        Act.locks[key] = nil
      end
    end
  end
  if Merchant.open and Merchant.shownOnce then
    Merchant.recheck(0.3)
  end
end)
