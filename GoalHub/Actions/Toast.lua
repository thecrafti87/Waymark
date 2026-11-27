local ADDON, ns = ...

-- Hinweis bei neuem Schatz (0.4.0): ein kleines Feld oben in der Mitte, 5 Sekunden lang, Klick öffnet "Schätze".
-- Nur wenn nach einer Neuauswertung ein Fund auftaucht, den es vorher nicht gab: nicht beim Einloggen,
-- nicht nach dem Öffnen von Bank oder Post, nicht für Ausgeblendete. Höchstens einer alle 10 Sekunden
-- (mehrere werden zusammengefasst). Im Kampf wird gewartet. Das Feld ändert nichts im Spiel.

local Compat = ns.Compat
local L = ns.L
local Act = ns.Act
local Treasures = ns.Treasures
local Theme = ns.Theme
local Skin = ns.Skin

local Toast = { known = nil, pending = {}, lastShown = nil, waiting = false, generation = 0 }
ns.Toast = Toast

local SHOW_SECONDS = 5
local MIN_GAP = 10
local ui

local function keyOf(find)
  return Treasures.ignoreKey(find)
end

local function now()
  return GetTime()
end

local function build()
  local frame = CreateFrame("Button", "GoalHubToast", UIParent)
  frame:SetSize(380, 44)
  frame:SetPoint("TOP", UIParent, "TOP", 0, -90)
  pcall(frame.SetFrameStrata, frame, "HIGH")
  frame:EnableMouse(true)
  Theme.window(frame, { alpha = 0.95, noFade = true }) -- "Dunkel": dunkler Grund, helle Schrift
  local text = Theme.text(frame, "line")
  text:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -6)
  text:SetWidth(360)
  text:SetHeight(32)
  pcall(text.SetJustifyH, text, "LEFT")
  pcall(text.SetWordWrap, text, true)
  -- Ein Klick öffnet "Schätze" (nur Anzeige, nichts im Spiel wird verändert)
  frame:SetScript("OnClick", Act.click(function()
    ns.safe("toast:click", function()
      frame:Hide()
      if ns.Hub then
        ns.Hub.show()
        ns.Hub.setTab("treasures")
      end
    end)
  end))
  frame:Hide()
  return { frame = frame, text = text, fade = Theme.fadeIn(frame, 0.25) }
end

local function hide()
  Toast.generation = Toast.generation + 1
  if ui then
    ui.frame:Hide()
  end
end

