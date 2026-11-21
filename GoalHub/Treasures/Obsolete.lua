local ADDON, ns = ...

-- Regel "Kann weg" (0.8.1): Quest-Gegenstände in den Taschen, deren Quest erledigt ist oder nicht mehr im Questlog steht.
-- GoalHub zeigt das nur an. GoalHub löscht oder verkauft nie selbst etwas.
--
-- Woher GoalHub die Quest zu einem Gegenstand kennt, steht in Snapshot.lua (readers.questItems): Das Spiel sagt beim Taschenlesen nur
-- "Quest-Gegenstand", nicht zu welcher Quest. Die Regel liest darum nur den gespeicherten Bestand und fragt das Spiel nur nach
-- Gegenstandsdaten und "Quest abgeschlossen?" (beides geschützt über Compat, nie im Kampf: die Engine wertet im Kampf nichts aus).
--
-- Drei Stufen je Fund (je ein eigener Text):
--   sicher        Quest bekannt und abgeschlossen                      -> "Quest „%s“ ist abgeschlossen. Behalte ihn nur, falls eine Folgequest ihn braucht."
--   sicher        Quest bekannt, nicht abgeschlossen, nicht im Log     -> "Quest „%s“ ist nicht mehr in deinem Questlog."
--   bitte prüfen  Quest unbekannt, Abschluss nicht lesbar oder die Live-Frage "hat der Charakter die Quest?" ohne Antwort
--                                                                      -> "GoalHub findet keine Quest dazu in deinem Log. Prüf, ob du ihn noch brauchst, ..."
-- Vor jedem "sicher" fragt die Regel live (Compat.onQuest): Hat der Charakter die Quest doch im Log, gibt es keinen Fund; kommt keine Antwort,
-- fällt der Fund auf "bitte prüfen". Im Zweifel nie "sicher": GoalHub darf nie sagen, etwas könne weg, das Benni noch braucht.
-- Kein Fund: Gegenstände, die eine Quest starten (das ist die Regel "Quest-Starter"), Gegenstände zu einer Quest im Log, Gegenstände ohne
-- Quest-Kennzeichen, und Gegenstände, deren Name das Spiel noch nicht geliefert hat (dann beim nächsten Mal).
--
-- Es zählen nur die Taschen des aktuellen Charakters ("in deinen Taschen"): Bank und Post sind nicht immer offen, ihr Stand wäre alt.
-- Questie wird nicht gelesen: Seine Schnittstelle ist ungeprüft (Annahme), ohne sie gibt es nur mehr Funde der Stufe "vermutlich".

local Compat = ns.Compat
local L = ns.L
local Treasures = ns.Treasures

local RULE = "obsolete"
local SCORE_SURE = 20
local SCORE_GUESS = 15
local QUEST_CLASS = 12 -- Annahme, im Spiel prüfen: Gegenstandsklasse 12 = Quest

-- Ist die Regel eingeschaltet? Vorgabe: an.
function Treasures.obsoleteEnabled()
  local settings = ns.db and ns.db.settings
  return not (type(settings) == "table" and settings.obsolete == false)
end

-- Urteil über einen Gegenstand mit gemerkter Quest: liefert Grund und "sicher", oder nil, wenn die Quest live doch im Log steht (kein Fund)
local function judge(questID, id, meta)
  local title = Compat.questTitle(questID) or (type(meta[id]) == "table" and meta[id].title) or nil
  local finished = Compat.questDone(questID)
  -- Live-Frage vor "sicher": steht die Quest doch im Log (das gespeicherte Log war veraltet oder unvollständig), gibt es keinen Fund.
  -- Keine Antwort (nil): höchstens "bitte prüfen".
  local onQuest = Compat.onQuest(questID)
  if onQuest == true then
    return nil
  end
  if onQuest == false and title then
    if finished == true then
      return string.format(L.obsoleteDone, title), true
    elseif finished == false then
      return string.format(L.obsoleteGone, title), true
    end
  end
  return L.obsoleteGuess, false
end

local function run(ctx)
  if ctx.settings and ctx.settings.obsolete == false then
    return {}
  end
  local me = ctx.me
  if not me then
    return {}, { unavailable = "reasonNoData" }
  end
  -- Ohne gelesenes Quest-Log weiß GoalHub nicht, was zu einer Quest gehört: dann nichts behaupten
  if type(me.questLogItems) ~= "table" or type(me.questLogIDs) ~= "table" then
    return {}, { unavailable = "reasonObsoleteNoLog" }
  end
  local inLogItems, inLogIDs = me.questLogItems, me.questLogIDs
  local remembered = type(me.questItems) == "table" and me.questItems or {}
  local meta = type(me.questItemMeta) == "table" and me.questItemMeta or {}
  local finds, done = {}, {}
  for _, item in ipairs(me.bags or {}) do
    local id = item.id
    if id and not done[id] and not item.startsQuest and inLogItems[id] == nil then
      local details = Compat.itemDetails(id)
      -- Ohne Namen (das Spiel hat den Gegenstand noch nicht geliefert) diesmal überspringen: kein Fund ohne Namen
      -- (gleiche Bedingung wie beim Lesen in Snapshot.lua: Quest-Kennzeichen oder Gegenstandsklasse Quest)
      if details and (item.isQuestItem == true or details.classID == QUEST_CLASS) then
        local questID = remembered[id]
        -- Steht die Quest noch im Log, gehört der Gegenstand dazu (auch wenn der Zieltext ihn nicht genannt hat)
        if not (questID and inLogIDs[questID] ~= nil) then
          done[id] = true
          local reason, sure = L.obsoleteGuess, false
          if questID then
            reason, sure = judge(questID, id, meta)
          end
          if reason then
            if sure and type(details.sellPrice) == "number" and details.sellPrice > 0 then
              reason = reason .. " " .. string.format(L.obsoleteSell, ns.formatMoney(details.sellPrice * (item.count or 1)))
            end
            finds[#finds + 1] = Treasures.newFind(RULE, id, item.link, {
              char = ctx.myKey, container = "bags", bag = item.bag, slot = item.slot,
            }, {
              title = details.name, reason = reason, score = sure and SCORE_SURE or SCORE_GUESS, tooltipLink = item.link,
              action = "discard", sure = sure, questID = questID,
            })
          end
        end
      end
    end
  end
  return finds
end

Treasures.register({
  id = RULE,
  order = 60,
  titleKey = "ruleObsoleteTitle",
  explainKey = "ruleObsoleteExplain",
  run = run,
})
