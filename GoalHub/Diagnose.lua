local ADDON, ns = ...

-- Diagnose: stellt fest, welche Schnittstellen des Spiels es wirklich gibt.
-- Ergebnis je Punkt: status = "open" (vorhanden), "missing" (fehlt), "secret" (Wert ist geheim)
-- oder "unknown" (konnte nicht geprüft werden, z. B. weil die Bank zu ist), dazu ein kurzer Text.
-- Die Zeilen stehen danach in GoalHubDB.diagnose und werden im Chat zusammengefasst.

local L = ns.L
-- 0.17.1: der kopierbare Fehlerbericht geht an den Entwickler und steht immer auf Englisch; das Fenster darum bleibt in der Sprache des Spielers
local E = setmetatable({}, { __index = function(_, key)
  return ns.texts.en[key]
end })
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
    "C_AuctionHouse.ReplicateItems", "C_AuctionHouse.GetNumReplicateItems", "C_AuctionHouse.GetReplicateItemInfo", -- 0.17.2: Schnell-Scan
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
  -- 0.32.0: die Funktionen zum Einstellen (Schnell verkaufen)
  for _, path in ipairs(Compat.ah.sellApiList or {}) do
    local kind = Compat.typeOf(path)
    add("auction:" .. path, kind == "nil" and "missing" or "open", kind)
  end
  local events = ns.Scan and ns.Scan.eventStatus or {}
  for _, event in ipairs(ns.Scan and ns.Scan.events or {}) do
    add("auction:event:" .. event, events[event] and "open" or "missing", events[event] and "registered" or "unknown event")
  end
  -- 0.17.2: was GoalHub über den Komplettabzug (Schnell-Scan) weiß: ging er in dieser Spielfassung, wann war der letzte Aufruf
  local rec = ns.db and type(ns.db.auction) == "table" and ns.db.auction.fast or nil
  if type(rec) == "table" then
    add("auction:fast", rec.works == true and "open" or (rec.works == false and "missing" or "unknown"),
      string.format("works=%s build=%s lastCallAt=%s misses=%s", tostring(rec.works), tostring(rec.build), tostring(rec.at), tostring(rec.misses)))
  end
  -- 0.17.2: die Messung des letzten Scans (Weg, Dauer, Seiten, Anfragen, Warten auf Drossel und Antworten): wo die Zeit geblieben ist
  local last = ns.Scan and ns.Scan.lastLine and ns.Scan.lastLine() or nil
  if last then
    add("auction:lastscan", "open", last)
  end
  -- 0.32.0: Schnell verkaufen: welche Funktionen es gibt, was zuletzt geschah, ob das Spiel schon einmal eine Bestätigung verlangt hat
  if ns.Sell and ns.Sell.diagnose then
    local ok, detail = ns.Sell.diagnose()
    add("auction:sell", ok and "open" or "missing", detail)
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

-- Munitionshändler: wie viele bekannt, wie viele beim Besuch im Spiel bestätigt
local function stepAmmo()
  if not ns.Ammo then
    add("ammo:vendors", "missing", L.diagAddonNotLoaded)
    return
  end
  add("ammo:vendors", "open", L.diagAmmo .. ": " .. string.format(L.ammoCount, ns.Ammo.counts()))
end

-- Lehrer und Händler für Handwerk (Places.lua): wie viele bekannt, wie viele beim Besuch im Spiel bestätigt
local function stepPlaces()
  if not ns.Places then
    add("places:known", "missing", L.diagAddonNotLoaded)
    return
  end
  local c = ns.Places.counts()
  add("places:known", "open", L.diagPlaces .. ": " .. string.format(L.placeCount, c.trainers, c.vendors, c.trainersSeen, c.vendorsSeen))
end

-- Automatischer Munitionskauf: der letzte Besuch oder der Grund, warum nichts gekauft wurde
local function stepAmmoBuy()
  if not ns.AmmoBuyer then
    add("ammo:buy", "missing", L.diagAddonNotLoaded)
    return
  end
  add("ammo:buy", "open", L.diagAmmoBuy .. ": " .. ns.AmmoBuyer.lastText())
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

-- 0.24.0: EP-Herkunft (Summen insgesamt und dieser Sitzung)
local function stepXpSources()
  if ns.XpSources then
    add("xp:sources", "open", ns.XpSources.summary())
  else
    add("xp:sources", "missing", "XpSources")
  end
end

-- 0.27.0: Schlachtfeld-Ruf (Läufe, Schnitt, offener Lauf)
local function stepBattlegrounds()
  if ns.Battlegrounds then
    add("bg:runs", "open", ns.Battlegrounds.summary())
  else
    add("bg:runs", "missing", "Battlegrounds")
  end
end

-- 0.28.0: Ruf-Rechner (gemessene Gegner und Abgaben, offenes Messfenster)
local function stepRepGains()
  if ns.RepGains then
    add("rep:gains", "open", ns.RepGains.summary())
  else
    add("rep:gains", "missing", "RepGains")
  end
