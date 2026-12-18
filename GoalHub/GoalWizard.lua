local ADDON, ns = ...

-- GoalWizard (0.6.0 Teil B): der Ablauf "Ziel hinzufügen" in drei Schritten in einem eigenen Fenster.
--   Schritt 1  Was willst du erreichen?  Kacheln je Kategorie (ausgegraut mit Grund, wenn gerade nicht möglich), dazu zwei Vorlagen.
--   Schritt 2  Wie viel?                 Die Felder der Art (Goals.fields), vorbelegt, mit Auswahllisten, Vorschlägen und Live-Stand.
--   Schritt 3  Für wann?                 Heute oder Langfristig, das Ziel als Satz zur Kontrolle, eine Notiz.
-- Alle Prüfungen macht Goals.create; Fehler stehen rot unter dem Feld. Das Fenster liest nichts im Kampf: dort bleiben die Knöpfe aus.
-- Auswahllisten sind eigene Felder (kein UIDropDownMenu). Namen aus dem Spiel (Fraktionen, Berufe, Quests, Gegenstände) und Texte des
-- Spielers sind Nutzerinhalt und gehen nie durch L.

local Compat = ns.Compat
local L = ns.L
local Goals = ns.Goals
local Hub = ns.Hub
local Theme = ns.Theme
local kit = Hub.kit

local makeText = kit.makeText
local newButton, newEdit, setButtonText, attachTip = kit.newButton, kit.newEdit, kit.setButtonText, kit.attachTip
local markSelected = kit.markSelected

local Wizard = {}
ns.GoalWizard = Wizard

local ui = {}
Wizard.ui = ui

local WIN_W, WIN_H = 500, 660 -- sieben Kachelreihen mit Abstand zur Fußleiste
local LIB_W = 820 -- 0.12.0: auf der Seite "Fertige Ziele" ist das Fenster breiter (Gruppen, Liste, Vorschau nebeneinander)
local LIB_LEFT_W, LIB_MID_X, LIB_MID_W, LIB_RIGHT_X = 160, 170, 330, 512
local LIB_ROWS = 12 -- 0.15.0: mit rund 100 Zielen im Katalog sind es zwölf Zeilen je Seite (vorher acht)
local LIB_MAX_STEPS = 6
local CONTENT_W = 462
local TILE_W, TILE_H = 226, 50
local PAD = 16 -- Innenabstand; im Aussehen Dunkel 12 wie in allen Fenstern des Baukastens (Skin.METRIC.pad), Breiten folgen daraus (build)
local PICK_ROWS = 8
local MAX_SLOTS = 3
local MAX_ITEMS = 300
local MAX_POINTS_TOTAL = 43000 -- Annahme, im Spiel prüfen: wie in Goals/Reputation.lua

-- Die Kacheln in Schritt 1: Kategorie, Name, Satz "wofür", Ersatz-Symbol (Annahme, im Spiel prüfen: die Symbole gibt es)
local CATEGORIES = {
  { "gold", "catGold", "catGoldWhy", "Interface\\Icons\\INV_Misc_Coin_01" },
  { "reputation", "catRep", "catRepWhy", "Interface\\Icons\\INV_Misc_Note_01" },
  { "profession", "catProf", "catProfWhy", "Interface\\Icons\\Trade_BlackSmithing" },
  { "level", "catLevel", "catLevelWhy", "Interface\\Icons\\INV_Misc_Book_11" },
  { "items", "catItems", "catItemsWhy", "Interface\\Icons\\INV_Misc_Bag_07" },
  { "quests", "catQuests", "catQuestsWhy", "Interface\\Icons\\INV_Misc_Note_02" },
  { "spell", "catSpell", "catSpellWhy", "Interface\\Icons\\INV_Misc_Book_07" },
  { "honor", "catHonor", "catHonorWhy", "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01" },
  { "raid", "catRaid", "catRaidWhy", "Interface\\Icons\\INV_Misc_Head_Dragon_01" },
  { "free", "catFree", "catFreeWhy", "Interface\\Icons\\INV_Misc_Note_03" },
  { "gearset", "catGearSet", "catGearSetWhy", "Interface\\Icons\\INV_Chest_Plate06" }, -- 0.14.0: öffnet den Ausrüstungsplaner
  { "supply", "catSupply", "catSupplyWhy", "Interface\\Icons\\INV_Potion_54" }, -- 0.16.1: öffnet das Fenster Raid-Vorrat
  { "social", "catSocial", "catSocialWhy", "Interface\\Icons\\INV_Misc_GroupLooking" }, -- 0.17.0: Gemeinsam spielen
}

-- Arten, bei denen "Heute" vorbelegt ist (es geht um einen Zuwachs); sonst "Langfristig"
local PREFER_TODAY = { goldfarm = true, honor = true, reputation = true, profession = true, level = true }

-- Beschriftungen der Felder: Art + Zeitraum + Feld -> Schlüssel in Locale.lua. Reihenfolge der Suche: genau, ohne Zeitraum, nur Feld.
local LABELS = {
  ["gold.target"] = "wizLblGold", ["goldfarm.target"] = "wizLblFarm", ["reputation.today.target"] = "wizLblRepToday",
  ["reputation.long.target"] = "wizLblRepStanding", ["reputation.points.target"] = "wizLblRepPoints",
  ["profession.long.target"] = "wizLblProfRank", ["profession.today.target"] = "wizLblProfToday",
  ["level.long.target"] = "wizLblLevelLong", ["level.today.target"] = "wizLblLevelToday", ["level.percent.target"] = "wizLblLevelPercent",
  ["altlevel.target"] = "wizLblAltLevel", ["items.target"] = "wizLblItemsCount", ["honor.target"] = "wizLblHonor",
  ["counter.target"] = "wizLblCounter", ["counter.text"] = "wizLblText", ["check.text"] = "wizLblText",
  ["faction"] = "wizLblFaction", ["profession"] = "wizLblProfession", ["item"] = "wizLblItem", ["quest"] = "wizLblQuest",
  ["chain"] = "wizLblChain", ["spell"] = "wizLblSpell", ["raid"] = "wizLblRaid", ["character"] = "wizLblChar",
  ["unit"] = "wizLblUnit", ["social"] = "wizLblSocial", ["mode"] = "wizLblMode", ["text"] = "wizLblText", ["goldfarm.mode"] = "wizLblFarmMode",
}

local state = {
  step = 1, cat = nil, id = nil, span = nil, fields = {}, vals = {}, names = {}, sig = {}, errors = {}, general = nil,
  note = "", noteError = nil, avail = {}, offered = {}, live = nil, liveInfo = nil, status = nil, picker = nil,
}
Wizard.state = state

---------------------------------------------------------------------------
-- Hilfen
---------------------------------------------------------------------------

