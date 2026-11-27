local ADDON, ns = ...

-- Snapshot: hält den "Bestand" des aktuellen Charakters aktuell (Ausrüstung, Taschen, Bank, Post, Berufe, Ruf).
-- Jeder Abschnitt wird einzeln und geschützt gelesen und setzt seine Zeit in seen.<abschnitt>.
-- Im Kampf wird nichts gelesen: Ereignisse werden nur vorgemerkt und nach Kampfende nachgeholt.

local Compat = ns.Compat

local Snapshot = {}
ns.Snapshot = Snapshot

-- Ist die Bank / der Briefkasten gerade offen? Gelesen wird nur dann.
Snapshot.state = { bankOpen = false, mailOpen = false }
local state = Snapshot.state

-- Welche Ereignisse sich anmelden ließen (für die Diagnose)
Snapshot.eventStatus = {}

-- Welche Abschnitte in dieser Sitzung erfolgreich gelesen wurden (der Planer braucht das für "verschwunden")
Snapshot.sessionRead = {}

-- Ist das Quest-Log dieser Sitzung glaubwürdig? (0.11.1) Beim Einloggen liefert das Spiel das Log erst spät; ein früh gelesenes Log kann
-- leer oder unvollständig sein. Glaubwürdig erst nach dem ersten QUEST_LOG_UPDATE oder nach einer kurzen Wartezeit (5 Sekunden nach dem
-- Laden). Bis dahin sagt die Regel "Kann weg" nie "sicher". Die Wartezeit wird nur beim Fragen gemessen (kein eigener Zeitgeber, keine
-- zusätzliche Auswertung): die Fundliste merkt sich, dass sie auf das Log wartet, und rechnet beim nächsten Abruf neu (Treasures.find).
local logEventSeen = false
local LOG_WAIT_SECONDS = 5
local loadedAt = (type(GetTime) == "function") and GetTime() or nil

function Snapshot.logTrusted()
  -- 0.11.1-f: Vertrauen gibt es erst, wenn der Quest-Log in dieser Sitzung mindestens einmal gelesen wurde (alte gespeicherte Daten genügen nicht)
  if not Snapshot.sessionRead.questItems then
    return false
  end
  if logEventSeen then
    return true
  end
  if type(GetTime) ~= "function" or not loadedAt then
    return false
  end
  local ok, nowTime = pcall(GetTime)
  return ok and type(nowTime) == "number" and nowTime - loadedAt >= LOG_WAIT_SECONDS
end

local DEBOUNCE_SECONDS = 0.5
local MAX_RECIPES = 600
local MAX_KEPT_RECIPES = 150
local MAX_BOOK = 1500 -- 0.16.1: gemerkte Rezepte (herstellbare Gegenstände) im ganzen Konto
local MAX_BOOK_REAGENTS = 12 -- Zutaten je gemerktem Rezept
local MAX_MAIL = 100

local function now()
  return (type(time) == "function") and time() or 0
end

-- Der Datensatz des aktuellen Charakters (wird bei Bedarf angelegt)
local function myRecord()
  local key = ns.charKey()
  if not key or not ns.db then
    return nil
  end
  local rec = ns.db.chars[key]
  if not rec then
    rec = {}
    ns.db.chars[key] = rec
  end
  rec.seen = rec.seen or {}
  return rec
end
Snapshot.myRecord = myRecord

---------------------------------------------------------------------------
-- Abschnitte lesen. Jede Funktion liefert true, wenn sie etwas gelesen hat.
---------------------------------------------------------------------------

local readers = {}

function readers.basics(rec)
  local ok, name = Compat.try("UnitName", "player")
  rec.name = ok and Compat.str(name) or rec.name
  local okRealm, realm = Compat.try("GetRealmName")
  rec.realm = okRealm and Compat.str(realm) or rec.realm
  local okClass, _, token = Compat.try("UnitClass", "player")
  rec.class = okClass and Compat.str(token) or rec.class
  local okLevel, level = Compat.try("UnitLevel", "player")
  rec.level = okLevel and Compat.num(level) or rec.level
  local okFaction, faction = Compat.try("UnitFactionGroup", "player")
  rec.faction = okFaction and Compat.str(faction) or rec.faction
  local okMoney, money = Compat.try("GetMoney")
  rec.money = okMoney and Compat.num(money) or rec.money
  -- Erfahrung der aktuellen Stufe (0.6.0, Ziel "Stufe"): Erfahrung und Höchstwert, geheime Werte werden zu nil
  local xp, xpMax = Compat.experience()
  rec.xp = xp or rec.xp
  rec.xpMax = xpMax or rec.xpMax
  -- Ehrenhafte Siege (0.6.0, Ziel "Ehre"). Das Spiel zählt sie je Sitzung und fängt nach dem Einloggen bei 0 an:
  -- GoalHub führt eine eigene Gesamtzahl (honorTotal) über Sitzungen hinweg. Annahme, im Spiel prüfen: GetPVPSessionStats.
  -- Bekannte Grenze: Ein kleinerer Wert als beim letzten Lesen heißt "neue Sitzung" (dann zählt der volle Wert). Hat die neue Sitzung vor
  -- dem ersten Lesen schon mehr Siege als honorSeen, wird die Differenz zu wenig gezählt, denn die Sitzungsgrenze ist nicht erkennbar.
  local kills = Compat.honorKills()
  if kills then
    if rec.honorSeen == nil then
      rec.honorSeen = kills -- erste Messung: nur merken, nichts zählen
      rec.honorTotal = rec.honorTotal or 0
    else
      -- gleich oder größer: neue Siege dieser Sitzung; kleiner: neue Sitzung, alles ab 0 ist neu
      rec.honorTotal = (rec.honorTotal or 0) + ((kills >= rec.honorSeen) and (kills - rec.honorSeen) or kills)
      rec.honorSeen = kills
    end
  end
  return true
end

function readers.equipped(rec)
  if not Compat.has("GetInventoryItemLink") and not Compat.has("GetInventoryItemID") then
    return false
  end
  local result = {}
  for slot = 1, 19 do
    local okLink, link = Compat.try("GetInventoryItemLink", "player", slot)
    link = okLink and Compat.str(link) or nil
    local okID, id = Compat.try("GetInventoryItemID", "player", slot)
    id = okID and Compat.num(id) or nil
    id = id or Compat.idFromLink(link)
    if id then
      result[slot] = { id = id, link = link }
    end
  end
  rec.equipped = result
  rec.seen.equipped = now()
  return true
