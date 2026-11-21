local ADDON, ns = ...

-- Bank (0.4.0): Funde, deren Gegenstand in der Bank liegt, als Mitnehm-Liste.
-- "Mitnehmen" legt den Gegenstand in die Taschen (nur auf Klick, nie im Kampf).

local Compat = ns.Compat
local L = ns.L
local Act = ns.Act
local Dock = ns.Dock
local Treasures = ns.Treasures

local Bank = { open = false, generation = 0 }
ns.Bank = Bank

local OPEN_DELAY = 0.5
local PER_BATCH = 12
local EVENTS = { "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" }

local running = false

-- Alle Bank-Stapel der Zutaten eines Materialfundes (0.11.1: "Mitnehmen" holt bei Materialien jeden Stapel, nicht nur den ersten).
-- Liefert eine Liste { itemID, where } (Platzangaben des gespeicherten Bankstands des aktuellen Charakters).
local function materialStacks(find)
  local out = {}
  local me = ns.charKey()
  local rec = ns.db and ns.db.chars[me or ""]
  if find.rule ~= "materials" or type(find.reagents) ~= "table" or type(rec) ~= "table" then
    return out
  end
  local wanted = {}
  for _, id in ipairs(find.reagents) do
    wanted[id] = true
  end
  for _, item in ipairs(rec.bank or {}) do
    if wanted[item.id] and item.bag and item.slot then
      out[#out + 1] = { itemID = item.id, rule = find.rule, where = { container = "bank", char = me, bag = item.bag, slot = item.slot } }
    end
  end
  return out
end

-- Funde des aktuellen Charakters, deren Gegenstand in der Bank liegt (ohne Doppelte je Platz).
-- Nicht dabei: "Plunder verkaufen" (das ist Sache des Händlers, 0.11.1). Materialfunde stehen dabei, sobald eine Zutat in der Bank liegt.
function Bank.items()
  local out, seen = {}, {}
  if ns.inCombat() then
    return out
  end
  local me = ns.charKey()
  for _, find in ipairs(Treasures.find()) do
    local where = find.where
    if find.key == "junk" then
      -- Plunder erscheint nicht im Bank-Dock
    elseif find.rule == "materials" and find.action == "craft" then
      local stacks = materialStacks(find)
      if #stacks > 0 and not seen["mat:" .. tostring(find.key)] then
        seen["mat:" .. tostring(find.key)] = true
        out[#out + 1] = find
      end
    elseif where and where.container == "bank" and where.char == me and where.bag and where.slot and find.itemID then
      local key = where.bag .. ":" .. where.slot
      if not seen[key] then
        seen[key] = true
        out[#out + 1] = find
      end
    end
  end
  return out
end

-- Aus den Funden die Aufgaben machen: ein Materialfund wird zu einer Aufgabe je Bank-Stapel seiner Zutaten, alles andere bleibt ein Fund
local function expand(finds)
  local tasks, seen = {}, {}
  for _, find in ipairs(finds) do
    local list = (find.rule == "materials") and materialStacks(find) or { find }
    for _, task in ipairs(list) do
      local where = task.where
      local key = where and where.bag and where.slot and (where.bag .. ":" .. where.slot) or nil
      if not key or not seen[key] then
        if key then
          seen[key] = true
        end
        tasks[#tasks + 1] = task
      end
    end
  end
  return tasks
end

-- Freie Plätze in den Taschen (live gelesen)
local function freeBagSlots()
  local free = 0
  for bag = 0, Compat.globalNumber("NUM_BAG_SLOTS", 4) do
    local slots = Compat.numSlots(bag)
    for slot = 1, slots or 0 do
      if not Compat.itemInfo(bag, slot) then
        free = free + 1
      end
    end
  end
  return free
end

-- Der Wächter der laufenden Sitzung (siehe Act.sessionGuard)
function Bank.guard()
  return Act.sessionGuard({ module = Bank, frame = "BankFrame", own = "bank" })
end

-- Nimmt eine Liste von Funden mit. Gibt vorher einen freien Platz je Gegenstand aus, sonst wird gesagt, dass es voll ist.
local function take(finds)
  if ns.inCombat() then
    ns.print(L.actNoCombat) -- im Kampf wird nichts gelesen und nichts getan
    return
  end
  if running or #finds == 0 or not Act.sessionOpen(Bank) then
    return
  end
  finds = expand(finds)
  if #finds == 0 then
    return
  end
  if Act.blockingWindow("bank") then
    ns.print(L.actOtherWindow) -- Händler, Brief, Handel oder Auktionshaus geben dem Rechtsklick eine andere Bedeutung
    return
  end
  running = true
  local free = freeBagSlots()
  local stats = { moved = 0, full = false, failed = false }
  Act.batch("bank", "bankList", finds, PER_BATCH, Bank.guard(), function(find)
    local where = find.where
    local info = Compat.itemInfo(where.bag, where.slot)
    if not info or info.id ~= find.itemID then
      return nil -- liegt nicht mehr da
    end
    if free <= 0 then
      stats.full = true
      return "stop"
    end
    if not Act.game.use(where.bag, where.slot) then
      stats.failed = true
      return "stop"
    end
    free = free - 1
    stats.moved = stats.moved + 1
    return nil
  end, function()
    running = false
    if stats.failed then
      ns.print(L.bankFailed)
    elseif stats.full then
      ns.print(L.bankFull)
    end
    if stats.moved > 0 then
      ns.print(string.format(L.bankTaken, stats.moved))
    end
    Bank.recheck(1)
  end)
end

function Bank.takeOne(find)
  take({ find })
end

function Bank.takeAll()
  take(Bank.items())
end

function Bank.check()
  if not Bank.open then
    return
  end
  Bank.shownOnce = true -- ab jetzt darf eine Bestandsänderung das Feld auffrischen
  if ns.inCombat() or not Act.enabled("bankList") then
    Dock.hide("bank")
    return
  end
  local items = Bank.items()
  local rows = {}
  for _, find in ipairs(items) do
    rows[#rows + 1] = {
      icon = find.icon,
      text = (find.title or "") .. " – " .. (find.reason or ""),
      label = L.btnTake,
      onClick = function()
        Bank.takeOne(find)
      end,
    }
  end
  Dock.open("bank", {
    title = L.dockBankTitle,
    sentence = L.dockBankSentence,
    rows = rows,
    allLabel = #rows > 1 and L.btnTakeAll or nil,
    onAll = Bank.takeAll,
  })
end

function Bank.recheck(delay)
  local generation = Bank.generation
  ns.after(delay, function()
    if generation == Bank.generation then
      Bank.check()
    end
  end)
end

local function opened()
  Bank.open = true
  Bank.char = ns.charKey()
  Bank.shownOnce = false
  Bank.generation = Bank.generation + 1
  running = false
  Dock.reset("bank")
  Bank.recheck(OPEN_DELAY)
end

local function closed()
  Bank.open = false
  Bank.generation = Bank.generation + 1
  running = false
  Act.abortAll() -- ein laufendes Mitnehmen endet sofort und endgültig
  Dock.hide("bank")
end

local handlers = {}
handlers.BANKFRAME_OPENED = opened
handlers.BANKFRAME_CLOSED = closed

-- Annahme, im Spiel prüfen: Die Bank meldet sich vielleicht über diese neuere Schnittstelle (wie in Snapshot.lua)
function handlers.PLAYER_INTERACTION_MANAGER_FRAME_SHOW(kind)
  local types = Compat.resolve("Enum.PlayerInteractionType")
  if type(types) == "table" and not Compat.isSecret(kind) and kind == types.Banker then
    opened()
  end
end

function handlers.PLAYER_INTERACTION_MANAGER_FRAME_HIDE(kind)
  local types = Compat.resolve("Enum.PlayerInteractionType")
  if type(types) == "table" and not Compat.isSecret(kind) and kind == types.Banker then
    closed()
  end
end

local frame

local function applySwitches()
  local wanted = Act.enabled("bankList")
  if wanted and not frame then
    frame = Act.newEventFrame("bank", handlers)
  end
  Act.setEvents(frame, EVENTS, wanted)
  Bank.registered = wanted and frame ~= nil
  if not wanted then
    Bank.open = false
    Bank.generation = Bank.generation + 1
    Dock.hide("bank")
  end
end

Act.onSwitch(function(name)
  if name == "bankList" then
    applySwitches()
  end
end)

ns.addHook("init", applySwitches)

-- Ändert sich der Bestand (die Funde werden neu gerechnet), während das Fenster offen ist: Feld auffrischen.
-- Das fängt auch den Fall ab, dass das Lesen von Bank oder Post erst nach dem ersten Hinsehen fertig wird.
ns.Treasures.addListener(function()
  if Bank.open and Bank.shownOnce then
    Bank.recheck(0.3)
  end
end)
