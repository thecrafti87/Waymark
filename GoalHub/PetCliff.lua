local ADDON, ns = ...

-- Klippen-Hilfe für Jäger (0.31.0): Springt man mit Begleiter von einer Klippe, läuft das Tier den langen Weg außen herum und zieht dabei Gegner.
-- Darum: Tier oben freigeben, springen, unten wieder rufen. Ein Addon darf keinen Zauber selbst auslösen, es braucht immer einen Tastendruck.
-- Drei Teile:
--   1) EINE TASTE FÜR BEIDES: der unsichtbare sichere Knopf "GoalHubPetButton" (Bindings.xml, Taste in der Tastenbelegung des Spiels, Gruppe GoalHub,
--      keine Taste vorbelegt). Sein Makro nimmt die Zaubernamen aus dem Spiel: wiederbeleben, wenn das Tier tot ist, freigeben, wenn eins da ist (nicht
--      im Kampf), sonst rufen. Zaubernummern aus Classic (2641 freigeben, 883 rufen, 982 wiederbeleben): Annahme für Forever, im Spiel prüfen. Fehlt
--      der Name von Freigeben oder Rufen, bleibt das Makro leer und die Texte sagen, dass die Taste nicht geht. Ein Aufruf, der das Tier für immer
--      weggibt, kommt hier nirgends vor.
--   2) KLIPPEN MERKEN (ns.db.petCliffs, kontoweit, höchstens 100): Nach einem tiefen Sturz (IsFalling mindestens 1,5 Sekunden am Stück) mit Begleiter
--      fragt ein Feld, ob die Absprungstelle gemerkt werden soll. Nähert man sich später mit lebendem Begleiter einer gemerkten Klippe, warnt ein Feld.
--   3) ERINNERUNG NACH DER LANDUNG: Ist der Begleiter nach einem tiefen Sturz noch weg, nennt ein Feld den Zauber zum Rufen (oder Wiederbeleben).
-- GoalHub kennt keine HÖHE, nur die Stelle auf der Karte: Der Hinweis kann deshalb auch unten am Fuß der Klippe kommen (er gilt dann als schon gegeben,
-- siehe "nach einer Landung nicht gleich warnen"). Das steht auch im Hilfetext.
-- Der Wächter (nur Jäger, Einstellung an, außerhalb des Kampfs und außerhalb von Instanzen; sonst läuft kein Takt): ein Takt alle 0,25 Sekunden, nie zwei
-- gleichzeitig (Generation). Die Position wird höchstens einmal je Sekunde gelesen und nur, solange man nicht fällt und einen lebenden Begleiter hat.
-- Nicht beritten, nicht auf einem Flug, nicht fliegend, nicht schwimmend, nicht tot. Unlesbares oder Geheimes: nichts tun. Im Kampf liest GoalHub nichts.
-- Der sichere Knopf wird nur außerhalb des Kampfs angelegt und gefüllt (ns.afterCombat) und fasst keinen Rahmen des Spiels an (kein Taint).
-- Die Meldungen nutzen ein eigenes Feld (Rahmen "GoalHubPetCliff", normale ungeschützte Knöpfe) im Stil von Goals/RepOffer.lua.

local Compat = ns.Compat
local L = ns.L
local Theme = ns.Theme
local Act = ns.Act

local PetCliff = { generation = 0, running = false, ticks = 0, shows = 0, queue = {}, current = nil, showGen = 0 }
ns.PetCliff = PetCliff

-- Zaubernummern aus Classic. Annahme für Forever, im Spiel prüfen.
local SPELL_DISMISS, SPELL_CALL, SPELL_REVIVE = 2641, 883, 982
local BUTTON_NAME = "GoalHubPetButton"
local BINDING = "CLICK GoalHubPetButton:LeftButton"
local MACRO_MAX = 254 -- das Spiel nimmt höchstens 255 Zeichen je Makro