end

-- 0.29.0: Würfelzähler (Schnittstelle da, Fenster, Knöpfe, Zuordnungen, geheime Werte gesehen)
local function stepLootRolls()
  if ns.LootRolls then
    local text, api = ns.LootRolls.summary()
    add("loot:rolls", api and "open" or "missing", text)
  else
    add("loot:rolls", "missing", "LootRolls")
  end
end

-- 0.30.0: Ruf-Ziel vorschlagen (an, wie oft gefragt, Warteschlange, Feld zu sehen)
local function stepRepOffer()
  if ns.RepOffer then
    add("rep:offer", "open", ns.RepOffer.summary())
  else
    add("rep:offer", "missing", "RepOffer")
  end
end

-- 0.31.0: Klippen-Hilfe für Jäger (an, Jäger, Zauber, Schnittstellen, Klippen, Taste, Begleiter)
local function stepPetCliff()
  if ns.PetCliff then
    add("pet:cliff", "open", ns.PetCliff.summary())
  else
    add("pet:cliff", "missing", "PetCliff")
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

-- 0.37.0: der Gold-Gesamtzähler; die zwei Quest-Zähler prüfen die Annahme zur Reihenfolge von QUEST_TURNED_IN und PLAYER_MONEY
local function stepGoldLife()
  if ns.GoldFarm then
    local text, known = ns.GoldFarm.lifeSummary()
    add("gold:life", known and "open" or "unknown", text)
  else
    add("gold:life", "missing", "GoldFarm")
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
  { "ammo", stepAmmo },
  { "places", stepPlaces },
  { "ammoBuy", stepAmmoBuy },
  { "stats", stepItemStats },
  { "events", stepEvents },
  { "xpsources", stepXpSources },
  { "battlegrounds", stepBattlegrounds },
  { "repgains", stepRepGains },
  { "lootrolls", stepLootRolls },
  { "repoffer", stepRepOffer },
  { "petcliff", stepPetCliff },
  { "goldlife", stepGoldLife },
  { "showcase", stepShowcase },
  { "errors", stepErrors },
}

---------------------------------------------------------------------------
-- Ablauf
---------------------------------------------------------------------------

-- Führt die Diagnose aus, speichert sie und zeigt eine Zusammenfassung. Im Kampf: nur ein Hinweis.
function Diagnose.run(quiet)
  if ns.inCombat() then
    if not quiet then
      ns.print(L.diagInCombat)
    end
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
  Diagnose.counts = counts
  if not quiet then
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
  end
  local result = lines
  lines = nil
  return result
end

---------------------------------------------------------------------------
-- Fehler melden (0.17.0): ein Text zum Kopieren. GoalHub schickt nichts selbst. Darin stehen Version, Spielfassung, Sprache, Aussehen, die Diagnose
-- (nur was fehlt oder geheim ist) und die letzten eigenen Fehler (höchstens 20, keine fremden Addons). Namen von Charakteren, Realms und Gilden werden
-- durch "Charakter 1", "Realm", "Gilde" ersetzt; Goldstände kommen gar nicht erst hinein. Es gibt keine Adresse und keinen Link im Addon.
---------------------------------------------------------------------------

local MAX_REPORT_LINES = 40
local MAX_FREE = 400

