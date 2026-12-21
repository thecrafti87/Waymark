local ADDON, ns = ...

-- SellWindow (0.32.0): das Fenster zu Auction/Sell.lua ("Schnell verkaufen"). Oben der Posten, der gerade dran ist (Menge, Preis je Stück und Dauer sind schon
-- ausgefüllt und lassen sich ändern), darunter die Verkaufsliste und ganz unten "Nicht dabei: N" mit dem Satz, warum etwas fehlt. Eine zweite Seite im selben Fenster
-- ("Was verkaufe ich?") hat die Einstellungen: Gruppen, Verkaufsschutz, Preisregel, Dauer und die Ausnahmen je Gegenstand.
-- Das Fenster liest im Kampf nichts: es schließt bei Kampfbeginn. Es stellt nie von selbst ein: jedes Einstellen braucht einen Klick auf den großen Knopf (oder die Taste).
-- Namen von Gegenständen kommen aus dem Spiel und werden nie übersetzt.

local Compat = ns.Compat
local L = ns.L
local Hub = ns.Hub
local Theme = ns.Theme
local Sell = ns.Sell
local Scan = ns.Scan
local kit = Hub.kit

local makeText = kit.makeText
local newButton, newEdit, newCheck, setChecked, setButtonText, attachTip = kit.newButton, kit.newEdit, kit.newCheck, kit.setChecked, kit.setButtonText, kit.attachTip
local markSelected = kit.markSelected

local Win = {}
ns.SellWindow = Win

local ui = { main = {}, set = {}, rows = {}, exRows = {}, setRows = {}, groupChecks = {} }
Win.ui = ui

local WIN_W = 600
local PAD = 16
local CW = WIN_W - 2 * PAD
local LIST_ROWS = 6
local LIST_ROW_H = 28
local EX_ROWS = 3
local EX_ROW_H = 48
local SET_ROWS = 3
local H_CLOSED, H_OPEN, H_SET = 566, 744, 740

-- page: "main" oder "settings"; exOpen: "Nicht dabei" aufgeklappt; die Seiten der Listen; message: ein Satz des Fensters (z. B. "nur lesen")
local state = { page = "main", exOpen = false, listPage = 1, exPage = 1, setPage = 1, message = nil }
Win.state = state

local render
local cfgRule

local function inCombat()
  return ns.inCombat()
end

local function setEnabled(widget, enabled)
  Compat.callMethod(widget, "SetEnabled", enabled and true or false)
end

