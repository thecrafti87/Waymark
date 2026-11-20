local ADDON, ns = ...

-- Ziel "Gold farmen" (0.6.0, nur heute, nur für den aktuellen Charakter): zählt, wie viel Gold der Charakter seit dem Anlegen
-- des Ziels eingenommen hat. Gold aus Post von eigenen Charakteren zählt nicht (Entscheidung Benni, 19.11.2026).
--
-- Messung: Bei PLAYER_MONEY wird GetMoney gelesen und mit dem letzten bekannten Stand (lastMoney) verglichen. Eine positive Differenz
-- ist eine Einnahme (Beute, Händlerverkauf, Auktionshaus-Post, Post von Fremden), eine negative eine Ausgabe (Reparatur, Einkauf):
-- Ausgaben zählen nicht gegen das Ziel, der Balken sinkt nie. Im Kampf wird nichts gelesen, nach dem Kampf wird nachgeholt.
-- Beim Einloggen wird nur lastMoney gesetzt, nichts gezählt.
--
-- Eigene Post: hooksecurefunc auf TakeInboxMoney und AutoLootMailItem. Ist der Absender ein eigener Charakter (Name ohne Realm
-- gleich einem Charakter desselben Realms in WaymarkDB.chars, oder mit Realm gleich dem Schlüssel), merkt Waymark den Betrag als
-- "pending" mit Zeitstempel. Die nächste positive Differenz innerhalb von 5 Sekunden wird um höchstens diesen Betrag gekürzt.
-- Absender und Geld liest Waymark am offenen Briefkasten vorab (cache), weil der Haken erst nach dem Aufruf läuft.
-- Annahme, im Spiel prüfen: GetInboxHeaderInfo liefert Absender als dritten und Geld als fünften Wert.
-- Bekannte Grenze: Handel (Fenster "Handeln") mit eigenen Charakteren lässt sich nicht sicher erkennen und zählt mit.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local GoldFarm = { lastMoney = nil, pending = nil, mailCache = {}, mailCount = nil, listeners = {}, merchantOpen = false }
ns.GoldFarm = GoldFarm

