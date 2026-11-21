local ADDON, ns = ...

-- Ziel "Raidbereit": vier Blöcke mit eigenem Anteil am Balken: Stufe 60, Zugang zu Onyxia, Ausrüstung, Berufe.
-- Alles wird aus dem gespeicherten Bestand des Charakters bestimmt. Namen von Quests und Gegenständen liefert
-- GoalHub nicht mit, sie werden zur Laufzeit gelesen.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local RAID_LEVEL = 60
local WEIGHTS = { level = 25, access = 25, gear = 30, professions = 20 }
local MAX_SKILL = 300

-- Annahme, im Spiel prüfen: das Amulett für den Zugang zu Onyxia hat die Gegenstandsnummer 16309
local AMULET = 16309

-- Die Quest-Nummern der Onyxia-Zugangsreihe (Horde und Allianz) und ihre Gruppen liegen seit 0.6.0 in Goals/QuestChain.lua
-- (Ketten "onyxia_horde" und "onyxia_alliance"); sie werden erst zur Laufzeit gelesen, weil QuestChain.lua später geladen wird.
local function chainQuests(key)
  return ns.QuestChain and ns.QuestChain.quests(key) or {}
end
local function questGroups()
  return ns.QuestChain and ns.QuestChain.groups("onyxia_horde") or {}
end

-- Annahme, im Spiel prüfen: eigene, einfache Faustregeln für "schwache" Ausrüstung.
-- Schwach ist ein Stück unter Qualität "selten" (3) oder unter Gegenstandsstufe 52.
local WEAK_QUALITY = 3
local WEAK_ITEM_LEVEL = 52

-- Annahme, im Spiel prüfen: welche Plätze je Klasse zählen (Fernkampf oder Nebenhand)
local BASE_SLOTS = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16 }
local EXTRA_SLOT = {
  HUNTER = 18, PRIEST = 18, MAGE = 18, WARLOCK = 18,
  WARRIOR = 17, PALADIN = 17, SHAMAN = 17, ROGUE = 17, DRUID = 17,
}

-- Namen der Plätze (Schlüssel in Locale.lua)
local SLOT_KEYS = {
  [1] = "slotHead", [2] = "slotNeck", [3] = "slotShoulder", [5] = "slotChest", [6] = "slotWaist", [7] = "slotLegs",
  [8] = "slotFeet", [9] = "slotWrist", [10] = "slotHands", [11] = "slotFinger", [12] = "slotFinger",
  [13] = "slotTrinket", [14] = "slotTrinket", [15] = "slotBack", [16] = "slotMainHand", [17] = "slotOffHand",
  [18] = "slotRanged",
}

-- Faustregeln für Minuten und Nutzen der Schritte (Annahme, im Spiel prüfen)
local MINUTES_PER_LEVEL = 45
local MINUTES_PER_SKILL = 3

