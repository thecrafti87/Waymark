local ADDON, ns = ...

-- Flüstern in Farben (0.21.0): Jede Person, die dir flüstert oder der du flüsterst, bekommt eine feste Farbe.
-- Die Farbe ergibt sich nur aus dem Namen (Kleinschreibung, ohne Realm), also immer dieselbe für dieselbe Person.
-- Eingefärbt wird der Nachrichtentext; Links und Farbcodes in der Nachricht bleiben heil (nach jedem |r wird die Farbe neu gesetzt).
-- Annahme (Forever): ChatFrame_AddMessageEventFilter (oder ChatFrameUtil.AddMessageEventFilter) gibt es wie in Retail. Fehlt beides, passiert nichts.
-- Der Name selbst wird nicht umgefärbt: Er steckt im Chatfenster in einem Spielerlink, den ein Filter nicht sicher ändern kann.
-- Im Kampf und bei geheimen Werten liest der Filter nichts und gibt die Nachricht unverändert zurück. Ein Fehler stört den Chat nie.

local Compat = ns.Compat

local Whisper = {}
ns.WhisperColors = Whisper

-- Zwölf helle Farben (alle mindestens 4,5 : 1 Kontrast auf Schwarz), bewusst ohne das Grün der Gilde, das Gelb des Systems,
-- Weiß, Rot und das Rosa des Flüsterns selbst
Whisper.PALETTE = {
  "ff7a8a", -- Rose
  "f0a05a", -- Bernstein
  "d4c86a", -- Khaki
  "8fd36a", -- Blattgrün
  "4fd3b0", -- Minze
  "5cc8f0", -- Himmel
  "7a9cff", -- Kornblume
  "b08cff", -- Veilchen
  "d98cf0", -- Orchidee
  "c8a080", -- Sand
  "9fb3c8", -- Stahl
  "66e0e0", -- Türkis
}

Whisper.EVENTS = { "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_BN_WHISPER", "CHAT_MSG_BN_WHISPER_INFORM" }

function Whisper.enabled()
  local s = ns.db and ns.db.settings
  return not (type(s) == "table" and s.whisperColors == false)
end

function Whisper.set(on)
  if ns.db and type(ns.db.settings) == "table" then
    ns.db.settings.whisperColors = on and true or false
  end
end

-- Der Schlüssel einer Person: Kleinschreibung, ohne "-Realm"
function Whisper.keyOf(name)
  if type(name) ~= "string" then
    return nil
  end
  local base = string.match(name, "^([^%-]+)") or name
  base = string.lower(base)
  if base == "" then
    return nil
  end
  return base
end

-- Eigener einfacher Hash (Lua 5.1 hat keine Bit-Operationen, darum Rechnen mit Rest)
function Whisper.hash(key)
  local h = 5381
  for i = 1, #key do
    h = (h * 33 + string.byte(key, i)) % 2147483629
  end
  -- zweimal durchmischen, damit ähnliche Namen nicht in derselben Farbe landen (Zahlen bleiben unter 2^53, also genau)
  h = (h * 48271) % 2147483647
  h = (h * 48271) % 2147483647
  return h
end

-- Die Farbe (sechs Hexziffern) für diesen Namen, oder nil bei unbrauchbarem Namen
function Whisper.colorFor(name)
  local key = Whisper.keyOf(name)
  if not key then
    return nil
  end
  return Whisper.PALETTE[Whisper.hash(key) % #Whisper.PALETTE + 1]
end

-- Hüllt den Text in die Farbe; nach jedem |r (Ende eines Links oder Farbcodes) wird sie neu gesetzt. "||" ist ein echter Strich.
function Whisper.paint(text, hex)
  local open = "|cff" .. hex
  local out, i, n = { open }, 1, #text
  while i <= n do
    local bar = string.find(text, "|", i, true)
    if not bar then
      out[#out + 1] = string.sub(text, i)
      break
    end
    local c = string.sub(text, bar + 1, bar + 1)
    if c == "r" then
      out[#out + 1] = string.sub(text, i, bar + 1) .. open
      i = bar + 2
    elseif c == "|" then
      out[#out + 1] = string.sub(text, i, bar + 1)
      i = bar + 2
    else
      out[#out + 1] = string.sub(text, i, bar)
      i = bar + 1
    end
  end
  out[#out + 1] = "|r"
  return table.concat(out)
end

-- Der Filter. Rückgabe wie im Spiel: false, Text, Absender, ... (alles andere unverändert durchreichen)
local function filter(self, event, msg, author, ...)
  local ok, painted = pcall(function()
    if not Whisper.enabled() or ns.inCombat() then
      return nil
    end
    if Compat.isSecret(msg) or Compat.isSecret(author) then
      return nil -- geheime Werte nie lesen oder vergleichen
    end
    if type(msg) ~= "string" or msg == "" or type(author) ~= "string" then
      return nil
    end
    local hex = Whisper.colorFor(author)
    if not hex then
      return nil
    end
    return Whisper.paint(msg, hex)
  end)
  if ok and painted then
    return false, painted, author, ...
  end
  return false, msg, author, ...
end
Whisper.filter = filter

-- Eintragen, einmal: nur wenn das Spiel die Schnittstelle hat
function Whisper.register()
  if Whisper.registered then
    return true
  end
  local add
  if Compat.has("ChatFrame_AddMessageEventFilter") then
    add = ChatFrame_AddMessageEventFilter
  elseif Compat.has("ChatFrameUtil.AddMessageEventFilter") then
    add = ChatFrameUtil.AddMessageEventFilter
  end
  if not add then
    return false
  end
  for _, event in ipairs(Whisper.EVENTS) do
    pcall(add, event, filter)
  end
  Whisper.registered = true
  return true
end

Whisper.register()
