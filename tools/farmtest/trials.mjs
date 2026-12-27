// node tools/farmtest/trials.mjs — pro Gruppe ein frischer Zustand, nur synthetische Eingaben.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import fengari from "fengari";
import { checkSource } from "../check-lua51.mjs";

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;
const read = file => readFileSync(new URL("../../GoalHub/" + file, import.meta.url), "utf8");
const source = read("Farm/Trials.lua");
const compat = read("Compat.lua");
assert(!source.includes("\r") && !source.startsWith("\uFEFF"));
assert.deepEqual(checkSource(source), []);
let count = 0;
function test(name, body) {
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);
  function run(file, code) {
    const bytes = to_luastring(code);
    const status = lauxlib.luaL_loadbuffer(L, bytes, bytes.length, to_luastring("@" + file));
    if (status !== lua.LUA_OK || lua.lua_pcall(L, 0, 0, 0) !== lua.LUA_OK) {
      throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
    }
  }
  run("stubs", `
unpack = table.unpack
s = { level = 60, calls = 0, ledger = {}, sessions = {}, classes = {}, quotes = {}, scans = {},
  prices = {}, raw = {}, lookups = 0, npcCalls = 0, converts = 0, itemCalls = 0, classCalls = 0 }
local function read()
  s.calls = s.calls + 1
  assert(not s.combat)
end
secret = setmetatable({}, {__index = function() error("secret") end, __tostring = function() error("secret") end})
function issecretvalue(v) read() return rawequal(v, secret) end
function UnitLevel() read() return s.level end
function IsAddOnLoaded(name) read() return name == "Questie" and s.loaded end
C_Map = { GetMapInfo = function(map) read() return {name = "Ort" .. map} end }
function GetItemInfoInstant(id)
  read()
  s.classCalls = s.classCalls + 1
  return id, nil, nil, nil, nil, s.classes[id]
end
ns = {
  inCombat = function() return s.combat end,
  Ammo = {side = function() read() return "A" end},
  Places = {displayName = function(id) read() return "Ware" .. id end},
  Ledger = {list = function() read() return s.ledger end},
  Farm = {list = function() read() return s.sessions end},
  Prices = {visitScan = function(visit, age, selection)
    read()
    assert(selection and age == 3600)
    s.selection = selection
    for id in pairs(selection) do
      if s.scans[id] then visit(id, s.scans[id]) end
    end
    return "ok"
  end},
  Forecast = {unit = function(id, at, sale)
    read()
    s.prices[id] = (s.prices[id] or 0) + 1
    s.lastAt = at
    if sale then s.lastSale = sale end
    return table.unpack(s.quotes[id] or {0, "none"})
  end},
  ProfessionRouteData = {
    items = {
      [10] = {kind = "skin", mob = {40,60}},
      [11] = {kind = "fish", zones = {22,23}},
      [12] = {kind = "skin", mob = {1,8}},
      [13] = {kind = "meat", mob = {42,55}},
      [14] = {kind = "vendor"}
    },
    skinningZones = {
      {map = 20, mob = {50,56}, lvl = {48,56}}, {map = 21, mob = {54,60}, lvl = {54,60}},
      {map = 25, mob = {1,8}, lvl = {1,10}}, {map = 26, mob = {54,60}, lvl = {54,60}, f = "H"}
    },
    fishingZones = { {map = 22, lvl = {45,55}}, {map = 24, lvl = {47,58}} }
  }
}
local function queryItem(id, key)
  read()
  assert(key == "npcDrops")
  s.itemCalls = s.itemCalls + 1
  return s.raw[id]
end
local function queryNpc(id, key)
  read()
  s.npcCalls = s.npcCalls + 1
  if key == "name" then return "Tier" .. id end
  assert(key == "spawns")
  return { [id] = { {25,75}, {95,55} } }
end
local function convert(self, area)
  read()
  s.converts = s.converts + 1
  return area + 100
end
db = {QueryItemSingle = queryItem, QueryNPCSingle = queryNpc}
zoneDB = {GetUiMapIdByAreaId = convert}
Questie = {started = true}
QuestieLoader = {_modules = {QuestieDB = db, ZoneDB = zoneDB}}
function contains(ids, wanted)
  for _, id in ipairs(ids) do if id == wanted then return true end end
end
function validate(rows)
  assert(#rows <= 12)
  local seen = {}
  for _, r in ipairs(rows) do
    assert(not seen[r.key] and r.name == r.zone and r.name == "Ort" .. r.map)
    seen[r.key] = true
    assert(r.item == "Ware" .. r.id and not r.chance and not r.perHour)
    if r.center then
      assert(not r.npc and r.mx == .5 and r.my == .5 and (r.kind == "skin" or r.kind == "fish"))
    else
      assert(r.kind == "mob" and r.npc and r.mx >= 0 and r.my <= 1)
    end
  end
end
`);
  run("Compat.lua", "(function(...)\n" + compat + "\nend)('GoalHub', ns)");
  run("globals", 'setmetatable(_G, {__newindex = function(_, k) error(k) end})');
  run("Trials.lua", "(function(...)\n" + source + "\nend)('GoalHub', ns)");
  run(name, "local T = ns.FarmTrials\nassert(s.calls == 0)\n" + body);
  lua.lua_close(L);
  count++;
}

