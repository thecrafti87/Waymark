local ADDON, ns = ...

-- Ruf-Ziel mit einem Klick (0.30.0): Die Zahlen "noch X AVs" / "noch X Gegner" (Goals/Battlegrounds.lua, Goals/RepGains.lua) stehen erst am Ziel, wenn es ein
-- Ruf-Ziel gibt. Darum fragt GoalHub je Charakter und Fraktion EINMAL "Ruf-Ziel bis Ehrfürchtig anlegen?"; ein Klick legt es an.
--
-- Wann gefragt wird (RepOffer.consider, aufgerufen von den Messungen, immer über ns.safe, nie darf das die Messung stören):
--   "match": ein Schlachtfeld-Match ist gemessen (mindestens ein eigener Lauf),
--   "kills": für eine Fraktion sind mindestens 10 Gegner gemessen,
--   "turn":  eine Abgabe ist als wiederholbar gemessen (mindestens 2-mal abgegeben).
-- Die Schwellen werden hier aus den gespeicherten Daten (rec.bg, rec.repGains) geprüft, nicht aus dem Aufruf; beschädigte Daten ergeben nie einen Fehler.
-- Nicht gefragt wird, wenn: die Einstellung aus ist (settings.repOffer == false), ns.dbReadOnly gilt, schon gefragt wurde (rec.repOffer = { [Fraktion] = Zeit },
--   gilt erst, wenn das Feld wirklich zu sehen war), es für diesen Charakter schon ein langfristiges Ruf-Ziel für die Fraktion gibt, der Ruf nicht lesbar oder
--   schon Ehrfürchtig ist oder Goals.create (dryRun) das Ziel ablehnt. Alle diese Bedingungen werden beim Zeigen noch einmal geprüft.
-- Das Feld: eigener Rahmen oben in der Mitte (über der Bildschirmmitte, unter den Meldungen aus Actions/Toast.lua), 30 Sekunden lang. Mehrere Fraktionen
-- kommen nacheinander (Warteschlange, keine doppelt). Im Kampf bleibt es zu und kommt danach wieder; im Schlachtfeld wartet es, bis man draußen ist.
-- Es fängt keine Tastatur und nutzt keine geschützten Rahmen. Das Feld liest nichts im Spiel: Alles kommt aus dem Bestand und den gespeicherten Daten.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals
local Theme = ns.Theme
local Act = ns.Act

local RepOffer = { queue = {}, current = nil, generation = 0, shows = 0 }
ns.RepOffer = RepOffer

local MAX_STANDING = 8 -- Ehrfürchtig
local MIN_KILLS = 10 -- so viele gemessene Gegner, bevor gefragt wird
local MIN_TURNINS = 2 -- so oft muss dieselbe Abgabe gemessen sein
local SHOW_SECONDS = 30
local SETTLE_SECONDS = 2 -- so lange wartet das Feld nach einer Messung, bis der Bestand nachgezogen hat
local FRAME_W = 400
local PAD = 12
local ui

local function isNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function stamp()
  return (type(time) == "function") and time() or 0
end

local function myRec()
  return ns.Snapshot and ns.Snapshot.myRecord and ns.Snapshot.myRecord() or nil
end

function RepOffer.enabled()
  local s = ns.db and ns.db.settings
  return not (type(s) == "table" and s.repOffer == false)
end

---------------------------------------------------------------------------
-- Gespeichertes und Schwellen
---------------------------------------------------------------------------

local function asked(rec, factionID)
  local data = type(rec) == "table" and rec.repOffer or nil
  if type(data) ~= "table" then
    return false
  end
  local value = data[factionID]
  return value ~= nil and value ~= false
end

local function askedCount(rec)
  local data = type(rec) == "table" and rec.repOffer or nil
  local n = 0
  if type(data) == "table" then
    for id, value in pairs(data) do
      if isNumber(id) and value ~= nil and value ~= false then
        n = n + 1
      end
    end
  end
  return n
end

-- Merkt, dass gefragt wurde (nur wenn geschrieben werden darf)
local function markAsked(rec, factionID)
  if type(rec) ~= "table" or ns.dbReadOnly then
    return false
  end
  if type(rec.repOffer) ~= "table" then
    rec.repOffer = {}
  end
  rec.repOffer[factionID] = stamp()
  return true
end

-- Wie viele Gegner sind für die Fraktion gemessen? (Summe der gültigen Einträge in rec.repGains.kills)
local function killsMeasured(rec, factionID)
  local data = type(rec) == "table" and rec.repGains or nil
  local all = type(data) == "table" and data.kills or nil
  local list = type(all) == "table" and all[factionID] or nil
  local sum = 0
  if type(list) == "table" then
    for _, entry in ipairs(list) do
      if type(entry) == "table" and isNumber(entry.gain) and entry.gain > 0 and isNumber(entry.n) and entry.n >= 1 then
        sum = sum + entry.n
      end
    end
  end
  return sum