local function reg(list, widget)
  list[#list + 1] = widget
  return widget
end

local function showList(list, on)
  for _, widget in ipairs(list) do
    if on then
      widget:Show()
    else
      widget:Hide()
    end
  end
end

local function focused(box)
  local ok, has = Compat.callMethod(box, "HasFocus")
  return ok and has == true
end

-- Setzt den Text eines Eingabefeldes nur, wenn der Spieler nicht gerade darin tippt
local function setBox(box, text)
  if not focused(box) and box:GetText() ~= text then
    box:SetText(text)
  end
end

local function money(copper, short)
  return Theme.moneyText(copper, short)
end

local function parseMoney(text)
  if ns.AmmoBuyer and ns.AmmoBuyer.parseMoney then
    return ns.AmmoBuyer.parseMoney(text)
  end
  return tonumber(text)
end

local function formatMoneyBox(copper)
  if ns.AmmoBuyer and ns.AmmoBuyer.formatMoney then
    return ns.AmmoBuyer.formatMoney(copper)
  end
  return tostring(copper)
end

-- Ein Satz des Fensters (z. B. "die Daten sind nur lesbar")
local function say(key)
  state.message = key
end

local function guard(result, why)
  if result == false and why == "readonly" then
    say("sellReadOnly")
  else
    state.message = nil
  end
end

---------------------------------------------------------------------------
-- Bauen: Seite 1 (Liste)
---------------------------------------------------------------------------

local function nameText(fs, entryOrQuality, text)
  fs:SetText(text)
  local r, g, b = Theme.qualityTextRGB(entryOrQuality)
  fs:SetTextColor(r, g, b)
end

local function strategyText(value)
  if value == "normal" then return L.sellNormal end
  return value == "equal" and L.sellUnderEqual or L.sellUnderBelow
end

local function chooseRule(delta)
  local list, choices, seen = Sell.list(), {}, {}
  for _, group in ipairs(Sell.GROUPS) do
    choices[#choices + 1] = { group = group }
  end
  for _, entries in ipairs({ list.items, list.excluded }) do
    for _, entry in ipairs(entries) do
      if not seen[entry.id] then
        seen[entry.id] = true
        choices[#choices + 1] = entry
      end
    end
  end
  local current = state.rule or Sell.current() or choices[1]
  local index = 1
  for i, choice in ipairs(choices) do
    if choice.id == current.id and choice.group == current.group then index = i break end
  end
  state.rule = choices[(index - 1 + delta) % #choices + 1]
end

local function buildRules(frame)
  ui.rules, ui.fields = {}, {}
  local function button(x, y, width, fn)
    local b = reg(ui.rules, newButton(frame, width, 26, function()
      if inCombat() then return end
      for _, row in pairs(ui.fields) do
        if row.edit then Compat.callMethod(row.edit, "ClearFocus") end
      end
      if ui.ruleMin then ui.ruleMin:ClearFocus() end
      fn()
      render()
    end, "normal"))
    b:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + x, -y)
    return b
  end
  local function label(x, y, width, height)
    local t = reg(ui.rules, makeText(frame, "line"))
    t:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + x, -y)
    t:SetWidth(width)
    t:SetHeight(height)
    pcall(t.SetWordWrap, t, true)
    return t
  end
  ui.rulePrev = button(0, 46, 44, function() chooseRule(-1) end)
  ui.ruleNext = button(CW - 44, 46, 44, function() chooseRule(1) end)
  ui.ruleName = label(52, 40, CW - 104, 38)
  ui.groupRule = button(0, 86, 272, function() state.itemRule = false end)
  ui.itemRule = button(282, 86, 286, function() state.itemRule = true end)
  ui.ruleHelp = label(0, 124, CW, 66)
  for i, key in ipairs({ "keep", "limit", "strategy", "duration" }) do
    local y = 206 + (i - 1) * 55
    local row = { label = label(0, y, 198, 30), effective = label(392, y, 176, 30) }
    ui.fields[key] = row
    if i <= 2 then
      row.edit = reg(ui.rules, newEdit(frame, 174, 12, nil))
      row.edit:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 206, -y)
      row.edit:HookScript("OnEditFocusGained", function() row.target = state.scope end)
      row.edit:HookScript("OnEditFocusLost", function(self)
        local target, value = row.target, self:GetText()
        row.target = nil
        if not target or inCombat() then return end
        if value == "" or value:match("^%d+$") then guard(Sell.setOperation(target, key, tonumber(value))) end
        render()
      end)
    else
      row.button = button(206, y, 174, function()
        local value = Sell.operation(state.scope)[key]
        local values = key == "strategy" and { "equal", "below", "normal" } or { 1, 2, 3 }
        local nextValue = values[1]
        for j, v in ipairs(values) do
          if value == v then nextValue = values[j + 1] break end
        end
        guard(Sell.setOperation(state.scope, key, nextValue))
      end)
    end
  end
  -- Direkt beim gewählten Posten, auch wenn er noch keine Ausnahme hat.
  ui.ruleMinLabel = label(0, 418, 198, 26)
  ui.ruleMin = reg(ui.rules, newEdit(frame,174,18))
  ui.ruleMin:SetPoint("TOPLEFT",frame,"TOPLEFT",PAD+206,-418)
  ui.ruleMin:HookScript("OnEditFocusGained",function(self) self.entryID = state.itemRule and state.rule.id end)
  ui.ruleMin:HookScript("OnEditFocusLost",function(self)
    local id = self.entryID
    self.entryID = nil
    if not id or inCombat() then return end
    local text = self:GetText()
    local copper = text == "" and 0 or parseMoney(text)
    if copper then guard(Sell.setMin(id,copper)) else ns.print(L.sellMinTip) end
    render()
  end)
  attachTip(ui.ruleMin,function() return L.sellMinTip end)
  ui.ruleMode = button(392,418,176,function()
    if state.itemRule and state.rule.id then guard(Sell.cycleItem(state.rule.id)) end
  end)
  ui.ruleNote = label(0, 450, CW, 58)
  ui.ruleBack = button(0, 514, 240, function()
    state.page = "main"
    Win.applySize()
  end)
end

local function renderRules()
  local entry = state.rule
  local group = entry.group or "other"
  local name = L[Sell.GROUP_KEYS[group]]
  local id = state.itemRule and entry.id or nil
  state.scope = id or group
  ui.title:SetText(L.sellRules)
  ui.ruleName:SetText(entry.name or name)
  setButtonText(ui.rulePrev, "<")
  setButtonText(ui.ruleNext, ">")
  setButtonText(ui.groupRule, name)
  setButtonText(ui.itemRule, L.sellThisItem)
  setEnabled(ui.itemRule, entry.id ~= nil)
  markSelected(ui.groupRule, not id)
  markSelected(ui.itemRule, id ~= nil)
  ui.ruleHelp:SetText(L.sellRuleHelp)
  ui.ruleMin:SetShown(id ~= nil)
  ui.ruleMinLabel:SetShown(id ~= nil)
  ui.ruleMode:SetShown(id ~= nil)
  if id then
    local rule = cfgRule(id)
    ui.ruleMinLabel:SetText(L.sellMinLabel .. " (2g 50s)")
    setBox(ui.ruleMin,rule.min and formatMoneyBox(rule.min) or "")
    setButtonText(ui.ruleMode,L[Sell.MODE_KEYS[rule.mode]])
  end
  ui.ruleNote:SetText(ns.dbReadOnly and L.sellReadOnly or L.sellRuleNote)
  setButtonText(ui.ruleBack, L.sellBtnBack)
  local raw, effective = Sell.operation(state.scope), Sell.resolveOperation(group, id)
  local labels = { keep = L.sellKeepStock, limit = L.sellLotLimit, strategy = L.sellPriceLabel, duration = L.sellDurationLabel }
  for key, row in pairs(ui.fields) do
    row.label:SetText(labels[key])
    local function display(value)
      if value == nil then return L.sellInherit end
      if key == "strategy" then return strategyText(value) end
      if key == "duration" then return L[Sell.DURATION_KEYS[value]] end
      return tostring(value)
    end
    if row.edit then setBox(row.edit, tostring(raw[key] or ""))
    else setButtonText(row.button, display(raw[key])) end
    row.effective:SetText("= " .. display(effective[key]))
  end
end

local function buildMain(frame)
  local m = ui.main
  ui.intro = reg(m, makeText(frame, "note"))
  ui.intro:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 186, -34)
  ui.intro:SetWidth(214)
  ui.intro:SetHeight(30)
  pcall(ui.intro.SetWordWrap, ui.intro, true)
  ui.rulesButton = reg(m, newButton(frame, 178, 24, function()
    if inCombat() then return end
    state.rule, state.itemRule, state.page = nil, true, "rules"
    chooseRule(0)
    Win.applySize()
    render()
  end, "normal"))
  ui.rulesButton:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -36)
  attachTip(ui.rulesButton, function() return L.sellRuleHelp end)
  ui.tradeDesk = reg(m, newButton(frame, 212, 24, function()
    if not inCombat() and ns.TradeDesk and ns.TradeDesk.open then ns.TradeDesk.open() end
  end, "normal"))
  attachTip(ui.tradeDesk, function() return L.tradeDesk end)
  ui.tradeDesk:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + CW - 212, -68)

  ui.status = reg(m, makeText(frame, "line"))
  ui.status:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -68)
  ui.status:SetWidth(CW - 220)
  ui.status:SetHeight(30)
  pcall(ui.status.SetWordWrap, ui.status, true)
  pcall(ui.status.SetMaxLines, ui.status, 2)

  ui.settingsButton = reg(m, newButton(frame, 156, 24, function()
    state.page, state.setPage = "settings", 1
    Win.applySize()
    render()
  end, "normal"))
  ui.settingsButton:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + CW - 156, -36)
  attachTip(ui.settingsButton, function()
    return L.sellSettingsTip
  end)

  -- der Posten, der gerade dran ist
  ui.icon = reg(m, Theme.icon(frame, 40))
  ui.icon:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -104)
  ui.curName = reg(m, makeText(frame, "rowTitle"))
  ui.curName:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 48, -104)
  ui.curName:SetWidth(CW - 48)
  ui.curName:SetHeight(18)
  pcall(ui.curName.SetMaxLines, ui.curName, 1)
  ui.curInfo = reg(m, makeText(frame, "note"))
  ui.curInfo:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 48, -124)
  ui.curInfo:SetWidth(CW - 48)
  ui.curInfo:SetHeight(16)
  pcall(ui.curInfo.SetMaxLines, ui.curInfo, 1)

  ui.qtyLabel = reg(m, makeText(frame, "label"))
  ui.qtyLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -154)
  ui.qtyLabel:SetWidth(50)
  ui.qtyEdit = reg(m, newEdit(frame, 56, 5, function(text, byUser)
    if byUser then
      local n = tonumber(text)
      if n then
        Sell.setInputQty(n)
        render()
      end
    end
  end))
  ui.qtyEdit:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 50, -150)
  attachTip(ui.qtyEdit, function()
    return L.sellQtyTip
  end)
  ui.priceLabel = reg(m, makeText(frame, "label"))
  ui.priceLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 120, -154)
  ui.priceLabel:SetWidth(100)
  ui.priceEdit = reg(m, newEdit(frame, 110, 14, function(text, byUser)
    if byUser then
      local copper = parseMoney(text)
      if copper and copper > 0 then
        Sell.setInputPrice(copper)
        render()
      end
    end
  end))
  ui.priceEdit:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 224, -150)
  attachTip(ui.priceEdit, function()
    return L.sellPriceTip
  end)
  ui.durLabel = reg(m, makeText(frame, "label"))
  ui.durLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 346, -154)
  ui.durLabel:SetWidth(68)
  ui.durButtons = {}
  for i = 1, 3 do
    local button = reg(m, newButton(frame, 46, 22, function()
      local entry = Sell.current()
      if entry then guard(Sell.setOperation(entry.id, "duration", i)) end
      render()
    end, "small"))
    button:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 418 + (i - 1) * 50, -150)
    attachTip(button, function()
      return L.sellThisItem .. " · " .. L.sellDurationTip
    end)
    ui.durButtons[i] = button
  end
  ui.cheapest = reg(m, makeText(frame, "line"))
  ui.cheapest:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -180)
  ui.cheapest:SetWidth(CW)
  ui.cheapest:SetHeight(16)
  pcall(ui.cheapest.SetMaxLines, ui.cheapest, 1)
  ui.net = reg(m, makeText(frame, "line"))
  ui.net:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -198)
  ui.net:SetWidth(CW)
  ui.net:SetHeight(16)
  pcall(ui.net.SetMaxLines, ui.net, 1)
  ui.hint = reg(m, makeText(frame, "note"))
  ui.hint:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -216)
  ui.hint:SetWidth(CW)
  ui.hint:SetHeight(26)
  pcall(ui.hint.SetWordWrap, ui.hint, true)
  pcall(ui.hint.SetMaxLines, ui.hint, 2)

  ui.big = reg(m, newButton(frame, CW, 30, function()
    Win.primary()
  end, "primary"))
  ui.big:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -246)

  -- die Liste
  ui.listHead = reg(m, makeText(frame, "label"))
  ui.listHead:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -286)
  ui.listHead:SetWidth(CW)
  ui.listHead:SetHeight(16)
  for i = 1, LIST_ROWS do
    local row = {}
    local y = -304 - (i - 1) * LIST_ROW_H
    row.pick = reg(m, CreateFrame("Button", nil, frame))
    row.pick:SetSize(404, LIST_ROW_H - 2)
    row.pick:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, y + 2)
    row.pick:SetScript("OnClick", ns.Act.click(function()
      ns.safe("sell:pick", function()
        if row.ks then
          Sell.select(row.ks)
          render()
        end
      end)
    end))
    Theme.rowHover(row.pick)
    row.icon = reg(m, Theme.icon(frame, 20))
    row.icon:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, y)
    row.name = reg(m, makeText(frame, "line"))
    row.name:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 26, y - 3)
    row.name:SetWidth(184)
    row.name:SetHeight(16)
    pcall(row.name.SetMaxLines, row.name, 1)
    row.qty = reg(m, makeText(frame, "line"))
    row.qty:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 214, y - 3)
    row.qty:SetWidth(40)
    row.qty:SetHeight(16)
    pcall(row.qty.SetMaxLines, row.qty, 1)
    row.price = reg(m, makeText(frame, "line"))
    row.price:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 258, y - 3)
    row.price:SetWidth(82)
    row.price:SetHeight(16)
    pcall(row.price.SetMaxLines, row.price, 1)
    row.net = reg(m, makeText(frame, "line"))
    row.net:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 344, y - 3)
    row.net:SetWidth(82)
    row.net:SetHeight(16)
    pcall(row.net.SetMaxLines, row.net, 1)
    row.skip = reg(m, newButton(frame, 74, 22, function()
      if row.ks then
        Sell.skip(row.ks)
        render()
      end
    end, "small"))
    row.skip:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 430, y + 1)
    attachTip(row.skip, function()
      return L.sellSkipTip
    end)
    row.never = reg(m, newButton(frame, 76, 22, function()
      if row.id then
        guard(Sell.setItem(row.id, "never", nil))
        render()
      end
    end, "small"))
    row.never:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 508, y + 1)
    attachTip(row.never, function()
      return L.sellNeverTip
    end)
    ui.rows[i] = row
  end
  local pagerY = -304 - LIST_ROWS * LIST_ROW_H - 2
  ui.prev = reg(m, newButton(frame, 90, 20, function()
    state.listPage = math.max(1, state.listPage - 1)
    render()
  end, "small"))
  ui.prev:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, pagerY)
  ui.next = reg(m, newButton(frame, 90, 20, function()
    state.listPage = state.listPage + 1
    render()
  end, "small"))
  ui.next:SetPoint("LEFT", ui.prev, "RIGHT", 6, 0)
  ui.pageText = reg(m, makeText(frame, "note"))
  ui.pageText:SetPoint("LEFT", ui.next, "RIGHT", 8, 0)
  ui.pageText:SetWidth(140)

  -- Nicht dabei
  ui.exToggle = reg(m, newButton(frame, CW, 22, function()
    state.exOpen = not state.exOpen
    state.exPage = 1
    Win.applySize()
    render()
  end, "normal"))
  ui.exToggle:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, pagerY - 26)
  attachTip(ui.exToggle, function()
    return L.sellExTip
  end)
  local exTop = pagerY - 54
  ui.exEmpty = reg(m, makeText(frame, "note"))
  ui.exEmpty:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, exTop)
  ui.exEmpty:SetWidth(CW)
  ui.exEmpty:SetHeight(28)
  pcall(ui.exEmpty.SetWordWrap, ui.exEmpty, true)
  pcall(ui.exEmpty.SetMaxLines, ui.exEmpty, 2)
  for i = 1, EX_ROWS do
    local row = {}
    local y = exTop - (i - 1) * EX_ROW_H
    row.icon = reg(m, Theme.icon(frame, 20))
    row.icon:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, y)
    row.name = reg(m, makeText(frame, "line"))
    row.name:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 26, y - 3)
    row.name:SetWidth(200)
    row.name:SetHeight(16)
    pcall(row.name.SetMaxLines, row.name, 1)
    row.mode = reg(m, newButton(frame, 130, 22, function()
      if row.id then
        guard(Sell.cycleItem(row.id))
        render()
      end
    end, "small"))
    row.mode:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 232, y + 1)
    attachTip(row.mode, function()
      return L.sellModeTip
    end)
    row.minLabel = reg(m, makeText(frame, "note"))
    row.minLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 372, y - 5)
    row.minLabel:SetWidth(100)
    row.minLabel:SetHeight(14)
    pcall(row.minLabel.SetMaxLines, row.minLabel, 1)
    row.min = reg(m, newEdit(frame, 84, 14, nil))
    row.min:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 484, y + 1)
    row.min:HookScript("OnEditFocusGained", function()
      row.editId = row.id -- rutscht die Liste beim Tippen weiter, gilt der Betrag trotzdem für diesen Gegenstand
    end)
    row.min:HookScript("OnEditFocusLost", function(self)
      local id = row.editId or row.id
      row.editId = nil
      ns.safe("sell:minprice", function()
        if id and row.shown then
          local text = self:GetText()
          local copper = (text == nil or text == "") and 0 or parseMoney(text)
          if copper then
            guard(Sell.setMin(id, copper))
            render()
          end
        end
      end)
    end)
    attachTip(row.min, function()
      return L.sellMinTip
    end)
    row.why = reg(m, makeText(frame, "note"))
    row.why:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 26, y - 24)
    row.why:SetWidth(CW - 30)
    row.why:SetHeight(24)
    pcall(row.why.SetWordWrap, row.why, true)
    pcall(row.why.SetMaxLines, row.why, 2)
    ui.exRows[i] = row
  end
  ui.exPrev = reg(m, newButton(frame, 90, 20, function()
    state.exPage = math.max(1, state.exPage - 1)
    render()
  end, "small"))
  ui.exNext = reg(m, newButton(frame, 90, 20, function()
    state.exPage = state.exPage + 1
    render()
  end, "small"))
  ui.exPageText = reg(m, makeText(frame, "note"))
  ui.exPageText:SetWidth(140)
  ui.foot = reg(m, makeText(frame, "note"))
  ui.foot:SetWidth(CW)
  ui.foot:SetHeight(28)
  pcall(ui.foot.SetWordWrap, ui.foot, true)
  pcall(ui.foot.SetMaxLines, ui.foot, 2)
  ui.exTop = exTop
  ui.pagerY = pagerY
