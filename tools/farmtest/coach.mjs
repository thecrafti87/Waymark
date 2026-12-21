// End-to-End mit dem echten Addon und ausschließlich erfundenen Spieldaten.
import assert from "node:assert/strict";
import { Env, configure } from "../spiegel-kern.mjs";
import { coachWorld } from "../simulator/welten.mjs";

let checks=0;
function same(actual, expected, what) {
  assert.deepEqual(actual, expected, what+" ("+JSON.stringify(actual)+")");
  checks++;
}
function withGame(lang,look,test) {
  configure({lang,look,gfx:{active:false}});
  const e=new Env();
  try {
    e.boot();
    const ex=c=>e.exec("local u = ns.FarmCoachView.ui; local a=ns.FarmCoach; "+c);
    const read=expr=>e.ev("(function() local u=ns.FarmCoachView.ui; local a=ns.FarmCoach; return "+expr+" end)()");
    const click=key=>ex(`local b=u.${key}; assert(b:IsVisible() and b:IsEnabled(),"${key}"); b:GetScript("OnClick")(b,"LeftButton")`);
    test({e,ex,read,click});
    const status=e.ev("Mock.status()");
    same(status.messages,[],lang+" "+look+" fehlerfrei");
    same(status.secretHits,0,"keine geheimen Werte");
    same(e.ev("Mock.unknownProtected"),[],"nur bekannte Methoden");
  } finally { e.close(); }
}