local TICK = 0.25 -- Takt des Wächters (Sekunden)
local POS_INTERVAL = 1 -- Position, Zustand und Klippen höchstens einmal je Sekunde
local FALL_SECONDS = 1.5 -- so lange muss IsFalling am Stück gelten (ein normaler Sprung liegt deutlich darunter)
local NEAR_YARDS, NEAR_FRACTION = 30, 0.01 -- "an der Klippe" (ohne Kartengröße: Anteil der Karte)
local FAR_YARDS, FAR_FRACTION = 60, 0.02 -- "weit weg": ab hier ist die Klippe wieder scharf
local MAX_CLIFFS = 100
local MAX_POS_AGE = 3 -- so alt darf die letzte Position vor dem Sturz höchstens sein
local RECENT_PET = 120 -- der Begleiter muss in den letzten 2 Minuten noch da gewesen sein
local ASK_MAX_AGE = 120 -- eine Frage nach einem Sturz im Kampf gilt höchstens so lange
local AFTER_DELAY = 1 -- so lange nach der Landung wartet die Erinnerung (kommt das Tier von selbst, kommt nichts)
local AFTER_WINDOW = 90 -- so lange nach einer Landung gilt eine Klippe in der Nähe als schon gewarnt
local REARM_SECONDS = 120 -- so lange nicht mehr in der Nähe gesehen: wieder scharf (man ritt weg und kam zurück, beritten wird keine Position gelesen)
local SHOW_ASK = 20 -- Sekunden, die die Frage zu sehen ist
local SHOW_NOTE = 12 -- Sekunden, die Warnung und Erinnerung zu sehen sind
local FRAME_W = 400
local PAD = 12

local PRIORITY = { after = 1, warn = 2, ask = 3 } -- die Landung (3) geht vor der Warnung, beide vor der Frage (2)

local ui
local pump

-- Zustand dieser Sitzung (nichts davon wird gespeichert)
-- warned[klippe] = Zeitpunkt, zu dem man zuletzt gewarnt oder in ihrer Nähe war
local S = { petSeenAt = nil, warned = {}, declined = {}, afterUntil = nil, settling = false, settleToken = 0, pendingFall = nil, sizes = {} }
-- Was der Wächter gerade verfolgt (wird bei jedem Start und Stopp geleert)
local W = {}

local function resetTracking()
  W = { fallStart = nil, fallFrom = nil, fallHadPet = false, lastPos = nil, posAt = nil, petState = nil }
end
resetTracking()

local function isNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function clock()
  if type(GetTime) == "function" then
    local ok, value = pcall(GetTime)
    if ok and isNumber(value) then
      return value
    end
  end
  return 0
end

local function stamp()
  return (type(time) == "function") and time() or 0
end

function PetCliff.enabled()
  local s = ns.db and ns.db.settings
  return not (type(s) == "table" and s.petCliff == false)
end

---------------------------------------------------------------------------
-- Jäger?
---------------------------------------------------------------------------

-- Die Klasse ändert sich nie: sie wird beim Start gelesen (und nie im Kampf), danach gilt der gemerkte Wert (so liest ein Ladebildschirm nichts)
function PetCliff.refreshClass()
  if ns.inCombat() then
    return
  end
  local token = Compat.classToken()
  if not token then
    local rec = ns.Snapshot and ns.Snapshot.myRecord and ns.Snapshot.myRecord() or nil
    token = type(rec) == "table" and type(rec.class) == "string" and rec.class ~= "" and rec.class or nil
  end
  if token then
    PetCliff.hunter = (token == "HUNTER")
  end
end

function PetCliff.isHunter()
  if PetCliff.hunter == nil then
    PetCliff.refreshClass()
  end
  return PetCliff.hunter == true
end

---------------------------------------------------------------------------
-- Der Knopf (Makro aus den Zaubernamen des Spiels)
---------------------------------------------------------------------------

-- Ein Zaubername darf nichts enthalten, was das Makro durcheinanderbringt
local function cleanName(name)
  if type(name) ~= "string" or name == "" or string.find(name, "[;\r\n|%[%]]") then
    return nil
  end
  return name
end

local function spellNames()
  return cleanName(Compat.spellName(SPELL_DISMISS)), cleanName(Compat.spellName(SPELL_CALL)), cleanName(Compat.spellName(SPELL_REVIVE))
end

