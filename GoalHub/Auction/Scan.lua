local ADDON, ns = ...

-- Auktionshaus-Scan (0.10.0, ab 0.17.2 mit zwei Wegen): liest auf Klick des Spielers die Preise aller Gegenstände und gibt sie an ns.Prices
-- (Preisspeicher). Gebaut ist es nur mit der öffentlichen Schnittstelle des Spiels (C_AuctionHouse, Warcraft Wiki); der Code ist ganz eigener Code.
--
-- Regeln für beide Wege: Start nur auf Klick (Act.click). Keine Schleife von selbst. GoalHub kauft, bietet und storniert nie und stellt nur auf deinen Klick ein (Auction/Sell.lua). Im Kampf
-- wird nichts gelesen (ein laufender Scan pausiert und geht danach weiter; ist das Auktionshaus dann zu, bricht er ab). Abbruch (Spieler,
-- Auktionshaus zu, Fehler): das bisher Gelesene wird nicht gespeichert (es überschriebe vollständige Daten); der Versuch bleibt als "abgebrochen"
-- vermerkt. Ohne Zeitgeber (kein C_Timer, kein Ersatz) bricht der Scan ab statt sich selbst aufzurufen. Jeder Scan misst Dauer, Seiten, Anfragen und
-- das Warten auf Drossel und Antworten (Chat-Zeile, Diagnose-Bericht, GoalHubDB.auction.lastScan). Das Feld zeigt den Fortschritt höchstens alle
-- 0,5 s, die Hörer höchstens alle 2 s (Start, Ende, Abbruch und Pause melden sofort).
--
-- WEG 1: SCHNELL-SCAN (0.17.2, erster Weg; die Entscheidung von 0.10.0, ReplicateItems nicht zu benutzen, gilt nicht mehr). Auf Klick
-- ReplicateItems() (Annahme: das Spiel erlaubt es nur etwa alle 15 Minuten), warten auf REPLICATE_ITEM_LIST_UPDATE (höchstens 15 s), dann die Liste
-- mit GetReplicateItemInfo(i) in Scheiben aus dem Speicher des Spiels lesen (2000 Zeilen je Bild und höchstens 8 ms; im Kampf pausiert es). Die
-- Zählung beginnt bei 0 (Annahme laut Warcraft Wiki: 0 bis GetNumReplicateItems() - 1). Je Zeile zählen nur Nummer, Stückzahl und Sofortkaufpreis
-- (Preis je Stück = Sofortkauf / Stückzahl; Angebote ohne Sofortkauf zählen nicht). Preisregel (je Nummer, fester Speicher): die DREI billigsten
-- Angebote und die Gesamtmenge werden gemerkt; vom billigsten aufwärts gilt der erste Preis, bei dem die bis dahin aufgelaufene Menge mindestens
-- 3 % der Gesamtmenge erreicht (OUTLIER_SHARE), spätestens der dritte (OUTLIER_MAX); bei weniger Angeboten das letzte vorhandene, bei einem Angebot
-- dessen Preis. So dämpft die Regel bis zu zwei Lockangebote. Varianten (Stufe, Suffix) unterscheidet der Komplettabzug nicht: alle Zeilen einer
-- Nummer laufen zusammen (GRENZE; der Seiten-Scan trennt sie). Das Ergebnis geht über dasselbe Prices.commit wie beim Seiten-Scan.
-- RÜCKFALL auf Weg 2, still und ohne Fehlermeldung (ein Satz im Chat): Funktion oder Ereignis fehlt, der Aufruf scheitert, 15 s keine Antwort,
-- keine Zeilen, unbrauchbare Zeilen (mehr als 20 %), die Liste ändert sich beim Lesen, Sperrzeit seit dem letzten Komplettabzug, Haken in den
-- Einstellungen aus. Gemerkt (GoalHubDB.auction.fast, kontoweit): Zeitpunkt des letzten Komplettabzugs (Sperrzeit, überlebt /reload) und ob er in
-- dieser Spielfassung ging (works, mit build). Erst der ZWEITE harte Fehler in Folge (Aufruf scheitert, unbrauchbare Zeilen) setzt "geht in dieser
-- Spielfassung nicht"; weiche Fehlversuche (keine Antwort, leere Liste) erst der DRITTE in Folge, weil ein anderes Addon den Komplettabzug kurz
-- vorher gezogen haben kann. Eine neue Spielfassung oder der Haken in den Einstellungen (aus und wieder an) probiert es wieder. Im Schnell-Scan
-- sendet GoalHub keine Suche: eine eigene Suche des Spielers stört ihn nicht.
--
-- WEG 2: SEITEN-SCAN (der alte Weg und der Rückfall). Eine leere Suche (SendBrowseQuery, ohne Sortierung und Filter: ob eine Sortierung die
-- Seitenzahl senkt, ohne Daten zu verlieren, ist nicht belegt), dann RequestMoreBrowseResults, bis HasFullBrowseResults wahr ist. Die Ergebnisliste
-- des Spiels ist kumulativ: nur das Neue wird verarbeitet. Je Gegenstand zählt (0.11.1) der niedrigste Preis der Variante mit der größten Menge
-- (Variante = itemLevel und itemSuffix des itemKey, z. B. "... des Bären"); die Mengen aller Varianten werden summiert.
-- GRENZE: Ein einzelnes Lockangebot (ein Stück weit unter dem Markt) innerhalb einer Variante erkennt der Seiten-Scan nicht: der Mindestpreis einer
-- Variante ist der niedrigste Preis, den das Spiel dort meldet. Die Hilfetexte sagen das auch.
-- Nur solange der eigene Scan auf eine Antwort wartet, reagiert GoalHub auf die Ergebnis-Ereignisse (der Spieler kann nebenher selbst suchen).
-- Drossel: jede Anfrage nur, wenn IsThrottledMessageSystemReady wahr ist (sonst warten; alle 0,1 Sekunden nachsehen, das Ereignis
-- AUCTION_HOUSE_THROTTLED_SYSTEM_READY löst sofort aus); Zeitlimit je Seite 20 s. Pausen (Kampf, Verkaufen-Reiter) sehen einmal je Sekunde nach.
-- Pause, solange das Verkaufsfenster des Auktionshauses sichtbar ist (dort stören eigene Anfragen die Oberfläche des Spiels).
-- Sucht der Spieler währenddessen selbst, ersetzt das Spiel die Liste: GoalHub hängt sich per hooksecurefunc an SendBrowseQuery;
-- ein Aufruf, den nicht der eigene Scan macht (Merker Scan.ownCall), bricht den Scan ab ("foreign"). 0.11.1: SendSearchQuery und
-- SearchForFavorites lösen keinen Abbruch mehr aus (das Spiel ruft sie selbst im Verkaufen-Reiter und beim Öffnen auf; sie ersetzen die Liste
-- der Durchsuchen-Ansicht nicht). Auch ein fremdes SendBrowseQuery zählt nicht, solange die Pause im Verkaufen-Reiter gilt und in den ersten
-- 3 Sekunden nach dem Öffnen des Auktionshauses (OPEN_GRACE): so ruft das Spiel selbst die Durchsuchen-Ansicht auf.
-- Annahme, in Forever prüfen: das Spiel ruft SendBrowseQuery und SendSearchQuery beim Öffnen und im Verkaufen-Reiter selbst auf.
-- Zusätzlich bricht er ab, wenn die Liste kürzer wird als das schon Verarbeitete. Obergrenzen: 3 Antworten ohne neue Zeilen in Folge,
-- höchstens 10 Minuten und 500 Seiten.
-- Alle Annahmen: in Forever prüfen (Ereignisnamen, Felder itemKey.itemID, minPrice, totalQuantity, Frame AuctionHouseFrame, die Funktionen und
-- die Rückgabereihenfolge des Komplettabzugs).