withGame("de","refined",({e,read,ex,click})=>{
  ex('Mock.world.equipped[18]=nil; Mock.slash("/goalhub farm plan")');
  same(read('{u.frame:IsShown(),u.plan.decision,u.mode,ns.Hub.currentTab()}'),[true,"new","ideas","farm"],"Erstbesuch im Reiter");
  same(read("ns.Farm.current()==nil"),true,"Ansehen startet keine Farmrunde");
  ex('ns.Hub.setTab("today")');
  same(read("u.frame:IsShown()"),false,"anderer Reiter schließt den Bogen");
  coachWorld(e);
  ex('ns.Hub.openTab("farm")');
  same(read("ns.Hub.entries()[1].coach"),true,"sichtbarer Vergleich vor dem Start");
  ex("ns.Hub.entries()[1].action()");
  same(read("{u.plan.decision,u.plan.here.net,u.plan.best.row.perHour,u.plan.best.row.rareHour}"),["stay",85000,170000,50000],"30 Minuten mit getrenntem Einzelstück");
  same(read("{#u.plan.list,u.plan.unknown,u.pages,u.plan.nextSwitch.breakEven}"),[4,1,2,52],"Drei Plätze plus unbekannte Wegzeit");
  same(read("u.plan.list[4].net==nil"),true,"kein fiktiver Ertrag ohne Weg");
  same(read("ns.Farm.stats(ns.Farm.list()[1]).lootValue"),60000,"echte Bilanz unverändert");
  click("rows[1].details");
  same(read("{u.mode,u.review.last,u.review.typical}"),["details",177000,166500],"letzte Runde im Vergleich");
  click("back");click("choices[60]");
  same(read("{u.plan.decision,u.plan.best.row.sub,u.plan.best.net,u.plan.best.delta,u.plan.best.work}"),["switch","Frostsäblerfelsen",180000,10000,2700],"Wechsel lohnt sich nach Abzug der Fahrt");
  for(const [minutes,choice] of [[51,"stay"],[52,"switch"],[5,"stay"],[180,"switch"]]){
    ex('u.minutes:SetText("'+minutes+'")');click("apply");
    same(read("u.plan.decision"),choice,"Vergleich "+minutes+" Min.");
  }
  for(const n of ["-1","4","181","30000","1.5",""]) {
    ex("u.minutes:SetText("+JSON.stringify(n)+")");click("apply");
    same(read("a.minutes()"),180,"ungültige Zeit verändert nichts");
  }
  click("choices[60]");click("timer");
  ex("Mock.skipTime(600); ns.FarmCoachView.tick()");
  same(read("{u.plan.seconds,u.plan.decision}"),[3000,"stay"],"Restzeit kippt die Wahl");
  ex("Mock.skipTime(3000); ns.FarmCoachView.tick()");
  same(read("{u.plan.seconds,u.plan.decision}"),[0,"over"],"abgelaufen");
  click("timer");click("choices[30]");
  same(read("u.plan.countdown"),false,"nur auf Wunsch mitlaufen");
  click("missing");
  same(read("{u.mode,u.selected.row.zone}"),["trip","Östliche Pestländer"],"fehlende Zeit direkt erreichbar");
  ex('u.input:SetText("0")');click("save");
  same(read("u.mode"),"trip","Wegzeit 0 zurückgewiesen");
  ex('u.input:SetText("4")');click("save");
  same(read("{u.plan.unknown,u.plan.best.row.sub,u.plan.decision}"),[0,"Nordtal","switch"],"eingetragene Strecke ändert Reihenfolge");
  click("rows[1].route");click("reset");
  same(read("u.plan.unknown"),1,"Wegvorgabe entfernen");
  click("missing");click("learn");
  same(read("ns.Journey.pending().name"),"Östliche Pestländer · Nordtal","Zeitmessung gezielt begonnen");
  same(read("Mock.userWaypoint==nil"),true,"Messung setzt keinen Punkt");
  click("stop");
  same(read("ns.Journey.pending()==nil"),true,"Abbruch vergisst Weg");
  click("rows[2].pin");
  same(read("Mock.userWaypoint.map"),1448,"Ziel durch Klick");
  click("rows[2].pin");
  same(read("Mock.userWaypoint==nil"),true,"eigenes Ziel entfernen");
  ex("Mock.userSetWaypoint(1413,.2,.3)");
  click("rows[2].pin");
  same(read("{ns.Hub.ui.confirm:IsShown(),Mock.userWaypoint.map}"),[true,1413],"vor Ersetzen nachfragen");
  ex('ns.Hub.ui.confirmNo:GetScript("OnClick")(ns.Hub.ui.confirmNo,"LeftButton")');
  ex("ns.FarmCoachView.open()");
  click("tabs.ideas");
  same(read("u.rows[1].idea"),true,"neue Gebiete getrennt von Messungen");
  same(read("u.rows[1].item.perHour==nil"),true,"ohne Tempo kein Stundensatz");
  click("tabs.market");click("rules.pve");
  same(read('u.export:GetText():find("^GHQ1:eu:pve:horde:") ~= nil'),true,"Markt und Anfrage");
  ex('u.export:SetText("GHQ1:eu:pvp:horde:1");u.export:GetScript("OnTextChanged")(u.export,true)');
  same(read('u.export:GetText():find("^GHQ1:eu:pve:horde:") ~= nil'),true,"Anfrage beim Kopieren gegen Vertippen geschützt");
  ex('u.import:SetText("GHFM1:eu:pve:horde:"..time()..":1:9012.1500.43#")');
  click("take");
  same(read("ns.FarmMarket.quote(9012)"),1500,"öffentliche Bruttozahl");
  same(read("u.plan.here.row.publicCount"),1,"Herkunft nachvollziehbar");
  same(read("ns.Prices.value(9012)"),500,"kein Einfluss auf echte Marktwerte");
  click("clear");same(read("ns.FarmMarket.quote(9012)"),1500,"erst nach Bestätigung entfernen");
  click("clear");same(read("ns.FarmMarket.quote(9012)==nil"),true,"Preis entfernt");
  click("back");ex("ns.FarmPage.openSettings()");
  ex('local b=ns.FarmPage.ui.settings.market; b:GetScript("OnClick")(b,"LeftButton")');
  same(read("u.mode"),"market","Preiseinstieg in Einstellungen");
  click("action");
  same(read('{ns.Farm.current().state,ns.Hub.ui.fieldActive,u.banner:IsVisible()}'),["running",true,true],"Tipp während der Runde");
  click("banner");
  same(read("u.mode"),"list","Vergleich aus dem Feldbuch");
  click("back");ex("ns.Farm.pause();ns.Hub.refresh()");
  same(read("u.banner:IsVisible()"),true,"Tipp auch bei Pause");
  click("banner");
  ex('Mock.setCombat(true);assert(not a.current() and #ns.Forecast.rows(time())==0);ns.FarmCoachView.open()');
  same(read("u.frame:IsShown()"),false,"Kampf schließt, Öffnen gesperrt");
  ex('Mock.setCombat(false)');
});

