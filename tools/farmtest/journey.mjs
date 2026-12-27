// node tools/farmtest/journey.mjs — eigener Lua-Zustand, echte Compat-Schicht, nur erfundene Orte.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import fengari from "fengari";
import { checkSource } from "../check-lua51.mjs";

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;
const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);
function run(name, source) {
  const bytes = to_luastring(source);
  const loaded = lauxlib.luaL_loadbuffer(L, bytes, bytes.length, to_luastring("@" + name));
  if (loaded !== lua.LUA_OK || lua.lua_pcall(L, 0, 0, 0) !== lua.LUA_OK) {
    throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
  }
}
function load(file) {
  const source = readFileSync(new URL("../../GoalHub/" + file, import.meta.url), "utf8");
  if (file === "Farm/Journey.lua") {
    assert(!source.includes("\r") && !source.startsWith("\uFEFF"));
    assert.deepEqual(checkSource(source), []);
  }
  run(file, "(function(...)\n" + source + "\nend)('GoalHub', ns)");
}
run("stubs", `
state = { now = 100, reads = 0, schedules = 0, char = "a", events = {}, hooks = {} }
local s = state
local function read()
  s.reads = s.reads + 1
  assert(not s.combat)
end
ns = {
  db = { chars = { a = { farm = { test = 17 } }, b = {} } },
  inCombat = function() return s.combat end,
  charKey = function() read() return s.char end,
  addHook = function(name, fn) s.hooks[name] = fn end,
  schedule = function(name, delay, fn)
    read()
    assert(delay == 5)
    if s.timer then return false end
    s.schedules = s.schedules + 1
    if s.noTimer then fn() return false end
    s.timer = fn
    return true
  end,
}
function tick()
  s.now = s.now + 5
  local fn = assert(s.timer)
  s.timer = nil
  fn()
end
function home()
  s.zone, s.sub, s.map, s.x, s.y = "Tal", "Steg", 1, 0.1, 0.3
  s.inside, s.w, s.h = false, 3500, 1750
end
home()
function time() read() return s.now end
function GetRealZoneText() read() return s.zone end
function GetSubZoneText() read() assert(not s.inside) return s.sub end
function IsInInstance() read() return s.inside end
function UnitIsDeadOrGhost() read() return s.dead or false end
function UnitOnTaxi() read() return s.taxi or false end
function UnitIsAFK() read() return s.afk or false end
function IsFlying() read() return s.flying or false end
function IsFalling() read() return s.falling or false end
function issecretvalue(v) read() return v == "secret" end
C_Map = {
  GetBestMapForUnit = function() read() assert(not s.inside) return s.map end,
  GetPlayerMapPosition = function(map) read() assert(map == s.map) return { x = s.x, y = s.y } end,
  GetMapWorldSize = function(map) read() return s.w, s.h end,
}
function CreateFrame()
  read()
  return {
    SetScript = function(self, script, fn) assert(script == "OnEvent") self.handler = fn end,
    RegisterEvent = function(self, name) s.events[name] = self.handler end,
  }
end
`);
load("Compat.lua");
run("globals", 'setmetatable(_G, { __newindex = function(_, k) error(k) end })');
load("Farm/Journey.lua");
let count = 0;
function test(name, body) {
  run(name, `
local J, s, rec = ns.Journey, state, ns.db.chars.a
local a = { key = "Tal|Steg", map = 1 }
local b = { key = "Tal|Kai", zone = "Tal", sub = "Kai", map = 2, mx = .2, my = .3, mn = 2 }
local function arrive()
  s.zone, s.sub, s.map, s.x, s.y = "Tal", "Kai", 2, .2, .3
end
local function estimate(o, row, expected, source, samples)
  local sec, kind, n = J.estimate(o, row, s.now)
  assert(sec == expected and kind == source and n == (samples or 0),
    tostring(sec) .. " " .. tostring(kind) .. " " .. tostring(n))
end
local function idle()
  local reads, schedules = s.reads, s.schedules
  if s.timer then tick() end
  assert(not s.timer and not J.pending() and not J.sample())
  assert(s.reads == reads and s.schedules == schedules)
end
home()
local o = J.origin()
${body}
idle()
assert(rec.farm.test == 17 and next(rec.farm) == "test")
`);
  count++;
}

test("Standort, Maßstab und Kartengrenzen", `
assert(s.schedules == 0 and not s.timer and not next(s.events))
assert(o.key == a.key and o.map == 1 and o.x == .1 and o.y == .3)
estimate(o, a, 0, "here")
estimate(o, b, nil, "unknown")
estimate(o, {key = a.key, map = 2}, nil, "unknown")
b.map = 1
estimate(o, b, 70, "distance")
b.mx, b.my = .1, .7
estimate(o, b, 140, "distance")
s.w = nil
estimate(o, b, nil, "unknown")
s.x = "secret"
assert(J.origin().map == 1 and not J.origin().x)
s.zone = "secret"
assert(not J.origin())
assert(not rec.farmJourneys)
`);