local Compat = ns.Compat
local L = ns.L
local Theme = ns.Theme
local Act = ns.Act
local Prices = ns.Prices

local Scan = { listeners = {}, eventStatus = {}, open = false, state = { phase = "idle" } }
ns.Scan = Scan

local PAGE_TIMEOUT = 20 -- Sekunden, die eine Anfrage auf Antwort wartet
local THROTTLE_GAP = 0.1 -- 0.17.2: Sekunden zwischen zwei Versuchen, solange die Drossel des Spiels noch zu ist (das Ereignis THROTTLED_SYSTEM_READY löst sofort aus, das hier ist nur die Sicherung)
local POLL_GAP = 1 -- Sekunden, nach denen auf eine Antwort gewartet und das Zeitlimit geprüft wird
local PAUSE_GAP = 1 -- Sekunden zwischen zwei Nachsehen, solange der Scan im Kampf oder im Verkaufen-Reiter pausiert
local UI_GAP = 0.5 -- 0.17.2: das Feld zeigt den Fortschritt höchstens alle 0,5 Sekunden neu (nicht bei jeder Seite)
local LISTENER_GAP = 2 -- 0.17.2: die Hörer (Reiter Gold) bekommen den Fortschritt höchstens alle 2 Sekunden; Start, Ende, Abbruch und Pause melden sofort
local FAST_LOCK = 900 -- Sekunden Sperrzeit des Spiels zwischen zwei Komplettabzügen (Annahme, im Spiel prüfen)
local FAST_TIMEOUT = 15 -- Sekunden, die der Schnell-Scan auf REPLICATE_ITEM_LIST_UPDATE wartet
local FAST_SLICE = 2000 -- Zeilen je Bild beim Lesen
local FAST_BUDGET_MS = 8 -- Millisekunden je Bild beim Lesen (gemessen alle 100 Zeilen)
local FAST_BAD_SHARE = 0.2 -- mehr unbrauchbare Zeilen als dieser Anteil: der Schnell-Scan glaubt den Daten nicht
local FAST_BAD_MIN = 20 -- ab so vielen beurteilten Zeilen gilt der Anteil
local OUTLIER_SHARE = 0.03 -- Lockangebote: es gilt der erste Preis, hinter dem (billigste zuerst) mindestens 3 % der Gesamtmenge stehen ...
local OUTLIER_MAX = 3 -- ... spätestens der dritte (je Nummer werden nur die drei billigsten Angebote gemerkt; fastFinish rechnet fest mit drei)
local FAST_HARD_LIMIT = 2 -- so viele harte Fehler (Aufruf scheitert, unbrauchbare Zeilen) in Folge: "geht in dieser Spielfassung nicht"
local FAST_SOFT_LIMIT = 3 -- so viele weiche Fehlversuche (keine Antwort, leere Liste) in Folge: ebenso (ein anderes Addon kann kurz vorher abgezogen haben)
local MAX_EMPTY = 3 -- so viele Antworten in Folge ohne neue Zeilen, dann Abbruch
local MAX_SECONDS = 600 -- Gesamtgrenze: 10 Minuten
local MAX_PAGES = 500 -- Gesamtgrenze: Seiten (Antworten)
local OPEN_GRACE = 3 -- Sekunden nach dem Öffnen des Auktionshauses, in denen eine Suche des Spiels keinen Abbruch auslöst

local EVENTS = {
  "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
  "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE",
  "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "REPLICATE_ITEM_LIST_UPDATE",
}
Scan.events = EVENTS