test("Ohne Runden, Questie und Preise", `
local ids = T.seeds()
assert(contains(ids, 10) and contains(ids, 11) and contains(ids, 13))
assert(not contains(ids, 12) and not contains(ids, 14))
local rows = T.rows(123)
validate(rows)
assert(#rows == 3 and rows[1].map == 21 and rows[2].map == 22)
for _, r in ipairs(rows) do assert(r.source == "none" and r.unit == nil and not r.stamp) end
assert(s.prices[10] == 1 and s.lastAt == 123 and s.itemCalls == 0)
s.level = 5
rows = T.rows(124)
assert(#rows == 1 and rows[1].id == 12 and #T.seeds() == 1)
`);

test("Leere Datenbank und fehlende Stufe", `
ns.ProfessionRouteData, ns.Farm, ns.Ledger, ns.Forecast = nil, nil, nil, nil
assert(#T.seeds() == 0 and #T.rows() == 0)
s.level = secret
assert(#T.seeds() == 0 and #T.rows() == 0)
`);

test("Kampf vor jedem Zugriff", `
s.combat, s.loaded = true, true
assert(#T.seeds() == 0 and #T.rows(secret, secret, secret) == 0 and s.calls == 0)
`);

test("Neue Plätze, stabile Reihenfolge und Quellen", `
s.quotes[10] = {321.9, "public", 94}
s.quotes[11] = {44, "vendor"}
local history = {{map = 21}, {key = "Ort20|Weg"}}
local rows = T.rows(100, history, {map = 21})
validate(rows)
assert(rows[1].map == 22 and rows[1].source == "vendor")
assert(rows[2].unit == 321 and rows[2].stamp == 94 and rows[2].source == "public")
local again = T.rows(100, history, {map = 21})
for i, r in ipairs(rows) do assert(r.key == again[i].key) end
s.quotes[10] = {-99, "ledger"}
s.quotes[11] = {1000, "invalid"}
for _, r in ipairs(T.rows(100)) do assert(not r.unit and r.source == "none") end
`);

test("Erst echte Verkaufsbilanz, dann begrenzte Scanauswahl", `
local function sale(id, sold, returned, streak, class)
  s.classes[id] = class
  s.ledger[#s.ledger+1] = {id=id, sold=sold, returned=returned, streak=streak}
  s.scans[id] = 9000
end
sale(31, 4, 1, 0, 7)
sale(32, 0, 1, 1, 7)
sale(33, 6, 1, 1, 7)
sale(34, 3, 3, 0, 7)
sale(35, 4, 0, 0, 2)
sale(36, 5, 0, 0, 4)
s.sessions = {{loot = {[37]={count=4}, [38]={count=0}, [39]={count=10}}}}
s.classes[37], s.classes[38], s.classes[39] = 7, 7, 4
local ids = T.seeds()
assert(contains(ids,31) and contains(ids,37) and s.selection[31] and not s.selection[37])
for _, id in ipairs({32,33,34,35,36,38,39}) do assert(not contains(ids,id) and not s.selection[id]) end
assert(not next(s.prices) and s.itemCalls == 0)
s.loaded, s.raw[31], s.raw[37] = true, 55, {56,56}
s.quotes[31], s.quotes[37] = {700,"ledger",50}, {300,"own"}
local rows = T.rows(100)
validate(rows)
assert(rows[1].id == 31 and rows[1].unit == 700 and rows[2].id == 37)
assert(s.lastSale == s.ledger[1] and s.lastAt == 100)
assert(rows[1].npc == "Tier55" and rows[1].map == 155 and rows[1].mx == .25 and rows[1].my == .75)
assert(rows[1].source == "ledger" and rows[2].source == "own")
assert(T.rows(100, {{zone = "Ort155"}})[1].id == 37)
`);