end

---------------------------------------------------------------------------
-- Bauen: Seite 2 (Einstellungen)
---------------------------------------------------------------------------

local function numberRow(frame, y, key, tip, commit)
  local s = ui.set
  local row = {}
  row.label = reg(s, makeText(frame, "bodyStrong"))
  row.label:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, y)
  row.label:SetWidth(CW - 100)
  row.label:SetHeight(16)
  pcall(row.label.SetMaxLines, row.label, 1)
  row.edit = reg(s, newEdit(frame, 84, 14, nil))
  row.edit:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + CW - 84, y + 4)
  row.edit:HookScript("OnEditFocusLost", function(self)
    ns.safe("sell:set:" .. key, commit, self:GetText())
    render()
  end)
  attachTip(row.edit, function()
    return L[tip]
  end)
  row.why = reg(s, makeText(frame, "note"))
  row.why:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, y - 18)
  row.why:SetWidth(CW)
  row.why:SetHeight(26)
  pcall(row.why.SetWordWrap, row.why, true)
  pcall(row.why.SetMaxLines, row.why, 2)
  return row
end

local function buildSettings(frame)
  local s = ui.set
  ui.sIntro = reg(s, makeText(frame, "intro"))
  ui.sIntro:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -36)
  ui.sIntro:SetWidth(CW)
  ui.sIntro:SetHeight(30)
  pcall(ui.sIntro.SetWordWrap, ui.sIntro, true)
  pcall(ui.sIntro.SetMaxLines, ui.sIntro, 2)
  ui.sMessage = reg(s, makeText(frame, "line"))
  ui.sMessage:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -66)
  ui.sMessage:SetWidth(CW)
  ui.sMessage:SetHeight(14)
  pcall(ui.sMessage.SetMaxLines, ui.sMessage, 1)

  ui.gHead = reg(s, makeText(frame, "section"))
  ui.gHead:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -84)
  ui.gHead:SetWidth(CW)
  ui.gHead:SetHeight(16)
  for i, group in ipairs(Sell.GROUPS) do
    local col = (i - 1) % 2
    local rowIndex = math.floor((i - 1) / 2)
    local x, y = PAD + col * 292, -106 - rowIndex * 22
    local box = reg(s, newCheck(frame, function()
      guard(Sell.setGroup(group, not Sell.config().groups[group]))
      render()
    end))
    box:SetPoint("TOPLEFT", frame, "TOPLEFT", x, y)
    Compat.callMethod(box, "SetHitRectInsets", 0, -250, 0, 0)
    local text = reg(s, makeText(frame, "bodyStrong"))
    text:SetPoint("TOPLEFT", frame, "TOPLEFT", x + 24, y - 1)
    text:SetWidth(250)
    text:SetHeight(16)
    pcall(text.SetMaxLines, text, 1)
    ui.groupChecks[group] = { box = box, text = text }
  end
  ui.gWhy = reg(s, makeText(frame, "note"))
  ui.gWhy:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -106 - 6 * 22 - 2)
  ui.gWhy:SetWidth(CW)
  ui.gWhy:SetHeight(28)
  pcall(ui.gWhy.SetWordWrap, ui.gWhy, true)
  pcall(ui.gWhy.SetMaxLines, ui.gWhy, 2)

  local py = -106 - 6 * 22 + -34
  ui.pHead = reg(s, makeText(frame, "section"))
  ui.pHead:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, py)
  ui.pHead:SetWidth(CW)
  ui.pHead:SetHeight(16)
  ui.marginRow = numberRow(frame, py - 22, "margin", "sellMarginTip", function(text)
    local n = tonumber(text)
    if n then
      guard(Sell.set("margin", n))
    end
  end)
  ui.earlierRow = numberRow(frame, py - 22 - 52, "earlierPct", "sellEarlierTip", function(text)
    local n = tonumber(text)
    if n then
      guard(Sell.set("earlierPct", n))
    end
  end)
  ui.lotRow = numberRow(frame, py - 22 - 104, "minTotal", "sellLotTip", function(text)
    local copper = (text == nil or text == "") and 0 or parseMoney(text)
    if copper then
      guard(Sell.set("minTotal", copper))
    end
  end)

  local qy = py - 22 - 158
  ui.qHead = reg(s, makeText(frame, "section"))
  ui.qHead:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, qy)
  ui.qHead:SetWidth(CW)
  ui.qHead:SetHeight(16)
  ui.underLabel = reg(s, makeText(frame, "bodyStrong"))
  ui.underLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, qy - 26)
  ui.underLabel:SetWidth(70)
  ui.underButtons = {}
  for i, mode in ipairs({ "below", "equal" }) do
    local button = reg(s, newButton(frame, 136, 22, function()
      guard(Sell.set("undercut", mode))
      render()
    end, "small"))
    button:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 74 + (i - 1) * 140, qy - 22)
    attachTip(button, function()
      return L.sellUndercutTip
    end)
    ui.underButtons[mode] = button
  end
  ui.durLabel2 = reg(s, makeText(frame, "bodyStrong"))
  ui.durLabel2:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 356, qy - 26)
  ui.durLabel2:SetWidth(64)
  ui.durButtons2 = {}
  for i = 1, 3 do
    local button = reg(s, newButton(frame, 40, 22, function()
      guard(Sell.set("duration", i))
      render()
    end, "small"))
    button:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 424 + (i - 1) * 44, qy - 22)
    attachTip(button, function()
      return L.sellDurationTip
    end)
    ui.durButtons2[i] = button
  end
  ui.qWhy = reg(s, makeText(frame, "note"))
  ui.qWhy:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, qy - 50)
  ui.qWhy:SetWidth(CW)
  ui.qWhy:SetHeight(40)
  pcall(ui.qWhy.SetWordWrap, ui.qWhy, true)
  pcall(ui.qWhy.SetMaxLines, ui.qWhy, 3)

  local ey = qy - 96
  ui.eHead = reg(s, makeText(frame, "section"))
  ui.eHead:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, ey)
  ui.eHead:SetWidth(CW)
  ui.eHead:SetHeight(16)
  ui.eWhy = reg(s, makeText(frame, "note"))
  ui.eWhy:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, ey - 18)
  ui.eWhy:SetWidth(CW)
  ui.eWhy:SetHeight(28)
  pcall(ui.eWhy.SetWordWrap, ui.eWhy, true)
  pcall(ui.eWhy.SetMaxLines, ui.eWhy, 2)
  for i = 1, SET_ROWS do
    local row = {}
    local y = ey - 48 - (i - 1) * 26
    row.name = reg(s, makeText(frame, "line"))
    row.name:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, y - 3)
    row.name:SetWidth(210)
    row.name:SetHeight(16)
    pcall(row.name.SetMaxLines, row.name, 1)
    row.mode = reg(s, newButton(frame, 130, 22, function()
      if row.id then
        guard(Sell.cycleItem(row.id))
        render()
      end
    end, "small"))
    row.mode:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 216, y)
    attachTip(row.mode, function()
      return L.sellModeTip
    end)
    row.min = reg(s, newEdit(frame, 84, 14, nil))
    row.min:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 352, y)
    row.min:HookScript("OnEditFocusGained", function()
      row.editId = row.id -- rutscht die Liste beim Tippen weiter, gilt der Betrag trotzdem für diesen Gegenstand
    end)
    row.min:HookScript("OnEditFocusLost", function(self)
      local id = row.editId or row.id
      row.editId = nil
      ns.safe("sell:setmin", function()
        if id and row.shown then
          local text = self:GetText()
          local copper = (text == nil or text == "") and 0 or parseMoney(text)
          if copper then
            guard(Sell.setMin(id, copper))
            render()
          end
        end
      end)
    end)
    attachTip(row.min, function()
      return L.sellMinTip
    end)
    row.remove = reg(s, newButton(frame, 100, 22, function()
      if row.id then
        guard(Sell.setItem(row.id, "group", nil))
        render()
      end
    end, "small"))
    row.remove:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 468, y)
    ui.setRows[i] = row
  end
  local sy = ey - 48 - SET_ROWS * 26
  ui.eEmpty = reg(s, makeText(frame, "note"))
  ui.eEmpty:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, ey - 48)
  ui.eEmpty:SetWidth(CW)
  ui.eEmpty:SetHeight(28)
  pcall(ui.eEmpty.SetWordWrap, ui.eEmpty, true)
  pcall(ui.eEmpty.SetMaxLines, ui.eEmpty, 2)
  ui.setPrev = reg(s, newButton(frame, 90, 20, function()
    state.setPage = math.max(1, state.setPage - 1)
    render()
  end, "small"))
  ui.setPrev:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, sy - 2)
  ui.setNext = reg(s, newButton(frame, 90, 20, function()
    state.setPage = state.setPage + 1
    render()
  end, "small"))
  ui.setNext:SetPoint("LEFT", ui.setPrev, "RIGHT", 6, 0)
  ui.setPageText = reg(s, makeText(frame, "note"))
  ui.setPageText:SetPoint("LEFT", ui.setNext, "RIGHT", 8, 0)
  ui.setPageText:SetWidth(140)
  ui.back = reg(s, newButton(frame, CW, 26, function()
    state.page = "main"
    state.message = nil
    Win.applySize()
    render()
  end, "primary"))
  ui.back:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, sy - 32)
