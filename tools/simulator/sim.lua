-- Brücke zwischen Simulator-Server und Mock: Mausüber, Klick, Mausrad, Tippen, Meldungen, Speichern.
-- Wird nach Mock.setup und VOR den Addon-Dateien geladen. Nur Entwicklungswerkzeug.
local M = Mock
SIM = {}

local create = CreateFrame
CreateFrame = function(kind, ...)
  local f = create(kind, ...)
  if kind == "Button" or kind == "CheckButton" then
    rawset(f, "RegisterForClicks", function(self, ...) self._clicks = { ... } end)
  end
  rawset(f, "IsMouseOver", function(self)
    local c = SIM.hovered
    while c do
      if c == self then return true end
      c = c._parent
    end
    return false
  end)
  if kind == "Slider" then
    rawset(f, "SetValueStep", function(self, step) self._step = step end)
  end
  if kind == "EditBox" then
    rawset(f, "SetMultiLine", function(self, flag) self._multi = flag and true or false end)
    rawset(f, "SetFocus", function(self) SIM.focusOn(self) end)
    rawset(f, "ClearFocus", function(self) SIM.focusOff(self) end)
  end
  return f
end

local function run(f, name, ...)
  local fn = f and f._scripts and f._scripts[name]
  if not fn then return end
  local ok, err = pcall(fn, f, ...)
  if not ok then M.luaErrors[#M.luaErrors + 1] = name .. ": " .. tostring(err) end
end

function SIM.focusOn(f)
  if SIM.focus == f then f._focus = true return end
  if SIM.focus then SIM.focusOff(SIM.focus) end
  SIM.focus = f
  f._focus = true
  run(f, "OnEditFocusGained")
end

function SIM.focusOff(f)
  if not f._focus then return end
  f._focus = false
  if SIM.focus == f then SIM.focus = nil end
  run(f, "OnEditFocusLost")
end

-- Der GameTooltip des Mocks merkt nur Zeilen: hier so ergänzt, dass jeder Tooltip des Addons sichtbar wird
local tip = GameTooltip
if tip then
  local own = tip.SetOwner
  rawset(tip, "SetOwner", function(self, ...)
    self:ClearLines()
    self._added, self._rich = nil, nil
    own(self, ...)
  end)
  rawset(tip, "SetText", function(self, text, r, g, b)
    self._added, self._rich = nil, nil
    self:AddLine(text, r, g, b, true)
    self:Show()
  end)
  local function itemLines(self, id)
    local def = id and M.items[id]
    self:AddLine(def and def.name or "?")
    self:AddLine("(" .. (SIM.itemNote or "Gegenstands-Tooltip: den zeichnet erst das Spiel") .. ")", 0.6, 0.6, 0.6, true)
  end
  rawset(tip, "SetHyperlink", function(self, link) itemLines(self, tonumber(tostring(link):match("item:(%d+)"))) end)
  rawset(tip, "SetBagItem", function(self) itemLines(self, nil) end)
  local inventory = tip.SetInventoryItem
  rawset(tip, "SetInventoryItem", function(self, unit, slot)
    local has = inventory(self, unit, slot)
    if has then itemLines(self, GetInventoryItemID and GetInventoryItemID(unit, slot)) end
    return has
  end)
end

local function find(seq)
  if not seq then return nil end
  for _, f in ipairs(M.frames) do
    if f._seq == seq then return f end
  end
end

local function cursor(x, y)
  if x and y and M.cursor then M.cursor = { x, y } end
end

local function hoverTo(f)
  local old = SIM.hovered
  if old == f then return end
  SIM.hovered = f
  if old then
    old.__over = false
    run(old, "OnLeave", true)
  end
  if f and (f._enabled ~= false or f._motionWhileDisabled) then run(f, "OnEnter", true) end
end

function SIM.hover(seq, x, y)
  cursor(x, y)
  hoverTo(find(seq))
end

local function accepts(f, button)
  local list = f._clicks
  if not list then return button == "LeftButton" end
  for _, entry in ipairs(list) do
    if entry == "AnyUp" or entry == "AnyDown" or entry == button .. "Up" or entry == button .. "Down" then return true end
  end
  return false
end

function SIM.click(seq, button, x, y)
  SIM.hover(seq, x, y)
  M.fire("GLOBAL_MOUSE_DOWN", button)
  local f = find(seq)
  if SIM.focus and SIM.focus ~= f then SIM.focusOff(SIM.focus) end
  if not f then return end
  if f._type == "EditBox" then
    SIM.focusOn(f)
    run(f, "OnMouseDown", button)
    return
  end
  if f._enabled == false then return end
  run(f, "OnMouseDown", button)
  run(f, "OnMouseUp", button, true)
  if (f._type == "Button" or f._type == "CheckButton") and accepts(f, button) then
    if f._type == "CheckButton" then f._checked = not f._checked end
    run(f, "OnClick", button, false)
  end
end

function SIM.wheel(seq, delta)
  run(find(seq), "OnMouseWheel", delta)
end

function SIM.slider(seq, fraction)
  local f = find(seq)
  if not f or f._enabled == false or not f._min or not f._max then return end
  local value = f._min + (f._max - f._min) * math.max(0, math.min(1, fraction))
  -- wie im Spiel auf die Schrittweite runden und in den Grenzen bleiben
  if f._step and f._step > 0 then value = f._min + math.floor((value - f._min) / f._step + 0.5) * f._step end
  value = math.max(f._min, math.min(f._max, value))
  f._value = value
  run(f, "OnValueChanged", value, true)
end

function SIM.text(seq, text)
  local f = find(seq)
  if not f then return end
  -- nach Zeichen kürzen, nicht nach Bytes (Umlaute bleiben ganz)
  if f._maxLetters and f._maxLetters > 0 then
    local kept, count = {}, 0
    for ch in string.gmatch(text, "[^\128-\191][\128-\191]*") do
      count = count + 1
      if count > f._maxLetters then break end
      kept[count] = ch
    end
    text = table.concat(kept)
  end
  if f._text == text then return end
  f._text = text
  run(f, "OnTextChanged", true)
end

function SIM.key(seq, key)
  local f = find(seq)
  if not f then return end
  if key == "enter" then run(f, "OnEnterPressed") end
  if key == "tab" then run(f, "OnTabPressed") end
  if key == "escape" then
    run(f, "OnEscapePressed")
    SIM.focusOff(f)
  end
end

-- Esc ohne Eingabefeld: wie im Spiel schließen sich die Fenster aus UISpecialFrames
function SIM.escape()
  for _, name in ipairs(UISpecialFrames or {}) do
    local f = _G[name]
    if f and f._shown then f:Hide() end
  end
end

function SIM.info()
  local edits, nomouse = {}, {}
  for _, f in ipairs(M.frames) do
    if f._mouse == false then nomouse[#nomouse + 1] = f._seq end
    if f._type == "EditBox" and f:IsVisible() then
      edits[#edits + 1] = { seq = f._seq, text = tostring(f._text or ""), multi = f._multi or false, focus = SIM.focus == f }
    end
  end
  return { edits = edits, nomouse = nomouse }
end

-- Schon gemeldete Einträge merken: das Fehlerprotokoll des Addons bleibt stehen (Fehler melden, Diagnose)
local reported = {}

-- Alles, was seit dem letzten Aufruf schiefging (und was der Mock nicht kennt)
function SIM.problems()
  local out = {}
  for _, text in ipairs(M.luaErrors) do out[#out + 1] = text end
  for _, text in ipairs(M.violations) do out[#out + 1] = text end
  for label, info in pairs(M.ns.lastErrors or {}) do
    local text = label .. ": " .. tostring(type(info) == "table" and info.message or info)
    if not reported[text] then
      reported[text] = true
      out[#out + 1] = text
    end
  end
  M.luaErrors, M.violations, M.secretHits = {}, {}, 0
  return out
end

-- Gespeicherte Daten (GoalHubDB) als Lua-Quelltext, damit sie ein "/reload" (neue Lua-Umgebung) überleben
local function serialize(v, seen)
  local t = type(v)
  if t == "string" then return string.format("%q", v) end
  if t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "0" end
    return tostring(v)
  end
  if t == "boolean" then return tostring(v) end
  if t ~= "table" or seen[v] then return "nil" end
  seen[v] = true
  local parts = {}
  for k, x in pairs(v) do
    local kt = type(k)
    if (kt == "string" or kt == "number") and type(x) ~= "function" then
      parts[#parts + 1] = "[" .. serialize(k, seen) .. "]=" .. serialize(x, seen)
    end
  end
  seen[v] = nil
  return "{" .. table.concat(parts, ",") .. "}"
end

function SIM.save()
  return "return " .. serialize(M.ns.db, {})
end

-- Setzt die gespeicherten Daten in die laufende Datenbank (dieselbe Tabelle, damit Verweise gültig bleiben)
function SIM.restore(data)
  local db = M.ns.db
  for key in pairs(db) do db[key] = nil end
  for key, value in pairs(data) do db[key] = value end
end