test("Questie nur zur Laufzeit, kein Mittelpunkt aus mehreren Spawns", `
s.loaded, s.raw[13] = true, {51,52}
s.quotes[13] = {25,"scan",42}
assert(#T.seeds() == 3 and s.itemCalls == 0)
local rows = T.rows(100)
validate(rows)
assert(rows[1].source == "scan" and not rows[1].center)
assert(rows[1].mx == .25 and rows[1].my == .75)
assert(#rows == 5)
Questie.started = false
assert(#T.rows(100) == 3)
Questie.started = true
s.raw[13] = nil
assert(#T.rows(100) == 3)
`);

test("Fehler, Geheimwerte und ungültige Punkte", `
s.loaded = true
s.raw[10], s.raw[11], s.raw[13] = secret, {secret}, {1,2,3}
s.quotes[10], s.quotes[11] = {secret,"own"}, {333,secret}
db.QueryNPCSingle = function(id,k)
  if k == "name" then
    if id == 1 then error("kaputt") end
    if id == 2 then return secret end
    return "Tier"
  end
  return { [33] = {secret, {secret,3}, {101,23}, {0,0}}, [34] = secret }
end
local rows = T.rows(100)
validate(rows)
assert(#rows == 3)
for _, r in ipairs(rows) do assert(not r.unit) end
db.QueryItemSingle = function() error("kaputt") end
assert(#T.rows(100) == 3)
db.QueryItemSingle = function() return 7 end
db.QueryNPCSingle = function(_,k) if k == "name" then return "Tier" end return {[1]={{10,20}}} end
zoneDB.GetUiMapIdByAreaId = function() return secret end
assert(#T.rows(100) == 3)
zoneDB.GetUiMapIdByAreaId = function() error("kaputt") end
assert(#T.rows(100) == 3)
`);

test("Stufenfilter und persönliche Auswahl bei vielen Verkäufen", `
for i=101,200 do
  s.classes[i] = 7
  s.ledger[#s.ledger+1] = {id=i, sold=2, returned=0, streak=0}
end
s.loaded, s.scans[117] = true, 99999
s.sessions, s.classes[30] = {{loot = {[30] = {count = 20}}}}, 7
s.raw[30], s.raw[117] = {1,2}, 3
zoneDB.GetUiMapIdByAreaId = function(_, area)
  if area == 1 then return 25 end
  return area + 100
end
local ids = T.seeds()
assert(#ids == 40 and contains(ids, 30) and contains(ids, 13))
assert(ids[3] == 117 and ids[4] == 30)
local found = {}
for _, row in ipairs(T.rows(200)) do
  assert(row.map ~= 25 and row.unit == nil)
  found[row.id] = true
end
assert(found[30] and found[117])
`);

test("Grenzen ab erstem Aufruf", `
s.loaded = true
local huge, spawns = {}, {}
for i=1,10000 do
  huge[i] = i
  spawns[i] = {{12,34}}
  s.classes[i+100] = 7
  s.ledger[i] = {id=i+100, sold=1, returned=0, streak=0}
end
local original = next
next = function(t,k)
  if t == huge or t == spawns then s.lookups = s.lookups + 1 end
  return original(t,k)
end
db.QueryItemSingle = function()
  s.itemCalls = s.itemCalls + 1
  return huge
end
db.QueryNPCSingle = function(id,k)
  s.npcCalls = s.npcCalls + 1
  if k == "name" then return "Tier" .. id end
  return spawns
end
local rows = T.rows(100)
validate(rows)
assert(#rows == 12 and s.classCalls <= 48 and s.itemCalls <= 20)
assert(s.npcCalls <= 64 and s.converts <= 48 and s.lookups <= 20*12+48)
local ids, seen = T.seeds(), {}
assert(#ids == 40)
for _, id in ipairs(ids) do assert(not seen[id]) seen[id] = true end
for _, r in ipairs(rows) do assert(seen[r.id]) end
`);
console.log("Trials: " + count + " Testgruppen und Lua-5.1-Sprachprüfung bestanden.");
