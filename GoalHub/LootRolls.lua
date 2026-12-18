local ADDON, ns = ...

-- Würfelzähler (0.29.0): Am Würfelfenster des Spiels steht live, wie viele Bedarf und wie viele Gier gewählt haben (eine kleine Zahl an den
-- beiden Knöpfen). Mit der Maus auf einem Knopf kommen die Namen dazu (Klassenfarbe), dazu Passen und "noch offen".
--
-- EINZIGE AUSNAHME von "Im Kampf liest GoalHub nichts" (Vorgabe von Benni, 18.12.2026): Beutewürfe laufen oft mitten im Kampf, und genau dann
-- braucht man die Zahlen. Darum darf dieses Modul auch im Kampf lesen, aber nur:
--   * die Würfelliste des Spiels (C_LootHistory) und den Gegenstandslink des Würfels (GetLootRollItemLink),
--   * die Würfelfenster selbst (GroupLootFrame1 bis 4: ob sie offen sind, ihre rollID, ihre Knöpfe) und
--   * die eigenen Anzeigen, die es an diese Knöpfe hängt (kleine Textfelder, ein Tooltip-Zusatz).
-- Nie gelesen werden Einheiten, Taschen, Ruf oder sonst etwas. Es werden keine geschützten Aktionen ausgeführt, kein Spielknopf bekommt ein
-- SetScript (nur HookScript für den Tooltip) und kein geschützter Rahmen wird bewegt oder verändert. Alle Aufrufe laufen geschützt.
--
-- Zuordnung: Das Spiel sagt nicht, welche Würfelliste (encounterID/lootListKey) zu welchem Fenster (rollID) gehört. GoalHub ordnet darum über
-- die Gegenstandsnummer zu, nur unter noch laufenden Würfen: Genau ein Fenster und genau eine laufende Beute mit dieser Nummer = eindeutig
-- (und wird bis zum Ende des Wurfs gemerkt). Mehrere gleiche Gegenstände: nur wenn gleich viele Fenster wie Beuten da sind und alle
-- Kandidaten dieselben Zahlen haben; sonst steht "?" da. GoalHub rät nie.
--
-- Geheime Werte (Compat.isSecret) werden nie verglichen, formatiert oder angezeigt: Ist in einer Beute etwas geheim, zeigt GoalHub für sie keine
-- Zahl und liest nach dem Kampf (PLAYER_REGEN_ENABLED) neu.
--
-- Annahmen, im Spiel prüfen: (1) C_LootHistory.GetAllEncounterInfos / GetSortedDropsForEncounter / GetSortedInfoForDrop liefern die Felder
-- lootListKey, itemHyperlink, winner, allPassed und rollInfos (playerName, playerClass, state) so wie auf warcraft.wiki.gg beschrieben.
-- (2) Die Würfelfenster heißen GroupLootFrame1 bis 4, haben das Feld rollID und die Knöpfe NeedButton und GreedButton.
-- (3) Der Zustand "NoRoll" heißt "noch nicht gewählt". (4) HookScript OnEnter/OnLeave auf den Knöpfen ergänzt den Tooltip des Spiels.
-- Was davon fehlt, zeigt `/goalhub diagnose` in der Zeile loot:rolls. Fehlt etwas, zeigt GoalHub nichts und wirft keinen Fehler.

local Compat = ns.Compat
local L = ns.L

local LootRolls = {}
ns.LootRolls = LootRolls

local TICK = 1 -- Sekunden zwischen zwei Aktualisierungen, solange ein Würfelfenster offen ist
local FIRST = 0.3 -- nach START_LOOT_ROLL noch einmal: das Spiel zeigt sein Fenster vielleicht erst nach unserem Ereignis
local MIN_GAP = 0.2 -- Ereignisse dicht hintereinander werden zusammengefasst
local MAX_FRAMES = 8
local MAX_HISTORY = 5 -- so viele Würfe merkt sich /goalhub wurf (nur im Speicher)
local MAX_REMEMBERED = 40
local MAX_NAMES = 8 -- im Chat höchstens so viele Namen je Gruppe

