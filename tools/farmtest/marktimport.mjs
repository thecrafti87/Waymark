// node tools/farmtest/marktimport.mjs [absolute path to Market.lua]
// No game state, browser storage, network or filesystem writes.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { isAbsolute } from 'node:path';
import { test } from 'node:test';
import { runInNewContext } from 'node:vm';
import fengari from 'fengari';

const {lua,lauxlib,lualib,to_luastring} = fengari;
const override = process.argv[2];
if (override !== undefined && !isAbsolute(override)) throw Error('Expected an absolute path to Market.lua');
const receiver = readFileSync(override ?? new URL('../../GoalHub/Farm/Market.lua',import.meta.url));
const html = readFileSync(new URL('../Marktpreise.html',import.meta.url),'utf8');
const script = html.match(/<script>([\s\S]+?)<\/script>/)[1];
const node = () => ({value:'',addEventListener() {},replaceChildren() {}});
const page = runInNewContext(script+'\n;({parseQuery,findHouse,readMarket,buildExport})',{
  window:node(),document:{...node(),getElementById:node,querySelectorAll:() => []},
  clearTimeout() {}
});

const stamp = 1797858000;
function exchange(raw, expected, rows) {
  assert.equal(raw,expected);
  const query = page.parseQuery(raw);
  assert.ok(query);
  const group = page.findHouse({region:query.region,sets:[
    {set:'A',ruleset:'normal',empty:false,houses:{horde:41,alliance:42},updated:stamp},
    {set:'D',ruleset:'rppvp',empty:false,houses:{horde:61,alliance:62},updated:stamp}
  ]},query);
  const market = page.readMarket({
    region:query.region,set:group.set,house:group.house,faction:query.faction,ts:stamp,
    fields:['mkt','id','qty','q','sfx','minp','cls','bkey','name','med'],rows
  },query,group,stamp);
  return page.buildExport(query,market,stamp).code;
}

const setup = `
local source, exchange = ...
local clock, combat, reads = 1797858000, false, 0
local region, key = 3, "Synthetic|Horde"
local rec = { sentinel = {} }
local history = {{items = {{id=456,count=1},{id=123,count=2},{id=333,count=0},{id=789,count=1}}}}
local function read(value)
  reads = reads + 1
  assert(not combat, "data access in combat")
  return value
end
local db = {chars={synthetic=rec}}
local ns = setmetatable({
  dbReadOnly = false,
  inCombat = function() return combat end,
  charKey = function() return read("synthetic") end,
  Prices = { marketKey = function() return read(key) end },
  Compat = {
    try = function(api)
      assert(api == "GetCurrentRegion", "unexpected game API")
      return true,read(region)
    end,
    num = function(value) return read(tonumber(value)) end
  },
  Farm = {
    list = function() return read(history) end,
    stats = function(s) return read(s) end
  }
}, {__index = function(_,k)
  assert(k == "db", "unexpected namespace access: "..k)
  return read(db)
end})
local env = setmetatable({time=function() return read(clock) end}, {__index=_G})
local mount = assert(load(source,"@Market.lua","t",env))
mount("GoalHub",ns)
local market = assert(ns.FarmMarket)
local header = "GHFM1:eu:pve:horde:"
local function code(rows,count,stamp)
  return header..(stamp or clock)..":"..(count or 1)..":"..rows.."#"
end
local function request()
  return market.request("eu","pve",{123,123,0,-1,10000000,1.5})
end
local function imported()
  local _,ids = request()
  local before = market.rev
  assert(market.accept(code("123.5600.21,456.913.42",2),"eu","pve",ids) == 2)
  assert(market.rev == before+1)
  return ids
end
local function reject(text,reason,ids,rg,rule)
  local previous,rev = rec.farmQuotes,market.rev
  local n,why = market.accept(text,rg or "eu",rule or "pve",ids)
  assert(n == nil and why == reason, "expected "..reason..", got "..tostring(n).."/"..tostring(why)..
    " for "..string.format("%q", tostring(text):sub(1,90)))
  assert(rec.farmQuotes == previous and market.rev == rev,"failed import replaced previous snapshot")
  assert(previous.count == 2 and previous.stamp == clock)
  assert(previous.items[123][1] == 5600 and previous.items[123][2] == 21)
  assert(previous.items[456][1] == 913 and previous.items[456][2] == 42)
  assert(previous.items[789] == nil and previous.items[999] == nil)
end
`;

