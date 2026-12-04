local ADDON, ns = ...

-- Planner (0.3.0, überarbeitet): der Abendplaner. Sammelt Kandidaten aus den offenen Schritten der Ziele und aus den Schätzen,
-- bewertet sie (Nutzen je Minute) und füllt das Zeitbudget. Nichts wird im Kampf gelesen.
--
-- Kandidat: { key, title, reason, kind, minutes, benefit, source = "goal"|"treasure"|"bridge", goalTitle, char, questID,
--   weight, small, count, goalId, stepKey, siblings }
-- Plan: { budget, used, quick = { Kandidaten }, items = { Kandidaten }, rest = { Kandidaten mit restReason },
--   empty = Hinweis-Schlüssel oder nil, nextBudget = nächstgrößeres Budget oder nil }
-- Laufender Vorschlag je Charakter: GoalHubDB.activeByChar[Name-Realm] = { key, title, kind, startedAt, elapsed, char, questID,
--   goalId, stepKey, siblings, goneAt, denied }. GoalHub misst nie ohne Bestätigung des Spielers.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals
local Treasures = ns.Treasures
local Timing = ns.Timing

local Planner = { listeners = {} }
ns.Planner = Planner

local BUDGETS = { 30, 60, 120 }
local QUICK_TOTAL = 3 -- "Schnell erledigt": höchstens so viele Minuten insgesamt
local MIN_FILL = 10 -- "Weiter leveln" füllt die Restzeit ab so vielen Minuten
local MAX_LEVEL = 60
local ACTIVE_LIMIT = 4 * 3600 -- gelaufene Zeit, nach der ein Vorschlag ohne Messung endet
local OFFLINE_LIMIT = 24 * 3600 -- so lange darf der Charakter ausgeloggt sein, damit die Uhr weiterläuft
-- Aufschlag für Schritte der obersten Ziele (Annahme: das Erste, was du dir gewünscht hast, ist dir am wichtigsten)
local GOAL_WEIGHT = { 1.3, 1.15 }
-- Annahme, im Spiel prüfen: Nutzen und Minuten der Schätze (feste Werte, das Lernen skaliert sie nicht)
local TREASURE = {
  start = { kind = "quest", minutes = 5, benefit = 60 },
  equip = { kind = "other", minutes = 1, benefit = 70 },
  learn = { kind = "other", minutes = 1, benefit = 55 },
  send = { kind = "other", minutes = 5, benefit = 40 },
  craft = { kind = "craft", benefit = 50 },
  discard = { kind = "other", minutes = 1, benefit = 20 }, -- 0.8.1 "Kann weg": Quest-Gegenstände aus den Taschen räumen
  sell = { kind = "sell" },
}
-- Welche Abschnitte des Bestands in dieser Sitzung gelesen sein müssen, damit "verschwunden" verlässlich ist
local REQUIRED_SECTIONS = { "basics", "equipped", "bags" }

local cache = nil

local function now()
  return (type(time) == "function") and time() or 0
end

---------------------------------------------------------------------------
-- Einstellungen und Zustand
---------------------------------------------------------------------------

function Planner.addListener(fn)
  table.insert(Planner.listeners, fn)
end

function Planner.invalidate()
  cache = nil
  for _, fn in ipairs(Planner.listeners) do
    ns.safe("planner:listener", fn)
  end
end

function Planner.budget()
  local budget = ns.db and ns.db.settings.budget
  for _, allowed in ipairs(BUDGETS) do
    if budget == allowed then
      return budget
    end
  end
  return 60
end

function Planner.setBudget(minutes)
  for _, allowed in ipairs(BUDGETS) do
    if minutes == allowed and ns.db then
      ns.db.settings.budget = minutes
      Planner.invalidate()
      return true
    end
  end
  return false
end

Planner.budgets = BUDGETS

-- Der Spieltag als Text "JJJJ-MM-TT" mit Tagesbeginn um 6 Uhr (ns.dayKey, wie bei den Zielen); "Heute nicht" gilt bis zum nächsten Tag.
-- Ältere Einträge tragen eine Zahl (Jahr * 1000 + Tag im Jahr): Sie gelten als abgelaufen und werden beim nächsten Plan entfernt.
function Planner.today()
  return ns.dayKey()
end

local function validActive(active)
  return type(active) == "table" and type(active.key) == "string"
    and (type(active.startedAt) == "number" or type(active.elapsed) == "number")
