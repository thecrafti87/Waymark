local ADDON, ns = ...

-- Farm-Sitzung (0.9.0): misst, wie viel eine Farm-Runde bringt. Eine Sitzung hat eine Stoppuhr (starten, pausieren, fortsetzen,
-- beenden), zählt Münzen und Verkäufe beim Händler (aus Goals/GoldFarm.lua, die Meldestelle GoldFarm.addListener) und die Beute
-- (Chatmeldung CHAT_MSG_LOOT) mit ihrem Wert. Alles liegt je Charakter in WaymarkDB.chars[...].farm und überlebt /reload und Ausloggen.
--
-- Zeit: Zeitstempel (time()), keine Zähler. Eine Sitzung hat acc (Sekunden aus früheren Läufen) und seg (Beginn des laufenden Abschnitts).
-- Ausloggen: Läuft eine Sitzung beim Einloggen noch, gilt sie als pausiert; gezählt wird bis zum letzten Lebenszeichen (lastSeen).
-- Kampf: Im Kampf liest Waymark nichts. Beutemeldungen im Kampf werden nur als Rohtext vorgemerkt (höchstens 200) und nach dem Kampf
-- ausgewertet; ein geheimer Text wird verworfen und gezählt ("N Meldungen im Kampf nicht lesbar").
--
-- Wert der Beute je Gegenstand: eigener Preis, dann Auctionator (Compat.auctionPrice), dann Händlerpreis (Compat.itemDetails).
-- Quest-Gegenstände zählen 0. Verkauft der Spieler Beute beim Händler, zählt sie als Gold (Verkauf), nicht mehr als Beute.

local Compat = ns.Compat
local L = ns.L

local Farm = { listeners = {}, queue = {}, patterns = nil, snapshot = nil }
ns.Farm = Farm

local MAX_SESSIONS = 50
local MAX_LOOT = 300 -- verschiedene Gegenstände je Sitzung, der Rest wird als "Sonstiges" summiert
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