-- 0.32.0: die Lockangebot-Regel an EINER Stelle (Schnell verkaufen rechnet mit derselben Regel wie der Scan). offers: Angebote aufsteigend nach Preis,
-- je { qty, price } (Preis je Stück); total: die Gesamtmenge aller Angebote (fehlt sie, zählt die Summe der übergebenen). Es gilt der erste Preis,
-- hinter dem mindestens OUTLIER_SHARE der Gesamtmenge stehen, spätestens der dritte; bei weniger Angeboten das letzte. nil ohne Angebot.
function Scan.baitPrice(offers, total)
  if type(offers) ~= "table" or #offers == 0 then
    return nil
  end
  local sum = tonumber(total)
  if not sum or sum <= 0 then
    sum = 0
    for _, offer in ipairs(offers) do
      sum = sum + (tonumber(offer.qty) or 0)
    end
  end
  local need = OUTLIER_SHARE * sum
  local price, cum = nil, 0
  for i = 1, math.min(#offers, OUTLIER_MAX) do
    price = offers[i].price
    cum = cum + (tonumber(offers[i].qty) or 0)
    if cum >= need then
      break
    end
  end
  return price
end

local function now()
  return (type(time) == "function") and time() or 0
end

---------------------------------------------------------------------------
-- Hörer
---------------------------------------------------------------------------

function Scan.addListener(fn)
  if type(fn) == "function" then
    Scan.listeners[#Scan.listeners + 1] = fn
  end
end

local refreshDock

local lastUi, lastListeners -- 0.17.2: wann das Feld und die Hörer zuletzt den Fortschritt bekamen (GetTime)

local function runListeners()
  for _, fn in ipairs(Scan.listeners) do
    ns.safe("scan:listener", fn)
  end
end

local function clock()
  return (type(GetTime) == "function") and GetTime() or 0
end

-- Eine Zustandsänderung (Start, Ende, Abbruch, Pause, Auktionshaus auf oder zu): Feld und alle Hörer sofort
local function changed()
  lastUi, lastListeners = clock(), clock()
  refreshDock()
  runListeners()
end

-- 0.17.2: der Fortschritt zwischen zwei Zustandsänderungen. Das Feld wird höchstens alle UI_GAP Sekunden neu gezeichnet, die Hörer (der Reiter
-- Gold baut dabei seine Liste neu) höchstens alle LISTENER_GAP Sekunden; ein Rest wird nachgeholt (ein Zeitgeber), damit die letzte Zahl nicht fehlt.
local function progress()
  if not Scan.isRunning() then
    return
  end
  local t = clock()
  local first = not Scan.state.shown -- die erste Zahl ("warte auf das Auktionshaus" wird zu "N gelesen") erscheint sofort
  Scan.state.shown = true
  if lastUi and t - lastUi < UI_GAP and not first then
    ns.schedule("auctionScanUi", UI_GAP - (t - lastUi) + 0.01, function()
      if Scan.isRunning() then
        local at = clock()
        lastUi = at
        refreshDock()
        if not lastListeners or at - lastListeners >= LISTENER_GAP then
          lastListeners = at
          runListeners()
        end
      end
    end)
    return
  end
  lastUi = t
  refreshDock()
  if not lastListeners or t - lastListeners >= LISTENER_GAP then
    lastListeners = t
    runListeners()
  end
end

---------------------------------------------------------------------------
-- Zustand
---------------------------------------------------------------------------

function Scan.supported()
  return Compat.ah.available()
end

function Scan.isRunning()
  return Scan.state.phase == "running"
end

---------------------------------------------------------------------------
-- 0.17.2: Schnell-Scan: Einstellung, Merker, Plan
---------------------------------------------------------------------------

local function fastEnabled()
  local set = ns.db and ns.db.settings
  return not (type(set) == "table" and set.fastScan == false)
end

-- Die Spielfassung, damit "geht hier nicht" bei einer neuen Fassung neu probiert wird
local function buildKey()
  local ok, version, build = Compat.try("GetBuildInfo")
  version, build = ok and Compat.str(version) or nil, ok and Compat.str(build) or nil
  return (version or "?") .. "-" .. (build or "?")
end

-- Der Merker des Komplettabzugs: { at = Zeitpunkt des letzten Aufrufs, works = true/false/nil, build = Spielfassung, misses = Fehlversuche in Folge }
local function fastRecord(create)
  local db = ns.db
  if type(db) ~= "table" then
    return nil
  end
  if type(db.auction) ~= "table" then
    if not create then
      return nil
    end
    db.auction = {}
  end
  local rec = db.auction.fast
  if type(rec) ~= "table" then
    if not create then
      return nil
    end
    rec = {}
    db.auction.fast = rec
  end
  return rec
end

-- Der Haken in den Einstellungen wurde wieder angemacht: der Schnell-Scan darf es neu versuchen
function Scan.resetFastMemory()
  local rec = fastRecord(false)
  if rec then
    rec.works, rec.build, rec.misses, rec.hard = nil, nil, nil, nil
  end
end

-- Welcher Weg gilt jetzt? Liefert "fast" oder "pages", dazu bei "pages" den Grund ("off", "noapi", "failed", "lock") und bei "lock" die
-- Minuten bis zum nächsten Schnell-Scan.
function Scan.fastPlan()
  if not fastEnabled() then
    return "pages", "off"
  end
  if not Compat.ah.canReplicate() or Scan.eventStatus.REPLICATE_ITEM_LIST_UPDATE ~= true then
    return "pages", "noapi"
  end
  local rec = fastRecord(false)
  if rec then
    if rec.works == false and rec.build == buildKey() then
      return "pages", "failed"
    end
    local left = type(rec.at) == "number" and rec.at <= now() and FAST_LOCK - (now() - rec.at) or 0
    if left > 0 then
      return "pages", "lock", math.max(1, math.ceil(left / 60))
    end
  end
  return "fast"
end

-- Der Satz, der sagt, was beim Klick passiert (Feld am Auktionshaus, Reiter Gold)
function Scan.wayText()
  local way, why, minutes = Scan.fastPlan()
  if way == "fast" then
    return L.goldWayFast
  elseif why == "lock" then
    return string.format(L.goldWayLock, minutes)
  elseif why == "off" then
    return L.goldWayOff
  elseif why == "failed" then
    return L.goldWayFailed
  end
  return L.goldWayPages
end

-- Ist das Verkaufsfenster des Auktionshauses zu sehen? Annahme, in Forever prüfen: AuctionHouseFrame.ItemSellFrame und .CommoditiesSellFrame
local function sellVisible()
  return Act.gameShown("AuctionHouseFrame.ItemSellFrame") == true or Act.gameShown("AuctionHouseFrame.CommoditiesSellFrame") == true
end

-- Kann ein Scan starten? Liefert true oder false und einen Schlüssel in Locale.lua
function Scan.canStart()
  if Scan.isRunning() then
    return false, "goldBusy"
  end
  if not Scan.supported() then
    return false, "goldNoApi"
  end
  if not Scan.open then
    return false, "goldNeedAH"
  end
  if ns.inCombat() then
    return false, "restsInCombat"
  end
  if ns.Sell and ns.Sell.busy and ns.Sell.busy() then
    return false, "sellScanBlocked" -- 0.32.0: Schnell verkaufen wartet auf eine Antwort oder stellt gerade ein
  end
  return true
end

-- Der Satz zum Fortschritt (oder nil, wenn nichts läuft)
function Scan.progressText()
  local st = Scan.state
  if st.phase ~= "running" then
    return nil
  end
  if st.paused == "sell" then
    return L.goldPausedSell
  elseif st.paused == "combat" then
    return L.goldPausedCombat
  elseif st.mode == "fast" and st.fast then
    local f = st.fast
    if f.stage == "read" and f.n then
      return string.format(L.goldReading, ns.formatNumber(f.at or 0), ns.formatNumber(f.n))
    end
    return L.goldWaiting
  elseif (st.distinct or 0) == 0 then
    return L.goldWaiting
  end
  return string.format(L.goldScanning, ns.formatNumber(st.distinct))
end

---------------------------------------------------------------------------
-- Ablauf
---------------------------------------------------------------------------

local FAIL_KEYS = {
  closed = "goldFailClosed", timeout = "goldFailTimeout", error = "goldFailError", failure = "goldFailFailure", cancel = "goldFailCancel",
  foreign = "goldFailForeign", nomore = "goldFailNoMore", limit = "goldFailLimit", notimer = "goldFailNoTimer",
}

-- 0.17.2: Messung. Wo bleibt die Zeit? Je Scan zählt GoalHub mit: Dauer, Seiten, Anfragen, Warten auf die Drossel des Spiels, Warten auf
-- Antworten. Das Ergebnis steht als Zeile im Chat, im Diagnose-Bericht (Scan.lastLine) und in GoalHubDB.auction.lastScan (überlebt /reload).
local function tenth(x)
  return math.floor((tonumber(x) or 0) * 10 + 0.5) / 10
end

-- "14 s" oder "2 Min. 10 s"
local function durationText(seconds)
  seconds = math.max(0, math.floor((tonumber(seconds) or 0) + 0.5))
  if seconds < 60 then
    return string.format(L.goldDurSec, seconds)
  end
  return string.format(L.goldDurMinSec, math.floor(seconds / 60), seconds % 60)
end

-- Hält die Messung des gerade beendeten oder abgebrochenen Scans fest (nur Zahlen, klein)
function Scan.recordLast(done)
  local st = Scan.state
  local db = ns.db
  if type(db) ~= "table" then
    return
  end
  if type(db.auction) ~= "table" then
    db.auction = {}
  end
  local s = st.stats or {}
  db.auction.lastScan = {
    at = now(), done = done and true or false, reason = st.reason, way = st.mode or "pages", fell = st.fellBack,
    seconds = tenth(clock() - (s.t0 or clock())), items = st.count or st.distinct or 0, pages = st.pages or 0, requests = s.requests or 0,
    throttle = tenth(s.throttleWait), answer = tenth(st.mode == "fast" and st.answerAfter or s.answerWait),
    read = st.readSeconds and tenth(st.readSeconds) or nil, rows = st.rows,
  }
end

-- Die Messung als eine Zeile für den Diagnose-Bericht (Zahlen, nicht übersetzt) oder nil
function Scan.lastLine()
  local db = ns.db
  local last = type(db) == "table" and type(db.auction) == "table" and db.auction.lastScan or nil
  if type(last) ~= "table" then
    return nil
  end
  return string.format("%s way=%s items=%s pages=%s requests=%s seconds=%s throttleWait=%s answerWait=%s%s%s", last.done and "done" or ("failed:" .. tostring(last.reason)),
    tostring(last.way), tostring(last.items), tostring(last.pages), tostring(last.requests), tostring(last.seconds), tostring(last.throttle),
    tostring(last.answer), last.fell and (" fellBackFrom=" .. tostring(last.fell)) or "", (last.read and (" readSeconds=" .. tostring(last.read)) or "")
    .. (last.rows and (" rows=" .. tostring(last.rows)) or ""))
end

-- Bricht ab. Das Gelesene wird nicht gespeichert; der Versuch bleibt vermerkt.
function Scan.abort(reason)
  local st = Scan.state
  if st.phase ~= "running" then
    return
  end
  st.phase = "failed"
  st.reason = reason
  Prices.recordTry(st.distinct or 0, now(), reason)
  Scan.recordLast(false)
  st.price, st.qty, st.top, st.topKey, st.vprice, st.vqty, st.fast = nil, nil, nil, nil, nil, nil, nil
  ns.print(L[FAIL_KEYS[reason] or "goldFailError"])
  changed()
end

function Scan.cancel()
  Scan.abort("cancel")
end

-- Plant den nächsten Takt. Gibt es keinen Zeitgeber, führt ns.schedule die Funktion sofort aus: das erkennt der Merker, und der Scan bricht
-- ab, statt sich in einer Schleife selbst aufzurufen.
local function schedule(delay)
  local immediate = true
  local noTimer = false
  ns.schedule("auctionScan", delay, function()
    if immediate then
      noTimer = true
      return
    end
    Scan.tick()
  end)
  immediate = false
  if noTimer then
    Scan.abort("notimer")
  end
end

local function finish()
  local st = Scan.state
  local seconds = math.max(0, now() - (st.startedAt or now()))
  -- 0.11.1: der Preisspeicher schreibt in Scheiben; die Schätze rechnen erst danach mit den neuen Preisen (done)
  local count = Prices.commit(st.price, st.qty, now(), seconds, function()
    if ns.Treasures then
      ns.Treasures.invalidate()
    end
    ns.schedule("deskScan", 0.1, ns.TradeDesk.afterScan)
  end, st.mode == "fast" and "f" or "p") -- der Weg steht im Verlaufseintrag: Trends vergleichen nur Scans desselben Wegs
  st.phase, st.count, st.seconds = "done", count, seconds
  st.price, st.qty, st.top, st.topKey, st.vprice, st.vqty = nil, nil, nil, nil, nil, nil
  Scan.recordLast(true)
  ns.print(string.format(L.goldScanDone, ns.formatNumber(count), seconds))
  local s = st.stats
  if st.mode == "fast" then
    ns.print(string.format(L.goldStatsFast, ns.formatNumber(st.rows or 0), durationText(clock() - s.t0), durationText(st.answerAfter),
      durationText(st.readSeconds)))
  else
    local line = string.format(L.goldStatsPages, ns.formatNumber(st.pages or 0), ns.formatNumber(count), durationText(clock() - s.t0),
      durationText(s.throttleWait), durationText(s.answerWait))
    if st.fastWaited then
      line = line .. " " .. string.format(L.goldStatsFellNote, durationText(st.fastWaited)) -- nach einem Rückfall: wie viel davon der Schnell-Scan gekostet hat
    end
    ns.print(line)
  end
  changed()
end

---------------------------------------------------------------------------
-- 0.17.2: Schnell-Scan
---------------------------------------------------------------------------

-- Zurück auf den Seiten-Scan, still: ein Satz im Chat, nichts Gelesenes bleibt. hard = der Komplettabzug selbst taugt hier nicht (Fehler,
-- unbrauchbare Zeilen); sonst (keine Antwort, leere Liste) kann es an der Sperre des Spiels liegen.
local function fastFail(reason, hard)
  local st = Scan.state
  local rec = fastRecord(true)
  if rec and reason ~= "changed" then
    local build = buildKey()
    local workedBefore = rec.works == true and rec.build == build
    if hard then
      rec.hard = (rec.hard or 0) + 1
      if rec.hard >= FAST_HARD_LIMIT and not workedBefore then
        rec.works, rec.build = false, build -- zweimal in Folge ein harter Fehler, und er ging hier nie: gilt als "geht nicht"
      end
    else
      rec.misses = (rec.misses or 0) + 1
      if rec.misses >= FAST_SOFT_LIMIT and not workedBefore then
        rec.works, rec.build = false, build -- dreimal in Folge ohne Antwort, und er ging hier nie: gilt als "geht nicht"
      end
    end
  end
  st.fellBack = reason
  st.fastWaited = clock() - st.stats.t0 -- so lange hat der Versuch gedauert (für die Messzeile)
  ns.print(L.goldFastFallback)
  st.mode, st.fast, st.rows = "pages", nil, nil
  st.step, st.processed, st.distinct, st.pages, st.empty = "query", 0, 0, 0, 0
  st.price, st.qty, st.top, st.topKey, st.vprice, st.vqty = {}, {}, {}, {}, {}, {}
  st.awaiting, st.sentAt, st.missed, st.shown = nil, nil, nil, nil
  st.clock = (type(GetTime) == "function") and GetTime() or nil -- die Gesamtgrenze des Seiten-Scans zählt ab hier
  changed()
  Scan.tick()
end

-- Berechnet aus den Zeilen je Gegenstand den Preis (Regel OUTLIER_SHARE) und übergibt an den Preisspeicher
local function fastFinish()
  local st = Scan.state
  local f = st.fast
  local price, qty, distinct = {}, {}, 0
  for id, p1 in pairs(f.p1) do
    -- Vom billigsten aufwärts gilt der erste Preis, bei dem die bis dahin aufgelaufene Menge mindestens OUTLIER_SHARE der Gesamtmenge erreicht,
    -- spätestens der dritte (OUTLIER_MAX). Weniger Angebote: das letzte vorhandene. Ein Angebot: dessen Preis.
    local sum = f.sum[id]
    local need = OUTLIER_SHARE * sum
    local p, cum = p1, f.q1[id]
    if cum < need and f.p2[id] then
      p, cum = f.p2[id], cum + f.q2[id]
      if cum < need and f.p3[id] then
        p = f.p3[id]
      end
    end
    price[id], qty[id] = p, sum
    distinct = distinct + 1
  end
  if distinct == 0 then
    fastFail(f.bad == 0 and "empty" or "garbage", f.bad ~= 0) -- nur Angebote ohne Sofortkauf: keine Daten, aber nicht unbrauchbar
    return
  end
  st.price, st.qty, st.distinct, st.rows = price, qty, distinct, f.rows
  st.readSeconds = clock() - f.readStarted
  st.fast = nil -- die Rohdaten werden nicht mehr gebraucht
  local rec = fastRecord(true)
  if rec then
    rec.works, rec.build, rec.misses, rec.hard = true, buildKey(), 0, 0
  end
  finish()
end

-- Liest eine Scheibe der Liste. Das Zeitbudget (FAST_BUDGET_MS) und die Zeilenzahl (FAST_SLICE) begrenzen sie, damit das Spiel nicht ruckelt.
local function fastRead()
  local st = Scan.state
  local f = st.fast
  if not f.reader then
    local n = Compat.ah.numReplicate()
    if not n or n <= 0 then
      fastFail("empty")
      return
    end
    local reader = Compat.ah.replicateReader()
    if not reader then
      fastFail("error", true)
      return
    end
    -- je Nummer nur das Nötigste (fester Speicher): die DREI billigsten Angebote (Stückpreis, Menge) und die Gesamtmenge.
    -- Die Zählung des Spiels beginnt bei 0 (Annahme laut Warcraft Wiki: GetReplicateItemInfo(index) von 0 bis GetNumReplicateItems() - 1): f.at ist die
    -- nächste zu lesende Zeile und zugleich die Zahl der schon gelesenen.
    f.reader, f.n, f.at, f.readStarted = reader, n, 0, clock()
    f.p1, f.q1, f.p2, f.q2, f.p3, f.q3, f.sum = {}, {}, {}, {}, {}, {}, {}
    f.rows, f.ok, f.nobuy, f.bad, f.secret = 0, 0, 0, 0, 0
  elseif Compat.ah.numReplicate() ~= f.n then
    fastFail("changed") -- die Liste hat sich beim Lesen geändert (das Spiel hat sie ersetzt): nicht mischen
    return
  end
  local profile = Compat.profileClock()
  local started = profile and profile() or 0
  local last = math.min(f.n - 1, f.at + FAST_SLICE - 1)
  local first = f.at
  local i = first
  local read, p1, q1, p2, q2, p3, q3, sum = f.reader, f.p1, f.q1, f.p2, f.q2, f.p3, f.q3, f.sum
  while i <= last do
    local kind, id, count, buyout = read(i)
    f.rows = f.rows + 1
    if kind == "ok" then
      f.ok = f.ok + 1
      local unit = math.floor(buyout / count + 0.5)
      if unit < 1 then
        unit = 1
      end
      sum[id] = (sum[id] or 0) + count
      local a = p1[id]
      if a == nil then
        p1[id], q1[id] = unit, count
      elseif unit < a then
        p3[id], q3[id], p2[id], q2[id] = p2[id], q2[id], a, q1[id] -- die drei Plätze rücken nach
        p1[id], q1[id] = unit, count
      elseif p2[id] == nil or unit < p2[id] then
        p3[id], q3[id] = p2[id], q2[id]
        p2[id], q2[id] = unit, count
      elseif p3[id] == nil or unit < p3[id] then
        p3[id], q3[id] = unit, count
      end
    elseif kind == "nobuyout" then
      f.nobuy = f.nobuy + 1
    elseif kind == "secret" then
      f.secret = f.secret + 1
    else
      f.bad = f.bad + 1
    end
    i = i + 1
    if profile and (i - first) % 100 == 0 and i <= last and profile() - started > FAST_BUDGET_MS then
      break
    end
  end
  f.at = i
  -- Den Daten glauben? Nach der ersten Scheibe muss mindestens eine Zeile lesbar gewesen sein, und es dürfen nicht mehr als 20 % unbrauchbar sein
  local judged = f.rows - f.secret
  if judged > 0 and f.ok + f.nobuy == 0 then
    fastFail("garbage", true)
    return
  end
  if judged >= FAST_BAD_MIN and f.bad > judged * FAST_BAD_SHARE then
    fastFail("garbage", true)
    return
  end
  if f.at >= f.n then
    fastFinish()
    return
  end
  progress()
  schedule(0) -- die nächste Scheibe im nächsten Bild
end

-- Der Takt des Schnell-Scans (Pausen und das Auktionshaus-zu sind schon in Scan.tick behandelt)
local function fastTick()
  local st = Scan.state
  local f = st.fast
  if f.stage == "request" then
    f.stage = "wait" -- vorher setzen: antwortet das Spiel schon während des Aufrufs, passt das Ereignis
    f.sentAt = GetTime()
    f.deadline = f.sentAt + FAST_TIMEOUT
    st.stats.requests = st.stats.requests + 1
    if not Compat.ah.replicate() then
      fastFail("error", true)
      return
    end
    local rec = fastRecord(true)
    if rec then
      rec.at = now() -- ab hier läuft die Sperrzeit des Spiels
    end
    if f.stage == "wait" then
      schedule(POLL_GAP)
    end
    return
  end
  if f.stage == "wait" then
    if GetTime() > f.deadline then
      fastFail("noevent")
      return
    end
    schedule(POLL_GAP)
    return
  end
  fastRead()
end

-- Schickt die nächste Anfrage (erst die leere Suche, dann "mehr")
local function send()
  local st = Scan.state
  local ok
  Scan.ownCall = true -- die Haken an den Such-Funktionen sollen den eigenen Aufruf nicht für eine fremde Suche halten
  if st.step == "query" then
    ok = Compat.ah.sendBrowseQuery({ searchString = "", sorts = {}, filters = {}, itemClassFilters = {} })
  else
    ok = Compat.ah.requestMore()
  end
  Scan.ownCall = false
  if not ok then
    Scan.abort("error")
    return
  end
  st.awaiting = true
  st.sentAt = GetTime()
  st.deadline = st.sentAt + PAGE_TIMEOUT
  local stats = st.stats
  stats.requests = stats.requests + 1
  if st.wantSince then
    stats.throttleWait = stats.throttleWait + (st.sentAt - st.wantSince) -- so lange hat die Drossel des Spiels die Anfrage aufgehalten
    st.wantSince = nil
  end
  schedule(POLL_GAP)
end

-- Verarbeitet die Ergebnisse, die dazugekommen sind
local function onResults()
  local st = Scan.state
  if st.phase ~= "running" or not st.awaiting then
    return -- nur, solange der eigene Scan wartet (ein zweites Ereignis zur selben Seite tut nichts mehr)
  end
  if st.sentAt then
    st.stats.answerWait = st.stats.answerWait + (GetTime() - st.sentAt) -- die Antwort ist da; was danach im Kampf wartet, zählt nicht mit
    st.sentAt = nil
  end
  if ns.inCombat() then
    st.missed = true -- im Kampf wird nichts gelesen; nach dem Kampf geholt
    return
  end
  st.missed = nil
  local list = Compat.ah.browseResults()
  if not list then
    Scan.abort("error")
    return
  end
  local before = st.processed or 0
  if #list < before then
    Scan.abort("foreign") -- die Liste ist kürzer geworden: das Spiel hat sie ersetzt (der Spieler hat selbst gesucht)
    return
  end
  for i = before + 1, #list do
    local entry = list[i]
    local key = type(entry) == "table" and not Compat.isSecret(entry) and entry.itemKey or nil
    local id = type(key) == "table" and Compat.num(key.itemID) or nil
    local price = type(entry) == "table" and Compat.num(entry.minPrice) or nil
    local qty = type(entry) == "table" and Compat.num(entry.totalQuantity) or nil
    if id and price and price > 0 and qty and qty > 0 then
      -- 0.11.1: Varianten gleicher Nummer (itemLevel, itemSuffix) werden einzeln geführt; gespeichert wird der niedrigste Preis der Variante
      -- mit der größten Menge (bei gleicher Menge die billigere), die Menge ist die Summe aller Varianten. Dieselbe Variante noch einmal
      -- (mehrere Zeilen): niedrigster Preis, Mengen addiert.
      local vkey = tostring(id) .. ":" .. tostring(Compat.num(key.itemLevel) or 0) .. ":" .. tostring(Compat.num(key.itemSuffix) or 0)
      local vp, vq = st.vprice[vkey], st.vqty[vkey]
      if vp then
        vp, vq = math.min(vp, price), vq + qty
      else
        vp, vq = price, qty
      end
      st.vprice[vkey], st.vqty[vkey] = vp, vq
      if st.price[id] == nil then
        st.distinct = st.distinct + 1
        st.qty[id] = 0
        st.price[id], st.top[id], st.topKey[id] = vp, vq, vkey
      elseif st.topKey[id] == vkey then
        st.price[id], st.top[id] = vp, vq
      elseif vq > st.top[id] or (vq == st.top[id] and vp < st.price[id]) then
        st.price[id], st.top[id], st.topKey[id] = vp, vq, vkey
      end
      st.qty[id] = st.qty[id] + qty
    end
  end
  st.processed = #list
  st.awaiting = false
  st.step = "more"
  st.pages = (st.pages or 0) + 1
  st.empty = (#list == before) and (st.empty or 0) + 1 or 0
  if Compat.ah.hasFull() then
    finish()
    return
  end
  if st.empty >= MAX_EMPTY then
    Scan.abort("nomore")
    return
  end
  if st.pages >= MAX_PAGES then
    Scan.abort("limit")
    return
  end
  progress()
  Scan.tick()
end

-- Der Takt (Pausen, Drossel, Zeitlimit, nächste Anfrage; mit Pausen und beim Warten höchstens einmal je Sekunde, bei geschlossener Drossel alle 0,1 s)
function Scan.tick()
  local st = Scan.state
  if st.phase ~= "running" then
    return
  end
  if not Scan.open then
    Scan.abort("closed")
    return
  end
  if type(GetTime) == "function" and st.clock and GetTime() - st.clock > MAX_SECONDS then
    Scan.abort("limit")
    return
  end
  local pause
  if ns.inCombat() then
    pause = "combat"
  elseif sellVisible() and not (st.mode == "fast" and st.fast.stage ~= "request") then
    pause = "sell" -- der Schnell-Scan schickt nur den einen Aufruf; danach stört das Lesen aus dem Speicher das Verkaufsfenster nicht
  end
  if pause then
    if st.paused ~= pause then
      st.paused = pause
      changed()
    end
    schedule(PAUSE_GAP)
    return
  end
  if st.paused then
    st.paused = nil
    changed()
  end
  if st.mode == "fast" then
    fastTick()
    return
  end
  if st.awaiting then
    if st.missed then
      onResults()
      return
    end
    if GetTime() > st.deadline then
      Scan.abort("timeout")
      return
    end
    schedule(POLL_GAP)
    return
  end
  if not Compat.ah.throttleReady() then
    st.wantSince = st.wantSince or GetTime()
    schedule(THROTTLE_GAP) -- die Drossel des Spiels: auf AUCTION_HOUSE_THROTTLED_SYSTEM_READY oder den nächsten Takt (0,1 s) warten
    return
  end
  send()
end

-- Startet den Scan. Nur aus einem Klick (Act.click); sonst wird nichts getan.
function Scan.start()
  if not Act.clicking then
    Act.refused = Act.refused + 1
    return false, "click"
  end
  local ok, why = Scan.canStart()
  if not ok then
    ns.print(L[why])
    return false, why
  end
  Scan.hookSearches()
  local way = Scan.fastPlan()
  Scan.state = {
    phase = "running", step = "query", processed = 0, distinct = 0, price = {}, qty = {}, top = {}, topKey = {}, vprice = {}, vqty = {}, startedAt = now(),
    clock = (type(GetTime) == "function") and GetTime() or nil, pages = 0, empty = 0, mode = way,
    stats = { requests = 0, throttleWait = 0, answerWait = 0, t0 = clock() },
  }
  if way == "fast" then
    Scan.state.fast = { stage = "request" }
  end
  lastUi, lastListeners = nil, nil
  changed()
  Scan.tick()
  return true
end

---------------------------------------------------------------------------
-- Fremde Suche des Spielers
---------------------------------------------------------------------------

-- 0.32.0: Die Suchen von Schnell verkaufen (SendSearchQuery, SendSellSearchQuery) stehen bewusst NICHT in dieser Liste: sie ersetzen die Durchsuchen-Liste
-- nicht und gelten nie als Störung des Scans (Schnell verkaufen sucht ohnehin nie, solange ein Scan läuft).
local SEARCH_CALLS = { "SendBrowseQuery" } -- 0.11.1: nur eine fremde Durchsuchen-Anfrage ersetzt die Liste; die anderen Suchen des Spiels brechen nichts ab
local hooked = {}

-- Hängt sich (einmal je Funktion) an die Such-Funktion des Spiels: ein Aufruf, der nicht vom eigenen Scan kommt, bricht ihn ab
-- (außer im Verkaufen-Reiter und kurz nach dem Öffnen, siehe oben).
-- Aufgerufen beim Laden und vor jedem Scan (Annahme: die Tabelle C_AuctionHouse kann später erscheinen; fehlende Funktionen sind kein Fehler).
function Scan.hookSearches()
  if not Compat.has("hooksecurefunc") or type(C_AuctionHouse) ~= "table" then
    return
  end
  for _, name in ipairs(SEARCH_CALLS) do
    if not hooked[name] and type(C_AuctionHouse[name]) == "function" then
      local ok = pcall(hooksecurefunc, C_AuctionHouse, name, function()
        if Scan.ownCall or not Scan.isRunning() or Scan.state.mode == "fast" then
          return -- im Schnell-Scan sendet GoalHub keine Suche: eine eigene Suche des Spielers ersetzt seine Liste nicht
        end
        if Scan.state.paused == "sell" or sellVisible() then
          return -- im Verkaufen-Reiter sucht das Spiel selbst
        end
        if Scan.openedAt and type(GetTime) == "function" and GetTime() - Scan.openedAt < OPEN_GRACE then
          return -- gerade erst geöffnet: das Spiel ruft seine Suche selbst auf
        end
        ns.safe("scan:foreign", Scan.abort, "foreign")
      end)
      hooked[name] = ok and true or nil
    end
  end
end

Scan.hookSearches()

---------------------------------------------------------------------------
-- Auktionshaus offen oder zu
---------------------------------------------------------------------------

-- 0.17.2: Solange das Auktionshaus offen ist und kein Scan läuft, zeichnet sich das Feld alle DOCK_CLOCK_GAP Sekunden neu (der Satz "Schnell-Scan wieder
-- in 9 Min." soll nicht veralten). Ein benannter Auftrag; er endet beim Schließen. Im Kampf wird nichts gezeichnet, nur weitergezählt.
local DOCK_CLOCK_GAP = 30
local dockClockBusy = false

local function dockClock()
  if dockClockBusy or not Scan.open then
    return
  end
  dockClockBusy = true -- ohne Zeitgeber führt ns.schedule sofort aus: der Merker verhindert die Endlosschleife
  if not Scan.isRunning() and not ns.inCombat() then
    refreshDock()
    runListeners()
  end
  ns.schedule("auctionDockClock", DOCK_CLOCK_GAP, dockClock)
  dockClockBusy = false
end

-- AUCTION_HOUSE_SHOW und PLAYER_INTERACTION_MANAGER_FRAME_SHOW können beide feuern: der Merker setzt nur bei einem Wechsel
local function setOpen(on)
  on = on and true or false
  if Scan.open == on then
    return
  end
  Scan.open = on
  Scan.openedAt = (on and type(GetTime) == "function") and GetTime() or nil
  if not on and Scan.isRunning() then
    Scan.abort("closed")
  end
  changed()
  if on then
    ns.schedule("auctionDockClock", DOCK_CLOCK_GAP, dockClock)
  end
end

local function isAuctioneer(kind)
  local want = Compat.num(Compat.resolve("Enum.PlayerInteractionType.Auctioneer"))
  return want ~= nil and Compat.num(kind) == want
end

local handlers = {}

function handlers.AUCTION_HOUSE_SHOW()
  setOpen(true)
end

function handlers.AUCTION_HOUSE_CLOSED()
  setOpen(false)
end

function handlers.PLAYER_INTERACTION_MANAGER_FRAME_SHOW(kind)
  if isAuctioneer(kind) then
    setOpen(true)
  end
end

function handlers.PLAYER_INTERACTION_MANAGER_FRAME_HIDE(kind)
  if isAuctioneer(kind) then
    setOpen(false)
  end
end

function handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
  onResults()
end

function handlers.AUCTION_HOUSE_BROWSE_RESULTS_ADDED()
  onResults()
end

function handlers.AUCTION_HOUSE_BROWSE_FAILURE()
  local st = Scan.state
  if st.phase == "running" and st.awaiting then
    Scan.abort("failure")
  end
end

-- 0.17.2: das Spiel hat den Komplettabzug bereit (nur, solange der eigene Schnell-Scan darauf wartet)
function handlers.REPLICATE_ITEM_LIST_UPDATE()
  local st = Scan.state
  if st.phase == "running" and st.mode == "fast" and st.fast and st.fast.stage == "wait" then
    st.fast.stage = "read"
    st.answerAfter = GetTime() - st.fast.sentAt
    ns.schedule("auctionScan", 0, function()
      Scan.tick()
    end)
  end
end

function handlers.AUCTION_HOUSE_THROTTLED_SYSTEM_READY()
  local st = Scan.state
  if st.phase == "running" and st.mode == "pages" and not st.awaiting then
    ns.schedule("auctionScan", 0, function()
      Scan.tick()
    end)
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
  Scan.frame = frame
  frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then
      ns.safe("scan:" .. event, handler, ...)
    end
  end)
  -- Annahme, in Forever prüfen: nicht jedes Ereignis gibt es; ein Fehlschlag ist hier kein Problem (die Diagnose zeigt es)
  for _, event in ipairs(EVENTS) do
    Scan.eventStatus[event] = pcall(frame.RegisterEvent, frame, event) and true or false
  end
end

startEvents()

ns.addHook("combatStart", function()
  if Scan.dock then
    Scan.dock.frame:Hide() -- im Kampf zeigt GoalHub kein Feld
  end
  if Scan.isRunning() then
    Scan.state.paused = "combat"
  end
end)

ns.addHook("combatEnd", function()
  if Scan.isRunning() then
    Scan.tick()
  end
  refreshDock()
end)

-- Nach einem Ladebildschirm ist kein Auktionshaus offen
ns.addHook("enterWorld", function()
  if Scan.isRunning() then
    Scan.abort("closed")
  end
  Scan.open = false
  Scan.openedAt = nil
  refreshDock()
end)

---------------------------------------------------------------------------
-- Das kleine Feld am Auktionshaus
---------------------------------------------------------------------------

local DOCK_W, DOCK_H = 340, 246 -- 0.11.2: drei Zeilen Erklärtext und unten die Zeile "Ziehen zum Verschieben"; 0.17.2: dazu die Zeile, welcher Weg gilt

-- 0.11.2: Die Stelle, an die der Nutzer den Kasten gezogen hat ({ point, x, y, rel }, relativ zu UIParent), liegt in den Einstellungen.
local ANCHORS = { TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true, BOTTOMLEFT = true, BOTTOM = true,
  BOTTOMRIGHT = true }

-- Nur gültige Ankernamen: ein kaputter Wert ließe SetPoint scheitern, und der Kasten käme nie mehr (auch nicht zum Zurücksetzen).
local function savedPos()
  local set = ns.db and ns.db.settings
  local pos = type(set) == "table" and set.dockPos or nil
  if type(pos) == "table" and ANCHORS[pos.point] and type(pos.x) == "number" and type(pos.y) == "number"
    and (pos.rel == nil or ANCHORS[pos.rel]) then
    return pos
  end
  return nil
end

-- Beendet ein laufendes Ziehen, ohne den Platz zu speichern (Kampfbeginn, Auktionshaus zu): sonst bliebe der Kasten im Zieh-Zustand hängen.
local function stopDockDrag(dock)
  if dock and dock.dragging then
    dock.dragging = nil
    pcall(dock.frame.StopMovingOrSizing, dock.frame)
    pcall(dock.frame.SetUserPlaced, dock.frame, false)
    dock.anchored = nil -- beim nächsten Zeigen wieder an den gemerkten oder den Standardplatz
  end
end

local function dockStatusLine()
  local progress = Scan.progressText()
  if progress then
    return progress
  end
  local status = Prices.status()
  if status and status.scanned then
    return string.format(L.goldDockLast, ns.Hub.ageText(status.scanned, "goldDockNever"))
  end
  return L.goldDockNever
end

local function buildDock()
  local frame = CreateFrame("Frame", "GoalHubAuctionDock", UIParent)
  local book = Theme.book()
  local px, py = book and 14 or 8, book and 6 or 0 -- Dunkel (0.10.1): der Rahmen sitzt außen, etwas mehr Luft innen
  frame:SetSize(DOCK_W, DOCK_H + (book and 12 or 0))
  pcall(frame.SetFrameStrata, frame, "HIGH")
  frame:EnableMouse(true)
  local win = Theme.window(frame, { alpha = 0.95 })
  local dock = { frame = frame, win = win }
  dock.title = Theme.text(frame, "rowTitle")
  dock.title:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -6 - py)
  dock.title:SetWidth(DOCK_W - 2 * px)
  dock.why = Theme.text(frame, "line")
  dock.why:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -24 - py)
  dock.why:SetWidth(DOCK_W - 2 * px)
  dock.why:SetHeight(44)
  pcall(dock.why.SetWordWrap, dock.why, true)
  pcall(dock.why.SetMaxLines, dock.why, 3)
  dock.status = Theme.text(frame, "line")
  dock.status:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -72 - py)
  dock.status:SetWidth(DOCK_W - 2 * px)
  pcall(dock.status.SetMaxLines, dock.status, 1)
  -- 0.17.2: welcher Weg beim Klick gilt (Schnell-Scan oder Seite für Seite, und warum)
  dock.way = Theme.text(frame, "note")
  dock.way:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -88 - py)
  dock.way:SetWidth(DOCK_W - 2 * px)
  dock.way:SetHeight(40)
  pcall(dock.way.SetWordWrap, dock.way, true)
  pcall(dock.way.SetMaxLines, dock.way, 3)
  dock.button = Theme.button(frame, DOCK_W - 2 * px, 22, Act.click(function()
    ns.safe("scan:dockclick", function()
      if Scan.isRunning() then
        Scan.cancel()
      else
        Scan.start()
      end
    end)
  end), "primary")
  dock.button:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -134 - py)
  -- 0.32.0: Schnell verkaufen: öffnet das Fenster mit der fertigen Verkaufsliste (nur auf Klick; das Einstellen selbst braucht dort noch je einen Klick)
  dock.sellButton = Theme.button(frame, DOCK_W - 2 * px, 22, Act.click(function()
    ns.safe("scan:sellclick", function()
      if ns.SellWindow then
        ns.SellWindow.toggle()
      end
    end)
  end), "normal")
  dock.sellButton:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -160 - py)
  -- 0.11.2: der Kasten lässt sich verschieben (Ziehen mit der linken Maustaste auf seiner Fläche, nicht auf dem Knopf); Rechtsklick stellt den
  -- Standardplatz wieder her. Nie im Kampf.
  dock.trade = Theme.button(frame, DOCK_W - 2 * px, 22, Act.click(function()
    ns.safe("scan:trade", ns.TradeDesk.open)
  end), "normal")
  dock.trade:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -186 - py)
  dock.hint = Theme.text(frame, "note")
  dock.hint:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -216 - py)
  dock.hint:SetWidth(DOCK_W - 2 * px)
  dock.hint:SetHeight(24)
  pcall(dock.hint.SetWordWrap, dock.hint, true)
  pcall(dock.hint.SetMaxLines, dock.hint, 2)
  dock.hint:SetText(L.goldDockMoveHint)
  pcall(frame.SetMovable, frame, true)
  pcall(frame.RegisterForDrag, frame, "LeftButton")
  pcall(frame.SetClampedToScreen, frame, true)
  frame:SetScript("OnDragStart", function(self)
    if ns.inCombat() then
      return
    end
    if pcall(self.StartMoving, self) then
      dock.dragging = true
    end
  end)
  frame:SetScript("OnDragStop", function(self)
    pcall(self.StopMovingOrSizing, self)
    pcall(self.SetUserPlaced, self, false) -- den Platz merkt sich GoalHub selbst, nicht das Spiel
    if not dock.dragging then
      return
    end
    dock.dragging = nil
    local ok, point, _, relPoint, x, y = pcall(self.GetPoint, self, 1)
    if ok and type(point) == "string" and type(x) == "number" and type(y) == "number" and ns.db and type(ns.db.settings) == "table" then
      ns.db.settings.dockPos = { point = point, x = x, y = y, rel = type(relPoint) == "string" and relPoint or point }
    end
  end)
  frame:SetScript("OnMouseUp", function(_, mouseButton)
    if mouseButton ~= "RightButton" or ns.inCombat() then
      return
    end
    if ns.db and type(ns.db.settings) == "table" then
      ns.db.settings.dockPos = nil
    end
    dock.anchored = nil
    refreshDock()
  end)
  frame:SetScript("OnHide", function()
    stopDockDrag(dock)
  end)
  frame:Hide()
  return dock
