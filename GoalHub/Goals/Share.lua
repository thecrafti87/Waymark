local ADDON, ns = ...

-- Ziele teilen (0.15.0): eigene Ziele als Text weitergeben und fremde Listen einlesen.
--
-- Format: eine Zeile je Ziel, jede Zeile beginnt mit "GH1:". Die erste Zeile ist "GH1:list:<Titel>" (der Name der Liste).
--   GH1:lib:<Schlüssel>                         ein Ziel aus der Zielbibliothek (kurz: nur der Schlüssel des Eintrags)
--   GH1:<art>:<zeitraum>:<param>:<ziel>:<modus>:<text>   ein freies Ziel mit seinen Werten (art = Art des Ziels, zeitraum long oder today)
--   GH1:set:<Name>:<Platz>=<Nummer>,...         ein Ausrüstungsset (das Format aus 0.14.0, bleibt gültig)
--   GH1:supply:<Name>:<Ereignis>:<Nummer>=<Menge>,...   ein Raid-Vorrat (0.16.1; höchstens 40 Dinge, Menge 1 bis 999, Ereignis leer oder ein bekannter Schlüssel)
-- Texte in den Feldern sind mit %XX kodiert (Doppelpunkt, Komma, Gleichheitszeichen, Prozent, senkrechter Strich, Steuerzeichen).
--
-- Sicherheit: Der Text wird nur zerlegt (Muster, Zahlen, Zeichenketten), nie als Code ausgeführt (kein load, kein loadstring). Länge
-- begrenzt (20.000 Zeichen, 200 Ziele), jedes Feld und jeder Name wird gesäubert (keine Steuerzeichen, "|" fällt weg, Länge begrenzt).
-- Eingelesene Ziele gelten für den aktuellen Charakter; nur die kontoweite Art (Gold) gilt für das ganze Konto.
-- Im Kampf tut nichts davon etwas: exportText, preview und apply brechen sofort ab (Goals.create lehnt dort ohnehin ab).
-- Ein Beruf geht über seine Nummer (Fertigkeits-Nummer, sprachunabhängig), nicht über den Namen; Einträge der Bibliothek, die "notYet" sind
-- (in Forever noch nicht da), meldet die Vorschau als übersprungen mit dem Grund "Noch nicht in Forever".

local L = ns.L
local Goals = ns.Goals
local GearSet = ns.GearSet
local Supply = ns.Supply
local Gear = ns.Gear
local Compat = ns.Compat

local Share = {}
ns.Share = Share

Share.MAX_TEXT = 20000 -- Zeichen im ganzen Text
Share.MAX_GOALS = 200 -- Ziele in einer Liste
local MAX_LINE = 600 -- Zeichen in einer Zeile
local MAX_TITLE = 40 -- Zeichen im Namen der Liste
local MAX_PARAM = 60 -- Zeichen in einem Textfeld (zum Beispiel der Name eines Berufs)
local MAX_DIGITS = 12

-- Welche Arten als freies Ziel geteilt werden (mit ihren Werten). numeric: param ist eine Nummer. Nicht dabei: "gearset" (eigenes Format),
-- "guide" (Bibliothek), "goldfarm" (gilt nur heute und für diese Sitzung), "altlevel" (gehört zu einem Charakter dieses Kontos).
local ARTS = {
  gold = {}, level = {}, profession = { skill = true }, reputation = { numeric = true }, items = { numeric = true }, quest = { numeric = true },
  questchain = {}, spell = { numeric = true }, honor = {}, raid = {}, raidready = {}, counter = {}, check = {}, social = {},
}
Share.ARTS = ARTS

---------------------------------------------------------------------------
-- Kodieren
---------------------------------------------------------------------------

local function encode(text)
  return (string.gsub(tostring(text or ""), "[%%:,=|%c]", function(ch)
    return string.format("%%%02X", string.byte(ch))
  end))
end

