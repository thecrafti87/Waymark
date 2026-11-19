local ADDON, ns = ...

-- Ziel "Fähigkeit" (0.6.0, nur langfristig, nur für den aktuellen Charakter): einen Zauber oder eine Fähigkeit lernen.
-- Gemessen wird mit IsPlayerSpell bzw. IsSpellKnown (Annahme, im Spiel prüfen). Fehlen beide, wird die Art nicht angeboten.
-- Einmal gelernt, bleibt das Ziel erreicht (goal.learned), auch wenn der Spieler mit einem anderen Charakter eingeloggt ist.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals

local function spellName(goal)
  return Compat.spellName(goal.param) or goal.text or string.format(L.spellN, tostring(goal.param))
end

local function available()
  return Compat.has("IsPlayerSpell") or Compat.has("IsSpellKnown")
end

local function evaluate(goal, ctx)
  local learned = goal.learned == true
  if not learned then
    if goal.char ~= ctx.myKey then
      return { progress = 0, unavailable = "reasonGoalNoData" }
    end
    local known = Compat.spellKnown(goal.param)
    if known == nil then
      return { progress = 0, unavailable = "reasonGoalNoSpell" }
    end
    learned = known
    if learned then
      goal.learned = true
    end
  end
  local name = spellName(goal)
  local result = {
    title = string.format(L.goalSpellCard, name), progress = learned and 1 or 0, done = learned, steps = {},
    summary = learned and L.spellKnownSummary or L.spellUnknownSummary,
  }
  if not learned then
    result.steps[1] = {
      key = "spell", kind = "other", done = false, benefit = 30,
      title = string.format(L.stepSpell, name), hint = L.stepSpellHint,
    }
  end
  return result
end

-- Lernt der Spieler etwas, rechnen die Ziele neu (entprellt)
local function startEvents()
  if not Compat.has("CreateFrame") then
    return
  end
  local made, frame = pcall(CreateFrame, "Frame")
  if not made or type(frame) ~= "table" then
    return
  end
  frame:SetScript("OnEvent", function()
    ns.safe("event:spells", Goals.scheduleInvalidate)
  end)
  -- Annahme, im Spiel prüfen: SPELLS_CHANGED meldet neu gelernte Zauber
  pcall(frame.RegisterEvent, frame, "SPELLS_CHANGED")
end

startEvents()

Goals.register({
  id = "spell",
  order = 80,
  titleKey = "goalSpellTitle",
  explainKey = "goalSpellExplain",
  scope = "char",
  category = "spell",
  spans = { long = true },
  icon = "Interface\\Icons\\INV_Misc_Book_07", -- Annahme, im Spiel prüfen: dieses Symbol gibt es
  options = function()
    return {}
  end,
  evaluate = evaluate,
  onlyCurrent = true,
  noTarget = true,
  offer = function()
    if not available() then
      return false, "reasonOfferNoSpell"
    end
    return true
  end,
  validate = function(draft)
    if type(draft.param) ~= "number" or draft.param ~= math.floor(draft.param) or draft.param <= 0 then
      return "goalErrParam"
    end
  end,
  fields = function()
    return { { key = "param", kind = "spell" } }
  end,
  current = function(goal)
    local known = Compat.spellKnown(goal.param)
    if known == nil then
      return nil
    end
    return known and 1 or 0
  end,
})
