local ADDON, ns = ...

-- Diagnose: stellt fest, welche Schnittstellen des Spiels es wirklich gibt.
-- Ergebnis je Punkt: status = "open" (vorhanden), "missing" (fehlt), "secret" (Wert ist geheim)
-- oder "unknown" (konnte nicht geprüft werden, z. B. weil die Bank zu ist), dazu ein kurzer Text.
-- Die Zeilen stehen danach in GoalHubDB.diagnose und werden im Chat zusammengefasst.

local L = ns.L
local Compat = ns.Compat

local Diagnose = {}
ns.Diagnose = Diagnose

local MAX_KEYS = 40
local MAX_DETAIL = 200

local lines

local function cut(text)
  text = tostring(text)
  if ns.textLength(text) > MAX_DETAIL then
    return ns.textCut(text, MAX_DETAIL) .. "..."
  end
  return text
end

local function add(id, status, detail)
  lines[#lines + 1] = { id = id, status = status, detail = cut(detail or "") }
end

-- Gibt es etwas unter diesem Pfad (Funktion oder Tabelle)?
local function addPath(id, path)
  local kind = Compat.typeOf(path)
  if kind == "nil" then
    add(id, "missing", "nil")
  else
    add(id, "open", kind)
  end
end

-- Liest einen Wert geschützt; geheime Werte ergeben "secret"
local function probe(id, fn, ...)
  local ok, value = pcall(fn, ...)
  if not ok then
    add(id, "missing", value)
  elseif Compat.isSecret(value) then
    add(id, "secret", "secret")
  elseif value == nil then
    add(id, "missing", "nil")
  else
    add(id, "open", tostring(value))
  end
end

-- Namen der obersten Schlüssel einer Tabelle, höchstens MAX_KEYS, keine Inhalte
local function topKeys(tbl)
  local names = {}
  local ok = pcall(function()
    for key in pairs(tbl) do
      if type(key) == "string" then
        names[#names + 1] = key
      end
    end
  end)
  if not ok then
    return "?"
  end
  table.sort(names)
  local shown = {}
  for i = 1, math.min(#names, MAX_KEYS) do
    shown[i] = names[i]
  end
  local text = table.concat(shown, ", ")
  if #names > MAX_KEYS then
    text = text .. ", ..."
  end
  return text
end

---------------------------------------------------------------------------
-- Prüfschritte
---------------------------------------------------------------------------

local function stepApis()
  for _, entry in ipairs(Compat.apiList) do
    if entry.single then
      addPath("api:" .. entry[1], entry.single)
    else
      addPath("api:" .. entry[1] .. ":modern", entry.modern)
      addPath("api:" .. entry[1] .. ":alt", entry.alt)
    end
  end
end

local function stepBank()
  local open = ns.Snapshot and ns.Snapshot.state.bankOpen
  if not open then
    add("bank", "unknown", L.diagBankClosed)
    return
  end
  for _, bag in ipairs(Compat.bankBags()) do
    probe("bank:" .. bag, Compat.numSlots, bag)
  end
end

local function stepGame()
  addPath("api:GetSavedInstanceInfo", "GetSavedInstanceInfo")
  addPath("api:C_RaidLocks", "C_RaidLocks")
  addPath("api:ToggleLegacySystemUI", "ToggleLegacySystemUI")
  addPath("api:Screenshot", "Screenshot") -- 0.15.1: der Vorführmodus nutzt sie, wenn es sie gibt
  addPath("api:C_Secrets", "C_Secrets")
  probe("value:WOW_PROJECT_ID", function()
    return _G.WOW_PROJECT_ID
  end)
end

-- Alle Globalen, die mit C_Legacy oder C_Camp beginnen: nur Namen, keine Inhalte
local function stepLegacy()
  local names = {}
  for key in pairs(_G) do
    if type(key) == "string" and (string.find(key, "^C_Legacy") or string.find(key, "^C_Camp")) then
      names[#names + 1] = key
    end
  end
  table.sort(names)
  if #names == 0 then
    add("global:C_Legacy*/C_Camp*", "missing", "nil")
    return
  end
  for _, name in ipairs(names) do
    local value = _G[name]
    if type(value) == "table" then
      add("global:" .. name, "open", topKeys(value))
    else
      add("global:" .. name, "open", type(value))
    end
  end
end

local function stepBuild()
  local ok, version, build, buildDate, interface = Compat.try("GetBuildInfo")
  if not ok then
    add("build", "missing", L.diagNoBuildInfo)
    return
  end
  version, build, interface = Compat.str(version), Compat.str(build), Compat.num(interface)
  if not version then
    add("build", "secret", "secret")
    return
  end
  local text = version .. " (" .. (build or "?") .. "), Interface " .. tostring(interface or "?")
  add("build", "open", text)
  Diagnose.build = text
  Diagnose.interface = interface
end

local function stepAddons()
  local function addon(name, check)
    if not Compat.isAddOnLoaded(name) then
      add("addon:" .. name, "missing", L.diagAddonNotLoaded)
      return
    end
    local detail = check()
    if detail then
      add("addon:" .. name, "open", detail)
    else
      add("addon:" .. name, "missing", L.diagAddonNoGlobal)
    end
  end
  local function globalTable(path)
    local value = Compat.rawPath(path) -- fremde Tabellen nur mit rawget lesen
    if type(value) == "table" then
      return topKeys(value)
    end
    return nil
  end
  addon("RXPGuides", function()
    local a, b = globalTable("RXPGuides"), globalTable("RXPCData")
    if a and b then
      return "RXPGuides: " .. a .. " | RXPCData: " .. b
    end
    return nil
  end)
  addon("Questie", function()
    local a = globalTable("QuestieLoader")
    if a then
      return "QuestieLoader: " .. a
    end
    return nil
  end)
  addon("Auctionator", function()
    if type(Compat.rawPath("Auctionator.API.v1.GetAuctionPriceByItemID")) == "function" then
      return "Auctionator.API.v1.GetAuctionPriceByItemID"
    end
    return nil
  end)
end

-- Auktionshaus (0.10.0): welche Funktionen, Ereignisse und Fenster es gibt (nur nachsehen, nichts anfragen)
local function stepAuction()
  for _, path in ipairs({ "C_AuctionHouse.SendBrowseQuery", "C_AuctionHouse.RequestMoreBrowseResults", "C_AuctionHouse.HasFullBrowseResults",
    "C_AuctionHouse.GetBrowseResults", "C_AuctionHouse.IsThrottledMessageSystemReady", "Enum.PlayerInteractionType.Auctioneer",
    "AuctionHouseFrame", "AuctionHouseFrame.ItemSellFrame", "AuctionHouseFrame.CommoditiesSellFrame" }) do
    local kind = Compat.typeOf(path)
    if kind == "nil" and string.find(path, "Frame%.") then
      kind = type(Compat.rawPath(path)) -- Unterfenster hängen als Feld am Fenster (rawget)
      kind = kind == "nil" and "nil" or kind
    end
    if kind == "nil" then
      add("auction:" .. path, "missing", "nil")
    else
      add("auction:" .. path, "open", kind)
    end
  end
  local events = ns.Scan and ns.Scan.eventStatus or {}
  for _, event in ipairs(ns.Scan and ns.Scan.events or {}) do
    add("auction:event:" .. event, events[event] and "open" or "missing", events[event] and "registered" or "unknown event")
  end
end

-- Die Brücke zu RestedXP: nur lesen. Hält fest, welcher Weg geklappt hat.
local function stepBridges()
  local info = ns.Bridges and ns.Bridges.restedxp()
  if not info then
    add("bridge:restedxp", "missing", L.diagAddonNotLoaded)
    return
  end
  local parts = {}
  parts[#parts + 1] = "guide: " .. (info.guideSource or "-")
  parts[#parts + 1] = "step: " .. (info.stepSource or "-")
  add("bridge:restedxp", (info.guideSource or info.stepSource) and "open" or "unknown", table.concat(parts, " | "))
end

-- Die Brücke zu Pawn: hält fest, ob sie bisher etwas geliefert hat
local function stepPawn()
  if not (ns.Bridges and ns.Bridges.pawn()) then
    add("bridge:pawn", "missing", L.diagAddonNotLoaded)
    return
  end
  local state = ns.Bridges.pawnState
  add("bridge:pawn", state.worked and "open" or "unknown", state.worked and "-" or (state.lastError or "-"))
end

-- Dropdaten (0.12.3): gibt es AtlasLoot und/oder Questie, und sind ihre Daten bereit? Nur nachsehen, nichts anfragen.
local ATLAS_STATES = { absent = "dropStAbsent", noapi = "dropStNoApi", nodata = "dropStNoData", ready = "dropStReady" }
local QUESTIE_STATES = { absent = "dropStAbsent", waiting = "dropStWaiting", ready = "dropStReady" }

local function stepDrops()
  if not ns.Bridges then
    add("bridge:drops", "missing", L.diagAddonNotLoaded)
    return
  end
  local atlas, questie = ns.Bridges.atlasStatus(), ns.Bridges.questieStatus()
  local detail = string.format(L.diagDropFmt, L[ATLAS_STATES[atlas] or "dropStAbsent"], L[QUESTIE_STATES[questie] or "dropStAbsent"])
  if questie == "absent" then
    add("bridge:drops", "missing", detail .. " " .. L.diagDropHint)
  elseif questie == "ready" then
    add("bridge:drops", "open", detail)
  else
    add("bridge:drops", "unknown", detail)
  end
end

-- Die Namen der Werte, die das Spiel für die angelegten Gegenstände nennt (nur Namen, höchstens 40):
-- so lässt sich im Spiel prüfen, welche ITEM_MOD_-Namen Forever nutzt
local function stepItemStats()
  local names, seen = {}, {}
  for slot = 1, 19 do
    local ok, link = Compat.try("GetInventoryItemLink", "player", slot)
    link = ok and Compat.str(link) or nil
    local stats = link and Compat.itemStats(link) or nil
    for name in pairs(stats or {}) do
      if not seen[name] and #names < 40 then
        seen[name] = true
        names[#names + 1] = name
      end
    end
  end
  table.sort(names)
  add("stats:names", #names > 0 and "open" or "unknown", #names > 0 and table.concat(names, ", ") or "-")
end

local function stepEvents()
  local status = ns.Snapshot and ns.Snapshot.eventStatus or {}
  local names = {}
  for name in pairs(status) do
    names[#names + 1] = name
  end
  table.sort(names)
  for _, name in ipairs(names) do
    add("event:" .. name, status[name] and "open" or "missing", status[name] and "registered" or "unknown event")
  end
end

local function stepErrors()
  local labels = {}
  for label in pairs(ns.lastErrors) do
    labels[#labels + 1] = label
  end
  table.sort(labels)
  for _, label in ipairs(labels) do
    local info = ns.lastErrors[label]
    add("error:" .. label, "missing", type(info) == "table" and info.message or info)
  end
end

-- 0.15.1: das letzte Vorführen (Fenster für Fenster steht in GoalHubDB.showcase.last)
local function stepShowcase()
  local last = ns.db and type(ns.db.showcase) == "table" and ns.db.showcase.last
  if type(last) ~= "table" or #last == 0 then
    return
  end
  local ok, failed, skipped = 0, 0, 0
  for _, entry in ipairs(last) do
    if entry.result == "ok" then
      ok = ok + 1
    elseif entry.result == "skipped" then
      skipped = skipped + 1
    else
      failed = failed + 1
    end
  end
  add("showcase", failed == 0 and "open" or "missing", string.format(L.diagShowcase, ok, failed, skipped))
end

local STEPS = {
  { "apis", stepApis },
  { "bank", stepBank },
  { "game", stepGame },
  { "legacy", stepLegacy },
  { "build", stepBuild },
  { "addons", stepAddons },
  { "auction", stepAuction },
  { "bridges", stepBridges },
  { "pawn", stepPawn },
  { "drops", stepDrops },
  { "stats", stepItemStats },
  { "events", stepEvents },
  { "showcase", stepShowcase },
  { "errors", stepErrors },
}

---------------------------------------------------------------------------
-- Ablauf
---------------------------------------------------------------------------

-- Führt die Diagnose aus, speichert sie und zeigt eine Zusammenfassung. Im Kampf: nur ein Hinweis.
function Diagnose.run()
  if ns.inCombat() then
    ns.print(L.diagInCombat)
    return nil
  end
  lines = {}
  Diagnose.build, Diagnose.interface = nil, nil
  for _, step in ipairs(STEPS) do
    ns.safe("diagnose:" .. step[1], step[2])
  end
  local counts = { open = 0, missing = 0, secret = 0, unknown = 0 }
  for _, line in ipairs(lines) do
    counts[line.status] = (counts[line.status] or 0) + 1
  end
  -- Die gemerkten Fehler (Label, Meldung, Zeit), höchstens 20
  local errors = {}
  local labels = {}
  for label in pairs(ns.lastErrors) do
    labels[#labels + 1] = label
  end
  table.sort(labels)
  for i = 1, math.min(#labels, 20) do
    local info = ns.lastErrors[labels[i]]
    errors[#errors + 1] = {
      label = labels[i],
      message = cut(type(info) == "table" and info.message or info),
      time = type(info) == "table" and info.time or 0,
    }
  end
  local atlasOptional
  if ns.Skin then
    atlasOptional = ns.Skin.missing() -- fehlende Spielgrafiken (Rahmen, Knöpfe); das Aussehen bleibt, einfache Ersatzteile springen ein
  end
  if ns.db then
    ns.db.diagnose = {
      atlasMissing = ns.Skin and { optional = atlasOptional, canAsk = ns.Skin.canAsk() } or nil,
      errors = errors,
      time = (type(time) == "function") and time() or 0,
      build = Diagnose.build,
      interface = Diagnose.interface,
      lines = lines,
    }
  end
  local text = string.format(L.diagSummary, counts.open, counts.missing)
  if counts.secret > 0 then
    text = text .. " " .. string.format(L.diagSecretNote, counts.secret)
  end
  if counts.unknown > 0 then
    text = text .. " " .. string.format(L.diagUnknownNote, counts.unknown)
  end
  ns.print(text .. " " .. L.diagSaved)
  if ns.Skin then
    ns.safe("diagnose:atlas", ns.Skin.report) -- nennt die fehlenden Namen und das geltende Aussehen
  end
  local result = lines
  lines = nil
  return result
end