withGame("en","refined",({e,read,ex,click})=>{
  coachWorld(e);
  ex(`
    local function plan(here,there,journey,extra)
      local rows=ns.Forecast.rows(time())
      local r={}
      for _,t in ipairs(rows) do
        if t.map==1449 then r[1]=t end
        if t.map==1452 then r[2]=t end
      end
      local o=ns.Journey.origin()
      r[1].perHour,r[2].perHour=here,there
      assert(ns.Journey.setMinutes(o,r[2],journey))
      return a.plan(30,r,o,time(),extra)
    end
    -- Großer Ertrag ohne Integer-Überlauf, zugunsten des Hier bei Gleichstand.
    assert(plan(2000000000,2000000001,2).best.net==1000000000)
    assert(plan(100,200,15).decision=="stay")
    assert(a.breakEven(100,200,900)==31)
    assert(plan(-200,-20,1).decision=="weak")
    assert(plan(100,1000000000,30).decision=="stay")
    assert(plan(100,1000000000,30).list[2].net==nil)
    assert(plan(100,200,10,{free=0}).decision=="sell")
    assert(plan(100,200,10,{free=20,ammo=0}).decision=="ammo")
    assert(plan(100,200,10,{free=20,ammoSeconds=90}).decision=="ammo")
    local short=plan(1000,2000,10,{free=20,ammoSeconds=180})
    assert(short.best.capped and short.best.work==180 and short.best.net==100)
    assert(short.here.net==50 and short.best.breakEven==12)
    assert(a.plan(30,ns.Forecast.rows(time()),nil,time()).decision=="locate")
    assert(a.plan(-30,{},nil,time())==nil)
  `);
  // Auch bei 50 Zielen nur einmal je Sortierung den Charakter und die Kartenmaße abfragen.
  ex(`
    local o=ns.Journey.origin()
    local rows={}
    for i=1,50 do
      local zone,sub=o.zone,"Ziel "..i
      local k=ns.Farm.spotKey(zone,sub)
      rows[i]={key=k,zone=zone,sub=sub,map=o.map,mx=.24+i/100,my=.64,mn=6,perHour=9000+i,seconds=1200}
    end
    assert(ns.Journey.setMinutes(o,rows[2],6))
    local charKey,worldSize=ns.charKey,ns.Compat.mapWorldSize
    local names,maps=0,0
    ns.charKey=function() names=names+1;return charKey() end
    ns.Compat.mapWorldSize=function() maps=maps+1; return 1000,1000 end
    local p=a.plan(30,rows,o,time())
    Mock.wayReads={#p.list,names,maps}
    local equal,found=true,false
    for _,t in ipairs(p.list) do
      local trip,source,num=ns.Journey.estimate(o,t.row,time())
      if trip~=t.trip or source~=t.source or num~=t.samples then equal=false end
      if t.row==rows[2] and t.source=="manual" and t.trip==360 then found=true end
    end
    ns.charKey,ns.Compat.mapWorldSize=charKey,worldSize
    assert(equal and found)
    assert(ns.Journey.setMinutes(o,rows[2],3))
    local fresh=ns.Journey.reader(o)
    assert(fresh(rows[2])==180)
    local old=ns.inCombat
    ns.inCombat=function() return true end
    assert(fresh(rows[2])==nil)
    ns.inCombat=old
    assert(ns.Journey.setMinutes(o,rows[2],nil))
  `);
  same(read('Mock.wayReads'),[50,1,1],'50 Wege in einer Rechnung mit nur einer Abfrage je Spielwert');
  // Die Grenzwerte oben haben die Anreise geändert. Zurück zum 15-Minuten-Beispiel.
  coachWorld(e);
  // Das Muster zur Tageszeit darf weder Geld erfinden noch den Gewinn doppelt abwerten.
  ex(`
    local original=ns.Farm.todSlot
    ns.Farm.todSlot=function() return 1 end
    for _,s in ipairs(ns.Farm.list()) do
      local x=s.spots[1]
      if x.map==1452 then x.tod={[1]={s=600,k=10},[3]={s=600,k=43}} end
    end
    ns.Farm.invalidate()
    a.setMinutes(60)
    ns.FarmCoachView.open()
    ns.Farm.todSlot=original
  `);
  same(read("{u.plan.decision,u.plan.best.net,u.plan.best.row.paceNow,u.plan.best.row.paceOther}"),["test",180000,60,258],"Tageszeit warnt beim Wechsel, keine zweite Kürzung");
  click("rows[1].details");
  same(read('u.pace:GetText():find("60",1,true) ~= nil'),true,"Tageszeit sichtbar");
  click("back");
  ex(`
    for _,s in ipairs(ns.Farm.list()) do
      if s.spots[1].map==1452 then s.spots[1].tod={[1]={s=60,k=1}} end
    end
    ns.Farm.invalidate()
    ns.FarmCoachView.open()
  `);
  same(read("u.plan.best.row.paceNow==nil"),true,"zu wenig Daten für Tagesvergleich");
  // Jede Sekunde neue Beute bei sichtbarem Berater. Leere Arbeit bei geschlossenem Fenster vermeiden.
  ex(`
    local raw=ns.Forecast.rows
    Mock.coachReads=0
    ns.Forecast.rows=function(...) Mock.coachReads=Mock.coachReads+1; return raw(...) end
    a.invalidate()
    for i=1,61 do ns.Farm.invalidate(); Mock.skipTime(1); a.current() end
    ns.Forecast.rows=raw
  `);
  same(read("Mock.coachReads"),13,"Historie höchstens alle fünf Sekunden nach Beute");
  ex("Mock.world.equipped[0]=nil; Mock.world.ammo=0; ns.FarmCoachView.open()");
  same(read('u.plan.decision'),"ammo","Jäger vor der Runde ohne Munition");
  same(read('{u.rows[1].net:GetText(),u.localNet:GetText()}'),["—",""],"ohne Munition kein scheinbarer Nullverdienst");
  click("action");
  same(read("{ns.Hub.currentTab(),ns.Farm.current()==nil}"),["stock",true],"direkt zur Händlerliste ohne Start oder Kauf");
  same(read(`(function()
    for i,entry in ipairs(ns.Hub.entries()) do
      if entry.ammo and entry.kind=="heading" then
        local row=ns.Hub.ui.rows[i-ns.Hub.offset()]
        return row and row.entry==entry and row:IsVisible()
      end
    end
  end)()`),true,"Händlerüberschrift tatsächlich auf dem Bildschirm");
  ex("ns.FarmCoachView.open(); ns.Hub.ui.frame:Hide()");
  same(read("u.frame:IsShown()"),false,"beim Schließen aufräumen");
});