function Farm.changed()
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
function Farm.start(opts)
  local f = store(true)
  if not f then
    return nil, "farmErrNoData"
  end
  if Farm.current() then
    return nil, "farmErrRunning"
  end
  trim(f)
  local at = now()
  local s = {
    id = newId(), zone = Farm.zoneName(), started = at, day = ns.dayKey(at), state = "running", seg = at, acc = 0,
    coins = 0, vendor = 0, spent = 0, loot = {}, unread = 0, auto = (opts and opts.auto) and true or nil,
  }
  f.sessions[#f.sessions + 1] = s
  f.lastSeen = at
  ns.schedule("farmBeat", BEAT_SECONDS, beat)
  Farm.changed()
  return s
end

-- Pausiert die laufende Sitzung. reason: "auto" (Instanz verlassen), "logout" oder nil.
function Farm.pause(reason)
  local s = Farm.current()
  if not s or s.state ~= "running" then
    return false
  end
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
  s.pausedBy = nil
  s.autoPaused = nil
  s.auto = fromAuto and true or nil
  local f = store()
  if f then
    f.lastSeen = s.seg
  end
  ns.schedule("farmBeat", BEAT_SECONDS, beat)
  Farm.changed()
  return true
end

-- Beendet die laufende oder pausierte Sitzung; sie bekommt den Vorschlag als Namen, solange sie keinen hat. Liefert sie oder nil.
function Farm.stop()
  local s = Farm.current()
  if not s then
    return nil
  end
  s.acc = Farm.seconds(s)
  s.seg = nil
  s.state = "ended"
  s.ended = now()
  s.pausedBy, s.auto, s.autoPaused = nil, nil, nil
  s.name = s.name or Farm.proposeName(s)
  Farm.snapshot = nil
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
  s.ended = nil
  local f = store()
  if f then
    f.lastSeen = s.seg
  end
  ns.schedule("farmBeat", BEAT_SECONDS, beat)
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

function Farm.delete(id)
  local f = store()
  local s, index = Farm.byId(id)
  if not f or not s then
    return false
  end
  if s.state ~= "ended" then
    Farm.snapshot = nil
  end
  table.remove(f.sessions, index)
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

-- /wm farm start|pause|stop (auch auf Deutsch: starten, pause, ende)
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

-- Sucht den Preis eines Gegenstands: Auctionator, sonst Händlerpreis. Liefert Preis (Kupfer), Quelle ("auction", "vendor", "none") und
-- pending (die Daten des Gegenstands sind noch nicht da; sie werden nachgeladen und später eingetragen, nie 0 festgeschrieben).
local function lookup(id)
  local details = Compat.itemDetails(id)
  if not details then
    return nil, nil, true, nil
  end
  -- Quest-Gegenstände (Klasse 12, Bindung "Quest" = 4) zählen nichts; Annahme, im Spiel prüfen: classID 12 und bindType 4 sind richtig
  if details.classID == 12 or details.bindType == 4 then
    return 0, "none", false, details
  end
  -- An sich gebundene Gegenstände (bindType 1) kann man nicht versteigern: nur der Händlerpreis
  if details.bindType ~= 1 then
    local price = Compat.auctionPrice(id)
    if price then
      return price, "auction", false, details
    end
  end
  if details.sellPrice and details.sellPrice > 0 then
    return details.sellPrice, "vendor", false, details
  end
  return 0, "none", false, details
end

-- Preis und Quelle eines Eintrags: ein eigener Preis geht vor
local function unitOf(entry)
  local own = prices()[entry.id]
  if type(own) == "number" then
    return own, "own"
  end
  return entry.unit or 0, entry.src
end
Farm.unitOf = unitOf

local function notifyValue(delta)
  if delta ~= 0 and ns.GoldFarm and ns.GoldFarm.addLootValue then
    ns.GoldFarm.addLootValue(delta)
  end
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

-- Eine Beute kommt an (Nummer, Anzahl, Link). Wird nur gezählt, solange die Sitzung läuft.
function Farm.addLoot(id, count, link)
  local s = Farm.current()
  if not s or s.state ~= "running" or type(id) ~= "number" then
    return false
  end
  count = math.max(1, math.floor(tonumber(count) or 1))
  local entry = s.loot[id]
  if not entry then
    local distinct = 0
    for _ in pairs(s.loot) do
      distinct = distinct + 1
    end
    local unit, src, pending, details = lookup(id)
    if distinct >= MAX_LOOT then
      -- Mehr als 300 verschiedene Gegenstände: der Rest läuft als "Sonstiges" in einer Summe
      s.other = s.other or { count = 0, value = 0 }
      s.other.count = s.other.count + count
      local value = (unit or 0) * count
      s.other.value = s.other.value + value
      notifyValue(ignored()[id] and 0 or value)
      Farm.changed()
      return true
    end
    entry = { id = id, count = 0, sold = 0, unit = unit, src = src, pending = pending or nil, link = link }
    entry.name = type(link) == "string" and string.match(link, "|h%[(.-)%]|h") or nil
    entry.quality = qualityFromLink(link)
    entry.icon = Compat.itemIcon(id)
    fillFromDetails(entry, details)
    s.loot[id] = entry
  end
  entry.count = entry.count + count
  if not ignored()[id] then
    local unit = unitOf(entry)
    notifyValue(unit * count)
  end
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
        entry.unit, entry.src = unit, src
        fillFromDetails(entry, details)
        if not ignored()[id] and not prices()[id] then
          notifyValue(math.max(0, entry.count - (entry.sold or 0)) * (unit or 0))
        end
        changed = true
      end
    end
  end
  if changed then
    Farm.changed()
  end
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
-- gibt es in Forever wie in Retail (LOOT_ITEM_SELF, LOOT_ITEM_SELF_MULTIPLE, LOOT_ITEM_PUSHED_SELF, LOOT_ITEM_PUSHED_SELF_MULTIPLE,
-- LOOT_ITEM_CREATED_SELF, LOOT_ITEM_CREATED_SELF_MULTIPLE); fehlt ein Baustein, wird er ausgelassen.
local TEMPLATES = {
  "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_CREATED_SELF_MULTIPLE",
  "LOOT_ITEM_SELF", "LOOT_ITEM_PUSHED_SELF", "LOOT_ITEM_CREATED_SELF",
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
function Farm.parseLoot(text)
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
        Farm.addLoot(id, count or 1, link)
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
  for _, text in ipairs(queue) do
    if Compat.isSecret(text) then
      lost = lost + 1
    else
      Farm.parseLoot(text)
    end
  end
  if lost > 0 then
    countUnread(lost)
  end
end

local function onLootMessage(text)
  local s = Farm.current()
  if not s or s.state ~= "running" then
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
      Farm.queue[#Farm.queue + 1] = text
    end
    return
  end
  Farm.parseLoot(text)
end

---------------------------------------------------------------------------
-- Geld und Verkäufe
---------------------------------------------------------------------------

-- Merkt vor dem Verkauf, wie viel von jedem Beute-Gegenstand in den Taschen liegt
local function takeSnapshot()
  Farm.snapshot = nil
  local s = Farm.current()
  if not s or s.state ~= "running" or ns.inCombat() then
    return
  end
  local snap = { counts = {}, sold = {} }
  for id, entry in pairs(s.loot) do
    if (entry.count or 0) > (entry.sold or 0) then
      local have = Compat.itemCount(id)
      if have then
        snap.counts[id] = have
      end
    end
  end
  Farm.snapshot = snap
end

-- Vergleicht die Taschen mit dem Merker: was fehlt, gilt als verkauft (zählt als Gold, nicht mehr als Beute); was zurückgekauft wurde, kommt wieder
function Farm.reconcileSales()
  local snap = Farm.snapshot
  local s = Farm.current()
  if not snap or not s or s.state ~= "running" or ns.inCombat() then
    return
  end
  local changed = false
  for id, before in pairs(snap.counts) do
    local entry = s.loot[id]
    local have = Compat.itemCount(id)
    if entry and have and have ~= before then
      if have < before then
        local sold = math.min(before - have, math.max(0, (entry.count or 0) - (entry.sold or 0)))
        if sold > 0 then
          entry.sold = (entry.sold or 0) + sold
          snap.sold[id] = (snap.sold[id] or 0) + sold
          if not ignored()[id] then
            notifyValue(-sold * unitOf(entry))
          end
          changed = true
        end
      else
        local back = math.min(have - before, snap.sold[id] or 0)
        if back > 0 then
          entry.sold = math.max(0, (entry.sold or 0) - back)
          snap.sold[id] = (snap.sold[id] or 0) - back
          if not ignored()[id] then
            notifyValue(back * unitOf(entry))
          end
          changed = true
        end
      end
      snap.counts[id] = have
    end
  end
  if changed then
    Farm.changed()
  end
end

function Farm.onMoney(amount, kind)
  local s = Farm.current()
  if not s or s.state ~= "running" or type(amount) ~= "number" then
    return
  end
  if kind == "loot" then
    s.coins = (s.coins or 0) + amount
  elseif kind == "vendor" then
    s.vendor = (s.vendor or 0) + amount
    Farm.reconcileSales()
  elseif kind == "spend" then
    s.spent = (s.spent or 0) + amount
  else
    return -- Post und anderes zählt nicht zur Sitzung
  end
  Farm.changed()
end

if ns.GoldFarm then
  ns.GoldFarm.addListener(Farm.onMoney)
end

---------------------------------------------------------------------------
-- Auswertung
---------------------------------------------------------------------------

-- Zahlen einer Sitzung: { seconds, coins, vendor, spent, lootValue, total, perHour, items, itemCount, unread }
-- items: Liste { id, name, link, icon, quality, count, net, sold, unit, src, value, pending }, nach Wert sortiert
function Farm.stats(s, at)
  local seconds = Farm.seconds(s, at)
  local skip = ignored()
  local items, lootValue, itemCount = {}, 0, 0
  for id, entry in pairs(s.loot or {}) do
    if not skip[id] then
      local unit, src = unitOf(entry)
      local net = math.max(0, (entry.count or 0) - (entry.sold or 0))
      local value = net * unit
      lootValue = lootValue + value
      itemCount = itemCount + (entry.count or 0)
      items[#items + 1] = {
        id = id, name = entry.name, link = entry.link, icon = entry.icon, quality = entry.quality, count = entry.count or 0, net = net,
        sold = entry.sold or 0, unit = unit, src = src, value = value, pending = entry.pending,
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
  local other = s.other
  if other then
    lootValue = lootValue + (other.value or 0)
    itemCount = itemCount + (other.count or 0)
  end
  local spent = s.spent or 0
  local total = (s.coins or 0) + (s.vendor or 0) + lootValue
  if Farm.settings().spend then
    total = total - spent
  end
  local perHour
  if seconds >= 60 then
    perHour = math.floor(total * 3600 / seconds)
  end
  return {
    seconds = seconds, coins = s.coins or 0, vendor = s.vendor or 0, spent = spent, lootValue = lootValue, total = total, perHour = perHour,
    items = items, itemCount = itemCount, unread = s.unread or 0, other = other,
  }
end

-- Alle Sitzungen zusammen (Dauer, Münzen, Verkäufe, Beute nach Gegenstand zusammengelegt)
function Farm.statsAll()
  local sum = { acc = 0, state = "ended", coins = 0, vendor = 0, spent = 0, loot = {}, unread = 0 }
  for _, s in ipairs(Farm.list()) do
    sum.acc = sum.acc + Farm.seconds(s)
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
      into.sold = into.sold + (entry.sold or 0)
      into.pending = into.pending or entry.pending
      if entry.unit and (not into.unit or into.unit == 0) then
        into.unit, into.src = entry.unit, entry.src
      end
    end
    if s.other then
      sum.other = sum.other or { count = 0, value = 0 }
      sum.other.count = sum.other.count + (s.other.count or 0)
      sum.other.value = sum.other.value + (s.other.value or 0)
    end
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

---------------------------------------------------------------------------
-- Ignorierliste und eigene Preise (gelten für alle Sitzungen dieses Kontos)
---------------------------------------------------------------------------

function Farm.ignore(id)
  if type(id) == "number" then
    ignored()[id] = true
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

-- Eigener Preis je Stück in Kupfer; nil oder 0 entfernt ihn
function Farm.setOwnPrice(id, copper)
  if type(id) ~= "number" then
    return
  end
  if type(copper) == "number" and copper > 0 then
    prices()[id] = math.floor(copper)
  else
    prices()[id] = nil
  end
  Farm.changed()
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
end

-- Liest einen Preis aus Text: "12" und "12,5" sind Gold; "12 g 50 s 3 k" (auch G, S, K, c) mit Einheiten. Liefert Kupfer oder nil.
function Farm.parsePrice(text)
  if type(text) ~= "string" then
    return nil
  end
  local lower = string.lower(text)
  local gold = string.match(lower, "(%d+)%s*g")
  local silver = string.match(lower, "(%d+)%s*s")
  local copper = string.match(lower, "(%d+)%s*[kc]")
  if gold or silver or copper then
    return (tonumber(gold) or 0) * 10000 + (tonumber(silver) or 0) * 100 + (tonumber(copper) or 0)
  end
  local plain = string.gsub(string.gsub(lower, "%s", ""), ",", ".")
  local value = tonumber(plain)
  if value and value >= 0 then
    return math.floor(value * 10000 + 0.5)
  end
  return nil
end

---------------------------------------------------------------------------
-- Uhrzeit-Texte
---------------------------------------------------------------------------

-- Geldbetrag kurz für Summen und Raten: ab 100 Gold nur Gold, ab 1 Gold auf Silber genau, darunter genau (Kupfer ist bei "pro Stunde" Rauschen)
function Farm.shortMoney(copper)
  copper = math.max(0, math.floor(tonumber(copper) or 0))
  if copper >= 1000000 then
    return ns.formatMoney(math.floor(copper / 10000) * 10000)
  elseif copper >= 10000 then
    return ns.formatMoney(math.floor(copper / 100) * 100)
  end
  return ns.formatMoney(copper)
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
  s.seg = nil
  s.state = "paused"
  s.pausedBy = "logout"
  s.autoPaused = nil
  ns.print(L.farmPausedLogout)
  Farm.changed()
end

ns.addHook("enterWorld", function(start, login)
  if start and login then
    Farm.afterLogin()
  end
  if start then
    local s = Farm.current()
    if s and s.state == "running" then
      ns.schedule("farmBeat", BEAT_SECONDS, beat)
    end
  end
  Farm.checkInstance()
end)

-- Das Händlerfenster meldet GoldFarm (ein eigenes Ereignis weniger): vorher merken, was in den Taschen liegt, hinterher abgleichen
ns.addHook("merchantShow", takeSnapshot)
ns.addHook("merchantClosed", function()
  Farm.reconcileSales()
  Farm.snapshot = nil
end)
ns.addHook("combatEnd", Farm.drain)
ns.addHook("itemInfo", Farm.reprice)
ns.addHook("language", Farm.changed)
