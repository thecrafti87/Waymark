local ADDON, ns = ...

-- Ziel "Questreihe" (0.6.0, nur langfristig): eine feste Kette von Quests, die zu einem Zugang führt.
-- Die Daten der Ketten liegen hier und nirgends sonst; Goals/RaidReady.lua liest die Onyxia-Listen von hier.
-- Alle Quest-Nummern sind Classic-Wissen, für Forever nicht geprüft (Annahme, im Spiel prüfen). Stimmt eine Nummer nicht,
-- bleibt ihr Schritt offen; Titel liest Waymark zur Laufzeit aus dem Spiel, sonst heißt der Schritt "Schritt N der Questreihe".

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local QuestChain = {}
ns.QuestChain = QuestChain

QuestChain.chains = {
  onyxia_horde = {
    faction = "Horde", titleKey = "chainOnyxiaHorde",
    quests = { 4903, 4941, 4974, 6566, 6567, 6568, 6569, 6570, 6584, 6582, 6583, 6585, 6601, 6602 },
    -- Annahme, im Spiel prüfen: diese vier Horde-Quests (6584, 6582, 6583, 6585) sind gleichzeitig machbar und bilden
    -- eine Gruppe: alle offenen davon sind zugleich "dran".
    groups = { [6584] = "horde-1", [6582] = "horde-1", [6583] = "horde-1", [6585] = "horde-1" },
  },
  onyxia_alliance = {
    faction = "Alliance", titleKey = "chainOnyxiaAlliance",
    -- Die Allianz-Reihe 4183 bis 4186 ("hintereinander") bleibt eine Folge, deshalb keine Gruppen
    quests = { 4182, 4183, 4184, 4185, 4186, 4223, 4224, 4241, 4242, 4264, 4282, 4322, 6402, 6403, 6501, 6502 },
    groups = {},
  },
  -- Annahme, im Spiel prüfen: eine einzelne Quest (7848) für den Zugang zum Geschmolzenen Kern, für beide Fraktionen
  moltencore = { titleKey = "chainMoltenCore", quests = { 7848 }, groups = {} },
  -- Annahme, im Spiel prüfen: eine einzelne Quest (7761) für den Zugang zur Pechschwingenhöhle, für beide Fraktionen
  blackwinglair = { titleKey = "chainBlackwing", quests = { 7761 }, groups = {} },
}
QuestChain.order = { "onyxia_horde", "onyxia_alliance", "moltencore", "blackwinglair" }

-- Die Quest-Nummern einer Kette (leere Liste bei unbekanntem Schlüssel)
function QuestChain.quests(key)
  local chain = QuestChain.chains[key]
  return chain and chain.quests or {}
end

function QuestChain.groups(key)
  local chain = QuestChain.chains[key]
  return chain and chain.groups or {}
end

-- Die Ketten, die zu dieser Fraktion passen ("Horde", "Alliance" oder nil = alle)
function QuestChain.forFaction(faction)
  local out = {}
  for _, key in ipairs(QuestChain.order) do
    local chain = QuestChain.chains[key]
    if not chain.faction or not faction or chain.faction == faction then
      out[#out + 1] = key
    end
  end
  return out
end

local function wantedQuests()
  local seen, out = {}, {}
  for _, key in ipairs(QuestChain.order) do
    for _, id in ipairs(QuestChain.chains[key].quests) do
      if not seen[id] then
        seen[id] = true
        out[#out + 1] = id
      end
    end
  end
  return out
end

local function evaluate(goal, ctx)
  local chain = QuestChain.chains[goal.param]
  if not chain then
    return { progress = 0, unavailable = "reasonGoalNoChain" }
  end
  local rec = ctx.chars[goal.char]
  if type(rec) ~= "table" then
    return { progress = 0, unavailable = "reasonGoalNoData" }
  end
  if chain.faction and rec.faction ~= chain.faction then
    return { progress = 0, unavailable = "reasonGoalWrongFaction" }
  end
  local list = chain.quests
  local done = rec.questsDone or {}
  if Goals.requestQuestTitles then
    Goals.requestQuestTitles(list)
  end
  local steps, doneCount = {}, 0
  for index, questID in ipairs(list) do
    local isDone = done[questID] == true
    if isDone then
      doneCount = doneCount + 1
    end
    steps[#steps + 1] = {
      key = "quest" .. questID, kind = "quest", done = isDone, benefit = 50, group = chain.groups[questID], questID = questID,
      title = Compat.questTitle(questID) or string.format(L.stepQuestN, index), hint = L.stepChainHint,
    }
  end
  -- Wie bei "Raidbereit": nur der nächste offene Schritt ist dran (bei einer Gruppe alle offenen der Gruppe), der Rest steht dahinter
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
  return {
    title = L[chain.titleKey], progress = clamp01(doneCount / #list), done = doneCount == #list, steps = steps,
    summary = string.format(L.chainSummary, doneCount, #list), valueText = Goals.numberText(doneCount, #list),
    current = doneCount, target = #list,
  }
end

Goals.register({
  id = "questchain",
  order = 60,
  titleKey = "goalChainTitle",
  explainKey = "goalChainExplain",
  scope = "char",
  category = "quests",
  spans = { long = true },
  icon = "Interface\\Icons\\INV_Misc_Book_09", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluate,
  onlyCurrent = true,
  noTarget = true,
  wantedQuests = wantedQuests,
  offer = function(ctx)
    if not ctx.me then
      return false, "reasonGoalNoData"
    end
    return true
  end,
  validate = function(draft, ctx)
    local chain = QuestChain.chains[draft.param]
    if not chain or (chain.faction and ctx.me and ctx.me.faction ~= chain.faction) then
      return "goalErrParam"
    end
  end,
  fields = function(ctx)
    local values = {}
    for _, key in ipairs(QuestChain.forFaction(ctx.me and ctx.me.faction)) do
      values[#values + 1] = { key = key, name = L[QuestChain.chains[key].titleKey], quests = #QuestChain.chains[key].quests }
    end
    return { { key = "param", kind = "chain", values = values, default = values[1] and values[1].key } }
  end,
  current = function(goal, ctx)
    local rec = ctx.chars[goal.char or ctx.myKey]
    local count = 0
    for _, questID in ipairs(QuestChain.quests(goal.param)) do
      if rec and rec.questsDone and rec.questsDone[questID] == true then
        count = count + 1
      end
    end
    return count, { total = #QuestChain.quests(goal.param) }
  end,
})
