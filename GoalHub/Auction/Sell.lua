local ADDON, ns = ...

-- Schnell verkaufen (0.32.0): die Logik, ohne Oberfläche (das Fenster ist Auction/SellWindow.lua). Am offenen Auktionshaus baut GoalHub aus deinen Taschen eine fertige
-- Verkaufsliste. Ein Klick (oder die Taste "Nächsten Posten einstellen") stellt GENAU EINEN Posten ein und geht zum nächsten.
--
-- Regeln:
--   * Eigener Code. Gebaut nur mit der öffentlichen Schnittstelle des Spiels (C_AuctionHouse, ItemLocation; Warcraft Wiki); andere Addons werden nicht angesehen.
--   * Eingestellt wird NUR im Klick oder Tastendruck (Sell.post läuft synchron, nie in einem Zeitgeber). Ohne Klick passiert nichts (Act.clicking).
--   * Suchen darf GoalHub von selbst (Anfrage nach dem Preis, gedrosselt), Einstellen nie. Kaufen und Bieten gibt es nicht.
--   * Im Kampf liest GoalHub nichts: Anfragen werden fallen gelassen, das Fenster schließt.
--   * Nie mit einem alten Preis (höchstens 60 Sekunden), nie unter dem Verkaufsschutz, nie zweimal durch einen Doppelklick.
--   * Alles, was am Spiel hängt, geht über Compat (Annahme, im Spiel prüfen: Namen, Rückgaben und Ereignisse, siehe Compat.lua).
--
-- Einstellungen (kontoweit, ns.db.settings.sell, nur Abweichungen von der Vorgabe): groups (Gruppen an oder aus), margin, earlierPct, minTotal, duration, undercut,
-- items (Ausnahmen je Gegenstand: mode "always" oder "never", min = eigener Mindestpreis je Stück). Beschädigte Werte fallen auf die Vorgabe zurück, nie ein Fehler.

local Compat = ns.Compat
local L = ns.L
local Prices = ns.Prices
local Act = ns.Act
local Scan = ns.Scan
local Treasures = ns.Treasures

local Sell = { skipped = {}, dropped = {}, listeners = {}, stats = { posted = 0, qty = 0, gross = 0 }, diag = {}, eventStatus = {} }
ns.Sell = Sell

Sell.GROUPS = { "cloth", "herb", "ore", "leather", "trade", "recipe", "green", "blue", "epic", "consumable", "other" }
-- Die Textschlüssel (ausgeschrieben, damit die Übersetzungsprüfung sie als benutzt erkennt)
Sell.GROUP_KEYS = { cloth = "sellGroupCloth", herb = "sellGroupHerb", ore = "sellGroupOre", leather = "sellGroupLeather", trade = "sellGroupTrade",
  recipe = "sellGroupRecipe", green = "sellGroupGreen", blue = "sellGroupBlue", epic = "sellGroupEpic", consumable = "sellGroupConsumable", other = "sellGroupOther" }
Sell.MODE_KEYS = { group = "sellModeGroup", always = "sellModeAlways", never = "sellModeNever" }
Sell.DURATION_KEYS = { "sellDur1", "sellDur2", "sellDur3" }
local GROUP_DEFAULT = { cloth = true, herb = true, ore = true, leather = true, trade = true, recipe = true, green = true }
Sell.DEFAULTS = { margin = 20, earlierPct = 70, minTotal = 1000, duration = 2, undercut = "below" }
Sell.ANSWER_TIMEOUT = 8 -- Sekunden bis "keine Antwort"
Sell.MAX_AGE = 60 -- Sekunden, die ein Preis gilt
Sell.POST_TIMEOUT = 8 -- Sekunden bis "keine Bestätigung"
Sell.DROP_SECONDS = 600 -- so lange bleibt ein beim Prüfen ausgeschlossener Posten in "Nicht dabei"

local QUEST_CLASS = 12

local function now()
  if type(GetTime) == "function" then
    local ok, t = pcall(GetTime)
    if ok and type(t) == "number" then
      return t
    end
  end
  return 0
end

local function number(v)
  if Compat.isSecret(v) then
    return nil
  end
  if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
    return v
  end
  return nil
end

local function clampInt(value, lo, hi, default)
  local n = number(value)
  if not n then
    return default
  end
  n = math.floor(n)
  if n < lo then
    return lo
  end
  if n > hi then
    return hi
  end
  return n
end

---------------------------------------------------------------------------
-- Einstellungen
---------------------------------------------------------------------------

local function savedSell()
  local set = ns.db and ns.db.settings
  local saved = type(set) == "table" and set.sell or nil
  if type(saved) == "table" then
    return saved
  end
  return nil
end

-- Die gültigen Einstellungen (lesend, mit Vorgaben; schreibt nie in die Datenbank)
function Sell.config()
  local saved = savedSell() or {}
  local d = Sell.DEFAULTS
  local cfg = { groups = {}, items = {} }
  local sg = type(saved.groups) == "table" and saved.groups or {}
  for _, group in ipairs(Sell.GROUPS) do
    local v = sg[group]
    if type(v) ~= "boolean" then
      v = GROUP_DEFAULT[group] == true
    end
    cfg.groups[group] = v
  end
  cfg.margin = clampInt(saved.margin, 0, 200, d.margin)
  cfg.earlierPct = clampInt(saved.earlierPct, 0, 100, d.earlierPct)
  cfg.minTotal = clampInt(saved.minTotal, 0, 100000000, d.minTotal)
  cfg.duration = clampInt(saved.duration, 1, 3, d.duration)
  cfg.undercut = saved.undercut == "equal" and "equal" or "below"
  if type(saved.items) == "table" then
    for key, rule in pairs(saved.items) do
      local id = number(key)
      if id and id >= 1 and id == math.floor(id) and type(rule) == "table" then
        local mode = (rule.mode == "always" or rule.mode == "never") and rule.mode or "group"
        local min = clampInt(rule.min, 1, 100000000, nil)
        if mode ~= "group" or min then
          cfg.items[id] = { mode = mode, min = min }
        end
      end
    end
  end
  return cfg
end

local function writable()
  if ns.dbReadOnly or type(ns.db) ~= "table" or type(ns.db.settings) ~= "table" then
    return nil
  end
  if type(ns.db.settings.sell) ~= "table" then
    ns.db.settings.sell = {}
  end
  return ns.db.settings.sell
end

local dirty

-- operations: Gruppenname oder numerische Item-ID. Fehlende Felder erben einzeln.
local function validField(key, v)
  if key == "strategy" then
    return v == "below" or v == "equal" or v == "normal"
  end
  if not number(v) or math.floor(v) ~= v then return false end
  if key == "duration" then return v >= 1 and v <= 3 end
  return (key == "keep" or key == "limit") and v >= 0 and v <= 999999
end

function Sell.operation(scope)
  local ops = (savedSell() or {}).operations
  local row = type(ops) == "table" and ops[scope]
  local result = {}
  if type(row) == "table" then
    for key, value in pairs(row) do
      if validField(key, value) then result[key] = value end
    end
  end
  return result
end

function Sell.resolveOperation(group, id, cfg)
  cfg = cfg or Sell.config()
  local result = { keep = 0, limit = 0, duration = cfg.duration, strategy = cfg.undercut }
  for _, scope in ipairs({ group or "other", id }) do
    for key, value in pairs(Sell.operation(scope)) do result[key] = value end
  end
  return result
