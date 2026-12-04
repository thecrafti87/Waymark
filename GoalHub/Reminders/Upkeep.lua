local ADDON, ns = ...

-- Erinnerung "Verbrauch": Haltbarkeit der Ausrüstung und beim Jäger die Munition. Nur der aktuelle Charakter, nur außerhalb
-- des Kampfes. Geprüft beim Einloggen, nach Kampfende (höchstens einmal je Minute) und beim Händler.
-- Erinnert, wenn ein Stück unter 20 % oder der Schnitt unter 40 % liegt, und beim Jäger unter 200 Schuss.
-- Planer-Kandidat "buy", 5 Minuten.

local Compat = ns.Compat
local L = ns.L
local Reminders = ns.Reminders

local Upkeep = { state = nil, lastCheck = nil }
ns.Upkeep = Upkeep

local EVENTS = { "PLAYER_REGEN_ENABLED", "MERCHANT_SHOW", "MERCHANT_CLOSED", "UPDATE_INVENTORY_DURABILITY", "BAG_UPDATE_DELAYED", "ZONE_CHANGED_NEW_AREA" }
local PIECE_LIMIT = 20 -- Prozent
local AVERAGE_LIMIT = 40
local AMMO_LIMIT = 200
local MIN_GAP = 60 -- Sekunden zwischen zwei Prüfungen nach Kampfende
local SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }
local AMMO_SLOT = 0

-- Ist beim Jäger die Munition knapp (nach der letzten Prüfung)?
function Upkeep.ammoLow()
  local state = Upkeep.state
  return state ~= nil and state.char == ns.charKey() and state.ammo ~= nil and state.ammo < AMMO_LIMIT
end

-- Liest Haltbarkeit und Munition des aktuellen Charakters. Im Kampf wird nichts gelesen.
function Upkeep.check()
  if not Reminders.enabled("upkeep") then
    return
  end
  if ns.inCombat() then
    return
  end
  Upkeep.lastCheck = GetTime()
  local key = ns.charKey()
  if not key then
    return
  end
  local lowest, sum, count = nil, 0, 0
  for _, slot in ipairs(SLOTS) do
    -- Annahme, im Spiel prüfen: liefert aktuell und höchstens; Stücke ohne Haltbarkeit liefern nichts
    local ok, current, maximum = Compat.try("GetInventoryItemDurability", slot)
    current, maximum = ok and Compat.num(current) or nil, ok and Compat.num(maximum) or nil
    if current and maximum and maximum > 0 then
      local percent = current / maximum * 100
      lowest = (not lowest or percent < lowest) and percent or lowest
      sum, count = sum + percent, count + 1
    end
  end
  local state = { char = key, lowest = lowest, average = count > 0 and sum / count or nil }
  local rec = ns.db and ns.db.chars[key]
  if type(rec) == "table" and rec.class == "HUNTER" then
    -- Annahme, im Spiel prüfen: der Munitionsplatz ist 0 in GetInventoryItemCount("player", 0)
    local okAmmo, ammo = Compat.try("GetInventoryItemCount", "player", AMMO_SLOT)
    state.ammo = okAmmo and Compat.num(ammo) or nil
  end
  Upkeep.state = state
  if ns.Ammo and state.ammo and state.ammo < AMMO_LIMIT then
    ns.Ammo.refresh() -- nächster Händler für die Erinnerung (nur außerhalb des Kampfes, siehe oben)
  end
  Reminders.invalidate()
end