local STATE_FALLBACK = { NeedMainSpec = 0, NeedOffSpec = 1, Transmog = 2, Greed = 3, NoRoll = 4, Pass = 5 }
local KINDS = { "need", "greed", "transmog", "pass", "open" }

local history = {} -- die letzten Würfe dieser Sitzung (nur im Speicher)
local remembered = {} -- { { enc, id }, ... } aus LOOT_HISTORY_UPDATE_DROP (Rückfall, wenn die Liste aller Begegnungen fehlt)
local bound = {} -- rollID -> Schlüssel der Beute: einmal eindeutig zugeordnet, bis der Wurf zu Ende ist
local shown = {} -- Fenster -> { rollID, result }: was gerade angezeigt wird
local ui = {} -- Fenster -> { need, greed, line, needButton, greedButton }
local hooked = {} -- Knopf -> { frame, kind }
local stats = { frames = 0, open = 0, mapped = 0, ambiguous = 0 }
local secretEver = false
local lastAt, pendingHistory
local mineTip -- der Knopf, für den GoalHub den Tooltip selbst aufgemacht hat

local function index(obj, key)
  return obj[key]
end

local function clock()
  if type(GetTime) == "function" then
    local ok, t = pcall(GetTime)
    if ok and type(t) == "number" then
      return t
    end
  end
  return 0
end

-- Feld einer Spiel-Tabelle, geschützt gelesen. Liefert Wert (nil, wenn es ihn nicht gibt oder er geheim ist) und ob er geheim war.
local function read(obj, key)
  if type(obj) ~= "table" then
    return nil, false
  end
  if Compat.isSecret(obj) then
    secretEver = true
    return nil, true
  end
  local ok, value = pcall(index, obj, key)
  if not ok then
    return nil, false
  end
  if Compat.isSecret(value) then
    secretEver = true
    return nil, true
  end
  return value, false
end

---------------------------------------------------------------------------
-- Einstellung
---------------------------------------------------------------------------

function LootRolls.enabled()
  local s = ns.db and ns.db.settings
  return not (type(s) == "table" and s.lootRolls == false)
end

---------------------------------------------------------------------------
-- Würfelliste lesen
---------------------------------------------------------------------------

-- Welche Zahl hat welchen Zustand? Zur Laufzeit aus dem Enum, die festen Zahlen nur als Rückfall.
local function kindByState()
  local out = {}
  local function value(name)
    return Compat.num(Compat.resolve("Enum.EncounterLootDropRollState." .. name)) or STATE_FALLBACK[name]
  end
  out[value("NeedMainSpec")] = "need"
  out[value("NeedOffSpec")] = "need"
  out[value("Greed")] = "greed"
  out[value("Transmog")] = "transmog"
  out[value("Pass")] = "pass"
  out[value("NoRoll")] = "open"
  return out
end

