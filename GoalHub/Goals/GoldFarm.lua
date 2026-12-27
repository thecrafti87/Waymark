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
-- gleich einem Charakter desselben Realms in GoalHubDB.chars, oder mit Realm gleich dem Schlüssel), merkt GoalHub den Betrag als
-- "pending" mit Zeitstempel. Die nächste positive Differenz innerhalb von 5 Sekunden wird um höchstens diesen Betrag gekürzt.
-- Absender und Geld liest GoalHub am offenen Briefkasten vorab (cache), weil der Haken erst nach dem Aufruf läuft.
-- Annahme, im Spiel prüfen: GetInboxHeaderInfo liefert Absender als dritten und Geld als fünften Wert.
-- Gold, das der Spieler selbst per Post an einen eigenen Charakter schickt (0.11.1, spiegelbildlich zur eingehenden Post): Haken auf SetSendMailMoney
-- (merkt den Betrag) und SendMail (Empfänger); ist der Empfänger ein eigener Charakter, gilt der Betrag beim nächsten Geldabgang innerhalb von
-- 10 Sekunden nicht als Ausgabe (die Gebühr der Post bleibt eine Ausgabe). Das Gold kommt beim Twink an, es ist nicht weg.
-- Annahme, im Spiel prüfen: SetSendMailMoney(kupfer) und SendMail(empfaenger, betreff, text) gibt es und lassen sich mit hooksecurefunc verfolgen.
-- Beute und Erlös aus dem Auktionshaus und dem Handel: Die Stücke, die ins Auktionshaus gestellt oder im Handel weggegeben wurden, nimmt die
-- Farm-Sitzung aus der offenen Beute (Farm.reconcileExits); ihr Erlös zählt später einmal als Gold (Post, Handel).
-- Bekannte Grenze: Gold, das im Handel (Fenster "Handeln") von einem eigenen Charakter kommt, lässt sich nicht sicher erkennen und zählt mit.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local GoldFarm = { lastMoney = nil, pending = nil, mailCache = {}, mailCount = nil, listeners = {}, merchantOpen = false }
ns.GoldFarm = GoldFarm

-- 0.9.0 Meldestelle: Wer den Geldstrom braucht (die Farm-Sitzung), hängt sich hier an, statt PLAYER_MONEY selbst zu lesen.
-- fn(betrag, art): betrag ist immer positiv (Kupfer); art ist "loot" (aufgehobenes Gold), "vendor" (Verkauf beim Händler),
-- "other" (Post und anderes), "spend" (Ausgabe) oder "buyback" (Rückkauf beim Händler, ein Geldabgang, der einen Verkauf rückgängig macht).
-- 0.12.1: Ein dritter Wert "detail" gehört nur zu "buyback": die Liste der Rückkäufe { price, id, count } (id und count fehlen, wenn nicht lesbar).
-- Eigene Post ist schon abgezogen. Läuft nie im Kampf (process wartet bis danach).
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

local function emit(amount, kind, detail)
  for _, fn in ipairs(GoldFarm.listeners) do
    ns.safe("goldfarm:listener", fn, amount, kind, detail)
  end
end

-- Beutewert (Farm-Sitzung): bei Zielen mit "Beute zählt mit" rechnet die Auswertung den Wert der Beute aus den Sitzungen selbst
-- (Farm.lootSince gegen den Stand beim Anlegen, goal.lootBase), damit Ziel und Reiter Farmen dieselbe Zahl zeigen. Ändert sich etwas an
-- den Sitzungen, meldet die Farm-Sitzung es hier, und die Ziele werden neu ausgewertet.
function GoldFarm.lootChanged()
  if ns.inCombat() then
    ns.afterCombat(GoldFarm.lootChanged) -- im Kampf nichts auswerten lassen (die Ziele lesen den Spielstand)
    return
  end
  local key, today = ns.charKey(), ns.dayKey()
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "goldfarm" and goal.mode == "loot" and goal.char == key and goal.span == "today" and goal.day == today then
      Goals.scheduleInvalidate()
      return
    end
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

