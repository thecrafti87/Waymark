local ADDON, ns = ...

-- Regel "Quest-Starter": Gegenstände, die eine Quest starten, die noch nicht angenommen ist.
-- Braucht kein Questie: das Spiel sagt es beim Lesen der Taschen (startsQuest).

local Compat = ns.Compat
local L = ns.L
local Treasures = ns.Treasures

local RULE = "questStarter"

local function run(ctx)
  local me = ctx.me
  if not me then
    return {}, { unavailable = "reasonNoData" }
  end
  local finds, done = {}, {}
  ctx.eachItem(me, function(item, where)
    local questID = item.startsQuest
    if not questID or done[item.id] then
      return
    end
    -- Schon abgeschlossene Quests lassen sich nicht noch einmal annehmen
    if Compat.questDone(questID) == true then
      return
    end
    local details = Compat.itemDetails(item.id)
    if not details then
      return
    end
    done[item.id] = true
    local questTitle = Compat.questTitle(questID)
    local reason = questTitle and string.format(L.questReason, questTitle) or L.questReasonGeneric
    finds[#finds + 1] = Treasures.newFind(RULE, item.id, item.link, where, {
      title = details.name, reason = reason, score = 90, tooltipLink = item.link, action = "start",
    })
  end)
  return finds
end

Treasures.register({
  id = RULE,
  order = 10,
  titleKey = "ruleQuestTitle",
  explainKey = "ruleQuestExplain",
  run = run,
})