test("Fehleingaben ändern nichts", `
local rev = J.rev
for _, bad in ipairs({0, -1, 181, 1.5, "5", false, {}, 0/0, math.huge}) do
  assert(not J.setMinutes(o, b, bad))
end
for _, bad in ipairs({false, {}, {key = "~other"}, {key = "|"}, {key = " |B"},
  {key = "A|B", zone = "C"}, {key = "A|B", sub = "C"}, {key = "A|B", map = 0},
  {key = "A|B", map = 1, mx = 1.1, my = .2}, {key = "A|B", map = 1, mx = .1, my = .2, mn = 0}}) do
  estimate(o, bad, nil, "unknown")
  assert(not J.setMinutes(o, bad, 5) and not J.begin(o, bad))
end
assert(not J.begin(o, b, 0/0) and not J.begin(o, a) and not J.begin(nil, b))
assert(not J.setMinutes(nil, b, 1))
ns.dbReadOnly = true
assert(not J.begin(o, b) and not J.setMinutes(o, b, 1))
ns.dbReadOnly = false
s.map = 3
assert(not J.begin(o, b))
assert(J.setMinutes(o, b, nil) and not rec.farmJourneys and J.rev == rev)
`);

test("Vorgaben nur je Richtung, Karte und Charakter", `
local rev = J.rev
assert(J.setMinutes(o, b, 180) and J.rev == rev + 1)
assert(J.setMinutes(o, b, 180) and J.rev == rev + 1)
estimate(o, b, 10800, "manual")
assert(J.setMinutes(o, b, 1))
estimate(o, b, 60, "manual")
s.char = "b"
estimate(o, b, nil, "unknown")
s.char = "a"
s.map = 3
estimate(J.origin(), b, nil, "unknown")
arrive()
estimate(J.origin(), a, nil, "unknown")
b.map = 3
estimate(o, b, nil, "unknown")
b.map = 2
assert(J.setMinutes(o, b, nil))
estimate(o, b, nil, "unknown")
assert(#rec.farmJourneys == 0)
`);

test("Abbruch, Neustart und Kampf ohne Spielzugriffe", `
local rev = J.rev
assert(J.begin(o, b) and J.rev > rev)
local p = J.pending()
assert(p.key == b.key and p.name == "Kai" and p.started == s.now)
p.key = "falsch"
assert(not J.begin(o, {key = "B|C"}) and J.pending().key == b.key)
J.cancel()
assert(not J.pending() and J.rev == rev + 2)
assert(J.begin(o, b))
local reads = s.reads
s.combat = true
s.hooks.combatStart()
tick()
local trap = setmetatable({}, {__index = function() error("Zugriff") end})
assert(not J.origin() and not J.pending() and not J.begin(trap, trap))
assert(not J.setMinutes(trap, trap, 1) and not J.sample())
estimate(trap, trap, nil, "unknown")
assert(s.reads == reads)
s.combat = false
assert(not J.pending() and J.begin(o, b))
s.combat = true
reads = s.reads
tick()
assert(reads == s.reads)
s.combat = false
assert(#rec.farmJourneys == 0)
`);

test("Tod, AFK, Logout, Beobachtungslücke, Timerfehler", `
for _, flag in ipairs({"dead", "afk"}) do
  assert(J.begin(o, b))
  s[flag] = true
  tick()
  assert(not J.pending() and not J.begin(o, b))
  s[flag] = false
end
for _, event in ipairs({"PLAYER_DEAD", "PLAYER_LOGOUT"}) do
  assert(J.begin(o, b))
  s.events[event]()
  idle()
end
assert(J.begin(o, b))
s.now = s.now + 61
assert(not J.sample() and not J.pending())
idle()
s.noTimer = true
assert(not J.begin(o, b))
s.noTimer = false
assert(#rec.farmJourneys == 0)
`);

test("Unlesbare Zustände, Uhr und Charakterwechsel", `
local oldTaxi = UnitOnTaxi
UnitOnTaxi = false
assert(not J.begin(o, b))
UnitOnTaxi = oldTaxi
s.afk = "secret"
assert(not J.begin(o, b))
s.afk = false
assert(J.begin(o, b))
s.taxi = "secret"
arrive()
for i = 1, 6 do tick() end
assert(J.pending())
s.taxi = false
s.char = "b"
for i = 1, 5 do tick() end
assert(not J.pending() and not ns.db.chars.b.farmJourneys)
s.char = "a"
home()
assert(J.begin(o, b))
local clock = time
time = false
tick()
time = clock
assert(not J.pending() and #rec.farmJourneys == 0)
`);