-- Zurückkaufen beim Händler (0.9.1): Der Haken auf BuybackItem legt je Klick einen offenen Rückkauf an (mit Zeit und, wenn lesbar, dem
-- Preis); jeder Geldabgang im offenen Händlerfenster nimmt einen davon weg und gilt dann als Rückkauf (keine Ausgabe). Offene Rückkäufe
-- verfallen nach 5 Sekunden und beim Schließen des Händlers (ein fehlgeschlagener Rückkauf bleibt so nicht hängen). Ist der Preis lesbar,
-- zählt ein Geldabgang nur dann als Rückkauf, wenn der Betrag passt (ein normaler Kauf kurz danach bleibt eine Ausgabe).
-- Annahme, im Spiel prüfen: Der Haken auf BuybackItem läuft erst NACH dem Klick, und die Rückkauf-Plätze sind dann schon nachgerückt (der Platz ist
-- weg, die folgenden haben eine kleinere Nummer); GetNumBuybackItems und GetBuybackItemInfo zeigen den neuen Stand. Stimmt die Reihenfolge nicht,
-- passen die vorab gemerkten Preise nicht zum Betrag, und der Geldabgang gilt als normaler Kauf (Ausgabe), nicht als Rückkauf.
-- 0.11.1: Ohne lesbaren Preis gibt es keinen Rückkauf (der Eintrag wird gar nicht erst angelegt).
-- Der Haken läuft erst NACH dem Klick, dann ist der Platz schon weg: Darum merkt sich GoalHub die Preise der Rückkauf-Plätze vorab
-- (beim Öffnen des Händlers, nach jedem Geldwechsel und nach jedem Klick; nie im Kampf).
-- Annahme, im Spiel prüfen: GetNumBuybackItems und GetBuybackItemInfo(platz) gibt es; der Preis ist der dritte Wert (Name, Symbol, Preis).
-- Ist der Preis nicht lesbar, gibt es keinen Rückkauf: der Geldabgang gilt als Ausgabe.
local BUYBACK_WINDOW = 5 -- Sekunden
local MAX_BUYBACK_SLOTS = 12

-- 0.12.1: Je Platz merkt GoalHub auch Artikel-ID und Menge (GetBuybackItemLink, Menge = vierter Wert von GetBuybackItemInfo), damit die Farm-Sitzung
-- den Rückkauf nach Wert je Gegenstand verteilen kann. Annahme, im Spiel prüfen: GetBuybackItemLink(platz) gibt es und liefert den Link des Platzes.
-- Ist die ID nicht lesbar (Lesefehler), bleibt der Eintrag ohne ID: die Farm-Sitzung rechnet dann wie bisher.
GoldFarm.buybacks = {} -- offene Rückkäufe { at, price, id, count }
GoldFarm.buybackPrices = {} -- [Platz] = Preis (Kupfer)
GoldFarm.buybackItems = {} -- [Platz] = { id, count } (0.12.1)