end

local function setButton(button, text)
  if button.goalhubLabel then
    button.goalhubLabel:SetText(text)
  else
    button:SetText(text)
  end
end

-- Das Fenster des Auktionshauses wird vom Spiel erst bei Bedarf geladen. Verankert das Feld am Fenster, sobald es da ist (und nur dann neu,
-- wenn es ein anderes Fenster ist), und hängt einmal den OnHide-Haken an. Liefert true, wenn das Feld am Fenster hängt.
local function anchorDock(dock)
  local host = Compat.rawPath("AuctionHouseFrame")
  if type(host) ~= "table" then
    dock.anchored = nil
    return false
  end
  if dock.anchored ~= host then
    dock.frame:ClearAllPoints()
    local pos = savedPos()
    if pos then
      -- 0.11.2: vom Nutzer verschoben: feste Stelle auf dem Bildschirm
      dock.frame:SetPoint(pos.point, UIParent, type(pos.rel) == "string" and pos.rel or pos.point, pos.x, pos.y)
    else
      -- 0.11.2: Standard rechts neben dem Fenster des Auktionshauses, oben bündig (unten würde der Kasten die Reiter verdecken); im Dunkel
      -- um die Rahmenbreite (outer) nach rechts und nach unten, damit Rahmen und Fläche nicht über dem Fenster des Spiels liegen
      local outer = (Theme.book() and dock.win and dock.win.metal and dock.win.metal.outer) or 0
      dock.frame:SetPoint("TOPLEFT", host, "TOPRIGHT", 4 + outer, -outer)
    end
    pcall(dock.frame.SetClampedToScreen, dock.frame, true)
    dock.anchored = host
    dock.hooks = dock.hooks or {}
    if not dock.hooks[host] then
      dock.hooks[host] = true
      Compat.callMethod(host, "HookScript", "OnHide", function()
        dock.frame:Hide()
      end)
    end
  end
  return true