-- Ersetzt alle Vorkommen (ohne Mustersuche) von from durch to
local function replaceAll(text, from, to)
  if type(from) ~= "string" or from == "" then
    return text
  end
  local out, position = {}, 1
  while true do
    local a, b = string.find(text, from, position, true)
    if not a then
      out[#out + 1] = string.sub(text, position)
      break
    end
    -- nur ganze Wörter: davor und danach darf kein Buchstabe, keine Ziffer und kein Umlaut stehen
    -- Satzzeichen aus UTF-8 (Anführungszeichen, Gedankenstrich, Mittelpunkt, « ») zählen nicht als Buchstaben
    local function punctAt(chunk)
      return string.find(chunk, "^\226\128") ~= nil or chunk == "\194\183" or chunk == "\194\171" or chunk == "\194\187"
    end
    local function wordChar(c)
      return c ~= "" and (string.find(c, "[%w_]") ~= nil or string.byte(c) >= 128)
    end
    local beforeWord, afterWord
    if a > 1 then
      local three, two = string.sub(text, a - 3, a - 1), string.sub(text, a - 2, a - 1)
      beforeWord = wordChar(string.sub(text, a - 1, a - 1)) and not (punctAt(string.sub(three, 1, 2)) and #three == 3) and not punctAt(two)
    end
    local nextChunk = string.sub(text, b + 1, b + 2)
    local after = string.sub(text, b + 1, b + 1)
    if punctAt(nextChunk) then
      afterWord = false
    elseif after == "s" and not wordChar(string.sub(text, b + 2, b + 2)) then
      afterWord = false -- Genitiv: "Waldläufers": der Name wird ersetzt, das s bleibt
    else
      afterWord = wordChar(after)
    end
    if beforeWord or afterWord then
      out[#out + 1] = string.sub(text, position, b)
    else
      out[#out + 1] = string.sub(text, position, a - 1)
      out[#out + 1] = to
    end
    position = b + 1
  end
  return table.concat(out)
end

-- Die Namen, die nicht in den Bericht dürfen: je Charakter Name, Realm und "Name-Realm", dazu die Gilde (nur gelesen, nie gespeichert)
local function nameReplacements()
  local list = {}
  local keys = {}
  for key in pairs(ns.db and ns.db.chars or {}) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  for index, key in ipairs(keys) do
    local rec = ns.db.chars[key]
    local label = string.format(E.bugChar, index)
    list[#list + 1] = { key, label }
    if type(rec) == "table" then
      if type(rec.name) == "string" and type(rec.realm) == "string" then
        list[#list + 1] = { rec.name .. "-" .. rec.realm, label }
      end
      list[#list + 1] = { rec.name, label }
      list[#list + 1] = { rec.realm, E.bugRealm }
    end
  end
  if not ns.inCombat() then
    local ok, guild = Compat.try("GetGuildInfo", "player")
    guild = ok and Compat.str(guild) or nil
    if guild and guild ~= "" then
      list[#list + 1] = { guild, E.bugGuild }
    end
  end
  table.sort(list, function(a, b)
    return #tostring(a[1]) > #tostring(b[1]) -- das Längste zuerst ("Name-Realm" vor "Name")
  end)
  return list
end

-- Nimmt aus einem Text alle Namen heraus
function Diagnose.scrub(text)
  text = tostring(text or "")
  for _, pair in ipairs(nameReplacements()) do
    text = replaceAll(text, pair[1], pair[2])
  end
  -- Links aus dem Spiel (Gegenstände, Quests ...) und Farbcodes kürzen
  text = string.gsub(text, "|c%x%x%x%x%x%x%x%x", "")
  text = string.gsub(text, "|r", "")
  text = string.gsub(text, "|H.-|h(.-)|h", "%1")
  return text
end

-- Der Diagnose-Block: lässt die Diagnose still laufen und liefert eine Zählzeile und die Zeilen, die fehlen oder geheim sind. nil im Kampf.
function Diagnose.reportBlock()
  if ns.inCombat() then
    return nil
  end
  local result = Diagnose.run(true)
  if not result then
    return nil
  end
  local counts = Diagnose.counts or {}
  local out = { string.format(E.bugDiagCounts, counts.open or 0, counts.missing or 0, counts.secret or 0, counts.unknown or 0) }
  for _, line in ipairs(result) do
    if line.status ~= "open" and #out <= MAX_REPORT_LINES then
      out[#out + 1] = line.id .. ": " .. line.status .. ((line.detail and line.detail ~= "") and (" " .. line.detail) or "")
    end
  end
  return table.concat(out, "\n")
end

local function freeText(text)
  text = tostring(text or "")
  text = string.gsub(text, "%c+", " ")
  text = string.gsub(text, "^%s+", "")
  text = string.gsub(text, "%s+$", "")
  if ns.textLength(text) > MAX_FREE then
    text = ns.textCut(text, MAX_FREE)
  end
  return text ~= "" and text or E.bugNone
end

-- Der ganze Text: Kopf, die zwei freien Antworten, Diagnose, letzte Fehler. Alles geht durch scrub.
function Diagnose.reportText(wanted, happened, block)
  local game = Diagnose.build
  if not game and not ns.inCombat() then
    local ok, version, build = Compat.try("GetBuildInfo")
    version = ok and Compat.str(version) or nil
    game = version and (version .. " (" .. (Compat.str(build) or "?") .. ")") or nil
  end
  local look = ns.db and ns.db.settings and ns.db.settings.look or "refined"
  local parts = {
    string.format(E.bugHeadVersion, ns.version),
    string.format(E.bugHeadGame, game or "?"),
    string.format(E.bugHeadLang, tostring(ns.lang), (not ns.inCombat() and Compat.locale()) or "?"),
    string.format(E.bugHeadLook, tostring(look)),
    "",
    E.bugDoing .. " " .. freeText(wanted),
    E.bugHappened .. " " .. freeText(happened),
    "",
    E.bugSecDiag,
    block or E.bugNoDiag,
    "",
    E.bugSecErrors,
  }
  local log = ns.errorLog or {}
  if #log == 0 then
    parts[#parts + 1] = E.bugNoErrors
  end
  for _, entry in ipairs(log) do
    local message = cut(entry.message or "")
    message = string.gsub(message, "%c+", " ")
    if (entry.n or 1) > 1 then
      parts[#parts + 1] = string.format(E.bugErrorTimes, tostring(entry.label), message, entry.n)
    else
      parts[#parts + 1] = string.format(E.bugErrorLine, tostring(entry.label), message)
    end
  end
  return Diagnose.scrub(table.concat(parts, "\n"))
end