end

-- Liest eine Liste von Behältern. Liefert nil, wenn die Schnittstelle gar nichts hergibt.
local function scanBags(bagList)
  local items = {}
  local available = false
  for _, bag in ipairs(bagList) do
    local slots = Compat.numSlots(bag)
    if slots then
      available = true
      for slot = 1, slots do
        local info = Compat.itemInfo(bag, slot)
        if info then
          local entry = {
            id = info.id,
            link = info.link,
            count = info.count or 1,
            bag = bag,
            slot = slot,
            bound = info.bound,
          }
          -- Annahme, im Spiel prüfen: questID ohne isActive heißt "startet eine noch nicht angenommene Quest"
          local quest = Compat.questInfo(bag, slot)
          if quest and quest.isQuestItem == true then
            entry.isQuestItem = true
          end
          if quest and quest.questID and quest.questID > 0 then
            -- Die Quest-Nummer nennt das Spiel auch bei einer schon angenommenen Quest (isActive true): dann gehört der Gegenstand zu ihr
            -- (readers.questItems nutzt das als Zuordnung). Nur bei isActive false startet er die Quest erst.
            entry.questID = quest.questID
            if quest.isActive == false then
              entry.startsQuest = quest.questID
            end
          end
          items[#items + 1] = entry
        end
      end
    end
  end
  if not available then
    return nil
  end
  return items
end

function readers.bags(rec)
  -- 0.11.1: dieselben Taschen wie Compat.bagCounts, auch die Reagenzientasche
  local items = scanBags(Compat.playerBags())
  if not items then
    return false
  end
  rec.bags = items
  -- 0.12.0 (Fassung 2): der Schlüsselbund liegt in rec.keyring, NICHT in rec.bags. So sehen Händlerhilfe, "Kann weg", Bank und
  -- Verkaufslisten ihn nie; nur Goals.countItem und der Tooltip-Index zählen ihn mit.
  local keyBag = Compat.keyringBag()
  local keyItems = keyBag and scanBags({ keyBag }) or nil
  rec.keyring = keyItems
  rec.seen.bags = now()
  return true
end

function readers.bank(rec)
  if not state.bankOpen then
    return false
  end
  local items = scanBags(Compat.bankBags())
  if not items then
    return false
  end
  rec.bank = items
  rec.seen.bank = now()
  return true
end

function readers.mail(rec)
  if not state.mailOpen then
    return false
  end
  local ok, count = Compat.try("GetInboxNumItems")
  if not ok then
    return false
  end
  count = math.min(Compat.num(count) or 0, MAX_MAIL)
  local maxAttachments = Compat.globalNumber("ATTACHMENTS_MAX_RECEIVE", 16)
  local items = {}
  for mailIndex = 1, count do
    local header = Compat.pack(Compat.try("GetInboxHeaderInfo", mailIndex))
    local hasItem = header[9]
    local skip = false
    if not Compat.isSecret(hasItem) then
      skip = (hasItem == false) or (type(hasItem) == "number" and hasItem <= 0)
    end
    if not skip then
      for attachment = 1, maxAttachments do
        local okItem, _, itemID, _, itemCount = Compat.try("GetInboxItem", mailIndex, attachment)
        local okLink, link = Compat.try("GetInboxItemLink", mailIndex, attachment)
        link = okLink and Compat.str(link) or nil
        local id = okItem and Compat.num(itemID) or nil
        id = id or Compat.idFromLink(link)
        if id then
          items[#items + 1] = {
            id = id,
            link = link,
            count = okItem and Compat.num(itemCount) or 1,
            mailIndex = mailIndex,
          }
        end
      end
    end
  end
  rec.mail = items
  rec.seen.mail = now()
  -- Die Restlaufzeit jedes Briefes mit Anhang oder Geld als festes Datum (für die Erinnerung "Post läuft ab")
  local expiry = {}
  local stamp = now()
  for mailIndex = 1, count do
    local header = Compat.pack(Compat.try("GetInboxHeaderInfo", mailIndex))
    -- Annahme, im Spiel prüfen: Absender, Betreff, Geld, Nachnahme, verbleibende Tage (siebter Wert des Spiels = header[8])
    local daysLeft = Compat.num(header[8])
    local money = Compat.num(header[6]) or 0
    local hasItems = false
    for _, item in ipairs(items) do
      if item.mailIndex == mailIndex then
        hasItems = true
      end
    end
    if daysLeft and (hasItems or money > 0) then
      expiry[#expiry + 1] = { expiresAt = stamp + daysLeft * 86400, sender = Compat.str(header[4]), hasItems = hasItems, money = money }
    end
  end
  rec.mailExpiry = expiry
  return true
end

function readers.professions(rec)
  local list = Compat.professions()
  if not list then
    return false
  end
  -- Eine leere Liste (z. B. zugeklappter Abschnitt im Fertigkeitenfenster) überschreibt nie eine vorhandene
  if #list == 0 and type(rec.professions) == "table" and #rec.professions > 0 then
    return false
  end
  rec.professions = list
  rec.seen.professions = now()
  return true
end

function readers.reputations(rec)
  local list = Compat.reputations()
  if not list then
    return false
  end
  if #list == 0 and type(rec.reputations) == "table" and #rec.reputations > 0 then
    return false
  end
  rec.reputations = list
  rec.seen.reputations = now()
  return true
end

-- Erledigte Quests, nur für die Quest-Nummern, nach denen ein Ziel fragt (ns.Goals.wantedQuests()).
-- Einmal erledigt bleibt erledigt: gespeichert wird nur "true", Unbekanntes bleibt unberührt.
function readers.quests(rec)
  if not ns.Goals or not Compat.has("C_QuestLog.IsQuestFlaggedCompleted") and not Compat.has("IsQuestFlaggedCompleted") then
    return false
  end
  local wanted = ns.Goals.wantedQuests()
  if #wanted == 0 then
    return false
  end
  rec.questsDone = rec.questsDone or {}
  for _, questID in ipairs(wanted) do
    if Compat.questDone(questID) == true then
      rec.questsDone[questID] = true
    end
  end
  rec.seen.quests = now()
  return true
end

-- Quest-Gegenstände und ihre Quests (0.8.1, Regel "Kann weg"). Das Spiel sagt beim Taschenlesen nur "ist ein Quest-Gegenstand", nicht zu welcher
-- Quest er gehört. Darum ordnet GoalHub ihn selbst zu, solange die Quest im Log steht:
--   1. über die Ziele der Quests im Log (Zieltext "Wolfsfleisch: 3/8" oder "3/8 Wolfsfleisch" nennt den Gegenstandsnamen),
--   2. über den Quest-Gegenstand zum Benutzen einer Quest (Knopf neben dem Questlog).
-- Gespeichert wird je Charakter:
--   questLogItems = { [itemID] = questID }  jetzt zu einer Quest im Log gehörend (wird bei jedem Lesen neu aufgebaut)
--   questLogIDs   = { [questID] = Titel }   alle Quests, die gerade im Log stehen
--   questItems    = { [itemID] = questID }  Gedächtnis: wozu ein Gegenstand einmal gehörte, auch wenn die Quest schon abgegeben ist
--   questItemMeta = { [itemID] = { title, seq } }  Titel der Quest und laufende Nummer (älteste zuerst raus, höchstens 300)
-- Kann das Log nicht gelesen werden, bleibt alles unberührt (die Regel sagt dann, dass sie nichts weiß).
Snapshot.MAX_QUEST_ITEMS = 300

local function trimText(text)
  return (string.match(text, "^%s*(.-)%s*$"))
end

-- Die Namen, die ein Zieltext nennen kann (klein geschrieben): "Wolfsfleisch: 3/8" und "3/8 Wolfsfleisch" nennen beide "wolfsfleisch".
-- Auf die Zahlen verlässt sich der Vergleich nicht, nur auf den Namen. Der ganze Text zählt auch (falls der Name selbst einen Doppelpunkt hat).
local function objectiveNames(text)
  local names = {}
  local function add(value)
    value = trimText(value or "")
    if value ~= "" then
      names[#names + 1] = value
    end
  end
  local lower = string.lower(trimText(text))
  add(lower)
  local beforeColon = string.match(lower, "^(.*):[^:]*$")
  add(beforeColon)
  local noLeadingCount = string.gsub(lower, "^%d+%s*/%s*%d+%s+", "")
  add(noLeadingCount)
  local noTrailingCount = string.gsub(lower, "%s*%(?%d+%s*/%s*%d+%)?$", "")
  add(noTrailingCount)
  return names
end
Snapshot.objectiveNames = objectiveNames

-- Merkt die Zuordnungen und kappt das Gedächtnis (älteste zuerst raus)
-- freqs (0.11.1-f, optional): { [questID] = Häufigkeit } (0 = Standard, sonst täglich/wöchentlich); wird mit dem Titel gemerkt, weil die Frage später nur noch
-- für Quests im Log beantwortbar ist
local function rememberQuestItems(rec, current, titles, freqs)
  rec.questItems = rec.questItems or {}
  rec.questItemMeta = rec.questItemMeta or {}
  rec.questSeq = rec.questSeq or 0
  local added = false
  for itemID, questID in pairs(current) do
    rec.questSeq = rec.questSeq + 1
    rec.questItems[itemID] = questID
    rec.questItemMeta[itemID] = { title = titles[questID], seq = rec.questSeq, freq = freqs and freqs[questID] or nil }
    added = true
  end
  if not added then
    return
  end
  local count = 0
  for _ in pairs(rec.questItems) do
    count = count + 1
  end
  while count > Snapshot.MAX_QUEST_ITEMS do
    local oldestID, oldestSeq
    for itemID in pairs(rec.questItems) do
      local meta = rec.questItemMeta[itemID]
      local seq = type(meta) == "table" and meta.seq or 0
      if oldestSeq == nil or seq < oldestSeq then
        oldestID, oldestSeq = itemID, seq
      end
    end
    if oldestID == nil then
      break
    end
    rec.questItems[oldestID] = nil
    rec.questItemMeta[oldestID] = nil
    count = count - 1
  end
end
Snapshot.rememberQuestItems = rememberQuestItems

-- Gegenstandsklasse "Quest". Annahme, im Spiel prüfen: classID 12 (gleich in Treasures/Obsolete.lua; beide Stellen müssen dieselbe Bedingung nutzen)
Snapshot.QUEST_CLASS = 12

-- Sind schon Quests als offen bekannt (nicht abgeschlossen)? Aus dem Gedächtnis: Quests des letzten gelesenen Logs und Quests hinter den
-- gemerkten Gegenständen. Ist das Log jetzt leer, obwohl solche Quests bekannt sind, hat das Spiel das Log wahrscheinlich noch nicht geliefert.
local function knownOpenQuests(rec)
  local seen = {}
  local function open(questID)
    if type(questID) ~= "number" or seen[questID] then
      return false
    end
    seen[questID] = true
    return Compat.questDone(questID) ~= true
  end
  if type(rec.questLogIDs) == "table" then
    for questID in pairs(rec.questLogIDs) do
      if open(questID) then
        return true
      end
    end
  end
  if type(rec.questItems) == "table" then
    for _, questID in pairs(rec.questItems) do
      if open(questID) then
        return true
      end
    end
  end
  return false
end

-- Haben zwei Tabellen genau dieselben Schlüssel und Werte? (nil gilt als anders)
local function sameMap(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then
    return false
  end
  for key, value in pairs(a) do
    if b[key] ~= value then
      return false
    end
  end
  for key in pairs(b) do
    if a[key] == nil then
      return false
    end
  end
  return true
end

function readers.questItems(rec)
  local log = Compat.questLogEntries(false)
  if not log then
    return false
  end
  -- Annahme: beim Einloggen ist das Log evtl. noch leer (QUEST_LOG_UPDATE kommt später). Ein leeres Log bei bekannten offenen Quests gilt als
  -- nicht gelesen: der Stand dieses Charakters wird verworfen, die Regel "Kann weg" sagt dann ehrlich, dass sie das Log nicht lesen kann.
  if #log == 0 and knownOpenQuests(rec) then
    local had = rec.questLogItems ~= nil or rec.questLogIDs ~= nil
    rec.questLogItems, rec.questLogIDs = nil, nil
    return had
  end
  local titles, freqs = {}, {}
  for _, entry in ipairs(log) do
    titles[entry.questID] = entry.title
    freqs[entry.questID] = entry.frequency
  end
  -- Quest-Gegenstände in den Taschen, die keine Quest starten, nach Namen (klein geschrieben). Gleiche Bedingung wie die Regel "Kann weg":
  -- das Quest-Kennzeichen des Spiels ODER die Gegenstandsklasse Quest.
  local byName, any = {}, false
  local current = {}
  for _, item in ipairs(rec.bags or {}) do
    if item.id and not item.startsQuest then
      -- Nennt das Spiel die Quest-Nummer (schon angenommene Quest), ist das die beste Zuordnung
      if type(item.questID) == "number" and item.questID > 0 and current[item.id] == nil then
        current[item.id] = item.questID
      end
      -- Nur zum Einordnen nach Klasse (Gegenstände ohne Quest-Kennzeichen) gefragt: ein noch nicht geladener Name setzt dann nicht das Merkzeichen
      -- "Gegenstand fehlt noch" (das gehört den Auswertungen, die den Namen wirklich brauchen, wie der Regel "Kann weg" selbst)
      local pending = Compat.pendingDetails
      local details = Compat.itemDetails(item.id)
      if item.isQuestItem ~= true then
        Compat.pendingDetails = pending
      end
      if details and details.name and (item.isQuestItem == true or details.classID == Snapshot.QUEST_CLASS) then
        local key = string.lower(trimText(details.name))
        local list = byName[key]
        if not list then
          list = {}
          byName[key] = list
        end
        list[#list + 1] = item.id
        any = true
      end
    end
  end
  -- Quests im Log ohne lesbaren Zieltext: ob sie einen Gegenstand brauchen, ist nicht erkennbar (die Regel "Kann weg" sagt dann nie "sicher")
  local blind = 0
  if any then
    for _, entry in ipairs(log) do
      -- Weg 2: der Quest-Gegenstand zum Benutzen
      local special = Compat.questSpecialItem(entry.index)
      if special and current[special] == nil then
        current[special] = entry.questID
      end
      -- Weg 1: die Ziele der Quest
      local objectives = Compat.questObjectives(entry.questID, entry.index) or {}
      if #objectives == 0 and not special then
        blind = blind + 1
      end
      for _, text in ipairs(objectives) do
        for _, name in ipairs(objectiveNames(text)) do
          for _, itemID in ipairs(byName[name] or {}) do
            if current[itemID] == nil then
              current[itemID] = entry.questID
            end
          end
        end
      end
    end
  end
  local unchanged = sameMap(rec.questLogItems, current) and sameMap(rec.questLogIDs, titles) and (rec.questLogBlind or 0) == blind
  rec.questLogBlind = blind
  rec.questLogItems = current
  rec.questLogIDs = titles
  rememberQuestItems(rec, current, titles, freqs)
  rec.seen.questItems = now()
  if unchanged then
    -- Gleicher Stand wie zuvor (QUEST_LOG_UPDATE und Nachlieferungen kommen oft): keine neue Auswertung der Schätze anstoßen
    Snapshot.sessionRead.questItems = true
    return false
  end
  return true
end

-- Rezepte eines Berufsfensters: Schwierigkeit einheitlich "orange", "yellow", "green", "gray"
-- Annahme, im Spiel prüfen: relativeDifficulty 0 = optimal, 1 = mittel, 2 = leicht, 3 = trivial
local DIFFICULTY_MODERN = { [0] = "orange", [1] = "yellow", [2] = "green", [3] = "gray" }
local DIFFICULTY_ALT = { optimal = "orange", medium = "yellow", easy = "green", trivial = "gray" }

-- Verlinkte Berufsfenster (von einem anderen Spieler) und Gilden-Berufsfenster zeigen nicht unsere Rezepte
-- Annahme, im Spiel prüfen: diese vier Funktionen gibt es (sonst gilt das Fenster als eigenes)
local function tradeSkillForeign()
  for _, path in ipairs({ "C_TradeSkillUI.IsTradeSkillLinked", "C_TradeSkillUI.IsTradeSkillGuild", "IsTradeSkillLinked", "IsTradeSkillGuild" }) do
    local ok, value = Compat.try(path)
    if ok and Compat.flag(value) == true then
      return true
    end
  end
  return false
end

-- Name des Berufs im offenen Fenster oder nil (dann wird nichts gemerkt)
local function professionName()
  local ok, info = Compat.try("C_TradeSkillUI.GetBaseProfessionInfo")
  if ok and type(info) == "table" and not Compat.isSecret(info) then
    local name = Compat.str(info.professionName)
    if name and name ~= "" then
      return name
    end
  end
  local okLine, line = Compat.try("GetTradeSkillLine")
  local name = okLine and Compat.str(line) or nil
  if name and name ~= "" then
    return name
  end
  return nil
end

-- Liefert Liste, unvollständig (true, wenn ein Rezept wegen unlesbarer Zutat fehlt)
local function readRecipesModern()
  if not (Compat.has("C_TradeSkillUI.GetAllRecipeIDs") and Compat.has("C_TradeSkillUI.GetRecipeInfo")) then
    return nil
  end
  local ok, ids = Compat.try("C_TradeSkillUI.GetAllRecipeIDs")
  if not ok or type(ids) ~= "table" or Compat.isSecret(ids) then
    return nil
  end
  local out, incomplete = {}, false
  for i = 1, math.min(#ids, MAX_RECIPES) do
    local recipeID = Compat.num(ids[i])
    local okInfo, info = Compat.try("C_TradeSkillUI.GetRecipeInfo", recipeID)
    if recipeID and okInfo and type(info) == "table" and not Compat.isSecret(info) then
      local name = Compat.str(info.name)
      local difficulty = DIFFICULTY_MODERN[Compat.num(info.relativeDifficulty)]
      if name and info.learned ~= false and difficulty and difficulty ~= "gray" then
        local entry = { name = name, difficulty = difficulty, reagents = {} }
        local complete = false
        local okSchema, schematic = Compat.try("C_TradeSkillUI.GetRecipeSchematic", recipeID, false)
        if okSchema and type(schematic) == "table" and not Compat.isSecret(schematic)
          and type(schematic.reagentSlotSchematics) == "table" then
          complete = true
          for _, slotInfo in ipairs(schematic.reagentSlotSchematics) do
            -- Annahme, im Spiel prüfen: reagentType 1 = feste Zutat, alles andere sind Zusatzplätze
            local reagentType = type(slotInfo) == "table" and Compat.num(slotInfo.reagentType) or nil
            if type(slotInfo) == "table" and (reagentType == nil or reagentType == 1) then
              local first = type(slotInfo.reagents) == "table" and slotInfo.reagents[1] or nil
              local itemID = type(first) == "table" and Compat.num(first.itemID) or nil
              local needed = Compat.num(slotInfo.quantityRequired)
              if itemID and needed then
                entry.reagents[#entry.reagents + 1] = { id = itemID, count = needed }
              else
                complete = false -- unlesbare Zutat: das Rezept würde sonst fälschlich als herstellbar gelten
              end
            end
          end
        end
        if complete then
          out[#out + 1] = entry
        else
          incomplete = true
        end
      end
    end
  end
  return out, incomplete
end

local function readRecipesAlt()
  if not (Compat.has("GetNumTradeSkills") and Compat.has("GetTradeSkillInfo")) then
    return nil
  end
  local ok, count = Compat.try("GetNumTradeSkills")
  count = ok and Compat.num(count) or nil
  if not count then
    return nil
  end
  local out, incomplete = {}, false
  for i = 1, math.min(count, MAX_RECIPES) do
    local info = Compat.pack(Compat.try("GetTradeSkillInfo", i))
    local name = info[1] and Compat.str(info[2]) or nil
    local difficulty = DIFFICULTY_ALT[Compat.str(info[3]) or ""]
    if name and difficulty and difficulty ~= "gray" then
      local entry = { name = name, difficulty = difficulty, reagents = {} }
      local okNum, reagentCount = Compat.try("GetTradeSkillNumReagents", i)
      reagentCount = okNum and Compat.num(reagentCount) or nil
      local complete = reagentCount ~= nil
      for j = 1, reagentCount or 0 do
        local okInfo, _, _, needed = Compat.try("GetTradeSkillReagentInfo", i, j)
        local okLink, link = Compat.try("GetTradeSkillReagentItemLink", i, j)
        local itemID = okLink and Compat.idFromLink(link) or nil
        needed = okInfo and Compat.num(needed) or nil
        if itemID and needed then
          entry.reagents[#entry.reagents + 1] = { id = itemID, count = needed }
        else
          complete = false
        end
      end
      if complete then
        out[#out + 1] = entry
      else
        incomplete = true
      end
    end
  end
  return out, incomplete
end

-- Der Rang, den der Beruf beim Merken hatte (aus den schon gelesenen Berufen), damit Veraltetes auffällt
local function professionRank(rec, name)
  for _, profession in ipairs(rec.professions or {}) do
    if profession.name == name then
      return profession.rank
    end
  end
  return nil
end

local recipeRetries = 0

-- Gemerkt wird als recipesSeen[Beruf] = { rank = Rang beim Merken, list = { Rezepte } }
-- Abklingzeiten der Rezepte (nur bei offenem Berufsfenster): merkt den Bereit-Zeitpunkt je Rezept mit laufender Abklingzeit.
-- Annahme, im Spiel prüfen: C_TradeSkillUI.GetRecipeCooldown(recipeID) liefert Sekunden (oder nil), GetTradeSkillCooldown(i) in der alten Fassung.
function readers.cooldowns(rec)
  if tradeSkillForeign() or not professionName() then
    return false -- kein eigenes Berufsfenster offen (fremdes, Gilden- oder verlinktes Fenster zählt nicht)
  end
  local found, any = {}, false
  if Compat.has("C_TradeSkillUI.GetAllRecipeIDs") and Compat.has("C_TradeSkillUI.GetRecipeCooldown") then
    local ok, ids = Compat.try("C_TradeSkillUI.GetAllRecipeIDs")
    if ok and type(ids) == "table" and not Compat.isSecret(ids) then
      any = true
      for i = 1, math.min(#ids, MAX_RECIPES) do
        local recipeID = Compat.num(ids[i])
        local okCd, seconds = Compat.try("C_TradeSkillUI.GetRecipeCooldown", recipeID)
        seconds = okCd and Compat.num(seconds) or nil
        if recipeID and seconds and seconds > 0 then
          local okInfo, info = Compat.try("C_TradeSkillUI.GetRecipeInfo", recipeID)
          local name = okInfo and type(info) == "table" and not Compat.isSecret(info) and Compat.str(info.name) or nil
          if name then
            found[#found + 1] = { name = name, readyAt = now() + seconds }
          end
        end
      end
    end
  elseif Compat.has("GetNumTradeSkills") and Compat.has("GetTradeSkillCooldown") then
    local okCount, count = Compat.try("GetNumTradeSkills")
    count = okCount and Compat.num(count) or nil
    if count then
      any = true
      for i = 1, math.min(count, MAX_RECIPES) do
        local okCd, seconds = Compat.try("GetTradeSkillCooldown", i)
        seconds = okCd and Compat.num(seconds) or nil
        if seconds and seconds > 0 then
          local info = Compat.pack(Compat.try("GetTradeSkillInfo", i))
          local name = info[1] and Compat.str(info[2]) or nil
          if name then
            found[#found + 1] = { name = name, readyAt = now() + seconds }
          end
        end
      end
    end
  end
  if not any then
    return false
  end
  -- Gemerkte Einträge bleiben, bis das Rezept erneut benutzt wurde (dann steht hier ein neuer Zeitpunkt); neue ersetzen gleichnamige
  local merged = {}
  for _, entry in ipairs(rec.cooldowns or {}) do
    local replaced = false
    for _, fresh in ipairs(found) do
      if fresh.name == entry.name then
        replaced = true
      end
    end
    if not replaced then
      merged[#merged + 1] = entry
    end
  end
  for _, fresh in ipairs(found) do
    merged[#merged + 1] = fresh
  end
  rec.cooldowns = merged
  return true
end

function readers.recipes(rec)
  if tradeSkillForeign() then
    return false
  end
  local name = professionName()
  if not name then
    return false -- ohne Berufsnamen nichts speichern
  end
  local recipes, incomplete = readRecipesModern()
  if not recipes or #recipes == 0 then
    local alt, altIncomplete = readRecipesAlt()
    if alt and (#alt > 0 or not recipes) then
      recipes, incomplete = alt, altIncomplete
    end
  end
  -- Unlesbare Zutaten: nach kurzer Zeit noch einmal lesen (höchstens dreimal je Fenster)
  if incomplete and recipeRetries < 3 then
    recipeRetries = recipeRetries + 1
    ns.after(2, function()
      Snapshot.request("recipes")
    end)
  end
  -- Ein leeres Ergebnis (z. B. Fenster schon zu) überschreibt nichts
  if not recipes or #recipes == 0 then
    return false
  end
  -- Höchstens 150 gemerkte Rezepte je Beruf: orange und gelb zuerst, dann grün (sonst wächst GoalHubDB bei vielen Charakteren)
  if #recipes > MAX_KEPT_RECIPES then
    local order = { orange = 1, yellow = 2, green = 3 }
    local ranked = {}
    for i, recipe in ipairs(recipes) do
      ranked[i] = { recipe = recipe, rank = order[recipe.difficulty] or 4, index = i }
    end
    table.sort(ranked, function(a, b)
      if a.rank ~= b.rank then
        return a.rank < b.rank
      end
      return a.index < b.index
    end)
    local kept = {}
    for i = 1, MAX_KEPT_RECIPES do
      kept[i] = ranked[i].recipe
    end
    recipes = kept
  end
  rec.recipesSeen = rec.recipesSeen or {}
  rec.recipesSeen[name] = { rank = professionRank(rec, name), list = recipes }
  rec.seen.recipes = now()
  return true
end

-- Rezeptbuch (0.16.1): was das eigene Berufsfenster über herstellbare Gegenstände weiß, kontoweit gemerkt in GoalHubDB.recipes[Gegenstand] =
-- { by = Nummer des Berufs oder nil, makes = Stück je Herstellung, reagents = { [Zutat] = Menge } }. Der Raid-Vorrat (Goals/Supply.lua) rechnet damit aus,
-- was Herstellen braucht. Es gibt keine fremden Rezeptdaten: gelesen wird nur, was der Spieler selbst im Fenster geöffnet hat (nie ein verlinktes oder
-- Gilden-Fenster, nie im Kampf). Höchstens 1500 Rezepte; ist das Buch voll, ändern sich nur schon bekannte Einträge.
-- Annahme, im Spiel prüfen: neue Schnittstelle: C_TradeSkillUI.GetRecipeSchematic(id, false) liefert outputItemID und quantityMin; alte: GetTradeSkillItemLink(i)
-- (Link des Ergebnisses) und GetTradeSkillNumMade(i) (kleinste und größte Menge); C_TradeSkillUI.GetBaseProfessionInfo().professionID ist die Berufsnummer.
local function professionId()
  local ok, info = Compat.try("C_TradeSkillUI.GetBaseProfessionInfo")
  if ok and type(info) == "table" and not Compat.isSecret(info) then
    return Compat.num(info.professionID)
  end
  return nil
end

-- Ein Rezept des Rezeptbuchs aus der neuen Schnittstelle: { id (Ergebnis), makes, reagents } oder nil (nicht gelernt, kein Gegenstand, unlesbar,
-- mehr als 12 Zutaten)
local function bookEntryModern(recipeID)
  local okInfo, info = Compat.try("C_TradeSkillUI.GetRecipeInfo", recipeID)
  if not (recipeID and okInfo and type(info) == "table" and not Compat.isSecret(info) and info.learned ~= false) then
    return nil
  end
  local okSchema, schematic = Compat.try("C_TradeSkillUI.GetRecipeSchematic", recipeID, false)
  if not (okSchema and type(schematic) == "table" and not Compat.isSecret(schematic) and type(schematic.reagentSlotSchematics) == "table") then
    return nil
  end
  local result = Compat.num(schematic.outputItemID)
  if not result then
    return nil
  end
  local makes = Compat.num(schematic.quantityMin) or 1
  local reagents, count = {}, 0
  for _, slotInfo in ipairs(schematic.reagentSlotSchematics) do
    local reagentType = type(slotInfo) == "table" and Compat.num(slotInfo.reagentType) or nil
    if type(slotInfo) == "table" and (reagentType == nil or reagentType == 1) then
      local first = type(slotInfo.reagents) == "table" and slotInfo.reagents[1] or nil
      local itemID = type(first) == "table" and Compat.num(first.itemID) or nil
      local needed = Compat.num(slotInfo.quantityRequired)
      if not (itemID and needed and needed >= 1) then
        return nil -- unlesbare Zutat: das Rezept würde falsch rechnen
      end
      if not reagents[itemID] then
        count = count + 1
      end
      reagents[itemID] = (reagents[itemID] or 0) + needed
    end
  end
  if count < 1 or count > MAX_BOOK_REAGENTS then
    return nil
  end
  return { id = result, makes = math.max(1, math.floor(makes)), reagents = reagents }
end

-- Dasselbe aus der alten Schnittstelle (Zeile i der Liste)
local function bookEntryAlt(i)
  local info = Compat.pack(Compat.try("GetTradeSkillInfo", i))
  if not (info[1] and DIFFICULTY_ALT[Compat.str(info[3]) or ""]) then
    return nil -- Kopfzeile
  end
  local okLink, link = Compat.try("GetTradeSkillItemLink", i)
  local result = okLink and Compat.idFromLink(link) or nil
  local okMade, minMade = Compat.try("GetTradeSkillNumMade", i)
  local makes = okMade and Compat.num(minMade) or 1
  local okNum, reagentCount = Compat.try("GetTradeSkillNumReagents", i)
  reagentCount = okNum and Compat.num(reagentCount) or nil
  if not (result and reagentCount and reagentCount >= 1 and reagentCount <= MAX_BOOK_REAGENTS) then
    return nil
  end
  local reagents = {}
  for j = 1, reagentCount do
    local okInfo, _, _, needed = Compat.try("GetTradeSkillReagentInfo", i, j)
    local okReagent, reagentLink = Compat.try("GetTradeSkillReagentItemLink", i, j)
    local itemID = okReagent and Compat.idFromLink(reagentLink) or nil
    needed = okInfo and Compat.num(needed) or nil
    if not (itemID and needed and needed >= 1) then
      return nil
    end
    reagents[itemID] = (reagents[itemID] or 0) + needed
  end
  return { id = result, makes = math.max(1, math.floor(makes or 1)), reagents = reagents }
end

local function sameBookEntry(old, entry)
  if type(old) ~= "table" or old.makes ~= entry.makes or type(old.reagents) ~= "table" then
    return false
  end
  local n = 0
  for id, count in pairs(entry.reagents) do
    if old.reagents[id] ~= count then
      return false
    end
    n = n + 1
  end
  for _ in pairs(old.reagents) do
    n = n - 1
  end
  return n == 0
end

local BOOK_STEP = 50 -- Rezepte je Schritt: das Lesen verteilt sich über mehrere Schritte (nie ein langer Block)
local bookGen = 0

-- Trägt die gelesenen Rezepte ein. Nur ein echter Unterschied zum gespeicherten Eintrag zählt als Änderung; ist das Buch voll, ändern sich nur bekannte Einträge.
local function bookMerge(collected, by)
  if type(ns.db.recipes) ~= "table" then
    ns.db.recipes = {}
  end
  local book = ns.db.recipes
  local size = 0
  for _ in pairs(book) do
    size = size + 1
  end
  local changed = false
  for id, entry in pairs(collected) do
    local old = book[id]
    if old ~= nil or size < MAX_BOOK then
      if not sameBookEntry(old, entry) then
        if old == nil then
          size = size + 1
        end
        book[id] = { by = by, makes = entry.makes, reagents = entry.reagents }
        changed = true
      end
    end
  end
  return changed
end

-- Liest das Rezeptbuch aus dem offenen eigenen Berufsfenster, in Schritten von 50 Rezepten. Ein neuer Aufruf ersetzt einen laufenden Durchgang; bei
-- Kampfbeginn bricht er ab und wird nach dem Kampf neu angefordert. Kommt dasselbe Ergebnis mehrfach vor (mehrere Ränge), gilt das mit der größten Menge.
function readers.recipeBook(rec)
  if tradeSkillForeign() or not ns.db or not professionName() then
    return false
  end
  local mode, ids, total
  if Compat.has("C_TradeSkillUI.GetAllRecipeIDs") and Compat.has("C_TradeSkillUI.GetRecipeInfo") and Compat.has("C_TradeSkillUI.GetRecipeSchematic") then
    local ok, list = Compat.try("C_TradeSkillUI.GetAllRecipeIDs")
    if ok and type(list) == "table" and not Compat.isSecret(list) and #list > 0 then
      mode, ids, total = "modern", list, #list
    end
  end
  if not mode and Compat.has("GetNumTradeSkills") and Compat.has("GetTradeSkillInfo") and Compat.has("GetTradeSkillItemLink") then
    local ok, count = Compat.try("GetNumTradeSkills")
    count = ok and Compat.num(count) or nil
    if count and count > 0 then
      mode, total = "alt", count
    end
  end
  if not mode then
    return false -- ein leeres Ergebnis (Fenster schon zu) überschreibt nichts
  end
  total = math.min(total, MAX_RECIPES)
  bookGen = bookGen + 1
  local gen = bookGen
  local collected, pos, by = {}, 1, professionId()
  local startName = professionName()
  local step
  step = function()
    if gen ~= bookGen then
      return
    end
    if ns.inCombat() then
      ns.afterCombat(function()
        Snapshot.request("recipeBook")
      end)
      return
    end
    local nowName = professionName()
    if tradeSkillForeign() or not nowName then
      return -- das Fenster ist zu oder gehört nicht mehr uns
    end
    if nowName ~= startName then
      Snapshot.request("recipeBook") -- der Beruf hat gewechselt: ein neuer Durchgang
      return
    end
    local last = math.min(pos + BOOK_STEP - 1, total)
    for i = pos, last do
      local entry
      if mode == "modern" then
        entry = bookEntryModern(Compat.num(ids[i]))
      else
        entry = bookEntryAlt(i)
      end
      if entry then
        local old = collected[entry.id]
        if not old or entry.makes > old.makes then
          collected[entry.id] = entry
        end
      end
    end
    pos = last + 1
    if pos > total then
      if bookMerge(collected, by) and ns.Treasures then
        ns.Treasures.invalidate()
      end
    else
      -- eigener Zeitgeber je Durchgang (ns.schedule würde einen Auftrag gleichen Namens verwerfen und den Durchgang hängen lassen); die gen-Prüfung
      -- in step lässt einen überholten Durchgang auslaufen
      ns.after(0.2, function()
        ns.safe("snapshot:recipeBookStep", step)
      end)
    end
  end
  step()
  return false
end

-- Altlasten: Rezepte, die früher ohne Berufsnamen unter "?" gemerkt wurden, fliegen raus
ns.addHook("init", function()
  for _, rec in pairs(ns.db.chars) do
    if type(rec) == "table" and type(rec.recipesSeen) == "table" then
      rec.recipesSeen["?"] = nil
    end
  end
end)

---------------------------------------------------------------------------
-- Vormerken und Ausführen (entprellt, nie im Kampf)
---------------------------------------------------------------------------

local loginRead = false
local ORDER = { "basics", "equipped", "bags", "bank", "mail", "professions", "reputations", "quests", "questItems", "recipes", "recipeBook", "cooldowns" }
local dirty = {}

-- Liest alles, was vorgemerkt ist. Im Kampf wird auf Kampfende gewartet.
function Snapshot.flush()
  if ns.inCombat() then
    ns.afterCombat(Snapshot.flush)
    return
  end
  local rec = myRecord()
  if not rec then
    dirty = {}
    return
  end
  local changed = false
  local names = {}
  local wasLogin = loginRead
  loginRead = false
  for _, name in ipairs(ORDER) do
    if dirty[name] then
      dirty[name] = nil
      local ok, done = ns.safe("snapshot:" .. name, readers[name], rec)
      if ok and done then
        changed = true
        names[name] = true
        Snapshot.sessionRead[name] = true
      end
    end
  end
  if changed and ns.Treasures then
    -- Wer bei invalidate mithört (Hinweis bei neuem Schatz), kann hier sehen, was gerade gelesen wurde
    names.login = wasLogin or nil
    Snapshot.lastChanged = names
    ns.Treasures.invalidate()
    Snapshot.lastChanged = nil
  end
end

-- Merkt Abschnitte zum Lesen vor. Das Lesen selbst folgt nach 0,5 Sekunden (alles Vorgemerkte auf einmal).
function Snapshot.request(...)
  for i = 1, select("#", ...) do
    dirty[select(i, ...)] = true
  end
  if ns.inCombat() then
    ns.afterCombat(Snapshot.flush)
    return
  end
  -- Erste Stufe jeder Welle: Bestand (entprellt über die gemeinsame Stelle ns.schedule)
  ns.schedule("snapshot", DEBOUNCE_SECONDS, function()
    Snapshot.flush()
  end)
end

---------------------------------------------------------------------------
-- Ereignisse
---------------------------------------------------------------------------

local handlers = {}

local function bankOpened()
  state.bankOpen = true
  Snapshot.request("bank")
end

local function bankClosed()
  state.bankOpen = false
end

local function mailOpened()
  state.mailOpen = true
  Snapshot.request("mail")
  ns.runHooks("mailUpdated") -- Gold farmen merkt sich Absender und Geld der Briefe
end

local function mailClosed()
  state.mailOpen = false
  ns.runHooks("mailClosed") -- die Farm-Sitzung zeichnet ihren Hinweis "Beute wird gerade nicht gezählt" neu
end

-- Einloggen und Neuladen lesen alles; bloße Ladebildschirme nichts (jede Änderung meldet sich mit einem eigenen Ereignis)
ns.addHook("enterWorld", function(start)
  if state.mailOpen then
    mailClosed() -- nach einem Ladebildschirm ist der Briefkasten zu (ein verpasstes Schließen darf nichts hängen lassen)
  end
  if start then
    loginRead = true -- der Hinweis bei neuem Schatz ignoriert dieses Lesen
    Snapshot.request("basics", "equipped", "bags", "professions", "reputations", "quests", "questItems")
  end
end)

function handlers.BAG_UPDATE_DELAYED()
  Snapshot.request("bags", "questItems")
  if state.bankOpen then
    Snapshot.request("bank")
  end
end

function handlers.PLAYER_EQUIPMENT_CHANGED()
  Snapshot.request("equipped")
end

function handlers.PLAYER_MONEY()
  Snapshot.request("basics")
end

function handlers.PLAYER_LEVEL_UP()
  Snapshot.request("basics")
end

-- Erfahrung (0.6.0). Annahme, im Spiel prüfen: PLAYER_XP_UPDATE gibt es in Forever
function handlers.PLAYER_XP_UPDATE()
  Snapshot.request("basics")
end

-- Ehrenhafte Siege (0.6.0). Annahme, im Spiel prüfen: das Ereignis heißt PLAYER_PVP_KILLS_CHANGED
function handlers.PLAYER_PVP_KILLS_CHANGED()
  Snapshot.request("basics")
end

handlers.BANKFRAME_OPENED = bankOpened
handlers.BANKFRAME_CLOSED = bankClosed

function handlers.PLAYERBANKSLOTS_CHANGED()
  if state.bankOpen then
    Snapshot.request("bank")
  end
end

handlers.MAIL_SHOW = mailOpened
handlers.MAIL_CLOSED = mailClosed

function handlers.MAIL_INBOX_UPDATE()
  if state.mailOpen then
    Snapshot.request("mail")
    ns.runHooks("mailUpdated")
  end
end

-- Eine Quest wurde angenommen oder abgegeben: Quest-Starter neu prüfen
function handlers.QUEST_ACCEPTED()
  Snapshot.request("bags", "questItems")
end

function handlers.QUEST_TURNED_IN()
  Snapshot.request("bags", "quests", "questItems")
end

-- Eine Quest verschwindet aus dem Log (abgegeben oder abgebrochen), 0.8.1: GoalHub löscht nichts, liest das Log neu und rechnet die Liste
-- "Kann weg" neu (das Lesen löst Treasures.invalidate aus). Annahme, im Spiel prüfen: das Ereignis heißt QUEST_REMOVED.
function handlers.QUEST_REMOVED()
  Snapshot.request("questItems")
end

-- Das Log ändert sich oft und beim Einloggen kommt es erst spät (Annahme: beim Einloggen ist das Log evtl. noch leer): lesen, entprellt über
-- dieselbe Stelle wie alle anderen Ereignisse (ns.schedule, nie im Kampf). Annahme, im Spiel prüfen: das Ereignis heißt QUEST_LOG_UPDATE.
function handlers.QUEST_LOG_UPDATE()
  logEventSeen = true
  Snapshot.request("questItems")
end

function handlers.SKILL_LINES_CHANGED()
  Snapshot.request("professions")
end

function handlers.UPDATE_FACTION()
  Snapshot.request("reputations")
end

function handlers.TRADE_SKILL_SHOW()
  recipeRetries = 0
  Snapshot.request("professions", "recipes", "recipeBook", "cooldowns")
end

function handlers.TRADE_SKILL_LIST_UPDATE()
  Snapshot.request("recipes", "recipeBook", "cooldowns")
end

-- Annahme, im Spiel prüfen: Bank und Briefkasten melden sich vielleicht über diese neuere Schnittstelle
function handlers.PLAYER_INTERACTION_MANAGER_FRAME_SHOW(kind)
  local types = Compat.resolve("Enum.PlayerInteractionType")
  if type(types) ~= "table" or Compat.isSecret(kind) then
    return
  end
  if kind == types.Banker then
    bankOpened()
  elseif kind == types.MailInfo then
    mailOpened()
  end
end

function handlers.PLAYER_INTERACTION_MANAGER_FRAME_HIDE(kind)
  local types = Compat.resolve("Enum.PlayerInteractionType")
  if type(types) ~= "table" or Compat.isSecret(kind) then
    return
  end
  if kind == types.Banker then
    bankClosed()
  elseif kind == types.MailInfo then
    mailClosed()
  end
end

local function startEvents()
  if not Compat.has("CreateFrame") then
    return
  end
  local ok, frame = pcall(CreateFrame, "Frame")
  if not ok or type(frame) ~= "table" then
    return
  end
  Snapshot.frame = frame
  frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then
      ns.safe("event:" .. event, handler, ...)
    end
  end)
  -- Annahme, im Spiel prüfen: nicht jedes dieser Ereignisse gibt es in Forever
  local names = {}
  for event in pairs(handlers) do
    names[#names + 1] = event
  end
  table.sort(names)
  for _, event in ipairs(names) do
    Snapshot.eventStatus[event] = pcall(frame.RegisterEvent, frame, event) and true or false
  end
end

startEvents()