end

function Sell.setOperation(scope, key, value)
  if ns.inCombat() then return false, "combat" end
  local item = number(scope) and scope >= 1 and scope == math.floor(scope)
  local known = key == "strategy" or key == "keep" or key == "limit" or key == "duration"
  if not (item or Sell.GROUP_KEYS[scope]) or not known or (value ~= nil and not validField(key, value)) then
    return false, "value"
  end
  local saved = writable()
  if not saved then return false, "readonly" end
  if type(saved.operations) ~= "table" then saved.operations = {} end
  local row = Sell.operation(scope)
  row[key] = value
  saved.operations[scope] = next(row) and row or nil
  Sell.dropped = {}
  if Sell.st.phase ~= "confirm" and Sell.st.phase ~= "posting" then
    Sell.st.inputPrice, Sell.st.inputQty = nil, nil
  end
  dirty()
  return true
end

-- Eine Einstellung ändern: key = margin, earlierPct, minTotal, duration oder undercut. Liefert true, sonst false und einen Grund ("readonly" oder "value").
function Sell.set(key, value)
  local saved = writable()
  if not saved then
    return false, "readonly"
  end
  local d = Sell.DEFAULTS
  if key == "margin" then
    saved.margin = clampInt(value, 0, 200, d.margin)
  elseif key == "earlierPct" then
    saved.earlierPct = clampInt(value, 0, 100, d.earlierPct)
  elseif key == "minTotal" then
    saved.minTotal = clampInt(value, 0, 100000000, d.minTotal)
  elseif key == "duration" then
    saved.duration = clampInt(value, 1, 3, d.duration)
  elseif key == "undercut" then
    saved.undercut = value == "equal" and "equal" or "below"
  else
    return false, "value"
  end
  Sell.dropped = {}
  dirty()
  return true
end

function Sell.setGroup(group, on)
  local valid = false
  for _, g in ipairs(Sell.GROUPS) do
    valid = valid or g == group
  end
  if not valid then
    return false, "value"
  end
  local saved = writable()
  if not saved then
    return false, "readonly"
  end
  if type(saved.groups) ~= "table" then
    saved.groups = {}
  end
  saved.groups[group] = on and true or false
  Sell.dropped = {}
  dirty()
  return true
end

-- Die Ausnahme eines Gegenstands: mode "group" (nach Gruppe), "always" oder "never"; min = eigener Mindestpreis je Stück in Kupfer (nil oder 0 = keiner).
-- "Nach Gruppe" ohne Mindestpreis entfernt den Eintrag.
function Sell.setItem(id, mode, min)
  id = number(id)
  if not id or id < 1 then
    return false, "value"
  end
  local saved = writable()
  if not saved then
    return false, "readonly"
  end
  if type(saved.items) ~= "table" then
    saved.items = {}
  end
  min = number(min) and number(min) >= 1 and clampInt(min, 1, 100000000, nil) or nil
  mode = (mode == "always" or mode == "never") and mode or "group"
  if mode == "group" and not min then
    saved.items[id] = nil
  else
    saved.items[id] = { mode = mode, min = min }
  end
  for ks, drop in pairs(Sell.dropped) do
    if drop.id == id then
      Sell.dropped[ks] = nil
    end
  end
  dirty()
  return true
end

-- Nur den Mindestpreis ändern, die Art der Ausnahme bleibt
function Sell.setMin(id, min)
  local rule = Sell.config().items[number(id) or 0]
  return Sell.setItem(id, rule and rule.mode or "group", min)
end

-- Die Art der Ausnahme weiterschalten: nach Gruppe, immer, nie
function Sell.cycleItem(id)
  local rule = Sell.config().items[number(id) or 0]
  local mode = rule and rule.mode or "group"
  local nextMode = (mode == "group") and "always" or (mode == "always" and "never" or "group")
  return Sell.setItem(id, nextMode, rule and rule.min or nil)
end

---------------------------------------------------------------------------
-- Geld
---------------------------------------------------------------------------

-- Nimmt das Spiel Kupferbeträge an? Sonst immer ganzes Silber (es lehnt Kupfer still ab).
function Sell.unit()
  return Compat.ah.supportsCopper() and 1 or 100
end

-- Ein Preis in einer Form, die das Spiel annimmt: abgerundet auf die kleinste Einheit, mindestens eine Einheit
function Sell.normalize(price)
  local unit = Sell.unit()
  price = math.floor(number(price) or 0)
  if unit > 1 then
    price = math.floor(price / unit) * unit
  end
  if price < unit then
    price = unit
  end
  return price
end

local function feePct()
  return math.floor((Prices.FEE or 0.95) * 100 + 0.5)
end

---------------------------------------------------------------------------
-- Gruppen
---------------------------------------------------------------------------

-- Zu welcher Gruppe gehört ein Gegenstand? nil: gar nicht (graue Gegenstände). Annahme, im Spiel prüfen: classID 7 = Handwerkswaren (Unterklassen 5 Stoff,
-- 6 Leder, 7 Metall und Stein, 9 Kräuter), 9 = Rezepte, 2 und 4 = Waffen und Rüstung, 0 = Verbrauchsgüter.
function Sell.groupOf(details)
  if type(details) ~= "table" or details.quality == 0 then
    return nil
  end
  local class, sub = details.classID, details.subclassID
  if class == 7 then
    if sub == 5 then
      return "cloth"
    elseif sub == 9 then
      return "herb"
    elseif sub == 7 then
      return "ore"
    elseif sub == 6 then
      return "leather"
    end
    return "trade" -- jede andere oder fehlende Unterklasse: sonstige Handwerkswaren
  elseif class == 9 then
    return "recipe"
  elseif class == 2 or class == 4 then
    if details.quality == 2 then
      return "green"
    elseif details.quality == 3 then
      return "blue"
    elseif type(details.quality) == "number" and details.quality >= 4 then
      return "epic"
    end
    return "other"
  elseif class == 0 then
    return "consumable"
  end
  return "other"
end

---------------------------------------------------------------------------
-- Verkaufsschutz
---------------------------------------------------------------------------

-- Prüft einen Preis. Liefert nil (in Ordnung) oder den Grund und einen Bezugswert: "min" (unter deinem Mindestpreis), "vendor" (das Auktionshaus bringt nach Abzug
-- nicht genug mehr als der Händler), "earlier" (unter dem üblichen Preis aus früheren eigenen Scans, Bezug: dieser Preis), "lot" (der ganze Posten bringt nach
-- Abzug zu wenig, Bezug: der Erlös), "noprice". Die erste Regel, die zutrifft, gilt. Alles in ganzen Kupfer gerechnet (kein Fließkomma an den Grenzen).
function Sell.protect(id, vendor, minPrice, price, qty, cfg)
  cfg = cfg or Sell.config()
  price = number(price)
  if not price or price < 1 then
    return "noprice"
  end
  qty = math.max(1, math.floor(number(qty) or 1))
  if minPrice and minPrice > 0 and price < minPrice then
    return "min", minPrice
  end
  local fee = feePct()
  vendor = number(vendor) or 0
  if vendor > 0 and price * fee < vendor * (100 + cfg.margin) then
    return "vendor", vendor
  end
  if cfg.earlierPct > 0 then
    local mean = Prices.earlierMean(id) -- nur mit genug früheren Scan-Tagen (mindestens zwei Einträge), sonst nil
    if mean and mean > 0 and price * 100 < mean * cfg.earlierPct then
      return "earlier", mean
    end
  end
  if cfg.minTotal > 0 then
    local net = math.floor(price * qty * fee / 100)
    if price * qty * fee < cfg.minTotal * 100 then
      return "lot", net
    end
  end
  return nil
