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
