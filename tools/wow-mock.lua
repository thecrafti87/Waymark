-- wow-mock.lua: nachgebaute Spiel-Schnittstelle für den Probelauf (läuft in fengari, Lua 5.3).
-- Nur für die Entwicklung, kommt nie ins Paket.
--
-- Ablauf (aus smoke.mjs):
--   Mock.setup("modern" | "alt" | "nothing", { secrets = false, itemsLoaded = true, profApi = ..., locale = "deDE" })
--   Mock.loadAddonFile(name, quelltext)   -- jede Addon-Datei bekommt ("Waymark", Mock.ns)
--   Mock.login()                          -- ADDON_LOADED, PLAYER_LOGIN, PLAYER_ENTERING_WORLD
--   Mock.fire(...), Mock.advance(s), Mock.slash("/waymark ..."), Mock.status(), Mock.json(wert)
--
-- Varianten:
--   modern  = nur die neue Schnittstelle (C_Container, C_Item, C_AddOns, ...), neue Bank mit Reitern
--   alt     = nur die alten Globalen (GetContainerItemInfo, GetItemInfo, ...), klassische Bank
--   nothing = fast nichts vorhanden (nur Rahmen, Namen, Chat, time, Slash)
--
-- Inventar vorbereiten: Mock.defineItem(id, def), Mock.put(bag, slot, id, count, extra),
-- Mock.addMail{ sender, items = { {id=, count=} } }, Mock.world.equipped[slot] = id,
-- Mock.openBank() / closeBank(), Mock.openMail() / closeMail(), Mock.openTradeSkill(name, rezepte),
-- Mock.setCombat(true/false), Mock.newCharacter{ name=, class=, level= }.

local unpack_ = table.unpack
local dbg = debug -- wird für die Prüfung auf pcall gebraucht (debug gibt es im Spiel nicht, setup entfernt es)
local realPcall, realXpcall = pcall, xpcall
local osdate = os.date
local floor = math.floor

Mock = {}
local M = Mock

M.chat = {}
M.reads = 0 -- zählt jeden Lesezugriff auf Spiel-Daten (im Kampf darf er nicht steigen)
M.secretHits = 0 -- zählt jede unerlaubte Operation mit einem geheimen Wert
M.luaErrors = {} -- Fehler, die aus Ereignis-Behandlern, Zeitgebern oder Slash-Befehlen nach außen drangen
M.violations = {} -- z. B. Bank gelesen, obwohl sie zu ist
M.frames = {}
M.timers = {}
M.timerSeq = 0
M.clockMs = 0
M.epoch = 1700000000
M.items = {}
M.missing = {} -- [id] = true: Gegenstand "noch nicht geladen"
M.loaded = {} -- geladene Addons
M.activeQuests = {}
M.completedQuests = {}
M.questTitles = {}
M.ns = {} -- gemeinsame Tabelle ns für alle Addon-Dateien
M.itemSearch = nil

local W -- die Spielwelt (siehe newWorld)

---------------------------------------------------------------------------
-- Geheime Werte
---------------------------------------------------------------------------

local secretSet = setmetatable({}, { __mode = "k" })

local function secretFail(op)
  return function()
    M.secretHits = M.secretHits + 1
    error("Mock: unerlaubte Operation '" .. op .. "' mit einem geheimen Wert", 2)
  end
end

local SECRET_MT = {}
for _, op in ipairs({ "__eq", "__lt", "__le", "__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm",
  "__concat", "__len", "__call", "__tostring", "__index", "__newindex" }) do
  SECRET_MT[op] = secretFail(op)
end

-- Ein geheimer Wert: Vergleich, Rechnen, Verketten usw. werfen einen Fehler (und zählen mit)
function M.secret()
  local s = setmetatable({}, SECRET_MT)
  secretSet[s] = true
  return s
end

function M.isSecretObject(v)
  return secretSet[v] == true
end

local function maybeSecret(v)
  if M.opts and M.opts.secrets then
    return M.secret()
  end
  return v
end

---------------------------------------------------------------------------
-- Hilfen
---------------------------------------------------------------------------

-- Liefert die Schnittstelle "gebunden" nicht (opts.noBound) oder geheim (opts.secrets)
function M.boundValue(item)
  if M.opts and M.opts.noBound then return nil end
  return maybeSecret(item.bound)
end

local function read()
  M.reads = M.reads + 1
end