end

---------------------------------------------------------------------------
-- Die Liste aus den Taschen
---------------------------------------------------------------------------

local function keyString(key)
  return string.format("%d:%d:%d:%d", key.itemID or 0, key.itemLevel or 0, key.itemSuffix or 0, key.battlePetSpeciesID or 0)
end
Sell.keyString = keyString

-- Ohne ItemKey des Spiels: die Variante aus dem Link (Zusatz "des Bären"); Annahme, im Spiel prüfen: item:ID:Verzauberung:Edelstein 1-4:Zusatz
local function fallbackKey(info)
  local suffix = type(info.link) == "string" and string.match(info.link, "item:%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:(%-?%d*)") or nil
  return { itemID = info.id, itemLevel = 0, itemSuffix = tonumber(suffix) or 0, battlePetSpeciesID = 0, raw = { itemID = info.id, itemLevel = 0, itemSuffix = tonumber(suffix) or 0, battlePetSpeciesID = 0 }, fallback = true }
end

local function slotKey(bag, slot, info)
  local loc = Compat.ah.itemLocation(bag, slot)
  local key = loc and Compat.ah.itemKeyOf(loc) or nil
  return (key and key.itemID == info.id) and key or fallbackKey(info), loc
end

local function liveTotal(ks)
  local total = 0
  for _, bag in ipairs(Compat.playerBags()) do
    local slots = Compat.numSlots(bag) or 0
    for slot = 1, slots do
      local info = Compat.itemInfo(bag, slot)
      if info and info.bound == false then
        local key = slotKey(bag, slot, info)
        if keyString(key) == ks then
          total = total + (info.count or 1)
        end
      end
    end
  end
  return total
end

local function reasonEntry(entry, reason, ref, extra)
  entry.reason, entry.ref, entry.extra = reason, ref, extra
  return entry
end

