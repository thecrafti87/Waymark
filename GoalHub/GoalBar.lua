local ADDON, ns = ...

-- GoalBar (0.6.0 Teil B): die Leiste "Meine Ziele" am Bildschirmrand, ihr Rechtsklick-Menü, kleine Eingabefelder
-- (Notiz, Zielwert, Rückfrage) und die Meldungen zu erreichten Zielen (Toast, Ton, Chatzeilen).
--
-- Die Leiste ist ein eigenes Fenster. Sie hängt NICHT am Quest-Verfolger des Spiels (Gefahr von Fehlern bei geschützten Fenstern).
-- Sie bleibt im Kampf sichtbar, rechnet dort aber nichts neu: Aktualisiert wird höchstens einmal je Sekunde (ns.schedule), im Kampf
-- erst danach (ns.afterCombat). Titel, Notizen und Namen aus dem Spiel sind Nutzerinhalt und gehen nie durch L.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals
local Hub = ns.Hub
local Theme = ns.Theme
local Skin = ns.Skin
local kit = Hub.kit

local makeText = kit.makeText
local newButton, newEdit, setButtonText, attachTip = kit.newButton, kit.newEdit, kit.setButtonText, kit.attachTip

local Bar = {}
ns.GoalBar = Bar

local ui = {}
Bar.ui = ui

local WIDTH = 260 -- Breite der Leiste
local NARROW = 64 -- Breite der eingeklappten Leiste
local HEAD = 26
local INNER = WIDTH - 16
local LINE_H = 14 -- Höhe einer Textzeile der Leiste (11 Punkt)
local VALUE_H = 13 -- Höhe der Zeile mit der Zahl
local MAX_GOAL_ROWS = 15
local MAX_CARRY_ROWS = 4
local MAX_POOL = 40
local DEFAULT_ALPHA = 0.9

-- "Veredelt": Art eines Knopfes wechseln (Zeilen werden wiederverwendet); in den anderen Aussehen bleibt alles, wie es ist
local function buttonKind(button, kind)
  if Theme.refined() and button.goalhubKind ~= kind then
    button.goalhubKind = kind
    if button.goalhubRepaint then
      button:goalhubRepaint()
    end
  end
end

local function settings()
  return Hub.goalSettings()
end

local function flag(name, default)
  local value = settings()[name]
  if value == nil then
    return default
  end
  return value == true
end

local function number(name, default, min, max)
  local value = settings()[name]
  if type(value) ~= "number" or value ~= value then
    return default
  end
  return math.max(min, math.min(max, value))
end

local function barScale()
  return number("barScale", 1, 0.7, 1.5)
end

local function barAlpha()
  return number("barAlpha", DEFAULT_ALPHA, 0.3, 1)
end

---------------------------------------------------------------------------
-- Eingabefelder: Rückfrage, Notiz, Zielwert (ein Feld für alles, eigenes Fenster)
---------------------------------------------------------------------------

local dialog

local function dialogClose()
  if dialog then
    dialog.frame:Hide()
    dialog.onYes = nil
  end
end

local function dialogYes()
  if not dialog or not dialog.onYes then
    return
  end
  local text = dialog.edit:GetText()
  local err, errText = dialog.onYes(text)
  if err then
    dialog.error:SetText(errText or L[err] or L.goalErrParam) -- errText: ein fertiger Satz (zum Beispiel mit dem Mindestwert)
    return
  end
  dialogClose()
end

local function buildDialog()
  local frame = CreateFrame("Frame", "GoalHubGoalDialog", UIParent)
  frame:SetSize(360, 150)
  frame:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
  pcall(frame.SetFrameStrata, frame, "FULLSCREEN_DIALOG")
  frame:EnableMouse(true) -- fängt Klicks ab, sonst gehen sie zum Fenster darunter durch
  Theme.window(frame, { popup = true, alpha = 0.98 }) -- "Dunkel": dunkler Grund wie die Leiste, helle Schrift
  local d = { frame = frame }
  d.text = makeText(frame, "rowTitle")
  d.text:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -14)
  d.text:SetWidth(328)
  d.hint = makeText(frame, "line")
  d.hint:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -40)
  d.hint:SetWidth(328)
  d.edit = newEdit(frame, 328, 400, function()
    d.error:SetText("")
  end)
  d.edit:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -64)
  d.error = makeText(frame, "line")
  d.error:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -90)
  d.error:SetWidth(328)
  Theme.textColor(d.error, "error")
  d.edit:SetScript("OnEnterPressed", function()
    ns.safe("goalbar:dialog", dialogYes)
  end)
  d.yes = newButton(frame, 150, 24, dialogYes, "primary")
  d.yes:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 16, 12)
  d.no = newButton(frame, 150, 24, dialogClose)
  d.no:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -16, 12)
  frame:SetScript("OnHide", function()
    d.onYes = nil
  end)
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "GoalHubGoalDialog") -- Esc schließt das Feld
  end
  frame:Hide()
  return d
end

-- Öffnet das Feld. opts: text (Frage), hint (kleiner Satz darunter), edit (true = mit Eingabefeld), value (Vorgabe im Eingabefeld),
-- yes (Beschriftung), onYes(text) -> nil bei Erfolg oder ein Fehler-Schlüssel und optional ein fertiger Fehlersatz
-- (dann bleibt das Feld offen und der Satz steht rot da).
function Bar.dialog(opts)
  if not dialog then
    dialog = buildDialog()
    ui.dialog = dialog
  end
  dialog.text:SetText(opts.text or "")
  dialog.hint:SetText(opts.hint or "")
  dialog.error:SetText("")
  dialog.onYes = opts.onYes
  setButtonText(dialog.yes, opts.yes or L.btnOk)
  setButtonText(dialog.no, L.btnCancel)
  dialog.edit:SetShown(opts.edit == true)
  if opts.edit then
    dialog.edit:SetText(opts.value or "")
    Compat.callMethod(dialog.edit, "SetFocus")
  end
  dialog.frame:Show()
end

local function goalAndDef(uid)
  local goal = Goals.byUid(uid)
  return goal, goal and Goals.defs[goal.id] or nil
end

-- Kann der Zielwert dieses Ziels geändert werden? Nein bei Zielen ohne Zielwert und bei Rufzielen nach Stufe
-- (dort wählt man eine Stufe, keine Zahl: dafür legt man ein neues Ziel an).
local function targetEditable(goal, def)
  if not goal or not def or def.noTarget then
    return false
  end
  if goal.id == "reputation" and goal.span == "long" and goal.mode ~= "points" then
    return false
  end
  return true
end

local MONEY = { gold = true, goldfarm = true }

local function askNote(uid)
  local goal = goalAndDef(uid)
  if not goal then
    return
  end
  Bar.dialog({
    text = L.dlgNote, hint = L.dlgNoteHint, edit = true, value = goal.note or "", yes = L.btnSave,
    onYes = function(text)
      local ok, err = Goals.update(uid, { note = text })
      if not ok then
        return err or "goalErrNote"
      end
      Hub.refresh()
      Bar.refresh()
    end,
  })
end

