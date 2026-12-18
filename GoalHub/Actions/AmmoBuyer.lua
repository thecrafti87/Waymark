local ADDON, ns = ...

-- Munition automatisch nachkaufen (nur für Jäger): Öffnet der Spieler einen Händler, kauft GoalHub die beste passende Munition,
-- bis Köcher bzw. Munitionsbeutel voll sind. Dies ist die EINZIGE Handlung von GoalHub, die ohne Klick Geld ausgibt; der Spieler
-- hat sie ausdrücklich gewünscht (siehe unten "auto"). Darum gelten enge Sicherungen:
--   * nie im Kampf, nie ohne Waffe oder bei unklarer Munitionsart, nie für Nicht-Jäger
--   * je Besuch höchstens "maxCopper" und höchstens "percent" Prozent des Geldes; danach bleibt mindestens "reserve" übrig
--   * nur nutzbare Munition ab benötigter Stufe 40 (Gezackter Pfeil oder besser), nie Sondertausch
--   * in Stapeln, höchstens zwei Käufe je 0,1 Sekunden; bricht ab, sobald das Händlerfenster zugeht, ein Kampf beginnt
--     oder ein anderes Fenster aufgeht (Act.sessionGuard)
--   * vor jedem Kauf werden Angebot und Geld live noch einmal gelesen
-- Einstellungen in ns.db.settings.ammoBuy = { enabled, maxCopper, percent, reserve } (Standardwerte: Buyer.DEFAULTS).
-- Annahmen, im Spiel prüfen: Fernkampfplatz 18, Munitionsplatz 0; Gegenstandsklasse 2 (Waffe), Unterklasse 2 Bogen, 3 Gewehr,
-- 18 Armbrust; Munition ist Klasse 6, Unterklasse 2 Pfeil, 3 Kugel; Taschenart Bit 1 = Köcher, Bit 2 = Munitionsbeutel;
-- BuyMerchantItem(platz, menge) kauft "menge" Stück (nicht Bündel) und höchstens einen Stapel je Aufruf.

local Compat = ns.Compat
local Act = ns.Act
local Ammo = ns.Ammo

local Buyer = { open = false, generation = 0, char = nil, busy = false, last = nil }
ns.AmmoBuyer = Buyer

Buyer.DEFAULTS = {
  enabled = true, -- an: der Spieler wünscht sich den Munitionskauf; abschaltbar
  maxCopper = 100000, -- höchstens 10 Gold je Besuch
  percent = 20, -- und höchstens 20 % des Geldes
  reserve = 5000, -- mindestens 50 Silber bleiben übrig
}

local OPEN_DELAY = 0.8 -- erst nach dem Plunder-Verkauf und anderen Addons nachsehen
local PER_BATCH = 2 -- Käufe je Schub
local MAX_ITEMS = 200
local MAX_CHUNKS = 40
local NO_QUIVER_STACKS = 1 -- ohne Köcher oder Beutel: höchstens so viele Stapel in den normalen Taschen
local MIN_AMMO_LEVEL = 40 -- benötigte Charakterstufe der Ware, nicht ihre Gegenstandsstufe
local JAGGED_ARROW = Ammo.supplyID.arrows
local PROJECTILE_CLASS = 6
local WEAPON_CLASS = 2
local ARROW, BULLET = 2, 3
local WEAPON_KIND = { [2] = "arrows", [3] = "bullets", [18] = "arrows" } -- Bogen, Gewehr, Armbrust
local AMMO_SUBCLASS = { arrows = ARROW, bullets = BULLET }

local L = ns.L

-- Grund -> Textschlüssel (Locale): für die Diagnose und die Anzeige des letzten Besuchs
local REASON_TEXT = {
  off = "ammoWhyOff", combat = "ammoWhyCombat", notHunter = "ammoWhyNotHunter", noWeapon = "ammoWhyNoWeapon",
  unclearKind = "ammoWhyUnclear", unreadable = "ammoWhyUnreadable", noOffer = "ammoWhyNoOffer", full = "ammoWhyFull",
  noMoney = "ammoWhyNoMoney", limit = "ammoWhyLimit", failed = "ammoWhyFailed", stopped = "ammoWhyStopped",
}

local function say(key, ...)
  ns.print(string.format(L[key], ...))
end