// Keep request()'s actual ID set in Lua while the query passes through the real HTML code.
function check(name,body,convert) {
  test(name,() => {
    const L = lauxlib.luaL_newstate();
    let conversionError;
    let calls = 0;
    function ok(status) {
      if (conversionError) throw conversionError;
      if (status !== lua.LUA_OK) throw Error(lua.lua_tojsstring(L,-1));
    }
    try {
      lualib.luaL_openlibs(L);
      const program = to_luastring(setup+body);
      ok(lauxlib.luaL_loadbuffer(L,program,program.length,to_luastring('@marktimport')));
      lua.lua_pushstring(L,receiver);
      lua.lua_pushjsfunction(L,state => {
        calls++;
        try {
          const code = convert(lua.lua_tojsstring(state,1));
          lua.lua_pushstring(state,to_luastring(code));
          return 1;
        } catch (error) {
          conversionError = error;
          return 0;
        }
      });
      ok(lua.lua_pcall(L,2,0,0));
      assert.equal(calls,convert ? 1 : 0);
    } finally {
      lua.lua_close(L);
    }
  });
}

check('GHQ1 → HTML → GHFM1 → accept → quote, with partial hits and sorted prices',`
  local raw,ids,count = request()
  assert(count == 3 and ids[123] and ids[456] and ids[789] and not ids[333])
  local text = exchange(raw)
  assert(text == "GHFM1:eu:pve:horde:1797858000:2:123.5600.21,456.913.42#")
  assert(market.accept(text,"eu","pve",ids) == 2)
  local status = market.status()
  assert(status.fresh and status.count == 2 and status.key == key and status.rule == "pve")
  local price,stamp,qty = market.quote(123)
  assert(price == 5600 and stamp == clock and qty == 21)
  price,stamp,qty = market.quote(456)
  assert(price == 913 and stamp == clock and qty == 42)
  assert(market.quote(789) == nil and market.quote(999) == nil)
`,raw => exchange(raw,'GHQ1:eu:pve:horde:123,456,789',[
  [913,456,42,1,'',7,7,'','Test B',33],
  [5600.9,123,21,2,'',2,7,'','Test A',44],
  [800,789,3,1,'',5,4,'','Equipment',9],
  [100,999,1,1,'',2,7,'','Other',55]
]));

check('US Alliance RP-PvP round trip, 180 entries, maximum ID, price and quantity',`
  region,key = 1,"Synthetic|Alliance"
  local seeds = {}
  for i=1,181 do seeds[i] = 10000000-i end
  local raw,ids,count = market.request("us","rppvp",seeds)
  assert(count == 180 and ids[9999999] and not ids[seeds[181]])
  local text = exchange(raw)
  assert(#text <= 6400 and market.accept(text,"us","rppvp",ids) == 180)
  for i=1,180 do
    local price,stamp,qty = market.quote(seeds[i])
    assert(price == 1000000000 and stamp == clock and qty == 100000000)
  end
`,raw => {
  const ids = Array.from({length:180},(_,i) => 9999999-i);
  return exchange(raw,'GHQ1:us:rppvp:alliance:'+ids.join(','),
    ids.map(id => [1e9,id,1e8,1,'',1,7,'','Test',2]));
});

check('invalid delimiters, counts, duplicates, noncanonical numbers and bounds are atomic',`
  local ids = imported()
  local good = code("123.1.1")
  reject(nil,"format",ids)
  reject(42,"format",ids)
  reject(good,"format",nil)
  for _,text in ipairs({
    "",good:sub(1,-2),good.."#",good.."x","x"..good,good:lower(),good:gsub("GHFM1","GHFM2"),
    code("123.2.1",2),code("123.2.1",0),code("123.2.1","01"),code("123.2.1",181),
    code("123.2.1",1,"01797858000"),code("123.2.1",1,"0"),code("123.2.1",1,"4294967296")
  }) do reject(text,"format",ids) end
  for _,rows in ipairs({
    "","123.1","123..1","123.1.1.1","123.1.1,",",123.1.1","123. 1.1","123.1.-1",
    "0.1.1","0123.1.1","10000000.1.1","123.0.1","123.01.1","123.1e3.1","123.1000000001.1",
    "123.1.0","123.1.01","123.1.100000001","123.1.1,456.2.2"
  }) do reject(code(rows),"format",ids) end
  reject(code("123.1.1,123.2.2",2),"format",ids)
  reject(code("123.1.1,,456.1.1",2),"format",ids)
  assert(market.quote(123) == 5600)
`);