local function askTarget(uid)
  local goal, def = goalAndDef(uid)
  if not targetEditable(goal, def) then
    return
  end
  local money = MONEY[goal.id] == true
  local value = tostring(math.floor((goal.target or 0) / (money and 10000 or 1)))
  Bar.dialog({
    text = L.dlgTarget, hint = money and L.dlgTargetGold or L.dlgTargetNumber, edit = true, value = value, yes = L.btnSave,
    onYes = function(text)
      -- Gold nur ganz: "2,5" oder "2.5" werden nicht still zu 25
      if money and string.find(text, "[%.,]") then
        return "goalErrGoldWhole"
      end
      local digits = string.gsub(text, "[^%d]", "")
      if digits == "" then
        return "goalErrNumber"
      end
      local ok, err = Goals.update(uid, { target = tonumber(digits) * (money and 10000 or 1) })
      if not ok then
        local lo = Goals.targetRange(uid)
        return err or "goalErrNumber", Goals.errorText(err or "goalErrNumber", lo, money)
      end
      Hub.refresh()
      Bar.refresh()
    end,
  })
end

-- Der Titel eines Ziels, wie die Liste ihn zeigt (für Rückfragen); der Text des Spielers bleibt, wie er ist
local function goalTitle(uid)
  for _, e in ipairs(Goals.list()) do
    if e.uid == uid and e.result and e.result.title and e.result.title ~= "" then
      return e.result.title
    end
  end
  local goal, def = goalAndDef(uid)
  return goal and (goal.text or (def and L[def.titleKey])) or ""
end

local function askRemove(uid)
  Bar.dialog({
    text = L.confirmRemoveGoal, hint = goalTitle(uid), yes = L.btnRemoveYes,
    onYes = function()
      Goals.removeUid(uid) -- ist das Ziel nicht mehr da, wird nichts entfernt
      Hub.refresh()
      Bar.refresh()
    end,
  })
end

---------------------------------------------------------------------------
-- Rechtsklick-Menü (eigenes Feld, kein UIDropDownMenu)
---------------------------------------------------------------------------

local menu

local function closeMenu()
  if menu then
    menu.frame:Hide()
    menu.catcher:Hide()
  end
end

local function buildMenu()
  local m = {}
  -- Ein unsichtbares Feld über dem ganzen Bildschirm: ein Klick daneben schließt das Menü
  m.catcher = CreateFrame("Button", nil, UIParent)
  m.catcher:SetAllPoints(UIParent)
  pcall(m.catcher.SetFrameStrata, m.catcher, "DIALOG")
  m.catcher:EnableMouse(true)
  pcall(m.catcher.RegisterForClicks, m.catcher, "LeftButtonUp", "RightButtonUp")
  m.catcher:SetScript("OnClick", closeMenu)
  m.frame = CreateFrame("Frame", "GoalHubGoalMenu", UIParent)
  m.frame:SetSize(210, 130)
  pcall(m.frame.SetFrameStrata, m.frame, "FULLSCREEN_DIALOG")
  m.frame:EnableMouse(true)
  Theme.window(m.frame, { popup = true, alpha = 0.98 })
  -- Esc oder jedes andere Schließen des Menüs nimmt auch das Klick-Fangfeld weg
  m.frame:SetScript("OnHide", function()
    m.catcher:Hide()
  end)
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "GoalHubGoalMenu")
  end
  m.title = makeText(m.frame, "rowTitle")
  m.title:SetPoint("TOPLEFT", m.frame, "TOPLEFT", Theme.book() and 14 or 8, Theme.book() and -10 or -8)
  m.title:SetWidth(Theme.book() and 182 or 194)
  pcall(m.title.SetMaxLines, m.title, 1)
  m.items = {}
  local actions = {
    favorite = function(uid)
      local goal = Goals.byUid(uid)
      if goal then
        Goals.update(uid, { favorite = not goal.favorite })
        Hub.refresh()
        Bar.refresh()
      end
    end,
    note = askNote,
    target = askTarget,
    loot = function(uid)
      local goal = Goals.byUid(uid)
      if goal then
        Goals.update(uid, { loot = goal.mode ~= "loot" })
        Hub.refresh()
        Bar.refresh()
      end
    end,
    gearedit = function(uid)
      if ns.GearPlanner then
        ns.GearPlanner.open(uid) -- 0.14.0: das Ausrüstungsset im Planer ändern
      end
    end,
    tell = function(uid)
      if ns.ShareWindow then
        ns.ShareWindow.openTell({ uid }) -- 0.17.0: Text zu diesem Ziel zum Weitersagen
      end
    end,
    remove = askRemove,
  }
  local entries = { { "favorite", "menuTipFavorite" }, { "note", "menuTipNote" }, { "target", "menuTipTarget" }, { "loot", "menuTipLoot" },
    { "gearedit", "menuTipGearEdit" }, { "tell", "menuTipTell" }, { "remove", "menuTipRemove" } }
  for index, entry in ipairs(entries) do
    local name, tipKey = entry[1], entry[2]
    local button = newButton(m.frame, Theme.book() and 182 or 194, 22, function()
      local uid = menu.uid
      closeMenu()
      if uid then
        actions[name](uid)
      end
    end)
    button:SetPoint("TOPLEFT", m.frame, "TOPLEFT", Theme.book() and 14 or 8, (Theme.book() and -32 or -26) - (index - 1) * 24)
    m.order = m.order or {}
    m.order[index] = name
    attachTip(button, function()
      return L[tipKey]
    end)
    m.items[name] = button
  end
  m.catcher:Hide()
  m.frame:Hide()
  return m
end

-- Öffnet das Menü zu einem Ziel (uid) an der Mauszeigerstelle
function Bar.openMenu(uid)
  local goal, def = goalAndDef(uid)
  if not goal then
    return
  end
  if not menu then
    menu = buildMenu()
    ui.menu = menu
  end
  menu.uid = uid
  menu.title:SetText(goal.text or (def and L[def.titleKey]) or "") -- der Text des Spielers bleibt, wie er ist
  setButtonText(menu.items.favorite, goal.favorite and L.menuFavoriteOff or L.menuFavoriteOn)
  setButtonText(menu.items.note, L.menuNote)
  setButtonText(menu.items.target, L.menuTarget)
  setButtonText(menu.items.remove, L.menuRemove)
  setButtonText(menu.items.loot, goal.mode == "loot" and L.menuLootOff or L.menuLootOn)
  setButtonText(menu.items.gearedit, L.menuGearEdit)
  setButtonText(menu.items.tell, L.menuTellOne)
  Compat.callMethod(menu.items.target, "SetEnabled", targetEditable(goal, def))
  -- 0.9.0: "Beute mit ihrem Wert" gibt es nur beim Ziel "Gold farmen"; sonst rücken die Knöpfe zusammen
  local shown = 0
  for _, name in ipairs(menu.order) do
    local button = menu.items[name]
    local visible = (name ~= "loot" or goal.id == "goldfarm") and (name ~= "gearedit" or (goal.id == "gearset" and goal.char == ns.charKey()))
    button:SetShown(visible)
    if visible then
      button:ClearAllPoints()
      button:SetPoint("TOPLEFT", menu.frame, "TOPLEFT", Theme.book() and 14 or 8, (Theme.book() and -32 or -26) - shown * 24)
      shown = shown + 1
    end
  end
  menu.frame:SetHeight((Theme.book() and 32 or 26) + shown * 24 + (Theme.book() and 14 or 8))
  menu.frame:ClearAllPoints()
  local x, y, scale = 500, 500, 1
  if Compat.has("GetCursorPosition") then
    local ok, cx, cy = pcall(GetCursorPosition)
    if ok and type(cx) == "number" and type(cy) == "number" then
      x, y = cx, cy
    end
  end
  local okScale, effective = pcall(UIParent.GetEffectiveScale, UIParent)
  if okScale and type(effective) == "number" and effective > 0 then
    scale = effective
  end
  menu.frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale, y / scale)
  menu.catcher:Show()
  menu.frame:Show()