test("Gleicher Schlüssel auf verschiedenen Karten", `
local t = {key = o.key, map = 2}
assert(J.begin(o, t))
for i = 1, 6 do tick() end
assert(J.pending())
s.map = 2
for i = 1, 5 do tick() end
estimate(o, t, 35, "learned", 1)
estimate(J.origin(), a, nil, "unknown")
estimate(J.origin(), t, 0, "here")
`);

test("Überflug, falsche Karte und zu kurzer Aufenthalt", `
assert(J.begin(o, b))
arrive()
s.map = 1
for i = 1, 5 do tick() end
s.map = 2
for _, flag in ipairs({"taxi", "flying", "falling"}) do
  s[flag] = true
  if flag ~= "falling" then assert(not J.origin()) end
  for i = 1, 5 do tick() end
  s[flag] = false
  assert(J.pending())
end
for i = 1, 4 do tick() end
s.sub = "Brücke"
tick()
arrive()
b.key = "mutiert"
for i = 1, 4 do tick() end
assert(J.pending())
tick()
assert(not J.pending() and not J.sample())
b.key = "Tal|Kai"
estimate(o, b, 130, "learned", 1)
estimate(J.origin(), a, nil, "unknown")
`);

test("Median, jüngste fünf, Vorgabe über Messungen", `
local function measure(seconds)
  home()
  assert(J.begin(o, b, s.now))
  arrive()
  s.now = s.now + seconds
  assert(not J.sample(s.now))
  for i = 1, 3 do tick() end
  s.now = s.now + 5
  assert(J.sample(s.now) and not J.sample(s.now))
  idle()
end
measure(10)
estimate(o, b, 70, "learned", 2)
assert(J.setMinutes(o, b, 7))
for _, seconds in ipairs({30, 50, 20, 40}) do measure(seconds) end
estimate(o, b, 420, "manual")
assert(J.setMinutes(o, b, nil))
estimate(o, b, 30, "learned", 5)
assert(#rec.farmJourneys[1].times == 5)
`);

test("Instanz, Gebiet ohne Teilgebiet und alte Zeilen", `
local old = {key = "Tal|~zone", legacy = true, zone = "Tal"}
estimate(o, old, nil, "unknown")
assert(not J.begin(o, old) and J.setMinutes(o, old, 3))
estimate(o, old, 180, "manual")
local blank = {key = "Wiese|", zone = "Wiese"}
assert(not J.canTime(blank) and not J.begin(o, blank) and not J.pending())
assert(J.setMinutes(o, blank, 7))
estimate(o, blank, 420, "manual")
assert(not J.canTime({key="Wiese|",map=1}))
local t = {key = "Halle|", instance = true}
assert(J.canTime(t) and J.begin(o, t))
s.zone, s.sub = "Halle", ""
estimate(J.origin(), t, nil, "unknown")
for i = 1, 5 do tick() end
assert(J.pending())
s.inside = true
local inside = J.origin()
assert(not inside.map and not inside.sub and inside.key == t.key)
estimate(inside, t, 0, "here")
t.map, t.mx, t.my, t.mn = 1, .2, .3, 1
estimate(inside, t, nil, "unknown")
for i = 1, 5 do tick() end
estimate(o, {key = "Halle|"}, 30, "learned", 1)
s.inside = false
estimate(J.origin(), t, 70, "distance")
s.x = .21
estimate(J.origin(), t, 0, "here")
`);

test("Position ohne Teilgebiet und ohne bekannte Kartengröße", `
local t = {key = "Tal|", map = 1, mx = .2, my = .3}
assert(J.begin(o, t))
s.sub, s.x, s.w = "", .2, nil
for i = 1, 6 do tick() end
estimate(J.origin(), t, nil, "unknown")
assert(J.pending())
s.w, s.x = 3500, .3
for i = 1, 6 do tick() end
assert(J.pending())
s.x = .21
for i = 1, 5 do tick() end
estimate(o, t, 65, "learned", 1)
`);

test("120 Strecken, älteste Änderung weicht zuerst", `
local function row(i) return {key = "Land|" .. i} end
for i = 1, 120 do assert(J.setMinutes(o, row(i), i)) end
assert(J.setMinutes(o, row(1), 2) and J.setMinutes(o, row(121), 5))
assert(#rec.farmJourneys == 120)
estimate(o, row(1), 120, "manual")
estimate(o, row(2), nil, "unknown")
estimate(o, row(121), 300, "manual")
assert(not ns.db.chars.b.farmJourneys)
`);
console.log(`Journey: ${count} Tests bestanden, Lua-5.1-Sprachumfang geprüft.`);