---------------------------------------------------------------------------
-- Einstellungen
---------------------------------------------------------------------------

-- Die gültigen Einstellungen (fehlende oder unbrauchbare Werte fallen auf die Standardwerte zurück)
function Buyer.config()
  local d = Buyer.DEFAULTS
  local raw = ns.db and ns.db.settings and ns.db.settings.ammoBuy
  if type(raw) ~= "table" then
    raw = {}
  end
  local function number(key, low, high)
    local v = raw[key]
    if type(v) ~= "number" or v ~= v or v < low or v > high then
      return d[key]
    end
    return math.floor(v)
  end
  return {
    enabled = raw.enabled == nil and d.enabled or raw.enabled == true,
    maxCopper = number("maxCopper", 0, 100000000),
    percent = number("percent", 1, 100),
    reserve = number("reserve", 0, 100000000),
  }
end

function Buyer.set(key, value)
  if not ns.db or ns.dbReadOnly or Buyer.DEFAULTS[key] == nil then
    return
  end
  if type(ns.db.settings.ammoBuy) ~= "table" then
    ns.db.settings.ammoBuy = {}
  end
  ns.db.settings.ammoBuy[key] = value
end

-- Geld aus einer Eingabe: "10g", "50s", "1g 50s", "2,5g"; eine Zahl allein zählt als Gold. Liefert Kupfer oder nil (nicht verstanden).
function Buyer.parseMoney(text)
  if type(text) ~= "string" then
    return nil
  end
  local rest = string.lower(string.gsub(text, "^%s+", ""))
  rest = string.gsub(rest, "%s+$", "")
  if rest == "" then
    return nil
  end
  local total, parts = 0, 0
  local UNIT = { g = 10000, s = 100, c = 1, k = 1 }
  while rest ~= "" do
    local number, unit, tail = string.match(rest, "^(%d+[%.,]?%d*)%s*([gsck]?)%s*(.*)$")
    if not number then
      return nil
    end
    local value = tonumber((string.gsub(number, ",", ".")))
    if not value or (unit == "" and (parts > 0 or tail ~= "")) then
      return nil -- eine Zahl ohne Einheit nur allein
    end
    total = total + value * (UNIT[unit] or 10000)
    parts = parts + 1
    rest = tail
  end
  if total ~= total or total < 0 or total > 100000000 then
    return nil -- höchstens 10000 Gold
  end
  return math.floor(total + 0.5)
end