end

---------------------------------------------------------------------------
-- Die Leiste
---------------------------------------------------------------------------

local pool = {}
ui.rows = pool

local function startMoving()
  if flag("barLocked", false) or not ui.frame then
    return
  end
  Compat.callMethod(ui.frame, "StartMoving")
end

local function savePosition()
  if not ui.frame then
    return
  end
  Compat.callMethod(ui.frame, "StopMovingOrSizing")
  local ok, point, _, relative, x, y = pcall(ui.frame.GetPoint, ui.frame)
  if ok and type(point) == "string" and type(x) == "number" and type(y) == "number" and ns.db then
    settings().barPoint = { point = point, rel = type(relative) == "string" and relative or point, x = x, y = y }
  end
end

function Bar.place()
  if not ui.frame then
    return
  end
  ui.frame:ClearAllPoints()
  local saved = settings().barPoint
  if type(saved) == "table" and type(saved.point) == "string" then
    ui.frame:SetPoint(saved.point, UIParent, saved.rel or saved.point, saved.x or 0, saved.y or 0)
  else
    -- am rechten Rand, 300 Punkte unter dem oberen Rand
    ui.frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -12, -300)
  end
end

-- Setzt die Leiste an den Ausgangsort zurück (Größe und Deckkraft bleiben)
function Bar.resetPosition()
  settings().barPoint = nil
  Bar.place()
end

-- Eine Zeile aus dem Vorrat: Symbol, Titel (bis zu zwei Zeilen), Zahl, Balken, graue Zeile, zwei kleine Knöpfe (Zähler oder
-- Wieder aufnehmen / Weg damit), ein Kästchen (Häkchen) und im eingeklappten Zustand Symbol und Prozent. Die Höhe rechnet sich beim
-- Füllen aus den Texthöhen (0.7.0: lange Titel werden nicht mehr abgeschnitten).
local function newRow()
  local row = CreateFrame("Button", nil, ui.frame)
  row:SetSize(INNER, 24)
  pcall(row.RegisterForClicks, row, "LeftButtonUp", "RightButtonUp")
  row:RegisterForDrag("LeftButton")
  row:SetScript("OnDragStart", startMoving)
  row:SetScript("OnDragStop", savePosition)
  Theme.rowHover(row)
  if Theme.book() then
    -- Dunkel: Abschnittsüberschriften als farbiger Balken (Skin.section), Breite wie die Zeile
    row.section = Skin.section(row, "", nil, "green")
    row.section:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.section:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
    row.section:SetHeight(20) -- überall gleich hoch (Hauptfenster, Leiste, Charakterspalte)
    row.section:Hide()
  end
  row.icon = Theme.icon(row, 16)
  row.title = makeText(row, "line") -- Nutzerinhalt (Titel, Text und Namen aus dem Spiel): nie durch L
  row.title:SetPoint("TOPLEFT", row, "TOPLEFT", 2, 0)
  row.title:SetWidth(INNER - 4)
  pcall(row.title.SetWordWrap, row.title, true)
  pcall(row.title.SetMaxLines, row.title, 2)
  row.value = makeText(row, "line")
  row.value:SetPoint("TOPRIGHT", row, "TOPRIGHT", -2, 0)
  row.value:SetWidth(110)
  row.value:SetJustifyH("RIGHT")
  row.barObj = Theme.bar(row, INNER - 4, Theme.warm() and 5 or 6)
  row.barObj:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -15)
  row.barBg, row.bar = row.barObj, row.barObj.fill
  row.detail = makeText(row, "note")
  row.detail:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -23)
  row.detail:SetWidth(INNER - 4)
  pcall(row.detail.SetWordWrap, row.detail, true)
  pcall(row.detail.SetMaxLines, row.detail, 2)
  row.pct = makeText(row, "line")
  row.act = {}
  row.btnA = newButton(row, 22, 16, function()
    if row.act.a then
      row.act.a()
    end
  end, "small")
  row.btnB = newButton(row, 22, 16, function()
    if row.act.b then
      row.act.b()
    end
  end, "small")
  row.check = kit.newCheck(row, function()
    if row.act.check then
      row.act.check()
    end
  end)
  row.check:SetSize(Theme.warm() and 14 or 20, Theme.warm() and 14 or 20)
  row.check:SetPoint("TOPRIGHT", row, "TOPRIGHT", Theme.warm() and -2 or 2, Theme.warm() and -1 or 3)
  -- Tooltips: Zeile (Klick und Rechtsklick erklären sich dort), kleine Knöpfe
  attachTip(row, function()
    return row.tip and row.tip() or nil
  end)
  attachTip(row.btnA, function()
    return row.tipA
  end)
  attachTip(row.btnB, function()
    return row.tipB
  end)
  attachTip(row.check, function()
    return L.barTipCheck
  end)
  row:SetScript("OnClick", function(_, button)
    ns.safe("goalbar:click", function()
      if row.onClick then
        row.onClick(button)
      end
    end)
  end)
  row:Hide()
  return row
end

local function rowAt(index)
  if index > MAX_POOL then
    return nil
  end
  if not pool[index] then
    pool[index] = newRow()
  end
  return pool[index]
end

local function resetRow(row)
  row.onClick, row.tip, row.tipA, row.tipB = nil, nil, nil, nil
  row.act = {}
  Theme.setFont(row.title, "line")
  Theme.textColor(row.title, "text")
  row.title:SetWidth(INNER - 4)
  pcall(row.title.SetMaxLines, row.title, 2)
  Theme.textColor(row.value, "valueText")
  row.value:SetText("")
  Theme.textColor(row.detail, "detail")
  row.detail:SetText("")
  row.detail:Hide()
  row.barBg:Hide()
  row.icon:Hide()
  if row.section then
    row.section:Hide()
  end
  row.title:SetAlpha(1)
  row.value:SetAlpha(1)
  row.pct:SetText("")
  row.btnA:Hide()
  buttonKind(row.btnA, "small")
  row.btnB:Hide()
  if Theme.book() then
    Skin.symbolize(row.btnB, nil) -- Zeilen werden wiederverwendet: ein Symbolknopf (Kreuz bei "Gestern offen") wird wieder ein Textknopf
    row.btnB.goalhubHot = nil
    row.btnA:SetHeight(16)
  end
  row.check:Hide()
  row.goalhubNoHover = nil
  if row.goalhubHoverOff then
    row.goalhubHoverOff()
  end
  row:SetWidth(INNER)
  -- Die Plätze der Teile gehen zurück auf die Vorgabe (eine Zeile aus dem Vorrat diente vielleicht als "Gestern offen")
  row.title:ClearAllPoints()
  row.title:SetPoint("TOPLEFT", row, "TOPLEFT", 2, 0)
  row.detail:ClearAllPoints()
  row.detail:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -23)
  row.detail:SetWidth(INNER - 4)
  row.value:ClearAllPoints()
  row.value:SetPoint("TOPRIGHT", row, "TOPRIGHT", -2, 0)
  row.value:SetWidth(110)