local function pruneBuybacks()
  local list, kept, at = GoldFarm.buybacks, {}, clock()
  for _, entry in ipairs(list) do
    if at - entry.at <= BUYBACK_WINDOW then
      kept[#kept + 1] = entry
    end
  end
  GoldFarm.buybacks = kept
  return kept
end

-- Liest die Preise der Rückkauf-Plätze (nur bei offenem Händler, nie im Kampf)
function GoldFarm.readBuyback()
  if ns.inCombat() or not GoldFarm.merchantOpen then
    return
  end
  local prices, items = {}, {}
  local ok, count = Compat.try("GetNumBuybackItems")
  count = ok and Compat.num(count) or nil
  if count then
    for slot = 1, math.min(count, MAX_BUYBACK_SLOTS) do
      local info = Compat.pack(Compat.try("GetBuybackItemInfo", slot))
      local price = info[1] and Compat.num(info[4]) or nil
      if price then
        prices[slot] = price
        local okLink, link = Compat.try("GetBuybackItemLink", slot)
        local id = okLink and Compat.idFromLink(Compat.str(link)) or nil
        if id then
          items[slot] = { id = id, count = Compat.num(info[5]) or 1 }
        end
      end
    end
  end
  GoldFarm.buybackPrices = prices
  GoldFarm.buybackItems = items
end

function GoldFarm.onBuyback(slot)
  if not GoldFarm.merchantOpen then
    return
  end
  pruneBuybacks()
  local price = type(slot) == "number" and GoldFarm.buybackPrices[slot] or nil
  if price then
    local item = GoldFarm.buybackItems[slot]
    GoldFarm.buybacks[#GoldFarm.buybacks + 1] = { at = clock(), price = price, id = item and item.id or nil, count = item and item.count or nil }
    if #GoldFarm.buybacks > MAX_BUYBACK_SLOTS then
      table.remove(GoldFarm.buybacks, 1)
    end
  end
  -- Der Platz ist weg, die folgenden rutschen nach: den Merker gleich so umschreiben, danach neu lesen
  if type(slot) == "number" then
    local shifted, shiftedItems = {}, {}
    for key, value in pairs(GoldFarm.buybackPrices) do
      if key < slot then
        shifted[key] = value
      elseif key > slot then
        shifted[key - 1] = value
      end
    end
    for key, value in pairs(GoldFarm.buybackItems) do
      if key < slot then
        shiftedItems[key] = value
      elseif key > slot then
        shiftedItems[key - 1] = value
      end
    end
    GoldFarm.buybackPrices = shifted
    GoldFarm.buybackItems = shiftedItems
  else
    GoldFarm.buybackPrices = {}
    GoldFarm.buybackItems = {}
  end
  ns.schedule("goldfarmBuyback", 0.3, GoldFarm.readBuyback)
end

-- Gehört dieser Geldabgang zu einem offenen Rückkauf? Dann wird der Rückkauf verbraucht und die Liste der Einträge (je { price, id, count },
-- id und count nur, wenn lesbar) geliefert (0.12.1), sonst false.
local function takeBuyback(amount)
  local list = pruneBuybacks()
  if #list == 0 then
    return false
  end
  for index, entry in ipairs(list) do
    if entry.price == amount then
      table.remove(list, index)
      return { entry }
    end
  end
  if #list > 1 then
    -- Mehrere Rückkäufe, deren Geld als eine Änderung gemeldet wurde
    local sum, allKnown = 0, true
    for _, entry in ipairs(list) do
      if entry.price then
        sum = sum + entry.price
      else
        allKnown = false
      end
    end
    if allKnown and sum == amount then
      GoldFarm.buybacks = {}
      return list
    end
  end
  -- 0.11.1: Ein Eintrag ohne lesbaren Preis ist kein Rückkauf (er schluckte sonst eine beliebige Ausgabe): dann gilt der Geldabgang als Ausgabe
  return false
end

local function record()
  return ns.Snapshot and ns.Snapshot.myRecord and ns.Snapshot.myRecord() or nil
end

---------------------------------------------------------------------------
-- Gold-Gesamtzähler je Charakter (0.37.0): rec.goldLife = { since, loot, vendor, mail, quest (Kupfer), base = { loot, vendor, sessions, from } }
-- Zählt immer mit, auch ohne Farm-Sitzung. base ist der einmalige Startwert aus den beim Anlegen gespeicherten Sitzungen (nur echtes Gold).
---------------------------------------------------------------------------

local LIFE_KEYS = { "loot", "vendor", "mail", "quest" }
local LIFE_KIND = { loot = "loot", vendor = "vendor", other = "mail" }
local LIFE_LIMIT = 1e15 -- alles darüber ist beschädigt
local QUEST_WINDOW = 3 -- Sekunden
local MAX_QUEST_OPEN = 5

GoldFarm.lifeListeners = {}
GoldFarm.lootRecent = {} -- noch nicht zugeordnete Beute-Buchungen { amount, at }
GoldFarm.questPending = {} -- Quest-Ereignisse, deren Geld noch nicht da ist { amount, at }
GoldFarm.questSeen, GoldFarm.questMatched = 0, 0 -- nur im Speicher, für die Diagnose

function GoldFarm.addLifeListener(fn)
  if type(fn) == "function" then
    GoldFarm.lifeListeners[#GoldFarm.lifeListeners + 1] = fn
  end
end

local function lifeChanged()
  for _, fn in ipairs(GoldFarm.lifeListeners) do
    ns.safe("goldfarm:life", fn)
  end
end

-- Eine brauchbare Zahl (ganze Kupfer, nicht negativ, kein NaN), sonst 0
local function clean(value)
  if type(value) ~= "number" or value ~= value or value < 0 or value > LIFE_LIMIT then
    return 0
  end
  return math.floor(value)
end

local function stampOf(value)
  local stamp = clean(value)
  return stamp > 0 and stamp or nil
end

local function baseFromSessions(rec)
  local sessions = type(rec.farm) == "table" and rec.farm.sessions
  if type(sessions) ~= "table" then
    return nil
  end
  local base = { loot = 0, vendor = 0, sessions = 0 }
  for _, s in pairs(sessions) do
    if type(s) == "table" then
      base.sessions = base.sessions + 1
      base.loot = base.loot + clean(s.coins)
      base.vendor = base.vendor + clean(s.vendor)
      local started = stampOf(s.started)
      if started and (not base.from or started < base.from) then
        base.from = started
      end
    end
  end
  return base.sessions > 0 and base or nil
end

-- Der Zähler des Charakters. Muss VOR dem ersten emit angelegt sein: sonst stünde eine Einnahme der laufenden Sitzung im Startwert UND im Zähler.
local function lifeFor(rec)
  local life = rec.goldLife
  if type(life) ~= "table" then
    life = { base = baseFromSessions(rec) }
    rec.goldLife = life
  end
  for _, key in ipairs(LIFE_KEYS) do
    life[key] = clean(life[key])
  end
  life.since = stampOf(life.since) or stampOf((type(time) == "function") and time() or 0)
  if life.base ~= nil then
    if type(life.base) ~= "table" then
      life.base = nil
    else
      life.base.loot = clean(life.base.loot)
      life.base.vendor = clean(life.base.vendor)
      life.base.sessions = clean(life.base.sessions)
      life.base.from = stampOf(life.base.from)
    end
  end
  return life
end

-- Kopie der Zahlen des aktuellen Charakters (bereinigt), nil ohne Datensatz. Lesen legt nichts an.
function GoldFarm.lifetime()
  local key = ns.charKey()
  local rec = key and ns.db and ns.db.chars and ns.db.chars[key]
  local life = type(rec) == "table" and rec.goldLife
  if type(life) ~= "table" then
    return nil
  end
  local out = { since = stampOf(life.since), total = 0 }
  for _, name in ipairs(LIFE_KEYS) do
    out[name] = clean(life[name])
    out.total = out.total + out[name]
  end
  if type(life.base) == "table" then
    local base = life.base
    out.base = { loot = clean(base.loot), vendor = clean(base.vendor), sessions = clean(base.sessions), from = stampOf(base.from) }
    out.total = out.total + out.base.loot + out.base.vendor
  end
  return out
end

-- Eine Zeile für die Diagnose
function GoldFarm.lifeSummary()
  local life = GoldFarm.lifetime()
  local base = life and life.base
  return string.format("loot=%.0f vendor=%.0f mail=%.0f quest=%.0f baseLoot=%.0f baseVendor=%.0f questEvents=%d questMatched=%d",
    life and life.loot or 0, life and life.vendor or 0, life and life.mail or 0, life and life.quest or 0,
    base and base.loot or 0, base and base.vendor or 0, GoldFarm.questSeen, GoldFarm.questMatched), life ~= nil
end

local function pruneOld(list)
  local at = clock()
  for index = #list, 1, -1 do
    if at - list[index].at > QUEST_WINDOW then
      table.remove(list, index)
    end
  end
  return list
end

-- Verschiebt Gold von "Beute" nach "Quests"; die Summe bleibt gleich
local function moveToQuest(life, amount)
  local moved = math.min(amount, life.loot)
  life.loot = life.loot - moved
  life.quest = life.quest + moved
  GoldFarm.questMatched = GoldFarm.questMatched + 1
end

-- Eine Einnahme buchen. Vorgemerkte Quests (Ereignis kam vor dem Geld) nehmen sich ihren Teil aus der Beute.
local function bookIncome(life, amount, incomeKind)
  local key = LIFE_KIND[incomeKind] or "loot"
  life[key] = life[key] + amount
  if key == "loot" then
    local pending, rest, used = pruneOld(GoldFarm.questPending), amount, false
    local function take(index)
      local entry = table.remove(pending, index)
      rest = rest - entry.amount
      used = true
      moveToQuest(life, entry.amount)
    end
    for index, entry in ipairs(pending) do
      if entry.amount == rest then
        take(index) -- ein genau passender Betrag geht vor
        break
      end
    end
    local index = 1
    while pending[index] do
      if pending[index].amount <= rest then
        take(index)
      else
        index = index + 1
      end
    end
    if not used then
      local recent = pruneOld(GoldFarm.lootRecent)
      recent[#recent + 1] = { amount = amount, at = clock() }
      if #recent > MAX_QUEST_OPEN then
        table.remove(recent, 1)
      end
    end
  end
  lifeChanged()
end

-- Rückkauf: mindert den Verkauf (zuerst den gezählten, dann den des Startwerts), nie unter 0
local function bookBuyback(life, amount)
  local cut = math.min(amount, life.vendor)
  life.vendor = life.vendor - cut
  if life.base then
    life.base.vendor = math.max(0, life.base.vendor - (amount - cut))
  end
  lifeChanged()
end

-- Quest abgegeben (Annahme, im Spiel prüfen: QUEST_TURNED_IN liefert das Geld als dritten Wert; die Reihenfolge zu PLAYER_MONEY ist unbekannt,
-- deshalb gehen beide). Ist das Geld nicht lesbar oder läuft ein Kampf, bleibt das Gold unter Beute.
function GoldFarm.onQuestMoney(money)
  if ns.inCombat() then
    return
  end
  money = Compat.num(money)
  if not money or money ~= money or money <= 0 then
    return
  end
  GoldFarm.questSeen = GoldFarm.questSeen + 1
  local recent = pruneOld(GoldFarm.lootRecent)
  local last = recent[#recent]
  if last and last.amount == money then
    local rec = record()
    if rec then
      table.remove(recent)
      moveToQuest(lifeFor(rec), money)
      lifeChanged()
    end
    return
  end
  local pending = pruneOld(GoldFarm.questPending)
  pending[#pending + 1] = { amount = money, at = clock() }
  if #pending > MAX_QUEST_OPEN then
    table.remove(pending, 1)
  end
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
    lifeFor(rec)
    local ledger = ledgerFor(rec, money)
    ledger.net = money - ledger.start
  end
end

-- Gehört der Absender einem eigenen Charakter? Name ohne Realm: gleicher Realm wie der aktuelle Charakter, sonst der volle Schlüssel
-- 0.11.1-f: Groß- und Kleinschreibung zählt nicht, und ein Realm-Anhang ("Name-Realm") wird verglichen, ohne Leerzeichen im Realm
local function ownSender(sender)
  if type(sender) ~= "string" or sender == "" or not ns.db then
    return false
  end
  local myKey = ns.charKey()
  local me = myKey and ns.db.chars[myKey]
  local function plain(text)
    return string.lower((string.gsub(text, "%s", "")))
  end
  if string.find(sender, "-", 1, true) then
    local wanted = plain(sender)
    for key in pairs(ns.db.chars) do
      if plain(key) == wanted then
        return true
      end
    end
    -- Absender "Name-Realm" eines Charakters auf dem Realm des aktuellen Charakters: auch gegen Name und Realm der Aufzeichnung vergleichen
    for _, rec in pairs(ns.db.chars) do
      if type(rec) == "table" and type(rec.name) == "string" and type(rec.realm) == "string" and plain(rec.name .. "-" .. rec.realm) == wanted then
        return true
      end
    end
    return false
  end
  if type(me) ~= "table" or type(me.realm) ~= "string" then
    return false
  end
  local wantedName = plain(sender)
  for _, rec in pairs(ns.db.chars) do
    if type(rec) == "table" and type(rec.name) == "string" and plain(rec.name) == wantedName and rec.realm == me.realm then
      return true
    end
  end
  return false
end

GoldFarm.ownSender = ownSender -- 0.11.1-f: für die Prüfpunkte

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

-- Ein Rückkauf macht einen Verkauf rückgängig. Er mindert jedes Ziel "Gold farmen" um den zurückgezahlten Betrag, aber nie mehr, als das Ziel als
-- Verkauf gezählt hat (vendorGained), und nie unter 0 (0.9.2; in 0.9.1 hing es an der erfassten Beute und fiel bei Altware oder Zielen "nur Gold" aus).
function GoldFarm.refundGoals(amount)
  if type(amount) ~= "number" or amount <= 0 then
    return
  end
  local key, today = ns.charKey(), ns.dayKey()
  local found = false
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and goal.id == "goldfarm" and goal.char == key and goal.span == "today" and goal.day == today then
      local cut = math.min(amount, goal.vendorGained or 0)
      if cut > 0 then
        goal.gained = math.max(0, (goal.gained or 0) - cut)
        goal.vendorGained = (goal.vendorGained or 0) - cut
        found = true
      end
    end
  end
  if found then
    Goals.scheduleInvalidate()
  end
end

-- Gold per Post an eigene Charaktere (0.11.1): der Haken auf SetSendMailMoney merkt den Betrag, der Haken auf SendMail den Empfänger
local SEND_WINDOW = 10 -- Sekunden

function GoldFarm.onSetSendMoney(amount)
  GoldFarm.sendMoney = Compat.num(amount)
end

function GoldFarm.onSend(recipient)
  local remembered = GoldFarm.sendMoney
  GoldFarm.sendMoney = nil
  if ns.inCombat() then
    return
  end
  local ok, live = Compat.try("GetSendMailMoney")
  live = ok and Compat.num(live) or nil
  local amount = (live and live > 0) and live or remembered
  if not amount or amount <= 0 or not ownSender(Compat.str(recipient)) then
    return
  end
  local sent = GoldFarm.sent
  local open = (sent and clock() - sent.at <= SEND_WINDOW) and sent.amount or 0
  GoldFarm.sent = { amount = open + amount, at = clock() }
end

-- Wie viel von diesem Geldabgang ist Gold an einen eigenen Charakter? (verbraucht den Merker)
local function takeOwnSent(spend)
  local sent = GoldFarm.sent
  if not sent then
    return 0
  end
  if clock() - sent.at > SEND_WINDOW then
    GoldFarm.sent = nil
    return 0
  end
  local used = math.min(sent.amount, spend)
  sent.amount = sent.amount - used
  if sent.amount <= 0 then
    GoldFarm.sent = nil
  end
  return used
end

-- Rechnet den Unterschied zum letzten Stand aus und verteilt Einnahmen auf Tagesbilanz und Ziele
local processNow
function GoldFarm.process()
  ns.safe("goldfarm:process", processNow) -- Gutachten B1: auch nach einem Fehler werden die Kampf-Merker unten verbraucht
  if not ns.inCombat() and ns.Farm and ns.Farm.endMoney then
    ns.Farm.endMoney() -- 0.12.2: die Merker aus dem Kampf sind verbraucht
  end
end

function processNow()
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
  local lifeRec = record()
  local life = lifeRec and lifeFor(lifeRec) -- vor dem ersten emit (siehe lifeFor)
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
  local incomeKind
  if income > 0 then
    incomeKind = GoldFarm.classify()
    if life then
      bookIncome(life, income, incomeKind) -- direkt, nicht über emit: "other" meldet dort auch Gold AN eigene Charaktere
    end
    emit(income, incomeKind)
  elseif diff < 0 then
    local kind = "spend"
    local out = -diff
    local taken = GoldFarm.merchantOpen and takeBuyback(out) or nil
    if taken then
      kind = "buyback"
      if life then
        bookBuyback(life, out)
      end
      GoldFarm.refundGoals(out) -- 0.9.2: ein Rückkauf mindert die Ziele immer (höchstens um den gezählten Verkauf, nie unter 0), auch ohne erfasste Beute
    elseif not GoldFarm.merchantOpen then
      local own = takeOwnSent(out)
      if own > 0 then
        emit(own, "other") -- Gold an einen eigenen Charakter: keine Ausgabe (die Sitzung zählt "other" nicht)
        out = out - own
      end
    end
    if out > 0 then
      emit(out, kind, taken) -- 0.12.1: bei einem Rückkauf die Einträge mit Artikel-ID und Menge (nur die Farm-Sitzung nutzt sie)
    end
  end
  if GoldFarm.merchantOpen then
    ns.schedule("goldfarmBuyback", 0.3, GoldFarm.readBuyback) -- die Rückkauf-Plätze haben sich durch Verkauf oder Rückkauf verschoben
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
        if incomeKind == "vendor" then
          goal.vendorGained = (goal.vendorGained or 0) + income -- so viel Verkauf hat dieses Ziel gezählt (so viel kann ein Rückkauf höchstens abziehen)
        end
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
    goal.vendorGained = 0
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
  -- 0.12.2: Im Kampf merkt sich die Farm-Sitzung den Gegnertyp des Markers (nur ein Merker, nichts wird gelesen); GoldFarm.process wertet nach dem Kampf aus
  if ns.Farm and ns.Farm.noteMoney and ns.inCombat() then
    ns.Farm.noteMoney()
  end
  GoldFarm.process()
end

function handlers.QUEST_TURNED_IN(_, _, money)
  GoldFarm.onQuestMoney(money)
end

-- Händlerfenster auf oder zu (nur ein Merker für GoldFarm.classify, es wird nichts gelesen)
function handlers.MERCHANT_SHOW()
  GoldFarm.merchantOpen = true
  GoldFarm.buybacks = {}
  GoldFarm.buybackPrices = {}
  GoldFarm.buybackItems = {}
  GoldFarm.readBuyback()
  ns.schedule("goldfarmBuyback", 0.5, GoldFarm.readBuyback) -- die Liste der Rückkäufe ist beim Öffnen vielleicht noch nicht da
  ns.runHooks("merchantShow") -- die Farm-Sitzung merkt sich die Taschen vor dem Verkauf
end

function handlers.MERCHANT_CLOSED()
  GoldFarm.merchantOpen = false
  GoldFarm.buybacks = {} -- ein fehlgeschlagener Rückkauf bleibt nicht hängen
  GoldFarm.buybackPrices = {}
  GoldFarm.buybackItems = {}
  ns.runHooks("merchantClosed")
end


local function hookMail()
  if not Compat.has("hooksecurefunc") then
    return
  end
  -- 0.11.1: Gold, das der Spieler an einen eigenen Charakter schickt
  if Compat.has("SetSendMailMoney") then
    pcall(hooksecurefunc, "SetSendMailMoney", function(amount)
      ns.safe("goldfarm:sendmoney", GoldFarm.onSetSendMoney, amount)
    end)
  end
  if Compat.has("SendMail") then
    pcall(hooksecurefunc, "SendMail", function(recipient)
      ns.safe("goldfarm:sendmail", GoldFarm.onSend, recipient)
    end)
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
  local function onCall(slot)
    ns.safe("goldfarm:buyback", GoldFarm.onBuyback, slot)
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
  -- Nach einem Ladebildschirm ist kein Händlerfenster mehr offen (ein verpasstes Schließen darf nichts hängen lassen)
  if GoldFarm.merchantOpen then
    GoldFarm.merchantOpen = false
    ns.runHooks("merchantClosed")
  end
  GoldFarm.buybacks = {}
  GoldFarm.buybackPrices = {}
  GoldFarm.buybackItems = {}
  if start then
    GoldFarm.lootRecent = {}
    GoldFarm.questPending = {}
    GoldFarm.baseline()
  end
end)