end

-- Der laufende Vorschlag des aktuellen Charakters
function Planner.active()
  local key = ns.charKey()
  local store = ns.db and ns.db.activeByChar
  local active = key and type(store) == "table" and store[key] or nil
  if validActive(active) then
    return active
  end
  return nil
end

-- Wie lange der Vorschlag gelaufen ist (Sekunden), ohne die Zeit, in der der Charakter ausgeloggt war
function Planner.elapsedSeconds(active, untilTime)
  local seconds = type(active.elapsed) == "number" and active.elapsed or 0
  if type(active.startedAt) == "number" then
    local stop = untilTime or now()
    if type(active.goneAt) == "number" and active.goneAt < stop then
      stop = active.goneAt -- seit dem Verschwinden zählt nichts mehr (auch nicht bis zum Logout)
    end
    seconds = seconds + math.max(0, stop - active.startedAt)
  end
  return seconds
end

local function skippedStore()
  local key = ns.charKey()
  if not ns.db or not key then
    return {}
  end
  if type(ns.db.skipped) ~= "table" then
    ns.db.skipped = {}
  end
  if type(ns.db.skipped[key]) ~= "table" then
    ns.db.skipped[key] = {}
  end
  return ns.db.skipped[key]
end

---------------------------------------------------------------------------
-- Kandidaten sammeln
---------------------------------------------------------------------------

local function goalKeyOf(goal)
  if goal.uid then
    return "u" .. tostring(goal.uid) -- seit 0.6.0 trägt jedes Ziel eine uid (zwei Ziele derselben Art bleiben getrennt)
  end
  return tostring(goal.id) .. ":" .. tostring(goal.char) .. ":" .. tostring(goal.param) .. ":" .. tostring(goal.target)
end

-- Schlüssel eines Fundes aus "Schätze" (Ziel-Schritte verweisen darauf, damit nichts doppelt zählt)
function Planner.findKey(find)
  return tostring(find.action) .. ":" .. tostring(find.key or find.itemID)
end