end

-- Höhe eines Textes nach SetWidth und SetText (mindestens eine Zeile)
local function textHeight(fs, minimum)
  local height = fs:GetStringHeight()
  if type(height) ~= "number" or height ~= height or height <= 0 then
    height = minimum or LINE_H
  end
  return math.max(minimum or LINE_H, math.ceil(height))
end

-- Die graue Zeile: das, was die Art selbst sagt (z. B. "netto heute: +41 g"), sonst der nächste offene Schritt
local function detailLine(result)
  if result.unavailable then
    return L[result.unavailable]
  end
  if result.detail then
    return result.detail
  end
  -- Reine Hinweisschritte (info, z. B. die Wege zum Ruf) sind keine Schritte zum Abarbeiten: sie zählen nicht mit
  local steps = {}
  for _, step in ipairs(result.steps or {}) do
    if not step.info then
      steps[#steps + 1] = step
    end
  end
  for index, step in ipairs(steps) do
    if not step.done and not step.later and not step.blocked then
      if #steps > 1 then
        return string.format(L.barStepOf, index, #steps, step.title or "")
      end
      return string.format(L.barStepNext, step.title or "")
    end
  end
  return nil
end

-- Der nächste offene Schritt (derselbe wie in detailLine), oder nil
local function nextStepOf(result)
  for _, step in ipairs(result.steps or {}) do
    if not step.info and not step.done and not step.later and not step.blocked then
      return step
    end
  end
  return nil
end

local function goalTip(e)
  return function()
    local lines = { e.result.title or "", e.def and L[e.def.explainKey] or "" }
    if e.result.summary then
      lines[#lines + 1] = e.result.summary
    end
    -- 0.13.0: die Restzeit mit ihrer Grundlage (bei zu wenig Daten der Hinweis)
    if ns.Eta then
      local _, etaTips = ns.Eta.display(e)
      for _, text in ipairs(etaTips or {}) do
        lines[#lines + 1] = text
      end
    end
    local nextStep = (not e.result.unavailable and not e.result.detail) and nextStepOf(e.result) or nil
    if nextStep and nextStep.manual then
      lines[#lines + 1] = L.barManualHint -- 0.12.0 (Fassung 2): ein Schritt von Hand wird im Fenster abgehakt, nicht in der Leiste
    end
    if e.note and e.note ~= "" then
      lines[#lines + 1] = string.format(L.goalNoteLine, e.note) -- die Notiz gehört dem Spieler
    end
    lines[#lines + 1] = L.barTipGoal
    return lines
  end
end

local function fillGoal(row, e)
  local result = e.result
  local progress = Goals.clamp01(result.progress)
  local warm = Theme.warm()
  local id = e.goal.id
  local iconWidth = (warm and e.def and e.def.icon) and 22 or 0 -- das Symbol der Art (nur "warm")
  local width = INNER - 4 - iconWidth -- Breite des Titels
  if iconWidth > 0 then
    row.icon:ClearAllPoints()
    row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -1)
    row.icon:SetTexture(e.def.icon)
    row.icon:Show()
  end
  -- Zahl: eigener Text; Zähler tragen "-" und "+", Häkchen ein Kästchen statt der Zahl
  local valueText
  if id == "check" then
    valueText = nil
  elseif id == "counter" then
    valueText = result.valueText or ""
  else
    valueText = result.valueText or string.format(L.goalPercent, math.floor(progress * 100 + 0.5))
  end
  if result.unavailable and id ~= "check" then
    valueText = "-"
  end
  -- Titel zuerst in voller Breite messen (bis zu zwei Zeilen); passen Titel und Zahl auf eine Zeile, steht die Zahl rechts daneben,
  -- sonst in einer eigenen Zeile unter dem Titel. Lange Zahlen verdrängen den Titel nie.
  local titleWidth = (id == "check") and (width - 20) or width
  row.title:ClearAllPoints()
  row.title:SetPoint("TOPLEFT", row, "TOPLEFT", 2 + iconWidth, 0)
  row.title:SetWidth(titleWidth)
  row.title:SetText(result.title or "")
  local titleHeight = textHeight(row.title)
  local y = titleHeight + 1
  if id == "check" then
    -- Häkchen: Kästchen an der Zeile statt einer Zahl
    row.check:Show()
    kit.setChecked(row.check, result.done)
    row.act.check = function()
      Goals.update(e.uid, { checked = not (e.goal.checked == true) })
      Bar.refresh()
    end
  elseif id == "counter" then
    -- Zähler: Zahl links der Knöpfe "-" und "+", in einer eigenen Zeile unter dem Titel
    row.value:ClearAllPoints()
    row.value:SetPoint("TOPRIGHT", row, "TOPRIGHT", -48, -y)
    row.value:SetWidth(width - 46)
    row.value:SetText(valueText)
    row.btnA:SetSize(20, 16)
    row.btnB:SetSize(20, 16)
    row.btnA:ClearAllPoints()
    row.btnB:ClearAllPoints()
    row.btnA:SetPoint("TOPRIGHT", row, "TOPRIGHT", -24, -y + 1)
    row.btnB:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, -y + 1)
    setButtonText(row.btnA, "-")
    setButtonText(row.btnB, "+")
    row.btnA:Show()
    row.btnB:Show()
    row.tipA, row.tipB = L.barTipMinus, L.barTipPlus
    row.act.a = function()
      Goals.adjustCount(e.uid, -1)
      Bar.refresh()
    end
    row.act.b = function()
      Goals.adjustCount(e.uid, 1)
      Bar.refresh()
    end
    y = y + 17
  else
    row.value:SetWidth(INNER - 4)
    row.value:SetText(valueText)
    local valueWidth = row.value:GetStringWidth()
    if type(valueWidth) ~= "number" or valueWidth ~= valueWidth then
      valueWidth = 60
    end
    if titleHeight <= LINE_H and row.title:GetStringWidth() + 8 + valueWidth <= titleWidth then
      -- eine Zeile für beides
      row.value:ClearAllPoints()
      row.value:SetPoint("TOPRIGHT", row, "TOPRIGHT", -2, 0)
      row.value:SetWidth(valueWidth + 2)
      row.title:SetWidth(titleWidth - valueWidth - 8)
      y = titleHeight + 2
    else
      row.value:ClearAllPoints()
      row.value:SetPoint("TOPRIGHT", row, "TOPRIGHT", -2, -y)
      y = y + VALUE_H + 1
    end
  end
  if result.done then
    Theme.textColor(row.title, "doneText")
    Theme.textColor(row.value, "doneText")
  end
  if iconWidth > 0 and y < 18 then
    y = 18 -- der Balken beginnt unter dem 16-px-Symbol (das bei -1 sitzt), er ueberdeckt es nie
  end
  row.barObj:ClearAllPoints()
  row.barObj:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -y)
  row.barObj:SetProgress(progress, result.done)
  row.barObj:Show()
  y = y + (warm and 5 or 6) + 3
  local detail = detailLine(result)
  -- 0.13.0: die Restzeit hängt hinten an der grauen Zeile (nur mit genug Daten, sonst steht der Hinweis im Tooltip)
  local etaText, etaTips, etaCompact
  if ns.Eta then
    etaText, etaTips, etaCompact = ns.Eta.display(e)
  end
  if etaText then
    if not detail then
      detail = etaText
    else
      -- wird die Zeile dadurch zu lang, fällt die Klammer mit den Abenden weg
      local joined = detail .. " · " .. etaText
      if ns.textLength(joined) > 70 and etaCompact then -- 0.14.1: nach Zeichen, nicht nach Bytes (ein Umlaut zählt einmal)
        joined = detail .. " · " .. etaCompact
      end
      detail = joined
    end
  end
  if detail then
    row.detail:ClearAllPoints()
    row.detail:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -y)
    row.detail:SetText(detail)
    row.detail:Show()
    y = y + textHeight(row.detail, 12) + 2
  end
  row:SetHeight(y + 2)
  row.tip = goalTip(e)
  row.onClick = function(button)
    if button == "RightButton" then
      Bar.openMenu(e.uid)
    else
      Hub.showGoal(e.uid)
    end
  end
end

local function fillCarry(row, item)
  buttonKind(row.btnA, "primary") -- "Veredelt": "Wieder aufnehmen" ist die Hauptaktion (rot)
  row.title:SetWidth(INNER - 4)
  row.title:SetText(item.title or "")
  local y = textHeight(row.title) + 1
  row.detail:ClearAllPoints()
  row.detail:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -y)
  row.detail:SetText(item.unavailable and L[item.unavailable] or item.summary or "")
  row.detail:Show()
  y = y + textHeight(row.detail, 12) + 3
  local book = Theme.book()
  local buttonH = book and Skin.METRIC.symbol or 16
  row.btnA:SetSize(116, buttonH)
  row.btnB:SetSize(80, 16)
  row.btnA:ClearAllPoints()
  row.btnB:ClearAllPoints()
  row.btnA:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -y)
  row.btnB:SetPoint("LEFT", row.btnA, "RIGHT", book and Skin.METRIC.crossGap or 4, 0)
  setButtonText(row.btnA, L.btnResume)
  setButtonText(row.btnB, L.btnCarryDrop)
  if book then
    -- 0.10.1 nach Prüfung: "Wieder aufnehmen" bleibt Textknopf, "Weg damit" ist ein Symbolknopf (Kreuz) mit Tooltip und Rückfrage
    Skin.symbolize(row.btnB, "cross")
    row.btnB.goalhubHot = true
    row.btnB:goalhubRepaint()
  end
  row.btnA:Show()
  row.btnB:Show()
  row:SetHeight(y + buttonH + 2)
  row.tipA = L.tipResume
  row.tipB = book and { L.btnCarryDrop, L.tipCarryDrop } or L.tipCarryDrop
  row.act.a = function()
    local goal, err = Goals.resume(item.uid)
    if not goal then
      ns.print(L[err] or L.goalErrParam) -- zum Beispiel "Im Kampf geht das nicht"
    end
    Bar.refresh()
  end
  row.act.b = function()
    -- "Weg damit" verwirft das Ziel: in allen drei Aussehen dieselbe kurze Rückfrage (dieselbe wie im Reiter Stand)
    Bar.dialog({
      text = L.confirmCarryDrop, hint = item.title or "", yes = L.btnCarryDropYes,
      onYes = function()
        Goals.dismissCarry(item.uid)
        Bar.refresh()
      end,
    })
  end
  row.tip = function()
    return { item.title or "", L.carryExplain }
  end
end

-- Eine Zeile des Abschnitts "EXP-Buffs" (0.7.1): Symbol, ein Satz zum Zustand (grün: aktiv, gelb: fehlt oder läuft bald ab), darunter
-- eine graue Zeile, wenn es noch etwas zu sagen gibt. Nicht anklickbar; der Tooltip erklärt, wofür der Buff ist.
local XP_ICON_W = 22

local function fillXp(row, info)
  row.goalhubNoHover = true
  row.icon:ClearAllPoints()
  row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -1)
  row.icon:SetTexture(info.icon)
  row.icon:Show()
  row.title:ClearAllPoints()
  row.title:SetPoint("TOPLEFT", row, "TOPLEFT", 2 + XP_ICON_W, 0)
  row.title:SetWidth(INNER - 4 - XP_ICON_W)
  row.title:SetText(info.text)
  Theme.textColor(row.title, info.role)
  local y = math.max(textHeight(row.title), 18) + 1
  if info.detail then
    row.detail:ClearAllPoints()
    row.detail:SetPoint("TOPLEFT", row, "TOPLEFT", 2 + XP_ICON_W, -y)
    row.detail:SetWidth(INNER - 4 - XP_ICON_W)
    row.detail:SetText(info.detail)
    row.detail:Show()
    y = y + textHeight(row.detail, 12) + 2
  end
  row:SetHeight(y + 2)
  row.tip = function()
    return { info.name, info.explain }
  end
