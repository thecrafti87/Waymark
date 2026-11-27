local ADDON, ns = ...

-- Ziel "Gemeinsam spielen" (0.17.0): soziale Ziele mit zählbaren Unterarten. Wofür das ist: Spiele, die man nicht allein spielt (Gilde, Gruppe, Handel,
-- Freunde), bekommen ein Ziel mit Fortschritt wie jedes andere.
--
-- Unterarten (param): guild (einer Gilde beitreten), friends (N Freunde auf der Liste), trades (N Handel abschließen), groups (N-mal einer Gruppe beitreten),
-- bosses (N Dungeon-Bosse mit einer Gruppe besiegen), emotes (N Emotes benutzen). Gezählt wird ab dem Anlegen des Ziels (langfristig).
--   Nicht gebaut (Begründung im Abschlussbericht): "N Spieler mit einem Zauber stärken" (braucht das Kampfprotokoll, im Kampf gesperrt) und "Lagerfeuer"
--   (das Spiel gibt dafür kein sauberes Signal).
--
-- Gezählt wird nur über Ereignisse, die das Spiel meldet. Alles ist Annahme, im Spiel prüfen: ob Forever diese Ereignisse und Funktionen hat (GROUP_JOINED,
-- TRADE_ACCEPT_UPDATE, TRADE_CLOSED, ENCOUNTER_END, CHAT_MSG_TEXT_EMOTE, FRIENDLIST_UPDATE, PLAYER_GUILD_UPDATE, IsInGuild, IsInGroup,
-- C_FriendList.GetNumFriends). Fehlt eine Voraussetzung oder ist ein Wert geheim, sagt das Ziel "kann GoalHub hier nicht zählen" und lässt sich von Hand
-- abhaken (Goals.tickStep), wie ein freies Ziel.
-- Im Kampf liest GoalHub nichts: Ereignisse im Kampf werden gemerkt und erst nach dem Kampf ausgewertet (ns.afterCombat); die Argumente des Ereignisses werden
-- vorher festgehalten (Zahlen, keine Namen).
-- Datenschutz: gespeichert werden nur Zähler (GoalHubDB.chars[...].social = { trades, groups, bosses, emotes, friends, guild }), nie der Name eines Spielers.
-- Beim Emote vergleicht GoalHub den Absender kurz mit dem eigenen Namen und vergisst ihn gleich wieder.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local Social = {}
ns.Social = Social

Social.MAX_TARGET = 1000
Social.MAX_COUNT = 1000000000

-- key, Zähler (counter) oder absoluter Wert (abs), Ereignisse, die zum Zählen gebraucht werden, Texte, Vorgabe für den Zielwert
local KINDS = {
  { key = "guild", abs = "guild", nameKey = "socKindGuild", titleKey = "goalSocialGuild", stepKey = "stepSocialGuild", hintKey = "stepSocialGuildHint", default = 1, single = true },
  { key = "friends", abs = "friends", nameKey = "socKindFriends", titleKey = "goalSocialFriends", stepKey = "stepSocialFriends", hintKey = "stepSocialFriendsHint", default = 5 },
  { key = "trades", counter = "trades", events = { "TRADE_ACCEPT_UPDATE", "TRADE_CLOSED" }, nameKey = "socKindTrades", titleKey = "goalSocialTrades", stepKey = "stepSocialTrades", hintKey = "stepSocialTradesHint", default = 3 },
  { key = "groups", counter = "groups", events = { "GROUP_JOINED" }, nameKey = "socKindGroups", titleKey = "goalSocialGroups", stepKey = "stepSocialGroups", hintKey = "stepSocialGroupsHint", default = 3 },
  { key = "bosses", counter = "bosses", events = { "ENCOUNTER_END" }, nameKey = "socKindBosses", titleKey = "goalSocialBosses", stepKey = "stepSocialBosses", hintKey = "stepSocialBossesHint", default = 5 },
  { key = "emotes", counter = "emotes", events = { "CHAT_MSG_TEXT_EMOTE" }, nameKey = "socKindEmotes", titleKey = "goalSocialEmotes", stepKey = "stepSocialEmotes", hintKey = "stepSocialEmotesHint", default = 10 },
}
local byKey = {}
for _, kind in ipairs(KINDS) do
  byKey[kind.key] = kind
end
Social.kinds = KINDS
Social.byKey = byKey