-- "/cast [@pet,dead] <Wiederbeleben>; [pet,nocombat] <Freigeben>; [nopet] <Rufen>". Fehlt ein Name, entfällt nur dieser Teil; fehlen Freigeben oder
-- Rufen, bleibt das Makro leer.
function PetCliff.macroText()
  local dismiss, call, revive = spellNames()
  if not dismiss or not call then
    return ""
  end
  local parts = {}
  if revive then
    parts[#parts + 1] = "[@pet,dead] " .. revive
  end
  parts[#parts + 1] = "[pet,nocombat] " .. dismiss
  parts[#parts + 1] = "[nopet] " .. call
  local text = "/cast " .. table.concat(parts, "; ")
  if #text > MACRO_MAX then
    return ""
  end
  return text
end

local function createButton()
  local ok, button = pcall(CreateFrame, "Button", BUTTON_NAME, UIParent, "SecureActionButtonTemplate")
  if not ok or type(button) ~= "table" then
    return nil
  end
  -- Annahme, im Spiel prüfen: das Spiel nimmt je nach Einstellung den Druck oder das Loslassen der Taste
  pcall(button.RegisterForClicks, button, "AnyUp", "AnyDown")
  pcall(button.SetSize, button, 1, 1)
  pcall(button.SetPoint, button, "TOPLEFT", UIParent, "TOPLEFT", 0, 0)
  pcall(button.SetAlpha, button, 0) -- unsichtbar
  pcall(button.EnableMouse, button, false)
  return button
end

-- Legt den Knopf an (nur außerhalb des Kampfs) und füllt ihn (nur für Jäger, nur wenn sich der Text ändert). Im Kampf: danach.
function PetCliff.refreshButton()
  if ns.inCombat() then
    ns.afterCombat(PetCliff.refreshButton)
    return
  end
  if not PetCliff.button then
    PetCliff.button = createButton()
  end
  local button = PetCliff.button
  if not button or not PetCliff.isHunter() then
    return
  end
  local text = PetCliff.macroText()
  if PetCliff.filled and text == PetCliff.macro then
    return
  end
  pcall(button.SetAttribute, button, "type", "macro")
  pcall(button.SetAttribute, button, "macrotext", text)
  PetCliff.macro, PetCliff.filled = text, true
end

---------------------------------------------------------------------------
-- Gemerkte Klippen
---------------------------------------------------------------------------

local function validCliff(c)
  return type(c) == "table" and isNumber(c.map) and isNumber(c.x) and isNumber(c.y) and c.x >= 0 and c.x <= 1 and c.y >= 0 and c.y <= 1
end

-- Alle gültigen Klippen (die Tabellen selbst); beschädigte Einträge werden übersprungen, nie ein Fehler
local function cliffList()
  local data = ns.db and ns.db.petCliffs
  local out = {}
  if type(data) == "table" then
    for _, c in ipairs(data) do
      if validCliff(c) then
        out[#out + 1] = c
      end
    end
  end
  return out
end

function PetCliff.count()
  return #cliffList()
end

-- Merkt eine Klippe (nur wenn geschrieben werden darf). Liefert die neue Klippe oder nil.
local function addCliff(map, x, y, zone)
  if ns.dbReadOnly or not ns.db then
    return nil
  end
  if type(ns.db.petCliffs) ~= "table" then
    ns.db.petCliffs = {}
  end
  local list = ns.db.petCliffs
  local c = { map = map, x = x, y = y, zone = zone, at = stamp() }
  list[#list + 1] = c
  while #list > MAX_CLIFFS do
    table.remove(list, 1) -- die älteste fällt weg
  end
  return c
end

local function removeCliff(c)
  if ns.dbReadOnly or type(ns.db) ~= "table" or type(ns.db.petCliffs) ~= "table" then
    return false
  end
  for i, entry in ipairs(ns.db.petCliffs) do
    if entry == c then
      table.remove(ns.db.petCliffs, i)
      S.warned[c] = nil
      return true
    end
  end
  return false
end

-- Abstand zweier Stellen { map, x, y }: Yard (zweiter Wert true) oder, ohne Kartengröße, Anteil der Karte (false). nil bei verschiedenen Karten.
local function distance(a, b)
  if a.map ~= b.map then
    return nil
  end
  local size = S.sizes[a.map]
  if not size then
    local w, h = Compat.mapWorldSize(a.map)
    if w and h then
      size = { w, h }
      S.sizes[a.map] = size
    end
  end
  local dx, dy = a.x - b.x, a.y - b.y
  if size then
    return math.sqrt((dx * size[1]) ^ 2 + (dy * size[2]) ^ 2), true
  end
  return math.sqrt(dx * dx + dy * dy), false
end

local function isNearer(a, b, yards, fraction)
  local d, inYards = distance(a, b)
  if not d then
    return false
  end
  return d < (inYards and yards or fraction)
end

local function isNear(a, b)
  return isNearer(a, b, NEAR_YARDS, NEAR_FRACTION)
end

local function cliffNear(spot)
  for _, c in ipairs(cliffList()) do
    if isNear(spot, c) then
      return true
    end
  end
  return false
end

local function declinedNear(spot)
  for _, d in ipairs(S.declined) do
    if isNear(spot, d) then
      return true
    end
  end
  return false
end

---------------------------------------------------------------------------
-- Das Feld
---------------------------------------------------------------------------

local function setButtonText(button, text)
  if button.goalhubLabel then
    button.goalhubLabel:SetText(text)
  else
    button:SetText(text)
  end
end

local function measured(fs, lo, hi)
  local h = fs.GetStringHeight and fs:GetStringHeight()
  if type(h) ~= "number" or h ~= h then
    h = lo
  end
  return math.max(lo, math.min(hi, math.ceil(h)))
end

local function build()
  local frame = CreateFrame("Frame", "GoalHubPetCliff", UIParent)
  frame:SetSize(FRAME_W, 90)
  -- unter der Bildschirmmitte: weder auf den kleinen Meldungen oben (Actions/Toast.lua) noch auf "Ziel erreicht" (Mitte +160) noch auf dem Feld
  -- "Ruf-Ziel anlegen" (Goals/RepOffer.lua, ab Mitte +100 nach unten, höchstens etwa 140 hoch)
  frame:SetPoint("TOP", UIParent, "CENTER", 0, -90)
  pcall(frame.SetFrameStrata, frame, "HIGH")
  frame:EnableMouse(true)
  local win = Theme.window(frame, { alpha = 0.95, noFade = true })
  local parts = { frame = frame, win = win }
  parts.text = Theme.text(frame, "bodyStrong")
  parts.text:SetWidth(FRAME_W - 2 * PAD)
  pcall(parts.text.SetWordWrap, parts.text, true)
  pcall(parts.text.SetMaxLines, parts.text, 3)
  parts.hint = Theme.text(frame, "line")
  parts.hint:SetWidth(FRAME_W - 2 * PAD)
  pcall(parts.hint.SetWordWrap, parts.hint, true)
  pcall(parts.hint.SetMaxLines, parts.hint, 2)
  parts.yes = Theme.button(frame, 170, 22, Act.click(function()
    ns.safe("petcliff:yes", PetCliff.accept)
  end), "primary")
  parts.yes:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 10)
  parts.no = Theme.button(frame, 150, 22, Act.click(function()
    ns.safe("petcliff:no", PetCliff.decline)
  end), "normal")
  parts.no:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 10)
  parts.forget = Theme.button(frame, 170, 20, Act.click(function()
    ns.safe("petcliff:forget", PetCliff.forget)
  end), "normal")
  parts.forget:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 10)
  parts.fade = Theme.fadeIn(frame, 0.25)
  frame:Hide()
  return parts
end

local function keyHint()
  local key = Compat.bindingKey(BINDING)
  if key then
    return string.format(L.petCliffKey, key)
  end
  return L.petCliffNoKey
end

-- Die Texte zu dem, was gezeigt wird (jedes Mal neu: nach einer Sprachumstellung, nach neuem Zaubernamen)
local function compose(data)
  local dismiss, call, revive = spellNames()
  local usable = dismiss ~= nil and call ~= nil -- sonst bleibt das Makro leer: die Taste geht nicht
  if data.kind == "ask" then
    return L.petCliffAsk, nil
  elseif data.kind == "warn" then
    if usable then
      return string.format(L.petCliffWarn, dismiss), keyHint()
    end
    return L.petCliffWarnNo, nil
  end
  if data.dead then
    if usable and revive then
      return string.format(L.petCliffAfterDead, revive), keyHint()
    end
    return L.petCliffAfterNo, nil
  end
  if usable then
    return string.format(L.petCliffAfter, call), keyHint()
  end
  return L.petCliffAfterNo, nil
end

local function apply(data)
  local text, hint = compose(data)
  ui.text:SetText(text)
  ui.text:ClearAllPoints()
  ui.text:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", PAD, -10)
  local y = -10 - measured(ui.text, 14, 45) - 4
  if hint then
    ui.hint:SetText(hint)
    ui.hint:ClearAllPoints()
    ui.hint:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", PAD, y)
    ui.hint:Show()
    y = y - measured(ui.hint, 13, 30) - 2
  else
    ui.hint:SetText("")
    ui.hint:Hide()
  end
  local ask = data.kind == "ask"
  local warn = data.kind == "warn" and not ns.dbReadOnly
  setButtonText(ui.yes, L.petCliffSave)
  setButtonText(ui.no, L.petCliffNo)
  setButtonText(ui.forget, L.petCliffForget)
  ui.yes:SetShown(ask)
  ui.no:SetShown(ask)
  ui.forget:SetShown(warn)
  local below = (ask and 22 + 10) or (warn and 20 + 10) or 0
  ui.frame:SetHeight(math.max(54, (-y) + 8 + below))
end

local function closeField()
  PetCliff.showGen = PetCliff.showGen + 1
  PetCliff.current = nil
  if ui then
    ui.frame:Hide()
  end
end

local function insertSorted(entry)
  local q = PetCliff.queue
  local at = #q + 1
  for i, other in ipairs(q) do
    if PRIORITY[other.kind] > PRIORITY[entry.kind] then
      at = i
      break
    end
  end
  table.insert(q, at, entry)
end

-- Das Feld weicht (Kampf, wichtigere Meldung): eine Frage kommt später noch einmal, Warnung und Erinnerung sind dann überholt
local function giveWay()
  local data = PetCliff.current
  closeField()
  if data and data.kind == "ask" then
    insertSorted(data)
  end
end

local function show(data)
  local ok, built = pcall(function()
    if not ui then
      ui = build()
      PetCliff.ui = ui
    end
    return ui
  end)
  if not ok or not built then
    return false
  end
  PetCliff.current = data
  apply(data)
  ui.frame:Show()
  ui.fade()
  PetCliff.shows = PetCliff.shows + 1
  PetCliff.showGen = PetCliff.showGen + 1
  local generation = PetCliff.showGen
  ns.after(data.kind == "ask" and SHOW_ASK or SHOW_NOTE, function()
    if generation == PetCliff.showGen and PetCliff.current == data then
      PetCliff.timeout()
    end
  end)
  return true
end

-- Was jetzt noch gezeigt werden darf (alles wird beim Zeigen noch einmal geprüft), oder nil
local function prepare(entry)
  local now = clock()
  if ns.inCombat() or not PetCliff.enabled() or not PetCliff.isHunter() then
    return nil
  end
  if entry.kind == "ask" then
    if ns.dbReadOnly or now - entry.at > ASK_MAX_AGE or declinedNear(entry) or cliffNear(entry) then
      return nil
    end
    return entry
  elseif entry.kind == "warn" then
    if now - entry.at > SHOW_NOTE or not validCliff(entry.cliff) or Compat.petState() ~= "alive" then
      return nil
    end
    for _, c in ipairs(cliffList()) do
      if c == entry.cliff then
        return entry
      end
    end
    return nil
  end
  local pet = Compat.petState()
  if (pet ~= "none" and pet ~= "dead") or now - entry.at > SHOW_NOTE then
    return nil -- das Tier ist (wieder) da oder nicht lesbar
  end
  entry.dead = (pet == "dead")
  return entry
end

function pump()
  if PetCliff.current or #PetCliff.queue == 0 or S.settling then
    return
  end
  if ns.inCombat() then
    ns.afterCombat(pump) -- im Kampf bleibt das Feld zu
    return
  end
  if not PetCliff.enabled() then
    PetCliff.queue = {}
    return
  end
  while #PetCliff.queue > 0 do
    local entry = table.remove(PetCliff.queue, 1)
    local data = prepare(entry)
    if data and show(data) then
      return
    end
  end
end

local function sameEntry(a, b)
  if a.kind ~= b.kind then
    return false
  end
  if a.kind == "warn" then
    return a.cliff == b.cliff
  elseif a.kind == "ask" then
    return isNear(a, b)
  end
  return true
end

local function enqueue(entry)
  local current = PetCliff.current
  if current and sameEntry(current, entry) then
    return
  end
  for _, queued in ipairs(PetCliff.queue) do
    if sameEntry(queued, entry) then
      return
    end
  end
  insertSorted(entry)
  if current and PRIORITY[entry.kind] < PRIORITY[current.kind] then
    giveWay() -- die Landung geht vor Fragen: die Frage wartet in der Reihe und kommt danach
  end
  pump()
end

local function note(text)
  if ns.Toast and ns.Toast.note then
    ns.Toast.note(text)
  else
    ns.print(text)
  end
end

---------------------------------------------------------------------------
-- Antworten
---------------------------------------------------------------------------

-- "Merken": die Absprungstelle (nicht die Landestelle) wird gespeichert
function PetCliff.accept()
  local data = PetCliff.current
  if not data or data.kind ~= "ask" then
    return
  end
  closeField()
  local c = addCliff(data.map, data.x, data.y, data.zone)
  if c then
    S.warned[c] = clock() -- man steht gerade nicht davor: erst nach einer neuen Annäherung warnen
    note(L.petCliffSaved)
  else
    ns.print(L.petCliffReadOnly)
  end
  pump()
end

-- "Nein danke" oder Ablauf der Zeit: an dieser Stelle in dieser Sitzung nicht noch einmal fragen
function PetCliff.decline()
  local data = PetCliff.current
  if not data or data.kind ~= "ask" then
    return
  end
  closeField()
  S.declined[#S.declined + 1] = { map = data.map, x = data.x, y = data.y }
  pump()
end

-- "Stelle vergessen": löscht genau diese Klippe
function PetCliff.forget()
  local data = PetCliff.current
  if not data or data.kind ~= "warn" then
    return
  end
  closeField()
  if removeCliff(data.cliff) then
    note(L.petCliffForgot)
  else
    ns.print(L.petCliffReadOnly)
  end
  pump()
end

function PetCliff.timeout()
  local data = PetCliff.current
  if not data then
    return
  end
  if data.kind == "ask" then
    PetCliff.decline()
  else
    closeField()
    pump()
  end
end

---------------------------------------------------------------------------
-- Der Wächter
---------------------------------------------------------------------------

local function recentPosition(now)
  local p = W.lastPos
  if p and now - p.t <= MAX_POS_AGE then
    return p
  end
  return nil
end

local function afterLandingActive(now)
  return S.afterUntil ~= nil and now < S.afterUntil
end

-- Nach der Frist: kommt das Tier nicht von selbst, nennt das Feld den Zauber zum Rufen (oder Wiederbeleben)
local function settle(token)
  if token ~= S.settleToken then
    return
  end
  S.settling = false
  if S.remind and PetCliff.enabled() and not ns.inCombat() and PetCliff.isHunter() and Compat.travelBlock() == nil then
    local pet = Compat.petState()
    if pet == "none" or pet == "dead" then
      enqueue({ kind = "after", at = clock(), dead = (pet == "dead") })
    end
  end
  S.remind = false
  pump()
end

-- Eine Landung nach einem tiefen Sturz. from: die Absprungstelle (oder nil), hadPet: der Begleiter war beim Absprung da.
local function landed(now, from, hadPet)
  S.afterUntil = now + AFTER_WINDOW
  if from then
    for _, c in ipairs(cliffList()) do
      if isNear(from, c) then
        S.warned[c] = now -- die Klippe ist schon gewarnt: unten nach dem Rufen soll nichts Falsches kommen
      end
    end
  end
  if Compat.playerState("dead") ~= false then
    return -- tot oder nicht lesbar: nichts
  end
  local ask = hadPet and from ~= nil and not ns.dbReadOnly and not cliffNear(from) and not declinedNear(from)
  local remind = S.petSeenAt ~= nil and now - S.petSeenAt <= RECENT_PET
  if not ask and not remind then
    return
  end
  S.settling = true
  S.settleToken = S.settleToken + 1
  S.remind = remind
  local token = S.settleToken
  if ask then
    enqueue({ kind = "ask", map = from.map, x = from.x, y = from.y, at = now, zone = Compat.zoneName() })
  end
  if not ns.after(AFTER_DELAY, function()
    settle(token)
  end) then
    settle(token)
  end
end

-- Nähe zu gemerkten Klippen (alle mit der Position des Spielers, höchstens einmal je Sekunde)
local function checkCliffs(pos, now)
  local nearest, nearestD
  local current = PetCliff.current
  for _, c in ipairs(cliffList()) do
    local d, inYards = distance(pos, c)
    if not d then
      S.warned[c] = nil -- andere Karte: weit weg
    else
      local far = d > (inYards and FAR_YARDS or FAR_FRACTION)
      local near = d < (inYards and NEAR_YARDS or NEAR_FRACTION)
      local seen = S.warned[c]
      if far or (seen and now - seen > REARM_SECONDS) then
        S.warned[c], seen = nil, nil -- erst jetzt wieder scharf
      end
      if seen then
        S.warned[c] = now -- noch in der Nähe
      elseif near then
        S.warned[c] = now -- einmal je Annäherung
        if not afterLandingActive(now) and (not nearestD or d < nearestD) then
          nearest, nearestD = c, d
        end
      end
      if far and current and current.kind == "warn" and current.cliff == c then
        closeField()
        current = nil
      end
    end
  end
  if current and current.kind == "warn" and (not validCliff(current.cliff) or current.cliff.map ~= pos.map) then
    closeField()
  end
  if nearest then
    enqueue({ kind = "warn", cliff = nearest, at = now })
  end
end

-- Das Feld folgt dem Begleiter: die Warnung verschwindet, sobald er weg ist; die Erinnerung, sobald er da ist
local function followPet(pet)
  local current = PetCliff.current
  if not current then
    return
  end
  if (current.kind == "warn" and pet ~= "alive") or (current.kind == "after" and pet == "alive") then
    closeField()
    pump()
  end
end

local function watchPet(now)
  local pet = Compat.petState()
  W.petState = pet
  if pet == "alive" then
    S.petSeenAt = now
  end
  followPet(pet)
  if W.posAt and now - W.posAt < POS_INTERVAL then
    return
  end
  W.posAt = now
  if pet ~= "alive" or Compat.travelBlock() ~= nil then
    W.lastPos = nil
    return
  end
  local map, x, y = Compat.playerMapPosition()
  if not map then
    W.lastPos = nil
    return
  end
  W.lastPos = { map = map, x = x, y = y, t = now }
  checkCliffs(W.lastPos, now)
end

local function sample()
  local now = clock()
  local falling = Compat.isFalling()
  if falling == nil then
    return -- unlesbar: nichts tun
  end
  if falling then
    if not W.fallStart then
      if Compat.travelBlock() ~= nil then
        return -- beritten, auf einem Flug, fliegend, schwimmend, tot (oder nicht lesbar): kein Sturz im Sinn der Hilfe
      end
      W.fallStart = now
      W.fallFrom = recentPosition(now)
      W.fallHadPet = (W.petState == "alive")
    end
    return
  end
  if W.fallStart then
    local seconds = now - W.fallStart
    local from, hadPet = W.fallFrom, W.fallHadPet
    W.fallStart, W.fallFrom, W.fallHadPet = nil, nil, false
    if seconds >= FALL_SECONDS then
      landed(now, from, hadPet)
    end
  end
  watchPet(now)
end

-- Darf der Wächter laufen? Nur Jäger, Einstellung an, außerhalb von Instanzen (nicht lesbar zählt wie "nein")
function PetCliff.canWatch()
  if not PetCliff.enabled() or not PetCliff.isHunter() then
    return false
  end
  return Compat.inInstance() == false
end

local function stopWatch()
  PetCliff.running = false
  PetCliff.generation = PetCliff.generation + 1 -- ein noch wartender Takt läuft ins Leere
  resetTracking()
end

local function tick(generation)
  if generation ~= PetCliff.generation or not PetCliff.running then
    return
  end
  if ns.inCombat() or not PetCliff.canWatch() then
    stopWatch()
    return
  end
  PetCliff.ticks = PetCliff.ticks + 1
  ns.safe("petcliff:tick", sample)
  if generation ~= PetCliff.generation or not PetCliff.running then
    return
  end
  if not ns.after(TICK, function()
    tick(generation)
  end) then
    PetCliff.running = false
  end
end

local function startWatch()
  if PetCliff.running then
    return -- nie zwei Takte
  end
  PetCliff.running = true
  PetCliff.generation = PetCliff.generation + 1
  resetTracking()
  local generation = PetCliff.generation
  if not ns.after(TICK, function()
    tick(generation)
  end) then
    PetCliff.running = false
  end
end

-- Startet oder stoppt den Takt je nach Lage (nie im Kampf: dort liest GoalHub nichts, das Kampfende holt es nach)
function PetCliff.evaluate()
  if ns.inCombat() then
    return
  end
  if PetCliff.canWatch() then
    startWatch()
  else
    stopWatch()
  end
end

-- Einstellung "Klippen-Hilfe für Jäger": Ausschalten schließt das Feld und stoppt den Takt (die Taste bleibt nutzbar)
function PetCliff.set(on)
  if ns.db and type(ns.db.settings) == "table" then
    ns.db.settings.petCliff = on and true or false
  end
  if on then
    PetCliff.evaluate()
  else
    PetCliff.queue = {}
    S.settling, S.settleToken, S.remind = false, S.settleToken + 1, false
    closeField()
    stopWatch()
  end
end

---------------------------------------------------------------------------
-- Befehl /goalhub klippe
---------------------------------------------------------------------------

local function state()
  ns.print(PetCliff.enabled() and L.petCliffCmdOn or L.petCliffCmdOff)
  ns.print(string.format(L.petCliffCmdCount, PetCliff.count()))
  local key = Compat.bindingKey(BINDING)
  ns.print(key and string.format(L.petCliffCmdKey, key) or L.petCliffNoKey)
  if PetCliff.macroText() == "" then
    ns.print(L.petCliffCmdNoSpell)
  end
  ns.print(L.petCliffCmdHeight)
end

local function saveHere()
  if ns.dbReadOnly then
    ns.print(L.petCliffReadOnly)
    return
  end
  local map, x, y = Compat.playerMapPosition()
  if not map then
    ns.print(L.petCliffNoPos)
    return
  end
  if cliffNear({ map = map, x = x, y = y }) then
    ns.print(L.petCliffHereHave)
    return
  end
  local c = addCliff(map, x, y, Compat.zoneName())
  if c then
    S.warned[c] = clock()
    ns.print(L.petCliffHere)
  else
    ns.print(L.petCliffReadOnly)
  end
end

local function removeNearest()
  if ns.dbReadOnly then
    ns.print(L.petCliffReadOnly)
    return
  end
  local map, x, y = Compat.playerMapPosition()
  if not map then
    ns.print(L.petCliffNoPos)
    return
  end
  local here, best, bestD = { map = map, x = x, y = y }, nil, nil
  for _, c in ipairs(cliffList()) do
    local d, inYards = distance(here, c)
    if d and d <= (inYards and FAR_YARDS or FAR_FRACTION) and (not bestD or d < bestD) then
      best, bestD = c, d
    end
  end
  if best and removeCliff(best) then
    ns.print(L.petCliffGone)
  else
    ns.print(L.petCliffGoneNone)
  end
end

-- /goalhub klippe [merken | weg | an | aus]  (englisch: cliff [save | remove | on | off])
function PetCliff.command(arg)
  arg = string.lower(tostring(arg or ""))
  if ns.inCombat() then
    ns.print(L.petCliffCombat)
    return
  end
  if not PetCliff.isHunter() then
    ns.print(L.petCliffOnlyHunter)
    return
  end
  if arg == "merken" or arg == "save" then
    saveHere()
    return
  elseif arg == "weg" or arg == "remove" then
    removeNearest()
    return
  elseif arg == "an" or arg == "on" then
    PetCliff.set(true)
  elseif arg == "aus" or arg == "off" then
    PetCliff.set(false)
  end
  state()
end

-- Für die Diagnose
function PetCliff.summary()
  local dismiss, call, revive = Compat.spellName(SPELL_DISMISS), Compat.spellName(SPELL_CALL), Compat.spellName(SPELL_REVIVE)
  local key = Compat.bindingKey(BINDING)
  return string.format("enabled=%s hunter=%s spells=%s/%s/%s falling=%s pos=%s cliffs=%d key=%s pet=%s", tostring(PetCliff.enabled()),
    tostring(PetCliff.isHunter()), dismiss or "?", call or "?", revive or "?", Compat.has("IsFalling") and "yes" or "no",
    Compat.playerMapPosition() ~= nil and "yes" or "no", PetCliff.count(), key or "-", Compat.petState() == "alive" and "yes" or "no")
end

---------------------------------------------------------------------------
-- Ereignisse
---------------------------------------------------------------------------

-- Annahme, im Spiel prüfen: PLAYER_ENTERING_WORLD kommt auch bei Instanzwechseln; nur das Einloggen und Neuladen liest Klasse und Zaubernamen neu
ns.addHook("enterWorld", function(start)
  if start then
    PetCliff.refreshClass()
    PetCliff.refreshButton()
  end
  PetCliff.evaluate()
end)

ns.addHook("combatStart", function()
  local now = clock()
  -- Beginnt der Kampf mitten in einem tiefen Sturz, wird er nach dem Kampf wie eine Landung behandelt (höchstens 2 Minuten alt)
  if PetCliff.running and W.fallStart and now - W.fallStart >= FALL_SECONDS then
    S.pendingFall = { from = W.fallFrom, hadPet = W.fallHadPet, at = now }
  else
    S.pendingFall = nil
  end
  stopWatch()
  S.settling, S.settleToken, S.remind = false, S.settleToken + 1, false
  local queue = {}
  for _, entry in ipairs(PetCliff.queue) do
    if entry.kind == "ask" then
      queue[#queue + 1] = entry -- nur die Frage kommt nach dem Kampf noch einmal
    end
  end
  PetCliff.queue = queue
  giveWay()
end)

ns.addHook("combatEnd", function()
  local pending = S.pendingFall
  S.pendingFall = nil
  PetCliff.evaluate()
  local now = clock()
  if pending and now - pending.at <= ASK_MAX_AGE and PetCliff.canWatch() then
    landed(now, pending.from, pending.hadPet)
  end
  pump()
end)

-- Sprachumstellung: ein offenes Feld wird neu beschriftet (nie alte Texte stehen lassen)
ns.addHook("language", function()
  local data = PetCliff.current
  if ui and data and ui.frame:IsShown() and not ns.inCombat() then
    apply(data)
  end
end)

local handlers = {}

-- Neue Zauber: der Name im Makro kann sich ändern (im Kampf wartet es)
function handlers.SPELLS_CHANGED()
  PetCliff.refreshButton()
end

local eventFrame

ns.addHook("init", function()
  if not eventFrame then
    eventFrame = ns.Act.newEventFrame("petcliff", handlers)
    ns.Act.setEvents(eventFrame, { "SPELLS_CHANGED" }, true)
  end
end)
