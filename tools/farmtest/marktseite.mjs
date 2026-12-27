// Standalone offline checks. The VM gets a synthetic DOM and a stub instead of network access.
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
import assert from 'node:assert/strict';

const html = readFileSync(new URL('../Marktpreise.html',import.meta.url),'utf8');
const script = html.match(/<script>([\s\S]+?)<\/script>/)[1];
const epoch = 1797858000;
const raw = 'GHQ1:eu:pve:horde:456,123';
const expected = 'GHFM1:eu:pve:horde:1797858000:2:123.5600.21,456.913.42#';
const fields = ['future','mkt','q','qty','sfx','name','id','minp','cls','bkey','inv','med'];
function row(id,overrides = {}) {
  const values = {future:42,id,name:'Test '+id,cls:7,q:1,mkt:5600.9,qty:21,inv:0,
    bkey:'',sfx:'',minp:3,med:6,...overrides};
  return fields.map(f => values[f]);
}
function houses() {
  return {region:'eu',sets:[
    {ruleset:'normal',set:'C',empty:true},
    {ruleset:'pvp',set:'D',empty:false,houses:{alliance:61,horde:62},updated:epoch},
    {ruleset:'normal',set:'B',empty:false,houses:{alliance:51,horde:52},label:'PvE',updated:epoch}
  ]};
}
function market(changes = {}) {
  return {region:'eu',set:'B',faction:'horde',label:'PvE',house:52,ts:epoch,fields,
    rows:[row(456,{mkt:913,qty:42}),row(123),row(999)],...changes};
}
const response = data => ({ok:true,status:200,json:async () => data});
function storage() {
  const records = new Map();
  return {getItem:key => records.get(key) ?? null,setItem:(key,value) => records.set(key,value),records};
}
function element() {
  return {
    children:[],value:'',events:{},dataset:{},textContent:'',
    addEventListener(name,fn) { this.events[name] = fn; },
    setAttribute(name,value) { this[name] = value; },
    append(child) { this.children.push(child); },
    replaceChildren() { this.children = []; },
    insertCell() { const cell = element(); this.append(cell); return cell; },
    focus() {},select() {},setSelectionRange(a,b) { this.selection = [a,b]; }
  };
}
function page({local = storage(),session = storage(),load,blocked = false} = {}) {
  let time = epoch;
  const calls = [];
  const nodes = Object.fromEntries([...html.matchAll(/\sid="([^"]+)"/g)].map(m => [m[1],element()]));
  const translations = [...html.matchAll(/data-en="([^"]+)">([^<]+)</g)].map(([,en,de]) =>
    ({dataset:{en},textContent:de}));
  const document = {...element(),documentElement:{},getElementById:id => nodes[id],
    createElement:element,querySelectorAll:() => translations};
  const window = {...element(),localStorage:local,sessionStorage:session};
  if (blocked) {
    for (const key of ['localStorage','sessionStorage']) Object.defineProperty(window,key,{
      get() { throw Error('unavailable'); }
    });
  }
  const navigator = {onLine:true};
  const context = {
    document,window,navigator,AbortController,
    Date:class extends Date { static now() { return time*1000; } },
    clearTimeout() {},setTimeout(fn,ms) { if (ms === 15000 && context.timeout) fn(); },
    async fetch(url,options) {
      calls.push({url,options});
      if (load) return load(calls.length,options);
      return response(url.includes('/houses?') ? houses() : market());
    }
  };
  const api = runInNewContext(script+'\n;({parseQuery,findHouse,readMarket,buildExport})',context);
  function edit(value) { nodes.query.value = value; nodes.query.events.input(); }
  return {api,nodes,translations,context,calls,edit,local,session,
    click:id => nodes[id].events.click(),
    advance(seconds) { time += seconds; window.events.focus(); }};
}

