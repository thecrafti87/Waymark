-- wow-mock.lua: nachgebaute Spiel-Schnittstelle für den Probelauf (läuft in fengari, Lua 5.3).
-- Nur für die Entwicklung, kommt nie ins Paket.
--
-- Ablauf (aus smoke.mjs):
--   Mock.setup("modern" | "alt" | "nothing", { secrets = false, itemsLoaded = true, profApi = ..., locale = "deDE" })
--   Mock.loadAddonFile(name, quelltext)   -- jede Addon-Datei bekommt ("GoalHub", Mock.ns)
--   Mock.login()                          -- ADDON_LOADED, PLAYER_LOGIN, PLAYER_ENTERING_WORLD
--   Mock.fire(...), Mock.advance(s), Mock.slash("/goalhub ..."), Mock.status(), Mock.json(wert)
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
M.units = {} -- 0.12.2: Einheiten (target, mouseover) für UnitName/UnitGUID/UnitCreatureType
M.secretHits = 0 -- zählt jede unerlaubte Operation mit einem geheimen Wert
M.luaErrors = {} -- Fehler, die aus Ereignis-Behandlern, Zeitgebern oder Slash-Befehlen nach außen drangen
M.violations = {} -- z. B. Bank gelesen, obwohl sie zu ist
M.frames = {}
M.hwDepth = 0 -- > 0 nur innerhalb eines echten Klicks/Tastendrucks (Zeitgeber erben es NICHT): so erkennt der Probelauf Einstellen ohne Hardware-Ereignis
M.clickDepth = 0 -- > 0, solange ein OnClick-Behandler (oder ein von ihm vorgemerkter Zeitgeber) läuft
M.changes = {} -- jeder verändernde Aufruf: { name, click, combat }
M.changeCount = {} -- je Name gezählt
M.forbidden = {} -- Aufrufe, die nie vorkommen dürfen (SendMail, DeleteCursorItem ...)
M.forbiddenCount = {}
M.sold = {} -- tatsächlich verkaufte Gegenstände { id, count, quality }
M.bought = {} -- gekaufte { id, count }
M.timers = {}
M.timerSeq = 0
M.clockMs = 0
M.epoch = 1700000000
M.items = {}
M.missing = {} -- [id] = true: Gegenstand "noch nicht geladen"
M.loaded = {} -- geladene Addons
M.activeQuests = {}
M.completedQuests = {}
M.loadedQuests = {}
M.requestedCount = {}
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

-- Führt einen Slash-Befehl aus, z. B. Mock.slash("/goalhub diagnose"). Liefert true, wenn er bekannt war.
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
  M.fire("ADDON_LOADED", "GoalHub")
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
  -- Kein GetTime()-Wert darf in GoalHubDB landen (GetTime liegt bewusst weit von time() entfernt)
  local leaks = {}
  local seen = {}
  local function walk(t, path)
    if seen[t] then return end
    seen[t] = true
    for k, v in pairs(t) do
      if type(v) == "number" and v > 7650000 and v < 7800000 then leaks[#leaks + 1] = path .. "." .. tostring(k) end
      if type(v) == "table" then walk(v, path .. "." .. tostring(k)) end
    end
  end
  if type(GoalHubDB) == "table" then walk(GoalHubDB, "db") end
  for _, text in ipairs(leaks) do messages[#messages + 1] = "GetTime-Wert gespeichert: " .. text end
  return {
    timeLeaks = #leaks,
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
  fn("GoalHub", M.ns)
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
  SetClampedToScreen EnableMouse EnableMouseWheel RegisterForDrag StartMoving StopMovingOrSizing SetUserPlaced SetScale GetScale
  GetEffectiveScale CreateFontString CreateTexture CreateAnimationGroup SetBackdrop SetBackdropColor
  SetBackdropBorderColor SetToplevel SetID GetID IsMouseOver GetChildren GetRegions GetNumChildren GetNumRegions
  SetClipsChildren SetHitRectInsets SetResizable SetPropagateKeyboardInput SetFixedFrameStrata SetFixedFrameLevel
  CreateMaskTexture SetClampRectInsets]]))
local ALLOWED = {
  Frame = FRAME,
  Button = union(FRAME, list([[SetText GetText SetNormalFontObject SetHighlightFontObject SetDisabledFontObject
    SetFontString GetFontString RegisterForClicks Click SetNormalTexture SetPushedTexture SetHighlightTexture
    SetDisabledTexture GetNormalTexture GetPushedTexture GetHighlightTexture GetDisabledTexture Enable Disable
    IsEnabled SetEnabled LockHighlight UnlockHighlight GetTextWidth GetTextHeight SetMotionScriptsWhileDisabled
    SetAttribute GetAttribute]])),
  FontString = union(REGION, list([[SetText GetText SetFont SetFontObject SetJustifyH SetJustifyV SetTextColor
    SetShadowColor SetShadowOffset SetWordWrap SetMaxLines SetNonSpaceWrap GetStringWidth GetStringHeight GetFont
    SetSpacing SetFormattedText GetUnboundedStringWidth GetWrappedWidth]])),
  Texture = union(REGION, list([[SetTexture GetTexture SetColorTexture SetVertexColor SetTexCoord GetTexCoord SetBlendMode
    SetDesaturated SetRotation SetGradient SetGradientAlpha SetMask SetAtlas SetHorizTile SetVertTile
    AddMaskTexture CreateAnimationGroup SetSnapToPixelGrid SetTexelSnappingBias]])),
  Slider = union(FRAME, list([[SetOrientation SetMinMaxValues GetMinMaxValues SetValueStep GetValueStep SetValue
    GetValue SetThumbTexture GetThumbTexture SetObeyStepOnDrag Enable Disable IsEnabled SetEnabled]])),
  ScrollFrame = union(FRAME, list([[SetScrollChild GetScrollChild SetVerticalScroll GetVerticalScroll
    GetVerticalScrollRange SetHorizontalScroll GetHorizontalScroll UpdateScrollChildRect]])),
  GameTooltip = union(FRAME, list([[SetOwner GetOwner ClearLines AddLine AddDoubleLine SetHyperlink SetBagItem SetText
    NumLines SetPadding IsOwned FadeOut SetUnit SetInventoryItem GetItem]])),
  CheckButton = union(FRAME, list([[SetText GetText SetNormalFontObject SetHighlightFontObject SetDisabledFontObject
    SetFontString GetFontString RegisterForClicks Click SetNormalTexture SetPushedTexture SetHighlightTexture
    SetDisabledTexture GetNormalTexture GetPushedTexture GetHighlightTexture GetDisabledTexture Enable Disable
    IsEnabled SetEnabled LockHighlight UnlockHighlight GetTextWidth GetTextHeight SetChecked GetChecked
    SetCheckedTexture GetCheckedTexture SetDisabledCheckedTexture SetAttribute GetAttribute]])),
  EditBox = union(FRAME, list([[SetText GetText SetFocus ClearFocus HasFocus HighlightText SetCursorPosition SetAutoFocus SetFontObject
    SetMaxLetters SetTextInsets Insert SetMultiLine SetEnabled IsEnabled]])),
  AnimationGroup = list([[CreateAnimation Play Stop Pause IsPlaying SetToFinalAlpha SetLooping SetScript]]),
  Animation = list([[SetFromAlpha SetToAlpha SetDuration SetOrder SetSmoothing SetStartDelay SetOffset]]),
}
-- 3D-Modell (0.8.0): SetUnit erst nach OnShow, RefreshUnit bei Änderungen, Drehen und Zoom
ALLOWED.PlayerModel = union(FRAME, list([[SetUnit RefreshUnit SetRotation GetRotation SetPortraitZoom SetPosition SetModelScale
  SetCamera ClearModel SetFacing GetFacing]]))
-- Fortschrittsbalken (kein Teil der Prüfungen: das Addon baut bisher keinen; der Frame-Spiegel kennt ihn)
ALLOWED.StatusBar = union(FRAME, list([[SetStatusBarTexture GetStatusBarTexture SetStatusBarColor SetMinMaxValues
  GetMinMaxValues SetValue GetValue SetOrientation SetValueStep SetReverseFill SetFillStyle]]))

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
    -- Fassungen des Spiels, in denen es eine Methode nicht gibt (Mock.missingMethods["Texture:SetGradient"] = true): sie ist dann nil
    if M.missingMethods and M.missingMethods[tostring(self._type) .. ":" .. key] then
      return nil
    end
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
  local object = setmetatable({
    _type = kind, _name = name, _events = {}, _scripts = {}, _shown = true, _text = "",
  }, frameMT)
  if M.capture then
    M.seq = M.seq + 1
    object._seq = M.seq
  end
  return object
end

function frameMethods:RegisterEvent(event)
  if not M.knownEvents[event] then
    error('Frame:RegisterEvent(): Attempt to register unknown event "' .. tostring(event) .. '"', 2)
  end
  self._events[event] = true
end

-- 0.31.0 (Klippen-Hilfe): Attribute sicherer Knöpfe. Im Kampf dürfen sie nicht gesetzt werden (das Spiel sperrt es); jeder Aufruf wird gezählt.
function frameMethods:SetAttribute(key, value)
  self._attrs = self._attrs or {}
  self._attrs[key] = value
  M.attrCalls = (M.attrCalls or 0) + 1
  if self._secure and W.inCombat then
    violation("SetAttribute im Kampf an " .. tostring(self._name))
  end
end
function frameMethods:GetAttribute(key) return self._attrs and self._attrs[key] end

function frameMethods:UnregisterEvent(event) self._events[event] = nil end
function frameMethods:UnregisterAllEvents() self._events = {} end
function frameMethods:IsEventRegistered(event) return self._events[event] == true end
-- OnClick-Behandler laufen mit gesetztem Klick-Merker. Das ist unabhängig von der eigenen Klick-Hülle von GoalHub:
-- so erkennt der Probelauf verändernde Aufrufe, die nicht aus einem Klick stammen.
local function clickWrap(fn)
  return function(...)
    M.clickDepth = M.clickDepth + 1
    M.hwDepth = M.hwDepth + 1
    local ok, err = realPcall(fn, ...)
    M.hwDepth = M.hwDepth - 1
    M.clickDepth = M.clickDepth - 1
    if not ok then error(err, 0) end
  end
end

function frameMethods:SetScript(name, fn)
  if name == "OnClick" and type(fn) == "function" then
    self._scripts[name] = clickWrap(fn)
  else
    self._scripts[name] = fn
  end
end
function frameMethods:GetScript(name) return self._scripts[name] end

function frameMethods:HookScript(name, fn)
  local old = self._scripts[name]
  self._scripts[name] = function(...)
    if old then old(...) end
    fn(...)
  end
end