local function decode(text)
  return (string.gsub(text, "%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

-- Ein Textfeld aus fremdem Text säubern: gültiges UTF-8 (das prüft GearSet.cleanName), keine Steuerzeichen, kein "|", Ränder gekürzt,
-- höchstens max Zeichen. Liefert den Text oder nil.
local function cleanField(text, max)
  if type(text) ~= "string" then
    return nil
  end
  local clean = GearSet.cleanName(text) -- nil bei ungültigem UTF-8 und bei leerem Text
  if not clean then
    return nil
  end
  if ns.textLength(clean) > max then
    return nil
  end
  return clean
end

-- Der Name einer Liste: wie ein Set-Name, höchstens 40 Zeichen; leer oder ungültig ergibt nil
local function cleanTitle(text)
  local clean = cleanField(text, MAX_TITLE)
  return clean
end

---------------------------------------------------------------------------
-- Welche Ziele gehören dem aktuellen Charakter (und lassen sich teilen)?
---------------------------------------------------------------------------

-- Die teilbaren Ziele des aktuellen Charakters (und die kontoweiten) in der Reihenfolge der Speicherung:
-- Liste { { goal, uid, label } }, label = Name, wie ihn die Oberfläche zeigt.
function Share.shareable()
  local out = {}
  local key = ns.charKey()
  local titles = {}
  if not ns.inCombat() then
    for _, entry in ipairs(Goals.list()) do
      titles[entry.goal] = entry.result and entry.result.title or nil
    end
  end
  for _, goal in ipairs(ns.db and ns.db.goals or {}) do
    if type(goal) == "table" and type(goal.id) == "string" and (goal.char == key or goal.char == "*") then
      local def = Goals.defs[goal.id]
      local sharable = goal.id == "gearset" or goal.id == "supply" or goal.id == "guide" or ARTS[goal.id] ~= nil
      if def and sharable then
        local label = titles[goal] or goal.text or goal.param or L[def.titleKey]
        out[#out + 1] = { goal = goal, uid = goal.uid, label = tostring(label) }
      end
    end
  end
  return out
end

---------------------------------------------------------------------------
-- Text erzeugen
---------------------------------------------------------------------------

local function numberText(value)
  if type(value) == "number" and value == math.floor(value) and value >= 0 and value < 1e12 then
    return string.format("%d", value)
  end
  return ""
end

-- Die Zeile für ein Ziel, oder nil, wenn es sich nicht teilen lässt
local function lineFor(goal, ctx)
  if goal.id == "gearset" then
    if type(goal.slots) ~= "table" then
      return nil
    end
    return GearSet.exportText(goal.param, goal.slots)
  end
  if goal.id == "supply" then
    -- ein Vorrat geht immer mit seinen Dingen, nie über den kurzen Schlüssel des Katalogs (er kann geändert sein)
    if type(goal.items) ~= "table" then
      return nil
    end
    return table.concat(Supply.exportLines(goal.param, goal.event, goal.items, MAX_LINE), "\n")
  end
  local libKey = ns.Library and ns.Library.keyForGoal and ns.Library.keyForGoal(goal, ctx) or nil
  if libKey then
    return "GH1:lib:" .. encode(libKey)
  end
  if goal.id == "guide" then
    return nil -- eine Anleitung, die es in dieser Fassung nicht gibt, lässt sich nicht weitergeben
  end
  local art = ARTS[goal.id]
  if not art then
    return nil
  end
  local param = goal.param
  if goal.id == "profession" and type(goal.skill) == "number" then
    param = numberText(goal.skill) -- sprachunabhängig; fehlt die Nummer, geht der Name
  elseif type(param) == "number" then
    param = numberText(param)
  elseif type(param) ~= "string" then
    param = ""
  end
  local text = goal.text
  if type(text) ~= "string" or text == "" then
    text = ""
  end
  return table.concat({
    "GH1", goal.id, goal.span == "today" and "today" or "long", encode(param), numberText(goal.target), encode(goal.mode), encode(text),
  }, ":")
end

-- Der Text zu den gewählten Zielen. uids: Liste von uid (oder nil: alle teilbaren Ziele), title: Name der Liste.
-- Liefert den Text, die Zahl der Ziele darin und die Zahl der Ziele, die sich nicht teilen ließen.
function Share.exportText(uids, title)
  local wanted
  if uids ~= nil then
    wanted = {}
    for _, uid in ipairs(uids) do
      wanted[uid] = true
    end
  end
  if ns.inCombat() then
    return "", 0, 0
  end
  local clean = cleanTitle(title) or L.shareDefaultTitle
  local lines = { "GH1:list:" .. encode(clean) }
  local total = #lines[1] + 1
  local count, skipped = 0, 0
  local ctx = (not ns.inCombat()) and Goals.buildContext and Goals.buildContext() or nil
  for _, item in ipairs(Share.shareable()) do
    if wanted == nil or wanted[item.uid] then
      local line = lineFor(item.goal, ctx)
      -- Der Text hält die Grenzen des Einlesens ein: keine Zeile über MAX_LINE, nicht mehr als MAX_TEXT Zeichen, nicht mehr als MAX_GOALS Ziele.
      -- Ein langer Vorrat besteht aus mehreren Zeilen (Supply.exportLines); passt nicht alles, wird er ganz weggelassen und als "nicht geteilt" gezählt.
      local pieces, size, fits = {}, 0, line ~= nil
      for piece in string.gmatch(line or "", "[^\n]+") do
        pieces[#pieces + 1] = piece
        size = size + #piece + 1 -- in Bytes, wie der Parser die Zeilenlänge misst
        if #piece + 1 > MAX_LINE then
          fits = false
        end
      end
      if fits and #pieces > 0 and total + size <= Share.MAX_TEXT and count + #pieces <= Share.MAX_GOALS then
        for _, piece in ipairs(pieces) do
          lines[#lines + 1] = piece
        end
        total = total + size
        count = count + #pieces
      else
        skipped = skipped + 1
      end
    end
  end
  return table.concat(lines, "\n"), count, skipped
end

---------------------------------------------------------------------------
-- Zum Weitersagen (0.17.0): ein lesbarer Text über Ziele, zum Einfügen in Discord oder einen Chat. GoalHub schickt nichts selbst ab;
-- nur auf Klick, nach Rückfrage und nur in einer Gilde geht eine einzelne Zeile in den Gildenchat (Share.sendGuild).
---------------------------------------------------------------------------

Share.GUILD_MAX = 255 -- so viele Bytes darf eine Chatzeile höchstens haben

-- Die Zeile eines Ziels: "• Titel: 2.100 / 3.000 (70 %), noch etwa 2 Std. (1 Abend)"
local function tellLine(entry)
  local result = entry.result
  local status
  if result.done then
    status = L.tellDone
  else
    status = result.valueText or result.summary or L.tellOpen
    local percent = math.floor(math.max(0, math.min(1, tonumber(result.progress) or 0)) * 100)
    if result.valueText then
      status = string.format(L.tellPercent, status, percent)
    end
    local eta = ns.Eta and ns.Eta.display(entry) or nil
    if eta then
      status = status .. ", " .. eta
    end
  end
  return string.format(L.tellLine, tostring(result.title or "?"), tostring(status))
end

-- Der Text zu den gewählten Zielen (uids: Liste oder nil für alle teilbaren). Liefert den Text und die Zahl der Ziele. Im Kampf: "", 0.
function Share.tellText(uids)
  if ns.inCombat() then
    return "", 0
  end
  local wanted
  if uids ~= nil then
    wanted = {}
    for _, uid in ipairs(uids) do
      wanted[uid] = true
    end
  end
  local key = ns.charKey()
  local lines = {}
  for _, entry in ipairs(Goals.list()) do
    local goal = entry.goal
    if (wanted == nil or wanted[entry.uid]) and type(goal) == "table" and (goal.char == key or goal.char == "*")
      and type(entry.result) == "table" and not entry.result.unavailable then
      lines[#lines + 1] = tellLine(entry)
    end
  end
  if #lines == 0 then
    return "", 0
  end
  return L.tellHead .. "\n" .. table.concat(lines, "\n"), #lines
end

-- Schneidet einen Text auf höchstens max Bytes, ohne ein UTF-8-Zeichen zu zerreißen
local function cutBytes(text, max)
  if #text <= max then
    return text
  end
  local cut = string.sub(text, 1, max)
  local i = #cut
  while i > 0 and string.byte(cut, i) >= 0x80 and string.byte(cut, i) < 0xC0 do
    i = i - 1
  end
  local lead = string.byte(cut, i) or 0
  local need = lead >= 0xF0 and 4 or (lead >= 0xE0 and 3 or (lead >= 0xC0 and 2 or 1))
  if #cut - i + 1 < need then
    cut = string.sub(cut, 1, i - 1)
  end
  return cut
end

-- Aus dem Text eine einzige Zeile für den Chat: Zeilenumbrüche werden " · " (ein senkrechter Strich wäre im Chat ein Steuerzeichen), höchstens GUILD_MAX Bytes
function Share.guildLine(text)
  text = tostring(text or "")
  text = string.gsub(text, "|", "/") -- ein senkrechter Strich ist im Chat ein Steuerzeichen
  text = string.gsub(text, "\r", "")
  text = string.gsub(text, "\n+", " · ") -- kein senkrechter Strich: ein einzelner ist im Chat ein Steuerzeichen
  text = string.gsub(text, "%c", " ")
  text = string.gsub(text, "^%s+", "")
  text = string.gsub(text, "%s+$", "")
  if #text > Share.GUILD_MAX then
    text = cutBytes(text, Share.GUILD_MAX - 3) .. "..."
  end
  return text
end

-- Schreibt eine Zeile in den Gildenchat. Nur außerhalb des Kampfes und nur in einer Gilde; der Aufrufer fragt vorher den Spieler.
-- Liefert true, sonst false und den Schlüssel des Grundes. Annahme, im Spiel prüfen: SendChatMessage(text, "GUILD") (oder C_ChatInfo.SendChatMessage).
function Share.sendGuild(line)
  if ns.inCombat() then
    return false, "goalErrCombat"
  end
  if type(line) ~= "string" or line == "" or #line > Share.GUILD_MAX then
    return false, "tellErrNoText"
  end
  if Compat.inGuild() ~= true then
    return false, "tellErrNoGuild"
  end
  local ok = Compat.try("SendChatMessage", line, "GUILD")
  if ok == nil then
    ok = Compat.try("C_ChatInfo.SendChatMessage", line, "GUILD")
  end
  if ok ~= true then
    return false, "tellErrNoSend"
  end
  return true
end

---------------------------------------------------------------------------
-- Text zerlegen
---------------------------------------------------------------------------

-- Teilt eine Zeile an Doppelpunkten in genau n Teile; mehr oder weniger Teile sind ein Fehler (nil)
local function splitFields(text, n)
  local parts = {}
  local position = 1
  while true do
    local colon = string.find(text, ":", position, true)
    if not colon then
      parts[#parts + 1] = string.sub(text, position)
      break
    end
    parts[#parts + 1] = string.sub(text, position, colon - 1)
    position = colon + 1
  end
  if #parts ~= n then
    return nil
  end
  return parts
end

local function parseNumber(text)
  if text == "" then
    return nil, true
  end
  if not string.match(text, "^%d+$") or #text > MAX_DIGITS then
    return nil, false
  end
  return tonumber(text), true
end

-- Wie ein freies Ziel in der Vorschau heißt: sein Text, sonst die Art mit Nummer und Zielwert
local function goalLabel(art, fields)
  if fields.text then
    return fields.text
  end
  local def = Goals.defs[art]
  local name = def and L[def.titleKey] or art
  local bits = {}
  if fields.param ~= nil then
    bits[#bits + 1] = tostring(fields.param)
  end
  if fields.target ~= nil then
    bits[#bits + 1] = tostring(fields.target)
  end
  if #bits == 0 then
    return name
  end
  return name .. ": " .. table.concat(bits, " / ")
end

-- Eine Zeile mit freiem Ziel -> { kind = "goal", fields = {...}, label } oder nil
local function parseGoalLine(art, rest)
  local def = ARTS[art]
  if not def then
    return nil
  end
  local parts = splitFields(rest, 5)
  if not parts then
    return nil
  end
  local span, rawParam, rawTarget, rawMode, rawText = parts[1], parts[2], parts[3], parts[4], parts[5]
  if span ~= "long" and span ~= "today" then
    return nil
  end
  local target, targetOk = parseNumber(rawTarget)
  if not targetOk then
    return nil
  end
  local param
  if rawParam ~= "" then
    local decoded = decode(rawParam)
    if def.numeric or (def.skill and string.match(decoded, "^%d+$")) then
      local number, numberOk = parseNumber(decoded)
      if not numberOk or not number or number <= 0 then
        return nil
      end
      param = number
    else
      param = cleanField(decoded, MAX_PARAM)
      if not param then
        return nil
      end
    end
  end
  local mode
  if rawMode ~= "" then
    mode = cleanField(decode(rawMode), 20)
    if mode ~= "points" and mode ~= "standing" then
      return nil -- bekannt sind nur diese beiden Modi
    end
  end
  local text
  if rawText ~= "" then
    local cleaned = Goals.cleanText(decode(rawText), "text")
    if not cleaned or cleaned == "" then
      return nil
    end
    text = cleaned
  end
  local fields = { id = art, span = span, param = param, target = target, mode = mode, text = text }
  return { kind = "goal", fields = fields, art = art }
end

-- Zerlegt einen Text in Ziele. Liefert { title, items, unknown, tooMany } oder nil und einen Fehler-Schlüssel (kein Text, zu lang, nichts darin).
-- items: Liste { kind = "lib" | "goal" | "set", ... , label }; unknown: wie viele Zeilen sich nicht lesen ließen.
function Share.parse(text)
  if type(text) ~= "string" then
    return nil, "shareErrEmpty"
  end
  if #text > Share.MAX_TEXT * 4 or ns.textLength(text) > Share.MAX_TEXT then
    return nil, "shareErrLong"
  end
  local result = { items = {}, unknown = 0, tooMany = false }
  local seen = 0
  for raw in string.gmatch(text .. "\n", "([^\n]*)\n") do
    local line = string.gsub(string.gsub(raw, "\r", ""), "^%s+", "")
    line = string.gsub(line, "%s+$", "")
    if line ~= "" then
      seen = seen + 1
      local item
      if #line > MAX_LINE then
        item = nil
      elseif string.sub(line, 1, 4) == "GH1:" then
        local art, rest = string.match(line, "^GH1:(%a+):(.*)$")
        if art == "list" then
          if result.title == nil then
            result.title = cleanTitle(decode(rest)) or false
          end
          item = false -- die Titelzeile ist kein Ziel und kein Fehler
        elseif art == "lib" then
          local key = decode(rest)
          if string.match(key, "^[%w_]+$") and #key <= 40 then
            item = { kind = "lib", key = key, label = key }
          end
        elseif art == "supply" then
          local parsed = Supply.parseExport(line)
          if parsed and parsed.name and next(parsed.items) ~= nil then
            item = { kind = "supply", name = parsed.name, event = parsed.event, items = parsed.items, label = parsed.name }
          end
        elseif art == "set" then
          local parsed = GearSet.parseExport(line)
          if parsed and parsed.name and next(parsed.slots) ~= nil then
            item = { kind = "set", name = parsed.name, slots = parsed.slots, label = parsed.name }
          end
        elseif art then
          item = parseGoalLine(art, rest)
        end
      end
      if item == false then
        -- Titelzeile
      elseif item then
        if #result.items >= Share.MAX_GOALS then
          result.tooMany = true
        else
          result.items[#result.items + 1] = item
        end
      else
        result.unknown = result.unknown + 1
      end
    end
  end
  if seen == 0 then
    return nil, "shareErrEmpty"
  end
  return result
end

---------------------------------------------------------------------------
-- Vorschau und Übernehmen
---------------------------------------------------------------------------

-- Wie viele Plätze eines Sets für diese Klasse brauchbar sind: nur was das Spiel sicher ablehnt, fällt weg
local function usableSlots(slots)
  local rec = ns.db and ns.db.chars and ns.db.chars[ns.charKey() or ""]
  local class = rec and type(rec.class) == "string" and rec.class or nil
  local clean = GearSet.cleanSlots(slots)
  local out = {}
  for _, slot in ipairs(Gear.ALL_SLOTS) do
    local id = clean[slot]
    -- ein einzigartiger Gegenstand (nur mit Auskunft des Spiels) steht nur einmal im Set, der frühere Platz gewinnt
    if id and Gear.fits(Compat.itemDetails(id), slot, class) ~= false and not GearSet.takenUnique(out, id, slot) then
      out[slot] = id
    end
  end
  return out
end

-- Die Felder eines freien Ziels für diesen Charakter: bei einem Beruf wird die Nummer zum Namen, den dieser Charakter dafür hat. nil, wenn er den Beruf nicht hat.
local function resolveFields(item, ctx)
  local fields = {}
  for key, value in pairs(item.fields) do
    fields[key] = value
  end
  if fields.id == "profession" and type(fields.param) == "number" then
    local name
    for _, profession in ipairs(type(ctx.me) == "table" and type(ctx.me.professions) == "table" and ctx.me.professions or {}) do
      if type(profession) == "table" and profession.id == fields.param and type(profession.name) == "string" then
        name = profession.name
      end
    end
    if not name then
      return nil
    end
    fields.param = name
  end
  return fields
end

-- Der Name eines Eintrags für die Vorschau: Bibliotheks-Ziele mit ihrem Namen, freie Ziele mit Text oder Art und Werten, Sets mit ihrem Namen
function Share.labelOf(item, ctx)
  if item.kind == "lib" then
    return ns.Library.titleForKey(item.key, ctx) or item.key
  elseif item.kind == "goal" then
    local fields = ctx and resolveFields(item, ctx) or item.fields
    return goalLabel(item.art, fields or item.fields)
  end
  return item.label or "?"
end

-- Prüft einen Eintrag: legt nichts an. Liefert "new" (wird angelegt), "exists" (schon vorhanden) oder "unknown" und einen Grund-Schlüssel.
local function check(item, ctx)
  if item.kind == "lib" then
    local ok, err = ns.Library.add(item.key, ctx, true)
    if ok then
      return "new"
    elseif err == "goalErrDuplicate" then
      return "exists"
    elseif err == "goalErrParam" then
      return "unknown" -- den Schlüssel gibt es nicht (oder er gilt für die andere Seite oder Klasse): ohne weiteren Satz
    end
    return "unknown", err
  elseif item.kind == "goal" then
    local fields = resolveFields(item, ctx)
    if not fields then
      return "unknown", "shareErrNoProfession"
    end
    local faction = fields.id == "reputation" and ns.Factions and ns.Factions.byId[fields.param] or nil
    if faction and faction.notYet then
      return "unknown", "libNotYet" -- die Fraktion gibt es in Forever noch nicht
    end
    fields.char = (Goals.defs[fields.id] and Goals.defs[fields.id].scope == "account") and "*" or ctx.myKey
    fields.dryRun = true
    local goal, err = Goals.create(fields)
    if goal then
      return "new"
    elseif err == "goalErrDuplicate" then
      return "exists"
    end
    return "unknown", err
  elseif item.kind == "supply" then
    local name, err = GearSet.cleanName(item.name)
    if not name then
      return "unknown", err
    end
    if Supply.count(Supply.cleanItems(item.items)) == 0 then
      return "unknown", "supErrEmpty"
    end
    for _, other in ipairs(Supply.listFor(ctx.myKey)) do
      if other.param == name then
        return "exists"
      end
    end
    if #Supply.listFor(ctx.myKey) >= Supply.MAX_SUPPLIES then
      return "unknown", "supErrMany"
    end
    if not Goals.offer("supply", "long", ctx) then
      return "unknown", "goalErrKind"
    end
    return "new"
  elseif item.kind == "set" then
    local name, err = GearSet.cleanName(item.name)
    if not name then
      return "unknown", err
    end
    local slots = usableSlots(item.slots)
    if GearSet.count(slots) == 0 then
      return "unknown", "gearErrEmpty"
    end
    for _, other in ipairs(GearSet.listFor(ctx.myKey)) do
      if other.param == name then
        return "exists"
      end
    end
    if not Goals.offer("gearset", "long", ctx) then
      return "unknown", "goalErrKind"
    end
    return "new"
  end
  return "unknown", "goalErrKind"
end

-- Woran man gleiche Einträge erkennt (zwei gleiche Zeilen in einem Text)
local function itemSignature(item)
  if item.kind == "lib" then
    return "lib:" .. item.key
  elseif item.kind == "set" then
    return "set:" .. item.name
  elseif item.kind == "supply" then
    return "supply:" .. item.name
  end
  local f = item.fields
  return table.concat({ "goal", f.id, f.span, tostring(f.param), tostring(f.target), tostring(f.mode), tostring(f.text) }, "|")
end

-- Die Vorschau zu einem zerlegten Text: für jeden Eintrag "new", "exists" oder "unknown" (mit Grund). Im Kampf liest sie nichts und
-- liefert nil und "goalErrCombat".
-- Ergebnis: { rows = { { label, kind, status, why } }, new, exists, unknown } (unknown zählt auch die nicht lesbaren Zeilen)
function Share.preview(parsed)
  if ns.inCombat() then
    return nil, "goalErrCombat"
  end
  if type(parsed) ~= "table" then
    return nil, "shareErrEmpty"
  end
  local ctx = Goals.buildContext()
  local out = { rows = {}, new = 0, exists = 0, unknown = parsed.unknown or 0 }
  local seenNew = {}
  local newSupplies = 0
  for _, item in ipairs(parsed.items) do
    local status, why = "unknown", "goalErrKind"
    if ctx.me and ctx.myKey then
      status, why = check(item, ctx)
    else
      why = "reasonGoalNoData"
    end
    -- Vorräte: höchstens 10 je Charakter, die neuen aus diesem Text zählen mit
    if status == "new" and item.kind == "supply" then
      if #Supply.listFor(ctx.myKey) + newSupplies >= Supply.MAX_SUPPLIES then
        status, why = "unknown", "supErrMany"
      else
        newSupplies = newSupplies + 1
      end
    end
    -- Dieselbe Zeile zweimal im Text: das zweite Mal ist es "schon vorhanden" (angelegt wird es nur einmal)
    if status == "new" then
      local sig = itemSignature(item)
      if seenNew[sig] then
        status, why = "exists", nil
      end
      seenNew[sig] = true
    end
    out.rows[#out.rows + 1] = { label = Share.labelOf(item, ctx), kind = item.kind, status = status, why = why, item = item }
    if status == "new" then
      out.new = out.new + 1
    elseif status == "exists" then
      out.exists = out.exists + 1
    else
      out.unknown = out.unknown + 1
    end
  end
  return out
end

-- Legt die neuen Ziele an (alles, was die Vorschau "new" nennt; der Rest bleibt). Liefert { created, exists, unknown } oder nil und
-- einen Fehler-Schlüssel. Im Kampf tut die Funktion nichts.
function Share.apply(parsed)
  if ns.inCombat() then
    return nil, "goalErrCombat"
  end
  if type(parsed) ~= "table" then
    return nil, "shareErrEmpty"
  end
  local ctx = Goals.buildContext()
  local result = { created = 0, exists = 0, unknown = parsed.unknown or 0 }
  if not (ctx.me and ctx.myKey) then
    return nil, "reasonGoalNoData"
  end
  for _, item in ipairs(parsed.items) do
    local status = check(item, ctx)
    if status == "exists" then
      result.exists = result.exists + 1
    elseif status ~= "new" then
      result.unknown = result.unknown + 1
    else
      local goal
      if item.kind == "lib" then
        goal = ns.Library.add(item.key, ctx)
      elseif item.kind == "goal" then
        local fields = resolveFields(item, ctx)
        fields.char = (Goals.defs[fields.id] and Goals.defs[fields.id].scope == "account") and "*" or ctx.myKey
        goal = Goals.create(fields)
      elseif item.kind == "supply" then
        goal = Supply.save(nil, item.name, item.event, item.items)
      elseif item.kind == "set" then
        goal = GearSet.save(nil, item.name, usableSlots(item.slots))
      end
      if goal then
        result.created = result.created + 1
        ctx = Goals.buildContext() -- das Ziel steht jetzt im Bestand: die nächste Prüfung sieht es
      else
        result.unknown = result.unknown + 1
      end
    end
  end
  if result.created > 0 and ns.Hub and ns.Hub.refreshGoals then
    ns.Hub.refreshGoals()
  end
  return result
end