local function defsOf(cat)
  local out = {}
  for _, id in ipairs(Goals.order) do
    local def = Goals.defs[id]
    if def and def.category == cat then
      out[#out + 1] = id
    end
  end
  return out
end

local function iconOf(cat, fallback)
  for _, id in ipairs(defsOf(cat)) do
    if Goals.defs[id].icon then
      return Goals.defs[id].icon
    end
  end
  return fallback
end

local function myRec()
  local key = ns.charKey()
  return key and ns.db and ns.db.chars[key] or nil, key
end

-- Anzeigename eines Gegenstands: aus dem Spiel gelesen (nie übersetzt), sonst ein neutraler Ersatz
local function itemName(id)
  local details = Compat.itemDetails(id)
  if details and details.name then
    return details.name
  end
  return string.format(L.itemN, tostring(id))
end

local function parseItem(text)
  local id = tonumber(string.match(text or "", "|Hitem:(%d+)") or "")
  if not id then
    return nil
  end
  return id, string.match(text, "|h%[(.-)%]|h")
end

-- Nummer eines Zaubers aus einem Link ("|Hspell:1234|h...") oder einer reinen Zahl
local function parseSpell(text)
  text = text or ""
  local id = string.match(text, "|Hspell:(%d+)") or string.match(text, "^%s*(%d+)%s*$")
  return id and tonumber(id) or nil
end

local function specOf(field)
  return table.concat({ tostring(field.kind), tostring(field.min), tostring(field.max) }, ":")
end

-- Die Felder der Art im Zeitraum, dazu ein "Modus"-Feld beim langfristigen Ruf (Stufe oder Punkte)
local function loadFields()
  local fields = Goals.fields(state.id, state.span)
  local out = {}
  for _, field in ipairs(fields) do
    local copy = {}
    for key, value in pairs(field) do
      copy[key] = value
    end
    out[#out + 1] = copy
    if state.id == "reputation" and state.span == "long" and field.key == "param" then
      out[#out + 1] = { key = "mode", kind = "mode", default = "standing" }
    end
  end
  -- Zielwert: je nach Auswahl andere Grenzen (Rufpunkte insgesamt, Prozent Erfahrung)
  for _, field in ipairs(out) do
    if field.key == "target" then
      if state.id == "reputation" and state.span == "long" and state.vals.mode == "points" then
        field.kind, field.min, field.max, field.default, field.suggestions = "number", 1, MAX_POINTS_TOTAL, 3000, {}
        field.pointsMode = true
      elseif state.id == "level" and state.span == "today" and state.vals.param == "percent" then
        field.kind, field.min, field.max, field.default, field.suggestions = "number", 1, 1000, 50, { 25, 50, 100 }
        field.percentMode = true
      end
    end
  end
  state.fields = out
  return out
end

local function defaultFor(field)
  local kind = field.kind
  if kind == "number" or kind == "level" then
    return field.default ~= nil and tostring(field.default) or ""
  elseif kind == "money" then
    return field.default ~= nil and tostring(math.floor(field.default / 10000)) or ""
  elseif kind == "text" or kind == "spell" then
    return ""
  elseif kind == "item" then
    return nil
  end
  return field.default
end

local function valueEntry(field, key)
  for _, value in ipairs(field.values or {}) do
    if type(value) == "table" then
      if (value.key or value.questID) == key then
        return value
      end
    elseif value == key then
      return { key = value }
    end
  end
  return nil
end

local function nameOfEntry(field, entry)
  if field.kind == "unit" then
    return entry.key == "percent" and L.wizUnitPercent or L.wizUnitLevels
  end
  return entry.name or entry.title or tostring(entry.key or entry.questID)
end

-- Füllt die Werte nach: wer sich in Art oder Grenzen geändert hat, bekommt die Vorgabe zurück; der Rest bleibt
local function syncValues()
  for _, field in ipairs(state.fields) do
    local signature = specOf(field)
    if state.sig[field.key] ~= signature or (state.vals[field.key] == nil and defaultFor(field) ~= nil) then
      state.vals[field.key] = defaultFor(field)
      state.sig[field.key] = signature
      state.errors[field.key] = nil
      if field.values and state.vals[field.key] ~= nil then
        local entry = valueEntry(field, state.vals[field.key])
        state.names[field.key] = entry and nameOfEntry(field, entry) or nil
      end
    end
  end
end

---------------------------------------------------------------------------
-- Was gerade angeboten wird
---------------------------------------------------------------------------

-- Je Art und Zeitraum: kann sie angeboten werden? Je Kategorie: ok oder der Grund
function Wizard.refreshAvail()
  state.avail, state.offered = {}, {}
  local ctx = Goals.buildContext()
  for _, entry in ipairs(CATEGORIES) do
    local cat = entry[1]
    local info = { ok = false, reason = nil, ids = {} }
    for _, id in ipairs(defsOf(cat)) do
      local def = Goals.defs[id]
      local offer = {}
      for _, span in ipairs({ "long", "today" }) do
        if def.spans and def.spans[span] then
          local ok, reason = Goals.offer(id, span, ctx)
          offer[span] = ok
          if ok then
            info.ok = true
          elseif not info.reason then
            info.reason = reason
          end
        end
      end
      state.offered[id] = offer
      if offer.long or offer.today then
        info.ids[#info.ids + 1] = id
      end
    end
    state.avail[cat] = info
  end
end

local function offeredSpans(id)
  local offer = state.offered[id] or {}
  local out = {}
  for _, span in ipairs({ "today", "long" }) do
    if offer[span] then
      out[#out + 1] = span
    end
  end
  return out
end

local function preferredSpan(id)
  local spans = offeredSpans(id)
  if #spans == 0 then
    return nil
  end
  local offer = state.offered[id]
  if offer.today and (PREFER_TODAY[id] or not offer.long) then
    return "today"
  end
  return offer.long and "long" or "today"
end

---------------------------------------------------------------------------
-- Der Live-Stand ("Du hast gerade ...")
---------------------------------------------------------------------------

local function charValue()
  for _, field in ipairs(state.fields) do
    if field.key == "char" then
      if field.values then
        return state.vals.char
      elseif field.allowAccount then
        return state.vals.char or field.default
      end
      return field.default
    end
  end
  return nil
end

local function paramValue()
  for _, field in ipairs(state.fields) do
    if field.key == "param" then
      local value = state.vals.param
      if field.kind == "spell" then
        return parseSpell(value)
      end
      return value
    end
  end
  return nil
end

-- Zielwert als Zahl (Gold in Kupfer), oder nil, wenn das Feld leer ist
local function targetValue()
  for _, field in ipairs(state.fields) do
    if field.key == "target" then
      local value = state.vals.target
      if field.kind == "standing" then
        return tonumber(value)
      end
      if field.kind == "money" and string.find(tostring(value or ""), "[%.,]") then
        return nil -- "2,5" ist kein ganzer Goldbetrag (checkFields sagt es)
      end
      local digits = string.gsub(tostring(value or ""), "[^%d]", "")
      if digits == "" then
        return nil
      end
      return tonumber(digits) * (field.kind == "money" and 10000 or 1), field
    end
  end
  return nil
end

local function liveText(value, info)
  local id = state.id
  if value == nil then
    return nil
  end
  if id == "reputation" then
    return string.format(L.wizLiveRep, info and info.text or ns.formatNumber(value))
  elseif id == "items" then
    local text = string.format(L.wizLiveItems, ns.formatNumber(value), ns.formatNumber(info and info.bags or 0),
      ns.formatNumber(info and info.bank or 0), ns.formatNumber(info and info.mail or 0))
    if info and info.bankKnown == false then
      text = text .. " " .. L.itemsBankUnknown
    end
    return text
  elseif id == "goldfarm" then
    -- Nicht das ganze Vermögen, sondern das, was heute dazukam (Einnahmen minus Ausgaben, wie die graue Zeile des Ziels)
    local rec = myRec()
    local ledger = rec and rec.ledger
    local net = (type(ledger) == "table" and ledger.day == ns.dayKey() and type(ledger.net) == "number") and ledger.net or 0
    return string.format(L.wizLiveFarm, (net >= 0 and "+" or "-") .. ns.formatMoney(math.abs(net)))
  elseif id == "gold" then
    return string.format(L.wizLiveGold, ns.formatMoney(value))
  elseif id == "profession" then
    return string.format(L.wizLiveProf, ns.formatNumber(value))
  elseif id == "level" then
    return string.format(L.wizLiveLevel, info and info.level or 0, info and info.percent or 0)
  elseif id == "altlevel" then
    return string.format(L.wizLiveAlt, ns.formatNumber(value))
  elseif id == "questchain" then
    return string.format(L.wizLiveChain, value, info and info.total or 0)
  elseif id == "quest" then
    return value == 1 and L.questDoneSummary or L.questOpenSummary
  elseif id == "spell" then
    return value == 1 and L.spellKnownSummary or L.spellUnknownSummary
  elseif id == "raid" then
    return value == 1 and L.raidDoneNoDay or L.raidOpenSummary
  end
  return nil
end

-- Liest den Stand neu (nie im Kampf: Goals.current liefert dort nichts)
function Wizard.updateLive()
  state.live, state.liveInfo, state.liveValue = nil, nil, nil
  if ns.inCombat() or not state.id then
    return
  end
  local draft = { id = state.id, span = state.span, char = charValue() or ns.charKey(), param = paramValue(), mode = state.vals.mode }
  -- Ohne Auswahl gibt es noch nichts zu lesen
  for _, field in ipairs(state.fields) do
    if field.key == "param" and draft.param == nil then
      return
    end
  end
  local value, info = Goals.current(draft)
  state.live = liveText(value, info)
  state.liveInfo = info
  state.liveValue = value
end

-- Ist das langfristige Ziel schon erreicht? Dann ein Satz dazu, sonst nil. Für "Heute" zählt nur, was nach dem Anlegen passiert.
-- Es zählt der Stand, den Goals.current liefert (nach dem letzten Auslesen); ohne Stand oder im Kampf bleibt es offen (nil).
local function reachedText()
  local value, info, id = state.liveValue, state.liveInfo, state.id
  if state.span ~= "long" or type(value) ~= "number" or not id or ns.inCombat() then
    return nil
  end
  local target = targetValue()
  local reached = false
  if id == "gold" then
    if target and value >= target then
      return string.format(L.wizAlreadyDoneGold, ns.formatMoney(value), ns.formatMoney(target))
    end
    return nil
  elseif id == "reputation" then
    if state.vals.mode == "points" then
      reached = target ~= nil and value >= target
    else
      local standing, goalStanding = info and info.standing, tonumber(state.vals.target)
      reached = type(standing) == "number" and goalStanding ~= nil and standing >= goalStanding
    end
  elseif id == "level" then
    reached = target ~= nil and info ~= nil and type(info.level) == "number" and info.level >= target
  elseif id == "profession" or id == "altlevel" or id == "items" then
    reached = target ~= nil and value >= target
  elseif id == "questchain" then
    reached = info ~= nil and type(info.total) == "number" and info.total > 0 and value >= info.total
  elseif id == "quest" or id == "spell" or id == "raid" then
    reached = value == 1
  end
  return reached and L.wizAlreadyDone or nil
end

---------------------------------------------------------------------------
-- Prüfen und Anlegen
---------------------------------------------------------------------------

-- Prüft die Eingaben von Schritt 2. Liefert nil oder Feld-Schlüssel und Fehler-Schlüssel (Texte in Locale.lua).
local function checkFields()
  for _, field in ipairs(state.fields) do
    local key, kind, value = field.key, field.kind, state.vals[field.key]
    if kind == "number" or kind == "level" or kind == "money" then
      if kind == "money" and string.find(tostring(value or ""), "[%.,]") then
        return key, "goalErrGoldWhole" -- "2,5" oder "2.5" nicht still zu 25 machen
      end
      local digits = string.gsub(tostring(value or ""), "[^%d]", "")
      if digits == "" then
        return key, "goalErrNumber"
      end
      local number = tonumber(digits) * (kind == "money" and 10000 or 1)
      if field.min and number < field.min then
        return key, "goalErrMin"
      elseif field.max and number > field.max then
        return key, "goalErrMax"
      end
    elseif kind == "standing" then
      -- Eine Ziel-Stufe, die schon erreicht ist oder darunter liegt (die Ruf-Art lehnt sie beim Anlegen ebenfalls ab)
      local standing = state.liveInfo and state.liveInfo.standing
      if state.id == "reputation" and state.span == "long" and type(standing) == "number" and tonumber(value) and tonumber(value) <= standing then
        return key, "goalErrRepStage"
      end
    elseif kind == "text" then
      if value == nil or string.gsub(value, "%s", "") == "" then
        return key, "goalErrTextEmpty"
      end
    elseif kind == "item" then
      if value == nil then
        return key, "wizErrItem"
      end
    elseif kind == "spell" then
      if not parseSpell(value) then
        return key, "wizErrSpell"
      end
    elseif kind == "faction" or kind == "profession" or kind == "quest" or kind == "chain" or kind == "raid" or kind == "unit" or kind == "social" then
      if value == nil then
        return key, "wizErrChoose"
      end
    elseif kind == "character" and field.values and value == nil then
      return key, "wizErrChoose"
    end
  end
  return nil
end

-- Das Ziel für Goals.create aus den Eingaben
local function buildGoal()
  local goal = { id = state.id, span = state.span, note = (state.note ~= "") and state.note or nil }
  for _, field in ipairs(state.fields) do
    local key, kind, value = field.key, field.kind, state.vals[field.key]
    if key == "param" then
      if kind == "spell" then
        goal.param = parseSpell(value)
        goal.title = Compat.spellName(goal.param) or string.format(L.spellN, tostring(goal.param))
      else
        goal.param = value
        if kind == "item" or kind == "quest" then
          goal.title = state.names.param -- der Anzeigename aus dem Spiel, damit die Karte lesbar bleibt
        end
      end
    elseif key == "target" then
      goal.target = targetValue()
    elseif key == "char" then
      goal.char = charValue()
    elseif key == "text" then
      goal.text = value
    elseif key == "mode" then
      goal.mode = (value == "points") and "points" or ((value == "loot") and "loot" or nil)
    end
  end
  return goal
end

-- Das Ziel als Satz zur Kontrolle ("Heute: 3.000 Ruf bei Donnerfels sammeln")
function Wizard.sentence()
  local id, span = state.id, state.span
  if not id then
    return ""
  end
  local g = buildGoal()
  local name = state.names.param or ""
  local target = g.target or 0
  local text
  if id == "gold" then
    text = string.format(g.char == "*" and L.goalGoldCardAccount or L.goalGoldCard, ns.formatMoney(target))
  elseif id == "goldfarm" then
    text = string.format(g.mode == "loot" and L.goalFarmLootCard or L.goalFarmCard, ns.formatMoney(target))
  elseif id == "reputation" then
    if span == "today" then
      text = string.format(L.goalRepToday, ns.formatNumber(target), name)
    elseif g.mode == "points" then
      text = string.format(L.goalRepPoints, name, ns.formatNumber(target))
    else
      text = string.format(L.goalRepCard, name, Goals.standingName(target))
    end
  elseif id == "profession" then
    text = string.format(span == "today" and L.goalProfToday or L.goalProfCard, name, target)
  elseif id == "level" then
    if span == "long" then
      text = string.format(L.goalLevelCard, target)
    elseif g.param == "percent" then
      text = string.format(L.goalLevelPercent, target)
    else
      text = string.format(L.goalLevelLevels, target)
    end
  elseif id == "altlevel" then
    text = string.format(L.goalAltCard, target)
  elseif id == "items" then
    text = string.format(span == "today" and L.goalItemsToday or L.goalItemsLong, target, name)
  elseif id == "questchain" then
    text = name
  elseif id == "quest" then
    text = string.format(span == "today" and L.goalQuestToday or L.goalQuestCard, name)
  elseif id == "spell" then
    text = string.format(L.goalSpellCard, g.title or "")
  elseif id == "honor" then
    text = string.format(L.goalHonorCard, target)
  elseif id == "raid" then
    text = string.format(L.goalRaidCard, name)
  elseif id == "counter" then
    text = string.format(L.wizCounterSentence, g.text or "", ns.formatNumber(target))
  elseif id == "check" then
    text = g.text or ""
  else
    local def = Goals.defs[id]
    text = def and L[def.titleKey] or ""
  end
  return string.format(L.wizSentence, span == "today" and L.spanToday or L.spanLong, text)
end

---------------------------------------------------------------------------
-- Fenster: Rahmen, Kopf, Fuß
---------------------------------------------------------------------------

local slots = {}
local tiles = {}
local render
local libRender

local function inCombat()
  return ns.inCombat()
end

local function setEnabled(button, enabled)
  Compat.callMethod(button, "SetEnabled", enabled)
end

local function goStep(step, notice)
  state.step = step
  state.general = nil
  state.notice = notice
  render()
end

local function closeWindow()
  if ui.frame then
    ui.frame:Hide()
  end
end

local function pickerClose()
  if ui.picker then
    Compat.callMethod(ui.picker.search, "ClearFocus")
    ui.picker.frame:Hide()
  end
  state.picker = nil
end

---------------------------------------------------------------------------
-- Auswahlliste mit Suche (eigenes Feld)
---------------------------------------------------------------------------

local function pickerItems(field)
  local items = {}
  local kind = field.kind
  if kind == "item" then
    local rec = myRec()
    local seen = {}
    for _, container in ipairs({ "bags", "bank", "mail" }) do
      for _, item in ipairs(rec and type(rec[container]) == "table" and rec[container] or {}) do
        if type(item) == "table" and type(item.id) == "number" and not seen[item.id] and #items < MAX_ITEMS then
          seen[item.id] = true
          items[#items + 1] = { key = item.id, label = itemName(item.id) }
        end
      end
    end
    table.sort(items, function(a, b)
      return a.label < b.label
    end)
    return items
  end
  local watched
  if kind == "faction" then
    -- Die beobachtete Fraktion steht oben. Annahme, im Spiel prüfen: GetWatchedFactionInfo liefert zuerst den Namen.
    if Compat.has("GetWatchedFactionInfo") then
      local ok, name = pcall(GetWatchedFactionInfo)
      if ok and type(name) == "string" then
        watched = name
      end
    end
  end
  for _, value in ipairs(field.values or {}) do
    local entry = { key = value.key or value.questID, label = nameOfEntry(field, value) }
    if kind == "profession" and value.rank then
      entry.label = string.format(L.wizPickProfession, value.name, value.rank)
    elseif kind == "faction" and value.unmet then
      entry.label = string.format(L.wizPickFactionUnmet, value.name) -- 0.11.3: der Ruf ist noch nicht im Ruffenster
    elseif kind == "faction" and type(value.standing) == "number" then
      entry.label = string.format(L.wizPickFaction, value.name, Goals.standingName(value.standing))
    elseif kind == "character" and value.level then
      entry.label = string.format(L.wizPickChar, value.name, value.level)
    elseif kind == "quest" and value.isComplete then
      entry.label = string.format(L.wizPickQuestReady, value.title)
    end
    entry.value = value
    if watched and value.name == watched then
      table.insert(items, 1, entry)
    elseif field.default ~= nil and entry.key == field.default and kind ~= "faction" then
      table.insert(items, 1, entry) -- der höchste Beruf bzw. der Vorschlag steht oben
    else
      items[#items + 1] = entry
    end
  end
  return items
end

local function pickerFiltered()
  local picker = state.picker
  local needle = string.lower(picker.search or "")
  local out = {}
  for _, entry in ipairs(picker.items) do
    if needle == "" or string.find(string.lower(entry.label), needle, 1, true) then
      out[#out + 1] = entry
    end
  end
  return out
end

local function applyChoice(field, entry)
  local key = field.key
  state.vals[key] = entry.key
  state.names[key] = entry.value and nameOfEntry(field, entry.value) or entry.label
  if field.kind == "item" then
    state.names[key] = entry.label
  end
  state.errors[key] = nil
  Wizard.updateLive()
  render()
end

local function pickerRender()
  local picker, p = state.picker, ui.picker
  if not picker or not p then
    return
  end
  local list = pickerFiltered()
  local pages = math.max(1, math.ceil(#list / PICK_ROWS))
  picker.page = math.max(1, math.min(picker.page, pages))
  p.title:SetText(L.wizPickTitle)
  for index = 1, PICK_ROWS do
    local row = p.rows[index]
    local entry = list[(picker.page - 1) * PICK_ROWS + index]
    row.entry = entry
    if entry then
      setButtonText(row, entry.label) -- Name aus dem Spiel: Nutzerinhalt
      row:Show()
    else
      row:Hide()
    end
  end
  p.empty:SetText(#list == 0 and (picker.field.kind == "item" and L.wizPickNoItems or L.wizPickNone) or "")
  p.page:SetText(pages > 1 and string.format(L.wizPickPage, picker.page, pages) or "")
  p.prev:SetShown(picker.page > 1)
  p.next:SetShown(picker.page < pages)
  setButtonText(p.cancel, L.btnCancel)
  setButtonText(p.prev, L.glyphPrev)
  setButtonText(p.next, L.glyphNext)
  p.hint:SetText(picker.field.kind == "item" and L.wizTipItem or L.wizPickSearchHint)
end

local function openPicker(field)
  if inCombat() or not ui.picker then
    return
  end
  state.picker = { field = field, items = pickerItems(field), search = "", page = 1 }
  ui.picker.search:SetText("")
  ui.picker.frame:Show()
  Compat.callMethod(ui.picker.search, "SetFocus")
  pickerRender()
end

local function buildPicker(parent)
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(WIN_W - 40, 420)
  frame:SetPoint("CENTER", parent, "CENTER", 0, -10)
  pcall(frame.SetFrameStrata, frame, "FULLSCREEN_DIALOG")
  frame:EnableMouse(true)
  Theme.window(frame, { popup = true, alpha = 0.99 })
  local p = { frame = frame, rows = {} }
  p.title = makeText(frame, "rowTitle")
  p.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -12)
  p.search = newEdit(frame, 300, 200, function(text)
    if not state.picker then
      return
    end
    -- Ein eingefügter Link (Umschalt-Klick) gilt sofort als Wahl; das Suchfeld bleibt sonst eine Namenssuche
    local field = state.picker.field
    if field.kind == "item" then
      local id, name = parseItem(text)
      if id then
        pickerClose()
        applyChoice(field, { key = id, label = name or itemName(id) })
        return
      end
    end
    state.picker.search = text
    state.picker.page = 1
    pickerRender()
  end)
  p.search:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -36)
  ui.editBoxes[#ui.editBoxes + 1] = p.search
  p.hint = makeText(frame, "line")
  p.hint:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -62)
  p.hint:SetWidth(WIN_W - 70)
  for index = 1, PICK_ROWS do
    local row = newButton(frame, WIN_W - 70, 24, function()
      local entry = ui.picker.rows[index].entry
      local picker = state.picker
      if entry and picker then
        pickerClose()
        applyChoice(picker.field, entry)
      end
    end)
    row:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -92 - (index - 1) * 28)
    p.rows[index] = row
  end
  p.empty = makeText(frame, "rowTitle")
  p.empty:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -100)
  p.empty:SetWidth(WIN_W - 70)
  p.page = makeText(frame, "line")
  p.page:SetPoint("BOTTOM", frame, "BOTTOM", 0, 44)
  p.prev = newButton(frame, 120, 22, function()
    state.picker.page = state.picker.page - 1
    pickerRender()
  end)
  p.prev:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 14, 14)
  p.next = newButton(frame, 120, 22, function()
    state.picker.page = state.picker.page + 1
    pickerRender()
  end)
  p.next:SetPoint("LEFT", p.prev, "RIGHT", 6, 0)
  p.cancel = newButton(frame, 120, 22, pickerClose)
  p.cancel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 14)
  frame:SetScript("OnHide", function()
    state.picker = nil
  end)
  frame:Hide()
  ui.picker = p
end

---------------------------------------------------------------------------
-- Gegenstand ziehen oder per Link einfügen
---------------------------------------------------------------------------

-- Ein Gegenstand (oder Zauber) wird auf ein Feld gezogen. Annahme, im Spiel prüfen: GetCursorInfo liefert "item", Nummer, Link
-- bzw. "spell", Platz, Zauberbuch, Zaubernummer; ClearCursor räumt den Zeiger danach auf.
local function handleDrop(field)
  if inCombat() or not Compat.has("GetCursorInfo") then
    return
  end
  local ok, kind, first, second, third = pcall(GetCursorInfo)
  if not ok then
    return
  end
  if field.kind == "item" and kind == "item" and type(first) == "number" then
    applyChoice(field, { key = first, label = itemName(first) })
  elseif field.kind == "spell" and kind == "spell" then
    local id = (type(third) == "number" and third) or tonumber(string.match(tostring(second or ""), "|Hspell:(%d+)") or "")
    if id then
      state.vals.param = tostring(id)
      state.errors[field.key] = nil
      Wizard.updateLive()
      render()
    end
  else
    return
  end
  if Compat.has("ClearCursor") then
    pcall(ClearCursor)
  end
end

-- Umschalt-Klick auf einen Gegenstand oder Zauber im Spiel setzt einen Link ein. Annahme, im Spiel prüfen:
-- ChatEdit_InsertLink gibt es und wird bei Umschalt-Klick auf Gegenstände und Zauberbuch-Einträge aufgerufen
-- (HandleModifiedItemClick ruft es auf). Wir hängen uns nur mit hooksecurefunc dran und tun nichts, wenn keines unserer Felder den Fokus hat.
local lastInserted, lastInsertedAt = nil, 0

local function onInsertLink(link)
  if type(link) ~= "string" then
    return
  end
  -- Beide Haken (ChatEdit_InsertLink und ChatFrameUtil.InsertLink) können für denselben Klick laufen: nur einmal einfügen
  local now = (type(GetTime) == "function") and GetTime() or 0
  if link == lastInserted and now - lastInsertedAt < 0.2 then
    return
  end
  for _, box in ipairs(ui.editBoxes or {}) do
    local ok, focused = Compat.callMethod(box, "HasFocus")
    local okShown, visible = Compat.callMethod(box, "IsVisible")
    if ok and focused == true and okShown and visible == true then
      lastInserted, lastInsertedAt = link, now
      Compat.callMethod(box, "Insert", link)
      return
    end
  end
end

local function hookLinks()
  if not Compat.has("hooksecurefunc") then
    return
  end
  local function handler(link)
    ns.safe("wizard:link", onInsertLink, link)
  end
  if Compat.has("ChatEdit_InsertLink") then
    pcall(hooksecurefunc, "ChatEdit_InsertLink", handler)
  end
  -- Annahme, im Spiel prüfen: neuere Fassungen haben ChatFrameUtil.InsertLink (ChatEdit_InsertLink ruft es oder wird dadurch ersetzt)
  if Compat.has("ChatFrameUtil.InsertLink") then
    pcall(hooksecurefunc, _G.ChatFrameUtil, "InsertLink", handler)
  end
end

---------------------------------------------------------------------------
-- Felder (Schritt 2)
---------------------------------------------------------------------------

local function labelKey(field)
  local def = state.id
  local span = state.span
  if field.key == "target" then
    local special = field.pointsMode and "points" or (field.percentMode and "percent" or span)
    return LABELS[def .. "." .. special .. ".target"] or LABELS[def .. "." .. span .. ".target"] or LABELS[def .. ".target"] or "wizLblTarget"
  end
  local byDef = LABELS[def .. "." .. field.key]
  return byDef or LABELS[field.kind] or "wizLblTarget"
end

local function clearError(key)
  if state.errors[key] then
    state.errors[key] = nil
  end
end

-- Eine Wahl aus Knöpfen (Stufe, Einheit, Modus, Charakter oder Konto)
local function choicesFor(field)
  local list = {}
  if field.kind == "standing" then
    for number = field.min or 5, field.max or 8 do
      list[#list + 1] = { value = number, label = Goals.standingName(number) }
    end
  elseif field.kind == "unit" then
    list = { { value = "levels", label = L.wizUnitLevels }, { value = "percent", label = L.wizUnitPercent } }
  elseif field.kind == "mode" and state.id == "goldfarm" then
    list = { { value = "coins", label = L.wizModeCoins }, { value = "loot", label = L.wizModeLoot } }
  elseif field.kind == "mode" then
    list = { { value = "standing", label = L.wizModeStanding }, { value = "points", label = L.wizModePoints } }
  elseif field.kind == "character" and field.allowAccount then
    list = { { value = ns.charKey(), label = L.wizCharMe }, { value = "*", label = L.wizCharAccount } }
  end
  return list
end

local function suggestionsFor(field)
  local list = {}
  local suggestions = field.suggestions
  if field.pointsMode and state.liveInfo and type(state.liveInfo.stageEnd) == "number" then
    list[#list + 1] = { value = state.liveInfo.stageEnd, label = string.format(L.wizRepStageEnd, ns.formatNumber(state.liveInfo.stageEnd)) }
  end
  for _, value in ipairs(type(suggestions) == "table" and suggestions or {}) do
    if field.kind == "money" then
      list[#list + 1] = { value = math.floor(value / 10000), label = ns.formatMoney(value) }
    else
      list[#list + 1] = { value = value, label = ns.formatNumber(value) }
    end
  end
  return list
end

local function newSlot(index)
  local slot = { index = index }
  slot.frame = CreateFrame("Frame", nil, ui.content)
  slot.frame:SetSize(CONTENT_W, 80)
  slot.label = makeText(slot.frame, "label")
  slot.label:SetPoint("TOPLEFT", slot.frame, "TOPLEFT", 0, 0)
  slot.label:SetWidth(CONTENT_W)
  slot.select = newButton(slot.frame, 320, 22, function()
    if slot.field then
      openPicker(slot.field)
    end
  end)
  slot.select:SetPoint("TOPLEFT", slot.frame, "TOPLEFT", 0, -18)
  slot.select:RegisterForDrag("LeftButton")
  pcall(slot.select.RegisterForClicks, slot.select, "LeftButtonUp")
  slot.select:SetScript("OnReceiveDrag", function()
    ns.safe("wizard:drop", function()
      if slot.field then
        handleDrop(slot.field)
      end
    end)
  end)
  slot.edit = newEdit(slot.frame, 200, 9, function(text, byUser)
    local field = slot.field
    if not field or slot.syncing then
      return
    end
    local key = field.key
    if field.kind == "number" or field.kind == "level" or field.kind == "money" then
      -- Gold: Komma und Punkt bleiben stehen (sonst würde aus "2,5" still 25); die Prüfung weist sie mit einem Satz ab
      local clean = string.gsub(text, field.kind == "money" and "[^%d%.,]" or "[^%d]", "")
      if clean ~= text then
        slot.syncing = true
        slot.edit:SetText(clean)
        slot.syncing = false
      end
      state.vals[key] = clean
      if byUser and field.kind == "money" and string.find(clean, "[%.,]") then
        state.errors[key] = "goalErrGoldWhole"
        slot.error:SetText(L.goalErrGoldWhole)
        return
      end
    else
      state.vals[key] = text
    end
    if byUser then
      clearError(key)
      slot.error:SetText("")
      if field.kind == "spell" then
        Wizard.updateLive()
        ui.live:SetText(state.live or "")
        Wizard.syncLive()
      end
    end
  end)
  slot.edit:SetPoint("TOPLEFT", slot.frame, "TOPLEFT", 4, -18)
  ui.editBoxes[#ui.editBoxes + 1] = slot.edit
  slot.choices = {}
  for number = 1, 5 do
    local button
    button = newButton(slot.frame, 104, 22, function()
      local choice = button.choice
      if not choice or not slot.field or inCombat() then
        return
      end
      local field = slot.field
      state.vals[field.key] = choice.value
      state.names[field.key] = choice.label
      clearError(field.key)
      -- Eine neue Einheit, ein neuer Modus: andere Grenzen, andere Vorschläge
      loadFields()
      syncValues()
      Wizard.updateLive()
      render()
    end)
    button:SetPoint("TOPLEFT", slot.frame, "TOPLEFT", (number - 1) * 108, -18)
    slot.choices[number] = button
  end
  slot.sugg = {}
  for number = 1, 4 do
    local button
    button = newButton(slot.frame, 150, 20, function()
      local suggestion = button.suggestion
      if suggestion and slot.field and not inCombat() then
        state.vals[slot.field.key] = tostring(suggestion.value)
        clearError(slot.field.key)
        render()
      end
    end, "small")
    button:SetPoint("TOPLEFT", slot.frame, "TOPLEFT", (number - 1) * 154, -44)
    attachTip(button, function()
      return L.wizTipSuggestion
    end)
    slot.sugg[number] = button
  end
  slot.hint = makeText(slot.frame, "note")
  slot.hint:SetPoint("TOPLEFT", slot.frame, "TOPLEFT", 0, -44)
  slot.hint:SetWidth(CONTENT_W)
  Theme.textColor(slot.hint, "muted")
  slot.error = makeText(slot.frame, "line")
  slot.error:SetPoint("TOPLEFT", slot.frame, "TOPLEFT", 0, -66)
  slot.error:SetWidth(CONTENT_W)
  Theme.textColor(slot.error, "error")
  pcall(slot.error.SetWordWrap, slot.error, true)
  slot.frame:Hide()
  return slot
end

-- Richtet einen Platz für ein Feld ein. Liefert seine Höhe.
local function configureSlot(slot, field)
  slot.field = field
  local kind, key = field.kind, field.key
  slot.label:SetText(L[labelKey(field)])
  slot.select:Hide()
  slot.edit:Hide()
  slot.hint:SetText("")
  slot.error:SetText(state.errors[key] and Goals.errorText(state.errors[key], field.min, kind == "money") or "")
  for _, button in ipairs(slot.choices) do
    button:Hide()
  end
  for _, button in ipairs(slot.sugg) do
    button:Hide()
  end
  local height = 18 + 24 -- Beschriftung und Feld
  local choices = choicesFor(field)
  if kind == "standing" or kind == "unit" or kind == "mode" or (kind == "character" and field.allowAccount) then
    for number, choice in ipairs(choices) do
      local button = slot.choices[number]
      if button then
        button.choice = choice
        setButtonText(button, choice.label)
        markSelected(button, state.vals[key] == choice.value)
        setEnabled(button, not inCombat())
        local wide = (kind == "character") and 220 or ((kind == "mode" and state.id == "goldfarm") and 228 or 104)
        button:SetWidth(wide)
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", slot.frame, "TOPLEFT", (number - 1) * (wide + 4), -18)
        button:Show()
      end
    end
    if kind == "mode" then
      if state.id == "goldfarm" then
        slot.hint:SetText(state.vals[key] == "loot" and L.wizModeLootWhy or L.wizModeCoinsWhy)
      else
        slot.hint:SetText(state.vals[key] == "points" and L.wizModePointsWhy or L.wizModeStandingWhy)
      end
      height = height + 18
    end
  elseif kind == "faction" or kind == "profession" or kind == "quest" or kind == "chain" or kind == "raid" or kind == "character" or kind == "item" or kind == "social" then
    if kind == "character" and not field.values then
      slot.field = nil -- eine feste Wahl (nur dieser Charakter): nichts anzuzeigen
      return 0
    end
    slot.select:Show()
    local name = state.names[key]
    setButtonText(slot.select, name or L.wizChoose) -- gewählter Name aus dem Spiel: Nutzerinhalt
    if kind == "item" then
      slot.hint:SetText(L.wizTipItem)
      height = height + 18
    elseif (field.values == nil or #field.values == 0) and kind ~= "item" then
      slot.hint:SetText(kind == "quest" and L.wizNoQuests or L.wizPickNone)
      height = height + 18
    end
  elseif kind == "spell" then
    Compat.callMethod(slot.edit, "SetMaxLetters", 255) -- ein Zauberbuch-Link ist länger als eine Zahl
    slot.edit:SetWidth(CONTENT_W - 8)
    slot.edit:Show()
    slot.syncing = true
    slot.edit:SetText(state.vals[key] or "")
    slot.syncing = false
    slot.hint:SetText(L.wizTipSpell)
    height = height + 18
  elseif kind == "text" then
    Compat.callMethod(slot.edit, "SetMaxLetters", 400) -- 120 sichtbare Zeichen, Links brauchen mehr
    slot.edit:SetWidth(CONTENT_W - 8)
    slot.edit:Show()
    slot.syncing = true
    slot.edit:SetText(state.vals[key] or "")
    slot.syncing = false
    slot.hint:SetText(L.wizTipText)
    height = height + 18
  else
    -- Zahl: Eingabefeld und Vorschläge
    Compat.callMethod(slot.edit, "SetMaxLetters", 9)
    slot.edit:SetWidth(160)
    slot.edit:Show()
    slot.syncing = true
    slot.edit:SetText(state.vals[key] or "")
    slot.syncing = false
    local list = suggestionsFor(field)
    for number, suggestion in ipairs(list) do
      local button = slot.sugg[number]
      if button then
        button.suggestion = suggestion
        setButtonText(button, suggestion.label)
        setEnabled(button, not inCombat())
        button:Show()
      end
    end
    if #list > 0 then
      height = height + 26
    end
  end
  -- Der Fehlersatz steht gleich unter dem Feld (nicht an einer festen Stelle)
  slot.error:ClearAllPoints()
  slot.error:SetPoint("TOPLEFT", slot.frame, "TOPLEFT", 0, -height)
  return height + 22
end

---------------------------------------------------------------------------
-- Seite "Fertige Ziele" (0.12.0): Ziele der Zielbibliothek (Data/Library.lua) aussuchen und mit zwei Klicks anlegen.
-- Links die Gruppen (mit Zahl), oben das Suchfeld, in der Mitte die Liste (8 Zeilen, blättern), rechts die Vorschau mit dem Knopf
-- "Zu meinen Zielen hinzufügen". Gelesen wird nur außerhalb des Kampfes; im Kampf zeigt die Seite den letzten Stand und alle Knöpfe sind aus.
---------------------------------------------------------------------------

local STEP_DONE_ICON = "Interface\\RAIDFRAME\\ReadyCheck-Ready" -- wie in Hub.lua (Annahme, im Spiel prüfen: diese Texturen gibt es)
local STEP_OPEN_ICON = "Interface\\RAIDFRAME\\ReadyCheck-NotReady"

-- Stand der Seite. all: die Einträge für den Charakter, states: Stand je Eintrag (open, added, done), sel: gewählter Eintrag,
-- msg/err: Rückmeldung zum letzten Hinzufügen (für den Eintrag msgKey)
local lib = { cat = "all", search = "", page = 1, sel = nil, all = {}, states = {}, msg = nil, err = nil, msgKey = nil, fit = false }
state.lib = lib

local function libTrim(text)
  return (string.match(text or "", "^%s*(.-)%s*$"))
end

-- Kleinbuchstaben auch für deutsche Umlaute (string.lower kennt nur ASCII)
local function libLower(text)
  text = string.lower(text or "")
  text = string.gsub(text, "Ä", "ä")
  text = string.gsub(text, "Ö", "ö")
  text = string.gsub(text, "Ü", "ü")
  return text
end

-- Die Gruppen links: zuerst "Alle", dann die Kategorien des Katalogs
local function libGroups()
  local out = { { key = "all", title = "wizLibAll", why = "wizLibAllWhy" } }
  for _, category in ipairs(ns.Library.categories) do
    out[#out + 1] = category
  end
  return out
end

-- 0.15.0: Der Filter "Nur Passendes": ohne Ziele, die du schon hast oder erreicht hast, ohne Ziele für höhere Stufen und ohne das, was gerade nicht
-- geht. Seite und Klasse filtert der Katalog ohnehin immer. Im Kampf gilt der letzte Stand (es wird nichts gelesen).
local function libFitsNow(entry)
  local state_ = lib.states[entry.key]
  return not entry.tooEarly and not entry.unavailable and state_ ~= "added" and state_ ~= "done"
end

-- Die Einträge, die zählen: alle, oder mit dem Filter nur die passenden
local function libPool()
  if not lib.fit then
    return lib.all
  end
  local out = {}
  for _, entry in ipairs(lib.all) do
    if libFitsNow(entry) then
      out[#out + 1] = entry
    end
  end
  return out
end

local function libVisible()
  local needle = libLower(libTrim(lib.search))
  local out = {}
  for _, entry in ipairs(libPool()) do
    if needle ~= "" then
      local hay = libLower(ns.Library.titleOf(entry) .. " " .. ns.Library.whyOf(entry))
      if string.find(hay, needle, 1, true) then
        out[#out + 1] = entry
      end
    elseif lib.cat == "all" or entry.cat == lib.cat then
      out[#out + 1] = entry
    end
  end
  return out
end

-- Hängt einen Text unter einen anderen (die Vorschau wächst von oben nach unten, auch wenn Texte umbrechen)
local function stackBelow(fs, prev, gap)
  fs:ClearAllPoints()
  fs:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -gap)
end

-- Fensterbreite: auf dieser Seite breiter, sonst wie vorher. Das Fenster wächst um seine Mitte (gleich viel nach links und rechts) und
-- bleibt im Bild (SetClampedToScreen ist beim Bau gesetzt); beim Verlassen der Seite kommen alte Breite und Position zurück.
-- Bleibt der Bildschirm zu klein, wird das Fenster verkleinert (eigene Rechnung: Hub.fitToScreen misst am Hauptfenster, nicht an diesem).
local function applyLayout(isLib)
  if not ui.frame or ui.layoutLib == isLib then
    return
  end
  ui.layoutLib = isLib
  local contentW = isLib and (LIB_W - (WIN_W - CONTENT_W)) or CONTENT_W
  local centerX, centerY
  if isLib then
    -- Position merken (zum Zurückstellen) und die Mitte lesen (das Fenster steht jetzt noch in Maßstab 1)
    local okPoint, point, rel, relPoint, x, y = pcall(ui.frame.GetPoint, ui.frame, 1)
    ui.savedAnchor = (okPoint and point) and { point, rel, relPoint, x, y } or nil
    local okCenter, cx, cy = pcall(ui.frame.GetCenter, ui.frame)
    if okCenter and type(cx) == "number" and type(cy) == "number" and cx == cx and cy == cy then
      centerX, centerY = cx, cy
    end
  end
  ui.frame:SetWidth(isLib and LIB_W or WIN_W)
  ui.heading:SetWidth(contentW)
  ui.explain:SetWidth(contentW)
  ui.status:SetWidth(contentW)
  ui.notice:SetWidth(contentW)
  if ui.divider then
    ui.divider:SetWidth(contentW)
  end
  if isLib then
    local scale = 1
    pcall(function()
      local screenW, screenH = UIParent:GetWidth(), UIParent:GetHeight()
      if type(screenW) == "number" and screenW > 0 then
        scale = math.min(1, (screenW - 32) / LIB_W)
        if type(screenH) == "number" and screenH > 0 then
          scale = math.min(scale, (screenH - 32) / WIN_H)
        end
      end
    end)
    scale = (type(scale) == "number" and scale > 0.3) and scale or 1
    Compat.callMethod(ui.frame, "SetScale", scale)
    ui.scaled = true
    if centerX then
      -- Die Mitte bleibt, wo sie war: die Verschiebung in Einheiten des neuen Maßstabs
      pcall(function()
        ui.frame:ClearAllPoints()
        ui.frame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", centerX / scale, centerY / scale)
      end)
    end
  else
    if ui.scaled then
      Compat.callMethod(ui.frame, "SetScale", 1)
      ui.scaled = false
    end
    local saved = ui.savedAnchor
    ui.savedAnchor = nil
    if saved then
      pcall(function()
        ui.frame:ClearAllPoints()
        ui.frame:SetPoint(saved[1], saved[2] or UIParent, saved[3] or saved[1], saved[4] or 0, saved[5] or 0)
      end)
    end
  end
end

local function libAdd()
  if inCombat() then
    state.status = "goalErrCombat"
    render()
    return
  end
  local key = lib.sel
  if not key or lib.states[key] ~= "open" then
    return
  end
  local goal, err = ns.Library.add(key)
  lib.msgKey = key
  if goal then
    lib.msg, lib.err = true, nil
    Hub.refreshGoals()
  else
    lib.msg, lib.err = nil, err or "goalErrKind"
  end
  render()
end

-- Höhe eines Textes in der Vorschau (die Texte brechen um): gelesen, sonst eine Zeile
local function previewHeight(fs)
  local okH, height = pcall(fs.GetStringHeight, fs)
  if okH and type(height) == "number" and height == height and height > 0 then
    return math.ceil(height)
  end
  return 14
end

-- Der Eintrag mit diesem Schlüssel aus der Liste für den Charakter (mit unavailable), oder nil
local function libEntryOf(key)
  for _, entry in ipairs(lib.all) do
    if entry.key == key then
      return entry
    end
  end
  return nil
end

local PV_HEIGHT = WIN_H - 190
local PV_AVAILABLE = PV_HEIGHT - 96 -- darunter stehen "noch nicht geprüft" (bis 2 Zeilen ab Unterkante 66), die Rückmeldung und der Knopf
local PV_GAP = 4 -- Abstand zwischen zwei Schritten
local PV_MORE_COST = 22 -- Platz der Zeile "… und N weitere Schritte"

local function libRenderPreview(p, ctx, combat)
  local pv = p.preview
  local Library = ns.Library
  local preview, errKey
  if lib.sel and not combat then
    preview, errKey = Library.preview(lib.sel, ctx)
  end
  if combat then
    pv.pick:SetText("") -- im Kampf sagt es schon die Zeile unten im Fenster (nur eine Meldung)
  elseif not lib.sel then
    pv.pick:SetText(L.wizLibPickOne)
  elseif not preview then
    pv.pick:SetText(Goals.errorText(errKey or "goalErrParam"))
  else
    pv.pick:SetText("")
  end
  local showing = preview ~= nil
  for _, part in ipairs({ pv.title, pv.why, pv.note, pv.head, pv.kind, pv.explain, pv.more }) do
    part:SetShown(false)
  end
  pv.moreHit:Hide()
  pv.moreSteps = nil
  for _, row in ipairs(pv.steps) do
    row.title:Hide()
    row.sub:Hide()
    row.hit:Hide()
    row.step = nil
  end
  local state_ = showing and lib.states[lib.sel] or nil
  local entryNow = showing and libEntryOf(lib.sel) or nil
  local notNow = (state_ == "open" and entryNow and entryNow.unavailable) or nil -- Grund-Schlüssel, warum es gerade nicht geht
  local reason, role = "", "muted"
  if showing then
    pv.title:SetText(preview.title or "")
    pv.title:Show()
    pv.why:SetText(preview.why or "")
    stackBelow(pv.why, pv.title, 4)
    pv.why:Show()
    local last = pv.why
    -- Die Höhen laufen mit: nichts überlappt, und was nicht mehr passt, wird zu "… und N weitere Schritte"
    local used = previewHeight(pv.title) + 4 + previewHeight(pv.why)
    if preview.tooEarly and preview.minLevel then
      pv.note:SetText(string.format(L.wizLibTooEarlyNote, preview.minLevel))
      stackBelow(pv.note, last, 4)
      pv.note:Show()
      last = pv.note
      used = used + 4 + previewHeight(pv.note)
    end
    if preview.kind == "steps" then
      pv.head:SetText(string.format(L.guideSummary, preview.done or 0, preview.total or 0))
      stackBelow(pv.head, last, 8)
      pv.head:Show()
      last = pv.head
      used = used + 8 + previewHeight(pv.head)
      local all = preview.steps or {}
      local total = #all
      -- erst Texte setzen und messen, dann entscheiden, wie viele Schritte passen
      local costs = {}
      for index = 1, math.min(total, LIB_MAX_STEPS) do
        local step = all[index]
        local row = pv.steps[index]
        row.title:SetText(string.format("|T%s:14|t %s", step.done and STEP_DONE_ICON or STEP_OPEN_ICON, step.title or ""))
        Theme.textColor(row.title, (step.done or step.blocked) and "dim" or "body2")
        local parts = {}
        if step.blocked then
          parts[#parts + 1] = step.blocked
        end
        if step.manual then
          parts[#parts + 1] = L.wizLibManual
        end
        if step.hint then
          parts[#parts + 1] = step.hint
        end
        row.sub:SetText(table.concat(parts, " · "))
        row.hasSub = #parts > 0
        costs[index] = PV_GAP + previewHeight(row.title) + (row.hasSub and (1 + previewHeight(row.sub)) or 0)
      end
      local shown, sum = 0, used
      for index = 1, total do
        local cost = costs[index]
        if not cost then
          break
        end
        local reserve = (index < total) and PV_MORE_COST or 0
        if sum + cost + reserve > PV_AVAILABLE then
          break
        end
        shown, sum = index, sum + cost
      end
      for index = 1, shown do
        local step = all[index]
        local row = pv.steps[index]
        row.step = step
        stackBelow(row.title, last, PV_GAP)
        row.title:Show()
        last = row.title
        if row.hasSub then
          stackBelow(row.sub, row.title, 1)
          row.sub:Show()
          last = row.sub
        end
        row.hit:ClearAllPoints()
        row.hit:SetPoint("TOPLEFT", row.title, "TOPLEFT", 0, 0)
        row.hit:SetPoint("BOTTOMRIGHT", last, "BOTTOMRIGHT", 0, 0)
        row.hit:Show()
      end
      if shown < total then
        -- Die letzten Schritte passen nicht mehr: eine Zeile nennt, wie viele, und der Tooltip zählt sie auf
        pv.moreSteps = {}
        for index = shown + 1, total do
          pv.moreSteps[#pv.moreSteps + 1] = all[index]
        end
        pv.more:SetText(string.format(L.wizLibMoreSteps, total - shown))
        stackBelow(pv.more, last, 6)
        pv.more:Show()
        pv.moreHit:ClearAllPoints()
        pv.moreHit:SetPoint("TOPLEFT", pv.more, "TOPLEFT", 0, 0)
        pv.moreHit:SetPoint("BOTTOMRIGHT", pv.more, "BOTTOMRIGHT", 0, 0)
        pv.moreHit:Show()
      end
    else
      if preview.measure then
        pv.kind:SetText(string.format(L.wizLibKindLine, preview.measure))
        stackBelow(pv.kind, last, 8)
        pv.kind:Show()
        last = pv.kind
      end
      if preview.explain then
        pv.explain:SetText(preview.explain)
        stackBelow(pv.explain, last, 4)
        pv.explain:Show()
      end
    end
    if lib.err and lib.msgKey == lib.sel then
      reason, role = Goals.errorText(lib.err), "error"
    elseif state_ == "added" then
      if lib.msg and lib.msgKey == lib.sel then
        reason, role = L.wizLibAddedMsg, "hint"
      else
        reason = L.wizLibAddedWhy
      end
    elseif state_ == "done" then
      reason = L.wizLibDoneWhy
    elseif notNow then
      reason, role = Goals.errorText(notNow), "hint" -- der Grund als Satz: warum das Ziel gerade nicht geht
    end
  end
  pv.unverified:SetText((showing and preview.verified == false) and L.guideUnverified or "")
  pv.reason:SetText(reason)
  Theme.textColor(pv.reason, role)
  setButtonText(pv.add, L.wizLibAdd)
  setEnabled(pv.add, showing and not combat and state_ == "open" and not notNow)
end

libRender = function()
  local p = ui.lib
  if not p then
    return
  end
  local Library = ns.Library
  local combat = inCombat()
  local ctx
  if not combat then
    ctx = Goals.buildContext()
    lib.all = Library.entriesFor(ctx)
  end
  local searching = libTrim(lib.search) ~= ""
  -- Mit dem Filter "Nur Passendes" braucht jeder Eintrag seinen Stand (nicht im Kampf)
  if lib.fit and not combat then
    for _, entry in ipairs(lib.all) do
      lib.states[entry.key] = Library.state(entry.key, ctx)
    end
  end
  -- Gruppen mit Zahl
  local pool = libPool()
  local counts = { all = #pool }
  for _, entry in ipairs(pool) do
    counts[entry.cat] = (counts[entry.cat] or 0) + 1
  end
  local whyText = L.wizLibSearchWhy
  for index, group in ipairs(libGroups()) do
    local button = p.cats[index]
    button.group = group.key
    setButtonText(button, string.format(L.wizLibCatLine, L[group.title], counts[group.key] or 0))
    markSelected(button, (not searching) and lib.cat == group.key)
    setEnabled(button, not combat)
    if not searching and lib.cat == group.key then
      whyText = L[group.why]
    end
  end
  p.catWhy:SetText(whyText)
  -- Liste
  local list = libVisible()
  local selFound = false
  for _, entry in ipairs(list) do
    if entry.key == lib.sel then
      selFound = true
    end
  end
  if not selFound then
    lib.sel = nil
  end
  local pages = math.max(1, math.ceil(#list / LIB_ROWS))
  lib.page = math.max(1, math.min(lib.page, pages))
  for index = 1, LIB_ROWS do
    local row = p.rows[index]
    local entry = list[(lib.page - 1) * LIB_ROWS + index]
    row.entry = entry
    if entry then
      if not combat then
        lib.states[entry.key] = Library.state(entry.key, ctx)
      end
      local stateOf = lib.states[entry.key]
      local stateText = ""
      if stateOf == "added" then
        stateText = L.wizLibAdded
      elseif stateOf == "done" then
        stateText = L.wizLibDone
      elseif entry.unavailable == "libNotYet" then
        stateText = L.libNotYet -- 0.15.0: der Grund steht gleich da, nicht nur "geht gerade nicht"
      elseif entry.unavailable then
        stateText = L.wizLibNotNow
      elseif entry.tooEarly and entry.minLevel then
        stateText = string.format(L.wizLibTooEarly, entry.minLevel)
      end
      local stateW = (entry.unavailable == "libNotYet" and stateOf ~= "added" and stateOf ~= "done") and 196 or 120
      row.state:SetWidth(stateW)
      row.title:SetText(Library.titleOf(entry))
      -- Steht rechts nichts, nutzt der Titel die ganze Zeile; "ab Stufe N" ist nur ein Hinweis rechts (der Titel bleibt normal)
      row.title:SetWidth(stateText == "" and (LIB_MID_W - 16) or (LIB_MID_W - 16 - stateW - 4))
      Theme.textColor(row.title, (stateOf == "done" or (entry.unavailable and stateOf == "open")) and "dim" or "body2")
      row.state:SetText(stateText)
      markSelected(row, entry.key == lib.sel)
      setEnabled(row, not combat)
      row:Show()
    else
      row:Hide()
    end
  end
  if lib.sel and not combat then
    lib.states[lib.sel] = Library.state(lib.sel, ctx)
  end
  if ctx then
    lib.noProfession = type(ctx.me) == "table" and type(ctx.me.professions) == "table" and #ctx.me.professions == 0
  end
  local emptyText = L.wizLibEmptyCat
  if lib.cat == "professions" and lib.noProfession then
    emptyText = L.wizLibEmptyProf -- ohne Beruf gibt es hier nichts: sag, was zu tun ist
  end
  if lib.fit and #list == 0 and not searching and not (lib.cat == "professions" and lib.noProfession) then
    emptyText = L.wizLibEmptyFit -- der Filter lässt hier nichts übrig: sag, wie man wieder alles sieht
  end
  p.empty:SetText(#list == 0 and (searching and L.wizLibEmptySearch or emptyText) or "")
  setButtonText(p.fit, L.wizLibFit)
  markSelected(p.fit, lib.fit)
  setEnabled(p.fit, not combat)
  p.pageText:SetText(pages > 1 and string.format(L.wizPickPage, lib.page, pages) or "")
  p.prev:SetShown(lib.page > 1)
  p.next:SetShown(lib.page < pages)
  setButtonText(p.prev, L.glyphPrev)
  setButtonText(p.next, L.glyphNext)
  p.searchHint:SetText(L.wizLibSearch)
  p.searchHint:SetShown((lib.search or "") == "")
  libRenderPreview(p, ctx, combat)
end

-- Öffnet die Seite (der Ablauf ist schon offen): Suche leer, "Alle", nichts gewählt
local function goLibrary()
  lib.cat, lib.search, lib.page, lib.sel = "all", "", 1, nil
  lib.msg, lib.err, lib.msgKey, lib.states = nil, nil, nil, {}
  if ui.lib then
    lib.settingText = true
    ui.lib.search:SetText("")
    lib.settingText = false
  end
  goStep("library")
end

local function buildLibrary(frame)
  local cw = LIB_W - (WIN_W - CONTENT_W)
  local rightW = cw - LIB_RIGHT_X
  local holder = CreateFrame("Frame", nil, frame)
  holder:SetSize(cw, WIN_H - 190)
  holder:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -100)
  local p = { frame = holder, cats = {}, rows = {} }
  -- links: Gruppen
  local groups = libGroups()
  for index = 1, #groups do
    local button = newButton(holder, LIB_LEFT_W, 22, function(self)
      if inCombat() then
        return
      end
      lib.cat, lib.search, lib.page = self.group or "all", "", 1
      lib.msg, lib.err = nil, nil
      lib.settingText = true
      p.search:SetText("")
      lib.settingText = false
      render()
    end)
    button:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, -(index - 1) * 24)
    p.cats[index] = button
  end
  p.catWhy = makeText(holder, "note")
  p.catWhy:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, -(#groups * 24 + 8))
  p.catWhy:SetWidth(LIB_LEFT_W)
  p.catWhy:SetHeight(110)
  pcall(p.catWhy.SetWordWrap, p.catWhy, true)
  pcall(p.catWhy.SetMaxLines, p.catWhy, 8)
  Theme.textColor(p.catWhy, "muted")
  -- Mitte: Suche, Liste, Blättern
  p.search = newEdit(holder, LIB_MID_W - 8 - 112, 60, function(text)
    if lib.settingText then
      return
    end
    lib.search, lib.page = text, 1
    lib.msg, lib.err = nil, nil
    render()
  end)
  p.search:SetPoint("TOPLEFT", holder, "TOPLEFT", LIB_MID_X + 4, 0)
  ui.editBoxes[#ui.editBoxes + 1] = p.search
  -- 0.15.0: der Filter "Nur Passendes" (Stufe, schon vorhanden, geht gerade nicht) rechts neben dem Suchfeld
  p.fit = newButton(holder, 106, 22, function()
    if inCombat() then
      return
    end
    lib.fit, lib.page = not lib.fit, 1
    lib.msg, lib.err = nil, nil
    render()
  end)
  p.fit:SetPoint("TOPRIGHT", holder, "TOPLEFT", LIB_MID_X + LIB_MID_W, 0)
  attachTip(p.fit, function()
    return L.wizLibFitWhy
  end)
  p.searchHint = makeText(p.search, "note") -- der Platzhalter: steht im leeren Suchfeld
  p.searchHint:SetPoint("LEFT", p.search, "LEFT", 8, 0)
  Theme.textColor(p.searchHint, "dim")
  for index = 1, LIB_ROWS do
    local row = newButton(holder, LIB_MID_W, 26, function(self)
      if inCombat() or not self.entry then
        return
      end
      lib.sel = self.entry.key
      lib.msg, lib.err = nil, nil
      render()
    end)
    row:SetPoint("TOPLEFT", holder, "TOPLEFT", LIB_MID_X, -30 - (index - 1) * 28)
    row.title = makeText(row, "rowTitle")
    row.title:SetPoint("LEFT", row, "LEFT", 8, 0)
    row.title:SetWidth(LIB_MID_W - 16 - 124)
    row.title:SetHeight(16)
    pcall(row.title.SetWordWrap, row.title, false)
    pcall(row.title.SetMaxLines, row.title, 1)
    row.state = makeText(row, "note")
    row.state:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    row.state:SetWidth(120)
    row.state:SetJustifyH("RIGHT")
    pcall(row.state.SetWordWrap, row.state, false)
    pcall(row.state.SetMaxLines, row.state, 1)
    Theme.textColor(row.state, "dim")
    attachTip(row, function()
      local entry = row.entry
      if not entry then
        return nil
      end
      local lines = { ns.Library.titleOf(entry), ns.Library.whyOf(entry) }
      local stateOf = lib.states[entry.key]
      if stateOf == "added" then
        lines[#lines + 1] = L.wizLibAdded
      elseif stateOf == "done" then
        lines[#lines + 1] = L.wizLibDone
      elseif entry.unavailable then
        lines[#lines + 1] = L.wizLibNotNow
        lines[#lines + 1] = Goals.errorText(entry.unavailable)
      elseif entry.tooEarly and entry.minLevel then
        lines[#lines + 1] = string.format(L.wizLibTooEarly, entry.minLevel)
      end
      return lines
    end)
    row:Hide()
    p.rows[index] = row
  end
  p.empty = makeText(holder, "rowTitle")
  p.empty:SetPoint("TOPLEFT", holder, "TOPLEFT", LIB_MID_X + 4, -36)
  p.empty:SetWidth(LIB_MID_W - 8)
  pcall(p.empty.SetWordWrap, p.empty, true)
  Theme.textColor(p.empty, "hint")
  local pagerY = -(30 + LIB_ROWS * 28 + 6)
  p.prev = newButton(holder, 110, 22, function()
    lib.page = lib.page - 1
    render()
  end)
  p.prev:SetPoint("TOPLEFT", holder, "TOPLEFT", LIB_MID_X, pagerY)
  p.next = newButton(holder, 110, 22, function()
    lib.page = lib.page + 1
    render()
  end)
  p.next:SetPoint("TOPRIGHT", holder, "TOPLEFT", LIB_MID_X + LIB_MID_W, pagerY)
  p.pageText = makeText(holder, "line")
  p.pageText:SetPoint("TOP", holder, "TOPLEFT", LIB_MID_X + LIB_MID_W / 2, pagerY - 4)
  -- rechts: Vorschau
  local pv = CreateFrame("Frame", nil, holder)
  pv:SetSize(rightW, PV_HEIGHT)
  pv:SetPoint("TOPLEFT", holder, "TOPLEFT", LIB_RIGHT_X, 0)
  p.preview = pv
  local function previewText(kind, role, lines)
    local fs = makeText(pv, kind)
    fs:SetWidth(rightW)
    pcall(fs.SetWordWrap, fs, true)
    if lines then
      pcall(fs.SetMaxLines, fs, lines)
    end
    if role then
      Theme.textColor(fs, role)
    end
    return fs
  end
  pv.pick = previewText("rowTitle", "hint")
  pv.pick:SetPoint("TOPLEFT", pv, "TOPLEFT", 0, -4)
  pv.title = previewText("bodyStrong", nil, 2)
  pv.title:SetPoint("TOPLEFT", pv, "TOPLEFT", 0, 0)
  pv.why = previewText("note", "muted", 5)
  pv.note = previewText("note", "hint", 3)
  pv.head = previewText("label")
  pv.kind = previewText("rowTitle")
  pv.explain = previewText("note", "muted", 6)
  pv.steps = {}
  for index = 1, LIB_MAX_STEPS do
    local row = {}
    row.title = previewText("rowTitle", "body2", 3)
    row.sub = previewText("note", "muted", 4)
    row.hit = CreateFrame("Frame", nil, pv)
    row.hit:EnableMouse(true)
    attachTip(row.hit, function()
      local step = row.step
      if not step then
        return nil
      end
      local lines = { step.title or "" }
      if step.blocked then
        lines[#lines + 1] = step.blocked
      end
      if step.manual then
        lines[#lines + 1] = L.wizLibManual
      end
      if step.hint then
        lines[#lines + 1] = step.hint
      end
      if step.detail then
        lines[#lines + 1] = step.detail
      end
      return lines
    end)
    row.hit:Hide()
    pv.steps[index] = row
  end
  pv.more = previewText("note", "muted", 1) -- "… und N weitere Schritte" (der Tooltip nennt sie)
  pv.moreHit = CreateFrame("Frame", nil, pv)
  pv.moreHit:EnableMouse(true)
  attachTip(pv.moreHit, function()
    local lines = {}
    for _, step in ipairs(pv.moreSteps or {}) do
      lines[#lines + 1] = step.title or ""
    end
    return #lines > 0 and lines or nil
  end)
  pv.moreHit:Hide()
  pv.unverified = previewText("note", "muted", 2)
  pv.unverified:SetPoint("BOTTOMLEFT", pv, "BOTTOMLEFT", 0, 66)
  pv.reason = previewText("line", "muted", 2)
  pv.reason:SetPoint("BOTTOMLEFT", pv, "BOTTOMLEFT", 0, 34)
  pv.add = newButton(pv, rightW, 26, libAdd, "primary")
  pv.add:SetPoint("BOTTOMLEFT", pv, "BOTTOMLEFT", 0, 0)
  attachTip(pv.add, function()
    if not lib.sel then
      return L.wizLibPickOne
    elseif lib.states[lib.sel] == "added" then
      return L.wizLibAddedWhy
    elseif lib.states[lib.sel] == "done" then
      return L.wizLibDoneWhy
    end
    local entry = libEntryOf(lib.sel)
    if entry and entry.unavailable then
      return Goals.errorText(entry.unavailable)
    end
    return L.wizLibAddTip
  end)
  holder:Hide()
  ui.lib = p
end

---------------------------------------------------------------------------
-- Zeichnen
---------------------------------------------------------------------------

-- Der Live-Stand sitzt in einem Kasten (nur "warm"); er folgt dem Text
function Wizard.syncLive()
  if not ui.liveBox then
    return
  end
  local text = ui.live:GetText() or ""
  if text == "" or not Theme.warm() then
    ui.liveBox:Hide()
    return
  end
  local height = ui.live:GetStringHeight()
  if type(height) ~= "number" or height ~= height or height <= 0 then
    height = 14
  end
  ui.liveBox:ClearAllPoints()
  ui.liveBox:SetPoint("TOPLEFT", ui.slotsHolder, "TOPLEFT", 0, -(ui.liveY or 4))
  ui.liveBox:SetHeight(math.ceil(height) + 12)
  ui.liveBox:Show()
end

local function renderStep1()
  ui.heading:SetText(L.wizStep1)
  ui.explain:SetText(L.wizStep1Why)
  ui.libBlock:Show()
  setButtonText(ui.libOpen, L.wizLibOpen)
  ui.libOpenWhy:SetText(L.wizLibOpenWhy)
  ui.ownTitle:SetText(L.wizOwnTitle)
  setEnabled(ui.libOpen, not inCombat())
  ui.templates:Show()
  ui.tiles:Show()
  for index, entry in ipairs(CATEGORIES) do
    local tile = tiles[index]
    local info = state.avail[entry[1]]
    local ok = info and info.ok == true
    tile.cat = entry[1]
    tile.name:SetText(L[entry[2]])
    local reason = (not ok) and (info and info.reason and L[info.reason] or L.goalErrCombat) or nil
    tile.why:SetText(reason or L[entry[3]])
    Theme.textColor(tile.name, ok and "tileName" or "tileNameOff")
    Theme.textColor(tile.why, ok and "tileWhy" or "tileWhyOff")
    tile.icon:SetTexture(iconOf(entry[1], entry[4]))
    tile.icon:SetDesaturated(not ok)
    tile.reason = reason
    setEnabled(tile, ok and not inCombat())
  end
end

local function renderStep2()
  local def = Goals.defs[state.id]
  ui.heading:SetText(L.wizStep2)
  ui.explain:SetText(def and L[def.explainKey] or "")
  ui.slotsHolder:Show()
  local y = 0
  -- Art wählen, wenn die Kategorie mehrere kann
  local ids = state.avail[state.cat] and state.avail[state.cat].ids or {}
  for index, button in ipairs(ui.kinds) do
    local id = ids[index]
    if #ids > 1 and id then
      button.id = id
      setButtonText(button, L[Goals.defs[id].titleKey])
      markSelected(button, id == state.id)
      setEnabled(button, not inCombat())
      button:Show()
    else
      button:Hide()
    end
  end
  ui.kindsLabel:SetText(#ids > 1 and L.wizKindLabel or "")
  if #ids > 1 then
    y = y + 44
  end
  -- Zielart "Raid" ohne bekannten Raid: der leere Zustand sagt, warum es keine Raid-Namen zur Auswahl gibt und was zu tun ist
  local raidOffer = state.offered and state.offered.raid or {}
  if state.cat == "raid" and not (raidOffer.long or raidOffer.today) then
    ui.raidNote:ClearAllPoints()
    ui.raidNote:SetPoint("TOPLEFT", ui.content, "TOPLEFT", 0, -y)
    ui.raidNote:SetText(L.reasonOfferNoRaid)
    ui.raidNote:Show()
    y = y + 34
  end
  ui.slotsHolder:ClearAllPoints()
  ui.slotsHolder:SetPoint("TOPLEFT", ui.content, "TOPLEFT", 0, -y)
  local used = 0
  local offset = 0
  for _, field in ipairs(state.fields) do
    if used < MAX_SLOTS then
      local slot = slots[used + 1]
      local height = configureSlot(slot, field)
      if height > 0 then
        used = used + 1
        slot.frame:ClearAllPoints()
        slot.frame:SetPoint("TOPLEFT", ui.slotsHolder, "TOPLEFT", 0, -offset)
        slot.frame:Show()
        offset = offset + height
      end
    end
  end
  for index = used + 1, MAX_SLOTS do
    slots[index].frame:Hide()
    slots[index].field = nil
  end
  if used == 0 then
    ui.noFields:SetText(L.wizNoFields)
    ui.noFields:Show()
  else
    ui.noFields:Hide()
  end
  ui.liveY = offset + 4
  ui.live:ClearAllPoints()
  if Theme.warm() then
    ui.live:SetPoint("TOPLEFT", ui.liveBox, "TOPLEFT", 8, -6)
  else
    ui.live:SetPoint("TOPLEFT", ui.slotsHolder, "TOPLEFT", 0, -ui.liveY)
  end
  ui.live:SetText(state.live or "")
  Wizard.syncLive()
end

local function renderStep3()
  ui.heading:SetText(L.wizStep3)
  ui.explain:SetText(L.wizStep3Why)
  ui.step3:Show()
  local spans = offeredSpans(state.id)
  local allowed = {}
  for _, span in ipairs(spans) do
    allowed[span] = true
  end
  for _, entry in ipairs({ { "today", ui.spanToday }, { "long", ui.spanLong } }) do
    local span, parts = entry[1], entry[2]
    setButtonText(parts.button, span == "today" and L.spanToday or L.spanLong)
    parts.desc:SetText(span == "today" and L.wizSpanTodayWhy or L.wizSpanLongWhy)
    parts.button:SetShown(allowed[span] == true)
    parts.desc:SetShown(allowed[span] == true)
    markSelected(parts.button, state.span == span)
    setEnabled(parts.button, allowed[span] == true and not inCombat())
  end
  ui.sentenceLabel:SetText(L.wizSentenceLabel)
  ui.sentence:SetText(Wizard.sentence())
  ui.noteLabel:SetText(L.wizNoteLabel)
  ui.noteWhy:SetText(L.wizNoteWhy)
  ui.noteError:SetText(state.noteError and (L[state.noteError] or L.goalErrNote) or "")
  -- Schon erreicht: Das Anlegen ist gesperrt, bis ein höherer Wert oder ein anderes Ziel gewählt ist
  state.reached = reachedText()
  ui.general:SetText(state.general and (L[state.general] or L.goalErrParam) or state.reached or "")
end

render = function()
  if not ui.frame then
    return
  end
  local combat = inCombat()
  local isLib = state.step == "library"
  state.reached = nil
  applyLayout(isLib)
  ui.title:SetText(L.wizTitle)
  if isLib then
    ui.stepText:SetText("") -- die Seite gehört zu keinem der drei Schritte
    ui.steps:Hide()
  else
    ui.stepText:SetText(string.format(L.wizStepOf, state.step))
    ui.steps:SetShown(Theme.warm())
    ui.steps:SetSteps(state.step)
  end
  ui.libBlock:Hide()
  ui.lib.frame:SetShown(isLib)
  ui.templates:Hide()
  ui.tiles:Hide()
  ui.slotsHolder:Hide()
  ui.step3:Hide()
  ui.noFields:Hide()
  for _, button in ipairs(ui.kinds) do
    button:Hide()
  end
  ui.kindsLabel:SetText("")
  ui.raidNote:Hide()
  ui.live:SetText("")
  Wizard.syncLive()
  for _, slot in ipairs(slots) do
    slot.frame:Hide()
  end
  if isLib then
    ui.heading:SetText(L.wizLibTitle)
    ui.explain:SetText(L.wizLibWhy)
    libRender()
  elseif state.step == 1 then
    renderStep1()
  elseif state.step == 2 then
    renderStep2()
  else
    renderStep3()
  end
  -- Fuß: Zurück, Weiter bzw. Ziel anlegen, Abbrechen; im Kampf bleiben die Knöpfe aus
  setButtonText(ui.back, L.btnWizBack)
  setButtonText(ui.next, state.step == 3 and L.btnWizCreate or L.btnWizNext)
  setButtonText(ui.cancel, L.btnCancel)
  ui.back:SetShown(isLib or state.step > 1)
  ui.next:SetShown((not isLib) and state.step > 1)
  setEnabled(ui.back, not combat)
  setEnabled(ui.next, not combat and not state.reached)
  ui.status:SetText(combat and L.goalErrCombat or (state.status and L[state.status]) or "")
  ui.notice:SetText((state.step == 2 and state.notice) or "")
end
Wizard.render = render

---------------------------------------------------------------------------
-- Bedienung
---------------------------------------------------------------------------

local function chooseDef(id)
  state.id = id
  state.vals, state.names, state.sig, state.errors = {}, {}, {}, {}
  state.span = preferredSpan(id) or "long"
  state.live, state.liveInfo = nil, nil
  loadFields()
  syncValues()
  Wizard.updateLive()
end

local function chooseCategory(cat)
  local info = state.avail[cat]
  if inCombat() then
    state.status = "goalErrCombat"
    render()
    return
  end
  if cat == "raid" and ns.Lockouts and ns.Lockouts.probe then
    -- 0.11.1: auch ohne die Anzeige "Raid-IDs" und ohne Raid-Ziel kennt der Assistent die Raid-Namen: die Raid-IDs werden einmal gelesen
    -- (die Antwort kommt später; Wizard.onRaidNames zeigt sie dann)
    ns.safe("wizard:raidprobe", ns.Lockouts.probe)
  end
  if not info or not info.ok then
    state.status = info and info.reason or "goalErrKind"
    render()
    return
  end
  if cat == "gearset" then
    -- 0.14.0: ein Set plant man in einem eigenen Fenster (Platz für Platz), nicht in den drei Schritten
    state.status = nil
    closeWindow()
    if ns.GearPlanner then
      ns.GearPlanner.open()
    end
    return
  end
  if cat == "supply" then
    -- 0.16.1: einen Raid-Vorrat (ab 0.20.0 Sammel- und Bastelliste) plant man in einem eigenen Fenster (Ereignis, Rolle, Liste), nicht in den drei Schritten
    state.status = nil
    closeWindow()
    if ns.SupplyWindow then
      ns.SupplyWindow.open(nil, { blank = true }) -- 0.20.0: die Kachel heißt Sammel- und Bastelliste und öffnet eine freie Liste
    end
    return
  end
  state.cat = cat
  state.status = nil
  chooseDef(info.ids[1])
  goStep(2)
end

local function setSpan(span)
  if state.span == span or not (state.offered[state.id] or {})[span] then
    return
  end
  local before = {}
  for _, field in ipairs(state.fields) do
    before[field.key] = specOf(field)
  end
  state.span = span
  state.noteError, state.general = nil, nil
  loadFields()
  -- Ändern sich dadurch die Felder (zum Beispiel Stufe statt Punkte), geht es mit einem Hinweis zurück zu Schritt 2
  local changed = false
  local count = 0
  for _, field in ipairs(state.fields) do
    count = count + 1
    if before[field.key] ~= specOf(field) then
      changed = true
    end
  end
  for _ in pairs(before) do
    count = count - 1
  end
  if count ~= 0 then
    changed = true
  end
  syncValues() -- was gleich bleibt (Fraktion, Beruf), behält seinen Wert
  Wizard.updateLive()
  if changed then
    goStep(2, string.format(L.wizSpanChanged, span == "today" and L.spanToday or L.spanLong))
  else
    render()
  end
end

-- Von Schritt 2 nach 3: die Eingaben prüfen (derselbe Wortlaut wie bei Goals.create), erst dann weiter
local function next2()
  local key, err = checkFields()
  state.errors = {}
  if key then
    state.errors[key] = err
    render()
    return
  end
  Wizard.updateLive()
  goStep(3)
end

-- Fehler von Goals.create dem Feld zuordnen, zu dem sie gehören
local function showCreateError(err)
  state.errors, state.noteError, state.general = {}, nil, nil
  local numberKeys = { goalErrNumber = true, goalErrWhole = true, goalErrMin = true, goalErrMax = true, goalErrGoldWhole = true, goalErrRepStage = true }
  local textKeys = { goalErrText = true, goalErrTextLong = true, goalErrTextEmpty = true }
  local fieldKey
  if numberKeys[err] then
    fieldKey = "target"
  elseif textKeys[err] then
    fieldKey = "text"
  elseif err == "goalErrParam" or err == "goalErrNoValue" then
    fieldKey = "param"
  elseif err == "goalErrNote" or err == "goalErrNoteLong" then
    state.noteError = err
    render()
    return
  end
  local present = false
  for _, field in ipairs(state.fields) do
    if field.key == fieldKey then
      present = true
    end
  end
  if present then
    state.errors[fieldKey] = err
    goStep(2)
  else
    state.general = err
    render()
  end
end

local function create()
  if inCombat() then
    state.status = "goalErrCombat"
    render()
    return
  end
  if reachedText() then
    render() -- schon erreicht: nichts anlegen, der Satz steht schon da
    return
  end
  local goal, err = Goals.create(buildGoal())
  if not goal then
    showCreateError(err or "goalErrKind")
    return
  end
  local bar = ns.db and ns.db.settings and ns.db.settings.goals and ns.db.settings.goals.bar ~= false
  ns.print(string.format(bar and L.wizCreated or L.wizCreatedBarOff, Wizard.sentence()))
  closeWindow()
  Hub.refreshGoals()
end

local function goBack()
  if inCombat() then
    return
  end
  if state.step == 3 then
    goStep(2)
  elseif state.step == 2 or state.step == "library" then
    state.status = nil
    Wizard.refreshAvail()
    goStep(1)
  end
end

local function onNext()
  if inCombat() then
    return
  end
  if state.step == 2 then
    next2()
  elseif state.step == 3 then
    create()
  end
end

-- Vorlage "Farmabend": Gold farmen, 100 g heute
local function templateFarm()
  Wizard.refreshAvail()
  local ok, reason = Goals.offer("goldfarm", "today")
  if not ok then
    state.status = reason or "goalErrKind"
    render()
    return
  end
  state.cat = "gold"
  state.status = nil
  chooseDef("goldfarm")
  state.span = "today"
  loadFields()
  syncValues()
  state.vals.target = "100"
  Wizard.updateLive()
  goStep(2)
end

-- Vorlage "Raidvorbereitung": "Raidbereit" und die Onyxia-Kette der eigenen Fraktion, nach Rückfrage
local function doRaidTemplate()
  if inCombat() then
    ns.print(L.goalErrCombat)
    return
  end
  local rec, key = myRec()
  if not rec or not key then
    ns.print(L.reasonGoalNoData)
    return
  end
  local chain = (rec.faction == "Alliance") and "onyxia_alliance" or ((rec.faction == "Horde") and "onyxia_horde" or nil)
  if Goals.defs.raidready then
    Goals.add({ id = "raidready", char = key }) -- gibt es das Ziel schon, bleibt es, wie es ist
  end
  if chain then
    local goal, err = Goals.create({ id = "questchain", span = "long", char = key, param = chain })
    if not goal and err ~= "goalErrDuplicate" then
      ns.print(L[err] or L.goalErrParam)
      return
    end
  end
  ns.print(L.wizRaidDone)
  closeWindow()
  Hub.refreshGoals()
end

local function templateRaid()
  if inCombat() then
    state.status = "goalErrCombat"
    render()
    return
  end
  ns.GoalBar.dialog({ text = L.wizRaidConfirm, hint = L.wizRaidConfirmHint, yes = L.btnWizYes, onYes = doRaidTemplate })
end

---------------------------------------------------------------------------
-- Fenster bauen
---------------------------------------------------------------------------

local function build()
  ui.editBoxes = {}
  local frame, _, win = Theme.newWindow("GoalHubGoalWizard", UIParent, { sheet = true, head = true, title = true, close = true, alpha = 0.97, titleY = -12,
    onClose = function()
      closeWindow()
    end })
  local warm = Theme.warm()
  local book = Theme.book()
  if book then
    -- 0.10.1 nach Prüfung: derselbe Innenabstand (12) wie in allen Fenstern des Baukastens; Inhalt und Kacheln wachsen mit
    PAD = ns.Skin.METRIC.pad
    CONTENT_W = WIN_W - 2 * PAD
    TILE_W = math.floor((CONTENT_W - 10) / 2)
  end
  ui.frame = frame
  ui.win = win
  frame:SetSize(WIN_W, WIN_H)
  frame:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
  pcall(frame.SetFrameStrata, frame, "DIALOG")
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetClampedToScreen(true)
  frame:SetScript("OnDragStart", function(self)
    self:StartMoving()
  end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
  end)
  ui.title = win.title
  ui.stepText = makeText(frame, "note")
  ui.stepText:SetWidth(125)
  ui.stepText:SetJustifyH("RIGHT")
  pcall(ui.stepText.SetWordWrap, ui.stepText, false)
  if Theme.refined() then
    ui.stepText.goalhubSurface = "leather" -- steht in der Kopfleiste aus Leder, nicht auf dem Pergament darunter
    Theme.setFont(ui.stepText, "note")
    Theme.textColor(ui.stepText, "muted")
  end
  if warm then
    ui.stepText:SetPoint("RIGHT", frame, "TOPRIGHT", -40, -15)
  else
    ui.stepText:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -44, -14)
  end
  ui.close = win.close
  if not warm and ui.close then
    -- klassisch wie 0.6.0: der Schliessen-Knopf sitzt bei -8/-8
    ui.close:ClearAllPoints()
    ui.close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -8)
  end
  ui.steps = Theme.steps(frame, 3, CONTENT_W) -- Schrittanzeige (klassisch unsichtbar: dort steht "Schritt 1 von 3")
  ui.steps:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, Theme.refined() and -35 or -31) -- "Veredelt": unter der Oberkante des Pergaments
  ui.heading = makeText(frame, "heading")
  ui.heading:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -40)
  ui.heading:SetWidth(CONTENT_W)
  ui.explain = makeText(frame, "intro")
  ui.explain:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -58)
  ui.explain:SetWidth(CONTENT_W)
  ui.explain:SetHeight(34)
  pcall(ui.explain.SetWordWrap, ui.explain, true)
  pcall(ui.explain.SetMaxLines, ui.explain, 3)
  ui.content = CreateFrame("Frame", nil, frame)
  ui.content:SetSize(CONTENT_W, WIN_H - 190)
  ui.content:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -100)
  if book then
    -- Zierlinie unter Frage und Erklärung, wie unter den Überschriften der Spalten (Skin.divider, mit Rückfall auf eine feine Linie)
    ui.divider = ns.Skin.divider(frame, CONTENT_W, 8)
    ui.divider:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -92)
  end

  -- Schritt 1: ganz oben "Fertige Ziele ansehen" (0.12.0), darunter Vorlagen und Kacheln
  ui.libBlock = CreateFrame("Frame", nil, ui.content)
  ui.libBlock:SetSize(CONTENT_W, 76)
  ui.libBlock:SetPoint("TOPLEFT", ui.content, "TOPLEFT", 0, 0)
  ui.libOpen = newButton(ui.libBlock, CONTENT_W, 28, function()
    if not inCombat() then
      goLibrary()
    end
  end, "primary")
  ui.libOpen:SetPoint("TOPLEFT", ui.libBlock, "TOPLEFT", 0, 0)
  ui.libOpenWhy = makeText(ui.libBlock, "note")
  ui.libOpenWhy:SetPoint("TOPLEFT", ui.libBlock, "TOPLEFT", 2, -32)
  ui.libOpenWhy:SetWidth(CONTENT_W - 4)
  ui.libOpenWhy:SetHeight(26)
  pcall(ui.libOpenWhy.SetWordWrap, ui.libOpenWhy, true)
  pcall(ui.libOpenWhy.SetMaxLines, ui.libOpenWhy, 2)
  ui.ownTitle = makeText(ui.libBlock, "label")
  ui.ownTitle:SetPoint("TOPLEFT", ui.libBlock, "TOPLEFT", 0, -62)
  ui.ownTitle:SetWidth(CONTENT_W)
  attachTip(ui.libOpen, function()
    return L.wizLibOpenWhy
  end)
  ui.templates = CreateFrame("Frame", nil, ui.content)
  ui.templates:SetSize(CONTENT_W, 26)
  ui.templates:SetPoint("TOPLEFT", ui.content, "TOPLEFT", 0, -80)
  ui.templatesLabel = makeText(ui.templates, "line")
  ui.templatesLabel:SetPoint("LEFT", ui.templates, "LEFT", 0, 0)
  ui.templatesLabel:SetText("")
  ui.farm = newButton(ui.templates, 150, 22, templateFarm, "small")
  ui.farm:SetPoint("LEFT", ui.templates, "LEFT", 90, 0)
  ui.raid = newButton(ui.templates, 170, 22, templateRaid, "small")
  ui.raid:SetPoint("LEFT", ui.farm, "RIGHT", 6, 0)
  attachTip(ui.farm, function()
    return L.wizTplFarmWhy
  end)
  attachTip(ui.raid, function()
    return L.wizTplRaidWhy
  end)
  ui.tiles = CreateFrame("Frame", nil, ui.content)
  ui.tiles:SetSize(CONTENT_W, math.ceil(#CATEGORIES / 2) * (TILE_H + 6))
  ui.tiles:SetPoint("TOPLEFT", ui.content, "TOPLEFT", 0, -112)
  for index, entry in ipairs(CATEGORIES) do
    local tile = newButton(ui.tiles, TILE_W, TILE_H, function()
      chooseCategory(entry[1])
    end, warm and "card" or "normal")
    local column, row = (index - 1) % 2, math.floor((index - 1) / 2)
    tile:SetPoint("TOPLEFT", ui.tiles, "TOPLEFT", column * (TILE_W + 10), -row * (TILE_H + 6))
    local iconSize = book and ns.Skin.METRIC.iconCard or (warm and 26 or 32) -- Dunkel: Symbolgröße der Karten (36) wie im Hauptfenster
    tile.icon = Theme.icon(tile, iconSize)
    tile.icon:SetPoint("LEFT", tile, "LEFT", book and 8 or (warm and 10 or 8), 0)
    local textX = book and 52 or 48
    tile.name = makeText(tile, "rowTitle")
    tile.name:SetPoint("TOPLEFT", tile, "TOPLEFT", textX, -6)
    tile.name:SetWidth(TILE_W - textX - 8)
    tile.why = makeText(tile, "note")
    tile.why:SetPoint("TOPLEFT", tile, "TOPLEFT", textX, -20)
    tile.why:SetWidth(TILE_W - textX - 8)
    tile.why:SetHeight(26)
    pcall(tile.why.SetWordWrap, tile.why, true)
    pcall(tile.why.SetMaxLines, tile.why, 2)
    attachTip(tile, function()
      if tile.reason then
        return { L[entry[2]], tile.reason }
      end
      return { L[entry[2]], L[entry[3]] }
    end)
    tiles[index] = tile
  end
  ui.tileList = tiles

  -- Schritt 2: Art, Felder, Live-Stand
  ui.kindsLabel = makeText(ui.content, "label")
  ui.kindsLabel:SetPoint("TOPLEFT", ui.content, "TOPLEFT", 0, 0)
  ui.kindsLabel:SetWidth(CONTENT_W)
  ui.kinds = {}
  for index = 1, 3 do
    local button = newButton(ui.content, 150, 22, function()
      local id = ui.kinds[index].id
      if id and id ~= state.id and not inCombat() then
        chooseDef(id)
        render()
      end
    end)
    button:SetPoint("TOPLEFT", ui.content, "TOPLEFT", (index - 1) * 154, -16)
    attachTip(button, function()
      local id = ui.kinds[index].id
      return id and L[Goals.defs[id].explainKey] or nil
    end)
    button:Hide()
    ui.kinds[index] = button
  end
  -- 0.11.1: leerer Zustand der Zielart "Raid": noch kein Raid bekannt (was zu tun ist, steht im Satz)
  ui.raidNote = makeText(ui.content, "line")
  ui.raidNote:SetWidth(CONTENT_W)
  pcall(ui.raidNote.SetWordWrap, ui.raidNote, true)
  Theme.textColor(ui.raidNote, "hint")
  ui.raidNote:Hide()
  ui.slotsHolder = CreateFrame("Frame", nil, ui.content)
  ui.slotsHolder:SetSize(CONTENT_W, 10)
  ui.slotsHolder:SetPoint("TOPLEFT", ui.content, "TOPLEFT", 0, 0)
  for index = 1, MAX_SLOTS do
    slots[index] = newSlot(index)
    slots[index].frame:SetParent(ui.slotsHolder)
  end
  ui.slots = slots
  ui.noFields = makeText(ui.content, "rowTitle")
  ui.noFields:SetPoint("TOPLEFT", ui.content, "TOPLEFT", 0, -60)
  ui.noFields:SetWidth(CONTENT_W)
  -- Live-Stand: in "warm" ein Kasten (Karte) mit dem Text darin, klassisch ein blauer Satz wie in 0.6.0
  ui.liveBox = CreateFrame("Frame", nil, ui.content)
  ui.liveBox:SetSize(CONTENT_W, 30)
  ui.liveBox:SetPoint("TOPLEFT", ui.content, "TOPLEFT", 0, -240)
  Theme.card(ui.liveBox)
  ui.liveBox:Hide()
  ui.live = makeText(ui.content, "rowTitle")
  if warm then
    ui.live:SetPoint("TOPLEFT", ui.liveBox, "TOPLEFT", 8, -6)
    ui.live:SetWidth(CONTENT_W - 16)
  else
    ui.live:SetPoint("TOPLEFT", ui.content, "TOPLEFT", 0, -240)
    ui.live:SetWidth(CONTENT_W)
  end
  Compat.callMethod(ui.live, "SetFontObject", Theme.font(warm and "bodyStrong" or "rowTitle", ui.live))
  Theme.textColor(ui.live, "live")
  pcall(ui.live.SetWordWrap, ui.live, true)

  -- Schritt 3: Zeitraum, Satz, Notiz
  ui.step3 = CreateFrame("Frame", nil, ui.content)
  ui.step3:SetSize(CONTENT_W, 330)
  ui.step3:SetPoint("TOPLEFT", ui.content, "TOPLEFT", 0, 0)
  local spanW = book and math.floor((CONTENT_W - 14) / 2) or 222 -- Dunkel: die beiden Karten füllen die Breite bündig
  local function spanButton(span, x)
    local parts = {}
    parts.button = newButton(ui.step3, spanW, warm and 76 or 34, function()
      setSpan(span)
    end, warm and "card" or "normal")
    parts.button:SetPoint("TOPLEFT", ui.step3, "TOPLEFT", x, 0)
    parts.desc = makeText(ui.step3, "note")
    parts.desc:SetPoint("TOPLEFT", ui.step3, "TOPLEFT", x + (warm and 10 or 2), warm and -28 or -40)
    parts.desc:SetWidth(warm and (spanW - 20) or 218)
    parts.desc:SetHeight(48)
    pcall(parts.desc.SetWordWrap, parts.desc, true)
    pcall(parts.desc.SetMaxLines, parts.desc, 3)
    return parts
  end
  ui.spanToday = spanButton("today", 0)
  ui.spanLong = spanButton("long", book and (spanW + 14) or 236)
  ui.sentenceLabel = makeText(ui.step3, "label")
  ui.sentenceLabel:SetPoint("TOPLEFT", ui.step3, "TOPLEFT", 0, -104)
  -- Kontrollsatz: in "warm" auf einer Karte mit 3 Punkt breiter Kante links in accent
  if warm then
    ui.sentenceBox = CreateFrame("Frame", nil, ui.step3)
    ui.sentenceBox:SetSize(CONTENT_W, 50)
    ui.sentenceBox:SetPoint("TOPLEFT", ui.step3, "TOPLEFT", 0, -120)
    Theme.card(ui.sentenceBox)
    local bar = ui.sentenceBox:CreateTexture(nil, "ARTWORK")
    bar:SetPoint("TOPLEFT", ui.sentenceBox, "TOPLEFT", 0, 0)
    bar:SetPoint("BOTTOMLEFT", ui.sentenceBox, "BOTTOMLEFT", 0, 0)
    bar:SetWidth(3)
    Theme.fill(bar, "accent")
  end
  ui.sentence = makeText(ui.step3, "bodyStrong") -- enthält Namen aus dem Spiel und Text des Spielers
  ui.sentence:SetPoint("TOPLEFT", ui.step3, "TOPLEFT", warm and 12 or 0, -122)
  ui.sentence:SetWidth(warm and CONTENT_W - 20 or CONTENT_W)
  ui.sentence:SetHeight(40)
  pcall(ui.sentence.SetWordWrap, ui.sentence, true)
  pcall(ui.sentence.SetMaxLines, ui.sentence, 3)
  ui.noteLabel = makeText(ui.step3, "label")
  ui.noteLabel:SetPoint("TOPLEFT", ui.step3, "TOPLEFT", 0, -172)
  ui.noteEdit = newEdit(ui.step3, CONTENT_W - 8, 400, function(text, byUser)
    state.note = text
    if byUser then
      state.noteError = nil
      ui.noteError:SetText("")
    end
  end)
  ui.noteEdit:SetPoint("TOPLEFT", ui.step3, "TOPLEFT", 4, -190)
  ui.editBoxes[#ui.editBoxes + 1] = ui.noteEdit
  ui.noteWhy = makeText(ui.step3, "note")
  ui.noteWhy:SetPoint("TOPLEFT", ui.step3, "TOPLEFT", 0, -216)
  ui.noteWhy:SetWidth(CONTENT_W)
  Theme.textColor(ui.noteWhy, "muted")
  ui.noteError = makeText(ui.step3, "line")
  ui.noteError:SetPoint("TOPLEFT", ui.step3, "TOPLEFT", 0, -234)
  ui.noteError:SetWidth(CONTENT_W)
  Theme.textColor(ui.noteError, "error")
  ui.general = makeText(ui.step3, "status")
  ui.general:SetPoint("TOPLEFT", ui.step3, "TOPLEFT", 0, -256)
  ui.general:SetWidth(CONTENT_W)
  Theme.textColor(ui.general, "error")
  pcall(ui.general.SetWordWrap, ui.general, true)
  ui.step3:Hide()

  -- Fuß
  ui.status = makeText(frame, "status")
  ui.status:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 46)
  ui.status:SetWidth(CONTENT_W)
  Theme.textColor(ui.status, "error")
  ui.notice = makeText(frame, "line")
  ui.notice:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 74)
  ui.notice:SetWidth(CONTENT_W)
  Theme.textColor(ui.notice, "hint")
  pcall(ui.notice.SetWordWrap, ui.notice, true)
  -- Fuß: "warm" Abbrechen links, Zurück und der Hauptknopf rechts; klassisch wie in 0.6.0
  ui.back = newButton(frame, 110, 24, goBack)
  ui.next = newButton(frame, 150, 24, onNext, "primary")
  ui.cancel = newButton(frame, 110, 24, closeWindow)
  if warm then
    ui.cancel:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 14)
    ui.next:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 14)
    ui.back:SetPoint("RIGHT", ui.next, "LEFT", -6, 0)
  else
    ui.back:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 14)
    ui.next:SetPoint("BOTTOM", frame, "BOTTOM", 20, 14)
    ui.cancel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 14)
  end
  attachTip(ui.back, function()
    return L.wizTipBack
  end)
  attachTip(ui.next, function()
    return state.step == 3 and L.wizTipCreate or L.wizTipNext
  end)
  attachTip(ui.cancel, function()
    return L.wizTipCancel
  end)
  buildPicker(frame)
  buildLibrary(frame)
  frame:SetScript("OnHide", function()
    pickerClose()
    if ns.GoalBar and ns.GoalBar.ui.dialog then
      ns.GoalBar.ui.dialog.frame:Hide()
    end
    Hub.kit.hideTip()
  end)
  -- Esc schließt das Fenster
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "GoalHubGoalWizard")
  end
  hookLinks()
  frame:Hide()
end

-- Setzt die festen Texte (auch nach einem Sprachwechsel)
local function applyTexts()
  if not ui.frame then
    return
  end
  setButtonText(ui.farm, L.wizTplFarm)
  setButtonText(ui.raid, L.wizTplRaid)
  ui.templatesLabel:SetText(L.wizTemplates)
  ui.templatesLabel:SetWidth(86)
  ui.picker.title:SetText(L.wizPickTitle)
  render()
end

-- Die Raid-IDs wurden gelesen (Reminders/Lockouts.lua): ein offener Ablauf in Schritt 1 oder 2 rechnet neu, was angeboten wird
function Wizard.onRaidNames()
  if not (ui.frame and ui.frame:IsShown()) or inCombat() or state.step == 3 then
    return
  end
  Wizard.refreshAvail()
  render()
end

-- Öffnet den Ablauf (Knopf "Ziel hinzufügen", "+" in der Leiste, /goalhub ziel). Im Kampf öffnet er nicht.
function Wizard.open()
  if inCombat() then
    ns.print(L.restsInCombat)
    return
  end
  if not ui.frame then
    build()
  end
  state.step, state.cat, state.id, state.span = 1, nil, nil, nil
  state.liveValue = nil
  state.fields, state.vals, state.names, state.sig, state.errors = {}, {}, {}, {}, {}
  state.general, state.noteError, state.status, state.note = nil, nil, nil, ""
  state.notice = nil
  state.live, state.liveInfo, state.picker = nil, nil, nil
  ui.noteEdit:SetText("")
  Wizard.refreshAvail()
  ui.frame:Show()
  applyTexts()
end

-- Öffnet den Ablauf gleich auf der Seite "Fertige Ziele" (Knopf "Fertige Ziele" im Fenster). Im Kampf öffnet er nicht.
function Wizard.openLibrary()
  Wizard.open()
  if inCombat() or not (ui.frame and ui.frame:IsShown()) then
    return
  end
  goLibrary()
end

-- 0.15.1 (Vorführmodus): ist der Ablauf offen? Schließen ohne Rückfrage (er hat nichts Eigenes zu sichern)
function Wizard.isOpen()
  return ui.frame ~= nil and ui.frame:IsShown() == true
end

function Wizard.hide()
  if ui.frame then
    ui.frame:Hide()
  end
end

-- 0.15.1 (Vorführmodus): der Stand des Filters "Nur Passendes" (nur im Speicher)
function Wizard.libraryFit()
  return lib.fit == true
end

-- 0.15.1 (Vorführmodus): die Seite der Liste (nur im Speicher)
function Wizard.libraryPage()
  return lib.page or 1
end

-- 0.15.1 (Vorführmodus): setzt den Filter "Nur Passendes" der Seite "Fertige Ziele" und liefert den bisherigen Stand (nur im Speicher)
function Wizard.setLibraryFit(on, page)
  local before = lib.fit == true
  lib.fit, lib.page = on == true, page or 1
  if Wizard.isOpen() and not inCombat() then
    render()
  end
  return before
end

ns.addHook("language", applyTexts)

-- Im Kampf bleibt das Fenster offen, die Knöpfe sind aus ("Im Kampf geht das nicht, gleich wieder")
ns.addHook("combatStart", function()
  if ui.frame and ui.frame:IsShown() then
    render()
  end
end)

-- Nach dem Kampf: Schritt 1 neu prüfen (im Kampf war nichts lesbar), dann die Knöpfe wieder an
ns.addHook("combatEnd", function()
  if ui.frame and ui.frame:IsShown() then
    if state.step == 1 then
      Wizard.refreshAvail()
    elseif state.step == 2 then
      loadFields()
      syncValues()
      Wizard.updateLive()
    end
    render()
  end
end)
