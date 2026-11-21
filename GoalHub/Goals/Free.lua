local ADDON, ns = ...

-- Eigene Ziele (0.6.0): ein Zähler mit Zielzahl (counter) und ein einfaches Häkchen (check). Beide füllt der Spieler von Hand
-- (+/- am Zähler, Kästchen am Häkchen). Der Text gehört dem Spieler: er wird nie übersetzt und nie durch L geschickt.
-- Zeiträume: heute (läuft um 6 Uhr ab) oder langfristig.

local L = ns.L
local Goals = ns.Goals

local clamp01 = Goals.clamp01

local MAX_TARGET = 100000

local function evaluateCounter(goal)
  local target = goal.target or 1
  local count = goal.count or 0
  return {
    title = goal.text or "", progress = clamp01(count / target), done = count >= target, steps = {},
    summary = string.format(L.counterSummary, count, target), valueText = Goals.numberText(count, target),
    current = count, target = target,
  }
end

local function evaluateCheck(goal)
  local checked = goal.checked == true
  return {
    title = goal.text or "", progress = checked and 1 or 0, done = checked, steps = {},
    summary = checked and L.checkDoneSummary or L.checkOpenSummary,
  }
end

Goals.register({
  id = "counter",
  order = 110,
  titleKey = "goalCounterTitle",
  explainKey = "goalCounterExplain",
  scope = "char",
  category = "free",
  spans = { long = true, today = true },
  icon = "Interface\\Icons\\INV_Misc_Note_03", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluateCounter,
  needsText = true,
  manual = true, -- vom Spieler von Hand geführt: der Tageswechsel wertet den Stand von jetzt aus
  range = function()
    return 1, MAX_TARGET
  end,
  init = function(goal)
    goal.count = 0
  end,
  fields = function()
    return {
      { key = "text", kind = "text" },
      { key = "target", kind = "number", default = 10, min = 1, max = MAX_TARGET },
    }
  end,
})

Goals.register({
  id = "check",
  order = 120,
  titleKey = "goalCheckTitle",
  explainKey = "goalCheckExplain",
  scope = "char",
  category = "free",
  spans = { long = true, today = true },
  icon = "Interface\\Icons\\INV_Misc_Note_03", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluateCheck,
  needsText = true,
  manual = true, -- vom Spieler von Hand geführt: der Tageswechsel wertet den Stand von jetzt aus
  noTarget = true,
  init = function(goal)
    goal.checked = false
  end,
  fields = function()
    return { { key = "text", kind = "text" } }
  end,
})