end

local function build()
  local frame, _, win = Theme.newWindow("GoalHubSellWindow", UIParent, { sheet = true, head = true, title = true, close = true, alpha = 0.97, titleY = -12,
    onClose = function()
      Win.hide()
    end })
  ui.frame, ui.win, ui.title = frame, win, win.title
  frame:SetSize(WIN_W, H_CLOSED)
  frame:SetPoint("CENTER", UIParent, "CENTER", 0, 10)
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
  buildRules(frame)
  buildMain(frame)
  buildSettings(frame)
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "GoalHubSellWindow")
  end
  frame:SetScript("OnHide", function()
    Sell.setActive(false)
    for _, box in ipairs({ ui.qtyEdit, ui.priceEdit }) do
      Compat.callMethod(box, "ClearFocus")
    end
    kit.hideTip()
  end)
  frame:Hide()
end

-- Höhe des Fensters je nach Seite und "Nicht dabei"; zu kleine Bildschirme verkleinern es
function Win.applySize()
  if not ui.frame then
    return
  end
  local h = state.page == "rules" and H_CLOSED or (state.page == "settings") and H_SET or (state.exOpen and H_OPEN or H_CLOSED)
  ui.frame:SetSize(WIN_W, h)
  local scale = 1
  pcall(function()
    local screenH = UIParent:GetHeight()
    if type(screenH) == "number" and screenH > 0 then
      scale = math.floor(math.min(1, (screenH - 32) / h) * 1000) / 1000
    end
  end)
  Compat.callMethod(ui.frame, "SetScale", (type(scale) == "number" and scale > 0.3) and scale or 1)