local registered = {} -- Ereignis -> true, wenn das Spiel es kennt (Anmelden hat geklappt)
Social.registered = registered

---------------------------------------------------------------------------
-- Was lässt sich zählen?
---------------------------------------------------------------------------

-- Kann GoalHub diese Unterart in dieser Spielfassung zählen? Ohne die Ereignisse oder Funktionen: nein (dann hakt der Spieler von Hand ab).
function Social.canCount(key)
  local kind = byKey[key]
  if not kind then
    return false
  end
  if key == "guild" then
    return Compat.has("IsInGuild")
  elseif key == "friends" then
    return Compat.has("C_FriendList.GetNumFriends")
  end
  for _, event in ipairs(kind.events or {}) do
    if not registered[event] then
      return false
    end
  end
  if key == "bosses" then
    return Compat.has("IsInInstance") and Compat.has("IsInGroup")
  end
  return true
end

local function recOf(key)
  return key and ns.db and ns.db.chars and ns.db.chars[key] or nil
end

local function socialOf(rec, create)
  if type(rec) ~= "table" then
    return nil
  end
  if type(rec.social) ~= "table" then
    if not create then
      return nil
    end
    rec.social = {}
  end
  return rec.social
end

---------------------------------------------------------------------------
-- Zählen (Ereignisse)
---------------------------------------------------------------------------

-- Erhöht einen Zähler des aktuellen Charakters. Nur Zahlen; geschützt gegen Überlauf.
local function bump(counter, n)
  if ns.dbReadOnly then
    return
  end
  local rec = recOf(ns.charKey())
  local s = socialOf(rec, true)
  if not s then
    return
  end
  s[counter] = math.min((tonumber(s[counter]) or 0) + (n or 1), Social.MAX_COUNT)
  Goals.invalidate()
end
Social.bump = bump

-- Auswerten, aber erst nach dem Kampf (im Kampf liest GoalHub nichts)
local function later(fn)
  ns.afterCombat(function()
    ns.safe("social:count", fn)
  end)
end

local tradeBoth = false -- haben im offenen Handel beide zugestimmt?

local handlers = {}

function handlers.TRADE_ACCEPT_UPDATE(player, target)
  -- Annahme, im Spiel prüfen: die zwei Argumente sind 1 oder 0 (Zustimmung des Spielers und des anderen)
  tradeBoth = Compat.flag(player) == true and Compat.flag(target) == true
end

-- Ein Handel zählt einmal, auch wenn beide Signale kommen (TRADE_CLOSED nach Zustimmung und die Systemmeldung "Handel abgeschlossen"): innerhalb von
-- 5 Sekunden gilt das zweite Signal als dasselbe.
local lastTrade
local function countTrade()
  local at = type(GetTime) == "function" and GetTime() or nil
  if at and lastTrade and at - lastTrade < 5 then
    return
  end
  lastTrade = at
  bump("trades")
end

function handlers.TRADE_CLOSED()
  -- Annahme, im Spiel prüfen: wurde der Handel nach beidseitiger Zustimmung geschlossen, ist er abgeschlossen (ein Abbruch davor setzt tradeBoth zurück)
  local done = tradeBoth
  tradeBoth = false
  if done then
    later(countTrade)
  end
end

-- Zweites Signal für den Handel. Annahme, im Spiel prüfen: UI_INFO_MESSAGE(art, text) meldet den Text von ERR_TRADE_COMPLETE, wenn ein Handel gelingt.
function handlers.UI_INFO_MESSAGE(_, message)
  message = Compat.str(message)
  local wanted = Compat.globalString("ERR_TRADE_COMPLETE")
  if message and wanted and message == wanted then
    later(countTrade)
  end
end

function handlers.TRADE_SHOW()
  tradeBoth = false
end

function handlers.GROUP_JOINED()
  later(function()
    bump("groups")
  end)
end

-- ENCOUNTER_END(encounterID, name, difficultyID, groupSize, success): Annahme, im Spiel prüfen: success ist 1 beim Sieg
function handlers.ENCOUNTER_END(_, _, _, _, success)
  if Compat.flag(success) ~= true then
    return
  end
  later(function()
    local inside, kind = Compat.inInstance()
    if inside == true and kind == "party" and Compat.inGroup() == true then
      bump("bosses")
    end
  end)
end

