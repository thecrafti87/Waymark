local ADDON, ns = ...

-- Engine der Schätze: sammelt die Regeln, führt sie geschützt aus, filtert Ausgeblendetes,
-- sortiert nach score und merkt sich das Ergebnis bis invalidate().
--
-- Eine Regel: { id, order, titleKey, explainKey, run = function(ctx) -> finds, info }
--   finds = Liste von Funden (siehe newFind)
--   info  = optional { unavailable = "<Schlüssel>" } (Regel kann gerade nichts liefern)
--           oder   { note = "<Schlüssel>" } (Hinweis neben normalen Funden)
-- Ein Fund: { rule, itemID, key, link, icon, title, reason, where, score, canShow, searchText }
--   where = { char = "Name-Realm", container = "bags"|"bank"|"mail", bag, slot, mailIndex }

local Compat = ns.Compat

local Treasures = { rules = {}, order = {}, listeners = {} }
ns.Treasures = Treasures

local cache = nil

local function sortOrder()
  table.sort(Treasures.order, function(a, b)
    local ra, rb = Treasures.rules[a], Treasures.rules[b]
    if (ra.order or 0) ~= (rb.order or 0) then
      return (ra.order or 0) < (rb.order or 0)
    end
    return a < b
  end)
end

-- Meldet eine Regel an (eine Regel mit gleicher id ersetzt die alte)
function Treasures.register(rule)
  if type(rule) ~= "table" or not rule.id then
    return
  end
  if not Treasures.rules[rule.id] then
    table.insert(Treasures.order, rule.id)
  end
  Treasures.rules[rule.id] = rule
  sortOrder()
  cache = nil
end

-- Wer bei invalidate() informiert werden will (z. B. das Fenster)
function Treasures.addListener(fn)
  table.insert(Treasures.listeners, fn)
end

-- Verwirft das Ergebnis: der Bestand oder die Einstellungen haben sich geändert
function Treasures.invalidate()
  cache = nil
  for _, fn in ipairs(Treasures.listeners) do
    ns.safe("treasures:listener", fn)
  end
end

---------------------------------------------------------------------------
-- Ausblenden
---------------------------------------------------------------------------

function Treasures.ignoreKey(find)
  return tostring(find.rule) .. ":" .. tostring(find.key or find.itemID)
end

function Treasures.ignore(find)
  if ns.db then
    ns.db.ignored[Treasures.ignoreKey(find)] = true
  end
  Treasures.invalidate()
end

function Treasures.unignoreAll()
  if ns.db then
    for key in pairs(ns.db.ignored) do
      ns.db.ignored[key] = nil
    end
  end
  Treasures.invalidate()
end

function Treasures.ignoredCount()
  local count = 0
  if ns.db then
    for _ in pairs(ns.db.ignored) do
      count = count + 1
    end
  end
  return count
end

---------------------------------------------------------------------------
-- Funde bauen
---------------------------------------------------------------------------

-- Baut einen Fund. fields überschreibt die Vorgaben (title, reason, score, key, searchText, canShow ...).
function Treasures.newFind(ruleId, itemID, link, where, fields)
  local find = {
    rule = ruleId,
    itemID = itemID,
    link = link,
    icon = Compat.itemIcon(itemID),
    where = where,
    score = 0,
  }
  for key, value in pairs(fields or {}) do
    find[key] = value
  end
  if find.canShow == nil then
    -- Zeigen geht nur bei Gegenständen in den Taschen des aktuellen Charakters
    find.canShow = where ~= nil and where.container == "bags" and where.char == ns.charKey()
  end
  return find
end