-- Zeigt den Hinweis für die vorgemerkten neuen Funde
local function show()
  local list = Toast.pending
  Toast.pending = {}
  if #list == 0 or ns.inCombat() or not Act.enabled("toast") then
    return
  end
  if not ui then
    ui = build()
    Toast.ui = ui
  end
  if #list == 1 then
    ui.text:SetText(string.format(L.toastOne, list[1].title or "?", list[1].reason or ""))
  else
    ui.text:SetText(string.format(L.toastMany, #list))
  end
  ui.frame:Show()
  ui.fade()
  Toast.shows = (Toast.shows or 0) + 1
  Toast.lastShown = now()
  Toast.generation = Toast.generation + 1
  local generation = Toast.generation
  ns.after(SHOW_SECONDS, function()
    if generation == Toast.generation and ui then
      ui.frame:Hide()
    end
  end)
end

-- Wartet, bis die Sperre von 10 Sekunden um ist, und zeigt dann alles Vorgemerkte zusammen
local function schedule()
  if Toast.waiting or #Toast.pending == 0 then
    return
  end
  local wait = 0
  if Toast.lastShown then
    wait = math.max(0, MIN_GAP - (now() - Toast.lastShown))
  end
  if wait <= 0 and not ns.inCombat() then
    show()
    return
  end
  Toast.waiting = true
  local function later()
    Toast.waiting = false
    if ns.inCombat() then
      ns.afterCombat(schedule)
    else
      schedule()
    end
  end
  if not ns.after(math.max(wait, 0.5), later) then
    Toast.waiting = false
  end
end

-- Neue Funde gegenüber dem letzten Stand suchen. Der erste Stand nach dem Einloggen und jeder Stand nach dem
-- Öffnen von Bank oder Post wird nur übernommen (quietPending).
function Toast.evaluate(force)
  if not Act.enabled("toast") then
    return
  end
  if ns.inCombat() then
    ns.afterCombat(function()
      Toast.evaluate(true) -- im Kampf wird gewartet
    end)
    return
  end
  Toast.lastEval = GetTime()
  local finds = Treasures.find()
  local current = {}
  local fresh = {}
  for _, find in ipairs(finds) do
    if find.action ~= "shopping" and find.action ~= "sellother" and find.rule ~= "obsolete" then -- "Dir fehlt ...", "Kann weg" und Wertvolles bei anderen Charakteren sind keine neuen Schätze
      local key = keyOf(find)
      current[key] = true
      if Toast.known and not Toast.known[key] then
        fresh[#fresh + 1] = find
      end
    end
  end
  local quiet = Toast.known == nil or Toast.quietPending
  Toast.quietPending = false
  Toast.known = current
  if quiet then
    return
  end
  for _, find in ipairs(fresh) do
    Toast.pending[#Toast.pending + 1] = { title = find.title, reason = find.reason }
  end
  schedule()
end

-- Frühestens 5 Sekunden nach der letzten Bestandsänderung und höchstens alle 15 Sekunden auswerten
-- (beim Farmen ändert sich der Bestand ständig; die Regeln rechnen sonst jedes Mal alles neu).
local SETTLE_SECONDS = 5
local EVAL_GAP = 15

local function scheduleEvaluation()
  local now = GetTime()
  local wait = math.max(SETTLE_SECONDS - (now - (Toast.dirtyAt or now)), 0.5)
  if Toast.lastEval then
    wait = math.max(wait, EVAL_GAP - (now - Toast.lastEval))
  end
  ns.schedule("toast", wait, function()
    if GetTime() - (Toast.dirtyAt or 0) < SETTLE_SECONDS then
      scheduleEvaluation() -- inzwischen hat sich der Bestand wieder geändert
      return
    end
    Toast.evaluate(true)
  end)
end

-- Welche gelesenen Teile die Funde verändern können (nicht: Geld und Grunddaten)
local RELEVANT = { bags = true, equipped = true, recipes = true, professions = true, quests = true, bank = true, mail = true }

function Toast.touch()
  if not Act.enabled("toast") then
    return
  end
  local changed = ns.Snapshot and ns.Snapshot.lastChanged
  if not changed then
    return -- nur echte Bestandsänderungen (nicht Sprach- oder Einstellungswechsel)
  end
  local relevant = false
  for name in pairs(RELEVANT) do
    if changed[name] then
      relevant = true
    end
  end
  if not relevant then
    return -- reine Geld-Änderung
  end
  if changed.bank or changed.mail or changed.login then
    Toast.quietPending = true -- Einloggen, Bank oder Post: was dort liegt, war schon vorher da
  end
  Toast.dirtyAt = GetTime()
  scheduleEvaluation()
end

-- Der Spieler hat selbst etwas verändert (z. B. Ausgeblendete zurückgeholt): der nächste Stand gilt als bekannt
function Toast.rebase()
  Toast.known = nil
  Toast.pending = {}
end

Treasures.addListener(function()
  Toast.touch()
end)

ns.addHook("combatStart", function()
  hide() -- im Kampf bleibt das Feld zu; was vorgemerkt ist, kommt nach dem Kampf
end)

Act.onSwitch(function(name, on)
  if name == "toast" then
    Toast.known = nil -- beim Einschalten gilt der aktuelle Stand als bekannt
    Toast.pending = {}
    Toast.quietPending = false
    if not on then
      hide()
    end
  end
end)

---------------------------------------------------------------------------
-- Meldung "Ziel erreicht" (0.6.0): ein Feld in der Bildschirmmitte, 5 Sekunden lang, Klick öffnet den Reiter "Stand".
-- Es hat mit dem Schalter der Schatz-Hinweise nichts zu tun (den steuert settings.goals.celebrate, siehe GoalBar.lua).
-- Mehrere Meldungen kurz hintereinander kommen nacheinander. Im Kampf wird gewartet; das Feld ändert nichts im Spiel.
---------------------------------------------------------------------------

local goalUi
local goalQueue = {}
local goalShowing = false
local goalCurrent -- die Meldung ({ text, name }), die gerade zu sehen ist
local goalGeneration = 0

local function buildGoalToast()
  local warm = Theme.warm()
  local frame = CreateFrame("Button", "GoalHubGoalToast", UIParent)
  frame:SetSize(380, warm and 56 or 44)
  frame:SetPoint("CENTER", UIParent, "CENTER", 0, 160)
  pcall(frame.SetFrameStrata, frame, "HIGH")
  frame:EnableMouse(true)
  local ui = { frame = frame }
  -- Dunkel (0.10.1 nach Prüfung): entweder die Erfolgsgrafik des Spiels (dunkel, helle Schrift) ODER der Flächen-Baukasten (helle Schrift),
  -- nie beides übereinander: ohne die Grafik fällt die Meldung auf die dunkle Fläche mit Metallrahmen zurück
  local withArt = Theme.book() and Skin ~= nil and Skin.has(Skin.atlas.toastBg) == true
  local win = Theme.window(frame, { alpha = 0.95, bgRole = "toastGoal", noFade = true, bare = withArt })
  ui.win = win
  ui.withArt = withArt
  if warm then
    -- Modern warm: links ein Symbol (grüner Verlauf mit Haken), darüber klein "ZIEL ERREICHT", darunter der Name
    ui.badge = Theme.badge(frame, 38)
    ui.badge:SetPoint("LEFT", frame, "LEFT", 10, 0)
    ui.caption = Theme.text(frame, "section")
    ui.caption:SetPoint("TOPLEFT", frame, "TOPLEFT", 58, -10)
    ui.caption:SetWidth(310)
    ui.text = Theme.text(frame, "big")
    ui.text:SetPoint("TOPLEFT", frame, "TOPLEFT", 58, -25)
    ui.text:SetWidth(310)
    pcall(ui.text.SetWordWrap, ui.text, false)
    pcall(ui.text.SetMaxLines, ui.text, 1)
    if withArt then
      -- Dunkel: Erfolgs-Hintergrund, Glanz-Wischer und Funkeln (Skin.toast); heller Text auf dem dunklen Grund
      ui.art = Skin.toast(frame, ui.badge)
      Compat.callMethod(ui.caption, "SetFontObject", Theme.font("toastCaption"))
      Compat.callMethod(ui.text, "SetFontObject", Theme.font("toastBig"))
    end
  else
    ui.text = Theme.text(frame, "rowTitle")
    ui.text:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -6)
    ui.text:SetWidth(360)
    ui.text:SetHeight(32)
    pcall(ui.text.SetJustifyH, ui.text, "LEFT")
    pcall(ui.text.SetWordWrap, ui.text, true)
  end
  frame:SetScript("OnClick", Act.click(function()
    ns.safe("toast:goalclick", function()
      frame:Hide()
      if ns.Hub then
        ns.Hub.show()
        ns.Hub.setTab("stock")
      end
    end)
  end))
  ui.fade = Theme.fadeIn(frame, 0.25)
  frame:Hide()
  return ui
end

local showNextGoal

local function finishGoalToast(generation)
  if generation ~= goalGeneration then
    return
  end
  if goalUi then
    goalUi.frame:Hide()
  end
  goalShowing = false
  goalCurrent = nil
  if #goalQueue > 0 then
    showNextGoal()
  end
end

showNextGoal = function()
  if goalShowing or #goalQueue == 0 then
    return
  end
  if ns.inCombat() then
    ns.afterCombat(showNextGoal) -- im Kampf bleibt das Feld zu
    return
  end
  if not goalUi then
    goalUi = buildGoalToast()
    Toast.goalUi = goalUi
  end
  local item = table.remove(goalQueue, 1)
  goalCurrent = item
  if goalUi.caption then
    goalUi.caption:SetText(L.goalReachedCaps)
    goalUi.text:SetText(item.name or item.text)
  else
    goalUi.text:SetText(item.text)
  end
  goalUi.frame:Show()
  goalUi.fade()
  if goalUi.art then
    goalUi.art.play() -- Glanz und Funkeln (nur mit "Effekte")
  end
  goalShowing = true
  Toast.goalShows = (Toast.goalShows or 0) + 1
  goalGeneration = goalGeneration + 1
  local generation = goalGeneration
  if not ns.after(SHOW_SECONDS, function()
    finishGoalToast(generation)
  end) then
    goalShowing = false -- ohne Zeitgeber bleibt das Feld stehen, bis die nächste Meldung kommt
  end
end

-- Zeigt eine Meldung (Text aus Locale.lua, fertig zusammengesetzt). name (freiwillig): nur der Name des Ziels; "Modern warm" zeigt
-- ihn unter der Überschrift "ZIEL ERREICHT", klassisch steht der ganze Text da.
function Toast.goal(text, name)
  if type(text) ~= "string" or text == "" then
    return
  end
  goalQueue[#goalQueue + 1] = { text = text, name = (type(name) == "string" and name ~= "") and name or nil }
  showNextGoal()
end

ns.addHook("combatStart", function()
  if goalUi then
    if goalShowing and goalCurrent then
      table.insert(goalQueue, 1, goalCurrent) -- der gezeigte Toast kommt nach dem Kampf noch einmal
    end
    goalCurrent = nil
    goalUi.frame:Hide()
    goalGeneration = goalGeneration + 1
    goalShowing = false
  end
end)

ns.addHook("combatEnd", function()
  showNextGoal()
end)

---------------------------------------------------------------------------
-- Kleine Meldung (0.7.1): eine Zeile oben in der Mitte, 4 Sekunden lang, ohne Klick (zum Beispiel "EXP-Buff Essen ist abgelaufen").
-- Nicht der große Toast "Ziel erreicht". Mehrere Meldungen kommen nacheinander. Im Kampf bleibt das Feld zu und wartet;
-- was gerade zu sehen war, kommt nicht noch einmal. Das Feld ändert nichts im Spiel und fängt keine Mausklicks.
---------------------------------------------------------------------------

local NOTE_SECONDS = 4
local noteUi
local noteQueue = {}
local noteShowing = false
local noteCurrent
local noteGeneration = 0

local function buildNote()
  local frame = CreateFrame("Frame", "GoalHubNote", UIParent)
  frame:SetSize(360, 26)
  frame:SetPoint("TOP", UIParent, "TOP", 0, -150)
  pcall(frame.SetFrameStrata, frame, "HIGH")
  frame:EnableMouse(false)
  local win = Theme.window(frame, { alpha = 0.95, noFade = true })
  local text = Theme.text(frame, "line")
  text:SetPoint("LEFT", frame, "LEFT", 10, 0)
  text:SetWidth(340)
  pcall(text.SetJustifyH, text, "LEFT")
  pcall(text.SetWordWrap, text, false)
  pcall(text.SetMaxLines, text, 1)
  frame:Hide()
  return { frame = frame, text = text, win = win, fade = Theme.fadeIn(frame, 0.25) }
end

local showNextNote

local function finishNote(generation)
  if generation ~= noteGeneration then
    return
  end
  if noteUi then
    noteUi.frame:Hide()
  end
  noteShowing = false
  noteCurrent = nil
  if #noteQueue > 0 then
    showNextNote()
  end
end

showNextNote = function()
  if noteShowing or #noteQueue == 0 then
    return
  end
  if ns.inCombat() then
    ns.afterCombat(showNextNote) -- im Kampf bleibt das Feld zu
    return
  end
  if not noteUi then
    noteUi = buildNote()
    Toast.noteUi = noteUi
  end
  noteCurrent = table.remove(noteQueue, 1)
  noteUi.text:SetText(noteCurrent)
  noteUi.frame:Show()
  noteUi.fade()
  noteShowing = true
  Toast.noteShows = (Toast.noteShows or 0) + 1
  noteGeneration = noteGeneration + 1
  local generation = noteGeneration
  if not ns.after(NOTE_SECONDS, function()
    finishNote(generation)
  end) then
    noteShowing = false -- ohne Zeitgeber bleibt das Feld stehen, bis die nächste Meldung kommt
  end
end

-- Zeigt eine kleine Meldung (Text aus Locale.lua, fertig zusammengesetzt)
function Toast.note(text)
  if type(text) ~= "string" or text == "" then
    return
  end
  noteQueue[#noteQueue + 1] = text
  showNextNote()
end

ns.addHook("combatStart", function()
  if noteUi then
    noteCurrent = nil -- was zu sehen war, wurde gesehen: es kommt nicht noch einmal (je Ablauf höchstens eine Meldung)
    noteUi.frame:Hide()
    noteGeneration = noteGeneration + 1
    noteShowing = false
  end
end)

ns.addHook("combatEnd", function()
  showNextNote()
end)