end

---------------------------------------------------------------------------
-- Zeichnen: Seite 1
---------------------------------------------------------------------------

local function clampPage(page, count, per)
  local pages = math.max(1, math.ceil(count / per))
  return math.max(1, math.min(page, pages)), pages
end

local function setPager(prev, next, text, page, pages, textKey)
  setButtonText(prev, L.glyphPrev)
  setButtonText(next, L.glyphNext)
  setEnabled(prev, page > 1)
  setEnabled(next, page < pages)
  text:SetText(string.format(L.wizPickPage, page, pages))
  local shown = pages > 1
  prev:SetShown(shown)
  next:SetShown(shown)
  text:SetShown(shown)
end

local function statusText(list, bs)
  if state.message then
    return L[state.message]
  end
  if list.combat then
    return L.sellEmptyCombat
  end
  if list.noScan then
    return L.sellEmptyNoScan
  end
  local st = Sell.st
  if st.message and L[st.message] then
    return L[st.message]
  end
  if list.count == 0 then
    return L.sellEmptyNone
  end
  if not Scan.open then
    return L.sellEmptyNoAH
  end
  if Sell.stats.posted > 0 then
    return string.format(L.sellSoFar, Sell.stats.posted, money(Sell.stats.gross, true))
  end
  return ""
end

