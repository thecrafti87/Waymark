local ADDON, ns = ...

-- Core: Start, gespeicherte Daten, Kampf-Schutz, Slash-Befehle und kleine Helfer für alle anderen Dateien.

local L = ns.L
local Compat = ns.Compat

ns.version = "0.38.0"
ns.schema = 1

-- Die einzige Globale des Addons (für Diagnose und Probelauf)
_G.GoalHub = ns

ns.lastErrors = {}
ns.errorCount = 0
-- 0.17.0 (Fehler melden): die letzten eigenen Fehler der Reihe nach, höchstens MAX_ERROR_LOG (gleiche Fehler hintereinander zählen hoch).
-- Nur Fehler aus GoalHubs eigenen Einstiegspunkten (ns.safe), nie von fremden Addons.
ns.errorLog = {}
local MAX_ERROR_LOG = 20

local PREFIX = "|cff4fc3f7GoalHub|r: "

---------------------------------------------------------------------------
-- Ausgabe
---------------------------------------------------------------------------

-- Eine Zeile im Chat. Texte kommen immer aus Locale.lua.
function ns.print(text)
  if type(print) ~= "function" then
    return
  end
  pcall(print, PREFIX .. tostring(text))
end

-- Eine Zeile, die selbst mit dem Namen beginnt ("GoalHub merkt sich: ..."): ohne den Doppelpunkt-Vorsatz
function ns.printNamed(text)
  if type(print) ~= "function" then
    return
  end
  pcall(print, "|cff4fc3f7GoalHub|r " .. tostring(text))
end

---------------------------------------------------------------------------
-- Geschützt ausführen
---------------------------------------------------------------------------

local reported = {}

local function errorHandler(err)
  local trace = ""
  if type(debugstack) == "function" then
    local ok, text = pcall(debugstack, 2, 6, 0)
    if ok and type(text) == "string" then
      trace = text
    end
  end
  return { message = tostring(err), trace = trace, time = (type(time) == "function") and time() or 0 }
end

