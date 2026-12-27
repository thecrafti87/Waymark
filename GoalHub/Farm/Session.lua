local ADDON, ns = ...

-- Farm-Sitzung (0.9.0): misst, wie viel eine Farm-Runde bringt. Eine Sitzung hat eine Stoppuhr (starten, pausieren, fortsetzen,
-- beenden), zählt Münzen und Verkäufe beim Händler (aus Goals/GoldFarm.lua, die Meldestelle GoldFarm.addListener) und die Beute
-- (Chatmeldung CHAT_MSG_LOOT) mit ihrem Wert. Alles liegt je Charakter in GoalHubDB.chars[...].farm und überlebt /reload und Ausloggen.
--
-- Zeit: Zeitstempel (time()), keine Zähler. Eine Sitzung hat acc (Sekunden aus früheren Läufen) und seg (Beginn des laufenden Abschnitts).
-- Ausloggen: Läuft eine Sitzung beim Einloggen noch, gilt sie als pausiert; gezählt wird bis zum letzten Lebenszeichen (lastSeen).
-- Kampf: Im Kampf liest GoalHub nichts. Beutemeldungen im Kampf werden nur als Rohtext vorgemerkt (höchstens 200) und nach dem Kampf
-- ausgewertet; ein geheimer Text wird verworfen und gezählt ("N Meldungen im Kampf nicht lesbar").
--
-- Wert der Beute je Gegenstand (0.11.1): nur über Prices.value (eigener Preis, graue Qualität immer Händlerpreis, sonst das Größere aus
-- Marktpreis mal 0,95 und Händlerpreis). Der Preis wird beim Aufheben festgehalten (unit, src, at); "Preise neu berechnen" (Farm.recalc) holt
-- die heutigen. Quest-Gegenstände zählen 0. Verkauft der Spieler Beute beim Händler, zählt sie als Gold (Verkauf), nicht mehr als Beute. Kauft er sie
-- zurück, zählt sie wieder als Beute (der Rückkauf mindert den Verkauf der Sitzung, in der der Verkauf stand). Hergestelltes zählt nicht als Beute.
-- Was schon beim Start der Sitzung in den Taschen lag (s.stock), zählt beim Verkauf zuerst nicht als Sitzungsverkauf. Was ins Auktionshaus
-- gestellt oder im Handel weggegeben wird (entry.gone), zählt nicht mehr als offene Beute der Ziele.
-- Zahlen: Farm.stats rechnet nur neu, wenn sich etwas geändert hat (Farm.changed zählt Farm.rev hoch); die Uhr rechnet nur Zeit.

local Compat = ns.Compat
local L = ns.L

local Farm = { listeners = {}, queue = {}, patterns = nil, snapshot = nil, rev = 0, seen = {}, tapSeen = {} }
ns.Farm = Farm

local MAX_SESSIONS = 50
local MAX_LOOT = 300 -- verschiedene Gegenstände je Sitzung, der Rest wird als "Sonstiges" summiert
local MAX_OTHER_IDS = 1000 -- so viele Gegenstände merkt sich "Sonstiges" einzeln (damit Ignoriertes und späte Preise stimmen); der Rest läuft als Summe
local MAX_QUEUE = 200
local MAX_NAME = 60
local BEAT_SECONDS = 30
Farm.MAX_SESSIONS = MAX_SESSIONS

local function now()
  return (type(time) == "function") and time() or 0
end

function Farm.settings()
  local set = ns.db and ns.db.settings
  if type(set) ~= "table" then
    return {}
  end
  if type(set.farm) ~= "table" then
    set.farm = {}
  end
  set.farm.scope = nil -- 0.16.2: "Alle Sitzungen zusammen" ist nur noch Seitenzustand; ein gespeicherter Wert aus 0.16.1 gilt nicht
  return set.farm
end

-- Die gespeicherten Sitzungen dieses Charakters. Lesen legt nichts an (create = false); nur das Starten legt den Platz an.
local function store(create)
  local rec
  if create then
    rec = ns.Snapshot and ns.Snapshot.myRecord and ns.Snapshot.myRecord() or nil
  else
    local key = ns.db and ns.charKey()
    rec = key and ns.db.chars[key] or nil
  end
  if type(rec) ~= "table" then
    return nil
  end
  if type(rec.farm) ~= "table" then
    if not create then
      return nil
    end
    rec.farm = {}
  end
  if type(rec.farm.sessions) ~= "table" then
    if not create then
      return nil
    end
    rec.farm.sessions = {}
  end
  return rec.farm
end

local function prices()
  if ns.db and type(ns.db.farmPrices) ~= "table" then
    ns.db.farmPrices = {}
  end
  return ns.db and ns.db.farmPrices or {}
end

local function ignored()
  if ns.db and type(ns.db.farmIgnored) ~= "table" then
    ns.db.farmIgnored = {}
  end
  return ns.db and ns.db.farmIgnored or {}
end

---------------------------------------------------------------------------
-- Hörer (Fenster melden sich an, damit sie neu zeichnen)
---------------------------------------------------------------------------