check('6401 bytes and 181 entries rejected before replacing stored prices',`
  local ids = imported()
  local text = code("123.1.1")
  local oversized = text..string.rep(" ",6401-#text)
  assert(#oversized == 6401)
  reads = 0
  reject(oversized,"format",ids)
  assert(reads == 0,"oversized input reached the market lookup")
  local rows = {}
  for i=1,181 do rows[i] = i..".1.1" ids[i] = true end
  reject(code(table.concat(rows,","),181),"format",ids)
`);

check('exact framing excludes leading and trailing whitespace',`
  local text = code("123.1.1")
  local failures = {}
  for _,case in ipairs({{"leading space"," "..text},{"trailing space",text.." "},{"newline",text.."\\n"}}) do
    local ids = imported()
    local previous,rev = rec.farmQuotes,market.rev
    local n,why = market.accept(case[2],"eu","pve",ids)
    if n ~= nil or why ~= "format" or previous ~= rec.farmQuotes or market.rev ~= rev then
      failures[#failures+1] = case[1].." (price "..market.quote(123)..")"
    end
  end
  assert(#failures == 0,"expected format rejection and unchanged price 5600: "..table.concat(failures,", "))
`);

check('foreign ID after a valid row, older snapshot, stale or future timestamps leave prices intact',`
  local ids = imported()
  reject(code("123.1.1,999.1.1",2),"request",ids)
  reject(code("123.1.1",1,clock-1),"older",ids)
  reject(code("123.1.1",1,clock-86401),"stale",ids)
  reject(code("123.1.1",1,clock+121),"stale",ids)
  assert(market.quote(123,clock-120) == 5600)
  assert(market.quote(123,clock-121) == nil)
  assert(market.quote(123,clock+86400) == 5600)
  assert(market.quote(123,clock+86401) == nil)
  assert(not market.status(clock+86401).fresh)
  assert(market.clear())
  assert(market.accept(code("123.1.1",1,clock-86400),"eu","pve",ids) == 1)
  assert(market.accept(code("456.2.1",1,clock+120),"eu","pve",ids) == 1)
  assert(market.quote(123) == nil and market.quote(456) == 2)
`);

check('wrong market, region, ruleset or faction cannot import or expose unrelated prices',`
  local ids = imported()
  local text = code("123.1.1")
  reject(text:gsub(":eu:",":us:"),"market",ids)
  reject(text:gsub(":eu:",":us:"),"market",ids,"us")
  reject(text:gsub(":pve:",":pvp:"),"market",ids)
  reject(text:gsub(":horde:",":alliance:"),"market",ids)
  reject(text,"market",ids,"eu","rp")
  assert(market.request("us","pve",{123}) == nil)
  key = "Other|Horde"
  assert(market.quote(123) == nil)
  key = "Synthetic|Alliance"
  reject(text,"market",ids)
  assert(market.quote(123) == nil)
  key = "?|Horde"
  assert(market.request("eu","pve",{123}) == nil)
  reject(text,"market",ids)
  region,key = 1,"Synthetic|Horde"
  assert(market.quote(123) == nil)
  reject(text,"market",ids)
  region = 3
  assert(market.quote(123) == 5600)
`);

check('combat short-circuits all five entry points without reading state or inputs',`
  local ids = imported()
  local previous,rev = rec.farmQuotes,market.rev
  local function forbidden() reads = reads+1 error("inspected protected input") end
  local secret = setmetatable({}, {__index=forbidden,__len=forbidden,__eq=forbidden,
    __lt=forbidden,__le=forbidden,__tostring=forbidden,__pairs=forbidden})
  combat,reads = true,0
  assert(market.status(secret) == nil)
  assert(market.quote(123,secret) == nil and market.quote(secret,secret) == nil)
  local value,why = market.request(secret,secret,secret)
  assert(value == nil and why == "combat")
  value,why = market.accept(secret,secret,secret,secret,secret)
  assert(value == nil and why == "combat")
  assert(not market.clear())
  assert(reads == 0 and market.rev == rev and rec.farmQuotes == previous)
  combat = false
  assert(market.quote(123) == 5600)
`);

check('clear removes only the imported snapshot, is idempotent and allows another import',`
  local sentinel = rec.sentinel
  imported()
  local rev = market.rev
  assert(market.clear() and market.rev == rev+1)
  assert(not rec.farmQuotes and rec.sentinel == sentinel)
  assert(market.quote(123) == nil and market.status().items == nil)
  assert(not market.clear() and market.rev == rev+1)
  imported()
  assert(market.quote(456) == 913)
`);