local function renderCurrent(list)
  local st = Sell.st
  local cfg = Sell.config()
  local entry = Sell.current()
  local busyPost = st.phase == "posting" or st.phase == "after" or st.phase == "confirm"
  local shownEntry = entry
  ui.qtyLabel:SetText(L.sellQtyLabel)
  ui.priceLabel:SetText(L.sellPriceLabel)
  ui.durLabel:SetText(L.sellDurationLabel)
  for i, button in ipairs(ui.durButtons) do
    setButtonText(button, L[Sell.DURATION_KEYS[i]])
    markSelected(button, (entry and entry.operation.duration or cfg.duration) == i)
    setEnabled(button, entry ~= nil and not busyPost)
  end
  if not shownEntry then
    ui.icon:Hide()
    ui.curName:SetText(L.sellNoItemTitle)
    ui.curName:SetTextColor(Theme.rgba("muted"))
    ui.curInfo:SetText("")
    setBox(ui.qtyEdit, "")
    setBox(ui.priceEdit, "")
    setEnabled(ui.qtyEdit, false)
    setEnabled(ui.priceEdit, false)
    ui.cheapest:SetText("")
    ui.net:SetText("")
    ui.hint:SetText("")
    return
  end
  if ui.boxKs ~= shownEntry.ks then
    -- ein anderer Posten: ein noch offenes Eingabefeld zeigte sonst weiter den Betrag des vorigen
    ui.boxKs = shownEntry.ks
    Compat.callMethod(ui.qtyEdit, "ClearFocus")
    Compat.callMethod(ui.priceEdit, "ClearFocus")
  end
  ui.icon:SetTexture(shownEntry.icon)
  ui.icon:Show()
  nameText(ui.curName, shownEntry.quality, shownEntry.name or "?")
  local op = entry.operation
  local info = string.format(L.sellHave, entry.count) .. "  ·  " .. strategyText(op.strategy)
  if ns.Ledger and type(ns.Ledger.stats) == "function" then
    local ok, stats = pcall(ns.Ledger.stats, entry.id)
    if ok and type(stats) == "table" then
      local last = Compat.num(stats.lastPrice)
      info = info .. "  ·  " .. string.format(L.sellLedger, Compat.num(stats.sold) or 0, Compat.num(stats.returned) or 0, last and money(last) or "–")
    end
  end
  ui.curInfo:SetText(info)
  local plan = Sell.plan()
  setEnabled(ui.qtyEdit, plan ~= nil and plan.maxQty > 1 and not busyPost)
  setEnabled(ui.priceEdit, plan ~= nil and not busyPost)
  if plan then
    setBox(ui.qtyEdit, tostring(plan.qty))
    setBox(ui.priceEdit, formatMoneyBox(plan.price))
    if plan.cheapest then
      ui.cheapest:SetText(string.format(L.sellCheapest, money(plan.cheapest, true)))
    else
      ui.cheapest:SetText(L.sellNoOffers)
    end
    local deposit = Sell.deposit(plan)
    local line = string.format(L.sellNet, money(plan.net, true))
    if deposit and deposit > 0 then
      line = line .. "   " .. string.format(L.sellFee, money(deposit, true))
    end
    ui.net:SetText(line)
    if plan.reason then
      ui.hint:SetText(string.format(L.sellBlockedWhy, Sell.reasonText({ reason = plan.reason, ref = plan.ref, extra = plan.price })))
    elseif plan.note == "own" then
      ui.hint:SetText(L.sellNoteOwn)
    elseif plan.note == "equal" then
      ui.hint:SetText(L.sellNoteEqual)
    elseif plan.note == "normal" then
      ui.hint:SetText(L.sellNormal .. " · " .. money(plan.price))
    elseif plan.note == "none" then
      ui.hint:SetText(L.sellNoteNone)
    elseif Sell.unit() > 1 then
      ui.hint:SetText(L.sellNoteSilver)
    else
      ui.hint:SetText("")
    end
  else
    setBox(ui.qtyEdit, "")
    setBox(ui.priceEdit, "")
    ui.cheapest:SetText("")
    ui.net:SetText("")
    ui.hint:SetText("")
  end