const {parseQuery,findHouse,readMarket,buildExport} = page().api;
const query = parseQuery(raw);
const group = findHouse(houses(),query);
const convert = (data,at = epoch) => readMarket(data,query,group,at);
test('GHQ1 accepts all groups and strict limits, never a partial input',() => {
  for (const region of ['eu','us']) for (const rule of ['pve','pvp','rp','rppvp'])
    for (const faction of ['horde','alliance']) {
      const q = parseQuery(['GHQ1',region,rule,faction,'1,9999999'].join(':'));
      assert.deepEqual([q.region,q.rule,q.faction,...q.ids],[region,rule,faction,1,9999999]);
    }
  const base = 'GHQ1:eu:pve:horde:';
  const full = Array.from({length:180},(_,i) => i+1).join(',');
  assert.equal(parseQuery(base+full).ids.length,180);
  for (const value of [null,'',' '+raw,raw+'\n',raw+'\r',raw+' ',raw+'#',raw.toUpperCase(),
      raw.replace('eu','de'),raw.replace('pve','normal'),raw.replace('horde','neutral'),
      ...['','1,',',1','1,2,1','4,,5','0','01','-1','1.1','1e1','10000000','1, 2','１２',full+',181','9'.repeat(2501)].map(v => base+v)]) {
    assert.equal(parseQuery(value),null);
  }
});

test('house selection uses only the matching active ruleset and faction',() => {
  assert.deepEqual([group.set,group.house],['B',52]);
  for (const [rule,ruleset] of [['pve','normal'],['pvp','pvp'],['rp','rp'],['rppvp','rppvp']]) {
    const data = houses();
    data.sets = [{...data.sets[2],ruleset,set:'E'}];
    const found = findHouse(data,{region:'eu',rule,faction:'alliance'});
    assert.deepEqual([found.set,found.house],['E',51]);
  }
  const item = houses().sets[2];
  for (const sets of [[],[item,{...item,set:'A'}],[{...item,empty:true}],[{...item,houses:{}}],
    [{...item,set:'E&x=1'}],[{...item,ruleset:'pve'}]]) {
    assert.throws(() => findHouse({region:'eu',sets},query));
  }
  assert.throws(() => findHouse({...houses(),region:'us'},query));
});

test('shuffled fields, whole unit copper, ID order, boundary timestamps and 180 hits',() => {
  assert.equal(buildExport(query,convert(market()),epoch).code,expected);
  for (const ts of [epoch-86400,epoch+120]) assert.equal(convert(market({ts})).ts,ts);
  const ids = Array.from({length:180},(_,i) => 9999999-i);
  const full = convert(market({rows:ids.map(id => row(id,{mkt:1e9,qty:1e8}))}));
  const result = buildExport(parseQuery('GHQ1:eu:pve:horde:'+ids.join(',')),full,epoch);
  assert.equal(result.hits.length,180);
  assert.ok(result.code.length <= 6400 && result.code.endsWith('9999999.1000000000.100000000#'));
});

test('variants, equipment, quest items, malformed values and ambiguous IDs are excluded',() => {
  const rejects = [
    {cls:2},{cls:4},{cls:12},{cls:999},{cls:'7'},{inv:1},{q:0},{q:8},{q:null},{q:1.5},
    {sfx:'test'},{bkey:'test'},{bkey:null},{sfx:0},{mkt:0},{mkt:0.99},{mkt:'42'},{mkt:null},
    {mkt:NaN},{mkt:Infinity},{mkt:-5},{mkt:1000000001},{qty:0},{qty:1.2},{qty:'1'},{qty:100000001}
  ];
  const rows = rejects.map((override,i) => row(1000+i,override));
  rows.push(row(0),row(10000000),row(1.5),row(1),row(1),row(2),row(2,{bkey:'bonus'}),
    row(3,{sfx:'test'}),row(3),row(4),row('4'),row(5,{cls:0,mkt:1,qty:1}));
  assert.deepEqual(Array.from(convert(market({rows})).rows,r => r[0]),[5]);
  assert.throws(() => buildExport(query,convert(market({rows})),epoch),/none/);
});

test('fail closed on wrong context, damaged schema, timestamps or damaged compact cache',() => {
  for (const change of [{region:'us'},{set:'A'},{faction:'alliance'},{house:4},{house:'52'},
      {fields:fields.slice(1).concat('q')},{rows:[null]},{rows:[[]]},{rows:{}},
      ...['bkey','sfx','qty','id','mkt','q','cls'].map(field => ({fields:fields.filter(f => f!==field),rows:[]})),
      ...[epoch-86401,epoch+121,epoch+.5,String(epoch),null].map(ts => ({ts}))]) {
    assert.throws(() => convert(market(change)));
  }
  const snapshot = convert(market());
  assert.throws(() => buildExport(query,snapshot,epoch+86401),/stale/);
  snapshot.rows[0][1] = '1:2';
  assert.throws(() => buildExport(query,snapshot,epoch),/invalid/);
});

