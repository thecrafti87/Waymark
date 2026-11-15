local ADDON, ns = ...

-- Bridges: Lesen fremder Addons zur Laufzeit. Nur lesen, nie etwas verändern, alles geschützt.
-- Zuerst RestedXP. Nichts aus dem Addon wird mitgeliefert oder kopiert.

local Compat = ns.Compat

local Bridges = {}
ns.Bridges = Bridges

-- Annahme, im Spiel prüfen: Namen der Stellen, an denen RestedXP seinen Stand hält (nicht geprüft, vermutet).
-- Mehrere Wege nacheinander; der erste lesbare gilt.
local GUIDE_PATHS = {
  "RXPGuides.currentGuide.displayName",
  "RXPGuides.currentGuide.name",
  "RXPCData.currentGuideName",
}
local STEP_PATHS = {
  "RXPCData.currentStep",
  "RXPGuides.currentStep",
  "RXPGuides.currentGuide.currentStep",
}

local function readPath(paths, wanted)
  for _, path in ipairs(paths) do
    local value = Compat.rawPath(path) -- nur rawget: kein Code von RestedXP läuft über eine Metatabelle
    if wanted == "string" then
      value = Compat.str(value)
      if value and value == "" then
        value = nil
      end
    else
      value = Compat.num(value)
    end
    if value ~= nil then
      return value, path
    end
  end
  return nil, nil
end

-- nil, wenn RestedXP nicht geladen ist; sonst { loaded = true, guide = Name oder nil, step = Zahl oder nil,
-- guideSource, stepSource (der Weg, der geklappt hat) }. Lässt sich nichts lesen, bleibt es bei { loaded = true }.
function Bridges.restedxp()
  local ok, result = pcall(function()
    if not Compat.isAddOnLoaded("RXPGuides") then
      return nil
    end
    local info = { loaded = true }
    info.guide, info.guideSource = readPath(GUIDE_PATHS, "string")
    info.step, info.stepSource = readPath(STEP_PATHS, "number")
    return info
  end)
  if not ok then
    return { loaded = true }
  end
  return result
end

-- Pawn: nur lesen und seine Funktionen aufrufen (sie sind zum Aufrufen da). Nichts aus dem Addon wird mitgeliefert.
-- Fremde Tabellen und Funktionen kommen nur über Compat.rawPath (rawget); jeder Aufruf läuft geschützt, nie im Kampf.
-- Annahme, im Spiel prüfen: die Funktionsnamen von Pawn sind NICHT geprüft, vermutet:
--   PawnGetItemData(link) liefert die Daten eines Gegenstands,
--   PawnGetSingleValueFromItem(daten, skalenName) liefert den Wert für eine Skala.
-- Mehrere Wege werden nacheinander versucht; der erste, der eine Zahl liefert, gilt. Kommt etwas, das keine Zahl ist: "nichts".
local PAWN_SCALE_PATHS = { "PawnCommon.LastUsedScaleName", "PawnCommon.CurrentScaleName" }
local PAWN_SCALE_FUNCTIONS = { "PawnGetActiveScaleName", "PawnGetCurrentScaleName", "PawnGetFirstVisibleScale" }
local PAWN_DIRECT_FUNCTIONS = { "PawnGetItemValue", "PawnGetValueFromLink" }

local pawnCache = {}
local pawnState = { worked = false, lastError = nil }
Bridges.pawnState = pawnState

local function numberOf(value)
  if type(value) == "number" and value == value then
    return value
  end
  return nil
end

local function pawnScale()
  for _, path in ipairs(PAWN_SCALE_PATHS) do
    local name = Compat.str(Compat.rawPath(path))
    if name and name ~= "" then
      return name
    end
  end
  for _, path in ipairs(PAWN_SCALE_FUNCTIONS) do
    local fn = Compat.rawPath(path)
    if type(fn) == "function" then
      local ok, name = pcall(fn)
      if ok and Compat.str(name) and Compat.str(name) ~= "" then
        return Compat.str(name)
      end
    end
  end
  return nil
end

local function pawnLookup(link)
  local scale = pawnScale()
  local getData = Compat.rawPath("PawnGetItemData")
  local single = Compat.rawPath("PawnGetSingleValueFromItem")
  if type(getData) == "function" and type(single) == "function" and scale then
    local ok, data = pcall(getData, link)
    if not ok then
      pawnState.lastError = tostring(data) -- ein Fehler in Pawn dringt nie nach außen
    end
    if ok and data ~= nil then
      local okValue, value = pcall(single, data, scale)
      if not okValue then
        pawnState.lastError = tostring(value)
      end
      if okValue and numberOf(value) then
        return value
      end
    end
  end
  for _, path in ipairs(PAWN_DIRECT_FUNCTIONS) do
    local fn = Compat.rawPath(path)
    if type(fn) == "function" then
      local ok, value = pcall(fn, link)
      if not ok then
        pawnState.lastError = tostring(value)
      end
      if ok and numberOf(value) then
        return value
      end
    end
  end
  return nil
end

local NOTHING_SECONDS = 30 -- ein "nichts" von Pawn wird höchstens so lange gemerkt

-- nil, wenn Pawn nicht geladen ist; sonst { loaded = true, value = function(link) -> Zahl oder nil }
-- Der Zwischenspeicher gilt je Skalenname und Link, wird bei jeder Bestandsänderung geleert, ein "nichts" verfällt nach 30 Sekunden.
function Bridges.pawn()
  local okLoaded, loaded = pcall(Compat.isAddOnLoaded, "Pawn")
  if not okLoaded or not loaded then
    return nil
  end
  return {
    loaded = true,
    value = function(link)
      if type(link) ~= "string" or ns.inCombat() then
        return nil -- im Kampf wird nichts aufgerufen
      end
      local okScale, scale = pcall(pawnScale)
      local key = tostring(okScale and scale or "-") .. "|" .. link
      local cached = pawnCache[key]
      if cached ~= nil then
        if type(cached) == "number" then
          return cached
        elseif GetTime() < cached.untilTime then
          return nil
        end
        pawnCache[key] = nil -- das "nichts" ist abgelaufen: neu fragen
      end
      local ok, value = pcall(pawnLookup, link)
      if not ok then
        pawnState.lastError = tostring(value) -- ein Fehler in Pawn dringt nie nach außen
        value = nil
      end
      if value ~= nil then
        pawnState.worked = true
        pawnCache[key] = value
      else
        pawnCache[key] = { untilTime = GetTime() + NOTHING_SECONDS }
      end
      return value
    end,
  }
end

-- Zwischenspeicher leeren (Einstellung gewechselt, neuer Bestand)
function Bridges.resetPawnCache()
  pawnCache = {}
end

-- Eine Bestandsänderung (die Funde werden neu gerechnet) leert den Speicher
if ns.Treasures then
  ns.Treasures.addListener(function()
    pawnCache = {}
  end)
end
