local ADDON, ns = ...

-- Regel "Kann weg" (0.8.1): Quest-Gegenstände in den Taschen, deren Quest erledigt ist oder nicht mehr im Questlog steht.
-- GoalHub zeigt das nur an. GoalHub löscht oder verkauft nie selbst etwas.
--
-- Woher GoalHub die Quest zu einem Gegenstand kennt, steht in Snapshot.lua (readers.questItems): Das Spiel sagt beim Taschenlesen nur
-- "Quest-Gegenstand", nicht zu welcher Quest. Die Regel liest darum nur den gespeicherten Bestand und fragt das Spiel nur nach
-- Gegenstandsdaten und "Quest abgeschlossen?" (beides geschützt über Compat, nie im Kampf: die Engine wertet im Kampf nichts aus).
--
-- Zwei Stufen je Fund (je ein eigener Text). Seit 0.11.1 gilt: "sicher" nur, wenn ALLES stimmt, sonst immer "bitte prüfen".
--   sicher        Quest bekannt UND abgeschlossen UND nicht wiederholbar/täglich UND kein anderes Quest im Log führt den Gegenstand als Ziel
--                 UND das Quest-Log ist glaubwürdig gelesen (nicht direkt nach dem Login) UND die Live-Frage "hat der Charakter die Quest?" sagt nein
--                 -> "Quest „%s“ ist abgeschlossen und lässt sich nicht wiederholen." (0.11.1-f: der Vorbehalt zu Folgequests steht nur bei "Bitte prüfen")
--                 0.12.1 (Entscheidung Benni, 24.11.2026): Bei "sicher" steht zusätzlich ein ruhiger Hinweis (find.hint, nur im Tooltip),
--                 dass selten doch eine Folgequest den Gegenstand braucht. Die Einstufung selbst bleibt wie sie war.
--   bitte prüfen  alles andere, mit eigenem Satz je Fall:
--                 - Quest nicht mehr im Log und nicht abgeschlossen (abgebrochen, oder eine Tagesquest wurde zurückgesetzt)  -> obsoleteGone
--                 - Quest abgeschlossen, aber wiederholbar/täglich oder Wiederholbarkeit unbekannt                            -> obsoleteRepeat
--                 - Quest unbekannt, Abschluss nicht lesbar, Live-Frage ohne Antwort, Log noch nicht glaubwürdig oder eine Quest im Log
--                   ohne lesbares Ziel                                                                                         -> obsoleteGuess
--                 "Bitte prüfen" bekommt nie einen Verkaufswert im Satz und nie einen Platz im Plan.
-- Hat der Charakter die Quest live doch im Log, gibt es keinen Fund. Im Zweifel nie "sicher": GoalHub darf nie sagen, etwas könne weg, das
-- Benni noch braucht.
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

-- Urteil über einen Gegenstand mit gemerkter Quest: liefert Grund und "sicher", oder nil, wenn die Quest live doch im Log steht (kein Fund).
-- "trusted": das Quest-Log ist glaubwürdig gelesen und keine Quest im Log ist ohne lesbares Ziel.
local function judge(questID, id, meta, trusted)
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
      -- Nur eine einmalige, abgeschlossene Quest ist sicher; wiederholbar oder unbekannt: bitte prüfen
      -- 0.11.1-f: auch die Häufigkeit (täglich/wöchentlich) muss bekannt und "Standard" sein; unbekannt gilt nie als sicher
      local freq = type(meta[id]) == "table" and meta[id].freq or nil
      if Compat.questRepeatable(questID) == false and freq == 0 then
        if trusted then
          return string.format(L.obsoleteDone, title), true
        end
        return L.obsoleteGuess, false
      elseif Compat.questRepeatable(questID) == false and freq == nil then
        return L.obsoleteGuess, false -- Häufigkeit unbekannt (alter Merker): nicht als Wiederholquest behaupten, aber auch nie sicher
      end
      return string.format(L.obsoleteRepeat, title), false
    elseif finished == false then
      -- Abgebrochen oder (Tagesquest) zurückgesetzt: die Quest kann noch einmal angenommen werden
      return string.format(L.obsoleteGone, title), false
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
  -- Glaubwürdig: das Log ist nach dem Login schon geliefert, und keine Quest darin ist ohne lesbares Ziel
  local logReady = ns.Snapshot and ns.Snapshot.logTrusted and ns.Snapshot.logTrusted() == true
  local trusted = logReady and (me.questLogBlind or 0) == 0
  local finds, done = {}, {}
  for _, item in ipairs(me.bags or {}) do
    local id = item.id
    -- 0.16.1: was ein Raid-Vorrat noch braucht, meldet "Kann weg" nie
    if id and not done[id] and not item.startsQuest and inLogItems[id] == nil and not (ctx.shared.reserveFor and ctx.shared.reserveFor(id) > 0) then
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
            reason, sure = judge(questID, id, meta, trusted)
          end
          if reason then
            if sure and type(details.sellPrice) == "number" and details.sellPrice > 0 then
              reason = reason .. " " .. string.format(L.obsoleteSell, ns.formatMoney(details.sellPrice * (item.count or 1)))
            end
            finds[#finds + 1] = Treasures.newFind(RULE, id, item.link, {
              char = ctx.myKey, container = "bags", bag = item.bag, slot = item.slot,
            }, {
              title = details.name, reason = reason, score = sure and SCORE_SURE or SCORE_GUESS, tooltipLink = item.link,
              action = "discard", sure = sure, questID = questID, hint = sure and L.obsoleteSureHint or nil,
            })
          end
        end
      end
    end
  end
  -- Wartet die Liste nur auf das Quest-Log (Login), sagt sie das der Engine: beim nächsten Abruf nach der Wartezeit wird neu gerechnet
  return finds, { waitsForLog = (not logReady and #finds > 0) or nil }
end

Treasures.register({
  id = RULE,
  order = 60,
  titleKey = "ruleObsoleteTitle",
  explainKey = "ruleObsoleteExplain",
  run = run,
})
