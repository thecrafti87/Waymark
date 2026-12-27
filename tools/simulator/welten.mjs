// Beispiel-Charaktere und Fenster des Simulators. Die Beispieldaten kommen aus dem gemeinsamen Kern (wie im Spiegel).
import { sampleWorld, sampleCharacter, sampleObsolete, sampleGoals, sampleFarmSupplies } from "../spiegel-kern.mjs";

function farmData(env) {
  env.exec(`
    Mock.defineItem(9001, { name = "Wolfsfell", quality = 1, sellPrice = 200 })
    Mock.defineItem(9002, { name = "Mondstein", quality = 3, sellPrice = 5000 })
    Mock.defineItem(9007, { name = "Leinenstoff", quality = 1, sellPrice = 55 })
    Mock.defineItem(9004, { name = "Zerrissener Lappen", quality = 0, sellPrice = 30 })
    Mock.defineItem(9005, { name = "Glitzernder Staub", quality = 2, sellPrice = 0 })
    Mock.defineItem(9006, { name = "Runenverziertes Amulett der Ahnen", quality = 4, sellPrice = 12000 })
    Mock.enableAuctionator({ [9002] = 18000, [9006] = 450000 })
    local f = ns.db.chars[ns.charKey()].farm or { sessions = {} } ns.db.chars[ns.charKey()].farm = f
    local function past(id, name, zone, started, secs, coins, vendor, loot)
      f.sessions[#f.sessions + 1] = { id = id, name = name, zone = zone, started = started, day = "2026-11-18", state = "ended", acc = secs, coins = coins, vendor = vendor, spent = 0, loot = loot or {} }
    end
    past("p1", "Gnomeregan Runde", "Gnomeregan", 1795000000, 5400, 72000, 310000)
    past("p2", "Feralas Kräuter", "Feralas", 1795160000, 7200, 15000, 88000)
    ns.Farm.start()
    Mock.world.player.money = Mock.world.player.money + 66100 Mock.fire("PLAYER_MONEY")`);
  env.advance(1);
  for (const [id, n] of [[9006, 1], [9002, 5], [9001, 46], [9007, 83], [9004, 34], [9005, 3]]) env.exec(`Mock.fire("CHAT_MSG_LOOT", Mock.lootText(${id}, ${n}))`);
  env.exec('Mock.world.player.money = Mock.world.player.money - 4000 Mock.fire("PLAYER_MONEY") Mock.skipTime(5326)');
  sampleFarmSupplies(env);
}