-- Führt fn(...) geschützt aus. Liefert true + Ergebnis oder false + Fehlertext.
-- Der Fehler landet in ns.lastErrors[label]; nach außen dringt nichts.
function ns.safe(label, fn, ...)
  if type(fn) ~= "function" then
    return false, "no function"
  end
  local count = select("#", ...)
  local args = { ... }
  local ok, result = xpcall(function()
    return fn(unpack(args, 1, count))
  end, errorHandler)
  if ok then
    return true, result
  end
  local info = type(result) == "table" and result or { message = tostring(result), trace = "" }
  ns.lastErrors[label] = info
  ns.errorCount = ns.errorCount + 1
  local log = ns.errorLog
  local last = log[#log]
  if last and last.label == label and last.message == info.message then
    last.n, last.time = last.n + 1, info.time
  else
    log[#log + 1] = { label = label, message = info.message, time = info.time, n = 1 }
    if #log > MAX_ERROR_LOG then
      table.remove(log, 1)
    end
  end
  if not reported[label] then
    reported[label] = true
    -- Im Chat ohne interne Namen; das Label steht nur in ns.lastErrors und in der Diagnose
    ns.print(L.partFailed)
  end
  return false, info.message
end

-- Länge eines Textes in ZEICHEN (0.14.1): Folgebytes von UTF-8 zählen nicht mit, ein Umlaut ist ein Zeichen (string.len zählt Bytes)
function ns.textLength(text)
  if type(text) ~= "string" then
    return 0
  end
  local _, count = string.gsub(text, "[^\128-\191]", "")
  return count
end

-- Kürzt einen Text auf höchstens max ZEICHEN, ohne ein UTF-8-Zeichen in der Mitte zu zerschneiden (0.14.1)
function ns.textCut(text, max)
  if type(text) ~= "string" or type(max) ~= "number" or max < 0 then
    return ""
  end
  local count, i, n = 0, 1, #text
  while i <= n do
    local c = string.byte(text, i)
    local len = (c < 128 and 1) or (c >= 240 and 4) or (c >= 224 and 3) or (c >= 192 and 2) or 1
    count = count + 1
    if count > max then
      return string.sub(text, 1, i - 1)
    end
    i = i + len
  end
  return text
end

-- Teile eines Geldbetrags (Kupfer), gemeinsam für ns.formatMoney und Theme.moneyText: Liste { { "gold"|"silver"|"copper", Zahl }, ... }.
-- Nullteile fehlen ("12 G 5 K", nicht "12 G 0 S 5 K"); bei 0 insgesamt bleibt "0 K". short: Summen und Raten, ab 1 Gold ohne Kupfer,
-- ab 100 Gold nur Gold.
function ns.moneyParts(copper, short)
  copper = math.floor(tonumber(copper) or 0)
  if copper < 0 then
    copper = 0
  end
  if short then
    if copper >= 1000000 then
      copper = math.floor(copper / 10000) * 10000
    elseif copper >= 10000 then
      copper = math.floor(copper / 100) * 100
    end
  end
  local gold, silver, rest = math.floor(copper / 10000), math.floor((copper % 10000) / 100), copper % 100
  local parts = {}
  if gold > 0 then
    parts[#parts + 1] = { "gold", gold }
  end
  if silver > 0 then
    parts[#parts + 1] = { "silver", silver }
  end
  if rest > 0 or #parts == 0 then
    parts[#parts + 1] = { "copper", rest }
  end
  return parts
end

local MONEY_KEYS = { gold = "moneyGold", silver = "moneySilver", copper = "moneyCopper" }

-- Ein Geldteil als Buchstabentext; die Zahl trägt die Tausendertrennung ("12.345 G" bzw. "12,345g")
function ns.moneyPartText(part)
  return string.format(L[MONEY_KEYS[part[1]]], ns.formatNumber(part[2]))
end

-- Geldbetrag in Kupfer als Text: "12 G 34 S 56 K" (de) bzw. "12g 34s 56c" (en); Nullteile entfallen
function ns.formatMoney(copper, short)
  local out = {}
  for _, part in ipairs(ns.moneyParts(copper, short)) do
    out[#out + 1] = ns.moneyPartText(part)
  end
  return table.concat(out, " ")
end

-- Zahl mit Tausendertrennung ("12.345" auf Deutsch, "12,345" auf Englisch); ganze Zahlen, Brüche werden abgerundet
function ns.formatNumber(value)
  value = math.floor(tonumber(value) or 0)
  local negative = value < 0
  local text = tostring(negative and -value or value)
  local separator = L.thousandsSeparator
  local out = text
  while true do
    local replaced
    out, replaced = string.gsub(out, "^(%d+)(%d%d%d)", "%1" .. separator .. "%2")
    if replaced == 0 then
      break
    end
  end
  return (negative and "-" or "") .. out
end

-- Tagesschlüssel "JJJJ-MM-TT". Ein Tag beginnt um 6 Uhr morgens Ortszeit (Entscheidung Benni, 19.11.2026):
-- 05:59 gehört noch zum Vortag, 06:00 zum neuen Tag. Ohne die Funktion date liefert er "0000-00-00".
function ns.dayKey(stamp)
  local t = tonumber(stamp) or ((type(time) == "function") and time() or 0)
  if type(date) ~= "function" then
    return "0000-00-00"
  end
  local ok, key = pcall(date, "%Y-%m-%d", t - 6 * 3600)
  if ok and type(key) == "string" then
    return key
  end
  return "0000-00-00"
end

---------------------------------------------------------------------------
-- Zeitgeber
---------------------------------------------------------------------------

local waiting = {}
local timerFrame

local function onTimerUpdate()
  local now = GetTime()
  -- Rückwärts durchlaufen und Fertiges gleich entfernen: keine neuen Tabellen je Bild
  for i = #waiting, 1, -1 do
    local entry = waiting[i]
    if entry and entry.due <= now then
      table.remove(waiting, i)
      ns.safe("timer", entry.fn)
    end
  end
  if #waiting == 0 and timerFrame then
    timerFrame:Hide()
  end
end

-- Führt fn nach "seconds" Sekunden aus. Nimmt C_Timer.After, sonst einen OnUpdate-Zähler.
-- Liefert true, wenn etwas vorgemerkt wurde.
function ns.after(seconds, fn)
  if Compat.has("C_Timer.After") then
    local ok = pcall(C_Timer.After, seconds, function()
      ns.safe("timer", fn)
    end)
    if ok then
      return true
    end
  end
  if not Compat.has("CreateFrame") or not Compat.has("GetTime") then
    return false
  end
  if not timerFrame then
    local ok, frame = pcall(CreateFrame, "Frame")
    if not ok or type(frame) ~= "table" then
      return false
    end
    timerFrame = frame
    timerFrame:SetScript("OnUpdate", onTimerUpdate)
  end
  waiting[#waiting + 1] = { due = GetTime() + seconds, fn = fn }
  timerFrame:Show()
  return true
end

-- Gemeinsame Stelle für entprellte Läufe: je Name höchstens ein anstehender Lauf. Ein zweiter Aufruf mit demselben Namen,
-- solange einer ansteht, tut nichts (der anstehende Lauf deckt ihn ab) – es sei denn, er soll früher laufen: Dann ersetzt
-- der frühere Zeitpunkt den späteren, und der alte Zeitgeber läuft ins Leere. Liefert true, wenn ein Lauf vorgemerkt wurde.
-- Alle Läufe einer Neuberechnungs-Welle (Bestand, Schätze, Ziele, Erinnerungen, Planer, Fenster) melden sich hier an.
local scheduled = {}
local scheduleSerial = 0

function ns.schedule(name, delay, fn)
  -- Fehlt GetTime, lässt sich kein Zeitpunkt vergleichen: Dann gilt die alte Regel „der anstehende Lauf deckt ihn ab“
  local due = ((type(GetTime) == "function") and GetTime() or 0) + delay
  local pending = scheduled[name]
  if pending and pending.due <= due then
    return false
  end
  scheduleSerial = scheduleSerial + 1
  local serial = scheduleSerial
  scheduled[name] = { due = due, serial = serial }
  local ok = ns.after(delay, function()
    local current = scheduled[name]
    if not current or current.serial ~= serial then
      return -- von einem früheren Lauf abgelöst
    end
    scheduled[name] = nil
    fn()
  end)
  if not ok then
    scheduled[name] = nil
    ns.safe("schedule:" .. name, fn)
  end
  return ok
end

---------------------------------------------------------------------------
-- Kampf
---------------------------------------------------------------------------

local combatFlag = false
local combatQueue = {}

-- Wahr, solange der Spieler im Kampf ist. Im Kampf liest GoalHub nichts.
function ns.inCombat()
  if combatFlag then
    return true
  end
  if Compat.has("InCombatLockdown") then
    local ok, locked = pcall(InCombatLockdown)
    if ok and locked then
      return true
    end
  end
  return false
end

-- Führt fn sofort aus, wenn kein Kampf ist, sonst gleich nach Kampfende (einmal, auch bei mehrfachem Vormerken).
function ns.afterCombat(fn)
  if type(fn) ~= "function" then
    return
  end
  if not ns.inCombat() then
    ns.safe("afterCombat", fn)
    return
  end
  for _, queued in ipairs(combatQueue) do
    if queued == fn then
      return
    end
  end
  combatQueue[#combatQueue + 1] = fn
end

-- Hält die Kampfsperre des Spiels noch an?
local function lockdownActive()
  if Compat.has("InCombatLockdown") then
    local ok, locked = pcall(InCombatLockdown)
    return (ok and locked) and true or false
  end
  return false
end

local function runCombatQueue()
  local queue = combatQueue
  combatQueue = {}
  for _, fn in ipairs(queue) do
    ns.safe("afterCombat", fn)
  end
end

---------------------------------------------------------------------------
-- Einhängepunkte für andere Dateien ("init", "combatStart", "combatEnd")
---------------------------------------------------------------------------

local hooks = {}

function ns.addHook(name, fn)
  hooks[name] = hooks[name] or {}
  table.insert(hooks[name], fn)
end

local function runHooks(name, ...)
  for _, fn in ipairs(hooks[name] or {}) do
    ns.safe("hook:" .. name, fn, ...)
  end
end
-- Auch andere Dateien lösen Haken aus (0.6.0: "goalDone", "goalMilestone")
ns.runHooks = runHooks

-- Locale.lua ruft das bei jedem Sprachwechsel auf: Hooks "language" verwerfen Zwischenspeicher, beschriften Fenster neu
function ns.languageChanged()
  if ns.Theme and ns.Theme.languageChanged then
    ns.Theme.languageChanged() -- 0.17.1: für Russisch andere Schriftdateien, vor dem Neubeschriften der Fenster
  end
  runHooks("language")
end

---------------------------------------------------------------------------
-- Charakter
---------------------------------------------------------------------------

-- "Name-Realm" des aktuellen Charakters oder nil. Im Kampf kommt der zuletzt gelesene Wert (dort wird nichts gelesen).
local cachedKey

function ns.charKey()
  if cachedKey and ns.inCombat() then
    return cachedKey
  end
  local ok, name = Compat.try("UnitName", "player")
  name = ok and Compat.str(name) or nil
  if not name then
    return nil
  end
  local okRealm, realm = Compat.try("GetRealmName")
  realm = okRealm and Compat.str(realm) or nil
  cachedKey = name .. "-" .. (realm or "Unknown")
  return cachedKey
end

---------------------------------------------------------------------------
-- Gespeicherte Daten
---------------------------------------------------------------------------

local function copyTable(source)
  local out = {}
  for key, value in pairs(source) do
    if type(value) == "table" then
      out[key] = copyTable(value)
    else
      out[key] = value
    end
  end
  return out
end

local function defaults()
  return {
    schema = ns.schema,
    settings = { language = "auto", look = "refined", minValue = 10000, obsolete = true, greeted = false, goalsSeeded = false, budget = 60, showTracker = true, dropInfo = true, fastScan = true, whisperColors = true, minimap = { angle = 200, hide = false },
      actions = { sellJunk = true, mailToAlt = true, bankList = true, shopping = true, tooltip = true, toast = true },
      reminders = { mail = true, cooldowns = true, lockouts = true, upkeep = true, xpbuffs = true, loginSummary = true }, usePawn = false,
      goals = { bar = true, barLocked = false, barScale = 1, barAlpha = 0.9, longCollapsed = false, barCollapsed = false, hideDone = false,
        milestones = true, celebrate = true, sound = true, eta = true, eveningHours = 2 },
      farm = { tiny = true, auto = false, spend = false, quality = 0, hideGrey = false, tinyCollapsed = false } },
    auction = {}, -- 0.10.0: Preisspeicher des Auktionshaus-Scans (Auction/Prices.lua), kontoweit
    farmPrices = {}, -- 0.9.0: eigene Preise je Gegenstand (Kupfer), gelten für alle Sitzungen dieses Kontos
    farmIgnored = {}, -- 0.9.0: Gegenstände, die in der Farm-Sitzung nicht mitzählen
    recipes = {}, -- 0.16.1: Rezepte aus dem eigenen Berufsfenster (siehe Snapshot.lua, readers.recipeBook), kontoweit, höchstens 1500
    vendorsSeen = {}, -- beim Besuch gemerkte Munitionshändler (Reminders/AmmoMemory.lua), kontoweit
    vendorsForgotten = {}, -- vom Spieler vergessene Händler
    petCliffs = {}, -- 0.31.0: gemerkte Klippen { map, x, y, zone, at } (PetCliff.lua), kontoweit, höchstens 100
    shopping = {},
    dismissed = {},
    chars = {},
    ignored = {},
    goals = {},
    carryOver = {}, -- abgelaufene, offene Heute-Ziele ("Gestern offen")
    history = {}, -- erreichte Ziele, höchstens 200
    raidNames = {}, -- alle je gesehenen Raid-Namen aus den Raid-IDs
    timing = {},
    skipped = {},
    activeByChar = {},
  }
end

-- Ergänzt nur, was fehlt. Vorhandene Daten bleiben unberührt.
local function fillMissing(target, source)
  for key, value in pairs(source) do
    if target[key] == nil then
      if type(value) == "table" then
        target[key] = copyTable(value)
      else
        target[key] = value
      end
    elseif type(value) == "table" and type(target[key]) == "table" then
      fillMissing(target[key], value)
    end
  end
end

function ns.initDB()
  local db = _G.GoalHubDB
  if type(db) ~= "table" then
    db = {}
    _G.GoalHubDB = db
  end
  if type(db.schema) == "number" and db.schema > ns.schema then
    -- Daten einer neueren Fassung: nichts anfassen, nur im Speicher weiterarbeiten
    ns.dbReadOnly = true
    ns.db = defaults()
    return
  end
  ns.dbReadOnly = false
  -- 0.8.0: das Aussehen "Dunkel" (intern book, früher Aussehen Dunkel) ist die neue Vorgabe, auch für bestehende Spieler, die noch das alte Standard-Aussehen "warm" haben (einmalig;
  -- wer danach "Modern warm" wählt, behält es)
  if not db.lookBook then
    if type(db.settings) == "table" and (db.settings.look == "warm" or db.settings.look == nil) then
      db.settings.look = "book"
    end
    db.lookBook = true
  end
  -- "Veredelt" ist die neue Vorgabe (einmalig): wer "Modern warm" oder "Klassisch" gewählt hat, behält es. "Dunkel" war bisher die Vorgabe und
  -- stand bei allen gespeichert, ob gewählt oder nicht; darum zieht auch dieser Wert um. Wer danach "Dunkel" wählt, behält es.
  if not db.lookRefined then
    if type(db.settings) == "table" and (db.settings.look == "book" or db.settings.look == nil) then
      db.settings.look = "refined"
    end
    db.lookRefined = true
  end
  fillMissing(db, defaults())
  ns.db = db
end

-- Vergisst einen Charakter überall: seine Daten, Ziele, den laufenden Vorschlag, "Heute nicht" und seine Einkaufsliste.
-- Der aktuelle Charakter lässt sich nicht vergessen. Liefert true, wenn etwas entfernt wurde.
function ns.forgetChar(key)
  local db = ns.db
  if not db or type(key) ~= "string" or key == ns.charKey() then
    return false
  end
  db.chars[key] = nil
  if type(db.activeByChar) == "table" then
    db.activeByChar[key] = nil
  end
  if type(db.skipped) == "table" then
    db.skipped[key] = nil
  end
  if type(db.shopping) == "table" then
    for id, entry in pairs(db.shopping) do
      if type(entry) == "table" and entry.char == key then
        db.shopping[id] = nil
      end
    end
  end
  if ns.Goals then
    ns.Goals.forgetChar(key) -- seine Ziele verschwinden mit ihm
  end
  if ns.Planner then
    ns.Planner.invalidate()
  end
  if ns.Treasures then
    ns.Treasures.invalidate()
  end
  return true
end

---------------------------------------------------------------------------
-- Slash-Befehle
---------------------------------------------------------------------------

local function slashTaken(command)
  if type(hash_SlashCmdList) == "table" and hash_SlashCmdList[string.upper(command)] then
    return true
  end
  for key, value in pairs(_G) do
    if type(key) == "string" and string.find(key, "^SLASH_") and type(value) == "string"
      and string.lower(value) == command then
      return true
    end
  end
  return false
end

local function showHelp()
  ns.print(L.helpTitle)
  ns.print(L.helpOpen)
  ns.print(L.helpGoal)
  ns.print(L.helpGoals)
  ns.print(L.helpFarm)
  ns.print(L.helpAmmo)
  ns.print(L.helpSet)
  ns.print(L.helpShare)
  ns.print(L.helpShowcase)
  ns.print(L.helpDiagnose)
  ns.print(L.helpBug)
  ns.print(L.helpTell)
  ns.print(L.helpAtlas)
  ns.print(L.helpBg)
  ns.print(L.helpRep)
  ns.print(L.helpLoot)
  ns.print(L.helpCliff)
  ns.print(L.helpSell)
  ns.print("/goalhub handel · /goalhub trade — " .. L.tradeDesk)
  ns.print(L.helpHelp)
end

-- Befehlswörter: Deutsch und Englisch gelten immer; seit 0.17.1 kommt je neue Sprache ein eigenes Wort für Hilfe und Diagnose dazu
-- (Französisch, Spanisch mit und ohne Akzent, Portugiesisch, Russisch). Nichts davon ersetzt ein altes Wort.
local HELP_WORDS = { hilfe = true, help = true, aide = true, ayuda = true, ajuda = true, ["помощь"] = true, ["Помощь"] = true, ["ПОМОЩЬ"] = true }
local DIAGNOSE_WORDS = {
  diagnose = true, diagnostic = true, ["diagnóstico"] = true, ["diagnÓstico"] = true, diagnostico = true, ["диагностика"] = true,
  ["Диагностика"] = true, ["ДИАГНОСТИКА"] = true, -- string.lower kennt nur ASCII: Großschreibung in Kyrillisch und mit Akzent ausdrücklich
}

function ns.handleSlash(message)
  local word = string.lower(string.match(tostring(message or ""), "^%s*(%S*)") or "")
  if word == "" then
    ns.Hub.toggle()
  elseif DIAGNOSE_WORDS[word] then
    ns.Diagnose.run()
  elseif word == "fehler" or word == "bug" then
    -- 0.17.0: das Fenster "Fehler melden" (Text zum Kopieren; GoalHub schickt nichts selbst)
    ns.BugBox.open()
  elseif word == "weitersagen" or word == "tell" then
    -- 0.17.0: ein lesbarer Text über die Ziele zum Einfügen in Discord oder einen Chat
    ns.ShareWindow.openTell()
  elseif word == "munition" or word == "ammo" then
    -- nächster Munitionshändler in den Chat und als Kartenpunkt (nur Jäger)
    ns.Ammo.command()
  elseif word == "atlas" then
    -- Zeigt, welche Spielgrafiken für das Aussehen Dunkel da sind und welches Aussehen gilt
    ns.Skin.report()
  elseif word == "av" or word == "alterac" or word == "bg" or word == "schlachtfeld" or word == "battleground" then
    -- 0.27.0: wie viele Matches (Schlachtfelder mit eigenem Ruf) noch bis Ehrfürchtig fehlen; im Kampf liest es nichts
    ns.Battlegrounds.command()
  elseif word == "ruf" or word == "rep" or word == "reputation" then
    -- 0.28.0: wie viele Gegner oder Abgaben bis zum Ziel bei jedem Ruf-Ziel noch fehlen; im Kampf liest es nichts
    ns.RepGains.command()
  elseif word == "wurf" or word == "wuerfel" or word == "würfel" or word == "loot" or word == "roll" then
    -- 0.29.0: ob der Würfelzähler an ist und die letzten Würfe dieser Sitzung (liest nichts vom Spiel, geht auch im Kampf)
    ns.LootRolls.command()
  elseif word == "klippe" or word == "cliff" then
    -- 0.31.0: Klippen-Hilfe für Jäger (PetCliff.lua): Zustand, Klippe merken oder vergessen, an oder aus
    ns.PetCliff.command(string.match(tostring(message or ""), "^%s*%S+%s+(%S+)"))
  elseif word == "handel" or word == "trade" then
    ns.TradeDesk.open()
  elseif word == "verkaufen" or word == "sell" then
    -- 0.32.0: das Fenster "Schnell verkaufen" (SellWindow.lua); es stellt nie von selbst ein
    ns.SellWindow.toggle()
  elseif word == "ziel" or word == "goal" then
    -- Öffnet den Ablauf "Ziel hinzufügen" (drei Schritte)
    ns.GoalWizard.open()
  elseif word == "set" or word == "ausruestung" or word == "gear" then
    -- 0.14.0: der Ausrüstungsplaner (ein neues Set); im Kampf öffnet er nicht
    ns.GearPlanner.open()
  elseif word == "teilen" or word == "share" then
    -- 0.15.0: das Fenster "Ziele teilen" (Weitergeben und Einlesen); im Kampf öffnet es nicht
    ns.ShareWindow.open()
  elseif word == "vorführen" or word == "vorfuehren" or word == "demo" or word == "showcase" then
    -- 0.15.1: zeigt alle Fenster nacheinander und macht von jedem ein Bildschirmfoto (nur ansehen, nichts wird geändert)
    ns.Showcase.command(string.match(tostring(message or ""), "^%s*%S+%s+(%S+)"))
  elseif word == "ziele" or word == "goals" then
    -- Schaltet die Leiste "Meine Ziele" ein oder aus
    ns.GoalBar.toggle()
  elseif word == "farm" then
    -- Ohne Zusatz öffnet es den Reiter "Farmen" (startet nichts); "start", "pause", "stop" steuern die Sitzung
    local arg = string.lower(string.match(tostring(message or ""), "^%s*%S+%s+(%S+)") or "")
    if arg == "" then
      ns.Hub.openTab("farm")
    elseif arg == "plan" then
      ns.FarmCoachView.open()
    else
      ns.Farm.command(arg)
    end
  elseif HELP_WORDS[word] then
    showHelp()
  else
    showHelp()
  end
end

local function registerSlash()
  if type(SlashCmdList) ~= "table" then
    return
  end
  _G.SLASH_GOALHUB1 = "/goalhub"
  SlashCmdList["GOALHUB"] = function(message)
    ns.safe("slash", ns.handleSlash, message)
  end
end

-- 0.11.1: "/gh" kommt erst bei PLAYER_LOGIN dazu und nur, wenn es dann noch frei ist (andere Addons laden später als diese Datei).
-- "/wm" gibt es nicht mehr: im Spiel gehört es vermutlich den Welt-Markierungen.
local function registerShortSlash()
  if type(SlashCmdList) ~= "table" or _G.SLASH_GOALHUB2 then
    return
  end
  if not slashTaken("/gh") then
    _G.SLASH_GOALHUB2 = "/gh"
  end
end

---------------------------------------------------------------------------
-- Tastenbelegung (Bindings.xml)
---------------------------------------------------------------------------

-- Texte der Tastenbelegung: Überschrift und Namen als Globale, die das Spiel im Belegungsfenster liest.
-- Wird beim Laden und bei jedem Sprachwechsel gesetzt (GoalHub/Bindings.xml nennt nur die Namen).
function ns.applyBindingNames()
  _G.BINDING_HEADER_GOALHUB = L.bindingHeader
  _G.BINDING_NAME_GOALHUB_HUB = L.bindingHub
  _G.BINDING_NAME_GOALHUB_BAR = L.bindingBar
  _G.BINDING_NAME_GOALHUB_FARM = L.bindingFarm
  _G.BINDING_NAME_GOALHUB_SELL = L.bindingSell -- 0.32.0: Schnell verkaufen am Auktionshaus
  -- 0.31.0: die Taste für den Knopf "Begleiter freigeben oder rufen" (Bindings.xml, PetCliff.lua)
  _G["BINDING_NAME_CLICK GoalHubPetButton:LeftButton"] = L.bindingPet
end

-- Was eine Taste auslöst. Läuft geschützt; im Kampf öffnet das Fenster nicht (Hub.toggle prüft das selbst).
function ns.runBinding(name)
  ns.safe("binding", function()
    if name == "hub" then
      ns.Hub.toggle()
    elseif name == "bar" then
      ns.GoalBar.toggle()
    elseif name == "farm" then
      ns.Farm.toggle() -- starten, pausieren oder fortsetzen
    elseif name == "sell" then
      ns.Sell.keyPress() -- 0.32.0: stellt den nächsten Posten ein (nur im Tastendruck, siehe Auction/Sell.lua)
    end
  end)
end

ns.addHook("init", ns.applyBindingNames)
ns.addHook("language", ns.applyBindingNames)

---------------------------------------------------------------------------
-- Ereignisse
---------------------------------------------------------------------------

local greeted = false

-- Ein Gegenstand wurde nachgeliefert: höchstens einmal je Sekunde neu auswerten
local function onItemInfoReceived()
  if not Compat.pendingDetails then
    return
  end
  ns.schedule("iteminfo", 1, function()
    Compat.pendingDetails = false
    -- Namen und Gegenstandsklassen sind jetzt da: die Quest-Gegenstände der Taschen neu zuordnen (entprellt über Snapshot, nie im Kampf)
    if ns.Snapshot and not ns.inCombat() then
      ns.Snapshot.request("questItems")
    end
    if ns.Treasures then
      ns.Treasures.invalidate()
    end
    runHooks("itemInfo") -- 0.9.0: die Farm-Sitzung trägt fehlende Preise nach
  end)
end

local handlers = {}

function handlers.ADDON_LOADED(name)
  if name ~= ADDON then
    return
  end
  ns.initDB()
  ns.setLanguage(ns.db.settings.language)
  if ns.db.settings.language ~= "auto" and ns.langMode == "auto" then
    ns.db.settings.language = "auto" -- ein unbekannter gespeicherter Sprachcode wird zu "Automatisch"
  end
  registerSlash()
  runHooks("init")
end

-- PLAYER_ENTERING_WORLD wird nur hier angemeldet und über den Haken "enterWorld" verteilt. Das Argument sagt, ob es ein Start ist:
-- das erste Einloggen oder ein Neuladen der Oberfläche. Fehlen die Argumente, gilt nur das erste Ereignis der Sitzung als Start.
-- Bloße Ladebildschirme (Instanzwechsel, Zonen) sind kein Start: Berufe, Ruf, Quests und Erinnerungen haben eigene Ereignisse.
local seenEnter = false

function handlers.PLAYER_ENTERING_WORLD(isInitialLogin, isReloadingUi)
  local start
  if isInitialLogin ~= nil or isReloadingUi ~= nil then
    start = (isInitialLogin == true) or (isReloadingUi == true)
  else
    start = not seenEnter
  end
  seenEnter = true
  if not greeted then
    greeted = true
    -- Die Begrüßung kommt nur beim allerersten Start, danach bleibt GoalHub still
    if ns.db and not ns.db.settings.greeted then
      ns.print(string.format(L.greeting, ns.version))
      ns.db.settings.greeted = true
    end
    if ns.dbReadOnly then
      ns.print(L.dbTooNew)
    end
  end
  -- 0.9.0: das zweite Argument sagt, ob es ein echtes Einloggen war (nicht nur ein Neuladen oder ein Ladebildschirm)
  local login
  if isInitialLogin ~= nil or isReloadingUi ~= nil then
    login = (isInitialLogin == true)
  else
    login = start
  end
  runHooks("enterWorld", start, login)
end

function handlers.PLAYER_REGEN_DISABLED()
  combatFlag = true
  runHooks("combatStart")
end

-- Kampfende: Hängt die Sperre des Spiels noch (InCombatLockdown), warten wir, bis sie fällt,
-- sonst bliebe Vorgemerktes liegen.
local draining = false

local function drainAfterCombat()
  if combatFlag then
    draining = false -- schon wieder im Kampf, das nächste Kampfende holt nach
    return
  end
  if lockdownActive() then
    if ns.after(0.5, drainAfterCombat) then
      return
    end
  end
  draining = false
  runCombatQueue()
  runHooks("combatEnd")
end

function handlers.PLAYER_REGEN_ENABLED()
  combatFlag = false
  if not draining then
    draining = true
    drainAfterCombat()
  end
end

handlers.GET_ITEM_INFO_RECEIVED = onItemInfoReceived

function handlers.PLAYER_LOGIN()
  registerShortSlash()
end

local function startEvents()
  if not Compat.has("CreateFrame") then
    return
  end
  local ok, frame = pcall(CreateFrame, "Frame")
  if not ok or type(frame) ~= "table" then
    return
  end
  ns.coreFrame = frame
  frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then
      ns.safe("event:" .. event, handler, ...)
    end
  end)
  -- Annahme, im Spiel prüfen: nicht jedes Ereignis gibt es in Forever, ein Fehlschlag ist hier kein Problem
  for event in pairs(handlers) do
    pcall(frame.RegisterEvent, frame, event)
  end
end

startEvents()
