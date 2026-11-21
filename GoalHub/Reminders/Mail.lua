local ADDON, ns = ...

-- Erinnerung "Post läuft ab": je Charakter die gemerkten Briefe (Snapshot liest am offenen Briefkasten die Restlaufzeit
-- und rechnet sie in ein festes Datum um: mailExpiry = { { expiresAt, sender, hasItems, money } }).
-- Erinnert ab 3 Tagen vor Ablauf, dringend ab 1 Tag. Briefe ohne Anhang und ohne Geld werden nie gemerkt.

local L = ns.L
local Reminders = ns.Reminders

local DAY = 86400
local REMIND_DAYS = 3

local function run(ctx)
  local out = {}
  local names = {}
  for key in pairs(ctx.chars) do
    names[#names + 1] = key
  end
  table.sort(names)
  for _, key in ipairs(names) do
    local rec = ctx.chars[key]
    local earliest, count, items, money = nil, 0, false, false
    for _, mail in ipairs(type(rec) == "table" and rec.mailExpiry or {}) do
      local remaining = type(mail) == "table" and type(mail.expiresAt) == "number" and (mail.expiresAt - ctx.now) or nil
      -- Wann ändert sich hier etwas? 3-Tage-Grenze, 1-Tag-Grenze, Ablauf: die nächste dieser Zeiten
      if remaining then
        for _, moment in ipairs({ mail.expiresAt - REMIND_DAYS * DAY, mail.expiresAt - DAY, mail.expiresAt }) do
          if moment > ctx.now and (not out.nextChange or moment < out.nextChange) then
            out.nextChange = moment
          end
        end
      end
      -- abgelaufen: weg; zu früh: noch nicht; leer: nie
      if remaining and remaining > 0 and remaining <= REMIND_DAYS * DAY and (mail.hasItems or (mail.money or 0) > 0) then
        count = count + 1
        items = items or mail.hasItems == true
        money = money or (mail.money or 0) > 0
        if not earliest or mail.expiresAt < earliest then
          earliest = mail.expiresAt
        end
      end
    end
    if earliest then
      local days = math.max(1, math.ceil((earliest - ctx.now) / DAY))
      local when = (days == 1) and L.remindDayOne or string.format(L.remindDays, days)
      local what = items and L.remindWithItems or L.remindWithMoney
      local who = rec.name or key
      local text = string.format(L.remindMail, who, when, what)
      local forMe = (key == ctx.me)
      if not forMe then
        text = text .. " " .. string.format(L.remindLoginWith, who)
      end
      -- Der Schlüssel trägt den Spieltag des Ablaufs (6 Uhr), nicht die Uhrzeit: Er ändert sich nicht, wenn der Briefkasten neu gelesen wird
      out[#out + 1] = {
        key = "mail:" .. key .. ":" .. ns.dayKey(earliest), text = text, char = key, due = earliest,
        urgent = (earliest - ctx.now) <= DAY, count = count,
        kind = forMe and "other" or nil, minutes = forMe and 2 or nil, benefit = forMe and 50 or nil,
      }
    end
  end
  return out
end

Reminders.register({ id = "mail", setting = "mail", order = 10, run = run })