-- CHAT_MSG_TEXT_EMOTE(text, sender, ...): zählt, wenn der Absender der eigene Charakter ist. Annahme, im Spiel prüfen: das Spiel meldet auch die eigenen Emotes
-- mit dem eigenen Namen als Absender (bei anderen Realms mit "-Realm" dahinter). Der Name wird nur verglichen, nie gespeichert.
-- Der eigene Name wird nur außerhalb des Kampfes gelesen und nur im Speicher gemerkt; im Kampf vergleicht GoalHub damit, ohne etwas zu lesen.
-- Fremde Emotes werden gar nicht erst vorgemerkt; eigene im Kampf nur als Zähler, der nach dem Kampf einmal eingerechnet wird.
local ownName
local pendingEmotes = 0

local function readOwnName()
  if ownName or ns.inCombat() then
    return
  end
  local ok, mine = Compat.try("UnitName", "player")
  mine = ok and Compat.str(mine) or nil
  if mine and mine ~= "" then
    ownName = mine
  end
end

local function flushEmotes()
  local n = pendingEmotes
  pendingEmotes = 0
  if n > 0 then
    bump("emotes", n)
  end
end

function handlers.CHAT_MSG_TEXT_EMOTE(_, sender)
  sender = Compat.str(sender)
  if not sender or sender == "" then
    return
  end
  readOwnName()
  local name = string.match(sender, "^([^%-]+)")
  if not ownName or not name or name ~= ownName then
    return
  end
  pendingEmotes = pendingEmotes + 1
  ns.afterCombat(function()
    ns.safe("social:count", flushEmotes)
  end)
end

-- Freunde und Gilde: absolute Werte, gelesen (nie im Kampf) und als Zahl gemerkt
function Social.refresh()
  if ns.inCombat() or ns.dbReadOnly then
    return
  end
  local rec = recOf(ns.charKey())
  local s = socialOf(rec, true)
  if not s then
    return
  end
  local changed = false
  if Compat.has("IsInGuild") then
    local guild = Compat.inGuild()
    if guild ~= nil and s.guild ~= guild then
      s.guild, changed = guild, true
    end
  end
  local friends = Compat.friendCount()
  if friends and s.friends ~= friends then
    s.friends, changed = friends, true
  end
  if changed then
    Goals.invalidate()
  end
end

local function scheduleRefresh()
  ns.schedule("socialRefresh", 2, function()
    ns.safe("social:refresh", Social.refresh)
  end)
end

handlers.FRIENDLIST_UPDATE = scheduleRefresh
handlers.PLAYER_GUILD_UPDATE = scheduleRefresh

local function startEvents()
  if not Compat.has("CreateFrame") then
    return
  end
  local made, frame = pcall(CreateFrame, "Frame")
  if not made or type(frame) ~= "table" then
    return
  end
  Social.frame = frame
  frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then
      ns.safe("event:" .. event, handler, ...)
    end
  end)
  for event in pairs(handlers) do
    -- Annahme, im Spiel prüfen: nicht jedes Ereignis gibt es in Forever; fehlt eins, lässt sich die Unterart nicht zählen (Social.canCount)
    registered[event] = pcall(frame.RegisterEvent, frame, event) and true or false
  end
end

startEvents()

ns.addHook("enterWorld", function(start)
  if not start then
    return -- ein Ladebildschirm liest nichts (nur das Einloggen und Neuladen)
  end
  ns.safe("social:name", readOwnName)
  ns.schedule("socialRefresh", 3, function()
    ns.safe("social:refresh", Social.refresh)
  end)
end)

---------------------------------------------------------------------------
-- Auswerten
---------------------------------------------------------------------------

local function targetOf(goal, kind)
  if kind.single then
    return 1
  end
  return goal.target or kind.default
end