-- Alles, was eine Regel über den Bestand wissen muss
local function buildContext()
  local db = ns.db or { chars = {}, settings = {}, ignored = {} }
  local myKey = ns.charKey()
  local ctx = {
    chars = db.chars,
    settings = db.settings,
    myKey = myKey,
    me = myKey and db.chars[myKey] or nil,
    keyOf = {},
    others = {},
    shared = { upgrades = {} }, -- Regeln dürfen einander hier etwas mitteilen
  }
  -- Liefert die Schnittstelle "gebunden" durchgehend nicht (alle Einträge nil), gilt das als Problem
  if ctx.me then
    local total, known = 0, 0
    for _, container in ipairs({ "bags", "bank" }) do
      for _, item in ipairs(ctx.me[container] or {}) do
        total = total + 1
        if item.bound ~= nil then
          known = known + 1
        end
      end
    end
    ctx.boundUnknown = total > 0 and known == 0
  end
  for key, rec in pairs(db.chars) do
    ctx.keyOf[rec] = key
    if key ~= myKey then
      ctx.others[#ctx.others + 1] = { key = key, rec = rec }
    end
  end
  table.sort(ctx.others, function(a, b)
    return a.key < b.key
  end)
  -- Kann der aktuelle Charakter diesem Charakter etwas schicken (Post)?
  -- Annahme, im Spiel prüfen: Post geht nur innerhalb desselben Realms und derselben Fraktion.
  -- Fehlt Realm oder Fraktion bei einem der beiden, gilt der Charakter nicht als erreichbar.
  function ctx.reachable(char)
    local me = ctx.me
    if type(me) ~= "table" or type(char) ~= "table" or char == me then
      return false
    end
    if type(me.realm) ~= "string" or type(char.realm) ~= "string" or me.realm ~= char.realm then
      return false
    end
    if type(me.faction) ~= "string" or type(char.faction) ~= "string" or me.faction ~= char.faction then
      return false
    end
    return true
  end
  -- Ruft fn(item, where) für Taschen, Bank und Post eines Charakters auf
  function ctx.eachItem(char, fn)
    if type(char) ~= "table" then
      return
    end
    for _, container in ipairs({ "bags", "bank", "mail" }) do
      for _, item in ipairs(char[container] or {}) do
        if item.id then
          fn(item, {
            char = ctx.keyOf[char],
            container = container,
            bag = item.bag,
            slot = item.slot,
            mailIndex = item.mailIndex,
          })
        end
      end
    end
  end
  return ctx
end

-- Für Zusätze außerhalb der Fundliste (Tooltip): derselbe Kontext, den die Regeln bekommen
Treasures.context = buildContext

local function better(a, b)
  if a.score ~= b.score then
    return a.score > b.score
  end
  local ta, tb = string.lower(tostring(a.title or "")), string.lower(tostring(b.title or ""))
  if ta ~= tb then
    return ta < tb
  end
  if a.rule ~= b.rule then
    return a.rule < b.rule
  end
  return (a.itemID or 0) < (b.itemID or 0)
end

---------------------------------------------------------------------------
-- Suchen
---------------------------------------------------------------------------

-- Die Fundliste, wenn sie schon ausgewertet ist (sonst nil): rechnet nie (die Seite "Dein Charakter" fragt damit nach bessere Ausrüstung)
function Treasures.cached()
  return cache and cache.finds or nil
end

-- Liefert zwei Werte: die sortierte Fundliste und die Zustände der Regeln
-- { id, titleKey, explainKey, state = "ok"|"empty"|"unavailable", reasonKey, count }.
-- Im Kampf wird nichts ausgewertet (nur ein schon vorhandenes Ergebnis geliefert).
function Treasures.find()
  if cache then
    return cache.finds, cache.states
  end
  if ns.inCombat() then
    return {}, {}
  end
  local ctx = buildContext()
  local ignored = (ns.db and ns.db.ignored) or {}
  local all, states = {}, {}
  for _, id in ipairs(Treasures.order) do
    local rule = Treasures.rules[id]
    local state = { id = id, titleKey = rule.titleKey, explainKey = rule.explainKey, state = "ok", count = 0 }
    local ok, result = ns.safe("rule:" .. id, function()
      local finds, info = rule.run(ctx)
      return { finds, info }
    end)
    if not ok or type(result) ~= "table" or type(result[1]) ~= "table" then
      state.state = "unavailable"
      state.reasonKey = "reasonRuleFailed"
    else
      local count = 0
      for _, find in ipairs(result[1]) do
        find.rule = find.rule or id
        if not ignored[Treasures.ignoreKey(find)] then
          all[#all + 1] = find
          count = count + 1
        end
      end
      state.count = count
      local info = result[2]
      if type(info) == "table" and info.unavailable then
        state.state = "unavailable"
        state.reasonKey = info.unavailable
      elseif count == 0 then
        state.state = "empty"
      end
      if type(info) == "table" and info.note then
        state.reasonKey = info.note
      end
      -- Ein schon formulierter Hinweis (z. B. mit Berufsnamen); gilt für die Sprache bei der Auswertung
      if type(info) == "table" and info.noteText then
        state.reasonText = info.noteText
      end
    end
    states[#states + 1] = state
  end
  -- Ein allgemeiner Hinweis, einmal und nicht je Regel: die Schnittstelle sagt nicht, was gebunden ist
  if ctx.boundUnknown then
    states[#states + 1] = { id = "bound", state = "unavailable", reasonKey = "hintBoundUnknown", count = 0, general = true }
  end
  table.sort(all, better)
  cache = { finds = all, states = states }
  return all, states
end

-- Ein Sprachwechsel macht die zwischengespeicherten Texte der Funde ungültig
ns.addHook("language", function()
  Treasures.invalidate()
end)