end

-- Gibt es eine Abgabe, die mindestens 2-mal gemessen ist (Ruf über 0, mit Gegenständen)?
local function repeatableTurnin(rec, factionID)
  local data = type(rec) == "table" and rec.repGains or nil
  local all = type(data) == "table" and data.turnins or nil
  local quests = type(all) == "table" and all[factionID] or nil
  if type(quests) ~= "table" then
    return false
  end
  for _, entry in pairs(quests) do
    if type(entry) == "table" and isNumber(entry.gain) and entry.gain > 0 and isNumber(entry.times) and entry.times >= MIN_TURNINS
      and type(entry.items) == "table" then
      for _, item in ipairs(entry.items) do
        if type(item) == "table" and isNumber(item.id) and isNumber(item.count) and item.count > 0 then
          return true
        end
      end
    end
  end
  return false
end

-- Die Fraktionen, für die es gespeicherte Messungen der Art gibt (für den Aufruf ohne Fraktion)
local function storedIds(rec, reason)
  local data = type(rec) == "table" and rec.repGains or nil
  local all = type(data) == "table" and (reason == "kills" and data.kills or reason == "turn" and data.turnins) or nil
  local out = {}
  if type(all) == "table" then
    for id in pairs(all) do
      if isNumber(id) then
        out[#out + 1] = id
      end
    end
    table.sort(out)
  end
  return out
end

local function reached(rec, factionID, reason)
  if reason == "match" then
    if not ns.Battlegrounds or not ns.Battlegrounds.byFaction(factionID) then
      return false
    end
    local _, runs = ns.Battlegrounds.average(rec, factionID)
    return isNumber(runs) and runs >= 1
  elseif reason == "kills" then
    return killsMeasured(rec, factionID) >= MIN_KILLS
  elseif reason == "turn" then
    return repeatableTurnin(rec, factionID)
  end
  return false
end

-- Hat dieser Charakter schon ein langfristiges Ruf-Ziel für die Fraktion?
local function hasLongGoal(factionID)
  local list = ns.db and type(ns.db.goals) == "table" and ns.db.goals or {}
  local me = ns.charKey()
  for _, goal in ipairs(list) do
    if type(goal) == "table" and goal.id == "reputation" and goal.param == factionID and goal.span ~= "today"
      and (goal.char == me or goal.char == "*") then
      return true
    end
  end
  return false
end

local function queued(factionID)
  if RepOffer.current and RepOffer.current.id == factionID then
    return true
  end
  for _, entry in ipairs(RepOffer.queue) do
    if entry.id == factionID then
      return true
    end
  end
  return false
end

---------------------------------------------------------------------------
-- Prüfung beim Zeigen
---------------------------------------------------------------------------

-- Der Kurztext der Rechnung zu einem Ruf-Ziel bis Ehrfürchtig, oder nil (keine Rechnung). Das Ziel ist nur ein Entwurf (dryRun), nichts wird gespeichert.
local function calcText(draft)
  if type(draft) ~= "table" or not ns.Eta then
    return nil
  end
  local result = { target = MAX_STANDING }
  local info
  if ns.Battlegrounds and ns.Battlegrounds.byFaction(draft.param) then
    local ok, value = ns.safe("repoffer:bg", ns.Battlegrounds.forGoal, draft, result)
    info = ok and value or nil
  elseif ns.RepGains then
    local ok, value = ns.safe("repoffer:rep", ns.RepGains.forGoal, draft, result)
    info = ok and value or nil
  end
  if type(info) ~= "table" then
    return nil
  end
  local ok, text = ns.safe("repoffer:short", ns.Eta.shortText, info)
  if ok and type(text) == "string" and text ~= "" then
    return text
  end
  return nil
end

-- Alle Bedingungen für diese Fraktion jetzt. Liefert { id, name, standing, short } oder nil. resume: das Feld war schon zu sehen (Kampf, Schlachtfeld),
-- dann zählt "schon gefragt" nicht.
local function prepare(entry)
  local id = entry.id
  if not isNumber(id) or not RepOffer.enabled() or ns.dbReadOnly or ns.inCombat() then
    return nil
  end
  local rec = myRec()
  if type(rec) ~= "table" or type(rec.reputations) ~= "table" then
    return nil
  end
  if not entry.resume and asked(rec, id) then
    return nil
  end
  if hasLongGoal(id) then
    return nil
  end
  local faction
  for _, row in ipairs(rec.reputations) do
    if type(row) == "table" and row.factionID == id then
      faction = row
      break
    end
  end
  if not faction or not isNumber(faction.standing) or faction.standing >= MAX_STANDING then
    return nil -- nicht lesbar oder schon Ehrfürchtig
  end
  local name = type(faction.name) == "string" and faction.name ~= "" and faction.name or nil
  if not name and ns.Factions and ns.Factions.byId and ns.Factions.byId[id] then
    name = ns.Factions.name(ns.Factions.byId[id])
  end
  if type(name) ~= "string" or name == "" then
    return nil
  end
  local draft = Goals.create({ id = "reputation", span = "long", param = id, target = MAX_STANDING, dryRun = true })
  if not draft then
    return nil
  end
  return { id = id, name = name, short = calcText(draft), resume = entry.resume }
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

local pump

local function build()
  local frame = CreateFrame("Frame", "GoalHubRepOffer", UIParent)
  frame:SetSize(FRAME_W, 110)
  -- über der Bildschirmmitte, unter der Meldung "Ziel erreicht" (Mitte +160) und den kleinen Meldungen oben (Actions/Toast.lua)
  frame:SetPoint("TOP", UIParent, "CENTER", 0, 100)
  pcall(frame.SetFrameStrata, frame, "HIGH")
  frame:EnableMouse(true)
  local win = Theme.window(frame, { alpha = 0.95, noFade = true })
  local parts = { frame = frame, win = win }
  parts.title = Theme.text(frame, "rowTitle")
  parts.title:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -10)
  parts.title:SetWidth(FRAME_W - 2 * PAD)
  parts.title:SetHeight(16)
  pcall(parts.title.SetWordWrap, parts.title, false)
  pcall(parts.title.SetMaxLines, parts.title, 1)
  parts.calc = Theme.text(frame, "line")
  parts.calc:SetWidth(FRAME_W - 2 * PAD)
  pcall(parts.calc.SetWordWrap, parts.calc, true)
  pcall(parts.calc.SetMaxLines, parts.calc, 2)
  parts.ask = Theme.text(frame, "line")
  parts.ask:SetWidth(FRAME_W - 2 * PAD)
  pcall(parts.ask.SetWordWrap, parts.ask, true)
  pcall(parts.ask.SetMaxLines, parts.ask, 3)
  parts.yes = Theme.button(frame, 190, 22, Act.click(function()
    ns.safe("repoffer:yes", RepOffer.accept)
  end), "primary")
  parts.yes:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 10)
  parts.no = Theme.button(frame, 150, 22, Act.click(function()
    ns.safe("repoffer:no", RepOffer.decline)
  end), "normal")
  parts.no:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 10)
  parts.fade = Theme.fadeIn(frame, 0.25)
  frame:Hide()
  return parts