local function goalCandidates(myKey, out, claimed, levelCand)
  -- 0.16.1: der Vorrats-Schritt, den "Was farme ich heute?" als Vorschlag zeigt, kommt nicht noch einmal als Plan-Eintrag (und umgekehrt nicht doppelt)
  local claimUid, claimStep
  if ns.Supply then
    claimUid, claimStep = ns.Supply.claimed()
  end
  for _, item in ipairs(Goals.openSteps()) do
    local entry, step = item.goal, item.step
    if claimUid and entry.uid == claimUid and step.key == claimStep then
      -- belegt vom Vorschlag
    elseif entry.char == myKey or entry.char == "*" then
      if step.treasureKey then
        claimed[step.treasureKey] = true
      end
      for _, treasureKey in ipairs(step.treasureKeys or {}) do
        claimed[treasureKey] = true
      end
      local result = entry.result or {}
      if step.kind == "level" and levelCand and entry.char == myKey then
        -- Der Stufen-Schritt und der Restfüller "Weiter leveln" sind derselbe Kandidat; der Grund nennt das Ziel
        levelCand.goalTitle = result.title
        levelCand.reason = string.format(L.planReasonGoal, result.title or "") .. (levelCand.rxpReason and (" " .. levelCand.rxpReason) or "")
      elseif step.estMinutes ~= nil or step.kind ~= "other" then
        -- Ohne Minutenangabe und mit der Art "other" (z. B. Ruf) taugt ein Schritt nicht für die Reihenfolge
        local siblings = {}
        for _, sibling in ipairs(result.steps or {}) do
          siblings[#siblings + 1] = sibling.key
        end
        out[#out + 1] = {
          key = "goal:" .. goalKeyOf(entry.goal) .. "|" .. tostring(step.key),
          title = step.title, reason = string.format(L.planReasonGoal, result.title or ""),
          kind = step.kind, minutes = Timing.estimate(step.kind, step.estMinutes), benefit = step.benefit, source = "goal",
          goalTitle = result.title, char = entry.char, questID = step.questID,
          weight = GOAL_WEIGHT[entry.index or 0] or 1, hint = step.hint,
          goalId = entry.goal.uid or Goals.identity(entry.goal), stepKey = step.key, siblings = siblings,
        }
      end
    end
  end
end

local function treasureCandidates(out, claimed)
  local finds = Treasures.find()
  local groups = {}
  for _, find in ipairs(finds) do
    -- "Kann weg": nur sichere Funde kommen in den Plan; "bitte prüfen" ist keine Aufgabe, die GoalHub empfiehlt
    local planned = find.action ~= "discard" or find.sure == true
    if planned and TREASURE[find.action or ""] and not claimed[Planner.findKey(find)] then
      groups[find.action] = groups[find.action] or {}
      table.insert(groups[find.action], find)
    end
  end
  local function add(action, fields)
    fields.kind = fields.kind or TREASURE[action].kind
    fields.source = "treasure"
    fields.weight = 1
    fields.action = action
    out[#out + 1] = fields
  end
  for _, find in ipairs(groups.start or {}) do
    add("start", { key = "treasure:start:" .. tostring(find.itemID), title = string.format(L.planTitleStart, find.title),
      reason = L.planReasonTreasure, minutes = Timing.estimate("quest", TREASURE.start.minutes, true), benefit = TREASURE.start.benefit })
  end
  for _, find in ipairs(groups.craft or {}) do
    add("craft", { key = "treasure:craft:" .. tostring(find.key or find.itemID), title = string.format(L.planTitleCraft, find.title),
      reason = L.planReasonTreasure, minutes = Timing.estimate("craft"), benefit = TREASURE.craft.benefit })
  end
  -- Gebündelt: gleichartige kleine Schätze zu einem Kandidaten (lässt sich bei knappem Budget teilen)
  local function bundle(action, oneKey, manyKey, partKey, unit)
    local list = groups[action]
    if not list or #list == 0 then
      return
    end
    local titles = {}
    for i, find in ipairs(list) do
      titles[i] = find.title
    end
    local total = #list
    add(action, {
      key = "treasure:" .. action,
      title = (total == 1) and string.format(L[oneKey], titles[1]) or string.format(L[manyKey], total),
      reason = L.planReasonTreasure, minutes = unit * total, benefit = TREASURE[action].benefit, count = total,
      unit = unit, titles = titles, oneKey = oneKey, manyKey = manyKey, partKey = partKey,
    })
  end
  bundle("equip", "planTitleEquip", "planTitleEquipMany", "planTitleEquipPart", Timing.estimate("other", TREASURE.equip.minutes, true))
  bundle("learn", "planTitleLearn", "planTitleLearnMany", "planTitleLearnPart", Timing.estimate("other", TREASURE.learn.minutes, true))
  bundle("send", "planTitleSend", "planTitleSendMany", "planTitleSendPart", Timing.estimate("other", TREASURE.send.minutes, true))
  bundle("discard", "planTitleDiscard", "planTitleDiscardMany", "planTitleDiscardPart", Timing.estimate("other", TREASURE.discard.minutes, true))
  if groups.sell and #groups.sell > 0 then
    local best, value = 30, 0
    for _, find in ipairs(groups.sell) do
      best = math.max(best, math.min(60, math.floor(find.score or 30)))
      value = value + (type(find.value) == "number" and find.value or 0)
    end
    add("sell", { key = "treasure:sell", title = string.format(L.planTitleSell, ns.formatMoney(value)),
      reason = L.planReasonTreasure, minutes = Timing.estimate("sell", nil), benefit = best, count = #groups.sell })
  end
end

-- Erinnerungen des aktuellen Charakters mit Art und Minuten sind Kandidaten; dringende bekommen einen Aufschlag.
-- Erinnerungen für andere Charaktere stehen nur im Block "Nicht vergessen", sie sind nie Kandidaten.
local URGENT_BONUS = 1.5

local function reminderCandidates(out)
  if not ns.Reminders then
    return
  end
  for _, item in ipairs(ns.Reminders.list()) do
    if item.forMe and item.kind and type(item.minutes) == "number" then
      out[#out + 1] = {
        -- mit Zusatzsatz (nächster Munitionshändler) steht der kurze Text oben und der Satz darunter, statt abgeschnitten zu werden
        key = "reminder:" .. item.key, title = item.base or item.text, reason = item.sentence or L.planReasonReminder, longReason = item.sentence ~= nil, kind = item.kind,
        minutes = Timing.estimate(item.kind, item.minutes, true), benefit = (item.benefit or 40) * (item.urgent and URGENT_BONUS or 1),
        source = "reminder", weight = 1, reminderKey = item.key, urgent = item.urgent,
      }
    end
  end
end

-- "Weiter leveln" (mit RestedXP, wenn es geladen ist). Füllt am Ende die Restzeit auf.
local function levelCandidate(rec)
  if type(rec) ~= "table" or type(rec.level) ~= "number" or rec.level >= MAX_LEVEL then
    return nil
  end
  local info = ns.Bridges and ns.Bridges.restedxp()
  local candidate = {
    key = "level:fill", title = L.planTitleLevel, reason = L.planReasonLevel, kind = "level",
    minutes = Timing.estimate("level"), benefit = 40, source = "goal", weight = 1, fill = true,
  }
  if info and info.loaded then
    candidate.title = L.planTitleLevelRxp
    candidate.source = "bridge"
    if info.guide and info.step then
      candidate.rxpReason = string.format(L.planReasonRxpBoth, info.guide, info.step)
    elseif info.guide then
      candidate.rxpReason = string.format(L.planReasonRxpGuide, info.guide)
    elseif info.step then
      candidate.rxpReason = string.format(L.planReasonRxpStep, info.step)
    end
    candidate.reason = candidate.rxpReason or candidate.reason
  end
  return candidate
end

---------------------------------------------------------------------------
-- Pläne
---------------------------------------------------------------------------

local function emptyPlan()
  return { budget = Planner.budget(), used = 0, quick = {}, items = {}, rest = {} }
end

local function round(minutes)
  return math.max(1, math.floor(minutes + 0.5))
end

local function value(candidate)
  return candidate.benefit / math.max(candidate.minutes, 0.1) * (candidate.weight or 1)
end

local function byValue(a, b)
  local va, vb = value(a), value(b)
  if va ~= vb then
    return va > vb
  end
  return a.key < b.key
end

local function nextLarger(budget)
  for _, allowed in ipairs(BUDGETS) do
    if allowed > budget then
      return allowed
    end
  end
  return nil
end

local function copy(candidate)
  local out = {}
  for key, v in pairs(candidate) do
    out[key] = v
  end
  return out
end

-- "etwa 45 Minuten" (Einzahl und Mehrzahl, unter einer halben Minute "unter einer Minute")
function Planner.minutesText(minutes)
  if type(minutes) ~= "number" or minutes < 0.5 then
    return L.planUnderMinute
  end
  minutes = math.floor(minutes + 0.5)
  if minutes == 1 then
    return L.planMinute
  end
  return string.format(L.planMinutes, minutes)
end

-- Beendet den laufenden Vorschlag. done = true misst die gelaufene Zeit (nur auf Wunsch des Spielers).
function Planner.finish(done)
  local active = Planner.active()
  if not active then
    return nil
  end
  local minutes = Planner.elapsedSeconds(active, active.goneAt) / 60
  if done then
    Timing.record(active.kind, minutes)
    -- 0.12.0 (Fassung 2): war der Vorschlag ein Schritt einer Anleitung, ist er mit "Erledigt" auch dort abgehakt (andere Ziele lehnen das ab)
    if active.goalId and active.stepKey then
      ns.safe("planner:tickStep", Goals.tickStep, active.goalId, active.stepKey, true)
    end
  end
  ns.db.activeByChar[ns.charKey()] = nil
  if ns.Tracker then
    ns.Tracker.refresh()
  end
  Planner.invalidate()
  return minutes
end

-- "Sieht erledigt aus. Stimmt das?" -> "Ja, erledigt": misst bis zu dem Zeitpunkt, an dem es verschwunden ist
function Planner.confirmDone()
  local active = Planner.active()
  if not active or not active.goneAt then
    return nil
  end
  local title = active.title
  local minutes = Planner.finish(true)
  ns.print(string.format(L.planConfirmed, Planner.minutesText(minutes or 0), title or ""))
  return minutes
end

-- "Nein, läuft noch": erst bei erneutem Verschwinden wieder fragen
function Planner.denyGone()
  local active = Planner.active()
  if not active then
    return
  end
  active.goneAt = nil
  active.denied = true
  if ns.Tracker then
    ns.Tracker.refresh()
  end
  Planner.invalidate()
end

-- Prüft, ob der laufende Vorschlag nach einer Neuauswertung nicht mehr offen ist. Nur wenn die Lage verlässlich ist,
-- merkt GoalHub den Zeitpunkt (goneAt) und fragt den Spieler. Gemessen wird nie ohne seine Bestätigung.
local function verifyActive(openKeys)
  local active = Planner.active()
  if not active then
    return
  end
  if Planner.elapsedSeconds(active) > ACTIVE_LIMIT then
    Planner.finish(false) -- nach mehr als 4 Stunden gelaufener Zeit: ohne Messung beenden
    return
  end
  if openKeys[active.key] then
    if active.goneAt or active.denied then
      active.goneAt, active.denied = nil, nil -- ist wieder da
      if ns.Tracker then
        ns.Tracker.refresh()
      end
    end
    return
  end
  if type(active.startedAt) ~= "number" or active.char ~= ns.charKey() or Compat.pendingDetails then
    return
  end
  local read = ns.Snapshot and ns.Snapshot.sessionRead or {}
  local needed = { unpack(REQUIRED_SECTIONS) }
  if active.kind == "craft" then
    needed[#needed + 1] = "professions"
  end
  for _, section in ipairs(needed) do
    if not read[section] then
      return
    end
  end
  if active.goalId then
    local entry
    for _, candidate in ipairs(Goals.list()) do
      -- Ältere Daten tragen die Identität statt der uid: sie finden das erste langfristige Ziel dieser Art, sonst ist das Ziel weg
      if candidate.goal.uid == active.goalId
        or (candidate.span ~= "today" and Goals.identity(candidate.goal) == active.goalId) then
        entry = candidate
        break
      end
    end
    if not entry then
      local title = active.title
      Planner.finish(false)
      ns.print(string.format(L.planGoalRemoved, title or ""))
      return
    end
    if entry.result.unavailable then
      return
    end
    local explicitDone = false
    local current = {}
    for _, step in ipairs(entry.result.steps) do
      current[step.key] = true
      if step.key == active.stepKey and step.done then
        explicitDone = true
      end
    end
    if not explicitDone then
      -- Tauchen neue Schritte auf (z. B. die Questreihe ist jetzt bekannt), hat sich das Ziel geändert: nicht erledigt
      local before = {}
      for _, sibling in ipairs(active.siblings or {}) do
        before[sibling] = true
      end
      for stepKey in pairs(current) do
        if not before[stepKey] then
          local title = active.title
          Planner.finish(false)
          ns.print(string.format(L.planChanged, title or ""))
          return
        end
      end
    end
  end
  if active.denied or active.goneAt then
    return
  end
  active.goneAt = now()
  if ns.Tracker then
    ns.Tracker.refresh()
  end
end

function Planner.plan()
  if cache then
    return cache
  end
  if ns.inCombat() then
    return emptyPlan()
  end
  local myKey = ns.charKey()
  local rec = myKey and ns.db and ns.db.chars[myKey] or nil
  local all, claimed = {}, {}
  -- Feste Reihenfolge einer Neuberechnungs-Welle: Schätze, Ziele, Erinnerungen, dann der Planer selbst (jede Stufe hier gewärmt)
  Treasures.find()
  Goals.list()
  if ns.Reminders then
    ns.Reminders.list()
  end
  local levelCand = levelCandidate(rec)
  goalCandidates(myKey, all, claimed, levelCand)
  treasureCandidates(all, claimed)
  reminderCandidates(all)
  local openKeys = {}
  for _, candidate in ipairs(all) do
    openKeys[candidate.key] = true
  end
  if levelCand then
    openKeys[levelCand.key] = true
  end
  verifyActive(openKeys)

  -- Übersprungene (von heute) und der laufende Vorschlag kommen nicht erneut
  local today = Planner.today()
  local skipped = skippedStore()
  for key, day in pairs(skipped) do
    if day ~= today then
      skipped[key] = nil
    end
  end
  local active = Planner.active()
  local pool = {}
  for _, candidate in ipairs(all) do
    candidate.minutes = round(candidate.minutes)
    if skipped[candidate.key] ~= today and not (active and active.key == candidate.key) then
      pool[#pool + 1] = candidate
    end
  end
  if levelCand and skipped[levelCand.key] ~= today and not (active and active.key == levelCand.key) then
    levelCand.minutes = round(levelCand.minutes)
  else
    levelCand = nil
  end

  local budget = Planner.budget()
  local plan = { budget = budget, used = 0, quick = {}, items = {}, rest = {} }
  local quick, normal = {}, {}
  for _, candidate in ipairs(pool) do
    -- "Schnell erledigt" nur für Kandidaten mit höchstens 3 Minuten Gesamtdauer
    candidate.small = candidate.minutes <= QUICK_TOTAL
    table.insert(candidate.small and quick or normal, candidate)
  end
  table.sort(quick, byValue)
  table.sort(normal, byValue)
  local function toRest(candidate)
    candidate.restReason = string.format(L.planRestReason, Planner.minutesText(candidate.minutes))
    table.insert(plan.rest, candidate)
  end
  local function place(candidate, target)
    local free = budget - plan.used
    if candidate.minutes <= free then
      plan.used = plan.used + candidate.minutes
      table.insert(target, candidate)
      return
    end
    -- Ein Bündel, das nicht ganz passt, wird geteilt: der Rest steht unter "Passt heute nicht mehr hinein"
    if candidate.count and candidate.count > 1 and candidate.unit then
      local fit = math.floor(free / candidate.unit)
      if fit >= 1 then
        local part = copy(candidate)
        part.count, part.minutes = fit, fit * candidate.unit
        part.title = string.format(L[candidate.partKey], fit, candidate.count)
        plan.used = plan.used + part.minutes
        table.insert(target, part)
        local left = copy(candidate)
        left.key = candidate.key .. ":rest"
        left.count, left.minutes = candidate.count - fit, (candidate.count - fit) * candidate.unit
        left.title = (left.count == 1) and string.format(L[candidate.oneKey], candidate.titles[candidate.count])
          or string.format(L[candidate.manyKey], left.count)
        toRest(left)
        return
      end
    end
    toRest(candidate)
  end
  -- Kleinkram kommt immer zuerst, als Block "Schnell erledigt"
  for _, candidate in ipairs(quick) do
    place(candidate, plan.quick)
  end
  for _, candidate in ipairs(normal) do
    place(candidate, plan.items)
  end
  -- "Weiter leveln" füllt als Letztes die Restzeit auf, ab 10 Minuten
  if levelCand and budget - plan.used >= MIN_FILL then
    levelCand.minutes = budget - plan.used
    plan.used = budget
    table.insert(plan.items, levelCand)
  end
  if #plan.quick == 0 and #plan.items == 0 then
    local missing = not rec or not rec.seen or not rec.seen.bank or not rec.seen.mail
    if #plan.rest > 0 then
      plan.empty = "planNothingFits"
      plan.nextBudget = nextLarger(budget)
    elseif missing then
      plan.empty = "planNeedData"
    elseif #Goals.list() == 0 then
      plan.empty = "planNoGoals"
    else
      plan.empty = "planAllDone"
    end
  end
  cache = plan
  return plan
end

-- Prüft den laufenden Vorschlag unabhängig vom Fenster (entprellt nach jeder Neuauswertung)
function Planner.check()
  if ns.inCombat() or not Planner.active() then
    return
  end
  cache = nil
  Planner.plan()
end

function Planner.scheduleCheck()
  if not Planner.active() then
    return
  end
  ns.schedule("planner", 1, function()
    ns.afterCombat(Planner.check)
  end)
end

---------------------------------------------------------------------------
-- Starten, Überspringen
---------------------------------------------------------------------------

local function findCandidate(key)
  local plan = Planner.plan()
  for _, list in ipairs({ plan.quick, plan.items }) do
    for _, candidate in ipairs(list) do
      if candidate.key == key then
        return candidate
      end
    end
  end
  return nil
end

-- Startet einen Vorschlag aus dem aktuellen Plan. Läuft schon einer, passiert nichts, außer force = true (nach Rückfrage).
-- Liefert true, wenn er gestartet wurde.
function Planner.start(key, force)
  local candidate = findCandidate(key)
  if not candidate or not ns.db or not ns.charKey() then
    return false
  end
  if Planner.active() then
    if not force then
      return false
    end
    Planner.finish(false) -- der bisherige Vorschlag endet ohne Messung
  end
  ns.db.activeByChar[ns.charKey()] = {
    key = candidate.key, title = candidate.title, kind = candidate.kind, startedAt = now(), elapsed = 0,
    char = ns.charKey(), questID = candidate.questID, goalId = candidate.goalId, stepKey = candidate.stepKey,
    siblings = candidate.siblings,
  }
  if candidate.questID and not ns.inCombat() then
    Compat.trackQuest(candidate.questID) -- das Spiel verfolgt die Quest, wenn sie im Log steht (nie im Kampf)
  end
  if ns.Tracker then
    ns.Tracker.refresh()
  end
  Planner.invalidate()
  return true
end

-- Wurde dieser Vorschlag heute mit "Heute nicht" übersprungen? (0.16.2: eine übersprungene Erinnerung zählt für "Nicht vergessen" als geplant und bleibt weg)
function Planner.skippedToday(key)
  return skippedStore()[key] == Planner.today()
end

-- "Heute nicht": der Vorschlag kommt bis zum nächsten Tag nicht wieder (je Charakter)
function Planner.skip(key)
  if not ns.db or type(key) ~= "string" or not ns.charKey() then
    return false
  end
  skippedStore()[key] = Planner.today()
  Planner.invalidate()
  return true
end

---------------------------------------------------------------------------
-- Laden, Ausloggen
---------------------------------------------------------------------------

-- Beim Laden: alte Einzelfelder den Charakteren zuordnen, Beschädigtes entfernen, die Uhr nach dem Einloggen weiterlaufen lassen
ns.addHook("init", function()
  local db = ns.db
  local key = ns.charKey()
  if type(db.activeByChar) ~= "table" then
    db.activeByChar = {}
  end
  if type(db.skipped) ~= "table" then
    db.skipped = {}
  end
  -- Daten aus 0.3.0: ein einzelner laufender Vorschlag und "Heute nicht" ohne Charakter
  if db.active ~= nil then
    if validActive(db.active) then
      local owner = type(db.active.char) == "string" and db.active.char or key
      if owner and not db.activeByChar[owner] then
        db.activeByChar[owner] = db.active
      end
    end
    db.active = nil
  end
  local legacy = {}
  for k, v in pairs(db.skipped) do
    if type(v) == "number" then
      legacy[k] = v
    end
  end
  for k, v in pairs(legacy) do
    db.skipped[k] = nil
    if key then
      db.skipped[key] = type(db.skipped[key]) == "table" and db.skipped[key] or {}
      db.skipped[key][k] = v
    end
  end
  local stamp = now()
  for owner, active in pairs(db.activeByChar) do
    if not validActive(active) then
      db.activeByChar[owner] = nil
    elseif Planner.elapsedSeconds(active) > ACTIVE_LIMIT then
      db.activeByChar[owner] = nil
    elseif owner == key and type(active.startedAt) ~= "number" then
      -- ausgeloggt gewesen: nach mehr als 24 Stunden endet er ohne Messung, sonst läuft die Uhr weiter
      if type(active.loggedOutAt) == "number" and stamp - active.loggedOutAt > OFFLINE_LIMIT then
        db.activeByChar[owner] = nil
      else
        active.startedAt, active.loggedOutAt = stamp, nil
      end
    end
  end
end)

-- Beim Ausloggen die bisher gelaufene Zeit sichern: Offline-Zeit zählt nicht
local function onLogout()
  -- Zuerst die offenen Heute-Ziele ein letztes Mal messen (auch bei ausgeschalteter Leiste), damit "Gestern offen" stimmt
  ns.safe("goalsMeasure:logout", Goals.measure)
  local active = Planner.active()
  if active and type(active.startedAt) == "number" then
    active.elapsed = Planner.elapsedSeconds(active, active.goneAt) -- mit goneAt nur bis dahin, nicht bis zum Logout
    active.startedAt = nil
    active.loggedOutAt = now()
  end
end

if Compat.has("CreateFrame") then
  local made, frame = pcall(CreateFrame, "Frame")
  if made and type(frame) == "table" then
    -- Annahme, im Spiel prüfen: PLAYER_LOGOUT kommt beim Ausloggen und Beenden; sonst bleibt startedAt stehen (4-Stunden-Grenze)
    pcall(frame.RegisterEvent, frame, "PLAYER_LOGOUT")
    frame:SetScript("OnEvent", function(_, event)
      if event == "PLAYER_LOGOUT" then
        ns.safe("event:PLAYER_LOGOUT", onLogout)
      end
    end)
  end
end

Goals.addListener(Planner.invalidate)
Treasures.addListener(Planner.invalidate)
Goals.addListener(Planner.scheduleCheck)
Treasures.addListener(Planner.scheduleCheck)
ns.addHook("language", Planner.invalidate)