end

-- Zeilen der Leiste: { kind = "head" | "goal" | "carry" | "carryall" | "note" | "xp" | "xpnarrow", ... }
local function buildLines(narrow)
  local lines = {}
  local set = settings()
  local hideDone = set.hideDone == true
  local carry = Goals.carryEntries()
  local warm = Theme.warm()
  -- Ganz oben: EXP-Buffs beim Leveln (nur unter Stufe 60 und wenn der Schalter an ist; die Hilfe liefert sonst nichts)
  local xpRows, xpActive = nil, 0
  if ns.XpBuffs then
    xpRows, xpActive = ns.XpBuffs.rows()
  end
  if xpRows then
    local count = string.format("%d/%d", xpActive, #xpRows)
    if narrow then
      local tip = { string.format(L.xpHead, count), L.xpNarrowTip }
      for _, info in ipairs(xpRows) do
        tip[#tip + 1] = info.text
      end
      lines[#lines + 1] = { kind = "xpnarrow", text = string.format(L.xpNarrow, count), tip = tip }
    else
      local collapsed = set.xpCollapsed == true
      lines[#lines + 1] = { kind = "head", tone = "green", text = warm and L.xpHeadCaps or string.format(L.xpHead, count), count = warm and count or nil, toggle = true,
        toggleKey = "xpCollapsed", fold = collapsed and "closed" or "open", tip = { L.xpHeadTip } }
      if not collapsed then
        for _, info in ipairs(xpRows) do
          lines[#lines + 1] = { kind = "xp", info = info }
        end
      end
    end
  end
  if #carry > 0 then
    lines[#lines + 1] = { kind = "head", tone = "ochre", text = warm and L.carryHeadingCaps or L.carryHeading, count = warm and tostring(#carry) or nil, tip = L.carryExplain }
    for index, item in ipairs(carry) do
      if index <= MAX_CARRY_ROWS then
        lines[#lines + 1] = { kind = "carry", item = item }
      end
    end
    if #carry > MAX_CARRY_ROWS then
      lines[#lines + 1] = { kind = "note", text = string.format(L.barMoreCarry, #carry - MAX_CARRY_ROWS) }
    end
    if #carry > 1 then
      lines[#lines + 1] = { kind = "carryall" }
    end
  end
  local list = Goals.list()
  local today, long = {}, {}
  for _, e in ipairs(list) do
    if not (hideDone and e.result.done) then
      table.insert(e.span == "today" and today or long, e)
    end
  end
  -- Erreichte Ziele rutschen im Abschnitt nach unten (die Reihenfolge sonst bleibt)
  local function open(listOfGoals)
    local out = {}
    for _, e in ipairs(listOfGoals) do
      if not e.result.done then
        out[#out + 1] = e
      end
    end
    for _, e in ipairs(listOfGoals) do
      if e.result.done then
        out[#out + 1] = e
      end
    end
    return out
  end
  local shown, hidden = 0, 0
  local function add(listOfGoals)
    for _, e in ipairs(open(listOfGoals)) do
      if shown < MAX_GOAL_ROWS then
        shown = shown + 1
        lines[#lines + 1] = { kind = "goal", entry = e }
      else
        hidden = hidden + 1
      end
    end
  end
  local function doneCount(listOfGoals)
    local done = 0
    for _, e in ipairs(listOfGoals) do
      if e.result.done then
        done = done + 1
      end
    end
    return string.format("%d/%d", done, #listOfGoals)
  end
  if #today > 0 then
    lines[#lines + 1] = { kind = "head", tone = "green", text = warm and L.barTodayHeadCaps or L.barTodayHead, count = warm and doneCount(today) or nil, tip = L.spanTodayWhy }
    add(today)
  end
  if #long > 0 then
    local collapsed = set.longCollapsed == true and not narrow -- die schmale Leiste zeigt alle Ziele
    local longText = warm and L.spanLongCaps or L.spanLong
    if collapsed then
      longText = string.format(warm and L.barLongCollapsedCaps or L.barLongCollapsed, #long)
    end
    lines[#lines + 1] = { kind = "head", tone = "blue", text = longText, count = (warm and not collapsed) and doneCount(long) or nil, toggle = true,
      fold = collapsed and "closed" or "open", tip = { L.barTipLong } }
    if not collapsed then
      add(long)
    end
  end
  if hidden > 0 then
    lines[#lines + 1] = { kind = "note", text = string.format(L.barMoreGoals, hidden) }
  end
  if #list == 0 and #carry == 0 then
    lines[#lines + 1] = { kind = "empty", text = L.barEmpty, narrowText = L.barNarrowEmpty }
  elseif #today + #long == 0 and #list > 0 then
    lines[#lines + 1] = { kind = "empty", text = L.barAllDone, narrowText = L.barNarrowDone }
  end
  return lines, today, long
end

local function fillNarrow(row, e)
  row:SetHeight(20)
  row:SetWidth(NARROW - 12)
  row.title:SetText("")
  row.icon:ClearAllPoints()
  row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -2)
  if e.def and e.def.icon then
    row.icon:SetTexture(e.def.icon)
  else
    row.icon:SetTexture(nil)
  end
  row.icon:Show()
  row.pct:ClearAllPoints()
  row.pct:SetPoint("TOPLEFT", row, "TOPLEFT", 22, -4)
  row.pct:SetText(string.format(L.goalPercent, math.floor(Goals.clamp01(e.result.progress) * 100 + 0.5)))
  Theme.textColor(row.pct, e.result.done and "doneText" or "title")
  row.tip = goalTip(e)
  row.onClick = function(button)
    if button == "RightButton" then
      Bar.openMenu(e.uid)
    else
      Hub.showGoal(e.uid)
    end
  end
end

local function headClick(line)
  return function()
    if line.toggle then
      local key = line.toggleKey or "longCollapsed"
      settings()[key] = not (settings()[key] == true)
      Bar.refresh()
    end
  end
end

-- Zeichnet die Leiste neu (nicht im Kampf)
function Bar.render()
  local frame = ui.frame
  if not frame then
    return
  end
  local narrow = flag("barCollapsed", false)
  local lines = buildLines(narrow)
  local y = HEAD + 4
  local used = 0
  frame:SetWidth(narrow and NARROW or WIDTH)
  if narrow then
    -- schmale Leiste: ein Symbol und Prozent je Ziel
    local count = 0
    local carryCount = #Goals.carryOver()
    local function plainRow(text, tip, onClick, height)
      local row = rowAt(used + 1)
      if not row then
        return
      end
      used = used + 1
      resetRow(row)
      row:SetWidth(NARROW - 12)
      row:SetHeight(height)
      row.title:SetWidth(NARROW - 12)
      pcall(row.title.SetMaxLines, row.title, 2)
      row.title:SetText(text)
      Theme.textColor(row.title, "plain")
      row.tip = function()
        return tip
      end
      row.onClick = onClick
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, -y)
      row:Show()
      y = y + height + 4
    end
    local function openToday()
      Hub.show()
      Hub.setTab("today")
    end
    if carryCount > 0 then
      -- "Gestern offen" als Zahl-Zeile: ein Klick zeigt die Ziele im Fenster
      plainRow(string.format(L.barNarrowCarry, carryCount), { L.carryHeading, L.carryExplain }, openToday, 16)
    end
    for _, line in ipairs(lines) do
      if line.kind == "xpnarrow" then
        plainRow(line.text, line.tip, nil, 16)
      elseif line.kind == "empty" then
        plainRow(line.narrowText or line.text, line.text, function()
          if ns.GoalWizard then
            ns.GoalWizard.open()
          end
        end, 28)
      elseif line.kind == "goal" then
        local row = rowAt(used + 1)
        if row then
          used = used + 1
          resetRow(row)
          fillNarrow(row, line.entry)
          row:ClearAllPoints()
          row:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, -y)
          row:Show()
          y = y + 22
          count = count + 1
        end
      end
    end
    if count == 0 then
      y = y + 2
    end
  else
    for _, line in ipairs(lines) do
      local row = rowAt(used + 1)
      if not row then
        break
      end
      used = used + 1
      resetRow(row)
      if line.kind == "head" then
        row:SetHeight(Theme.book() and 22 or 18)
        row.goalhubNoHover = not line.toggle
        -- warm: Abschnittsschrift (Friz 10); klassisch wie 0.6.0 die Schrift der Zeilen (GameFontHighlightSmall) in Gold
        Theme.setFont(row.title, Theme.warm() and "section" or "line")
        Theme.textColor(row.title, "title")
        if line.count then
          row.title:SetWidth(INNER - 4 - 50)
          row.value:SetWidth(46)
          Theme.textColor(row.value, "muted")
          row.value:SetText(line.count)
        end
        pcall(row.title.SetMaxLines, row.title, 1)
        row.title:SetText(line.text)
        if row.section then
          -- Dunkel: Text und Zahl stehen im farbigen Balken
          row.title:SetAlpha(0) -- der Text bleibt (Probelauf, Tooltip), gezeigt wird der Balken
          row.value:SetAlpha(0)
          row.section:Set(line.text, line.count, line.tone)
          row.section:SetFold(line.toggle and line.fold or nil) -- Dreieck: zu (nach rechts) oder offen (nach unten), nur bei einklappbaren Abschnitten
          row.section:Show()
        end
        local tip = line.tip
        row.tip = function()
          return tip
        end
        if line.toggle then
          row.onClick = headClick(line)
        end
        y = y + 2
      elseif line.kind == "goal" then
        fillGoal(row, line.entry)
      elseif line.kind == "xp" then
        fillXp(row, line.info)
      elseif line.kind == "carry" then
        fillCarry(row, line.item)
      elseif line.kind == "carryall" then
        row:SetHeight(20)
        row.btnA:SetSize(150, 16)
        row.btnA:ClearAllPoints()
        row.btnA:SetPoint("TOPLEFT", row, "TOPLEFT", 2, -2)
        setButtonText(row.btnA, L.btnResumeAll)
        row.btnA:Show()
        row.tipA = L.tipResumeAll
        row.act.a = function()
          Goals.resumeAll()
          Bar.refresh()
        end
      else
        -- Hinweis oder leerer Zustand: ein grauer Satz, der den nächsten Schritt nennt (bis zu 3 Zeilen, die Höhe rechnet sich aus dem Text)
        row.goalhubNoHover = line.kind ~= "empty"
        Theme.textColor(row.title, "soft")
        row.title:SetWidth(INNER - 4)
        pcall(row.title.SetMaxLines, row.title, line.kind == "empty" and 3 or 2)
        row.title:SetText(line.text)
        row:SetHeight(textHeight(row.title, 14) + (line.kind == "empty" and 4 or 2))
        if line.kind == "empty" then
          row.onClick = function()
            if ns.GoalWizard then
              ns.GoalWizard.open()
            end
          end
          row.tip = function()
            return L.barTipAdd
          end
        end
      end
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -y)
      row:Show()
      y = y + (row:GetHeight() or 20) + 4
    end
    -- Fußzeile: "GoalHub 0.7.1" (Version sichtbar)
    ui.footer:ClearAllPoints()
    ui.footer:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -(y + 2))
    ui.footer:SetText(string.format(L.barFooter, ns.version))
    ui.footer:Show()
    y = y + 16
  end
  if narrow then
    ui.footer:Hide()
  end
  for index = used + 1, #pool do
    pool[index]:Hide()
  end
  frame:SetHeight(y + (Theme.book() and 8 or 6)) -- Dunkel: etwas Luft über dem unteren Rahmen
  Bar.lines = lines
end

-- Zeigt die Leiste je nach Einstellung
function Bar.applyTexts()
  if not ui.frame then
    return
  end
  ui.title:SetText(L.barTitle)
  local narrow = flag("barCollapsed", false)
  if Theme.book() then
    Skin.glyph(ui.collapse, narrow and "plus" or "minus") -- 0.10.1: Symbole statt Zeichen
  elseif Theme.warm() then
    setButtonText(ui.collapse, narrow and Theme.NEXT or Theme.PREV)
  else
    setButtonText(ui.collapse, narrow and "+" or "-")
  end
  ui.title:SetShown(not narrow)
  if ui.crest then ui.crest:SetShown(not narrow) end
  ui.add:SetShown(not narrow)
  ui.close:SetShown(not narrow)
  ui.gear:SetShown(not narrow)
  ui.header:SetWidth(narrow and NARROW or WIDTH)
end

local function build()
  local frame = CreateFrame("Frame", "GoalHubGoalBar", UIParent)
  ui.frame = frame
  frame:SetSize(WIDTH, 120)
  pcall(frame.SetFrameStrata, frame, "MEDIUM")
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetClampedToScreen(true)
  frame:SetScript("OnDragStart", startMoving)
  frame:SetScript("OnDragStop", savePosition)
  -- Dunkel (0.8.1): dunkler, deckender Grund mit feinem Goldrand und heller Schrift (die Buch-Grafik der ersten Fassung fehlte im
  -- Spiel und ließ graue Schrift auf durchsichtigem Grund zurück); Theme.window hält die Deckkraft dort bei mindestens 0,92
  ui.win = Theme.window(frame, { head = true, alpha = DEFAULT_ALPHA })
  ui.bg = ui.win.bg
  local warm = Theme.warm()
  local book = Theme.book()
  local buttonW, buttonH, buttonKind = warm and 18 or 22, 18, warm and "icon" or "normal"
  if book then
    buttonW, buttonH = 22, 22 -- 0.10.1: alle Kopf-Knöpfe gleich groß, wie der Schließen-Knopf der anderen Fenster
  end
  -- Kopfzeile: Titel zum Anfassen, Knöpfe "+" (Ziel hinzufügen), Einklappen, Schließen
  ui.header = CreateFrame("Button", nil, frame)
  ui.header:SetSize(WIDTH, HEAD)
  ui.header:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
  ui.header:RegisterForDrag("LeftButton")
  ui.header:SetScript("OnDragStart", startMoving)
  ui.header:SetScript("OnDragStop", savePosition)
  ui.title = book and Theme.text(ui.header, "window", true) or makeText(ui.header, "window")
  local center = book and ui.win.headCenter or nil -- 0.10.1 Feinschliff: Mitte der Kopfleiste (Titel und Knöpfe auf einer Linie)
  if center then
    if Theme.refined() then
      ui.crest = ns.Fieldbook.icon(ui.header, "kompass", 9, -center - 10, 20, 20)
    end
    ui.title:SetPoint("LEFT", frame, "TOPLEFT", ui.crest and 34 or (warm and 10 or 8), center)
  else
    ui.title:SetPoint("LEFT", ui.header, "LEFT", warm and 10 or 8, 0)
  end
  ui.title:SetWidth(100)
  ui.close = newButton(frame, buttonW, buttonH, function()
    settings().bar = false
    Bar.applySettings()
    Hub.refreshGoalMenu()
  end, buttonKind)
  ui.close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", book and -3 or -4, book and (center + 11) or (warm and -4 or -5))
  setButtonText(ui.close, warm and Theme.CLOSE or "X")
  if book then
    Skin.skinClose(ui.close)
    Skin.raise(ui.close, frame)
  end
  ui.collapse = newButton(frame, buttonW, buttonH, function()
    settings().barCollapsed = not flag("barCollapsed", false)
    Bar.applyTexts()
    Bar.refresh()
  end, buttonKind)
  ui.collapse:SetPoint("RIGHT", ui.close, "LEFT", book and -4 or -2, 0)
  ui.add = newButton(frame, buttonW, buttonH, function()
    if ns.GoalWizard then
      ns.GoalWizard.open()
    end
  end, buttonKind)
  ui.add:SetPoint("RIGHT", ui.collapse, "LEFT", book and -4 or -2, 0)
  setButtonText(ui.add, "+")
  if book then
    Skin.glyph(ui.add, "plus")
    Skin.raise(ui.add, frame)
    Skin.raise(ui.collapse, frame)
  end
  ui.gear = newButton(frame, buttonW, buttonH, function()
    Hub.openGoalMenu()
  end, buttonKind)
  ui.gear:SetPoint("RIGHT", ui.add, "LEFT", book and -4 or -2, 0)
  setButtonText(ui.gear, "...")
  if book then
    Skin.glyph(ui.gear, "gear")
    Skin.raise(ui.gear, frame)
  end
  ui.footer = makeText(frame, "note")
  ui.footer:SetWidth(WIDTH - 20)
  attachTip(ui.gear, function()
    return L.barTipSettings
  end)
  attachTip(ui.add, function()
    return L.barTipAdd
  end)
  attachTip(ui.collapse, function()
    return flag("barCollapsed", false) and L.barTipExpand or L.barTipCollapse
  end)
  attachTip(ui.close, function()
    return L.barTipClose
  end)
  attachTip(ui.header, function()
    return L.barTipHeader
  end)
  frame:Hide()
end

-- Wendet die Einstellungen an: zeigen oder verbergen, Größe, Deckkraft, Ort, Sperre. Baut die Leiste beim ersten Zeigen.
function Bar.applySettings(deferred)
  if not ns.db then
    return
  end
  if not flag("bar", true) then
    if ui.frame then
      ui.frame:Hide()
    end
    closeMenu()
    return
  end
  if not ui.frame then
    build()
    Bar.place()
  end
  ui.frame:SetScale(barScale())
  if ui.win then
    ui.win.setAlpha(barAlpha())
  end
  Bar.applyTexts()
  if not ui.frame:IsShown() then
    ui.frame:Show()
    Goals.rollover() -- Tageswechsel prüfen, wenn die Leiste erscheint
  end
  if deferred then
    Bar.scheduleRefresh() -- beim Laden hat GoalHub noch nichts gelesen: erst kurz warten
  else
    Bar.refresh()
  end
end

-- 0.15.1 (Vorführmodus): zeigt die Leiste, auch wenn sie ausgeschaltet ist, ohne die Einstellung zu ändern. Mit false gilt wieder die Einstellung.
function Bar.preview(on)
  if not ns.db then
    return
  end
  if on ~= true then
    Bar.applySettings()
    return
  end
  if not ui.frame then
    build()
    Bar.place()
  end
  ui.frame:SetScale(barScale())
  if ui.win then
    ui.win.setAlpha(barAlpha())
  end
  Bar.applyTexts()
  ui.frame:Show()
  Bar.refresh()
end

-- Schaltet die Leiste ein oder aus (/goalhub ziele, Umschalt-Klick auf den Knopf an der Minikarte, Taste)
function Bar.toggle()
  settings().bar = not flag("bar", true)
  Bar.applySettings()
  Hub.refreshGoalMenu()
end

-- Aktualisiert sofort (nie im Kampf: dann erst nach dem Kampf, einmal)
function Bar.refresh()
  if not ui.frame or not ui.frame:IsShown() then
    return
  end
  if ns.inCombat() then
    ns.afterCombat(Bar.refresh)
    return
  end
  ns.safe("goalbar:render", Bar.render)
end

-- Entprellt: höchstens einmal je Sekunde (die Ziele melden sich bei jeder Änderung des Bestands)
function Bar.scheduleRefresh()
  if not ui.frame or not ui.frame:IsShown() then
    return
  end
  ns.schedule("goalbar", 1, Bar.refresh)
end

Goals.addListener(Bar.scheduleRefresh)

-- Meldungen brauchen eine Auswertung, auch wenn Leiste und Fenster zu sind: Solange eine Meldung an ist und es offene Ziele gibt,
-- wertet ein eigener, entprellter Hörer die Ziele aus (höchstens einmal je Sekunde, nie im Kampf; sonst danach, einmal).
function Bar.watch()
  if ns.inCombat() then
    ns.afterCombat(Bar.watch)
    return
  end
  Goals.list() -- die Auswertung löst die Haken goalDone und goalMilestone aus
end

local function watching()
  if not (flag("celebrate", true) or flag("sound", true) or flag("milestones", true)) then
    return false
  end
  -- Auch ein schon gemeldetes Ziel will beobachtet werden: Fällt es wieder unter den Zielwert, muss die Auswertung das merken,
  -- sonst bliebe die nächste Meldung aus
  for _, goal in ipairs(ns.db and type(ns.db.goals) == "table" and ns.db.goals or {}) do
    if type(goal) == "table" then
      return true
    end
  end
  return false
end

Goals.addListener(function()
  if watching() then
    ns.schedule("goalwatch", 1, Bar.watch)
  end
end)

ns.addHook("init", function()
  Bar.applySettings(true)
end)
ns.addHook("language", function()
  Bar.applyTexts()
  Bar.refresh()
end)

---------------------------------------------------------------------------
-- Meldungen: Toast und Ton bei erreichtem Ziel, Chatzeilen bei 25/50/75 Prozent, Hinweis auf "Gestern offen"
---------------------------------------------------------------------------

-- Spielt einen Klang des Spiels. Annahme, im Spiel prüfen: PlaySound gibt es und SOUNDKIT enthält einen Quest-Klang;
-- ohne SOUNDKIT versuchen wir den alten Namen. Alles geschützt, ein Fehlschlag bleibt still.
local function playDone()
  if not Compat.has("PlaySound") then
    return
  end
  local sounds = _G.SOUNDKIT
  local id = type(sounds) == "table" and (sounds.IG_QUEST_LIST_COMPLETE or sounds.UI_QUEST_ROLLING_FORWARD_01) or nil
  pcall(PlaySound, id or "QUESTCOMPLETED")
end

ns.addHook("goalDone", function(goal, result)
  if flag("celebrate", true) and ns.Toast then
    ns.Toast.goal(string.format(L.goalDoneToast, result.title or ""), result.title) -- der Titel kann Nutzertext enthalten
  end
  if flag("sound", true) then
    playDone()
  end
end)

ns.addHook("goalMilestone", function(goal, result, pct)
  if flag("milestones", true) then
    ns.print(string.format(L.goalMilestoneLine, result.title or "", pct))
  end
end)

-- Beim ersten Einloggen einer Sitzung: eine Zeile, wenn Ziele von gestern noch offen sind
local hinted = false

function Bar.carryHint()
  if ns.inCombat() then
    ns.afterCombat(Bar.carryHint)
    return
  end
  -- Der Hinweis hängt nicht am Schalter "Zwischenstände": Er sagt, dass etwas von gestern liegen geblieben ist
  local count = #Goals.carryOver()
  if count == 1 then
    ns.print(L.carryHintOne)
  elseif count > 1 then
    ns.print(string.format(L.carryHintMany, count))
  end
end

ns.addHook("enterWorld", function(start)
  if start then
    Bar.scheduleRefresh()
    if not hinted then
      hinted = true
      ns.after(7, Bar.carryHint) -- nach dem Kurzbericht der Erinnerungen
    end
  end
end)