end

-- Setzt Texte und Höhe nach dem Gezeigten (auch nach einer Sprachumstellung)
local function apply(data)
  local standing = Goals.standingName(MAX_STANDING)
  ui.title:SetText(data.name)
  local y = -28
  local calc = data.short
  if calc then
    ui.calc:SetText(calc)
    ui.calc:ClearAllPoints()
    ui.calc:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", PAD, y)
    ui.calc:Show()
    y = y - measured(ui.calc, 14, 28) - 2
  else
    ui.calc:SetText("")
    ui.calc:Hide()
  end
  ui.ask:SetText(string.format(L.repOfferAsk, standing))
  ui.ask:ClearAllPoints()
  ui.ask:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", PAD, y)
  y = y - measured(ui.ask, 14, 42)
  setButtonText(ui.yes, L.repOfferYes)
  setButtonText(ui.no, L.repOfferNo)
  ui.frame:SetHeight(math.max(96, (-y) + 8 + 22 + 10))
end

local function close()
  RepOffer.generation = RepOffer.generation + 1
  RepOffer.current = nil
  if ui then
    ui.frame:Hide()
  end
end

-- Das Feld weicht (Kampf, Schlachtfeld): es kommt später noch einmal, ohne dass das als zweites Fragen zählt
local function giveWay()
  local data = RepOffer.current
  close()
  if data then
    table.insert(RepOffer.queue, 1, { id = data.id, resume = true })
  end
end

local function show(data)
  local ok, built = pcall(function()
    if not ui then
      ui = build()
      RepOffer.ui = ui
    end
    return ui
  end)
  if not ok or not built then
    return false
  end
  if not data.resume then
    if not markAsked(myRec(), data.id) then
      return false -- ohne Speichern gibt es keine Frage (sonst käme sie jedes Mal wieder)
    end
  end
  RepOffer.current = data
  apply(data)
  ui.frame:Show()
  ui.fade()
  RepOffer.shows = RepOffer.shows + 1
  RepOffer.generation = RepOffer.generation + 1
  local generation = RepOffer.generation
  ns.after(SHOW_SECONDS, function()
    if generation == RepOffer.generation and RepOffer.current == data then
      RepOffer.decline() -- nach 30 Sekunden schließt es sich selbst
    end
  end)
  return true