test('explicit GET only, no IDs sent, no duplicate clicks, cache works for other IDs and reloads',async () => {
  const p = page();
  p.edit(raw);
  assert.equal(p.calls.length,0);
  assert.match(p.nodes.preview.textContent,/EU · PvE · Horde · Anzahl 2/);
  await Promise.all([p.click('fetch'),p.click('fetch')]);
  assert.equal(p.nodes.result.value,expected);
  assert.deepEqual(p.calls.map(c => c.url),[
    'https://umbralmarket.com/api/forever/v1/houses?region=eu',
    'https://umbralmarket.com/api/forever/v1/items?region=eu&set=B&faction=horde'
  ]);
  for (const {options} of p.calls) {
    assert.equal(options.method,'GET');
    assert.equal(options.credentials,'omit');
    assert.equal(options.redirect,'error');
    assert.equal(options.body,undefined);
  }
  await p.click('fetch');
  p.edit('GHQ1:eu:pve:horde:999');
  assert.equal(p.nodes.result.value,'');
  assert.equal(p.nodes.items.children.length,0);
  await p.click('fetch');
  assert.match(p.nodes.result.value,/:1:999\.5600\.21#$/);
  p.edit('GHQ1:eu:pve:horde:321');
  await p.click('fetch');
  assert.equal(p.nodes.result.value,'');
  assert.ok(p.nodes.copy.disabled);
  assert.equal(p.calls.length,2);
  for (const settings of [{local:p.local},{session:p.session}]) {
    const next = page(settings);
    next.edit(raw);
    next.advance(3599);
    await next.click('fetch');
    assert.equal(next.nodes.result.value,expected);
    assert.equal(next.calls.length,0);
  }
  p.advance(3600);
  p.edit(raw);
  await p.click('fetch');
  assert.equal(p.calls.length,4);
  p.advance(86401);
  assert.equal(p.nodes.result.value,'');
});

test('disk cache contains only requested prices, no names or unrelated items',async () => {
  const p = page();
  p.edit('GHQ1:eu:pve:horde:123');
  await p.click('fetch');
  for (const store of [p.local,p.session]) {
    const saved = JSON.parse([...store.records.values()][0]);
    assert.deepEqual(saved.market.rows,[[123,5600,21,'']]);
    assert.equal(saved.partial,true);
  }
  p.edit('GHQ1:eu:pve:horde:999');
  await p.click('fetch');
  assert.match(p.nodes.result.value,/:1:999\.5600\.21#$/);
  assert.equal(p.calls.length,2);
  const reopened=page({local:p.local});
  reopened.edit('GHQ1:eu:pve:horde:999');
  await reopened.click('fetch');
  assert.match(reopened.nodes.status.textContent,/ursprünglichen Tab/);
  assert.equal(reopened.calls.length,0);
});

test('changing the input during loading invalidates even a later identical input',async () => {
  const p = page();
  p.edit(raw);
  const pending = p.click('fetch');
  p.edit('');
  p.edit(raw);
  await pending;
  assert.equal(p.nodes.result.value,'');
  await p.click('fetch');
  assert.equal(p.calls.length,2);
  assert.equal(p.nodes.result.value,expected);
});

test('language, manual selection, clipboard and untrusted provider names',async () => {
  const name = '<img src=x onerror=alert(1)>';
  const p = page({load:n => response(n===1 ? houses() : market({rows:[row(123,{name})]}))});
  p.edit(raw);
  await p.click('fetch');
  const link = p.nodes.items.children[0].children[0].children[0];
  assert.equal(link.textContent,name);
  assert.equal(link.href,'https://umbralmarket.com/forever/item/123');
  assert.doesNotMatch(script,/innerHTML|insertAdjacentHTML/);
  await p.click('en');
  assert.equal(p.context.document.documentElement.lang,'en');
  assert.ok(p.translations.some(t => t.textContent === 'Get prices'));
  assert.match(p.nodes.age.textContent,/1 of 2/);
  await p.click('copy');
  assert.match(p.nodes.feedback.textContent,/Ctrl\+C/);
  assert.deepEqual(p.nodes.result.selection,[0,p.nodes.result.value.length]);
  let copied;
  p.context.navigator.clipboard = {writeText:value => { copied = value; }};
  await p.click('de');
  await p.click('copy');
  assert.equal(copied,p.nodes.result.value);
  assert.match(p.nodes.feedback.textContent,/kopiert/);
  p.edit(raw+' ');
  assert.equal(p.nodes.feedback.textContent,'');
  assert.ok(p.nodes.fetch.disabled);
});

test('offline, unavailable storage, quota error and interrupted requests',async () => {
  const p = page({blocked:true});
  p.context.navigator.onLine = false;
  p.edit(raw);
  await p.click('fetch');
  assert.equal(p.calls.length,0);
  assert.match(p.nodes.status.textContent,/offline/);
  p.context.navigator.onLine = true;
  await p.click('fetch');
  await p.click('fetch');
  assert.equal(p.calls.length,2);
  assert.ok(p.nodes.storage.textContent);
  assert.equal(p.nodes.result.value,expected);
  const quota = page({local:{...storage(),setItem() { throw Error('QuotaExceeded'); }}});
  quota.edit(raw);
  await quota.click('fetch');
  assert.equal(quota.nodes.result.value,expected);
  assert.ok(quota.nodes.storage.textContent);
  const slow = page({load:(n,opts) => {
    if (opts.signal.aborted) throw Error('aborted');
    return response(houses());
  }});
  slow.context.timeout = true;
  slow.edit(raw);
  await slow.click('fetch');
  assert.match(slow.nodes.status.textContent,/rechtzeitig/);
  assert.equal(slow.nodes.result.value,'');
});

test('no automatic retry, no leftover data after server errors or rate limiting',async () => {
  for (const bad of [
    () => ({status:429,headers:{get:() => '7200'}}),
    () => ({status:503,ok:false}),() => response({}),() => response(market({ts:epoch-86401})),
    () => { throw Error('disconnected'); }
  ]) {
    const p = page({load:n => n===1 ? response(houses()) : n===2 ? response(market()) :
      n===3 ? response(houses()) : bad()});
    p.edit(raw);
    await p.click('fetch');
    assert.equal(p.nodes.result.value,expected);
    p.advance(3601);
    await p.click('fetch');
    assert.equal(p.nodes.result.value,'');
    assert.equal(p.nodes.items.children.length,0);
    assert.ok(p.nodes.copy.disabled);
    if (p.nodes.status.textContent.includes('begrenzt')) p.advance(3601);
    await p.click('fetch');
    assert.equal(p.calls.length,4);
  }
});

test('damaged cache, denied Web Locks and browser form restoration fail safely',async () => {
  const local = storage();
  local.setItem('GoalHub.GHFM1:eu:pve:horde','{');
  const p = page({local});
  Object.defineProperty(p.context.navigator,'locks',{
    get() { throw Object.assign(Error('no access'),{name:'SecurityError'}); }
  });
  p.nodes.result.value = 'old';
  p.context.window.events.pageshow();
  assert.equal(p.nodes.result.value,'');
  p.edit(raw);
  await p.click('fetch');
  assert.equal(p.calls.length,0);
  assert.ok(p.nodes.storage.textContent);
  assert.equal(p.nodes.result.value,'');
  p.advance(3600);
  await p.click('fetch');
  assert.equal(p.nodes.result.value,expected);
});

test('one cache per region, group and faction, even for the same item',async () => {
  const p = page({load:n => {
    const region = n > 6 ? 'us' : 'eu';
    if (n%2) return response({...houses(),region});
    if (n === 2) return response(market());
    if (n === 4) return response(market({faction:'alliance',house:51}));
    return response(market({region,set:'D',house:61,faction:'alliance'}));
  }});
  for (const context of ['eu:pve:horde','eu:pve:alliance','eu:pvp:alliance','us:pvp:alliance','eu:pve:horde']) {
    p.edit('GHQ1:'+context+':123');
    await p.click('fetch');
    assert.equal(p.nodes.result.value,'GHFM1:'+context+':1797858000:1:123.5600.21#');
  }
  assert.equal(p.calls.length,8);
  assert.equal(p.local.records.size,4);
  for (const value of p.local.records.values()) assert.doesNotMatch(value,/GHQ1|GHFM1:.*#/);
});