local function run(ctx)
  local state = Upkeep.state
  if not state or state.char ~= ctx.me then
    return {}
  end
  local out = {}
  local day = ns.dayKey(ctx.now) -- gilt für den Spieltag (Beginn 6 Uhr, wie bei den Zielen): die nächste Erinnerung erscheint morgen wieder
  local who = ctx.chars[ctx.me] and ctx.chars[ctx.me].name or ctx.me
  if (state.lowest and state.lowest < PIECE_LIMIT) or (state.average and state.average < AVERAGE_LIMIT) then
    out[#out + 1] = {
      key = "upkeep:dur:" .. ctx.me .. ":" .. day, text = string.format(L.remindDurability, who, math.floor(state.lowest or state.average or 0)),
      char = ctx.me, urgent = (state.lowest or 100) < 10, kind = "buy", minutes = 5, benefit = 40,
    }
  end
  if state.ammo and state.ammo < AMMO_LIMIT then
    local text = string.format(L.remindAmmo, state.ammo)
    -- nur der gemerkte Stand (die Liste liest nichts aus dem Spiel)
    local sentence = ns.Ammo and ns.Ammo.isHunter() and ns.Ammo.sentence(ns.Ammo.last) or nil
    out[#out + 1] = {
      key = "upkeep:ammo:" .. ctx.me .. ":" .. day, text = sentence and (text .. " " .. sentence) or text,
      vendor = sentence and ns.Ammo.last.nearest or nil, base = sentence and text or nil, sentence = sentence,
      char = ctx.me, urgent = state.ammo < 50, kind = "buy", minutes = 5, benefit = 40,
    }
  end
  return out
end

Reminders.register({ id = "upkeep", setting = "upkeep", order = 30, run = run })

local handlers = {}
local VISIT_SECONDS = 45 -- nach einem Händlerbesuch gilt die Wartezeit von einer Minute nicht

-- Eine entprellte Prüfung: höchstens eine anstehend, höchstens einmal je Minute (außer kurz nach einem Händlerbesuch),
-- nie im Kampf (dann kommt sie nach Kampfende)
local function request()
  if not Reminders.enabled("upkeep") then
    return
  end
  local gap = Upkeep.lastCheck and (GetTime() - Upkeep.lastCheck) or MIN_GAP
  local visit = Upkeep.visitUntil and GetTime() < Upkeep.visitUntil
  local delay = visit and 2 or math.max(2, MIN_GAP - gap)
  ns.schedule("upkeep", delay, function()
    if ns.inCombat() then
      return -- im Kampf wird nichts gelesen; nach Kampfende kommt PLAYER_REGEN_ENABLED
    end
    Upkeep.check()
  end)
end

local loginWaiting = false

ns.addHook("enterWorld", function(start)
  if not start or loginWaiting or not Reminders.enabled("upkeep") then
    return -- Ladebildschirme lesen nichts; mehrere Starts hintereinander ergeben eine einzige Prüfung
  end
  loginWaiting = true
  ns.after(3, function()
    loginWaiting = false
    Upkeep.check()
  end)
end)

function handlers.PLAYER_REGEN_ENABLED()
  request() -- nach dem Kampf, aber höchstens einmal je Minute
end

function handlers.MERCHANT_SHOW()
  Upkeep.visitUntil = GetTime() + VISIT_SECONDS
  Upkeep.check() -- der Händler repariert: gleich zum Öffnen und (siehe unten) wieder nach dem Schließen
end

function handlers.MERCHANT_CLOSED()
  Upkeep.visitUntil = GetTime() + VISIT_SECONDS
  request()
end

function handlers.UPDATE_INVENTORY_DURABILITY()
  request() -- repariert oder abgenutzt
end

function handlers.ZONE_CHANGED_NEW_AREA()
  -- neues Gebiet: der nächste Munitionshändler ist ein anderer
  if Upkeep.ammoLow() then
    -- ohne die Minuten-Sperre von request(): nur Position und Händler, nie im Kampf (refresh prüft das)
    ns.schedule("ammozone", 2, function()
      ns.Ammo.refresh()
    end)
  end
end

function handlers.BAG_UPDATE_DELAYED()
  -- Nur beim Jäger (Munition) und nur, wenn gerade etwas bemerkt wurde (Taschen ändern sich oft)
  local rec = ns.db and ns.db.chars[ns.charKey() or ""]
  if type(rec) == "table" and rec.class == "HUNTER" then
    request()
  end
end

local frame

local function applySwitch()
  local wanted = Reminders.enabled("upkeep")
  if wanted and not frame then
    frame = Reminders.newEventFrame("upkeep", handlers)
  end
  Reminders.setEvents(frame, EVENTS, wanted)
  Upkeep.registered = wanted and frame ~= nil
  if not wanted then
    Upkeep.state = nil
  end
end

Reminders.onSwitch(function(name)
  if name == "upkeep" then
    applySwitch()
  end
end)

ns.addHook("init", applySwitch)
