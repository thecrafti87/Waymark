// node tools/farmtest/forecast.mjs
// Getrennte Lua-VM mit echten Farm-, Preis- und Postfunktionen. Alle Daten
// entstehen hier im Speicher. Keine Installation oder gespeicherten Spielstände.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import fengari from "fengari";
import { checkSource } from "../check-lua51.mjs";

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;
const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);
function run(source, name) {
  const bytes = to_luastring(source);
  const status = lauxlib.luaL_loadbuffer(L, bytes, bytes.length, to_luastring("@" + name))
    || lua.lua_pcall(L, 0, 0, 0);
  if (status !== lua.LUA_OK) throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
}

run(`
now = 1800000000
function time() return now end
ns = {
  L = { farmSpotFmt = "%s / %s", farmZoneUnknown = "?" },
  charKey = function() return "test" end, inCombat = function() return false end,
  addHook = function() end, schedule = function() end,
  safe = function(_, fn, ...) return fn(...) end,
}
`, "setup");

for (const file of ["Compat.lua", "Auction/Prices.lua", "Auction/Ledger.lua", "Farm/Session.lua", "Farm/Forecast.lua"]) {
  const source = readFileSync(new URL("../../GoalHub/" + file, import.meta.url), "utf8");
  if (file === "Farm/Forecast.lua" || file === "Auction/Ledger.lua") {
    assert.doesNotMatch(source, /\r|^\uFEFF/);
    assert.deepEqual(checkSource(source), []);
  }
  run(`(function(...)\n${source}\nend)("GoalHub", ns)`, file);
}