local function wantedQuests()
  local out = {}
  for _, id in ipairs(chainQuests("onyxia_horde")) do
    out[#out + 1] = id
  end
  for _, id in ipairs(chainQuests("onyxia_alliance")) do
    out[#out + 1] = id
  end
  return out
end

---------------------------------------------------------------------------
-- Quest-Titel nachschlagen: das Spiel liefert Titel nur für geladene Quests
---------------------------------------------------------------------------

-- Annahme, im Spiel prüfen: C_QuestLog.RequestLoadQuestByID fordert eine Quest an, QUEST_DATA_LOAD_RESULT
-- (questID, success) antwortet.
local requested = {} -- Nummern, deren Anforderung das Spiel angenommen hat (nur auf deren Antwort achten wir)
local attempted = {} -- je Sitzung und Nummer einmal versucht
local results = {} -- Antwort je angeforderter Nummer: true (Quest ist dem Spiel bekannt) oder false
local lastRequestAt = nil -- wann zuletzt etwas angefordert wurde
local eventOk = false
local REQUEST_TIMEOUT = 30 -- so lange warten wir auf Antworten, danach gilt die Reihe als unbekannt

local function startQuestEvents()
  if not Compat.has("CreateFrame") then
    return
  end
  local made, frame = pcall(CreateFrame, "Frame")
  if not made or type(frame) ~= "table" then
    return
  end
  eventOk = pcall(frame.RegisterEvent, frame, "QUEST_DATA_LOAD_RESULT")
  frame:SetScript("OnEvent", function(_, event, questID, success)
    ns.safe("event:" .. tostring(event), function()
      local id = Compat.num(questID)
      local answer = Compat.knownFlag(success)
      -- Antworten für Quests, die wir nicht angefragt haben, lösen nichts aus
      if id and answer ~= nil and requested[id] then
        results[id] = answer
        Goals.scheduleInvalidate()
      end
    end)
  end)
end

startQuestEvents()

local function loadingAvailable()
  return eventOk and Compat.has("C_QuestLog.RequestLoadQuestByID")
end

-- Fordert die Titel der Reihe an (nicht im Kampf, je Nummer einmal). Wirft der Aufruf oder fehlt die Funktion,
-- zählt die Nummer als "ohne Antwort".
local function requestTitles(list)
  if not loadingAvailable() or ns.inCombat() then
    return
  end
  local sent = false
  for _, questID in ipairs(list) do
    if not attempted[questID] then
      attempted[questID] = true
      if Compat.try("C_QuestLog.RequestLoadQuestByID", questID) == true then
        requested[questID] = true
        lastRequestAt = time()
        sent = true
      end
    end
  end
  if sent then
    -- Nach Ablauf der Wartezeit neu bewerten: dann gilt die Reihe ohne Antwort als unbekannt
    ns.after(REQUEST_TIMEOUT + 1, Goals.invalidate)
  end
end

local function hasItem(rec, itemID)
  for _, container in ipairs({ "bags", "bank" }) do
    for _, item in ipairs(rec[container] or {}) do
      if item.id == itemID then
        return true
      end
    end
  end
  -- Angelegt zählt auch (ein getragenes Stück steht weder in den Taschen noch auf der Bank); die Plätze sind nicht lückenlos
  for _, item in pairs(type(rec.equipped) == "table" and rec.equipped or {}) do
    if type(item) == "table" and item.id == itemID then
      return true
    end
  end
  return false
end

---------------------------------------------------------------------------
-- Blöcke
---------------------------------------------------------------------------

local function levelBlock(rec)
  local level = rec.level
  local step = {
    key = "level", kind = "level", done = level >= RAID_LEVEL,
    title = string.format(L.stepLevel, level), hint = L.stepLevelHint,
    benefit = 80, estMinutes = (level < RAID_LEVEL) and (RAID_LEVEL - level) * MINUTES_PER_LEVEL or nil,
  }
  return { progress = clamp01(level / RAID_LEVEL), steps = { step }, text = string.format(L.raidSumLevel, level) }
end

local function amuletName()
  local details = Compat.itemDetails(AMULET)
  return details and details.name or L.amuletName
end

-- Eine einzelne, ehrliche Aufgabe, wenn GoalHub die Questreihe nicht kennt
local function unknownChain()
  return {
    key = "amulet", kind = "quest", done = false, benefit = 60,
    title = string.format(L.stepAmulet, amuletName()), hint = L.stepAmuletUnknown,
  }
end

local function lookupChain()
  return {
    key = "amulet", kind = "quest", done = false, benefit = 60,
    title = string.format(L.stepAmulet, amuletName()), hint = L.stepAmuletLookup,
  }
end

local function accessBlock(rec)
  if hasItem(rec, AMULET) then
    return { progress = 1, steps = { { key = "amulet", kind = "quest", done = true, benefit = 60, title = string.format(L.stepAmuletDone, amuletName()) } },
      text = L.raidSumAccessDone }
  end
  local list
  if rec.faction == "Horde" then
    list = chainQuests("onyxia_horde")
  elseif rec.faction == "Alliance" then
    list = chainQuests("onyxia_alliance")
  end
  local done = rec.questsDone or {}
  if list then
    requestTitles(list)
  end
  local anyKnown, allAnswered = false, list ~= nil
  local titles = {}
  if list then
    for index, questID in ipairs(list) do
      titles[index] = Compat.questTitle(questID)
      if titles[index] or done[questID] or results[questID] == true then
        anyKnown = true
      end
      if results[questID] == nil then
        allAnswered = false
      end
    end
  end
  if not list then
    return { progress = 0, steps = { unknownChain() }, text = L.raidSumAccessOpen }
  end
  if not anyKnown then
    -- Drei Zustände: noch am Nachfragen, bekannt (oben), unbekannt (alle Antworten negativ oder keine Möglichkeit zu fragen)
    -- "noch am Nachfragen" nur innerhalb von 30 Sekunden nach der letzten Anfrage; eine späte Antwort macht sie wieder bekannt
    if loadingAvailable() and not allAnswered and lastRequestAt and time() - lastRequestAt <= REQUEST_TIMEOUT then
      return { progress = 0, steps = { lookupChain() }, text = L.raidSumAccessOpen }
    end
    return { progress = 0, steps = { unknownChain() }, text = L.raidSumAccessOpen }
  end
  local steps, doneCount = {}, 0
  for index, questID in ipairs(list) do
    local isDone = done[questID] == true
    if isDone then
      doneCount = doneCount + 1
    end
    steps[#steps + 1] = {
      key = "quest" .. questID, kind = "quest", done = isDone, benefit = 60, group = questGroups()[questID], questID = questID,
      title = titles[index] or string.format(L.stepQuestN, index), hint = L.stepQuestHint,
    }
  end
  -- Nur der nächste offene Schritt ist dran; gehört er zu einer Gruppe, sind alle offenen der Gruppe zugleich dran.
  -- Alles danach steht dahinter (erst wenn die ganze Gruppe erledigt ist).
  local currentSeen, currentGroup = false, nil
  for _, step in ipairs(steps) do
    if not step.done then
      if not currentSeen then
        currentSeen, currentGroup = true, step.group
      elseif not (step.group and step.group == currentGroup) then
        step.later = true
      end
    end
  end
  return { progress = clamp01(doneCount / #list), steps = steps,
    text = (doneCount == #list) and L.raidSumAccessDone or L.raidSumAccessOpen }
end

-- Eine Verbesserung für diesen Platz, die laut "Schätze" schon im Besitz liegt (nur für den aktuellen Charakter)
-- Ein Fund gehört genau dem Platz, für den "Schätze" ihn gemeldet hat, und höchstens einem Schritt (used)
local function lyingUpgrade(ctx, goal, slot, used)
  if goal.char ~= ctx.myKey then
    return nil
  end
  for _, find in ipairs(ctx.finds()) do
    if not used[find] and find.rule == "gearUpgrade" and find.forMe and find.slot == slot
      and find.where and (find.where.container == "bags" or find.where.container == "bank") then
      used[find] = true
      return find
    end
  end
  return nil
end

local function gearBlock(rec, ctx, goal)
  local plan = {}
  for _, slot in ipairs(BASE_SLOTS) do
    plan[#plan + 1] = slot
  end
  local equipped = rec.equipped
  if type(equipped) ~= "table" then
    return nil
  end
  local extra = EXTRA_SLOT[rec.class]
  if extra == 17 then
    -- Die Nebenhand zählt nur, wenn in Platz 16 eine lesbare Einhandwaffe liegt: bei Zweihandwaffe,
    -- leerem oder nicht lesbarem Platz 16 wird sie nicht verlangt (Annahme, im Spiel prüfen: INVTYPE_2HWEAPON)
    local hand = equipped[16] and Compat.itemDetails(equipped[16].id) or nil
    if not hand or hand.equipLoc == "INVTYPE_2HWEAPON" then
      extra = nil
    end
  end
  if extra then
    plan[#plan + 1] = extra
  end
  local used = {}
  local judged, good, steps = 0, 0, {}
  for _, slot in ipairs(plan) do
    local current = equipped[slot]
    local verdict
    if not current then
      verdict = "empty"
    else
      local details = Compat.itemDetails(current.id)
      if details then
        local quality, ilvl = details.quality, details.itemLevel
        if (quality and quality < WEAK_QUALITY) or (ilvl and ilvl < WEAK_ITEM_LEVEL) then
          verdict = "weak"
        else
          verdict = "ok"
        end
      end -- nicht geladen: der Platz zählt nicht mit (wird später beurteilt)
    end
    if verdict then
      judged = judged + 1
      if verdict == "ok" then
        good = good + 1
      else
        local slotName = L[SLOT_KEYS[slot]]
        local find = lyingUpgrade(ctx, goal, slot, used)
        if find then
          local where = (find.where.container == "bank") and L.stepGearInBank or L.stepGearInBags
          steps[#steps + 1] = {
            key = "gear" .. slot, kind = "other", done = false, estMinutes = 1, benefit = 70,
            treasureKey = ns.Planner and ns.Planner.findKey(find) or nil,
            title = string.format(where, find.title or slotName), hint = L.stepGearEquipHint,
          }
        else
          steps[#steps + 1] = {
            key = "gear" .. slot, kind = "dungeon", done = false,
            benefit = (verdict == "empty") and 60 or 40,
            title = string.format(verdict == "empty" and L.stepGearEmpty or L.stepGearWeak, slotName),
            hint = L.stepGearHint,
          }
        end
      end
    end
  end
  if judged == 0 then
    return nil
  end
  return { progress = clamp01(good / judged), steps = steps, text = string.format(L.raidSumGear, good, judged) }
end

local function professionsBlock(rec)
  local main = {}
  for _, profession in ipairs(rec.professions or {}) do
    if not profession.secondary and type(profession.rank) == "number" then
      main[#main + 1] = profession
    end
  end
  if #main == 0 then
    return nil
  end
  local sum, steps = 0, {}
  for _, profession in ipairs(main) do
    local share = clamp01(profession.rank / MAX_SKILL)
    sum = sum + share
    local open = profession.rank < MAX_SKILL
    steps[#steps + 1] = {
      key = "prof:" .. profession.name, kind = "craft", done = not open, benefit = 40,
      estMinutes = open and (MAX_SKILL - profession.rank) * MINUTES_PER_SKILL or nil,
      title = string.format(L.stepProfRaid, profession.name, profession.rank), hint = L.stepProfHint,
    }
  end
  local progress = clamp01(sum / #main)
  return { progress = progress, steps = steps, text = string.format(L.raidSumProf, math.floor(progress * 100 + 0.5)) }
end

---------------------------------------------------------------------------
-- Auswerten
---------------------------------------------------------------------------

-- Die Titel einer Questreihe anfordern (auch für das Ziel "Questreihe"): je Nummer einmal, nie im Kampf
Goals.requestQuestTitles = requestTitles

local function evaluate(goal, ctx)
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" or type(rec.level) ~= "number" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local blocks = {
    { weight = WEIGHTS.level, block = levelBlock(rec) },
    { weight = WEIGHTS.access, block = accessBlock(rec) },
    { weight = WEIGHTS.gear, block = gearBlock(rec, ctx, goal) },
    { weight = WEIGHTS.professions, block = professionsBlock(rec) },
  }
  local total, sum, steps, texts, allDone = 0, 0, {}, {}, true
  for _, entry in ipairs(blocks) do
    local block = entry.block
    -- Ein fehlender Block (z. B. keine Berufe) entfällt, die anderen Anteile werden hochgerechnet
    if block then
      total = total + entry.weight
      sum = sum + entry.weight * block.progress
      for _, step in ipairs(block.steps) do
        steps[#steps + 1] = step
      end
      texts[#texts + 1] = block.text
      if block.progress < 1 then
        allDone = false
      end
    end
  end
  local progress = (total > 0) and clamp01(sum / total) or 0
  return {
    title = L.goalRaidTitle, progress = progress, done = allDone, steps = steps,
    summary = table.concat(texts, " · "),
  }
end

-- Wählbar: für jeden gespeicherten Charakter, bei dem das Ziel noch Arbeit bedeutet (noch nicht Stufe 60 reicht nicht:
-- auch Stufe-60-Charaktere können Ausrüstung und Berufe ausbauen)
local function options(ctx)
  local list = {}
  local keys = {}
  for key in pairs(ctx.chars) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    if (a == ctx.myKey) ~= (b == ctx.myKey) then
      return a == ctx.myKey
    end
    return a < b
  end)
  for _, key in ipairs(keys) do
    local rec = ctx.chars[key]
    local label = L.goalRaidTitle
    if key ~= ctx.myKey then
      label = label .. " " .. string.format(L.optForChar, rec.name or key)
    end
    list[#list + 1] = { label = label, goal = { id = "raidready", char = key } }
  end
  return list
end

Goals.register({
  id = "raidready",
  order = 10,
  titleKey = "goalRaidTitle",
  explainKey = "goalRaidExplain",
  scope = "char",
  category = "raid",
  spans = { long = true },
  icon = "Interface\\Icons\\INV_Misc_Head_Dragon_01", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = options,
  evaluate = evaluate,
  wantedQuests = wantedQuests,
  noTarget = true,
  fields = function(ctx)
    return { { key = "char", kind = "character", default = ctx.myKey } }
  end,
})