-- Einfaches Modell: ein als Überlagerung gebautes Feld (Strata DIALOG) muss EnableMouse(true) erhalten haben,
-- sobald es gezeigt wird, sonst gehen Klicks hindurch.
local function checkOverlay(frame)
  if frame._strata == "DIALOG" and frame._shown and not frame._mouse then
    M.violations[#M.violations + 1] = "Überlagerung ohne EnableMouse(true) gezeigt: " .. tostring(frame._name or frame._type)
  end
end

function frameMethods:EnableMouse(flag) self._mouse = flag and true or false end
function frameMethods:SetFrameStrata(strata) self._strata = strata end

function frameMethods:Show()
  if not self._shown or self._strata == "DIALOG" then
    self._shown = true
    self._shownOnce = true
    checkOverlay(self)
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

function frameMethods:SetScale(scale) self._scale = scale end
function frameMethods:GetScale() return self._scale or 1 end
function frameMethods:SetShown(shown) if shown then self:Show() else self:Hide() end end
function frameMethods:IsShown() return self._shown end
function frameMethods:IsVisible()
  if not self._shown then return false end
  local parent = self._parent
  if type(parent) == "table" and parent ~= self and parent.IsVisible then return parent:IsVisible() end
  return true
end
function frameMethods:GetName() return self._name end
function frameMethods:GetParent() return self._parent end
function frameMethods:SetParent(parent) self._parent = parent end
-- 0.16.0: das Scroll-Kind merken (Spiegel: es sitzt im Spiel oben links im ScrollFrame, auch ohne eigenen Anker)
function frameMethods:SetScrollChild(child) self._scrollChild = child end
function frameMethods:GetScrollChild() return self._scrollChild end
function frameMethods:SetMaxLetters(n) self._maxLetters = n end
local function clip(self, text)
  -- Wie im Spiel: ein Eingabefeld nimmt höchstens SetMaxLetters Zeichen an (hier Bytes, die Prüfungen nutzen großzügige Grenzen)
  if self._type == "EditBox" and self._maxLetters and self._maxLetters > 0 and type(text) == "string" and #text > self._maxLetters then
    return string.sub(text, 1, self._maxLetters)
  end
  return text
end
function frameMethods:SetText(text)
  local old = self._text
  text = clip(self, text)
  self._text = text
  -- Wie im Spiel: ein Eingabefeld meldet jede Änderung (auch aus dem Code, dann mit userInput = false)
  if self._type == "EditBox" and old ~= text and self._scripts.OnTextChanged then self._scripts.OnTextChanged(self, false) end
end
function frameMethods:Insert(text)
  self._text = clip(self, (self._text or "") .. text)
  if self._scripts.OnTextChanged then self._scripts.OnTextChanged(self, true) end
end
function frameMethods:SetFocus() self._focus = true end
function frameMethods:ClearFocus() self._focus = false end
function frameMethods:HasFocus() return self._focus == true end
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
function frameMethods:SetTexture(tex)
  self._texture = tex
  -- 0.10.1 nach Prüfung: Mock.textureFails[Pfad] = true lässt SetTexture für diese Datei false liefern (Datei fehlt im Spiel)
  if M.textureFails and M.textureFails[tex] then return false end
end
function frameMethods:SetColorTexture(r, g, b, a) self._color = { r, g, b, a } self._gradient = nil end
function frameMethods:SetEnabled(flag) self._enabled = flag end
function frameMethods:SetChecked(flag) self._checked = flag and true or false end
function frameMethods:GetChecked() return self._checked == true end
function frameMethods:LockHighlight() self._locked = true end
function frameMethods:UnlockHighlight() self._locked = false end
function frameMethods:IsEnabled() return self._enabled ~= false end
function frameMethods:Enable() self._enabled = true end
function frameMethods:Disable() self._enabled = false end
function frameMethods:SetMotionScriptsWhileDisabled(flag) self._motionWhileDisabled = flag and true or false end -- 0.10.1 nach Prüfung
function frameMethods:SetClampRectInsets(l, r, t, b) self._clampInsets = { l, r, t, b } end
function frameMethods:SetSnapToPixelGrid(flag) self._snapGrid = flag and true or false end
function frameMethods:SetTexelSnappingBias(bias) self._snapBias = bias end

-- Mock.measure(text, schriftpfad, größe) -> Breite: setzt nur der Frame-Spiegel (echte Schrift); im Probelauf bleibt sie leer.
local function fontPathOf(self)
  if self._fontPath then return self._fontPath end
  local font = self._fontObject
  if type(font) == "string" then font = _G[font] end
  if type(font) ~= "table" and type(self._inherits) == "string" then font = _G[self._inherits] end
  return type(font) == "table" and font.path or "Fonts\\FRIZQT__.TTF"
end

-- Breite und Zeilenzahl (Umbruch an Leerzeichen) einer Zeile mit der echten Schrift; nil, wenn nicht messbar
local function measureLine(self, line, size)
  if not M.measure then return nil end
  local path = fontPathOf(self)
  local width = M.measure(line, path, size)
  if not width then return nil end
  local count = 1
  if self._wordWrap ~= false and self._w and self._w > 0 then
    local space, used = M.measure(" ", path, size), 0
    for word in line:gmatch("[^ ]+") do
      local w = M.measure(word, path, size)
      if used > 0 and used + space + w > self._w + 0.5 then
        count, used = count + 1, w
      else
        used = used > 0 and used + space + w or w
      end
    end
  end
  return width, count
end

-- Schätzung der Textmaße wie im Frame-Spiegel (tools/render-ui.mjs): Zeichenbreite 0,55 Schriftgrößen, Zeilenhöhe 1,2 Schriftgrößen
local function fontSizeOf(self)
  if self._fontSize then return self._fontSize end
  local font = self._fontObject
  if type(font) == "string" then font = _G[font] end
  if type(font) == "table" and font.size then return font.size end
  if type(self._inherits) == "string" then
    local inherited = _G[self._inherits]
    if type(inherited) == "table" and inherited.size then return inherited.size end
  end
  return 12
end

local function textLines(self)
  local text = type(self._text) == "string" and self._text or ""
  -- Eingebettete Symbole (|T...|t) zählen wie zwei Zeichen (etwa eine Schriftgröße breit), nicht wie ihr langer Pfad; Gegenstandslinks (|H...|h) nur mit ihrem Text
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T[^|]*|t", "  "):gsub("|H[^|]*|h", ""):gsub("|h", ""):gsub("|n", "\n")
  local size = fontSizeOf(self)
  local lines = 0
  local widest = 0
  for line in (text .. "\n"):gmatch("(.-)\n") do
    local w, real = measureLine(self, line, size)
    if w then
      lines = lines + real
    else
      local chars = 0
      for _ in line:gmatch("[\0-\127\194-\244][\128-\191]*") do chars = chars + 1 end
      w = chars * 0.55 * size
      if self._wordWrap ~= false and self._w and self._w > 0 then
        lines = lines + math.max(1, math.ceil(w / self._w))
      else
        lines = lines + 1
      end
    end
    if w > widest then widest = w end
  end
  if self._maxLines and self._maxLines > 0 and lines > self._maxLines then lines = self._maxLines end
  return lines, size, widest
end

function frameMethods:GetStringHeight()
  local lines, size = textLines(self)
  local factor = M.lineFactor and M.lineFactor(fontPathOf(self), size) or 1.2
  return math.floor(lines * size * factor + 0.5)
end

function frameMethods:GetStringWidth()
  local _, _, widest = textLines(self)
  return math.floor(widest + 0.5)
end

function frameMethods:CreateFontString(name, layer, inherits)
  local fs = newObject("FontString", name)
  fs._parent = self
  fs._inherits = type(inherits) == "string" and inherits or nil
  self._fontStrings = self._fontStrings or {}
  self._fontStrings[#self._fontStrings + 1] = fs -- der Probelauf prüft damit auch die Texte der Textfelder
  if name then _G[name] = fs end
  if M.capture then M.captureRegion(self, fs, layer or "OVERLAY", nil, inherits) end
  return fs
end

function frameMethods:CreateTexture(name, layer, inherits, sublevel)
  local tex = newObject("Texture", name)
  tex._parent = self
  if name then _G[name] = tex end
  if M.capture then M.captureRegion(self, tex, layer or "ARTWORK", sublevel, inherits) end
  return tex
end

function frameMethods:CreateAnimationGroup()
  local group = newObject("AnimationGroup")
  group._playing = false
  self._groups = self._groups or {}
  self._groups[#self._groups + 1] = group
  return group
end

function frameMethods:CreateAnimation(kind)
  local anim = newObject("Animation")
  anim._kind = kind
  self._animations = self._animations or {}
  self._animations[#self._animations + 1] = anim
  return anim
end
function frameMethods:SetOffset(x, y) self._offset = { x, y } end
function frameMethods:CreateMaskTexture(name, layer, inherits, sublevel)
  local mask = frameMethods.CreateTexture(self, name, layer, inherits, sublevel)
  mask._isMask = true -- eine Maske wird nicht gezeichnet
  return mask
end
function frameMethods:AddMaskTexture(mask) self._mask = mask end
-- PlayerModel: der Probelauf merkt sich, was das Addon gesetzt hat
function frameMethods:SetUnit(unit)
  if not self._shownOnce then M.violations[#M.violations + 1] = "PlayerModel:SetUnit vor OnShow" end
  self._unit = unit
  M.modelSetUnits = (M.modelSetUnits or 0) + 1
end
function frameMethods:RefreshUnit()
  self._refreshes = (self._refreshes or 0) + 1
  M.modelRefreshes = (M.modelRefreshes or 0) + 1
end
function frameMethods:SetRotation(r) self._rotation = r end
function frameMethods:GetRotation() return self._rotation or 0 end
function frameMethods:SetPortraitZoom(z) self._zoom = z end
function frameMethods:SetFromAlpha(a) self._fromAlpha = a end
function frameMethods:SetToAlpha(a) self._toAlpha = a end
function frameMethods:SetDuration(d) self._duration = d end
function frameMethods:SetOrder(o) self._order = o end
function frameMethods:SetSmoothing(m) self._smoothing = m end
function frameMethods:SetStartDelay(d) self._startDelay = d end
function frameMethods:Play() self._playing = true; self._plays = (self._plays or 0) + 1; M.animPlays = (M.animPlays or 0) + 1 end
function frameMethods:Stop() self._playing = false end
function frameMethods:Pause() self._playing = false end
function frameMethods:IsPlaying() return self._playing == true end
function frameMethods:SetToFinalAlpha(flag) self._finalAlpha = flag and true or false end
function frameMethods:SetLooping(mode) self._looping = mode end

-- Zeilen des Tooltips; ein Eintrag in def.tooltip darf { text = "...", red = true } sein (rote Zeile = Voraussetzung nicht erfüllt, 0.11.1).
-- Zweiter Rückgabewert: Menge der roten Texte.
local function itemTooltipLines(id)
  local def = M.items[id]
  if not def then return {}, {} end
  local lines, reds = { def.name }, {}
  for _, text in ipairs(def.tooltip or {}) do
    if type(text) == "table" then
      lines[#lines + 1] = text.text
      if text.red then reds[text.text] = true end
    else
      lines[#lines + 1] = text
    end
  end
  if def.known and ITEM_SPELL_KNOWN then lines[#lines + 1] = ITEM_SPELL_KNOWN end
  return lines, reds
end

local function containerItem(bag, slot)
  read()
  if (bag == -1 or bag >= 5 + (_G.NUM_REAGENTBAG_SLOTS or 0)) and not W.bankOpen then
    violation("Bank gelesen, obwohl sie zu ist (Behälter " .. tostring(bag) .. ")")
    return nil
  end
  local list = W.bags[bag]
  return list and list[slot] or nil
end

local function installTooltip(tip)
  tip._lines = {}
  tip._calls = {}
  function tip:SetOwner(owner, anchor)
    self._calls[#self._calls + 1] = "SetOwner"
    self._ownerObj = owner
    if M.capture then self._owner, self._anchorMode = owner, anchor end
  end
  function tip:GetOwner() return self._ownerObj end
  function tip:IsOwned(frame) return self._ownerObj == frame end
  function tip:AddLine(text, r, g, b, wrap)
    self._calls[#self._calls + 1] = "AddLine:" .. tostring(text)
    self._added = self._added or {}
    self._added[#self._added + 1] = text
    if M.capture then
      self._rich = self._rich or {}
      self._rich[#self._added] = { r = r, g = g, b = b, wrap = wrap }
    end
  end
  function tip:GetItem()
    if not self._item then return nil end
    local def = M.items[self._itemID] or {}
    return def.name, self._item
  end
  function tip:SetHyperlink(link) self._calls[#self._calls + 1] = "SetHyperlink:" .. tostring(link) end
  function tip:SetInventoryItem(unit, slot)
    read()
    self._calls[#self._calls + 1] = "SetInventoryItem:" .. tostring(unit) .. ":" .. tostring(slot)
    self._invSlot = slot
    return W.equipped[slot] ~= nil
  end
  function tip:Show() self._shown = true self._calls[#self._calls + 1] = "Show" end
  function tip:Hide() self._shown = false self._calls[#self._calls + 1] = "Hide" end
  function tip:ClearLines()
    self._calls[#self._calls + 1] = "ClearLines"
    if M.capture then self._added, self._rich = nil, nil end
    for i = 1, self._n or 0 do
      if self._name then _G[self._name .. "TextLeft" .. i] = nil end
    end
    self._n = 0
  end
  function tip:SetBagItem(bag, slot)
    M.tooltipReads = (M.tooltipReads or 0) + 1
    local item = containerItem(bag, slot)
    self:ClearLines()
    if not item then return end
    local lines, reds = itemTooltipLines(item.id)
    for i, text in ipairs(lines) do
      local fs = newObject("FontString", self._name and (self._name .. "TextLeft" .. i) or nil)
      fs._text = maybeSecret(text)
      local r, g, b = 1, 1, 1
      if reds[text] then r, g, b = 1, 0.125, 0.125 end
      fs.GetTextColor = function() return r, g, b, 1 end
      if self._name then _G[self._name .. "TextLeft" .. i] = fs end
    end
    self._n = #lines
  end
  function tip:NumLines() return self._n or 0 end
end

local function createFrame(kind, name, parent, template)
  -- Welche Vorlagen des Spiels wurden angefragt (auch abgelehnte)? Der Probelauf prüft damit, dass "Modern warm" keine nutzt.
  if template then
    M.templatesUsed = M.templatesUsed or {}
    M.templatesUsed[#M.templatesUsed + 1] = tostring(template)
  end
  if template and M.rejectTemplates then
    error("CreateFrame: Vorlage nicht gefunden: " .. tostring(template), 2)
  end
  if kind == "PlayerModel" and (M.noPlayerModel or M.variant == "nothing") then
    error("CreateFrame: unbekannte Frame-Art PlayerModel", 2)
  end
  local frame = newObject(kind, name)
  if type(template) == "string" and string.find(template, "Secure", 1, true) then
    frame._secure = true
    M.secureFrames = (M.secureFrames or 0) + 1
    if W.inCombat then violation("Sicheren Knopf im Kampf angelegt: " .. tostring(name)) end
  end
  frame._backdrop = type(template) == "string" and string.find(template, "BackdropTemplate", 1, true) ~= nil
  frame._parent = parent
  M.frames[#M.frames + 1] = frame
  if name then _G[name] = frame end
  if kind == "GameTooltip" then installTooltip(frame) end
  if M.capture then
    frame._template = type(template) == "string" and template or nil
    frame._origin = M.origin()
  end
  return frame
end

---------------------------------------------------------------------------
-- Zeichenhilfen für den Frame-Spiegel (tools/render-ui.mjs)
-- Alles hier läuft nur, wenn M.capture an ist (Mock.renderAids()). Die Prüfungen schalten es nie ein,
-- für sie verhalten sich alle Methoden wie vorher.
---------------------------------------------------------------------------

M.capture = false
M.seq = 0

-- Datei und Zeile im Addon, aus der ein Aufruf kommt (für den Mausüber-Hinweis im Spiegel)
function M.origin()
  local fallback
  for level = 3, 12 do
    local info = dbg.getinfo(level, "Sl")
    if not info then break end
    if info.source and string.find(info.source, "^@GoalHub/") then
      local where = string.sub(info.source, 2) .. ":" .. tostring(info.currentline)
      if not string.find(info.source, "Compat.lua", 1, true) then return where end -- Compat.callMethod ist nur der Mittler
      fallback = fallback or where
    end
  end
  return fallback
end

function M.captureRegion(frame, region, layer, sublevel, inherits)
  frame._regions = frame._regions or {}
  frame._regions[#frame._regions + 1] = region
  region._layer, region._sub = layer, sublevel or 0
  region._origin = M.origin()
  if inherits and type(inherits) == "string" then
    local font = _G[inherits]
    if type(font) == "table" and font._isFont then region._fontObject = font end
    region._template = inherits
  end
end

local function colorOf(a, b, c, d)
  if type(a) == "table" then
    return { a.r or a[1] or 1, a.g or a[2] or 1, a.b or a[3] or 1, a.a or a[4] or 1 }
  end
  return { a or 1, b or 1, c or 1, d or 1 }
end

-- SetPoint in allen Formen: (punkt) (punkt, x, y) (punkt, bezug) (punkt, bezug, bezugspunkt) (punkt, bezug, bezugspunkt, x, y) (punkt, bezug, x, y)
function frameMethods:SetPoint(point, rel, relPoint, x, y)
  if not M.capture then return end
  if type(rel) == "number" then
    x, y, rel, relPoint = rel, relPoint, nil, nil
  elseif type(relPoint) == "number" then
    x, y, relPoint = relPoint, x, nil
  end
  if type(rel) == "string" then rel = _G[rel] end
  self._points = self._points or {}
  local entry = { point = point, rel = rel, relPoint = relPoint or point, x = x or 0, y = y or 0 }
  for i, old in ipairs(self._points) do
    if old.point == point then self._points[i] = entry return end -- derselbe Punkt wird ersetzt
  end
  self._points[#self._points + 1] = entry
end
function frameMethods:ClearAllPoints() if M.capture then self._points, self._allPoints = nil, nil end end
-- Mit Mock.renderAids() liefert GetPoint den gemerkten Anker (0.11.2: Probelauf für das Verschieben); sonst wie bisher die Mitte
function frameMethods:GetPoint(index)
  local p = self._points and self._points[index or 1]
  if p then return p.point, p.rel, p.relPoint, p.x, p.y end
  return "CENTER", nil, "CENTER", 0, 0
end
function frameMethods:SetAllPoints(rel)
  if not M.capture then return end
  if rel == nil or rel == true then rel = self._parent end
  self._points, self._allPoints = nil, rel or true
end
function frameMethods:SetFrameLevel(level) if M.capture then self._level = level end end
function frameMethods:SetAlpha(alpha) self._alpha = alpha end
function frameMethods:SetDrawLayer(layer, sub) if M.capture then self._layer, self._sub = layer, sub or 0 end end
function frameMethods:SetClipsChildren(flag) if M.capture then self._clips = flag and true or false end end
function frameMethods:SetVertexColor(r, g, b, a) self._vertexRaw = { r, g, b, a } if M.capture then self._vertex = colorOf(r, g, b, a) end end
-- 0.15.1: die Texturkoordinaten merkt der Mock immer (vier Zahlen: links, rechts, oben, unten; oder acht: oben links, unten links, oben rechts, unten rechts);
-- GetTexCoord liefert immer acht Zahlen wie im Spiel
local function texCoords8(a, b, c, d, e, f, g, h)
  if e == nil then return { a, c, a, d, b, c, b, d } end
  return { a, b, c, d, e, f, g, h }
end
function frameMethods:SetTexCoord(...)
  self._tc = texCoords8(...)
  if M.capture then self._texCoord = { ... } end
end
function frameMethods:SetHorizTile(flag) self._htile = flag and true or false end
function frameMethods:SetVertTile(flag) self._vtile = flag and true or false end
function frameMethods:GetTexCoord()
  if M.atlasNoTexCoord then error("GetTexCoord gibt es in diesem Spiel nicht", 2) end
  local tc = self._tc or { 0, 0, 0, 1, 1, 0, 1, 1 }
  return tc[1], tc[2], tc[3], tc[4], tc[5], tc[6], tc[7], tc[8]
end
function frameMethods:SetAtlas(atlas, useAtlasSize)
  self._atlas = atlas -- immer merken: der Probelauf prüft damit, welche Grafik gesetzt ist
  -- 0.11.1: das Standard-Aussehen setzt keinen Buch-Atlas ("spellbook-...") mehr; der Probelauf zählt jeden Versuch mit
  if type(atlas) == "string" and string.find(atlas, "spellbook-", 1, true) then
    M.spellbookAtlasSets = (M.spellbookAtlasSets or 0) + 1
    M.spellbookAtlasNames = M.spellbookAtlasNames or {}
    M.spellbookAtlasNames[atlas] = true
  end
  if C_Texture then
    local info = C_Texture.GetAtlasInfo(atlas)
    if info then
      if useAtlasSize then self._w, self._h = info.width, info.height end
      -- wie im Spiel: SetAtlas setzt die Texturkoordinaten des Atlas
      if info.leftTexCoord then self._tc = texCoords8(info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord) end
    end
  end
end
function frameMethods:SetDesaturated(flag) if M.capture then self._desat = flag and true or false end end
function frameMethods:SetBlendMode(mode) if M.capture then self._blend = mode end end
-- Ein Verlauf färbt eine weiße Fläche; der Mock merkt ihn immer und setzt _color auf den Mittelwert beider Farben
-- (so sagt _color[4] die Deckkraft, auch bei Flächen mit Verlauf)
local function recordGradient(self, orientation, from, to)
  self._gradient = { orientation = orientation, from = from, to = to }
  self._color = { (from[1] + to[1]) / 2, (from[2] + to[2]) / 2, (from[3] + to[3]) / 2, (from[4] + to[4]) / 2 }
end
function frameMethods:SetGradient(orientation, a, b, c, d, e, f)
  if type(a) == "table" then
    recordGradient(self, orientation, colorOf(a), colorOf(b)) -- neue Form: zwei Farb-Objekte
  else
    recordGradient(self, orientation, { a, b, c, 1 }, { d, e, f, 1 }) -- alte Form
  end
end
function frameMethods:SetGradientAlpha(orientation, r1, g1, b1, a1, r2, g2, b2, a2)
  recordGradient(self, orientation, { r1, g1, b1, a1 }, { r2, g2, b2, a2 })
end
function frameMethods:SetBackdrop(info) if M.capture then self._bd = info or false end end
function frameMethods:SetBackdropColor(r, g, b, a) if M.capture then self._bdColor = colorOf(r, g, b, a) end end
function frameMethods:SetBackdropBorderColor(r, g, b, a) if M.capture then self._bdBorder = colorOf(r, g, b, a) end end
function frameMethods:SetTextColor(r, g, b, a) self._textColor = colorOf(r, g, b, a) end
function frameMethods:SetShadowColor(r, g, b, a) if M.capture then self._shadowColor = colorOf(r, g, b, a) end end
function frameMethods:SetShadowOffset(x, y) if M.capture then self._shadowOffset = {x, y} end end
function frameMethods:SetJustifyH(value) if M.capture then self._justifyH = value end end
function frameMethods:SetJustifyV(value) if M.capture then self._justifyV = value end end
function frameMethods:SetFont(path, size, flags) self._fontPath, self._fontSize, self._fontFlags = path, size, flags return true end
function frameMethods:SetFontObject(font)
  if type(font) == "string" then font = _G[font] end
  if type(font) == "table" then self._fontObject = font end
end
function frameMethods:SetNormalFontObject(font) frameMethods.SetFontObject(self, font) end
function frameMethods:SetOrientation(value) if M.capture then self._orientation = value end end
function frameMethods:SetStatusBarTexture(tex) if M.capture then self._barTexture = tex end end
function frameMethods:SetStatusBarColor(r, g, b, a) if M.capture then self._barColor = colorOf(r, g, b, a) end end

-- Schriften und Farb-Objekte, wie das Spiel sie kennt (Werte nach bestem Wissen über die Standard-Oberfläche)
function M.renderAids()
  M.capture = true
  local function font(name, path, size, r, g, b)
    local object = { _isFont = true, name = name, path = path, size = size, color = { r, g, b, 1 } }
    function object:GetFont() return self.path, self.size, "" end
    function object:GetTextColor() return self.color[1], self.color[2], self.color[3], 1 end
    _G[name] = object
  end
  local FRIZ, ARIAL = "Fonts\\FRIZQT__.TTF", "Fonts\\ARIALN.TTF"
  font("GameFontNormal", FRIZ, 12, 1, 0.82, 0)
  font("GameFontNormalSmall", FRIZ, 10, 1, 0.82, 0)
  font("GameFontNormalLarge", FRIZ, 16, 1, 0.82, 0)
  font("GameFontNormalHuge", FRIZ, 20, 1, 0.82, 0)
  font("GameFontHighlight", FRIZ, 12, 1, 1, 1)
  font("GameFontHighlightSmall", FRIZ, 10, 1, 1, 1)
  font("GameFontHighlightLarge", FRIZ, 16, 1, 1, 1)
  font("GameFontDisable", FRIZ, 12, 0.5, 0.5, 0.5)
  font("GameFontDisableSmall", FRIZ, 10, 0.5, 0.5, 0.5)
  font("GameFontGreen", FRIZ, 12, 0.1, 1, 0.1)
  font("GameFontRed", FRIZ, 12, 1, 0.1, 0.1)
  font("ChatFontNormal", ARIAL, 14, 1, 1, 1)
  font("NumberFontNormal", ARIAL, 14, 1, 1, 1)
  font("SystemFont_Small", ARIAL, 12, 1, 1, 1)
  font("SystemFont_Shadow_Small", ARIAL, 12, 1, 1, 1)
  font("GameTooltipText", FRIZ, 12, 1, 1, 1)
  font("GameTooltipHeaderText", FRIZ, 14, 1, 0.82, 0)
  function CreateColor(r, g, b, a)
    local color = { r = r, g = g, b = b, a = a or 1 }
    function color:GetRGB() return self.r, self.g, self.b end
    function color:GetRGBA() return self.r, self.g, self.b, self.a end
    return color
  end
end

-- Die aktuelle Oberfläche als Daten: alle Rahmen und ihre Regionen (Texturen, Texte) mit allem, was zum Zeichnen gebraucht wird
-- onlyVisible (Simulator): nur sichtbare Knoten und alles, worauf sie sich beziehen (Eltern, Anker, Griff, Tooltip-Besitzer); viel schneller
function M.dumpUI(onlyVisible)
  local ids = {}
  local order = {}
  for _, frame in ipairs(M.frames) do
    order[#order + 1] = frame
    for _, region in ipairs(frame._regions or {}) do order[#order + 1] = region end
  end
  for index, o in ipairs(order) do ids[o] = index end
  local function reg(o)
    if type(o) ~= "table" then return nil end
    return ids[o]
  end
  local function visible(o)
    local guard = 0
    while o and guard < 60 do
      if o._shown == false then return false end
      o = o._parent
      guard = guard + 1
    end
    return true
  end
  local needed
  if onlyVisible then
    needed = {}
    local todo = {}
    local function need(x)
      if type(x) == "table" and ids[x] and not needed[x] then
        needed[x] = true
        todo[#todo + 1] = x
      end
    end
    for _, o in ipairs(order) do
      if o._name == "UIParent" or visible(o) then need(o) end
    end
    while #todo > 0 do
      local o = table.remove(todo)
      need(o._parent)
      need(o._allPoints)
      need(o._thumb)
      need(o._owner)
      for _, p in ipairs(o._points or {}) do need(p.rel) end
    end
  end
  local out = {}
  for index, o in ipairs(order) do
   if not needed or needed[o] then
    local isRegion = o._type == "FontString" or o._type == "Texture"
    local node = {
      id = index, kind = o._type, name = o._name, template = o._template, region = isRegion or nil,
      parent = reg(o._parent), shown = o._shown, visible = visible(o) and not o._isMask, seq = o._seq or index,
      w = o._w, h = o._h, scale = o._scale, alpha = o._alpha, strata = o._strata, level = o._level,
      layer = o._layer, sub = o._sub, origin = o._origin, clips = o._clips or nil,
      text = (type(o._text) == "string" and o._text ~= "") and o._text or nil,
      textColor = o._textColor, justifyH = o._justifyH, justifyV = o._justifyV, wordWrap = o._wordWrap, maxLines = o._maxLines,
      color = o._color, texture = o._texture, atlas = o._atlas, texCoord = o._texCoord, vertex = o._vertex,
      gradient = o._gradient, desat = o._desat, blend = o._blend,
      bd = o._bd or nil, bdColor = o._bdColor, bdBorder = o._bdBorder,
      checked = o._checked, enabled = o._enabled, mouse = o._mouse or nil, locked = o._locked or nil,
      selected = o.goalhubSelected or nil,
      min = o._min, max = o._max, value = o._value, barTexture = o._barTexture, barColor = o._barColor,
      orientation = o._orientation, thumb = reg(o._thumb),
      allPoints = (o._allPoints == true) and 0 or reg(o._allPoints),
    }
    local font = o._fontObject
    if font or o._fontPath then
      node.font = { path = o._fontPath or (font and font.path), size = o._fontSize or (font and font.size), color = font and font.color, name = font and font.name, flags = o._fontFlags,
        shadow = o._shadowColor or (font and font.shadowColor), shadowOffset = o._shadowOffset or (font and font.shadowOffset) }
    end
    if (not o._points or #o._points == 0) and not o._allPoints and type(o._parent) == "table" and o._parent._scrollChild == o then
      -- Scroll-Kind ohne Anker: oben links im ScrollFrame (nimmt dessen Größe nur, wenn es selbst keine hat; Spiegel zeichnet es beschnitten)
      node.points = { { p = "TOPLEFT", rel = reg(o._parent), rp = "TOPLEFT", x = 0, y = 0 } }
    elseif o._points then
      node.points = {}
      for i, p in ipairs(o._points) do
        node.points[i] = { p = p.point, rel = reg(p.rel), rp = p.relPoint, x = p.x, y = p.y }
      end
    end
    if o._type == "GameTooltip" and o._added and #o._added > 0 and o._shown then
      node.tip = { lines = o._added, rich = o._rich, owner = reg(o._owner), anchor = o._anchorMode }
    end
    local scripts = {}
    for name in pairs(o._scripts or {}) do scripts[#scripts + 1] = name end
    table.sort(scripts)
    if #scripts > 0 then node.scripts = scripts end
    out[#out + 1] = node
   end
  end
  return { nodes = out }
end

---------------------------------------------------------------------------
-- Spielwelt
---------------------------------------------------------------------------

local function newWorld()
  return {
    player = { name = "Waldläufer", realm = "Testrealm", class = "HUNTER", level = 60, faction = "Horde", money = 123456, xp = 250, xpMax = 1000 },
    bagSize = {}, -- [Behälter] = Plätze
    bags = {}, -- [Behälter][Platz] = { id, count, bound }
    equipped = {}, -- [Platz] = itemID
    bankOpen = false,
    mailOpen = false,
    mail = {}, -- { sender, money, items = { {id, count} } }
    skills = {}, -- { name, header, rank, max }
    reputations = {}, -- { name, factionID, standing, isHeader, hasRep }
    reputationsById = {}, -- 0.11.3: Fraktionen, die nur über ihre Nummer lesbar sind (zugeklappte Abschnitte): [id] = { name, standing, value, min, max, isHeader }
    tradeskill = nil, -- { name, recipes = { { name, difficulty, reagents = { {id, count} } } } }
    inCombat = false,
    merchantOpen = false,
    merchant = {},
    sendTab = false,
    sendAttach = {}, -- [Nummer] = { bag, slot, item }
    cursor = nil, -- { bag, slot, item }
    durability = {}, -- [Platz] = { aktuell, höchstens }
  }
end

M.defaultEvents = {
  "GLOBAL_MOUSE_DOWN", -- 0.10.1 nach Prüfung: Klick irgendwo (löst das angeheftete "?")
  "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
  "GET_ITEM_INFO_RECEIVED", "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_MONEY", "PLAYER_LEVEL_UP",
  "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "MAIL_INBOX_UPDATE", "MAIL_SHOW",
  "MAIL_CLOSED", "SKILL_LINES_CHANGED", "UPDATE_FACTION", "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE",
  "TRADE_SKILL_CLOSE", "PLAYER_LOGOUT", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "QUEST_LOG_UPDATE", "QUEST_DATA_LOAD_RESULT", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
  "MERCHANT_SHOW", "MERCHANT_CLOSED", "TRAINER_SHOW", "TRAINER_CLOSED", "MAIL_SEND_SUCCESS", "MAIL_FAILED", "UPDATE_INSTANCE_INFO", "UPDATE_INVENTORY_DURABILITY",
  "PLAYER_XP_UPDATE", "SPELLS_CHANGED", "PLAYER_PVP_KILLS_CHANGED",
  "UNIT_AURA", "PLAYER_UPDATE_RESTING", "PLAYER_DEAD", -- 0.7.1 (EXP-Buffs)
  "UNIT_MODEL_CHANGED", -- 0.8.0 (3D-Modell im Buch)
  "CHAT_MSG_LOOT", -- 0.9.0 (Farm-Sitzung)
  "START_LOOT_ROLL", "LOOT_HISTORY_UPDATE_DROP", "CANCEL_LOOT_ROLL", "LOOT_ROLLS_COMPLETE", -- 0.29.0 (Würfelzähler)
  "LOOT_OPENED", "LOOT_CLOSED", -- 0.12.2 (Gegnertypen der Farm-Sitzung)
  "ZONE_CHANGED_NEW_AREA", -- 0.9.2 (Gebiete der Farm-Sitzung)
  "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", -- 0.16.0 (Farmplätze)
  "TRADE_SHOW", "TRADE_CLOSED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", -- 0.9.0 (kein Beutezählen bei Handel und Auktionshaus)
  "SCREENSHOT_SUCCEEDED", "SCREENSHOT_FAILED", -- 0.15.1 (Vorführmodus)
  "UI_INFO_MESSAGE", "GROUP_JOINED", "TRADE_ACCEPT_UPDATE", "ENCOUNTER_END", "CHAT_MSG_TEXT_EMOTE", "FRIENDLIST_UPDATE", "PLAYER_GUILD_UPDATE", -- 0.17.0 (soziale Ziele; in "alt" gibt es sie nicht)
  "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", -- 0.10.0 (Auktionshaus-Scan)
  "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_SHOW_ERROR", -- 0.32.0 (Schnell verkaufen)
  "REPLICATE_ITEM_LIST_UPDATE", -- 0.17.2 (Schnell-Scan über den Komplettabzug)
  "CHAT_MSG_COMBAT_FACTION", "QUEST_PROGRESS", "QUEST_COMPLETE", -- 0.28.0 (Ruf-Rechner)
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
  W.bags[bag][slot] = { id = id, count = count or 1, bound = extra and extra.bound or false, locked = extra and extra.locked or nil, ilvl = extra and extra.ilvl or nil, suffix = extra and extra.suffix or nil }
  if (W.bagSize[bag] or 0) < slot then W.bagSize[bag] = slot end
end

function M.removeItem(bag, slot)
  if W.bags[bag] then W.bags[bag][slot] = nil end
end

function M.addMail(mail)
  W.mail[#W.mail + 1] = { sender = mail.sender or "Kaufhaus", money = mail.money or 0, items = mail.items or {}, daysLeft = mail.daysLeft, subject = mail.subject }
end

-- Im Spiel ist immer nur ein Händler-, Bank- oder Briefkastenfenster offen; keepOthers = true erzwingt mehrere (für Prüfungen)
local function closeOthers(except)
  if except ~= "bank" and W.bankOpen then M.closeBank() end
  if except ~= "mail" and W.mailOpen then M.closeMail() end
  if except ~= "merchant" and W.merchantOpen then M.closeMerchant() end
end

function M.openBank(keepOthers)
  if not keepOthers then closeOthers("bank") end
  W.bankOpen = true
  if BankFrame then BankFrame._shown = true end
  M.fire("BANKFRAME_OPENED")
end

function M.closeBank()
  W.bankOpen = false
  if BankFrame then BankFrame:Hide() end
  M.fire("BANKFRAME_CLOSED")
end

function M.openMail(keepOthers)
  if not keepOthers then closeOthers("mail") end
  W.mailOpen = true
  W.sendTab = false
  if MailFrame then MailFrame._shown = true end
  M.fire("MAIL_SHOW")
  M.fire("MAIL_INBOX_UPDATE")
end

function M.closeMail()
  W.mailOpen = false
  W.sendTab = false
  W.sendAttach = {}
  W.cursor = nil
  -- (SendMailFrame bleibt wie im Spiel "gezeigt": es ist nur das Unterfenster von MailFrame)
  if MailFrame then MailFrame:Hide() end
  -- Annahme (im Spiel prüfen, 0.12.1): die Post-Abfragen antworten beim Schließen noch mit dem letzten Stand; nur in dieser Zeit sind sie erlaubt
  W.mailClosing = true
  M.fire("MAIL_CLOSED")
  W.mailClosing = false
end

-- Händler: items = { { id, price, quantity (je Kauf), available (-1 = unbegrenzt), extended (Sondertausch) } }
function M.openMerchant(items, keepOthers)
  if not keepOthers then closeOthers("merchant") end
  W.merchantOpen = true
  W.merchant = items or {}
  if MerchantFrame then MerchantFrame._shown = true end
  M.fire("MERCHANT_SHOW")
end

-- Trainer (0.23.0): services = { "Name des Angebots", ... }
function M.openTrainer(services)
  W.trainerOpen = true
  W.trainerServices = services or {}
  M.fire("TRAINER_SHOW")
end

function M.closeTrainer()
  W.trainerOpen = false
  M.fire("TRAINER_CLOSED")
end

function M.closeMerchant()
  W.merchantOpen = false
  if MerchantFrame then MerchantFrame:Hide() end
  M.fire("MERCHANT_CLOSED")
end

-- Handelsfenster und Auktionshaus: nur die Ereignisse (GoalHub merkt sich damit, dass keine Beute gezählt wird)
function M.openTrade() M.fire("TRADE_SHOW") end
function M.closeTrade() M.fire("TRADE_CLOSED") end
function M.openAuction()
  if AuctionHouseFrame then AuctionHouseFrame._shown = true end
  M.fire("AUCTION_HOUSE_SHOW")
end
function M.closeAuction()
  if AuctionHouseFrame then AuctionHouseFrame._shown = false end
  M.fire("AUCTION_HOUSE_CLOSED")
end

-- 0.10.0: das Auktionshaus für den Scan. M.installAuctionHouse{ rows = { {id, price, qty}, ... }, page = 500 } baut C_AuctionHouse nach:
-- seitenweise, kumulative Ergebnisse; geantwortet wird von Hand (M.ahRespond) oder von selbst (M.ah.auto = true). M.ah.throttled schaltet die Drossel.
function M.installAuctionHouse(opts)
  opts = opts or {}
  local ah = { rows = opts.rows or {}, page = opts.page or 500, shown = 0, queries = 0, mores = 0, query = nil, throttled = false, auto = false, fresh = true }
  M.ah = ah
  Enum = Enum or {}
  Enum.PlayerInteractionType = { Auctioneer = 21 }
  if AuctionHouseFrame then
    AuctionHouseFrame.ItemSellFrame = createFrame("Frame", "AuctionHouseItemSellFrame", AuctionHouseFrame)
    AuctionHouseFrame.CommoditiesSellFrame = createFrame("Frame", "AuctionHouseCommoditiesSellFrame", AuctionHouseFrame)
    AuctionHouseFrame.ItemSellFrame._shown, AuctionHouseFrame.CommoditiesSellFrame._shown = false, false
  end
  local function results()
    local list = {}
    for i = 1, math.min(ah.shown, #ah.rows) do
      local r = ah.rows[i]
      list[i] = { itemKey = { itemID = r[1], itemLevel = r[4] or 0, itemSuffix = 0 }, minPrice = r[2], totalQuantity = r[3], containsOwnerItem = false }
    end
    return list
  end
  local function respond()
    if ah.silent then return end
    local first = ah.shown == 0
    ah.shown = math.min(#ah.rows, ah.shown + ah.page)
    M.fire(first and "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or "AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
  end
  ah.respond = respond
  local function later()
    if ah.auto then
      C_Timer.After(0.2, respond)
    end
  end
  C_AuctionHouse = {
    SendBrowseQuery = function(query)
      if W.inCombat then violation("Auktionshaus-Anfrage im Kampf") end
      if ah.queries == 0 then ah.firstQueryClick = M.clickDepth > 0 end
      ah.queries = ah.queries + 1
      ah.query = query
      ah.shown = 0
      later()
    end,
    RequestMoreBrowseResults = function()
      if W.inCombat then violation("Auktionshaus-Anfrage im Kampf") end
      ah.mores = ah.mores + 1
      later()
    end,
    HasFullBrowseResults = function() read() return ah.shown >= #ah.rows end,
    GetBrowseResults = function() read() M.browseReads = (M.browseReads or 0) + 1 return results() end,
    IsThrottledMessageSystemReady = function() read() return not ah.throttled end,
    SearchForFavorites = function() ah.favorites = (ah.favorites or 0) + 1 end,
    SendSearchQuery = function() ah.itemSearches = (ah.itemSearches or 0) + 1 end,
  }
  for _, event in ipairs({ "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "REPLICATE_ITEM_LIST_UPDATE" }) do
    M.knownEvents[event] = true
  end
  -- 0.17.2: der Komplettabzug (nur mit opts.replicate = { rows = { { itemID, Stückzahl, Sofortkauf (Kupfer, für den ganzen Stapel) [, true = geheime Werte [, true = unbrauchbare Stückzahl]] }, ... }, ... }).
  -- mode: "works" (Antwort nach delay Sekunden, Vorgabe 0,5), "instant" (das Ereignis kommt schon im Aufruf), "silent" (nie eine Antwort), "empty" (Ereignis, aber 0 Zeilen),
  -- "garbage" (Zeilen ohne Sinn), "error" (der Aufruf wirft einen Fehler). lock = Sekunden Sperrzeit: ein Aufruf davor bekommt keine Antwort.
  -- growAt = n: bei der n-ten Zeilenabfrage kommt eine Zeile dazu (die Liste ändert sich beim Lesen).
  if opts.replicate then
    local rep = { rows = opts.replicate.rows or {}, mode = opts.replicate.mode or "works", delay = opts.replicate.delay or 0.5, lock = opts.replicate.lock or 0,
      growAt = opts.replicate.growAt, calls = 0, infoReads = 0, ready = false, lastAt = nil }
    ah.rep = rep
    C_AuctionHouse.ReplicateItems = function()
      if W.inCombat then violation("Auktionshaus-Anfrage im Kampf") end
      rep.calls = rep.calls + 1
      if rep.mode == "error" then error("Mock: ReplicateItems abgelehnt") end
      local locked = rep.lock > 0 and rep.lastAt ~= nil and (M.clockMs - rep.lastAt) < rep.lock * 1000
      if locked or rep.mode == "silent" then return end
      rep.lastAt = M.clockMs
      rep.ready = false
      local function answer()
        rep.ready = true
        M.fire("REPLICATE_ITEM_LIST_UPDATE")
      end
      if rep.mode == "instant" then answer() else C_Timer.After(rep.delay, answer) end
    end
    C_AuctionHouse.GetNumReplicateItems = function()
      read()
      if not rep.ready or rep.mode == "empty" then return 0 end
      return #rep.rows
    end
    C_AuctionHouse.GetReplicateItemInfo = function(i)
      read()
      if W.inCombat then violation("Auktionshaus-Lesen im Kampf") end
      rep.infoReads = rep.infoReads + 1
      if rep.growAt and rep.infoReads == rep.growAt then rep.rows[#rep.rows + 1] = { 99999, 1, 100 } end
      if rep.mode == "garbage" then return { i }, "x", true end
      -- Die Zählung des Spiels beginnt bei 0 (Warcraft Wiki: 0 bis GetNumReplicateItems() - 1); außerhalb gibt es nichts
      local r = (type(i) == "number" and i >= 0 and i < #rep.rows) and rep.rows[i + 1] or nil
      if not r then return nil end
      if r[5] then
        return "Name" .. r[1], 100000 + r[1], "x", 1, true, 1, 0, 0, 0, r[3], 0, false, "", "", "", 0, r[1], true -- Stückzahl als Text: unbrauchbare Zeile
      end
      if r[4] then
        return "Name" .. r[1], 100000 + r[1], M.secret(), 1, true, 1, 0, 0, 0, M.secret(), 0, false, "", "", "", 0, M.secret(), true
      end
      return "Name" .. r[1], 100000 + r[1], r[2], 1, true, 1, 0, 0, 0, r[3], 0, false, "", "", "", 0, r[1], true
    end
  end
end
function M.ahRespond() M.ah.respond() end
function M.ahSell(on)
  AuctionHouseFrame.ItemSellFrame._shown = on and true or false
end

-- 0.32.0 (Schnell verkaufen): das Auktionshaus zum Einstellen. M.installSellAuctionHouse{ ... } baut auf M.installAuctionHouse auf und ergänzt:
-- ItemLocation, die Ware/Gegenstand-Abfragen, die Angebotssuche und PostCommodity/PostItem. Eingestellt werden darf NUR in einem echten Hardware-Ereignis
-- (M.hwDepth > 0: ein Klick auf einen Knopf oder M.hw(fn) für einen Tastendruck, nie in einem Zeitgeber); sonst zählt M.sell.hwViolations und nichts passiert.
-- Optionen (alle auch später über M.sell.<name> änderbar):
--   copper      = false  SupportsCopperValues; ohne Kupfer lehnt das Spiel Beträge mit Kupferanteil STILL ab (M.sell.rejected zählt)
--   commodity   = { [id] = true }  Waren (Rest: Gegenstände)
--   offers      = { [id] = { { Stückzahl, Preis je Stück [, true = eigenes Angebot] }, ... } }  billigstes zuerst (wird beim Antworten sortiert)
--   answer      = "auto" (Antwort nach delay) | "manual" (M.sellRespond()) | "silent" (nie) | "foreign" (Antwort für einen anderen Gegenstand) | "garbage"
--   delay       = 0.2
--   post        = "created" (Ereignis nach postDelay, Beutel schrumpfen) | "silent" (Gegenstand weg, kein Ereignis) | "nothing" (nichts passiert) | "error" (SHOW_ERROR)
--   confirm     = true: PostCommodity/PostItem melden needsConfirmation; erst Confirm* stellt ein
--   invalid     = { [id] = true }: IsSellItemValid liefert false
function M.installSellAuctionHouse(opts)
  opts = opts or {}
  if not M.ah then M.installAuctionHouse(opts) end
  local sell = { copper = opts.copper == true, commodity = opts.commodity or {}, offers = opts.offers or {}, answer = opts.answer or "auto", delay = opts.delay or 0.2,
    post = opts.post or "created", postDelay = opts.postDelay or 0.3, confirm = opts.confirm == true, invalid = opts.invalid or {}, errorCode = opts.errorCode or 7,
    posts = {}, searches = {}, hwViolations = 0, rejected = 0, dropped = 0, confirms = 0, postCalls = 0, nextAuction = 1000, pending = nil, supportsCopper = opts.supportsCopperFunction ~= false }
  M.sell = sell
  M.hwDepth = M.hwDepth or 0
  Enum = Enum or {}
  Enum.AuctionHouseSortOrder = { Price = 0, Bid = 3, Buyout = 4 }
  ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot)
    return { bag = bag, slot = slot, IsBagAndSlot = function() return true end }
  end }
  local function stackAt(loc)
    if type(loc) ~= "table" then return nil end
    local list = W.bags[loc.bag]
    return list and list[loc.slot] or nil
  end
  local function keyOf(item)
    local def = M.items[item.id] or {}
    return { itemID = item.id, itemLevel = item.ilvl or def.ilvl or 0, itemSuffix = item.suffix or 0, battlePetSpeciesID = 0 }
  end
  local function total(id)
    local n = 0
    for _, list in pairs(W.bags) do
      for _, item in pairs(list) do if item.id == id then n = n + item.count end end
    end
    return n
  end
  local function sortedOffers(id)
    local list = {}
    for _, o in ipairs(sell.offers[id] or {}) do list[#list + 1] = { quantity = o[1], unitPrice = o[2], buyoutAmount = o[2], containsOwnerItem = o[3] == true,
      itemKey = { itemID = id, itemLevel = o[4] or (M.items[id] or {}).ilvl or 0, itemSuffix = o[5] or 0, battlePetSpeciesID = 0 } } end
    table.sort(list, function(a, b) return a.unitPrice < b.unitPrice end)
    return list
  end
  local ah = C_AuctionHouse
  ah.SupportsCopperValues = sell.supportsCopper and function() return sell.copper end or nil
  ah.MakeItemKey = function(id, level, suffix, species) return { itemID = id, itemLevel = level or 0, itemSuffix = suffix or 0, battlePetSpeciesID = species or 0 } end
  ah.IsSellItemValid = function(loc)
    read()
    local item = stackAt(loc)
    if not item or item.bound or sell.invalid[item.id] or W.inCombat then return false end
    return true
  end
  ah.GetItemCommodityStatus = function(loc)
    read()
    local item = stackAt(loc)
    if not item then return 0 end
    return sell.commodity[item.id] and 2 or 1
  end
  ah.GetItemKeyFromItem = function(loc)
    read()
    local item = stackAt(loc)
    return item and keyOf(item) or nil
  end
  ah.GetAvailablePostCount = function(loc)
    read()
    local item = stackAt(loc)
    if not item then return 0 end
    if sell.commodity[item.id] then return total(item.id) end
    return item.count
  end
  ah.CalculateCommodityDeposit = function(id, duration, qty) return 10 * (qty or 1) * (duration or 1) end
  ah.CalculateItemDeposit = function(loc, duration, qty) return 15 * (qty or 1) * (duration or 1) end
  local function respond()
    local s = sell.lastSearch
    if not s or s.api == "SendSellSearchQuery" or sell.answer == "silent" then return end
    local id = s.key.itemID
    if sell.answer == "foreign" then
      if s.kind == "commodity" then M.fire("COMMODITY_SEARCH_RESULTS_UPDATED", id + 5000) else M.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = id + 5000, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }) end
      return
    end
    sell.answered = (sell.answered or 0) + 1
    if s.kind == "commodity" then M.fire("COMMODITY_SEARCH_RESULTS_UPDATED", id) else M.fire("ITEM_SEARCH_RESULTS_UPDATED", s.key) end
  end
  sell.respond = respond
  local function search(api, key, sorts, separate)
    if W.inCombat then violation("Auktionshaus-Anfrage im Kampf") end
    M.ah.itemSearches = (M.ah.itemSearches or 0) + 1
    if M.ah.throttled then sell.dropped = sell.dropped + 1 return end
    local kind = sell.commodity[key.itemID] and "commodity" or "item"
    sell.searches[#sell.searches + 1] = { api = api, id = key.itemID, kind = kind, level = key.itemLevel, suffix = key.itemSuffix,
      species = key.battlePetSpeciesID, sorts = sorts, separate = separate, clock = M.clockMs }
    sell.lastSearch = { api = api, key = key, kind = kind }
    if api == "SendSearchQuery" and (sell.answer == "auto" or sell.answer == "foreign") then
      C_Timer.After(sell.delay, respond)
    end
  end
  ah.SendSearchQuery = function(key, sorts, separate)
    search("SendSearchQuery", key, sorts, separate)
  end
  -- Forever lässt die pauschale Verkaufssuche für Ausrüstung unbeantwortet.
  ah.SendSellSearchQuery = function(key, sorts, separate)
    local class = (M.items[key.itemID] or {}).classID
    if key.itemLevel ~= 0 or key.itemSuffix ~= 0 or (class ~= 2 and class ~= 4) then
      sell.badSellSearch = (sell.badSellSearch or 0) + 1
      return
    end
    search("SendSellSearchQuery", key, sorts, separate)
  end
  ah.GetNumCommoditySearchResults = function(id)
    read()
    if sell.answer == "garbage" then return "x" end
    return #sortedOffers(id)
  end
  ah.GetCommoditySearchResultInfo = function(id, i)
    read()
    if sell.answer == "garbage" then return { quantity = "x" } end
    return sortedOffers(id)[i]
  end
  ah.GetCommoditySearchResultsQuantity = function(id)
    read()
    local n = 0
    for _, o in ipairs(sortedOffers(id)) do n = n + o.quantity end
    return n
  end
  ah.GetNumItemSearchResults = function(key) read() return #sortedOffers(key.itemID) end
  ah.GetItemSearchResultInfo = function(key, i) read() return sortedOffers(key.itemID)[i] end
  local function check(name, loc, duration, qty, price)
    sell.postCalls = sell.postCalls + 1
    if W.inCombat then violation(name .. " im Kampf") return false end
    if (M.hwDepth or 0) <= 0 then
      sell.hwViolations = sell.hwViolations + 1
      violation(name .. " ohne Hardware-Ereignis")
      return false
    end
    local item = stackAt(loc)
    if not item then sell.rejected = sell.rejected + 1 return false end
    if type(price) ~= "number" or price < 1 or (not sell.copper and price % 100 ~= 0) then
      sell.rejected = sell.rejected + 1 -- das Spiel lehnt Kupferbeträge ohne Kupfer-Unterstützung still ab
      return false
    end
    if M.ah.throttled then sell.dropped = sell.dropped + 1 return false end
    return item
  end
  local function finish(item, loc, duration, qty, price)
    sell.nextAuction = sell.nextAuction + 1
    local auctionID = sell.nextAuction
    local function done()
      if sell.post == "nothing" then return end
      if sell.post == "error" then M.fire("AUCTION_HOUSE_SHOW_ERROR", sell.errorCode) return end
      local left = qty
      for _, list in pairs(W.bags) do
        for slot, it in pairs(list) do
          -- Waren kommen aus allen Stapeln, ein einzelner Gegenstand nur von seinem Platz
          if left > 0 and it.id == item.id and (sell.commodity[item.id] or it == item) then
            local take = math.min(left, it.count)
            it.count = it.count - take
            left = left - take
            if it.count <= 0 then list[slot] = nil end
          end
        end
      end
      sell.posts[#sell.posts + 1] = { id = item.id, qty = qty, price = price, duration = duration, auctionID = auctionID }
      if sell.post == "silent" then return end
      M.fire("BAG_UPDATE_DELAYED")
      M.fire("AUCTION_HOUSE_AUCTION_CREATED", auctionID)
    end
    if sell.post == "instant" then done() else C_Timer.After(sell.postDelay, done) end
  end
  local function post(name, kind, loc, duration, qty, price)
    local item = check(name, loc, duration, qty, price)
    if not item then return end
    if sell.confirm then
      sell.pending = { kind = kind, id = item.id, duration = duration, qty = qty, price = price }
      return true
    end
    finish(item, loc, duration, qty, price)
  end
  ah.PostCommodity = function(loc, duration, qty, price) return post("PostCommodity", "commodity", loc, duration, qty, price) end
  ah.PostItem = function(loc, duration, qty, _, price) return post("PostItem", "item", loc, duration, qty, price) end
  local function confirmCall(name, loc, duration, qty, price)
    sell.confirms = sell.confirms + 1
    local item = check(name, loc, duration, qty, price)
    local p = sell.pending
    if not item or not p or p.id ~= item.id or p.qty ~= qty or p.price ~= price or p.duration ~= duration then
      sell.confirmMismatch = (sell.confirmMismatch or 0) + 1
      return
    end
    sell.pending = nil
    finish(item, loc, duration, qty, price)
  end
  ah.ConfirmPostCommodity = function(loc, duration, qty, price) return confirmCall("ConfirmPostCommodity", loc, duration, qty, price) end
  ah.ConfirmPostItem = function(loc, duration, qty, _, price) return confirmCall("ConfirmPostItem", loc, duration, qty, price) end
  for _, event in ipairs({ "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_SHOW_ERROR" }) do
    M.knownEvents[event] = true
  end
end
function M.sellRespond() if M.sell and M.sell.respond then M.sell.respond() end end
-- Ein Tastendruck oder Klick von Hand: nur in diesem Rahmen gilt die Hardware-Bedingung
function M.hw(fn, ...)
  M.hwDepth = (M.hwDepth or 0) + 1
  local ok, err = realPcall(fn, ...)
  M.hwDepth = M.hwDepth - 1
  if not ok then error(err, 0) end
end

-- Zeigt den Tooltip eines Gegenstands und liefert die Zeilen, die Addons angehängt haben.
-- Ein Fehler im Rückruf zerstört im Spiel den Tooltip: hier wird er als Lua-Fehler gezählt.
function M.hoverItem(id, tipName)
  -- tipName (0.11.1): ein anderes Tooltip (z. B. ShoppingTooltip1, der Vergleich), sonst GameTooltip
  local tip = tipName and _G[tipName] or GameTooltip
  tip._added = {}
  tip._item = maybeSecret(M.link(id))
  tip._itemID = id
  local function guarded(fn, ...)
    local ok, err = realPcall(fn, ...)
    if not ok then M.luaErrors[#M.luaErrors + 1] = "Tooltip zerstört: " .. tostring(err) end
  end
  if M.tooltipPostCalls and #M.tooltipPostCalls > 0 then
    for _, fn in ipairs(M.tooltipPostCalls) do
      guarded(fn, tip, { id = maybeSecret(id), hyperlink = maybeSecret(M.link(id)) })
    end
  elseif tip._scripts.OnTooltipSetItem then
    guarded(tip._scripts.OnTooltipSetItem, tip)
  end
  tip._item, tip._itemID = nil, nil
  return tip._added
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

-- Das Spiel antwortet auf RequestLoadQuestByID: Titel wird lesbar (success) oder nicht
function M.deliverQuest(id, success)
  M.loadedQuests[id] = success and true or false
  M.fire("QUEST_DATA_LOAD_RESULT", id, success and true or false)
end

-- Zeit springen lassen (ohne die Uhr in Schritten durchlaufen zu müssen): z. B. bis zum nächsten Tag
function M.skipTime(seconds)
  M.epoch = M.epoch + seconds
end

-- RestedXP nachbilden (nur Lesen): variant "guide" (displayName + currentStep), "name" (name), "step" (nur Schritt),
-- "empty" (geladen, nichts lesbar), "error" (jeder Zugriff wirft einen Fehler)
function M.enableRestedXP(variant)
  M.loaded["RXPGuides"] = true
  if variant == "guide" then
    _G.RXPGuides = { currentGuide = { displayName = "1-12 Durotar" } }
    _G.RXPCData = { currentStep = 7 }
  elseif variant == "name" then
    _G.RXPGuides = { currentGuide = { name = "Lehrling 12-20" } }
    _G.RXPCData = {}
  elseif variant == "step" then
    _G.RXPGuides = {}
    _G.RXPCData = { currentStep = 3 }
  elseif variant == "empty" then
    _G.RXPGuides = {}
    _G.RXPCData = {}
  elseif variant == "trap" then
    -- Lesbare Felder liegen roh in den Tabellen; jede Metatabelle zählt, wenn jemand über sie liest (Falle)
    M.trapHits = 0
    local trap = { __index = function() M.trapHits = M.trapHits + 1 return nil end }
    _G.RXPGuides = setmetatable({ currentGuide = setmetatable({ displayName = "Fallen-Guide" }, trap) }, trap)
    _G.RXPCData = setmetatable({ currentStep = 4 }, trap)
  elseif variant == "error" then
    local boom = setmetatable({}, { __index = function() error("RestedXP: Zugriff nicht erlaubt") end })
    _G.RXPGuides = boom
    _G.RXPCData = boom
  end
end

function M.addAddon(name)
  M.loaded[name] = true
end

-- Pawn nachbilden: values[itemID] = Zahl; mode "error": wirft Fehler, "text": liefert Text statt Zahl
function M.enablePawn(values, mode)
  M.loaded["Pawn"] = true
  M.pawnCalls = 0
  _G.PawnCommon = { LastUsedScaleName = "Testskala" }
  _G.PawnGetItemData = function(link)
    M.pawnCalls = M.pawnCalls + 1
    M.pawnLinks = M.pawnLinks or {}
    M.pawnLinks[#M.pawnLinks + 1] = tostring(link)
    if mode == "error" then error("Pawn: kaputt") end
    local id = tonumber(string.match(tostring(link), "item:(%d+)"))
    return { id = id }
  end
  _G.PawnGetSingleValueFromItem = function(data, scale)
    if mode == "text" then return "viel" end
    local v = values[data.id]
    return v
  end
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


---------------------------------------------------------------------------
-- Verändernde Spiel-Funktionen: jede wird gezählt und unabhängig von GoalHub geprüft (Klick, kein Kampf)
---------------------------------------------------------------------------

local function change(name)
  local entry = { name = name, click = M.clickDepth > 0, combat = W.inCombat == true }
  M.changes[#M.changes + 1] = entry
  M.changeCount[name] = (M.changeCount[name] or 0) + 1
  -- M.autoAllowed[name] = true: nur der Test des automatischen Munitionskaufs (der Spieler hat ihn ausdrücklich gewünscht) erlaubt einen Kauf ohne Klick
  if not entry.click and not (M.autoAllowed and M.autoAllowed[name]) then violation("Veränderung ohne Klick: " .. name) end
  if entry.combat then violation("Veränderung im Kampf: " .. name) end
end

local function firstFreeBagSlot(preferFamily)
  -- Munition landet zuerst im passenden Köcher bzw. Beutel (M.freeFamily[tasche] = 1 Pfeile, 2 Kugeln), wie im Spiel
  if preferFamily and M.freeFamily then
    for bag = 1, 4 do
      if M.freeFamily[bag] == preferFamily then
        for slot = 1, W.bagSize[bag] or 0 do
          if not (W.bags[bag] and W.bags[bag][slot]) then return bag, slot end
        end
      end
    end
  end
  for bag = 0, 4 do
    for slot = 1, W.bagSize[bag] or 0 do
      if not (W.bags[bag] and W.bags[bag][slot]) then return bag, slot end
    end
  end
  return nil
end

local function moneyChanged()
  M.fire("PLAYER_MONEY")
  M.fire("BAG_UPDATE_DELAYED")
end

local function useContainerItem(bag, slot)
  change("UseContainerItem")
  if M.opts.sellErrors then error("UseContainerItem: absichtlicher Fehler des Probelaufs") end
  local item = W.bags[bag] and W.bags[bag][slot]
  if not item then return end
  local def = M.items[item.id] or {}
  if W.merchantOpen then
    -- Das Spiel drosselt schnelle Folgen: je Zeitschritt (0,1 s) höchstens sellLimit Verkäufe, der Rest verpufft
    local tick = floor(M.clockMs / 100)
    if M.sellTick ~= tick then M.sellTick, M.sellInTick = tick, 0 end
    M.sellInTick = M.sellInTick + 1
    M.sellPeak = math.max(M.sellPeak or 0, M.sellInTick)
    if M.sellInTick > (M.opts.sellLimit or 12) then
      M.throttled = (M.throttled or 0) + 1
      return
    end
    if M.opts.sellFails then return end
    -- Unabhängige Prüfung: nur graue Gegenstände mit Wert, nie Quest-Gegenstände
    if (def.quality or 1) ~= 0 or (def.sellPrice or 0) <= 0 or def.questItem or def.classID == 12 then
      violation("Falscher Gegenstand verkauft: " .. tostring(item.id) .. " (Qualität " .. tostring(def.quality) .. ")")
    end
    W.player.money = W.player.money + (def.sellPrice or 0) * item.count
    W.bags[bag][slot] = nil
    M.sold[#M.sold + 1] = { id = item.id, count = item.count, quality = def.quality }
    moneyChanged()
  elseif W.bankOpen and (bag == -1 or bag >= 5) then
    local toBag, toSlot = firstFreeBagSlot()
    if not toBag then return end -- Taschen voll: das Spiel meldet einen Fehler, nichts passiert
    W.bags[toBag] = W.bags[toBag] or {}
    W.bags[toBag][toSlot] = item
    W.bags[bag][slot] = nil
    M.fire("BAG_UPDATE_DELAYED")
  else
    violation("Gegenstand benutzt, ohne Händler und ohne Bank: " .. tostring(item.id))
  end
end

local function pickupContainerItem(bag, slot)
  change("PickupContainerItem")
  if W.cursor then violation("Mauszeiger schon belegt") return end
  local item = W.bags[bag] and W.bags[bag][slot]
  if item then W.cursor = { bag = bag, slot = slot, item = item } end
end

function M.installChanging()
  -- Nur die alte Fassung hat die Funktionen als Globale; die moderne hängt sie an C_Container (installChangingModern)
  if M.variant ~= "modern" then
    UseContainerItem = useContainerItem
    PickupContainerItem = pickupContainerItem
  end
end

function M.installChangingModern()
  C_Container.UseContainerItem = useContainerItem
  C_Container.PickupContainerItem = pickupContainerItem
end

function M.installMerchantAndMail(opts)
  ATTACHMENTS_MAX_SEND = 12
  if not opts.noWindows then
    MerchantFrame = createFrame("Frame", "MerchantFrame")
    BankFrame = createFrame("Frame", "BankFrame")
    MailFrame = createFrame("Frame", "MailFrame")
    SendMailFrame = createFrame("Frame", "SendMailFrame", MailFrame)
    TradeFrame = createFrame("Frame", "TradeFrame")
    AuctionFrame = createFrame("Frame", "AuctionFrame")
    GuildBankFrame = createFrame("Frame", "GuildBankFrame")
    AuctionHouseFrame = createFrame("Frame", "AuctionHouseFrame")
    CraftFrame = createFrame("Frame", "CraftFrame")
    GuildBankFrame._shown, AuctionHouseFrame._shown, CraftFrame._shown = false, false, false
    MerchantFrame._shown, BankFrame._shown, MailFrame._shown = false, false, false
    SendMailFrame._shown, TradeFrame._shown, AuctionFrame._shown = false, false, false
  end
  function GetNumTrainerServices() read() return W.trainerOpen and #W.trainerServices or 0 end
  function GetTrainerServiceInfo(i) read() return W.trainerOpen and W.trainerServices[i] or nil end
  function GetMerchantNumItems() read() return W.merchantOpen and #W.merchant or 0 end
  function GetMerchantItemLink(i)
    read()
    local e = W.merchantOpen and W.merchant[i]
    return e and maybeSecret(M.link(e.id)) or nil
  end
  if not opts.noMerchantItemID then
    function GetMerchantItemID(i)
      read()
      local e = W.merchantOpen and W.merchant[i]
      return e and maybeSecret(e.id) or nil
    end
  end
  function GetMerchantItemInfo(i)
    read()
    local e = W.merchantOpen and W.merchant[i]
    if not e then return nil end
    local def = M.items[e.id] or {}
    if M.variant == "modern" then
      -- neue Reihenfolge: Name, Symbol, Preis, Menge, Vorrat, kaufbar, nutzbar, Sondertausch
      return maybeSecret(def.name), def.texture, maybeSecret(e.price), maybeSecret(e.quantity or 1), maybeSecret(e.available or -1),
        e.purchasable ~= false, e.usable ~= false, maybeSecret(e.extended == true)
    end
    -- alte Reihenfolge: Name, Symbol, Preis, Menge, Vorrat, nutzbar, Sondertausch
    return maybeSecret(def.name), def.texture, maybeSecret(e.price), maybeSecret(e.quantity or 1), maybeSecret(e.available or -1),
      e.usable ~= false, maybeSecret(e.extended == true)
  end
  if M.variant == "modern" and not opts.noMerchantTable then
    C_MerchantFrame = { GetItemInfo = function(i)
      read()
      local e = W.merchantOpen and W.merchant[i]
      if not e then return nil end
      local def = M.items[e.id] or {}
      return { name = maybeSecret(def.name), texture = def.texture, price = maybeSecret(e.price), stackCount = maybeSecret(e.quantity or 1),
        numAvailable = maybeSecret(e.available or -1), isPurchasable = e.purchasable ~= false, isUsable = e.usable ~= false,
        hasExtendedCost = maybeSecret(e.extended == true) }
    end }
  end
  if not opts.noCostInfo then
    function GetMerchantItemCostInfo(i)
      read()
      local e = W.merchantOpen and W.merchant[i]
      if not e then return nil end
      return maybeSecret(e.costCount or (e.extended and 1 or 0))
    end
  end
  function BuyMerchantItem(index, quantity)
    change("BuyMerchantItem")
    local e = W.merchantOpen and W.merchant[index]
    if not e then violation("Kaufen ohne offenen Händler") return end
    quantity = quantity or 1
    if M.opts.buyRefuse then return end -- das Spiel lehnt den Kauf still ab
    local def = M.items[e.id] or {}
    if quantity > (def.stack or 1) then violation("Kaufmenge " .. quantity .. " über der Stapelgröße " .. tostring(def.stack)) return end
    local cost = e.price * math.ceil(quantity / (e.quantity or 1))
    if W.player.money < cost then M.buyRefused = (M.buyRefused or 0) + 1 return end
    if e.available and e.available >= 0 then
      quantity = math.min(quantity, e.available) -- mehr als da ist, gibt es nicht
      if quantity <= 0 then return end
      e.available = e.available - quantity
    end
    local bag, slot = firstFreeBagSlot(def.classID == 6 and (def.subclassID == 2 and 1 or 2) or nil)
    if not bag then return end
    W.player.money = W.player.money - cost
    W.bags[bag] = W.bags[bag] or {}
    W.bags[bag][slot] = { id = e.id, count = quantity, bound = false }
    M.bought[#M.bought + 1] = { id = e.id, count = quantity }
    moneyChanged()
  end
  -- Rückkauf beim offenen Händler (nur für den Spieler; GoalHub ruft das nie auf, es hängt sich per hooksecurefunc daran).
  -- Mock.world.buyback = { { id, count, price } }: der Gegenstand kommt in die erste freie Tasche, der Preis geht vom Geld ab.
  function BuybackItem(index)
    local e = W.merchantOpen and W.buyback and W.buyback[index]
    if not e then return end
    if W.player.money < e.price then return end
    local bag, slot = firstFreeBagSlot()
    if not bag then return end
    W.player.money = W.player.money - e.price
    W.bags[bag] = W.bags[bag] or {}
    W.bags[bag][slot] = { id = e.id, count = e.count or 1, bound = false }
    table.remove(W.buyback, index)
    -- Wie im Spiel kommt das Geldereignis erst nach dem Aufruf (nach dem Haken auf BuybackItem)
    M.timerSeq = M.timerSeq + 1
    M.timers[#M.timers + 1] = { due = M.clockMs + 200, fn = function() M.fire("PLAYER_MONEY") M.fire("BAG_UPDATE_DELAYED") end, seq = M.timerSeq }
  end
  -- Rückkauf-Plätze lesen (Annahme wie in GoalHub: GetNumBuybackItems, GetBuybackItemInfo(platz) = Name, Symbol, Preis, Anzahl)
  function GetNumBuybackItems() read() return W.merchantOpen and W.buyback and #W.buyback or 0 end
  function GetBuybackItemInfo(index)
    read()
    local e = W.merchantOpen and W.buyback and W.buyback[index]
    if not e then return nil end
    return "Rückkauf " .. tostring(e.id), 134400, e.price, e.count or 1, 1, true
  end
  -- Link des Rückkauf-Platzes (Annahme wie in GoalHub: GetBuybackItemLink(platz)); Mock.world.buyback[i].noLink = true: Lesefehler
  function GetBuybackItemLink(index)
    read()
    local e = W.merchantOpen and W.buyback and W.buyback[index]
    if not e or e.noLink then return nil end
    return M.link(e.id)
  end
  function ClickSendMailItemButton(n)
    change("ClickSendMailItemButton")
    if not W.mailOpen or not W.sendTab then violation("Anhang ohne offenen Reiter Senden") return end
    if type(n) ~= "number" or n < 1 or n > ATTACHMENTS_MAX_SEND then violation("Anhangsnummer außerhalb: " .. tostring(n)) return end
    if M.opts.mailGhost then return end -- das Spiel nimmt den Anhang nicht an: der Gegenstand bleibt am Mauszeiger
    if W.cursor and not W.sendAttach[n] then
      if W.cursor.item.bound ~= false then violation("Gebundener Gegenstand in den Brief gelegt: " .. tostring(W.cursor.item.id)) end
      W.sendAttach[n] = W.cursor
      W.sendAttach[n].at = M.clockMs
      W.cursor.item.locked = true
      W.cursor = nil
    end
  end
  function GetSendMailItem(n)
    read()
    local a = W.sendAttach[n]
    if not a then return nil end
    if M.opts.mailDelay and M.clockMs - (a.at or 0) < 1000 then return nil end -- das Spiel füllt den Platz erst später
    local def = M.items[a.item.id] or {}
    return maybeSecret(def.name), def.texture, a.item.count, def.quality
  end
  function GetSendMailItemLink(n)
    read()
    local a = W.sendAttach[n]
    if not a then return nil end
    return maybeSecret(M.link(a.item.id))
  end
  function ClearCursor() M.cursorClears = (M.cursorClears or 0) + 1 W.cursor = nil M.cursorInfo = nil end
  function CursorHasItem() read() return W.cursor ~= nil end
  SendMailNameEditBox = createFrame("EditBox", "SendMailNameEditBox")
  if opts.noMailTab then return end
  if M.variant == "modern" then
    function MailFrameTab_OnClick(_, tab)
      change("MailFrameTab_OnClick")
      if W.mailOpen then W.sendTab = (tab == 2) if SendMailFrame then SendMailFrame._shown = W.sendTab end end
    end
  else
    MailFrameTab2 = createFrame("Button", "MailFrameTab2")
    MailFrameTab2.Click = function()
      change("MailFrameTab2:Click")
      if W.mailOpen then W.sendTab = true if SendMailFrame then SendMailFrame._shown = true end end
    end
  end
end

-- Aufrufe, die GoalHub NIE machen darf: jeder Aufruf ist ein Verstoß
function M.installForbidden()
  for _, name in ipairs({ "SendMail", "DeleteCursorItem", "DeleteInboxItem", "TakeInboxItem", "TakeInboxMoney",
    "AutoLootMailItem", "PickupPlayerMoney", "SetSendMailMoney", "SetSendMailCOD", "AcceptTrade", "InitiateTrade",
    "PetAbandon", "PetDismiss" }) do
    _G[name] = function(...)
      if M.playerAction and M["real" .. name] then
        return M["real" .. name](...) -- der Spieler selbst klickt (Probelauf), nicht GoalHub
      end
      M.forbidden[#M.forbidden + 1] = name
      M.forbiddenCount[name] = (M.forbiddenCount[name] or 0) + 1
      violation("Verbotener Aufruf: " .. name)
    end
  end
end

-- Die Daten zum Zugriff des Probelaufs
function M.sendMail()
  local out = { recipient = SendMailNameEditBox and SendMailNameEditBox._text or "", items = {} }
  for n = 1, 12 do
    local a = W.sendAttach[n]
    if a then out.items[#out.items + 1] = { n = n, id = a.item.id, bound = a.item.bound } end
  end
  return out
end

function M.resetChanges()
  M.changes, M.changeCount, M.sold, M.bought, M.forbidden, M.forbiddenCount = {}, {}, {}, {}, {}, {}
  M.throttled, M.buyRefused, M.sellPeak = 0, 0, 0
end

local function itemIDOf(x)
  if type(x) == "number" then return x end
  if type(x) == "string" then
    return tonumber(x) or tonumber(string.match(x, "item:(%d+)"))
  end
  return nil
end

local function installIdentity()
  -- 0.12.2: UnitName(einheit) kennt auch "target" und "mouseover" aus M.units (Standard und "player": der Spieler)
  function UnitName(unit)
    read()
    local u = unit and unit ~= "player" and M.units[unit] or nil
    if u then return u.name end
    return W.player.name
  end
  function GetRealmName() read() return W.player.realm end
  function UnitClass() read() return W.player.class, W.player.class, 3 end
  function UnitLevel() read() return W.player.level end
  function UnitFactionGroup() read() return W.player.faction, W.player.faction end
  function GetMoney() read() return maybeSecret(W.player.money) end
end

-- 0.8.1 nach Prüfung: "Hat der Charakter die Quest im Log?" Standard: steht sie in M.questLogEntries (keine Kopfzeile) oder in M.questLog.
-- Überschreibbar mit M.onQuest[questID] = true / false / "error" (die Schnittstelle wirft) / "unknown" (liefert nil)
M.onQuest = {}
-- Wiederholbare/tägliche Quests (0.11.1): M.repeatable[questID] = true / "error" / "unknown"; Standard: nicht wiederholbar. opts.noRepeatable entfernt die Funktion.
M.repeatable = {}
local function questLogPosition(id)
  for i, e in ipairs(M.questLogEntries or {}) do
    if e.questID == id and not e.isHeader then return i end
  end
  return M.questLog and M.questLog[id] or nil
end
M.questLogPosition = questLogPosition

-- 0.6.0 (Meine Ziele): Erfahrung, Ehre, Haken, Post nehmen. Ereignis PLAYER_MONEY kommt wie im Spiel erst kurz NACH dem Aufruf.
local function installGoalsCommon()
  M.pvpKills = 0
  M.knownSpells = {}
  M.spellNames = {}
  M.questLogEntries = {} -- { title, questID, isHeader, complete, objectives = { { text, type } }, special = itemID (Quest-Gegenstand zum Benutzen) }
  function UnitXP() read() return maybeSecret(W.player.xp) end
  function UnitXPMax() read() return maybeSecret(W.player.xpMax) end
  if not M.opts.noHonor then
    function GetPVPSessionStats() read() return maybeSecret(M.pvpKills), 0 end
  end
  function hooksecurefunc(name, hook, third)
    -- zwei Schreibweisen: hooksecurefunc("Name", fn) und hooksecurefunc(Tabelle, "Name", fn)
    local holder, key = _G, name
    if type(name) == "table" then holder, key, hook = name, hook, third end
    local original = holder[key]
    if type(original) ~= "function" then error("hooksecurefunc: " .. tostring(key) .. " ist keine Funktion") end
    M.hooked = M.hooked or {}
    M.hooked[#M.hooked + 1] = key
    holder[key] = function(...)
      local packed = { original(...) }
      hook(...)
      return unpack_(packed)
    end
  end
  local function moneyLater()
    M.timerSeq = M.timerSeq + 1
    M.timers[#M.timers + 1] = { due = M.clockMs + 200, fn = function() M.fire("PLAYER_MONEY") if W.mailOpen then M.fire("MAIL_INBOX_UPDATE") end end, seq = M.timerSeq }
  end
  -- GoalHub darf TakeInboxMoney und AutoLootMailItem nie aufrufen (installForbidden zählt jeden Aufruf als Verstoß). Nur die Eingaben
  -- des Spielers dürfen sie auslösen: Mock.playerTake(index) und Mock.playerLoot(index) setzen dafür M.playerAction.
  M.realTakeInboxMoney = function(index)
    local mail = W.mail[index]
    M.takeCalls = (M.takeCalls or 0) + 1
    if mail and (mail.money or 0) > 0 then
      W.player.money = W.player.money + mail.money
      mail.money = 0 -- die Kopfzeile ist ab jetzt leer (das Spiel meldet es erst später)
      moneyLater()
    end
  end
  M.realAutoLootMailItem = function(index)
    local mail = W.mail[index]
    M.takeCalls = (M.takeCalls or 0) + 1
    if mail then
      if (mail.money or 0) > 0 then
        W.player.money = W.player.money + mail.money
        mail.money = 0
        moneyLater()
      end
      mail.items = {}
    end
  end
  -- 0.11.1: Gold per Post an einen eigenen Charakter: SetSendMailMoney merkt den Betrag, SendMail schickt (Gebühr 30 Kupfer + Betrag verlassen die Börse)
  M.realSetSendMailMoney = function(amount)
    W.sendMoney = amount
  end
  M.realSendMail = function(recipient)
    local amount = W.sendMoney or 0
    W.sendMoney = 0 -- nach dem Absenden ist das Feld leer (der Haken läuft erst danach)
    W.player.money = W.player.money - amount - 30
    moneyLater()
  end
  function GetSendMailMoney() read() return W.sendMoney or 0 end
  function M.playerSend(recipient, copper)
    M.playerAction = true
    local ok, err = realPcall(function()
      _G.SetSendMailMoney(copper)
      _G.SendMail(recipient, "Betreff", "Text")
    end)
    M.playerAction = false
    if not ok then error(err, 0) end
  end
  function M.playerTake(index)
    M.playerAction = true
    local ok, err = realPcall(_G.TakeInboxMoney, index)
    M.playerAction = false
    if not ok then error(err, 0) end
  end
  function M.playerLoot(index)
    M.playerAction = true
    local ok, err = realPcall(_G.AutoLootMailItem, index)
    M.playerAction = false
    if not ok then error(err, 0) end
  end
end

-- Zauber und Quest-Log: moderne und alte Fassung
local function installGoalsModern(opts)
  function IsPlayerSpell(id) read() return maybeSecret(M.knownSpells[id] == true) end
  C_Spell = { GetSpellInfo = function(id)
    read()
    local name = M.spellNames[id]
    return name and { name = name, spellID = id } or nil
  end }
  C_QuestLog.GetNumQuestLogEntries = function() read() return #M.questLogEntries, #M.questLogEntries end
  C_QuestLog.GetInfo = function(i)
    read()
    local e = M.questLogEntries[i]
    if not e then return nil end
    return { title = e.title, questID = e.questID, isHeader = e.isHeader == true, frequency = e.frequency or 0 } -- 0.11.1-f: Häufigkeit (0 = Standard, 1 = täglich, 2 = wöchentlich)
  end
  if not opts.noIsOnQuest then
    C_QuestLog.IsOnQuest = function(id)
      read()
      local forced = M.onQuest[id]
      if forced == "error" then error("IsOnQuest: Fehler") end
      if forced == "unknown" then return nil end
      if forced ~= nil then return forced end
      return questLogPosition(id) ~= nil
    end
  end
  if not opts.noRepeatable then
    C_QuestLog.IsRepeatableQuest = function(id)
      read()
      local forced = M.repeatable[id]
      if forced == "error" then error("IsRepeatableQuest: Fehler") end
      if forced == "unknown" then return nil end
      return forced == true
    end
  end
  C_QuestLog.IsComplete = function(id)
    read()
    for _, e in ipairs(M.questLogEntries) do if e.questID == id then return e.complete == true end end
    return false
  end
  -- 0.8.1 (Kann weg): Ziele einer Quest im Log und Quest-Gegenstand zum Benutzen
  if not opts.noQuestObjectives then
    C_QuestLog.GetQuestObjectives = function(id)
      read()
      for _, e in ipairs(M.questLogEntries) do
        if e.questID == id then
          local out = {}
          for i, o in ipairs(e.objectives or {}) do out[i] = { text = o.text, type = o.type or "item", finished = false } end
          return out
        end
      end
      return {}
    end
    C_QuestLog.GetQuestLogSpecialItemInfo = function(index)
      read()
      local e = M.questLogEntries[index]
      if e and e.special then return M.link(e.special) end
      return nil
    end
  end
end

local function installGoalsAlt(opts)
  function IsSpellKnown(id) read() return maybeSecret(M.knownSpells[id] == true) end
  function GetSpellInfo(id) read() return M.spellNames[id] end
  function GetNumQuestLogEntries() read() return #M.questLogEntries, #M.questLogEntries end
  function GetQuestLogTitle(i)
    read()
    local e = M.questLogEntries[i]
    if not e then return nil end
    -- Titel, Stufe, Gruppe, Kopfzeile, zugeklappt, erledigt (1 oder -1), Häufigkeit, questID
    return e.title, 10, 0, e.isHeader and true or nil, false, e.complete and 1 or -1, e.frequency or 0, e.questID
  end
  -- 0.8.1 (Kann weg): Ziele (Text, Art, erfüllt) und Quest-Gegenstand zum Benutzen
  function GetQuestLogLeaderBoard(i, index)
    read()
    local e = M.questLogEntries[index or 0]
    local o = e and e.objectives and e.objectives[i]
    if not o then return nil end
    return o.text, o.type or "item", false
  end
  function GetQuestLogSpecialItemInfo(index)
    read()
    local e = M.questLogEntries[index]
    if e and e.special then return M.link(e.special), 100000 + e.special, 0, false end
    return nil
  end
end

-- 0.7.1 (EXP-Buffs): Auren des Spielers, Erholung (Ausgeruht) und Gegenstandszählung.
-- Steuerbar: Mock.setAura(zauberID, restSekunden, stapel) / Mock.clearAura(zauberID), Mock.world.player.rested (Erholungs-EXP),
-- Mock.world.player.dead, Gegenstände mit Mock.put. Schnittstelle der Auren je nach Fassung oder opts.auraMode:
-- "direct" (C_UnitAuras.GetPlayerAuraBySpellID, Vorgabe bei modern), "index" (C_UnitAuras.GetAuraDataByIndex), "unitaura" (UnitAura, Vorgabe
-- bei alt), "none" (nichts davon).
M.auras = {}
M.auraCalls = 0

function M.setAura(spellID, remaining, stacks)
  M.auras[spellID] = { stacks = stacks or 1, expires = remaining and (7654321 + M.clockMs / 1000 + remaining) or 0, duration = remaining or 0 }
end

function M.clearAura(spellID)
  M.auras[spellID] = nil
end

-- Eine Aura ist weg, sobald ihre Ablaufzeit erreicht ist (wie im Spiel); ohne Ablaufzeit (0) bleibt sie
local function auraActive(id)
  local aura = M.auras[id]
  if not aura then return nil end
  if aura.expires > 0 and aura.expires <= 7654321 + M.clockMs / 1000 then return nil end
  return aura
end

local function auraList()
  local ids = {}
  for id in pairs(M.auras) do
    if auraActive(id) then ids[#ids + 1] = id end
  end
  table.sort(ids)
  return ids
end

local function auraData(id)
  local aura = auraActive(id)
  if not aura then return nil end
  return { spellId = id, name = "Aura " .. id, applications = maybeSecret(aura.stacks), expirationTime = maybeSecret(aura.expires),
    duration = maybeSecret(aura.duration) }
end

local function installAuras(variant, opts)
  M.auras = {}
  local mode = opts.auraMode or (variant == "alt" and "unitaura" or "direct")
  if mode == "direct" then
    C_UnitAuras = { GetPlayerAuraBySpellID = function(id) read() M.auraCalls = M.auraCalls + 1 return auraData(id) end }
  elseif mode == "index" then
    C_UnitAuras = { GetAuraDataByIndex = function(unit, index)
      read()
      M.auraCalls = M.auraCalls + 1
      local id = auraList()[index]
      return id and auraData(id) or nil
    end }
  elseif mode == "unitaura" then
    function UnitAura(unit, index)
      read()
      M.auraCalls = M.auraCalls + 1
      local id = auraList()[index]
      local aura = id and auraActive(id)
      if not aura then return nil end
      return "Aura " .. id, 1, maybeSecret(aura.stacks), nil, maybeSecret(aura.duration), maybeSecret(aura.expires), "player", false, false, id
    end
  end
  function GetXPExhaustion() read() return maybeSecret(W.player.rested) end
  function UnitIsDeadOrGhost() read() return W.player.dead == true end
end

local function countItem(id)
  read()
  local sum = 0
  for bag = 0, 4 do
    for _, item in pairs(W.bags[bag] or {}) do
      if item.id == id then sum = sum + item.count end
    end
  end
  return maybeSecret(sum)
end

local function installCommon()
  installIdentity()
  installGoalsCommon()
  createFrame("GameTooltip", "GameTooltip")
  function InCombatLockdown() return W.inCombat end
  function GetLocale() return M.locale or "deDE" end
  function GetBuildInfo() return "1.60.1", "99999", "Nov 1 2026", 16001 end

  -- Atlanten (0.8.0): Mock.atlasMissing[name] = true lässt einen Atlas fehlen, Mock.atlasAll = false lässt alle fehlen
  M.atlasMissing = M.atlasMissing or {}
  -- 0.15.1: diese fünf Namen des schlichten Metallrahmens gibt es in Forever nicht (aus den Spieldateien geprüft, Build 1.60.1.71139);
  -- Mock.atlasNotInForever = false lässt sie wieder da sein
  M.atlasNotInForever = {
    ["!UI-Frame-SimpleMetal-EdgeRight"] = true, ["UI-Frame-SimpleMetal-CornerBottomLeft"] = true, ["UI-Frame-SimpleMetal-CornerBottomRight"] = true,
    ["UI-Frame-SimpleMetal-CornerTopRight"] = true, ["_UI-Frame-SimpleMetal-EdgeBottom"] = true,
  }
  C_Texture = { GetAtlasInfo = function(name)
    if type(name) ~= "string" or M.atlasAll == false or M.atlasMissing[name] then return nil end
    if M.atlasNotInForever and M.atlasNotInForever[name] then return nil end
    -- Größen nur geschätzt (die echten kennt erst das Spiel)
    local w, h = 32, 32
    if string.find(name, "SimpleMetal-Corner", 1, true) then w, h = 28, 28
    elseif string.find(name, "SimpleMetal-Edge", 1, true) then w, h = 10, 10
    elseif string.find(name, "Corner", 1, true) then w, h = 64, 64
    elseif string.find(name, "Edge", 1, true) then w, h = 16, 16
    elseif string.find(name, "scrollbar", 1, true) then w, h = 8, 8
    elseif string.find(name, "search-border", 1, true) then w, h = 8, 22
    elseif string.find(name, "magnifyingglass", 1, true) then w, h = 12, 12
    end
    -- Der Frame-Spiegel setzt die echten Größen (Mock.atlasSizes)
    if M.atlasSizes and M.atlasSizes[name] then w, h = M.atlasSizes[name].w, M.atlasSizes[name].h end
    -- Ausschnitt im Bild: bewusst schief gewählt, damit ein Spiegeln im Probelauf zu erkennen ist
    -- Mock.atlasNoTexCoord = true: weder die Atlas-Info noch GetTexCoord liefern Texturkoordinaten
    if M.atlasNoTexCoord then return { width = w, height = h } end
    return { width = w, height = h, leftTexCoord = 0.125, rightTexCoord = 0.875, topTexCoord = 0.25, bottomTexCoord = 0.75 }
  end }
  RAID_CLASS_COLORS = { HUNTER = { r = 0.67, g = 0.83, b = 0.45 }, MAGE = { r = 0.41, g = 0.80, b = 0.94 }, WARRIOR = { r = 0.78, g = 0.61, b = 0.43 } }
  function SetPortraitTexture(tex, unit)
    read()
    tex._portraitUnit = unit
    tex._texture = "Portrait:" .. tostring(unit)
    M.portraitSets = (M.portraitSets or 0) + 1
  end
  local SLOT_NAMES = { HeadSlot = 1, NeckSlot = 2, ShoulderSlot = 3, ShirtSlot = 4, ChestSlot = 5, WaistSlot = 6, LegsSlot = 7, FeetSlot = 8,
    WristSlot = 9, HandsSlot = 10, Finger0Slot = 11, Finger1Slot = 12, Trinket0Slot = 13, Trinket1Slot = 14, BackSlot = 15,
    MainHandSlot = 16, SecondaryHandSlot = 17, RangedSlot = 18, TabardSlot = 19 }
  -- Die Texturen der Plätze heißen im Spiel anders als die Plätze (Datei, klein geschrieben: interface/paperdoll/ui-paperdoll-slot-*.png)
  local SLOT_TEXTURES = { HeadSlot = "Head", NeckSlot = "Neck", ShoulderSlot = "Shoulder", ShirtSlot = "Shirt", ChestSlot = "Chest", WaistSlot = "Waist",
    LegsSlot = "Legs", FeetSlot = "Feet", WristSlot = "Wrists", HandsSlot = "Hands", Finger0Slot = "Finger", Finger1Slot = "RFinger",
    Trinket0Slot = "Trinket", Trinket1Slot = "Trinket", BackSlot = "Rear", MainHandSlot = "MainHand", SecondaryHandSlot = "SecondaryHand",
    RangedSlot = "Ranged", TabardSlot = "Tabard" }
  function GetInventorySlotInfo(name)
    local id = SLOT_NAMES[name]
    if not id then error("Unbekannter Platz " .. tostring(name), 2) end
    return id, "Interface\\PaperDoll\\UI-PaperDoll-Slot-" .. SLOT_TEXTURES[name], false
  end
  function GetInventoryItemTexture(_, slot)
    read()
    local id = W.equipped[slot]
    local def = id and M.items[id]
    return def and ("Interface\\Icons\\Mock_" .. tostring(id)) or nil
  end
  function GetInventoryItemQuality(_, slot)
    read()
    local id = W.equipped[slot]
    local def = id and M.items[id]
    return def and def.quality or nil
  end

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
    if not W.mailOpen and not W.mailClosing then violation("Post gelesen, obwohl der Briefkasten zu ist") end
    return #W.mail, #W.mail
  end
  function GetInboxHeaderInfo(i)
    read()
    local mail = W.mail[i]
    if not mail then return nil end
    return "icon", "stationery", mail.sender, mail.subject or "Betreff", maybeSecret(mail.money), 0, maybeSecret(mail.daysLeft or 5), maybeSecret((#mail.items > 0) and #mail.items or nil), false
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

  M.installChanging()

  ITEM_MIN_SKILL = "Erfordert %s (%d)"
  for number, label in ipairs({ "Hasserfüllt", "Feindselig", "Unfreundlich", "Neutral", "Freundlich", "Wohlwollend", "Respektvoll", "Ehrfürchtig" }) do
    _G["FACTION_STANDING_LABEL" .. number] = label
  end
  LOCALIZED_CLASS_NAMES_MALE = { HUNTER = "Jäger", WARRIOR = "Krieger" }
  M.cursor = { 500, 500 }
  function GetCursorPosition() return M.cursor[1], M.cursor[2] end
  -- 0.6.0 Teil B: Zeiger mit Gegenstand, Ton, Umschalttaste, Chat-Link (Annahme für Forever: es gibt sie)
  M.cursorInfo = nil
  M.sounds = {}
  M.shift = false
  M.insertedLinks = {}
  function GetCursorInfo() read() if not M.cursorInfo then return nil end return unpack_(M.cursorInfo, 1, 4) end
  function PlaySound(id) M.sounds[#M.sounds + 1] = id end
  function IsShiftKeyDown() return M.shift end
  -- 0.14.0: Strg-Taste und Anprobe (Annahme, im Spiel prüfen: DressUpItemLink(link) öffnet die Anprobe und legt den Gegenstand an)
  M.ctrl = false
  M.dressUps = {}
  function IsControlKeyDown() return M.ctrl end
  function DressUpItemLink(link)
    if type(link) ~= "string" and type(link) ~= "number" then return false end
    M.dressUps[#M.dressUps + 1] = link
    return true
  end
  function ChatEdit_InsertLink(link) M.insertedLinks[#M.insertedLinks + 1] = link return false end
  -- Annahme für Forever: neuere Fassungen haben ChatFrameUtil.InsertLink (GoalHub hakt beide, nur wenn sie da sind)
  if not M.opts.noChatFrameUtil then
    ChatFrameUtil = { InsertLink = function(link) M.insertedLinks[#M.insertedLinks + 1] = link return false end }
  end
  -- Chat-Filter (0.21.0): Annahme für Forever: ChatFrame_AddMessageEventFilter wie in Retail; Probe ohne mit opts.noChatFilter
  M.chatFilters = {}
  if not M.opts.noChatFilter then
    function ChatFrame_AddMessageEventFilter(event, fn)
      M.chatFilters[event] = M.chatFilters[event] or {}
      table.insert(M.chatFilters[event], fn)
    end
  end
  function M.runChatFilters(event, msg, author)
    local list = M.chatFilters[event] or {}
    for _, fn in ipairs(list) do
      local r = { fn({}, event, msg, author, "", "", "", 0) }
      if r[1] then return nil end
      msg = r[2]
    end
    return msg
  end
  function OpenAllBags() M.bagsOpened = (M.bagsOpened or 0) + 1 end
  Minimap = createFrame("Frame", "Minimap")
  TRADE_SKILLS = "Berufe"
  SECONDARY_SKILLS = "Sekundäre Fertigkeiten"
  ITEM_SPELL_KNOWN = "Bereits bekannt"
  ITEM_MIN_LEVEL = "Benötigt Stufe %d"
  NUM_BAG_SLOTS = 4
  M.saved = {}
  M.raidRequests = 0
  GetNumSavedInstances = function() read() return #M.saved end
  GetSavedInstanceInfo = function(i)
    read()
    local e = M.saved[i]
    if not e then return nil end
    -- Name, ID, verbleibende Sekunden, Schwierigkeit, gesperrt, verlängert, Kennung, Raid ja/nein, Spielerzahl, Schwierigkeitsname,
    -- Zahl der Bosse, besiegte Bosse (0.11.1; ohne e.bosses liefert der Mock wie früher keine Bossanzahl)
    return maybeSecret(e.name), e.id or i, maybeSecret(e.reset), 1, e.locked ~= false, false, 0, e.raid ~= false, 10, "10", e.bosses, e.defeated
  end
  function RequestRaidInfo() M.raidRequests = M.raidRequests + 1 end
  function GetInventoryItemDurability(slot)
    read()
    M.durabilityCalls = (M.durabilityCalls or 0) + 1
    local d = W.durability[slot]
    if not d then return nil end
    return maybeSecret(d[1]), maybeSecret(d[2])
  end
  function GetInventoryItemCount(unit, slot)
    read()
    if slot == 0 then
      -- Nur im Simulator (tools/simulator setzt SIM) ohne eigenen Wert: knappe Munition, damit "Munition kaufen" zu sehen ist
      if W.ammo == nil and rawget(_G, "SIM") then
        if not M.simPlace then M.simPlace, M.playerMap = true, { map = 1411, x = 0.52, y = 0.45 } end -- in Durotar, dort kennt die Liste Händler
        return 150
      end
      return maybeSecret(W.ammo)
    end
    return 1
  end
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

-- 0.16.0: freie Plätze einer Tasche (Tipp "Taschen fast voll"); M.freeSlots[tasche] überschreibt die Zählung. Die Taschenart ist immer 0 (normal).
local function freeSlotsOf(bag)
  read()
  -- M.freeFamily[tasche] = false: die Taschenart fehlt (nil); eine Zahl überschreibt sie
  local family = 0
  if M.freeFamily and M.freeFamily[bag] ~= nil then family = M.freeFamily[bag] or nil end
  if M.freeSlots and M.freeSlots[bag] ~= nil then return M.freeSlots[bag], family end
  local n = W.bagSize[bag] or 0
  local used = 0
  for slot = 1, n do
    if W.bags[bag] and W.bags[bag][slot] then used = used + 1 end
  end
  return n - used, family
end

local function installModern(opts)
  C_Container = {
    GetContainerNumFreeSlots = freeSlotsOf,
    GetContainerNumSlots = function(bag)
      read()
      if (bag == -1 or bag >= 5 + (_G.NUM_REAGENTBAG_SLOTS or 0)) and not W.bankOpen then
        violation("Bank-Plätze gelesen, obwohl die Bank zu ist (Behälter " .. tostring(bag) .. ")")
      end
      return W.bagSize[bag] or 0
    end,
    GetContainerItemInfo = function(bag, slot)
      local item, def = containerInfo(bag, slot)
      if not item then return nil end
      return {
        iconFileID = def.texture, stackCount = maybeSecret(item.count), isLocked = item.locked == true, quality = def.quality,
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
    -- Gegenstandsklasse ohne Nachladen: ID, Typ, Untertyp, Platz, Symbol, Klasse, Unterklasse (opts.noItemInstant entfernt sie)
    GetItemInfoInstant = (not opts.noItemInstant) and function(id)
      read()
      local def = M.items[id]
      if not def then return nil end
      return id, def.type, def.subType, def.equipLoc, def.texture, def.classID, def.subclassID
    end or nil,
    GetItemCount = countItem,
    -- 0.11.1: "Einzigartig anlegbar" je Gegenstand (def.unique = true); opts.noUniqueness entfernt die Funktion
    GetItemUniquenessByID = (not opts.noUniqueness) and function(id)
      read()
      local def = M.items[id]
      return def and def.unique == true or false
    end or nil,
  }
  C_AddOns = { IsAddOnLoaded = function(name) return M.loaded[name] == true end }
  C_TooltipInfo = {
    GetBagItem = function(bag, slot)
      M.tooltipReads = (M.tooltipReads or 0) + 1
      local item = containerItem(bag, slot)
      if not item then return nil end
      local lines = {}
      local texts, reds = itemTooltipLines(item.id)
      for i, text in ipairs(texts) do
        lines[i] = { leftText = maybeSecret(text), leftColor = reds[text] and { r = 1, g = 0.125, b = 0.125 } or { r = 1, g = 1, b = 1 } }
      end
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
        isHeaderWithRep = f.hasRep == true,
        currentStanding = f.value, currentReactionThreshold = f.min, nextReactionThreshold = f.max }
    end,
    GetFactionDataByID = function(id)
      read()
      local f = (W.reputationsById or {})[id]
      if not f then return nil end
      return { name = f.name, factionID = id, reaction = maybeSecret(f.standing), isHeader = f.isHeader == true,
        currentStanding = f.value, currentReactionThreshold = f.min, nextReactionThreshold = f.max }
    end,
  }
  M.installChangingModern()
  M.tooltipPostCalls = {}
  if not opts.noTooltipProcessor then
    TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn)
      M.tooltipPostCalls[#M.tooltipPostCalls + 1] = fn
    end }
  end
  Enum = {
    TooltipDataType = { Item = 0 },
    BagIndex = { Backpack = 0, CharacterBankTab_1 = 6, CharacterBankTab_2 = 7, CharacterBankTab_3 = 8 },
    PlayerInteractionType = { Banker = 8, MailInfo = 17 },
    TradeskillRelativeDifficulty = { Optimal = 0, Medium = 1, Easy = 2, Trivial = 3 },
  }
  C_QuestLog = {
    IsQuestFlaggedCompleted = function(id) read() return M.completedQuests[id] == true end,
    GetTitleForQuestID = function(id)
      read()
      -- Mit opts.questLoading liefert das Spiel Titel erst nach Anforderung und Ereignis
      if opts.questLoading and M.loadedQuests[id] ~= true then return nil end
      return M.questTitles[id]
    end,
  }
  M.tracked = {}
  M.questLog = M.questLog or {}
  -- Verfolgung: nur Quests im Log (M.questLog[id] = Nummer im Log); opts.noTracking entfernt die Funktionen
  if not opts.noTracking then
    C_QuestLog.GetLogIndexForQuestID = function(id) read() return questLogPosition(id) end
    C_QuestLog.AddQuestWatch = function(id)
      if opts.trackingError then error("AddQuestWatch: nicht erlaubt") end
      M.tracked[#M.tracked + 1] = "watch:" .. tostring(id)
    end
    C_SuperTrack = { SetSuperTrackedQuestID = function(id)
      if opts.trackingError then error("SetSuperTrackedQuestID: nicht erlaubt") end
      M.tracked[#M.tracked + 1] = "super:" .. tostring(id)
    end }
  end
  if opts.questLoading then
    C_QuestLog.RequestLoadQuestByID = function(id)
      if opts.questRequestError then error("RequestLoadQuestByID: nicht erlaubt") end
      M.requestedCount[id] = (M.requestedCount[id] or 0) + 1
    end
  end
  installGoalsModern(opts)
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
    GetRecipeCooldown = function(recipeID)
      read()
      local recipe = W.tradeskill and W.tradeskill.recipes[recipeID - 1000]
      return recipe and maybeSecret(recipe.cooldown) or nil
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
        slots[#slots + 1] = { reagentType = 1, quantityRequired = reagent.secret and M.secret() or reagent.count,
          reagents = { reagent.noLink and {} or { itemID = reagent.id } } }
      end
      -- ein Zusatzplatz, den GoalHub ignorieren muss
      slots[#slots + 1] = { reagentType = 0, quantityRequired = 1, reagents = { { itemID = 6002 } } }
      return { reagentSlotSchematics = slots, outputItemID = recipe and recipe.result, quantityMin = recipe and recipe.makes or 1, quantityMax = recipe and recipe.makes or 1 }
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
  GetItemCount = countItem
  GetContainerNumFreeSlots = freeSlotsOf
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
    return def.texture, maybeSecret(item.count), item.locked == true, def.quality, false, false, maybeSecret(M.link(item.id)), false,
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
  -- 0.11.1: die Auskunft "wiederholbar?" gibt es auch in der alten Fassung (das Spiel kennt sie; Rückfall ohne sie: opts.noRepeatable)
  if not opts.noRepeatable then
    C_QuestLog = C_QuestLog or {}
    C_QuestLog.IsRepeatableQuest = function(id)
      read()
      local forced = M.repeatable[id]
      if forced == "error" then error("IsRepeatableQuest: Fehler") end
      if forced == "unknown" then return nil end
      return forced == true
    end
  end
  M.tracked = {}
  M.questLog = M.questLog or {}
  if not opts.noTracking then
    function GetQuestLogIndexByID(id) read() return questLogPosition(id) or 0 end
    function AddQuestWatch(index)
      if opts.trackingError then error("AddQuestWatch: nicht erlaubt") end
      M.tracked[#M.tracked + 1] = "watch:" .. tostring(index)
    end
  end
  installGoalsAlt(opts)
  GetItemInfo = itemInfoValues
  if not opts.noItemInstant then
    function GetItemInfoInstant(id)
      read()
      local def = M.items[id]
      if not def then return nil end
      return id, def.type, def.subType, def.equipLoc, def.texture, def.classID, def.subclassID
    end
  end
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
  function GetFactionInfoByID(id)
    read()
    local f = (W.reputationsById or {})[id]
    if not f then return nil end
    return f.name, "", maybeSecret(f.standing), f.min or 0, f.max or 1000, f.value or 0, false, false, f.isHeader and 1 or nil, false, false,
      false, false, id
  end
  function GetNumFactions() read() return #W.reputations end
  function GetFactionInfo(i)
    read()
    local f = W.reputations[i]
    if not f then return nil end
    return f.name, "", maybeSecret(f.standing), f.min or 0, f.max or 1000, f.value or 0, false, false, f.isHeader and 1 or nil, false, f.hasRep == true,
      false, false, f.factionID
  end

  -- Berufsfenster (alte Fassung); Eintrag 1 ist eine Kopfzeile, die GoalHub überspringen muss
  local names = { orange = "optimal", yellow = "medium", green = "easy", gray = "trivial" }
  function IsTradeSkillLinked() return W.tradeskill ~= nil and W.tradeskill.linked == true end
  function IsTradeSkillGuild() return W.tradeskill ~= nil and W.tradeskill.guild == true end
  function GetTradeSkillLine() return W.tradeskill and W.tradeskill.name or nil, 1, 300 end
  function GetNumTradeSkills()
    read()
    return W.tradeskill and (#W.tradeskill.recipes + 1) or 0
  end
  function GetTradeSkillCooldown(i)
    read()
    local recipe = W.tradeskill and W.tradeskill.recipes[i - 1]
    return recipe and maybeSecret(recipe.cooldown) or nil
  end
  function GetTradeSkillInfo(i)
    read()
    if not W.tradeskill then return nil end
    if i == 1 then return "Kopfzeile", "header" end
    local recipe = W.tradeskill.recipes[i - 1]
    if not recipe then return nil end
    return recipe.name, names[recipe.difficulty], 1
  end
  function GetTradeSkillItemLink(i)
    read()
    local recipe = W.tradeskill and W.tradeskill.recipes[i - 1]
    return recipe and recipe.result and M.link(recipe.result) or nil
  end
  function GetTradeSkillNumMade(i)
    read()
    local recipe = W.tradeskill and W.tradeskill.recipes[i - 1]
    local n = recipe and recipe.makes or 1
    return n, n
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
    return def.name, def.texture, reagent.secret and M.secret() or reagent.count, 0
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
  -- Retail-artige Berufe-Funktionen: Positionen in der Liste der Fertigkeiten unter den Kopfzeilen der Berufe.
  -- GetProfessions liefert: Beruf 1, Beruf 2, Archäologie, Angeln, Kochen, Erste Hilfe (Erste Hilfe: Classic).
  local function professionRows()
    local rows, inProf, secondary = {}, false, false
    for _, s in ipairs(W.skills) do
      if s.header then
        inProf = (s.name == TRADE_SKILLS or s.name == SECONDARY_SKILLS)
        secondary = (s.name == SECONDARY_SKILLS)
      elseif inProf then
        rows[#rows + 1] = { skill = s, secondary = secondary }
      end
    end
    return rows
  end
  local function indexOf(rows, name)
    for i, row in ipairs(rows) do
      if row.skill.name == name then return i end
    end
    return nil
  end
  function GetProfessions()
    read()
    local rows = professionRows()
    local main = {}
    for i, row in ipairs(rows) do
      if not row.secondary then main[#main + 1] = i end
    end
    return main[1], main[2], nil, indexOf(rows, "Angeln"), indexOf(rows, "Kochen"), indexOf(rows, "Erste Hilfe")
  end
  function GetProfessionInfo(i)
    read()
    local row = professionRows()[i]
    if not row then return nil end
    local s = row.skill
    return s.name, "icon", maybeSecret(s.rank), s.max, 0, 0, 0, 0
  end
end

-- 0.29.0 (Würfelzähler): C_LootHistory, GetLootRollItemLink und die Würfelfenster GroupLootFrame1 bis 4 mit NeedButton und GreedButton.
-- Mock.loot.encounters = { { encounterID = 1, drops = { { lootListKey = 1, itemHyperlink = "...", winner = nil, allPassed = false,
--   rollInfos = { { playerName = "Anna", playerClass = "MAGE", state = 0 }, ... } } } } }
-- Mock.loot.links[rollID] = Gegenstandslink; Mock.loot.secret = true macht Gegenstandslink und Zustände geheim.
-- Mock.lootReads zählt die Lesezugriffe auf die Würfelliste (sie zählen NICHT in Mock.reads: dieses Lesen ist im Kampf erlaubt).
local function installLoot()
  Enum = Enum or {}
  Enum.EncounterLootDropRollState = { NeedMainSpec = 0, NeedOffSpec = 1, Transmog = 2, Greed = 3, NoRoll = 4, Pass = 5 }
  M.loot = { encounters = {}, links = {}, secret = false }
  M.lootReads = 0
  local function view(drop)
    if not M.loot.secret then return drop end
    local copy = {}
    for k, v in pairs(drop) do copy[k] = v end
    copy.itemHyperlink = M.secret()
    copy.rollInfos = {}
    for i, roll in ipairs(drop.rollInfos or {}) do
      local r = {}
      for k, v in pairs(roll) do r[k] = v end
      r.state = M.secret()
      copy.rollInfos[i] = r
    end
    return copy
  end
  C_LootHistory = {
    GetAllEncounterInfos = function()
      M.lootReads = M.lootReads + 1
      local out = {}
      for _, e in ipairs(M.loot.encounters) do out[#out + 1] = { encounterName = "Boss", encounterID = e.encounterID, startTime = 0, duration = 60 } end
      return out
    end,
    GetSortedDropsForEncounter = function(id)
      M.lootReads = M.lootReads + 1
      for _, e in ipairs(M.loot.encounters) do
        if e.encounterID == id then
          local out = {}
          for _, d in ipairs(e.drops) do out[#out + 1] = view(d) end
          return out
        end
      end
      return nil
    end,
    GetSortedInfoForDrop = function(id, key)
      M.lootReads = M.lootReads + 1
      for _, e in ipairs(M.loot.encounters) do
        if e.encounterID == id then
          for _, d in ipairs(e.drops) do if d.lootListKey == key then return view(d) end end
        end
      end
      return nil
    end,
  }
  function GetLootRollItemLink(rollID)
    M.lootReads = M.lootReads + 1
    return M.loot.links[rollID]
  end
  NUM_GROUP_LOOT_FRAMES = 4
  for i = 1, 4 do
    local f = createFrame("Frame", "GroupLootFrame" .. i, UIParent)
    f._shown = false
    f.NeedButton = createFrame("Button", "GroupLootFrame" .. i .. "NeedButton", f)
    f.GreedButton = createFrame("Button", "GroupLootFrame" .. i .. "GreedButton", f)
  end
end

local function installIssecret()
  function issecretvalue(v) return secretSet[v] == true end
end

---------------------------------------------------------------------------
-- Einrichten
---------------------------------------------------------------------------

-- 0.9.0 (Farm-Sitzung): Instanz, Zonenname und die Textbausteine der eigenen Beute (deutsch und englisch wie im Spiel)
local function installFarm()
  M.inInstance, M.instanceType, M.zone = false, "none", "Brachland"
  -- 0.12.2 (Gegnertypen): Einheiten und Beutefenster. M.units[einheit] = { guid, ctype, name }; M.lootWindow = { slots = { { guid, ... }, ... } }.
  -- Jede Funktion zählt als Lesezugriff (read), damit der Kampf-Wächter greift. M.lootSecret: GetLootSourceInfo liefert einen geheimen Wert.
  M.units, M.lootWindow, M.lootSecret = {}, nil, false
  function UnitGUID(unit) read() local u = M.units[unit] return u and u.guid or nil end
  function UnitCreatureType(unit) read() local u = M.units[unit] return u and u.ctype or nil end
  function GetNumLootItems() read() return M.lootWindow and #M.lootWindow.slots or 0 end
  function GetLootSourceInfo(slot)
    read()
    local w = M.lootWindow
    local sources = w and w.slots[slot]
    if not sources then return end
    local out = {}
    for i, guid in ipairs(sources) do
      out[#out + 1] = M.lootSecret and M.secret() or guid
      out[#out + 1] = 1
    end
    return unpack_(out)
  end
  -- Nur der Ort, kein Inhalt: Schlachtfeld-Ruf fragt ihn bei jedem Ladebildschirm (0.27.0); darum zählt er nicht zu den Lesezugriffen von Y1
  function IsInInstance() M.instanceReads = (M.instanceReads or 0) + 1 return maybeSecret(M.inInstance), M.instanceType end
  function GetRealZoneText() read() return M.zone end
  -- 0.28.0 (Ruf-Rechner): das offene Fenster eines Questgebers. M.questWindow = { questID, title, items = { { id, count, name } } } oder nil (kein Fenster).
  -- Wie in Retail liefert GetQuestItemInfo("required", i) Name, Symbol, Anzahl, Qualität, benutzbar, Gegenstandsnummer.
  function GetQuestID() read() local w = M.questWindow return w and w.questID or 0 end
  function GetTitleText() read() local w = M.questWindow return w and w.title or "" end
  function GetNumQuestItems() read() local w = M.questWindow return w and #(w.items or {}) or 0 end
  -- 0.30.0 (Marken): Zahl der Währungen im Fenster. M.questWindow.currencies (Vorgabe 0)
  function GetNumQuestCurrencies() read() local w = M.questWindow return w and w.currencies or 0 end
  function GetQuestItemInfo(kind, i)
    read()
    local w = M.questWindow
    local item = kind == "required" and w and w.items and w.items[i] or nil
    if not item then return nil end
    return item.name, 100000 + item.id, item.count, 1, true, (not M.questItemNoID) and item.id or nil
  end
  function GetQuestItemLink(kind, i)
    read()
    local w = M.questWindow
    local item = kind == "required" and w and w.items and w.items[i] or nil
    return item and M.link(item.id) or nil
  end
  -- 0.16.0 (Farmplätze, Konkurrenz): Teilgebiet, Namensplaketten und Einheiten-Merkmale.
  -- M.subzone: Name des Teilgebiets. M.units[einheit] kennt zusätzlich player, party, raid, dead, tapped (alles true/false) und secretFlags (Merkmale geheim).
  -- M.plates = Liste von Einheitsnamen ("nameplate1" ...), die als Plaketten sichtbar sind (deren Daten stehen in M.units). M.platesMissing: es gibt
  -- C_NamePlate nicht; M.platesSecret: die Liste ist geheim. M.cvars: Einstellungen für GetCVar. M.freeSlots: Antwort von GetContainerNumFreeSlots je Tasche.
  M.subzone, M.plates, M.platesMissing, M.platesSecret, M.cvars, M.freeSlots = "", {}, false, false, { nameplateShowEnemies = "1" }, {}
  function GetSubZoneText() read() return M.subzone end
  function UnitExists(unit) if unit == "pet" then M.cliffReads = (M.cliffReads or 0) + 1 else read() end return M.units[unit] ~= nil end
  local function flagOf(unit, key)
    local u = M.units[unit]
    if u and u.secretFlags then return M.secret() end
    return u and u[key] == true or false
  end
  function UnitIsPlayer(unit) read() return flagOf(unit, "player") end
  function UnitInParty(unit) read() return flagOf(unit, "party") end
  function UnitInRaid(unit) read() local u = M.units[unit] if u and u.raid then return 0 end return nil end
  function UnitIsDead(unit) if unit == "pet" then M.cliffReads = (M.cliffReads or 0) + 1 else read() end return flagOf(unit, "dead") end
  function UnitIsTapDenied(unit) read() return flagOf(unit, "tapped") end
  function UnitIsUnit(a, b)
    read()
    if a == b then return true end
    local x, y = M.units[a], M.units[b]
    return x ~= nil and y ~= nil and x.guid ~= nil and x.guid == y.guid
  end
  function GetCVar(name) read() return M.cvars[name] end
  if not M.platesMissing then
    C_NamePlate = {
      GetNamePlates = function()
        read()
        if M.platesMissing then error("C_NamePlate gibt es hier nicht", 2) end
        if M.platesSecret then return M.secret() end
        local out = {}
        for i, token in ipairs(M.plates) do out[i] = { namePlateUnitToken = token } end
        return out
      end,
    }
  end
  if M.locale == "enUS" then
    LOOT_ITEM_SELF, LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %s.", "You receive loot: %sx%d."
    LOOT_ITEM_PUSHED_SELF, LOOT_ITEM_PUSHED_SELF_MULTIPLE = "You receive item: %s.", "You receive item: %sx%d."
    LOOT_ITEM_CREATED_SELF, LOOT_ITEM_CREATED_SELF_MULTIPLE = "You create: %s.", "You create: %sx%d."
  else
    LOOT_ITEM_SELF, LOOT_ITEM_SELF_MULTIPLE = "Ihr erhaltet Beute: %s.", "Ihr erhaltet Beute: %sx%d."
    LOOT_ITEM_PUSHED_SELF, LOOT_ITEM_PUSHED_SELF_MULTIPLE = "Ihr erhaltet Gegenstand: %s.", "Ihr erhaltet Gegenstand: %sx%d."
    LOOT_ITEM_CREATED_SELF, LOOT_ITEM_CREATED_SELF_MULTIPLE = "Ihr stellt her: %s.", "Ihr stellt her: %sx%d."
  end
end

-- Öffnet ein Beutefenster (0.12.2): guids = Liste der Quellen (je Platz eine; mehrere Plätze derselben Leiche wiederholen die GUID) und löst LOOT_OPENED aus.
function M.openLoot(guids)
  local slots = {}
  for i, guid in ipairs(guids) do slots[i] = { guid } end
  M.lootWindow = { slots = slots }
  M.fire("LOOT_OPENED")
end

function M.closeLoot()
  M.lootWindow = nil
  M.fire("LOOT_CLOSED")
end

-- Eine Beutemeldung wie im Spiel (kind: "loot" | "pushed" | "created"; count > 1 nimmt den Baustein "mehrere")
function M.lootText(id, count, kind)
  local name = ({ loot = "LOOT_ITEM_SELF", pushed = "LOOT_ITEM_PUSHED_SELF", created = "LOOT_ITEM_CREATED_SELF" })[kind or "loot"]
  if count and count > 1 then
    return string.format(_G[name .. "_MULTIPLE"], M.link(id), count)
  end
  return string.format(_G[name], M.link(id))
end

-- 0.17.0 (Auf der Karte zeigen): der Kartenpunkt des Spiels und die Position des Spielers. Nur in "modern" (die alte Fassung hat es nicht).
-- M.playerMap = { map, x, y } (nil: Instanz, das Spiel liefert nichts); M.mapSecret: die Position ist geheim; M.mapCan: C_Map.CanSetUserWaypointOnMap;
-- M.userWaypoint = { map, x, y } ist der Punkt, den das Spiel gerade zeigt (auch einer, den der Spieler selbst gesetzt hat: Mock.userSetWaypoint);
-- M.questWaypoints[questID] = { map, x, y }; M.waypointCalls zählt "set" und "clear"; M.superWaypoint ist der Verfolgungs-Zustand.
-- opts.noMap: die Funktionen fehlen ganz; opts.noGetWaypoint: nur Setzen und Entfernen, kein Lesen; opts.waypointError: Setzen wirft einen Fehler.
local function installMap(opts)
  M.playerMap, M.userWaypoint, M.mapCan, M.questWaypoints, M.mapSecret, M.waypointCalls, M.superWaypoint = { map = 1413, x = 0.52, y = 0.31 }, nil, true, {}, false, {}, nil
  function M.userSetWaypoint(map, x, y) M.userWaypoint = { map = map, x = x, y = y } end
  if opts.noMap then return end
  UiMapPoint = { CreateFromCoordinates = function(map, x, y) read() return { uiMapID = map, position = { x = x, y = y } } end }
  C_Map = {
    GetBestMapForUnit = function(unit) read() if not M.playerMap then return nil end return M.playerMap.map end,
    GetPlayerMapPosition = function(map, unit)
      read()
      local p = M.playerMap
      if not p or p.map ~= map then return nil end
      if M.mapSecret then return { x = M.secret(), y = M.secret() } end
      return { x = p.x, y = p.y, GetXY = function(self) return self.x, self.y end }
    end,
    CanSetUserWaypointOnMap = function(map) read() return M.mapCan end,
    SetUserWaypoint = function(point)
      read()
      if opts.waypointError then error("SetUserWaypoint: nicht erlaubt", 2) end
      M.userWaypoint = { map = point.uiMapID, x = point.position.x, y = point.position.y }
      M.waypointCalls[#M.waypointCalls + 1] = "set"
    end,
    ClearUserWaypoint = function() read() M.userWaypoint = nil M.waypointCalls[#M.waypointCalls + 1] = "clear" end,
  }
  -- Munitionshändler: Kartenname, Elternkarte und Kartengröße in Yard (Beispielwerte). opts.noMapSize / opts.noMapInfo lassen sie fehlen.
  M.mapInfo = { [1413] = { name = "Brachland", parentMapID = 1414 }, [1411] = { name = "Durotar", parentMapID = 1414 }, [1454] = { name = "Orgrimmar", parentMapID = 1414 } }
  M.mapSize = { [1413] = { 10000, 6700 }, [1411] = { 5300, 3500 }, [1454] = { 1400, 940 } }
  if not opts.noMapInfo then
    C_Map.GetMapInfo = function(map) read() return M.mapInfo[map] end
  end
  if not opts.noMapSize then
    C_Map.GetMapWorldSize = function(map) read() local s = M.mapSize[map] if s then return s[1], s[2] end return nil end
  end
  if not opts.noGetWaypoint then
    C_Map.GetUserWaypoint = function()
      read()
      local w = M.userWaypoint
      if not w then return nil end
      return { uiMapID = w.map, position = { x = w.x, y = w.y } }
    end
  end
  C_SuperTrack = C_SuperTrack or {}
  C_SuperTrack.SetSuperTrackedUserWaypoint = function(on) read() M.superWaypoint = on end
  C_QuestLog = C_QuestLog or {}
  C_QuestLog.GetNextWaypoint = function(id)
    read()
    local w = M.questWaypoints[id]
    if w then return w[1], w[2], w[3] end
    return nil
  end
end

-- 0.17.0 (soziale Ziele): Gilde, Gruppe, Freunde. M.guild, M.inGroup (Wahrheitswerte), M.friends (Zahl). In "alt" gibt es die Freundesliste (C_FriendList)
-- und die neuen Ereignisse nicht; opts.noFriends lässt sie auch in "modern" fehlen.
local function installSocialApi(variant, opts)
  M.guild, M.inGroup, M.friends = false, false, 0
  function IsInGuild() read() return M.guild end
  function IsInGroup() read() return M.inGroup end
  -- 0.17.0 (Weitersagen): SendChatMessage schreibt in M.sentChat ({ text, Kanal }); opts.noChat lässt die Funktion fehlen; GetGuildInfo nennt M.guildName
  ERR_TRADE_COMPLETE = "Handel abgeschlossen."
  M.sentChat, M.guildName = {}, "Die Testgilde"
  if not opts.noChat then
    function SendChatMessage(text, channel) read() if string.find((string.gsub(text, "||", "")), "|", 1, true) then error("SendChatMessage: ungueltiges Steuerzeichen |", 2) end M.sentChat[#M.sentChat + 1] = { text, channel } end
  end
  function GetGuildInfo(unit) read() if M.guild then return M.guildName, "Mitglied", 1 end return nil end
  if variant == "modern" and not opts.noFriends then
    C_FriendList = { GetNumFriends = function() read() return M.friends end }
  end
end

-- 0.31.0 (Klippen-Hilfe für Jäger): Fallen, Reiten, Flug, Schwimmen, Tastenbelegung. Die Lesezugriffe des Wächters zählen in M.cliffReads (nicht in
-- M.reads: der Wächter läuft bei Jägern im Takt, Tests mit "0 Lesezugriffe" über Zeitfenster bleiben so aussagekräftig; im Kampf muss M.cliffReads trotzdem stehen).
-- M.falling / M.mounted / M.onTaxi / M.flying / M.swimming (true/false/"secret"), M.bindings = { [aktion] = { taste1, taste2 } }, M.noCliffApi: die Funktionen fehlen.
local function installCliff(opts)
  M.falling, M.mounted, M.onTaxi, M.flying, M.swimming = false, false, false, false, false
  M.bindings, M.cliffReads = {}, 0
  if opts.noCliffApi then return end
  local function flagOfCliff(v)
    M.cliffReads = (M.cliffReads or 0) + 1
    if v == "secret" then return M.secret() end
    return v == true
  end
  function IsFalling() return flagOfCliff(M.falling) end
  function IsMounted() return flagOfCliff(M.mounted) end
  function UnitOnTaxi() return flagOfCliff(M.onTaxi) end
  function IsFlying() return flagOfCliff(M.flying) end
  function IsSwimming() return flagOfCliff(M.swimming) end
  function GetBindingKey(action)
    M.cliffReads = (M.cliffReads or 0) + 1
    local keys = M.bindings[action]
    if not keys then return nil end
    return keys[1], keys[2]
  end
  function GetBindingText(key) return "<" .. tostring(key) .. ">" end
end

function M.setup(variant, opts)
  opts = opts or {}
  M.variant, M.opts = variant, opts
  M.locale = opts.locale or "deDE"
  M.rejectTemplates = false
  M.templatesUsed = {}
  M.missingMethods = nil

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
  function GetTime() return 7654321 + M.clockMs / 1000 end
  -- 0.17.2: debugprofilestop (Millisekunden). Standard: die Uhr steht (Zeitbudgets greifen nicht); Mock.profileStep = n lässt jeden Aufruf n ms vergehen.
  function debugprofilestop() M.profileMs = (M.profileMs or 0) + (M.profileStep or 0) return M.profileMs end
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
  installAuras(variant, opts)
  -- CreateFont gibt es in allen Fassungen des Spiels: eine Schrift mit Name, Datei, Größe, Farbe (global unter ihrem Namen)
  function CreateFont(name)
    local font = { _isFont = true, name = name, path = nil, size = 12, color = { 1, 1, 1, 1 } }
    function font:SetFont(path, size, flags)
      if M.badFonts and M.badFonts[path] then return false end -- eine Schriftdatei, die es nicht gibt
      self.path, self.size, self.flags = path, size, flags return true
    end
    function font:GetFont() return self.path, self.size, self.flags end
    function font:SetTextColor(r, g, b, a) self.color = { r, g, b, a or 1 } end
    function font:GetTextColor() return self.color[1], self.color[2], self.color[3], self.color[4] end
    function font:SetShadowColor(r, g, b, a) self.shadowColor = { r, g, b, a or 1 } end
    function font:SetShadowOffset(x, y) self.shadowOffset = { x, y } end
    function font:SetJustifyH(value) self.justifyH = value end
    if type(name) == "string" then _G[name] = font end
    return font
  end
  M.installForbidden()
  if variant ~= "nothing" then installCliff(opts) end
  M.installMerchantAndMail(opts)
  installIssecret()
  installFarm()
  installSocialApi(variant, opts)
  C_Timer = { After = function(seconds, fn)
    if M.clickDepth > 0 then
      -- Ein im Klick vorgemerkter Zeitgeber gilt weiter als vom Klick ausgelöst
      local inner = fn
      fn = function()
        M.clickDepth = M.clickDepth + 1
        local ok, err = realPcall(inner)
        M.clickDepth = M.clickDepth - 1
        if not ok then error(err, 0) end
      end
    end
    M.timerSeq = M.timerSeq + 1
    M.timers[#M.timers + 1] = { due = M.clockMs + floor(seconds * 1000 + 0.5), fn = fn, seq = M.timerSeq }
  end }

  -- 0.15.1 (Vorführmodus): Screenshot() macht ein Bildschirmfoto; das Spiel meldet danach SCREENSHOT_SUCCEEDED oder SCREENSHOT_FAILED.
  -- Mock.screenshotMode: "ok" (Bestätigung nach 0,3 s), "fail" (Fehlermeldung nach 0,3 s), "silent" (nie eine Meldung), "error" (die Funktion wirft).
  -- opts.noScreenshot lässt die Funktion ganz fehlen. Mock.screenshotCalls zählt die Aufrufe. Mock.pressPrintKey() ist die Druck-Taste von Hand.
  M.screenshotMode, M.screenshotCalls = "ok", 0
  if not opts.noScreenshot then
    function Screenshot()
      M.screenshotCalls = M.screenshotCalls + 1
      if M.screenshotMode == "error" then error("Screenshot ist geschützt") end
      if M.screenshotMode == "ok" then
        C_Timer.After(0.3, function() M.fire("SCREENSHOT_SUCCEEDED") end)
      elseif M.screenshotMode == "fail" then
        C_Timer.After(0.3, function() M.fire("SCREENSHOT_FAILED") end)
      end
    end
  end
  function M.pressPrintKey()
    M.fire("SCREENSHOT_SUCCEEDED")
  end

  if variant == "modern" then
    -- CreateColor und Texture:SetGradient(orientation, farbe, farbe) kennt die neue Schnittstelle; in "alt" fehlt CreateColor
    function CreateColor(r, g, b, a)
      local color = { r = r, g = g, b = b, a = a or 1 }
      function color:GetRGB() return self.r, self.g, self.b end
      function color:GetRGBA() return self.r, self.g, self.b, self.a end
      return color
    end
    installModern(opts)
    installMap(opts)
    if opts.profApi == "professions" then installProfessionsList() end
  else
    installAlt(opts)
    NUM_BANKBAGSLOTS = 6
    -- in der alten Fassung gibt es einige Ereignisse nicht
    M.knownEvents.PLAYERBANKSLOTS_CHANGED = nil
    M.knownEvents.TRADE_SKILL_LIST_UPDATE = nil
    M.knownEvents.PLAYER_INTERACTION_MANAGER_FRAME_SHOW = nil
    M.knownEvents.PLAYER_INTERACTION_MANAGER_FRAME_HIDE = nil
    for _, e in ipairs({ "UI_INFO_MESSAGE", "GROUP_JOINED", "TRADE_ACCEPT_UPDATE", "ENCOUNTER_END", "CHAT_MSG_TEXT_EMOTE", "FRIENDLIST_UPDATE", "PLAYER_GUILD_UPDATE" }) do M.knownEvents[e] = nil end
    if opts.profApi == "professions" then installProfessionsList() end
  end
  installLoot()
end

