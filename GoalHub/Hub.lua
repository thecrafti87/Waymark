local ADDON, ns = ...

-- Hub: das Fenster mit den Reitern "Heute" (Abendplaner), "Schätze", "Stand" (Ziele und Charaktere), "Farmen" (0.9.0, Farm/Page.lua) und "Gold" (0.10.0, Auction/Page.lua), das Menü "…" und der Knopf an der Minikarte.
-- Das Fenster baut sich erst beim ersten Öffnen auf. Vorlagen des Spiels werden nur über pcall(CreateFrame, ...)
-- genutzt; gibt es sie nicht, entsteht ein schlichtes eigenes Fenster. Im Kampf öffnet nichts.

local L = ns.L
local Compat = ns.Compat
local Treasures = ns.Treasures
local Goals = ns.Goals
local Planner = ns.Planner
local Tracker = ns.Tracker
local Timing = ns.Timing
local Theme = ns.Theme
local Skin = ns.Skin

local Hub = {}
ns.Hub = Hub

-- Die gebauten Teile (auch für den Probelauf erreichbar)
local ui = { rows = {} }
Hub.ui = ui

local WIDTH, HEIGHT = 580, 512
local ROW_HEIGHT, ROW_COUNT, MAX_SHOWN = 54, 5, 200
local MAX_OBSOLETE_SHOWN = 40 -- höchstens so viele Funde im Abschnitt "Kann weg"
local LIST_TOP = -128
local REASON_HEIGHT = 22 -- Höhe des Grund-Textes einer Zeile (Dunkel: 26, damit zwei Zeilen ganz sichtbar sind)
local LIST_HEIGHT = ROW_COUNT * ROW_HEIGHT -- so viel Platz hat die Liste; die Zeilen sind je nach Art unterschiedlich hoch (0.7.0)
local ROW_POOL = 12 -- so viele Zeilen werden höchstens gleichzeitig gezeigt (kurze Zeilen wie Überschriften brauchen wenig Platz)
local NOTE_WIDTH = 430 -- Breite der Hinweiszeilen
-- Feste Höhen je Art der Zeile (alles andere: ROW_HEIGHT; Hinweise und Schritte rechnen sich aus dem Text)
local KIND_HEIGHT = { loot = 40, heading = 26, restheading = 26, carryall = 30, gearedit = 30, wowlink = 30, addgoal = 30, gostand = 30, budget = 30, more = 22, role = 34, place = 36 }
local GOALS_OPEN = 3 -- 0.22.0: so viele Ziele im Reiter Stand zeigen ihre Schritte von Anfang an
local STEP_HEIGHT = 40 -- ein Schritt eines Ziels; mit Hinweis ROW_HEIGHT
-- Dunkel (0.8.1): Zeilen sind Karten mit Symbol; ihre Höhe wächst mit dem Text (Titel bis 2, Grund bis 3 Zeilen, siehe bookFit).
-- build() stellt die Werte für das Buch ein (schmalere Zeilen, mehr Abstand zu den Seitenrändern).
local TEXT_X, ROW_W = 42, WIDTH - 52 -- Abstand der Texte vom linken Rand der Zeile, Breite der Zeile
-- 0.10.1: im Aussehen Dunkel ist eine Karte immer 44 hoch: Symbol 36, eine Zeile Titel, eine Zeile Zweittext, Werte rechts in einer festen Spalte
local BOOK_CARD_H, BOOK_TITLE_Y, BOOK_SUB_Y, BOOK_VALUE_W = 44, 5, 22, 104 -- 0.11.1: Zweitzeile 2 höher, damit der Balken 4 Punkt Luft darunter hat
local FLASH_ALPHA = 0.3 -- Deckkraft der kurzen Hervorhebung eines Fundes (Hub.showFind)
local BOOK_INTRO_Y = 42 -- Spalte des Hauptfensters: Abstand der Einleitungszeile von der Oberkante der Innenfläche (unter Überschrift und Zierlinie)
local BOOK_LIST_END = -430 -- Spalte des Hauptfensters: unten endet die Liste hier; darunter steht eine kleine Fußzeile
local BOOK_SLIDER_X = 16 -- Spalte des Hauptfensters: die Bildlaufleiste schließt mit der rechten Kante der Innenfläche ab
local BOOK_PAD_X = 16 -- Spalte des Hauptfensters: die Seite (ui.page) beginnt so weit links von der Innenfläche, dass x = 16 an ihrer linken Kante liegt
local MIN_VALUES = { 1000, 5000, 10000, 50000, 200000 } -- 10 Silber, 50 Silber, 1 Gold, 5 Gold, 20 Gold
local BUDGET_KEYS = { [30] = "budget30", [60] = "budget60", [120] = "budget120" }
local KIND_KEYS = { quest = "kindQuest", dungeon = "kindDungeon", craft = "kindCraft", gather = "kindGather", travel = "kindTravel", buy = "kindBuy", sell = "kindSell", level = "kindLevel", other = "kindOther" }
-- 0.17.1: Automatisch plus sechs Sprachen (die Eigennamen stehen in jeder Sprache gleich)
local LANGUAGES = { { "auto", "langAuto" }, { "de", "langDe" }, { "en", "langEn" }, { "fr", "langFr" }, { "es", "langEs" }, { "ru", "langRu" }, { "pt", "langPt" } }
local LOOKS = { { "refined", "lookRefined" }, { "book", "lookBook" }, { "warm", "lookWarm" }, { "classic", "lookClassic" } }
local MINIMAP_RADIUS = 80 -- Annahme, im Spiel prüfen: Abstand des Knopfes vom Mittelpunkt der Minikarte
local sizeMarkTabs, refreshBudgetBar -- "Veredelt": gebaut weiter unten bei build()

local state = {
  tab = "today", offset = 0, restOpen = true, entries = {}, searchText = nil, forgetKey = nil, -- 0.22.0: restOpen: "Später" ist von Anfang an offen (Zuklappen bleibt möglich)
  expanded = {}, confirmStart = nil, seedNote = false, confirmMode = "forget", confirmGoal = nil, goalSearch = nil,
}

---------------------------------------------------------------------------
-- Kleine Bausteine
---------------------------------------------------------------------------

-- Baut einen Frame, probiert der Reihe nach Vorlagen des Spiels, sonst ohne Vorlage
local function makeFrame(kind, name, parent, templates)
  for _, template in ipairs(templates or {}) do
    local ok, frame = pcall(CreateFrame, kind, name, parent, template)
    if ok and type(frame) == "table" then
      return frame, template
    end
  end
  return CreateFrame(kind, name, parent), nil
end

-- Text einer Abschnittsueberschrift: bei "warm" in Grossbuchstaben (eigener Eintrag mit Caps am Ende, nicht string.upper: das zerstoert ae, oe, ue
-- in UTF-8), bei "classic" in normaler Schreibweise
local function headingText(normal, caps)
  if Theme.warm() then
    return caps
  end
  return normal
end
Hub.headingText = headingText

-- Ein Text (Art siehe Theme.lua: "body", "line", "note", "label", "rowTitle", "section" ...)
local function makeText(parent, kind)
  return Theme.text(parent, kind)
end

-- Ein einfacher Hintergrund in einer Farbe des Aussehens (Rolle aus Theme.lua, zum Beispiel "popupBg")
local function makeBackground(frame, role, alpha)
  local ok, tex = pcall(frame.CreateTexture, frame, nil, "BACKGROUND")
  if ok and type(tex) == "table" then
    tex:SetAllPoints(frame)
    Theme.fill(tex, role, alpha)
    return tex
  end
  return nil
end

-- Färbt eine Textur mit einer Farbe des Aussehens
local function colorTexture(tex, role, alpha)
  Theme.fill(tex, role, alpha)
end

local function setButtonText(button, text)
  if button.goalhubLabel then
    button.goalhubLabel:SetText(text)
  else
    button:SetText(text)
  end
end

function Hub.buttonText(button)
  if button.goalhubLabel then
    return button.goalhubLabel:GetText()
  end
  return button:GetText()
end

-- Eine Schaltfläche im Aussehen von Theme.lua (kind: "normal", "primary", "small", "icon", "tab", "card")
local function newButton(parent, width, height, onClick, kind)
  -- Jeder Klick läuft geschützt: ein Fehler darf nie bis ins Fenster dringen
  return Theme.button(parent, width, height, ns.Act.click(function(...)
    ns.safe("hub:click", onClick, ...)
  end), kind)
end

-- Zeigt den Tooltip; mit link zuerst der Tooltip des Gegenstands, darunter die eigenen Zeilen
local function showTip(owner, lines, link)
  if not GameTooltip then
    return
  end
  local call = Compat.callMethod
  call(GameTooltip, "SetOwner", owner, "ANCHOR_RIGHT")
  call(GameTooltip, "ClearLines")
  if link then
    call(GameTooltip, "SetHyperlink", link)
  end
  local r, g, b = Theme.rgba("tipText")
  for _, line in ipairs(lines) do
    call(GameTooltip, "AddLine", line, r, g, b, true)
  end
  call(GameTooltip, "Show")
end

local function hideTip()
  if GameTooltip then
    pcall(GameTooltip.Hide, GameTooltip)
  end
end

-- Hängt einen Tooltip an ein Teil; textFn liefert die Zeilen (Liste oder Text)
local function attachTip(widget, textFn)
  local function onEnter(self)
    local text, link = textFn()
    if type(text) == "string" then
      text = { text }
    end
    -- 0.11.1: ist die Beschriftung des Knopfes abgeschnitten, steht ihr voller Text als erste Zeile da
    local full = Theme.truncatedText(self)
    if full then
      local joined = { full }
      for _, line in ipairs(text or {}) do
        joined[#joined + 1] = line
      end
      text = joined
    end
    if text then
      showTip(self, text, link)
    end
  end
  widget.goalhubTipOwned = true
  -- Theme haengt Hover per HookScript an; SetScript wuerde ihn ersetzen. Daher haengen, wenn schon ein Handler da ist.
  if widget.GetScript and widget.HookScript and widget:GetScript("OnEnter") then
    widget:HookScript("OnEnter", onEnter)
  else
    widget:SetScript("OnEnter", onEnter)
  end
  if widget.GetScript and widget.HookScript and widget:GetScript("OnLeave") then
    widget:HookScript("OnLeave", hideTip)
  else
    widget:SetScript("OnLeave", hideTip)
  end
end

-- Ein Eingabefeld im Aussehen von Theme.lua.
-- onChange(text, vomNutzer) läuft geschützt bei jeder Änderung. Ohne Fokus-Automatik und mit Escape zum Verlassen des Feldes.
local function newEdit(parent, width, maxLetters, onChange)
  local box = Theme.edit(parent, width)
  Compat.callMethod(box, "SetAutoFocus", false)
  Compat.callMethod(box, "SetMaxLetters", maxLetters or 120)
  box:SetScript("OnEscapePressed", function(self)
    Compat.callMethod(self, "ClearFocus")
  end)
  box:SetScript("OnEnterPressed", function(self)
    Compat.callMethod(self, "ClearFocus")
  end)
  if onChange then
    box:SetScript("OnTextChanged", function(self, userInput)
      ns.safe("hub:text", onChange, self:GetText(), userInput == true)
    end)
  end
  return box
end

-- Ein echtes Ankreuzfeld (Theme.check)
local function newCheck(parent, onClick)
  local button = Theme.check(parent)
  button:SetScript("OnClick", ns.Act.click(function(...)
    ns.safe("hub:click", onClick, ...)
  end))
  return button
end

local function setChecked(button, on)
  Theme.setChecked(button, on)
end

function Hub.isChecked(button)
  if button == nil then
    return false
  end
  if button.goalhubTick then
    return button.goalhubTick:IsShown() == true
  end
  local ok, checked = Compat.callMethod(button, "GetChecked")
  return ok and checked == true
end

-- Auswahl-Schaltfläche (Sprache, Mindestwert): die gewählte ist sichtbar hervorgehoben. Kein Zeichen im Text.
local function markSelected(button, selected)
  Theme.markSelected(button, selected)
end

function Hub.isSelected(button)
  return button ~= nil and button.goalhubSelected == true
end

---------------------------------------------------------------------------
-- Texte
---------------------------------------------------------------------------

-- "gerade eben", "vor 3 Tagen" ... oder neverKey (Schlüssel in Locale.lua), wenn es keine Zeit gibt
function Hub.ageText(timestamp, neverKey)
  if type(timestamp) ~= "number" then
    return L[neverKey]
  end
  local seconds = math.max(0, time() - timestamp)
  if seconds < 60 then
    return L.ageNow
  end
  local minutes = math.floor(seconds / 60)
  if minutes < 60 then
    if minutes == 1 then
      return L.ageMinute
    end
    return string.format(L.ageMinutes, minutes)
  end
  local hours = math.floor(minutes / 60)
  if hours < 24 then
    if hours == 1 then
      return L.ageHour
    end
    return string.format(L.ageHours, hours)
  end
  local days = math.floor(hours / 24)
  if days == 1 then
    return L.ageDay
  end
  return string.format(L.ageDays, days)
end

-- Wo ein Fund liegt: "Rucksack, Platz 5", "Tasche 2, Platz 1", "Bank", "Post"; bei anderen Charakteren mit Namen davor
function Hub.whereText(where)
  if not where then
    return ""
  end
  local text
  if where.container == "bank" then
    text = L.whereBank
  elseif where.container == "mail" then
    text = L.whereMail
  elseif where.bag == 0 then
    text = string.format(L.whereBackpack, where.slot or 0)
  else
    text = string.format(L.whereBag, where.bag or 0, where.slot or 0)
  end
  if where.char and where.char ~= ns.charKey() then
    local rec = ns.db and ns.db.chars[where.char]
    text = string.format(L.whereOther, (rec and rec.name) or where.char, text)
  end
  return text
end

local function className(token)
  if type(token) ~= "string" then
    return "?"
  end
  local names = _G.LOCALIZED_CLASS_NAMES_MALE
  if type(names) == "table" and type(names[token]) == "string" then
    return names[token]
  end
  return token
end

Hub.className = className

-- Die zuletzt im Reiter "Schätze" gezeigte Fundliste, solange dieser Reiter offen ist (sonst nil)
function Hub.shownFinds()
  if state.tab == "treasures" then
    return state.finds
  end
  return nil
end

---------------------------------------------------------------------------
-- Suche in den Taschen
---------------------------------------------------------------------------

function Hub.clearSearch()
  if state.searchText then
    Compat.setItemSearch("")
    state.searchText = nil
  end
end

function Hub.showItem(find)
  local text = find.searchText or find.title
  if not text then
    return
  end
  if state.searchText == text then
    Hub.clearSearch()
    return
  end
  if Compat.setItemSearch(text) then
    state.searchText = text
    -- Annahme, im Spiel prüfen: OpenAllBags öffnet alle Taschen
    if Compat.has("OpenAllBags") then
      pcall(OpenAllBags)
    end
  end
end

---------------------------------------------------------------------------
-- Daten für die Liste
---------------------------------------------------------------------------

local function settings()
  return ns.db and ns.db.settings or { minValue = 10000, language = "auto", minimap = { angle = 200, hide = false } }
end

local function sortedChars()
  local keys = {}
  local myKey = ns.charKey()
  for key in pairs(ns.db and ns.db.chars or {}) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    if (a == myKey) ~= (b == myKey) then
      return a == myKey
    end
    return a < b
  end)
  return keys
end

-- Einstellungen von "Meine Ziele" (immer eine Tabelle, auch ohne Daten)
function Hub.goalSettings()
  local set = ns.db and ns.db.settings and ns.db.settings.goals
  if type(set) ~= "table" then
    return {}
  end
  return set
end

-- Der Suchtext im Reiter "Stand" (klein geschrieben, leer = alles zeigen)
function Hub.goalFilterText()
  local text = state.goalSearch
  if type(text) ~= "string" or text == "" then
    return nil
  end
  return string.lower(text)
end

-- Passt ein Ziel zur Suche (Titel und Notiz) und zum Filter "Erledigte ausblenden"? Titel und Notiz sind Nutzerinhalt.
function Hub.goalMatches(e, needle, hideDone)
  if hideDone and e.result.done and e.uid ~= state.forceUid then
    return false
  end
  if needle then
    local haystack = string.lower((e.result.title or "") .. " " .. (e.note or ""))
    if not string.find(haystack, needle, 1, true) then
      return false
    end
  end
  return true
end