// Vollständig erfundene Runden für die Anzeige und die Rechenprobe.
// Hier 17 G/h und ein Glücksfund, dort 24 G/h bei 15 Minuten Weg.
export function coachWorld(env) {
  sampleWorld(env);
  env.exec(`
    local rec = ns.db.chars[ns.charKey()]
    rec.class,rec.level,Mock.world.player.level = "HUNTER",60,60
    ns.Hub.markIntroSeen("farm")
    Mock.zone, Mock.subzone = "Krater von Un'Goro", "Fungal Rock"
    Mock.playerMap = {map=1449,x=.635,y=.178}
    Mock.mapInfo[1449]={name=Mock.zone}
    Mock.mapInfo[1448]={name="Teufelswald"}
    Mock.mapInfo[1452]={name="Winterquell"}
    Mock.mapInfo[1451]={name="Silithus"}
    Mock.mapInfo[1423]={name="Östliche Pestländer"}
    Mock.mapInfo[1446]={name="Tanaris"}
    Mock.defineItem(7301,{name="Jagdbogen",classID=2,subclassID=2,equipLoc="INVTYPE_RANGED"})
    Mock.defineItem(11285,{name="Gezackter Pfeil",classID=6,subclassID=2,minLevel=40,stack=200})
    Mock.world.equipped[18],Mock.world.equipped[0],Mock.world.ammo = 7301,11285,260
    function GetCurrentRegion() return 3 end
    function UnitIsAFK() return false end
    Mock.defineItem(9011, {name="Nebelstab", classID=2,quality=2,stack=1,sellPrice=50000,equipLoc="INVTYPE_2HWEAPON"})
    Mock.defineItem(9012, {name="Frostfaser",classID=7,quality=1,stack=20,sellPrice=500})
    Mock.defineItem(8170, {name="Unbehandeltes Leder",classID=7,quality=1,stack=20,sellPrice=75})
    Mock.defineItem(8169, {name="Dicke Haut",classID=7,quality=1,stack=20,sellPrice=60})
    local all = {}
    local function run(zone,sub,map,x,y,coins,qty,lucky)
      local id = "test"..(#all+1)
      local stop = time() - (#all+1)*3600
      local key = ns.Farm.spotKey(zone,sub)
      local spot = {k=key,z=zone,u=sub,map=map,mx=x,my=y,mn=6,secs=1200,
        idle=58,probes=40,withOthers=4,kills=53,coins=coins}
      local loot = {[9012]={id=9012,name="Frostfaser",count=qty,quality=1,unit=500,src="vendor",
        spots={qty},zones={[zone]=qty}}}
      if lucky then loot[9011]={id=9011,name="Nebelstab",count=1,quality=2,unit=50000,
        src="vendor",spots={1},zones={[zone]=1}} end
      all[#all+1] = {id=id,zone=zone,day=ns.dayKey(stop),started=stop-1200,ended=stop,
        acc=1200,state="ended",coins=coins,spent=1000,spentZ={[zone]=1000},
        vendor=0,loot=loot,spots={spot},zsecs={[zone]=1200},coinsZ={[zone]=coins}}
    end
    for i=1,3 do
      run(Mock.zone,Mock.subzone,1449,.635,.178,({50000,46000,47000})[i],20,i==1)
      run("Winterquell","Frostsäblerfelsen",1452,.50,.15,66000,30)
      run("Teufelswald","Jadefeuertal",1448,.42,.71,51000,22)
      run("Östliche Pestländer","Nordtal",1423,.71,.30,94000,24)
    end
    rec.farm={sessions=all}
    ns.Farm.invalidate()
    local origin=ns.Journey.origin()
    for _,r in ipairs(ns.Forecast.rows(time())) do
      if r.map==1452 then assert(ns.Journey.setMinutes(origin,r,15))
      elseif r.map==1448 then assert(ns.Journey.setMinutes(origin,r,9)) end
    end
    ns.FarmCoach.invalidate()
  `);
}

export const WORLDS = [
  { id: "stufe34", label: "Stufe 34 mit Zielen", why: "Der normale Fall: Ziele, Ausrüstung, ein paar Funde in den Taschen.",
    build(env) { sampleWorld(env); sampleGoals(env); sampleCharacter(env); sampleObsolete(env); } },
  { id: "stufe60", label: "Stufe 60 mit Zielen", why: "Höchststufe: Ruf, Berufe, Gold.",
    build(env) { sampleWorld(env); sampleGoals(env); sampleObsolete(env); } },
  { id: "berufe", label: "Berufe skillen", why: "Stufe 34, Allianz, vier Berufe: der Abschnitt „Beruf skillen“ im Reiter Heute.",
    build(env) {
      sampleWorld(env);
      env.exec(`local rec = ns.db.chars[ns.charKey()] rec.level = 34 rec.faction = "Alliance"
        rec.professions = { { name = "Kürschnerei", rank = 110, id = 393 }, { name = "Lederverarbeitung", rank = 60, id = 165 },
          { name = "Kochkunst", rank = 30, id = 185, secondary = true }, { name = "Angeln", rank = 75, id = 356, secondary = true } }
        rec.recipesSeen = { Kochkunst = { rank = 30, list = { { name = "Kojotensteak", difficulty = "orange", reagents = {} } } } }
        ns.Goals.invalidate()`);
    } },
  { id: "leer", label: "Frisch, ohne Ziele", why: "So sieht jemand GoalHub beim ersten Mal.",
    build(env) { sampleWorld(env); env.exec("ns.db.goals = {} ns.Goals.invalidate() ns.GoalBar.refresh()"); } },
  { id: "beratung", label: "Goldfarmberater", why: "Vier Testplätze. Vergleiche 30 mit 60 Minuten und prüfe den Glücksfund in den Details.",
    build: coachWorld },
  { id: "farm", label: "Beim Farmen", why: "Auf Stufe 60 mit Beute, freien Plätzen, Pfeilvorrat und einem Beispielhändler.",
    build(env) { sampleWorld(env); sampleGoals(env); sampleCharacter(env); farmData(env); } },
];