local function evaluate(goal, ctx)
  local kind = byKey[goal.param]
  if not kind then
    return { progress = 0, unavailable = "reasonGoalFailed" }
  end
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  local target = targetOf(goal, kind)
  local title = string.format(L[kind.titleKey], target)
  if not Social.canCount(kind.key) then
    -- GoalHub kann es hier nicht zählen: ein Schritt zum Abhaken von Hand
    local ticked = type(goal.ticks) == "table" and goal.ticks.social == true
    local result = {
      title = title, progress = ticked and 1 or 0, done = ticked, steps = {},
      summary = ticked and L.socManualDone or L.socCannotCount,
    }
    if ticked then
      -- der Haken bleibt als erledigter Schritt sichtbar: ein Klick darauf fragt nach und nimmt ihn zurück
      result.steps[1] = { key = "social", kind = "other", manual = true, done = true, ticked = true, benefit = 0, title = title }
    else
      result.steps[1] = { key = "social", kind = "other", manual = true, done = false, benefit = 20, title = string.format(L.stepSocialManual, title), hint = L.socCannotHint }
    end
    return result
  end
  local s = type(rec.social) == "table" and rec.social or nil
  local current
  if kind.counter then
    local value = s and s[kind.counter]
    if type(value) ~= "number" then
      value = 0 -- noch nichts gezählt: der Zähler steht bei 0 (der Startwert beim Anlegen war auch 0)
    end
    current = Goals.gain(goal, value)
  elseif kind.abs == "guild" then
    if not s or s.guild == nil then
      return { progress = 0, unavailable = "reasonGoalNoData" }
    end
    current = s.guild and 1 or 0
  else
    if not s or type(s.friends) ~= "number" then
      return { progress = 0, unavailable = "reasonGoalNoData" }
    end
    current = s.friends
  end
  -- Zählt es im Spiel nicht (das Ereignis kommt nie an), hilft der Haken von Hand: er gilt immer zusätzlich
  local ticked = type(goal.ticks) == "table" and goal.ticks.social == true
  if ticked and current < target then
    return {
      title = title, progress = 1, done = true, summary = L.socManualDone,
      steps = { { key = "social", kind = "other", manual = true, done = true, ticked = true, benefit = 0, title = title } },
    }
  end
  local result = {
    title = title, progress = clamp01(current / target), done = current >= target, steps = {},
    summary = (kind.key == "guild") and (current >= 1 and L.socGuildYes or L.socGuildNo) or string.format(L.socSummary, current, target),
    current = current, target = target,
  }
  if kind.key ~= "guild" then
    result.valueText = Goals.numberText(math.min(current, target), target)
  end
  if not result.done then
    result.steps[1] = {
      key = "social", kind = "other", done = false, benefit = 25, manual = true,
      title = string.format(L[kind.stepKey], target - current), hint = L[kind.hintKey] .. " " .. L.socTickHint,
    }
  end
  return result
end

Goals.register({
  id = "social",
  order = 95,
  titleKey = "goalSocialTitle",
  explainKey = "goalSocialExplain",
  scope = "char",
  category = "social",
  spans = { long = true },
  icon = "Interface\\Icons\\INV_Misc_GroupLooking", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluate,
  onlyCurrent = true,
  range = function(draft)
    if draft and draft.param == "guild" then
      return 1, 1
    end
    return 1, Social.MAX_TARGET
  end,
  offer = function(ctx)
    if not ctx.me then
      return false, "reasonGoalNoData"
    end
    return true
  end,
  validate = function(draft)
    if type(draft.param) ~= "string" or not byKey[draft.param] then
      return "goalErrParam"
    end
  end,
  -- Startwert: bei Zählern der Stand jetzt (gezählt wird ab dem Anlegen); die absoluten Werte (Gilde, Freunde) brauchen keinen
  capture = function(draft, ctx)
    local kind = byKey[draft.param]
    if not kind or not kind.counter then
      return nil
    end
    local rec = ctx.chars[draft.char]
    local s = type(rec) == "table" and type(rec.social) == "table" and rec.social or nil
    return (s and tonumber(s[kind.counter])) or 0
  end,
  needsBase = false,
  fields = function()
    local values = {}
    for _, kind in ipairs(KINDS) do
      values[#values + 1] = { key = kind.key, name = L[kind.nameKey] }
    end
    return {
      { key = "param", kind = "social", values = values, default = "trades" },
      { key = "target", kind = "number", default = 3, min = 1, max = Social.MAX_TARGET },
    }
  end,
  -- Live-Stand für den Assistenten: der Zähler jetzt
  current = function(goal, ctx)
    local kind = byKey[goal.param]
    local rec = ctx.chars[goal.char or ctx.myKey]
    local s = type(rec) == "table" and type(rec.social) == "table" and rec.social or nil
    if not kind or not s then
      return nil
    end
    if kind.counter then
      return tonumber(s[kind.counter]) or 0
    elseif kind.abs == "guild" then
      return s.guild and 1 or 0
    end
    return tonumber(s.friends)
  end,
})