withGame("de","refined",({e,read,ex,click})=>{
  coachWorld(e);
  ex(`
    local originalStatus,originalRows=ns.FarmMarket.status,ns.Forecast.rows
    Mock.coachMarkets,Mock.coachReads=0,0
    ns.FarmMarket.status=function(...) Mock.coachMarkets=Mock.coachMarkets+1;return originalStatus(...) end
    ns.Forecast.rows=function(...) Mock.coachReads=Mock.coachReads+1;return originalRows(...) end
    for id=7001,7060 do Mock.defineItem(id,{name=tostring(id),classID=7,quality=1,stack=20,sellPrice=5}) end
    for i,s in ipairs(ns.Farm.list()) do
      if i<=6 then
        for j=1,10 do
          local id=7000+10*(i-1)+j
          s.loot[id]={name=tostring(id),id=id,count=1,unit=5,src="vendor",spots={1}}
        end
      end
    end
    ns.Farm.invalidate()
    a.invalidate()
    ns.FarmCoachView.open()
    ns.FarmMarket.status,ns.Forecast.rows=originalStatus,originalRows
  `);
  same(read("{Mock.coachReads,Mock.coachMarkets}"),[1,1],"auch bei 60 Waren eine Platz- und Marktberechnung");
  click("choices[60]");click("rows[1].details");
  ex('Mock.free=0;ns.Compat.freeBagSlots=function() return Mock.free end');
  click("action");
  same(read('{u.frame:IsShown(),u.plan.decision,u.intent,ns.Farm.current()==nil}'),[true,"sell","sell",true],"unmittelbar vor Klick volle Taschen, kein falscher Rundenstart");
  ex("Mock.free=15;Mock.skipTime(6);ns.FarmCoachView.tick()");
  same(read('{u.mode,u.intent}'),["details","start"],"auch im Rechenweg aktualisiert");
  ex("Mock.free=0;Mock.skipTime(6);ns.FarmCoachView.tick()");
  same(read('{u.mode,u.intent}'),["details","sell"],"volle Taschen ohne weiteren Klick sichtbar");
  same(read("u.history[1]:GetText()==ns.L.farmSpaceFull"),true,"volle Taschen direkt am Rechenweg");
  click("action");
  same(read('{ns.Hub.currentTab(),ns.Farm.current()==nil}'),["treasures",true],"nach ausdrücklichem Klick Schätze öffnen");
  ex("Mock.free=16;ns.FarmCoachView.open()");
  click("tabs.market");click("rules.pve");
  ex('u.import:SetText("GHFM1:eu"); u.import:SetFocus();Mock.free=0;Mock.skipTime(6);ns.FarmCoachView.tick()');
  same(read("{u.import:GetText(),u.intent}"),["GHFM1:eu","sell"],"Aktualisierung erhält die Eingabe im Preishelfer");
});