-- 0.10.1: Im Buch steht die Erklärung unter einem Abschnittsbalken nicht mehr als Dauertext, sondern im Tooltip des Balkens (ein kleines "?").
-- Ohne Balken davor (und in Modern warm und Klassisch) bleibt es eine Hinweiszeile wie bisher.
local function explainNote(entries, text)
  if Theme.book() then
    local last = entries[#entries]
    if last and last.kind == "heading" then
      last.help = text
      return
    end
  end
  entries[#entries + 1] = { kind = "note", text = text }
end

Hub.explainNote = explainNote

-- 0.16.2: Ein Abschnitt ist in einen anderen Reiter umgezogen. An seinem alten Platz steht eine Karte mit einem Satz und einem Knopf, der dorthin führt.
-- tab: "today" | "stock" | "treasures" | "farm" | "gold"; titleKey und whereKey sind Schlüssel in Locale.lua (whereKey darf ein Muster mit einer Zahl sein: count).
local POINTER_ICON = "Interface\\Icons\\INV_Misc_Note_01" -- Annahme, im Spiel prüfen: dieses Symbol gibt es

function Hub.pointer(tab, titleKey, whereKey, count)
  local title = L[titleKey]
  local where = count and string.format(L[whereKey], count) or L[whereKey]
  local tabName = L[({ today = "tabToday", stock = "tabStock", treasures = "tabTreasures", farm = "tabFarm", gold = "tabGold" })[tab] or "tabToday"]
  return {
    kind = "gold", icon = POINTER_ICON, pointer = tab, title = title, where = where, reason = "", cardSub = where,
    action = function()
      Hub.setTab(tab)
    end,
    actionText = string.format(L.pointerGo, tabName), actionTip = string.format(L.pointerGoTip, tabName), tip = { where },
  }
end

-- Der Tooltip der drei Zeitknöpfe (0.16.2): wofür das Zeitbudget ist und, darunter, wie GoalHub die Minuten schätzt (früher eine eigene Liste
-- "So wird die Zeit geschätzt"): zuerst deine gemessenen Durchschnitte, sonst die eingebauten Werte
function Hub.budgetTip()
  local lines = { L.budgetTip, L.planTimeHeading .. ":" }
  local learned = Timing.learned()
  if #learned == 0 then
    lines[#lines + 1] = L.learnedNone
  end
  for _, item in ipairs(learned) do
    lines[#lines + 1] = (item.n == 1) and string.format(L.learnedLineOne, L[KIND_KEYS[item.kind]], Planner.minutesText(item.avg))
      or string.format(L.learnedLine, L[KIND_KEYS[item.kind]], Planner.minutesText(item.avg), item.n)
  end
  return lines
end

-- 0.16.2: Verweise auf umgezogene Abschnitte stehen am Ende des Reiters in einem eigenen kleinen Abschnitt "Umgezogen" (nie unter der Überschrift
-- eines fremden Abschnitts und nie über dem eigentlichen Inhalt). pointers: Liste von Hub.pointer-Karten; ohne Karten entsteht nichts.
function Hub.moved(entries, pointers)
  if #pointers == 0 then
    return
  end
  entries[#entries + 1] = { kind = "heading", tone = "dark", text = headingText(L.movedHeading, L.movedHeadingCaps) }
  explainNote(entries, L.movedNote)
  for _, card in ipairs(pointers) do
    entries[#entries + 1] = card
  end
end

-- Baut die Liste der Zeilen und die Hinweise unter der Liste
local function collect()
  local entries, hints = {}, {}
  ui.emptyKey = nil
  if state.tab == "today" then
    if ns.Ammo and ns.Upkeep.ammoLow() then
      ns.Ammo.refresh() -- vor Plan und Erinnerungen, damit alle denselben Händler nennen
    end
    -- Reiter "Heute": Zeitbudget, laufender Vorschlag, Plan
    local plan = Planner.plan()
    if not Theme.refined() then
      entries[#entries + 1] = { kind = "budget" } -- "Veredelt": die Zeitknöpfe stehen in der Titelzeile (ui.budgetBar)
    end
    local active = Planner.active()
    if active then
      entries[#entries + 1] = { kind = "active", active = active }
    end
    -- 0.16.2: "Gestern offen" steht hier (früher im Reiter Stand): abgelaufene, offene Heute-Ziele mit "Wieder aufnehmen" und "Weg damit"
    local carry = Goals.carryEntries()
    if #carry > 0 then
      entries[#entries + 1] = { kind = "heading", tone = "ochre", text = headingText(L.carryHeading, L.carryHeadingCaps) }
      explainNote(entries, L.carryExplain)
      for _, item in ipairs(carry) do
        entries[#entries + 1] = { kind = "carry", item = item }
      end
      if #carry > 1 then
        entries[#entries + 1] = { kind = "carryall" }
      end
    end
    -- 0.16.1: "Was farme ich heute?" nach "Jetzt dran" (höchstens drei Vorschläge, siehe Auction/Today.lua)
    if ns.FarmToday then
      ns.FarmToday.collect(entries)
    end
    -- "Beruf skillen" (Professions/Today.lua): wo und womit du deine Berufe jetzt am besten steigerst
    if ns.RouteToday then
      ns.RouteToday.collect(entries)
    end
    -- "Nicht vergessen" (0.16.2): nur, was nicht schon im Plan darunter steht (also Erinnerungen für andere Charaktere und solche ohne Minuten);
    -- dringende zuerst. Was der Plan trägt, steht dort mit seinen Minuten.
    local planned = {}
    for _, list in ipairs({ plan.quick, plan.items, plan.rest }) do
      for _, candidate in ipairs(list) do
        planned[candidate.key] = true
      end
    end
    if active and active.key then
      planned[active.key] = true
    end
    local reminders = {}
    for _, item in ipairs(ns.Reminders.list()) do
      local candidateKey = "reminder:" .. tostring(item.key)
      if not (item.forMe and (planned[candidateKey] or Planner.skippedToday(candidateKey))) then
        reminders[#reminders + 1] = item
      end
    end
    if #reminders > 0 then
      entries[#entries + 1] = { kind = "heading", tone = "ochre", text = headingText(L.remindHeading, L.remindHeadingCaps) }
      explainNote(entries, L.remindExplain)
      for _, item in ipairs(reminders) do
        entries[#entries + 1] = { kind = "remind", item = item }
      end
    end
    if plan.empty then
      local text
      if plan.empty == "planNothingFits" then
        text = plan.nextBudget and string.format(L.planNothingFits, L[BUDGET_KEYS[plan.nextBudget]]) or L.planNothingFitsMax
      else
        text = L[plan.empty]
      end
      entries[#entries + 1] = { kind = "note", text = text }
      if plan.empty == "planNoGoals" then
        entries[#entries + 1] = { kind = "gostand" }
      end
    end
    if #plan.quick > 0 then
      entries[#entries + 1] = { kind = "heading", tone = "green", text = headingText(L.planQuickHeading, L.planQuickHeadingCaps) }
      for _, candidate in ipairs(plan.quick) do
        entries[#entries + 1] = { kind = "plan", candidate = candidate }
      end
    end
    if ns.Ammo and ns.Upkeep.ammoLow() then
      ns.Ammo.entries(entries) -- "Munition kaufen", solange die Munition knapp ist (nur Jäger)
    end
    if #plan.items > 0 then
      entries[#entries + 1] = { kind = "heading", tone = "green", text = headingText(L.planOrderHeading, L.planOrderHeadingCaps) }
      for number, candidate in ipairs(plan.items) do
        entries[#entries + 1] = { kind = "plan", candidate = candidate, number = number }
      end
      entries[#entries + 1] = { kind = "note", text = string.format(L.planTotal, plan.used, plan.budget) }
    end
    if #plan.rest > 0 then
      entries[#entries + 1] = { kind = "restheading" }
      if state.restOpen then
        for _, candidate in ipairs(plan.rest) do
          entries[#entries + 1] = { kind = "restitem", candidate = candidate }
        end
      end
    end
    -- 0.16.2: "So wird die Zeit geschätzt" ist keine eigene Liste mehr: es steht im Tooltip der Zeitknöpfe (Hub.budgetTip)
    -- "Besorgen" (0.16.2, früher "Einkaufsliste" im Reiter Schätze): was du beim Händler kaufen willst (nur wenn die Hilfe an ist)
    -- 0.17.0: der Abschnitt wird zur Materialübersicht: was deine Ziele noch brauchen und wo es schon liegt (Needs.entries), darunter die Einkaufsliste
    -- für den Händler (nur wenn die Hilfe an ist). Was auf der Liste steht und zugleich ein Ziel braucht, steht oben mit dem Ziel, nicht noch einmal unten.
    do
      local head = { kind = "heading", tone = "ochre", text = headingText(L.shopHeading, L.shopHeadingCaps), needsHead = true }
      entries[#entries + 1] = head
      explainNote(entries, L.shopExplain)
      -- 0.21.1: direkter Weg zur Sammel- und Bastelliste (Benni fand sie nur über "Ziel hinzufügen"). Im Kampf öffnet das Fenster nicht (SupplyWindow.open).
      if ns.SupplyWindow then
        entries[#entries + 1] = {
          kind = "gold", icon = "Interface\\Icons\\INV_Potion_54", newSupply = true, title = L.supNewTitle, where = L.supNewWhere, reason = "",
          cardSub = L.supNewWhere,
          action = function()
            ns.SupplyWindow.open(nil, { blank = true })
          end,
          actionText = L.supNewBtn, actionTip = L.supNewTip, tip = { L.supNewTitle, L.supNewWhere },
        }
      end
      local needCount = ns.Needs and ns.Needs.entries(entries) or 0
      head.count = needCount > 0 and needCount or nil
      if ns.Act.enabled("shopping") then
        local list = ns.Shopping.list()
        local shown = 0
        for _, item in ipairs(list) do
          if not (ns.Needs and ns.Needs.covers(item.id)) then
            entries[#entries + 1] = { kind = "shop", item = item }
            shown = shown + 1
          end
        end
        if shown == 0 and needCount == 0 then
          entries[#entries + 1] = { kind = "note", text = L.shopEmpty }
        end
      end
    end
  elseif state.tab == "treasures" then
    local allFinds, states = Treasures.find()
    state.finds = allFinds -- die Seite "Dein Charakter" nimmt dieselbe Liste (keine zweite Auswertung)
    -- "Kann weg" (0.8.1) hat einen eigenen Abschnitt unter den Schätzen; die übrigen Funde stehen oben
    local finds, obsoleteFinds = {}, {}
    for _, find in ipairs(allFinds) do
      if find.rule == "obsolete" then
        obsoleteFinds[#obsoleteFinds + 1] = find
      else
        finds[#finds + 1] = find
      end
    end
    local obsoleteShown = false
    if Treasures.obsoleteEnabled() then
      for _, st in ipairs(states) do
        if st.id == "obsolete" and st.state ~= "unavailable" then
          obsoleteShown = true
        end
      end
    end
    -- Ohne Schatz-Funde, aber mit dem Abschnitt "Kann weg": der leere Zustand steht als Zeile oben (nicht als Text über der Liste)
    local emptyKey
    if #finds == 0 then
      local me = ns.db and ns.db.chars[ns.charKey() or ""]
      if not me or not me.seen or not me.seen.bank or not me.seen.mail then
        emptyKey = "emptyOpen"
      else
        emptyKey = "emptyNothing"
      end
      if obsoleteShown then
        entries[#entries + 1] = { kind = "note", text = L[emptyKey] }
      else
        ui.emptyKey = emptyKey
      end
    end
    for i = 1, math.min(#finds, MAX_SHOWN) do
      local find = finds[i]
      local entry = { kind = "find", find = find, subLines = find.subLines }
      if find.sellHint and not Theme.book() then
        entry.height = ROW_HEIGHT + 12 -- 0.16.2: drei Zeilen Text (Klassisch und Modern warm)
      end
      entries[#entries + 1] = entry
    end
    if #finds > MAX_SHOWN then
      entries[#entries + 1] = { kind = "more", count = #finds - MAX_SHOWN }
    end
    if obsoleteShown then
      -- Sichere Funde zuerst, darunter der eigene Unterabschnitt "Bitte prüfen" (GoalHub ist nicht sicher; Dunkel: Balken in Ocker)
      local sureFinds, checkFinds = {}, {}
      for _, find in ipairs(obsoleteFinds) do
        if find.sure == true then
          sureFinds[#sureFinds + 1] = find
        else
          checkFinds[#checkFinds + 1] = find
        end
      end
      entries[#entries + 1] = { kind = "heading", tone = "dark", text = headingText(L.obsoleteHeading, L.obsoleteHeadingCaps), count = #sureFinds }
      explainNote(entries, L.ruleObsoleteExplain)
      if #sureFinds == 0 then
        entries[#entries + 1] = { kind = "note", text = (#checkFinds == 0) and L.obsoleteEmpty or L.obsoleteNoneSure }
      end
      for i = 1, math.min(#sureFinds, MAX_OBSOLETE_SHOWN) do
        entries[#entries + 1] = { kind = "find", find = sureFinds[i] }
      end
      if #sureFinds > MAX_OBSOLETE_SHOWN then
        entries[#entries + 1] = { kind = "more", count = #sureFinds - MAX_OBSOLETE_SHOWN }
      end
      if #checkFinds > 0 then
        entries[#entries + 1] = { kind = "heading", tone = "ochre", text = headingText(L.obsoleteCheckHeading, L.obsoleteCheckHeadingCaps), count = #checkFinds }
        explainNote(entries, L.obsoleteCheckExplain)
        for i = 1, math.min(#checkFinds, MAX_OBSOLETE_SHOWN) do
          entries[#entries + 1] = { kind = "find", find = checkFinds[i] }
        end
        if #checkFinds > MAX_OBSOLETE_SHOWN then
          entries[#entries + 1] = { kind = "more", count = #checkFinds - MAX_OBSOLETE_SHOWN }
        end
      end
    end
    -- Unten: die Einkaufsliste steht seit 0.16.2 im Reiter Heute (als "Besorgen"); hier der Verweis darauf (nur wenn die Hilfe an ist)
    if ns.Act.enabled("shopping") then
      Hub.moved(entries, { Hub.pointer("today", "pointShopTitle", "pointShopWhere") })
    end
    -- Gleiche Hinweise mehrerer Regeln stehen nur einmal da, mit allen betroffenen Regeln davor
    local byText, order = {}, {}
    for _, st in ipairs(states) do
      if st.reasonText or st.reasonKey then
        local text = st.reasonText or L[st.reasonKey]
        if not byText[text] then
          byText[text] = {}
          order[#order + 1] = text
        end
        if st.titleKey then
          table.insert(byText[text], L[st.titleKey])
        end
      end
    end
    for _, text in ipairs(order) do
      if #byText[text] == 0 then
        hints[#hints + 1] = text -- allgemeiner Hinweis ohne Regelnamen
      else
        hints[#hints + 1] = string.format(L.hintLine, table.concat(byText[text], ", "), text)
      end
    end
  elseif state.tab == "farm" then
    -- Reiter "Farmen": der Kopf steht fest darüber (Farm/Page.lua), hier die Beute und die früheren Sitzungen
    ns.FarmPage.collect(entries)
  elseif state.tab == "gold" then
    -- Reiter "Gold" (0.10.0): der Kopf steht fest darüber (Auction/Page.lua), hier die drei Abschnitte
    ns.GoldPage.collect(entries)
  else
    -- Reiter "Stand": einmaliger Startvorschlag, die Ziele mit ihren Schritten, "Ziel hinzufügen", die Charaktere
    if Goals.seedIfNeeded() then
      state.seedNote = true
    end
    if state.seedNote then
      entries[#entries + 1] = { kind = "note", text = L.goalSeedNote }
    end
    -- 0.16.2: "Gestern offen" steht im Reiter Heute; hier, solange etwas offen ist, der Verweis darauf (die Zielleiste zeigt es weiter)
    local carry = Goals.carryEntries()
    entries[#entries + 1] = { kind = "heading", tone = "green", text = headingText(L.goalsHeading, L.goalsHeadingCaps) }
    local list = Goals.list()
    local goalSettings = Hub.goalSettings()
    local needle = Hub.goalFilterText()
    local shown = 0
    if #list == 0 then
      entries[#entries + 1] = { kind = "note", text = L.goalsEmpty }
      entries[#entries + 1] = { kind = "note", text = L.goalsEmptyLib } -- 0.12.0: der empfohlene nächste Schritt
    end
    for _, e in ipairs(list) do
      if Hub.goalMatches(e, needle, goalSettings.hideDone == true) then
        shown = shown + 1
        -- 0.22.0: die ersten GOALS_OPEN Ziele zeigen ihre Schritte gleich; wer ein Ziel angeklickt hat (true/false), behält seine Wahl
        local chosen = state.expanded[Hub.goalKey(e)]
        local open = chosen
        if open == nil then
          open = shown <= GOALS_OPEN
        end
        entries[#entries + 1] = { kind = "goal", entry = e, open = open }
        if e.stale then
          entries[#entries + 1] = { kind = "note",
            text = string.format(L.staleGoal, Hub.ageText(e.lastSeen, "ageNeverSeen"), e.charName or "?") }
        end
        if e.result.note then
          entries[#entries + 1] = { kind = "note", text = L[e.result.note] }
        end
        if open then
          if e.goal.id == "guide" then
            entries[#entries + 1] = { kind = "note", text = L.guideClickHint } -- 0.12.0 (Fassung 2): wo man einen Schritt abhakt
          end
          -- 0.12.3: bei einem Gegenstands-Ziel die Dropchance oder der Fundort (AtlasLoot oder Questie), wenn eines da ist
          if e.goal.id == "items" and type(e.goal.param) == "number" then
            local okDrop, dropLine = ns.safe("hub:drop", ns.Bridges.dropLine, e.goal.param)
            if okDrop and dropLine then
              entries[#entries + 1] = { kind = "note", text = dropLine }
            end
          end
          -- 0.15.0: Wowhead-Link zum Gegenstand und, wenn Questie oder AtlasLoot ihn nennen, zum Gegner. Addons dürfen keine Webseite öffnen:
          -- der Knopf zeigt den Link zum Kopieren.
          if e.goal.id == "items" and type(e.goal.param) == "number" then
            entries[#entries + 1] = { kind = "wowlink", target = { kind = "item", id = e.goal.param } }
            local okInfo, info = ns.safe("hub:dropnpc", ns.Bridges.dropInfo, e.goal.param)
            if okInfo and type(info) == "table" and type(info.npcIDs) == "table" and type(info.npcIDs[1]) == "number" then
              entries[#entries + 1] = { kind = "wowlink", target = { kind = "npc", id = info.npcIDs[1], name = info.names and info.names[1] } }
            end
          elseif e.goal.id == "quest" and type(e.goal.param) == "number" then
            entries[#entries + 1] = { kind = "wowlink", target = { kind = "quest", id = e.goal.param } }
          end
          -- 0.13.0: die Restzeit mit ihrer Grundlage (bei zu wenig Daten der Hinweis, was zu tun ist)
          if ns.Eta then
            local _, etaTips = ns.Eta.display(e)
            if etaTips and #etaTips > 0 then
              entries[#entries + 1] = { kind = "note", text = table.concat(etaTips, " · ") }
            end
          end
          -- 0.14.0: bei einem Ausrüstungsset ein Knopf, der den Planer mit diesem Set öffnet
          if e.goal.id == "gearset" then
            if e.char == ns.charKey() then
              entries[#entries + 1] = { kind = "gearedit", uid = e.uid }
            else
              entries[#entries + 1] = { kind = "note", text = string.format(L.gearEditWith, e.charName or "?") } -- ändern geht nur mit dem Charakter des Sets
            end
          end
          -- 0.16.1: bei einem Raid-Vorrat ein Knopf, der das Fenster Raid-Vorrat mit diesem Vorrat öffnet
          if e.goal.id == "supply" and e.char == ns.charKey() then
            entries[#entries + 1] = { kind = "gearedit", uid = e.uid, supply = true }
          end
          local nextSeen, nextGroup, later = false, nil, 0
          for _, step in ipairs(e.result.steps) do
            if step.later and not step.blocked then
              later = later + 1
            else
              -- "dran" ist der erste offene Schritt und alle offenen seiner Gruppe; gesperrte Schritte (0.12.0) stehen da, sind aber nie dran
              local isNext = false
              if not step.done and not step.info and not step.blocked then
                if not nextSeen then
                  isNext, nextSeen, nextGroup = true, true, step.group
                elseif step.group and step.group == nextGroup then
                  isNext = true
                end
              end
              entries[#entries + 1] = { kind = "step", step = step, isNext = isNext, uid = e.uid, goalDone = e.result.done == true }
            end
          end
          if later > 0 then
            entries[#entries + 1] = { kind = "note", text = string.format(L.stepsLater, later) }
          end
        end
      end
    end
    if #list > 0 and shown == 0 then
      entries[#entries + 1] = { kind = "note", text = L.goalsFiltered }
    end
    entries[#entries + 1] = { kind = "addgoal" }
    if ns.Ammo then
      ns.Ammo.entries(entries) -- "Munition kaufen" über den Charakteren (nur Jäger)
    end
    entries[#entries + 1] = { kind = "heading", tone = "blue", text = headingText(L.charsHeading, L.charsHeadingCaps) }
    local account = Goals.accountGold()
    local goldText = string.format(L.goldTotal, ns.formatMoney(account.sum))
    if account.other > 0 then
      goldText = goldText .. " – " .. string.format(L.goldOthers, ns.formatMoney(account.other))
    end
    entries[#entries + 1] = { kind = "note", text = goldText }
    for _, key in ipairs(sortedChars()) do
      entries[#entries + 1] = { kind = "char", key = key }
      local rec = ns.db and ns.db.chars[key]
      if rec and #ns.Weights.rolesOf(rec.class) > 0 then
        entries[#entries + 1] = { kind = "role", key = key }
      end
      local lockLine = ns.Lockouts.line(rec)
      if lockLine then
        entries[#entries + 1] = { kind = "note", text = lockLine }
      end
      local cooldownLine = ns.Lockouts.cooldownLine(rec)
      if cooldownLine then
        entries[#entries + 1] = { kind = "note", text = cooldownLine }
      end
    end
    if #carry > 0 then
      Hub.moved(entries, { Hub.pointer("today", "pointCarryTitle", "pointCarryWhere", #carry) })
    end
  end
  if Theme.refined() and state.tab == "today" then
    -- "Veredelt": genau eine Zeile ist "jetzt dran" (der laufende Vorschlag, sonst der erste im Plan)
    local first
    for _, entry in ipairs(entries) do
      if entry.kind == "active" then
        first = entry
        break
      elseif entry.kind == "plan" and not first then
        first = entry
      end
    end
    if first then
      first.now = true
    end
  end
  return entries, hints
end

-- Woran man ein Ziel beim Auf- und Zuklappen wiedererkennt
function Hub.goalKey(e)
  return tostring(e.uid or (tostring(e.goal.id) .. ":" .. tostring(e.char) .. ":" .. tostring(e.goal.param) .. ":" .. tostring(e.goal.target)))
end

---------------------------------------------------------------------------
-- Zeilen
---------------------------------------------------------------------------

-- Die Plätze der drei Texte einer Zeile je Art: "default" (Symbol links), "heading" (Überschrift), "note" (Hinweis), "step"
local function placeTexts(row, mode)
  row.title:ClearAllPoints()
  row.where:ClearAllPoints()
  row.reason:ClearAllPoints()
  if mode == "heading" then
    row.title:SetPoint("TOPLEFT", row, "TOPLEFT", 4, -7)
  elseif mode == "note" then
    row.reason:SetPoint("TOPLEFT", row, "TOPLEFT", 4, -3)
  else
    row.title:SetPoint("TOPLEFT", row, "TOPLEFT", TEXT_X, -3)
    row.where:SetPoint("TOPLEFT", row, "TOPLEFT", TEXT_X, -17)
    row.reason:SetPoint("TOPLEFT", row, "TOPLEFT", TEXT_X, -30)
  end
end

local function hideRow(row)
  row:Hide()
end

-- Dunkel: Symbole für Zeilen, die kein eigenes haben (Erinnerung, Schatz, Zielschritt nach Art). Annahme, im Spiel prüfen: diese Dateien
-- aus Interface/Icons gibt es seit Classic; fehlt eine, zeigt das Spiel ein Ersatzbild.
local ICONS = "Interface\\Icons\\"
local KIND_ICONS = {
  quest = ICONS .. "INV_Misc_Note_02", dungeon = ICONS .. "INV_Misc_Bone_HumanSkull_01", craft = ICONS .. "INV_Hammer_20",
  gather = ICONS .. "INV_Misc_Herb_07", travel = ICONS .. "INV_Misc_Map_01", buy = ICONS .. "INV_Misc_Coin_01",
  sell = ICONS .. "INV_Misc_Coin_02", level = ICONS .. "INV_Misc_Book_11", other = ICONS .. "INV_Misc_Gear_01",
}
local REMIND_ICON = ICONS .. "INV_Misc_Bell_01"
local TREASURE_ICON = ICONS .. "INV_Misc_Bag_07"

local function candidateIcon(candidate)
  if candidate.source == "treasure" then
    return TREASURE_ICON
  end
  return KIND_ICONS[candidate.kind] or KIND_ICONS.other
end

-- Zeigt im Aussehen Dunkel ein Symbol in der Zeile (sonst bleibt die Zeile ohne)
local function bookIcon(row, texture)
  if Theme.book() then
    row.icon:SetTexture(texture)
    row.icon:Show()
  end
end

local function fillFindRow(row, find)
  row.icon:Show()
  if find.icon then
    row.icon:SetTexture(find.icon)
  else
    row.icon:SetTexture(nil)
  end
  row.title:SetText(find.title or "")
  -- 0.16.2 "Wertvolles" (alle Charaktere): placesText sagt, wer wie viel wo hat (sonst der Platz in den Taschen), sellHint, wo sich der Verkauf lohnt
  row.where:SetText(find.placesText or Hub.whereText(find.where))
  row.reason:SetText(find.sellHint and ((find.reason or "") .. " " .. find.sellHint) or (find.reason or ""))
  if find.sellHint and not Theme.book() then
    row.title:SetWidth(300)
    row.where:SetWidth(300)
    row.reason:SetWidth(300)
    row.reason:SetHeight(34)
    pcall(row.reason.SetMaxLines, row.reason, 3)
  end
  row.show:SetShown(find.canShow == true and (find.searchText or find.title) ~= nil)
  setButtonText(row.show, L.btnShow)
  if find.action == "shopping" then
    -- "Dir fehlt etwas": die Schaltfläche legt es auf die Einkaufsliste
    row.show:SetWidth(150)
    row.title:SetWidth(180)
    row.where:SetWidth(180)
    row.reason:SetWidth(180)
    row.show:Show()
    setButtonText(row.show, L.btnShopAdd)
  end
  row.hide:SetWidth(100)
  setButtonText(row.hide, L.btnHide)
  row.hide:Show()
  row.hideMode = "ignore"
end

local function fillShopRow(row, entry)
  local item = entry.item
  row.icon:Show()
  local icon = Compat.itemIcon(item.id)
  if icon then
    row.icon:SetTexture(icon)
  else
    row.icon:SetTexture(nil)
  end
  row.title:SetText(string.format(L.shopLine, item.name or L.unknownItem, item.count))
  row.where:SetText(item.note or "")
  row.reason:SetText("")
  row.show:Hide()
  row.hide:SetWidth(100)
  setButtonText(row.hide, L.btnRemove)
  row.hide:Show()
  row.hideMode = "shop"
end

-- Eine Erinnerung: der Text im Grund-Feld (bricht um), dringende rot, "Erledigt" nur für diesen Fall
local function fillRemindRow(row, entry)
  row.icon:Hide()
  bookIcon(row, REMIND_ICON)
  row.title:SetText("")
  row.where:SetText("")
  row.reason:SetWidth(340)
  row.reason:SetText(entry.item.text)
  row.show:Hide()
  local state = entry.item.vendor and ns.Ammo and ns.Ammo.buttonState(entry.item.vendor)
  if state then
    -- Munition knapp: der Kartenpunkt zum nächsten Händler gleich an der Erinnerung
    row.reason:SetWidth(250)
    row.show:ClearAllPoints()
    row.show:SetPoint("RIGHT", row, "RIGHT", -104, 0)
    row.show.goalhubOffset = 104
    row.show:SetWidth(150)
    setButtonText(row.show, state.text)
    row.show:Show()
    if not state.enabled then
      Compat.callMethod(row.show, "SetEnabled", false)
    end
  end
  row.hide:SetWidth(100)
  setButtonText(row.hide, L.btnRemindDone)
  row.hide:Show()
  row.hideMode = "remind"
end

-- Die Rolle der Bewertung eines Charakters: "Bewertung: Heilung" mit "Ändern"; beim ersten Mal die Frage mit "Passt"
local function fillRoleRow(row, entry)
  local rec = ns.db and ns.db.chars[entry.key]
  local role = ns.Weights.roleOf(rec)
  row.icon:Hide()
  row.title:SetText("")
  row.where:SetText("")
  row.reason:SetWidth(300)
  if Theme.book() then
    -- 0.8.2: eine wiederverwendete Zeile behielt die Anker der vorigen Karte (der Satz stand dann über der Zeile, mitten auf der Karte darüber)
    row.reason:ClearAllPoints()
    row.reason:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -10)
  end
  if not rec or not role then
    row.reason:SetText("")
    return
  end
  if rec.roleConfirmed then
    row.reason:SetText(string.format(L.roleLine, L[role.nameKey]))
  else
    row.reason:SetText(string.format(L.roleAsk, L[role.nameKey]))
    row.show:SetWidth(70)
    setButtonText(row.show, L.btnFits)
    row.show:Show()
  end
  row.hide:SetWidth(100)
  setButtonText(row.hide, L.btnChange)
  row.hide:Show()
  row.hideMode = "role"
  row.reminderUrgent = nil
end

local function fillMoreRow(row, entry)
  row.icon:Hide()
  row.title:SetText(string.format(L.moreEntries, entry.count))
  row.where:SetText("")
  row.reason:SetText("")
  row.show:Hide()
  row.hide:Hide()
end

local function ageLine(rec, key, neverKey)
  return Hub.ageText(rec.seen and rec.seen[key], neverKey)
end

local function fillCharRow(row, entry)
  local rec = ns.db and ns.db.chars[entry.key]
  if not rec then
    fillMoreRow(row, { count = 0 })
    return
  end
  local isMe = entry.key == ns.charKey()
  row.icon:Hide()
  local head = string.format(L.stockHead, rec.name or entry.key, tostring(rec.level or "?"), className(rec.class),
    rec.money and ns.formatMoney(rec.money) or "?")
  if isMe then
    head = head .. " " .. L.stockCurrent
  end
  row.title:SetText(head)
  row.where:SetText(string.format(L.stockAges, ageLine(rec, "equipped", "ageNeverSeen"), ageLine(rec, "bags", "ageNeverSeen"),
    ageLine(rec, "bank", "ageNeverOpened"), ageLine(rec, "mail", "ageNeverOpened")))
  row.reason:SetText("")
  row.show:Hide()
  row.hide:SetWidth(170)
  setButtonText(row.hide, L.btnForget)
  row.hide:SetShown(not isMe) -- den aktuellen Charakter kann man nicht vergessen
  row.hideMode = "forget"
end

-- Plätze der Schaltflächen je Art der Zeile
local function placeButtons(row, mode)
  row.show:ClearAllPoints()
  row.hide:ClearAllPoints()
  row.down:ClearAllPoints()
  row.star:ClearAllPoints()
  -- goalhubOffset: Abstand der rechten Kante des Knopfes vom rechten Rand der Zeile (bookLayout rechnet daraus den Platz für den Text)
  row.hide.goalhubOffset, row.down.goalhubOffset, row.show.goalhubOffset, row.star.goalhubOffset = 0, 0, 0, 0
  if mode == "budget" then
    row.hide:SetWidth(100)
    row.hide:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.down:SetWidth(100)
    row.down:SetPoint("RIGHT", row, "RIGHT", -104, 0)
    row.down.goalhubOffset = 104
    row.show:SetWidth(100)
    row.show:SetPoint("RIGHT", row, "RIGHT", -208, 0)
    row.show.goalhubOffset = 208
  elseif mode == "goal" then
    row.hide:SetWidth(72)
    row.hide:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.down:SetWidth(52)
    row.down:SetPoint("RIGHT", row, "RIGHT", -74, 0)
    row.down.goalhubOffset = 74
    row.show:SetWidth(44)
    row.show:SetPoint("RIGHT", row, "RIGHT", -128, 0)
    row.show.goalhubOffset = 128
    row.star:SetWidth(62)
    row.star:SetPoint("RIGHT", row, "RIGHT", -174, 0)
    row.star.goalhubOffset = 174
  elseif mode == "carry" then
    row.hide:SetWidth(100)
    row.hide:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.show:SetWidth(130)
    row.show:SetPoint("RIGHT", row, "RIGHT", -104, 0)
    row.show.goalhubOffset = 104
  else
    row.show:SetWidth(60)
    row.show:SetPoint("RIGHT", row, "RIGHT", -110, 0)
    row.show.goalhubOffset = 110
    row.hide:SetWidth(100)
    row.hide:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  end
end

Hub.placeButtons = placeButtons

-- Setzt alles zurück, was nur manche Arten von Zeilen verändern
local function resetRow(row)
  Compat.callMethod(row.title, "SetFontObject", Theme.font("rowTitle", row))
  Theme.textColor(row.title, Theme.refined() and "text" or "title") -- "Veredelt": Zeilentitel in Tinte, Rotbraun bleibt den Abschnitten
  Theme.textColor(row.where, "whereText")
  Theme.textColor(row.reason, "text")
  row.title:SetWidth(250)
  row.where:SetWidth(250)
  row.reason:SetWidth(250)
  row.reason:SetHeight(REASON_HEIGHT)
  if Theme.book() then
    -- bookLayout setzt feste Höhen; an wiederverwendeten Zeilen dürfen sie nicht hängen bleiben (0 = Höhe nach Text)
    row.title:SetHeight(0)
    row.where:SetHeight(0)
  end
  row.barBg:Hide()
  row.rule:Hide()
  Theme.tintIcon(row.icon, nil) -- 0.9.0: der Rahmen in Qualitätsfarbe gilt nur für Beute
  if row.section then
    row.section:Hide()
  end
  row.title:SetAlpha(1)
  if row.plate then
    row.plate:Hide()
  end
  row.card.setShown(false)
  if Theme.book() then
    -- 0.10.1: Textträger und Platz des Symbols zurücksetzen (Zeilen werden wiederverwendet)
    row.where:Show()
    row.reason:Show()
    row.sub:SetText("")
    row.sub:Hide()
    row.value:SetText("")
    row.value:Hide()
    row.cardValue, row.cardSub, row.subRole, row.cardValueW = nil, nil, nil, nil
    row.icon:ClearAllPoints()
    row.icon:SetSize(Skin.METRIC.iconCard, Skin.METRIC.iconCard)
    row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 4, -4)
    pcall(row.where.SetMaxLines, row.where, 1)
  end
  if row.goalhubHoverOff then
    row.goalhubHoverOff()
  end
  row.goalhubNoHover = nil
  placeTexts(row, "default")
  Compat.callMethod(row.show, "SetEnabled", true)
  Compat.callMethod(row.down, "SetEnabled", true)
  Compat.callMethod(row.hide, "SetEnabled", true)
  if Theme.book() then
    for _, name in ipairs({ "show", "down", "hide", "star" }) do
      Skin.symbolize(row[name], nil) -- Zeilen werden wiederverwendet: ein Symbolknopf wird wieder ein Textknopf
      row[name]:SetHeight(20)
    end
  end
  row.down:Hide()
  row.show:Hide()
  row.hide:Hide()
  row.star:Hide()
  row.icon:Hide()
  row.hideMode = nil
  row.wowTarget = nil
  row.waypointState, row.waypointStep = nil, nil
  pcall(row.title.SetMaxLines, row.title, Theme.book() and 2 or 1) -- eine Zeile (Dunkel: bis zwei); der Tooltip nennt den ganzen Titel
  pcall(row.reason.SetMaxLines, row.reason, Theme.book() and 3 or 2)
  placeButtons(row, "default")
end

local function fillGoalRow(row, entry)
  local e = entry.entry
  local result = e.result
  placeButtons(row, "goal")
  local title = result.title or ""
  if e.charName and e.char ~= ns.charKey() then
    title = title .. " " .. string.format(L.goalCharLabel, e.charName)
  end
  row.title:SetText(title)
  row.title:SetWidth(245)
  pcall(row.title.SetMaxLines, row.title, Theme.book() and 2 or 1)
  if Theme.book() and e.def and e.def.icon then
    -- Dunkel: das Symbol der Art des Ziels im Rahmen (wie in der Leiste)
    row.icon:SetTexture(e.def.icon)
    row.icon:Show()
  end
  -- Marke "Heute" oder "Langfristig" und Prozent
  local mark = (e.span == "today") and L.spanToday or L.spanLong
  row.where:SetText(string.format(L.goalMarkLine, mark, string.format(L.goalPercent, math.floor(result.progress * 100 + 0.5))))
  Theme.textColor(row.where, e.span == "today" and "markToday" or "markLong")
  row.where:SetWidth(245)
  if not Theme.book() then
    row.card.setShown(true)
  end
  local reason = result.unavailable and L[result.unavailable] or result.summary or ""
  local etaText = ns.Eta and (ns.Eta.display(e)) or nil -- 0.13.0: die kurze Restzeit hinter der Zusammenfassung
  if etaText then
    reason = (reason ~= "" and (reason .. " · ") or "") .. etaText
  end
  local noteLine = (e.note and e.note ~= "") and string.format(L.goalNoteLine, e.note) or nil -- die Notiz gehört dem Spieler
  row.reason:SetText(noteLine and (reason .. "\n" .. noteLine) or reason)
  row.reason:SetWidth(245)
  row.barObj:SetProgress(result.progress, result.done)
  row.barObj:Show()
  if Theme.book() then
    -- 0.10.1 Feinschliff: der Fortschritt steht als Wert rechtsbündig in der Werte-Spalte links neben den Symbolknöpfen ("63 %" oder "2 / 5"),
    -- der Zweittext ohne die Prozentzahl; der Balken unter dem Titel geht über die volle Textbreite
    local valueText = result.valueText
    local percent = string.format(L.goalPercent, math.floor(result.progress * 100 + 0.5))
    row.cardValue = (type(valueText) == "string" and valueText ~= "" and #valueText <= 10 and not string.find(valueText, "|", 1, true)) and valueText or percent
    row.cardValueW = 64
    local parts = {}
    -- 0.11.1: die Notiz hängt mit " · " an der Zweitzeile (vorher stand sie nach einem Zeilenumbruch und war unsichtbar); ganz steht sie im Tooltip
    for _, text in ipairs({ mark, reason, noteLine }) do
      if type(text) == "string" and text ~= "" then
        parts[#parts + 1] = text
      end
    end
    row.cardSub = table.concat(parts, " · ")
  end
  setButtonText(row.show, L.glyphUp)
  setButtonText(row.down, L.glyphDown)
  setButtonText(row.hide, L.glyphRemove)
  setButtonText(row.star, L.btnFavorite)
  markSelected(row.star, e.favorite)
  -- Schaltflächen ohne Wirkung (Hoch beim ersten, Runter beim letzten Ziel) fehlen
  local total = #Goals.list()
  row.show:SetShown(e.index > 1)
  row.down:SetShown(e.index < total)
  row.hide:Show()
  row.star:Show()
  row.hideMode = "goal"
end

-- "Gestern offen": ein abgelaufenes Ziel mit "Wieder aufnehmen" und "Weg damit"
local function fillCarryRow(row, entry)
  local item = entry.item
  local def = item.goal and Goals.defs and Goals.defs[item.goal.id]
  bookIcon(row, (def and def.icon) or KIND_ICONS.other)
  placeButtons(row, "carry")
  row.title:SetText(item.title or "")
  row.title:SetWidth(245)
  pcall(row.title.SetMaxLines, row.title, Theme.book() and 2 or 1)
  row.where:SetText(L.spanYesterday)
  row.where:SetWidth(245)
  row.reason:SetText(item.unavailable and L[item.unavailable] or item.summary or "")
  row.reason:SetWidth(245)
  setButtonText(row.show, L.btnResume)
  setButtonText(row.hide, L.btnCarryDrop)
  row.show:Show()
  row.hide:Show()
  row.hideMode = "carry"
end

local function fillCarryAllRow(row)
  row.title:SetText("")
  row.where:SetText("")
  row.reason:SetText("")
  row.hide:SetWidth(170)
  setButtonText(row.hide, L.btnResumeAll)
  row.hide:Show()
  row.hideMode = "carryall"
end

-- 0.14.0: "Set bearbeiten" unter einem aufgeklappten Ausrüstungsset
local function fillGearEditRow(row, entry)
  row.title:SetText("")
  row.where:SetText("")
  row.reason:SetText("")
  row.hide:SetWidth(170)
  setButtonText(row.hide, (entry and entry.supply) and L.btnSupplyEdit or L.btnGearEdit)
  row.hide:Show()
  row.hideMode = "gearedit"
end

-- 0.15.0: eine Zeile mit dem Knopf "Wowhead: Gegenstand / Quest / Gegner" (kopierbarer Link, siehe ns.LinkBox)
local WOW_BUTTON = { item = "btnWowItem", quest = "btnWowQuest", npc = "btnWowNpc" }

local function fillWowLinkRow(row, entry)
  row.title:SetText("")
  row.where:SetText("")
  row.reason:SetText("")
  row.hide:SetWidth(240)
  if entry.target.kind == "npc" and type(entry.target.name) == "string" and entry.target.name ~= "" then
    setButtonText(row.hide, string.format(L.btnWowNpcNamed, entry.target.name)) -- Name des Gegners aus Questie/AtlasLoot: Nutzerinhalt
  else
    setButtonText(row.hide, L[WOW_BUTTON[entry.target.kind] or "btnWowLink"])
  end
  row.hide:Show()
  row.hideMode = "wowlink"
  row.wowTarget = entry.target
end

-- Welcher Wowhead-Link passt zu einem Schritt? { kind, id } oder nil (Quest-Schritte tragen questID, Gegenstands-Schritte itemID)
local function stepWowTarget(step)
  if type(step.questID) == "number" then
    return { kind = "quest", id = step.questID }
  elseif type(step.itemID) == "number" then
    return { kind = "item", id = step.itemID }
  end
  return nil
end

local STEP_DONE_ICON = "Interface\\RAIDFRAME\\ReadyCheck-Ready" -- Annahme, im Spiel prüfen: diese Texturen gibt es
local STEP_OPEN_ICON = "Interface\\RAIDFRAME\\ReadyCheck-NotReady"

-- Der Zweittext eines Schritts: bei jedem offenen Schritt sein Hinweis; bei einem gesperrten Schritt (0.12.0), was ihm noch fehlt
local function stepSubText(entry)
  local step = entry and entry.step
  if not step then
    return nil
  end
  if step.blocked then
    return step.blocked
  end
  -- 0.22.0: der Hinweis steht bei jedem offenen Schritt, nicht nur beim nächsten (erledigte brauchen ihn nicht mehr)
  if not step.done and type(step.hint) == "string" and step.hint ~= "" then
    return step.hint
  end
  return nil
end

local function fillStepRow(row, entry)
  local step = entry.step
  if step.info then
    -- 0.11.3: ein reiner Hinweis (z. B. ein Weg zum Ruf) ist keine Aufgabe: kein Haken-Symbol, ein schlichter Punkt, blass, eingerückt
    row.icon:Hide()
    row.title:SetText("• " .. (step.title or ""))
    Theme.textColor(row.title, "dim")
    row.where:SetText("")
    row.reason:SetText("")
    return
  end
  row.icon:Show()
  row.icon:SetTexture(step.done and STEP_DONE_ICON or STEP_OPEN_ICON)
  row.title:SetText(step.title or "")
  if step.done or step.blocked then
    Theme.textColor(row.title, "dim") -- erledigt oder gesperrt: blass
  elseif entry.isNext then
    Theme.textColor(row.title, "title") -- der nächste Schritt: hervorgehoben
  else
    Theme.textColor(row.title, "body2")
  end
  -- 0.12.0 (Fassung 2): jeder Schritt einer Anleitung (manual oder auto) lässt sich anklicken, solange er nicht gesperrt ist und GoalHub
  -- ihn nicht schon selbst erkannt hat
  local clickable = (step.manual or step.auto) and not step.blocked and not step.autoDone
  if step.estMinutes then
    row.where:SetText(Planner.minutesText(step.estMinutes))
  else
    row.where:SetText((clickable and step.manual and not step.done) and L.stepManualShort or "") -- 0.12.0: ein Schritt von Hand: der Klick hakt ihn ab
  end
  row.reason:SetText(stepSubText(entry) or "")
  -- 0.15.0: ein Schritt mit Quest oder Gegenstand bekommt rechts den Knopf "Link kopieren" (Wowhead-Link zum Kopieren)
  local target = stepWowTarget(step)
  if target then
    row.hide:SetWidth(96)
    setButtonText(row.hide, L.btnWowLink)
    row.hide:Show()
    row.hideMode = "wowlink"
    row.wowTarget = target
  end
  -- 0.17.0: ein offener Quest-Schritt bekommt "Auf Karte zeigen" links neben "Link kopieren" (zweiter Klick: Kartenpunkt entfernen).
  -- Ohne Quest-Schnittstelle des Spiels gibt es den Knopf nicht; ohne Ort für die Quest ist er ausgegraut (Waypoint.questState).
  if ns.Waypoint and not step.done and type(step.questID) == "number" and not ns.inCombat() then
    local state = ns.Waypoint.questState(step.questID)
    if state then
      row.show:ClearAllPoints()
      row.show:SetWidth(128)
      row.show:SetPoint("RIGHT", row, "RIGHT", -100, 0)
      row.show.goalhubOffset = 100
      setButtonText(row.show, state.text)
      row.show:Show()
      Compat.callMethod(row.show, "SetEnabled", state.enabled)
      row.waypointState = state
      row.waypointStep = step
    end
  end
end

local function fillTextRow(row, entry)
  row.goalhubNoHover = true
  if entry.kind == "heading" then
    placeTexts(row, "heading")
    Compat.callMethod(row.title, "SetFontObject", Theme.font("section", row))
    Theme.textColor(row.title, "title")
    if row.section then
      -- Dunkel: farbiger Abschnittsbalken statt Überschrift mit Linie
      row.title:SetText(entry.text or "")
      row.title:SetAlpha(0) -- der Text bleibt, gezeigt wird der Balken
      row.section:Set(entry.text or "", entry.count ~= nil and tostring(entry.count) or nil, entry.tone)
      local help = entry.help
      row.section:SetHelp(help and function()
        return help
      end or nil)
      row.section:Show()
      row.rule:Hide()
    else
      row.title:SetText((entry.text or "") .. (entry.count and (" (" .. tostring(entry.count) .. ")") or ""))
      row.rule:SetShown(Theme.warm())
    end
  else
    placeTexts(row, "note")
    row.title:SetText("")
    Theme.textColor(row.reason, "noteText")
    row.reason:SetText(entry.text or "")
  end
  row.where:SetText("")
  if entry.kind ~= "heading" then
    row.reason:SetWidth(NOTE_WIDTH)
    -- Hoehe aus der berechneten Zeilenhoehe (entryHeight), damit auch zweizeilige Hinweise ganz sichtbar sind
    row.reason:SetHeight(math.max(18, (entry.height or 22) - 4))
  else
    row.reason:SetText("")
  end
end

local function fillAddRow(row)
  row.title:SetText("")
  row.where:SetText("")
  row.reason:SetText("")
  row.hide:SetWidth(170)
  setButtonText(row.hide, L.btnAddGoal)
  row.hide:Show()
  -- 0.12.0: daneben "Fertige Ziele" (öffnet den Assistenten gleich auf der Bibliotheksseite)
  row.show:SetWidth(150)
  row.show:ClearAllPoints()
  row.show:SetPoint("RIGHT", row, "RIGHT", -174, 0)
  row.show.goalhubOffset = 174
  setButtonText(row.show, L.hubLibOpen)
  row.show:Show()
  -- 0.15.0: daneben "Ziele teilen" (Weitergeben und Einlesen)
  row.down:SetWidth(130)
  row.down:ClearAllPoints()
  row.down:SetPoint("RIGHT", row, "RIGHT", -328, 0)
  row.down.goalhubOffset = 328
  setButtonText(row.down, L.btnShare)
  row.down:Show()
  row.hideMode = "addgoal"
end

local function fillBudgetRow(row)
  placeButtons(row, "budget")
  local budget = Planner.budget()
  row.title:SetText(L.budgetLabel) -- 0.16.2: das "(?)" ist sichtbar; der Tooltip der Zeile erklärt Zeitbudget und Schätzung
  row.title:SetWidth(200)
  row.where:SetText("")
  row.reason:SetText("")
  setButtonText(row.show, L.budget30)
  setButtonText(row.down, L.budget60)
  setButtonText(row.hide, L.budget120)
  if Theme.book() then
    -- Dunkel: die gewählte Schaltfläche ist deutlich gewählt (Goldrand, helle Fläche, dunkle Schrift) statt ausgegraut
    markSelected(row.show, budget == 30)
    markSelected(row.down, budget == 60)
    markSelected(row.hide, budget == 120)
  else
    -- Die gewählte Schaltfläche ist hervorgehoben (nicht mehr drückbar)
    Compat.callMethod(row.show, "SetEnabled", budget ~= 30)
    Compat.callMethod(row.down, "SetEnabled", budget ~= 60)
    Compat.callMethod(row.hide, "SetEnabled", budget ~= 120)
  end
  row.show:Show()
  row.down:Show()
  row.hide:Show()
  row.hideMode = "budget"
end

local function fillActiveRow(row, entry)
  local active = entry.active
  bookIcon(row, KIND_ICONS[active.kind] or KIND_ICONS.other)
  row.title:SetText(L.nowHeading .. ": " .. (active.title or ""))
  row.where:SetText(active.goneAt and L.planAsk or Tracker.elapsedText(active))
  row.reason:SetText("")
  setButtonText(row.show, active.goneAt and L.btnYesDone or L.btnDone)
  setButtonText(row.hide, active.goneAt and L.btnNoRunning or L.btnCancelRun)
  row.show:Show()
  row.hide:Show()
  row.hideMode = "active"
end

local function fillPlanRow(row, entry)
  local candidate = entry.candidate
  bookIcon(row, candidateIcon(candidate))
  row.title:SetText(entry.number and string.format(L.planNumbered, entry.number, candidate.title) or candidate.title)
  row.where:SetText(Planner.minutesText(candidate.minutes))
  row.reason:SetText(candidate.reason or "")
  if candidate.longReason then
    entry.subLines = 2 -- der Händlersatz bricht um
  end
  setButtonText(row.show, L.btnGo)
  setButtonText(row.hide, L.btnSkip)
  row.show:Show()
  row.hide:Show()
  row.hideMode = "plan"
end

local function fillRestRow(row, entry)
  local candidate = entry.candidate
  bookIcon(row, candidateIcon(candidate))
  row.title:SetText(candidate.title)
  row.where:SetText(Planner.minutesText(candidate.minutes))
  row.reason:SetText(candidate.restReason or "")
  row.hideMode = "rest"
end

local function fillRestHeading(row)
  placeTexts(row, "heading")
  Compat.callMethod(row.title, "SetFontObject", Theme.font("section", row))
  Theme.textColor(row.title, "title")
  local headText = state.restOpen and headingText(L.planRestHeadingOpen, L.planRestHeadingOpenCaps) or headingText(L.planRestHeading, L.planRestHeadingCaps)
  if row.section then
    row.title:SetText(headText)
    row.title:SetAlpha(0)
    row.section:Set(headText, nil, "red")
    row.section:SetHelp(nil)
    row.section:Show()
  else
    row.title:SetText(headText)
  end
  row.where:SetText("")
  row.reason:SetText("")
end

local function fillGoStandRow(row)
  row.title:SetText("")
  row.where:SetText("")
  row.reason:SetText("")
  row.hide:SetWidth(170)
  setButtonText(row.hide, L.btnGoStand)
  row.hide:Show()
  row.hideMode = "gostand"
end

-- Dunkel: Arten von Zeilen mit Unterlage (eine Karte: etwas hellere Fläche mit feiner Goldlinie, row.card) und mit
-- wachsender Höhe (bookLayout)
local PLATE_KINDS = { loot = true, ctype = true, gold = true, place = true, find = true, shop = true, plan = true, restitem = true, remind = true, char = true, goal = true, carry = true, active = true }

-- Platz, den die sichtbaren Schaltflächen rechts in der Zeile brauchen (0 ohne Schaltflächen)
local function buttonSpan(row)
  local span = 0
  for _, button in ipairs({ row.hide, row.show, row.down, row.star }) do
    if button:IsShown() then
      span = math.max(span, (button.goalhubOffset or 0) + (button:GetWidth() or 0))
    end
  end
  return span
end

-- Dunkel (0.10.1): ordnet eine Karte. Symbol links (36), daneben der Titel (eine Zeile) und der Zweittext (eine Zeile, gedämpft),
-- Werte rechtsbündig in einer festen Spalte (row.cardValue), die Schaltflächen rechts außen auf einer Linie. Der Zweittext besteht aus
-- "wo/wann" und Grund, durch " · " verbunden; was nicht passt, wird mit "..." gekürzt, der volle Text steht im Tooltip der Karte. where
-- und reason bleiben als unsichtbare Textträger (Tooltips und Prüfungen lesen sie). Zeilen ohne Titel (Erinnerung, Rolle) zeigen ihren
-- Satz auf bis zu zwei Zeilen. Liefert die Höhe der Karte.
local function joinParts(a, b)
  local out = {}
  for _, text in ipairs({ a, b }) do
    if type(text) == "string" and text ~= "" then
      out[#out + 1] = text
    end
  end
  return table.concat(out, " · ")
end

-- Dunkel (0.10.1 Feinschliff): höchstens EIN roter Text-Knopf je Zeile (die Hauptaktion), alles Weitere ein kleiner quadratischer
-- Symbolknopf (22) mit demselben Knopftext im Tooltip (Skin.symbolize). Je Art der Zeile: welcher Knopf welches Symbol bekommt. needs: nur,
-- wenn dieser andere Knopf der Zeile da ist (sonst bleibt der einzige Knopf ein Textknopf).
local BOOK_SYMBOLS = {
  goal = { star = "star", show = "up", down = "down", hide = "cross" },
  carry = { hide = "cross" },
  plan = { hide = "moon" }, -- 0.11.1: "Heute nicht" hat ein eigenes Symbol (Mond); das Kreuz bleibt dem Entfernen vorbehalten
  active = { hide = "cross" }, -- bei "Nein, läuft noch" (goneAt) bleibt es ein Textknopf, siehe bookSymbols
  find = { hide = "cross" },
  remind = { hide = "cross", needs = "show" }, -- nur neben "Auf Karte zeigen"; sonst bleibt "Erledigt" ein Textknopf
  role = { hide = "more" },
}
Hub.BOOK_SYMBOLS = BOOK_SYMBOLS
local BUTTON_NAMES = { "hide", "down", "show", "star" } -- von rechts nach links

-- Die Maus ist über der Zeile (oder einem ihrer Knöpfe): die Symbolknöpfe sind voll sichtbar, sonst zurückhaltend (Deckkraft 0,55)
local function symbolHot(row, on)
  for _, name in ipairs(BUTTON_NAMES) do
    local button = row[name]
    if button.goalhubSymbolKind then
      button.goalhubHot = on
      if button.goalhubRepaint then
        button:goalhubRepaint()
      end
    end
  end
end

local function mouseIsOver(frame)
  local ok, over = pcall(frame.IsMouseOver, frame)
  return ok and over == true
end

-- Setzt die Symbole der Knöpfe dieser Zeile (nach dem Füllen, vor der Anordnung); Zeilen ohne Eintrag bekommen nur Textknöpfe
local function bookSymbols(row, entry)
  local map = BOOK_SYMBOLS[entry.kind]
  for _, name in ipairs(BUTTON_NAMES) do
    local button = row[name]
    local kind = map and map[name]
    if kind and map.needs and not row[map.needs]:IsShown() then
      kind = nil
    end
    -- 0.11.1: "Nein, läuft noch" ist eine Antwort, kein Entfernen: Textknopf ohne Kreuz
    if kind and entry.kind == "active" and name == "hide" and entry.active and entry.active.goneAt then
      kind = nil
    end
    Skin.symbolize(button, kind)
    if not kind then
      button:SetHeight(20)
    end
  end
  symbolHot(row, row.goalhubRowHot == true)
end

-- Dunkel: die Schaltflächen einer Karte sitzen rechts außen auf einer Linie. Textknöpfe sind alle gleich breit (die Breite der breitesten
-- Beschriftung, mindestens base), Symbolknöpfe quadratisch (22). Bei Zielen hat jeder Knopf seinen festen Platz, auch wenn er fehlt (Hoch beim
-- ersten, Runter beim letzten Ziel), damit der Stern in jeder Zeile in derselben Spalte steht.
local BUTTON_BASE = { goal = 60, budget = 100, carry = 120 }

local function bookButtons(row, entry)
  local any = false
  for _, name in ipairs(BUTTON_NAMES) do
    if row[name]:IsShown() then
      any = true
    end
  end
  if not any then
    return
  end
  local width = BUTTON_BASE[entry.kind == "goal" and "goal" or (entry.kind == "carry" and "carry" or "other")] or 84
  for _, name in ipairs(BUTTON_NAMES) do
    local button = row[name]
    local label = button.goalhubLabel
    local text = label and label:GetStringWidth()
    if button:IsShown() and not button.goalhubSymbolKind and type(text) == "number" and text == text then
      width = math.max(width, math.ceil(text) + 20)
    end
  end
  if Theme.refined() and (entry.kind == "plan" or entry.kind == "carry") then
    width = math.max(width, 130) -- die Hauptaktion ist breit und überall gleich
  end
  local reserve = entry.kind == "goal"
  local x = 0
  for _, name in ipairs(BUTTON_NAMES) do
    local button = row[name]
    local w = button.goalhubSymbolKind and Skin.METRIC.symbol or width
    if button:IsShown() then
      button:SetWidth(w)
      button:ClearAllPoints()
      button:SetPoint("RIGHT", row, "RIGHT", -x, 0)
      button.goalhubOffset = x
    end
    if button:IsShown() or reserve then
      -- 0.10.1 nach Prüfung: hinter dem Kreuz (entfernen, abbrechen, wegwerfen) mindestens 10 Abstand zum nächsten Knopf, damit man nicht
      -- aus Versehen das Falsche trifft
      x = x + w + (button.goalhubSymbolKind == "cross" and Skin.METRIC.crossGap or 4)
    end
  end
end

local function bookLayout(row, entry)
  bookButtons(row, entry)
  local span = buttonSpan(row)
  local x = row.icon:IsShown() and TEXT_X or 12 -- ohne Symbol rückt der Text nach links (kein Loch)
  local right = (span > 0) and (span + 12) or 6
  local valueText = row.cardValue
  local valueW = (type(valueText) == "string" and valueText ~= "") and (row.cardValueW or BOOK_VALUE_W) or 0
  local free = ROW_W - x - right - (valueW > 0 and (valueW + 8) or 0)
  row.where:Hide()
  row.reason:Hide()
  local title = row.title:GetText()
  local hasTitle = type(title) == "string" and title ~= ""
  local sub = row.cardSub or joinParts(row.where:GetText(), row.reason:GetText())
  local lineH = Theme.refined() and 14 or 12
  local extra = lineH * ((hasTitle and entry.subLines or 1) - 1)
  local compact = entry.kind == "place" -- 0.22.0: Händlerzeile, niedriger als eine Karte (Symbol 24)
  if compact then
    row.icon:SetSize(24, 24)
    row.icon:ClearAllPoints()
    row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 4, -4)
  end
  row.title:ClearAllPoints()
  row.title:SetPoint("TOPLEFT", row, "TOPLEFT", x, compact and -3 or -BOOK_TITLE_Y)
  row.title:SetWidth(free)
  row.title:SetHeight(16)
  pcall(row.title.SetWordWrap, row.title, false)
  pcall(row.title.SetMaxLines, row.title, 1)
  row.sub:ClearAllPoints()
  row.sub:SetWidth(free)
  if hasTitle then
    -- 0.16.1: entry.subLines (2 oder 3): der Satz "warum" bricht um und wird nie abgeschnitten ("Was farme ich heute?")
    local lines = entry.subLines or 1
    row.sub:SetPoint("TOPLEFT", row, "TOPLEFT", x, compact and -19 or -BOOK_SUB_Y)
    row.sub:SetHeight(lineH * lines)
    pcall(row.sub.SetWordWrap, row.sub, lines > 1)
    pcall(row.sub.SetMaxLines, row.sub, lines)
    Theme.setFont(row.sub, "note")
    Theme.textColor(row.sub, row.subRole or "detail")
  else
    -- ein Satz ohne Titel: bis zu zwei Zeilen, in Textfarbe
    row.sub:SetPoint("TOPLEFT", row, "TOPLEFT", x, -6)
    row.sub:SetHeight(32)
    pcall(row.sub.SetWordWrap, row.sub, true)
    pcall(row.sub.SetMaxLines, row.sub, 2)
    Theme.setFont(row.sub, "line")
    Theme.textColor(row.sub, row.subRole or "body2")
  end
  row.sub:SetText(sub)
  row.sub:SetShown(sub ~= "")
  if valueW > 0 then
    row.value:ClearAllPoints()
    row.value:SetPoint("RIGHT", row, "RIGHT", -right, 0)
    row.value:SetWidth(valueW)
    row.value:SetText(valueText)
    row.value:Show()
  else
    row.value:SetText("")
    row.value:Hide()
  end
  if entry.kind == "goal" or entry.bar then
    -- der Fortschritt als dünner Balken unter dem Zweittext, so breit wie der Text (0.16.0: auch Gold pro Stunde im Vergleich, entry.bar)
    row.barObj:ClearAllPoints()
    -- 0.11.1: Zweitzeile endet bei 34, der Balken (4 hoch) beginnt bei 38: 4 Punkt Abstand
    row.barObj:SetPoint("TOPLEFT", row, "TOPLEFT", x, -(BOOK_CARD_H + extra - 6))
    row.barObj:SetSize(free, 4)
    row.barObj.inner = free - 2
    row.barObj.fill:SetHeight(2)
    row.barObj:SetProgress(row.barObj.goalhubProgress or 0, row.barObj.goalhubDone)
  end
  row.rule:SetShown(true)
  if compact then
    return KIND_HEIGHT.place
  end
  return BOOK_CARD_H + extra
end

-- Dunkel: ein Schritt eines Ziels als kompakte Zeile (22 hoch, mit Hinweis 44): Symbol 18, Titel, die Zeit rechts als Wert
local function bookCompact(row, entry)
  local hint = stepSubText(entry) ~= nil
  local right = row.hide:IsShown() and ((row.hide:GetWidth() or 96) + 12) or 6 -- 0.15.0: Platz für "Link kopieren"
  local x = (entry.step and entry.step.info) and 34 or 28 -- Hinweisschritte sind eingerückt
  local valueText = row.where:GetText()
  local valueW = (type(valueText) == "string" and valueText ~= "") and 90 or 0
  local free = ROW_W - x - right - (valueW > 0 and (valueW + 8) or 0)
  row.where:Hide()
  row.reason:Hide()
  row.icon:ClearAllPoints()
  row.icon:SetSize(16, 16)
  row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 7, -3)
  row.title:ClearAllPoints()
  row.title:SetPoint("TOPLEFT", row, "TOPLEFT", x, -3)
  row.title:SetWidth(free)
  row.title:SetHeight(16)
  pcall(row.title.SetWordWrap, row.title, false)
  pcall(row.title.SetMaxLines, row.title, 1)
  if hint then
    row.sub:ClearAllPoints()
    row.sub:SetPoint("TOPLEFT", row, "TOPLEFT", x, -21)
    row.sub:SetWidth(ROW_W - x - right)
    row.sub:SetHeight(14)
    pcall(row.sub.SetWordWrap, row.sub, false)
    pcall(row.sub.SetMaxLines, row.sub, 1)
    Theme.setFont(row.sub, "note")
    Theme.textColor(row.sub, "detail")
    row.sub:SetText(row.reason:GetText())
    row.sub:Show()
  else
    row.sub:SetText("")
    row.sub:Hide()
  end
  if valueW > 0 then
    row.value:ClearAllPoints()
    row.value:SetPoint("TOPRIGHT", row, "TOPRIGHT", -right, -3)
    row.value:SetWidth(90)
    row.value:SetText(valueText)
    row.value:Show()
  else
    row.value:SetText("")
    row.value:Hide()
  end
  row.rule:SetShown(true)
  return hint and BOOK_CARD_H or 24
end

-- "Veredelt": der Hauptknopf einer Zeile ist rot (Wieder aufnehmen und die Zeile, die jetzt dran ist), diese Zeile ist zart rot unterlegt
-- und hat links eine rote Kante. Zeilen werden wiederverwendet: darum wird beides bei jedem Füllen neu gesetzt.
local function refinedRow(row, entry)
  local now = entry.now == true or entry.highlight == true -- 0.22.0: der nächste Händler leuchtet wie die Zeile, die dran ist
  local kind = (now or entry.kind == "carry") and "primary" or "quiet"
  if row.show.goalhubKind ~= kind then
    row.show.goalhubKind = kind
    if row.show.goalhubRepaint then
      row.show:goalhubRepaint()
    end
  end
  if now and not row.nowBg then
    row.nowBg = row:CreateTexture(nil, "BORDER")
    row.nowBg:SetAllPoints(row)
    Theme.fill(row.nowBg, "nowFill")
    row.nowEdge = row:CreateTexture(nil, "ARTWORK")
    row.nowEdge:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.nowEdge:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    row.nowEdge:SetWidth(3)
    Theme.fill(row.nowEdge, "nowEdge")
  end
  if row.nowBg then
    row.nowBg:SetShown(now)
    row.nowEdge:SetShown(now)
  end
end

local function fillRow(row, entry)
  row.entry = entry
  row:Show()
  resetRow(row)
  if entry.kind == "find" then
    fillFindRow(row, entry.find)
  elseif entry.kind == "char" then
    fillCharRow(row, entry)
  elseif entry.kind == "shop" then
    fillShopRow(row, entry)
  elseif entry.kind == "remind" then
    fillRemindRow(row, entry)
    Theme.textColor(row.reason, entry.item.urgent and "error" or "body2")
    row.subRole = entry.item.urgent and "error" or "body2"
  elseif entry.kind == "role" then
    fillRoleRow(row, entry)
  elseif entry.kind == "goal" then
    fillGoalRow(row, entry)
  elseif entry.kind == "step" then
    fillStepRow(row, entry)
  elseif entry.kind == "heading" or entry.kind == "note" then
    fillTextRow(row, entry)
  elseif entry.kind == "carry" then
    fillCarryRow(row, entry)
  elseif entry.kind == "carryall" then
    fillCarryAllRow(row)
  elseif entry.kind == "gearedit" then
    fillGearEditRow(row, entry)
  elseif entry.kind == "wowlink" then
    fillWowLinkRow(row, entry)
  elseif entry.kind == "addgoal" then
    fillAddRow(row)
  elseif entry.kind == "budget" then
    fillBudgetRow(row)
  elseif entry.kind == "active" then
    fillActiveRow(row, entry)
  elseif entry.kind == "plan" then
    fillPlanRow(row, entry)
  elseif entry.kind == "restitem" then
    fillRestRow(row, entry)
  elseif entry.kind == "restheading" then
    fillRestHeading(row)
  elseif entry.kind == "gostand" then
    fillGoStandRow(row)
  elseif entry.kind == "loot" or entry.kind == "ctype" then
    ns.FarmPage.fill(row, entry)
  elseif entry.kind == "gold" then
    ns.GoldPage.fill(row, entry)
  elseif entry.kind == "place" then
    ns.Ammo.fill(row, entry) -- 0.22.0: kompakte Händlerzeile
  else
    fillMoreRow(row, entry)
  end
  if row.plate then
    row.plate:SetShown(PLATE_KINDS[entry.kind] == true) -- Dunkel: Unterlage hinter den Zeilen mit Inhalt
  end
  -- 0.11.1: der Fund, zu dem ein Klick auf einen Ausrüstungsplatz geführt hat, leuchtet kurz auf (Hub.showFind)
  if row.flash then
    row.flash:Hide()
  end
  if entry.kind == "find" and Hub.isFlashed(entry.find) then
    row.flash = row.flash or makeBackground(row, "accent", FLASH_ALPHA)
    if row.flash then
      row.flash:Show()
    end
  end
  if Theme.book() then
    bookSymbols(row, entry) -- 0.10.1 Feinschliff: höchstens ein Textknopf je Zeile, alles Weitere ein Symbolknopf
    if entry.kind == "role" and row.hide:IsShown() and row.hide.goalhubSymbolKind then
      -- Rollenzeile (keine Karte): "Passt" als Textknopf, "Ändern" als Symbol rechts außen
      row.hide:ClearAllPoints()
      row.hide:SetPoint("RIGHT", row, "RIGHT", 0, 0)
      row.show:ClearAllPoints()
      row.show:SetPoint("RIGHT", row, "RIGHT", -(Skin.METRIC.symbol + 4), 0)
      row.show.goalhubOffset = Skin.METRIC.symbol + 4
    end
  end
  if Theme.book() and PLATE_KINDS[entry.kind] then
    entry.bookFit = bookLayout(row, entry) -- 0.10.1: eine Karte ohne Kasten, mit dünner Trennlinie darunter
  elseif Theme.book() and entry.kind == "step" then
    entry.bookFit = bookCompact(row, entry)
  end
  if Theme.refined() then
    refinedRow(row, entry)
  end
end

local function rowTooltip(row)
  local entry = row.entry
  if not entry then
    return nil
  end
  if entry.kind == "find" then
    local find = entry.find
    local lines = {}
    if not find.tooltipLink then
      -- Der Fund meint nicht genau einen Gegenstand (Material, Plunder): der Fundtitel ist die Kopfzeile
      lines[1] = find.title or ""
    end
    local rule = Treasures.rules[find.rule]
    if rule then
      lines[#lines + 1] = L[rule.titleKey] .. ": " .. L[rule.explainKey]
    end
    lines[#lines + 1] = find.reason or ""
    if find.sellHint then
      lines[#lines + 1] = find.sellHint -- 0.16.2: wo sich der Verkauf lohnt
    end
    if find.reserveLine then
      lines[#lines + 1] = find.reserveLine -- 0.17.0: für welches Ziel etwas zurückgehalten wird
    end
    if find.sourceLine then
      lines[#lines + 1] = find.sourceLine -- 0.16.2: woher der Preis kommt (Scan mit Alter, Auctionator, dein Preis, Händler)
    end
    if find.hint then
      lines[#lines + 1] = find.hint -- 0.12.1: bei sicheren "Kann weg"-Funden der Hinweis auf mögliche Folgequests
    end
    lines[#lines + 1] = find.placesText or Hub.whereText(find.where)
    if find.action == "sellother" then
      lines[#lines + 1] = L.valTipOther -- 0.16.2: dieser Fund liegt nicht bei dir: erst mit dem Charakter einloggen
    end
    return lines, find.tooltipLink
  elseif entry.kind == "goal" then
    local e = entry.entry
    local lines = { e.result.title or "", L[e.def.explainKey] }
    if e.result.summary then
      lines[#lines + 1] = e.result.summary
    end
    if ns.Eta then
      local _, etaTips = ns.Eta.display(e) -- 0.13.0: die Restzeit mit ihrer Grundlage
      for _, text in ipairs(etaTips or {}) do
        lines[#lines + 1] = text
      end
    end
    if e.note and e.note ~= "" then
      lines[#lines + 1] = string.format(L.goalNoteLine, e.note)
    end
    lines[#lines + 1] = L.tipGoalCard
    lines[#lines + 1] = L.tipGoalRightClick
    return lines
  elseif entry.kind == "loot" or entry.kind == "ctype" then
    return ns.FarmPage.tooltip(entry)
  elseif entry.kind == "gold" then
    return ns.GoldPage.tooltip(entry)
  elseif entry.kind == "place" then
    return entry.tip -- 0.22.0: alles Wichtige steht schon in der Zeile; der Tooltip wiederholt es mit Quelle und Rechtsklick
  elseif entry.kind == "budget" then
    return Hub.budgetTip()
  elseif entry.kind == "carry" then
    return { entry.item.title or "", L.carryExplain }
  elseif entry.kind == "plan" or entry.kind == "restitem" then
    local candidate = entry.candidate
    local lines = { candidate.title, candidate.reason or "", Planner.minutesText(candidate.minutes) }
    if candidate.hint then
      lines[#lines + 1] = candidate.hint
    end
    return lines
  elseif entry.kind == "step" then
    local lines = { entry.step.title or "" }
    if entry.step.blocked then
      lines[#lines + 1] = entry.step.blocked
    end
    if entry.step.detail then
      lines[#lines + 1] = entry.step.detail
    end
    if entry.step.hint then
      lines[#lines + 1] = entry.step.hint
    end
    local step = entry.step
    if (step.manual or step.auto) and not step.blocked then
      if step.autoDone then
        lines[#lines + 1] = L.stepAutoDoneTip -- erkannt: der Klick tut nichts
      elseif step.auto and not step.ticked then
        lines[#lines + 1] = L.stepAutoTip -- GoalHub hakt selbst ab; erkennt es den Schritt nicht, hilft der Klick
      else
        lines[#lines + 1] = L.stepManualTip -- 0.12.0: ein Klick hakt den Schritt ab oder öffnet ihn wieder
      end
    end
    return lines
  elseif entry.kind == "char" then
    local rec = ns.db and ns.db.chars[entry.key]
    if rec then
      return { string.format(L.stockTipAges, ageLine(rec, "equipped", "ageNeverSeen"), ageLine(rec, "bags", "ageNeverSeen"),
        ageLine(rec, "bank", "ageNeverOpened"), ageLine(rec, "mail", "ageNeverOpened"),
        ageLine(rec, "professions", "ageNeverSeen"), ageLine(rec, "reputations", "ageNeverSeen")) }
    end
  end
  return nil
end

local function askSwitch(active, candidate)
  state.confirmMode = "switch"
  state.confirmStart = candidate.key
  ui.confirmText:SetText(string.format(L.confirmSwitch, active.title or "", candidate.title or ""))
  setButtonText(ui.confirmYes, L.btnSwitchYes)
  ui.confirm:Show()
end

local function askRemoveGoal(goal)
  state.confirmMode = "goal"
  state.confirmGoal = goal.uid -- die uid, nicht die Listen-Nummer: die Liste kann sich inzwischen ändern
  ui.confirmText:SetText(L.confirmRemoveGoal)
  setButtonText(ui.confirmYes, L.btnRemoveYes)
  ui.confirm:Show()
end

-- "Gestern offen" weglegen (0.10.1 nach Prüfung): das Kreuz liegt neben dem Hauptknopf, darum eine kurze Rückfrage
local function askDropCarry(uid)
  state.confirmMode = "carry"
  state.confirmCarry = uid -- die uid, nicht die Listen-Nummer
  ui.confirmText:SetText(L.confirmCarryDrop)
  setButtonText(ui.confirmYes, L.btnCarryDropYes)
  ui.confirm:Show()
end
Hub.askDropCarry = askDropCarry

-- 0.17.0: ein eigener Kartenpunkt des Spielers soll ersetzt werden: erst fragen (Waypoint.set); fn setzt den neuen Punkt
function Hub.askWaypoint(fn)
  state.confirmMode = "waypoint"
  state.confirmWaypoint = fn
  ui.confirmText:SetText(L.wpReplaceAsk)
  setButtonText(ui.confirmYes, L.wpReplaceYes)
  ui.confirm:Show()
end

local function askForget(key)
  if key == ns.charKey() then
    return -- den aktuellen Charakter kann man nicht vergessen
  end
  state.confirmMode = "forget"
  setButtonText(ui.confirmYes, L.btnForgetYes)
  state.forgetKey = key
  local rec = ns.db and ns.db.chars[key]
  ui.confirmText:SetText(string.format(L.confirmForget, (rec and rec.name) or key))
  ui.confirm:Show()
end

-- Rechtsklick auf eine Händlerzeile in "Munition kaufen": erst fragen, dann vergessen
function Hub.askForgetVendor(id, name)
  state.confirmMode = "vendor"
  state.confirmVendor = id
  ui.confirmText:SetText(string.format(L.ammoForgetAsk, name or "?"))
  setButtonText(ui.confirmYes, L.btnForgetYes)
  ui.confirm:Show()
end

local function newRowButton(parent, width, height, onClick)
  return newButton(parent, width, height, onClick, "quiet") -- 0.11.1: ruhige Knöpfe in Listenzeilen
end

local function buildRow(index)
  local row = makeFrame("Button", nil, ui.page, nil)
  row:SetSize(ROW_W, ROW_HEIGHT)
  row:SetPoint("TOPLEFT", ui.page, "TOPLEFT", 16, LIST_TOP - (index - 1) * ROW_HEIGHT)
  row.card = Theme.card(row) -- Ziel-Karten zeigen sie immer, im Aussehen Dunkel jede Zeile mit Inhalt (resetRow, fillGoalRow, fillRow)
  row.icon = Theme.icon(row, Theme.book() and Skin.METRIC.iconCard or 30)
  if Theme.book() then
    row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 4, -4) -- Dunkel: Symbol 36 in einer Karte von 44
  else
    row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)
  end
  row.title = makeText(row, "rowTitle")
  row.where = makeText(row, "note")
  -- Der Grund darf über zwei Zeilen umbrechen; was dann noch übersteht, steht im Tooltip
  row.reason = makeText(row, "line")
  row.reason:SetHeight(REASON_HEIGHT)
  pcall(row.reason.SetWordWrap, row.reason, true)
  pcall(row.reason.SetMaxLines, row.reason, 2)
  placeTexts(row, "default")
  if Theme.book() then
    -- 0.10.1: Zweittext (eine Zeile) und Wert (rechtsbündig in fester Spalte); bookLayout füllt beide
    row.sub = makeText(row, "note")
    row.value = makeText(row, "number")
    row.value:SetJustifyH("RIGHT")
    pcall(row.value.SetWordWrap, row.value, false)
    pcall(row.value.SetMaxLines, row.value, 1)
    Theme.textColor(row.value, "valueText")
    row.sub:Hide()
    row.value:Hide()
  end
  -- Fortschrittsbalken der Ziele
  row.barObj = Theme.bar(row, Theme.book() and 100 or 150, 6, { classicDone = true })
  row.barObj:SetPoint("TOPLEFT", row, "TOPLEFT", 96, -21)
  row.barBg, row.bar = row.barObj, row.barObj.fill
  row.rule = row:CreateTexture(nil, "BORDER") -- feine Linie unter Überschriften (nur "warm")
  row.rule:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
  row.rule:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
  row.rule:SetHeight(1)
  Theme.fill(row.rule, Theme.book() and "rowLine" or "cardBorder")
  row.rule:Hide()
  if Theme.book() then
    -- Dunkel: farbiger Abschnittsbalken für Überschriften (Skin.section), Breite wie die Zeile
    row.section = Skin.section(row, "", nil, "green")
    row.section:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -3)
    row.section:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, -3)
    row.section:SetHeight(20)
    row.section:Hide()
  end
  row.show = newRowButton(row, 60, 20, function()
    local entry = row.entry
    if not entry then
      return
    end
    if row.waypointStep and entry.kind == "step" then
      -- 0.17.0: Auf Karte zeigen / Kartenpunkt entfernen
      ns.Waypoint.toggleQuest(row.waypointStep.questID, row.waypointStep.title)
      Hub.refreshGoals()
      return
    end
    if entry.kind == "gold" then
      ns.GoldPage.onButton(entry)
      return
    end
    if entry.kind == "place" then
      if entry.action then
        entry.action()
      end
      return
    end
    if entry.kind == "addgoal" then
      if ns.GoalWizard then
        ns.GoalWizard.openLibrary()
      end
      return
    end
    if row.hideMode == "goal" and entry.kind == "goal" then
      Goals.move(entry.entry.index, -1)
      Hub.refreshGoals()
    elseif row.hideMode == "carry" and entry.kind == "carry" then
      local goal, err = Goals.resume(entry.item.uid)
      if not goal then
        ns.print(L[err] or L.goalErrParam)
      end
      Hub.refreshGoals()
    elseif row.hideMode == "budget" then
      Planner.setBudget(30)
      Hub.refresh()
    elseif row.hideMode == "active" then
      local active = Planner.active()
      if active and active.goneAt then
        Planner.confirmDone()
      else
        Planner.finish(true)
      end
      Hub.refresh()
    elseif row.hideMode == "plan" then
      local active = Planner.active()
      if active then
        -- Es läuft schon ein Vorschlag: erst nachfragen, nicht still abbrechen
        askSwitch(active, entry.candidate)
      else
        Planner.start(entry.candidate.key)
        Hub.refresh()
      end
    elseif row.hideMode == "role" and entry.kind == "role" then
      local rec = ns.db and ns.db.chars[entry.key]
      if rec then
        rec.roleConfirmed = true -- "Passt": die Frage verschwindet
        Hub.refresh()
      end
    elseif entry.kind == "find" and entry.find.action == "shopping" then
      local shop = entry.find.shop
      if shop then
        ns.Shopping.add(shop.id, shop.count, entry.find.title)
      end
    elseif entry.kind == "remind" then
      ns.Ammo.toggle(entry.item.vendor)
    elseif entry.kind == "find" then
      Hub.showItem(entry.find)
    end
  end)
  row.star = newRowButton(row, 62, 20, function()
    local entry = row.entry
    if entry and entry.kind == "goal" then
      Goals.update(entry.entry.uid, { favorite = not entry.entry.favorite })
      Hub.refreshGoals()
    end
  end)
  row.down = newRowButton(row, 24, 20, function()
    local entry = row.entry
    if entry and entry.kind == "addgoal" then
      if ns.ShareWindow then
        ns.ShareWindow.open()
      end
      return
    end
    if row.hideMode == "budget" then
      Planner.setBudget(60)
      Hub.refresh()
    elseif entry and entry.kind == "goal" then
      Goals.move(entry.entry.index, 1)
      Hub.refreshGoals()
    end
  end)
  row.hide = newRowButton(row, 100, 20, function()
    local entry = row.entry
    if not entry then
      return
    end
    if row.hideMode == "forget" and entry.kind == "char" then
      askForget(entry.key)
    elseif row.hideMode == "goal" and entry.kind == "goal" then
      askRemoveGoal(entry.entry.goal)
    elseif row.hideMode == "addgoal" then
      if ns.GoalWizard then
        ns.GoalWizard.open()
      end
    elseif row.hideMode == "carry" and entry.kind == "carry" then
      askDropCarry(entry.item.uid) -- in allen drei Aussehen mit Rückfrage (0.11.1)
    elseif row.hideMode == "carryall" then
      Goals.resumeAll()
      Hub.refreshGoals()
    elseif row.hideMode == "gearedit" then
      if entry.supply then
        if ns.SupplyWindow then
          ns.SupplyWindow.open(entry.uid)
        end
      elseif ns.GearPlanner then
        ns.GearPlanner.open(entry.uid)
      end
    elseif row.hideMode == "wowlink" then
      local target = row.wowTarget
      if target and ns.LinkBox then
        ns.LinkBox.open(target.kind, target.id)
      end
    elseif row.hideMode == "budget" then
      Planner.setBudget(120)
      Hub.refresh()
    elseif row.hideMode == "active" then
      local active = Planner.active()
      if active and active.goneAt then
        Planner.denyGone()
      else
        Planner.finish(false)
      end
      Hub.refresh()
    elseif row.hideMode == "plan" then
      Planner.skip(entry.candidate.key)
      Hub.refresh()
    elseif row.hideMode == "gostand" then
      Hub.setTab("stock")
    elseif row.hideMode == "shop" and entry.kind == "shop" then
      ns.Shopping.remove(entry.item.id)
    elseif row.hideMode == "remind" and entry.kind == "remind" then
      ns.Reminders.dismiss(entry.item.key)
    elseif row.hideMode == "role" and entry.kind == "role" then
      Hub.changeRole(entry.key)
    elseif entry.kind == "find" then
      hideTip()
      Treasures.ignore(entry.find)
    end
  end)
  placeButtons(row, "default")
  -- Symbolknöpfe (Aussehen Dunkel) zeigen im Tooltip zuerst den Knopftext, darunter den Satz "wofür ist das"
  local function symbolTip(button, textFn)
    attachTip(button, function()
      local text, link = textFn()
      if button.goalhubSymbolKind and text then
        local lines = { Hub.buttonText(button) }
        if type(text) == "string" then
          lines[#lines + 1] = text
        else
          for _, line in ipairs(text) do
            lines[#lines + 1] = line
          end
        end
        return lines, link
      end
      return text, link
    end)
  end
  symbolTip(row.star, function()
    return L.tipFavorite
  end)
  symbolTip(row.show, function()
    if row.entry and row.entry.kind == "remind" and row.entry.item.vendor then
      local state = ns.Ammo.buttonState(row.entry.item.vendor)
      return state and state.tip
    end
    if row.waypointState and row.entry and row.entry.kind == "step" then
      return row.waypointState.tip -- 0.17.0: Auf Karte zeigen
    end
    if row.hideMode == "gold" then
      return L.goldTipShow
    elseif row.hideMode == "goldgo" or row.hideMode == "place" then
      return (row.entry and row.entry.actionTip) or L.goldTipGo
    elseif row.hideMode == "carry" then
      return L.tipResume
    elseif row.hideMode == "goal" then
      return Theme.book() and L.tipUpBook or L.tipUp -- Dunkel: ein ganzer Satz unter dem Knopftext
    elseif row.hideMode == "plan" then
      return L.tipGo
    elseif row.hideMode == "active" then
      return L.tipDone
    elseif row.hideMode == "budget" then
      return Hub.budgetTip()
    elseif row.hideMode == "addgoal" then
      return L.tipHubLib
    end
    if row.entry and row.entry.kind == "find" and row.entry.find.action == "shopping" then
      return L.tipShopAdd
    elseif row.hideMode == "role" then
      return L.tipRoleFits
    end
    return L.tipShow
  end)
  symbolTip(row.down, function()
    if row.hideMode == "budget" then
      return Hub.budgetTip()
    elseif row.hideMode == "addgoal" then
      return L.shareIntro -- 0.15.0: "Ziele teilen" sagt, wofür es ist
    end
    return Theme.book() and L.tipDownBook or L.tipDown
  end)
  symbolTip(row.hide, function()
    if row.hideMode == "forget" then
      return L.tipForget
    elseif row.hideMode == "goal" then
      return L.tipRemoveGoal
    elseif row.hideMode == "addgoal" then
      return L.tipAddGoal
    elseif row.hideMode == "wowlink" then
      return L.tipWowLink
    elseif row.hideMode == "carry" then
      return L.tipCarryDrop
    elseif row.hideMode == "carryall" then
      return L.tipResumeAll
    elseif row.hideMode == "gearedit" then
      return (row.entry and row.entry.supply) and L.tipSupplyEdit or L.tipGearEdit
    elseif row.hideMode == "plan" then
      return L.tipSkip
    elseif row.hideMode == "active" then
      return (row.entry and row.entry.active and row.entry.active.goneAt) and L.tipNoRunning or L.tipCancelRun
    elseif row.hideMode == "budget" then
      return Hub.budgetTip()
    elseif row.hideMode == "shop" then
      return L.tipShopRemove
    elseif row.hideMode == "remind" then
      return L.tipRemindDone
    elseif row.hideMode == "role" then
      return L.tipRoleChange
    end
    return L.tipHide
  end)
  -- Ein Klick auf eine Ziel-Karte klappt ihre Schritte auf oder zu, ein Rechtsklick öffnet das Menü des Ziels
  pcall(row.RegisterForClicks, row, "LeftButtonUp", "RightButtonUp")
  row:SetScript("OnClick", function(_, button)
    ns.safe("hub:click", function()
      local entry = row.entry
      if entry and entry.kind == "goal" then
        if button == "RightButton" then
          if ns.GoalBar then
            ns.GoalBar.openMenu(entry.entry.uid)
          end
          return
        end
        local key = Hub.goalKey(entry.entry)
        state.expanded[key] = not entry.open -- 0.22.0: true = auf, false = zu (nil = Standard: die ersten Ziele offen)
        Hub.refresh()
      elseif entry and entry.kind == "step" then
        -- 0.12.0: ein Schritt "von Hand" (Anleitung): der Klick hakt ihn ab oder öffnet ihn wieder; gesperrte Schritte reagieren nicht
        local step = entry.step
        if step and (step.manual or step.auto) and not step.blocked and not step.autoDone and entry.uid and button ~= "RightButton" then
          local function tick()
            local done, err = Goals.tickStep(entry.uid, step.key, not step.done)
            if not done then
              ns.print(Goals.errorText(err or "goalErrKind"))
            end
            Hub.refreshGoals()
          end
          if step.done and entry.goalDone and ns.GoalBar then
            -- Das Ziel ist erreicht: ein Haken zurück öffnet es wieder, darum erst fragen
            ns.GoalBar.dialog({ text = L.guideUntickAsk, yes = L.btnOk, onYes = function()
              tick()
            end })
          else
            tick()
          end
        end
      elseif entry and entry.kind == "restheading" then
        state.restOpen = not state.restOpen
        Hub.refresh()
      elseif entry and entry.kind == "loot" then
        ns.FarmPage.onClick(entry, button)
      elseif entry and (entry.kind == "gold" or entry.kind == "place") and entry.vendor and button == "RightButton" then
        if not ns.inCombat() then
          Hub.askForgetVendor(entry.vendor, entry.vendorName)
        end
      elseif entry and entry.kind == "gold" and entry.sessionId and button ~= "RightButton" then
        ns.GoldPage.openSession(entry.sessionId) -- 0.16.0: eine Sitzung in der Liste der Gold-Auswertung öffnet sich im Reiter Farmen
      end
    end)
  end)
  Theme.rowHover(row) -- warm: Hover der Listenzeilen (resetRow und fillTextRow steuern es ueber goalhubNoHover)
  if Theme.book() then
    -- 0.10.1 Feinschliff: Symbolknöpfe sind in Ruhe zurückhaltend und voll sichtbar, wenn die Maus über der Zeile oder einem Knopf ist
    row:HookScript("OnEnter", function()
      row.goalhubRowHot = true
      symbolHot(row, true)
    end)
    row:HookScript("OnLeave", function()
      if mouseIsOver(row) then
        return -- die Maus ist nur auf einen Knopf der Zeile gewandert
      end
      row.goalhubRowHot = false
      symbolHot(row, false)
    end)
    for _, name in ipairs(BUTTON_NAMES) do
      local button = row[name]
      button:HookScript("OnEnter", function()
        row.goalhubRowHot = true
        symbolHot(row, true)
      end)
      button:HookScript("OnLeave", function()
        if mouseIsOver(row) then
          return
        end
        row.goalhubRowHot = false
        symbolHot(row, false)
      end)
    end
  end
  attachTip(row, function()
    return rowTooltip(row)
  end)
  row:EnableMouseWheel(true)
  row:SetScript("OnMouseWheel", function(_, delta)
    Hub.scrollBy(-delta)
  end)
  row:Hide()
  return row
end

---------------------------------------------------------------------------
-- Aktualisieren
---------------------------------------------------------------------------

-- Höhe, die ein Eintrag in der Liste braucht: Hinweise nach ihrem Text, Schritte nach ihrem Hinweis, sonst nach der Art.
-- So stehen Überschriften und Hinweise dicht, ohne Leerfläche (0.7.0).
local function entryHeight(entry)
  if entry.height then
    return entry.height
  end
  local kind = entry.kind
  local height
  if kind == "note" then
    height = 22
    if ui.measure then
      ui.measure:SetText(entry.text or "")
      local measured = ui.measure:GetStringHeight()
      if type(measured) == "number" and measured == measured then
        height = math.max(18, math.ceil(measured) + 8)
      end
    end
  elseif kind == "step" then
    height = (stepSubText(entry) ~= nil) and ROW_HEIGHT or STEP_HEIGHT
  else
    height = KIND_HEIGHT[kind] or ROW_HEIGHT
    if entry.subLines and Theme.book() and PLATE_KINDS[kind] then
      height = BOOK_CARD_H + (Theme.refined() and 14 or 12) * (entry.subLines - 1) -- 0.16.1: mehrzeilige Karte (bookLayout), damit die Höhe schon vor dem Zeichnen stimmt
    end
  end
  entry.height = height
  return height
end

Hub.entryHeight = entryHeight

-- So viel Höhe hat die Liste. Im Aussehen Dunkel richtet sich der Anfang nach der Länge des Einleitungssatzes (state.listTop), das Ende bleibt.
local function availHeight()
  if Theme.book() and state.listTop then
    return state.listTop - (state.listEnd or BOOK_LIST_END)
  end
  if (state.tab == "farm" or state.tab == "gold") and state.listTop then
    return state.listTop + (HEIGHT - 40) -- Farmen: die Liste reicht bis kurz über den unteren Rand (es gibt keine Hinweise darunter)
  end
  return LIST_HEIGHT
end

-- Der größte Anfang der Liste, bei dem der letzte Eintrag noch ganz zu sehen ist
local function maxOffset()
  if ui.fieldActive then return ns.FarmJournal.maxOffset() end
  local total, used, count = #state.entries, 0, 0
  for index = total, 1, -1 do
    local height = entryHeight(state.entries[index])
    if count > 0 and used + height > availHeight() then
      break
    end
    used = used + height
    count = count + 1
    if count >= ROW_POOL then
      break
    end
  end
  return math.max(0, total - count)
end

function Hub.renderRows()
  if ui.fieldActive then
    state.fit = ns.FarmJournal.renderRows(state.offset)
    return
  end
  local y, stop = 0, false
  state.fit = 0
  for i = 1, ROW_POOL do
    local row = ui.rows[i]
    local entry = state.entries[state.offset + i]
    local height = entry and entryHeight(entry)
    if entry and not stop then
      fillRow(row, entry)
      if entry.bookFit then
        height = entry.bookFit -- Dunkel (0.10.1): Karten sind 44, kompakte Zeilen 24 hoch
        entry.height = height
      end
    end
    if entry and not stop and (i == 1 or y + height <= availHeight()) then
      row:SetHeight(height)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", ui.page, "TOPLEFT", 16, (state.listTop or LIST_TOP) - y)
      y = y + height
      state.fit = i
    else
      stop = true
      hideRow(row)
      row.entry = nil
    end
  end
  local maxOff = maxOffset()
  local overflow = maxOff > 0
  if ui.slider then
    Compat.callMethod(ui.slider, "SetMinMaxValues", 0, maxOff)
    Compat.callMethod(ui.slider, "SetValue", state.offset)
    Compat.callMethod(ui.slider, "SetShown", overflow)
  end
  -- "N von M – mit dem Mausrad blättern", nur wenn es mehr gibt als Zeilen
  if ui.position then
    if overflow then
      local total, shown = 0, 0
      for _, entry in ipairs(state.entries) do
        if entry.kind == "more" then
          total = total + entry.count
        else
          total = total + 1
          shown = shown + 1
        end
      end
      ui.position:SetText(string.format(Theme.book() and L.listPositionShort or L.listPosition, math.min(state.offset + state.fit, shown), total))
    else
      ui.position:SetText("")
    end
  end
end

-- Der ausführliche Satz oben: wofür der Reiter da ist (im Aussehen Dunkel steht er beim ersten Öffnen eines Reiters da und danach im Tooltip des "?")
function Hub.introLong()
  if state.tab == "today" then
    return L.todayIntro
  elseif state.tab == "treasures" then
    return L.treasuresIntro
  elseif state.tab == "farm" then
    return L.farmIntro
  elseif state.tab == "gold" then
    return L.goldIntro
  end
  return L.stockIntro
end

-- Die kurze Zeile (höchstens etwa 70 Zeichen), die im Aussehen Dunkel danach noch steht
function Hub.introShort()
  if state.tab == "today" then
    return L.todayShort
  elseif state.tab == "treasures" then
    return L.treasuresShort
  elseif state.tab == "farm" then
    return L.farmShort
  elseif state.tab == "gold" then
    return L.goldShort
  end
  return L.stockShort
end

-- Hat der Spieler die ausführliche Erklärung dieses Reiters mit "Verstanden" bestätigt? (gespeichert in den Einstellungen)
function Hub.introSeen(tab)
  local seen = ns.db and ns.db.settings and ns.db.settings.introSeen
  return type(seen) == "table" and seen[tab or state.tab] == true
end

function Hub.markIntroSeen(tab)
  local db = ns.db
  if not (db and type(db.settings) == "table") then
    return
  end
  if type(db.settings.introSeen) ~= "table" then
    db.settings.introSeen = {}
  end
  db.settings.introSeen[tab or state.tab] = true
end

-- Der Satz oben: im Aussehen Dunkel erst die ausführliche Erklärung (mit "Verstanden"), danach die kurze Zeile; sonst immer die ausführliche
function Hub.introText()
  if Theme.book() and Hub.introSeen(state.tab) then
    return Hub.introShort()
  end
  return Hub.introLong()
end

function Hub.scrollTo(offset)
  offset = math.floor(offset)
  if offset < 0 then
    offset = 0
  end
  -- 0.8.2: Im Aussehen Dunkel wächst eine Karte erst beim Zeichnen auf ihre wahre Höhe (bis etwa 100); bis dahin zählt maxOffset mit einem
  -- Schätzwert. Wer ans Ende blättert, bekommt es deshalb nach dem Zeichnen noch einmal gerechnet (höchstens ein paar Durchgänge), damit
  -- der letzte Eintrag mit EINEM Bildlauf ganz zu sehen ist.
  local wantEnd = offset >= maxOffset()
  for _ = 1, 8 do
    local limit = maxOffset()
    local applied = wantEnd and limit or math.min(offset, limit)
    state.offset = applied
    Hub.renderRows()
    if not Theme.book() or maxOffset() == limit then
      break
    end
  end
end

-- Die Einträge der Liste (für den Probelauf)
function Hub.entries()
  return state.entries
end

-- Der Anfang der Liste (Nummer des ersten gezeigten Eintrags minus 1), für den Probelauf
function Hub.offset()
  return state.offset
end

function Hub.scrollBy(delta)
  Hub.scrollTo(state.offset + delta)
end

-- Überschrift der rechten Spalte (nach Reiter) und die festen Texte der Spalten des Hauptfensters
local TAB_TITLES = { today = "tabToday", treasures = "tabTreasures", stock = "tabStock", farm = "tabFarm", gold = "tabGold" }

function Hub.applyBookTexts()
  if not ui.pageTitle then
    return
  end
  ui.pageTitle:SetText(L[TAB_TITLES[state.tab] or "tabToday"])
  ui.leftTitle:SetText(L.bookCharTitle)
end

-- Setzt alle festen Texte (auch nach einem Sprachwechsel)
function Hub.applyTexts()
  if not ui.frame then
    return
  end
  ui.title:SetText(L.hubTitle)
  ui.version:SetText(string.format(L.hubVersion, ns.version))
  Hub.applyBookTexts()
  setButtonText(ui.tabToday, L.tabToday)
  setButtonText(ui.tabTreasures, L.tabTreasures)
  setButtonText(ui.tabStock, L.tabStock)
  if ui.addDirect then setButtonText(ui.addDirect, L.btnAddGoal) end
  setButtonText(ui.tabFarm, L.tabFarm)
  setButtonText(ui.tabGold, L.tabGold)
  if Theme.refined() then
    sizeMarkTabs()
  end
  ui.intro:SetText(Hub.introText())
  if ui.introOk then
    setButtonText(ui.introOk, L.introOk)
  end
  if ns.FarmPage then
    ns.FarmPage.applyTexts()
  end
  ui.goalSearchHint:SetText(L.goalSearchHint)
  ui.hideDoneText:SetText(L.gsHideDone)
  Hub.refreshGoalMenu()
  -- 0.11.1: auch der Fall "switch" (vorher stand nach einem Sprachwechsel "Ja, vergessen" auf dem Knopf der Rückfrage "Wechseln?")
  local yesText = L.btnForgetYes
  if state.confirmMode == "goal" then
    yesText = L.btnRemoveYes
  elseif state.confirmMode == "carry" then
    yesText = L.btnCarryDropYes
  elseif state.confirmMode == "switch" then
    yesText = L.btnSwitchYes
  elseif state.confirmMode == "waypoint" then
    yesText = L.wpReplaceYes
  end
  setButtonText(ui.confirmYes, yesText)
  setButtonText(ui.confirmNo, L.btnCancel)
  Hub.refreshMenu()
end

function Hub.refresh()
  if not ui.frame or not ui.frame:IsShown() or ns.inCombat() then
    return
  end
  ui.filterBar:SetShown(state.tab == "stock")
  Hub.applyBookTexts()
  refreshBudgetBar()
  setChecked(ui.hideDoneBox, Hub.goalSettings().hideDone == true)
  local entries, hints = collect()
  state.entries = entries
  state.hintLines = hints
  if Theme.refined() then
    ui.fieldActive = ns.Fieldbook.refresh(state.tab, entries)
  end
  if state.offset > maxOffset() then
    state.offset = maxOffset()
  end
  if ui.fieldActive then
    ns.FarmPage.hideHeader()
    ns.GoldPage.hideHeader()
    Hub.renderRows()
    Hub.refreshMenu()
    return
  end
  ui.intro:SetText(Hub.introText())
  -- Reiter Heute: die Zeitknoepfe stehen direkt unter der Einleitung (Hoehe aus der Texthoehe), keine Leerflaeche dazwischen
  state.listTop = nil
  if Theme.book() then
    -- Dunkel: die Liste beginnt gleich unter der Einleitungszeile (beim ersten Öffnen eines Reiters unter der ausführlichen Erklärung
    -- mit "Verstanden") und im Reiter Stand unter dem Suchfeld, nie mit einer Lücke
    local unseen = not Hub.introSeen(state.tab)
    ui.introOk:SetShown(unseen)
    local introHeight = ui.intro:GetStringHeight()
    if type(introHeight) ~= "number" or introHeight ~= introHeight or introHeight <= 0 then
      introHeight = 14
    end
    introHeight = math.ceil(introHeight)
    ui.introOk:ClearAllPoints()
    ui.introOk:SetPoint("TOPRIGHT", ui.page, "TOPRIGHT", -BOOK_SLIDER_X - 18, -(BOOK_INTRO_Y + introHeight + 4))
    local top = -(BOOK_INTRO_Y + introHeight + (unseen and 30 or 0) + 8)
    if state.tab == "stock" then
      ui.filterBar:ClearAllPoints()
      ui.filterBar:SetPoint("TOPLEFT", ui.page, "TOPLEFT", BOOK_PAD_X, top)
      top = top - 30
    elseif state.tab == "farm" then
      top = top - ns.FarmPage.layout(top) - 10 -- 0.10.1 Feinschliff: Platz für die Zierlinie zwischen Kopf und Liste
    elseif state.tab == "gold" then
      top = top - ns.GoldPage.layout(top) - 10
    end
    state.listTop = top
    if ui.listDivider then
      local line = state.tab == "farm" or state.tab == "gold"
      ui.listDivider:SetShown(line)
      if line then
        ui.listDivider:ClearAllPoints()
        ui.listDivider:SetPoint("TOPLEFT", ui.page, "TOPLEFT", BOOK_PAD_X, top + 9)
      end
    end
    -- Hinweise unter der Liste (zwei Zeilen, der volle Text im Tooltip) verkürzen die Liste
    local hintsHeight = 0
    if #hints > 0 then
      ui.hints:SetText(table.concat(hints, "\n"))
      local h = ui.hints:GetStringHeight()
      hintsHeight = math.min(30, (type(h) == "number" and h == h and h > 0) and math.ceil(h) or 14) + 4
    end
    state.listEnd = BOOK_LIST_END + hintsHeight
    ui.hints:ClearAllPoints()
    ui.hints:SetPoint("TOPLEFT", ui.page, "TOPLEFT", BOOK_PAD_X, state.listEnd - 2)
    ui.hintsHit:ClearAllPoints()
    ui.hintsHit:SetAllPoints(ui.hints)
    ui.hintsHit:SetShown(hintsHeight > 0)
    if ui.slider then
      Compat.callMethod(ui.slider, "ClearAllPoints")
      Compat.callMethod(ui.slider, "SetPoint", "TOPRIGHT", ui.page, "TOPRIGHT", -BOOK_SLIDER_X, state.listTop)
      Compat.callMethod(ui.slider, "SetHeight", availHeight())
    end
  elseif state.tab == "today" then
    local introHeight = ui.intro:GetStringHeight()
    if type(introHeight) == "number" and introHeight == introHeight and introHeight > 0 then
      state.listTop = math.max(LIST_TOP, -(64 + math.ceil(introHeight) + 10))
    end
  elseif state.tab == "farm" then
    local introHeight = ui.intro:GetStringHeight()
    if type(introHeight) ~= "number" or introHeight ~= introHeight or introHeight <= 0 then
      introHeight = 14
    end
    local top = -(64 + math.ceil(introHeight) + 8)
    state.listTop = top - ns.FarmPage.layout(top) - 6
  elseif state.tab == "gold" then
    local introHeight = ui.intro:GetStringHeight()
    if type(introHeight) ~= "number" or introHeight ~= introHeight or introHeight <= 0 then
      introHeight = 14
    end
    local top = -(64 + math.ceil(introHeight) + 8)
    state.listTop = top - ns.GoldPage.layout(top) - 6
  end
  if state.tab ~= "farm" and ns.FarmPage then
    ns.FarmPage.hideHeader()
  end
  if state.tab ~= "gold" and ns.GoldPage then
    ns.GoldPage.hideHeader()
  end
  -- Der Satz "N von M" steht bei Farmen unter der längeren Liste, sonst an der gewohnten Stelle (nur Modern warm und Klassisch)
  if not Theme.book() then
    ui.position:ClearAllPoints()
    ui.position:SetPoint("TOPLEFT", ui.page, "TOPLEFT", 16, (state.tab == "farm" or state.tab == "gold") and -(HEIGHT - 36) or (LIST_TOP - LIST_HEIGHT - 4))
  end
  ui.hints:SetText(table.concat(hints, "\n"))
  if ui.emptyKey then
    ui.empty:SetText(L[ui.emptyKey])
    ui.empty:Show()
  else
    ui.empty:SetText("")
    ui.empty:Hide()
  end
  Hub.renderRows()
  Hub.refreshMenu()
  if ui.leftPage and ui.leftPage:IsShown() and ns.CharacterPage then
    ns.safe("hub:character", ns.CharacterPage.refresh)
  end
end

-- Nach einer Handlung des Spielers an einem Ziel (Stern, Wieder aufnehmen, Entfernen ...): Fenster und Leiste sofort aktualisieren
function Hub.refreshGoals()
  Hub.refresh()
  if ns.GoalBar then
    ns.GoalBar.refresh()
  end
end

-- Nach invalidate(): das offene Fenster aktualisieren (entprellt)
function Hub.scheduleRefresh()
  if not ui.frame or not ui.frame:IsShown() then
    return -- bei geschlossenem Fenster wird nichts gerechnet
  end
  -- Letzte Stufe jeder Welle: das Fenster
  ns.schedule("hub", 0.3, function()
    Hub.refresh()
  end)
end

-- Die Rolle eines Charakters wechselt reihum zur nächsten (und gilt damit als bestätigt)
function Hub.changeRole(key)
  local rec = ns.db and ns.db.chars[key]
  if not rec then
    return
  end
  local nextRole = ns.Weights.nextRole(rec)
  if nextRole then
    Hub.setRole(key, nextRole.id)
  end
end

function Hub.setRole(key, roleId)
  local rec = ns.db and ns.db.chars[key]
  if not rec then
    return
  end
  rec.role = roleId
  rec.roleConfirmed = true
  Treasures.invalidate() -- die Funde "Bessere Ausrüstung" ändern sich
  Hub.refresh()
end

Treasures.addListener(Hub.scheduleRefresh)
ns.Reminders.addListener(Hub.scheduleRefresh)
Planner.addListener(Hub.scheduleRefresh)

function Hub.setTab(name)
  if state.tab == "farm" and name ~= "farm" and ns.FarmPage then
    ns.FarmCoachView.hide()
    ns.FarmPage.state.scope, ns.FarmPage.state.viewId = "this", nil -- 0.16.2: Gesamtansicht und geöffnete Sitzung gelten nur, solange der Reiter offen ist
  end
  state.tab = name
  state.offset = 0
  if ui.tabTreasures then
    Compat.callMethod(ui.tabToday, "SetEnabled", name ~= "today")
    Compat.callMethod(ui.tabTreasures, "SetEnabled", name ~= "treasures")
    Compat.callMethod(ui.tabStock, "SetEnabled", name ~= "stock")
    Compat.callMethod(ui.tabFarm, "SetEnabled", name ~= "farm")
    Compat.callMethod(ui.tabGold, "SetEnabled", name ~= "gold")
  end
  Hub.refresh()
end

-- Der gerade gezeigte Reiter ("today", "treasures", "stock", "farm", "gold")
function Hub.currentTab()
  return state.tab
end

-- Öffnet das Fenster (falls zu) und wechselt auf einen Reiter; im Kampf öffnet nichts
function Hub.openTab(name)
  if ns.inCombat() then
    ns.print(L.restsInCombat)
    return
  end
  Hub.show()
  if ui.frame and ui.frame:IsShown() then
    Hub.setTab(name)
  end
end

-- Maße für Farm/Page.lua: Breite einer Zeile (je nach Aussehen)
function Hub.layout()
  return { rowW = ROW_W, textX = TEXT_X, book = Theme.book() }
end

---------------------------------------------------------------------------
-- Einstellungen ("…")
---------------------------------------------------------------------------

-- Die Hilfen: Schalter, Name, ein Satz "wofür ist das"
local ACTS = {
  { "sellJunk", "actSellJunk", "actSellJunkWhy" },
  { "mailToAlt", "actMailToAlt", "actMailToAltWhy" },
  { "bankList", "actBankList", "actBankListWhy" },
  { "shopping", "actShopping", "actShoppingWhy" },
  { "tooltip", "actTooltip", "actTooltipWhy" },
  { "toast", "actToast", "actToastWhy" },
}



local LANG_LIST_WIDTH = 252 -- Breite der Liste mit den Sprachen

local function chooseLanguage(mode)
  settings().language = mode
  ns.setLanguage(mode) -- der Haken "language" beschriftet das Fenster neu
  Hub.refreshMenu()
end

-- 0.17.1: die Liste mit den sieben Sprachen unter dem Sprachknopf; schließt bei Auswahl, Klick daneben, Esc, Schließen des Fensters und im Kampf
function Hub.closeLanguageList()
  local set = ui.settings
  if set and set.langList then
    set.langList:Hide()
  end
end

function Hub.toggleLanguageList()
  local set = ui.settings
  if not set or not set.langList or ns.inCombat() then
    return
  end
  if set.langList:IsShown() then
    Hub.closeLanguageList()
    return
  end
  Hub.refreshMenu()
  set.langCatcher:Show()
  set.langList:Show()
end

-- Das Aussehen wechselt erst nach /reload (die Fenster sind schon gebaut); der Satz im Einstellungsfeld und eine Chat-Zeile sagen das
local function chooseLook(mode)
  settings().look = mode
  Hub.refreshMenu()
  ns.print(L.lookChanged)
end

local function chooseMinValue(value)
  settings().minValue = value
  Treasures.invalidate()
  Hub.refreshMenu()
end

-- Effekte (0.8.0): Glanz, Leuchten und Funkeln; gilt ab der nächsten Aktualisierung der Fenster
local function toggleEffects()
  settings().effects = not Skin.effectsOn()
  Hub.refreshMenu()
  Hub.refresh()
  if ns.GoalBar then
    ns.GoalBar.refresh()
  end
end

-- 0.21.0: Flüstern in Farben (Einstellung ns.db.settings.whisperColors, siehe Actions/WhisperColors.lua); wirkt ab der nächsten Nachricht
local function toggleWhisper()
  if ns.WhisperColors then
    ns.WhisperColors.set(not ns.WhisperColors.enabled())
  end
  Hub.refreshMenu()
end

-- 0.29.0: Würfelzähler am Würfelfenster (Einstellung ns.db.settings.lootRolls, siehe LootRolls.lua); wirkt sofort
local function toggleLootRolls()
  if ns.LootRolls then
    ns.LootRolls.set(not ns.LootRolls.enabled())
  end
  Hub.refreshMenu()
end

-- 0.30.0: Ruf-Ziel vorschlagen (Einstellung ns.db.settings.repOffer, siehe Goals/RepOffer.lua); Ausschalten schließt ein offenes Feld
local function toggleRepOffer()
  if ns.RepOffer then
    ns.RepOffer.set(not ns.RepOffer.enabled())
  end
  Hub.refreshMenu()
end

-- 0.31.0: Klippen-Hilfe für Jäger (Einstellung ns.db.settings.petCliff, siehe PetCliff.lua); Ausschalten schließt ein offenes Feld, die Taste bleibt nutzbar
local function togglePetCliff()
  if ns.PetCliff then
    ns.PetCliff.set(not ns.PetCliff.enabled())
  end
  Hub.refreshMenu()
end

local function toggleMinimap()
  local minimap = settings().minimap
  minimap.hide = not minimap.hide
  Hub.initMinimap()
  Hub.refreshMenu()
end

local function toggleTracker()
  settings().showTracker = (settings().showTracker == false)
  Tracker.refresh()
  Hub.refreshMenu()
end

-- Der Abschnitt "Kann weg" (0.8.1): an oder aus; die Funde verschwinden oder kommen sofort
local function toggleObsolete()
  settings().obsolete = (settings().obsolete == false)
  Treasures.invalidate()
  Hub.refreshMenu()
  Hub.refresh()
end

local function toggleAct(name)
  ns.Act.setEnabled(name, not ns.Act.enabled(name)) -- die Hilfe selbst meldet den Wechsel weiter
  Hub.refreshMenu()
  Hub.refresh()
end

-- 0.20.0: Munition automatisch nachkaufen (Einstellungen in ns.db.settings.ammoBuy, siehe Actions/AmmoBuyer.lua)
local function toggleAmmoBuy()
  ns.AmmoBuyer.set("enabled", not ns.AmmoBuyer.enabled())
  Hub.refreshMenu()
  Hub.refresh()
end

-- Übernimmt ein Geldfeld ("maxCopper" oder "reserve"); versteht GoalHub die Eingabe nicht, sagt es das und zeigt wieder den alten Wert
function Hub.commitAmmoLimit(key, box)
  if not box then
    return
  end
  local ok, text = Compat.callMethod(box, "GetText")
  if not (ok and ns.AmmoBuyer.setLimit(key, text)) then
    ns.print(L.setAmmoBad)
  end
  Compat.callMethod(box, "SetText", ns.AmmoBuyer.limitText(key))
end

local REMINDERS = {
  { "mail", "remMail", "remMailWhy" },
  { "cooldowns", "remCooldowns", "remCooldownsWhy" },
  { "lockouts", "remLockouts", "remLockoutsWhy" },
  { "upkeep", "remUpkeep", "remUpkeepWhy" },
  { "xpbuffs", "remXpBuffs", "remXpBuffsWhy" },
  { "loginSummary", "remLogin", "remLoginWhy" },
}


local function toggleReminder(name)
  ns.Reminders.setEnabled(name, not ns.Reminders.enabled(name))
  Hub.refreshMenu()
  Hub.refresh()
end

local function togglePawn()
  settings().usePawn = not settings().usePawn
  if ns.Bridges.resetPawnCache then
    ns.Bridges.resetPawnCache()
  end
  Treasures.invalidate() -- die Funde "Bessere Ausrüstung" ändern sich
  Hub.refreshMenu()
end

-- 0.12.3: Dropchancen und Fundorte im Tooltip (AtlasLoot, Questie) an oder aus
local function toggleDrops()
  settings().dropInfo = not (settings().dropInfo ~= false)
  if ns.Bridges.resetDropCache then
    ns.Bridges.resetDropCache()
  end
  Hub.refreshMenu()
end

-- 0.17.2: Schnell-Scan im Auktionshaus (alle Preise in einem Zug) an oder aus. Wieder an: ein neuer Versuch, auch wenn er in dieser Spielfassung einmal nicht ging.
local function toggleFastScan()
  settings().fastScan = not (settings().fastScan ~= false)
  if settings().fastScan and ns.Scan then
    ns.Scan.resetFastMemory()
  end
  if ns.Scan and ns.Scan.refreshDock then
    ns.Scan.refreshDock()
  end
  Hub.refreshMenu()
  Hub.refresh()
end

local COLUMN_WIDTH = 420
local FRAME_MARGIN = 2 * 16 -- der Metallrahmen sitzt außen um das Fenster: je 16 links und rechts bzw. oben und unten

-- 0.11.1: ein großes Fenster (die Einstellungen sind zwei Spalten breit und knapp 700 hoch) darf nie größer sein als der Bildschirm: es wird dafür
-- verkleinert (nie vergrößert). Gerechnet wird in Einheiten von UIParent, mit dem Maßstab des Hauptfensters als Eltern; Breite und Höhe je abzüglich
-- Rahmen (FRAME_MARGIN), die engere Seite entscheidet.
local function fitToScreen(panel)
  local okAll, scale = pcall(function()
    local width, height = panel:GetWidth(), panel:GetHeight()
    local screenW, screenH = UIParent and UIParent:GetWidth(), UIParent and UIParent:GetHeight()
    if type(width) ~= "number" or type(screenW) ~= "number" or width <= 0 or screenW <= 0 then
      return 1
    end
    local parentScale = (ui.frame and ui.frame:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
    if type(parentScale) ~= "number" or parentScale <= 0 or parentScale ~= parentScale then
      parentScale = 1
    end
    local best = (screenW - FRAME_MARGIN) / (width * parentScale)
    if type(height) == "number" and height > 0 and type(screenH) == "number" and screenH > 0 then
      best = math.min(best, (screenH - FRAME_MARGIN) / (height * parentScale))
    end
    return math.min(1, best)
  end)
  Compat.callMethod(panel, "SetScale", (okAll and type(scale) == "number" and scale > 0.3) and scale or 1)
end
Hub.fitToScreen = fitToScreen

-- Die kleine Liste unter dem Sprachknopf (für beide Einstellungsfenster)
local function buildLanguageList(panel, set)
  set.langCatcher = CreateFrame("Button", nil, panel)
  set.langCatcher:SetAllPoints(UIParent)
  pcall(set.langCatcher.SetFrameStrata, set.langCatcher, "DIALOG")
  pcall(set.langCatcher.SetFrameLevel, set.langCatcher, 50)
  set.langCatcher:EnableMouse(true)
  pcall(set.langCatcher.RegisterForClicks, set.langCatcher, "LeftButtonUp", "RightButtonUp")
  set.langCatcher:SetScript("OnClick", function()
    Hub.closeLanguageList()
  end)
  set.langList = CreateFrame("Frame", "GoalHubLanguageList", panel)
  set.langList:SetSize(LANG_LIST_WIDTH, 8 + #LANGUAGES * 24 + 64)
  set.langList:SetPoint("TOPLEFT", set.langButton, "BOTTOMLEFT", 0, -2)
  pcall(set.langList.SetFrameStrata, set.langList, "FULLSCREEN_DIALOG")
  set.langList:EnableMouse(true)
  Theme.window(set.langList, { popup = true, alpha = 0.98 })
  set.langList:SetScript("OnHide", function()
    set.langCatcher:Hide()
  end)
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "GoalHubLanguageList") -- Esc schließt Liste und Fenster zusammen (UISpecialFrames schließt alle sichtbaren)
  end
  for i, entry in ipairs(LANGUAGES) do
    local button = newButton(set.langList, LANG_LIST_WIDTH - 16, 22, function()
      chooseLanguage(entry[1])
      Hub.closeLanguageList()
    end)
    button:SetPoint("TOPLEFT", set.langList, "TOPLEFT", 8, -8 - (i - 1) * 24)
    set.lang[entry[1]] = button
  end
  -- ein Satz zur Wahl "Automatisch" und zu den neuen Sprachen (maschinell übersetzt)
  set.languageNote = makeText(set.langList, "note")
  set.languageNote:SetPoint("TOPLEFT", set.langList, "TOPLEFT", 10, -12 - #LANGUAGES * 24)
  set.languageNote:SetWidth(LANG_LIST_WIDTH - 20)
  set.languageNote:SetHeight(52)
  pcall(set.languageNote.SetWordWrap, set.languageNote, true)
  pcall(set.languageNote.SetMaxLines, set.languageNote, 4)
  set.langCatcher:Hide()
  set.langList:Hide()
  -- Geht das Einstellungsfenster zu (Zahnrad oder Schließen des Hauptfensters), geht die Liste mit; ein Kind bliebe sonst "shown" und stünde beim nächsten Öffnen offen
  local previousHide = panel:GetScript("OnHide")
  panel:SetScript("OnHide", function(...)
    if previousHide then
      previousHide(...)
    end
    Hub.closeLanguageList()
  end)
end

-- "Veredelt": die Einstellungen auf zwei Lesezeichen, jede Einstellung mit sichtbarem Satz darunter. Gefüllt wird dieselbe Tabelle "set" wie im
-- anderen Fenster, darum beschriftet Hub.refreshMenu beide. Die Höhen richten sich nach den Texten (layoutRefinedMenu).
local SET_W, SET_PAD, SET_TOP = 900, 12, 68 -- Breite, Abstand zwischen den Blättern, Oberkante der Blätter (unter Kopfleiste und Lesezeichen)

local function textHeight(fs, fallback)
  local h = fs:GetStringHeight()
  if type(h) ~= "number" or h ~= h or h <= 0 then
    return fallback
  end
  return math.ceil(h)
end

local function showSettingsPage(n)
  local set = ui.settings
  if not set or not set.pages then
    return
  end
  Hub.closeLanguageList()
  set.page = n
  for i = 1, 2 do
    set.pages[i]:SetShown(i == n)
    markSelected(set.pageTabs[i], i == n)
  end
end
Hub.showSettingsPage = showSettingsPage

local function layoutRefinedMenu()
  local set = ui.settings
  local deepest, ends = 0, {}
  for _, column in ipairs(set.columns) do
    local y = 10
    for _, item in ipairs(column.items) do
      y = y + item(y)
    end
    deepest = math.max(deepest, y)
    ends[#ends + 1] = -(SET_TOP + y + 8 + SET_PAD)
  end
  set.columnEnds = ends -- Tiefe der Spalten (zum Prüfen der Fensterhöhe)
  ui.menu:SetHeight(SET_TOP + deepest + 8 + SET_PAD)
  local widths = {}
  for i = 1, 2 do
    widths[i] = Theme.textWidth(set.pageTabs[i].goalhubLabel, 120) + 32
    set.pageTabs[i]:SetWidth(widths[i])
  end
  fitToScreen(ui.menu)
end

local function buildRefinedMenu()
  local panel = CreateFrame("Frame", nil, ui.frame)
  ui.menu = panel
  panel:SetSize(SET_W, 600)
  panel:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  pcall(panel.SetFrameStrata, panel, "DIALOG")
  panel:EnableMouse(true)
  local win = Theme.window(panel, { popup = true, alpha = 0.97, head = true, title = true, close = true })
  local set = { lang = {}, look = {}, minValue = {}, acts = {}, whys = {}, labels = {}, rem = {}, title = win.title, close = win.close, refined = true }
  ui.settings = set
  set.pages, set.pageTabs, set.columns = {}, {}, {}
  for i = 1, 2 do
    local page = CreateFrame("Frame", nil, panel)
    page:SetAllPoints(panel)
    set.pages[i] = page
    local tab = newButton(panel, 180, 28, function()
      showSettingsPage(i)
    end, "marktab")
    tab.goalhubTabHeights = { 28, 33 }
    if i == 1 then
      tab:SetPoint("BOTTOMLEFT", panel, "TOPLEFT", SET_PAD + 8, -SET_TOP)
    else
      tab:SetPoint("BOTTOMLEFT", set.pageTabs[1], "BOTTOMRIGHT", 3, 0)
    end
    pcall(tab.SetFrameLevel, tab, (panel:GetFrameLevel() or 1) + 20)
    set.pageTabs[i] = tab
  end

  -- Ein Blatt Pergament mit eigener Spalte; width ist die Breite des Blattes, x sein Abstand von links
  local function sheet(page, x, width)
    local frame = CreateFrame("Frame", nil, set.pages[page])
    frame.goalhubSurface = "paper"
    frame:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -SET_TOP)
    frame:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", x, SET_PAD)
    frame:SetWidth(width)
    Skin.sheet(frame, frame, 0, 0, 0, 0)
    return frame
  end
  -- Eine Spalte auf einem Blatt: ihre Einträge werden untereinander gesetzt, jeder meldet seine Höhe
  local function column(parent, x, width)
    local col = { parent = parent, x = x, width = width, items = {} }
    set.columns[#set.columns + 1] = col
    return col
  end
  local function add(col, item)
    col.items[#col.items + 1] = item
  end
  local function place(col, widget, dx, y)
    widget:ClearAllPoints()
    widget:SetPoint("TOPLEFT", col.parent, "TOPLEFT", col.x + dx, -y)
  end
  local function newText(col, kind, width)
    local fs = makeText(col.parent, kind)
    fs:SetWidth(width)
    pcall(fs.SetWordWrap, fs, true)
    pcall(fs.SetMaxLines, fs, 0)
    return fs
  end
  local function heading(col)
    local text = newText(col, "section", col.width)
    Theme.textColor(text, "title")
    local line = col.parent:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetWidth(col.width)
    Theme.fill(line, "sheetLine")
    add(col, function(y)
      place(col, text, 0, y)
      place(col, line, 0, y + 19)
      return 26
    end)
    return text
  end
  -- Eine Wahl: Name, darunter die Knöpfe (build legt sie an), darunter der Satz "wofür ist das"
  local function choice(col, buttons, step, withLabel)
    local label = withLabel and newText(col, "bodyStrong", col.width) or nil
    local why = newText(col, "note", col.width)
    add(col, function(y)
      local h = 0
      if label then
        place(col, label, 0, y)
        h = textHeight(label, 14) + 4
      end
      if step then
        for i, button in ipairs(buttons) do
          place(col, button, (i - 1) * step, y + h)
        end
      else
        -- ohne festen Schritt: jede Schaltfläche so breit wie ihre Beschriftung, zusammen höchstens so breit wie die Spalte
        local widths, total = {}, 0
        for i, button in ipairs(buttons) do
          widths[i] = math.max(56, Theme.textWidth(button.goalhubLabel, 60) + 16)
          total = total + widths[i]
        end
        local factor = math.min(1, (col.width - (#buttons - 1) * 4) / total)
        local dx = 0
        for i, button in ipairs(buttons) do
          button:SetWidth(math.floor(widths[i] * factor))
          place(col, button, dx, y + h)
          dx = dx + math.floor(widths[i] * factor) + 4
        end
      end
      h = h + 26
      place(col, why, 0, y + h)
      return h + textHeight(why, 24) + 10
    end)
    return label, why
  end
  local function button(col, width, onClick, tip)
    local b = newButton(col.parent, width, 22, onClick)
    if tip then
      attachTip(b, function()
        return L[tip]
      end)
    end
    return b
  end
  local function checkRow(col, name, onClick, tip)
    local box = newCheck(col.parent, onClick)
    Compat.callMethod(box, "SetHitRectInsets", 0, -(col.width - 24), 0, 0)
    local text = newText(col, "bodyStrong", col.width - 26)
    local why = newText(col, "note", col.width - 26)
    set.labels[name], set.whys[name] = text, why
    if tip then
      attachTip(box, function()
        return L[tip]
      end)
    end
    add(col, function(y)
      place(col, box, 0, y)
      place(col, text, 26, y + 2)
      local h = math.max(18, textHeight(text, 14) + 2)
      place(col, why, 26, y + h + 2)
      return h + 2 + textHeight(why, 24) + 9
    end)
    return box
  end

  -- Lesezeichen 1: Fenster & Bewertung
  local half = math.floor((SET_W - 3 * SET_PAD) / 2)
  local left = column(sheet(1, SET_PAD, half), 16, half - 32)
  set.generalHeading = heading(left)
  local langButtons = {}
  langButtons[1] = button(left, 200, function()
    Hub.toggleLanguageList()
  end, "menuLanguageTip")
  set.langButton = langButtons[1]
  set.languageLabel, set.whys.language = choice(left, langButtons, 0, true)
  buildLanguageList(panel, set)
  local lookButtons = {}
  for i, entry in ipairs(LOOKS) do
    lookButtons[i] = button(left, 96, function()
      chooseLook(entry[1])
    end, "lookTip")
    set.look[entry[1]] = lookButtons[i]
  end
  set.lookLabel, set.lookWhy = choice(left, lookButtons, nil, true)
  local valueButtons = {}
  for i, value in ipairs(MIN_VALUES) do
    valueButtons[i] = button(left, 70, function()
      chooseMinValue(value)
    end, "menuMinValueTip")
    set.minValue[value] = valueButtons[i]
  end
  set.minValueLabel, set.whys.minValue = choice(left, valueButtons, 74, true)
  set.minimap = checkRow(left, "minimap", toggleMinimap, "menuMinimapTip")
  set.tracker = checkRow(left, "tracker", toggleTracker, "menuTrackerTip")

  local right = column(sheet(1, 2 * SET_PAD + half, half), 16, half - 32)
  set.ratingHeading = heading(right)
  set.roleGo = button(right, 220, function()
    ui.menu:Hide()
    Hub.setTab("stock")
  end, "setRoleGoTip")
  set.roleLabel, set.whys.roleGo = choice(right, { set.roleGo }, 0, true)
  set.pawn = checkRow(right, "pawn", togglePawn, nil)
  set.goalsButton = button(right, 280, function()
    ui.menu:Hide()
    Hub.openGoalMenu()
  end, "gsOpenTip")
  local _
  _, set.whys.goals = choice(right, { set.goalsButton }, 0, false)
  set.toolsHeading = heading(right)
  local function tool(name, tip, onClick)
    set[name] = button(right, 280, onClick, tip)
    _, set.whys[name] = choice(right, { set[name] }, 0, false)
  end
  tool("unhide", "menuUnhideTip", function()
    if ns.Toast then
      ns.Toast.rebase() -- zurückgeholte Funde sind kein "neuer Schatz"
    end
    Treasures.unignoreAll()
    Hub.refresh()
  end)
  tool("diagnose", "menuDiagnoseTip", function()
    ui.menu:Hide()
    ns.Diagnose.run()
  end)
  tool("bug", "menuBugTip", function()
    ui.menu:Hide()
    ns.BugBox.open()
  end)
  tool("showcase", "menuShowcaseTip", function()
    ui.menu:Hide()
    ns.Showcase.start()
  end)

  -- Lesezeichen 2: Erinnerungen & Hilfen
  local narrow = 292
  local reminders = column(sheet(2, SET_PAD, narrow), 16, narrow - 32)
  set.remindersHeading = heading(reminders)
  for _, rem in ipairs(REMINDERS) do
    local name = rem[1]
    set.rem[name] = checkRow(reminders, name, function()
      toggleReminder(name)
    end, nil)
  end
  -- 0.30.0: Ruf-Ziel vorschlagen steht unter den Erinnerungen (die Spalte rechts ist schon voll, die Seite muss in 768 Punkte passen)
  set.repOffer = checkRow(reminders, "repOffer", toggleRepOffer, nil)
  set.petCliff = checkRow(reminders, "petCliff", togglePetCliff, nil)
  local wideW = SET_W - 3 * SET_PAD - narrow
  local helpSheet = sheet(2, 2 * SET_PAD + narrow, wideW)
  local colW = math.floor((wideW - 48) / 2)
  local helps = column(helpSheet, 16, colW)
  local more = column(helpSheet, 32 + colW, colW)
  set.helpsHeading = heading(helps)
  add(more, function()
    return 26 -- auf gleicher Höhe wie die erste Hilfe links
  end)
  for _, act in ipairs(ACTS) do
    local name = act[1]
    set.acts[name] = checkRow((name == "toast") and more or helps, name, function()
      toggleAct(name)
    end, nil)
  end
  -- Munition automatisch nachkaufen (0.20.0): Schalter, darunter zwei Geldfelder
  local function moneyRow(col, key, name, tip)
    local text = newText(col, "bodyStrong", col.width - 26 - 100)
    local box = newEdit(col.parent, 96, 14, nil)
    set.labels[name] = text
    attachTip(box, function()
      return L[tip]
    end)
    box:SetScript("OnEnterPressed", function(self)
      Compat.callMethod(self, "ClearFocus")
      ns.safe("hub:ammolimit", Hub.commitAmmoLimit, key, self)
    end)
    box:SetScript("OnEditFocusLost", function(self)
      ns.safe("hub:ammolimit", Hub.commitAmmoLimit, key, self)
    end)
    add(col, function(y)
      place(col, text, 26, y + 4)
      place(col, box, col.width - 96, y)
      return math.max(26, textHeight(text, 14) + 8)
    end)
    return box
  end
  set.ammoBuy = checkRow(helps, "ammoBuy", toggleAmmoBuy, "setAmmoBuyTip")
  set.ammoMax = moneyRow(helps, "maxCopper", "ammoMax", "setAmmoMaxWhy")
  set.ammoKeep = moneyRow(helps, "reserve", "ammoKeep", "setAmmoKeepWhy")
  do
    local why = newText(helps, "note", helps.width - 26)
    set.whys.ammoLimits = why
    add(helps, function(y)
      place(helps, why, 26, y)
      return textHeight(why, 24) + 9
    end)
  end
  set.drops = checkRow(more, "drops", toggleDrops, "setDropsTip")
  set.fastScan = checkRow(more, "fastScan", toggleFastScan, nil)
  set.obsolete = checkRow(more, "obsolete", toggleObsolete, "setObsoleteTip")
  set.effects = checkRow(more, "effects", toggleEffects, "setEffectsTip")
  set.whisper = checkRow(more, "whisper", toggleWhisper, nil)
  set.lootRolls = checkRow(more, "lootRolls", toggleLootRolls, nil)
  panel:Hide()
  showSettingsPage(1)
end

-- Die Sätze und Überschriften, die es nur im Fenster von "Veredelt" gibt
local function refreshRefinedMenu(set)
  set.pageTabs[1].goalhubLabel:SetText(L.setPageWindow)
  set.pageTabs[2].goalhubLabel:SetText(string.format(L.setPageHelps, #REMINDERS + #ACTS + 8))
  set.toolsHeading:SetText(L.setTools)
  set.roleLabel:SetText(L.setRoleLabel) -- hier kurzer Name, der Satz steht wie bei allen anderen darunter
  set.whys.language:SetText(L.menuLanguageTip)
  set.whys.minValue:SetText(L.menuMinValueTip)
  set.whys.minimap:SetText(L.menuMinimapTip)
  set.whys.tracker:SetText(L.menuTrackerTip)
  set.whys.roleGo:SetText(L.setRoleMoved)
  set.whys.goals:SetText(L.gsOpenTip)
  set.whys.unhide:SetText(L.menuUnhideTip)
  set.whys.diagnose:SetText(L.menuDiagnoseTip)
  set.whys.bug:SetText(L.menuBugTip)
  set.whys.showcase:SetText(L.menuShowcaseTip)
  set.whys.fastScan:SetText(L.setFastScanWhy)
  layoutRefinedMenu()
end

function Hub.refreshMenu()
  local set = ui.settings
  if not ui.menu or not set then
    return
  end
  if set.title then
    set.title:SetText(L.menuTitle)
  end
  set.generalHeading:SetText(headingText(L.setGeneral, L.setGeneralCaps))
  set.helpsHeading:SetText(headingText(L.setHelps, L.setHelpsCaps))
  set.remindersHeading:SetText(headingText(L.setReminders, L.setRemindersCaps))
  set.ratingHeading:SetText(headingText(L.setRating, L.setRatingCaps))
  set.languageLabel:SetText(L.setLanguage)
  set.languageNote:SetText(L.setLanguageNote)
  set.lookLabel:SetText(L.setLook)
  set.lookWhy:SetText(L.setLookWhy)
  for _, entry in ipairs(LOOKS) do
    setButtonText(set.look[entry[1]], L[entry[2]])
    markSelected(set.look[entry[1]], (settings().look or "refined") == entry[1])
  end
  set.minValueLabel:SetText(L.setMinValue)
  set.roleLabel:SetText(L.setRoleMoved)
  local lookButtons, valueButtons = {}, {}
  local chosen = settings().language or "auto"
  if chosen ~= "auto" and not ns.texts[chosen] then
    chosen = "auto" -- ein unbekannter gespeicherter Sprachcode gilt wie "Automatisch"
  end
  for _, entry in ipairs(LANGUAGES) do
    setButtonText(set.lang[entry[1]], L[entry[2]])
    markSelected(set.lang[entry[1]], chosen == entry[1])
  end
  -- der eine Knopf in der Zeile zeigt die gewählte Sprache (Eigenname, bei "Automatisch" das Wort)
  for _, entry in ipairs(LANGUAGES) do
    if entry[1] == chosen then
      setButtonText(set.langButton, L.setLanguage .. ": " .. L[entry[2]] .. " ›")
    end
  end
  for _, entry in ipairs(LOOKS) do
    lookButtons[#lookButtons + 1] = set.look[entry[1]]
  end
  for _, value in ipairs(MIN_VALUES) do
    setButtonText(set.minValue[value], ns.formatMoney(value))
    markSelected(set.minValue[value], (settings().minValue or 10000) == value)
    valueButtons[#valueButtons + 1] = set.minValue[value]
  end
  -- 0.11.1: Breite nach dem Text statt feste Maße (der volle Text steht im Tooltip, wenn er doch nicht passt)
  if not set.refined then
    Theme.fitRow(lookButtons, 64, COLUMN_WIDTH - 12)
    Theme.fitRow(valueButtons, 52, COLUMN_WIDTH - 12)
  end
  set.labels.minimap:SetText(L.menuMinimapShow)
  setChecked(set.minimap, not settings().minimap.hide)
  set.labels.tracker:SetText(L.menuTrackerShow)
  setChecked(set.tracker, settings().showTracker ~= false)
  setButtonText(set.unhide, string.format(L.menuUnhide, Treasures.ignoredCount()))
  setButtonText(set.diagnose, L.menuDiagnose)
  setButtonText(set.bug, L.menuBug)
  setButtonText(set.showcase, L.menuShowcase)
  set.labels.obsolete:SetText(L.setObsolete)
  setChecked(set.obsolete, Treasures.obsoleteEnabled())
  set.whys.obsolete:SetText(L.setObsoleteWhy)
  set.labels.effects:SetText(L.setEffects)
  setChecked(set.effects, Skin.effectsOn())
  set.whys.effects:SetText(L.setEffectsWhy)
  if set.whisper then
    set.labels.whisper:SetText(L.setWhisper)
    setChecked(set.whisper, ns.WhisperColors ~= nil and ns.WhisperColors.enabled())
    set.whys.whisper:SetText(L.setWhisperWhy)
  end
  if set.lootRolls then
    set.labels.lootRolls:SetText(L.setLoot)
    setChecked(set.lootRolls, ns.LootRolls ~= nil and ns.LootRolls.enabled())
    set.whys.lootRolls:SetText(L.setLootWhy)
  end
  if set.repOffer then
    set.labels.repOffer:SetText(L.setRepOffer)
    setChecked(set.repOffer, ns.RepOffer ~= nil and ns.RepOffer.enabled())
    set.whys.repOffer:SetText(L.setRepOfferWhy)
  end
  if set.petCliff then
    set.labels.petCliff:SetText(L.setPetCliff)
    setChecked(set.petCliff, ns.PetCliff ~= nil and ns.PetCliff.enabled())
    set.whys.petCliff:SetText(L.setPetCliffWhy)
  end
  setButtonText(set.goalsButton, L.gsOpen)
  -- 0.16.2: die Rolle der Bewertung stellst du nur noch bei "Deine Charaktere" im Reiter Stand ein; hier steht der Verweis dorthin
  setButtonText(set.roleGo, string.format(L.pointerGo, L.tabStock))
  set.labels.drops:SetText(L.setDrops)
  setChecked(set.drops, settings().dropInfo ~= false)
  -- Ist Questie nicht da, sagt der Satz, was man dafür braucht (AtlasLoot ergänzt nur die Dropchancen)
  local hasDrops = ns.Bridges.questieStatus() ~= "absent"
  set.whys.drops:SetText(hasDrops and L.setDropsWhy or L.setDropsWhyNone)
  set.labels.fastScan:SetText(L.setFastScan)
  setChecked(set.fastScan, settings().fastScan ~= false)
  set.labels.pawn:SetText(L.setPawn)
  setChecked(set.pawn, settings().usePawn == true)
  set.whys.pawn:SetText(L.setPawnWhy)
  for _, act in ipairs(ACTS) do
    set.labels[act[1]]:SetText(L[act[2]])
    setChecked(set.acts[act[1]], ns.Act.enabled(act[1]))
    set.whys[act[1]]:SetText(L[act[3]])
  end
  if set.ammoBuy then
    set.labels.ammoBuy:SetText(L.setAmmoBuy)
    setChecked(set.ammoBuy, ns.AmmoBuyer.enabled())
    set.whys.ammoBuy:SetText(L.setAmmoBuyWhy)
    set.labels.ammoMax:SetText(L.setAmmoMax)
    set.whys.ammoLimits:SetText(L.setAmmoLimitsWhy)
    set.labels.ammoKeep:SetText(L.setAmmoKeep)
    for box, key in pairs({ [set.ammoMax] = "maxCopper", [set.ammoKeep] = "reserve" }) do
      local okFocus, focused = Compat.callMethod(box, "HasFocus")
      if not (okFocus and focused == true) then
        Compat.callMethod(box, "SetText", ns.AmmoBuyer.limitText(key))
      end
    end
  end
  for _, rem in ipairs(REMINDERS) do
    set.labels[rem[1]]:SetText(L[rem[2]])
    setChecked(set.rem[rem[1]], ns.Reminders.enabled(rem[1]))
    set.whys[rem[1]]:SetText(L[rem[3]])
  end
  if set.refined then
    refreshRefinedMenu(set)
  end
end

local function buildMenu()
  if Theme.refined() then
    return buildRefinedMenu()
  end
  local panel = CreateFrame("Frame", nil, ui.frame)
  ui.menu = panel
  panel:SetSize(COLUMN_WIDTH * 2 + 32, 520) -- zwei Spalten; die Höhe wird am Ende nach dem Inhalt gesetzt
  panel:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  pcall(panel.SetFrameStrata, panel, "DIALOG")
  panel:EnableMouse(true)
  -- 0.12.1: Kopfleiste mit Titel und Schließen-Knopf (wie bei den anderen Fenstern); der Inhalt beginnt darunter
  local win = Theme.window(panel, { popup = true, alpha = 0.97, head = true, title = true, close = true })
  local set = { lang = {}, look = {}, minValue = {}, acts = {}, whys = {}, labels = {}, rem = {}, title = win.title, close = win.close }
  ui.settings = set
  local top = -8 - 26 -- Kopfhöhe des Fensters (Theme HEAD = 26)
  local x, y = 12, top
  local function column(n)
    x, y = 12 + (n - 1) * (COLUMN_WIDTH + 8), top
  end
  local function heading()
    local text = makeText(panel, "section")
    text:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
    text:SetWidth(COLUMN_WIDTH - 12)
    y = y - 20
    return text
  end
  local function label()
    local text = makeText(panel, "line")
    text:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
    text:SetWidth(COLUMN_WIDTH - 12)
    y = y - 16
    return text
  end
  local function wide(onClick, tip)
    local button = newButton(panel, COLUMN_WIDTH - 12, 22, onClick)
    button:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
    y = y - 24
    if tip then
      attachTip(button, function()
        return L[tip]
      end)
    end
    return button
  end
  -- Eine Zeile mit Ankreuzfeld und Beschriftung (und, wenn why gesetzt, einem Satz darunter)
  local function checkRow(name, onClick, tip, withWhy)
    local box = newCheck(panel, onClick)
    box:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
    Compat.callMethod(box, "SetHitRectInsets", 0, -(COLUMN_WIDTH - 40), 0, 0)
    local text = makeText(panel, "bodyStrong")
    text:SetPoint("LEFT", box, "RIGHT", 6, 0)
    text:SetWidth(COLUMN_WIDTH - 44)
    set.labels[name] = text
    if tip then
      attachTip(box, function()
        return L[tip]
      end)
    end
    y = y - 26
    if withWhy then
      local why = makeText(panel, "note")
      why:SetPoint("TOPLEFT", panel, "TOPLEFT", x + 24, y + 6)
      why:SetWidth(COLUMN_WIDTH - 40)
      why:SetHeight(26)
      pcall(why.SetWordWrap, why, true)
      pcall(why.SetMaxLines, why, 2)
      set.whys[name] = why
      y = y - 28
    end
    return box
  end
  -- Spalte 1: Allgemein, Bewertung
  column(1)
  set.generalHeading = heading()
  set.languageLabel = label()
  -- 0.17.1: ein Knopf in der Zeile (zeigt die gewählte Sprache); ein Klick öffnet eine kleine Liste mit allen Sprachen und dem Hinweissatz
  set.langButton = wide(function()
    Hub.toggleLanguageList()
  end, "menuLanguageTip")
  y = y - 2
  buildLanguageList(panel, set)
  -- Aussehen (0.7.0): Modern warm oder Klassisch; gilt nach /reload, das sagt der Satz darunter
  set.lookLabel = label()
  for i, entry in ipairs(LOOKS) do
    local button = newButton(panel, 108, 22, function()
      chooseLook(entry[1])
    end)
    button:SetPoint("TOPLEFT", panel, "TOPLEFT", x + (i - 1) * 112, y)
    attachTip(button, function()
      return L.lookTip
    end)
    set.look[entry[1]] = button
  end
  y = y - 26
  set.lookWhy = makeText(panel, "note")
  set.lookWhy:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y + 2)
  set.lookWhy:SetWidth(COLUMN_WIDTH - 12)
  set.lookWhy:SetHeight(42) -- drei Zeilen: bei Klassisch (groessere Schrift) bricht der Satz laenger um
  pcall(set.lookWhy.SetWordWrap, set.lookWhy, true)
  pcall(set.lookWhy.SetMaxLines, set.lookWhy, 3)
  y = y - 46
  set.minValueLabel = label()
  for i, value in ipairs(MIN_VALUES) do
    local button = newButton(panel, 64, 22, function()
      chooseMinValue(value)
    end)
    button:SetPoint("TOPLEFT", panel, "TOPLEFT", x + (i - 1) * 68, y)
    attachTip(button, function()
      return L.menuMinValueTip
    end)
    set.minValue[value] = button
  end
  y = y - 26
  set.minimap = checkRow("minimap", toggleMinimap, "menuMinimapTip")
  set.tracker = checkRow("tracker", toggleTracker, "menuTrackerTip")
  set.unhide = wide(function()
    if ns.Toast then
      ns.Toast.rebase() -- zurückgeholte Funde sind kein "neuer Schatz"
    end
    Treasures.unignoreAll()
    Hub.refresh()
  end, "menuUnhideTip")
  set.diagnose = wide(function()
    ui.menu:Hide()
    ns.Diagnose.run()
  end, "menuDiagnoseTip")
  -- 0.17.0: ein Text über deine Version und die letzten Fehler zum Kopieren
  set.bug = wide(function()
    ui.menu:Hide()
    ns.BugBox.open()
  end, "menuBugTip")
  -- 0.15.1: alle Fenster nacheinander zeigen und fotografieren (hilfreich, um Darstellungsfehler zu melden)
  set.showcase = wide(function()
    ui.menu:Hide()
    ns.Showcase.start()
  end, "menuShowcaseTip")
  -- Erinnerungen: unter "Allgemein" in derselben Spalte (0.11.1: zwei Spalten statt drei)
  y = y - 6
  set.remindersHeading = heading()
  for _, rem in ipairs(REMINDERS) do
    local name = rem[1]
    set.rem[name] = checkRow(name, function()
      toggleReminder(name)
    end, nil, true)
  end
  local colEnd1 = y
  -- Spalte 2: Hilfen, Bewertung
  column(2)
  set.helpsHeading = heading()
  for _, act in ipairs(ACTS) do
    local name = act[1]
    set.acts[name] = checkRow(name, function()
      toggleAct(name)
    end, nil, true)
  end
  -- Dropchancen und Fundorte (0.12.3): eine Zeile im Tooltip, wenn AtlasLoot oder Questie da ist
  set.drops = checkRow("drops", toggleDrops, "setDropsTip", true)
  -- Schnell-Scan (0.17.2): alle Preise des Auktionshauses in einem Zug holen, wenn das Spiel es erlaubt
  -- (eine Zeile mit dem Satz "wofür" im Tooltip wie bei "Minikarte": das Fenster darf nicht höher werden, es muss in 768 Punkte passen)
  set.fastScan = checkRow("fastScan", toggleFastScan, "setFastScanWhy", false)
  -- Schätze (0.8.1): der Abschnitt "Kann weg" an oder aus, mit Satz "wofür"
  set.obsolete = checkRow("obsolete", toggleObsolete, "setObsoleteTip", true)
  -- Darstellung (0.8.0): Effekte an oder aus, mit Satz "wofür" (0.17.2: ohne den früheren Abstand davor, der Platz ging an die Zeile "Schnell-Scan")
  set.effects = checkRow("effects", toggleEffects, "setEffectsTip", true)
  -- "Flüstern in Farben" (0.21.0) hat hier keinen Platz: das Fenster würde höher als 768 Punkte; die Einstellung steht nur im Menü "Veredelt", Standard ist an
  -- Bewertung: unter den Hilfen in Spalte 2
  y = y - 6
  set.ratingHeading = heading()
  set.roleLabel = makeText(panel, "note")
  set.roleLabel:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
  set.roleLabel:SetWidth(COLUMN_WIDTH - 12)
  set.roleLabel:SetHeight(28)
  pcall(set.roleLabel.SetWordWrap, set.roleLabel, true)
  pcall(set.roleLabel.SetMaxLines, set.roleLabel, 2)
  y = y - 30
  set.roleGo = wide(function()
    ui.menu:Hide()
    Hub.setTab("stock")
  end, "setRoleGoTip")
  set.pawn = checkRow("pawn", togglePawn, nil, true)
  set.goalsButton = wide(function()
    ui.menu:Hide()
    Hub.openGoalMenu()
  end, "gsOpenTip")
  local colEnd2 = y
  set.columnEnds = { colEnd1, colEnd2 } -- Tiefe der beiden Spalten (zum Prüfen der Fensterhöhe)
  panel:SetHeight(-math.min(colEnd1, colEnd2) + 12)
  panel:Hide()
end

---------------------------------------------------------------------------
-- Einstellungen von "Meine Ziele" (eigenes Feld, erreichbar über "…")
---------------------------------------------------------------------------

-- Schalter: Name in settings.goals, Beschriftung, Satz "wofür ist das", Vorgabe wenn nichts gespeichert ist
local GOAL_CHECKS = {
  { "bar", "gsBar", "gsBarWhy", true },
  { "barLocked", "gsLocked", "gsLockedWhy", false },
  { "hideDone", "gsHideDone", "gsHideDoneWhy", false },
  { "milestones", "gsMilestones", "gsMilestonesWhy", true },
  { "celebrate", "gsCelebrate", "gsCelebrateWhy", true },
  { "sound", "gsSound", "gsSoundWhy", true },
  { "eta", "gsEta", "gsEtaWhy", true }, -- 0.13.0
}
-- Regler: Name, Beschriftung, Satz, kleinster, größter Wert, Vorgabe
local GOAL_SLIDERS = {
  { "barScale", "gsScale", "gsScaleWhy", 0.7, 1.5, 1 },
  { "barAlpha", "gsAlpha", "gsAlphaWhy", 0.3, 1, 0.9 },
  { "eveningHours", "gsEvening", "gsEveningWhy", 1, 6, 2, 1, "etaHours" }, -- 0.13.0: Schritt 1, Anzeige "2 Std."
}

local function goalFlag(name, default)
  local value = Hub.goalSettings()[name]
  if value == nil then
    return default
  end
  return value == true
end

local function goalChanged()
  if ns.GoalBar then
    ns.GoalBar.applySettings()
  end
  Hub.refreshGoalMenu()
  Hub.refresh()
end

function Hub.setGoalFlag(name, on)
  local set = Hub.goalSettings()
  set[name] = on and true or false
  goalChanged()
end

function Hub.setGoalNumber(name, value)
  Hub.goalSettings()[name] = value
  if ns.GoalBar then
    ns.GoalBar.applySettings()
  end
  Hub.refreshGoalMenu()
  if name == "eveningHours" then
    Hub.refresh() -- die Zeilen der Ziele nennen die Restzeit auch in Abenden
  end
end

function Hub.refreshGoalMenu()
  local panel = ui.goalMenu
  if not panel then
    return
  end
  panel.heading:SetText(headingText(L.gsHeading, L.gsHeadingCaps))
  panel.intro:SetText(L.gsIntro)
  for _, entry in ipairs(GOAL_CHECKS) do
    panel.labels[entry[1]]:SetText(L[entry[2]])
    panel.whys[entry[1]]:SetText(L[entry[3]])
    setChecked(panel.checks[entry[1]], goalFlag(entry[1], entry[4]))
  end
  panel.syncing = true
  for _, entry in ipairs(GOAL_SLIDERS) do
    local value = Hub.goalSettings()[entry[1]]
    if type(value) ~= "number" then
      value = entry[6]
    end
    panel.labels[entry[1]]:SetText(L[entry[2]])
    local why = L[entry[3]]
    if entry[1] == "barAlpha" and Theme.book() then
      why = why .. " " .. (Theme.refined() and L.gsAlphaRefined or L.gsAlphaBook) -- 0.8.2: im Aussehen Dunkel hält Theme.window den Grund der Leiste deckend; der Regler wirkt dort nur wenig
    end
    panel.whys[entry[1]]:SetText(why)
    if panel.sliders[entry[1]] then
      Compat.callMethod(panel.sliders[entry[1]], "SetValue", value)
    end
    if entry[8] then
      panel.values[entry[1]]:SetText(string.format(L[entry[8]], tostring(math.floor(value + 0.5)))) -- ganze Zahlen mit Einheit ("2 Std.")
    else
      panel.values[entry[1]]:SetText(string.format(L.gsPercent, math.floor(value * 100 + 0.5)))
    end
  end
  panel.syncing = false
  setButtonText(panel.reset, L.gsReset)
  panel.resetWhy:SetText(L.gsResetWhy)
  setButtonText(panel.close, L.btnClose)
end

local function buildGoalMenu()
  local panel = CreateFrame("Frame", nil, ui.frame)
  ui.goalMenu = panel
  local extra = Theme.book() and 28 or 0 -- Dunkel: der Satz zur Deckkraft braucht zwei Zeilen mehr
  panel:SetSize(COLUMN_WIDTH * 2 + 32, 376 + extra + 124) -- 0.13.0: Spalte 2 hat zwei Einträge mehr (Restzeit, Länge eines Abends)
  panel:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  pcall(panel.SetFrameStrata, panel, "DIALOG")
  panel:EnableMouse(true)
  Theme.window(panel, { popup = true, alpha = 0.97 })
  panel.checks, panel.labels, panel.whys, panel.sliders, panel.values = {}, {}, {}, {}, {}
  panel.heading = makeText(panel, "section")
  panel.heading:SetPoint("TOPLEFT", panel, "TOPLEFT", 12, -10)
  panel.intro = makeText(panel, "line")
  panel.intro:SetPoint("TOPLEFT", panel, "TOPLEFT", 12, -30)
  panel.intro:SetWidth(COLUMN_WIDTH * 2)
  local function why(x, y, name)
    local text = makeText(panel, "note")
    text:SetPoint("TOPLEFT", panel, "TOPLEFT", x + 24, y)
    text:SetWidth(COLUMN_WIDTH - 40)
    local longer = name == "barAlpha" and extra > 0
    text:SetHeight(longer and 26 + extra or 26)
    pcall(text.SetWordWrap, text, true)
    pcall(text.SetMaxLines, text, longer and 4 or 2)
    panel.whys[name] = text
  end
  -- Spalte 1: Leiste (zeigen, sperren, Größe, Deckkraft, zurücksetzen), Spalte 2: Anzeige und Meldungen
  local columns = { { "bar", "barLocked", "barScale", "barAlpha" }, { "hideDone", "milestones", "celebrate", "sound", "eta", "eveningHours" } }
  local checkByName = {}
  for _, entry in ipairs(GOAL_CHECKS) do
    checkByName[entry[1]] = entry
  end
  local sliderByName = {}
  for _, entry in ipairs(GOAL_SLIDERS) do
    sliderByName[entry[1]] = entry
  end
  for column, names in ipairs(columns) do
    local x, y = 12 + (column - 1) * (COLUMN_WIDTH + 8), -62
    for _, name in ipairs(names) do
      if checkByName[name] then
        local box = newCheck(panel, function()
          Hub.setGoalFlag(name, not goalFlag(name, checkByName[name][4]))
        end)
        box:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
        Compat.callMethod(box, "SetHitRectInsets", 0, -(COLUMN_WIDTH - 40), 0, 0)
        local text = makeText(panel, "bodyStrong")
        text:SetPoint("LEFT", box, "RIGHT", 6, 0)
        text:SetWidth(COLUMN_WIDTH - 44)
        panel.labels[name] = text
        panel.checks[name] = box
        why(x, y - 26, name)
        y = y - 62
      else
        local entry = sliderByName[name]
        local text = makeText(panel, "bodyStrong")
        text:SetPoint("TOPLEFT", panel, "TOPLEFT", x + 4, y - 2)
        text:SetWidth(120)
        panel.labels[name] = text
        local made, slider = pcall(CreateFrame, "Slider", nil, panel)
        if made and type(slider) == "table" then
          local call = Compat.callMethod
          call(slider, "SetOrientation", "HORIZONTAL")
          call(slider, "SetSize", 140, 14)
          call(slider, "SetPoint", "TOPLEFT", panel, "TOPLEFT", x + 130, y - 2)
          call(slider, "SetMinMaxValues", entry[4], entry[5])
          call(slider, "SetValueStep", entry[7] or 0.05)
          Theme.slider(slider, 10, 18, 0.8)
          call(slider, "SetScript", "OnValueChanged", function(_, value)
            if panel.syncing or type(value) ~= "number" then
              return
            end
            ns.safe("hub:slider", function()
              local step = entry[7]
              Hub.setGoalNumber(name, step and (math.floor(value / step + 0.5) * step) or (math.floor(value * 20 + 0.5) / 20))
            end)
          end)
          panel.sliders[name] = slider
        end
        panel.values[name] = makeText(panel, "line")
        panel.values[name]:SetPoint("TOPLEFT", panel, "TOPLEFT", x + 280, y - 2)
        panel.values[name]:SetWidth(60)
        why(x, y - 26, name)
        y = y - 62 - (name == "barAlpha" and extra or 0)
      end
    end
    if column == 1 then
      panel.reset = newButton(panel, COLUMN_WIDTH - 12, 22, function()
        if ns.GoalBar then
          ns.GoalBar.resetPosition()
        end
      end)
      panel.reset:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
      attachTip(panel.reset, function()
        return L.gsResetWhy
      end)
      panel.resetWhy = makeText(panel, "note")
      panel.resetWhy:SetPoint("TOPLEFT", panel, "TOPLEFT", x + 4, y - 26)
      panel.resetWhy:SetWidth(COLUMN_WIDTH - 20)
    end
  end
  panel.close = newButton(panel, 120, 22, function()
    panel:Hide()
  end)
  panel.close:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -12, 10)
  panel:Hide()
end

function Hub.openGoalMenu()
  if not (ui.frame and ui.frame:IsShown()) then
    Hub.show() -- das Feld gehört zum Hauptfenster (im Kampf öffnet es nicht)
  end
  if not (ui.frame and ui.frame:IsShown()) or not ui.goalMenu then
    return
  end
  fitToScreen(ui.goalMenu)
  ui.goalMenu:Show()
  Hub.refreshGoalMenu()
end

-- 0.15.1 (Vorführmodus): öffnet das Menü "…" (und das Hauptfenster, falls zu); im Kampf öffnet nichts
function Hub.openMenu()
  if not (ui.frame and ui.frame:IsShown()) then
    Hub.show()
  end
  if not (ui.frame and ui.frame:IsShown()) or not ui.menu then
    return
  end
  if ui.goalMenu then
    ui.goalMenu:Hide()
  end
  fitToScreen(ui.menu)
  ui.menu:Show()
  Hub.refreshMenu()
end

-- 0.17.0: öffnet Heute und scrollt zum Abschnitt "Besorgen" (die Materialübersicht). Im Kampf öffnet nichts.
function Hub.showNeeds()
  Hub.openTab("today")
  if not (ui.frame and ui.frame:IsShown()) then
    return false
  end
  Hub.refresh()
  for index, entry in ipairs(Hub.entries()) do
    if entry.needsHead then
      Hub.scrollTo(index - 1)
      return true
    end
  end
  return false
end

-- Schließt beide Menüfelder ("…" und "Meine Ziele"), das Hauptfenster bleibt
function Hub.closeMenus()
  Hub.closeLanguageList()
  if ui.menu then
    ui.menu:Hide()
  end
  if ui.goalMenu then
    ui.goalMenu:Hide()
  end
end

-- Die Bausteine des Fensters für die Dateien, die nach Hub.lua laden (GoalBar.lua, GoalWizard.lua): so sehen alle Fenster gleich aus
Hub.kit = {
  makeFrame = makeFrame, makeText = makeText, makeBackground = makeBackground, colorTexture = colorTexture,
  newButton = newButton, newCheck = newCheck, newEdit = newEdit, setChecked = setChecked, setButtonText = setButtonText,
  markSelected = markSelected, attachTip = attachTip, showTip = showTip, hideTip = hideTip,
}

---------------------------------------------------------------------------
-- Fenster bauen
---------------------------------------------------------------------------

local function savePosition()
  local ok, point, _, _, x, y = pcall(ui.frame.GetPoint, ui.frame)
  if ok and type(point) == "string" and type(x) == "number" and type(y) == "number" then
    settings().position = { point = point, x = x, y = y }
  end
end

local function restorePosition()
  local position = settings().position
  ui.frame:ClearAllPoints()
  if type(position) == "table" and type(position.point) == "string" then
    ui.frame:SetPoint(position.point, UIParent, position.point, position.x or 0, position.y or 0)
  else
    ui.frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  end
end

local function buildConfirm()
  ui.confirm = CreateFrame("Frame", nil, ui.frame)
  ui.confirm:SetSize(340, 110)
  ui.confirm:SetPoint("CENTER", ui.frame, "CENTER", 0, 0)
  pcall(ui.confirm.SetFrameStrata, ui.confirm, "DIALOG")
  ui.confirm:EnableMouse(true) -- fängt Klicks ab, sonst gehen sie zum Fenster darunter durch
  Theme.window(ui.confirm, { popup = true, alpha = 0.98 })
  ui.confirmText = makeText(ui.confirm, "rowTitle")
  ui.confirmText:SetPoint("TOP", ui.confirm, "TOP", 0, -16)
  ui.confirmText:SetWidth(300)
  ui.confirmYes = newButton(ui.confirm, 130, 24, function()
    local pendingWaypoint = state.confirmWaypoint -- vor dem Schließen merken: OnHide leert es
    ui.confirm:Hide()
    if state.confirmMode == "switch" then
      local key = state.confirmStart
      state.confirmStart = nil
      if key then
        Planner.start(key, true)
      end
      Hub.refresh()
      return
    end
    if state.confirmMode == "vendor" then
      local id = state.confirmVendor
      state.confirmVendor = nil
      if id then
        ns.AmmoMemory.forget(id)
      end
      return
    end
    if state.confirmMode == "waypoint" then
      local fn = pendingWaypoint
      state.confirmWaypoint = nil
      if fn then
        ns.safe("hub:waypoint", fn)
      end
      return
    end
    if state.confirmMode == "carry" then
      local uid = state.confirmCarry
      state.confirmCarry = nil
      if uid then
        Goals.dismissCarry(uid) -- ist das Ziel nicht mehr da, passiert nichts
      end
      Hub.refreshGoals()
      return
    end
    if state.confirmMode == "goal" then
      local uid = state.confirmGoal
      state.confirmGoal = nil
      if uid then
        Goals.removeUid(uid) -- ist das Ziel nicht mehr da, wird nichts entfernt
      end
      Hub.refreshGoals()
      return
    end
    local key = state.forgetKey
    state.forgetKey = nil
    if key and ns.db and ns.db.chars[key] and ns.forgetChar(key) then
      Hub.refresh()
    end
  end, "primary")
  ui.confirmYes:SetPoint("BOTTOMLEFT", ui.confirm, "BOTTOMLEFT", 20, 14)
  ui.confirmNo = newButton(ui.confirm, 130, 24, function()
    state.forgetKey = nil
    state.confirmCarry = nil
    state.confirmGoal = nil
    state.confirmStart = nil
    state.confirmWaypoint = nil
    state.confirmVendor = nil
    ui.confirm:Hide()
  end)
  ui.confirmNo:SetPoint("BOTTOMRIGHT", ui.confirm, "BOTTOMRIGHT", -20, 14)
  ui.confirm:SetScript("OnHide", function()
    state.confirmWaypoint = nil -- 0.17.0: eine geschlossene Rückfrage setzt später keinen Kartenpunkt
  end)
  ui.confirm:Hide()
end

-- Dunkel: Rahmen, Kopf, zwei Seiten (Skin.book). Alles auf den Seiten liegt in den Innenflächen Skin.INNER (0.10.1): rechts die Seite
-- mit den Reitern (ui.page: ihre Koordinaten beginnen BOOK_PAD_X links der Innenfläche), links "Dein Charakter" (ui.leftPage).
local function bookTitle(parent, kind)
  -- Überschrift der Spalte: Gold auf dunklem Grund (Schatten dunkel, durch die Schrift); "Veredelt" rechts: dunkle Schrift auf Pergament
  local fs = Theme.text(parent, kind or "display")
  Theme.textColor(fs, "title")
  return fs
end

local function buildBookFrame()
  local geo = Skin.GEO
  local l, r = Skin.INNER.left, Skin.INNER.right
  local frame = CreateFrame("Frame", "GoalHubHubFrame", UIParent)
  local win = Skin.book(frame, geo, function()
    frame:Hide()
  end)
  ui.frame, ui.win = frame, win
  -- "Veredelt": die rechte Spalte ist ein Blatt Pergament; alles darauf hängt an ui.sheet und bekommt so von selbst dunkle Schrift.
  -- In den anderen Aussehen hängt es wie bisher direkt am Fenster.
  local host = frame
  if Theme.refined() then
    host = CreateFrame("Frame", nil, frame)
    host.goalhubSurface = "paper"
    host:SetPoint("TOPLEFT", frame, "TOPLEFT", geo.FOLD + 4, -geo.HEAD)
    host:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -10, 10)
    Skin.sheet(host, host, 0, 0, 0, 0)
    ui.sheet = host
  end
  ui.page = CreateFrame("Frame", nil, host)
  ui.page:SetSize((r.x2 - r.x1) + 2 * BOOK_PAD_X, HEIGHT)
  ui.page:SetPoint("TOPLEFT", frame, "TOPLEFT", r.x1 - BOOK_PAD_X, -r.y1)
  ui.leftPage = CreateFrame("Frame", nil, frame)
  ui.leftPage:SetSize(l.x2 - l.x1, l.y2 - l.y1 - 42)
  ui.leftPage:SetPoint("TOPLEFT", frame, "TOPLEFT", l.x1, -(l.y1 + 42)) -- beide Seiten beginnen auf derselben Höhe
  -- Überschriften der Seiten (MORPHEUS, groß und dunkel) mit Zierlinie über die volle Breite der Innenfläche darunter, je ein "?" daneben
  ui.leftTitle = bookTitle(frame, Theme.refined() and "displaySmall" or nil)
  ui.leftTitle:SetPoint("TOPLEFT", frame, "TOPLEFT", l.x1, -l.y1)
  ui.leftDivider = Skin.divider(frame, l.x2 - l.x1)
  ui.leftDivider:SetPoint("TOPLEFT", frame, "TOPLEFT", l.x1, -(l.y1 + 34))
  ui.leftHelp = Skin.help(frame, function()
    return { L.bookCharTitle, L.bookFootLeft }
  end, 16)
  ui.leftHelp:SetPoint("LEFT", ui.leftTitle, "RIGHT", 8, -2)
  ui.pageTitle = bookTitle(host)
  ui.pageTitle:SetPoint("TOPLEFT", frame, "TOPLEFT", r.x1, -r.y1)
  ui.pageDivider = Skin.divider(host, r.x2 - r.x1)
  ui.pageDivider:SetPoint("TOPLEFT", frame, "TOPLEFT", r.x1, -(r.y1 + 34))
  ui.pageHelp = Skin.help(host, function()
    return { Hub.introLong(), L.bookFootRight }
  end, 16)
  ui.pageHelp:SetPoint("LEFT", ui.pageTitle, "RIGHT", 8, -2)
  -- Zierlinie zwischen dem Kopf und der Liste in den Reitern Farmen und Gold (0.10.1 Feinschliff; Hub.refresh verankert sie)
  ui.listDivider = Skin.divider(ui.page, r.x2 - r.x1, 8)
  ui.listDivider:Hide()
  return frame, win
end

-- "Veredelt": fünf Lesezeichen im Kopf (Symbol und Name), unten bündig mit der Kopfleiste; das offene ist höher und aus Pergament.
local TAB_ORDER = { { "tabToday", "today" }, { "tabStock", "stock" }, { "tabTreasures", "treasures" }, { "tabFarm", "farm" }, { "tabGold", "gold" } }
local TAB_SPACE = 574

local function placeMarkTabs(frame)
  local previous
  for _, pair in ipairs(TAB_ORDER) do
    local button = ui[pair[1]]
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(18, 18)
    icon:SetPoint("LEFT", button, "LEFT", 8, 0)
    local symbols = { today = "today", stock = "char", treasures = "loot", farm = "farm", gold = "gold" }
    icon:SetTexture(Theme.MEDIA .. "zeichen-" .. symbols[pair[2]])
    button.goalhubTabIcon = icon
    button.goalhubTabHeights = { 62, 62 }
    button.goalhubLabel:ClearAllPoints()
    button.goalhubLabel:SetPoint("LEFT", button, "LEFT", 30, 0)
    button.goalhubLabel:SetPoint("RIGHT", button, "RIGHT", -6, 0)
    button:ClearAllPoints()
    if previous then
      button:SetPoint("BOTTOMLEFT", previous, "BOTTOMRIGHT", 3, 0)
    else
      button:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 203, -Skin.GEO.HEAD)
    end
    previous = button
    Skin.raise(button, frame)
    button:goalhubRepaint()
  end
end

-- Breite der Lesezeichen nach ihrer Beschriftung; wird es in einer Sprache zu eng, teilen sie sich den Platz
function sizeMarkTabs() -- (oben angekündigt)
  local widths, total = {}, 0
  for i, pair in ipairs(TAB_ORDER) do
    local label = ui[pair[1]].goalhubLabel
    widths[i] = math.max(100, (label and Theme.textWidth(label, 50) or 50) + 54)
    total = total + widths[i]
  end
  local factor = (TAB_SPACE - 12) / total
  for i, pair in ipairs(TAB_ORDER) do
    ui[pair[1]]:SetWidth(math.floor(widths[i] * factor))
  end
end

-- "Veredelt": "Zeit für heute" mit drei Knöpfen rechts in der Titelzeile (in den anderen Aussehen eine Zeile der Liste)
local function buildBudgetBar()
  local r = Skin.INNER.right
  local bar = CreateFrame("Frame", nil, ui.sheet)
  bar:SetSize(300, 22)
  bar:SetPoint("TOPRIGHT", ui.frame, "TOPLEFT", r.x2, -(r.y1 + 2))
  bar.buttons = {}
  local previous
  for i = 3, 1, -1 do
    local minutes = ({ 30, 60, 120 })[i]
    local button = newButton(bar, 76, 22, function()
      Planner.setBudget(minutes)
      Hub.refresh()
    end, "quiet")
    if previous then
      button:SetPoint("RIGHT", previous, "LEFT", -2, 0)
    else
      button:SetPoint("RIGHT", bar, "RIGHT", 0, 0)
    end
    button.minutes = minutes
    attachTip(button, function()
      return Hub.budgetTip()
    end)
    bar.buttons[i] = button
    previous = button
  end
  bar.label = makeText(bar, "bodyStrong")
  bar.label:SetPoint("RIGHT", bar.buttons[1], "LEFT", -8, 0)
  bar.hit = CreateFrame("Frame", nil, bar)
  bar.hit:SetAllPoints(bar.label)
  bar.hit:EnableMouse(true)
  attachTip(bar.hit, function()
    return Hub.budgetTip()
  end)
  ui.budgetBar = bar
end

function refreshBudgetBar() -- (oben angekündigt)
  local bar = ui.budgetBar
  if not bar then
    return
  end
  bar:SetShown(state.tab == "today")
  local budget = Planner.budget()
  bar.label:SetText(L.budgetLabel)
  for _, button in ipairs(bar.buttons) do
    setButtonText(button, L[BUDGET_KEYS[button.minutes]])
    markSelected(button, budget == button.minutes)
  end
end

local function build()
  -- Dunkel: eigenes Hauptfenster mit Metallrahmen. Klassisch: die Vorlage des Spiels (BasicFrameTemplateWithInset), sonst ein schlichtes eigenes Fenster.
  -- Modern warm: eigene Rahmen.
  local book = Theme.book()
  local frame, template, win
  if book then
    frame, win = buildBookFrame()
  else
    frame, template, win = Theme.newWindow("GoalHubHubFrame", UIParent, { blizzard = true, head = true, title = true, close = true, alpha = 0.95 })
    ui.page = frame
  end
  local page = ui.page
  local warm = Theme.warm()
  if book then
    -- Dunkel (0.10.1): Karten sind 44 hoch (Symbol 36, Titel, Zweittext), kompakte Zeilen 24; die Zeilen reichen von der linken Kante der
    -- Innenfläche bis vor die Bildlaufleiste (10 breit, 8 Abstand)
    local inner = Skin.INNER.right
    ROW_HEIGHT, REASON_HEIGHT = BOOK_CARD_H, 30
    STEP_HEIGHT = 24
    KIND_HEIGHT.loot, KIND_HEIGHT.role = BOOK_CARD_H, BOOK_CARD_H
    KIND_HEIGHT.place = 34 -- Händlerzeile: Titel und eine Zeile darunter
    LIST_HEIGHT = ROW_COUNT * ROW_HEIGHT
    LIST_TOP = BOOK_LIST_END + LIST_HEIGHT -- die Liste beginnt je nach Einleitungszeile (refresh)
    TEXT_X = 4 + Skin.METRIC.iconCard + Skin.METRIC.gap
    ROW_W = (inner.x2 - inner.x1) - Skin.METRIC.scrollbar - Skin.METRIC.gap
    NOTE_WIDTH = ROW_W - 14
  end
  ui.frame = frame
  ui.template = template
  ui.win = win
  if not book then
    frame:SetSize(WIDTH, HEIGHT)
  end
  pcall(frame.SetFrameStrata, frame, "HIGH")
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:EnableMouseWheel(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetClampedToScreen(true)
  restorePosition()
  ui.close = win.close -- fehlt, wenn die Vorlage des Spiels ihr eigenes Schließen-Kreuz mitbringt

  ui.title = win.title
  ui.version = makeText(book and ui.page or frame, "note")
  if book then
    -- Dunkel (0.10.1): die Version steht klein rechts unten in der Fußzeile der rechten Spalte (nicht mehr im Kopf)
    local inner = Skin.INNER.right
    ui.version:SetJustifyH("RIGHT")
    ui.version:SetWidth(120)
    ui.version:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(Skin.GEO.W - inner.x2), Skin.GEO.H - inner.y2)
  else
    ui.version:SetPoint("LEFT", ui.title, "RIGHT", 8, 0)
  end

  ui.menuButton = newButton(frame, book and 26 or (warm and 22 or 34), book and 26 or (warm and 18 or 20), function()
    fitToScreen(ui.menu)
    ui.menu:SetShown(not ui.menu:IsShown())
    Hub.refreshMenu()
  end, warm and "icon" or "normal")
  if book then
    -- Einstellungen (Zahnrad) und Schließen: gleich groß, auf einer Linie, über dem Metallrahmen
    ui.menuButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -44, Theme.refined() and -math.floor((Skin.GEO.HEAD - 26) / 2) or -12)
    Skin.raise(ui.menuButton, frame)
    Skin.glyph(ui.menuButton, "gear")
  else
    ui.menuButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", warm and -29 or -34, -4)
    setButtonText(ui.menuButton, "...")
  end
  attachTip(ui.menuButton, function()
    return L.menuTip
  end)

  local refined = Theme.refined()
  local tabKind = refined and "marktab" or (book and "booktab" or (warm and "tab" or "normal"))
  local tabW, tabH = 104, 24 -- fünf Reiter (0.10.0): in Modern warm und Klassisch passen sie in die Breite des Fensters
  if book then
    tabW, tabH = 64, 62 -- fünf Symbolknöpfe in der Kopfleiste, der Titel (Skin.GEO.TITLE_X) bleibt frei
  end
  ui.tabToday = newButton(frame, tabW, tabH, function()
    Hub.setTab("today")
  end, tabKind)
  ui.tabTreasures = newButton(frame, tabW, tabH, function()
    Hub.setTab("treasures")
  end, tabKind)
  ui.tabStock = newButton(frame, tabW, tabH, function()
    Hub.setTab("stock")
  end, tabKind)
  ui.tabFarm = newButton(frame, tabW, tabH, function()
    Hub.setTab("farm")
  end, tabKind)
  ui.tabGold = newButton(frame, tabW, tabH, function()
    Hub.setTab("gold")
  end, tabKind)
  -- 0.11.1: EINE Reihenfolge der Reiter für alle drei Aussehen (die des Aussehens Dunkel): Heute, Bestand, Schätze, Farmen, Gold
  if book then
    ui.tabToday:SetPoint("TOPLEFT", frame, "TOPLEFT", 96, -3) -- Reiter als quadratische Symbolknöpfe im Kopf des Hauptfensters, rechts neben dem Porträt
  else
    ui.tabToday:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -34)
  end
  ui.tabStock:SetPoint("LEFT", ui.tabToday, "RIGHT", 4, 0)
  ui.tabTreasures:SetPoint("LEFT", ui.tabStock, "RIGHT", 4, 0)
  ui.tabFarm:SetPoint("LEFT", ui.tabTreasures, "RIGHT", 4, 0)
  ui.tabGold:SetPoint("LEFT", ui.tabFarm, "RIGHT", 4, 0)
  if refined then
    placeMarkTabs(frame)
    buildBudgetBar()
  elseif book then
    for _, pair in ipairs({ { ui.tabToday, "today" }, { ui.tabStock, "stock" }, { ui.tabTreasures, "treasures" }, { ui.tabFarm, "farm" }, { ui.tabGold, "gold" } }) do
      Skin.tab(pair[1], Skin.TAB_ICONS[pair[2]])
      Skin.raise(pair[1], frame)
    end
  end

  ui.intro = makeText(page, book and "intro" or "note")
  -- 0.11.1: keine feste Grenze von drei Zeilen mehr: die Liste beginnt nach der gemessenen Texthöhe (siehe Hub.refresh); lange Einleitungen sind in Locale.lua gekürzt
  pcall(ui.intro.SetMaxLines, ui.intro, 0)
  ui.intro:SetPoint("TOPLEFT", page, "TOPLEFT", 16, book and -BOOK_INTRO_Y or -64)
  ui.intro:SetWidth(book and ROW_W or (WIDTH - 40))
  ui.empty = makeText(page, "rowTitle")
  ui.empty:SetPoint("TOP", page, "TOP", 0, LIST_TOP - 70)
  ui.empty:SetWidth(book and (ROW_W - 40) or (WIDTH - 80))
  ui.position = makeText(page, "note")
  ui.hints = makeText(page, "note")
  if book then
    -- Fußzeile: nur eine kleine Zeile "N von M" links neben der Version; Bedienhinweise stehen im Tooltip des "?" an der Überschrift
    ui.position:SetJustifyH("RIGHT")
    ui.position:SetWidth(120)
    ui.position:SetPoint("BOTTOMRIGHT", ui.version, "BOTTOMLEFT", -12, 0)
    ui.hints:SetWidth(ROW_W)
    pcall(ui.hints.SetMaxLines, ui.hints, 2)
    ui.hintsHit = CreateFrame("Frame", nil, page)
    ui.hintsHit:EnableMouse(true)
    attachTip(ui.hintsHit, function()
      return state.hintLines
    end)
    ui.hintsHit:Hide()
    -- "Verstanden" unter der ausführlichen Erklärung beim ersten Öffnen eines Reiters
    ui.introOk = newButton(page, 100, 22, function()
      Hub.markIntroSeen(state.tab)
      Hub.refresh()
    end)
    ui.introOk:Hide()
    attachTip(ui.introOk, function()
      return L.introOkTip
    end)
  else
    ui.position:SetPoint("TOPLEFT", page, "TOPLEFT", 16, LIST_TOP - LIST_HEIGHT - 4)
    ui.position:SetWidth(WIDTH - 40)
    ui.hints:SetPoint("TOPLEFT", page, "TOPLEFT", 16, LIST_TOP - LIST_HEIGHT - 22)
    ui.hints:SetWidth(WIDTH - 40)
  end
  -- Unsichtbares Maßband für die Höhe der Hinweiszeilen (entryHeight)
  ui.measure = makeText(page, "line")
  ui.measure:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
  ui.measure:SetWidth(NOTE_WIDTH)
  pcall(ui.measure.SetMaxLines, ui.measure, 2)
  ui.measure:SetAlpha(0)

  -- Filterband im Reiter "Stand": Suchfeld "Ziele durchsuchen" und das Kästchen "Erledigte ausblenden"
  ui.filterBar = CreateFrame("Frame", nil, page)
  ui.filterBar:SetSize(book and ROW_W or (WIDTH - 40), 24)
  ui.filterBar:SetPoint("TOPLEFT", page, "TOPLEFT", 16, LIST_TOP + 26)
  ui.goalSearch = newEdit(ui.filterBar, 190, 60, function(text, byUser)
    state.goalSearch = (text ~= "") and text or nil
    ui.goalSearchHint:SetShown(text == "")
    if byUser then
      Hub.refresh()
    end
  end)
  ui.goalSearch:SetPoint("TOPLEFT", ui.filterBar, "TOPLEFT", 0, 0)
  -- Der Hinweis hängt am Eingabefeld selbst (Ebene OVERLAY), sonst deckt das Feld ihn zu
  ui.goalSearchHint = makeText(ui.goalSearch, "note")
  local searchInset = 8
  if book and Skin.search(ui.goalSearch) then
    searchInset = Skin.SEARCH_INSET + 2 -- die Lupe steht links im Feld
  end
  ui.goalSearchHint:SetPoint("LEFT", ui.goalSearch, "LEFT", searchInset, 0)
  attachTip(ui.goalSearch, function()
    return L.tipGoalSearch
  end)
  ui.hideDoneBox = newCheck(ui.filterBar, function()
    Hub.setGoalFlag("hideDone", not goalFlag("hideDone", false))
  end)
  ui.hideDoneBox:SetPoint("LEFT", ui.goalSearch, "RIGHT", 16, 0)
  ui.hideDoneText = makeText(ui.filterBar, "bodyStrong")
  ui.hideDoneText:SetPoint("LEFT", ui.hideDoneBox, "RIGHT", 4, 0)
  ui.hideDoneText:SetWidth(200)
  attachTip(ui.hideDoneBox, function()
    return L.gsHideDoneWhy
  end)
  if refined then
    ui.addDirect = ns.Fieldbook.button(ui.filterBar, ROW_W - 151, 0, 151, 23, function() ns.GoalWizard.open() end, "primary")
  end
  ui.filterBar:Hide()

  for i = 1, ROW_POOL do
    ui.rows[i] = buildRow(i)
  end

  -- Schieberegler rechts neben der Liste (fehlt er, geht das Scrollen weiter mit dem Mausrad)
  local made, slider = pcall(CreateFrame, "Slider", nil, page)
  if made and type(slider) == "table" then
    local call = Compat.callMethod
    ui.slider = slider
    call(slider, "SetOrientation", "VERTICAL")
    call(slider, "SetSize", 12, LIST_HEIGHT)
    call(slider, "SetPoint", "TOPRIGHT", page, "TOPRIGHT", book and -BOOK_SLIDER_X or -12, LIST_TOP)
    call(slider, "SetMinMaxValues", 0, 0)
    call(slider, "SetValueStep", 1)
    -- sichtbar machen: dunkle halbtransparente Fläche und ein eigener Griff
    ui.sliderBg = Theme.slider(slider, 12, 24)
    call(slider, "SetScript", "OnValueChanged", function(_, value)
      if type(value) == "number" and math.floor(value) ~= state.offset then
        Hub.scrollTo(value)
      end
    end)
  end

  if ns.FarmPage then
    ns.FarmPage.build(page) -- 0.9.0: der Kopf des Reiters "Farmen"
  end
  if ns.GoldPage then
    ns.GoldPage.build(page) -- 0.10.0: der Kopf des Reiters "Gold"
  end
  buildMenu()
  buildGoalMenu()
  buildConfirm()
  if book and ns.CharacterPage then
    ns.CharacterPage.build(ui.leftPage) -- 0.8.0: die linke Seite "Dein Charakter"
  end

  frame:SetScript("OnMouseWheel", function(_, delta)
    Hub.scrollBy(-delta)
  end)
  -- Die Zeit im Kasten "Jetzt dran" läuft im 10-Sekunden-Takt weiter (wie im Tracker)
  local waited, waitedFarm = 0, 0
  frame:SetScript("OnUpdate", function(_, elapsed)
    waited = waited + (elapsed or 0)
    if waited >= 10 then
      waited = 0
      if state.tab == "today" and Planner.active() then
        ns.safe("hub:tick", Hub.refresh)
      end
    end
    -- Farmen: die Zusammenfassung läuft jede Sekunde mit (nur Texte, die Liste wird nicht neu gebaut)
    waitedFarm = waitedFarm + (elapsed or 0)
    if waitedFarm >= 1 then
      waitedFarm = 0
      if state.tab == "farm" and ns.FarmPage then
        ns.safe("hub:farmtick", ui.fieldActive and ns.FarmJournal.tick or ns.FarmPage.updateHeader)
        ns.safe("hub:coach", ns.FarmCoachView.tick)
      elseif Theme.refined() and not ns.inCombat() then
        ns.Fieldbook.tick()
      end
    end
  end)
  frame:SetScript("OnDragStart", function(self)
    self:StartMoving()
  end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    savePosition()
  end)
  frame:SetScript("OnHide", function()
    ns.FarmCoachView.hide()
    if ns.FarmPage then
      ns.FarmPage.state.scope, ns.FarmPage.state.viewId = "this", nil -- 0.16.2: Gesamtansicht und geöffnete Sitzung gelten nur, solange das Fenster offen ist
    end
    Hub.clearSearch()
    ui.menu:Hide()
    ui.confirm:Hide()
    state.forgetKey = nil
    state.confirmCarry = nil
    state.confirmGoal = nil
    state.confirmStart = nil -- 0.11.1: sonst bliebe ein Wechsel-Wunsch über das Schließen hinaus
    state.seedNote = false
    state.forceUid = nil
    state.goalSearch = nil
    ui.goalSearch:SetText("")
    ui.goalMenu:Hide()
    hideTip()
    if ns.CharacterPage then
      ns.CharacterPage.onHide()
    end
  end)
  -- Esc schließt das Fenster
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "GoalHubHubFrame")
  end
  Hub.applyTexts()
  Hub.setTab("today")
end

function Hub.show()
  if ns.inCombat() then
    ns.print(L.restsInCombat)
    return
  end
  local justBuilt = false
  if not ui.frame then
    build()
    justBuilt = true
  end
  Goals.rollover() -- Tageswechsel prüfen, bevor die Ziele gezeigt werden
  -- Das Fenster öffnet auf "Heute"
  if not ui.frame:IsShown() then
    Hub.setTab("today")
  end
  ui.frame:Show()
  -- Die weiche Einblendung beim Öffnen (0,15 s) hängt Skin.book einmal an OnShow (0.10.1 nach Prüfung: nicht doppelt). Ein frisch gebautes Fenster
  -- ist schon gezeigt und meldet kein OnShow: nur dann spielt sie von Hand.
  if justBuilt and Theme.book() and ui.frame.goalhubFadeIn then
    ui.frame.goalhubFadeIn()
  end
  if ui.leftPage and ns.CharacterPage and not Theme.refined() then
    ns.CharacterPage.onShow() -- das Modell erscheint erst jetzt (SetUnit nach OnShow)
  end
  if ui.win and ui.win.portrait then
    ui.win.portrait.update()
  end
  Hub.applyTexts()
  Hub.refresh()
end

-- Öffnet das Fenster im Reiter "Stand" und springt zur Karte dieses Ziels (Klick auf ein Ziel in der Leiste "Meine Ziele").
-- Die Schritte der Karte klappen auf. Ist das Ziel erledigt und "Erledigte ausblenden" an, bleibt es für diesen Besuch sichtbar.
function Hub.showGoal(uid)
  if ns.inCombat() then
    ns.print(L.restsInCombat)
    return
  end
  Hub.show()
  if not (ui.frame and ui.frame:IsShown()) then
    return
  end
  state.goalSearch = nil
  ui.goalSearch:SetText("")
  state.forceUid = uid
  state.expanded[uid] = true
  Hub.setTab("stock")
  for index, entry in ipairs(state.entries) do
    if entry.kind == "goal" and entry.entry.uid == uid then
      Hub.scrollTo(index - 1)
      break
    end
  end
end

-- Ist das der Fund, der gerade hervorgehoben wird? (derselbe Platz und Titel, gemeint ist ein Fund "Bessere Ausrüstung")
function Hub.isFlashed(find)
  local flash = state.flash
  return flash ~= nil and type(find) == "table" and find.slot == flash.slot and find.title == flash.title
end

-- 0.11.1: Klick auf einen Ausrüstungsplatz der linken Seite: der Reiter "Schätze" rollt zum Fund und hebt ihn kurz hervor.
-- Die Hervorhebung geht nach zwei Sekunden wieder weg; ein neuer Klick ersetzt die alte.
function Hub.showFind(find)
  if type(find) ~= "table" then
    return
  end
  if ns.inCombat() then
    ns.print(L.restsInCombat)
    return
  end
  Hub.show()
  if not (ui.frame and ui.frame:IsShown()) then
    return
  end
  local flash = { slot = find.slot, title = find.title }
  state.flash = flash
  Hub.setTab("treasures")
  for index, entry in ipairs(state.entries) do
    if entry.kind == "find" and Hub.isFlashed(entry.find) then
      Hub.scrollTo(index - 1)
      break
    end
  end
  ns.after(2, function()
    if state.flash == flash then
      state.flash = nil
      Hub.refresh()
    end
  end)
end

-- Öffnet oder schließt das Fenster. Im Kampf öffnet es nicht, es kommt nur eine Chat-Zeile.
function Hub.toggle()
  if ns.inCombat() then
    ns.print(L.restsInCombat)
    return
  end
  if ui.frame and ui.frame:IsShown() then
    ui.frame:Hide()
  else
    Hub.show()
  end
end

ns.addHook("combatStart", function()
  Hub.closeLanguageList()
  if ui.frame then
    ui.frame:Hide()
  end
end)

---------------------------------------------------------------------------
-- Knopf an der Minikarte
---------------------------------------------------------------------------

local atan2 = math.atan2 or function(y, x)
  return math.atan(y, x)
end

function Hub.placeMinimapButton()
  local button = ui.minimapButton
  if not button then
    return
  end
  local angle = settings().minimap.angle or 200
  local radians = math.rad(angle)
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", math.cos(radians) * MINIMAP_RADIUS, math.sin(radians) * MINIMAP_RADIUS)
end

local function dragMinimapButton()
  if type(GetCursorPosition) ~= "function" then
    return
  end
  local centerX, centerY = Minimap:GetCenter()
  local cursorX, cursorY = GetCursorPosition()
  local scale = Minimap:GetEffectiveScale()
  if type(centerX) ~= "number" or type(cursorX) ~= "number" or type(scale) ~= "number" or scale == 0 then
    return
  end
  local angle = math.deg(atan2(cursorY / scale - centerY, cursorX / scale - centerX))
  if angle < 0 then
    angle = angle + 360
  end
  settings().minimap.angle = angle
  Hub.placeMinimapButton()
end

-- Legt den Knopf an (oder zeigt/verbirgt ihn je nach Einstellung). Ohne Minikarte passiert nichts.
function Hub.initMinimap()
  if not ns.db or type(Minimap) ~= "table" then
    return
  end
  if settings().minimap.hide then
    if ui.minimapButton then
      ui.minimapButton:Hide()
    end
    return
  end
  if not ui.minimapButton then
    local ok, button = pcall(CreateFrame, "Button", "GoalHubMinimapButton", Minimap)
    if not ok or type(button) ~= "table" then
      return
    end
    ui.minimapButton = button
    button:SetSize(31, 31)
    pcall(button.SetFrameStrata, button, "MEDIUM")
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetSize(20, 20)
    button.icon:SetPoint("CENTER", button, "CENTER", 0, 0)
    -- Annahme, im Spiel prüfen: dieses Symbol gibt es
    button.icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
    button:RegisterForClicks("LeftButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetScript("OnClick", function()
      ns.safe("minimap", function()
        -- Umschalt-Klick schaltet die Leiste "Meine Ziele" ein oder aus (Annahme, im Spiel prüfen: IsShiftKeyDown gibt es)
        local shift = false
        if Compat.has("IsShiftKeyDown") then
          local ok, down = pcall(IsShiftKeyDown)
          shift = ok and down == true
        end
        if shift and ns.GoalBar then
          ns.GoalBar.toggle()
        else
          Hub.toggle()
        end
      end)
    end)
    button:SetScript("OnDragStart", function(self)
      self:SetScript("OnUpdate", function()
        ns.safe("minimap:drag", dragMinimapButton)
      end)
    end)
    button:SetScript("OnDragStop", function(self)
      self:SetScript("OnUpdate", nil)
    end)
    attachTip(button, function()
      return { L.minimapTip, L.minimapTipGoals, L.minimapTipDrag }
    end)
  end
  Hub.placeMinimapButton()
  ui.minimapButton:Show()
end

ns.addHook("init", Hub.initMinimap)

-- Sprachwechsel: Fenster neu beschriften und die Funde neu auswerten (der Zwischenspeicher wurde schon verworfen)
ns.addHook("language", function()
  if ui.frame then
    Hub.applyTexts()
    Hub.refresh()
  end
end)