end

-- Zeigt oder verbirgt das Feld und schreibt seine Texte. Nie im Kampf. Ohne Fenster des Auktionshauses bleibt das Feld versteckt (nicht in der
-- Bildschirmmitte); ein Frame später wird noch einmal nachgesehen, ob das Fenster inzwischen geladen ist.
local function doRefreshDock(retry)
  if not Scan.open or ns.inCombat() or not Scan.supported() then
    if Scan.dock then
      Scan.dock.frame:Hide()
    end
    return
  end
  if not Scan.dock then
    Scan.dock = buildDock()
  end
  local dock = Scan.dock
  local wasAnchored = dock.anchored ~= nil
  local anchored = anchorDock(dock)
  if not wasAnchored and not retry then
    ns.after(0, function()
      doRefreshDock(true)
    end)
  end
  if not anchored then
    dock.frame:Hide()
    return
  end
  local running = Scan.isRunning()
  dock.title:SetText(L.goldDockTitle)
  -- "Such nicht selbst" gilt nur beim Seiten-Scan; der Schnell-Scan stört eine eigene Suche nicht
  dock.why:SetText(running and (Scan.state.mode == "fast" and "" or L.goldDockNoSearch) or L.goldDockWhy)
  dock.status:SetText(dockStatusLine())
  dock.way:SetText(running and "" or string.format(L.goldWayLine, Scan.wayText()))
  dock.hint:SetText(L.goldDockMoveHint)
  setButton(dock.button, running and L.goldBtnCancel or L.goldBtnScan)
  Compat.callMethod(dock.button, "SetEnabled", running or Scan.canStart())
  local count = (ns.Sell and ns.Sell.count and ns.Sell.count()) or 0
  setButton(dock.trade, L.tradeDesk)
  setButton(dock.sellButton, string.format(L.sellDockButton, count))
  dock.frame:Show()
end

function refreshDock()
  doRefreshDock(false)
end

Scan.refreshDock = refreshDock -- die Einstellungen frischen das Feld auf, wenn sich der Haken "Schnell-Scan" ändert

ns.addHook("language", refreshDock)

-- 0.17.2: der Preisspeicher schreibt in Scheiben; erst nach der letzten Scheibe steht der neue Stand fest. Dann zeigt das Feld "Letzter Scan: …"
-- (ohne das stünde bei einem großen Scan noch der alte Stand da, bis irgendetwas das Feld neu zeichnet).
Prices.addListener(function()
  if not Scan.isRunning() then
    refreshDock()
  end
end)
