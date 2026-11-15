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

local EVENTS = { "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "MERCHANT_SHOW" }
local PIECE_LIMIT = 20 -- Prozent
local AVERAGE_LIMIT = 40
local AMMO_LIMIT = 200
local MIN_GAP = 60 -- Sekunden zwischen zwei Prüfungen nach Kampfende
local SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }
local AMMO_SLOT = 0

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
  Reminders.invalidate()
end

local function run(ctx)
  local state = Upkeep.state
  if not state or state.char ~= ctx.me then
    return {}
  end
  local out = {}
  local day = math.floor(ctx.now / 86400) -- gilt für den Tag: die nächste Erinnerung erscheint morgen wieder
  local who = ctx.chars[ctx.me] and ctx.chars[ctx.me].name or ctx.me
  if (state.lowest and state.lowest < PIECE_LIMIT) or (state.average and state.average < AVERAGE_LIMIT) then
    out[#out + 1] = {
      key = "upkeep:dur:" .. ctx.me .. ":" .. day, text = string.format(L.remindDurability, who, math.floor(state.lowest or state.average or 0)),
      char = ctx.me, urgent = (state.lowest or 100) < 10, kind = "buy", minutes = 5, benefit = 40,
    }
  end
  if state.ammo and state.ammo < AMMO_LIMIT then
    out[#out + 1] = {
      key = "upkeep:ammo:" .. ctx.me .. ":" .. day, text = string.format(L.remindAmmo, state.ammo),
      char = ctx.me, urgent = state.ammo < 50, kind = "buy", minutes = 5, benefit = 40,
    }
  end
  return out
end

Reminders.register({ id = "upkeep", setting = "upkeep", order = 30, run = run })

local handlers = {}

local loginWaiting = false

function handlers.PLAYER_ENTERING_WORLD()
  if loginWaiting then
    return -- mehrere Ereignisse hintereinander ergeben eine einzige Prüfung
  end
  loginWaiting = true
  ns.after(3, function()
    loginWaiting = false
    Upkeep.check()
  end)
end

function handlers.PLAYER_REGEN_ENABLED()
  -- Nach dem Kampf, aber höchstens einmal je Minute
  local gap = Upkeep.lastCheck and (GetTime() - Upkeep.lastCheck) or MIN_GAP
  ns.after(math.max(2, MIN_GAP - gap), function()
    if not Upkeep.lastCheck or GetTime() - Upkeep.lastCheck >= MIN_GAP - 0.5 then
      Upkeep.check()
    end
  end)
end

function handlers.MERCHANT_SHOW()
  Upkeep.check() -- der Händler repariert: jetzt ist der richtige Zeitpunkt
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