-- Eine Beute aus der Würfelliste. Liefert nil, wenn es keine Tabelle ist. drop.secret = in einem wichtigen Feld steckt ein geheimer Wert.
-- drop.running = noch kein Gewinner und nicht alle gepasst. Die Namenslisten werden nur für laufende Beuten gelesen (spart Arbeit).
local function readDrop(info, encounterID, fallbackKey, kinds)
  if type(info) ~= "table" then
    return nil
  end
  if Compat.isSecret(info) then
    return { secret = true }
  end
  local key, keySecret = read(info, "lootListKey")
  local link, linkSecret = read(info, "itemHyperlink")
  local winner, winnerSecret = read(info, "winner")
  local passed, passedSecret = read(info, "allPassed")
  key = key == nil and fallbackKey or key
  if keySecret or linkSecret or winnerSecret or passedSecret then
    return { secret = true }
  end
  if key == nil then
    return nil
  end
  local drop = {
    key = tostring(encounterID) .. ":" .. tostring(key),
    link = type(link) == "string" and link or nil,
    running = (winner == nil) and (passed ~= true),
    need = {}, greed = {}, transmog = {}, pass = {}, open = {},
  }
  drop.itemID = Compat.idFromLink(drop.link)
  if not drop.running then
    return drop
  end
  local rolls, rollsSecret = read(info, "rollInfos")
  if rollsSecret then
    return { secret = true }
  end
  if type(rolls) == "table" then
    for _, roll in ipairs(rolls) do
      local state, stateSecret = read(roll, "state")
      local name, nameSecret = read(roll, "playerName")
      local class, classSecret = read(roll, "playerClass")
      if stateSecret or nameSecret or classSecret then
        return { secret = true }
      end
      local kind = type(state) == "number" and kinds[state] or "open"
      local list = drop[kind or "open"]
      list[#list + 1] = { name = type(name) == "string" and name or "?", class = type(class) == "string" and class or nil }
    end
  end
  return drop
end

-- Alle laufenden, lesbaren Beuten. incomplete = es gab Beuten, bei denen etwas geheim war (dann wird nichts neu zugeordnet).
local function snapshot()
  local snap = { drops = {}, incomplete = false }
  local kinds = kindByState()
  local seen = {}
  local function add(info, encounterID, fallbackKey)
    local drop = readDrop(info, encounterID, fallbackKey, kinds)
    if drop == nil then
      return
    end
    if drop.secret then
      snap.incomplete = true
      return
    end
    if seen[drop.key] then
      return
    end
    seen[drop.key] = true
    if drop.running then
      snap.drops[#snap.drops + 1] = drop
    end
  end
  local listOk, encounters = Compat.try("C_LootHistory.GetAllEncounterInfos")
  if listOk and Compat.isSecret(encounters) then
    snap.incomplete = true
  elseif listOk and type(encounters) == "table" then
    for _, encounter in ipairs(encounters) do
      local id, idSecret = read(encounter, "encounterID")
      if idSecret then
        snap.incomplete = true
      elseif type(id) == "number" then
        local ok, drops = Compat.try("C_LootHistory.GetSortedDropsForEncounter", id)
        if ok and Compat.isSecret(drops) then
          snap.incomplete = true
        elseif ok and type(drops) == "table" then
          for _, info in ipairs(drops) do
            add(info, id, nil)
          end
        end
      end
    end
  end
  -- Rückfall: die Beuten, die LOOT_HISTORY_UPDATE_DROP genannt hat und die oben nicht dabei waren
  for _, ref in ipairs(remembered) do
    if not seen[tostring(ref[1]) .. ":" .. tostring(ref[2])] then
      local ok, info = Compat.try("C_LootHistory.GetSortedInfoForDrop", ref[1], ref[2])
      if ok then
        add(info, ref[1], ref[2])
      end
    end
  end
  return snap
end

local function record(drop)
  local entry
  for _, e in ipairs(history) do
    if e.key == drop.key then
      entry = e
      break
    end
  end
  if not entry then
    entry = { key = drop.key }
    history[#history + 1] = entry
    while #history > MAX_HISTORY do
      table.remove(history, 1)
    end
  end
  entry.link, entry.need, entry.greed = drop.link, drop.need, drop.greed
end

---------------------------------------------------------------------------
-- Würfelfenster und Zuordnung
---------------------------------------------------------------------------

-- Die offenen Würfelfenster des Spiels: { frame, rollID, itemID }. Dazu die Zahl der gefundenen Fenster.
local function openFrames()
  local out, found = {}, 0
  local count = math.min(MAX_FRAMES, Compat.globalNumber("NUM_GROUP_LOOT_FRAMES", 4))
  for i = 1, count do
    local frame = Compat.resolve("GroupLootFrame" .. i)
    if type(frame) == "table" then
      found = found + 1
      local ok, visible = Compat.callMethod(frame, "IsShown")
      if ok and Compat.flag(visible) == true then
        local rollID = read(frame, "rollID")
        if type(rollID) == "number" then
          local itemID
          local linkOk, link = Compat.try("GetLootRollItemLink", rollID)
          if linkOk then
            itemID = Compat.idFromLink(link)
            if Compat.isSecret(link) then
              secretEver = true
            end
          end
          out[#out + 1] = { frame = frame, rollID = rollID, itemID = itemID }
        end
      end
    end
  end
  stats.frames = found
  return out
end

local function signature(drop)
  local parts = {}
  for _, kind in ipairs(KINDS) do
    local names = {}
    for _, entry in ipairs(drop[kind]) do
      names[#names + 1] = entry.name
    end
    table.sort(names)
    parts[#parts + 1] = table.concat(names, ",")
  end
  return table.concat(parts, "|")
end

-- Ordnet jedem offenen Fenster eine Beute zu. Liefert { [Fenster] = { drop =, ambiguous =, namesUnsure = } } (Fenster ohne Eintrag: keine Zahl).
local function assign(frames, snap)
  local results = {}
  local byKey, frameByRoll = {}, {}
  for _, drop in ipairs(snap.drops) do
    byKey[drop.key] = drop
  end
  for _, f in ipairs(frames) do
    frameByRoll[f.rollID] = f
  end
  -- Gemerkte Zuordnungen verfallen, wenn der Wurf zu Ende ist, das Fenster einen anderen Gegenstand zeigt oder die Beute weg ist.
  -- Ist gerade etwas geheim (incomplete), bleibt alles, wie es ist.
  if not snap.incomplete then
    for rollID, key in pairs(bound) do
      local f, drop = frameByRoll[rollID], byKey[key]
      if not f or not drop or f.itemID ~= drop.itemID then
        bound[rollID] = nil
      end
    end
  end
  local boundKeys = {}
  for rollID, key in pairs(bound) do
    if frameByRoll[rollID] then
      boundKeys[key] = true
    end
  end
  local freeFrames, freeDrops = {}, {}
  for _, f in ipairs(frames) do
    if not bound[f.rollID] and f.itemID then
      freeFrames[f.itemID] = freeFrames[f.itemID] or {}
      table.insert(freeFrames[f.itemID], f)
    end
  end
  for _, drop in ipairs(snap.drops) do
    if drop.itemID and not boundKeys[drop.key] then
      freeDrops[drop.itemID] = freeDrops[drop.itemID] or {}
      table.insert(freeDrops[drop.itemID], drop)
    end
  end
  if not snap.incomplete then
    for itemID, fl in pairs(freeFrames) do
      local dl = freeDrops[itemID]
      if dl and #dl > 0 then
        if #fl == 1 and #dl == 1 then
          bound[fl[1].rollID] = dl[1].key
        elseif #fl == #dl then
          local same, sameNames = true, true
          for i = 2, #dl do
            if #dl[i].need ~= #dl[1].need or #dl[i].greed ~= #dl[1].greed then
              same = false
            end
            if signature(dl[i]) ~= signature(dl[1]) then
              sameNames = false
            end
          end
          for _, f in ipairs(fl) do
            results[f.frame] = same and { drop = dl[1], namesUnsure = not sameNames } or { ambiguous = true }
          end
        else
          for _, f in ipairs(fl) do
            results[f.frame] = { ambiguous = true }
          end
        end
      end
    end
  end
  for _, f in ipairs(frames) do
    local key = bound[f.rollID]
    local drop = key and byKey[key] or nil
    if drop then
      results[f.frame] = { drop = drop }
    end
  end
  return results
end

---------------------------------------------------------------------------
-- Anzeige
---------------------------------------------------------------------------

local function classColored(name, class)
  if type(class) == "string" and string.find(class, "^%u+$") then
    local color = Compat.resolve("RAID_CLASS_COLORS." .. class)
    if type(color) == "table" then
      local r, g, b = Compat.num(color.r), Compat.num(color.g), Compat.num(color.b)
      if r and g and b then
        return string.format("|cff%02x%02x%02x%s|r", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5), name)
      end
    end
  end
  return name
end

local function names(list, colored, limit)
  local out = {}
  for i, entry in ipairs(list) do
    if limit and i > limit then
      out[#out + 1] = string.format(L.lootMoreNames, #list - limit)
      break
    end
    out[#out + 1] = colored and classColored(entry.name, entry.class) or entry.name
  end
  return table.concat(out, ", ")
end

local function textField(parent, layer)
  local ok, fs = Compat.callMethod(parent, "CreateFontString", nil, layer or "OVERLAY", "NumberFontNormal")
  if not ok or type(fs) ~= "table" then
    return nil
  end
  Compat.callMethod(fs, "SetTextColor", ns.Theme.rgba("headText")) -- Farbe aus der Rolle, nicht von Hand
  return fs
end

local function setText(fs, text)
  if not fs then
    return
  end
  if text then
    Compat.callMethod(fs, "SetText", text)
    Compat.callMethod(fs, "Show")
  else
    Compat.callMethod(fs, "Hide")
  end
end

local function tooltip()
  local tip = Compat.resolve("GameTooltip")
  return type(tip) == "table" and tip or nil
end

local function showTip(button)
  if not LootRolls.enabled() then
    return
  end
  local info = hooked[button]
  if not info then
    return
  end
  LootRolls.refresh()
  local entry = shown[info.frame]
  local result = entry and entry.result
  local tip = tooltip()
  if not result or not tip then
    return
  end
  local ok, owner = Compat.callMethod(tip, "GetOwner")
  local mine = not (ok and owner == button)
  if mine then
    Compat.callMethod(tip, "SetOwner", button, "ANCHOR_RIGHT")
    mineTip = button
  else
    Compat.callMethod(tip, "AddLine", " ")
  end
  local hr, hg, hb = ns.Theme.rgba("tipAccent")
  local tr, tg, tb = ns.Theme.rgba("tipText")
  if result.ambiguous or result.namesUnsure then
    Compat.callMethod(tip, "AddLine", L.lootAmbiguous, hr, hg, hb, true)
  else
    local drop = result.drop
    local groups = { { "need", L.lootTipNeed, true }, { "greed", L.lootTipGreed, true }, { "transmog", L.lootTipTransmog }, { "pass", L.lootTipPass }, { "open", L.lootTipOpen } }
    for _, group in ipairs(groups) do
      local list = drop[group[1]]
      if group[3] or #list > 0 then
        Compat.callMethod(tip, "AddLine", string.format(group[2], #list), hr, hg, hb)
        if #list > 0 then
          Compat.callMethod(tip, "AddLine", names(list, true), tr, tg, tb, true)
        end
      end
    end
  end
  Compat.callMethod(tip, "Show")
end

local function hideTip(button)
  if mineTip == button then
    mineTip = nil
    local tip = tooltip()
    if tip then
      Compat.callMethod(tip, "Hide")
    end
  end
end

local function hookButton(button, frame, kind)
  if hooked[button] then
    return
  end
  hooked[button] = { frame = frame, kind = kind, ok = false }
  local enterOk = Compat.callMethod(button, "HookScript", "OnEnter", function(self)
    ns.safe("lootrolls:enter", showTip, self)
  end)
  local leaveOk = Compat.callMethod(button, "HookScript", "OnLeave", function(self)
    ns.safe("lootrolls:leave", hideTip, self)
  end)
  hooked[button].ok = enterOk and leaveOk and true or false
end

local function uiFor(frame)
  local u = ui[frame]
  if not u then
    u = {}
    ui[frame] = u
  end
  local needButton, greedButton = read(frame, "NeedButton"), read(frame, "GreedButton")
  u.needButton = type(needButton) == "table" and needButton or nil
  u.greedButton = type(greedButton) == "table" and greedButton or nil
  if u.needButton and not u.need then
    u.need = textField(u.needButton)
    if u.need then
      Compat.callMethod(u.need, "SetPoint", "BOTTOMRIGHT", u.needButton, "BOTTOMRIGHT", -1, 1)
    end
  end
  if u.greedButton and not u.greed then
    u.greed = textField(u.greedButton)
    if u.greed then
      Compat.callMethod(u.greed, "SetPoint", "BOTTOMRIGHT", u.greedButton, "BOTTOMRIGHT", -1, 1)
    end
  end
  if u.needButton then
    hookButton(u.needButton, frame, "need")
  end
  if u.greedButton then
    hookButton(u.greedButton, frame, "greed")
  end
  return u
end

local function clearUi(u)
  setText(u.need, nil)
  setText(u.greed, nil)
  setText(u.line, nil)
end

local function clearAll()
  for _, u in pairs(ui) do
    clearUi(u)
  end
  shown = {}
  mineTip = nil
end

local function apply(frames, results)
  local nowShown = {}
  for _, f in ipairs(frames) do
    local u = uiFor(f.frame)
    local result = results[f.frame]
    nowShown[f.frame] = { rollID = f.rollID, result = result }
    if not result then
      clearUi(u)
    else
      local needText, greedText = "?", "?"
      if not result.ambiguous then
        needText, greedText = tostring(#result.drop.need), tostring(#result.drop.greed)
      end
      if u.needButton and u.greedButton and u.need and u.greed then
        setText(u.line, nil)
        setText(u.need, needText)
        setText(u.greed, greedText)
      else
        setText(u.need, nil)
        setText(u.greed, nil)
        if not u.line then
          u.line = textField(f.frame)
          if u.line then
            Compat.callMethod(u.line, "SetPoint", "BOTTOM", f.frame, "BOTTOM", 0, 2)
          end
        end
        setText(u.line, string.format(L.lootCounts, needText, greedText))
      end
    end
  end
  for frame, u in pairs(ui) do
    if not nowShown[frame] then
      clearUi(u)
    end
  end
  shown = nowShown
end

---------------------------------------------------------------------------
-- Aktualisieren
---------------------------------------------------------------------------

local runPending

local function update(withHistory)
  lastAt = clock()
  if not LootRolls.enabled() then
    clearAll()
    return
  end
  local frames = openFrames()
  stats.open = #frames
  if #frames == 0 then
    bound = {} -- ohne offenes Fenster ist nichts mehr zugeordnet
  end
  if #frames == 0 and not withHistory then
    clearAll()
    return
  end
  local snap = snapshot()
  for _, drop in ipairs(snap.drops) do
    record(drop)
  end
  if #frames == 0 then
    clearAll()
    return
  end
  local results = assign(frames, snap)
  apply(frames, results)
  local mapped, ambiguous = 0, 0
  for _, result in pairs(results) do
    if result.ambiguous then
      ambiguous = ambiguous + 1
    else
      mapped = mapped + 1
    end
  end
  stats.mapped, stats.ambiguous = mapped, ambiguous
  -- Solange ein Würfelfenster offen ist, jede Sekunde neu lesen; ohne offenes Fenster läuft kein Zeitgeber
  ns.schedule("lootRolls", TICK, runPending)
end

function runPending()
  local withHistory = pendingHistory
  pendingHistory = false
  update(withHistory)
end

-- Ein Ereignis hat etwas geändert: sofort lesen, höchstens alle MIN_GAP Sekunden
local function request(withHistory)
  pendingHistory = pendingHistory or withHistory or false
  if lastAt and clock() - lastAt < MIN_GAP then
    ns.schedule("lootRolls", MIN_GAP, runPending)
    return
  end
  runPending()
end

function LootRolls.refresh()
  update(false)
end

function LootRolls.set(on)
  if ns.db and type(ns.db.settings) == "table" then
    ns.db.settings.lootRolls = on and true or false
  end
  update(false)
end

---------------------------------------------------------------------------
-- Ereignisse
---------------------------------------------------------------------------

local handlers = {}

-- Ein neuer Wurf: ein Rahmen kann für ihn wiederverwendet werden, die alten Zahlen gelten nicht mehr. Darum erst alles leeren, dann sofort neu
-- lesen (ohne die Pause der anderen Ereignisse). Zeigt das Spiel sein Fenster erst nach unserem Ereignis, holt der Lauf nach FIRST Sekunden es nach.
function handlers.START_LOOT_ROLL()
  if not LootRolls.enabled() then
    return
  end
  clearAll()
  pendingHistory = true
  runPending()
  ns.schedule("lootRolls", FIRST, runPending)
end

function handlers.LOOT_HISTORY_UPDATE_DROP(encounterID, lootListID)
  if not LootRolls.enabled() then
    return
  end
  local enc, id = Compat.num(encounterID), Compat.num(lootListID)
  if enc and id then
    for _, ref in ipairs(remembered) do
      if ref[1] == enc and ref[2] == id then
        enc = nil
        break
      end
    end
    if enc then
      remembered[#remembered + 1] = { enc, id }
      while #remembered > MAX_REMEMBERED do
        table.remove(remembered, 1)
      end
    end
  end
  request(true)
end

local function wentAway()
  if not LootRolls.enabled() then
    return
  end
  request(true)
end
handlers.CANCEL_LOOT_ROLL = wentAway
handlers.LOOT_ROLLS_COMPLETE = wentAway

-- Nach dem Kampf: Was im Kampf geheim war, wird jetzt neu gelesen
handlers.PLAYER_REGEN_ENABLED = wentAway

local function start()
  if type(CreateFrame) ~= "function" then
    return
  end
  local ok, frame = pcall(CreateFrame, "Frame")
  if not ok or type(frame) ~= "table" then
    return
  end
  LootRolls.frame = frame
  frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then
      ns.safe("lootrolls:" .. event, handler, ...)
    end
  end)
  local status = (ns.Snapshot and ns.Snapshot.eventStatus) or {}
  local list = {}
  for event in pairs(handlers) do
    list[#list + 1] = event
  end
  table.sort(list)
  for _, event in ipairs(list) do
    local registered = pcall(frame.RegisterEvent, frame, event) and true or false
    if status[event] == nil or registered then
      status[event] = registered
    end
  end
end

start()

---------------------------------------------------------------------------
-- Befehl und Diagnose
---------------------------------------------------------------------------

-- /goalhub wurf: ob der Zähler an ist und die letzten Würfe dieser Sitzung (aus dem Speicher, liest nichts vom Spiel)
function LootRolls.command()
  ns.print(LootRolls.enabled() and L.lootCmdOn or L.lootCmdOff)
  if #history == 0 then
    ns.print(L.lootCmdNone)
    return
  end
  for i = #history, 1, -1 do
    local entry = history[i]
    local needText = #entry.need > 0 and names(entry.need, false, MAX_NAMES) or L.lootNobody
    local greedText = #entry.greed > 0 and names(entry.greed, false, MAX_NAMES) or L.lootNobody
    ns.print(string.format(L.lootCmdLine, entry.link or "?", #entry.need, needText, #entry.greed, greedText))
  end
end

-- Für die Diagnose: eine Zeile und ob die Schnittstelle da ist
function LootRolls.summary()
  local api = Compat.has("C_LootHistory.GetAllEncounterInfos") or Compat.has("C_LootHistory.GetSortedInfoForDrop")
  local buttons, hooks = false, false
  for _, u in pairs(ui) do
    if u.needButton and u.greedButton then
      buttons = true
    end
  end
  for _, info in pairs(hooked) do
    if info.ok then
      hooks = true
    end
  end
  local text = string.format("enabled=%s api=%s frames=%d open=%d buttons=%s hooks=%s mapped=%d ambiguous=%d secret=%s",
    tostring(LootRolls.enabled()), api and "yes" or "no", stats.frames, stats.open, buttons and "yes" or "no", hooks and "yes" or "no",
    stats.mapped, stats.ambiguous, secretEver and "yes" or "no")
  return text, api
end