-- Baut die Liste neu: { items = {...}, excluded = {...}, total, count, noScan, pending, combat }
-- Ein Eintrag: { id, ks, key, name, link, icon, quality, vendor, group, count, slots, price, net, minPrice, mode } (ausgeschlossen: reason, ref, extra).
local function build()
  local result = { items = {}, excluded = {}, total = 0, count = 0 }
  if ns.inCombat() then
    result.combat = true
    return result
  end
  if not Prices.hasFreshScan() then
    result.noScan = true
    return result
  end
  local cfg = Sell.config()
  local shared, ctx = Treasures.shared()
  local myKey = ns.charKey()
  local ignored = (ns.db and ns.db.ignored) or {}
  local entries, order = {}, {}
  for _, bag in ipairs(Compat.playerBags()) do
    for slot = 1, (Compat.numSlots(bag) or 0) do
      local info = Compat.itemInfo(bag, slot)
      -- Nie dabei und nie aufgelistet: gebundene oder nicht sicher ungebundene, Quest-Gegenstände, Gegenstände, die eine Quest starten, graue
      if info and info.bound == false then
        local quest = Compat.questInfo(bag, slot)
        if not (quest and (quest.isQuestItem or (quest.questID and quest.questID > 0))) then
          local details = Compat.itemDetails(info.id)
          if not details then
            result.pending = true
          elseif details.classID ~= QUEST_CLASS and details.bindType ~= 4 and details.bindType ~= 1 and details.quality ~= 0 then
            local key, loc = slotKey(bag, slot, info)
            local ks = keyString(key)
            local entry = entries[ks]
            if not entry then
              entry = { id = info.id, ks = ks, key = key, name = details.name, link = info.link or details.link, icon = details.texture, quality = details.quality,
                vendor = details.sellPrice or 0, group = Sell.groupOf(details), count = 0, slots = {}, lockedSlots = 0, details = details }
              entries[ks] = entry
              order[#order + 1] = ks
            end
            if info.locked == true then
              entry.lockedSlots = entry.lockedSlots + 1
            else
              entry.count = entry.count + (info.count or 1)
              entry.slots[#entry.slots + 1] = { bag = bag, slot = slot, count = info.count or 1 }
            end
          end
        end
      end
    end
  end
  table.sort(order)
  -- nach einem Einstellen, bevor die Taschen nachgezogen haben: der Posten zählt schon als weg
  local virtual = Sell.st and Sell.st.virtual
  local reserveLeft = {}
  for _, ks in ipairs(order) do
    local entry = entries[ks]
    if virtual and virtual[ks] then
      entry.count = math.max(0, entry.count - virtual[ks])
    end
    local op = Sell.resolveOperation(entry.group, entry.id, cfg)
    entry.operation = op
    local rule = cfg.items[entry.id]
    entry.mode, entry.minPrice = rule and rule.mode or "group", rule and rule.min or nil
    local price = Prices.get(entry.id)
    price = price and price.fresh and price.price or nil
    entry.price = price
    local drop = Sell.dropped[ks]
    if drop and now() - drop.at > Sell.DROP_SECONDS then
      Sell.dropped[ks] = nil
      drop = nil
    end
    local reason, ref, extra
    if Sell.skipped[ks] then
      reason = "skipped"
    elseif entry.count <= 0 then
      reason = entry.lockedSlots > 0 and "locked" or "gone"
    elseif shared and shared.keep and shared.keep[entry.id] then
      reason = "keep"
    elseif shared and shared.upgradeFinds and shared.upgradeFinds[entry.id] == myKey and not ignored["gearUpgrade:" .. tostring(entry.id)] then
      reason = "upgrade"
    elseif entry.mode == "never" then
      reason = "never"
    elseif entry.mode ~= "always" and not cfg.groups[entry.group or "other"] then
      reason, extra = "group", entry.group
    else
      -- nur der Überschuss über dem, was ein Vorrat oder ein Ziel braucht
      if reserveLeft[entry.id] == nil then
        reserveLeft[entry.id] = (ctx and ctx.shared and ctx.shared.reserveFor) and (number(ctx.shared.reserveFor(entry.id)) or 0) or 0
        reserveLeft[entry.id] = math.max(reserveLeft[entry.id], op.keep)
      end
      -- Die größere Reserve gilt einmal für alle Stapel derselben ID.
      local take = math.min(reserveLeft[entry.id], entry.count)
      reserveLeft[entry.id] = reserveLeft[entry.id] - take
      entry.reserved = take
      entry.count = entry.count - take
      if op.limit > 0 then entry.count = math.min(entry.count, op.limit) end
      if entry.count <= 0 then
        reason = "reserve"
      elseif not price then
        reason = "noprice"
      else
        reason, ref = Sell.protect(entry.id, entry.vendor, entry.minPrice, price, entry.count, cfg)
        if reason then
          extra = price
        end
      end
    end
    if reason == "gone" then
      -- nichts mehr da (gerade eingestellt): kein Eintrag
    elseif not reason and drop then
      reasonEntry(entry, "live", drop.ref, { reason = drop.reason, price = drop.price })
      result.excluded[#result.excluded + 1] = entry
    elseif reason then
      reasonEntry(entry, reason, ref, extra)
      result.excluded[#result.excluded + 1] = entry
    else
      entry.net = math.floor(entry.price * entry.count * (Prices.FEE or 0.95))
      result.items[#result.items + 1] = entry
      result.total = result.total + entry.net
    end
  end
  table.sort(result.items, function(a, b)
    if a.net ~= b.net then
      return a.net > b.net
    end
    if a.name ~= b.name then
      return tostring(a.name) < tostring(b.name)
    end
    return a.ks < b.ks
  end)
  table.sort(result.excluded, function(a, b)
    if a.name ~= b.name then
      return tostring(a.name) < tostring(b.name)
    end
    return a.ks < b.ks
  end)
  result.count = #result.items
  return result
end

-- Die Liste (zwischengemerkt, bis sich etwas ändert). Im Kampf liest sie nichts und liefert eine leere Liste.
function Sell.list()
  if ns.inCombat() then
    return { items = {}, excluded = {}, total = 0, count = 0, combat = true }
  end
  if not Sell.cache then
    local ok, result = ns.safe("sell:build", build)
    Sell.cache = (ok and type(result) == "table") and result or { items = {}, excluded = {}, total = 0, count = 0 }
  end
  return Sell.cache
end

function Sell.count()
  return Sell.list().count
end

local function notify()
  for _, fn in ipairs(Sell.listeners) do
    ns.safe("sell:listener", fn)
  end
  if Scan.refreshDock then
    Scan.refreshDock()
  end
end

function Sell.addListener(fn)
  if type(fn) == "function" then
    Sell.listeners[#Sell.listeners + 1] = fn
  end
end

-- Die Liste ist veraltet (Taschen, Preise, Einstellungen): neu rechnen und die Hörer (Fenster, Feld am Auktionshaus) informieren, gebündelt
dirty = function()
  Sell.cache = nil
  if Sell.st.active or Scan.open then -- ohne Fenster und ohne offenes Auktionshaus rechnet niemand: die Liste wird beim nächsten Bedarf neu gebaut
    Sell.sync()
    ns.schedule("sellNotify", 0.2, notify)
  end
end
Sell.invalidate = dirty

---------------------------------------------------------------------------
-- Zustand des Ablaufs
---------------------------------------------------------------------------

-- phase: idle (nichts offen), searching (Anfrage läuft), ready (Preis da), stale (keine oder unlesbare Antwort), posting (eingestellt, wartet auf das Ereignis),
-- confirm (das Spiel will eine Bestätigung), after (eingestellt, Taschen ziehen nach), unsure (keine Bestätigung, unklar), error (das Spiel hat abgelehnt)
Sell.st = { phase = "idle", serial = 0 }
local st = Sell.st

-- Arbeitet Schnell verkaufen gerade (wartet auf eine Antwort oder stellt ein)? Dann startet kein Scan.
function Sell.busy()
  local phase = st.phase
  return phase == "searching" or phase == "posting" or phase == "confirm" or phase == "after"
end

function Sell.setActive(on)
  st.active = on and true or false
  if not st.active then
    Sell.abortSearch()
  end
end

-- Alles Offene zurücknehmen (Kampf, Auktionshaus zu): Anfragen werden fallen gelassen, ein schon abgeschicktes Einstellen lässt sich nicht zurücknehmen
function Sell.abortSearch()
  local phase = st.phase
  if phase == "searching" or phase == "ready" or phase == "stale" or phase == "confirm" or phase == "error" or phase == "unsure" then
    st.phase, st.search, st.live, st.posting = "idle", nil, nil, nil
    st.inputPrice, st.inputQty, st.blocked = nil, nil, nil
  end
end

-- Der Posten, um den es gerade geht (Eintrag der Liste) oder nil
function Sell.current()
  local list = Sell.list()
  if st.ks then
    for _, entry in ipairs(list.items) do
      if entry.ks == st.ks then
        return entry
      end
    end
  end
  return list.items[1]
end

local function resetLive()
  st.search, st.live, st.posting = nil, nil, nil
  st.inputPrice, st.inputQty, st.blocked, st.message = nil, nil, nil, nil
  st.phase = "idle"
end

-- Sorgt dafür, dass der Posten gültig ist: fehlt er in der Liste, kommt der erste dran (und wird abgefragt). Nie während eines Einstellens.
function Sell.sync()
  -- Auch bei einer offenen Rückfrage muss ein verschwundener Posten die Bestätigung verwerfen.
  if st.phase == "posting" or st.phase == "after" then
    return
  end
  local entry = Sell.current()
  local ks = entry and entry.ks or nil
  if ks ~= st.ks then
    st.ks = ks
    resetLive()
    if ks and st.active then
      ns.schedule("sellQuery", 0.05, function()
        if st.phase == "idle" then
          Sell.query()
        end
      end)
    end
  end
end

-- Einen Posten zum aktuellen machen (Klick auf eine Zeile)
function Sell.select(ks)
  if st.phase == "posting" or st.phase == "confirm" or st.phase == "after" then
    return false, "busy"
  end
  for _, entry in ipairs(Sell.list().items) do
    if entry.ks == ks then
      if st.ks ~= ks then
        st.ks = ks
        resetLive()
        if st.active then
          Sell.query()
        end
        ns.schedule("sellNotify", 0.05, notify)
      end
      return true
    end
  end
  return false, "gone"
end

-- Für diese Sitzung überspringen
function Sell.skip(ks)
  if ks then
    Sell.skipped[ks] = true
    if st.ks == ks and st.phase ~= "posting" and st.phase ~= "confirm" and st.phase ~= "after" then
      st.ks = nil
    end
    dirty()
  end
end

function Sell.unskipAll()
  Sell.skipped = {}
  dirty()
end

-- Der Posten fällt beim Prüfen mit dem Preis von jetzt unter den Verkaufsschutz: er kommt in "Nicht dabei", GoalHub geht zum nächsten
local function dropLive(entry, reason, ref, price)
  Sell.dropped[entry.ks] = { id = entry.id, reason = reason, ref = ref, price = price, at = now() }
  Sell.diag.lastDrop = { id = entry.id, reason = reason, price = price }
  st.ks = nil
  dirty()
end

---------------------------------------------------------------------------
-- Preis vorschlagen
---------------------------------------------------------------------------

-- offers: aufsteigend nach Preis, je { qty, price, own }; total: Gesamtmenge (oder nil). Liefert Preis und eine Notiz (nil, "own", "equal", "none").
-- Regel: die Lockangebot-Regel des Scans (Scan.baitPrice) bestimmt das entscheidende Angebot; dann knapp darunter (kleinste Geldeinheit) oder, wenn es dein eigenes
-- ist oder "Gleicher Preis" gilt, derselbe Preis. Ohne Angebot: der Preis aus dem Scan oder der übliche Preis.
function Sell.suggest(entry, offers, total, cfg)
  cfg = cfg or Sell.config()
  local unit = Sell.unit()
  local function floorUnit(price)
    if unit > 1 then
      price = math.floor(price / unit) * unit
    end
    return math.max(unit, price)
  end
  local strategy = Sell.resolveOperation(entry.group, entry.id, cfg).strategy
  if strategy == "normal" then
    return entry.price and floorUnit(entry.price), "normal"
  end
  local base = Scan.baitPrice(offers, total)
  if base then
    local own = false
    for i = 1, math.min(#offers, 3) do
      if offers[i].price == base then
        own = offers[i].own == true
        break
      end
    end
    if own then
      return floorUnit(base), "own"
    end
    if strategy == "equal" then
      return floorUnit(base), "equal"
    end
    if unit > 1 then
      return math.max(unit, math.floor((base - 1) / unit) * unit), nil
    end
    return math.max(unit, base - 1), nil
  end
  local scan = Prices.get(entry.id)
  local fallback = (scan and scan.price) or Prices.earlierMean(entry.id) or entry.price
  if fallback then
    return floorUnit(fallback), "none"
  end
  return nil, "none"
end

---------------------------------------------------------------------------
-- Anfragen
---------------------------------------------------------------------------

function Sell.canQuery()
  if not Compat.ah.sellAvailable() then
    return false, "sellNoApi"
  end
  if not Scan.open then
    return false, "sellNeedAH"
  end
  if ns.inCombat() then
    return false, "restsInCombat"
  end
  if Scan.isRunning() then
    return false, "sellScanRunning"
  end
  return true
end

local function sendNow()
  local search = st.search
  if not search or st.phase ~= "searching" then
    return
  end
  if not Compat.ah.throttleReady() then
    search.pending = true
    return
  end
  local sent = Compat.ah.sendSearch(search.kind, search.key, search.gear)
  Sell.diag.lastSearch = { id = search.id, kind = search.kind, sent = sent, at = now(), key = search.ks }
  if not sent then
    st.phase, st.message = "stale", "sellSearchFailed"
    return
  end
  search.pending = nil
  search.sentAt = now()
end

-- Beobachter: wartet auf Antworten (Suche, Bestätigung, Taschen), jede Sekunde, solange etwas offen ist. Stellt nie ein.
local watch
local watchBusy = false
local function arm()
  if watchBusy then
    return
  end
  watchBusy = true -- ohne Zeitgeber führt ns.schedule sofort aus: der Merker verhindert die Endlosschleife
  ns.schedule("sellWatch", 1, watch)
  watchBusy = false
end

watch = function()
  if ns.inCombat() then
    return
  end
  local t = now()
  if st.phase == "searching" then
    local search = st.search
    if search and search.pending and Compat.ah.throttleReady() then
      sendNow()
    end
    local since = search and (search.sentAt or search.startedAt)
    if st.phase == "searching" and since and t - since > Sell.ANSWER_TIMEOUT then
      st.phase, st.message = "stale", search.pending and "sellSearchFailed" or "sellNoAnswer"
      Sell.diag.lastResult = search.pending and "throttled" or "timeout"
      ns.schedule("sellNotify", 0, notify)
    end
  elseif st.phase == "posting" then
    if st.posting and t - st.posting.at > Sell.POST_TIMEOUT then
      Sell.postTimeout()
    end
  elseif st.phase == "after" then
    if st.afterAt and t - st.afterAt > 2 then
      Sell.advance()
    end
  end
  if st.phase == "searching" or st.phase == "posting" or st.phase == "after" then
    arm()
  end
end

-- Fragt den Preis des aktuellen Postens ab. Läuft von selbst (nur eine Anfrage, gedrosselt) oder auf "Nochmal prüfen".
function Sell.query()
  local entry = Sell.current()
  if not entry then
    resetLive()
    return false, "sellNoItem"
  end
  if st.phase == "posting" or st.phase == "after" then
    return false, "sellPosting"
  end
  st.ks = entry.ks
  local ok, why = Sell.canQuery()
  if not ok then
    st.phase, st.search, st.live, st.posting = "idle", nil, nil, nil
    return false, why
  end
  st.posting = nil -- eine offene Rückfrage des Spiels ("Trotzdem einstellen") verfällt mit dem neuen Preis
  local slot = entry.slots[1]
  local loc = slot and Compat.ah.itemLocation(slot.bag, slot.slot)
  if not loc then
    st.phase, st.message, st.search, st.live = "stale", "sellNoLocation", nil, nil
    return false, "sellNoLocation"
  end
  if Compat.ah.sellValid(loc) == false then
    dropLive(entry, "invalid", nil, nil)
    return false, "sellInvalid"
  end
  local status = Compat.ah.commodityStatus(loc)
  local kind = status == 2 and "commodity" or (status == 1 and "item" or nil)
  if not kind then
    st.phase, st.message, st.search, st.live = "stale", "sellKindUnknown", nil, nil
    return false, "sellKindUnknown"
  end
  st.serial = st.serial + 1
  st.live, st.message = nil, nil
  local own = Compat.ah.itemKeyOf(loc)
  local gear = kind == "item" and entry.details ~= nil and (entry.details.classID == 2 or entry.details.classID == 4)
  -- Für Ausrüstung müssen Tasche, Anfrage und spätere Antwort exakt dieselbe Variante meinen.
  if gear and (not own or not own.variantKnown) then
    st.phase, st.message, st.search = "stale", "sellVariantUnknown", nil
    return false, st.message
  end
  if own and (own.itemID ~= entry.id or (gear and not Compat.ah.sameKey(own, entry.key))) then
    st.phase, st.message, st.search = "stale", "sellMoved", nil
    dirty()
    return false, "sellMoved"
  end
  st.search = { id = entry.id, ks = entry.ks, kind = kind, key = own or entry.key, gear = gear, serial = st.serial, startedAt = now() }
  st.phase = "searching"
  sendNow()
  arm()
  ns.schedule("sellNotify", 0, notify)
  return true
end

---------------------------------------------------------------------------
-- Antworten
---------------------------------------------------------------------------

local function sortedOffers(offers)
  local out = {}
  for i, offer in ipairs(offers) do
    out[i] = { qty = offer.qty, price = offer.price, own = offer.own, index = i }
  end
  table.sort(out, function(a, b)
    if a.price ~= b.price then
      return a.price < b.price
    end
    return a.index < b.index
  end)
  return out
end

local function onOffers(entry, offers, total)
  local cfg = Sell.config()
  offers = sortedOffers(offers)
  local price, note = Sell.suggest(entry, offers, total, cfg)
  st.live = { at = now(), price = price, note = note, cheapest = offers[1] and offers[1].price or nil, offers = #offers, rows = offers, total = total }
  st.message = nil
  if not price then
    Sell.dropped[entry.ks] = nil
    st.phase, st.message = "stale", "sellNoPrice"
    return
  end
  -- Der Verkaufsschutz gilt auch für den Preis von jetzt (nicht für einen Preis, den du selbst eingetippt hast)
  local qty = (st.search.kind == "item") and 1 or entry.count
  if not st.inputPrice then
    -- Auch beim Normalpreis einen inzwischen eingebrochenen Markt überspringen.
    local market = Scan.baitPrice(offers, total)
    local checked = market and math.min(price, market) or price
    local reason, ref = Sell.protect(entry.id, entry.vendor, entry.minPrice, checked, qty, cfg)
    if reason then
      Sell.diag.lastResult = "protected:" .. reason
      dropLive(entry, reason, ref, checked)
      return
    end
  end
  st.phase = "ready"
  Sell.diag.lastResult = "ready"
end

-- Die Antwort auf die Suche nach einer Ware (itemID)
function Sell.onCommodityResults(itemID)
  local search = st.search
  if st.phase ~= "searching" or not search or search.pending or search.kind ~= "commodity" or Compat.num(itemID) ~= search.id then
    return -- eine fremde Anfrage (der Spieler sucht selbst) oder keine, auf die wir warten
  end
  local entry = Sell.current()
  if not entry or entry.ks ~= search.ks then
    return
  end
  local offers, total = Compat.ah.commodityOffers(search.id)
  if not offers then
    st.phase, st.message = "stale", "sellUnreadable"
    return
  end
  if not total then
    total = 0
    for _, offer in ipairs(offers) do
      total = total + offer.qty
    end
  end
  onOffers(entry, offers, total)
end

-- Die Antwort auf die Suche nach einem Gegenstand (itemKey)
function Sell.onItemResults(itemKey)
  local search = st.search
  if st.phase ~= "searching" or not search or search.pending or search.kind ~= "item" then
    return
  end
  local got = Compat.ah.cleanKey(itemKey)
  if not got or (search.gear and not got.variantKnown) or not Compat.ah.sameKey(got, search.key) then
    return
  end
  local entry = Sell.current()
  if not entry or entry.ks ~= search.ks then
    return
  end
  local raw = Compat.ah.itemOffers(got, nil, search.gear and search.key or nil)
  if not raw then
    st.phase, st.message = "stale", "sellUnreadable"
    return
  end
  local offers, total = {}, 0
  for _, offer in ipairs(raw) do
    local each = math.ceil(offer.price / math.max(1, offer.qty))
    offers[#offers + 1] = { qty = offer.qty, price = each, own = offer.own }
    total = total + offer.qty
  end
  onOffers(entry, offers, total)
end

---------------------------------------------------------------------------
-- Eingaben und der Plan
---------------------------------------------------------------------------

-- Der Plan für den aktuellen Posten: { entry, kind, price, qty, maxQty, duration, reason, ref, userEdited, note, cheapest, net } oder nil (kein Preis da)
function Sell.plan()
  local entry = Sell.current()
  if not entry or not st.live or not st.search or st.search.ks ~= entry.ks then
    return nil
  end
  local cfg = Sell.config()
  local maxQty = (st.search.kind == "item") and 1 or entry.count
  local qty = math.min(maxQty, math.max(1, math.floor(number(st.inputQty) or maxQty)))
  local suggested, note = st.live.price, st.live.note
  if st.live.rows then
    suggested, note = Sell.suggest(entry, st.live.rows, st.live.total, cfg)
  end
  local price = Sell.normalize(st.inputPrice or suggested)
  local reason, ref = Sell.protect(entry.id, entry.vendor, entry.minPrice, price, qty, cfg)
  return { entry = entry, kind = st.search.kind, price = price, qty = qty, maxQty = maxQty, duration = entry.operation.duration, reason = reason, ref = ref,
    userEdited = st.inputPrice ~= nil, note = note, cheapest = st.live.cheapest, net = math.floor(price * qty * (Prices.FEE or 0.95)), at = st.live.at }
end

local function cancelConfirm()
  if st.phase == "confirm" then
    st.phase, st.posting, st.message = "ready", nil, nil -- andere Werte: die Rückfrage des Spiels gilt nicht mehr
  end
end

function Sell.setInputPrice(copper)
  cancelConfirm()
  if copper == nil then
    st.inputPrice = nil
  else
    st.inputPrice = Sell.normalize(copper)
  end
end

function Sell.setInputQty(qty)
  cancelConfirm()
  st.inputQty = qty and math.max(1, math.floor(number(qty) or 1)) or nil
end

-- Die Einstellgebühr für den Plan oder nil, wenn das Spiel sie nicht nennt
function Sell.deposit(plan)
  plan = plan or Sell.plan()
  if not plan then
    return nil
  end
  local slot = plan.entry.slots[1]
  local loc = slot and Compat.ah.itemLocation(slot.bag, slot.slot)
  if not loc then
    return nil
  end
  return Compat.ah.deposit(plan.kind, loc, plan.entry.id, plan.duration, plan.qty)
end

---------------------------------------------------------------------------
-- Prüfen, ob eingestellt werden darf, und Einstellen
---------------------------------------------------------------------------

-- Was der große Knopf gerade kann: { key = Text-Schlüssel, enabled, action } mit action "post", "confirm", "recheck" oder nil.
-- Der Knopf ist aus und nennt den Grund, solange etwas fehlt.
function Sell.buttonState()
  if ns.inCombat() then return { key = "restsInCombat", enabled = false } end
  if not Compat.ah.sellAvailable() then
    return { key = "sellNoApi", enabled = false }
  end
  if not Scan.open then
    return { key = "sellNeedAH", enabled = false }
  end
  if Scan.isRunning() then
    return { key = "sellScanRunning", enabled = false }
  end
  local entry = Sell.current()
  if not entry then
    return { key = "sellNoItem", enabled = false }
  end
  local phase = st.phase
  if phase == "posting" or phase == "after" then
    return { key = "sellPosting", enabled = false }
  end
  if phase == "idle" or phase == "searching" then
    return { key = "sellWaiting", enabled = false }
  end
  if phase == "stale" or phase == "error" or phase == "unsure" then
    return { key = "sellRecheck", enabled = true, action = "recheck" }
  end
  local plan = Sell.plan()
  if not plan then
    return { key = "sellWaiting", enabled = false }
  end
  if plan.reason then
    return { key = "sellBlocked", enabled = false, reason = plan.reason, ref = plan.ref }
  end
  if now() - (plan.at or 0) > Sell.MAX_AGE then
    return { key = "sellRecheck", enabled = true, action = "recheck", old = true }
  end
  if phase == "confirm" then
    return { key = "sellConfirm", enabled = true, action = "confirm" }
  end
  if not Compat.ah.throttleReady() then
    return { key = "sellThrottle", enabled = false }
  end
  return { key = "sellPost", enabled = true, action = "post" }
end

-- Prüft kurz vor dem Einstellen die Taschen: liefert den Ort (loc) und die Menge, oder nil und einen Grund
local function verifySlots(plan)
  local entry = plan.entry
  local total, first, firstLoc = 0, nil, nil
  for _, slot in ipairs(entry.slots) do
    local info = Compat.itemInfo(slot.bag, slot.slot)
    local quest = info and Compat.questInfo(slot.bag, slot.slot)
    if info and info.id == entry.id and info.bound == false and not info.locked
        and not (quest and (quest.isQuestItem or (quest.questID and quest.questID > 0))) then
      local key, loc = slotKey(slot.bag, slot.slot, info)
      if (not st.search.gear or key.variantKnown) and keyString(key) == entry.ks then
        total = total + (info.count or 1)
        if not first then
          first, firstLoc = slot, loc
        end
      end
    end
  end
  if not first or not firstLoc then
    return nil, "sellMoved"
  end
  if total < plan.qty then
    return nil, "sellQty"
  end
  if Compat.ah.sellValid(firstLoc) == false then
    return nil, "sellInvalid"
  end
  if Compat.ah.commodityStatus(firstLoc) ~= (plan.kind == "commodity" and 2 or 1) then
    return nil, "sellMoved"
  end
  local count = Compat.ah.postCount(firstLoc)
  if count and count < plan.qty then
    return nil, "sellQty"
  end
  return firstLoc, total
end

local function stop(why)
  st.message = why
  Sell.diag.lastRefusal = why
  return false, why
end

-- Stellt EINEN Posten ein. Nur aus einem Klick oder Tastendruck (Act.clicking), synchron: der Aufruf an das Spiel geschieht hier, nie in einem Zeitgeber.
-- Liefert true, oder false und einen Grund (Schlüssel in Locale.lua).
function Sell.post()
  if ns.inCombat() then return false, "restsInCombat" end
  if not Act.clicking then
    Act.refused = Act.refused + 1
    return false, "click"
  end
  if st.phase == "posting" or st.phase == "after" then
    Sell.diag.doubleClicks = (Sell.diag.doubleClicks or 0) + 1
    return false, "sellPosting" -- ein Doppelklick stellt nie zweimal ein
  end
  local state = Sell.buttonState()
  if state.action == "recheck" then
    Sell.query()
    return false, "sellRecheck"
  end
  if not state.enabled then
    if state.key == "sellBlocked" then
      return stop("sellBlocked")
    end
    return stop(state.key)
  end
  local plan = Sell.plan()
  if not plan or plan.reason then
    return stop("sellBlocked")
  end
  -- direkt am Klick: Taschen, Menge, Preis (höchstens 60 Sekunden alt, geprüft im Knopfzustand) und Schutz mit dem Preis, der wirklich eingestellt wird
  local loc, why = verifySlots(plan)
  if not loc then
    resetLive()
    st.ks = nil
    dirty()
    return stop(why)
  end
  -- Auch ohne Taschenereignis alle Ausschlüsse, Reserven und Grenzen neu prüfen.
  local fresh
  for _, candidate in ipairs(build().items) do
    if candidate.ks == plan.entry.ks then fresh = candidate break end
  end
  local p = st.posting
  if not fresh or fresh.count < plan.qty or fresh.operation.duration ~= plan.duration
      or fresh.operation.strategy ~= plan.entry.operation.strategy
      or (fresh.operation.strategy == "normal" and fresh.price ~= plan.entry.price)
      or (st.phase == "confirm" and (not p or p.ks ~= fresh.ks or p.kind ~= plan.kind
          or p.qty ~= plan.qty or p.price ~= plan.price or p.duration ~= plan.duration)) then
    resetLive()
    st.ks = nil
    dirty()
    return stop("sellBlocked")
  end
  plan.entry = fresh
  local price = Sell.normalize(plan.price)
  local reason = Sell.protect(plan.entry.id, plan.entry.vendor, plan.entry.minPrice, price, plan.qty)
  if reason then
    return stop("sellBlocked")
  end
  local before = liveTotal(plan.entry.ks)
  if st.phase == "confirm" and st.posting then
    local p = st.posting
    local ok = Compat.ah.confirmPost(p.kind, loc, p.duration, p.qty, p.price)
    Sell.diag.lastCall = { call = "confirm", ok = ok, price = p.price, qty = p.qty, at = now() }
    if not ok then
      st.phase, st.message = "stale", "sellPostFailed"
      return false, "sellPostFailed"
    end
    st.phase = "posting"
    p.at, p.before = now(), before
    arm()
    return true
  end
  local ok, needsConfirm = Compat.ah.post(plan.kind, loc, plan.duration, plan.qty, price)
  Sell.diag.lastCall = { call = "post", ok = ok, needsConfirm = needsConfirm, price = price, qty = plan.qty, kind = plan.kind, at = now() }
  if not ok then
    st.message = "sellPostFailed"
    return false, "sellPostFailed"
  end
  st.posting = { ks = plan.entry.ks, id = plan.entry.id, name = plan.entry.name, kind = plan.kind, duration = plan.duration, qty = plan.qty, price = price, before = before, at = now() }
  if needsConfirm then
    Sell.diag.seenConfirm = true
    st.phase, st.message = "confirm", "sellNeedsConfirm"
    return true
  end
  st.phase, st.message = "posting", nil
  arm()
  return true
end

-- Das, was der große Knopf und die Taste tun: je nach Zustand einstellen, bestätigen oder noch einmal prüfen. Nur im Klick.
function Sell.primary()
  local state = Sell.buttonState()
  if state.action == "recheck" then
    Sell.query()
    return false, "sellRecheck"
  end
  return Sell.post()
end

-- Die Taste "Nächsten Posten einstellen": derselbe Weg wie der Knopf, im Tastendruck (Hardware-Ereignis); mit zu Fenster öffnet sie erst das Fenster
function Sell.keyPress()
  if ns.SellWindow and ns.SellWindow.isOpen() and ns.SellWindow.state.page ~= "main" then return end
  Act.click(function()
    if ns.inCombat() then
      ns.print(L.restsInCombat)
      return
    end
    if not ns.SellWindow or not ns.SellWindow.isOpen() then
      if ns.SellWindow then
        ns.SellWindow.open()
      end
      return
    end
    ns.SellWindow.primary()
  end)()
end

-- Die Bestätigung: der Posten ist eingestellt
function Sell.onCreated()
  if st.phase ~= "posting" or not st.posting then
    return -- eine Auktion, die nicht von hier stammt
  end
  Sell.finishPost(true, false)
end

function Sell.finishPost(success, unconfirmed)
  local p = st.posting
  st.posting = nil
  if not p then
    return
  end
  if success then
    Sell.stats.posted = Sell.stats.posted + 1
    Sell.stats.qty = Sell.stats.qty + p.qty
    Sell.stats.gross = Sell.stats.gross + p.price * p.qty
    Sell.diag.lastResult = unconfirmed and "posted-unconfirmed" or "posted"
    Sell.diag.lastPosted = { id = p.id, qty = p.qty, price = p.price }
    -- Ziehen die Taschen noch nicht nach, zählt der Posten schon als weg
    st.virtual = nil
    if not ns.inCombat() and liveTotal(p.ks) >= (p.before or 0) then
      st.virtual = { [p.ks] = p.qty }
    end
  end
  st.live, st.search, st.inputPrice, st.inputQty = nil, nil, nil, nil
  st.phase, st.afterAt = "after", now()
  Sell.cache = nil
  arm()
  if ns.inCombat() then
    return
  end
  -- Sind die Taschen schon nachgezogen (kein virtueller Abzug nötig), geht es gleich weiter
  if not st.virtual then
    Sell.advance()
  else
    ns.schedule("sellNotify", 0, notify)
  end
end

-- Nach dem Einstellen weiter: Liste neu, der nächste Posten wird abgefragt
function Sell.advance()
  if st.phase ~= "after" then
    return
  end
  st.phase, st.afterAt = "idle", nil
  Sell.cache = nil
  if ns.inCombat() then
    return
  end
  local entry = Sell.current()
  st.ks = entry and entry.ks or nil
  resetLive()
  if st.ks and st.active then
    Sell.query()
  end
  ns.schedule("sellNotify", 0, notify)
end

-- Das Spiel hat das Einstellen abgelehnt (Code): nichts zählt als eingestellt
function Sell.onError(code)
  Sell.diag.lastError = Compat.num(code) or tostring(code)
  if st.phase == "posting" or st.phase == "confirm" then
    st.posting, st.live = nil, nil
    st.phase, st.message = "error", "sellRejected"
    Sell.cache = nil
    ns.schedule("sellNotify", 0, notify)
  end
end

-- Keine Bestätigung nach 8 Sekunden: sind die Stücke aus den Taschen, gilt es als eingestellt; sonst bleibt es unklar und GoalHub stellt NICHT von selbst noch einmal ein
function Sell.postTimeout()
  local p = st.posting
  if not p or st.phase ~= "posting" then
    return
  end
  if ns.inCombat() then
    return
  end
  local totalNow = liveTotal(p.ks)
  if totalNow <= (p.before or 0) - p.qty then
    Sell.finishPost(true, true)
  else
    st.posting, st.live, st.search = nil, nil, nil
    st.phase, st.message = "unsure", "sellUnsure"
    Sell.diag.lastResult = "unsure"
    Sell.cache = nil
    ns.schedule("sellNotify", 0, notify)
  end
end

---------------------------------------------------------------------------
-- Ereignisse
---------------------------------------------------------------------------

local handlers = {}

function handlers.COMMODITY_SEARCH_RESULTS_UPDATED(itemID)
  Sell.onCommodityResults(itemID)
  ns.schedule("sellNotify", 0, notify)
end

function handlers.ITEM_SEARCH_RESULTS_UPDATED(itemKey)
  Sell.onItemResults(itemKey)
  ns.schedule("sellNotify", 0, notify)
end

function handlers.AUCTION_HOUSE_THROTTLED_SYSTEM_READY()
  if st.phase == "searching" and st.search and st.search.pending then
    sendNow()
  end
  ns.schedule("sellNotify", 0, notify)
end

function handlers.AUCTION_HOUSE_AUCTION_CREATED()
  Sell.onCreated()
  ns.schedule("sellNotify", 0, notify)
end

function handlers.AUCTION_HOUSE_SHOW_ERROR(code)
  Sell.onError(code)
end

local function closed()
  if st.phase == "posting" or st.phase == "confirm" then
    Sell.diag.closedWhilePosting = true
  end
  st.phase, st.search, st.live, st.posting, st.virtual = "idle", nil, nil, nil, nil
  st.inputPrice, st.inputQty = nil, nil
  Sell.cache = nil
end

function handlers.AUCTION_HOUSE_CLOSED()
  closed()
end

function handlers.PLAYER_INTERACTION_MANAGER_FRAME_HIDE(kind)
  local want = Compat.num(Compat.resolve("Enum.PlayerInteractionType.Auctioneer"))
  if want ~= nil and Compat.num(kind) == want then
    closed()
  end
end

function handlers.BAG_UPDATE_DELAYED()
  st.virtual = nil -- die Taschen sind nachgezogen: jetzt gilt wieder, was in ihnen liegt
  Sell.cache = nil
  if st.phase == "after" and not ns.inCombat() then
    Sell.advance()
    return
  end
  if st.phase ~= "posting" and not ns.inCombat() then
    dirty()
  else
    ns.schedule("sellNotify", 0.2, notify)
  end
end

Sell.events = { "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_AUCTION_CREATED",
  "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "BAG_UPDATE_DELAYED" }

local function startEvents()
  if not Compat.has("CreateFrame") then
    return
  end
  local made, frame = pcall(CreateFrame, "Frame")
  if not made or type(frame) ~= "table" then
    return
  end
  Sell.frame = frame
  frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then
      ns.safe("sell:" .. event, handler, ...)
    end
  end)
  -- Annahme, in Forever prüfen: nicht jedes Ereignis gibt es; ein Fehlschlag ist kein Problem (die Diagnose zeigt es)
  for _, event in ipairs(Sell.events) do
    Sell.eventStatus[event] = pcall(frame.RegisterEvent, frame, event) and true or false
  end
end

startEvents()

ns.addHook("combatStart", function()
  Sell.abortSearch() -- Anfragen werden im Kampf fallen gelassen
end)

ns.addHook("combatEnd", function()
  if st.phase == "posting" or st.phase == "after" then
    arm() -- der Beobachter hat im Kampf aufgehört: sonst bliebe der Knopf auf "Wird eingestellt" stehen
  end
  dirty()
end)

ns.addHook("itemInfo", function()
  dirty()
end)

ns.addHook("enterWorld", function()
  closed()
end)

Prices.addListener(function()
  Sell.cache = nil
  if not Scan.isRunning() then
    dirty()
  end
end)

-- Die Zeilen für die Diagnose: welche Funktionen es gibt, was zuletzt geschah, ob das Spiel schon einmal eine Bestätigung verlangt hat
function Sell.diagnose()
  local missing = Compat.ah.sellMissing()
  local d = Sell.diag
  local parts = {}
  parts[#parts + 1] = (#missing == 0) and "api=ok" or ("fehlt=" .. table.concat(missing, ","))
  parts[#parts + 1] = "kupfer=" .. tostring(Compat.ah.supportsCopper())
  parts[#parts + 1] = "phase=" .. tostring(st.phase)
  if d.lastSearch then
    parts[#parts + 1] = "suche=" .. d.lastSearch.kind .. "/" .. d.lastSearch.key
  end
  parts[#parts + 1] = "zuletzt=" .. tostring(d.lastResult or "-")
  parts[#parts + 1] = "fehlercode=" .. tostring(d.lastError or "-")
  parts[#parts + 1] = "bestaetigung=" .. tostring(d.seenConfirm == true)
  local bad = {}
  for _, event in ipairs(Sell.events) do
    if Sell.eventStatus[event] == false then
      bad[#bad + 1] = event
    end
  end
  if #bad > 0 then
    parts[#parts + 1] = "ereignis-fehlt=" .. table.concat(bad, ",")
  end
  return #missing == 0 and #bad == 0, table.concat(parts, " ")
end

-- Die Sätze zu einem ausgeschlossenen Eintrag (ein Satz je Grund)
function Sell.reasonText(entry)
  local reason, ref, extra = entry.reason, entry.ref, entry.extra
  local money = ns.formatMoney
  local text
  if reason == "live" then
    local inner = { reason = extra.reason, ref = ref, extra = extra.price }
    return string.format(L.sellWhyLive, Sell.reasonText(inner))
  end
  if reason == "never" then
    text = L.sellWhyNever
  elseif reason == "group" then
    text = string.format(L.sellWhyGroup, L[Sell.GROUP_KEYS[extra or "other"] or "sellGroupOther"])
  elseif reason == "reserve" then
    text = L.sellWhyReserve
  elseif reason == "upgrade" then
    text = L.sellWhyUpgrade
  elseif reason == "keep" then
    text = L.sellWhyKeep
  elseif reason == "skipped" then
    text = L.sellWhySkipped
  elseif reason == "locked" then
    text = L.sellWhyLocked
  elseif reason == "invalid" then
    text = L.sellWhyInvalid
  elseif reason == "noprice" then
    text = L.sellWhyNoPrice
  elseif reason == "min" then
    text = string.format(L.sellWhyMin, money(extra or 0), money(ref or 0))
  elseif reason == "vendor" then
    text = string.format(L.sellWhyVendor, money(extra or 0), Sell.config().margin, money(ref or 0))
  elseif reason == "earlier" then
    text = string.format(L.sellWhyEarlier, money(extra or 0), Sell.config().earlierPct, money(ref or 0))
  elseif reason == "lot" then
    text = string.format(L.sellWhyLot, money(ref or 0), money(Sell.config().minTotal))
  else
    text = L.sellWhyNoPrice
  end
  return text
end
