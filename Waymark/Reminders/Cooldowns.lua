local ADDON, ns = ...

-- Erinnerung "Abklingzeit bereit": Snapshot liest beim Öffnen des Berufsfensters die Rezepte mit Abklingzeit und merkt
-- den Bereit-Zeitpunkt (cooldowns = { { name, readyAt } }). Erinnert, sobald er erreicht ist. Wer das Rezept wieder benutzt,
-- bekommt beim nächsten Öffnen des Fensters einen neuen Zeitpunkt (und damit einen neuen Schlüssel).

local L = ns.L
local Reminders = ns.Reminders

local function run(ctx)
  local out = {}
  local names = {}
  for key in pairs(ctx.chars) do
    names[#names + 1] = key
  end
  table.sort(names)
  for _, key in ipairs(names) do
    local rec = ctx.chars[key]
    for _, entry in ipairs(type(rec) == "table" and rec.cooldowns or {}) do
      if type(entry) == "table" and type(entry.readyAt) == "number" and entry.readyAt > ctx.now
        and (not out.nextChange or entry.readyAt < out.nextChange) then
        out.nextChange = entry.readyAt -- dann wird eine Abklingzeit bereit
      end
      if type(entry) == "table" and type(entry.name) == "string" and type(entry.readyAt) == "number" and entry.readyAt <= ctx.now then
        local forMe = (key == ctx.me)
        out[#out + 1] = {
          key = "cd:" .. key .. ":" .. entry.name .. ":" .. tostring(math.floor(entry.readyAt)),
          text = string.format(L.remindReady, rec.name or key, entry.name) .. (forMe and "" or (" " .. string.format(L.remindLoginWith, rec.name or key))),
          char = key, due = entry.readyAt, urgent = false, name = entry.name,
          kind = forMe and "craft" or nil, minutes = forMe and 3 or nil, benefit = forMe and 45 or nil,
        }
      end
    end
  end
  return out
end

Reminders.register({ id = "cooldowns", setting = "cooldowns", order = 20, run = run })