function Farm.addListener(fn)
  if type(fn) == "function" then
    Farm.listeners[#Farm.listeners + 1] = fn
  end
end

-- Die Zahlen sind veraltet (die Zwischenspeicher von Farm.stats und Farm.statsAll verfallen)
function Farm.invalidate()
  Farm.rev = (Farm.rev or 0) + 1
end

function Farm.changed()
  Farm.invalidate()
  for _, fn in ipairs(Farm.listeners) do
    ns.safe("farm:listener", fn)
  end
end

---------------------------------------------------------------------------
-- Sitzungen verwalten
---------------------------------------------------------------------------

-- Die laufende oder pausierte Sitzung (es gibt höchstens eine)
function Farm.current()
  local f = store()
  for _, s in ipairs(f and f.sessions or {}) do
    if type(s) == "table" and (s.state == "running" or s.state == "paused") then
      return s
    end
  end
  return nil
end

function Farm.byId(id)
  local f = store()
  for index, s in ipairs(f and f.sessions or {}) do
    if type(s) == "table" and s.id == id then
      return s, index
    end
  end
  return nil
end

-- Alle Sitzungen, die neueste zuerst
function Farm.list()
  local f = store()
  local out = {}
  for _, s in ipairs(f and f.sessions or {}) do
    if type(s) == "table" then
      out[#out + 1] = s
    end
  end
  table.sort(out, function(a, b)
    if (a.started or 0) ~= (b.started or 0) then
      return (a.started or 0) > (b.started or 0)
    end
    return tostring(a.id) > tostring(b.id)
  end)
  return out
end

-- Sekunden, die die Sitzung gezählt hat (Pausen zählen nicht)
function Farm.seconds(s, at)
  local sec = s.acc or 0
  if s.state == "running" and s.seg then
    sec = sec + math.max(0, (at or now()) - s.seg)
  end
  return sec
end

-- Die Sprache des Spiels, einmal gelesen (nie im Kampf); nil, wenn sie sich nicht sagen lässt
function Farm.localeNow()
  if not Farm.localeCache and not ns.inCombat() then
    Farm.localeCache = Compat.locale()
  end
  return Farm.localeCache
end

function Farm.zoneName()
  return Compat.zoneName()
end

-- Datum als Text ("20.11.2026" / "11/20/2026")
function Farm.dateText(stamp)
  if type(date) ~= "function" then
    return ""
  end
  local ok, text = pcall(date, L.farmDateFmt, stamp or now())
  return (ok and type(text) == "string") and text or ""
end

-- Vorschlag für den Namen: "<Zone> · <Datum>"
function Farm.proposeName(s)
  return string.format(L.farmNameFmt, s.zone or L.farmZoneUnknown, Farm.dateText(s.started))
end

-- Name zum Anzeigen: der gespeicherte, sonst der Vorschlag (der Name gehört dem Spieler und wird nie übersetzt)
function Farm.displayName(s)
  return s.name or Farm.proposeName(s)
end

local function newId()
  ns.db.farmSeq = (ns.db.farmSeq or 0) + 1
  return "f" .. tostring(ns.db.farmSeq)
end

-- Höchstens 50 Sitzungen je Charakter: vor dem Anlegen der nächsten fällt die älteste beendete weg (der Hinweis sagt es vorher)
local function trim(f)
  while #f.sessions >= MAX_SESSIONS do
    local oldest, oldestIndex
    for index, s in ipairs(f.sessions) do
      if type(s) ~= "table" then
        oldest, oldestIndex = nil, index
        break
      end
      if s.state == "ended" and (not oldest or (s.started or 0) < (oldest.started or 0)) then
        oldest, oldestIndex = s, index
      end
    end
    if not oldestIndex then
      return
    end
    if oldest then
      ns.print(string.format(L.farmTrimNote, MAX_SESSIONS, Farm.displayName(oldest)))
    end
    table.remove(f.sessions, oldestIndex)
  end
end

local function beat()
  local f = store()
  local s = Farm.current()
  if f and s and s.state == "running" then
    f.lastSeen = now()
    ns.schedule("farmBeat", BEAT_SECONDS, beat)
  end
end

-- Startet eine neue Sitzung. Liefert sie oder nil und einen Fehler-Schlüssel. opts.auto: von der Instanz-Erkennung gestartet.
-- Trägt den Ort nach, wenn die Sitzung im Kampf gestartet wurde (im Kampf liest GoalHub keinen Zonennamen)
local function fillZone(id)
  local s = Farm.byId(id)
  if s and not s.zone then
    s.zone = Farm.zoneName()
    if s.zone then
      s.zcur = s.zcur or s.zone
      Farm.lastZone = s.zone
      Farm.changed()
    end
  end
  Farm.spotNow() -- 0.16.0: auch der Farmplatz wird nach dem Kampf nachgetragen
end

-- Gebiete (0.9.2): Die Sitzung merkt sich, in welchem Gebiet sie gerade ist (zcur), seit wann (zmark, Zeitstempel) und wie lange sie in jedem
-- war (zsecs). Beute, Münzen, Verkäufe und Ausgaben tragen das Gebiet mit (entry.zones, coinsZ, vendorZ, spentZ). Den Namen liest GoalHub nie im
-- Kampf; dort gilt das zuletzt bekannte Gebiet (Farm.lastZone). Annahme, im Spiel prüfen: ZONE_CHANGED_NEW_AREA kommt bei jedem Gebietswechsel.
local function zoneAdd(s, upTo)
  if s.zcur and s.zmark then
    s.zsecs = s.zsecs or {}
    s.zsecs[s.zcur] = (s.zsecs[s.zcur] or 0) + math.max(0, upTo - s.zmark)
    s.zmark = upTo
  end
end

local function switchZone(s, zone)
  local at = now()
  zoneAdd(s, at)
  s.zcur = zone
  s.zmark = s.zmark or at
  Farm.changed()
end

-- Das aktuelle Gebiet: außerhalb des Kampfs frisch gelesen (ein Wechsel wird der laufenden Sitzung gemeldet), im Kampf das zuletzt bekannte
function Farm.zoneNow()
  if not ns.inCombat() then
    local zone = Compat.zoneName()
    if zone then
      Farm.lastZone = zone
      local s = Farm.current()
      if s and s.state == "running" and s.zcur ~= zone then
        switchZone(s, zone)
      end
    end
  end
  return Farm.lastZone
end

-- Sekunden je Gebiet (mit dem laufenden Abschnitt), ohne etwas zu verändern
function Farm.zoneSeconds(s, at)
  local out = {}
  for zone, secs in pairs(s.zsecs or {}) do
    out[zone] = secs
  end
  if s.state == "running" and s.zcur and s.zmark then
    out[s.zcur] = (out[s.zcur] or 0) + math.max(0, (at or now()) - s.zmark)
  end
  return out
end

-- Farmplätze (0.16.0): Ein Platz ist Gebiet plus Teilgebiet (in Instanzen nur der Name der Instanz). Die Sitzung merkt sich in s.spots (Liste, höchstens
-- MAX_SPOTS) je Platz: k (Schlüssel "Gebiet|Teilgebiet"), z, u (Gebiet, Teilgebiet), secs (Sekunden), kills (geplünderte Gegner ohne Truhen und
-- Erz), idle (Sekunden in Lücken von mehr als IDLE_GAP zwischen zwei Leichen), vis (Besuche), items (Beutestücke), coins (aufgehobene Münzen),
-- probes/withOthers/maxOthers (Konkurrenz-Proben: gesamt, mit Fremden, höchste Zahl),
-- tapped (schon von anderen vergebene Gegner in der Stichprobe von Ziel und Maus), tod (Tagesabschnitte mit Sekunden s und Leichen k, siehe todSlot; der Wert je Abschnitt wird
-- anteilig nach Zeit aus dem Platzwert abgeleitet, sessionSpots) und types (häufigste Gegnertypen). Die Beute trägt ihren Platz in
-- entry.spots[nr] (Menge je Platz, wie entry.zones). s.pcur ist der Platz, s.pmark seit wann die Zeit ihm gehört, s.pvisit wann er betreten wurde.
-- Wechsel: ein anderer Ort zählt erst, wenn der Spieler SPOT_STAY Sekunden dort bleibt (Durchlaufen zählt nicht); die Zeit am neuen Ort
-- gehört dann rückwirkend ihm. Ist die Liste voll, laufen neue Orte unter "Sonstige Orte" (Schlüssel "~other"). Ohne Zonenname (Kampf, fehlende
-- Schnittstelle) gibt es keinen Platz; alte Sitzungen ohne s.spots rechnen mit ihren Gebieten (Farm.zones).
local MAX_SPOTS = 24
local MAX_SPOT_TYPES = 12
local SPOT_STAY = 20
local IDLE_GAP = 45 -- Annahme (im Spiel prüfen): mehr als 45 Sekunden zwischen zwei geöffneten Leichen heißt "ich warte"
local PROBE_SECONDS = 10
local OTHER_SPOT = "~other"
Farm.MAX_SPOTS, Farm.OTHER_SPOT, Farm.SPOT_STAY, Farm.IDLE_GAP, Farm.PROBE_SECONDS = MAX_SPOTS, OTHER_SPOT, SPOT_STAY, IDLE_GAP, PROBE_SECONDS

local function spotKey(zone, sub)
  return zone .. "|" .. (sub or "")
end
Farm.spotKey = spotKey

-- Tagesabschnitt und Wochentag einer Zeit: Nummer 1 bis 8 (Werktag: Nacht, Vormittag, Nachmittag, Abend; Wochenende ebenso). Ortszeit des Spielers.
local function todSlot(at)
  if type(date) ~= "function" then
    return nil
  end
  local ok, t = pcall(date, "*t", at)
  if not ok or type(t) ~= "table" then
    return nil
  end
  local weekend = (t.wday == 1 or t.wday == 7) and 4 or 0
  return weekend + math.floor((t.hour or 0) / 6) + 1, t
end
Farm.todSlot = todSlot

local function todBucket(spot, slot)
  spot.tod = type(spot.tod) == "table" and spot.tod or {}
  local b = spot.tod[slot]
  if type(b) ~= "table" then
    b = { s = 0, k = 0 }
    spot.tod[slot] = b
  end
  return b
end

-- Zeit auf einen Platz buchen, über die Grenzen der Tagesabschnitte (alle 6 Stunden) hinweg aufgeteilt
local function addSpan(spot, from, to)
  spot.secs = (spot.secs or 0) + (to - from)
  local t, guard = from, 0
  while t < to and guard < 40 do
    guard = guard + 1
    local slot, tt = todSlot(t)
    if not slot then
      return
    end
    local hour = tt.hour or 0
    local stop = t + ((math.floor(hour / 6) + 1) * 6 - hour) * 3600 - (tt.min or 0) * 60 - (tt.sec or 0)
    if stop <= t then
      stop = t + 1
    end
    local seg = math.min(to, stop) - t
    local b = todBucket(spot, slot)
    b.s = b.s + seg
    t = t + seg
  end
end

local recordPosition

local function currentSpot(s)
  local spots = type(s.spots) == "table" and s.spots or nil
  if spots and s.pcur then
    return spots[s.pcur], s.pcur
  end
  return nil
end

local function spotAdd(s, upTo)
  local spot = currentSpot(s)
  if spot and s.pmark then
    if upTo > s.pmark then
      addSpan(spot, s.pmark, upTo)
    end
    s.pmark = math.max(s.pmark, upTo)
  end
end

-- Die Nummer des Platzes in der Sitzung; legt ihn an (oder nimmt "Sonstige Orte", wenn die Liste voll ist)
local function spotIndex(s, key, zone, sub)
  if type(s.spots) ~= "table" then
    s.spots = {}
  end
  for index, spot in ipairs(s.spots) do
    if spot.k == key then
      return index
    end
  end
  local function new(k, z, u)
    s.spots[#s.spots + 1] = { k = k, z = z, u = u, secs = 0, kills = 0, idle = 0, vis = 0, items = 0, corpseItems = 0, coins = 0, probes = 0, withOthers = 0, maxOthers = 0, tapped = 0 }
    return #s.spots
  end
  if #s.spots < MAX_SPOTS - 1 then
    return new(key, zone, sub)
  end
  for index, spot in ipairs(s.spots) do
    if spot.k == OTHER_SPOT then
      return index
    end
  end
  return new(OTHER_SPOT, nil, nil)
end

local function switchSpot(s, key, zone, sub, since, inside)
  local at = now()
  since = math.min(at, math.max(since or at, s.pmark or 0))
  local index = spotIndex(s, key, zone, sub)
  if index == s.pcur then
    return
  end
  if s.pcur and s.pmark then
    spotAdd(s, since)
  end
  s.pcur = index
  -- Ein leerer Teilgebietsname allein beweist keine Instanz. Nur mit diesem
  -- Merkmal darf die Wegmessung eine Ankunft ohne Koordinaten erwarten.
  if inside == true and s.spots[index].k == key then s.spots[index].instance = true end
  s.pmark = since
  s.pvisit = since
  s.lk, s.lkSpot = nil, nil -- Abwesenheit (A, dann B, dann A) ist kein Leerlauf von A
  s.spots[index].vis = (s.spots[index].vis or 0) + 1
  Farm.changed()
end

-- Position eines Platzes (0.17.0, Auf der Karte zeigen): Karte (map) und Mittelpunkt (mx, my, Zahlen von 0 bis 1) aus den Lesungen der eigenen Position
-- beim Farmen, höchstens POS_READINGS Stück (mn). Nur dieselbe Karte zählt mit. In Instanzen und bei geheimen oder fehlenden Werten gibt es keine Position.
-- Nie im Kampf (spotNow ruft das nur außerhalb des Kampfes). Annahme, im Spiel prüfen: C_Map.GetBestMapForUnit und C_Map.GetPlayerMapPosition liefern sie.
local POS_READINGS = 12
Farm.POS_READINGS = POS_READINGS

recordPosition = function(spot)
  if type(spot) ~= "table" or spot.k == OTHER_SPOT then
    return
  end
  local n = tonumber(spot.mn) or 0
  if n >= POS_READINGS then
    return
  end
  local map, x, y = Compat.playerMapPosition()
  if not map then
    return
  end
  if spot.map ~= nil and spot.map ~= map then
    return
  end
  spot.map = map
  spot.mx = ((tonumber(spot.mx) or x) * n + x) / (n + 1)
  spot.my = ((tonumber(spot.my) or y) * n + y) / (n + 1)
  spot.mn = n + 1
end

-- Der Platz jetzt: Gebiet und Teilgebiet (nie im Kampf gelesen). Ein neuer Ort wird erst nach SPOT_STAY Sekunden zum Platz; der erste Platz
-- einer Sitzung gilt sofort. Annahme, im Spiel prüfen: GetSubZoneText und GetRealZoneText liefern den Ort des Spielers; in Instanzen gilt nur der Name der Instanz.
function Farm.spotNow()
  if ns.inCombat() then
    return
  end
  local s = Farm.current()
  if not s or s.state ~= "running" then
    return
  end
  local zone = Compat.zoneName()
  if not zone then
    return
  end
  local sub
  local inside = Compat.inInstance()
  if inside ~= true then
    sub = Compat.subZoneName()
  end
  local key = spotKey(zone, sub)
  local cur = currentSpot(s)
  if cur and cur.k == key then
    Farm.spotCand = nil
    if inside == true then
      cur.instance = true
    else
      recordPosition(cur) -- 0.17.0: wo dieser Platz liegt, für "Auf Karte zeigen"
    end
    return
  end
  local at = now()
  if not cur then
    switchSpot(s, key, zone, sub, at, inside)
    Farm.spotCand = nil
    return
  end
  local cand = Farm.spotCand
  if type(cand) ~= "table" or cand.sid ~= s.id or cand.key ~= key then
    Farm.spotCand = { sid = s.id, key = key, since = at }
    return
  end
  if at - cand.since >= SPOT_STAY then
    Farm.spotCand = nil
    switchSpot(s, key, zone, sub, cand.since, inside)
  end
end

-- Name eines Platzes zum Anzeigen: Gebiet und Teilgebiet kommen aus dem Spiel
function Farm.spotName(spot)
  if spot.k == OTHER_SPOT then
    return L.farmSpotOther
  end
  if spot.u then
    return string.format(L.farmSpotFmt, spot.z or L.farmZoneUnknown, spot.u)
  end
  return spot.z or L.farmZoneUnknown
end

-- Der Platz, auf den gerade gebucht wird: bei der laufenden Sitzung frisch gelesen (nicht im Kampf), sonst der letzte
local function bookSpot(s)
  if s.state == "running" and s == Farm.current() then
    Farm.spotNow()
  end
  return currentSpot(s)
end

-- Die Probe (0.16.0): alle PROBE_SECONDS Sekunden, solange eine Sitzung läuft (Farm.probe in der Auswertung weiter unten)
local function probeLoop()
  local s = Farm.current()
  if not s or s.state ~= "running" then
    return
  end
  ns.safe("farm:probe", function()
    Farm.probe()
  end)
  ns.schedule("farmProbe", PROBE_SECONDS, probeLoop)
end

-- Was beim Start in den Taschen liegt (0.11.1): Verkäufe von diesem Bestand zählen nicht als Sitzungsverkauf (siehe allocate). Im Kampf geht es
-- nicht (dann gibt es keinen Bestand und alles zählt wie vorher). Höchstens MAX_STOCK verschiedene Gegenstände.
local MAX_STOCK = 600
local STOCK_KEEP = 24 * 3600 -- so lange nach dem Ende einer Sitzung ändert der Abgleich sie noch (RECONCILE_WINDOW): so lange braucht sie ihren Bestand

local function captureStock()
  if ns.inCombat() then
    return nil
  end
  local bags = Compat.bagCounts()
  if not bags then
    return nil
  end
  local out, n = {}, 0
  for id, count in pairs(bags) do
    if count > 0 and n < MAX_STOCK then
      out[id] = count
      n = n + 1
    end
  end
  return out
end

function Farm.start(opts)
  local f = store(true)
  if not f then
    return nil, "farmErrNoData"
  end
  if Farm.current() then
    return nil, "farmErrRunning"
  end
  if ns.FarmPage then
    ns.FarmPage.state.scope, ns.FarmPage.state.viewId = "this", nil -- eine neue Sitzung (auch aus kleinem Fenster oder Slash-Befehl) zeigt sich selbst
  end
  trim(f)
  local at = now()
  for _, old in ipairs(f.sessions) do
    if type(old) == "table" and old.state == "ended" and old.stock and (old.ended or old.started or 0) < at - STOCK_KEEP then
      old.stock = nil -- der Abgleich ändert so alte Sitzungen nie mehr: der Bestand von damals wird nicht mehr gebraucht
    end
  end
  local inFight = ns.inCombat()
  local s = {
    locale = (not inFight) and Compat.locale() or nil, -- 0.12.2: Sprache des Spiels (der Typname der Gegner steht in Spielsprache)
    id = newId(), zone = (not inFight) and Farm.zoneName() or nil, started = at, day = ns.dayKey(at), state = "running", seg = at, acc = 0,
    coins = 0, vendor = 0, spent = 0, loot = {}, unread = 0, auto = (opts and opts.auto) and true or nil,
    zcur = (not inFight) and Farm.zoneName() or Farm.lastZone, zmark = at, zsecs = {}, stock = captureStock(), spots = {},
  }
  if s.zcur then
    Farm.lastZone = s.zcur
  end
  f.sessions[#f.sessions + 1] = s
  f.lastSeen = at
  ns.schedule("farmBeat", BEAT_SECONDS, beat)
  ns.schedule("farmProbe", PROBE_SECONDS, probeLoop)
  Farm.spotCand = nil
  Farm.spotNow()
  if inFight then
    local id = s.id
    ns.afterCombat(function()
      fillZone(id)
    end)
  end
  Farm.changed()
  return s
end

-- Pausiert die laufende Sitzung. reason: "auto" (Instanz verlassen), "logout" oder nil.
function Farm.pause(reason)
  local s = Farm.current()
  if not s or s.state ~= "running" then
    return false
  end
  zoneAdd(s, now())
  s.zmark = nil
  spotAdd(s, now())
  s.pmark = nil
  s.lk, s.lkSpot = nil, nil
  Farm.spotCand = nil
  s.acc = Farm.seconds(s)
  s.seg = nil
  s.state = "paused"
  s.pausedBy = reason
  s.autoPaused = (reason == "auto") or nil
  Farm.changed()
  return true
end

-- Setzt eine pausierte Sitzung fort. fromAuto: die Instanz-Erkennung setzt sie fort (dann darf sie sie auch wieder pausieren).
function Farm.resume(fromAuto)
  local s = Farm.current()
  if not s or s.state ~= "paused" then
    return false
  end
  s.state = "running"
  s.seg = now()
  s.zmark = s.seg
  s.pmark = s.seg
  s.pvisit = s.seg
  s.pausedBy = nil
  s.autoPaused = nil
  s.auto = fromAuto and true or nil
  local f = store()
  if f then
    f.lastSeen = s.seg
  end
  ns.schedule("farmBeat", BEAT_SECONDS, beat)
  ns.schedule("farmProbe", PROBE_SECONDS, probeLoop)
  Farm.zoneNow()
  Farm.spotNow()
  Farm.changed()
  return true
end

-- Beendet die laufende oder pausierte Sitzung; sie bekommt den Vorschlag als Namen, solange sie keinen hat. Liefert sie oder nil.
function Farm.stop()
  local s = Farm.current()
  if not s then
    return nil
  end
  zoneAdd(s, now())
  s.zmark = nil
  spotAdd(s, now())
  s.pmark = nil
  s.lk, s.lkSpot = nil, nil
  Farm.spotCand = nil
  s.acc = Farm.seconds(s)
  s.seg = nil
  s.state = "ended"
  s.ended = now()
  s.pausedBy, s.auto, s.autoPaused = nil, nil, nil
  s.name = s.name or Farm.proposeName(s)
  Farm.changed()
  return s
end

-- Setzt eine beendete Sitzung fort (nur, wenn gerade keine andere läuft)
function Farm.resumeSession(id)
  local s = Farm.byId(id)
  if not s then
    return nil, "farmErrGone"
  end
  if s.state ~= "ended" then
    return s
  end
  if Farm.current() then
    return nil, "farmErrRunning"
  end
  s.state = "running"
  s.seg = now()
  s.zmark = s.seg
  s.pmark = s.seg
  s.pvisit = s.seg
  s.ended = nil
  local f = store()
  if f then
    f.lastSeen = s.seg
  end
  ns.schedule("farmBeat", BEAT_SECONDS, beat)
  ns.schedule("farmProbe", PROBE_SECONDS, probeLoop)
  Farm.zoneNow()
  Farm.spotNow()
  Farm.changed()
  return s
end

-- Benennt eine Sitzung um (Nutzertext: höchstens 60 Zeichen, ohne Steuerzeichen). Liefert true oder false und einen Fehler-Schlüssel.
function Farm.rename(id, text)
  local s = Farm.byId(id)
  if not s then
    return false, "farmErrGone"
  end
  text = type(text) == "string" and text or ""
  text = string.gsub(text, "[%c|]", " ")
  text = string.gsub(string.gsub(text, "^%s+", ""), "%s+$", "")
  if text == "" then
    return false, "farmErrName"
  end
  if #text > MAX_NAME then
    return false, "farmErrNameLong"
  end
  s.name = text
  Farm.changed()
  return true
end

-- Setzt eine laufende oder pausierte Sitzung auf null: Zeit, Beute, Münzen, Verkäufe, Ausgaben und Gebiete (0.9.2). Start und Name bleiben.
function Farm.reset(id)
  local s = Farm.byId(id)
  if not s or (s.state ~= "running" and s.state ~= "paused") then
    return false
  end
  local at = now()
  local oldId = s.id
  s.id = newId() -- 0.10.0: neue Nummer, damit der Stand eines Ziels "Gold farmen mit Beutewert" nicht an der alten Beute hängt
  if ns.FarmTiny and ns.FarmTiny.moveDismissed then
    ns.FarmTiny.moveDismissed(oldId, s.id) -- ein weggeklicktes Fenster bleibt auch nach dem Zurücksetzen weg
  end
  s.acc = 0
  s.seg = (s.state == "running") and at or nil
  s.zmark = (s.state == "running") and at or nil
  s.zsecs, s.coinsZ, s.vendorZ, s.spentZ = {}, nil, nil, nil
  s.spots, s.pcur, s.pmark, s.pvisit, s.lk, s.lkSpot, s.tipAt, s.tipLast = {}, nil, nil, nil, nil, nil, nil, nil -- 0.16.0: auch die Farmplätze
  Farm.spotCand, Farm.tip = nil, nil
  s.coins, s.vendor, s.spent, s.unread = 0, 0, 0, 0
  s.loot, s.other, s.types = {}, nil, nil
  Farm.seen[oldId] = nil -- 0.12.2
  Farm.tapSeen[oldId] = nil
  s.stock = captureStock() -- ab jetzt zählt, was darüber hinaus verkauft wird
  Farm.spotNow()
  Farm.changed()
  return true
end

function Farm.delete(id)
  local f = store()
  local s, index = Farm.byId(id)
  if not f or not s then
    return false
  end
  table.remove(f.sessions, index)
  Farm.seen[id] = nil -- 0.12.2: die gemerkten Leichen der Sitzung fallen weg
  Farm.tapSeen[id] = nil
  Farm.changed()
  return true
end

-- Taste: starten, pausieren oder fortsetzen
function Farm.toggle()
  local s = Farm.current()
  if not s then
    local started, err = Farm.start()
    ns.print(started and L.farmStarted or L[err] or L.farmErrNoData)
  elseif s.state == "running" then
    Farm.pause()
    ns.print(L.farmPaused)
  else
    Farm.resume()
    ns.print(L.farmResumed)
  end
end

-- /goalhub farm start|pause|stop (auch auf Deutsch: starten, pause, ende)
function Farm.command(word)
  word = string.lower(tostring(word or ""))
  if word == "start" or word == "starten" then
    local s = Farm.current()
    if s and s.state == "paused" then
      Farm.resume()
      ns.print(L.farmResumed)
    else
      local started, err = Farm.start()
      ns.print(started and L.farmStarted or L[err] or L.farmErrNoData)
    end
  elseif word == "pause" or word == "pausieren" then
    ns.print(Farm.pause() and L.farmPaused or L.farmNothingRunning)
  elseif word == "weiter" or word == "resume" then
    ns.print(Farm.resume() and L.farmResumed or L.farmNothingPaused)
  elseif word == "fenster" or word == "window" then
    if ns.FarmTiny then
      ns.FarmTiny.toggle()
    end
  elseif word == "stop" or word == "stopp" or word == "ende" or word == "beenden" then
    local s = Farm.stop()
    ns.print(s and string.format(L.farmStopped, Farm.displayName(s)) or L.farmNothingRunning)
  else
    ns.print(L.helpFarm)
  end
end

---------------------------------------------------------------------------
-- Wert der Beute
---------------------------------------------------------------------------

-- Sucht den Preis eines Gegenstands über die eine Bewertung (Prices.value, ohne den eigenen Preis: der gilt live, siehe unitOf). Liefert Preis
-- (Kupfer), Quelle ("scan", "auctionator", "vendor", "none") und pending (die Daten des Gegenstands sind noch nicht da; sie werden nachgeladen
-- und später eingetragen, nie 0 festgeschrieben) und die Daten des Gegenstands.
local function lookup(id)
  local unit, src, _, info = ns.Prices.value(id, true)
  if info.pending then
    return nil, nil, true, nil
  end
  return unit, src, false, info.details
end

-- Preis und Quelle eines Eintrags: ein eigener Preis geht vor
local function unitOf(entry, id)
  local own = prices()[id or entry.id]
  if type(own) == "number" then
    return own, "own"
  end
  return entry.unit or 0, entry.src
end
Farm.unitOf = unitOf
-- Die eine Quelle für den Preis eines Beute-Eintrags (0.11.1): Farmfenster und Gold-Seite rechnen beide damit (der Wert, den die Sitzung führt;
-- Farm.recalc pflegt ihn)
Farm.sessionUnit = unitOf

-- Gegnertypen (0.12.2): Wer hat die Beute gebracht? Beim Öffnen des Beutefensters (LOOT_OPENED) liest GoalHub einmal, welche Leichen oder Objekte
-- geplündert werden (GetLootSourceInfo) und welchen Typ sie haben (UnitCreatureType von "target" oder "mouseover"). Das merkt sich der Marker
-- Farm.lootCtx; solange er gilt (offen, danach noch 2 Sekunden: Münzen kommen etwas später), bucht jede Beute und jede Münze zusätzlich auf den
-- Typ der Sitzung: s.types[typ] = { n = Leichen, coins = Kupfer, rest = Kupfer, items = { [id] = Menge }, names = { [name] = Anzahl } }.
-- Ohne gültigen Marker (Kampf, Händler offen, geheimer Wert, kein Beutefenster) wird nichts zugeordnet; GoalHub rät nie.
-- Schlüssel mit "~" sind keine Typen des Spiels: "~unknown" (Typ nicht erkennbar) und "~object" (Truhe, Erz, Kräuter: kein Gegner).
local TYPE_UNKNOWN, TYPE_OBJECT = "~unknown", "~object"
Farm.TYPE_UNKNOWN, Farm.TYPE_OBJECT = TYPE_UNKNOWN, TYPE_OBJECT
Farm.TYPE_MIN = 10 -- ab so vielen Leichen zeigt die Rangliste eine Zahl, darunter "zu wenig Daten"
local MAX_TYPE_ITEMS = 100 -- verschiedene Gegenstände je Typ; der Rest läuft als Kupferbetrag (rest)
local MAX_SEEN = 2000 -- gemerkte Leichen je Sitzung (nur im Speicher, nicht gespeichert)
local MARKER_GRACE = 2 -- Sekunden nach LOOT_CLOSED, in denen Beute und Münzen noch zum Marker gehören

local function clock()
  return (type(GetTime) == "function") and GetTime() or now()
end

local function typeEntry(s, key, create)
  if type(s.types) ~= "table" then
    if not create then
      return nil
    end
    s.types = {}
  end
  local t = s.types[key]
  if type(t) ~= "table" then
    if not create then
      return nil
    end
    t = { n = 0, coins = 0, rest = 0, items = {}, names = {} }
    s.types[key] = t
  end
  return t
end

-- Der Typ, dem Beute und Münzen gerade zugeordnet werden (oder nil). s: nur gültig für die Sitzung, die beim Öffnen lief.
function Farm.lootType(s)
  local c = Farm.lootCtx
  if type(c) ~= "table" then
    return nil
  end
  if c.untilAt and clock() > c.untilAt then
    Farm.lootCtx = nil
    return nil
  end
  if s and c.sid ~= s.id then
    return nil
  end
  return c.typ
end

-- Bucht Stücke eines Gegenstands auf einen Typ (key = Typ-Schlüssel). Ignoriertes wird erst bei der Auswertung herausgerechnet.
local function bookItem(s, key, id, count)
  if type(key) ~= "string" or type(id) ~= "number" then
    return
  end
  local t = typeEntry(s, key, true)
  if type(t.items) ~= "table" then
    t.items = {}
  end
  if t.items[id] then
    t.items[id] = t.items[id] + count
    return
  end
  local distinct = 0
  for _ in pairs(t.items) do
    distinct = distinct + 1
  end
  if distinct < MAX_TYPE_ITEMS then
    t.items[id] = count
  else
    local entry = s.loot and s.loot[id] or s.other and s.other.ids and s.other.ids[id]
    t.rest = (t.rest or 0) + (entry and (unitOf(entry, id)) or 0) * count
  end
end

local function bookCoins(s, key, amount)
  if type(key) ~= "string" or type(amount) ~= "number" or amount <= 0 then
    return
  end
  local t = typeEntry(s, key, true)
  t.coins = (t.coins or 0) + amount
end

local QUALITY_OF_COLOR = { ["9d9d9d"] = 0, ["ffffff"] = 1, ["1eff00"] = 2, ["0070dd"] = 3, ["a335ee"] = 4, ["ff8000"] = 5 }

local function qualityFromLink(link)
  local hex = type(link) == "string" and string.match(link, "|cff(%x%x%x%x%x%x)") or nil
  return hex and QUALITY_OF_COLOR[string.lower(hex)] or nil
end

local function fillFromDetails(entry, details)
  if details then
    entry.name = details.name or entry.name
    entry.quality = details.quality or entry.quality
    entry.icon = details.texture or entry.icon
    entry.link = details.link or entry.link
  end
end

-- Eine Beute kommt an (Nummer, Anzahl, Link). Wird nur gezählt, solange die Sitzung läuft. session (0.11.1, nur für Beute aus dem Kampf):
-- die Sitzung, die lief, als die Beute kam; sie bekommt sie auch, wenn sie inzwischen pausiert oder beendet ist.
-- ctype (0.12.2): Typ-Schlüssel aus dem Marker (Farm.lootType); die Beute wird zusätzlich auf diesen Gegnertyp gebucht. nil = keine Zuordnung.
function Farm.addLoot(id, count, link, session, ctype)
  local s = session or Farm.current()
  if not s or (not session and s.state ~= "running") or type(id) ~= "number" then
    return false
  end
  count = math.max(1, math.floor(tonumber(count) or 1))
  local entry = s.loot[id]
  if not entry then
    local distinct = 0
    for _ in pairs(s.loot) do
      distinct = distinct + 1
    end
    if distinct >= MAX_LOOT then
      -- Mehr als 300 verschiedene Gegenstände: der Rest läuft als "Sonstiges". Es merkt sich Anzahl und Preis je Gegenstand (bis 1000),
      -- damit "Nicht mitzählen", eigene Preise und nachgeladene Preise auch dort wirken; darüber hinaus nur eine Summe.
      local other = s.other
      if type(other) ~= "table" then
        other = { ids = {}, restCount = 0, restValue = 0 }
        s.other = other
      end
      local seen = other.ids[id]
      if seen then
        seen.n = seen.n + count
      else
        local unit, src, pending = lookup(id)
        local tracked = 0
        for _ in pairs(other.ids) do
          tracked = tracked + 1
        end
        if tracked < MAX_OTHER_IDS then
          other.ids[id] = { n = count, unit = unit, src = src, pending = pending or nil }
        else
          other.restCount = other.restCount + count
          other.restValue = other.restValue + (unit or 0) * count
        end
      end
      bookItem(s, ctype, id, count)
      Farm.changed()
      return true
    end
    local unit, src, pending, details = lookup(id)
    entry = { id = id, count = 0, sold = 0, unit = unit, src = src, at = (not pending) and now() or nil, pending = pending or nil, link = link }
    entry.name = type(link) == "string" and string.match(link, "|h%[(.-)%]|h") or nil
    entry.quality = qualityFromLink(link)
    entry.icon = Compat.itemIcon(id)
    fillFromDetails(entry, details)
    s.loot[id] = entry
  end
  entry.count = entry.count + count
  local zone = Farm.zoneNow()
  if zone then
    entry.zones = entry.zones or {}
    entry.zones[zone] = (entry.zones[zone] or 0) + count
  end
  -- 0.16.0: auch der Farmplatz bekommt die Beute (Menge, Stücke, Wert beim Aufheben)
  local spot, spotNo = bookSpot(s)
  if spot then
    if type(entry.spots) ~= "table" then
      entry.spots = {}
    end
    entry.spots[spotNo] = (entry.spots[spotNo] or 0) + count
    spot.items = (spot.items or 0) + count
    -- 0.16.1: für die Gegnerzahl-Prüfung (killsDoubt) zählt nur Beute aus Leichen; Kräuter, Erz und Truhen (Typ ~object) nicht.
    -- "Beutestücke" in der Anzeige zählt weiter alles. Annahme, im Spiel prüfen: der Marker ~object erkennt Beute von Objekten.
    if ctype ~= TYPE_OBJECT then
      spot.corpseItems = (spot.corpseItems or 0) + count
    end
  end
  bookItem(s, ctype, id, count)
  Farm.changed()
  return true
end

-- Trägt fehlende Preise nach, sobald das Spiel die Gegenstände geliefert hat (Haken "itemInfo", nie im Kampf)
function Farm.reprice()
  if ns.inCombat() then
    ns.afterCombat(Farm.reprice)
    return
  end
  local s = Farm.current()
  if not s then
    return
  end
  local changed = false
  for id, entry in pairs(s.loot) do
    if entry.pending then
      local unit, src, pending, details = lookup(id)
      if not pending then
        entry.pending = nil
        entry.unit, entry.src, entry.at = unit, src, now()
        fillFromDetails(entry, details)
        changed = true
      end
    end
  end
  -- Auch "Sonstiges" trägt Preise nach (nie mit 0 festgeschrieben)
  for id, entry in pairs(s.other and s.other.ids or {}) do
    if entry.pending then
      local unit, src, pending = lookup(id)
      if not pending then
        entry.pending = nil
        entry.unit, entry.src = unit, src
        changed = true
      end
    end
  end
  if changed then
    Farm.changed()
  end
end

-- "Preise neu berechnen" (0.11.1): holt für die Beute einer Sitzung (session = nil: aller Sitzungen) die heutigen Preise. Sonst bleibt der Preis
-- so, wie er beim Aufheben war. Liefert die Zahl der Gegenstände, deren Preis sich geändert hat; im Kampf nichts (nil).
function Farm.recalc(session)
  if ns.inCombat() then
    return nil
  end
  local list = session and { session } or Farm.list()
  local n = 0
  for _, s in ipairs(list) do
    local function renew(entry, id)
      local unit, src, pending = lookup(id)
      if not pending then
        if unit ~= entry.unit or src ~= entry.src then
          n = n + 1
        end
        entry.unit, entry.src, entry.at, entry.pending = unit, src, now(), nil
      end
    end
    for id, entry in pairs(s.loot or {}) do
      renew(entry, id)
    end
    for id, entry in pairs(s.other and s.other.ids or {}) do
      renew(entry, id)
    end
  end
  Farm.changed()
  return n
end

---------------------------------------------------------------------------
-- Beutemeldungen (CHAT_MSG_LOOT) in jeder Sprache
---------------------------------------------------------------------------

-- Baut aus einem Textbaustein des Spiels ("Ihr erhaltet Beute: %sx%d.", auch "%1$s ... %2$d") ein Lua-Muster. Erst werden alle
-- Sonderzeichen des Textes maskiert, dann die Platzhalter ersetzt. Liefert { pattern, kinds = { "s" | "d" in Reihenfolge der Fänge } }.
local function buildPattern(template)
  if type(template) ~= "string" or template == "" then
    return nil
  end
  local out, kinds, pos = { "^" }, {}, 1
  local function literal(piece)
    out[#out + 1] = (string.gsub(piece, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
  end
  while true do
    local s, e, _, kind = string.find(template, "%%(%d*)%$?([sd])", pos)
    if not s then
      break
    end
    literal(string.sub(template, pos, s - 1))
    out[#out + 1] = (kind == "s") and "(.-)" or "(%d+)"
    kinds[#kinds + 1] = kind
    pos = e + 1
  end
  literal(string.sub(template, pos))
  out[#out + 1] = "$"
  if #kinds == 0 then
    return nil
  end
  return { pattern = table.concat(out), kinds = kinds }
end
Farm.buildPattern = buildPattern

-- Die Muster der eigenen Beute, "mehrere" zuerst (sonst schluckt das einfache Muster das "x3"). Annahme, im Spiel prüfen: diese Globalen
-- gibt es in Forever wie in Retail (LOOT_ITEM_SELF, LOOT_ITEM_SELF_MULTIPLE, LOOT_ITEM_PUSHED_SELF, LOOT_ITEM_PUSHED_SELF_MULTIPLE);
-- fehlt ein Baustein, wird er ausgelassen. Hergestelltes (LOOT_ITEM_CREATED_SELF…) zählt bewusst nicht als Beute.
local TEMPLATES = {
  "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF_MULTIPLE",
  "LOOT_ITEM_SELF", "LOOT_ITEM_PUSHED_SELF",
}

local function patterns()
  if Farm.patterns then
    return Farm.patterns
  end
  local list = {}
  for _, name in ipairs(TEMPLATES) do
    local built = buildPattern(rawget(_G, name))
    if built then
      list[#list + 1] = built
    end
  end
  Farm.patterns = list
  return list
end

-- Wertet einen Meldungstext aus (nie im Kampf). Liefert true, wenn es eigene Beute war.
function Farm.parseLoot(text, session, ctype)
  if Compat.isSecret(text) or type(text) ~= "string" then
    return false
  end
  for _, p in ipairs(patterns()) do
    local caps = { string.match(text, p.pattern) }
    if caps[1] ~= nil then
      local link, count
      for index, kind in ipairs(p.kinds) do
        if kind == "s" then
          link = caps[index]
        else
          count = tonumber(caps[index])
        end
      end
      local id = Compat.idFromLink(link)
      if id then
        Farm.addLoot(id, count or 1, link, session, ctype)
        return true
      end
    end
  end
  return false
end

local function countUnread(n)
  local s = Farm.current()
  if s then
    s.unread = (s.unread or 0) + (n or 1)
    Farm.changed()
  end
end

-- Wertet vorgemerkte Meldungen aus dem Kampf aus
function Farm.drain()
  if ns.inCombat() then
    return
  end
  local queue = Farm.queue
  Farm.queue = {}
  local lost = 0
  for _, item in ipairs(queue) do
    local text = type(item) == "table" and item.text or item
    if Compat.isSecret(text) then
      lost = lost + 1
    elseif type(item) == "table" and item.sid then
      -- 0.11.1: nach dem Zeitpunkt der Beute entscheiden, nicht nach dem Zustand am Kampfende: die Sitzung, die lief, als sie kam,
      -- bekommt sie, auch wenn sie inzwischen pausiert oder beendet ist (eine zurückgesetzte oder gelöschte Sitzung bekommt nichts mehr)
      -- 0.12.2: der Gegnertyp, der beim Einreihen galt (der Marker ist nach dem Kampf vielleicht schon abgelaufen)
      local s = Farm.byId(item.sid)
      if s then
        Farm.parseLoot(text, s, item.ctype)
      end
    else
      Farm.parseLoot(text)
    end
  end
  if lost > 0 then
    countUnread(lost)
  end
end

-- Händler, Briefkasten, Handel und Auktionshaus offen? Dann zählt keine Beutemeldung (Käufe, Post und Handel sind keine Beute).
-- Annahme, im Spiel prüfen: Käufe, Post, Handel und Auktionshaus erzeugen eine „Ihr erhaltet“-Meldung (CHAT_MSG_LOOT).
local tradeOpen, auctionOpen = false, false

function Farm.lootBlocked()
  if ns.GoldFarm and ns.GoldFarm.merchantOpen then
    return true
  end
  local snapState = ns.Snapshot and ns.Snapshot.state
  if snapState and snapState.mailOpen then
    return true
  end
  return tradeOpen or auctionOpen
end

-- Ändert sich die Sperre (Fenster auf oder zu) während eine Sitzung läuft, zeichnet der Reiter Farmen seinen Hinweis neu
local lastLock = false

function Farm.refreshLock()
  local locked = Farm.lootBlocked() and true or false
  if locked ~= lastLock then
    lastLock = locked
    local s = Farm.current()
    if s and s.state == "running" then
      Farm.changed()
    end
  end
end

local function onLootMessage(text)
  local s = Farm.current()
  if not s or s.state ~= "running" or Farm.lootBlocked() then
    return
  end
  if Compat.isSecret(text) then
    countUnread(1) -- ein geheimer Text lässt sich nicht lesen
    return
  end
  if type(text) ~= "string" then
    return
  end
  if ns.inCombat() then
    -- Im Kampf nur als Rohtext vormerken
    if #Farm.queue >= MAX_QUEUE then
      countUnread(1)
    else
      -- 0.11.1: mit der Sitzung, die lief, als die Beute kam; 0.12.2: und mit dem Gegnertyp, der dann galt
      Farm.queue[#Farm.queue + 1] = { text = text, sid = s.id, ctype = Farm.lootType(s) }
    end
    return
  end
  Farm.parseLoot(text, nil, Farm.lootType(s))
end

---------------------------------------------------------------------------
-- Gegnertypen (0.12.2): Beutefenster lesen, Marker setzen
---------------------------------------------------------------------------

-- GUID-Art aus dem Präfix. Annahme, im Spiel prüfen: Leichen tragen "Creature-..." (Fahrzeuge "Vehicle-..."), Truhen, Erz und Kräuter "GameObject-...".
local function guidKind(guid)
  local prefix = string.match(guid, "^(%a+)%-")
  if prefix == "Creature" or prefix == "Vehicle" then
    return "creature"
  elseif prefix == "GameObject" then
    return "object"
  end
  return nil
end

-- Zählt eine Leiche (oder ein Objekt) einmal je Sitzung: ein zweites Öffnen derselben GUID (Kürschnern, erneut plündern) zählt nicht doppelt.
-- Gemerkt werden höchstens 2000 GUIDs je Sitzung (nur im Speicher); darüber hinaus wird nur noch gezählt, ohne Doppelprüfung.
-- Namen (0.12.2 nach Gutachten): bis zu 16 verschiedene mit Zähler; der Tooltip zeigt die 3 häufigsten. Ist die Liste voll, kommt kein neuer dazu.
local MAX_NAMES = 16

-- Eine geplünderte Leiche am Farmplatz (0.16.0): Zähler, Tagesabschnitt, Gegnertyp und die Lücke zur letzten Leiche (Leerlauf). Gezählt wird die
-- Sitzungszeit (Pausen zählen nicht); eine Lücke gilt nur, wenn beide Leichen am selben Platz lagen.
local function noteKill(s, key)
  local spot, index = bookSpot(s)
  if not spot then
    return
  end
  spot.kills = (spot.kills or 0) + 1
  local slot = todSlot(now())
  if slot then
    local b = todBucket(spot, slot)
    b.k = b.k + 1
  end
  if key ~= TYPE_UNKNOWN then
    if type(spot.types) ~= "table" then
      spot.types = {}
    end
    if spot.types[key] then
      spot.types[key] = spot.types[key] + 1
    else
      local distinct = 0
      for _ in pairs(spot.types) do
        distinct = distinct + 1
      end
      if distinct < MAX_SPOT_TYPES then
        spot.types[key] = 1
      end
    end
  end
  local seconds = Farm.seconds(s)
  if s.lkSpot == index and type(s.lk) == "number" then
    local gap = seconds - s.lk
    if gap > IDLE_GAP then
      spot.idle = (spot.idle or 0) + gap
    end
  end
  s.lk, s.lkSpot = seconds, index
end

local function countCorpse(s, guid, key, name)
  local seen = Farm.seen[s.id]
  if not seen then
    seen = { n = 0, key = {} }
    Farm.seen[s.id] = seen
  end
  if seen.key[guid] then
    return
  end
  if seen.n < MAX_SEEN then
    seen.n = seen.n + 1
    seen.key[guid] = key
  end
  local t = typeEntry(s, key, true)
  t.n = (t.n or 0) + 1
  if key ~= TYPE_OBJECT then
    noteKill(s, key)
  end
  if name then
    if type(t.names) ~= "table" then
      t.names = {}
    end
    name = ns.textCut(name, MAX_NAME) -- 0.14.1: nach Zeichen, kein halber Umlaut
    if t.names[name] then
      t.names[name] = t.names[name] + 1
    else
      local distinct = 0
      for _ in pairs(t.names) do
        distinct = distinct + 1
      end
      if distinct < MAX_NAMES then
        t.names[name] = 1
      end
    end
  end
end

-- LOOT_OPENED: liest einmal die Quellen des Beutefensters und setzt den Marker. Nie im Kampf, nie bei offenem Händler, Briefkasten, Handel oder
-- Auktionshaus, nur bei laufender Sitzung. Ist irgendein Wert geheim oder fehlt die Schnittstelle, gibt es keinen Marker.
-- Nach dem Gutachten: Ein Fenster bekommt EINEN Typ. Nur wenn alle Leichen darin denselben erkannten Typ haben, gilt er; ist eine unbekannt oder
-- unterscheiden sich die Typen, zählen alle neuen Leichen des Fensters unter "~unknown" (Anzahl und Wert bleiben so zusammen). Nur Objekte
-- ergeben "~object"; Objekte und Leichen gemischt ergeben "~unknown". Schon gesehene Leichen behalten ihren Typ und zählen nicht neu.
-- Annahme, im Spiel prüfen: Die Leiche ist beim Plündern das Ziel oder die Maus-Einheit. Wird sie mit der Interaktionstaste (ohne Ziel und ohne
-- Maus darüber) geplündert, ist der Typ nicht erkennbar und die Beute landet unter "~unknown".
-- Annahme, im Spiel prüfen: UnitCreatureType liefert den Typ in der Sprache des Spiels; wer die Sprache wechselt, bekäme einen Typ in zwei Zeilen.
-- Darum merkt sich jede Sitzung ihre Sprache (s.locale) und die Rangliste zählt nur Sitzungen in der aktuellen Sprache.
function Farm.openLoot()
  Farm.lootCtx = nil
  local s = Farm.current()
  if not s or s.state ~= "running" or ns.inCombat() or Farm.lootBlocked() then
    return
  end
  local sources = Compat.lootSources()
  if not sources then
    return
  end
  local wanted, hasCreature, hasObject = {}, false, false
  local list = {}
  for _, guid in ipairs(sources) do
    local kind = guidKind(guid)
    if kind == "creature" then
      wanted[guid] = true
      hasCreature = true
      list[#list + 1] = guid
    elseif kind == "object" then
      hasObject = true
      list[#list + 1] = guid
    end
  end
  if #list == 0 then
    return -- keine Leiche, kein Objekt (zum Beispiel ein Beutel, den man öffnet): nichts zuordnen
  end
  if not s.locale then
    s.locale = Compat.locale()
  end
  -- Nur das Ziel oder die Maus-Einheit kennt den Typ, und nur, wenn ihre GUID zu einer Quelle des Fensters passt
  local who = {}
  if hasCreature then
    for _, unit in ipairs({ "target", "mouseover" }) do
      local guid, ctype, name = Compat.unitCreature(unit)
      if guid and wanted[guid] and not who[guid] then
        who[guid] = { ctype = ctype, name = name }
      end
    end
  end
  local seen = Farm.seen[s.id]
  local keys, unknown, first = {}, false, nil
  for _, guid in ipairs(list) do
    local key
    if not wanted[guid] then
      key = TYPE_OBJECT
    else
      key = (seen and seen.key[guid]) or (who[guid] and who[guid].ctype) or nil
    end
    if not key or key == TYPE_UNKNOWN then
      unknown = true
    else
      keys[key] = true
      first = first or key
    end
  end
  local distinct = 0
  for _ in pairs(keys) do
    distinct = distinct + 1
  end
  local windowKey = TYPE_UNKNOWN
  if not unknown and distinct == 1 then
    windowKey = first
  end
  for _, guid in ipairs(list) do
    local w = who[guid]
    countCorpse(s, guid, windowKey, w and w.name or nil)
  end
  Farm.lootCtx = { typ = windowKey, sid = s.id }
  Farm.changed()
end

-- LOOT_CLOSED: liest nichts, der Marker gilt noch 2 Sekunden (die Münzen kommen etwas später).
-- Annahme, im Spiel prüfen: 2 Sekunden reichen für die Chatmeldungen und PLAYER_MONEY nach dem Schließen des Fensters (Münzen aus dem Kampf
-- trägt Farm.noteMoney nach).
function Farm.closeLoot()
  local c = Farm.lootCtx
  if type(c) == "table" then
    c.untilAt = clock() + MARKER_GRACE
  end
end

---------------------------------------------------------------------------
-- Geld und Verkäufe
---------------------------------------------------------------------------

-- Welche Sitzungen der Abgleich der Taschen anfasst (0.9.2): die laufende zuerst, dann die pausierten und die höchstens 24 Stunden her
-- beendeten, die neueste zuerst. Ältere Sitzungen ändert er nie rückwirkend.
local RECONCILE_WINDOW = 24 * 3600

local function reconcileSessions()
  local at = now()
  local running, others = nil, {}
  for _, s in ipairs(Farm.list()) do
    if s.state == "running" then
      running = s
    elseif s.state == "paused" or (s.state == "ended" and (s.ended or s.started or 0) >= at - RECONCILE_WINDOW) then
      others[#others + 1] = s
    end
  end
  if running then
    table.insert(others, 1, running)
  end
  return others
end

-- Stücke, die als verkauft geführt werden: verkauft, solange die Sitzung lief (sold), und später verkauft (soldLater, 0.9.2)
local function soldTotal(entry)
  return (entry.sold or 0) + (entry.soldLater or 0)
end

-- Merkt beim Öffnen des Händlers, wie viel von jedem Beute-Gegenstand in den Taschen liegt (0.9.1: aus allen Sitzungen, die der Abgleich
-- anfasst, egal ob eine läuft, pausiert oder beendet ist). Die Taschen werden dafür EINMAL durchgegangen (0.9.2, Compat.bagCounts), nicht
-- mehr je Gegenstand gefragt. Aufgenommen wird, was in den Taschen liegt oder schon als verkauft gilt (damit sich ein Rückkauf nach dem
-- erneuten Öffnen zurückholen lässt). Im Kampf geht es nicht: dann holt Farm.catchUpSnapshot es nach dem Kampf nach, solange der Händler offen ist.
local function takeSnapshot()
  Farm.snapshot = nil
  if ns.inCombat() then
    Farm.snapshotMissed = true
    return
  end
  Farm.snapshotMissed = nil
  local bags = Compat.bagCounts()
  if not bags then
    return
  end
  local snap = { counts = {}, rebought = false, refund = 0 }
  for _, s in ipairs(reconcileSessions()) do
    for id, entry in pairs(s.loot or {}) do
      if snap.counts[id] == nil then
        local held = bags[id] or 0
        if held > 0 or soldTotal(entry) > 0 then
          snap.counts[id] = held
        end
      end
    end
  end
  Farm.snapshot = snap
end

-- Nach dem Kampf: war der Händler im Kampf aufgegangen, wird der Taschen-Merker jetzt nachgeholt (0.9.2)
function Farm.catchUpSnapshot()
  if Farm.snapshotMissed and ns.GoldFarm and ns.GoldFarm.merchantOpen and not Farm.snapshot then
    takeSnapshot()
  end
end

-- Senkt den Verkauf einer Sitzung (nie unter 0) und rechnet die Gebiete mit herunter (erst teilen, dann malnehmen)
local function reduceVendor(s, amount)
  s.vendor = math.max(0, (s.vendor or 0) - amount)
  if s.vendorZ then
    local sum = 0
    for _, v in pairs(s.vendorZ) do
      sum = sum + v
    end
    if sum > s.vendor and sum > 0 then
      local factor = s.vendor / sum
      for zone, v in pairs(s.vendorZ) do
        s.vendorZ[zone] = math.floor(v * factor)
      end
    end
  end
end

-- Nimmt bis zu n Stücke aus der Herkunftsliste (entry[field] = { [Sitzungs-id] = Stücke }) zurück und schreibt sie der Sitzung gut, die damals den
-- Erlös gebucht hat (restoredBy). Liefert, wie viele Stücke eine Herkunft hatten (eine gelöschte Sitzung zählt als unbekannt).
local function takeOrigin(entry, field, n, restoredBy)
  local map = entry[field]
  if type(map) ~= "table" or n <= 0 then
    return 0
  end
  local keys = {}
  for sid in pairs(map) do
    keys[#keys + 1] = sid
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  local got = 0
  for _, sid in ipairs(keys) do
    local take = math.min(n - got, map[sid] or 0)
    if take > 0 then
      map[sid] = map[sid] - take
      if map[sid] <= 0 then
        map[sid] = nil
      end
      local owner = Farm.byId(sid)
      if owner then
        restoredBy[owner] = (restoredBy[owner] or 0) + take
        got = got + take
      end
    end
  end
  return got
end

-- Das zurückgezahlte Geld eines Rückkaufs (0.11.1): Es mindert den Verkauf der Sitzung, in der der Verkauf stand, und zwar so weit, wie Beute
-- dieser Sitzung wirklich zurückkam (Anteil der zurückgeholten Stücke, die als Sitzungsverkauf (sold) geführt waren, an allen Stücken, die
-- dazukamen). Alles andere (Ware, die nie mitgezählt wurde, und später verkaufte Stücke) hat die Sitzung gebucht, die beim Rückkauf lief
-- (snap.refundTo): ihr Verkauf sinkt um den Rest. So senkt ein Rückkauf von etwas, das vor dieser Sitzung verkauft wurde, ihren Verkauf nicht.
-- Solange die Taschen sich noch nicht geändert haben (increase = 0), wartet der Betrag auf den abschließenden Abgleich (final).
-- 0.11.1-f: Später verkaufte Stücke (soldLater) und Stücke aus dem Bestand vor der Sitzung (stockSold) mindern die Sitzung, die beim Verkauf lief
-- (Herkunft: entry.soldFrom / entry.stockFrom, beim Verkauf mitgeschrieben): sie stehen in restoredBy wie Sitzungsverkäufe. Stücke ohne bekannte
-- Herkunft (unknown, etwa aus alten Daten) mindern KEINE Sitzung. Der Rest (Ware, die nie als Beute zählte) geht an die Sitzung, die beim Rückkauf lief.
-- Die Ziele mindert GoldFarm.process immer selbst.
-- 0.12.1: Der Rückkauf nach Wert. Weiß GoalHub zu jedem Rückkauf Artikel-ID und Preis (snap.refundItems, Summe = snap.refund), wird die Erstattung
-- nicht mehr nach Stückzahl über alle Beute verteilt: Rückkäufe von Artikeln, die nicht zur Beute gehören (nicht in snap.counts), und
-- Beute-Artikel, die nicht zurückkamen, gehen als Rest an die Sitzung, die beim Rückkauf lief (wie bisher). Jede Beute-ID bekommt genau ihren
-- tatsächlichen Rückkaufpreis, und innerhalb einer ID teilen sich die Sitzungen nach Stücken (n / restored). byId[id] = { restored, increase, unknown }.
-- Mindert den Verkauf der Sitzungen um "share", verteilt nach Stücken (restoredBy[session] = n, restored = Summe). Der Rundungsrest
-- (share minus die abgerundeten Teile) geht an die Sitzung mit dem größten Anteil (bei Gleichstand die mit der kleineren Nummer), damit die Summen
-- aufgehen. Eine Sitzung gibt nie mehr ab, als sie an Verkauf hat.
local function distributeRefund(restoredBy, restored, share)
  local parts, sum, best, bestN = {}, 0, nil, -1
  for session, n in pairs(restoredBy) do
    local part = math.floor(share * (n / restored))
    parts[session] = part
    sum = sum + part
    if n > bestN or (n == bestN and best and tostring(session.id) < tostring(best.id)) then
      best, bestN = session, n
    end
  end
  if best then
    parts[best] = parts[best] + (share - sum)
  end
  for session, part in pairs(parts) do
    part = math.min(part, session.vendor or 0)
    if part > 0 then
      reduceVendor(session, part)
    end
  end
end

-- 0.12.1 (Gutachten): Kommen Geld- und Taschen-Ereignis versetzt (PLAYER_MONEY vor BAG_UPDATE), sind bei mehreren Rückkäufen nur einige Beute-IDs
-- schon in den Taschen. Vor dem abschließenden Abgleich (final) werden nur diese abgerechnet; die übrigen Einträge bleiben in snap.refundItems
-- stehen (refund und refundKnown sinken um das Abgerechnete) und warten auf ihr Taschen-Update oder auf final.
local function settleByValue(snap, byId, final)
  local prices, order, foreign = {}, {}, 0
  local kept, keptSum = {}, 0
  for _, item in ipairs(snap.refundItems) do
    local info = byId[item.id]
    if snap.counts[item.id] == nil then
      foreign = foreign + item.price
    elseif final or (info and info.increase > 0) then
      if prices[item.id] == nil then
        order[#order + 1] = item.id
      end
      prices[item.id] = (prices[item.id] or 0) + item.price
    else
      kept[#kept + 1] = item
      keptSum = keptSum + item.price
    end
  end
  local rest = foreign
  for _, id in ipairs(order) do
    local price = prices[id]
    local info = byId[id]
    local share, dropped = 0, 0
    if info and info.increase > 0 then
      if info.unknown > 0 then
        dropped = math.floor(price * math.min(1, info.unknown / info.increase))
      end
      local restored = 0
      for _, n in pairs(info.restored) do
        restored = restored + n
      end
      if restored > 0 then
        share = math.floor(price * math.min(1, restored / info.increase))
        distributeRefund(info.restored, restored, share)
      end
    end
    rest = rest + (price - share - dropped)
  end
  local target = snap.refundTo
  if keptSum > 0 then
    snap.refund, snap.refundItems, snap.refundKnown = keptSum, kept, keptSum
  else
    snap.refund, snap.refundItems, snap.refundKnown = 0, nil, 0
  end
  if rest > 0 and target then
    reduceVendor(target, rest)
  end
end

local function settleRefund(snap, restoredBy, increase, final, unknown, byId)
  local refund = snap.refund or 0
  if refund <= 0 then
    return
  end
  if increase <= 0 and not final then
    return
  end
  if snap.refundItems and (snap.refundKnown or 0) == refund then
    settleByValue(snap, byId or {}, final)
    return
  end
  local share = 0 -- der Anteil, der Sitzungen mit bekannter Herkunft zusteht (was sie nicht mehr abgeben können, verfällt: nie eine andere Sitzung)
  local dropped = 0 -- der Anteil von Stücken ohne bekannte Herkunft: er trifft keine Sitzung
  if increase > 0 then
    if (unknown or 0) > 0 then
      dropped = math.floor(refund * math.min(1, unknown / increase))
    end
    local restored = 0
    for _, n in pairs(restoredBy) do
      restored = restored + n
    end
    if restored > 0 then
      share = math.floor(refund * math.min(1, restored / increase))
      distributeRefund(restoredBy, restored, share)
    end
  end
  snap.refund, snap.refundItems, snap.refundKnown = 0, nil, 0
  local rest = refund - share - dropped -- der Rest (Ware, die nie als Beute zählte) trifft die Sitzung, die beim Rückkauf lief
  local target = snap.refundTo
  if rest > 0 and target then
    reduceVendor(target, rest)
  end
end

-- Verteilt "left" abgegebene Stücke des Gegenstands id auf die Sitzungen (in der Reihenfolge der Liste). Was schon beim Start der Sitzung in den
-- Taschen lag (s.stock), wird zuerst aufgebraucht und zählt nicht für diese Sitzung (die Stücke gehen weiter an ältere Sitzungen, deren
-- Beute es sein kann). apply(s, entry, take) bucht die Stücke, die die Sitzung bekommt. Liefert, was übrig bleibt.
local function allocate(sessions, id, left, apply, originId)
  for _, s in ipairs(sessions) do
    local entry = s.loot and s.loot[id]
    if entry and left > 0 then
      local stock = s.stock and s.stock[id] or 0
      local used = entry.stockSold or 0
      local fromStock = math.min(left, math.max(0, stock - used))
      if fromStock > 0 then
        entry.stockSold = used + fromStock
        if originId then
          -- 0.11.1-f: die Sitzung, die lief (und den Erlös bucht), merken: ein Rückkauf mindert später genau diese
          entry.stockFrom = entry.stockFrom or {}
          entry.stockFrom[originId] = (entry.stockFrom[originId] or 0) + fromStock
        end
      end
      local open = math.max(0, (entry.count or 0) - soldTotal(entry) - (entry.gone or 0))
      local take = math.min(left - fromStock, open)
      if take > 0 then
        apply(s, entry, take)
        left = left - take
      end
    end
  end
  return left
end

-- Vergleicht die Taschen mit dem Merker (ein Durchgang durch die Taschen): was fehlt, gilt als verkauft; was zurückgekauft wurde, kommt wieder.
-- Verkaufte Stücke werden der Reihe nach abgezogen: erst von der laufenden Sitzung (zählt als Gold, nicht mehr als Beute: sold), dann von den
-- pausierten und kürzlich beendeten, neueste zuerst; dort bleibt der Wert der Sitzung stehen, der Verkauf steht getrennt (soldLater, 0.9.2).
-- Zurückgeholte Stücke kommen in derselben Reihenfolge wieder (erst sold, dann soldLater). final: der abschließende Abgleich (eine Sekunde
-- nach dem Rückkauf und beim Schließen des Händlers): jetzt wird auch ein Rückkauf abgerechnet, bei dem sich keine mitgezählte Beute bewegt hat.
function Farm.reconcileSales(final)
  local snap = Farm.snapshot
  if not snap or ns.inCombat() then
    return
  end
  local bags = Compat.bagCounts()
  if not bags then
    return
  end
  local sessions = reconcileSessions()
  local changed = false
  local restoredBy, increase, unknown = {}, 0, 0
  local byId = {} -- 0.12.1: je Beute-ID, wer wie viele Stücke zurückbekam (für die Verteilung nach Wert)
  local cur = Farm.current()
  local originId = (cur and cur.state == "running") and cur.id or nil -- 0.11.1-f: die Sitzung, die den Erlös dieses Verkaufs bucht
  for id, before in pairs(snap.counts) do
    local have = bags[id] or 0
    if have < before then
      allocate(sessions, id, before - have, function(s, entry, take)
        if s.state == "running" then
          entry.sold = (entry.sold or 0) + take
        else
          entry.soldLater = (entry.soldLater or 0) + take
          if Farm.current() and Farm.current().state == "running" then
            -- 0.10.0: den Erlös hat die laufende Sitzung schon als Verkauf; "Alle zusammen" zählt diese Stücke darum als verkauft (soldPaid)
            entry.soldPaid = (entry.soldPaid or 0) + take
            entry.soldFrom = entry.soldFrom or {} -- 0.11.1-f: Herkunft: die laufende Sitzung hat den Erlös
            entry.soldFrom[originId] = (entry.soldFrom[originId] or 0) + take
          end
        end
        changed = true
      end, originId)
      snap.counts[id] = have
    elseif have > before and snap.rebought then
      -- Nur nach einem erkannten Rückkauf zurückholen; ein normaler Kauf bringt nichts zurück (und der Merker bleibt, wie er war)
      local gained = have - before
      increase = increase + gained
      local idRestored, idUnknown = {}, 0
      byId[id] = { restored = idRestored, increase = gained, unknown = 0 }
      local left = gained
      for _, s in ipairs(sessions) do
        local entry = s.loot and s.loot[id]
        if entry and left > 0 and soldTotal(entry) > 0 then
          local back = math.min(left, soldTotal(entry))
          local fromSold = math.min(back, entry.sold or 0)
          entry.sold = (entry.sold or 0) - fromSold
          local laterBack = back - fromSold
          local known = takeOrigin(entry, "soldFrom", laterBack, idRestored)
          idUnknown = idUnknown + (laterBack - known)
          entry.soldPaid = math.max(0, (entry.soldPaid or 0) - laterBack) -- soldPaid zuerst zurückbuchen (es ist ein Teil von soldLater)
          entry.soldLater = math.max(0, (entry.soldLater or 0) - laterBack)
          left = left - back
          idRestored[s] = (idRestored[s] or 0) + fromSold -- nur was als Sitzungsverkauf stand, mindert den Verkauf dieser Sitzung
          changed = true
        end
      end
      -- Was nicht verkauft geführt war, kommt in den Bestand von vor der Sitzung zurück
      for _, s in ipairs(sessions) do
        local entry = s.loot and s.loot[id]
        if entry and left > 0 and (entry.stockSold or 0) > 0 then
          local back = math.min(left, entry.stockSold)
          entry.stockSold = entry.stockSold - back
          local known = takeOrigin(entry, "stockFrom", back, idRestored)
          idUnknown = idUnknown + (back - known)
          left = left - back
        end
      end
      for session, n in pairs(idRestored) do
        restoredBy[session] = (restoredBy[session] or 0) + n
      end
      unknown = unknown + idUnknown
      byId[id].unknown = idUnknown
      snap.counts[id] = have
    end
  end
  settleRefund(snap, restoredBy, increase, final, unknown, byId)
  if increase > 0 then
    -- Der Rückkauf ist verbucht: ein späterer normaler Kauf darf weder Verkauftes zurückholen noch einen Rest der Erstattung verbrauchen (0.9.2)
    -- Ausnahme (Gutachten M1): wartet noch ein Rest nach Wert auf das Taschen-Update einer anderen Beute-ID, bleiben Merker und Rest bis dahin stehen
    if not (snap.refundItems and (snap.refund or 0) > 0) then
      snap.rebought = false
      snap.refund, snap.refundItems, snap.refundKnown = 0, nil, 0
    end
  end
  if changed then
    Farm.changed()
  end
end

---------------------------------------------------------------------------
-- Auktionshaus und Handel: Stücke, die weggegeben werden (0.11.1)
---------------------------------------------------------------------------

-- Ins Auktionshaus gestellte oder im Handel weggegebene Beute ist keine offene Beute mehr: ihren Erlös zählt das Ziel später einmal als Gold
-- (Post oder Handel), sonst stünde sie doppelt da. Wie beim Händler: beim Öffnen merken, was in den Taschen liegt (Farm.exitSnap), beim
-- Schließen vergleichen. Was fehlt, steht als entry.gone (nur in den Zielen "Gold farmen" mit Beutewert abgezogen, nicht in der Sitzung).
local function takeExitSnapshot()
  if Farm.exitSnap or ns.inCombat() then
    return -- ein anderes Fenster ist noch offen (sein Merker gilt weiter), oder es geht im Kampf nicht
  end
  local bags = Compat.bagCounts()
  if not bags then
    return
  end
  local counts = {}
  for _, s in ipairs(Farm.list()) do
    for id, entry in pairs(s.loot or {}) do
      if counts[id] == nil and (bags[id] or 0) > 0 and (entry.count or 0) - soldTotal(entry) - (entry.gone or 0) > 0 then
        counts[id] = bags[id]
      end
    end
  end
  Farm.exitSnap = { counts = counts }
end

function Farm.reconcileExits()
  local snap = Farm.exitSnap
  if not snap or ns.inCombat() then
    return
  end
  local bags = Compat.bagCounts()
  if not bags then
    return
  end
  local sessions = Farm.list()
  local changed = false
  for id, before in pairs(snap.counts) do
    local have = bags[id] or 0
    if have < before then
      -- 0.12.1: den Vorrat-Anteil getrennt mitschreiben (entry.stockGone), damit zurückkommende Auktionen ihn zuerst zurückbuchen (takeBackGone)
      local stockBefore = {}
      for _, s in ipairs(sessions) do
        local entry = s.loot and s.loot[id]
        if entry then
          stockBefore[entry] = entry.stockSold or 0
        end
      end
      allocate(sessions, id, before - have, function(_, entry, take)
        entry.gone = (entry.gone or 0) + take
        changed = true
      end)
      for entry, was in pairs(stockBefore) do
        local delta = (entry.stockSold or 0) - was
        if delta > 0 then
          entry.stockGone = (entry.stockGone or 0) + delta
          changed = true
        end
      end
    end
    snap.counts[id] = have
  end
  if changed then
    Farm.changed()
  end
end

---------------------------------------------------------------------------
-- Zurückgekommene Auktionen (0.12.1)
---------------------------------------------------------------------------

-- Eine abgelaufene oder abgebrochene Auktion schickt den Gegenstand per Post zurück. Nimmt der Spieler den Anhang mit, ist das Stück wieder
-- offene Beute: entry.gone sinkt um die Menge (höchstens bis 0). Erkannt wird die Post am Absender (Auktionshaus) und am Betreff, ohne Geld.
-- Annahme, im Spiel prüfen: Absender "Auktionshaus" / "Auction House" (je nach Fraktion mit Zusatz), Betreff mit "abgelaufen" / "expired" bzw.
-- "abgebrochen" / "cancelled"; GetInboxHeaderInfo: Absender = vierter, Betreff = fünfter, Geld = sechster Wert des Aufrufs (wie in Snapshot.lua).
-- Keine Doppelzählung: Gerechnet wird mit Veränderungen (der Anhang eines solchen Briefes ist weg UND der Taschenbestand dieser ID ist gestiegen),
-- nie mit dem Stand an sich; dieselbe Post mehrfach zu lesen ändert nichts.
local AUCTION_SENDERS = { "auktionshaus", "auction house" }
local AUCTION_RETURNS = { "abgelaufen", "expired", "abgebrochen", "cancelled", "canceled" }
local MAX_RETURN_MAIL = 100

local function hasAny(text, words)
  text = string.lower(text)
  for _, word in ipairs(words) do
    if string.find(text, word, 1, true) then
      return true
    end
  end
  return false
end

-- Betreff eines Rückläufer-Briefs (Gutachten M2). Annahme, im Spiel prüfen: das Spiel schreibt "<Text>: <Gegenstand>" (AUCTION_EXPIRED_MAIL_SUBJECT / AUCTION_REMOVED_MAIL_SUBJECT,
-- Form "…: %s"). Geprüft wird der feste Text vor dem %s am Anfang des Betreffs; so trifft ein Gegenstandsname wie "Abgebrochener …" in einer
-- gewonnenen Auktion nie. Rückfall (und Ergänzung für die andere Sprache): die Wortliste, aber nur im Teil vor dem ersten Doppelpunkt.
local RETURN_SUBJECT_GLOBALS = { "AUCTION_EXPIRED_MAIL_SUBJECT", "AUCTION_REMOVED_MAIL_SUBJECT" }

local function isReturnSubject(subject)
  local lower = string.lower(subject)
  for _, name in ipairs(RETURN_SUBJECT_GLOBALS) do
    local pattern = Compat.globalString(name)
    local cut = pattern and string.find(pattern, "%s", 1, true)
    if cut and cut > 1 then
      local prefix = string.lower(string.sub(pattern, 1, cut - 1))
      if string.sub(lower, 1, #prefix) == prefix then
        return true
      end
    end
  end
  local colon = string.find(subject, ":", 1, true)
  return hasAny(colon and string.sub(subject, 1, colon - 1) or subject, AUCTION_RETURNS)
end

-- Liest den offenen Briefkasten: { [Artikel-ID] = Stücke } aller Rückläufer-Briefe vom Auktionshaus mit Anhang und ohne Geld, oder nil
local function readAuctionReturns()
  local ok, count = Compat.try("GetInboxNumItems")
  count = ok and Compat.num(count) or nil
  if not count then
    return nil
  end
  local maxAttachments = Compat.globalNumber("ATTACHMENTS_MAX_RECEIVE", 16)
  local found = {}
  for index = 1, math.min(count, MAX_RETURN_MAIL) do
    local header = Compat.pack(Compat.try("GetInboxHeaderInfo", index))
    local sender, subject, money = Compat.str(header[4]), Compat.str(header[5]), Compat.num(header[6])
    if sender and subject and money == 0 and hasAny(sender, AUCTION_SENDERS) and isReturnSubject(subject) then
      for attachment = 1, maxAttachments do
        local okItem, _, itemID, _, itemCount = Compat.try("GetInboxItem", index, attachment)
        local id = okItem and Compat.num(itemID) or nil
        if id then
          found[id] = (found[id] or 0) + (Compat.num(itemCount) or 1)
        end
      end
    end
  end
  return found
end

-- Nimmt n zurückgekommene Stücke der ID zurück (in der Reihenfolge der Sitzungsliste wie allocate, nie unter 0). Gutachten M3: Zuerst wird gegen
-- den Vorrat verrechnet, der ins Auktionshaus ging (entry.stockGone, von reconcileExits mitgeschrieben; höchstens so viel, wie noch in
-- stockSold steht, falls ein Rückkauf den Vorrat schon zurückholte), erst der Rest senkt entry.gone. allocate zieht beim Weggeben ebenfalls
-- zuerst den Vorrat ab, so kehrt die Reihenfolge sich genau um. Grenze: Was aus dem Vorrat beim Händler verkauft wurde, steht nicht in stockGone.
local function takeBackGone(id, n)
  local changed = false
  for _, s in ipairs(Farm.list()) do
    local entry = s.loot and s.loot[id]
    local fromStock = entry and math.min(entry.stockGone or 0, entry.stockSold or 0) or 0
    if entry and n > 0 and fromStock > 0 then
      local back = math.min(n, fromStock)
      entry.stockGone = (entry.stockGone or 0) - back
      entry.stockSold = (entry.stockSold or 0) - back
      n = n - back
      changed = true
    end
    if entry and n > 0 and (entry.gone or 0) > 0 then
      local back = math.min(n, entry.gone)
      entry.gone = entry.gone - back
      n = n - back
      changed = true
    end
  end
  return changed
end

-- Vergleicht Briefkasten und Taschen mit dem letzten Stand. readInbox = false (Briefkasten schon zu): nur die Taschen.
-- snap = { bags, ah, took = { [id] = Stücke, deren Anhang aus Rückläufer-Briefen verschwand }, gained = { [id] = Stücke, die in die Taschen kamen } };
-- zurückgekommen gilt, was auf beiden Seiten vorkam (die Reihenfolge der beiden Ereignisse ist offen). Nie im Kampf.
function Farm.reconcileMail(readInbox)
  if ns.inCombat() then
    return
  end
  local returns = readInbox and readAuctionReturns() or nil
  local snap = Farm.mailSnap
  -- Früh aussteigen (Gutachten L2): nichts im Briefkasten, nichts vorgemerkt: dann ist der Taschenstand egal (kein Durchgang durch die Taschen)
  local hasReturns = returns ~= nil and next(returns) ~= nil
  if not snap and not hasReturns then
    return
  end
  if snap and not hasReturns and next(snap.ah) == nil and next(snap.took) == nil then
    return
  end
  local bags = Compat.bagCounts()
  if not bags then
    return
  end
  -- Gemerkt werden nur die Taschenstände der beobachteten IDs (Rückläufer im Briefkasten oder schon vorgemerkt), nicht die ganzen Taschen
  local watch = {}
  for id in pairs(snap and snap.ah or {}) do
    watch[id] = true
  end
  for id in pairs(snap and snap.took or {}) do
    watch[id] = true
  end
  for id in pairs(returns or {}) do
    watch[id] = true
  end
  local newBags = {}
  for id in pairs(watch) do
    newBags[id] = bags[id] or 0
  end
  if not snap then
    Farm.mailSnap = { bags = newBags, ah = returns, took = {}, gained = {} }
    return
  end
  for id in pairs(watch) do
    local was = snap.bags[id]
    local gain = was and (newBags[id] - was) or 0 -- eine neu beobachtete ID hat noch keinen Vergleichsstand: nur merken, nichts zählen
    if gain > 0 then
      snap.gained[id] = (snap.gained[id] or 0) + gain
    end
  end
  snap.bags = newBags
  if returns then
    for id, before in pairs(snap.ah) do
      local lost = before - (returns[id] or 0)
      if lost > 0 then
        snap.took[id] = (snap.took[id] or 0) + lost
      end
    end
    snap.ah = returns
  end
  local changed = false
  for id, took in pairs(snap.took) do
    local match = math.min(took, snap.gained[id] or 0)
    if match > 0 then
      snap.took[id] = took - match > 0 and took - match or nil -- leere Merker löschen, sonst greift der frühe Ausstieg (L2) nie wieder
      snap.gained[id] = snap.gained[id] - match
      if takeBackGone(id, match) then
        changed = true
      end
    end
  end
  if changed then
    Farm.changed()
  end
end

-- Münzen aus dem Kampf (0.12.2 nach Gutachten): Bei jedem PLAYER_MONEY im Kampf (GoldFarm meldet es) merkt sich GoalHub nur den Typ des Markers
-- (Zeichenkette oder false), liest nichts aus dem Spiel. GoldFarm rechnet die Summe erst nach dem Kampf aus; dann gilt der Typ, wenn alle Merker
-- gleich sind. Unterscheiden sie sich (oder fehlt einer), werden die Münzen keinem Typ zugeordnet. Farm.endMoney räumt nach jeder Auswertung auf.
Farm.moneyMarks = {}

function Farm.noteMoney()
  local s = Farm.current()
  if s and s.state == "running" then
    Farm.moneyMarks[#Farm.moneyMarks + 1] = Farm.lootType(s) or false
    if #Farm.moneyMarks > 200 then
      table.remove(Farm.moneyMarks, 1)
    end
  end
end

function Farm.endMoney()
  Farm.moneyMarks = {}
end

-- Der Typ für Münzen, die gerade gemeldet werden: die Merker aus dem Kampf (alle gleich), sonst der Marker von jetzt
local function coinType(running)
  local marks = Farm.moneyMarks
  if #marks > 0 then
    local first = marks[1]
    for _, mark in ipairs(marks) do
      if mark ~= first then
        return nil
      end
    end
    return first or nil
  end
  return Farm.lootType(running)
end

function Farm.onMoney(amount, kind, detail)
  if type(amount) ~= "number" then
    return
  end
  local s = Farm.current()
  local running = (s and s.state == "running") and s or nil
  if kind == "vendor" then
    -- Der Abgleich der Beute läuft immer (auch ohne laufende Sitzung); der Erlös zählt nur, wenn eine Sitzung läuft
    if running then
      local zone = Farm.zoneNow()
      if zone then
        running.vendorZ = running.vendorZ or {}
        running.vendorZ[zone] = (running.vendorZ[zone] or 0) + amount
      end
      running.vendor = (running.vendor or 0) + amount
      Farm.changed()
    end
    Farm.reconcileSales()
  elseif kind == "buyback" then
    -- Zurückgekauft: Die Gegenstände zählen wieder als Beute (nach dem Abgleich), der Rückkauf mindert den Verkauf (keine Ausgabe). Die
    -- Taschen sind beim Geldereignis vielleicht noch nicht aktuell: darum gleich und kurz danach (und beim Schließen des Händlers) abgleichen.
    -- 0.11.1: Welche Sitzung der Rückkauf mindert, entscheidet der Abgleich (settleRefund): die, in der der Verkauf stand.
    local snap = Farm.snapshot
    if snap then
      snap.rebought = true
      snap.refund = (snap.refund or 0) + amount
      snap.refundTo = running or snap.refundTo
      -- 0.12.1: Artikel-ID und Preis jedes Rückkaufs merken (für die Verteilung nach Wert); fehlt eine ID, bleibt es beim bisherigen Weg
      if type(detail) == "table" then
        for _, item in ipairs(detail) do
          if type(item) == "table" and type(item.id) == "number" and type(item.price) == "number" then
            snap.refundItems = snap.refundItems or {}
            snap.refundItems[#snap.refundItems + 1] = { id = item.id, price = item.price, count = item.count }
            snap.refundKnown = (snap.refundKnown or 0) + item.price
          end
        end
      end
    elseif running then
      reduceVendor(running, amount) -- ohne Taschen-Merker lässt sich nichts zuordnen: die laufende Sitzung (nie unter 0)
      Farm.changed()
    end
    Farm.reconcileSales()
    ns.schedule("farmReconcile", 1, function()
      Farm.reconcileSales(true)
    end)
  elseif running then
    local zone = Farm.zoneNow()
    local function book(field, key)
      if zone then
        running[field] = running[field] or {}
        running[field][zone] = (running[field][zone] or 0) + amount
      end
      running[key] = (running[key] or 0) + amount
    end
    if kind == "loot" then
      book("coinsZ", "coins")
      bookCoins(running, coinType(running), amount) -- 0.12.2: Münzen zählen auch für den Gegnertyp
      local spot = bookSpot(running) -- 0.16.0: und für den Farmplatz
      if spot then
        spot.coins = (spot.coins or 0) + amount
      end
    elseif kind == "spend" then
      book("spentZ", "spent")
    else
      return -- Post und anderes zählt nicht zur Sitzung
    end
    Farm.changed()
  end
end

if ns.GoldFarm then
  ns.GoldFarm.addListener(Farm.onMoney)
end

---------------------------------------------------------------------------
-- Auswertung
---------------------------------------------------------------------------

-- "Sonstiges" einer Sitzung: Anzahl und Wert (ohne Ignoriertes; eigene Preise gelten auch hier). Liefert Anzahl und Wert.
local function otherTotals(o, skip)
  if type(o) ~= "table" then
    return 0, 0
  end
  local count, value = o.restCount or 0, o.restValue or 0
  for id, entry in pairs(o.ids or {}) do
    if not skip[id] then
      local unit = unitOf(entry, id)
      count = count + (entry.n or 0)
      value = value + (entry.n or 0) * unit
    end
  end
  return count, value
end

-- Der schwere Teil der Zahlen (Beuteliste, Beutewert), je Sitzung gemerkt, bis sich etwas ändert (Farm.rev). Die Zeit wird nie gemerkt.
local heavyCache = setmetatable({}, { __mode = "k" })

local function heavy(s)
  local cached = heavyCache[s]
  if cached and cached.rev == Farm.rev then
    return cached
  end
  local skip = ignored()
  local items, lootValue, itemCount = {}, 0, 0
  for id, entry in pairs(s.loot or {}) do
    if not skip[id] then
      local unit, src = unitOf(entry, id)
      local net = math.max(0, (entry.count or 0) - (entry.sold or 0))
      local value = net * unit
      lootValue = lootValue + value
      itemCount = itemCount + (entry.count or 0)
      items[#items + 1] = {
        id = id, name = entry.name, link = entry.link, icon = entry.icon, quality = entry.quality, count = entry.count or 0, net = net,
        sold = entry.sold or 0, soldLater = entry.soldLater or 0, unit = unit, src = src, value = value, pending = entry.pending,
        at = (src ~= "own") and entry.at or nil,
      }
    end
  end
  table.sort(items, function(a, b)
    if a.value ~= b.value then
      return a.value > b.value
    end
    if (a.name or "") ~= (b.name or "") then
      return (a.name or "") < (b.name or "")
    end
    return a.id < b.id
  end)
  local other
  local otherCount, otherValue = otherTotals(s.other, skip)
  if otherCount > 0 then
    other = { count = otherCount, value = otherValue }
    lootValue = lootValue + otherValue
    itemCount = itemCount + otherCount
  end
  cached = { rev = Farm.rev, items = items, lootValue = lootValue, itemCount = itemCount, other = other }
  heavyCache[s] = cached
  return cached
end

-- Zahlen einer Sitzung: { seconds, coins, vendor, spent, lootValue, total, perHour, items, itemCount, unread, other }
-- items: Liste { id, name, link, icon, quality, count, net, sold, unit, src, value, pending }, nach Wert sortiert (nicht verändern)
-- other: "Sonstiges" { count, value } oder nil. total kann negativ sein (mit "Ausgaben abziehen").
function Farm.stats(s, at)
  local seconds = Farm.seconds(s, at)
  local h = heavy(s)
  local spent = s.spent or 0
  local total = (s.coins or 0) + (s.vendor or 0) + h.lootValue
  if Farm.settings().spend then
    total = total - spent
  end
  local perHour, itemsPerHour
  if seconds >= 60 then
    perHour = math.floor(total / seconds * 3600)
    itemsPerHour = math.floor(h.itemCount / seconds * 3600)
  end
  return {
    itemsPerHour = itemsPerHour,
    seconds = seconds, coins = s.coins or 0, vendor = s.vendor or 0, spent = spent, lootValue = h.lootValue, total = total, perHour = perHour,
    items = h.items, itemCount = h.itemCount, unread = s.unread or 0, other = h.other,
  }
end

local allCache -- { rev, sum }: die zusammengelegte Beute aller Sitzungen, bis sich etwas ändert

local function mergeOther(sum, other)
  sum.other = sum.other or { ids = {}, restCount = 0, restValue = 0 }
  sum.other.restCount = sum.other.restCount + (other.restCount or 0)
  sum.other.restValue = sum.other.restValue + (other.restValue or 0)
  for id, entry in pairs(other.ids or {}) do
    local into = sum.other.ids[id]
    if not into then
      into = { n = 0, unit = entry.unit, src = entry.src }
      sum.other.ids[id] = into
    end
    into.n = into.n + (entry.n or 0)
    into.pending = into.pending or entry.pending
    if entry.unit and (not into.unit or into.unit == 0) then
      into.unit, into.src = entry.unit, entry.src
    end
  end
end

-- Aufstellung je Gebiet (0.9.2): Liste { name, unknown, seconds, value, perHour }, nach Wert. Wert = Beute (ohne Ignoriertes, abzüglich
-- Verkauftem) + Münzen + Verkauf (+ Ausgaben mit "Ausgaben abziehen") im Gebiet. Was kein Gebiet trägt (alte Sitzungen, Start im Kampf,
-- "Sonstiges"), steht unter "Unbekannt". Der schwere Teil ist je Sitzung bis zur nächsten Änderung (Farm.rev) gemerkt, die Zeit rechnet jedes Mal neu.
local zoneCache = setmetatable({}, { __mode = "k" })

local function spreadByZone(map, total)
  -- verteilt total nach map (Gebiet -> Anteil); ist die Summe größer als total (Rückkauf), wird heruntergerechnet; der Rest ist unbekannt
  local out, sum = {}, 0
  for _, v in pairs(map or {}) do
    sum = sum + v
  end
  local factor = (sum > total and sum > 0) and (total / sum) or 1
  local known = 0
  for zone, v in pairs(map or {}) do
    out[zone] = math.floor(v * factor)
    known = known + out[zone]
  end
  return out, math.max(0, total - known)
end

local function zoneValues(s)
  local cached = zoneCache[s]
  if cached and cached.rev == Farm.rev then
    return cached
  end
  local skip = ignored()
  local value, unknown = {}, 0
  local function add(zone, amount)
    if zone then
      value[zone] = (value[zone] or 0) + amount
    else
      unknown = unknown + amount
    end
  end
  for id, entry in pairs(s.loot or {}) do
    if not skip[id] then
      local unit = unitOf(entry, id)
      local count = entry.count or 0
      local net = math.max(0, count - (entry.sold or 0))
      local keep = count > 0 and net / count or 0
      local named = 0
      for zone, n in pairs(entry.zones or {}) do
        add(zone, math.floor(n * keep * unit))
        named = named + n
      end
      add(nil, math.floor(math.max(0, count - named) * keep * unit))
    end
  end
  local _, otherValue = otherTotals(s.other, skip)
  add(nil, otherValue)
  for _, field in ipairs({ { "coins", "coinsZ", 1 }, { "vendor", "vendorZ", 1 }, { "spent", "spentZ", Farm.settings().spend and -1 or 0 } }) do
    local parts, rest = spreadByZone(s[field[2]], s[field[1]] or 0)
    for zone, amount in pairs(parts) do
      add(zone, amount * field[3])
    end
    add(nil, rest * field[3])
  end
  cached = { rev = Farm.rev, value = value, unknown = unknown }
  zoneCache[s] = cached
  return cached
end

-- Wert je Gebiet für den Rückfall bei Sitzungen ohne Plätze (vor 0.16.0): Beute brutto (ohne Abzug des Verkauften) plus Münzen, ohne Ignoriertes,
-- ohne Händlerverkäufe und ohne Ausgaben. Je Sitzung bis zur nächsten Änderung (Farm.rev) gemerkt.
local grossCache = setmetatable({}, { __mode = "k" })

local function grossZoneValues(s)
  local cached = grossCache[s]
  if cached and cached.rev == Farm.rev then
    return cached.value
  end
  local skip = ignored()
  local value = {}
  for id, entry in pairs(s.loot or {}) do
    if not skip[id] then
      local unit = unitOf(entry, id)
      for zone, n in pairs(entry.zones or {}) do
        value[zone] = (value[zone] or 0) + math.floor((tonumber(n) or 0) * unit)
      end
    end
  end
  local parts = spreadByZone(s.coinsZ, s.coins or 0)
  for zone, amount in pairs(parts) do
    value[zone] = (value[zone] or 0) + amount
  end
  grossCache[s] = { rev = Farm.rev, value = value }
  return value
end

function Farm.zones(s, at)
  local base = zoneValues(s)
  local secs = Farm.zoneSeconds(s, at)
  local total = Farm.seconds(s, at)
  local list, named = {}, 0
  local seen = {}
  for zone in pairs(base.value) do
    seen[zone] = true
  end
  for zone in pairs(secs) do
    seen[zone] = true
  end
  for zone in pairs(seen) do
    local t = math.floor(secs[zone] or 0)
    named = named + t
    local v = base.value[zone] or 0
    list[#list + 1] = { name = zone, seconds = t, value = v, perHour = t >= 60 and math.floor(v / t * 3600) or nil }
  end
  table.sort(list, function(a, b)
    if a.value ~= b.value then
      return a.value > b.value
    end
    return a.name < b.name
  end)
  local rest = math.max(0, math.floor(total) - named)
  if base.unknown ~= 0 or rest >= 2 or #list == 0 then
    list[#list + 1] = { unknown = true, seconds = rest, value = base.unknown, perHour = rest >= 60 and math.floor(base.unknown / rest * 3600) or nil }
  end
  return list
end

-- Rangliste der Gegnertypen (0.12.2): über alle gespeicherten Sitzungen dieses Charakters. Liste { key, n, value, seconds, perHour, perKill, names,
-- enough, special, pct }, die besten zuerst. Wert = Münzen + Beute (zum Preis der Beuteliste, ohne Ignoriertes). Zeit: Je Sitzung wird die
-- Sitzungszeit zuerst um den Anteil gekürzt, den die zugeordnete Beute am ganzen Sitzungswert (Beute plus Münzen) hat (Beute ohne Marker gehört keinem
-- Typ, die Zeit dafür auch nicht), dann nach dem Anteil der Leichen auf die Typen verteilt: eine Schätzung, so steht sie auch in der Oberfläche.
-- pct (in jeder Zeile gleich) = wertgewichteter Anteil der zugeordneten Beute in Prozent. Unter Farm.TYPE_MIN Leichen: enough = false (zu wenig Daten).
-- Reihenfolge: echte Typen mit genug Daten (nach Gold pro Stunde), echte Typen mit zu wenig Daten, zuletzt die Sondergruppen "~unknown" und
-- "~object" (special = true, ohne Rangnummer). perHour ist nil ohne eine Minute Zeitbasis. Sitzungen ohne Typen zählen nicht; Sitzungen in einer
-- anderen Spielsprache (s.locale) auch nicht (der Typname steht in Spielsprache). Der schwere Teil (Werte je Sitzung) ist bis zur nächsten Änderung
-- (Farm.rev: Beute, Ignorierliste, eigene Preise) gemerkt; die Zeit rechnet jedes Mal neu.
-- Hinweis zu "rest" und Sonstigem: "rest" (Kupfer) ist nur eine Notlösung für Gegenstände jenseits der 100 je Typ und wurde zum Preis beim Buchen
-- festgehalten (Ignorierliste und eigene Preise wirken dort nicht). Ein Gegenstand, für den es weder in der Beuteliste noch in "Sonstiges" einen
-- Eintrag gibt, ist nicht bepreisbar und zählt 0.
local rankCache -- { rev, locale, sessions }

function Farm.creatureRanking()
  local locale = Farm.localeNow()
  if not rankCache or rankCache.rev ~= Farm.rev or rankCache.locale ~= locale then
    local skip = ignored()
    local sessions = {}
    for _, s in ipairs(Farm.list()) do
      local types = type(s.types) == "table" and s.types or nil
      if types and (s.locale == nil or locale == nil or s.locale == locale) then
        local entry = { s = s, types = {}, total = 0, assigned = 0 }
        for key, t in pairs(types) do
          if type(key) == "string" and type(t) == "table" then
            local n = tonumber(t.n) or 0
            local value = (tonumber(t.coins) or 0) + (tonumber(t.rest) or 0)
            for id, count in pairs(type(t.items) == "table" and t.items or {}) do
              if type(id) == "number" and not skip[id] then
                local item = s.loot and s.loot[id] or s.other and s.other.ids and s.other.ids[id] or {}
                value = value + (tonumber(count) or 0) * (unitOf(item, id))
              end
            end
            local names = {}
            for name, count in pairs(type(t.names) == "table" and t.names or {}) do
              if type(name) == "string" then
                names[name] = tonumber(count) or 0
              end
            end
            entry.types[key] = { n = n, value = value, names = names }
            entry.total = entry.total + n
            entry.assigned = entry.assigned + value
          end
        end
        -- Der ganze Wert der Sitzung (Beute ohne Ignoriertes, brutto, plus Münzen): so viel Beute hat einen Typ
        local whole = s.coins or 0
        for id, item in pairs(s.loot or {}) do
          if not skip[id] then
            whole = whole + (item.count or 0) * (unitOf(item, id))
          end
        end
        local _, otherValue = otherTotals(s.other, skip)
        whole = whole + otherValue
        entry.whole = whole
        sessions[#sessions + 1] = entry
      end
    end
    rankCache = { rev = Farm.rev, locale = locale, sessions = sessions }
  end
  local byKey = {}
  local assignedSum, wholeSum = 0, 0
  for _, entry in ipairs(rankCache.sessions) do
    local share = 1
    if entry.whole > 0 then
      share = math.min(1, entry.assigned / entry.whole)
    end
    assignedSum = assignedSum + math.min(entry.assigned, entry.whole)
    wholeSum = wholeSum + entry.whole
    local seconds = Farm.seconds(entry.s) * share
    for key, t in pairs(entry.types) do
      local row = byKey[key]
      if not row then
        row = { key = key, n = 0, value = 0, seconds = 0, names = {}, special = string.sub(key, 1, 1) == "~" }
        byKey[key] = row
      end
      row.n = row.n + t.n
      row.value = row.value + t.value
      if entry.total > 0 then
        row.seconds = row.seconds + seconds * t.n / entry.total
      end
      for name, count in pairs(t.names) do
        row.names[name] = (row.names[name] or 0) + count
      end
    end
  end
  local pct = wholeSum > 0 and math.floor(assignedSum / wholeSum * 100 + 0.5) or nil -- ohne Wert keine Prozentangabe (Gutachten B2)
  local list = {}
  for _, row in pairs(byKey) do
    row.seconds = math.floor(row.seconds)
    row.enough = row.n >= Farm.TYPE_MIN
    row.perHour = row.seconds >= 60 and math.floor(row.value / row.seconds * 3600) or nil
    row.perKill = row.n > 0 and math.floor(row.value / row.n) or nil
    row.pct = pct
    local names = {}
    for name, count in pairs(row.names) do
      names[#names + 1] = { name = name, n = count }
    end
    table.sort(names, function(a, b)
      if a.n ~= b.n then
        return a.n > b.n
      end
      return a.name < b.name
    end)
    row.names = names
    list[#list + 1] = row
  end
  local function group(r)
    if r.special then
      return 3
    end
    return (r.enough and r.perHour ~= nil) and 1 or 2
  end
  table.sort(list, function(a, b)
    local ga, gb = group(a), group(b)
    if ga ~= gb then
      return ga < gb
    end
    local aOk, bOk = a.enough and a.perHour ~= nil, b.enough and b.perHour ~= nil
    if aOk ~= bOk then
      return aOk
    end
    if aOk and a.perHour ~= b.perHour then
      return a.perHour > b.perHour
    end
    if not aOk and a.n ~= b.n then
      return a.n > b.n
    end
    return a.key < b.key
  end)
  return list
end

---------------------------------------------------------------------------
-- Farmplätze auswerten (0.16.0)
---------------------------------------------------------------------------

-- Ab so vielen Sekunden Daten gilt ein Platz als "genug Daten" (15 Minuten); ab so vielen Proben gibt es ein Wort zur Konkurrenz
Farm.SPOT_MIN_SECONDS = 900
Farm.COMP_MIN_PROBES = 6
local COMP_MANY = 0.4 -- Annahme (im Spiel prüfen): ab 40 Prozent der Proben mit Fremden heißt "viel Konkurrenz"
local DENSE_KPH, MEDIUM_KPH = 240, 100 -- Annahme (im Spiel prüfen): Gegner pro Stunde, ab denen es "dicht" (240) oder "mittel" (100) heißt
local IDLE_TIP = 0.4
local TIP_AFTER, TIP_REPEAT, TIP_SHOW, TIP_CHECK, TIP_GAP = 600, 900, 90, 30, 300 -- TIP_GAP: zwischen zwei beliebigen Tipps mindestens 5 Minuten
Farm.TIP_AFTER, Farm.TIP_REPEAT, Farm.TIP_SHOW = TIP_AFTER, TIP_REPEAT, TIP_SHOW

-- Wert je Platz einer Sitzung: Beute (Menge je Platz mal heutiger Preis, ohne Ignoriertes, brutto) plus aufgehobene Münzen. Was keinen Platz trägt
-- (Beute vor dem ersten Platz, "Sonstiges"), steht unter unknown. Verkäufe beim Händler zählen nicht: der Wert entsteht dort, wo die Beute fällt.
-- Je Sitzung bis zur nächsten Änderung gemerkt (Farm.rev).
local spotValueCache = setmetatable({}, { __mode = "k" })

local function spotValues(s)
  local cached = spotValueCache[s]
  if cached and cached.rev == Farm.rev then
    return cached
  end
  local skip = ignored()
  local value, unknown = {}, 0
  for id, entry in pairs(s.loot or {}) do
    if not skip[id] then
      local unit = unitOf(entry, id)
      local named = 0
      for no, n in pairs(type(entry.spots) == "table" and entry.spots or {}) do
        value[no] = (value[no] or 0) + (tonumber(n) or 0) * unit
        named = named + (tonumber(n) or 0)
      end
      unknown = unknown + math.max(0, (entry.count or 0) - named) * unit
    end
  end
  local _, otherValue = otherTotals(s.other, skip)
  unknown = unknown + otherValue
  local coinsNamed = 0
  for no, spot in ipairs(type(s.spots) == "table" and s.spots or {}) do
    local coins = tonumber(spot.coins) or 0
    value[no] = (value[no] or 0) + coins
    coinsNamed = coinsNamed + coins
  end
  unknown = unknown + math.max(0, (s.coins or 0) - coinsNamed)
  cached = { rev = Farm.rev, value = value, unknown = unknown }
  spotValueCache[s] = cached
  return cached
end

-- Die Plätze einer Sitzung als Liste { key, name, seconds, value, kills, haveKills, items, idle, visits, probes, withOthers, maxOthers, tapped, tod, types,
-- other }. Alte Sitzungen ohne Plätze rechnen mit ihren Gebieten (ohne Gegner, Leerlauf und Konkurrenz).
function Farm.sessionSpots(s, at)
  local out = {}
  local spots = type(s.spots) == "table" and s.spots or nil
  if spots and #spots > 0 then
    local values = spotValues(s)
    for no, spot in ipairs(spots) do
      local secs = tonumber(spot.secs) or 0
      if s.state == "running" and s.pcur == no and s.pmark then
        secs = secs + math.max(0, (at or now()) - s.pmark)
      end
      local value = math.floor(values.value[no] or 0)
      -- Tagesabschnitte (M2): der Wert je Abschnitt ist der heutige Platzwert, nach Zeit verteilt: so wirken Ignorierliste, eigene Preise und
      -- "Preise neu berechnen" auch auf "Beste Zeiten"
      local tod, todSecs = nil, 0
      do
        tod = {}
        for slot, b in pairs(type(spot.tod) == "table" and spot.tod or {}) do
          if type(slot) == "number" and type(b) == "table" then
            tod[slot] = { s = tonumber(b.s) or 0, k = tonumber(b.k) or 0, v = 0 }
          end
        end
        -- der laufende Abschnitt des laufenden Platzes ist noch nicht gebucht: er zählt zum Abschnitt von jetzt
        if s.state == "running" and s.pcur == no and s.pmark and (at or now()) > s.pmark then
          local slot = todSlot(at or now())
          if slot then
            tod[slot] = tod[slot] or { s = 0, k = 0, v = 0 }
            tod[slot].s = tod[slot].s + ((at or now()) - s.pmark)
          end
        end
        for _, b in pairs(tod) do
          todSecs = todSecs + b.s
        end
        if todSecs <= 0 and value > 0 then
          -- noch keine Zeit gebucht (gerade erst begonnen): der ganze Wert gehört zum Abschnitt von jetzt
          local slot = todSlot(at or now())
          if slot then
            tod[slot] = { s = 0, k = 0, v = value }
          end
        end
        for _, b in pairs(tod) do
          if todSecs > 0 then
            b.v = value * b.s / todSecs
          end
        end
      end
      out[#out + 1] = {
        key = spot.k, name = Farm.spotName(spot), seconds = secs, value = value, kills = tonumber(spot.kills) or 0, haveKills = true,
        items = tonumber(spot.items) or 0, corpseItems = tonumber(spot.corpseItems) or tonumber(spot.items) or 0, idle = math.min(tonumber(spot.idle) or 0, secs), visits = tonumber(spot.vis) or 0, probes = tonumber(spot.probes) or 0,
        withOthers = tonumber(spot.withOthers) or 0, maxOthers = tonumber(spot.maxOthers) or 0, tapped = tonumber(spot.tapped) or 0,
        tod = tod, types = type(spot.types) == "table" and spot.types or nil, other = spot.k == OTHER_SPOT,
        map = tonumber(spot.map), mx = tonumber(spot.mx), my = tonumber(spot.my), mn = tonumber(spot.mn) or 0, -- 0.17.0: Position für "Auf Karte zeigen"
      }
    end
    return out
  end
  -- 0.16.2: auch hier zählt nur Beute (brutto, zum Sitzungspreis) und Münzen, ohne Händlerverkäufe und Ausgaben (wie bei den Plätzen)
  local gross = grossZoneValues(s)
  for _, zone in ipairs(Farm.zones(s, at)) do
    if not zone.unknown and zone.name then
      zone.value = gross[zone.name] or 0
      out[#out + 1] = {
        key = zone.name .. "|~zone", name = zone.name, seconds = zone.seconds or 0, value = zone.value or 0, kills = 0, haveKills = false, items = 0, idle = 0,
        visits = 1, probes = 0, withOthers = 0, maxOthers = 0, tapped = 0, legacy = true, -- ältere Sitzungen: nur das Gebiet, eigene Zeile
      }
    end
  end
  return out
end

-- Wie viele Sitzungen haben weder Plätze noch Gebiete (sehr alte Sitzungen ohne Ortsdaten)? Sie fehlen bei "Deine Farmplätze"; die Seite sagt es in einer Zeile.
local withoutCache -- { rev, n }
function Farm.sessionsWithoutPlace()
  if withoutCache and withoutCache.rev == Farm.rev then
    return withoutCache.n
  end
  local n = 0
  for _, s in ipairs(Farm.list()) do
    if s.state == "ended" and #Farm.sessionSpots(s) == 0 then -- die laufende Sitzung zählt nicht mit
      n = n + 1
    end
  end
  withoutCache = { rev = Farm.rev, n = n }
  return n
end

-- Wie viel Konkurrenz? "alone" (nie Fremde), "few", "many", oder nil (zu wenig Proben oder keine Schnittstelle: unbekannt)
function Farm.compLevel(row)
  if (row.probes or 0) < Farm.COMP_MIN_PROBES then
    return nil
  end
  if (row.withOthers or 0) == 0 then
    return "alone"
  end
  if row.withOthers / row.probes >= COMP_MANY then
    return "many"
  end
  return "few"
end

-- Wie dicht stehen die Gegner? "dense", "medium", "thin" (aus Leichen pro Stunde), oder nil ohne Daten
function Farm.densityLevel(row)
  local kph = row.killsPerHour
  if not kph then
    return nil
  end
  if kph >= DENSE_KPH then
    return "dense"
  elseif kph >= MEDIUM_KPH then
    return "medium"
  end
  return "thin"
end

local spotRankCache -- { rev, bucket, list }

-- Die Güte aller Plätze über alle Sitzungen dieses Charakters: Liste { key, name, seconds, value, perHour, kills, killsPerHour, perKill, items, idleShare,
-- visits, probes, withOthers, maxOthers, tapped, comp, density, enough, other, tod, types, sessions }. Reihenfolge: Plätze mit genug Daten
-- (ab Farm.SPOT_MIN_SECONDS) nach Gold pro Stunde, dann die mit zu wenig Daten nach Zeit, zuletzt "Sonstige Orte". Bis zur nächsten Änderung
-- (Farm.rev) und höchstens 30 Sekunden gemerkt (die Proben ändern Farm.rev nicht).
function Farm.spotRanking(at)
  at = at or now()
  local bucket = math.floor(at / 30)
  if spotRankCache and spotRankCache.rev == Farm.rev and spotRankCache.bucket == bucket then
    return spotRankCache.list
  end
  local byKey, order = {}, {}
  for _, s in ipairs(Farm.list()) do
    for _, r in ipairs(Farm.sessionSpots(s, at)) do
      local row = byKey[r.key]
      if not row then
        row = {
          key = r.key, name = r.name, seconds = 0, value = 0, kills = 0, killSeconds = 0, items = 0, corpseItems = 0, idle = 0, visits = 0, probes = 0, withOthers = 0, maxOthers = 0,
          tapped = 0, tod = {}, types = {}, sessions = 0, other = r.other == true, legacy = r.legacy == true,
        }
        byKey[r.key] = row
        order[#order + 1] = row
      end
      row.sessions = row.sessions + 1
      -- 0.17.0: Position des Platzes (gewichtet nach der Zahl der Lesungen; bei verschiedenen Karten gewinnt die mit mehr Lesungen)
      if r.map and r.mx and r.my and (r.mn or 0) > 0 then
        if row.map == nil or (row.map ~= r.map and r.mn > (row.mn or 0)) then
          row.map, row.mx, row.my, row.mn = r.map, r.mx, r.my, r.mn
        elseif row.map == r.map then
          local total = (row.mn or 0) + r.mn
          row.mx = (row.mx * row.mn + r.mx * r.mn) / total
          row.my = (row.my * row.mn + r.my * r.mn) / total
          row.mn = total
        end
      end
      row.seconds = row.seconds + r.seconds
      row.value = row.value + r.value
      row.visits = row.visits + r.visits
      row.items = row.items + r.items
      row.corpseItems = row.corpseItems + (r.corpseItems or r.items)
      if r.haveKills then
        row.kills = row.kills + r.kills
        row.killSeconds = row.killSeconds + r.seconds
        row.idle = row.idle + r.idle
      end
      row.probes = row.probes + r.probes
      row.withOthers = row.withOthers + r.withOthers
      row.maxOthers = math.max(row.maxOthers, r.maxOthers)
      row.tapped = row.tapped + r.tapped
      for slot, b in pairs(r.tod or {}) do
        if type(slot) == "number" and type(b) == "table" then
          local into = row.tod[slot]
          if not into then
            into = { s = 0, k = 0, v = 0 }
            row.tod[slot] = into
          end
          into.s = into.s + (tonumber(b.s) or 0)
          into.k = into.k + (tonumber(b.k) or 0)
          into.v = into.v + (tonumber(b.v) or 0)
        end
      end
      for key, n in pairs(r.types or {}) do
        if type(key) == "string" then
          row.types[key] = (row.types[key] or 0) + (tonumber(n) or 0)
        end
      end
    end
  end
  for _, row in ipairs(order) do
    row.seconds = math.floor(row.seconds)
    row.perHour = row.seconds >= 60 and math.floor(row.value / row.seconds * 3600) or nil
    row.killsPerHour = (row.killSeconds >= 60 and row.kills > 0) and math.floor(row.kills / row.killSeconds * 3600) or nil
    row.perKill = row.kills > 0 and math.floor(row.value / row.kills) or nil
    row.idleShare = (row.killSeconds > 0 and row.kills >= 5) and math.min(1, row.idle / row.killSeconds) or nil
    -- Leichen aus dem Kampf fehlen (openLoot liest dort nichts). Liegen deutlich mehr Beutestücke als Leichen am Platz (mehr als 3 je Leiche),
    -- ist die Zahl der Gegner wohl zu klein: dann gilt sie als unbekannt. Annahme, im Spiel prüfen: normale Leichen bringen höchstens 3 Beutestücke.
    row.killsDoubt = row.kills > 0 and row.corpseItems > row.kills * 3 or false
    if row.killsDoubt then
      row.killsPerHour, row.idleShare, row.perKill = nil, nil, nil
    end
    row.comp = Farm.compLevel(row)
    row.density = Farm.densityLevel(row) -- (nach killsDoubt: ohne Zahl kein Wort)
    row.enough = row.seconds >= Farm.SPOT_MIN_SECONDS
    local top = {}
    for key, n in pairs(row.types) do
      top[#top + 1] = { key = key, n = n }
    end
    table.sort(top, function(a, b)
      if a.n ~= b.n then
        return a.n > b.n
      end
      return a.key < b.key
    end)
    row.topTypes = top
  end
  local function group(r)
    if r.other then
      return 3
    end
    return (r.enough and r.perHour ~= nil) and 1 or 2
  end
  table.sort(order, function(a, b)
    local ga, gb = group(a), group(b)
    if ga ~= gb then
      return ga < gb
    end
    if ga == 1 and a.perHour ~= b.perHour then
      return a.perHour > b.perHour
    end
    if ga ~= 1 and a.seconds ~= b.seconds then
      return a.seconds > b.seconds
    end
    return a.key < b.key
  end)
  spotRankCache = { rev = Farm.rev, bucket = bucket, list = order }
  return order
end

-- Die vier Tagesabschnitte (Nacht, Vormittag, Nachmittag, Abend) aus den Plätzen aller Sitzungen: Liste { period, seconds, value, kills, perHour, enough,
-- weekday = { seconds, value, perHour }, weekend = { ... } }. Der Wert je Abschnitt wird anteilig aus dem heutigen Platzwert gerechnet (nach Zeit verteilt,
-- siehe Farm.sessionSpots): Ignorierliste, eigene Preise und "Preise neu berechnen" wirken also auch hier.
function Farm.timeSlots(at)
  local sums = {}
  for slot = 1, 8 do
    sums[slot] = { s = 0, k = 0, v = 0 }
  end
  for _, row in ipairs(Farm.spotRanking(at)) do
    for slot, b in pairs(row.tod) do
      if sums[slot] then
        sums[slot].s = sums[slot].s + b.s
        sums[slot].k = sums[slot].k + b.k
        sums[slot].v = sums[slot].v + b.v
      end
    end
  end
  local function part(slots)
    local secs, value, kills = 0, 0, 0
    for _, slot in ipairs(slots) do
      secs, value, kills = secs + sums[slot].s, value + sums[slot].v, kills + sums[slot].k
    end
    return { seconds = math.floor(secs), value = value, kills = kills, perHour = secs >= 60 and math.floor(value / secs * 3600) or nil }
  end
  local out = {}
  for period = 1, 4 do
    local both = part({ period, period + 4 })
    both.period = period
    both.weekday = part({ period })
    both.weekend = part({ period + 4 })
    both.enough = both.seconds >= Farm.SPOT_MIN_SECONDS
    out[period] = both
  end
  return out
end

-- Geplünderte Gegner einer Sitzung (ohne Truhen, Erz und Kräuter); bei Sitzungen ohne Typen die Zähler der Plätze. Zweiter Wert: ist die Zahl bekannt?
-- Sitzungen vor 0.12.2 (weder Typen noch Plätze) kennen keine Leichen: "unbekannt" statt 0. Gezählt werden nur Gegner, die außerhalb des Kampfes
-- geplündert werden (Annahme, im Spiel prüfen: openLoot liest im Kampf nichts).
function Farm.sessionKills(s)
  local n = 0
  local known = type(s.types) == "table" or type(s.spots) == "table"
  for key, t in pairs(type(s.types) == "table" and s.types or {}) do
    if type(key) == "string" and key ~= TYPE_OBJECT and type(t) == "table" then
      n = n + (tonumber(t.n) or 0)
    end
  end
  if n == 0 then
    for _, spot in ipairs(type(s.spots) == "table" and s.spots or {}) do
      n = n + (tonumber(spot.kills) or 0)
    end
  end
  return n, known
end

-- Heute, die letzten 7 Tage und alles zusammen: { gold, seconds, perHour, kills, items, sessions } je Zeitraum (today, week, all)
function Farm.periodTotals(at)
  at = at or now()
  local day = ns.dayKey(at)
  local function blank()
    return { gold = 0, seconds = 0, kills = 0, items = 0, sessions = 0, killsKnown = false, killsMissing = false }
  end
  local out = { today = blank(), week = blank(), all = blank() }
  for _, s in ipairs(Farm.list()) do
    local st = Farm.stats(s, at)
    local kills, killsKnown = Farm.sessionKills(s)
    local function add(sum)
      sum.killsKnown = sum.killsKnown or killsKnown
      if not killsKnown then
        sum.killsMissing = true -- 0.16.1: eine Sitzung ohne Gegnerzahl (vor 0.12.2) ist dabei
      end
      sum.gold = sum.gold + st.total
      sum.seconds = sum.seconds + st.seconds
      sum.kills = sum.kills + kills
      sum.items = sum.items + (st.itemCount or 0)
      sum.sessions = sum.sessions + 1
    end
    add(out.all)
    if (s.started or 0) >= at - 7 * 86400 then
      add(out.week)
    end
    if s.day == day then
      add(out.today)
    end
  end
  for _, sum in pairs(out) do
    sum.seconds = math.floor(sum.seconds)
    sum.perHour = sum.seconds >= 60 and math.floor(sum.gold / sum.seconds * 3600) or nil
  end
  return out
end

---------------------------------------------------------------------------
-- Probe (Konkurrenz) und Live-Tipps (0.16.0)
---------------------------------------------------------------------------

local MAX_TAP_SEEN = 300

-- Alle PROBE_SECONDS Sekunden, solange die Sitzung läuft und kein Kampf ist: wo bin ich (Farmplatz), wie viele Fremde sind in der Nähe, wie viele
-- Gegner sind schon vergeben, und vielleicht ein Tipp. Im Kampf liest sie nichts. Fehlt eine Schnittstelle oder ist ein Wert geheim, bleibt
-- die Probe aus ("unbekannt"), es gibt keinen Fehler. Es werden nur Zähler gespeichert, nie Namen und nie GUIDs (die der Gegner stehen nur im Speicher).
function Farm.probe()
  local s = Farm.current()
  if not s or s.state ~= "running" or ns.inCombat() then
    return
  end
  if ns.FarmSupplies then
    ns.safe("farm:supplies", ns.FarmSupplies.sample, s)
  end
  Farm.spotNow()
  local spot = currentSpot(s)
  if not spot then
    return
  end
  local count = Compat.nearbyStrangers()
  if count then
    spot.probes = (spot.probes or 0) + 1
    if count > 0 then
      spot.withOthers = (spot.withOthers or 0) + 1
      if count > (spot.maxOthers or 0) then
        spot.maxOthers = count
      end
    end
  end
  for _, unit in ipairs({ "target", "mouseover" }) do
    local tapped, guid = Compat.unitTapped(unit)
    if tapped and guid then
      local seen = Farm.tapSeen[s.id]
      if not seen then
        seen = { n = 0 }
        Farm.tapSeen[s.id] = seen
      end
      if not seen[guid] and seen.n < MAX_TAP_SEEN then
        seen[guid] = true
        seen.n = seen.n + 1
        spot.tapped = (spot.tapped or 0) + 1
      end
    end
  end
  Farm.evalTips(s)
end

-- Tipps beim Farmen: an (Standard) oder aus
function Farm.tipsOn()
  return Farm.settings().tips ~= false
end

-- Gold pro Stunde aller anderen Sitzungen, gleiche Messgröße wie am aktuellen Platz: Summe der Platzwerte durch Summe der Platz-Sekunden
-- (nil, wenn zusammen unter 30 Minuten)
local function othersAverage(s, at)
  local seconds, value = 0, 0
  for _, other in ipairs(Farm.list()) do
    if other.id ~= s.id then
      for _, r in ipairs(Farm.sessionSpots(other, at)) do
        seconds, value = seconds + r.seconds, value + r.value
      end
    end
  end
  if seconds >= 1800 then
    return math.floor(value / seconds * 3600)
  end
  return nil
end

-- Welcher Tipp passt jetzt? Liefert Schlüssel und Text, oder nil. Reihenfolge: Taschen voll, viel Konkurrenz, schlechter als der Schnitt, viel Warten,
-- neuer Bestwert. Jeder Tipp höchstens einmal je TIP_REPEAT Sekunden (gemerkt in der Sitzung: s.tipAt).
local function tipChoice(s, spot, at)
  local function due(key)
    local last = type(s.tipAt) == "table" and s.tipAt[key] or nil
    return not last or at - last >= TIP_REPEAT
  end
  local mine
  for _, r in ipairs(Farm.sessionSpots(s, at)) do
    if r.key == spot.k then
      mine = r
    end
  end
  local rate = (mine and mine.seconds >= TIP_AFTER) and math.floor(mine.value / mine.seconds * 3600) or nil
  if due("bags") then
    local free = Compat.freeBagSlots()
    if free and free <= 3 then
      return "bags", string.format(L.farmTipBags, free)
    end
  end
  if due("crowd") and (spot.probes or 0) >= 12 and (spot.withOthers or 0) / spot.probes >= COMP_MANY then
    for _, row in ipairs(Farm.spotRanking(at)) do
      if row.key ~= spot.k and not row.other and row.enough and row.perHour and (row.comp == "alone" or row.comp == "few") and row.perHour > (rate or 0) then
        return "crowd", string.format(L.farmTipCrowd, row.name)
      end
    end
  end
  if due("worse") and rate then
    local avg = othersAverage(s, at)
    if avg and avg > 0 and rate < avg * 0.7 then
      return "worse", string.format(L.farmTipWorse, Farm.shortMoney(rate), Farm.shortMoney(avg))
    end
  end
  if due("idle") and mine and mine.kills >= 5 and mine.seconds >= TIP_AFTER then
    local share = mine.idle / mine.seconds
    if share >= IDLE_TIP then
      return "idle", string.format(L.farmTipIdle, math.floor(math.min(1, share) * 100 + 0.5))
    end
  end
  -- "Neuer Bestwert" höchstens einmal je Sitzung und Platz (nie wiederholt)
  local bestKey = "best|" .. tostring(spot.k)
  if rate and not (type(s.tipAt) == "table" and s.tipAt[bestKey]) then
    local best
    for _, other in ipairs(Farm.list()) do
      if other.id ~= s.id then
        for _, r in ipairs(Farm.sessionSpots(other, at)) do
          if r.key == spot.k and r.seconds >= TIP_AFTER then
            local o = math.floor(r.value / r.seconds * 3600)
            if not best or o > best then
              best = o
            end
          end
        end
      end
    end
    if best and best > 0 and rate > best * 1.05 then
      return bestKey, string.format(L.farmTipBest, Farm.shortMoney(rate))
    end
  end
  return nil
end

-- Prüft (höchstens alle TIP_CHECK Sekunden, nie im Kampf, nur mit Haken "Tipps beim Farmen"), ob ein Tipp zu zeigen ist. Höchstens einer zugleich,
-- frühestens TIP_AFTER Sekunden nach dem Betreten des Platzes.
function Farm.evalTips(s)
  if not Farm.tipsOn() or ns.inCombat() then
    return
  end
  local at = now()
  if Farm.tip and Farm.tip.sid == s.id and at - Farm.tip.at < TIP_SHOW then
    return
  end
  if Farm.tipCheck and at - Farm.tipCheck < TIP_CHECK then
    return
  end
  if type(s.tipLast) == "number" and at - s.tipLast < TIP_GAP then
    return
  end
  Farm.tipCheck = at
  local spot = currentSpot(s)
  if not spot or not s.pvisit or at - s.pvisit < TIP_AFTER then
    return
  end
  local key, text = tipChoice(s, spot, at)
  if not key then
    return
  end
  s.tipAt = type(s.tipAt) == "table" and s.tipAt or {}
  s.tipAt[key] = at
  s.tipLast = at
  Farm.tip = { sid = s.id, key = key, text = text, at = at }
  ns.schedule("farmTipEnd", TIP_SHOW + 1, Farm.changed)
  Farm.changed()
end

-- Der Tipp, der gerade zu sehen ist (Text), oder nil. Nur für die laufende Sitzung und nur mit dem Haken in den Einstellungen.
function Farm.activeTip()
  local t = Farm.tip
  if type(t) ~= "table" then
    return nil
  end
  local s = Farm.current()
  if not s or s.id ~= t.sid or s.state ~= "running" or not Farm.tipsOn() then
    return nil
  end
  if now() - t.at >= TIP_SHOW then
    Farm.tip = nil
    return nil
  end
  return t.text
end

-- Alle Sitzungen zusammen (Dauer, Münzen, Verkäufe, Beute nach Gegenstand zusammengelegt)
function Farm.statsAll()
  local sessions = Farm.list()
  if not allCache or allCache.rev ~= Farm.rev then
    local sum = { acc = 0, state = "ended", coins = 0, vendor = 0, spent = 0, loot = {}, unread = 0 }
    for _, s in ipairs(sessions) do
      sum.coins = sum.coins + (s.coins or 0)
      sum.vendor = sum.vendor + (s.vendor or 0)
      sum.spent = sum.spent + (s.spent or 0)
      sum.unread = sum.unread + (s.unread or 0)
      for id, entry in pairs(s.loot or {}) do
        local into = sum.loot[id]
        if not into then
          into = { id = id, name = entry.name, link = entry.link, icon = entry.icon, quality = entry.quality, unit = entry.unit, src = entry.src, count = 0, sold = 0 }
          sum.loot[id] = into
        end
        into.count = into.count + (entry.count or 0)
        into.sold = into.sold + (entry.sold or 0) + (entry.soldPaid or 0)
        into.soldLater = (into.soldLater or 0) + (entry.soldLater or 0)
        into.pending = into.pending or entry.pending
        if entry.unit and (not into.unit or into.unit == 0) then
          into.unit, into.src = entry.unit, entry.src
        end
      end
      if s.other then
        mergeOther(sum, s.other)
      end
    end
    allCache = { rev = Farm.rev, sum = sum }
  end
  local sum = allCache.sum
  sum.acc = 0 -- nur die Zeit wird jedes Mal neu gezählt
  for _, s in ipairs(sessions) do
    sum.acc = sum.acc + Farm.seconds(s)
  end
  return Farm.stats(sum), sum
end

-- Der Beutewert (ohne Ignoriertes) aller Sitzungen dieses Charakters mit Beginn an diesem Tag (für Anzeigen und Prüfungen)
function Farm.lootValueOfDay(day)
  local total = 0
  for _, s in ipairs(Farm.list()) do
    if s.day == day then
      total = total + Farm.stats(s).lootValue
    end
  end
  return total
end

-- Beute für Ziele ("Gold farmen" mit Beutewert): Das Ziel merkt sich beim Anlegen (oder beim Einschalten der Option) den Stand der Beute
-- jeder Sitzung (Farm.lootBaseline); gezählt wird, was seitdem dazukam und noch nicht verkauft ist (Farm.lootSince). Es rechnet aus den
-- Sitzungen selbst: "Nicht mitzählen", eigene Preise und gelöschte Sitzungen wirken, Ziel und Reiter zeigen dieselbe Zahl.
-- Verkäufe gehören immer zur Beute derselben Sitzung (reconcileSales); in einer Sitzung, die schon beim Anlegen Beute hatte, stammt das
-- Verkaufte zuerst aus diesem Bestand von vorher, nur der Rest mindert die neue Beute.
-- "Sonstiges" (mehr als 300 verschiedene Gegenstände) merkt sich je Gegenstand die Anzahl (0.9.1), nicht einen festen Wert: so wirken
-- "Nicht mitzählen" und eigene Preise im Stand des Ziels genauso wie im Vergleich.
function Farm.lootBaseline()
  local base = { s = {}, o = {} }
  for _, s in ipairs(Farm.list()) do
    if s.id then
      local items = {}
      for id, entry in pairs(s.loot or {}) do
        items[id] = { entry.count or 0, soldTotal(entry) + (entry.gone or 0) } -- 0.11.1: auch was ins Auktionshaus oder in den Handel ging
      end
      base.s[s.id] = items
      local others = {}
      for id, entry in pairs(s.other and s.other.ids or {}) do
        others[id] = entry.n or 0
      end
      base.o[s.id] = { ids = others, rest = s.other and s.other.restValue or 0 }
    end
  end
  return base
end

function Farm.lootSince(base)
  base = type(base) == "table" and base or {}
  local baseSessions = type(base.s) == "table" and base.s or {}
  local baseOther = type(base.o) == "table" and base.o or {}
  local skip = ignored()
  local value = 0
  for _, s in ipairs(Farm.list()) do
    local baseItems = baseSessions[s.id] or {}
    for id, entry in pairs(s.loot or {}) do
      if not skip[id] then
        local b = baseItems[id]
        local baseCount, baseSold = b and b[1] or 0, b and b[2] or 0
        local fresh = math.max(0, (entry.count or 0) - baseCount)
        -- 0.9.2: Innerhalb einer Sitzung gilt Verkauftes zuerst als frische Beute (von nach dem Anlegen des Ziels): so ist Ziel = Erlös + noch
        -- vorhandene frische Beute, nie doppelt. Verkauft wird sold (lief die Sitzung) und soldLater (lief sie nicht).
        local soldFresh = math.min(fresh, math.max(0, soldTotal(entry) + (entry.gone or 0) - baseSold))
        value = value + math.max(0, fresh - soldFresh) * (unitOf(entry, id))
      end
    end
    local b = baseOther[s.id]
    if type(b) == "table" then
      -- Stand je Gegenstand (ab 0.9.1): neue Stücke zum heutigen Preis, ohne Ignoriertes
      local baseIds = type(b.ids) == "table" and b.ids or {}
      local o = s.other
      for id, entry in pairs(o and o.ids or {}) do
        if not skip[id] then
          value = value + math.max(0, (entry.n or 0) - (baseIds[id] or 0)) * (unitOf(entry, id))
        end
      end
      value = value + math.max(0, (o and o.restValue or 0) - (b.rest or 0))
    else
      -- Alter Stand (0.9.0): ein fester Wert
      local _, otherValue = otherTotals(s.other, skip)
      value = value + math.max(0, otherValue - (type(b) == "number" and b or 0))
    end
  end
  return value
end

---------------------------------------------------------------------------
-- Ignorierliste und eigene Preise (gelten für alle Sitzungen dieses Kontos)
---------------------------------------------------------------------------

-- Nicht mitzählen. Name und Symbol merkt sich die Liste gleich mit (so steht der Gegenstand später in den Einstellungen mit Namen da).
function Farm.ignore(id, name, icon)
  if type(id) == "number" then
    if name or icon then
      ignored()[id] = { name = name, icon = icon }
    else
      ignored()[id] = true
    end
    Farm.changed()
  end
end

function Farm.unignore(id)
  if ignored()[id] then
    ignored()[id] = nil
    Farm.changed()
  end
end

function Farm.ignoredCount()
  local n = 0
  for _ in pairs(ignored()) do
    n = n + 1
  end
  return n
end

function Farm.clearIgnored()
  if ns.db then
    ns.db.farmIgnored = {}
  end
  Farm.changed()
end

-- Name und Symbol eines Gegenstands für die Listen in den Einstellungen: aus den Sitzungen, sonst aus dem Spiel (nie im Kampf)
local function itemInfo(id, saved)
  local name, icon = type(saved) == "table" and saved.name or nil, type(saved) == "table" and saved.icon or nil
  if not (name and icon) then
    for _, s in ipairs(Farm.list()) do
      local entry = s.loot and s.loot[id]
      if entry then
        name, icon = name or entry.name, icon or entry.icon
        break
      end
    end
  end
  if not (name and icon) and not ns.inCombat() then
    local details = Compat.itemDetails(id)
    name = name or (details and details.name)
    icon = icon or (details and details.texture) or Compat.itemIcon(id)
  end
  return name, icon
end

local function byName(a, b)
  if (a.name or "") ~= (b.name or "") then
    return (a.name or "") < (b.name or "")
  end
  return a.id < b.id
end

-- Die Liste der nicht mitgezählten Gegenstände: { id, name, icon }, nach Name
function Farm.ignoredList()
  local out = {}
  for id, saved in pairs(ignored()) do
    local name, icon = itemInfo(id, saved)
    out[#out + 1] = { id = id, name = name or string.format(L.itemN, tostring(id)), icon = icon }
  end
  table.sort(out, byName)
  return out
end

-- Die Liste der eigenen Preise: { id, name, icon, price }, nach Name
function Farm.priceList()
  local out = {}
  for id, price in pairs(prices()) do
    if type(price) == "number" then
      local name, icon = itemInfo(id)
      out[#out + 1] = { id = id, name = name or string.format(L.itemN, tostring(id)), icon = icon, price = price }
    end
  end
  table.sort(out, byName)
  return out
end

-- Eigener Preis je Stück in Kupfer; 0 ist ein gültiger Preis (der Gegenstand zählt nichts), nil entfernt ihn (0.11.1)
function Farm.setOwnPrice(id, copper)
  if type(id) ~= "number" then
    return
  end
  if type(copper) == "number" and copper >= 0 then
    prices()[id] = math.floor(copper)
  else
    prices()[id] = nil
  end
  Farm.changed()
  if ns.Treasures then
    ns.Treasures.invalidate() -- 0.16.2: "Wertvolles" (Reiter Schätze) rechnet mit demselben Preis
  end
end

function Farm.ownPrice(id)
  local value = prices()[id]
  return type(value) == "number" and value or nil
end

function Farm.ownPriceCount()
  local n = 0
  for _ in pairs(prices()) do
    n = n + 1
  end
  return n
end

function Farm.clearOwnPrices()
  if ns.db then
    ns.db.farmPrices = {}
  end
  Farm.changed()
  if ns.Treasures then
    ns.Treasures.invalidate()
  end
end

-- Eine Zahl mit Komma oder Punkt als Gold lesen (0.11.1). Liefert Kupfer (ganze Zahl) oder nil.
-- "12" = 12 Gold, "12,5" und "12.5" = 12 G 50 S, "1.000" und "1,000" und "1000" = 1000 Gold. Ein Trennzeichen mit genau drei Ziffern danach
-- (und davor etwas) ist ein Tausendertrennzeichen, auch "1.000,5"; sonst ist es das Komma der Nachkommastellen (höchstens vier, mehr werden
-- abgeschnitten). Gerechnet wird mit dem ganzen Teil und den Nachkommastellen getrennt (kein Überlauf bei großen Beträgen).
local function goldToCopper(text)
  if type(text) ~= "string" or text == "" or string.find(text, "[^%d%.,]") or not string.find(text, "%d") then
    return nil
  end
  local whole, fraction = text, ""
  local last = string.find(text, "[%.,][^%.,]*$") -- Stelle des letzten Trennzeichens
  if last then
    local before, after = string.sub(text, 1, last - 1), string.sub(text, last + 1)
    local sep = string.sub(text, last, last)
    local other = (sep == ".") and "," or "."
    if string.find(before, other, 1, true) then
      -- beide Arten: das letzte ist das Komma der Nachkommastellen, das andere trennt Tausender
      whole, fraction = (string.gsub(before, "[%.,]", "")), after
    elseif string.find(before, "[%.,]") then
      -- dasselbe Zeichen mehrmals ("1.000.000"): nur Tausender, jede Gruppe hat drei Ziffern
      if #after ~= 3 then
        return nil
      end
      whole, fraction = (string.gsub(text, "[%.,]", "")), ""
    elseif #after == 3 and #before >= 1 then
      whole, fraction = before .. after, "" -- "1.000": Tausender
    else
      whole, fraction = before, after
    end
  end
  if whole == "" then
    whole = "0"
  end
  if #whole > 9 then
    return nil -- keine 100 Millionen Gold
  end
  fraction = string.sub(fraction .. "0000", 1, 4)
  return tonumber(whole) * 10000.0 + tonumber(fraction)
end

-- Liest einen Preis aus Text: "12" und "12,5" sind Gold (siehe goldToCopper); "12 g 50 s 3 k" (auch G, S, K, c, "12,5g") mit Einheiten, dazu die
-- Kürzel der gewählten Sprache (po/pa/pc, з/с/м ...).
-- "0" ist ein gültiger Preis. Liefert Kupfer oder nil.
-- 0.17.1: das Münzkürzel der gewählten Sprache aus L.moneyGold/Silver/Copper ("%s po" -> "po", "%s з" -> "з"), klein geschrieben; nil, wenn keins da ist.
-- g, s und k/c gelten in jeder Sprache weiter.
local function localCoin(key)
  local letters = string.match(tostring(L[key] or ""), "%%s%s*(.-)%s*$")
  if not letters or letters == "" then
    return nil
  end
  return (string.gsub(string.lower(letters), "%W", "%%%0"))
end

-- Kyrillische Großbuchstaben (zwei Bytes, UTF-8) klein schreiben; string.lower kann nur ASCII
local function cyrillicLower(text)
  text = string.gsub(text, "\208([\144-\159])", function(b)
    return "\208" .. string.char(string.byte(b) + 32)
  end)
  return (string.gsub(text, "\208([\160-\175])", function(b)
    return "\209" .. string.char(string.byte(b) - 32)
  end))
end

local function firstMatch(text, template, units)
  for index, unit in ipairs(units) do
    local found = string.match(text, string.format(template, unit))
    if found then
      return found, index
    end
  end
  return nil
end

function Farm.parsePrice(text)
  if type(text) ~= "string" then
    return nil
  end
  local lower = cyrillicLower(string.lower(text))
  local gold, silver, copper = localCoin("moneyGold"), localCoin("moneySilver"), localCoin("moneyCopper")
  local goldText, goldAt = firstMatch(lower, "([%%d%%.,]+)%%s*%s", { "g", gold })
  local silverText, silverAt = firstMatch(lower, "(%%d+)%%s*%s", { "s", silver })
  local copperText, copperAt = firstMatch(lower, "(%%d+)%%s*%s", { "[kc]", copper })
  local value
  if goldText or silverText or copperText then
    -- Alphabete nicht mischen: kyrillische Einheiten neben g/s/k/c (zum Beispiel ein lateinisches c statt des kyrillischen с) sind kein Preis
    local latin = goldAt == 1 or silverAt == 1 or copperAt == 1
    if latin and string.find(lower, "[\208\209]") then
      return nil
    end
    -- Bleibt nach den erkannten Einheiten ein Buchstabe übrig, ist es kein Preis (statt ihn teilweise zu lesen)
    local rest = string.gsub(lower, "[%d%.,%s]", "")
    for _, unit in ipairs({ gold or "", silver or "", copper or "", "g", "s", "k", "c" }) do
      if unit ~= "" then
        rest = string.gsub(rest, unit, "")
      end
    end
    if rest ~= "" then
      return nil
    end
    local goldCopper = goldText and goldToCopper(goldText) or 0
    if not goldCopper then
      return nil
    end
    value = goldCopper + (tonumber(silverText) or 0) * 100.0 + (tonumber(copperText) or 0)
  else
    value = goldToCopper((string.gsub(lower, "%s", "")))
  end
  if not value or value > 99999999999999 then
    return nil
  end
  return math.floor(value + 0.5)
end

---------------------------------------------------------------------------
-- Uhrzeit-Texte
---------------------------------------------------------------------------

-- Geldbetrag kurz für Summen und Raten: ab 100 Gold nur Gold, ab 1 Gold auf Silber genau, darunter genau (Kupfer ist bei "pro Stunde" Rauschen)
function Farm.shortMoney(copper)
  copper = math.floor(tonumber(copper) or 0)
  if copper < 0 then
    return "-" .. Farm.shortMoney(-copper) -- ein Minus (mit "Ausgaben abziehen") steht da, statt als 0 zu erscheinen
  end
  if copper >= 1000000 then
    return ns.formatMoney(math.floor(copper / 10000) * 10000)
  elseif copper >= 10000 then
    return ns.formatMoney(math.floor(copper / 100) * 100)
  end
  return ns.formatMoney(copper)
end

-- Preis in allen drei Münzen für das Eingabefeld ("12 G 50 S 3 K" / "12g 50s 3c"); Farm.parsePrice liest ihn wieder
function Farm.priceText(copper)
  copper = math.max(0, math.floor(tonumber(copper) or 0))
  return string.format(L.farmPriceFmt, math.floor(copper / 10000), math.floor((copper % 10000) / 100), copper % 100)
end

-- "1 h 32 min" oder "12 min" oder "unter 1 min"
function Farm.durationText(seconds)
  local minutes = math.floor((tonumber(seconds) or 0) / 60)
  if minutes < 1 then
    return L.farmUnderMinute
  elseif minutes < 60 then
    return string.format(L.farmDurMin, minutes)
  end
  return string.format(L.farmDurHM, math.floor(minutes / 60), minutes % 60)
end

-- "1:32" (Stunden:Minuten ab einer Stunde) oder "12:05" (Minuten:Sekunden) für das kleine Fenster
function Farm.clockHMS(seconds)
  seconds = math.max(0, math.floor(tonumber(seconds) or 0))
  return string.format("%d:%02d:%02d", math.floor(seconds / 3600), math.floor((seconds % 3600) / 60), seconds % 60)
end

function Farm.clockText(seconds)
  seconds = math.max(0, math.floor(tonumber(seconds) or 0))
  if seconds >= 3600 then
    return string.format("%d:%02d", math.floor(seconds / 3600), math.floor((seconds % 3600) / 60))
  end
  return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

---------------------------------------------------------------------------
-- Ereignisse und Haken
---------------------------------------------------------------------------

local handlers = {}

function handlers.CHAT_MSG_LOOT(text)
  onLootMessage(text)
end

-- 0.12.2 (Gegnertypen): Beutefenster auf und zu. Annahme, im Spiel prüfen: beide Ereignisse gibt es in Forever wie in Retail.
function handlers.LOOT_OPENED()
  Farm.openLoot()
end

function handlers.LOOT_CLOSED()
  Farm.closeLoot()
end

-- Handelsfenster und Auktionshaus: nur Merker, damit Handel und Käufe nicht als Beute zählen (es wird nichts gelesen).
-- Annahme, im Spiel prüfen: diese vier Ereignisse gibt es in Forever (Anmeldung mit pcall; fehlt eins, bleibt der Merker aus).
-- Beim Schließen wird sofort verglichen und eine Sekunde später noch einmal (die Taschen sind vielleicht noch nicht aktuell); dann fällt der Merker weg.
local function exitClosed()
  Farm.reconcileExits()
  ns.schedule("farmExit", 1, function()
    Farm.reconcileExits()
    if not (tradeOpen or auctionOpen) then
      Farm.exitSnap = nil
    end
  end)
end

function handlers.TRADE_SHOW()
  tradeOpen = true
  takeExitSnapshot()
  Farm.refreshLock()
end

function handlers.TRADE_CLOSED()
  tradeOpen = false
  exitClosed()
  Farm.refreshLock()
end

function handlers.AUCTION_HOUSE_SHOW()
  auctionOpen = true
  takeExitSnapshot()
  Farm.refreshLock()
end

function handlers.AUCTION_HOUSE_CLOSED()
  auctionOpen = false
  exitClosed()
  Farm.refreshLock()
end

-- Gebietswechsel (0.9.2): im Kampf erst danach lesen
function handlers.ZONE_CHANGED_NEW_AREA()
  if ns.inCombat() then
    ns.afterCombat(Farm.zoneNow)
  else
    Farm.zoneNow()
  end
end

function handlers.PLAYER_LOGOUT()
  local f = store()
  if f then
    f.lastSeen = now()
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
  Farm.frame = frame
  frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then
      ns.safe("farm:" .. event, handler, ...)
    end
  end)
  for event in pairs(handlers) do
    pcall(frame.RegisterEvent, frame, event)
  end
end

startEvents()

-- Instanz-Erkennung (Einstellung "Sitzung startet von selbst", Standard aus): betreten startet oder setzt fort, verlassen pausiert.
-- Nur Sitzungen, die diese Erkennung selbst gestartet oder fortgesetzt hat, pausiert sie wieder.
function Farm.checkInstance()
  if ns.inCombat() then
    ns.afterCombat(Farm.checkInstance)
    return
  end
  if not Farm.settings().auto then
    return
  end
  local inside, kind = Compat.inInstance()
  if inside == nil then
    return
  end
  local dungeon = inside and (kind == "party" or kind == "raid")
  local s = Farm.current()
  if dungeon then
    if not s then
      Farm.start({ auto = true })
    elseif s.state == "paused" and s.autoPaused then
      Farm.resume(true)
    end
  elseif s and s.state == "running" and s.auto then
    Farm.pause("auto")
  end
end

-- Nach dem Einloggen (nicht nach /reload): eine noch laufende Sitzung gilt als pausiert; gezählt wird bis zum letzten Lebenszeichen
function Farm.afterLogin()
  local f = store()
  local s = Farm.current()
  if not f or not s or s.state ~= "running" then
    return
  end
  local upto = (type(f.lastSeen) == "number" and s.seg and f.lastSeen >= s.seg) and f.lastSeen or s.seg or now()
  s.acc = (s.acc or 0) + math.max(0, upto - (s.seg or upto))
  zoneAdd(s, upto)
  s.zmark = nil
  spotAdd(s, upto)
  s.pmark = nil
  s.lk, s.lkSpot = nil, nil
  s.seg = nil
  s.state = "paused"
  s.pausedBy = "logout"
  s.autoPaused = nil
  ns.print(L.farmPausedLogout)
  Farm.changed()
end

ns.addHook("enterWorld", function(start, login)
  -- Nach einem Ladebildschirm ist keins dieser Fenster mehr offen: alle vier Merker (Händler und Briefkasten setzen GoldFarm und Snapshot
  -- selbst zurück) und der Taschen-Merker des Händlers fallen weg, damit nichts hängen bleibt und Beute nie dauerhaft ungezählt bleibt.
  tradeOpen, auctionOpen = false, false
  Farm.snapshot = nil
  Farm.exitSnap = nil
  Farm.mailSnap = nil
  if start and login then
    Farm.afterLogin()
  end
  if start then
    local s = Farm.current()
    if s and s.state == "running" then
      ns.schedule("farmBeat", BEAT_SECONDS, beat)
      ns.schedule("farmProbe", PROBE_SECONDS, probeLoop)
    end
  end
  Farm.checkInstance()
  Farm.refreshLock()
end)

-- Das Händlerfenster meldet GoldFarm (ein eigenes Ereignis weniger): vorher merken, was in den Taschen liegt, hinterher abgleichen
ns.addHook("merchantShow", function()
  takeSnapshot()
  Farm.refreshLock()
end)
ns.addHook("merchantClosed", function()
  Farm.reconcileSales(true)
  Farm.snapshot = nil
  Farm.refreshLock()
end)
ns.addHook("mailUpdated", Farm.refreshLock)
ns.addHook("mailClosed", Farm.refreshLock)
-- 0.12.1: zurückgekommene Auktionen. Gelesen wird kurz nach dem Ereignis (die Taschen und der Briefkasten sind dann aktuell) und nur, wenn der
-- Briefkasten dann noch offen ist. Beim Schließen (Gutachten L1) wird noch einmal gelesen, denn wer den Anhang innerhalb der 0,3 s vor dem
-- Schließen mitnahm, wurde sonst nie gezählt. Annahme, im Spiel prüfen: die Briefkasten-Abfrage (GetInboxNumItems/-HeaderInfo/-Item) antwortet beim
-- Schließen noch mit dem letzten Stand. Antwortet sie mit 0, gilt zwar alles als mitgenommen, gerechnet wird aber nur, wenn die Taschen
-- wirklich gewachsen sind. Danach noch einmal nur die Taschen (sie sind vielleicht noch nicht aktuell), dann fällt der Merker weg. Im Kampf
-- liest Waymark nichts: der Merker bleibt stehen und wird nach dem Kampf nur noch mit den Taschen abgeschlossen (ein Anhang, dessen Verschwinden
-- vor dem Kampf gelesen wurde, wird so noch zugeordnet; was erst im Kampf mitgenommen wurde, bleibt unerkannt).
ns.addHook("mailUpdated", function()
  ns.schedule("farmMail", 0.3, function()
    if ns.Snapshot and ns.Snapshot.state and ns.Snapshot.state.mailOpen then
      Farm.reconcileMail(true)
    end
  end)
end)
local function finishMail(readInbox)
  if not Farm.mailSnap then
    Farm.mailFinishPending = nil
    return
  end
  if ns.inCombat() then
    Farm.mailFinishPending = true
    return
  end
  Farm.mailFinishPending = nil
  if readInbox then
    Farm.reconcileMail(true) -- nur direkt beim Schließen: nach dem Kampf ist der Briefkasten längst zu, dort gelten nur noch die Taschen
  end
  Farm.reconcileMail(false)
  ns.schedule("farmMailEnd", 1, function()
    if ns.inCombat() then
      Farm.mailFinishPending = true
      return
    end
    Farm.reconcileMail(false)
    if not (ns.Snapshot and ns.Snapshot.state and ns.Snapshot.state.mailOpen) then
      Farm.mailSnap = nil
    end
  end)
end
ns.addHook("mailClosed", function()
  finishMail(true)
end)
ns.addHook("combatEnd", function()
  if Farm.mailFinishPending then
    finishMail(false)
  end
end)
ns.addHook("combatEnd", Farm.drain)
ns.addHook("combatEnd", Farm.zoneNow)
ns.addHook("combatEnd", Farm.catchUpSnapshot)
-- Beute-Ziele ("Gold farmen" mit Beutewert) rechnen aus den Sitzungen: bei jeder Änderung neu auswerten lassen
Farm.addListener(function()
  if ns.GoldFarm and ns.GoldFarm.lootChanged then
    ns.GoldFarm.lootChanged()
  end
end)
ns.addHook("itemInfo", Farm.reprice)
ns.addHook("language", Farm.changed)
