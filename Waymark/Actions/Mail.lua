local ADDON, ns = ...

-- Briefkasten (0.4.0): Funde "für einen anderen Charakter", die in den Taschen liegen, in einen Brief legen.
-- Waymark legt nur Anhänge und Empfänger ein. ABSCHICKEN TUT IMMER DER SPIELER: Waymark ruft nie SendMail auf.

local Compat = ns.Compat
local L = ns.L
local Act = ns.Act
local Dock = ns.Dock
local Treasures = ns.Treasures

local Mail = { open = false, generation = 0, placed = {}, busy = false }
ns.Mail = Mail

local OPEN_DELAY = 0.5
local EVENTS = { "MAIL_SHOW", "MAIL_CLOSED", "MAIL_SEND_SUCCESS", "MAIL_FAILED" }
local HARD_MAX = 12

-- Fasst die Funde nach Empfänger zusammen: { { owner, who, items = { { find } } } }, sortiert nach Namen
function Mail.recipients()
  local out, byOwner = {}, {}
  if ns.inCombat() then
    return out
  end
  local me = ns.charKey()
  local finds = Treasures.find()
  for _, find in ipairs(finds) do
    local where = find.where
    -- Nur Taschen des aktuellen Charakters, nur Funde mit Empfänger. Bound-Prüfung noch einmal live beim Klick.
    if find.action == "send" and find.owner and where and where.container == "bags" and where.char == me
      and where.bag and where.slot then
      local rec = ns.db and ns.db.chars[find.owner]
      -- Annahme, im Spiel prüfen: auf demselben Realm genügt der Name als Empfänger
      if type(rec) == "table" and type(rec.name) == "string" then
        local group = byOwner[find.owner]
        if not group then
          group = { owner = find.owner, who = rec.name, items = {} }
          byOwner[find.owner] = group
          out[#out + 1] = group
        end
        group.items[#group.items + 1] = find
      end
    end
  end
  table.sort(out, function(a, b)
    return a.who < b.who
  end)
  return out
end

-- Wie viele Anhänge passen in einen Brief?
local function attachmentLimit()
  local limit = Compat.globalNumber("ATTACHMENTS_MAX_SEND", HARD_MAX)
  return math.min(limit, HARD_MAX)
end

-- Liest alle Anhangsplätze: { [n] = false (leer) oder { id, count } } oder nil, wenn ein Platz nicht lesbar ist
local function readAttachments(limit)
  local used = {}
  for n = 1, limit do
    local ok, name, _, count = Compat.try("GetSendMailItem", n)
    if not ok or Compat.isSecret(name) then
      return nil
    end
    if Compat.str(name) ~= nil and Compat.str(name) ~= "" then
      local okLink, link = Compat.try("GetSendMailItemLink", n)
      used[n] = { id = okLink and Compat.idFromLink(Compat.str(link)) or nil, count = Compat.num(count) }
    else
      used[n] = false
    end
  end
  return used
end

-- Der Wächter der laufenden Sitzung; afterTab = der Senden-Reiter muss gezeigt werden (siehe Act.sessionGuard)
function Mail.guard(afterTab)
  return Act.sessionGuard({ module = Mail, frame = "MailFrame", own = "mail", sendTab = afterTab })
end

-- Hat das Spiel den Anhang wirklich angenommen? Maßstab: Mauszeiger leer UND der Taschenplatz gesperrt oder leer.
-- GetSendMailItem allein genügt nicht (das Spiel füllt es manchmal erst später); ist der Mauszeiger nicht lesbar, entscheidet es.
local function confirmAttach(slotNumber, bag, slot)
  local cursor = Act.game.cursorHasItem()
  if cursor ~= nil then
    local info = Compat.itemInfo(bag, slot)
    return cursor == false and (info == nil or info.locked == true)
  end
  local ok, name = Compat.try("GetSendMailItem", slotNumber)
  return ok and Compat.str(name) ~= nil and Compat.str(name) ~= ""
end

-- Legt die Gegenstände eines Empfängers in den Brief (Klick auf "In den Brief legen")
function Mail.prepare(group)
  if ns.inCombat() then
    ns.print(L.actNoCombat) -- im Kampf wird nichts gelesen und nichts getan
    return
  end
  if Mail.busy or not Act.sessionOpen(Mail) then
    return -- läuft schon, oder der Briefkasten ist zu (ein altes Feld tut nichts)
  end
  if Act.blockingWindow("mail") then
    ns.print(L.actOtherWindow)
    return
  end
  -- 1. Nur lesen: ist schon ein Brief begonnen? Dann wird nichts verändert.
  local limit = attachmentLimit()
  local box = Compat.rawPath("SendMailNameEditBox")
  local okText, text = Compat.callMethod(box, "GetText")
  text = okText and Compat.str(text) or nil
  local used = readAttachments(limit)
  if text == nil or used == nil then
    ns.print(L.mailCantCheck) -- Empfängerfeld oder ein Anhangsplatz lässt sich nicht lesen: nichts einlegen
    return
  end
  local foreign = false
  for n = 1, limit do
    if used[n] then
      -- Der Anhang gehört Waymark nur, wenn derselbe Gegenstand in derselben Anzahl dort liegt, den Waymark eingelegt hat
      local mine = Mail.placed[n]
      if not mine or used[n].id == nil or used[n].id ~= mine.id or used[n].count ~= mine.count then
        foreign = true
      end
    end
  end
  if foreign or (text ~= "" and text ~= group.who) then
    ns.print(string.format(L.mailStarted, group.who))
    return
  end
  -- 2. Reiter "Senden" und Empfänger
  local failedStep = nil
  local ranPre = Act.run("mail:prepare", "mailToAlt", function()
    if not Act.game.mailSendTab() then
      failedStep = L.mailNoTab
      return
    end
    if not Act.game.mailRecipient(group.who) then
      failedStep = L.mailNoRecipient
    end
  end)
  if not ranPre then
    return
  end
  if failedStep then
    ns.print(failedStep)
    return
  end
  -- 3. Anhänge, Stück für Stück mit Wächter und Bestätigung
  local free = {}
  for n = 1, limit do
    if not used[n] then
      free[#free + 1] = n
    end
  end
  local stats = { prepared = 0, skipped = 0, tooMany = 0, unclear = false, failed = false }
  local nextFree = 1
  Mail.busy = true
  Act.batch("mail", "mailToAlt", group.items, HARD_MAX, Mail.guard(true), function(find)
    local where = find.where
    -- Live prüfen: derselbe Gegenstand, sicher ungebunden. Gebundenes oder Unbekanntes geht nie in den Brief.
    local info = Compat.itemInfo(where.bag, where.slot)
    if not info or info.id ~= find.itemID or info.bound ~= false then
      stats.skipped = stats.skipped + 1
      return nil
    end
    if nextFree > #free then
      stats.tooMany = stats.tooMany + 1
      return nil
    end
    local slotNumber = free[nextFree]
    if not (Act.game.pickup(where.bag, where.slot) and Act.game.attach(slotNumber)) then
      Act.game.clearCursor() -- der Gegenstand geht zurück, nie in den Müll
      stats.failed = true
      return "stop"
    end
    if not confirmAttach(slotNumber, where.bag, where.slot) then
      Act.game.clearCursor()
      stats.unclear = true
      return "stop"
    end
    Act.cursorMine = false
    Mail.placed[slotNumber] = { id = find.itemID, count = info.count }
    stats.prepared = stats.prepared + 1
    nextFree = nextFree + 1
    return nil
  end, function()
    Mail.busy = false
    if stats.failed or stats.unclear then
      ns.print(L.mailAttachFailed)
    end
    if stats.prepared > 0 then
      ns.print(L.mailPrepared)
    end
    if stats.tooMany > 0 then
      ns.print(string.format(L.mailTooMany, stats.tooMany))
    end
    if stats.skipped > 0 then
      ns.print(string.format(L.mailSkipped, stats.skipped))
    end
    Mail.recheck(1)
  end)
end

function Mail.check()
  if not Mail.open then
    return
  end
  Mail.shownOnce = true -- ab jetzt darf eine Bestandsänderung das Feld auffrischen
  if ns.inCombat() or not Act.enabled("mailToAlt") then
    Dock.hide("mail")
    return
  end
  local rows = {}
  for _, group in ipairs(Mail.recipients()) do
    local first = group.items[1]
    rows[#rows + 1] = {
      icon = first.icon,
      text = (#group.items == 1) and string.format(L.mailRowOne, group.who) or string.format(L.mailRow, group.who, #group.items),
      label = L.btnMailPrepare,
      onClick = function()
        Mail.prepare(group)
      end,
    }
  end
  Dock.open("mail", { title = L.dockMailTitle, sentence = L.dockMailSentence, rows = rows })
end

function Mail.recheck(delay)
  local generation = Mail.generation
  ns.after(delay, function()
    if generation == Mail.generation then
      Mail.check()
    end
  end)
end

local handlers = {}

function handlers.MAIL_SHOW()
  Mail.open = true
  Mail.char = ns.charKey()
  Mail.shownOnce = false
  Mail.generation = Mail.generation + 1
  Mail.placed, Mail.busy = {}, false
  Dock.reset("mail")
  Mail.recheck(OPEN_DELAY)
end

-- Der Brief ist abgeschickt (oder gescheitert): was danach in den Plätzen liegt, hat der Spieler selbst eingelegt
function handlers.MAIL_SEND_SUCCESS()
  Mail.placed = {}
end

function handlers.MAIL_FAILED()
  Mail.placed = {}
end

function handlers.MAIL_CLOSED()
  Mail.open = false
  Mail.generation = Mail.generation + 1
  Mail.placed, Mail.busy = {}, false
  Act.abortAll() -- ein laufendes Einlegen endet sofort und endgültig
  Dock.hide("mail")
end

local frame

local function applySwitches()
  local wanted = Act.enabled("mailToAlt")
  if wanted and not frame then
    frame = Act.newEventFrame("mail", handlers)
  end
  Act.setEvents(frame, EVENTS, wanted)
  Mail.registered = wanted and frame ~= nil
  if not wanted then
    Mail.open = false
    Mail.generation = Mail.generation + 1
    Dock.hide("mail")
  end
end

Act.onSwitch(function(name)
  if name == "mailToAlt" then
    applySwitches()
  end
end)

ns.addHook("init", applySwitches)

-- Ändert sich der Bestand (die Funde werden neu gerechnet), während das Fenster offen ist: Feld auffrischen.
-- Das fängt auch den Fall ab, dass das Lesen von Bank oder Post erst nach dem ersten Hinsehen fertig wird.
ns.Treasures.addListener(function()
  if Mail.open and Mail.shownOnce then
    Mail.recheck(0.3)
  end
end)