end

local function renderMain()
  local list = Sell.list()
  local bs = Sell.buttonState()
  ui.title:SetText(L.sellTitle)
  ui.intro:SetText(L.sellIntro)
  setButtonText(ui.rulesButton, L.sellRules)
  setButtonText(ui.tradeDesk, L.tradeDesk)
  setEnabled(ui.tradeDesk, ns.TradeDesk and type(ns.TradeDesk.open) == "function")
  setButtonText(ui.settingsButton, L.sellBtnSettings)
  ui.status:SetText(statusText(list, bs))
  renderCurrent(list)
  -- der große Knopf: Text und Zustand (aus, wenn etwas fehlt; dann steht der Grund drauf)
  local text = L[bs.key] or ""
  setButtonText(ui.big, text)
  setEnabled(ui.big, bs.enabled)
  attachTip(ui.big, function()
    return L.sellBigTip
  end)
  -- die Liste
  ui.listHead:SetText(list.count > 0 and string.format(L.sellTotal, list.count, money(list.total, true)) or "")
  local page, pages = clampPage(state.listPage, #list.items, LIST_ROWS)
  state.listPage = page
  local cur = Sell.current()
  for i, row in ipairs(ui.rows) do
    local entry = list.items[(page - 1) * LIST_ROWS + i]
    if entry then
      row.ks, row.id = entry.ks, entry.id
      row.icon:SetTexture(entry.icon)
      row.icon:Show()
      nameText(row.name, entry.quality, entry.name or "?")
      row.qty:SetText("x" .. tostring(entry.count))
      row.price:SetText(money(entry.price, true))
      row.net:SetText(money(entry.net, true))
      setButtonText(row.skip, L.sellSkip)
      setButtonText(row.never, L.sellNever)
      for _, widget in ipairs({ row.pick, row.icon, row.name, row.qty, row.price, row.net, row.skip, row.never }) do
        widget:Show()
      end
      Theme.select(row.pick, cur ~= nil and cur.ks == entry.ks)
    else
      row.ks, row.id = nil, nil
      for _, widget in ipairs({ row.pick, row.icon, row.name, row.qty, row.price, row.net, row.skip, row.never }) do
        widget:Hide()
      end
    end
  end
  setPager(ui.prev, ui.next, ui.pageText, page, pages)
  -- Nicht dabei
  local excluded = list.excluded
  setButtonText(ui.exToggle, string.format(state.exOpen and L.sellExHide or L.sellExShow, #excluded))
  local exPage, exPages = clampPage(state.exPage, #excluded, EX_ROWS)
  state.exPage = exPage
  local exBottom = ui.exTop
  for i, row in ipairs(ui.exRows) do
    local entry = state.exOpen and excluded[(exPage - 1) * EX_ROWS + i] or nil
    local widgets = { row.icon, row.name, row.mode, row.minLabel, row.min, row.why }
    if entry then
      row.id, row.shown = entry.id, true
      row.icon:SetTexture(entry.icon)
      nameText(row.name, entry.quality, entry.name or "?")
      local rule = cfgRule(entry.id)
      setButtonText(row.mode, L[Sell.MODE_KEYS[rule.mode]])
      row.minLabel:SetText(L.sellMinLabel)
      setBox(row.min, rule.min and formatMoneyBox(rule.min) or "")
      row.why:SetText(Sell.reasonText(entry))
      for _, widget in ipairs(widgets) do
        widget:Show()
      end
    else
      row.id, row.shown = nil, false
      for _, widget in ipairs(widgets) do
        widget:Hide()
      end
    end
  end
  ui.exEmpty:SetShown(state.exOpen and #excluded == 0)
  ui.exEmpty:SetText(L.sellExNone)
  local rowsShown = state.exOpen and math.min(EX_ROWS, math.max(0, #excluded - (exPage - 1) * EX_ROWS)) or 0
  local footY = ui.exTop - (state.exOpen and math.max(1, rowsShown) * EX_ROW_H or 0)
  if state.exOpen and exPages > 1 then
    ui.exPrev:ClearAllPoints()
    ui.exPrev:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", PAD, footY - 2)
    ui.exNext:ClearAllPoints()
    ui.exNext:SetPoint("LEFT", ui.exPrev, "RIGHT", 6, 0)
    ui.exPageText:ClearAllPoints()
    ui.exPageText:SetPoint("LEFT", ui.exNext, "RIGHT", 8, 0)
    footY = footY - 26
  end
  setPager(ui.exPrev, ui.exNext, ui.exPageText, exPage, exPages)
  if not (state.exOpen and exPages > 1) then
    ui.exPrev:Hide()
    ui.exNext:Hide()
    ui.exPageText:Hide()
  end
  ui.foot:ClearAllPoints()
  ui.foot:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", PAD, footY - 6)
  ui.foot:SetText(L.sellFootNever)
end

---------------------------------------------------------------------------
-- Zeichnen: Seite 2
---------------------------------------------------------------------------

cfgRule = function(id)
  local rule = Sell.config().items[id]
  return { mode = rule and rule.mode or "group", min = rule and rule.min or nil }
end

local function renderSettings()
  local cfg = Sell.config()
  ui.title:SetText(L.sellSetTitle)
  ui.sIntro:SetText(L.sellSetIntro)
  ui.sMessage:SetText(state.message and L[state.message] or "")
  ui.gHead:SetText(L.sellSetGroups)
  ui.gWhy:SetText(L.sellSetGroupsWhy)
  for _, group in ipairs(Sell.GROUPS) do
    local w = ui.groupChecks[group]
    w.text:SetText(L[Sell.GROUP_KEYS[group]])
    setChecked(w.box, cfg.groups[group])
  end
  ui.pHead:SetText(L.sellSetProtect)
  ui.marginRow.label:SetText(L.sellSetMargin)
  ui.marginRow.why:SetText(L.sellSetMarginWhy)
  setBox(ui.marginRow.edit, tostring(cfg.margin))
  ui.earlierRow.label:SetText(L.sellSetEarlier)
  ui.earlierRow.why:SetText(L.sellSetEarlierWhy)
  setBox(ui.earlierRow.edit, tostring(cfg.earlierPct))
  ui.lotRow.label:SetText(L.sellSetLot)
  ui.lotRow.why:SetText(L.sellSetLotWhy)
  setBox(ui.lotRow.edit, formatMoneyBox(cfg.minTotal))
  ui.qHead:SetText(L.sellSetPost)
  ui.underLabel:SetText(L.sellSetUndercut)
  setButtonText(ui.underButtons.below, L.sellUnderBelow)
  setButtonText(ui.underButtons.equal, L.sellUnderEqual)
  markSelected(ui.underButtons.below, cfg.undercut == "below")
  markSelected(ui.underButtons.equal, cfg.undercut == "equal")
  ui.durLabel2:SetText(L.sellDurationLabel)
  for i, button in ipairs(ui.durButtons2) do
    setButtonText(button, L[Sell.DURATION_KEYS[i]])
    markSelected(button, cfg.duration == i)
  end
  ui.qWhy:SetText(L.sellSetPostWhy)
  ui.eHead:SetText(L.sellSetExceptions)
  ui.eWhy:SetText(L.sellSetExWhy)
  -- die Ausnahmen, nach Name geordnet
  local items = {}
  for id, rule in pairs(cfg.items) do
    local details = Compat.itemDetails(id)
    items[#items + 1] = { id = id, rule = rule, name = details and details.name or ("#" .. id), quality = details and details.quality or 1 }
  end
  table.sort(items, function(a, b)
    if a.name ~= b.name then
      return a.name < b.name
    end
    return a.id < b.id
  end)
  local page, pages = clampPage(state.setPage, #items, SET_ROWS)
  state.setPage = page
  for i, row in ipairs(ui.setRows) do
    local item = items[(page - 1) * SET_ROWS + i]
    local widgets = { row.name, row.mode, row.min, row.remove }
    if item then
      row.id, row.shown = item.id, true
      nameText(row.name, item.quality, item.name)
      setButtonText(row.mode, L[Sell.MODE_KEYS[item.rule.mode]])
      setBox(row.min, item.rule.min and formatMoneyBox(item.rule.min) or "")
      setButtonText(row.remove, L.sellExRemove)
      for _, widget in ipairs(widgets) do
        widget:Show()
      end
    else
      row.id, row.shown = nil, false
      for _, widget in ipairs(widgets) do
        widget:Hide()
      end
    end
  end
  ui.eEmpty:SetShown(#items == 0)
  ui.eEmpty:SetText(L.sellSetExNone)
  setPager(ui.setPrev, ui.setNext, ui.setPageText, page, pages)
  setButtonText(ui.back, L.sellBtnBack)
end

render = function()
  if not ui.frame or not ui.frame:IsShown() then
    return
  end
  if inCombat() then
    return
  end
  showList(ui.main, state.page == "main")
  showList(ui.set, state.page == "settings")
  showList(ui.rules, state.page == "rules")
  if state.page == "rules" then
    renderRules()
  elseif state.page == "settings" then
    renderSettings()
  else
    renderMain()
  end
end

---------------------------------------------------------------------------
-- Öffnen und Schließen
---------------------------------------------------------------------------

function Win.render()
  if ui.frame then
    render()
  end
end

function Win.open()
  if ns.TradeDesk then ns.TradeDesk.hide() end
  if inCombat() then
    ns.print(L.goalErrCombat)
    return false
  end
  if not ui.frame then
    build()
  end
  state.page, state.message = "main", nil
  ui.frame:Show()
  Sell.setActive(true)
  Win.applySize()
  Sell.invalidate()
  if Scan.open and Sell.current() and Sell.st.phase == "idle" then
    Sell.query()
  end
  render()
  return true
end

function Win.hide()
  if ui.frame then
    ui.frame:Hide()
  end
  Sell.setActive(false)
end

function Win.isOpen()
  return ui.frame ~= nil and ui.frame:IsShown()
end

function Win.toggle()
  if Win.isOpen() then
    Win.hide()
    return
  end
  Win.open()
end

-- Der große Knopf (und die Taste): stellt EINEN Posten ein oder prüft den Preis noch einmal; der Grund einer Absage steht als Satz im Fenster
function Win.primary()
  -- Steht in einem offenen Feld etwas anderes als das, was eingestellt würde (leer, halb getippt, zu viele Stück): erst die echten Werte zeigen, nicht einstellen
  local plan = Sell.plan()
  if plan then
    local differs = false
    if focused(ui.priceEdit) then
      local copper = parseMoney(ui.priceEdit:GetText())
      differs = not copper or copper <= 0 or Sell.normalize(copper) ~= plan.price
    end
    if focused(ui.qtyEdit) then
      differs = differs or tonumber(ui.qtyEdit:GetText()) ~= plan.qty
    end
    Compat.callMethod(ui.priceEdit, "ClearFocus")
    Compat.callMethod(ui.qtyEdit, "ClearFocus")
    if differs then
      render()
      return false, "sellRecheck"
    end
  end
  local ok, why = Sell.primary()
  if not ok and why and why ~= "click" and why ~= "sellRecheck" then
    ns.print(L[why] or L.sellPostFailed)
  end
  render()
  return ok, why
end

Sell.addListener(function()
  if Win.isOpen() and not inCombat() then
    render()
  end
end)

-- Das Auktionshaus geht auf oder zu, ein Scan läuft oder endet: ein offenes Fenster fragt den Preis ab, wenn es nichts abgefragt hat
Scan.addListener(function()
  if Win.isOpen() and not inCombat() then
    Sell.sync()
    if Scan.open and Sell.current() and Sell.st.phase == "idle" then
      Sell.query()
    end
    render()
  end
end)

ns.addHook("language", function()
  if Win.isOpen() and not inCombat() then
    render()
  end
end)

-- Bei Kampfbeginn schließt das Fenster; die Anfragen werden fallen gelassen (Sell.abortSearch)
ns.addHook("combatStart", function()
  if Win.isOpen() then
    ui.frame:Hide()
  end
end)