local function violation(text)
  M.violations[#M.violations + 1] = text
end

local function runProtected(label, fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then
    M.luaErrors[#M.luaErrors + 1] = label .. ": " .. tostring(err)
  end
  return ok
end

local function escapeJson(s)
  return (s:gsub('[%c"\\]', function(ch)
    if ch == '"' then return '\\"' end
    if ch == "\\" then return "\\\\" end
    if ch == "\n" then return "\\n" end
    if ch == "\r" then return "\\r" end
    if ch == "\t" then return "\\t" end
    return string.format("\\u%04x", string.byte(ch))
  end))
end

-- Wandelt Lua-Werte in JSON um (für den Probelauf in JavaScript)
function M.json(v, depth)
  depth = depth or 0
  if v == nil then
    return "null"
  end
  if secretSet[v] then
    return '"<secret>"'
  end
  local t = type(v)
  if t == "boolean" then
    return tostring(v)
  elseif t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then
      return "null"
    end
    return tostring(v)
  elseif t == "string" then
    return '"' .. escapeJson(v) .. '"'
  elseif t == "table" then
    if depth > 8 then
      return '"<zu tief>"'
    end
    local count, maxIndex, allNumbers = 0, 0, true
    for key in pairs(v) do
      count = count + 1
      if type(key) == "number" and key >= 1 and key == floor(key) then
        if key > maxIndex then maxIndex = key end
      else
        allNumbers = false
      end
    end
    local parts = {}
    if count == 0 or (allNumbers and maxIndex == count) then
      for i = 1, count do
        parts[i] = M.json(v[i], depth + 1)
      end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for key in pairs(v) do
      keys[#keys + 1] = key
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, key in ipairs(keys) do
      parts[#parts + 1] = '"' .. escapeJson(tostring(key)) .. '":' .. M.json(v[key], depth + 1)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return '"<' .. t .. '>"'
end

---------------------------------------------------------------------------
-- Uhr, Zeitgeber, Ereignisse, Slash, Chat
---------------------------------------------------------------------------

-- Von Hand vorstellbare Uhr: advance(sekunden) lässt Zeit vergehen (in Schritten von 0,1 s)
function M.advance(seconds)
  local steps = floor(seconds * 10 + 0.5)
  for _ = 1, steps do
    M.clockMs = M.clockMs + 100
    local due, keep = {}, {}
    for _, timer in ipairs(M.timers) do
      if timer.due <= M.clockMs then
        due[#due + 1] = timer
      else
        keep[#keep + 1] = timer
      end
    end
    M.timers = keep
    table.sort(due, function(a, b)
      if a.due ~= b.due then return a.due < b.due end
      return a.seq < b.seq
    end)
    for _, timer in ipairs(due) do
      runProtected("Zeitgeber", timer.fn)
    end
    local list = {}
    for i, frame in ipairs(M.frames) do list[i] = frame end
    for _, frame in ipairs(list) do
      local onUpdate = frame._scripts.OnUpdate
      if frame._shown and onUpdate then
        runProtected("OnUpdate", onUpdate, frame, 0.1)
      end
    end
  end
end

-- Löst ein Ereignis bei allen Frames aus, die es angemeldet haben
function M.fire(event, ...)
  local list = {}
  for i, frame in ipairs(M.frames) do list[i] = frame end
  for _, frame in ipairs(list) do
    local onEvent = frame._scripts.OnEvent
    if frame._events[event] and onEvent then
      runProtected("Ereignis " .. event, onEvent, frame, event, ...)
    end
  end
end

-- Führt einen Slash-Befehl aus, z. B. Mock.slash("/waymark diagnose"). Liefert true, wenn er bekannt war.
function M.slash(line)
  local command, rest = string.match(line, "^(/%S+)%s*(.-)$")
  if not command then
    return false
  end
  command = string.lower(command)
  for key, value in pairs(_G) do
    if type(key) == "string" and string.find(key, "^SLASH_") and type(value) == "string"
      and string.lower(value) == command then
      local name = string.match(key, "^SLASH_(.-)%d+$")
      local handler = name and SlashCmdList and SlashCmdList[name]
      if handler then
        runProtected("Slash " .. command, handler, rest)
        return true
      end
    end
  end
  return false
end

function M.chatText()
  local text = table.concat(M.chat, "\n")
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  return text
end

function M.clearChat()
  M.chat = {}
end

function M.login()
  M.fire("ADDON_LOADED", "Waymark")
  M.fire("PLAYER_LOGIN")
  M.fire("PLAYER_ENTERING_WORLD", true, false)
  M.advance(1)
end

function M.setCombat(inCombat)
  W.inCombat = inCombat and true or false
  if inCombat then
    M.fire("PLAYER_REGEN_DISABLED")
  else
    M.fire("PLAYER_REGEN_ENABLED")
  end
end

-- Nur die Sperre (InCombatLockdown) umstellen, ohne Ereignis
function M.setLockdown(locked)
  W.inCombat = locked and true or false
end

-- Nur das Ereignis auslösen, ohne die Sperre zu ändern
function M.fireCombatEvent(entering)
  M.fire(entering and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED")
end

-- Aufzeichnung des Tooltips (SetOwner, AddLine:..., SetHyperlink:..., Show, Hide)
function M.tipCalls()
  return GameTooltip and GameTooltip._calls or {}
end

function M.clearTip()
  if GameTooltip then GameTooltip._calls = {} end
end

function M.setLocale(locale)
  M.locale = locale
end

function M.forgetErrors()
  M.luaErrors = {}
  M.violations = {}
  M.secretHits = 0
  M.ns.lastErrors = {}
end

-- Zusammenfassung für den Probelauf: Fehler aller Arten
function M.status()
  local messages = {}
  for _, text in ipairs(M.luaErrors) do messages[#messages + 1] = text end
  for _, text in ipairs(M.violations) do messages[#messages + 1] = "Verstoß: " .. text end
  local safeErrors = 0
  for label, info in pairs(M.ns.lastErrors or {}) do
    safeErrors = safeErrors + 1
    messages[#messages + 1] = "ns.safe[" .. label .. "]: " .. tostring(type(info) == "table" and info.message or info)
  end
  return {
    luaErrors = #M.luaErrors,
    safeErrors = safeErrors,
    secretHits = M.secretHits,
    violations = #M.violations,
    messages = messages,
  }
end

function M.loadAddonFile(name, source)
  local fn, err = load(source, "@" .. name)
  if not fn then
    error(err, 0)
  end
  fn("Waymark", M.ns)
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

local noop = function() end
local frameMethods = {}
local frameDefaults = {
  GetWidth = function(self) return self._w or 100 end,
  GetHeight = function(self) return self._h or 100 end,
  GetCenter = function() return 500, 500 end,
  GetLeft = function() return 0 end,
  GetRight = function() return 100 end,
  GetTop = function() return 100 end,
  GetBottom = function() return 0 end,
  GetScale = function() return 1 end,
  GetEffectiveScale = function() return 1 end,
  GetAlpha = function() return 1 end,
  GetFrameLevel = function() return 1 end,
  GetNumPoints = function() return 1 end,
  GetPoint = function() return "CENTER", nil, "CENTER", 0, 0 end,
  GetStringWidth = function() return 50 end,
  GetStringHeight = function() return 12 end,
  GetNumChildren = function() return 0 end,
  GetNumRegions = function() return 0 end,
  GetVerticalScroll = function() return 0 end,
  GetVerticalScrollRange = function() return 0 end,
  GetChecked = function() return false end,
}

-- Echte Methoden je Frame-Art (nach bestem Wissen über die WoW-Schnittstelle). Alles andere ist ein Verstoß,
-- außer der Aufruf steht nachweislich in einem pcall (nächster Schutz im Aufrufstapel ist pcall, nicht xpcall).
local function list(text)
  local out = {}
  for name in string.gmatch(text, "%S+") do out[name] = true end
  return out
end

local function union(...)
  local out = {}
  for _, set in ipairs({ ... }) do
    for name in pairs(set) do out[name] = true end
  end
  return out
end

local REGION = list([[Show Hide IsShown IsVisible SetShown SetParent GetParent GetName SetAlpha GetAlpha SetPoint
  ClearAllPoints GetPoint GetNumPoints SetAllPoints SetSize SetWidth SetHeight GetWidth GetHeight GetCenter GetLeft
  GetRight GetTop GetBottom GetObjectType SetDrawLayer SetIgnoreParentAlpha SetIgnoreParentScale]])
local FRAME = union(REGION, list([[SetScript GetScript HookScript RegisterEvent UnregisterEvent UnregisterAllEvents
  IsEventRegistered SetFrameStrata GetFrameStrata SetFrameLevel GetFrameLevel Raise Lower SetMovable IsMovable
  SetClampedToScreen EnableMouse EnableMouseWheel RegisterForDrag StartMoving StopMovingOrSizing SetScale GetScale
  GetEffectiveScale CreateFontString CreateTexture CreateAnimationGroup SetBackdrop SetBackdropColor
  SetBackdropBorderColor SetToplevel SetID GetID IsMouseOver GetChildren GetRegions GetNumChildren GetNumRegions
  SetClipsChildren SetHitRectInsets SetResizable SetPropagateKeyboardInput SetFixedFrameStrata SetFixedFrameLevel]]))
local ALLOWED = {
  Frame = FRAME,
  Button = union(FRAME, list([[SetText GetText SetNormalFontObject SetHighlightFontObject SetDisabledFontObject
    SetFontString GetFontString RegisterForClicks Click SetNormalTexture SetPushedTexture SetHighlightTexture
    SetDisabledTexture GetNormalTexture GetPushedTexture GetHighlightTexture GetDisabledTexture Enable Disable
    IsEnabled SetEnabled LockHighlight UnlockHighlight GetTextWidth GetTextHeight]])),
  FontString = union(REGION, list([[SetText GetText SetFont SetFontObject SetJustifyH SetJustifyV SetTextColor
    SetShadowColor SetShadowOffset SetWordWrap SetMaxLines SetNonSpaceWrap GetStringWidth GetStringHeight GetFont
    SetSpacing SetFormattedText GetUnboundedStringWidth GetWrappedWidth]])),
  Texture = union(REGION, list([[SetTexture GetTexture SetColorTexture SetVertexColor SetTexCoord SetBlendMode
    SetDesaturated SetRotation SetGradient SetMask SetAtlas SetHorizTile SetVertTile]])),
  Slider = union(FRAME, list([[SetOrientation SetMinMaxValues GetMinMaxValues SetValueStep GetValueStep SetValue
    GetValue SetThumbTexture GetThumbTexture SetObeyStepOnDrag Enable Disable IsEnabled SetEnabled]])),
  ScrollFrame = union(FRAME, list([[SetScrollChild GetScrollChild SetVerticalScroll GetVerticalScroll
    GetVerticalScrollRange SetHorizontalScroll GetHorizontalScroll UpdateScrollChildRect]])),
  GameTooltip = union(FRAME, list([[SetOwner GetOwner ClearLines AddLine AddDoubleLine SetHyperlink SetBagItem SetText
    NumLines SetPadding IsOwned FadeOut SetUnit SetInventoryItem]])),
  AnimationGroup = {},
}

-- Geschützt gilt nur der direkte Aufruf pcall(obj.Methode, obj, ...) (auch über Compat.callMethod):
-- dann ist der Aufrufer der Methode pcall selbst. Ganze pcall(function() ... end)-Blöcke zählen nicht.
local function isProtected()
  local info = dbg.getinfo(3, "f")
  return info ~= nil and info.func == realPcall
end

-- Unbekannte Methoden werden immer gezählt: ungeschützt als Verstoß (M.violations), im direkten pcall
-- (auch über Compat.callMethod) in M.unknownProtected ("Frame-Art:Methode"), das der Probelauf mit einer Erlaubnisliste abgleicht.
M.unknownProtected = {}
local unknownProtectedSeen = {}

function M.forgetUnknownProtected()
  M.unknownProtected = {}
  unknownProtectedSeen = {}
end

local function unknownMethod(self, key)
  return function()
    local label = tostring(self._type) .. ":" .. key
    if isProtected() then
      if not unknownProtectedSeen[label] then
        unknownProtectedSeen[label] = true
        M.unknownProtected[#M.unknownProtected + 1] = label
      end
    else
      M.violations[#M.violations + 1] = "Unbekannte Methode " .. label
    end
  end
end

-- Hintergrund-Methoden gibt es nur an Frames, die mit einer Vorlage "...BackdropTemplate" erzeugt wurden
local BACKDROP = list("SetBackdrop SetBackdropColor SetBackdropBorderColor")

local frameMT = {
  __index = function(self, key)
    -- Methoden beginnen im Spiel mit Großbuchstaben; Felder (klein) bleiben nil
    if type(key) ~= "string" or not string.find(key, "^[A-Z]") then
      return nil
    end
    local allowed = ALLOWED[self._type] or ALLOWED.Frame
    if not allowed[key] or (BACKDROP[key] and not self._backdrop) then
      return unknownMethod(self, key)
    end
    local method = frameMethods[key]
    if method ~= nil then
      return method
    end
    return frameDefaults[key] or noop
  end,
}

local function newObject(kind, name)
  return setmetatable({
    _type = kind, _name = name, _events = {}, _scripts = {}, _shown = true, _text = "",
  }, frameMT)
end

function frameMethods:RegisterEvent(event)
  if not M.knownEvents[event] then
    error('Frame:RegisterEvent(): Attempt to register unknown event "' .. tostring(event) .. '"', 2)
  end
  self._events[event] = true
end

function frameMethods:UnregisterEvent(event) self._events[event] = nil end
function frameMethods:UnregisterAllEvents() self._events = {} end
function frameMethods:IsEventRegistered(event) return self._events[event] == true end
function frameMethods:SetScript(name, fn) self._scripts[name] = fn end
function frameMethods:GetScript(name) return self._scripts[name] end

function frameMethods:HookScript(name, fn)
  local old = self._scripts[name]
  self._scripts[name] = function(...)
    if old then old(...) end
    fn(...)
  end
end

function frameMethods:Show()
  if not self._shown then
    self._shown = true
    local handler = self._scripts.OnShow
    if handler then handler(self) end
  end
end

function frameMethods:Hide()
  if self._shown then
    self._shown = false
    local handler = self._scripts.OnHide
    if handler then handler(self) end
  end
end

function frameMethods:SetShown(shown) if shown then self:Show() else self:Hide() end end
function frameMethods:IsShown() return self._shown end
function frameMethods:IsVisible() return self._shown end
function frameMethods:GetName() return self._name end
function frameMethods:GetParent() return self._parent end
function frameMethods:SetParent(parent) self._parent = parent end
function frameMethods:SetText(text) self._text = text end
function frameMethods:GetText() return self._text end
function frameMethods:SetWidth(w) self._w = w end
function frameMethods:SetHeight(h) self._h = h end
function frameMethods:SetSize(w, h) self._w, self._h = w, h end
function frameMethods:SetWordWrap(flag) self._wordWrap = flag end
function frameMethods:SetMaxLines(n) self._maxLines = n end
function frameMethods:SetThumbTexture(tex) self._thumb = tex end
function frameMethods:SetMinMaxValues(a, b) self._min, self._max = a, b end
function frameMethods:SetValue(v) self._value = v end
function frameMethods:GetValue() return self._value or 0 end
function frameMethods:SetTexture(tex) self._texture = tex end
function frameMethods:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } end
function frameMethods:SetEnabled(flag) self._enabled = flag end
function frameMethods:IsEnabled() return self._enabled ~= false end

function frameMethods:CreateFontString(name)
  local fs = newObject("FontString", name)
  fs._parent = self
  if name then _G[name] = fs end
  return fs
end

function frameMethods:CreateTexture(name)
  local tex = newObject("Texture", name)
  tex._parent = self
  if name then _G[name] = tex end
  return tex
end

function frameMethods:CreateAnimationGroup()
  return newObject("AnimationGroup")
end

local function itemTooltipLines(id)
  local def = M.items[id]
  if not def then return {} end
  local lines = { def.name }
  for _, text in ipairs(def.tooltip or {}) do lines[#lines + 1] = text end
  if def.known and ITEM_SPELL_KNOWN then lines[#lines + 1] = ITEM_SPELL_KNOWN end
  return lines
end

local function containerItem(bag, slot)
  read()
  if (bag == -1 or bag >= 5) and not W.bankOpen then
    violation("Bank gelesen, obwohl sie zu ist (Behälter " .. tostring(bag) .. ")")
    return nil
  end
  local list = W.bags[bag]
  return list and list[slot] or nil
end

local function installTooltip(tip)
  tip._lines = {}
  tip._calls = {}
  function tip:SetOwner(owner) self._calls[#self._calls + 1] = "SetOwner" end
  function tip:AddLine(text) self._calls[#self._calls + 1] = "AddLine:" .. tostring(text) end
  function tip:SetHyperlink(link) self._calls[#self._calls + 1] = "SetHyperlink:" .. tostring(link) end
  function tip:Show() self._shown = true self._calls[#self._calls + 1] = "Show" end
  function tip:Hide() self._shown = false self._calls[#self._calls + 1] = "Hide" end
  function tip:ClearLines()
    self._calls[#self._calls + 1] = "ClearLines"
    for i = 1, self._n or 0 do
      if self._name then _G[self._name .. "TextLeft" .. i] = nil end
    end
    self._n = 0
  end
  function tip:SetBagItem(bag, slot)
    local item = containerItem(bag, slot)
    self:ClearLines()
    if not item then return end
    local lines = itemTooltipLines(item.id)
    for i, text in ipairs(lines) do
      local fs = newObject("FontString", self._name and (self._name .. "TextLeft" .. i) or nil)
      fs._text = maybeSecret(text)
      if self._name then _G[self._name .. "TextLeft" .. i] = fs end
    end
    self._n = #lines
  end
  function tip:NumLines() return self._n or 0 end
end

local function createFrame(kind, name, parent, template)
  if template and M.rejectTemplates then
    error("CreateFrame: Vorlage nicht gefunden: " .. tostring(template), 2)
  end
  local frame = newObject(kind, name)
  frame._backdrop = type(template) == "string" and string.find(template, "BackdropTemplate", 1, true) ~= nil
  frame._parent = parent
  M.frames[#M.frames + 1] = frame
  if name then _G[name] = frame end
  if kind == "GameTooltip" then installTooltip(frame) end
  return frame
end

---------------------------------------------------------------------------
-- Spielwelt
---------------------------------------------------------------------------

local function newWorld()
  return {
    player = { name = "Waldläufer", realm = "Testrealm", class = "HUNTER", level = 60, faction = "Horde", money = 123456 },
    bagSize = {}, -- [Behälter] = Plätze
    bags = {}, -- [Behälter][Platz] = { id, count, bound }
    equipped = {}, -- [Platz] = itemID
    bankOpen = false,
    mailOpen = false,
    mail = {}, -- { sender, money, items = { {id, count} } }
    skills = {}, -- { name, header, rank, max }
    reputations = {}, -- { name, factionID, standing, isHeader, hasRep }
    tradeskill = nil, -- { name, recipes = { { name, difficulty, reagents = { {id, count} } } } }
    inCombat = false,
  }
end

M.defaultEvents = {
  "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
  "GET_ITEM_INFO_RECEIVED", "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_MONEY", "PLAYER_LEVEL_UP",
  "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "MAIL_INBOX_UPDATE", "MAIL_SHOW",
  "MAIL_CLOSED", "SKILL_LINES_CHANGED", "UPDATE_FACTION", "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE",
  "TRADE_SKILL_CLOSE", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
}

function M.link(id)
  local def = M.items[id]
  local name = def and def.name or ("Gegenstand " .. tostring(id))
  return "|cffffffff|Hitem:" .. id .. "::::::::60:::::::|h[" .. name .. "]|h|r"
end

-- Legt einen Gegenstand in der Gegenstands-Datenbank an
function M.defineItem(id, def)
  local item = {
    id = id, name = "Gegenstand " .. id, quality = 1, ilvl = 1, minLevel = 0, type = "Sonstiges", subType = "",
    stack = 1, equipLoc = "", texture = 100000 + id, sellPrice = 0, classID = 15, subclassID = 0, bindType = 0,
    stats = {}, tooltip = nil, known = false, startsQuest = nil,
  }
  for key, value in pairs(def or {}) do item[key] = value end
  M.items[id] = item
  return item
end

-- Stellt einen Gegenstand auf einen Platz (Bank-Behälter nur, wenn die Bank offen ist, lesbar)
function M.put(bag, slot, id, count, extra)
  W.bags[bag] = W.bags[bag] or {}
  W.bags[bag][slot] = { id = id, count = count or 1, bound = extra and extra.bound or false }
  if (W.bagSize[bag] or 0) < slot then W.bagSize[bag] = slot end
end

function M.removeItem(bag, slot)
  if W.bags[bag] then W.bags[bag][slot] = nil end
end

function M.addMail(mail)
  W.mail[#W.mail + 1] = { sender = mail.sender or "Kaufhaus", money = mail.money or 0, items = mail.items or {} }
end

function M.openBank()
  W.bankOpen = true
  M.fire("BANKFRAME_OPENED")
end

function M.closeBank()
  W.bankOpen = false
  M.fire("BANKFRAME_CLOSED")
end

function M.openMail()
  W.mailOpen = true
  M.fire("MAIL_SHOW")
  M.fire("MAIL_INBOX_UPDATE")
end

function M.closeMail()
  W.mailOpen = false
  M.fire("MAIL_CLOSED")
end

function M.openTradeSkill(name, recipes, flags)
  W.tradeskill = { name = name, recipes = recipes }
  for key, value in pairs(flags or {}) do W.tradeskill[key] = value end
  M.fire("TRADE_SKILL_SHOW")
  M.fire("TRADE_SKILL_LIST_UPDATE")
end

function M.closeTradeSkill()
  W.tradeskill = nil
  M.fire("TRADE_SKILL_CLOSE")
end

-- Ein Gegenstand ist "noch nicht geladen" (GetItemInfo liefert nil), bis deliverItem ihn nachliefert
function M.setItemMissing(id, missing)
  M.missing[id] = missing or nil
end

function M.deliverItem(id)
  M.missing[id] = nil
  M.fire("GET_ITEM_INFO_RECEIVED", id, true)
end

function M.addAddon(name)
  M.loaded[name] = true
end

function M.enableAuctionator(prices, failing)
  M.loaded["Auctionator"] = true
  _G.Auctionator = { API = { v1 = { GetAuctionPriceByItemID = function(_, id)
    if failing then error("Auctionator: Datenbank noch nicht bereit") end
    return prices and prices[id] or nil
  end } } }
end

-- Zurück zum Standard-Jäger (nach M.newCharacter), Gegenstände und Taschen werden neu gesetzt
function M.switchToHunter()
  M.defaultWorld(M.variant)
end

-- Neuer Charakter (leere Taschen, leere Bank, leere Post, keine Berufe)
function M.newCharacter(def)
  local keepItems = W
  W = newWorld()
  M.world = W
  W.player.name = def.name or "Zweitchar"
  W.player.realm = def.realm or keepItems.player.realm
  W.player.class = def.class or "WARRIOR"
  W.player.level = def.level or 30
  W.player.money = def.money or 1000
  W.bagSize[0] = 16
  M.setupSkills()
end

function M.setupSkills()
  W.skills = {
    { name = "Berufe", header = true },
    { name = "Schmiedekunst", rank = 120, max = 150 },
    { name = "Kräuterkunde", rank = 75, max = 150 },
    { name = "Sekundäre Fertigkeiten", header = true },
    { name = "Angeln", rank = 30, max = 75 },
    { name = "Waffenfertigkeiten", header = true },
    { name = "Bögen", rank = 100, max = 300 },
  }
end

function M.defaultItems()
  local d = M.defineItem
  d(1001, { name = "Wolfsjäger-Bogen", quality = 3, ilvl = 45, minLevel = 38, type = "Waffe", subType = "Bögen",
    equipLoc = "INVTYPE_RANGED", classID = 2, subclassID = 2, sellPrice = 15000, bindType = 2,
    stats = { ITEM_MOD_AGILITY_SHORT = 14, ITEM_MOD_STAMINA_SHORT = 8 } })
  d(1002, { name = "Alter Bogen", quality = 2, ilvl = 20, minLevel = 15, type = "Waffe", subType = "Bögen",
    equipLoc = "INVTYPE_RANGED", classID = 2, subclassID = 2, sellPrice = 500,
    stats = { ITEM_MOD_AGILITY_SHORT = 5 } })
  d(1003, { name = "Lederhelm", quality = 2, ilvl = 30, minLevel = 25, type = "Rüstung", subType = "Leder",
    equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 2, sellPrice = 1200,
    stats = { ITEM_MOD_AGILITY_SHORT = 7, ITEM_MOD_STAMINA_SHORT = 6 } })
  d(2001, { name = "Rezept: Eisenschwert", quality = 1, type = "Rezept", subType = "Schmiedekunst",
    classID = 9, subclassID = 4, tooltip = { "Erfordert Schmiedekunst (50)" } })
  d(2002, { name = "Rezept: Bronzedolch", quality = 1, type = "Rezept", subType = "Schmiedekunst",
    classID = 9, subclassID = 4, known = true, tooltip = { "Erfordert Schmiedekunst (30)" } })
  d(3001, { name = "Verschmutzter Brief", quality = 1, startsQuest = 777, sellPrice = 80000 })
  d(3002, { name = "Zerknitterte Karte", quality = 1, startsQuest = 778 })
  d(4001, { name = "Seidenballen", quality = 2, sellPrice = 50000, stack = 20, subType = "Stoff", classID = 7 })
  d(4002, { name = "Gebundener Edelstein", quality = 3, sellPrice = 90000, bindType = 1 })
  d(5001, { name = "Zerfetzter Lumpen", quality = 0, sellPrice = 20 })
  d(6001, { name = "Eisenerz", quality = 1, sellPrice = 100, stack = 20, classID = 7 })
  d(6002, { name = "Grobes Schleifmittel", quality = 1, sellPrice = 40, stack = 20, classID = 7 })
  M.activeQuests = { [778] = true }
end

-- Die Standard-Welt: ein Jäger mit etwas Ausrüstung und Taschen
function M.defaultWorld(variant)
  W = newWorld()
  M.world = W
  M.defaultItems()
  W.bagSize[0] = 16
  W.bagSize[1] = 8
  M.put(0, 1, 1001, 1)
  M.put(0, 2, 2001, 1)
  M.put(0, 3, 3001, 1)
  M.put(0, 4, 4001, 5)
  M.put(0, 5, 5001, 3)
  M.put(0, 6, 2002, 1)
  M.put(1, 1, 6001, 12)
  M.put(1, 2, 3002, 1)
  W.equipped[1] = 1003
  W.equipped[18] = 1002
  M.setupSkills()
  W.reputations = {
    { name = "Horde", isHeader = true, hasRep = false },
    { name = "Orgrimmar", factionID = 76, standing = 5 },
    { name = "Dunkelmond-Jahrmarkt", factionID = 909, standing = 4 },
  }
  -- Bank: neue Bank mit Reitern (modern) oder klassische Bank (alt)
  if variant == "modern" then
    W.bagSize[6], W.bagSize[7], W.bagSize[8] = 8, 8, 8
    M.put(6, 1, 4002, 1, { bound = true })
    M.put(7, 2, 6001, 20)
  else
    W.bagSize[-1], W.bagSize[5], W.bagSize[6] = 28, 8, 8
    M.put(-1, 1, 4002, 1, { bound = true })
    M.put(5, 2, 6001, 20)
  end
end

---------------------------------------------------------------------------
-- Spiel-Funktionen
---------------------------------------------------------------------------

local function itemIDOf(x)
  if type(x) == "number" then return x end
  if type(x) == "string" then
    return tonumber(x) or tonumber(string.match(x, "item:(%d+)"))
  end
  return nil
end

local function installIdentity()
  function UnitName() read() return W.player.name end
  function GetRealmName() read() return W.player.realm end
  function UnitClass() read() return W.player.class, W.player.class, 3 end
  function UnitLevel() read() return W.player.level end
  function UnitFactionGroup() read() return W.player.faction, W.player.faction end
  function GetMoney() read() return maybeSecret(W.player.money) end
end

local function installCommon()
  installIdentity()
  createFrame("GameTooltip", "GameTooltip")
  function InCombatLockdown() return W.inCombat end
  function GetLocale() return M.locale or "deDE" end
  function GetBuildInfo() return "1.60.1", "99999", "Nov 1 2026", 16001 end

  function GetInventoryItemID(_, slot) read() return W.equipped[slot] end
  function GetInventoryItemLink(_, slot)
    read()
    local id = W.equipped[slot]
    if not id then return nil end
    return maybeSecret(M.link(id))
  end

  -- Post (nur am offenen Briefkasten)
  ATTACHMENTS_MAX_RECEIVE = 16
  function GetInboxNumItems()
    read()
    if not W.mailOpen then violation("Post gelesen, obwohl der Briefkasten zu ist") end
    return #W.mail, #W.mail
  end
  function GetInboxHeaderInfo(i)
    read()
    local mail = W.mail[i]
    if not mail then return nil end
    return "icon", "stationery", mail.sender, "Betreff", mail.money, 0, 5, maybeSecret((#mail.items > 0) and #mail.items or nil), false
  end
  function GetInboxItem(i, j)
    read()
    local mail = W.mail[i]
    local entry = mail and mail.items[j]
    if not entry then return nil end
    local def = M.items[entry.id] or {}
    return def.name, entry.id, def.texture, entry.count or 1, def.quality or 1, true
  end
  function GetInboxItemLink(i, j)
    read()
    local mail = W.mail[i]
    local entry = mail and mail.items[j]
    if not entry then return nil end
    return M.link(entry.id)
  end

  ITEM_MIN_SKILL = "Erfordert %s (%d)"
  LOCALIZED_CLASS_NAMES_MALE = { HUNTER = "Jäger", WARRIOR = "Krieger" }
  M.cursor = { 500, 500 }
  function GetCursorPosition() return M.cursor[1], M.cursor[2] end
  function OpenAllBags() M.bagsOpened = (M.bagsOpened or 0) + 1 end
  Minimap = createFrame("Frame", "Minimap")
  TRADE_SKILLS = "Berufe"
  SECONDARY_SKILLS = "Sekundäre Fertigkeiten"
  ITEM_SPELL_KNOWN = "Bereits bekannt"
  NUM_BAG_SLOTS = 4
  GetSavedInstanceInfo = function() read() return nil end
end

-- Daten, die beide Fassungen aus denselben Quellen schöpfen
local function containerInfo(bag, slot)
  local item = containerItem(bag, slot)
  if not item then return nil end
  local def = M.items[item.id] or {}
  return item, def
end

local function itemInfoValues(x)
  read()
  local id = itemIDOf(x)
  local def = M.items[id]
  if not def or M.missing[id] then return nil end
  return maybeSecret(def.name), M.link(id), def.quality, def.ilvl, def.minLevel, def.type, def.subType, def.stack,
    def.equipLoc, def.texture, def.sellPrice, def.classID, def.subclassID, def.bindType
end

-- Fertigkeiten, wie sie das Fenster zeigt: Zeilen unter zugeklappten Kopfzeilen fehlen (W.collapsed[Kopfzeile] = true)
local function visibleSkills()
  local out, hidden = {}, false
  for _, skill in ipairs(W.skills) do
    if skill.header then
      hidden = W.collapsed and W.collapsed[skill.name] == true
      out[#out + 1] = skill
    elseif not hidden then
      out[#out + 1] = skill
    end
  end
  return out
end

local function headerFlag(skill, alt)
  if M.opts.secretHeaders then return M.secret() end
  if alt then return skill.header and 1 or nil end
  return skill.header == true
end

local function installModern(opts)
  C_Container = {
    GetContainerNumSlots = function(bag)
      read()
      if (bag == -1 or bag >= 5) and not W.bankOpen then
        violation("Bank-Plätze gelesen, obwohl die Bank zu ist (Behälter " .. tostring(bag) .. ")")
      end
      return W.bagSize[bag] or 0
    end,
    GetContainerItemInfo = function(bag, slot)
      local item, def = containerInfo(bag, slot)
      if not item then return nil end
      return {
        iconFileID = def.texture, stackCount = maybeSecret(item.count), isLocked = false, quality = def.quality,
        isReadable = false, hasLoot = false, hyperlink = maybeSecret(M.link(item.id)), isFiltered = false,
        hasNoValue = false, itemID = item.id, isBound = M.boundValue(item),
      }
    end,
    GetContainerItemQuestInfo = function(bag, slot)
      local item, def = containerInfo(bag, slot)
      if not item then return {} end
      local questID = def.startsQuest
      return { isQuestItem = questID ~= nil or def.questItem == true, questID = questID, isActive = questID ~= nil and M.activeQuests[questID] == true }
    end,
    SetItemSearch = function(text) M.itemSearch = text end,
  }
  C_Item = {
    GetItemInfo = itemInfoValues,
    GetItemStats = function(link)
      read()
      if M.missing[itemIDOf(link)] then return nil end
      local def = M.items[itemIDOf(link)]
      if def and def.statsMissing then return nil end
      local out = {}
      for key, value in pairs(def and def.stats or {}) do out[key] = value end
      return out
    end,
    GetItemIconByID = function(id) read() local def = M.items[id] return def and def.texture or nil end,
  }
  C_AddOns = { IsAddOnLoaded = function(name) return M.loaded[name] == true end }
  C_TooltipInfo = {
    GetBagItem = function(bag, slot)
      local item = containerItem(bag, slot)
      if not item then return nil end
      local lines = {}
      for i, text in ipairs(itemTooltipLines(item.id)) do lines[i] = { leftText = maybeSecret(text) } end
      return { lines = lines }
    end,
  }
  C_Reputation = {
    GetNumFactions = function() read() return #W.reputations end,
    GetFactionDataByIndex = function(i)
      read()
      local f = W.reputations[i]
      if not f then return nil end
      return { name = f.name, factionID = f.factionID, reaction = maybeSecret(f.standing), isHeader = f.isHeader == true,
        isHeaderWithRep = f.hasRep == true }
    end,
  }
  Enum = {
    BagIndex = { Backpack = 0, CharacterBankTab_1 = 6, CharacterBankTab_2 = 7, CharacterBankTab_3 = 8 },
    PlayerInteractionType = { Banker = 8, MailInfo = 17 },
    TradeskillRelativeDifficulty = { Optimal = 0, Medium = 1, Easy = 2, Trivial = 3 },
  }
  C_QuestLog = {
    IsQuestFlaggedCompleted = function(id) read() return M.completedQuests[id] == true end,
    GetTitleForQuestID = function(id) read() return M.questTitles[id] end,
  }
  C_Secrets = { HasSecretRestrictions = function() return false end }
  C_RaidLocks = { IsEncounterComplete = noop }
  C_LegacySystem = { GetState = noop, Reset = noop }
  C_CampX = { Ping = noop }
  ToggleLegacySystemUI = noop
  WOW_PROJECT_ID = 99

  -- Berufsfenster (neue Fassung)
  local difficulty = { orange = 0, yellow = 1, green = 2, gray = 3 }
  C_TradeSkillUI = {
    IsTradeSkillLinked = function() return W.tradeskill ~= nil and W.tradeskill.linked == true end,
    IsTradeSkillGuild = function() return W.tradeskill ~= nil and W.tradeskill.guild == true end,
    GetBaseProfessionInfo = function() return W.tradeskill and { professionName = W.tradeskill.name } or {} end,
    GetAllRecipeIDs = function()
      read()
      local ids = {}
      for i in ipairs(W.tradeskill and W.tradeskill.recipes or {}) do ids[i] = 1000 + i end
      return ids
    end,
    GetRecipeInfo = function(recipeID)
      read()
      local recipe = W.tradeskill and W.tradeskill.recipes[recipeID - 1000]
      if not recipe then return nil end
      return { recipeID = recipeID, name = recipe.name, learned = true, relativeDifficulty = difficulty[recipe.difficulty] }
    end,
    GetRecipeSchematic = function(recipeID)
      read()
      local recipe = W.tradeskill and W.tradeskill.recipes[recipeID - 1000]
      local slots = {}
      for _, reagent in ipairs(recipe and recipe.reagents or {}) do
        slots[#slots + 1] = { reagentType = 1, quantityRequired = reagent.count,
          reagents = { reagent.noLink and {} or { itemID = reagent.id } } }
      end
      -- ein Zusatzplatz, den Waymark ignorieren muss
      slots[#slots + 1] = { reagentType = 0, quantityRequired = 1, reagents = { { itemID = 6002 } } }
      return { reagentSlotSchematics = slots }
    end,
  }

  -- Berufe: Auswahl der Quelle
  local prof = opts.profApi or "skillinfo"
  if prof == "skillinfo" then
    C_SkillInfo = {
      GetNumSkillLines = function() read() return #visibleSkills() end,
      GetSkillLineInfo = function(i)
        read()
        local s = visibleSkills()[i]
        if not s then return nil end
        return { skillLineName = s.name, isHeader = headerFlag(s), skillLineRank = maybeSecret(s.rank), skillLineMaxRank = s.max }
      end,
    }
  end
end

local function installAlt(opts)
  function GetContainerNumSlots(bag)
    read()
    if (bag == -1 or bag >= 5) and not W.bankOpen then
      violation("Bank-Plätze gelesen, obwohl die Bank zu ist (Behälter " .. tostring(bag) .. ")")
    end
    return W.bagSize[bag] or 0
  end
  function GetContainerItemInfo(bag, slot)
    local item, def = containerInfo(bag, slot)
    if not item then return nil end
    return def.texture, maybeSecret(item.count), false, def.quality, false, false, maybeSecret(M.link(item.id)), false,
      false, item.id, M.boundValue(item)
  end
  function GetContainerItemQuestInfo(bag, slot)
    local item, def = containerInfo(bag, slot)
    if not item then return nil end
    local questID = def.startsQuest
    return questID ~= nil or def.questItem == true, questID, questID ~= nil and M.activeQuests[questID] == true
  end
  function SetItemSearch(text) M.itemSearch = text end
  function IsQuestFlaggedCompleted(id) read() return M.completedQuests[id] == true end
  GetItemInfo = itemInfoValues
  function GetItemStats(link, stats)
    read()
    if M.missing[itemIDOf(link)] then return nil end
    local def = M.items[itemIDOf(link)]
    if def and def.statsMissing then return nil end
    stats = stats or {}
    for key, value in pairs(def and def.stats or {}) do stats[key] = value end
    return stats
  end
  function GetItemIcon(id) read() local def = M.items[id] return def and def.texture or nil end
  function IsAddOnLoaded(name) return M.loaded[name] == true end
  function GetNumFactions() read() return #W.reputations end
  function GetFactionInfo(i)
    read()
    local f = W.reputations[i]
    if not f then return nil end
    return f.name, "", maybeSecret(f.standing), 0, 1000, 0, false, false, f.isHeader and 1 or nil, false, f.hasRep == true,
      false, false, f.factionID
  end

  -- Berufsfenster (alte Fassung); Eintrag 1 ist eine Kopfzeile, die Waymark überspringen muss
  local names = { orange = "optimal", yellow = "medium", green = "easy", gray = "trivial" }
  function IsTradeSkillLinked() return W.tradeskill ~= nil and W.tradeskill.linked == true end
  function IsTradeSkillGuild() return W.tradeskill ~= nil and W.tradeskill.guild == true end
  function GetTradeSkillLine() return W.tradeskill and W.tradeskill.name or nil, 1, 300 end
  function GetNumTradeSkills()
    read()
    return W.tradeskill and (#W.tradeskill.recipes + 1) or 0
  end
  function GetTradeSkillInfo(i)
    read()
    if not W.tradeskill then return nil end
    if i == 1 then return "Kopfzeile", "header" end
    local recipe = W.tradeskill.recipes[i - 1]
    if not recipe then return nil end
    return recipe.name, names[recipe.difficulty], 1
  end
  function GetTradeSkillNumReagents(i)
    read()
    local recipe = W.tradeskill and W.tradeskill.recipes[i - 1]
    return recipe and #recipe.reagents or 0
  end
  function GetTradeSkillReagentInfo(i, j)
    read()
    local recipe = W.tradeskill and W.tradeskill.recipes[i - 1]
    local reagent = recipe and recipe.reagents[j]
    if not reagent then return nil end
    local def = M.items[reagent.id] or {}
    return def.name, def.texture, reagent.count, 0
  end
  function GetTradeSkillReagentItemLink(i, j)
    read()
    local recipe = W.tradeskill and W.tradeskill.recipes[i - 1]
    local reagent = recipe and recipe.reagents[j]
    if reagent and reagent.noLink then return nil end
    return reagent and M.link(reagent.id) or nil
  end

  local prof = opts.profApi or "skilllines"
  if prof == "skilllines" then
    function GetNumSkillLines() read() return #visibleSkills() end
    function GetSkillLineInfo(i)
      read()
      local s = visibleSkills()[i]
      if not s then return nil end
      return s.name, headerFlag(s, true), true, maybeSecret(s.rank or 0), 0, 0, s.max or 0
    end
  end
end

local function installProfessionsList()
  -- Retail-artige Berufe-Funktionen: Positionen in der Liste der echten Berufe
  local function professionRows()
    local rows, inProf = {}, false
    for _, s in ipairs(W.skills) do
      if s.header then
        inProf = (s.name == TRADE_SKILLS or s.name == SECONDARY_SKILLS)
      elseif inProf then
        rows[#rows + 1] = s
      end
    end
    return rows
  end
  function GetProfessions()
    read()
    local rows = professionRows()
    return rows[1] and 1 or nil, rows[2] and 2 or nil, nil, rows[3] and 3 or nil, nil
  end
  function GetProfessionInfo(i)
    read()
    local s = professionRows()[i]
    if not s then return nil end
    return s.name, "icon", maybeSecret(s.rank), s.max, 0, 0, 0, 0
  end
end

local function installIssecret()
  function issecretvalue(v) return secretSet[v] == true end
end

---------------------------------------------------------------------------
-- Einrichten
---------------------------------------------------------------------------

function M.setup(variant, opts)
  opts = opts or {}
  M.variant, M.opts = variant, opts
  M.locale = opts.locale or "deDE"
  M.rejectTemplates = false

  -- Lua-5.1-Globale bereitstellen, die fengari (Lua 5.3) anders hat
  unpack = unpack_
  loadstring = load
  date = function(fmt, t) return osdate(fmt, t) end
  -- Besonderheiten von Lua 5.3 und Bibliotheken, die es im Spiel nicht gibt, entfernen,
  -- damit Addon-Code, der sie nutzt, im Probelauf auffällt
  table.unpack, table.pack, table.move = nil, nil, nil
  math.tointeger, math.type, math.ult = nil, nil, nil
  string.pack, string.unpack, string.packsize = nil, nil, nil
  utf8, os, io, debug, require, package, dofile, loadfile = nil, nil, nil, nil, nil, nil, nil, nil

  function print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    M.chat[#M.chat + 1] = table.concat(parts, " ")
  end
  function GetTime() return M.clockMs / 1000 end
  function time() return M.epoch + floor(M.clockMs / 1000) end
  CreateFrame = createFrame
  SlashCmdList = {}
  UIParent = createFrame("Frame", "UIParent")
  UISpecialFrames = {}
  DEFAULT_CHAT_FRAME = createFrame("Frame", "DEFAULT_CHAT_FRAME")
  function DEFAULT_CHAT_FRAME:AddMessage(text) print(text) end

  -- Welt und Gegenstände
  M.items = {}
  M.missing = {}
  M.loaded = {}
  M.defaultWorld(variant)
  if opts.itemsLoaded == false then
    for id in pairs(M.items) do M.missing[id] = true end
  end

  -- Ereignisse, die es gibt
  M.knownEvents = {}
  for _, event in ipairs(M.defaultEvents) do M.knownEvents[event] = true end

  if variant == "nothing" then
    -- fast nichts: nur Namen, Rahmen, Chat, time und Slash. Kein Zeitgeber, keine Vorlagen.
    installIdentity()
    M.rejectTemplates = true
    M.knownEvents = { ADDON_LOADED = true, PLAYER_LOGIN = true, PLAYER_ENTERING_WORLD = true }
    return
  end

  installCommon()
  installIssecret()
  C_Timer = { After = function(seconds, fn)
    M.timerSeq = M.timerSeq + 1
    M.timers[#M.timers + 1] = { due = M.clockMs + floor(seconds * 1000 + 0.5), fn = fn, seq = M.timerSeq }
  end }

  if variant == "modern" then
    installModern(opts)
    if opts.profApi == "professions" then installProfessionsList() end
  else
    installAlt(opts)
    NUM_BANKBAGSLOTS = 6
    -- in der alten Fassung gibt es einige Ereignisse nicht
    M.knownEvents.PLAYERBANKSLOTS_CHANGED = nil
    M.knownEvents.TRADE_SKILL_LIST_UPDATE = nil
    M.knownEvents.PLAYER_INTERACTION_MANAGER_FRAME_SHOW = nil
    M.knownEvents.PLAYER_INTERACTION_MANAGER_FRAME_HIDE = nil
    if opts.profApi == "professions" then installProfessionsList() end
  end
end