withGame("de","refined",({e,read,ex})=>{
  coachWorld(e);
  ex(`
    Mock.world.ammo=120
    Mock.free=18
    ns.Compat.freeBagSlots=function() return Mock.free end
    ns.Farm.start()
    ns.FarmSupplies.sample(ns.Farm.current())
    for i=1,2 do
      Mock.skipTime(90)
      Mock.world.ammo=Mock.world.ammo-30
      Mock.free=Mock.free-2
      ns.FarmSupplies.sample(ns.Farm.current())
    end
  `);
  same(read("{a.current().limit,a.current().supply.bagSeconds}"),[180,630],"Munitions- und Taschenverbrauch gemessen");
  ex("ns.Farm.pause()");
  same(read('a.current().limit'),180,"Verbrauch bleibt kurz in der Pause");
  ex("ns.Farm.stop()");
  same(read("{a.current().limit,a.current().supply.ammo,ns.Farm.current()==nil}"),[180,60,true],"Verbrauch nach Rundenende bei gleichem Bestand");
  ex("Mock.world.ammo=200;Mock.skipTime(1)");
  same(read("{a.current().supply.ammoSeconds==nil,a.current().limit}"),[true,630],"Nachschub verwirft nur Munition");
  ex("Mock.world.ammo=60;Mock.skipTime(1)");
  same(read('a.current().supply.ammoSeconds==nil'),true,"alter Wert lebt nicht wieder auf");
  ex("Mock.skipTime(301)");
  same(read('a.current().limit==nil'),true,"Beobachtung nach fünf Minuten verfallen");
});

for(const [lang,look] of [["fr","book"],["es","warm"],["pt","classic"],["ru","refined"]]){
  withGame(lang,look,({e,read,ex,click})=>{
    coachWorld(e);ex("ns.FarmCoachView.open()");
    same(read("u.plan.decision"),"stay",lang+" "+look);
    click("choices[60]");click("rows[1].details");click("back");
    click("rows[1].route");click("back");click("tabs.ideas");click("tabs.market");click("rules.pvp");click("back");
    same(read("u.frame:IsShown()"),false,"Rückkehr");
  });
}
console.log("Farmberater – "+checks+" UI-Prüfungen plus Rechenproben bestanden.");