-- Die Schreibweise für Eingabefelder: "10g", "50s", "1g 50s"
function Buyer.formatMoney(copper)
  local gold, silver, rest = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  local out = {}
  if gold > 0 then
    out[#out + 1] = gold .. "g"
  end
  if silver > 0 then
    out[#out + 1] = silver .. "s"
  end
  if rest > 0 then
    out[#out + 1] = rest .. "c"
  end
  return #out > 0 and table.concat(out, " ") or "0g"
end

-- Das Feld im Einstellungsfenster: Text für "maxCopper" oder "reserve"
function Buyer.limitText(key)
  return Buyer.formatMoney(Buyer.config()[key])
end

-- Übernimmt eine Eingabe für "maxCopper" oder "reserve". Liefert true, oder false, wenn der Text nicht verstanden wurde (nichts ändert sich).
function Buyer.setLimit(key, text)
  if key ~= "maxCopper" and key ~= "reserve" then
    return false
  end
  local copper = Buyer.parseMoney(text)
  if not copper then
    return false
  end
  Buyer.set(key, copper)
  return true
end

function Buyer.enabled()
  return Buyer.config().enabled
end

-- Ein Satz zum letzten Besuch (für die Diagnose)
function Buyer.lastText()
  local last = Buyer.last
  if not last then
    return L.diagAmmoBuyNever
  end
  if (last.bought or 0) > 0 then
    local text = string.format(L.diagAmmoBuyDone, last.bought, last.name or "?", ns.formatMoney(last.cost or 0))
    if last.stopped then
      text = text .. " (" .. L.ammoWhyStopped .. ")"
    end
    return text
  end
  local reason = last.reason or (last.failed and "failed") or (last.stopped and "stopped") or "full"
  return string.format(L.diagAmmoBuyNone, L[REASON_TEXT[reason] or "ammoWhyFull"])
end

---------------------------------------------------------------------------
-- Lesen: Waffe, Angebot, Platz
---------------------------------------------------------------------------

-- Pfeile oder Kugeln nach der Fernkampfwaffe, oder nil + Grund
local function wantedKind()
  local id, classID, subclassID = Compat.rangedWeapon()
  if not id then
    return nil, "noWeapon"
  end
  local kind = classID == WEAPON_CLASS and WEAPON_KIND[subclassID] or nil
  if not kind then
    return nil, "unclearKind" -- Zauberstab, Wurfwaffe oder etwas, das GoalHub nicht kennt
  end
  return kind
end
Buyer.wantedKind = wantedKind

local function ammoKindOf(id)
  local classID, subclassID = Compat.itemClass(id)
  if classID ~= PROJECTILE_CLASS then
    return nil
  end
  return subclassID == ARROW and "arrows" or subclassID == BULLET and "bullets" or nil
end

-- Die Untergrenze gilt auch bei knappem Vorrat oder kleinem Budget. Fehlende Stufen sind kein Kaufgrund.
local function eligible(data, details, level)
  local required = details and details.minLevel
  return required and required >= MIN_AMMO_LEVEL and level and required <= level
    and data.extendedCost == false and data.purchasable ~= false and data.usable ~= false and data.available ~= 0
end

-- Erst die höchste nutzbare Stufe, dann die Gegenstandsstufe. Bei Gleichstand den Gezackten Pfeil bevorzugen.
local function better(offer, best)
  if offer.minLevel ~= best.minLevel then
    return offer.minLevel > best.minLevel
  end
  if offer.itemLevel ~= best.itemLevel then
    return offer.itemLevel > best.itemLevel
  end
  return offer.id == JAGGED_ARROW and best.id ~= JAGGED_ARROW
end

local function bestOffer(kind, level)
  local ok, count = Compat.try("GetMerchantNumItems")
  count = ok and Compat.num(count) or nil
  local best
  for index = 1, math.min(count or 0, MAX_ITEMS) do
    local data = Compat.merchantItem(index)
    local id = data and data.itemID
    if id and ammoKindOf(id) == kind then
      local details = Compat.itemDetails(id)
      local bundle, stack = data.stackSize, details and details.stackCount
      if eligible(data, details, level) and stack and stack >= 1 and bundle and bundle >= 1 and data.price and data.price > 0 then
        local offer = {
          index = index, id = id, name = details.name, minLevel = details.minLevel, itemLevel = details.itemLevel or 0,
          price = data.price, bundle = bundle, stack = stack, available = data.available,
        }
        if not best or better(offer, best) then
          best = offer
        end
      end
    end
  end
  return best
end

local function familyHas(family, kind)
  if kind == "arrows" then
    return family % 2 == 1
  end
  return math.floor(family / 2) % 2 == 1
end

-- Platz in einer Tasche für Munition dieser Art (Stück) und wie viel davon schon darin liegt; nil, wenn etwas unlesbar ist
local function bagRoom(bag, kind, offer)
  local stack = offer.stack
  local slots = Compat.numSlots(bag)
  if not slots then
    return nil
  end
  local room, have = 0, 0
  for slot = 1, slots do
    local info = Compat.itemInfo(bag, slot)
    if not info then
      room = room + stack
    elseif ammoKindOf(info.id) == kind then
      local count = info.count or stack
      have = have + count
      -- Andere Sorten lassen sich nicht mit der gewählten Ware stapeln.
      if info.id == offer.id then
        room = room + math.max(0, stack - count)
      end
    end
  end
  return room, have
end

-- Wie viel Munition noch hineinpasst (Stück): Munitionsplatz + passender Köcher bzw. Beutel; ohne einen solchen
-- höchstens NO_QUIVER_STACKS Stapel in den normalen Taschen. Bereits vorhandene Munition ist abgezogen. nil = unlesbar.
local function roomFor(kind, offer)
  local stack = offer.stack
  local room = 0
  local ammoID, ammoCount = Compat.ammoEquipped()
  if not ammoID then
    return nil
  end
  if ammoID == 0 then
    room = stack
  elseif ammoID == offer.id then
    room = math.max(0, stack - ammoCount)
  end
  local special, normalRoom, normalHave = false, 0, 0
  local last = Compat.globalNumber("NUM_BAG_SLOTS", 4)
  for bag = 0, last do
    local family = bag == 0 and 0 or Compat.bagFamily(bag)
    if family == nil then
      -- Taschenart unbekannt: diese Tasche zählt nicht (lieber zu wenig als zu viel kaufen)
    elseif family ~= 0 and familyHas(family, kind) then
      local bagRoomValue = bagRoom(bag, kind, offer)
      if not bagRoomValue then
        return nil
      end
      special = true
      room = room + bagRoomValue
    elseif family == 0 then
      local r, have = bagRoom(bag, kind, offer)
      if not r then
        return nil
      end
      normalRoom, normalHave = normalRoom + r, normalHave + have
    end
  end
  if not special then
    room = room + math.max(0, math.min(normalRoom, NO_QUIVER_STACKS * stack - normalHave))
  end
  return room
end

---------------------------------------------------------------------------
-- Plan: was würde gekauft? (kauft nichts)
---------------------------------------------------------------------------

-- Liefert den Plan { kind, offer, bundles, units, cost, chunks, spendable, limited, money, reserve } oder nil und den Grund:
-- off, combat, notHunter, noWeapon, unclearKind, unreadable, noOffer, full, noMoney, limit
function Buyer.plan()
  local cfg = Buyer.config()
  if not cfg.enabled then
    return nil, "off"
  end
  if ns.inCombat() then
    return nil, "combat"
  end
  if not Ammo.isHunter() then
    return nil, "notHunter"
  end
  local kind, why = wantedKind()
  if not kind then
    return nil, why
  end
  local level = Compat.playerLevel()
  local money = Compat.copper()
  if not level or not money then
    return nil, "unreadable"
  end
  local offer = bestOffer(kind, level)
  if not offer then
    return nil, "noOffer"
  end
  local room = roomFor(kind, offer)
  if not room then
    return nil, "unreadable"
  end
  local wantBundles = math.floor(room / offer.bundle)
  if wantBundles <= 0 then
    return nil, "full"
  end
  if offer.available and offer.available > 0 then
    wantBundles = math.min(wantBundles, offer.available) -- begrenzter Vorrat: Angabe zählt in Bündeln
  end
  local spendable = math.min(cfg.maxCopper, math.floor(money * cfg.percent / 100), money - cfg.reserve)
  if money - cfg.reserve < offer.price then
    return nil, "noMoney", cfg.reserve
  end
  local affordable = math.floor(spendable / offer.price)
  if affordable <= 0 then
    return nil, "limit", cfg.maxCopper
  end
  local bundles = math.min(wantBundles, affordable)
  local chunkUnits = math.floor(offer.stack / offer.bundle) * offer.bundle
  if chunkUnits < 1 then
    return nil, "unreadable"
  end
  local chunks, left = {}, bundles * offer.bundle
  while left > 0 and #chunks < MAX_CHUNKS do
    local piece = math.min(left, chunkUnits)
    chunks[#chunks + 1] = piece
    left = left - piece
  end
  if left > 0 then
    bundles = bundles - math.floor(left / offer.bundle) -- zu viele Käufe: der Rest wartet auf den nächsten Besuch
  end
  return {
    kind = kind, offer = offer, bundles = bundles, units = bundles * offer.bundle, cost = bundles * offer.price, chunks = chunks,
    spendable = spendable, limited = bundles < wantBundles, money = money, reserve = cfg.reserve, maxCopper = cfg.maxCopper,
  }
end

---------------------------------------------------------------------------
-- Kaufen
---------------------------------------------------------------------------

local function finish(plan, state, completed)
  Buyer.busy = false
  -- Das Spiel meldet Bestand und Geld erst einen Augenblick später. Hat der Kauf weder Munition gebracht noch Geld gekostet (Vorrat leer, Spiel lehnte ab),
  -- steht kein Erfolg im Chat. Verdient der Spieler nebenbei Geld (Plunder-Verkauf), zählt der Munitionsbestand: erst beides zusammen sagt "abgelehnt".
  ns.after(0.5, function()
    if state.bought > 0 and not ns.inCombat() then
      local now, count = Compat.copper(), Compat.itemCount(plan.offer.id)
      local gotAmmo = count ~= nil and plan.have ~= nil and count > plan.have
      local paid = now ~= nil and plan.money ~= nil and plan.money - now >= state.spent / 2
      local knowable = (count ~= nil and plan.have ~= nil) or (now ~= nil and plan.money ~= nil)
      if knowable and not gotAmmo and not paid then
        state.bought, state.spent, state.failed = 0, 0, true
      end
    end
    Buyer.last = {
      kind = plan.kind, id = plan.offer.id, name = plan.offer.name, bought = state.bought, cost = state.spent,
      stopped = not completed, limited = state.limited, failed = state.failed,
    }
    if state.bought > 0 then
      say("ammoBuyBought", state.bought, plan.offer.name, ns.formatMoney(state.spent))
    end
    if state.failed then
      say("ammoBuyFailed")
    elseif not completed and state.bought > 0 then
      say("ammoBuyStopped")
    end
    if state.limited and not state.failed then
      say("ammoBuyLimit", ns.formatMoney(plan.maxCopper))
    end
  end)
end

-- Kauft nach dem Plan. Ohne Klick (siehe Kopf): Act.clicking wird nur für diesen Lauf gesetzt.
function Buyer.run()
  if Buyer.busy or not Act.sessionOpen(Buyer) then
    return
  end
  if Act.blockingWindow("merchant") then
    return
  end
  local plan, why, extra = Buyer.plan()
  if not plan then
    Buyer.last = { bought = 0, reason = why }
    if why == "noMoney" then
      say("ammoBuyNoMoney", ns.formatMoney(extra))
    elseif why == "limit" then
      say("ammoBuyLimit", ns.formatMoney(extra))
    end
    return
  end
  local offer = plan.offer
  plan.have = Compat.itemCount(offer.id) -- Bestand vor dem Kauf (zum Gegenprüfen)
  local state = { bought = 0, spent = 0, limited = plan.limited, failed = false }
  local guard = Act.sessionGuard({ module = Buyer, frame = "MerchantFrame", own = "merchant" })
  Buyer.busy = true
  local previous = Act.clicking
  Act.clicking = true -- auto: der Spieler hat den automatischen Munitionskauf ausdrücklich gewünscht
  local started = ns.safe("ammobuy:batch", Act.batch, "ammoBuy", nil, plan.chunks, PER_BATCH, guard, function(units)
    -- Vor jedem Kauf live prüfen: dasselbe Angebot, derselbe Preis, Höchstgrenze und Rücklage
    local live = Compat.merchantItem(offer.index)
    if not live or live.itemID ~= offer.id or live.price ~= offer.price or live.stackSize ~= offer.bundle
      or wantedKind() ~= plan.kind
      or not eligible(live, Compat.itemDetails(offer.id), Compat.playerLevel()) then
      state.offerChanged = true
      return "stop"
    end
    local cost = offer.price * math.ceil(units / offer.bundle)
    local money = Compat.copper()
    if not money or state.spent + cost > plan.spendable or money - cost < plan.reserve then
      state.limited = true
      return "stop"
    end
    if not Act.game.buy(offer.index, units) then
      state.failed = true
      return "stop"
    end
    state.bought = state.bought + units
    state.spent = state.spent + cost
    return nil
  end, function(completed)
    -- Act.batch wertet ein freiwilliges "stop" als abgeschlossen. Hier war der Einkauf aber unvollständig.
    finish(plan, state, completed and not state.offerChanged)
  end)
  Act.clicking = previous
  if not started then
    Buyer.busy = false -- der Lauf ist an einem Fehler gescheitert (ns.safe hat ihn gemerkt)
  end
end

---------------------------------------------------------------------------
-- Ereignisse
---------------------------------------------------------------------------

local handlers = {}

function handlers.MERCHANT_SHOW()
  Buyer.open = true
  Buyer.char = ns.charKey()
  Buyer.generation = Buyer.generation + 1
  if ns.inCombat() then
    return
  end
  local generation = Buyer.generation
  ns.after(OPEN_DELAY, function()
    if Buyer.open and generation == Buyer.generation then
      ns.safe("ammobuy:run", Buyer.run)
    end
  end)
end

function handlers.MERCHANT_CLOSED()
  Buyer.open = false
  Buyer.generation = Buyer.generation + 1
end

local frame

ns.addHook("init", function()
  if not frame then
    frame = Act.newEventFrame("ammobuy", handlers)
    Act.setEvents(frame, { "MERCHANT_SHOW", "MERCHANT_CLOSED" }, true)
  end
end)