// Fenster, die die Leiste oben öffnet. Alle rufen dieselben Funktionen auf wie das Addon selbst.
export const WINDOWS = [
  { id: "haupt", label: "Hauptfenster", lua: "ns.Hub.show()" },
  { id: "leiste", label: "Leiste „Meine Ziele“ an/aus", lua: "ns.db.settings.goals.bar = not ns.db.settings.goals.bar ns.GoalBar.applySettings()" },
  { id: "einstellungen", label: "Einstellungen", lua: "ns.Hub.show() ns.Hub.openMenu()" },
  { id: "zielleiste", label: "Einstellungen „Meine Ziele“", lua: "ns.Hub.show() ns.Hub.openGoalMenu()" },
  { id: "neu", label: "Neues Ziel", lua: "ns.GoalWizard.open()" },
  { id: "fertige", label: "Fertige Ziele", lua: "ns.GoalWizard.openLibrary()" },
  { id: "ausruestung", label: "Ausrüstungsplaner", lua: "ns.GearPlanner.open()" },
  { id: "vorrat", label: "Sammel- und Bastelliste", lua: "ns.SupplyWindow.open(nil, { blank = true })" },
  { id: "vorratbeispiel", label: "Sammel- und Bastelliste mit Beispiel", lua: "Mock.defineItem(13463, { name = 'Traumblatt', quality = 1, sellPrice = 100 }) Mock.defineItem(13457, { name = 'Großer Naturschutztrank', quality = 1, sellPrice = 500 }) Mock.defineItem(3371, { name = 'Leere Phiole', quality = 1, sellPrice = 10 }) Mock.defineItem(7067, { name = 'Elementarerde', quality = 1, sellPrice = 80 }) ns.db.recipes[13457] = { makes = 1, reagents = { [13463] = 3, [3371] = 1 } } local rec = ns.db.chars[ns.charKey()] rec.bags = { { id = 13463, count = 5, bag = 0, slot = 1 }, { id = 7067, count = 12, bag = 0, slot = 2 } } ns.SupplyWindow.open(nil, { blank = true }) ns.SupplyWindow.addItem('7067') ns.SupplyWindow.setQtyText(7067, '30') ns.SupplyWindow.addItem('13457') ns.SupplyWindow.setQtyText(13457, '4') ns.SupplyWindow.select(13457) ns.SupplyWindow.render()" },
  { id: "teilen", label: "Ziele teilen", lua: "ns.ShareWindow.open()" },
  { id: "berater", label: "Farmberater", lua: "ns.FarmCoachView.open()" },
  { id: "farmfenster", label: "Farmfenster", lua: "if not ns.Farm.current() then ns.Farm.start() end local f = _G.GoalHubFarmFrame if not f or not f:IsShown() then ns.FarmTiny.toggle() end" },
  { id: "auktion", label: "Auktionshaus (Feld daneben)", lua: "if AuctionHouseFrame then AuctionHouseFrame:SetSize(800, 520) AuctionHouseFrame:SetPoint('CENTER', UIParent, 'CENTER', 0, 60) end Mock.openAuction()" },
  { id: "tracker", label: "Tracker „Jetzt dran“", lua: "local item = ns.Planner.plan().items[1] if item then ns.Planner.start(item.key) end ns.Tracker.update()" },
  { id: "meldung", label: "Meldung „Ziel erreicht“", lua: "ns.Toast.goal('Ziel erreicht: Mondblumen sammeln')" },
  { id: "fehler", label: "Fehler melden", lua: "ns.BugBox.open()" },
];