end

-- Nimmt die nächste Fraktion aus der Warteschlange, die jetzt noch gefragt werden darf
function pump()
  if RepOffer.current or #RepOffer.queue == 0 then
    return
  end
  if ns.inCombat() then
    ns.afterCombat(pump) -- im Kampf bleibt das Feld zu
    return
  end
  local inside, kind = Compat.inInstance()
  if inside == true and kind == "pvp" then
    return -- im Schlachtfeld wartet es; beim Verlassen kommt "enterWorld"
  end
  if not RepOffer.enabled() or ns.dbReadOnly then
    RepOffer.queue = {}
    return
  end
  while #RepOffer.queue > 0 do
    local entry = table.remove(RepOffer.queue, 1)
    local data = prepare(entry)
    if data and show(data) then
      return
    end
  end
end

---------------------------------------------------------------------------
-- Antwort
---------------------------------------------------------------------------

-- "Als Ziel anlegen"
function RepOffer.accept()
  local data = RepOffer.current
  if not data then
    return
  end
  close()
  local goal, err = Goals.create({ id = "reputation", span = "long", param = data.id, target = MAX_STANDING })
  local text = goal and string.format(L.repOfferDone, data.name) or Goals.errorText(err)
  if ns.Toast and ns.Toast.note then
    ns.Toast.note(text)
  else
    ns.print(text)
  end
  pump()
end

-- "Nein danke" oder Ablauf der 30 Sekunden: nicht noch einmal fragen, ein Satz im Chat sagt, wie es später geht
function RepOffer.decline()
  local data = RepOffer.current
  if not data then
    return
  end
  close()
  ns.print(string.format(L.repOfferLater, data.name))
  pump()
end

---------------------------------------------------------------------------
-- Aufrufe von außen
---------------------------------------------------------------------------

-- Die Messungen melden hier, dass etwas gemessen wurde. factionID darf fehlen (Gegner und Abgaben: alle gemessenen Fraktionen prüfen).
function RepOffer.consider(factionID, reason)
  if not RepOffer.enabled() or ns.dbReadOnly then
    return
  end
  local rec = myRec()
  if type(rec) ~= "table" then
    return
  end
  local ids = isNumber(factionID) and { factionID } or storedIds(rec, reason)
  for _, id in ipairs(ids) do
    if reached(rec, id, reason) and not asked(rec, id) and not queued(id) and not hasLongGoal(id) then
      RepOffer.queue[#RepOffer.queue + 1] = { id = id }
    end
  end
  if #RepOffer.queue > 0 then
    -- kurz warten: der Bestand (Ruf) zieht nach der Messung noch nach, die Rechnung im Feld soll den neuen Stand nehmen
    ns.schedule("repOffer", SETTLE_SECONDS, pump)
  end
end

-- Einstellung "Ruf-Ziel vorschlagen": Ausschalten schließt ein offenes Feld und leert die Warteschlange
function RepOffer.set(on)
  if ns.db and type(ns.db.settings) == "table" then
    ns.db.settings.repOffer = on and true or false
  end
  if not on then
    RepOffer.queue = {}
    close()
  end
end

-- Für die Diagnose
function RepOffer.summary()
  local rec = myRec()
  return string.format("enabled=%s asked=%d queue=%d visible=%s", tostring(RepOffer.enabled()), askedCount(rec), #RepOffer.queue,
    tostring(ui ~= nil and ui.frame:IsShown() == true))
end

ns.addHook("combatStart", function()
  if RepOffer.current then
    giveWay() -- im Kampf bleibt das Feld zu; danach kommt es wieder
  end
end)

ns.addHook("combatEnd", function()
  pump()
end)

-- Annahme, im Spiel prüfen: PLAYER_ENTERING_WORLD kommt auch beim Betreten und Verlassen eines Schlachtfelds
ns.addHook("enterWorld", function()
  if RepOffer.current then
    local inside, kind = Compat.inInstance()
    if inside == true and kind == "pvp" then
      giveWay()
    end
  end
  if #RepOffer.queue > 0 then
    ns.schedule("repOffer", 1, pump)
  end
end)

-- Sprachumstellung: ein offenes Feld wird neu beschriftet, die Rechnung neu gerechnet (nie alte Texte stehen lassen)
ns.addHook("language", function()
  local data = RepOffer.current
  if ui and data and ui.frame:IsShown() then
    local draft = Goals.create({ id = "reputation", span = "long", param = data.id, target = MAX_STANDING, dryRun = true })
    data.short = draft and calcText(draft) or nil
    apply(data)
  end
end)
