local ADDON, ns = ...

-- Regel "Kann weg" (0.8.1): Quest-Gegenstände in den Taschen, deren Quest erledigt ist oder nicht mehr im Questlog steht.
-- Waymark zeigt das nur an. Waymark löscht oder verkauft nie selbst etwas.
--
-- Woher Waymark die Quest zu einem Gegenstand kennt, steht in Snapshot.lua (readers.questItems): Das Spiel sagt beim Taschenlesen nur
-- "Quest-Gegenstand", nicht zu welcher Quest. Die Regel liest darum nur den gespeicherten Bestand und fragt das Spiel nur nach
-- Gegenstandsdaten und "Quest abgeschlossen?" (beides geschützt über Compat, nie im Kampf: die Engine wertet im Kampf nichts aus).
--
-- Drei Stufen je Fund (je ein eigener Text):
--   sicher     Quest bekannt und abgeschlossen                      -> "Quest „%s“ ist abgeschlossen."
--   sicher     Quest bekannt, nicht abgeschlossen, nicht im Log     -> "Quest „%s“ ist nicht mehr in deinem Questlog."
--   vermutlich Quest unbekannt (oder Abschluss nicht lesbar)        -> "Gehört zu keiner Quest in deinem Log. Prüf kurz ..."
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

local function run(ctx)
  if ctx.settings and ctx.settings.obsolete == false then
    return {}
  end
  local me = ctx.me
  if not me then
    return {}, { unavailable = "reasonNoData" }
  end
  -- Ohne gelesenes Quest-Log weiß Waymark nicht, was zu einer Quest gehört: dann nichts behaupten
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
      if details then
        local isQuest = item.isQuestItem == true or details.classID == QUEST_CLASS
        if isQuest then
          local questID = remembered[id]
          -- Steht die Quest noch im Log, gehört der Gegenstand dazu (auch wenn der Zieltext ihn nicht genannt hat)
          if not (questID and inLogIDs[questID] ~= nil) then
            local reason, sure = L.obsoleteGuess, false
            if questID then
              local title = Compat.questTitle(questID) or (type(meta[id]) == "table" and meta[id].title) or nil
              local finished = Compat.questDone(questID)
              if title and finished == true then
                reason, sure = string.format(L.obsoleteDone, title), true
              elseif title and finished == false then
                reason, sure = string.format(L.obsoleteGone, title), true
              end
            end
            done[id] = true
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