run(`
local Farm, C, Prices = ns.Farm, ns.Compat, ns.Prices
local details, quotes, receipts, sessions, calls, scans
local function eq(got, want, field)
  assert(got == want, (field or "") .. " erwartet " .. tostring(want) .. ", erhalten " .. tostring(got))
end
local function fields(row, expected)
  for key, value in pairs(expected) do eq(row[key], value, key) end
end
local function snapshot(value)
  if type(value) ~= "table" then return type(value) .. tostring(value) end
  local t = {}
  for k, v in pairs(value) do t[#t+1] = snapshot(k) .. "=" .. snapshot(v) end
  table.sort(t)
  return "{" .. table.concat(t, ",") .. "}"
end
C.try = function(api)
  if api == "GetRealmName" then return true, "T" end
  if api == "UnitFactionGroup" then return true, "F" end
  return false
end
C.itemDetails = function(id)
  calls[id] = (calls[id] or 0) + 1
  return details[id]
end
local function reset()
  details, quotes, receipts, sessions, calls, scans = {}, {}, {}, {}, {}, {}
  ns.db = {
    settings = {farm = {spend = false}}, farmIgnored = {}, farmPrices = {},
    chars = {test = {farm = {sessions = sessions}, ledger = {["T|F"] = receipts}}},
    auction = {markets = {["T|F"] = {items = scans}}},
  }
  Farm.invalidate()
  ns.FarmMarket = {quote = function(id, at)
    eq(at, now, "Zeit")
    local q = quotes[id]
    assert(q ~= false, "unerwartete Marktabfrage " .. id)
    if q then return q[1], q[2], q[3] end
  end}
end
local function material(id, vendor, name)
  local d = { name = name or ("Rolle " .. id), quality = 1, sellPrice = vendor or 0,
    classID = 7, bindType = 0, equipLoc = "", stackCount = 20 }
  details[id] = d
  return d
end
local function spot(z, u, t, coins)
  return {z=z, u=u, k=Farm.spotKey(z,u), secs=t, coins=coins or 0}
end
local function session(id, ...)
  local s = { id=id, state="ended", acc=0, started=now-7200, spots={...}, loot={}, coins=0 }
  for _, p in ipairs(s.spots) do s.acc, s.coins = s.acc+p.secs, s.coins+p.coins end
  sessions[#sessions+1] = s
  return s
end
local function loot(s, id, ...)
  local e = {id=id, count=0, spots={...}, unit=999999, src="scan"}
  for _, n in pairs(e.spots) do e.count = e.count + n end
  s.loot[id] = e
  return e
end
local function rows(n, selection)
  local before = snapshot(ns.db)
  local selected = snapshot(selection)
  local list = ns.Forecast.rows(now,selection)
  eq(snapshot(selection),selected,"Sitzungsauswahl verändert")
  eq(snapshot(ns.db),before,"Daten verändert")
  eq(#list,n,"Plätze")
  for i, row in ipairs(list) do
    eq(row.key, Farm.spotKey(row.zone,row.legacy and "~zone" or row.sub))
    if i > 1 then assert(row.key > list[i-1].key) end
    for _, key in ipairs({"seconds","runs","cashHour","costHour","lootHour","perHour","rareHour",
        "weighted","publicCount","scanCount","idle","probes","withOthers","kills","pending"}) do
      eq(type(row[key]),"number",key)
    end
    eq(type(row.legacy),"boolean")
    eq(type(row.costEstimated),"boolean")
    eq(row.perHour,1.0*row.cashHour + row.lootHour - row.costHour)
  end
  return list
end
local function one() return rows(1)[1] end
local function unit(id, expected, source, stamp, pending, history)
  local before, previous = snapshot(ns.db), snapshot(history)
  local value, src, seen, loading = ns.Forecast.unit(id, now, history)
  eq(snapshot(ns.db),before,"Daten verändert")
  eq(snapshot(history),previous,"Ledger-Zeile verändert")
  eq(value,expected,"Stückwert")
  eq(src,source,"Quelle")
  eq(seen,stamp,"Stempel")
  eq(loading,pending or false,"pending")
end

-- Die Prüfung muss vor dem ersten Datenzugriff und sogar vor der Prüfung von at kommen.
reset()
local function forbidden() error("Zugriff im Kampf") end
local list, ledger, num = Farm.list, ns.Ledger.list, C.num
ns.inCombat = function() return true end
Farm.list, ns.Ledger.list, C.num = forbidden, forbidden, forbidden
local secret = setmetatable({}, {__eq=forbidden, __lt=forbidden, __len=forbidden, __index=forbidden})
eq(#ns.Forecast.rows(secret), 0)
eq(#ns.Forecast.rows(secret,secret), 0)
local locked,src,seen,loading = ns.Forecast.unit(secret,secret,secret)
eq(locked,0)
eq(src,"none")
eq(seen,nil)
eq(loading,true)
ns.inCombat = function() return false end
Farm.list, ns.Ledger.list, C.num = list, ledger, num

-- Prüfbeispiele 1–5. Jede Zahl stammt aus einer Stunde am Fundort.
do
  reset()
  local s = session("post",spot("A",nil,3600))
  material(1,0)
  loot(s,1,2)
  scans[1] = Prices.encode(200,20,now-30,{})
  local receipt = {id=1,name="Rolle",price=1000000,expires=now-180*86400,money=950000}
  receipts[1] = receipt
  local expired = ns.Forecast.unit(1,now)

  reset()
  s = session("waffe",spot("A",nil,3600,1000))
  local gear = material(2,30000,"Stab")
  gear.quality,gear.classID,gear.stackCount = 2,2,1
  local sold = loot(s,2,1)
  local before = one()
  sold.sold,s.vendor = 1,30000
  Farm.invalidate()
  local after = one()
  fields(Farm.stats(s,now),{coins=1000,vendor=30000,lootValue=0,total=31000})

  reset()
  s = session("später",spot("A",nil,3600))
  material(3,100)
  loot(s,3,10).soldLater = 10
  scans[3] = Prices.encode(20000,20,now-30,{})
  local later = one()
  fields(Farm.stats(s,now).items[1],{soldLater=10,sold=0,net=10})

  reset()
  s = session("kosten",spot("A",nil,3600,10000))
  -- Unter der Verweildauer für einen Platz, aber das Gebiet wurde erfasst.
  s.zsecs,s.acc,s.spentZ,s.spent = {A=3600,B=10},3610,{B=20000},20000
  local costs = one()

  reset()
  material(4,1000)
  local first = session("sofort",spot("A",nil,3600))
  first.spent,first.vendor = 1000,3000
  loot(first,4,3).sold = 3
  local second = session("nachher",spot("A",nil,3600))
  second.spent = 1000
  local e = loot(second,4,3)
  e.soldLater,e.soldPaid,e.soldFrom = 3,3,{auszahlung=3}
  local pay = session("auszahlung",spot("B",nil,600,50000))
  pay.vendor = 9000
  Farm.list = forbidden
  local direct = rows(1,{first})[1]
  local indirect = rows(1,{second})[1]
  Farm.list = list
  eq(expired,95,"1. Preis bei abgelaufener Post")
  fields(before,{perHour=1000,rareHour=30000})
  fields(after,{cashHour=1000,perHour=1000,rareHour=30000,rareName="Stab",rareSource="vendor"})
  fields(later,{perHour=1000,cashHour=0,lootHour=1000,scanCount=0,weighted=0})
  fields(costs,{perHour=10000,costHour=0,costEstimated=false})
  fields(direct,{perHour=2000,cashHour=3000})
  fields(indirect,{perHour=2000,cashHour=3000})
end

-- Ablaufdatum der neuesten Verkaufsmail, kein zurückgerechneter Verkaufszeitpunkt.
-- Ein späterer Rückläufer ändert weder lastExpires noch den gespeicherten Preis.
do
  reset()
  local s = session("postfrist",spot("A",nil,3600))
  material(1,10)
  loot(s,1,2)
  scans[1] = Prices.encode(200,20,now-30,{})
  receipts[1] = {id=1,name="Ware",money=380,price=400,expires=now+1}
  receipts[2] = {id=1,name="Ware",money=1900,price=2000,expires=now-20}
  local active = ns.Ledger.list()[1]
  fields(active,{lastExpires=now+1,lastPrice=400,sold=2})
  unit(1,380,"ledger",nil,false,active)
  unit(1,100,"scan",now-30,false,{id=1,sold=2,lastPrice=400})
  fields(one(),{lootHour=760,saleCount=1,scanCount=0})
  now = now+1
  unit(1,100,"scan",now-31,false,active)
  fields(one(),{lootHour=200,saleCount=0,scanCount=1})
  receipts[3] = {id=1,name="Ware",money=0,expires=now+500}
  fields(ns.Ledger.stats(1),{lastExpires=now,lastPrice=400,returned=1,streak=1})
  scans[1] = nil
  quotes[1] = {200,now-4,10}
  unit(1,64,"public",now-4)
  fields(one(),{publicCount=1,publicAt=now-4,weighted=1,lootHour=128})
end

-- Die Kosten einer nicht lange genug besuchten Zone bleiben dort. Nur der
-- Rest ohne Gebiet wird im Verhältnis zur gesamten Sitzungsdauer verteilt.
do
  reset()
  local s = session("geteilt",spot("A",nil,3600,10000))
  s.acc,s.spentZ,s.spent = 3610,{A=200,B=20000},23810
  fields(one(),{costHour=3800,perHour=6200,costEstimated=true})
end

-- Zwei Stück sofort, sechs später (davon vier in anderer Kasse bezahlt),
-- zwei offen. Nur die offenen Stücke erhalten den eigenen Preis.
do
  reset()
  local s = session("mix",spot("A",nil,3600))
  material(1,100)
  ns.db.farmPrices[1] = 1000
  local e = loot(s,1,10)
  e.sold,e.soldLater,e.soldPaid,e.soldFrom = 2,6,4,{kasse=4}
  s.vendor = 200
  local pay = session("kasse",spot("B",nil,3600,9999))
  pay.vendor = 400
  fields(rows(1,{s})[1],{cashHour=600,lootHour=2200,perHour=2800})
  pay.vendor = 100
  eq(rows(1,{s})[1].perHour,2500)
  e.soldFrom = {fehlt=4}
  eq(rows(1,{s})[1].perHour,2400)
  e.soldFrom = {kasse=5}
  eq(rows(1,{s})[1].perHour,2400)
end

-- Eine knappe Kasse für zwei frühere Runden und eigene Erlöse. Die Auswahl
-- liest nur die referenzierte Kasse und je Aufruf höchstens einmal.
do
  reset()
  material(1,100)
  material(2,500)
  local a = session("a",spot("A",nil,3600))
  local b = session("b",spot("B",nil,3600))
  local c = session("c",spot("C",nil,3600))
  local x,y = loot(a,1,10),loot(b,2,2)
  x.soldLater,x.soldPaid,x.soldFrom = 10,10,{c=10}
  y.soldLater,y.soldPaid,y.soldFrom = 2,2,{c=2}
  loot(c,1,5).sold,c.vendor = 5,1250
  local lookup, reads = Farm.byId, 0
  Farm.list = forbidden
  Farm.byId = function(id)
    eq(id,"c")
    reads = reads + 1
    return lookup(id)
  end
  local subset = rows(2,{b,a})
  eq(reads,1)
  eq(subset[1].cashHour,625)
  eq(subset[2].cashHour,625)
  Farm.byId,Farm.list = lookup,list
  local all = rows(3)
  eq(all[1].cashHour,500)
  eq(all[2].cashHour,500)
  eq(all[3].cashHour,250)
  eq(all[1].perHour+all[2].perHour+all[3].perHour,c.vendor)
end

-- Teurer Einzelfund auch ohne Ausrüstungsmerkmal. Nach dem Verkauf darf nur
-- sein tatsächlicher, anteilig begrenzter Wert in rareHour stehen.
do
  reset()
  local s = session("spitze",spot("A",nil,3600))
  material(1,30000,"Fund")
  quotes[1] = nil
  local e = loot(s,1,1)
  fields(one(),{rareHour=30000,perHour=0})
  e.soldLater = 1
  quotes[1] = false
  Farm.invalidate()
  fields(one(),{rareHour=30000,perHour=0,rareSource="vendor"})
  local pay = session("kasse",spot("B",nil,3600))
  pay.vendor = 15500
  material(2,100)
  local other = loot(s,2,10)
  other.soldLater,other.soldPaid,other.soldFrom = 10,10,{kasse=10}
  e.soldPaid,e.soldFrom = 1,{kasse=1}
  Farm.invalidate()
  fields(rows(1,{s})[1],{cashHour=500,lootHour=0,rareHour=15000,rareName="Fund",perHour=500})
end

-- Zwei Teilgebiete, die laufenden 300 Sekunden zählen nur beim zweiten.
reset()
local a,b = spot("Tal","A",300,50), spot("Tal","B",300,20)
a.idle, a.probes, a.withOthers, a.kills = 100,10,3,7
local s = session("s",a,b)
s.state, s.seg, s.acc, s.pcur, s.pmark = "running",now-900,0,2,now-300
s.spent, s.spentZ = 90,{Tal=90}
material(1,10)
ns.db.farmPrices[1] = 100
loot(s,1,1,4)
s.zsecs = {Tal=900}
local r = rows(2)
fields(r[1],{key="Tal|A",name="Tal / A",seconds=300,runs=1,idle=100,kills=7,probes=10,
  withOthers=3,cashHour=600,lootHour=1200,costHour=360,perHour=1440,costEstimated=true,confidence="low"})
fields(r[2],{seconds=600,cashHour=120,lootHour=2400,costHour=360,perHour=2160})
eq(calls[1],1)
ns.db.settings.farm.spend = true
eq(rows(2)[2].perHour,2160)
now = now+60
eq(rows(2)[2].seconds,660)

-- Native Wechsel mit Verweildauer, Pause und Fortsetzen. Die noch nicht
-- verbuchten Sekunden müssen auch bei einer vollen Beuteliste genau passen.
reset()
local sub = "Nord"
C.zoneName = function() return "Hang" end
C.subZoneName = function() return sub end
C.inInstance = function() return false end
C.playerMapPosition = function() end
s = session("live")
s.started, s.state, s.seg = now,"running",now
Farm.spotNow()
now = now+380
sub = "West"
Farm.spotNow()
now = now+Farm.SPOT_STAY
Farm.spotNow()
for id=1,300 do
  material(id,2)
  loot(s,id,1,2)
end
now = now+300
local function nativeTimes(north, west)
  local actual = rows(2)
  local native = Farm.sessionSpots(s, now)
  eq(actual[1].seconds,north)
  eq(actual[2].seconds,west)
  for i, row in ipairs(actual) do
    eq(row.key,native[i].key)
    eq(row.seconds,native[i].seconds)
  end
  eq(actual[1].seconds + actual[2].seconds,Farm.seconds(s,now))
end
nativeTimes(380,320)
eq(calls[300],1)
assert(Farm.pause())
now = now+500
nativeTimes(380,320)
assert(Farm.resume())
now = now+120
nativeTimes(380,440)

-- Derselbe Artikel an zwei Orten, teilweise sofort und teils in einer anderen
-- Runde verkauft. Ein hoher Altbestand beim Händler und Ignoriertes zählen nicht.
reset()
s = session("fund",spot("A",nil,1800,100),spot("B",nil,1800))
local sale = session("kasse",spot("C",nil,3600))
sale.vendor,sale.vendorZ = 5000,{C=5000}
s.spent,s.spentZ,s.vendor = 300,{B=300},40
material(1,20)
ns.db.farmPrices[1] = 100
local e = loot(s,1,2,6)
e.sold,e.soldLater,e.soldPaid,e.soldFrom = 2,2,2,{kasse=2}
loot(s,2,100,100)
ns.db.farmIgnored[2] = true
r = rows(3)
fields(r[1],{cashHour=240,lootHour=200,costHour=0})
fields(r[2],{cashHour=120,lootHour=600,costHour=600,costEstimated=false})
fields(r[3],{cashHour=0,lootHour=0})
eq(calls[2],nil)
Farm.list = forbidden
-- Die verknüpfte Kasse belegt den Erlös auch bei Auswahl der Fundrunde allein.
fields(rows(2,{s})[1],{cashHour=240,lootHour=200})
fields(rows(1,{sale})[1],{cashHour=0,lootHour=0})
Farm.list = list
sale.vendor = 20
eq(rows(3)[2].cashHour,90)
e.soldFrom = nil
fields(rows(3)[1],{cashHour=220,lootHour=200})

-- Tatsächlicher Abschluss vor Preisspitzen. Postbeträge sind keine zweite
-- Einnahme. Retouren dämpfen nur den Aufschlag gegenüber dem Händler.
reset()
s = session("post",spot("A",nil,3600))
material(1,10)
loot(s,1,10)
receipts[1] = {id=1,name="Rolle",price=200,expires=now+1000,money=1900,net=1900}
receipts[2] = {id="name:Rolle",name="Rolle",price=90000,expires=now+2000,money=85500}
scans[1] = Prices.encode(10000000,400,now,{})
quotes[1] = false
fields(one(),{lootHour=1900,cashHour=0,weighted=1,saleCount=1,scanCount=0,publicCount=0,topSource="ledger"})
scans[1] = nil
loot(session("wieder",spot("A",nil,3600)),1,10)
fields(one(),{seconds=7200,runs=2,lootHour=1900,weighted=1,saleCount=1})
for i=3,5 do receipts[i] = {id=1,name="Rolle",money=0,expires=now+5000+i} end
fields(one(),{lootHour=550,weighted=1})
ns.db.farmPrices[1] = 77
fields(one(),{lootHour=770,weighted=0,saleCount=0,topSource="own"})
ns.db.farmPrices[1] = 0
eq(one().lootHour,0)
ns.db.farmPrices[1] = nil
receipts[1] = {id=1,name="Rolle",money=0,expires=now+1000}
quotes[1] = {200,now-100,40}
-- Die gleichnamige Post ohne ID sperrt nur den ältesten Rückläufer für die Serie.
eq(ns.Ledger.stats(1).streak,3)
fields(one(),{lootHour=212,weighted=1,publicCount=1,saleCount=0})
ns.FarmMarket = nil
fields(one(),{lootHour=100,weighted=0,publicCount=0})

-- Aktuelle und ältere Rollen: die eigene frische Messung geht vor, alte
-- Aufhebepreise, winzige Angebote und ungenutzte Zeitstempel scheiden aus.
reset()
s = session("neu",spot("Feld",nil,1800))
local old = session("alt",spot("Feld",nil,1800))
old.started = now-100*86400
for id=1,5 do material(id,10) end
loot(s,1,2)
loot(s,2,2)
loot(old,2,2)
loot(old,3,2)
loot(old,4,2)
loot(old,5,2)
scans[1] = Prices.encode(200,40,now-30,{})
scans[2] = Prices.encode(1000000,40,now-8*86400,{})
quotes[1] = false
quotes[2],quotes[3] = {200,now-120,40},{400,now-50,10}
quotes[4],quotes[5] = {90000000,now-900,1},{5,now-800,30}
fields(one(),{runs=2,seconds=3600,lootHour=1030,top="Rolle 2",confidence="medium",
  scanCount=1,publicCount=2,publicAt=now-120,topSource="public",weighted=0})
eq(calls[2],1)
quotes[2] = nil
fields(one(),{publicAt=now-50,publicCount=1,lootHour=670})
ns.FarmMarket = nil
r=one()
fields(r,{publicCount=0,scanCount=1,lootHour=300})
eq(r.publicAt,nil)

-- Der Stab ist kein verlässliches Einkommen, sein Variantenpreis ist unbekannt.
-- Wiederholte Materialien und sicherer Umsatz bleiben vollständig enthalten.
reset()
s = session("1",spot("Berg",nil,1200,12000))
old = session("2",spot("Berg",nil,1200))
local third = session("3",spot("Berg",nil,1200))
local gear = material(1,50000,"Thaumaturgiestab")
gear.classID,gear.stackCount,gear.quality,gear.equipLoc = 2,1,3,"INVTYPE_WEAPON"
scans[1] = Prices.encode(90000000,10,now,{})
receipts[1] = {id=1,name=gear.name,price=90000000,money=85500000,expires=now+1000}
quotes[1] = false
material(2,500,"Faser")
loot(s,1,1)
loot(s,2,30)
loot(old,2,30)
loot(third,2,30)
fields(one(),{perHour=57000,lootHour=45000,rareHour=50000,rareName=gear.name,
  rareSource="vendor",top="Faser",weighted=0,confidence="high"})
loot(old,1,1)
Farm.invalidate()
fields(one(),{perHour=157000,rareHour=0,top=gear.name})
old.loot[1].sold,old.vendor = 1,50000
Farm.invalidate()
fields(one(),{perHour=157000,rareHour=0,cashHour=62000})

-- Eine einzelne teure Rolle überragt die restliche Beute deutlich.
-- Beim zweiten Fund ist es wieder reguläre Ware.
reset()
s = session("r1",spot("A",nil,1800,10))
old = session("r2",spot("A",nil,1800,10))
material(1,10)
quotes[1] = {40000,now-1,20}
loot(s,1,1)
fields(one(),{rareHour=19005,perHour=20,rareSource="public",rareName="Rolle 1"})
loot(old,1,1)
Farm.invalidate()
fields(one(),{rareHour=0,perHour=38030,publicCount=1,top="Rolle 1"})

-- Gebunden, grau, Quest, unbekannte Variante, fehlende Gegenstandsdaten.
reset()
s = session("auswahl",spot("A",nil,3600))
for i=1,6 do
  material(i,100)
  quotes[i] = false
  loot(s,i,2)
end
details[1].quality,details[2].bindType,details[3].classID = 0,1,12
details[4].stackCount,details[5].equipLoc,details[6] = 1,"INVTYPE_HEAD",nil
fields(one(),{pending=1,lootHour=800,publicCount=0,top="Rolle 1"})
material(6,200)
quotes[6] = nil
fields(one(),{pending=0,lootHour=1200})

-- Unter 300 Sekunden kein Platz, mehrere kurze Runden ergänzen sich.
-- Altbestände haben nur Gebiete. Keine Verdopplung durch den Zonenrückfall.
reset()
a,b = spot("Tal","Weg",140),spot("Tal","Weg",160)
a.map,a.mx,a.my,a.mn = 1,0.25,0.75,3
b.map,b.mx,b.my,b.mn = 1,0.75,0.25,1
s = session("a",a,spot("Tal","Kurz",299))
s.zsecs,s.spent = {Tal=439},439
rows(0)
session("b",b)
session("leer").zsecs = {Fake=1000}
session("sonstige",{k="~other",secs=3600,coins=5000}).zsecs = {Fake=1000}
session("falsch",{k="falsch",z="Ort",secs=3600,coins=800}).zsecs = {Fake=1000}
session("ohne",{k="|",z="",secs=1000,coins=100})
old = session("früher")
old.spots,old.acc,old.zsecs,old.coinsZ,old.coins = nil,3600,{Alt=3600},{Alt=100},100
old.loot[7] = {id=7,count=4,zones={Alt=4}}
material(7,50)
r = rows(2)
fields(r[1],{key="Alt|~zone",legacy=true,seconds=3600,cashHour=100,lootHour=200})
fields(r[2],{seconds=300,runs=2,costEstimated=true,costHour=1680,perHour=-1680,
  map=1,mn=4,mx=0.375,my=0.625,legacy=false})
old.loot[7].spots = {4}
eq(one().key,"Tal|Weg")
-- Gleiche Sitzungs-ID nicht doppelt zählen. Eine beschädigte Runde lässt
-- andere in Ruhe und mehr verteilte Stücke als Funde ergeben keinen Wert.
sessions[#sessions+1] = s
local broken = session("kaputt",spot("X",nil,500))
broken.loot[9] = false
loot(s,7,10).count = 1
Farm.invalidate()
fields(one(),{runs=2,seconds=300,lootHour=0})

-- Eine alte Zone und ein moderner Platz ohne Teilgebiet bleiben getrennt.
reset()
old = session("alt")
old.spots,old.acc,old.zsecs,old.coinsZ,old.coins = nil,3600,{Alt=3600},{Alt=100},100
s = session("heute",spot("Alt",nil,600,20))
s.zsecs = {Alt=600}
r = rows(2)
fields(r[1],{key="Alt|",name="Alt",legacy=false,seconds=600,runs=1,cashHour=120})
fields(r[2],{key="Alt|~zone",name="Alt",legacy=true,seconds=3600,runs=1,cashHour=100})
local ranking = Farm.spotRanking(now)
eq(#ranking,2)
for _, native in ipairs(ranking) do
  local forecast = r[native.legacy and 2 or 1]
  eq(forecast.key,native.key)
  eq(forecast.seconds,native.seconds)
end

-- Wert erst bei Erreichen der Mindestzeit anfordern.
reset()
s = session("weg",spot("A",nil,299))
material(4,100)
loot(s,4,50)
rows(0)
eq(calls[4],nil,"unbenötigte Preisabfrage")

-- 15 von 22 noch da. Vollständig zugeordnete Mengen dürfen durch vorzeitige
-- Division und Abrunden kein Kupfer verlieren. Die Einzelwaffe bleibt auch nach Verkauf ein Glücksfund.
reset()
s = session("anteil",spot("A",nil,3600))
material(1,1)
loot(s,1,22).sold = 7
s.vendor = 7
fields(one(),{cashHour=7,lootHour=15,perHour=22})
local single = material(2,50000)
single.quality,single.classID,single.stackCount = 3,2,1
loot(s,2,1).sold = 1
s.vendor = 50007
Farm.invalidate()
fields(one(),{cashHour=7,lootHour=15,rareHour=50000})
details[2] = nil
fields(one(),{pending=1,cashHour=7,lootHour=15})

-- Dieselben Brüche bei geteilten Kosten und Verkaufserlösen.
reset()
s = session("anteil",spot("A","1",1500),spot("A","2",700))
s.spent,s.spentZ,s.vendor = 22,{A=22},22
material(1,1)
loot(s,1,15,7).sold = 22
r = rows(2)
fields(r[1],{cashHour=36,costHour=36,perHour=0,costEstimated=true})
fields(r[2],{cashHour=36,costHour=36,perHour=0,costEstimated=true})

-- Vergleich mit denselben heutigen Preisen ohne Zugriff auf andere Runden.
reset()
s = session("letzte",spot("A",nil,3600,50))
old = session("vorher",spot("A",nil,1800))
local earlier = session("früh",spot("A",nil,1800))
local live = session("läuft",spot("A",nil,600))
live.state,live.pcur,live.pmark,live.seg = "running",1,now,now
material(1,10)
loot(s,1,10)
loot(old,1,4)
loot(earlier,1,2)
loot(live,1,90)
scans[1] = Prices.encode(200,20,now-300,{})
Farm.list = forbidden
unit(1,100,"scan",now-300)
fields(rows(1,{s})[1],{runs=1,seconds=3600,perHour=1050})
fields(rows(1,{old,earlier})[1],{runs=2,seconds=3600,perHour=600,scanCount=1})
rows(0,{})
ns.db.farmPrices[1] = 77
unit(1,77,"own")
eq(rows(1,{s})[1].perHour,820)
eq(rows(1,{old,earlier})[1].perHour,462)
Farm.list = list
eq(one().runs,4)

-- Stückwert: derselbe letzte Abschluss mit oder ohne übergebene Ledger-Zeile.
-- Die letzte Rechnung ist brutto je Stück. Kaution und Gesamt-Netto sind kein Stückpreis.
reset()
s = session("wert",spot("A",nil,3600))
material(1,10)
loot(s,1,8)
scans[1] = Prices.encode(90000000,500,now-20,{})
receipts[1] = {id=1,name="Rolle",price=200,expires=now+1000,net=1900,money=1980}
receipts[2] = {id=1,name="Rolle",money=0,expires=now+3000}
local history = ns.Ledger.list()[1]
fields(history,{lastPrice=200,sold=1,returned=1,streak=1})
unit(1,100,"ledger")
eq(one().lootHour,800)
local stats = ns.Ledger.stats
ns.Ledger.stats,ns.Ledger.list = forbidden,forbidden
unit(1,100,"ledger",nil,false,history)
ns.Ledger.stats,ns.Ledger.list = stats,ledger
ns.db.farmPrices[1] = 0
unit(1,0,"own",nil,false,history)
ns.db.farmPrices[1] = nil
-- Gleiche Frist, verschiedene Verkaufspreise: kein gesicherter letzter Preis.
receipts[3] = {id=1,name="Rolle",price=100,expires=now+1000,net=95,money=105}
eq(ns.Ledger.list()[1].lastPrice,nil)
scans[1] = nil
quotes[1] = {200,now-75,10}
unit(1,64,"public",now-75)
eq(one().lootHour,512)
quotes[1] = nil
unit(1,10,"vendor")
material(2,0)
unit(2,0,"none")
unit(3,0,"none",nil,true)
-- Auch mit einem nur gleichnamigen Beleg darf es keinen Preis aus fremder ID geben.
unit(2,0,"none",nil,false,history)
material(3,10)
quotes[3] = {100,now-5,10}
unit(3,52.5,"public",now-5)
scans[3] = Prices.encode(50000000,1,now-10,{})
unit(3,10,"vendor")

-- Über der vorzeichenbehafteten Fengari-Ganzzahl, inklusive des Stundensatzes.
reset()
s = session("gross",spot("A",nil,300,2000000000))
material(1,20000000)
loot(s,1,200)
fields(one(),{lootHour=48000000000.0,cashHour=24000000000.0,perHour=72000000000.0})
`, "forecast.mjs");
lua.lua_close(L);
console.log("Forecast OK – Lua 5.1, Kampfsperre, native Zeit, Sitzungsauswahl, Stückwerte, Gebietskosten, geteilte Händlererlöse, Postfristen, Markt, Glücksfund, Altdaten, große Beträge");