-- 0.9.0 Meldestelle: Wer den Geldstrom braucht (die Farm-Sitzung), hängt sich hier an, statt PLAYER_MONEY selbst zu lesen.
-- fn(betrag, art): betrag ist immer positiv (Kupfer); art ist "loot" (aufgehobenes Gold), "vendor" (Verkauf beim Händler),
-- "other" (Post und anderes) oder "spend" (Ausgabe). Eigene Post ist schon abgezogen. Läuft nie im Kampf (process wartet bis danach).
function GoldFarm.addListener(fn)
  if type(fn) == "function" then
    GoldFarm.listeners[#GoldFarm.listeners + 1] = fn
  end
end

-- Woher kam eine Einnahme? Händlerfenster offen: "vendor"; Briefkasten offen: "other"; sonst "loot".
-- Annahme, im Spiel prüfen: Quest-Belohnungen und Handel zählen so als "loot" (das Spiel sagt es bei PLAYER_MONEY nicht).
function GoldFarm.classify()
  if GoldFarm.merchantOpen then
    return "vendor"
  end
  if ns.Snapshot and ns.Snapshot.state and ns.Snapshot.state.mailOpen then
    return "other"
  end
  return "loot"
end

local function emit(amount, kind)
  for _, fn in ipairs(GoldFarm.listeners) do
    ns.safe("goldfarm:listener", fn, amount, kind)
  end
end

-- Beutewert (Farm-Sitzung): bei Zielen mit "Beute zählt mit" rechnet die Auswertung den Wert der Beute aus den Sitzungen selbst
-- (Farm.lootSince gegen den Stand beim Anlegen, goal.lootBase), damit Ziel und Reiter Farmen dieselbe Zahl zeigen. Ändert sich etwas an
-- den Sitzungen, meldet die Farm-Sitzung es hier, und die Ziele werden neu ausgewertet.
function GoldFarm.lootChanged()
  local key, today = ns.charKey(), ns.dayKey()
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "goldfarm" and goal.mode == "loot" and goal.char == key and goal.span == "today" and goal.day == today then
      Goals.scheduleInvalidate()
      return
    end
  end
end

-- Zurückkaufen beim Händler: Der Haken auf BuybackItem merkt vor, dass der nächste Geldabgang im offenen Händlerfenster ein Rückkauf ist
-- (kurz gültig). Der Rückkauf macht einen Verkauf rückgängig: Er zählt nicht als Ausgabe, und der Verkauf, der als verdient zählte,
-- wird abgezogen (nie unter 0).
local BUYBACK_WINDOW = 5 -- Sekunden

function GoldFarm.onBuyback()
  if GoldFarm.merchantOpen then
    GoldFarm.buyback = { at = (type(GetTime) == "function") and GetTime() or ((type(time) == "function") and time() or 0) }
  end
end

local OWN_MAIL_WINDOW = 5 -- Sekunden
local MAX_FARM = 100000 * 10000 -- 100.000 Gold in Kupfer
local MAX_CACHED_MAIL = 100

local function clock()
  if type(GetTime) == "function" then
    return GetTime()
  end
  return (type(time) == "function") and time() or 0
end

local function readMoney()
  local ok, value = Compat.try("GetMoney")
  return ok and Compat.num(value) or nil
end

local function record()
  return ns.Snapshot and ns.Snapshot.myRecord and ns.Snapshot.myRecord() or nil
end

-- Die Tagesbilanz des Charakters: neuer Tag, neue Bilanz. start ist der Kontostand beim ersten Lesen des Tages.
local function ledgerFor(rec, startMoney)
  local today = ns.dayKey()
  local ledger = rec.ledger
  if type(ledger) ~= "table" or ledger.day ~= today then
    ledger = { day = today, gross = 0, net = 0, ownMail = 0, start = startMoney }
    rec.ledger = ledger
  end
  if type(ledger.start) ~= "number" then
    ledger.start = startMoney
  end
  return ledger
end

-- Setzt den Ausgangsstand (beim Einloggen und beim ersten Lesen); zählt nichts
function GoldFarm.baseline()
  if ns.inCombat() then
    ns.afterCombat(GoldFarm.baseline)
    return
  end
  local money = readMoney()
  if not money then
    return
  end
  GoldFarm.lastMoney = money
  local rec = record()
  if rec then
    local ledger = ledgerFor(rec, money)
    ledger.net = money - ledger.start
  end
end

-- Gehört der Absender einem eigenen Charakter? Name ohne Realm: gleicher Realm wie der aktuelle Charakter, sonst der volle Schlüssel
local function ownSender(sender)
  if type(sender) ~= "string" or sender == "" or not ns.db then
    return false
  end
  local myKey = ns.charKey()
  local me = myKey and ns.db.chars[myKey]
  if string.find(sender, "-", 1, true) then
    local wanted = string.lower((string.gsub(sender, "%s", "")))
    for key in pairs(ns.db.chars) do
      if string.lower((string.gsub(key, "%s", ""))) == wanted then
        return true
      end
    end
    return false
  end
  if type(me) ~= "table" or type(me.realm) ~= "string" then
    return false
  end
  for _, rec in pairs(ns.db.chars) do
    if type(rec) == "table" and rec.name == sender and rec.realm == me.realm then
      return true
    end
  end
  return false
end

-- Absender und Geld eines Briefes aus der Kopfzeile (Annahme, im Spiel prüfen: dritter und fünfter Wert des Spiels)
local function headerOf(index)
  local header = Compat.pack(Compat.try("GetInboxHeaderInfo", index))
  if not header[1] then
    return nil, nil
  end
  return Compat.str(header[4]), Compat.num(header[6])
end

-- Merkt Absender und Geld aller Briefe, solange der Briefkasten offen ist (nie im Kampf)
function GoldFarm.cacheMail()
  if ns.inCombat() or not (ns.Snapshot and ns.Snapshot.state and ns.Snapshot.state.mailOpen) then
    return
  end
  local ok, count = Compat.try("GetInboxNumItems")
  count = ok and Compat.num(count) or nil
  if not count then
    return
  end
  local cache = {}
  for index = 1, math.min(count, MAX_CACHED_MAIL) do
    local sender, money = headerOf(index)
    if sender or money then
      cache[index] = { sender = sender, money = money }
    end
  end
  GoldFarm.mailCache = cache
  GoldFarm.mailCount = count
end

-- Der Haken: Geld oder alles aus Brief "index" wurde genommen. Ist der Absender ein eigener Charakter, wird der Betrag vorgemerkt.
function GoldFarm.onTake(index)
  if ns.inCombat() or type(index) ~= "number" then
    return
  end
  local sender, money = headerOf(index)
  local cached = GoldFarm.mailCache[index]
  -- Nach dem Nehmen gilt der Cache für alle Nummern nicht mehr (die Briefe rutschen nach); der nächste Stand kommt mit dem nächsten Ereignis
  GoldFarm.mailCache = {}
  local countBefore = GoldFarm.mailCount
  GoldFarm.mailCount = nil
  if (not money or money <= 0) and cached then
    -- Die Kopfzeile ist schon leer: der Wert von vorhin gilt nur, wenn er sicher zu diesem Brief gehört.
    -- Nennt die Kopfzeile den Absender, muss er mit dem gemerkten übereinstimmen; nennt sie keinen, muss die Zahl der Briefe
    -- seit dem Cache gleich geblieben sein. Lieber zu wenig abziehen als einen fremden Erlös kürzen.
    local fits
    if sender then
      fits = (sender == cached.sender)
    else
      local okCount, count = Compat.try("GetInboxNumItems")
      count = okCount and Compat.num(count) or nil
      fits = (count ~= nil and count == countBefore)
    end
    if fits then
      money = cached.money
      sender = sender or cached.sender
    end
  end
  if not sender or not money or money <= 0 or not ownSender(sender) then
    return
  end
  local pending = GoldFarm.pending
  local open = (pending and clock() - pending.at <= OWN_MAIL_WINDOW) and pending.amount or 0
  GoldFarm.pending = { amount = open + money, at = clock() }
end

-- Rechnet den Unterschied zum letzten Stand aus und verteilt Einnahmen auf Tagesbilanz und Ziele
function GoldFarm.process()
  if ns.inCombat() then
    ns.afterCombat(GoldFarm.process)
    return
  end
  local now = readMoney()
  if not now then
    return
  end
  if GoldFarm.lastMoney == nil then
    GoldFarm.baseline() -- erste Messung der Sitzung: nur merken
    return
  end
  local previous = GoldFarm.lastMoney
  GoldFarm.lastMoney = now
  local income, own = 0, 0
  local diff = now - previous
  if diff > 0 then
    income = diff
    local pending = GoldFarm.pending
    if pending then
      if clock() - pending.at <= OWN_MAIL_WINDOW then
        own = math.min(pending.amount, income)
        income = income - own
        pending.amount = pending.amount - own
        if pending.amount <= 0 then
          GoldFarm.pending = nil
        end
      else
        GoldFarm.pending = nil
      end
    end
  end
  local refund = 0 -- Rückkauf beim Händler: so viel Verkaufserlös ist wieder weg
  if income > 0 then
    emit(income, GoldFarm.classify())
  elseif diff < 0 then
    local kind = "spend"
    local bought = GoldFarm.buyback
    GoldFarm.buyback = nil
    if bought and GoldFarm.merchantOpen and clock() - bought.at <= BUYBACK_WINDOW then
      kind = "buyback"
      refund = -diff
    end
    emit(-diff, kind)
  end
  local rec = record()
  if rec then
    local ledger = ledgerFor(rec, previous)
    ledger.gross = ledger.gross + income
    ledger.ownMail = ledger.ownMail + own
    ledger.net = now - ledger.start
  end
  -- Jedes offene Gold-farmen-Ziel dieses Charakters für heute bekommt die Einnahme
  local key = ns.charKey()
  local today = ns.dayKey()
  local found = false
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "goldfarm" and goal.char == key and goal.span == "today" and goal.day == today then
      found = true
      if income > 0 then
        goal.gained = (goal.gained or 0) + income
      end
      if refund > 0 then
        goal.gained = math.max(0, (goal.gained or 0) - refund)
      end
    end
  end
  if found then
    Goals.scheduleInvalidate()
  end
end

---------------------------------------------------------------------------
-- Auswerten
---------------------------------------------------------------------------

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local target = goal.target or 1
  local withLoot = goal.mode == "loot" -- 0.9.0: Beute zählt mit ihrem Wert
  local lootValue = 0
  if withLoot and ns.Farm then
    if type(goal.lootBase) ~= "table" then
      goal.lootBase = ns.Farm.lootBaseline() -- ohne Merker (alte Daten) zählt nichts von vorher mit
    end
    lootValue = ns.Farm.lootSince(goal.lootBase)
  end
  local gained = (goal.gained or 0) + lootValue
  local result = {
    title = string.format(L.goalFarmCard, ns.formatMoney(target)), progress = clamp01(gained / target),
    done = gained >= target, steps = {},
    summary = string.format(withLoot and L.farmSummaryLoot or L.farmSummary, ns.formatMoney(gained), ns.formatMoney(target)),
    valueText = ns.formatMoney(gained) .. " / " .. ns.formatMoney(target), current = gained, target = target,
  }
  -- Darunter klein: was heute unterm Strich dazukam (Einnahmen minus Ausgaben, auch Post von eigenen Charakteren)
  local ledger = rec.ledger
  if type(ledger) == "table" and ledger.day == goal.day and type(ledger.net) == "number" then
    if ledger.net >= 0 then
      result.detail = string.format(L.farmNetPlus, ns.formatMoney(ledger.net))
    else
      result.detail = string.format(L.farmNetMinus, ns.formatMoney(-ledger.net))
    end
  end
  if not result.done then
    local step = Goals.sellStep(ctx, goal.char, target - gained)
    if step then
      result.steps[1] = step
    end
  end
  return result
end

Goals.register({
  id = "goldfarm",
  order = 35,
  titleKey = "goalFarmTitle",
  explainKey = "goalFarmExplain",
  scope = "char",
  category = "gold",
  spans = { today = true },
  icon = "Interface\\Icons\\INV_Misc_Coin_02", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluate,
  onlyCurrent = true,
  needsBase = false,
  range = function()
    return 1 * 10000, MAX_FARM
  end,
  init = function(goal)
    goal.gained = 0 -- ein Ziel, das um 21 Uhr angelegt wird, zählt erst ab 21 Uhr
    if goal.mode == "loot" and ns.Farm then
      goal.lootBase = ns.Farm.lootBaseline() -- und Beute von vorher zählt nicht mit
    end
  end,
  fields = function()
    return {
      { key = "target", kind = "money", default = 1000000, min = 10000, max = MAX_FARM, suggestions = { 500000, 1000000, 2500000 } },
      { key = "mode", kind = "mode", default = "coins" }, -- 0.9.0: nur echtes Gold oder auch Beute mit ihrem Wert
    }
  end,
  current = function(goal, ctx)
    local rec = ctx.chars[goal.char or ctx.myKey]
    return type(rec) == "table" and type(rec.money) == "number" and rec.money or nil
  end,
})

---------------------------------------------------------------------------
-- Ereignisse und Haken
---------------------------------------------------------------------------

local handlers = {}

function handlers.PLAYER_MONEY()
  GoldFarm.process()
end

-- Händlerfenster auf oder zu (nur ein Merker für GoldFarm.classify, es wird nichts gelesen)
function handlers.MERCHANT_SHOW()
  GoldFarm.merchantOpen = true
  ns.runHooks("merchantShow") -- die Farm-Sitzung merkt sich die Taschen vor dem Verkauf
end

function handlers.MERCHANT_CLOSED()
  GoldFarm.merchantOpen = false
  ns.runHooks("merchantClosed")
end


local function hookMail()
  if not Compat.has("hooksecurefunc") then
    return
  end
  for _, name in ipairs({ "TakeInboxMoney", "AutoLootMailItem" }) do
    if Compat.has(name) then
      -- Annahme, im Spiel prüfen: beide Funktionen gibt es und sie lassen sich mit hooksecurefunc verfolgen
      pcall(hooksecurefunc, name, function(index)
        ns.safe("goldfarm:mailhook", GoldFarm.onTake, index)
      end)
    end
  end
end

-- Annahme, im Spiel prüfen: BuybackItem (oder C_MerchantFrame.BuybackItem) gibt es und lässt sich mit hooksecurefunc verfolgen
local function hookBuyback()
  if not Compat.has("hooksecurefunc") then
    return
  end
  local function onCall()
    ns.safe("goldfarm:buyback", GoldFarm.onBuyback)
  end
  if Compat.has("BuybackItem") then
    pcall(hooksecurefunc, "BuybackItem", onCall)
  end
  local merchantApi = rawget(_G, "C_MerchantFrame")
  if type(merchantApi) == "table" and type(merchantApi.BuybackItem) == "function" then
    pcall(hooksecurefunc, merchantApi, "BuybackItem", onCall)
  end
end

local function startEvents()
  if not Compat.has("CreateFrame") then
    return
  end
  local made, frame = pcall(CreateFrame, "Frame")
  if not made or type(frame) ~= "table" then
    return
  end
  GoldFarm.frame = frame
  frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then
      ns.safe("event:" .. event, handler, ...)
    end
  end)
  for event in pairs(handlers) do
    pcall(frame.RegisterEvent, frame, event)
  end
end

startEvents()
ns.addHook("init", hookMail)
ns.addHook("init", hookBuyback)
-- Snapshot.lua meldet, wenn der Briefkasten aufgeht oder sich ändert (so braucht Gold farmen keine eigenen Post-Ereignisse).
-- Gelesen wird kurz danach und nur, wenn der Briefkasten dann noch offen ist (cacheMail prüft das).
ns.addHook("mailUpdated", function()
  ns.schedule("goldfarmMail", 0.3, GoldFarm.cacheMail)
end)

-- Beim Einloggen und Neuladen nur den Ausgangsstand setzen
ns.addHook("enterWorld", function(start)
  if start then
    GoldFarm.baseline()
  end
end)
