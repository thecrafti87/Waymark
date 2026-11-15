// Probelauf ohne Spiel: lädt die Addon-Dateien in .toc-Reihenfolge gegen tools/wow-mock.lua (in fengari)
// und spielt Abläufe durch, jeweils in den Varianten "modern", "alt" und "nothing" (fast nichts vorhanden).
//
// Erweitern: einen Ablauf als benannte Funktion ablaufXY(env) schreiben, unten in PLAN eintragen.
//   env.boot(opts)   richtet den Mock ein, lädt alle Dateien, loggt ein
//   env.exec(lua)    führt Lua-Code aus (ns = Mock.ns, C = ns.Compat sind schon da)
//   env.ev(ausdruck) wertet einen Lua-Ausdruck aus und liefert ihn als JSON-Wert
//   ok(text, bedingung, detail)  zählt einen Prüfpunkt
//   env.clean(text)  prüft: keine Lua-Fehler, keine ns.safe-Fehler, keine geheimen Werte, keine Verstöße
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import fengari from "fengari";

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "..");
const addonDir = path.join(root, "Waymark");
const verbose = process.argv.includes("--verbose");

const KEY = "Waldläufer-Testrealm";

// ---------------------------------------------------------------------------
// Zählen und Melden
// ---------------------------------------------------------------------------

const counts = {}; // Variante -> { checks, failures }
let context = { variant: "statisch", flow: "" };
const failures = [];

function bucket() {
  counts[context.variant] ??= { checks: 0, failures: 0 };
  return counts[context.variant];
}

function ok(text, condition, detail) {
  const b = bucket();
  b.checks++;
  if (condition) {
    if (verbose) console.log(`  ok   [${context.variant}] ${text}`);
    return true;
  }
  b.failures++;
  const message = `[${context.variant}] ${context.flow}: ${text}` + (detail !== undefined ? `  (${typeof detail === "string" ? detail : JSON.stringify(detail)})` : "");
  failures.push(message);
  console.log("  FEHLER " + message);
  return false;
}

// Schlüssel sortiert ausgeben, damit die Reihenfolge in Objekten nicht zählt
function canon(value) {
  return JSON.stringify(value, (_, v) =>
    v && typeof v === "object" && !Array.isArray(v) ? Object.fromEntries(Object.entries(v).sort(([a], [b]) => a.localeCompare(b))) : v);
}

function same(text, actual, expected) {
  return ok(text, canon(actual) === canon(expected), `ist ${JSON.stringify(actual)}, erwartet ${JSON.stringify(expected)}`);
}

// ---------------------------------------------------------------------------
// .toc lesen
// ---------------------------------------------------------------------------

const tocText = fs.readFileSync(path.join(addonDir, "Waymark.toc"), "utf8");
const tocFiles = tocText
  .split("\n")
  .map((l) => l.trim())
  .filter((l) => l && !l.startsWith("#"))
  .map((l) => l.replace(/\\/g, "/"));
const tocHeaders = Object.fromEntries(
  tocText
    .split("\n")
    .map((l) => /^##\s*([^:]+):\s*(.*)$/.exec(l.trim()))
    .filter(Boolean)
    .map((m) => [m[1].trim(), m[2].trim()]),
);

// ---------------------------------------------------------------------------
// Lua-Umgebung
// ---------------------------------------------------------------------------

const allEnvs = []; // für die Abschlussprüfung der geschützt-unbekannten Methoden

class Env {
  constructor(variant) {
    allEnvs.push(this);
    this.variant = variant;
    this.L = lauxlib.luaL_newstate();
    lualib.luaL_openlibs(this.L);
    const mock = fs.readFileSync(path.join(here, "wow-mock.lua"), "utf8");
    this.run(mock, "@tools/wow-mock.lua");
  }

  // Führt Lua-Code aus; liefert den ersten Rückgabewert als Text (oder null). Wirft bei Lua-Fehlern.
  run(code, chunk = "=snippet") {
    const L = this.L;
    const buf = to_luastring(code);
    let status = lauxlib.luaL_loadbuffer(L, buf, buf.length, to_luastring(chunk));
    if (status === lua.LUA_OK) status = lua.lua_pcall(L, 0, 1, 0);
    if (status !== lua.LUA_OK) {
      const message = to_jsstring(lua.lua_tostring(L, -1));
      lua.lua_pop(L, 1);
      throw new Error(message);
    }
    let result = null;
    if (lua.lua_type(L, -1) === lua.LUA_TSTRING) result = to_jsstring(lua.lua_tostring(L, -1));
    lua.lua_pop(L, 1);
    return result;
  }

  exec(code) {
    this.run("local ns = Mock.ns; local C = ns.Compat; " + code, "=exec");
  }

  ev(expression) {
    const text = this.run(`local ns = Mock.ns; local C = ns.Compat; return Mock.json(${expression})`, "=ev");
    return JSON.parse(text);
  }

  // Richtet den Mock ein, lädt alle Dateien (je Datei ein Prüfpunkt) und loggt ein
  boot({ opts = {}, login = true, before = null } = {}) {
    this.exec(`Mock.setup(${JSON.stringify(this.variant)}, ${luaTable(opts)})`);
    if (before) this.exec(before);
    for (const file of tocFiles) {
      const src = fs.readFileSync(path.join(addonDir, file), "utf8");
      lua.lua_pushstring(this.L, to_luastring(src));
      lua.lua_setglobal(this.L, to_luastring("__src"));
      let error = null;
      try {
        this.run(`Mock.loadAddonFile(${JSON.stringify("Waymark/" + file)}, __src)`, "=load");
      } catch (e) {
        error = e.message;
      }
      ok(`Datei ${file} lädt ohne Fehler`, error === null, error);
    }
    // Zähler für Treasures.invalidate (Teil B ersetzt Treasures/Engine.lua, die Schnittstelle bleibt)
    this.exec(`
      Mock.invalidations = 0
      local original = ns.Treasures.invalidate
      ns.Treasures.invalidate = function(...) Mock.invalidations = Mock.invalidations + 1 return original(...) end
    `);
    if (login) this.exec("Mock.login()");
  }

  rec(key = KEY) {
    return this.ev(`ns.db.chars[${JSON.stringify(key)}]`);
  }

  fire(event, ...args) {
    this.exec(`Mock.fire(${JSON.stringify(event)}${args.map((a) => ", " + luaValue(a)).join("")})`);
  }

  advance(seconds) {
    this.exec(`Mock.advance(${seconds})`);
  }

  slash(line) {
    this.exec(`Mock.slash(${JSON.stringify(line)})`);
  }

  chat() {
    return this.ev("Mock.chatText()");
  }

  clearChat() {
    this.exec("Mock.clearChat()");
  }

  reads() {
    return this.ev("Mock.reads");
  }

  invalidations() {
    return this.ev("Mock.invalidations");
  }

  clean(text = "keine Fehler") {
    const status = this.ev("Mock.status()");
    ok(`${text}: kein Lua-Fehler nach außen, kein ns.safe-Fehler, kein geheimer Wert angefasst, keine Verstöße`,
      status.luaErrors === 0 && status.safeErrors === 0 && status.secretHits === 0 && status.violations === 0,
      status.messages.join(" | "));
  }
}

function luaValue(v) {
  if (typeof v === "number" || typeof v === "boolean") return String(v);
  if (v === null || v === undefined) return "nil";
  return JSON.stringify(v);
}

function luaTable(obj) {
  return "{" + Object.entries(obj).map(([k, v]) => `${k} = ${luaValue(v)}`).join(", ") + "}";
}

// ---------------------------------------------------------------------------
// Abläufe
// ---------------------------------------------------------------------------

const tstring = (v) => typeof v === "string" && v.length > 0;

// Ablauf 1: Start, erstes Einloggen
function ablauf01Start(env) {
  env.boot();
  same("WaymarkDB.schema", env.ev("WaymarkDB.schema"), 1);
  same("Vorgaben der Einstellungen (greeted: die Begrüßung wurde gezeigt)", env.ev("WaymarkDB.settings"), { language: "auto", minValue: 10000, greeted: true, minimap: { angle: 200, hide: false } });
  same("ignored und chars angelegt", [env.ev("type(WaymarkDB.ignored)"), env.ev("type(WaymarkDB.chars)")], ["table", "table"]);
  ok("Waymark ist die einzige Globale und zeigt auf ns", env.ev("Waymark == Mock.ns") === true);
  same("Version", env.ev("ns.version"), "0.1.0");

  const rec = env.rec();
  ok("Datensatz des Charakters angelegt", rec && typeof rec === "object");
  same("Grunddaten", [rec.name, rec.realm, rec.class, rec.level, rec.faction, rec.money], ["Waldläufer", "Testrealm", "HUNTER", 60, "Horde", 123456]);
  same("Ausrüstung Kopf und Fernkampf", [rec.equipped["1"].id, rec.equipped["18"].id], [1003, 1002]);
  ok("Ausrüstung hat einen Link", tstring(rec.equipped["1"].link));
  same("Zahl der Taschen-Einträge", rec.bags.length, 8);
  const e = (id) => rec.bags.find((x) => x.id === id);
  same("Bogen in Tasche 0 Platz 1", [e(1001).bag, e(1001).slot, e(1001).count, e(1001).bound], [0, 1, 1, false]);
  same("Seidenballen: Anzahl 5", e(4001).count, 5);
  same("Eisenerz liegt in Tasche 1", [e(6001).bag, e(6001).slot, e(6001).count], [1, 1, 12]);
  same("Brief startet Quest 777", e(3001).startsQuest, 777);
  ok("angenommene Quest (isActive) zählt nicht", e(3002).startsQuest === undefined);
  ok("normaler Gegenstand ohne startsQuest", e(1001).startsQuest === undefined);
  ok("Einträge haben einen Link", rec.bags.every((x) => tstring(x.link)));
  ok("seen: equipped, bags, professions, reputations sind Zeiten",
    ["equipped", "bags", "professions", "reputations"].every((k) => typeof rec.seen[k] === "number"));
  ok("seen.bank und seen.mail fehlen noch", rec.seen.bank === undefined && rec.seen.mail === undefined);
  ok("noch keine Bank- und Postdaten", rec.bank === undefined && rec.mail === undefined);
  same("Berufe", rec.professions.map((p) => [p.name, p.rank, p.maxRank]), [["Schmiedekunst", 120, 150], ["Kräuterkunde", 75, 150], ["Angeln", 30, 75]]);
  same("Ruf (Kopfzeile ohne Ruf fehlt)", rec.reputations.map((r) => [r.name, r.factionID, r.standing]), [["Orgrimmar", 76, 5], ["Dunkelmond-Jahrmarkt", 909, 4]]);
  ok("Begrüßung genau einmal", (env.chat().match(/Waymark 0\.1\.0 geladen/g) || []).length === 1, env.chat());
  same("/waymark und /wm angemeldet", [env.ev("SLASH_WAYMARK1"), env.ev("SLASH_WAYMARK2")], ["/waymark", "/wm"]);
  ok("Bestand hat Treasures.invalidate ausgelöst", env.invalidations() > 0);

  // Entprellen: viele Ereignisse hintereinander ergeben genau einen Lesedurchgang
  env.advance(2);
  let r0 = env.reads();
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(1);
  const single = env.reads() - r0;
  r0 = env.reads();
  for (let i = 0; i < 10; i++) env.fire("BAG_UPDATE_DELAYED");
  env.advance(1);
  const burst = env.reads() - r0;
  ok("ein Lesedurchgang hat gelesen", single > 0, single);
  same("zehn Ereignisse in einer halben Sekunde lesen nicht öfter als eines", burst, single);

  // Änderungen kommen an
  env.exec("Mock.put(0, 7, 6002, 4) Mock.world.player.money = 777 Mock.world.player.level = 61 Mock.world.equipped[1] = 1001");
  env.fire("BAG_UPDATE_DELAYED");
  env.fire("PLAYER_MONEY");
  env.fire("PLAYER_LEVEL_UP", 61);
  env.fire("PLAYER_EQUIPMENT_CHANGED", 1);
  env.advance(1);
  const after = env.rec();
  ok("neuer Gegenstand in der Tasche", after.bags.some((x) => x.id === 6002 && x.count === 4));
  same("Geld und Stufe nachgezogen", [after.money, after.level], [777, 61]);
  same("Ausrüstung nachgezogen", after.equipped["1"].id, 1001);
  env.exec("Mock.world.reputations[2].standing = 6 Mock.world.skills[2].rank = 125");
  env.fire("UPDATE_FACTION");
  env.fire("SKILL_LINES_CHANGED");
  env.advance(1);
  const after2 = env.rec();
  same("Ruf und Beruf nachgezogen", [after2.reputations[0].standing, after2.professions[0].rank], [6, 125]);
  env.clean("Ablauf 1");
}

// Ablauf 2: Bank öffnen, Post öffnen
function ablauf02BankPost(env) {
  env.boot();
  env.advance(2);
  env.exec("Mock.openBank()");
  env.advance(1);
  let rec = env.rec();
  same("Bank: zwei Einträge", rec.bank.map((x) => [x.id, x.count, x.bound]).sort(), [[4002, 1, true], [6001, 20, false]]);
  ok("Bank: Einträge kennen ihren Behälter", rec.bank.every((x) => typeof x.bag === "number" && typeof x.slot === "number"));
  const bankBags = env.variant === "modern" ? [6, 7] : [-1, 5];
  same("Bank: Behälter passen zur Fassung", rec.bank.map((x) => x.bag).sort((a, b) => a - b), bankBags);
  ok("seen.bank gesetzt", typeof rec.seen.bank === "number");
  same("Snapshot weiß: Bank offen", env.ev("ns.Snapshot.state.bankOpen"), true);

  env.exec("Mock.closeBank()");
  same("Snapshot weiß: Bank zu", env.ev("ns.Snapshot.state.bankOpen"), false);
  env.fire("BAG_UPDATE_DELAYED");
  env.fire("PLAYERBANKSLOTS_CHANGED");
  env.advance(1);
  rec = env.rec();
  same("Bankdaten bleiben nach dem Schließen erhalten", rec.bank.length, 2);
  env.clean("Bank (keine Bank gelesen, während sie zu ist)");

  // Bank neu öffnen und Inhalt ändern: wird nachgezogen
  env.exec("Mock.openBank()");
  env.exec(`Mock.put(${bankBags[0]}, 3, 1001, 1)`);
  env.fire("PLAYERBANKSLOTS_CHANGED");
  env.advance(1);
  same("geänderte Bank wird nachgezogen", env.rec().bank.length, 3);
  env.exec("Mock.closeBank()");

  // Post
  env.exec(`
    Mock.addMail{ sender = "Kaufhaus", items = { { id = 4001, count = 2 }, { id = 6001, count = 7 } } }
    Mock.addMail{ sender = "Gilde", items = { { id = 3001, count = 1 } } }
    Mock.addMail{ sender = "Freund", money = 500, items = {} }
  `);
  env.exec("Mock.openMail()");
  env.advance(1);
  rec = env.rec();
  same("Post: Anhänge mit Briefnummer", rec.mail.map((x) => [x.id, x.count, x.mailIndex]), [[4001, 2, 1], [6001, 7, 1], [3001, 1, 2]]);
  ok("Post: Anhänge haben einen Link", rec.mail.every((x) => tstring(x.link)));
  ok("seen.mail gesetzt", typeof rec.seen.mail === "number");
  env.exec("Mock.closeMail()");
  const before = env.reads();
  env.fire("MAIL_INBOX_UPDATE");
  env.advance(1);
  same("nach dem Schließen wird keine Post gelesen", env.reads(), before);
  same("Postdaten bleiben erhalten", env.rec().mail.length, 3);
  env.clean("Post");

  if (env.variant === "modern") {
    // Neuere Schnittstelle für Bank und Briefkasten (Annahme, im Spiel prüfen)
    env.exec("Mock.world.bankOpen = true");
    env.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 8);
    same("Bank über die neuere Schnittstelle: offen", env.ev("ns.Snapshot.state.bankOpen"), true);
    env.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 8);
    same("Bank über die neuere Schnittstelle: zu", env.ev("ns.Snapshot.state.bankOpen"), false);
    env.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 17);
    same("Briefkasten über die neuere Schnittstelle: offen", env.ev("ns.Snapshot.state.mailOpen"), true);
    env.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17);
    same("Briefkasten über die neuere Schnittstelle: zu", env.ev("ns.Snapshot.state.mailOpen"), false);
    env.exec("Mock.world.bankOpen = false");
  } else {
    same("alte Fassung: Ereignis der neueren Schnittstelle nicht anmeldbar",
      env.ev("ns.Snapshot.eventStatus.PLAYER_INTERACTION_MANAGER_FRAME_SHOW"), false);
  }
  env.clean("Ablauf 2");
}

// Ablauf 6: Kampf
function ablauf06Kampf(env) {
  env.boot();
  env.advance(2);
  env.exec(`
    Mock.combatStarts, Mock.combatEnds = 0, 0
    ns.addHook("combatStart", function() Mock.combatStarts = Mock.combatStarts + 1 end)
    ns.addHook("combatEnd", function() Mock.combatEnds = Mock.combatEnds + 1 end)
  `);
  env.slash("/waymark diagnose");
  const diagTime = env.ev("ns.db.diagnose.time");
  ok("Diagnose außerhalb des Kampfes hat gespeichert", typeof diagTime === "number");
  env.clearChat();
  const startReads = env.reads();

  env.exec("Mock.world.bankOpen = true Mock.world.mailOpen = true"); // Bank und Post sind in der Spielwelt offen
  env.exec("Mock.setCombat(true)");
  same("ns.inCombat() im Kampf", env.ev("ns.inCombat()"), true);
  same("Kampf-Hook lief einmal", env.ev("Mock.combatStarts"), 1);
  // Die Welt ändert sich im Kampf, Ereignisse kommen, Waymark liest nichts
  env.exec("Mock.put(0, 8, 6002, 3) Mock.world.player.money = 999");
  for (const ev of ["BAG_UPDATE_DELAYED", "PLAYER_MONEY", "PLAYER_EQUIPMENT_CHANGED", "UPDATE_FACTION", "SKILL_LINES_CHANGED",
    "PLAYER_LEVEL_UP", "MAIL_SHOW", "MAIL_INBOX_UPDATE", "BANKFRAME_OPENED", "PLAYERBANKSLOTS_CHANGED", "TRADE_SKILL_SHOW"]) {
    env.fire(ev);
  }
  env.advance(5);
  same("im Kampf: kein einziger Lesezugriff auf Spiel-Daten", env.reads(), startReads);
  ok("im Kampf: Bestand unverändert", !env.rec().bags.some((x) => x.id === 6002 && x.count === 3) && env.rec().money === 123456);

  env.slash("/waymark");
  ok("im Kampf: /waymark zeigt die Ruhe-Zeile", /Waymark ruht im Kampf/.test(env.chat()), env.chat());
  same("im Kampf: Fenster nicht geöffnet (keine Fenster-Meldung)", /Fenster mit deinen Schätzen/.test(env.chat()), false);
  env.slash("/waymark diagnose");
  ok("im Kampf: Diagnose zeigt nur einen Hinweis", /Im Kampf prüfe ich nichts/.test(env.chat()), env.chat());
  same("im Kampf: Diagnose nicht ausgeführt", env.ev("ns.db.diagnose.time"), diagTime);
  same("im Kampf: weiterhin kein Lesezugriff", env.reads(), startReads);

  // Nachholen nach Kampfende
  env.exec(`
    Mock.afterRuns = 0
    local function later() Mock.afterRuns = Mock.afterRuns + 1 end
    ns.afterCombat(later)
    ns.afterCombat(later)
  `);
  same("afterCombat im Kampf führt nicht sofort aus", env.ev("Mock.afterRuns"), 0);
  env.exec("Mock.setCombat(false)");
  same("ns.inCombat() nach dem Kampf", env.ev("ns.inCombat()"), false);
  same("afterCombat lief nach Kampfende genau einmal", env.ev("Mock.afterRuns"), 1);
  same("Kampfende-Hook lief einmal", env.ev("Mock.combatEnds"), 1);
  const rec = env.rec();
  ok("nach Kampfende: Tasche nachgeholt", rec.bags.some((x) => x.id === 6002 && x.count === 3));
  same("nach Kampfende: Geld nachgeholt", rec.money, 999);
  ok("nach Kampfende: Lesezugriffe haben stattgefunden", env.reads() > startReads);
  env.exec("ns.afterCombat(function() Mock.afterRuns = Mock.afterRuns + 10 end)");
  same("afterCombat ohne Kampf führt sofort aus", env.ev("Mock.afterRuns"), 11);
  env.slash("/waymark");
  ok("nach dem Kampf geht /waymark wieder", !/ruht im Kampf/.test(env.chat().split("\n").slice(-1)[0]));
  env.clean("Ablauf 6");

  // Nur über InCombatLockdown (ohne Ereignis) gilt ebenfalls als Kampf
  env.exec("Mock.world.inCombat = true");
  same("InCombatLockdown allein genügt", env.ev("ns.inCombat()"), true);
  const r1 = env.reads();
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(3);
  same("auch dann wird nichts gelesen", env.reads(), r1);
  env.exec("Mock.world.inCombat = false");
  env.fire("PLAYER_REGEN_ENABLED");
  env.clean("Ablauf 6, Kampf über InCombatLockdown");
}

// Ablauf 7: fehlende Teile
function ablauf07FehlendeTeile(env) {
  env.boot();
  env.advance(2);
  same("ohne Auctionator: nicht geladen", env.ev("C.isAddOnLoaded('Auctionator')"), false);
  same("ohne Auctionator: keine Schnittstelle", env.ev("C.has('Auctionator.API.v1.GetAuctionPriceByItemID')"), false);
  env.exec("Mock.enableAuctionator({ [4001] = 12345 })");
  same("mit Auctionator: geladen", env.ev("C.isAddOnLoaded('Auctionator')"), true);
  same("mit Auctionator: Preis lesbar", env.ev("Auctionator.API.v1.GetAuctionPriceByItemID('Waymark', 4001)"), 12345);
  const rec = env.rec();
  ok("ohne Bankdaten: bank und seen.bank fehlen, der Rest ist da", rec.bank === undefined && rec.seen.bank === undefined && rec.bags.length === 8);
  ok("ohne Berufsfenster: keine gemerkten Rezepte", rec.recipesSeen === undefined || Object.keys(rec.recipesSeen).length === 0);
  same("ohne Berufsfenster: Berufe sind trotzdem bekannt", rec.professions.length, 3);
  env.clean("Ablauf 7a");
}

function ablauf07ItemDetailsNil(env) {
  env.boot({ opts: { itemsLoaded: false } });
  env.advance(2);
  same("itemDetails ist nil, solange der Gegenstand nicht geladen ist", env.ev("C.itemDetails(1001)"), null);
  same("itemDetails nil über Link ebenfalls", env.ev("C.itemDetails(Mock.link(1001))"), null);
  same("Aufrufer merkt sich: Gegenstand fehlt noch", env.ev("C.pendingDetails"), true);
  ok("der Bestand (Taschen) funktioniert trotzdem", env.rec().bags.length === 8);
  const base = env.invalidations();
  for (let i = 0; i < 4; i++) env.fire("GET_ITEM_INFO_RECEIVED", 6001, true);
  env.advance(0.5);
  same("nach 0,5 s noch keine neue Auswertung (entprellt)", env.invalidations(), base);
  env.exec("Mock.deliverItem(1001)"); // fünftes Ereignis, Gegenstand ist jetzt da
  env.advance(1.5);
  same("fünf Ereignisse in einer Sekunde lösen genau eine Auswertung aus", env.invalidations(), base + 1);
  same("danach ist nichts mehr vorgemerkt", env.ev("C.pendingDetails"), false);
  same("nachgelieferter Gegenstand ist da", env.ev("C.itemDetails(1001).name"), "Wolfsjäger-Bogen");
  env.fire("GET_ITEM_INFO_RECEIVED", 5001, true);
  env.advance(2);
  same("ohne Vormerken keine neue Auswertung", env.invalidations(), base + 1);
  // später ist wieder etwas nicht geladen: nächste Runde
  env.exec("Mock.setItemMissing(5001, true)");
  same("wieder nil", env.ev("C.itemDetails(5001)"), null);
  env.exec("Mock.deliverItem(5001)");
  env.advance(1.5);
  same("zweite Nachlieferung löst die nächste Auswertung aus", env.invalidations(), base + 2);
  env.clean("Ablauf 7b");
}

// Ablauf 8: fast nichts vorhanden
function ablauf08FastNichts(env) {
  env.boot();
  same("Sprache ohne GetLocale: Englisch", env.ev("ns.lang"), "en");
  same("/waymark und /wm angemeldet", [env.ev("SLASH_WAYMARK1"), env.ev("SLASH_WAYMARK2")], ["/waymark", "/wm"]);
  same("/waymark ist bekannt", env.ev("Mock.slash('/waymark')"), true);
  same("/waymark ohne Vorlagen: schlichtes Ersatzfenster ist gebaut und offen", [env.ev("ns.Hub.ui.frame ~= nil"), env.ev("ns.Hub.ui.frame:IsShown()"), env.ev("ns.Hub.ui.template")], [true, true, null]);
  env.clearChat();
  same("/waymark diagnose ist bekannt", env.ev("Mock.slash('/waymark diagnose')"), true);
  ok("Diagnose meldet, dass etwas fehlt", /\d+ open, [1-9]\d* missing\./.test(env.chat()), env.chat());
  const lines = env.ev("ns.db.diagnose.lines");
  ok("Diagnose-Zeilen gespeichert", Array.isArray(lines) && lines.length > 20, lines.length);
  ok("Diagnose: C_Container fehlt", lines.some((l) => l.id === "api:numSlots:modern" && l.status === "missing"));
  ok("Diagnose: Bank ist zu", lines.some((l) => l.id === "bank" && l.status === "unknown"));
  ok("Diagnose: jede Zeile hat id, status, detail",
    lines.every((l) => tstring(l.id) && ["open", "missing", "secret", "unknown"].includes(l.status) && typeof l.detail === "string"));
  for (const word of ["hilfe", "help", "unfug"]) {
    env.clearChat();
    env.slash("/waymark " + word);
    ok(`/waymark ${word} zeigt die Hilfe`, /\/waymark diagnose/.test(env.chat()), env.chat());
  }
  // Ereignisse, die niemand angemeldet hat, richten nichts an
  for (const ev of ["BAG_UPDATE_DELAYED", "BANKFRAME_OPENED", "MAIL_SHOW", "TRADE_SKILL_SHOW", "GET_ITEM_INFO_RECEIVED", "PLAYER_REGEN_DISABLED"]) {
    env.fire(ev);
  }
  env.advance(3);
  // Ersatz-Zeitgeber über OnUpdate (kein C_Timer)
  env.exec("Mock.hit = false ns.after(0.5, function() Mock.hit = true end)");
  env.advance(0.3);
  same("Zeitgeber ohne C_Timer: noch nicht", env.ev("Mock.hit"), false);
  env.advance(0.5);
  same("Zeitgeber ohne C_Timer: nach 0,5 s", env.ev("Mock.hit"), true);
  const rec = env.rec();
  ok("Grunddaten kamen über den Ersatz-Zeitgeber an", rec && rec.name === "Waldläufer");
  ok("nichts erfunden: keine Taschen, Berufe, Ruf", rec.bags === undefined && rec.professions === undefined && rec.reputations === undefined);
  // Compat liefert überall nil oder leere Listen
  same("Compat ohne alles: Plätze", env.ev("C.numSlots(0)"), null);
  same("Compat ohne alles: Gegenstand", env.ev("C.itemInfo(0, 1)"), null);
  same("Compat ohne alles: Quest-Info", env.ev("C.questInfo(0, 1)"), null);
  same("Compat ohne alles: Details", env.ev("C.itemDetails(1001)"), null);
  same("Compat ohne alles: Werte", env.ev("C.itemStats('x')"), null);
  same("Compat ohne alles: Symbol", env.ev("C.itemIcon(1001)"), null);
  same("Compat ohne alles: Addon geladen", env.ev("C.isAddOnLoaded('Questie')"), false);
  same("Compat ohne alles: Suche", env.ev("C.setItemSearch('x')"), false);
  same("Compat ohne alles: Berufe", env.ev("C.professions()"), null);
  same("Compat ohne alles: Ruf", env.ev("C.reputations()"), null);
  same("Compat ohne alles: Tooltip", env.ev("C.tooltipLines(0, 1)"), null);
  same("Compat ohne alles: Bank-Behälter (klassisch)", env.ev("C.bankBags()"), [-1, 5, 6, 7, 8, 9, 10]);
  same("Compat.has meldet nichts", env.ev("C.has('C_Container.GetContainerNumSlots')"), false);
  env.clean("Ablauf 8");
}

// Ablauf 9: geheimer Wert
function ablauf09GeheimeWerte(env) {
  env.boot({ opts: { secrets: true } });
  // Gegenprobe: der geheime Wert des Mocks wirft wirklich bei Vergleich, Rechnen und Verketten
  const probes = env.ev(`(function()
    local a, b = Mock.secret(), Mock.secret()
    local results = {
      pcall(function() return a == b end),
      pcall(function() return a < b end),
      pcall(function() return a + 1 end),
      pcall(function() return "x" .. a end),
      pcall(function() return tostring(a) end),
    }
    return { results[1], results[2], results[3], results[4], results[5], Mock.secretHits }
  end)()`);
  same("Gegenprobe: Vergleich, Rechnen, Verketten und Text werfen Fehler (5 Treffer)", probes, [false, false, false, false, false, 5]);
  env.exec("Mock.forgetErrors()");

  env.advance(2);
  env.exec("Mock.openBank() Mock.openMail() Mock.addMail{ items = { { id = 4001, count = 2 } } }");
  env.fire("MAIL_INBOX_UPDATE");
  env.exec("Mock.openTradeSkill('Schmiedekunst', { { name = 'Eisenschwert', difficulty = 'orange', reagents = { { id = 6001, count = 2 } } } })");
  for (const ev of ["BAG_UPDATE_DELAYED", "PLAYER_MONEY", "PLAYER_EQUIPMENT_CHANGED", "UPDATE_FACTION", "SKILL_LINES_CHANGED", "PLAYERBANKSLOTS_CHANGED"]) {
    env.fire(ev);
  }
  env.advance(2);
  env.slash("/waymark");
  env.slash("/waymark diagnose");
  env.advance(1);
  const rec = env.rec();
  ok("Datensatz entsteht trotz geheimer Werte", rec && rec.name === "Waldläufer" && rec.bags.length === 8);
  ok("geheimes Geld wird nicht gespeichert", rec.money === undefined);
  same("geheime Stückzahl wird zu 1", rec.bags.find((x) => x.id === 4001).count, 1);
  ok("Ausrüstung kommt über die ID, obwohl der Link geheim ist", rec.equipped["1"].id === 1003 && rec.equipped["1"].link === undefined);
  same("geheime Berufs-Ränge werden zu 0", rec.professions.map((p) => p.rank), [0, 0, 0]);
  ok("geheime Rufwerte werden weggelassen", rec.reputations.every((r) => r.standing === undefined));
  same("Gegenstandsdaten mit geheimem Namen: nil, kein Fehler", env.ev("C.itemDetails(1001)"), null);
  same("geheimer Name löst kein Nachladen aus", env.ev("C.pendingDetails"), false);
  same("Tooltip mit geheimen Texten: leere Liste", env.ev("C.tooltipLines(0, 2)"), []);
  ok("nichts Geheimes im Datenbestand", !JSON.stringify(env.ev("WaymarkDB")).includes("<secret>"));
  ok("Diagnose lief (ohne Kampf)", env.ev("ns.db.diagnose.lines").length > 20);
  env.exec("ns.Treasures.find()");
  env.clean("Ablauf 9");
}

// Ablauf 11: beide Sprachen
function ablauf11Sprachen(env) {
  env.boot({ opts: { locale: "deDE" } });
  same("Automatisch + deDE = Deutsch", env.ev("ns.lang"), "de");
  env.exec("Mock.setLocale('enUS') ns.setLanguage('auto')");
  same("Automatisch + enUS = Englisch", env.ev("ns.lang"), "en");
  env.exec("Mock.setLocale('frFR') ns.setLanguage('auto')");
  same("Automatisch + frFR = Englisch", env.ev("ns.lang"), "en");
  same("unbekannter Schlüssel steht in eckigen Klammern", env.ev("ns.L.gibtEsNicht"), "[gibtEsNicht]");
  const keysDe = env.ev("(function() local t = {} for k in pairs(ns.texts.de) do t[#t+1] = k end table.sort(t) return t end)()");
  const keysEn = env.ev("(function() local t = {} for k in pairs(ns.texts.en) do t[#t+1] = k end table.sort(t) return t end)()");
  same("de und en haben dieselben Schlüssel", keysDe, keysEn);
  for (const lang of ["de", "en"]) {
    env.exec(`ns.setLanguage(${JSON.stringify(lang)})`);
    same(`Sprache ${lang} umgestellt`, env.ev("ns.lang"), lang);
    const bad = env.ev(`(function() local t = {} for k in pairs(ns.texts.${lang}) do if ns.L[k] ~= ns.texts.${lang}[k] or string.find(ns.L[k], "^%[[%w_]+%]$") then t[#t+1] = k end end return t end)()`);
    same(`${lang}: kein Text in eckigen Klammern`, bad, []);
    env.clearChat();
    for (const cmd of ["/waymark", "/waymark hilfe", "/waymark diagnose"]) env.slash(cmd);
    env.exec("Mock.setCombat(true)");
    env.slash("/waymark");
    env.slash("/waymark diagnose");
    env.exec("Mock.setCombat(false)");
    const chat = env.chat();
    ok(`${lang}: Chat enthält Text`, chat.length > 100, chat);
    ok(`${lang}: im Chat kein Platzhalter-Schlüssel in eckigen Klammern`, !/\[[A-Za-z][A-Za-z0-9_]*\]/.test(chat), chat);
    ok(`${lang}: Sprache des Chats stimmt`, lang === "de" ? /Kampf/.test(chat) && /offen/.test(chat) : /combat/.test(chat) && /open/.test(chat), chat);
  }
  // Einstellung in den gespeicherten Daten wirkt beim Start
  env.exec("WaymarkDB.settings.language = 'en'");
  env.exec("ns.setLanguage(ns.db.settings.language)");
  same("Einstellung language = en", env.ev("ns.lang"), "en");
  env.clean("Ablauf 11");
}

// Zusatz: Compat-Funktionen liefern in beiden Fassungen dasselbe Format
function zusatzCompat(env) {
  env.boot();
  const modern = env.variant === "modern";
  same("has: moderne Funktion", env.ev("C.has('C_Container.GetContainerNumSlots')"), modern);
  same("has: alte Funktion", env.ev("C.has('GetContainerNumSlots')"), !modern);
  same("has: erfundener Pfad ohne Fehler", env.ev("C.has('a.b.c.d')"), false);
  same("has: Tabelle ist keine Funktion", env.ev("C.has('C_Container')"), false);
  same("numSlots", [env.ev("C.numSlots(0)"), env.ev("C.numSlots(1)"), env.ev("C.numSlots(3)")], [16, 8, 0]);
  const info = env.ev("C.itemInfo(0, 1)");
  same("itemInfo: Bogen", [info.id, info.count, info.quality, info.bound], [1001, 1, 3, false]);
  ok("itemInfo: Link ist Text mit item:1001", /item:1001/.test(info.link));
  same("itemInfo: leerer Platz", env.ev("C.itemInfo(0, 16)"), null);
  same("itemInfo: gebundener Gegenstand der Bank", (() => {
    env.exec("Mock.world.bankOpen = true");
    const bag = modern ? 6 : -1;
    const v = env.ev(`C.itemInfo(${bag}, 1)`);
    env.exec("Mock.world.bankOpen = false");
    return [v.id, v.bound];
  })(), [4002, true]);
  const quest = env.ev("C.questInfo(0, 3)");
  same("questInfo: Quest-Gegenstand", [quest.isQuestItem, quest.questID, quest.isActive], [true, 777, false]);
  const active = env.ev("C.questInfo(1, 2)");
  same("questInfo: angenommene Quest", [active.isQuestItem, active.questID, active.isActive], [true, 778, true]);
  const plain = env.ev("C.questInfo(0, 1)");
  ok("questInfo: normaler Gegenstand", plain.isQuestItem === false && !plain.questID);
  const details = env.ev("C.itemDetails(1001)");
  same("itemDetails: Felder", [details.id, details.name, details.quality, details.itemLevel, details.minLevel, details.equipLoc, details.sellPrice, details.classID, details.subclassID, details.bindType],
    [1001, "Wolfsjäger-Bogen", 3, 45, 38, "INVTYPE_RANGED", 15000, 2, 2, 2]);
  same("itemDetails: auch über den Link", env.ev("C.itemDetails(Mock.link(1003)).name"), "Lederhelm");
  same("itemDetails: unbekannter Gegenstand = nil", env.ev("C.itemDetails(999999)"), null);
  same("itemDetails: nil-Eingabe = nil", env.ev("C.itemDetails(nil)"), null);
  same("itemStats", env.ev("C.itemStats(Mock.link(1001))"), { ITEM_MOD_AGILITY_SHORT: 14, ITEM_MOD_STAMINA_SHORT: 8 });
  ok("itemIcon", env.ev("C.itemIcon(1001)") !== null);
  same("isAddOnLoaded", [env.ev("C.isAddOnLoaded('Questie')"), (env.exec("Mock.addAddon('Questie')"), env.ev("C.isAddOnLoaded('Questie')"))], [false, true]);
  same("setItemSearch", [env.ev("C.setItemSearch('Bogen')"), env.ev("Mock.itemSearch")], [true, "Bogen"]);
  same("bankBags", env.ev("C.bankBags()"), modern ? [6, 7, 8] : [-1, 5, 6, 7, 8, 9, 10]);
  same("professions", env.ev("C.professions()").map((p) => p.name), ["Schmiedekunst", "Kräuterkunde", "Angeln"]);
  same("reputations", env.ev("C.reputations()"), [
    { name: "Orgrimmar", factionID: 76, standing: 5 },
    { name: "Dunkelmond-Jahrmarkt", factionID: 909, standing: 4 },
  ]);
  const tip = env.ev("C.tooltipLines(0, 2)");
  ok("tooltipLines: Rezept-Text", tip.includes("Rezept: Eisenschwert") && tip.includes("Erfordert Schmiedekunst (50)"), tip);
  ok("tooltipLines: unbekanntes Rezept ohne 'Bereits bekannt'", !tip.includes("Bereits bekannt"), tip);
  const known = env.ev("C.tooltipLines(0, 6)");
  ok("tooltipLines: bekanntes Rezept hat 'Bereits bekannt'", known.includes("Bereits bekannt"), known);
  same("tooltipLines: leerer Platz", env.ev("C.tooltipLines(0, 16)"), []);
  same("idFromLink", [env.ev("C.idFromLink(Mock.link(2001))"), env.ev("C.idFromLink('kein link')"), env.ev("C.idFromLink(nil)")], [2001, null, null]);
  same("globalNumber", [env.ev("C.globalNumber('NUM_BAG_SLOTS', 9)"), env.ev("C.globalNumber('GIBT_ES_NICHT', 9)")], [4, 9]);
  env.clean("Compat");
}

// Zusatz: Berufe über jeden der drei Wege
function zusatzBerufeWege(env) {
  for (const profApi of ["professions", env.variant === "modern" ? "skillinfo" : "skilllines"]) {
    env.boot({ opts: { profApi } });
    const list = env.ev("C.professions()");
    same(`Berufe über ${profApi}`, list.map((p) => [p.name, p.rank, p.maxRank]), [["Schmiedekunst", 120, 150], ["Kräuterkunde", 75, 150], ["Angeln", 30, 75]]);
    env.clean(`Berufe über ${profApi}`);
    env.exec("Mock.setup('" + env.variant + "', {})");
  }
}

// Zusatz: Berufsfenster merkt Rezepte
function zusatzBerufsfenster(env) {
  env.boot();
  env.advance(2);
  env.exec(`Mock.openTradeSkill("Schmiedekunst", {
    { name = "Eisenschwert", difficulty = "orange", reagents = { { id = 6001, count = 2 } } },
    { name = "Bronzehelm", difficulty = "yellow", reagents = { { id = 6001, count = 3 }, { id = 6002, count = 1 } } },
    { name = "Kupferstab", difficulty = "green", reagents = { { id = 6001, count = 1 } } },
    { name = "Alter Dolch", difficulty = "gray", reagents = { { id = 6001, count = 1 } } },
  })`);
  env.advance(1);
  let rec = env.rec();
  const seen = recipeList(rec, "Schmiedekunst");
  ok("Rezepte unter dem Berufsnamen gemerkt", Array.isArray(seen), rec.recipesSeen);
  same("graue Rezepte bleiben draußen", seen.map((r) => [r.name, r.difficulty]), [["Eisenschwert", "orange"], ["Bronzehelm", "yellow"], ["Kupferstab", "green"]]);
  same("Zutaten (Zusatzplätze zählen nicht)", seen[1].reagents, [{ id: 6001, count: 3 }, { id: 6002, count: 1 }]);
  ok("seen.recipes gesetzt", typeof rec.seen.recipes === "number");
  env.exec("Mock.closeTradeSkill()");
  env.fire("TRADE_SKILL_LIST_UPDATE");
  env.fire("TRADE_SKILL_SHOW");
  env.advance(1);
  rec = env.rec();
  same("ein geschlossenes Fenster überschreibt nichts", recipeList(rec, "Schmiedekunst").length, 3);
  env.clean("Berufsfenster");
}

// Zusatz: gespeicherte Daten
function zusatzDaten(env) {
  env.boot({
    login: false,
    before: `WaymarkDB = { schema = 1, settings = { minValue = 5, minimap = { angle = 10 } },
      chars = { ["Alt-X"] = { name = "Alt", level = 12, bags = { { id = 1, count = 1 } } } }, extra = "bleibt" }`,
  });
  env.fire("ADDON_LOADED", "EinAnderesAddon");
  same("fremdes ADDON_LOADED legt nichts an", env.ev("ns.db"), null);
  env.exec("Mock.login()");
  same("vorhandene Einstellung bleibt", env.ev("WaymarkDB.settings.minValue"), 5);
  same("fehlende Einstellung wird ergänzt", [env.ev("WaymarkDB.settings.language"), env.ev("WaymarkDB.settings.minimap.hide")], ["auto", false]);
  same("vorhandene Teil-Einstellung bleibt", env.ev("WaymarkDB.settings.minimap.angle"), 10);
  same("alter Charakter bleibt unberührt", env.ev("WaymarkDB.chars['Alt-X']"), { name: "Alt", level: 12, bags: [{ id: 1, count: 1 }] });
  same("fremde Felder bleiben", env.ev("WaymarkDB.extra"), "bleibt");
  ok("neuer Charakter kommt dazu", env.rec() !== null);
  env.clean("Daten");

  // Daten einer neueren Fassung
  const newer = new Env(env.variant);
  newer.boot({ login: false, before: `WaymarkDB = { schema = 2, marker = "neu" }` });
  newer.exec("Mock.login()");
  same("neueres Schema: WaymarkDB unverändert", newer.ev("WaymarkDB"), { schema: 2, marker: "neu" });
  ok("neueres Schema: ns.db ist eine Kopie im Speicher", newer.ev("ns.db ~= WaymarkDB and ns.dbReadOnly == true"));
  ok("neueres Schema: Hinweis im Chat", /neueren Waymark-Fassung/.test(newer.chat()) || /newer Waymark version/.test(newer.chat()), newer.chat());
  newer.advance(2);
  newer.fire("BAG_UPDATE_DELAYED");
  newer.advance(1);
  same("neueres Schema: auch nach Ereignissen unverändert", newer.ev("WaymarkDB"), { schema: 2, marker: "neu" });
  newer.clean("neueres Schema");
}

// Zusatz: /wm nur anmelden, wenn es frei ist
function zusatzSlash(env) {
  env.boot();
  same("/wm frei: angemeldet", env.ev("SLASH_WAYMARK2"), "/wm");
  const taken = new Env(env.variant);
  taken.boot({ before: `SLASH_ANDERES1 = "/wm"` });
  same("/wm von anderem Addon belegt: nicht angemeldet", taken.ev("SLASH_WAYMARK2"), null);
  same("/waymark bleibt trotzdem", taken.ev("SLASH_WAYMARK1"), "/waymark");
  const hashed = new Env(env.variant);
  hashed.boot({ before: `hash_SlashCmdList = { ["/WM"] = true }` });
  same("/wm in hash_SlashCmdList belegt: nicht angemeldet", hashed.ev("SLASH_WAYMARK2"), null);
  const lower = new Env(env.variant);
  lower.boot({ before: `SLASH_ANDERES1 = "/WM"` });
  same("/WM groß geschrieben zählt als belegt", lower.ev("SLASH_WAYMARK2"), null);
  for (const e of [env, taken, hashed, lower]) e.clean("Slash");
}

// Zusatz: ns.safe, ns.after
function zusatzSafe(env) {
  env.boot();
  env.advance(2);
  env.clearChat();
  same("safe: Erfolg mit Argumenten und Ergebnis", env.ev("{ ns.safe('t1', function(a, b) return a + b end, 2, 3) }"), [true, 5]);
  const fail = env.ev("{ ns.safe('t2', function() error('kaputt') end) }");
  same("safe: Fehler wird abgefangen", fail[0], false);
  ok("safe: Fehlertext nennt die Ursache", /kaputt/.test(fail[1]), fail);
  ok("safe: Fehler im Speicher abgelegt", /kaputt/.test(env.ev("ns.lastErrors.t2.message")));
  ok("safe: Spieler bekommt einen verständlichen Hinweis", /Ein Teil von Waymark funktioniert gerade nicht/.test(env.chat()), env.chat());
  env.exec("ns.safe('t2', function() error('nochmal') end)");
  same("safe: Hinweis nur einmal je Teil", (env.chat().match(/funktioniert gerade nicht/g) || []).length, 1);
  same("safe: Nicht-Funktion ist kein Fehler", env.ev("{ ns.safe('t3', nil) }")[0], false);
  // Diagnose zeigt den Fehler
  env.slash("/waymark diagnose");
  ok("Diagnose zeigt den gemerkten Fehler", env.ev("ns.db.diagnose.lines").some((l) => l.id === "error:t2" && l.status === "missing"));
  // ns.after
  env.exec("Mock.hits = 0 ns.after(0.5, function() Mock.hits = Mock.hits + 1 end) ns.after(1, function() error('im Zeitgeber') end)");
  env.advance(0.4);
  same("after: vor Ablauf nichts", env.ev("Mock.hits"), 0);
  env.advance(0.2);
  same("after: nach 0,5 s genau einmal", env.ev("Mock.hits"), 1);
  env.advance(1);
  ok("after: Fehler im Zeitgeber bleibt innen", env.ev("ns.lastErrors.timer ~= nil") === true && env.ev("#Mock.luaErrors") === 0);
  env.exec("Mock.forgetErrors()");
  env.clean("safe und after");
}

// Statisch: .toc, Dateien, Lizenz
function zusatzStatisch() {
  context = { variant: "statisch", flow: "zusatzStatisch" };
  same("toc: Interface", tocHeaders["Interface"], "16001");
  same("toc: Titel", tocHeaders["Title"], "Waymark");
  ok("toc: Notes und Notes-deDE", tstring(tocHeaders["Notes"]) && tstring(tocHeaders["Notes-deDE"]));
  same("toc: Autor", tocHeaders["Author"], "BeZi-Film");
  same("toc: Lizenz", tocHeaders["X-License"], "All Rights Reserved");
  same("toc: SavedVariables", tocHeaders["SavedVariables"], "WaymarkDB");
  same("toc: OptionalDeps", tocHeaders["OptionalDeps"], "RXPGuides, Questie, Auctionator");
  const expected = ["Locale.lua", "Compat.lua", "Core.lua", "Diagnose.lua", "Snapshot.lua", "Treasures/Engine.lua",
    "Treasures/GearUpgrade.lua", "Treasures/QuestStarter.lua", "Treasures/Recipes.lua", "Treasures/Materials.lua",
    "Treasures/Valuables.lua", "Hub.lua"];
  same("toc: Dateien in der vorgesehenen Reihenfolge", tocFiles, expected);
  ok("toc: jede Datei existiert", tocFiles.every((f) => fs.existsSync(path.join(addonDir, f))));
  const onDisk = [];
  const walk = (dir) => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) walk(full);
      else if (entry.name.endsWith(".lua")) onDisk.push(path.relative(addonDir, full).replace(/\\/g, "/"));
    }
  };
  walk(addonDir);
  same("jede .lua-Datei steht in der .toc", onDisk.sort(), [...tocFiles].sort());
  ok("jede Lua-Datei beginnt mit 'local ADDON, ns = ...'",
    tocFiles.every((f) => fs.readFileSync(path.join(addonDir, f), "utf8").startsWith("local ADDON, ns = ...")));
  ok("LICENSE.txt im Addon ist eine Kopie der Datei im Stamm",
    fs.readFileSync(path.join(addonDir, "LICENSE.txt"), "utf8") === fs.readFileSync(path.join(root, "LICENSE.txt"), "utf8"));
  ok("keine fremden Bibliotheken im Addon-Ordner", !fs.existsSync(path.join(addonDir, "libs")) && !fs.existsSync(path.join(addonDir, "Libs")));
  const core = fs.readFileSync(path.join(addonDir, "Core.lua"), "utf8");
  const coreVersion = /ns\.version\s*=\s*"([^"]+)"/.exec(core)?.[1];
  same("ns.version passt zur .toc", coreVersion, tocHeaders["Version"]);
}


// ---------------------------------------------------------------------------
// Teil B: Schätze und Fenster
// ---------------------------------------------------------------------------

const HUNTER_KEY = KEY;
const ALCHEMIST_KEY = "Alchemist-Testrealm";

// Bereitet den Bestand für die Regeln vor: erst ein zweiter Charakter (Krieger mit Alchemie, wird gemerkt),
// dann wieder der Jäger mit zusätzlichen Gegenständen (Funde und Nicht-Funde je Regel).
function prepareTreasures(env) {
  env.exec(`
    Mock.newCharacter{ name = "Alchemist", class = "WARRIOR", level = 40 }
    Mock.world.skills = { { name = "Berufe", header = true }, { name = "Alchemie", rank = 100, max = 150 } }
    Mock.world.equipped[5] = 1021
    Mock.world.equipped[1] = 1030
    Mock.fire("PLAYER_ENTERING_WORLD", false, false)
  `);
  env.advance(2);
  env.exec(`
    Mock.switchToHunter()
    local d = Mock.defineItem
    local AGI, STA, INT = "ITEM_MOD_AGILITY_SHORT", "ITEM_MOD_STAMINA_SHORT", "ITEM_MOD_INTELLECT_SHORT"
    -- Ausrüstung: Nicht-Funde und ein Fund für den Krieger
    d(1010, { name = "Schäbiger Helm", quality = 2, ilvl = 10, minLevel = 5, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 2, stats = { [AGI] = 3 } })
    d(1011, { name = "Zauberstab der Novizin", quality = 2, ilvl = 40, minLevel = 10, equipLoc = "INVTYPE_RANGEDRIGHT", classID = 2, subclassID = 19, stats = { [INT] = 9 } })
    d(1012, { name = "Lederbrust des Titanen", quality = 4, ilvl = 80, minLevel = 70, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 2, stats = { [AGI] = 40 } })
    d(1013, { name = "Fast gleicher Helm", quality = 2, ilvl = 31, minLevel = 25, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 2, stats = { [AGI] = 7, [STA] = 6, [INT] = 2 } })
    d(1020, { name = "Plattenpanzer der Garde", quality = 3, ilvl = 35, minLevel = 30, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 4, sellPrice = 30000, bindType = 2 })
    d(1021, { name = "Stoffhemd", ilvl = 10, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 1 })
    d(1022, { name = "Seelengebundene Plattenhose", quality = 3, ilvl = 45, minLevel = 30, equipLoc = "INVTYPE_LEGS", classID = 4, subclassID = 4, sellPrice = 60000 })
    d(1030, { name = "Eisenhelm", quality = 2, ilvl = 40, minLevel = 30, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 4 })
    -- Rezepte, Quests, Wertvolles
    d(2003, { name = "Rezept: Meisterhelm", type = "Rezept", subType = "Schmiedekunst", classID = 9, subclassID = 4, tooltip = { "Erfordert Schmiedekunst (200)" } })
    d(2004, { name = "Rezept: Heiltrank", type = "Rezept", subType = "Alchemie", classID = 9, subclassID = 1, tooltip = { "Erfordert Alchemie (50)" } })
    d(2005, { name = "Rezept: Seelentrank", type = "Rezept", subType = "Alchemie", classID = 9, subclassID = 1, tooltip = { "Erfordert Alchemie (50)" } })
    d(3003, { name = "Wertvolle Questrolle", classID = 12, questItem = true, sellPrice = 99999 })
    d(3004, { name = "Alter Auftrag", startsQuest = 779 })
    Mock.questTitles[777] = "Der Brief des Boten"
    Mock.completedQuests[779] = true
    Mock.put(1, 3, 1010, 1)
    Mock.put(1, 4, 1011, 1)
    Mock.put(1, 5, 1012, 1)
    Mock.put(1, 6, 1013, 1)
    Mock.put(1, 7, 1020, 1)
    Mock.put(1, 8, 1022, 1, { bound = true })
    Mock.put(1, 9, 3004, 1)
    Mock.put(0, 7, 2003, 1)
    Mock.put(0, 8, 2004, 1)
    Mock.put(0, 9, 2005, 1, { bound = true })
    Mock.put(0, 10, 3003, 1)
    Mock.put(0, 12, 6002, 4)
    Mock.fire("PLAYER_ENTERING_WORLD", false, false)
  `);
  env.advance(2);
}

const TRADE_RECIPES = `{
  { name = "Eisenschwert", difficulty = "orange", reagents = { { id = 6001, count = 2 } } },
  { name = "Bronzehelm", difficulty = "yellow", reagents = { { id = 6001, count = 3 }, { id = 6002, count = 1 } } },
  { name = "Kupferstab", difficulty = "green", reagents = { { id = 6001, count = 1 } } },
  { name = "Mithrilschwert", difficulty = "orange", reagents = { { id = 6001, count = 2 }, { id = 6003, count = 1 } } },
  { name = "Alter Dolch", difficulty = "gray", reagents = { { id = 6001, count = 1 } } },
}`;

function findAll(env) {
  const [finds, states] = env.ev("{ ns.Treasures.find() }");
  return { finds, states };
}

const byRule = (finds, rule) => finds.filter((f) => f.rule === rule);
const titles = (finds) => finds.map((f) => f.title).sort();

// Ablauf 3: jede Regel findet einen Fund und meldet einen Nicht-Fund nicht
function ablauf03Regeln(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  let { finds, states } = findAll(env);
  const stateOf = (id) => states.find((s) => s.id === id);
  same("Regeln in der Reihenfolge ihrer order", states.map((s) => s.id), ["questStarter", "gearUpgrade", "recipes", "materials", "valuables"]);

  // 1. Quest-Starter
  const quest = byRule(finds, "questStarter");
  same("Quest-Starter: nur der noch nicht angenommene (angenommene und abgeschlossene nicht)", titles(quest), ["Verschmutzter Brief"]);
  same("Quest-Starter: Wert 90, Quest-Name im Grund (nur wo das Spiel ihn liefert)", [quest[0].score, /Der Brief des Boten/.test(quest[0].reason)], [90, env.variant === "modern"]);
  ok("Quest-Starter: ohne Quest-Namen steht ein allgemeiner Satz da", env.variant === "modern" || /Startet eine Quest/.test(quest[0].reason), quest[0].reason);
  same("Quest-Starter: Ort Rucksack Platz 3, Zeigen möglich", [quest[0].where.container, quest[0].where.bag, quest[0].where.slot, quest[0].canShow], ["bags", 0, 3, true]);

  // 2. Bessere Ausrüstung
  const gear = byRule(finds, "gearUpgrade");
  same("Ausrüstung: Bogen für mich, Platte für den Krieger", titles(gear), ["Plattenpanzer der Garde", "Wolfsjäger-Bogen"]);
  const bow = gear.find((f) => f.title === "Wolfsjäger-Bogen");
  ok("Ausrüstung: Bogen ist ein Fund für mich (Wert 60 bis 85) mit ehrlicher Bewertungsart",
    bow.score >= 60 && bow.score <= 85 && /Einfache Bewertung für Jäger/.test(bow.reason), bow);
  const plate = gear.find((f) => f.title === "Plattenpanzer der Garde");
  ok("Ausrüstung: Platte ist ein Fund für den anderen Charakter (Wert 50 bis 70), nennt Namen und grobe Schätzung",
    plate.score >= 50 && plate.score <= 70 && /Alchemist/.test(plate.reason) && /Grobe Schätzung/.test(plate.reason), plate);
  ok("Ausrüstung: schlechtere, nicht tragbare, zu hohe und knapp bessere Stücke fehlen",
    !gear.some((f) => ["Schäbiger Helm", "Zauberstab der Novizin", "Lederbrust des Titanen", "Fast gleicher Helm"].includes(f.title)), titles(gear));
  ok("Ausrüstung: gebundene Hose wird keinem vorgeschlagen", !gear.some((f) => f.title === "Seelengebundene Plattenhose"));

  // 3. Rezepte
  const recipes = byRule(finds, "recipes");
  same("Rezepte: lernbar, noch nicht lernbar und für den anderen Charakter", titles(recipes), ["Rezept: Eisenschwert", "Rezept: Heiltrank", "Rezept: Meisterhelm"]);
  same("Rezepte: bekanntes (Bronzedolch) und gebundenes fehlen", recipes.some((f) => ["Rezept: Bronzedolch", "Rezept: Seelentrank"].includes(f.title)), false);
  same("Rezepte: Werte 65 / 35 / 50", ["Rezept: Eisenschwert", "Rezept: Meisterhelm", "Rezept: Heiltrank"].map((t) => recipes.find((f) => f.title === t).score), [65, 35, 50]);
  ok("Rezepte: 'noch nicht lernbar, aufheben' nennt die geforderte Fertigkeit", /Noch nicht lernbar, aufheben.*200/.test(recipes.find((f) => f.title === "Rezept: Meisterhelm").reason));
  ok("Rezepte: Hinweis für den anderen Charakter ist ehrlich", /weiß Waymark nicht/.test(recipes.find((f) => f.title === "Rezept: Heiltrank").reason));

  // 4. Material: erst ohne gemerkte Rezepte
  same("Material ohne gemerkte Rezepte: nicht verfügbar mit Hinweis", [stateOf("materials").state, stateOf("materials").reasonKey], ["unavailable", "reasonMatNeedWindow"]);
  same("Material ohne gemerkte Rezepte: keine Funde", byRule(finds, "materials").length, 0);
  env.exec(`Mock.openTradeSkill("Schmiedekunst", ${TRADE_RECIPES})`);
  env.advance(1);
  ({ finds, states } = findAll(env));
  const mats = byRule(finds, "materials");
  same("Material: orange und gelb herstellbar, grün, grau und fehlende Zutat nicht", mats.map((f) => [f.title, f.score]), [["Eisenschwert", 55], ["Bronzehelm", 45]]);
  ok("Material: Satz nennt Anzahl", /6-mal/.test(mats[0].reason) && /4-mal/.test(mats[1].reason), mats.map((f) => f.reason));
  ok("Material: nichts in der Bank, also kein Bank-Hinweis", !/Bank/.test(mats[0].reason));
  same("Material: Zustand ok", states.find((s) => s.id === "materials").state, "ok");

  // Bank öffnen: Zutaten aus der Bank zählen mit, der Satz sagt es
  env.exec("Mock.openBank()");
  env.advance(1);
  env.exec("Mock.closeBank()");
  ({ finds } = findAll(env));
  const mats2 = byRule(finds, "materials");
  const sword = mats2.find((f) => f.title === "Eisenschwert");
  ok("Material: mit Bank 16-mal und '20 davon liegen in der Bank'", /16-mal/.test(sword.reason) && /20 davon liegen in der Bank/.test(sword.reason), sword.reason);

  // 5. Wertvolles
  const val = byRule(finds, "valuables");
  const valTitles = titles(val);
  ok("Wertvolles: Seidenballen und das Plunder-Bündel", valTitles.includes("Seidenballen") && valTitles.some((t) => /^Plunder verkaufen: zusammen 60 K$/.test(t)), valTitles);
  ok("Wertvolles: Eisenerz unter dem Mindestwert fehlt", !valTitles.includes("Eisenerz"));
  ok("Wertvolles: Quest-Brief und Quest-Rolle fehlen", !valTitles.includes("Verschmutzter Brief") && !valTitles.includes("Wertvolle Questrolle"));
  ok("Wertvolles: als Verbesserung gemeldete Stücke fehlen (Bogen, Platte)", !valTitles.includes("Wolfsjäger-Bogen") && !valTitles.includes("Plattenpanzer der Garde"));
  ok("Wertvolles: gebundene Hose fehlt", !valTitles.includes("Seelengebundene Plattenhose"));
  const silk = val.find((f) => f.title === "Seidenballen");
  same("Wertvolles: Seidenballen Wert 60 (gedeckelt), Händlerpreis, 5 Stück", [silk.score, /Händlerpreis/.test(silk.reason), /5 Stück/.test(silk.reason), /25 G/.test(silk.reason)], [60, true, true, true]);
  same("Wertvolles: Plunder-Bündel Wert 25", val.find((f) => /Plunder/.test(f.title)).score, 25);
  same("Wertvolles: ohne Auctionator Hinweis im Zustand", states.find((s) => s.id === "valuables").reasonKey, "hintNoAuctionator");

  // Sortierung
  const scores = finds.map((f) => f.score);
  same("Sortierung: Wert absteigend", scores, [...scores].sort((a, b) => b - a));
  same("Sortierung: Quest-Starter zuerst", finds[0].rule, "questStarter");

  // Mindestwert
  env.exec("ns.db.settings.minValue = 1000 ns.Treasures.invalidate()");
  ({ finds } = findAll(env));
  ok("Wertvolles: bei niedrigem Mindestwert erscheint auch das Eisenerz", titles(byRule(finds, "valuables")).includes("Eisenerz"));
  env.clean("Ablauf 3");
}

// Ablauf 4: zweiter Charakter, Funde über Charaktere hinweg
function ablauf04ZweiterCharakter(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  const chars = env.ev("(function() local t = {} for k in pairs(ns.db.chars) do t[#t+1] = k end table.sort(t) return t end)()");
  same("zwei Charaktere sind gemerkt", chars, [ALCHEMIST_KEY, HUNTER_KEY].sort());
  const alch = env.rec(ALCHEMIST_KEY);
  same("zweiter Charakter: Klasse, Stufe, Beruf, Ausrüstung", [alch.class, alch.level, alch.professions[0].name, alch.equipped["5"].id], ["WARRIOR", 40, "Alchemie", 1021]);
  const { finds } = findAll(env);
  const heal = finds.find((f) => f.title === "Rezept: Heiltrank");
  ok("Rezept für den anderen Charakter mit passendem Beruf", heal && /Alchemist hat den Beruf Alchemie/.test(heal.reason), heal);
  same("Rezept: Fundort ist der aktuelle Charakter", heal.where.char, HUNTER_KEY);
  const plate = finds.find((f) => f.title === "Plattenpanzer der Garde");
  ok("Ausrüstung für den anderen Charakter", plate && /Schick das an Alchemist/.test(plate.reason), plate);
  same("gebundenes Rezept und gebundene Hose werden nicht vorgeschlagen", finds.some((f) => ["Rezept: Seelentrank", "Seelengebundene Plattenhose"].includes(f.title)), false);
  // der Fund taucht nur einmal auf und gehört nicht zugleich in "Wertvolles"
  same("Platte erscheint genau einmal", finds.filter((f) => f.title === "Plattenpanzer der Garde").length, 1);
  // Ort des Fundes in Alltagssprache; Zeigen nur für den aktuellen Charakter
  same("Ort: Tasche 1, Platz 7", env.ev("ns.Hub.whereText(ns.Treasures.find()[1] and { char = ns.charKey(), container = 'bags', bag = 1, slot = 7 })"), "Tasche 1, Platz 7");
  same("Ort bei anderem Charakter mit Namen", env.ev(`ns.Hub.whereText({ char = "${ALCHEMIST_KEY}", container = "mail" })`), "Alchemist: Post");
  same("Ort Bank und Rucksack", [env.ev("ns.Hub.whereText({ char = ns.charKey(), container = 'bank', bag = -1, slot = 3 })"), env.ev("ns.Hub.whereText({ char = ns.charKey(), container = 'bags', bag = 0, slot = 5 })")], ["Bank", "Rucksack, Platz 5"]);
  // Der Krieger wird zum aktuellen Charakter: nichts für den Jäger vorschlagen, was dieser nicht tragen kann
  env.exec(`Mock.newCharacter{ name = "Alchemist", class = "WARRIOR", level = 40 }
    Mock.world.skills = { { name = "Berufe", header = true }, { name = "Alchemie", rank = 100, max = 150 } }
    Mock.world.equipped[5] = 1021 Mock.world.equipped[1] = 1030
    Mock.put(0, 1, 1020, 1)
    Mock.fire("PLAYER_ENTERING_WORLD", false, false)`);
  env.advance(2);
  const asWarrior = findAll(env).finds;
  ok("als Krieger: die Platte ist jetzt ein Fund für mich selbst", asWarrior.some((f) => f.title === "Plattenpanzer der Garde" && /Besser als das, was du am Platz/.test(f.reason) && /Grobe Schätzung/.test(f.reason)), asWarrior.map((f) => f.title + ": " + f.reason));
  env.clean("Ablauf 4");
}

// Ablauf 5: Ausblenden und wieder zeigen
function ablauf05Ausblenden(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  const first = findAll(env).finds;
  const quest = first.find((f) => f.rule === "questStarter");
  same("Ausgeblendete zu Beginn: 0", env.ev("ns.Treasures.ignoredCount()"), 0);
  env.exec("local f = ns.Treasures.find() ns.Treasures.ignore(f[1])");
  same("Ausblenden: Schlüssel regelId:itemID gespeichert", env.ev("ns.db.ignored['questStarter:3001']"), true);
  ok("Ausblenden: der Fund ist weg", !findAll(env).finds.some((f) => f.title === quest.title));
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(1);
  ok("Ausblenden: bleibt weg nach invalidate (Bestand ändert sich)", !findAll(env).finds.some((f) => f.title === quest.title));
  same("Zustand der Regel: leer", findAll(env).states.find((s) => s.id === "questStarter").state, "empty");
  same("Ausgeblendete: 1", env.ev("ns.Treasures.ignoredCount()"), 1);
  // das Plunder-Bündel hat einen eigenen Schlüssel
  env.exec("local all = ns.Treasures.find() for _, f in ipairs(all) do if f.key == 'junk' then ns.Treasures.ignore(f) end end");
  same("Plunder-Bündel ausgeblendet über eigenen Schlüssel", env.ev("ns.db.ignored['valuables:junk']"), true);
  env.exec("ns.Treasures.unignoreAll()");
  same("Wieder zeigen: nichts mehr ausgeblendet", env.ev("ns.Treasures.ignoredCount()"), 0);
  ok("Wieder zeigen: der Fund ist zurück", findAll(env).finds.some((f) => f.title === quest.title));
  ok("Wieder zeigen: auch das Plunder-Bündel", findAll(env).finds.some((f) => /Plunder/.test(f.title)));
  env.clean("Ablauf 5");
}

// Ablauf 7 (Rest): Auctionator, Fehler beim Preis, Berufsfenster
function ablauf07PreiseUndRezepte(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  const silk = (finds) => finds.find((f) => f.title === "Seidenballen");
  let { finds, states } = findAll(env);
  ok("ohne Auctionator: Händlerpreis", /Händlerpreis/.test(silk(finds).reason) && /25 G/.test(silk(finds).reason), silk(finds).reason);
  same("ohne Auctionator: Hinweis, dass Auctionator Auktionspreise ergänzen würde", states.find((s) => s.id === "valuables").reasonKey, "hintNoAuctionator");
  env.exec("Mock.enableAuctionator({ [4001] = 20000 }) ns.Treasures.invalidate()");
  ({ finds, states } = findAll(env));
  ok("mit Auctionator: Auktionspreis (5 × 2 G = 10 G)", /Auktionspreis/.test(silk(finds).reason) && /10 G/.test(silk(finds).reason), silk(finds).reason);
  same("mit Auctionator: kein Hinweis mehr", states.find((s) => s.id === "valuables").reasonKey ?? null, null);
  env.exec("Mock.enableAuctionator({}, true) ns.Treasures.invalidate()");
  ({ finds, states } = findAll(env));
  ok("Auctionator wirft Fehler: Händlerpreis", /Händlerpreis/.test(silk(finds).reason), silk(finds).reason);
  same("Auctionator wirft Fehler: eigener Hinweis", states.find((s) => s.id === "valuables").reasonKey, "hintAuctionatorFailed");
  env.exec("Mock.enableAuctionator({}) ns.Treasures.invalidate()");
  ({ finds } = findAll(env));
  ok("Auctionator ohne Preis für den Gegenstand: Händlerpreis", /Händlerpreis/.test(silk(finds).reason));
  same("ohne gemerkte Rezepte: Material nicht verfügbar", findAll(env).states.find((s) => s.id === "materials").state, "unavailable");
  env.clean("Ablauf 7, Preise");
}

// Ablauf 7 (Rest): Regel wirft Fehler, andere laufen weiter; Gegenstand noch nicht geladen
function ablauf07RegelFehler(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`ns.Treasures.register({ id = "kaputt", order = 5, titleKey = "ruleGearTitle", explainKey = "ruleGearExplain", run = function() error("Regel kaputt") end })`);
  const { finds, states } = findAll(env);
  const broken = states.find((s) => s.id === "kaputt");
  same("kaputte Regel: Zustand nicht verfügbar mit allgemeinem Grund", [broken.state, broken.reasonKey], ["unavailable", "reasonRuleFailed"]);
  ok("kaputte Regel: die anderen laufen weiter", finds.some((f) => f.rule === "questStarter") && finds.some((f) => f.rule === "valuables") && states.filter((s) => s.state !== "unavailable").length >= 4);
  ok("kaputte Regel: Fehler gemerkt, kein Fehler nach außen", env.ev("ns.lastErrors['rule:kaputt'] ~= nil") === true && env.ev("#Mock.luaErrors") === 0);
  env.exec("Mock.forgetErrors() ns.Treasures.rules.kaputt = nil ns.Treasures.order = { 'questStarter', 'gearUpgrade', 'recipes', 'materials', 'valuables' } ns.Treasures.invalidate()");

  // Gegenstände noch nicht geladen: kein Fund, kein Fehler, nach Nachlieferung da
  env.exec("for _, id in ipairs({ 3001, 1001, 4001 }) do Mock.setItemMissing(id, true) end ns.Treasures.invalidate()");
  const early = findAll(env);
  ok("Gegenstände nicht geladen: weder Quest-Starter noch Bogen noch Seidenballen", !early.finds.some((f) => ["Verschmutzter Brief", "Wolfsjäger-Bogen", "Seidenballen"].includes(f.title)), titles(early.finds));
  same("Gegenstände nicht geladen: Aufrufer hat es vorgemerkt", env.ev("C.pendingDetails"), true);
  const base = env.invalidations();
  env.exec("Mock.deliverItem(3001) Mock.deliverItem(1001) Mock.deliverItem(4001)");
  env.advance(1.5);
  same("Nachlieferung stößt genau eine neue Auswertung an", env.invalidations(), base + 1);
  const late = findAll(env).finds;
  ok("nach der Nachlieferung sind alle drei da", ["Verschmutzter Brief", "Wolfsjäger-Bogen", "Seidenballen"].every((t) => late.some((f) => f.title === t)), titles(late));
  env.clean("Ablauf 7, Fehler");
}

// Im Kampf wertet die Engine nichts neu aus
function zusatzEngineKampf(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  const before = findAll(env).finds.length;
  env.exec("ns.Treasures.invalidate()");
  const reads = env.reads();
  env.exec("Mock.setCombat(true)");
  const inCombat = findAll(env);
  same("im Kampf: leere Liste und kein Lesezugriff", [inCombat.finds.length, env.reads()], [0, reads]);
  env.exec("Mock.setCombat(false)");
  same("nach dem Kampf: wieder alle Funde", findAll(env).finds.length, before);
  same("ohne Änderung kommt das Ergebnis aus dem Zwischenspeicher", (() => { const r = env.reads(); findAll(env); return env.reads() - r; })(), 0);
  env.clean("Engine im Kampf");
}

// Geldbeträge und Altersangaben
function zusatzTexte(env) {
  env.boot();
  same("Geld de", [env.ev("ns.formatMoney(123456)"), env.ev("ns.formatMoney(10000)"), env.ev("ns.formatMoney(5)"), env.ev("ns.formatMoney(0)"), env.ev("ns.formatMoney(10005)")],
    ["12 G 34 S 56 K", "1 G", "5 K", "0 K", "1 G 0 S 5 K"]);
  env.exec("ns.setLanguage('en')");
  same("Geld en", [env.ev("ns.formatMoney(123456)"), env.ev("ns.formatMoney(100)")], ["12g 34s 56c", "1s"]);
  for (const [lang, expected] of [
    ["de", ["gerade eben", "vor 1 Minute", "vor 5 Minuten", "vor 1 Stunde", "vor 3 Stunden", "vor 1 Tag", "vor 3 Tagen", "noch nie geöffnet", "noch nie erfasst"]],
    ["en", ["just now", "1 minute ago", "5 minutes ago", "1 hour ago", "3 hours ago", "1 day ago", "3 days ago", "never opened", "never recorded"]],
  ]) {
    env.exec(`ns.setLanguage('${lang}')`);
    const now = env.ev("time()");
    const age = (seconds) => env.ev(`ns.Hub.ageText(time() - ${seconds}, 'ageNeverOpened')`);
    same(`Alter ${lang}`, [age(5), age(60), age(300), age(3600), age(3 * 3600), age(86400), age(3 * 86400)], expected.slice(0, 7));
    same(`Alter ${lang}: noch nie`, [env.ev("ns.Hub.ageText(nil, 'ageNeverOpened')"), env.ev("ns.Hub.ageText(nil, 'ageNeverSeen')")], expected.slice(7));
    ok("Zeit ist eine Zahl", typeof now === "number");
  }
  env.clean("Texte");
}

// Ablauf 10: Fenster
function ablauf10Fenster(env) {
  const nothing = env.variant === "nothing";
  env.boot();
  env.advance(2);
  if (!nothing) prepareTreasures(env);
  else env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')"); // ohne GetLocale wäre es Englisch
  same("das Fenster baut sich erst beim ersten Öffnen auf", [env.ev("ns.Hub.ui.frame == nil"), env.ev("WaymarkHubFrame == nil")], [true, true]);
  env.slash("/waymark");
  same("/waymark öffnet das Fenster", [env.ev("ns.Hub.ui.frame:IsShown()"), env.ev("WaymarkHubFrame == ns.Hub.ui.frame")], [true, true]);
  same("Vorlage des Spiels bzw. schlichtes Ersatzfenster", env.ev("ns.Hub.ui.template"), nothing ? null : "BasicFrameTemplateWithInset");
  ok("Esc schließt: Fenster steht in UISpecialFrames", env.ev("(function() for _, n in ipairs(UISpecialFrames) do if n == 'WaymarkHubFrame' then return true end end return false end)()") === true);
  same("Zeilen-Pool hat 5 Zeilen", env.ev("#ns.Hub.ui.rows"), 5);
  if (nothing) ok("Ersatzfenster hat eine eigene Schließen-Schaltfläche", env.ev("ns.Hub.ui.close ~= nil") === true);
  ok("Reiter Schätze: Hinweis-Satz oben", /Dinge, die du schon besitzt|things you already own/.test(env.ev("ns.Hub.ui.intro:GetText()")));

  // echte Funde (außer in "nothing", dort gibt es keinen Bestand)
  if (!nothing) {
    same("echte Funde: erste Zeile ist der Quest-Starter", env.ev("ns.Hub.ui.rows[1].title:GetText()"), "Verschmutzter Brief");
    same("echte Funde: Ort steht in der Zeile", env.ev("ns.Hub.ui.rows[1].where:GetText()"), "Rucksack, Platz 3");
    same("Zeigen-Schaltfläche nur bei Funden in den Taschen", env.ev("ns.Hub.ui.rows[1].show:IsShown()"), true);
    ok("Hinweisbereich nennt den Auctionator-Tipp", /Auctionator/.test(env.ev("ns.Hub.ui.hints:GetText()")), env.ev("ns.Hub.ui.hints:GetText()"));
    ok("Hinweisbereich nennt den nächsten Schritt fürs Berufsfenster", /Berufsfenster/.test(env.ev("ns.Hub.ui.hints:GetText()")));
    env.exec("local row = ns.Hub.ui.rows[1] row.hide._scripts.OnEnter(row.hide) row.show._scripts.OnEnter(row.show) row._scripts.OnEnter(row) row._scripts.OnLeave(row)");
    // Ausblenden per Klick
    env.exec("local row = ns.Hub.ui.rows[1] row.hide._scripts.OnClick(row.hide)");
    env.advance(1);
    same("Ausblenden per Klick: Fund weg und gemerkt", [env.ev("ns.Hub.ui.rows[1].title:GetText() ~= 'Verschmutzter Brief'"), env.ev("ns.Treasures.ignoredCount()")], [true, 1]);
    env.advance(1);
  }

  // Liste mit 0, 1 und 250 Funden (die Engine wird dafür durch eine Vorgabe ersetzt)
  env.exec(`
    Mock.realFind = ns.Treasures.find
    local function make(n)
      local finds = {}
      for i = 1, n do
        finds[i] = ns.Treasures.newFind("valuables", 1000 + i, nil, { char = ns.charKey(), container = "bags", bag = 0, slot = i % 16 + 1 },
          { title = "Fund " .. i, reason = "Grund " .. i, score = 300 - i, canShow = i % 2 == 1 })
      end
      return finds
    end
    Mock.make = make
    ns.Treasures.find = function() return Mock.currentFinds or {}, Mock.currentStates or {} end
    Mock.currentFinds = make(0)
  `);
  env.exec("ns.db.chars[ns.charKey()].seen = ns.db.chars[ns.charKey()].seen or {} ns.db.chars[ns.charKey()].seen.bank = nil ns.Hub.refresh()");
  same("0 Funde: alle Zeilen leer, Satz nennt Bank und Briefkasten", [env.ev("ns.Hub.ui.rows[1]:IsShown()"), /Bank und deinen Briefkasten/.test(env.ev("ns.Hub.ui.empty:GetText()"))], [false, true]);
  env.exec("local seen = ns.db.chars[ns.charKey()].seen seen.bank = 1 seen.mail = 1 ns.Hub.refresh()");
  same("0 Funde, Bank und Post bekannt: 'Nichts gefunden'", env.ev("ns.Hub.ui.empty:GetText()"), "Nichts gefunden. Dein Besitz ist gut genutzt.");
  env.exec("Mock.currentFinds = Mock.make(1) ns.Hub.refresh()");
  same("1 Fund: genau eine Zeile", [env.ev("ns.Hub.ui.rows[1]:IsShown()"), env.ev("ns.Hub.ui.rows[2]:IsShown()"), env.ev("ns.Hub.ui.rows[1].title:GetText()"), env.ev("ns.Hub.ui.empty:IsShown()")], [true, false, "Fund 1", false]);
  const framesBefore = env.ev("#Mock.frames");
  env.exec("Mock.currentFinds = Mock.make(250) ns.Hub.refresh()");
  same("250 Funde: 5 sichtbare Zeilen", env.ev("(function() local n = 0 for i = 1, 5 do if ns.Hub.ui.rows[i]:IsShown() then n = n + 1 end end return n end)()"), 5);
  same("250 Funde: keine neuen Frames für die Liste", env.ev("#Mock.frames"), framesBefore);
  env.exec("ns.Hub.scrollTo(1000)");
  same("ans Ende scrollen: letzte Zeile sagt '… und 50 weitere'", env.ev("ns.Hub.ui.rows[5].title:GetText()"), "… und 50 weitere");
  same("Deckel: Zeilen-Pool bleibt bei 5", env.ev("#ns.Hub.ui.rows"), 5);
  env.exec("local f = ns.Hub.ui.frame f._scripts.OnMouseWheel(f, 1) f._scripts.OnMouseWheel(f, 1)");
  same("Mausrad scrollt zeilenweise", env.ev("ns.Hub.ui.rows[1].title:GetText()"), "Fund 195");
  env.exec("ns.Hub.scrollTo(0)");
  same("zurück an den Anfang", env.ev("ns.Hub.ui.rows[1].title:GetText()"), "Fund 1");

  // Zeigen, Ausblenden einer Zeile
  env.exec("Mock.currentFinds = Mock.make(3) ns.Hub.refresh()");
  if (!nothing) {
    env.exec("local row = ns.Hub.ui.rows[1] row.show._scripts.OnClick(row.show)");
    same("Zeigen: Taschen-Suche gesetzt, Taschen geöffnet", [env.ev("Mock.itemSearch"), env.ev("(Mock.bagsOpened or 0) >= 1")], ["Fund 1", true]);
    env.exec("local row = ns.Hub.ui.rows[1] row.show._scripts.OnClick(row.show)");
    same("Zeigen noch einmal: Suche geleert", env.ev("Mock.itemSearch"), "");
    env.exec("local row = ns.Hub.ui.rows[1] row.show._scripts.OnClick(row.show)");
    env.exec("ns.Hub.ui.frame:Hide()");
    same("Fenster schließen leert die Suche", env.ev("Mock.itemSearch"), "");
    env.exec("ns.Hub.show()");
  }
  same("Zeigen-Schaltfläche fehlt bei Fund in der Bank/Post (canShow aus)", env.ev("ns.Hub.ui.rows[2].show:IsShown()"), false);

  // Reiter Bestand, Charakter vergessen
  env.exec(`ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", realm = "Testrealm", class = "WARRIOR", level = 20, money = 5, seen = { bags = time() - 7200 } }`);
  env.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  ok("Reiter Bestand: Hinweis-Satz oben", /was Waymark über deine Charaktere weiß/.test(env.ev("ns.Hub.ui.intro:GetText()")));
  const myName = nothing ? "Waldläufer" : "Waldläufer";
  ok("Bestand: aktueller Charakter zuerst mit Stufe, Klasse und Gold", new RegExp(`^${myName} – Stufe \\d+ (Jäger|\\?) – .*\\(aktuell\\)$`).test(env.ev("ns.Hub.ui.rows[1].title:GetText()")) || /aktuell/.test(env.ev("ns.Hub.ui.rows[1].title:GetText()")), env.ev("ns.Hub.ui.rows[1].title:GetText()"));
  same("Bestand: aktueller Charakter hat keine Vergessen-Schaltfläche", env.ev("ns.Hub.ui.rows[1].hide:IsShown()"), false);
  const secondRow = nothing ? 2 : 3; // Reihenfolge: aktueller, dann alphabetisch (Alchemist, Zweit)
  same("Bestand: 'Zweit' mit Alter der Daten", [/Zweit – Stufe 20 (Krieger|WARRIOR) – 5 K/.test(env.ev(`ns.Hub.ui.rows[${secondRow}].title:GetText()`)), /Taschen: vor 2 Stunden/.test(env.ev(`ns.Hub.ui.rows[${secondRow}].where:GetText()`)), /Bank: noch nie geöffnet/.test(env.ev(`ns.Hub.ui.rows[${secondRow}].where:GetText()`))], [true, true, true]);
  same("Bestand: Schaltfläche 'Diesen Charakter vergessen'", [env.ev(`ns.Hub.ui.rows[${secondRow}].hide:IsShown()`), env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${secondRow}].hide)`)], [true, "Diesen Charakter vergessen"]);
  env.exec("local row = ns.Hub.ui.rows[1] row.hide._scripts.OnClick(row.hide)");
  same("den aktuellen Charakter kann man nicht vergessen (keine Rückfrage)", env.ev("ns.Hub.ui.confirm:IsShown()"), false);
  env.exec(`local row = ns.Hub.ui.rows[${secondRow}] row.hide._scripts.OnClick(row.hide)`);
  same("Vergessen fragt nach und nennt den Namen", [env.ev("ns.Hub.ui.confirm:IsShown()"), /Zweit/.test(env.ev("ns.Hub.ui.confirmText:GetText()"))], [true, true]);
  env.exec("ns.Hub.ui.confirmNo._scripts.OnClick(ns.Hub.ui.confirmNo)");
  same("Abbrechen: nichts gelöscht", [env.ev("ns.Hub.ui.confirm:IsShown()"), env.ev(`ns.db.chars["Zweit-Testrealm"] ~= nil`)], [false, true]);
  env.exec(`local row = ns.Hub.ui.rows[${secondRow}] row.hide._scripts.OnClick(row.hide)`);
  env.exec("ns.Hub.ui.confirmYes._scripts.OnClick(ns.Hub.ui.confirmYes)");
  same("Ja, vergessen: Charakter gelöscht, Rückfrage zu", [env.ev(`ns.db.chars["Zweit-Testrealm"] == nil`), env.ev("ns.Hub.ui.confirm:IsShown()")], [true, false]);
  env.exec("local row = ns.Hub.ui.rows[1] row._scripts.OnEnter(row)");
  env.exec("ns.Hub.ui.tabTreasures._scripts.OnClick(ns.Hub.ui.tabTreasures)");
  same("zurück zum Reiter Schätze", env.ev("ns.Hub.ui.rows[1].title:GetText()"), "Fund 1");

  // Menü
  env.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  same("Menü geht auf", env.ev("ns.Hub.ui.menu:IsShown()"), true);
  const item = (i) => env.ev(`ns.Hub.buttonText(ns.Hub.ui.menuItems[${i}])`);
  const click = (i) => env.exec(`ns.Hub.ui.menuItems[${i}]._scripts.OnClick(ns.Hub.ui.menuItems[${i}])`);
  same("Menü: Einträge", [item(1), item(2), item(3), item(4), item(5)], [
    nothing ? "Sprache: Deutsch" : "Sprache: Automatisch", "Mindestwert für „Wertvolles“: 1 G", "Ausgeblendete wieder zeigen (" + env.ev("ns.Treasures.ignoredCount()") + ")",
    "Knopf an der Minikarte verbergen", "Diagnose ausführen"]);
  env.exec("ns.Hub.ui.menuItems[1]._scripts.OnEnter(ns.Hub.ui.menuItems[1])");
  if (nothing) {
    click(1); click(1); click(1); // en, auto, de
    env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  } else {
    click(1);
    same("Menü: Sprache Deutsch", [env.ev("ns.db.settings.language"), item(1), env.ev("ns.Hub.buttonText(ns.Hub.ui.tabStock)")], ["de", "Sprache: Deutsch", "Bestand"]);
    click(1);
    same("Menü: Sprache English, Fenster sofort übersetzt", [env.ev("ns.db.settings.language"), item(1), env.ev("ns.Hub.buttonText(ns.Hub.ui.tabStock)"), env.ev("ns.Hub.buttonText(ns.Hub.ui.tabTreasures)")], ["en", "Language: English", "Inventory", "Treasures"]);
    click(1);
    same("Menü: wieder Automatisch", env.ev("ns.db.settings.language"), "auto");
    click(1); click(1); // de, en
    click(1); // auto -> de beim deutschen Client
  }
  click(2);
  same("Menü: Mindestwert wechselt auf 5 G", [env.ev("ns.db.settings.minValue"), item(2)], [50000, "Mindestwert für „Wertvolles“: 5 G"]);
  for (const expected of [200000, 1000, 5000, 10000]) {
    click(2);
    same(`Menü: Mindestwert ${expected}`, env.ev("ns.db.settings.minValue"), expected);
  }
  const alreadyHidden = env.ev("ns.Treasures.ignoredCount()");
  env.exec("ns.Treasures.ignore(Mock.currentFinds[1])");
  env.advance(1);
  same("Menü: ausgeblendet gezählt", item(3), `Ausgeblendete wieder zeigen (${alreadyHidden + 1})`);
  click(3);
  same("Menü: wieder zeigen leert die Liste der Ausgeblendeten", env.ev("ns.Treasures.ignoredCount()"), 0);
  if (!nothing) {
    click(4);
    same("Menü: Minikarten-Knopf verborgen", [env.ev("ns.db.settings.minimap.hide"), env.ev("ns.Hub.ui.minimapButton:IsShown()"), item(4)], [true, false, "Knopf an der Minikarte zeigen"]);
    click(4);
    same("Menü: Minikarten-Knopf wieder da", [env.ev("ns.db.settings.minimap.hide"), env.ev("ns.Hub.ui.minimapButton:IsShown()")], [false, true]);
  } else {
    click(4);
    click(4);
    same("ohne Minikarte: kein Knopf, kein Fehler", env.ev("ns.Hub.ui.minimapButton == nil"), true);
  }
  env.clearChat();
  click(5);
  ok("Menü: Diagnose läuft und schließt das Menü", /offen|open/.test(env.chat()) && env.ev("ns.Hub.ui.menu:IsShown()") === false, env.chat());

  // Position merken
  env.exec("local f = ns.Hub.ui.frame f._scripts.OnDragStart(f) f._scripts.OnDragStop(f)");
  same("Position wird gemerkt", env.ev("ns.db.settings.position.point"), "CENTER");

  // Aktualisieren bei invalidate nur, wenn offen (entprellt)
  env.exec("Mock.findCalls = 0 ns.Treasures.find = function() Mock.findCalls = Mock.findCalls + 1 return {}, {} end ns.Hub.ui.frame:Hide()");
  env.exec("ns.Treasures.invalidate()");
  env.advance(1);
  same("Fenster zu: invalidate rechnet nichts", env.ev("Mock.findCalls"), 0);
  env.exec("ns.Hub.show()");
  same("Fenster auf: einmal gerechnet", env.ev("Mock.findCalls"), 1);
  env.exec("ns.Treasures.invalidate() ns.Treasures.invalidate() ns.Treasures.invalidate()");
  same("Fenster auf: noch nicht sofort", env.ev("Mock.findCalls"), 1);
  env.advance(1);
  same("Fenster auf: drei invalidate ergeben genau eine Aktualisierung", env.ev("Mock.findCalls"), 2);

  // Kampf (in "nothing" gibt es weder InCombatLockdown noch die Kampf-Ereignisse, dort ist er nicht erkennbar)
  if (nothing) {
    env.clean("Ablauf 10");
    return;
  }
  env.exec("ns.Hub.ui.frame:Show()");
  env.exec("Mock.setCombat(true)");
  same("Kampfbeginn schließt das Fenster", env.ev("ns.Hub.ui.frame:IsShown()"), false);
  env.clearChat();
  env.slash("/waymark");
  same("im Kampf öffnet das Fenster nicht", [env.ev("ns.Hub.ui.frame:IsShown()"), /ruht im Kampf|rests during combat/.test(env.chat())], [false, true]);
  env.exec("ns.Hub.show()");
  same("auch Hub.show öffnet im Kampf nicht", env.ev("ns.Hub.ui.frame:IsShown()"), false);
  env.exec("Mock.setCombat(false)");
  env.slash("/waymark");
  same("nach dem Kampf geht es wieder", env.ev("ns.Hub.ui.frame:IsShown()"), true);
  env.exec("ns.Hub.ui.frame:Hide()");
  env.clean("Ablauf 10");
}

// Minikarten-Knopf
function zusatzMinikarte(env) {
  env.boot();
  ok("Knopf an der Minikarte nach dem Start da", env.ev("ns.Hub.ui.minimapButton ~= nil") === true);
  same("Knopf: Vorgabe-Winkel 200", env.ev("ns.db.settings.minimap.angle"), 200);
  env.exec("local b = ns.Hub.ui.minimapButton b._scripts.OnEnter(b) b._scripts.OnLeave(b)");
  env.exec("Mock.cursor = { 500, 600 } local b = ns.Hub.ui.minimapButton b._scripts.OnDragStart(b)");
  env.advance(0.3);
  const angle = env.ev("ns.db.settings.minimap.angle");
  ok("Ziehen ändert den Winkel (Cursor oberhalb: 90 Grad)", Math.abs(angle - 90) < 0.01, angle);
  env.exec("Mock.cursor = { 600, 500 } local b = ns.Hub.ui.minimapButton b._scripts.OnDragStop(b)");
  env.advance(0.3);
  ok("nach dem Loslassen bleibt der Winkel", Math.abs(env.ev("ns.db.settings.minimap.angle") - 90) < 0.01);
  env.exec("Mock.cursor = { 400, 500 } local b = ns.Hub.ui.minimapButton b._scripts.OnDragStart(b)");
  env.advance(0.2);
  ok("Cursor links: 180 Grad", Math.abs(env.ev("ns.db.settings.minimap.angle") - 180) < 0.01, env.ev("ns.db.settings.minimap.angle"));
  env.exec("local b = ns.Hub.ui.minimapButton b._scripts.OnDragStop(b)");
  env.exec("local b = ns.Hub.ui.minimapButton b._scripts.OnClick(b)");
  same("Klick öffnet das Fenster", env.ev("ns.Hub.ui.frame:IsShown()"), true);
  env.exec("local b = ns.Hub.ui.minimapButton b._scripts.OnClick(b)");
  same("zweiter Klick schließt es", env.ev("ns.Hub.ui.frame:IsShown()"), false);
  // abgeschaltet: beim Start kein Knopf
  const hidden = new Env(env.variant);
  hidden.boot({ login: false, before: "WaymarkDB = { schema = 1, settings = { minimap = { hide = true } } }" });
  hidden.exec("Mock.login()");
  same("abgeschaltet: kein Knopf", hidden.ev("ns.Hub.ui.minimapButton == nil"), true);
  hidden.clean("Minikarte aus");
  env.clean("Minikarte");
}

// Ablauf 11 (Teil B): alle neuen Texte in beiden Sprachen, auch im offenen Fenster
function ablauf11Fenstertexte(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.openTradeSkill("Schmiedekunst", ${TRADE_RECIPES})`);
  env.advance(1);
  env.exec("ns.Hub.show()");
  env.exec(`ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", class = "WARRIOR", level = 20, money = 5, seen = {} }`);
  for (const lang of ["de", "en"]) {
    env.exec(`ns.db.settings.language = '${lang}' ns.setLanguage('${lang}') ns.Hub.applyTexts()`);
    for (const tab of ["treasures", "stock"]) {
      env.exec(`ns.Hub.setTab('${tab}')`);
      const bad = env.ev(`(function()
        local bad = {}
        for _, f in ipairs(Mock.frames) do
          local text = f._text
          if type(text) == "string" and (string.find(text, "%[[%a][%w_]*%]") or string.find(text, "%%[sd]")) then bad[#bad + 1] = text end
        end
        return bad
      end)()`);
      same(`${lang}/${tab}: im Fenster kein Text in eckigen Klammern oder mit offenem Platzhalter`, bad, []);
      const texts = env.ev("(function() local t = {} for _, f in ipairs(Mock.frames) do if type(f._text) == 'string' and f._text ~= '' then t[#t+1] = f._text end end return t end)()");
      ok(`${lang}/${tab}: Fenster zeigt Text`, texts.length > 10, texts.length);
    }
    env.exec("ns.Hub.setTab('treasures')");
    const ruleTexts = env.ev(`(function()
      local bad = {}
      local finds, states = ns.Treasures.find()
      for id, rule in pairs(ns.Treasures.rules) do
        for _, key in ipairs({ rule.titleKey, rule.explainKey }) do if string.find(ns.L[key], "^%[") then bad[#bad + 1] = key end end
      end
      for _, st in ipairs(states) do if st.reasonKey and string.find(ns.L[st.reasonKey], "^%[") then bad[#bad + 1] = st.reasonKey end end
      for _, f in ipairs(finds) do
        if string.find(f.reason or "", "%[[%a][%w_]*%]") or string.find(f.reason or "", "%%[sd]") or string.find(f.title or "", "%%[sd]") then bad[#bad + 1] = f.reason end
      end
      return bad
    end)()`);
    same(`${lang}: Regel-Titel, Erklärungen, Hinweise und Fund-Sätze ohne Lücken`, ruleTexts, []);
    // Fundtitel und -gründe stehen wirklich in der gewählten Sprache (Vergleich mit den Texten aus Locale)
    const expected = env.ev(`(function()
      local T = ns.texts.${lang}
      local finds = ns.Treasures.find()
      local junk, quest, silk
      for _, f in ipairs(finds) do
        if f.key == "junk" then junk = f elseif f.title == "Verschmutzter Brief" then quest = f elseif f.title == "Seidenballen" then silk = f end
      end
      return {
        junkTitle = junk and junk.title == string.format(T.junkTitle, ns.formatMoney(60)),
        junkReason = junk and junk.reason == string.format(T.junkReason, 3),
        questReason = quest and (quest.reason == T.questReasonGeneric or quest.reason == string.format(T.questReason, "Der Brief des Boten")),
        silkReason = silk and silk.reason == string.format(T.valReasonVendor, ns.formatMoney(250000), 5),
      }
    end)()`);
    same(`${lang}: Fundtitel und -gründe entsprechen den Texten aus Locale`, expected, { junkTitle: true, junkReason: true, questReason: true, silkReason: true });
    const intro = env.ev("ns.Hub.ui.intro:GetText()");
    ok(`${lang}: Sprache der Fenstertexte stimmt`, lang === "de" ? /Dinge, die du/.test(intro) : /things you already own/.test(intro), intro);
  }
  env.clean("Ablauf 11, Fenstertexte");
}

// Ablauf 9 (Teil B): geheime Werte im Fenster und in den Regeln
function ablauf09GeheimeWerteFenster(env) {
  env.boot({ opts: { secrets: true } });
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.openTradeSkill("Schmiedekunst", ${TRADE_RECIPES}) Mock.openBank() Mock.openMail()`);
  env.advance(1);
  env.exec("Mock.closeBank() Mock.closeMail()");
  const { finds, states } = findAll(env);
  ok("geheime Werte: Regeln liefern ohne Fehler (ohne Namen keine Funde)", Array.isArray(finds) && states.length >= 5, states);
  env.slash("/waymark");
  env.exec("ns.Hub.setTab('stock') ns.Hub.setTab('treasures') ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  env.exec("for i = 1, 5 do local b = ns.Hub.ui.menuItems[i] if i ~= 5 then b._scripts.OnClick(b) end end");
  same("geheime Werte: Fenster ist offen", env.ev("ns.Hub.ui.frame:IsShown()"), true);
  env.exec("ns.Treasures.invalidate()");
  env.advance(1);
  env.clean("Ablauf 9, Fenster und Regeln");
}


// ---------------------------------------------------------------------------
// Korrekturrunde: Prüfpunkte zu den Befunden 1 bis 15 (jeder ist vor der Korrektur fehlgeschlagen)
// ---------------------------------------------------------------------------

const recipeList = (rec, profession) => {
  const entry = rec.recipesSeen && rec.recipesSeen[profession];
  if (!entry) return undefined;
  return Array.isArray(entry) ? entry : entry.list;
};

// Setzt Klasse und Stufe des aktuellen Charakters und lässt Waymark sie lesen
function setClass(env, token, level) {
  env.exec(`Mock.world.player.class = ${JSON.stringify(token)} Mock.world.player.level = ${level}`);
  env.fire("PLAYER_MONEY");
  env.fire("BAG_UPDATE_DELAYED");
  env.fire("PLAYER_EQUIPMENT_CHANGED", 16);
  env.advance(1);
}

// Befund 1: Bewertung 0 beim Angelegten, leichtere Rüstung, Werte unbekannt
function korrektur01Bewertung(env) {
  env.boot();
  env.advance(2);
  env.exec(`
    local d = Mock.defineItem
    local AGI, STA, INT = "ITEM_MOD_AGILITY_SHORT", "ITEM_MOD_STAMINA_SHORT", "ITEM_MOD_INTELLECT_SHORT"
    d(1040, { name = "Weiße Kettenbrust", quality = 1, ilvl = 20, minLevel = 1, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 3 })
    d(1041, { name = "Stoffrobe", quality = 2, ilvl = 15, minLevel = 1, equipLoc = "INVTYPE_ROBE", classID = 4, subclassID = 1, stats = { [INT] = 1 } })
    d(1042, { name = "Kettenbrust der Wache", quality = 2, ilvl = 30, minLevel = 1, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 3, stats = { [AGI] = 10 } })
    d(1050, { name = "Stoffhaube", quality = 2, ilvl = 30, minLevel = 1, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 1, stats = { [AGI] = 7, [STA] = 6, [INT] = 6 } })
    d(1051, { name = "Lederhaube", quality = 2, ilvl = 30, minLevel = 1, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 2, stats = { [AGI] = 9, [STA] = 6 } })
    d(1052, { name = "Kettenhaube", quality = 2, ilvl = 30, minLevel = 1, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 3, stats = { [AGI] = 8, [STA] = 6 } })
    Mock.world.equipped[5] = 1040
    Mock.put(1, 3, 1041, 1)
    Mock.put(1, 4, 1042, 1)
  `);
  env.fire("PLAYER_EQUIPMENT_CHANGED", 5);
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  let gear = byRule(findAll(env).finds, "gearUpgrade");
  ok("Befund 1: Stoffrobe gegen weiße Kettenbrust ohne Werte ist kein '+100 %'-Fund", !gear.some((f) => f.title === "Stoffrobe"), gear.map((f) => f.title + ": " + f.reason));
  const chest = gear.find((f) => f.title === "Kettenbrust der Wache");
  ok("Befund 1: Bewertung 0 beim Angelegten, neues mit Bewertung: ehrlicher Satz ohne Prozentwert (siehe E1)", chest && /bringt dir als Jäger nichts, dieses schon/.test(chest.reason) && !/%/.test(chest.reason), chest && chest.reason);

  // leichtere Rüstung (Jäger Stufe 60: Kette ist die höchste tragbare Art)
  env.exec("Mock.put(1, 5, 1050, 1) Mock.put(1, 6, 1051, 1) Mock.put(1, 7, 1052, 1)");
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  gear = byRule(findAll(env).finds, "gearUpgrade");
  ok("Befund 1: Stoff (knapp 10 % besser) als leichtere Art wird nicht gemeldet", !gear.some((f) => f.title === "Stoffhaube"), gear.map((f) => f.title));
  ok("Befund 1: Leder mit über 15 % mehr wird gemeldet (als bestes Stück für den Kopfplatz)", gear.some((f) => f.title === "Lederhaube"));
  ok("Befund 1: Kette (höchste Art, 10 % besser) ist schwächer als die Lederhaube und wird als zweitbestes nicht gemeldet", !gear.some((f) => f.title === "Kettenhaube"));

  // Werte unbekannt
  env.exec("Mock.defineItem(1003, { name = 'Lederhelm', quality = 2, ilvl = 30, minLevel = 25, equipLoc = 'INVTYPE_HEAD', classID = 4, subclassID = 2, statsMissing = true })");
  same("Befund 1: itemStats ist nil, wenn die Schnittstelle nichts liefert", env.ev("C.itemStats(Mock.link(1003))"), null);
  env.exec("C.pendingDetails = false ns.Treasures.invalidate()");
  gear = byRule(findAll(env).finds, "gearUpgrade");
  ok("Befund 1: angelegtes Stück ohne lesbare Werte (Bewertung 0): genau ein Fund für den Kopfplatz, das beste Stück", gear.filter((f) => /haube$/.test(f.title)).map((f) => f.title).join() === "Lederhaube", gear.map((f) => f.title));
  same("Befund 1: geladen, aber ohne lesbare Werte: kein Vormerken zum Nachladen (siehe Befund D)", env.ev("C.pendingDetails"), false);
  env.exec("Mock.defineItem(1003, { name = 'Lederhelm', quality = 2, ilvl = 30, minLevel = 25, equipLoc = 'INVTYPE_HEAD', classID = 4, subclassID = 2, stats = { ITEM_MOD_AGILITY_SHORT = 7, ITEM_MOD_STAMINA_SHORT = 6 } })");
  env.exec("Mock.defineItem(1051, { name = 'Lederhaube', quality = 2, ilvl = 30, minLevel = 1, equipLoc = 'INVTYPE_HEAD', classID = 4, subclassID = 2, statsMissing = true }) ns.Treasures.invalidate()");
  gear = byRule(findAll(env).finds, "gearUpgrade");
  ok("Befund 1: eigenes Stück ohne lesbare Werte wird nicht gemeldet", !gear.some((f) => f.title === "Lederhaube"));
  env.exec("Mock.defineItem(1051, { name = 'Lederhaube', quality = 2, ilvl = 30, minLevel = 1, equipLoc = 'INVTYPE_HEAD', classID = 4, subclassID = 2, stats = { ITEM_MOD_AGILITY_SHORT = 9, ITEM_MOD_STAMINA_SHORT = 6 } })");
  env.exec("Mock.setItemMissing(1003, true) ns.Treasures.invalidate()");
  gear = byRule(findAll(env).finds, "gearUpgrade");
  ok("Befund 1: angelegtes Stück noch nicht geladen: kein Fund für den Kopfplatz", !gear.some((f) => ["Lederhaube", "Kettenhaube"].includes(f.title)), gear.map((f) => f.title));
  env.clean("Befund 1");
}

// Befund 9: zwei Einhandwaffen, Schilde
function korrektur09Waffen(env) {
  env.boot();
  env.advance(2);
  env.exec(`
    local d = Mock.defineItem
    local AGI = "ITEM_MOD_AGILITY_SHORT"
    d(1061, { name = "Langschwert", quality = 3, ilvl = 40, minLevel = 1, equipLoc = "INVTYPE_WEAPON", classID = 2, subclassID = 7, stats = { [AGI] = 15 } })
    d(1060, { name = "Kurzschwert", quality = 2, ilvl = 20, minLevel = 1, equipLoc = "INVTYPE_WEAPON", classID = 2, subclassID = 7, stats = { [AGI] = 5 } })
    d(1062, { name = "Streitkolben", quality = 3, ilvl = 40, minLevel = 1, equipLoc = "INVTYPE_WEAPON", classID = 2, subclassID = 4, stats = { [AGI] = 15 } })
    d(1063, { name = "Holzkeule", quality = 2, ilvl = 10, minLevel = 1, equipLoc = "INVTYPE_WEAPON", classID = 2, subclassID = 4, stats = { [AGI] = 3 } })
    d(1070, { name = "Holzschild", quality = 2, ilvl = 30, minLevel = 1, equipLoc = "INVTYPE_SHIELD", classID = 4, subclassID = 6, stats = { [AGI] = 1 } })
    Mock.world.equipped = { [16] = 1061 }
    Mock.world.bags[0] = {}
    Mock.world.bags[1] = {}
    Mock.put(0, 1, 1060, 1)
  `);
  env.fire("PLAYER_EQUIPMENT_CHANGED", 16);
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  const hasFind = (title) => byRule(findAll(env).finds, "gearUpgrade").some((f) => f.title === title);
  setClass(env, "HUNTER", 15);
  same("Befund 9: Jäger Stufe 15 führt keine zwei Einhandwaffen (kein Fund)", hasFind("Kurzschwert"), false);
  setClass(env, "HUNTER", 20);
  same("Befund 9: Jäger Stufe 20 führt zwei Einhandwaffen (Fund für die leere Nebenhand)", hasFind("Kurzschwert"), true);
  setClass(env, "ROGUE", 9);
  env.exec("Mock.defineItem(1060, { name = 'Kurzschwert', quality = 2, ilvl = 20, minLevel = 1, equipLoc = 'INVTYPE_WEAPON', classID = 2, subclassID = 7, stats = {} })");
  same("Befund 9: Schurke Stufe 9 noch nicht", hasFind("Kurzschwert"), false);
  setClass(env, "ROGUE", 10);
  same("Befund 9: Schurke ab Stufe 10", hasFind("Kurzschwert"), true);
  setClass(env, "WARRIOR", 19);
  same("Befund 9: Krieger Stufe 19 noch nicht", hasFind("Kurzschwert"), false);
  setClass(env, "WARRIOR", 20);
  same("Befund 9: Krieger ab Stufe 20", hasFind("Kurzschwert"), true);
  // Schamane: leere Nebenhand, schwächerer Streitkolben
  env.exec("Mock.world.equipped = { [16] = 1062 } Mock.removeItem(0, 1) Mock.put(0, 1, 1063, 1)");
  env.fire("PLAYER_EQUIPMENT_CHANGED", 16);
  setClass(env, "SHAMAN", 60);
  same("Befund 9: Schamane mit leerer Nebenhand: kein Fund (führt keine zwei Waffen)", hasFind("Holzkeule"), false);
  // Schild nur für Krieger, Paladin, Schamane
  env.exec("Mock.removeItem(0, 1) Mock.put(0, 1, 1070, 1) Mock.world.equipped = { [16] = 1062 }");
  env.fire("PLAYER_EQUIPMENT_CHANGED", 16);
  for (const [token, expected] of [["WARRIOR", true], ["PALADIN", true], ["SHAMAN", true], ["HUNTER", false], ["ROGUE", false], ["DRUID", false], ["PRIEST", false], ["MAGE", false], ["WARLOCK", false]]) {
    setClass(env, token, 60);
    same(`Befund 9: Schild für ${token}`, hasFind("Holzschild"), expected);
  }
  env.clean("Befund 9");
}

// Befund 2: nur Charaktere mit gleichem Realm und gleicher Fraktion sind Empfänger
function korrektur02Erreichbar(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  const others = () => {
    const { finds } = findAll(env);
    return [byRule(finds, "gearUpgrade").some((f) => f.title === "Plattenpanzer der Garde"), byRule(finds, "recipes").some((f) => f.title === "Rezept: Heiltrank")];
  };
  same("Befund 2: gleicher Realm und gleiche Fraktion: Empfänger", others(), [true, true]);
  const set = (code) => env.exec(`${code} ns.Treasures.invalidate()`);
  set(`ns.db.chars["${ALCHEMIST_KEY}"].realm = "Anderer Realm"`);
  same("Befund 2: anderer Realm: kein Vorschlag", others(), [false, false]);
  set(`ns.db.chars["${ALCHEMIST_KEY}"].realm = "Testrealm" ns.db.chars["${ALCHEMIST_KEY}"].faction = "Alliance"`);
  same("Befund 2: andere Fraktion: kein Vorschlag", others(), [false, false]);
  set(`ns.db.chars["${ALCHEMIST_KEY}"].faction = nil`);
  same("Befund 2: Fraktion des anderen unbekannt: kein Vorschlag", others(), [false, false]);
  set(`ns.db.chars["${ALCHEMIST_KEY}"].faction = "Horde" ns.db.chars["${ALCHEMIST_KEY}"].realm = nil`);
  same("Befund 2: Realm des anderen unbekannt: kein Vorschlag", others(), [false, false]);
  set(`ns.db.chars["${ALCHEMIST_KEY}"].realm = "Testrealm" ns.db.chars[ns.charKey()].faction = nil`);
  same("Befund 2: eigene Fraktion unbekannt: kein Vorschlag", others(), [false, false]);
  set(`ns.db.chars[ns.charKey()].faction = "Horde"`);
  same("Befund 2: wieder gleich: Vorschläge zurück", others(), [true, true]);
  same("Befund 2: Engine bietet ctx.reachable", env.ev(`(function() local seen for _, rule in pairs(ns.Treasures.rules) do end
    local ok = false
    ns.Treasures.register({ id = "probe", order = 99, titleKey = "ruleGearTitle", explainKey = "ruleGearExplain", run = function(ctx) ok = type(ctx.reachable) == "function" and ctx.reachable(ns.db.chars["${ALCHEMIST_KEY}"]) return {} end })
    ns.Treasures.invalidate() ns.Treasures.find()
    ns.Treasures.rules.probe = nil ns.Treasures.order = { 'questStarter', 'gearUpgrade', 'recipes', 'materials', 'valuables' }
    return ok end)()`), true);
  env.clean("Befund 2");
}

// Befund 3: Sprachwechsel verwirft den Zwischenspeicher
function korrektur03Sprache(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  const quest = () => byRule(findAll(env).finds, "questStarter")[0];
  const junk = () => findAll(env).finds.find((f) => f.key === "junk");
  ok("Befund 3: Deutsch: Fundtexte deutsch", /Der Brief des Boten|Startet/.test(quest().reason) && /^Plunder verkaufen/.test(junk().title), quest().reason);
  env.exec("ns.setLanguage('en')");
  ok("Befund 3: nach dem Wechsel auf Englisch stehen Fundtitel und -gründe in Englisch", /Starts/.test(quest().reason) && /^Sell junk/.test(junk().title) && /gray items/.test(junk().reason), quest().reason + " | " + junk().title);
  const texts = env.ev("ns.texts");
  ok("Befund 3: der Grund entspricht dem englischen Text aus Locale", quest().reason === texts.en.questReason.replace("%s", "Der Brief des Boten") || quest().reason === texts.en.questReasonGeneric, quest().reason);
  env.exec("ns.setLanguage('de')");
  ok("Befund 3: zurück auf Deutsch", /^Plunder verkaufen/.test(junk().title));
  // offenes Fenster baut sich neu
  env.exec("ns.Hub.show()");
  ok("Befund 3: Fenster zeigt deutsche Texte", /Dinge, die du/.test(env.ev("ns.Hub.ui.intro:GetText()")));
  env.exec("ns.setLanguage('en')");
  ok("Befund 3: offenes Fenster wird ohne Menü neu beschriftet (Reiter, Einleitung, Zeilen)",
    env.ev("ns.Hub.buttonText(ns.Hub.ui.tabStock)") === "Inventory" && /things you already own/.test(env.ev("ns.Hub.ui.intro:GetText()")) && /Starts/.test(env.ev("ns.Hub.ui.rows[1].reason:GetText()")),
    env.ev("ns.Hub.ui.rows[1].reason:GetText()"));
  env.clean("Befund 3");
}

// Befund 4: leere Listen überschreiben keine vorhandenen
function korrektur04LeereListen(env) {
  env.boot();
  env.advance(2);
  const before = env.rec();
  env.exec("Mock.world.collapsed = { ['Berufe'] = true, ['Sekundäre Fertigkeiten'] = true }");
  env.advance(100);
  env.fire("SKILL_LINES_CHANGED");
  env.advance(1);
  const after = env.rec();
  same("Befund 4: zugeklappte Fertigkeiten überschreiben die Berufe nicht", after.professions.length, 3);
  same("Befund 4: seen.professions bleibt unverändert", after.seen.professions, before.seen.professions);
  env.exec("Mock.world.reputations = {}");
  env.fire("UPDATE_FACTION");
  env.advance(1);
  const rep = env.rec();
  same("Befund 4: leere Ruf-Liste überschreibt nichts", [rep.reputations.length, rep.seen.reputations], [2, before.seen.reputations]);
  env.exec("Mock.world.collapsed = {} Mock.world.skills[3].rank = 99");
  env.fire("SKILL_LINES_CHANGED");
  env.advance(1);
  same("Befund 4: aufgeklappt wird wieder gelesen", env.rec().professions[1].rank, 99);
  env.clean("Befund 4");
}

// Befund 5, 10, 11: Rezepte merken
function korrektur05Rezepte(env) {
  env.boot();
  env.advance(2);
  env.exec(`Mock.defineItem(6003, { name = "Eisenbarren" })`);
  env.exec(`Mock.openTradeSkill("Schmiedekunst", {
    { name = "Eisenschwert", difficulty = "orange", reagents = { { id = 6001, count = 2 } } },
    { name = "Rätselhaftes Rezept", difficulty = "orange", reagents = { { id = 6001, count = 1 }, { id = 6003, count = 1, noLink = true } } },
  })`);
  env.advance(1);
  let rec = env.rec();
  const list = recipeList(rec, "Schmiedekunst");
  same("Befund 5: Rezept mit unlesbarer Zutat wird nicht gemerkt", (list || []).map((r) => r.name), ["Eisenschwert"]);
  // Befund 10: Rang wird mitgespeichert
  same("Befund 10: Berufsrang beim Merken gespeichert", rec.recipesSeen["Schmiedekunst"].rank, 120);
  // Befund 11: verlinktes und Gilden-Fenster, Name unlesbar
  env.exec(`Mock.openTradeSkill("Kräuterkunde", { { name = "Fremdes Rezept", difficulty = "orange", reagents = { { id = 6001, count = 1 } } } }, { linked = true })`);
  env.advance(1);
  ok("Befund 11: verlinktes Berufsfenster wird nicht gemerkt", env.rec().recipesSeen["Kräuterkunde"] === undefined, Object.keys(env.rec().recipesSeen));
  env.exec(`Mock.openTradeSkill("Angeln", { { name = "Gildenrezept", difficulty = "orange", reagents = { { id = 6001, count = 1 } } } }, { guild = true })`);
  env.advance(1);
  ok("Befund 11: Gilden-Berufsfenster wird nicht gemerkt", env.rec().recipesSeen["Angeln"] === undefined);
  env.exec(`Mock.openTradeSkill(nil, { { name = "Namenlos", difficulty = "orange", reagents = { { id = 6001, count = 1 } } } })`);
  env.advance(1);
  ok("Befund 11: ohne lesbaren Berufsnamen wird nichts unter '?' gespeichert", env.rec().recipesSeen["?"] === undefined, Object.keys(env.rec().recipesSeen));
  env.exec("Mock.closeTradeSkill()");
  env.clean("Befunde 5, 10, 11");
}

function korrektur11AlteDaten(env) {
  env.boot({ login: false, before: `WaymarkDB = { schema = 1, chars = { ["Alt-X"] = { name = "Alt", recipesSeen = { ["?"] = { { name = "Altlast", difficulty = "orange", reagents = {} } }, ["Schmiedekunst"] = { { name = "Altes Rezept", difficulty = "orange", reagents = { { id = 6001, count = 1 } } } } } } } }` });
  env.exec("Mock.login()");
  const alt = env.ev(`ns.db.chars["Alt-X"].recipesSeen`);
  ok("Befund 11: vorhandene '?'-Einträge werden beim Laden entfernt, andere bleiben", alt["?"] === undefined && Array.isArray(alt["Schmiedekunst"]), alt);
  env.clean("Befund 11, alte Daten");
}

// Befund 10: Material nach gestiegenem Berufsrang
function korrektur10Veraltet(env) {
  env.boot();
  env.advance(2);
  env.exec(`Mock.openTradeSkill("Schmiedekunst", ${TRADE_RECIPES})`);
  env.advance(1);
  const mats = () => findAll(env);
  ok("Befund 10: gleicher Rang: Material-Funde da", byRule(mats().finds, "materials").length >= 1);
  env.exec("Mock.world.skills[2].rank = 124");
  env.fire("SKILL_LINES_CHANGED");
  env.advance(1);
  ok("Befund 10: Rang um 4 gestiegen: Funde bleiben", byRule(mats().finds, "materials").length >= 1);
  env.exec("Mock.world.skills[2].rank = 125");
  env.fire("SKILL_LINES_CHANGED");
  env.advance(1);
  let { finds, states } = mats();
  const st = states.find((s) => s.id === "materials");
  same("Befund 10: Rang um 5 gestiegen: Material meldet nichts", byRule(finds, "materials").length, 0);
  ok("Befund 10: Hinweis nennt den Beruf und das Berufsfenster", /Deine Fertigkeit in Schmiedekunst ist gestiegen/.test(st.reasonText || "") && /Berufsfenster/.test(st.reasonText || ""), st);
  env.exec("ns.Hub.show()");
  ok("Befund 10: der Hinweis steht im Fenster", /Deine Fertigkeit in Schmiedekunst ist gestiegen/.test(env.ev("ns.Hub.ui.hints:GetText()")), env.ev("ns.Hub.ui.hints:GetText()"));
  env.exec("ns.setLanguage('en')");
  ok("Befund 10: der Hinweis gibt es auch auf Englisch", /Your skill in Schmiedekunst has gone up/.test(findAll(env).states.find((s) => s.id === "materials").reasonText || ""));
  env.exec("ns.setLanguage('de')");
  // alte Daten ohne Rang
  env.exec(`local rec = ns.db.chars[ns.charKey()] rec.recipesSeen = { Schmiedekunst = rec.recipesSeen.Schmiedekunst.list or rec.recipesSeen.Schmiedekunst } ns.Treasures.invalidate()`);
  ok("Befund 10: alte Daten ohne Rang werden weiter gelesen", byRule(mats().finds, "materials").length >= 1);
  env.clean("Befund 10");
}

// Befund 12 und 14: Fehlermeldung ohne interne Namen, Begrüßung nur einmal
function korrektur12Meldungen(env) {
  env.boot();
  env.advance(2);
  env.clearChat();
  env.exec("ns.safe('event:BAG_UPDATE_DELAYED', function() error('innerer Fehler') end)");
  const chat = env.chat();
  ok("Befund 12: die Chat-Zeile nennt keine internen Namen", /funktioniert gerade nicht/.test(chat) && !/event:|BAG_UPDATE|ausgefallen/.test(chat), chat);
  ok("Befund 12: sie verweist auf /waymark diagnose", /\/waymark diagnose/.test(chat));
  env.exec("for i = 1, 25 do ns.safe('probe' .. i, function() error('Fehler ' .. i) end) end Mock.forgetErrors = Mock.forgetErrors");
  env.slash("/waymark diagnose");
  const errors = env.ev("ns.db.diagnose.errors");
  ok("Befund 12: Diagnose schreibt höchstens 20 Fehler mit Label, Meldung und Zeit", Array.isArray(errors) && errors.length === 20 && errors.every((e) => tstring(e.label) && tstring(e.message) && typeof e.time === "number"), errors && errors.length);
  env.exec("Mock.forgetErrors()");
  env.clean("Befund 12");
  // Begrüßung
  const first = new Env(env.variant);
  first.boot();
  same("Befund 14: erster Start zeigt die Begrüßung einmal und merkt es sich", [(first.chat().match(/geladen|loaded/g) || []).length, first.ev("ns.db.settings.greeted")], [1, true]);
  first.clean("erster Start");
  const second = new Env(env.variant);
  second.boot({ login: false, before: "WaymarkDB = { schema = 1, settings = { greeted = true } }" });
  second.exec("Mock.login()");
  same("Befund 14: danach still", (second.chat().match(/geladen|loaded/g) || []).length, 0);
  second.clean("Begrüßung");
}

// Der Mock selbst: unbekannte Fenster-Methoden werden gezählt, außer sie stehen in einem pcall
function zusatzMockMethoden(env) {
  env.boot();
  env.exec("Mock.forgetErrors()");
  env.exec("local f = CreateFrame('Frame') f:GibtEsNicht()");
  same("Mock: unbekannte Methode (direkt aufgerufen) ist ein Verstoß", env.ev("#Mock.violations"), 1);
  env.exec("Mock.forgetErrors() local f = CreateFrame('Frame') pcall(f.GibtEsNicht, f)");
  same("Mock: direkter pcall(obj.Methode, obj) ist kein Verstoß", env.ev("#Mock.violations"), 0);
  env.exec("Mock.forgetErrors() local f = CreateFrame('Frame') C.callMethod(f, 'GibtEsNicht', 1)");
  same("Mock: Compat.callMethod ist geschützt", env.ev("#Mock.violations"), 0);
  same("Mock: geschützt aufgerufene unbekannte Methoden werden trotzdem gezählt (Tippfehler fällt auf)", env.ev("Mock.unknownProtected"), ["Frame:GibtEsNicht"]);
  env.exec("local b = CreateFrame('Button') pcall(b.Tippfehler, b)");
  same("Mock: mit Frame-Art und Methodenname", env.ev("Mock.unknownProtected"), ["Frame:GibtEsNicht", "Button:Tippfehler"]);
  env.exec("Mock.forgetErrors() local f = CreateFrame('Frame') pcall(function() f:AuchNicht() end)");
  same("Mock: ein ganzer pcall-Block schützt nicht mehr", env.ev("#Mock.violations"), 1);
  env.exec("Mock.forgetErrors() local f = CreateFrame('Frame') f:SetBackdrop({})");
  same("Mock: SetBackdrop an einem Frame ohne BackdropTemplate ist ein Verstoß", env.ev("#Mock.violations"), 1);
  env.exec("Mock.forgetErrors() local f = CreateFrame('Frame', nil, nil, 'BackdropTemplate') f:SetBackdrop({}) f:SetBackdropColor(0, 0, 0, 1) f:SetBackdropBorderColor(0, 0, 0, 1)");
  same("Mock: mit BackdropTemplate sind die Hintergrund-Methoden erlaubt", env.ev("#Mock.violations"), 0);
  env.exec("Mock.forgetErrors() local f = CreateFrame('Frame', nil, nil, 'BasicFrameTemplateWithInset') f:SetBackdrop({})");
  same("Mock: andere Vorlage ohne BackdropTemplate: Verstoß", env.ev("#Mock.violations"), 1);
  env.exec("Mock.forgetErrors() local f = CreateFrame('Frame') xpcall(function() f:Tippfehler() end, print)");
  same("Mock: xpcall (wie ns.safe) schützt nicht", env.ev("#Mock.violations"), 1);
  env.exec("Mock.forgetErrors() local f = CreateFrame('Frame') local t = f:CreateTexture() t:SetText('x')");
  same("Mock: Methode einer anderen Frame-Art (SetText an Textur) ist ein Verstoß", env.ev("#Mock.violations"), 1);
  env.exec("Mock.forgetErrors() Mock.forgetUnknownProtected()"); // die absichtlichen Tippfehler dieses Tests gehören nicht in die Abschlussprüfung
  env.clean("Mock-Methodenliste");
}

// Befund 13: Ersatz-Zeitgeber ohne neue Tabellen je Bild (statisch geprüft, fengari kann den Speicher nicht zählen)
function korrektur13Zeitgeber() {
  context = { variant: "statisch", flow: "korrektur13Zeitgeber" };
  const core = fs.readFileSync(path.join(addonDir, "Core.lua"), "utf8");
  const match = /local function onTimerUpdate\(\)([\s\S]*?)\nend\n/.exec(core);
  ok("Befund 13: onTimerUpdate gefunden", !!match);
  ok("Befund 13: onTimerUpdate legt keine Tabellen an (kein {})", match && !/\{\s*\}/.test(match[1]), match && match[1].match(/.*\{\s*\}.*/g));
}

// Kampf: Sperre und Ereignis getrennt, Ereignis genau dazwischen
function korrekturKampfReihenfolge(env) {
  env.boot();
  env.advance(2);
  // a) Sperre schon da, bevor PLAYER_REGEN_DISABLED kommt
  let reads = env.reads();
  env.exec("Mock.setLockdown(true) Mock.put(0, 11, 6002, 2)");
  same("Kampf a: Sperre allein genügt", env.ev("ns.inCombat()"), true);
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  same("Kampf a: Ereignis vor PLAYER_REGEN_DISABLED liest nichts", env.reads(), reads);
  env.exec("Mock.fireCombatEvent(true)");
  env.advance(2);
  same("Kampf a: auch nach dem Ereignis nichts gelesen", env.reads(), reads);
  env.exec("Mock.setLockdown(false) Mock.fireCombatEvent(false)");
  env.advance(1);
  ok("Kampf a: nach Kampfende nachgeholt", env.rec().bags.some((x) => x.id === 6002 && x.slot === 11));
  // b) PLAYER_REGEN_ENABLED kommt, die Sperre hängt noch
  reads = env.reads();
  env.exec("Mock.setLockdown(true) Mock.fireCombatEvent(true) Mock.put(0, 13, 6002, 3)");
  env.fire("BAG_UPDATE_DELAYED");
  env.exec("Mock.fireCombatEvent(false)");
  env.advance(2);
  same("Kampf b: Ereignis kommt, Sperre hängt noch: nichts gelesen", env.reads(), reads);
  env.fire("BAG_UPDATE_DELAYED"); // genau dazwischen
  env.advance(1);
  same("Kampf b: auch ein Ereignis dazwischen liest nichts", env.reads(), reads);
  env.exec("Mock.setLockdown(false)");
  env.advance(2);
  ok("Kampf b: nach Ende der Sperre wird ohne weiteres Ereignis nachgeholt", env.rec().bags.some((x) => x.id === 6002 && x.slot === 13), env.rec().bags.length);
  env.clean("Kampf-Reihenfolge");
}

// Geheime Werte: isBound, Kopfzeilen
function korrekturGeheimeFlags(env) {
  env.boot({ opts: { secrets: true } });
  env.advance(2);
  same("geheim: isBound unbekannt (nil), nicht 'ungebunden'", env.ev("C.itemInfo(0, 1).bound"), null);
  ok("geheim: gespeicherter Eintrag hat kein bound", env.rec().bags.every((x) => x.bound === undefined || x.bound === null));
  env.clean("geheime Flags");
  const headers = new Env(env.variant);
  headers.boot({ opts: { secretHeaders: true } });
  headers.advance(2);
  same("geheim: Kopfzeilen-Flag unbekannt: keine Zeile wird als Beruf erfunden", headers.rec().professions, []);
  headers.clean("geheime Kopfzeilen");
}

// Fenster: Tooltip, Zeigen, Regler, Zeilen
function korrekturFenster(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.slash("/waymark");
  const rowOf = (title) => env.ev(`(function() for i, row in ipairs(ns.Hub.ui.rows) do if row.title:GetText() == ${JSON.stringify(title)} then return i end end return 0 end)()`);
  const silk = rowOf("Seidenballen");
  ok("Fenster: Seidenballen steht in einer Zeile (sonst Liste weiter blättern)", silk > 0, env.ev("ns.Hub.ui.rows[1].title:GetText()"));
  env.exec(`ns.Hub.scrollTo(0)`);
  // Befund 7: Tooltip
  env.exec("Mock.clearTip() local row = ns.Hub.ui.rows[1] row._scripts.OnEnter(row)");
  const calls = env.ev("Mock.tipCalls()");
  ok("Befund 7: Tooltip des Gegenstands (SetHyperlink mit dem Link) vor den eigenen Zeilen", calls.some((c) => /^SetHyperlink:.*item:3001/.test(c)) && calls.indexOf("SetOwner") < calls.findIndex((c) => /^SetHyperlink/.test(c)), calls);
  ok("Befund 7: darunter voller Grund und Ort, dann Show", calls.some((c) => /^AddLine:.*Quest/.test(c)) && calls.some((c) => /^AddLine:Rucksack, Platz 3/.test(c)) && calls[calls.length - 1] === "Show", calls);
  env.exec("local row = ns.Hub.ui.rows[1] row._scripts.OnLeave(row)");
  same("Befund 7: Verlassen versteckt den Tooltip", env.ev("Mock.tipCalls()").slice(-1)[0], "Hide");
  env.exec("Mock.clearTip() local f = ns.Treasures.newFind('valuables', 5, nil, { char = ns.charKey(), container = 'bags', bag = 0, slot = 1 }, { title = 'Ohne Link', reason = 'Grund', score = 1 }) ns.Treasures.find = function() return { f }, {} end ns.Hub.refresh() local row = ns.Hub.ui.rows[1] row._scripts.OnEnter(row)");
  const noLink = env.ev("Mock.tipCalls()");
  ok("Befund 7: ohne Link nur die eigenen Zeilen", !noLink.some((c) => /^SetHyperlink/.test(c)) && noLink.some((c) => /^AddLine:Grund/.test(c)), noLink);
  env.exec("ns.Treasures.find = Mock.realFind or ns.Treasures.find");
}

function korrekturFenster2(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.slash("/waymark");
  // Befund 6: Zeigen beim Plunder-Fund gibt es nicht, bei normalen Funden wird nach dem Namen gesucht
  const rows = env.ev("(function() local t = {} for i, row in ipairs(ns.Hub.ui.rows) do t[i] = { title = row.title:GetText(), show = row.show:IsShown() } end return t end)()");
  env.exec("ns.Hub.scrollTo(0)");
  const { finds } = findAll(env);
  same("Befund 6: Plunder-Fund hat canShow = false", finds.find((f) => f.key === "junk").canShow, false);
  for (let offset = 0; offset < finds.length; offset++) {
    env.exec(`ns.Hub.scrollTo(${offset})`);
    const row = env.ev("{ ns.Hub.ui.rows[1].title:GetText(), ns.Hub.ui.rows[1].show:IsShown() }");
    if (/^Plunder verkaufen/.test(row[0])) same("Befund 6: beim Plunder-Fund gibt es kein 'Zeigen'", row[1], false);
    if (row[0] === "Seidenballen") {
      env.exec("local row = ns.Hub.ui.rows[1] row.show._scripts.OnClick(row.show)");
      same("Befund 6: 'Zeigen' setzt die Suche auf den Gegenstandsnamen", env.ev("Mock.itemSearch"), "Seidenballen");
    }
  }
  env.exec("ns.Hub.scrollTo(0)");
  ok("Befund 6: nur Funde mit Namen als Suchtext", rows.length === 5 || rows.length === 6);
  // Befund 15: Grund umbricht über zwei Zeilen
  same("Befund 15: Grund darf über zwei Zeilen umbrechen", [env.ev("ns.Hub.ui.rows[1].reason._wordWrap"), env.ev("ns.Hub.ui.rows[1].reason._maxLines")], [true, 2]);
  same("Befund 15: Zeilenhöhe etwa 54", env.ev("ns.Hub.ui.rows[1]._h"), 54);
  // Befund 8: Schieberegler sichtbar
  env.exec(`
    Mock.currentFinds = {}
    for i = 1, 250 do Mock.currentFinds[i] = ns.Treasures.newFind("valuables", 1000 + i, nil, { char = ns.charKey(), container = "bags", bag = 0, slot = 1 }, { title = "Fund " .. i, reason = "Grund " .. i, score = 300 - i }) end
    Mock.realFind = ns.Treasures.find
    ns.Treasures.find = function() return Mock.currentFinds, {} end
    ns.Hub.refresh()
  `);
  ok("Befund 8: Regler hat einen eigenen Hintergrund (Textur mit Farbe)", env.ev("ns.Hub.ui.sliderBg ~= nil and (ns.Hub.ui.sliderBg._color ~= nil or ns.Hub.ui.sliderBg._texture ~= nil)") === true);
  ok("Befund 8: Regler hat einen Griff über SetThumbTexture", env.ev("ns.Hub.ui.slider ~= nil and ns.Hub.ui.slider._thumb ~= nil") === true);
  same("Befund 8: viele Funde: Regler sichtbar", env.ev("ns.Hub.ui.slider:IsShown()"), true);
  ok("Befund 8: Zeile 'N von M – mit dem Mausrad blättern'", /^\d+ von 250 – mit dem Mausrad blättern$/.test(env.ev("ns.Hub.ui.position:GetText()")), env.ev("ns.Hub.ui.position:GetText()"));
  env.exec("Mock.currentFinds = { Mock.currentFinds[1], Mock.currentFinds[2] } ns.Hub.refresh()");
  same("Befund 8: wenige Funde: Regler verborgen, keine Blätter-Zeile", [env.ev("ns.Hub.ui.slider:IsShown()"), env.ev("ns.Hub.ui.position:GetText()")], [false, ""]);
  env.clean("Fenster Korrekturen");
}


// ---------------------------------------------------------------------------
// Zweite Korrekturrunde: Befunde A bis D
// ---------------------------------------------------------------------------

// Befund A: Gegenstandsstufe nur, wenn das ANGELEGTE Stück die Bewertung 0 hat
function korrekturA_NeuesStueckNull(env) {
  env.boot();
  env.advance(2);
  env.exec(`
    local d = Mock.defineItem
    local AGI, SPIRIT = "ITEM_MOD_AGILITY_SHORT", "ITEM_MOD_SPIRIT_SHORT"
    d(1080, { name = "Einfache Lederbrust", quality = 2, ilvl = 20, minLevel = 1, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 2, stats = { [AGI] = 5 } })
    d(1081, { name = "Stoffrobe des Geistes", quality = 2, ilvl = 40, minLevel = 1, equipLoc = "INVTYPE_ROBE", classID = 4, subclassID = 1, stats = { [SPIRIT] = 10 } })
    d(1082, { name = "Kettenbrust des Geistes", quality = 2, ilvl = 40, minLevel = 1, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 3, stats = { [SPIRIT] = 10 } })
    Mock.world.equipped[5] = 1080
    Mock.put(1, 3, 1081, 1)
    Mock.put(1, 4, 1082, 1)
  `);
  env.fire("PLAYER_EQUIPMENT_CHANGED", 5);
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  let gear = byRule(findAll(env).finds, "gearUpgrade");
  ok("Befund A: neues Stück mit Jäger-Bewertung 0, angelegtes mit mehr: kein Fund (weder Stoffrobe noch Kettenbrust)",
    !gear.some((f) => ["Stoffrobe des Geistes", "Kettenbrust des Geistes"].includes(f.title)), gear.map((f) => f.title + ": " + f.reason));
  // beide ohne Werte: Vergleich nach Gegenstandsstufe, echter Abstand im Text
  env.exec(`
    local d = Mock.defineItem
    d(1084, { name = "Weiße Kettenbrust", quality = 1, ilvl = 20, minLevel = 1, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 3 })
    d(1085, { name = "Graue Kettenbrust", quality = 1, ilvl = 30, minLevel = 1, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 3 })
    d(1086, { name = "Gleiche Kettenbrust", quality = 1, ilvl = 20, minLevel = 1, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 3 })
    Mock.world.equipped[5] = 1084
    Mock.removeItem(1, 3) Mock.removeItem(1, 4)
    Mock.put(1, 3, 1085, 1)
    Mock.put(1, 4, 1086, 1)
  `);
  env.fire("PLAYER_EQUIPMENT_CHANGED", 5);
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  gear = byRule(findAll(env).finds, "gearUpgrade");
  const better = gear.find((f) => f.title === "Graue Kettenbrust");
  ok("Befund A: beide ohne Werte: Vergleich nach Gegenstandsstufe mit dem echten Abstand (+50 %)", better && /\+50 %/.test(better.reason) && /Grobe Schätzung nach Gegenstandsstufe/.test(better.reason), better && better.reason);
  ok("Befund A: Wert für 50 % mehr ist 60 + 12", better && better.score === 72, better && better.score);
  ok("Befund A: gleiche Gegenstandsstufe ist kein Fund", !gear.some((f) => f.title === "Gleiche Kettenbrust"));
  env.clean("Befund A");
}

// Befund D: "noch nicht geladen" und "geladen, aber keine Werte" sind verschieden
function korrekturD_NichtGeladenOderOhneWerte(env) {
  env.boot();
  env.advance(2);
  env.exec(`
    local d = Mock.defineItem
    d(1090, { name = "Lederhaube ohne lesbare Werte", quality = 2, ilvl = 40, minLevel = 1, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 2, statsMissing = true })
    d(1051, { name = "Lederhaube", quality = 2, ilvl = 40, minLevel = 1, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 2, stats = { ITEM_MOD_AGILITY_SHORT = 9, ITEM_MOD_STAMINA_SHORT = 6 } })
    Mock.put(1, 3, 1090, 1)
  `);
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  env.exec("C.pendingDetails = false ns.Treasures.invalidate()");
  let gear = byRule(findAll(env).finds, "gearUpgrade");
  ok("Befund D: geladenes Stück ohne lesbare Werte (neu): kein Fund", !gear.some((f) => f.title === "Lederhaube ohne lesbare Werte"));
  same("Befund D: geladen, aber keine Werte: pendingDetails wird NICHT gesetzt", env.ev("C.pendingDetails"), false);
  // angelegtes Stück geladen, aber ohne lesbare Werte: Bewertung 0, Vergleich nach Gegenstandsstufe
  env.exec("Mock.defineItem(1003, { name = 'Lederhelm', quality = 2, ilvl = 30, minLevel = 25, equipLoc = 'INVTYPE_HEAD', classID = 4, subclassID = 2, statsMissing = true }) Mock.put(1, 4, 1051, 1)");
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  env.exec("C.pendingDetails = false ns.Treasures.invalidate()");
  gear = byRule(findAll(env).finds, "gearUpgrade");
  const haube = gear.find((f) => f.title === "Lederhaube");
  ok("Befund D: angelegtes Stück ohne lesbare Werte (Bewertung 0), neues mit Werten: Fund ohne Prozentangabe", haube && /bringt dir als Jäger nichts, dieses schon/.test(haube.reason) && !/%/.test(haube.reason), haube && haube.reason);
  same("Befund D: auch dann kein pendingDetails (und bei jedem Durchlauf gleich)", [env.ev("C.pendingDetails"), (findAll(env), env.ev("C.pendingDetails"))], [false, false]);
  // noch nicht geladen: nicht vergleichen, vormerken
  env.exec("Mock.setItemMissing(1051, true) C.pendingDetails = false ns.Treasures.invalidate()");
  gear = byRule(findAll(env).finds, "gearUpgrade");
  ok("Befund D: neues Stück noch nicht geladen: kein Fund", !gear.some((f) => f.title === "Lederhaube"));
  same("Befund D: noch nicht geladen: pendingDetails gesetzt", env.ev("C.pendingDetails"), true);
  env.exec("Mock.setItemMissing(1051, nil) Mock.setItemMissing(1003, true) C.pendingDetails = false ns.Treasures.invalidate()");
  gear = byRule(findAll(env).finds, "gearUpgrade");
  ok("Befund D: angelegtes Stück noch nicht geladen: kein Fund für den Platz", !gear.some((f) => f.title === "Lederhaube"));
  same("Befund D: angelegtes Stück noch nicht geladen: pendingDetails gesetzt", env.ev("C.pendingDetails"), true);
  env.clean("Befund D");
}

// Befund B: Tooltip nur bei Funden, die genau einen Gegenstand meinen
function korrekturB_Tooltip(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.openTradeSkill("Schmiedekunst", ${TRADE_RECIPES})`);
  env.advance(1);
  env.slash("/waymark");
  const { finds } = findAll(env);
  const hover = (index) => {
    const offset = Math.min(index, Math.max(0, finds.length - 5));
    const row = index - offset + 1;
    env.exec(`ns.Hub.scrollTo(${offset}) Mock.clearTip() local row = ns.Hub.ui.rows[${row}] row._scripts.OnEnter(row)`);
    return { title: env.ev(`ns.Hub.ui.rows[${row}].title:GetText()`), calls: env.ev("Mock.tipCalls()") };
  };
  let seen = { material: false, junk: false, single: false };
  for (let i = 0; i < finds.length; i++) {
    const { title, calls } = hover(i);
    const hasLink = calls.some((c) => /^SetHyperlink/.test(c));
    if (finds[i].rule === "materials") {
      seen.material = true;
      ok(`Befund B: Material-Fund (${title}) ohne Gegenstands-Tooltip, Fundtitel als Kopfzeile`, !hasLink && calls.find((c) => /^AddLine/.test(c)) === `AddLine:${title}`, calls);
    } else if (finds[i].key === "junk") {
      seen.junk = true;
      ok("Befund B: Plunder-Fund ohne Gegenstands-Tooltip, Fundtitel als Kopfzeile", !hasLink && calls.find((c) => /^AddLine/.test(c)) === `AddLine:${title}`, calls);
    } else {
      seen.single = true;
      ok(`Befund B: Fund eines einzelnen Gegenstands (${title}) zeigt dessen Tooltip`, hasLink, calls);
    }
  }
  ok("Befund B: alle drei Arten kamen vor", seen.material && seen.junk && seen.single, seen);
  ok("Befund B: Material- und Plunder-Funde haben kein tooltipLink, die anderen schon",
    finds.filter((f) => f.rule === "materials" || f.key === "junk").every((f) => !f.tooltipLink) && finds.filter((f) => f.rule !== "materials" && f.key !== "junk").every((f) => typeof f.tooltipLink === "string"),
    finds.map((f) => [f.title, f.tooltipLink]));
  env.clean("Befund B");
}

// Befund C: fehlendes "gebunden" ist unbekannt, nicht ungebunden
function korrekturC_GebundenUnbekannt(env) {
  env.boot({ opts: { noBound: true } });
  env.advance(2);
  same("Befund C: fehlender Wert bei isBound: bound ist nil (unbekannt)", env.ev("C.itemInfo(0, 1).bound"), null);
  prepareTreasures(env);
  const { finds, states } = findAll(env);
  ok("Befund C: unbekannt gebunden: nichts zum Verkaufen (Seidenballen, Plunder)", !byRule(finds, "valuables").some((f) => f.title === "Seidenballen" || /Plunder/.test(f.title)), titles(byRule(finds, "valuables")));
  ok("Befund C: unbekannt gebunden: nichts für andere Charaktere (Platte, Heiltrank)", !finds.some((f) => ["Plattenpanzer der Garde", "Rezept: Heiltrank"].includes(f.title)), titles(finds));
  ok("Befund C: für den aktuellen Charakter selbst spielt bound keine Rolle (Bogen, eigenes Rezept)", finds.some((f) => f.title === "Wolfsjäger-Bogen") && finds.some((f) => f.title === "Rezept: Eisenschwert"), titles(finds));
  same("Befund C: Hinweis als eigener Eintrag in den Zuständen (siehe E3)", states.filter((s) => s.reasonKey === "hintBoundUnknown").map((s) => s.id), ["bound"]);
  env.slash("/waymark");
  const hints = env.ev("ns.Hub.ui.hints:GetText()");
  ok("Befund C: der Reiter nennt den Hinweis (einmal, nicht dreimal)", /Ich kann gerade nicht erkennen, welche Gegenstände an dich gebunden sind\. Deshalb schlage ich nichts zum Verkaufen oder Verschicken vor\./.test(hints) && (hints.match(/Ich kann gerade nicht erkennen/g) || []).length === 1, hints);
  env.exec("ns.setLanguage('en')");
  ok("Befund C: auch auf Englisch", /I cannot tell right now which items are bound to you/.test(env.ev("ns.Hub.ui.hints:GetText()")), env.ev("ns.Hub.ui.hints:GetText()"));
  env.clean("Befund C");
  // Gegenprobe: bekannt gebunden gibt den Hinweis nicht
  const normal = new Env(env.variant);
  normal.boot();
  normal.advance(2);
  prepareTreasures(normal);
  ok("Befund C: ohne das Problem kein Hinweis", !findAll(normal).states.some((s) => s.reasonKey === "hintBoundUnknown"));
  // Post-Anhänge bleiben für "Wertvolles" zählbar und für Rezepte an andere
  normal.exec(`Mock.defineItem(2006, { name = "Rezept: Post-Trank", type = "Rezept", subType = "Alchemie", classID = 9, subclassID = 1, tooltip = {} }) Mock.defineItem(4005, { name = "Postseide", quality = 2, sellPrice = 50000 }) Mock.addMail{ items = { { id = 2006, count = 1 }, { id = 4005, count = 2 } } } Mock.openMail()`);
  normal.advance(1);
  normal.exec("Mock.closeMail()");
  const f = findAll(normal).finds;
  ok("Befund C: Post-Rezept für anderen Charakter und Post-Wertvolles bleiben möglich", f.some((x) => x.title === "Rezept: Post-Trank" && /Alchemist/.test(x.reason)) && f.some((x) => x.rule === "valuables" && x.where.container === "mail"), titles(f));
  normal.clean("Befund C, Gegenprobe");
}


// ---------------------------------------------------------------------------
// Letzte Runde: Punkte 1 bis 3
// ---------------------------------------------------------------------------

// Punkt 1: angelegtes Stück Bewertung 0, neues über 0
function korrekturE1_WertlosesAngelegtes(env) {
  env.boot();
  env.advance(2);
  env.exec(`
    local d = Mock.defineItem
    d(1084, { name = "Weiße Brust", quality = 1, ilvl = 20, minLevel = 1, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 3 })
    d(1087, { name = "Lederbrust +6", quality = 2, ilvl = 18, minLevel = 1, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 2, stats = { ITEM_MOD_AGILITY_SHORT = 6 } })
    Mock.world.equipped[5] = 1084
    Mock.put(1, 3, 1087, 1)
  `);
  env.fire("PLAYER_EQUIPMENT_CHANGED", 5);
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  const f = byRule(findAll(env).finds, "gearUpgrade").find((x) => x.title === "Lederbrust +6");
  ok("E1: wertloses Angelegtes, neues mit Bewertung: Fund ohne Prozentangabe und mit eigenem Satz",
    f && /bringt dir als Jäger nichts, dieses schon/.test(f.reason) && !/%/.test(f.reason) && f.score === 70, f && f.reason + " " + f.score);
  env.exec("ns.setLanguage('en')");
  const en = byRule(findAll(env).finds, "gearUpgrade").find((x) => x.title === "Lederbrust +6");
  ok("E1: der Satz steht auch auf Englisch da", en && /does nothing for you as a hunter/.test(en.reason), en && en.reason);
  env.clean("E1");
}

// Punkt 2: leerer Platz immer, nur das beste Stück je Platz
function korrekturE2_LeererPlatzBestes(env) {
  env.boot();
  env.advance(2);
  env.exec(`
    local d = Mock.defineItem
    local AGI = "ITEM_MOD_AGILITY_SHORT"
    d(1101, { name = "Haube ohne Werte A", quality = 1, ilvl = 25, minLevel = 1, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 3 })
    d(1102, { name = "Haube ohne Werte B", quality = 1, ilvl = 30, minLevel = 1, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 3 })
    d(1103, { name = "Haube mit Werten", quality = 2, ilvl = 20, minLevel = 1, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 3, stats = { [AGI] = 5 } })
    d(1111, { name = "Ring 3", quality = 2, ilvl = 20, minLevel = 1, equipLoc = "INVTYPE_FINGER", classID = 4, subclassID = 0, stats = { [AGI] = 3 } })
    d(1112, { name = "Ring 2", quality = 2, ilvl = 20, minLevel = 1, equipLoc = "INVTYPE_FINGER", classID = 4, subclassID = 0, stats = { [AGI] = 2 } })
    d(1113, { name = "Ring 1", quality = 2, ilvl = 20, minLevel = 1, equipLoc = "INVTYPE_FINGER", classID = 4, subclassID = 0, stats = { [AGI] = 1 } })
    Mock.world.equipped[1] = nil
    Mock.put(1, 3, 1101, 1)
  `);
  env.fire("PLAYER_EQUIPMENT_CHANGED", 1);
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  let gear = byRule(findAll(env).finds, "gearUpgrade");
  const head = (g) => g.filter((x) => /^Haube/.test(x.title)).map((x) => x.title);
  same("E2: Jäger, leerer Platz, tragbares Stück mit Bewertung 0: wird gemeldet", head(gear), ["Haube ohne Werte A"]);
  ok("E2: der Satz sagt, dass der Platz leer ist", /noch leer/.test(gear.find((x) => x.title === "Haube ohne Werte A").reason));
  env.exec("Mock.put(1, 4, 1102, 1) Mock.put(1, 5, 1103, 1)");
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  gear = byRule(findAll(env).finds, "gearUpgrade");
  same("E2: mehrere Stücke für denselben leeren Platz: nur das beste (höchste Bewertung)", head(gear), ["Haube mit Werten"]);
  env.exec("Mock.removeItem(1, 5)");
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  gear = byRule(findAll(env).finds, "gearUpgrade");
  same("E2: bei Gleichstand der Bewertung (beide 0) gewinnt die höhere Gegenstandsstufe", head(gear), ["Haube ohne Werte B"]);
  // belegter Platz: nur das beste Stück
  env.exec("Mock.world.equipped[1] = 1003 Mock.removeItem(1, 3) Mock.removeItem(1, 4) Mock.put(1, 3, 1051, 1) Mock.put(1, 4, 1052, 1) Mock.defineItem(1051, { name = 'Lederhaube', quality = 2, ilvl = 30, minLevel = 1, equipLoc = 'INVTYPE_HEAD', classID = 4, subclassID = 2, stats = { ITEM_MOD_AGILITY_SHORT = 9, ITEM_MOD_STAMINA_SHORT = 6 } }) Mock.defineItem(1052, { name = 'Kettenhaube', quality = 2, ilvl = 30, minLevel = 1, equipLoc = 'INVTYPE_HEAD', classID = 4, subclassID = 3, stats = { ITEM_MOD_AGILITY_SHORT = 8, ITEM_MOD_STAMINA_SHORT = 6 } })");
  env.fire("PLAYER_EQUIPMENT_CHANGED", 1);
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  gear = byRule(findAll(env).finds, "gearUpgrade");
  same("E2: belegter Platz: nur das beste von zwei besseren Stücken", gear.filter((x) => /haube$/.test(x.title)).map((x) => x.title), ["Lederhaube"]);
  // Doppelplatz: höchstens zwei
  env.exec("Mock.put(1, 5, 1111, 1) Mock.put(1, 6, 1112, 1) Mock.put(1, 7, 1113, 1)");
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  gear = byRule(findAll(env).finds, "gearUpgrade");
  same("E2: Doppelplatz (zwei Ringe): höchstens zwei, die besten", gear.filter((x) => /^Ring/.test(x.title)).map((x) => x.title).sort(), ["Ring 2", "Ring 3"]);
  env.clean("E2");
}

// Punkt 3: Hinweis "gebunden unbekannt" einmal und zentral
function korrekturE3_HinweisZentral(env) {
  env.boot({ opts: { noBound: true } });
  env.advance(2);
  prepareTreasures(env);
  const { states } = findAll(env);
  const bound = states.filter((s) => s.reasonKey === "hintBoundUnknown");
  same("E3: der Hinweis steht genau einmal in den Zuständen, als eigener Eintrag", bound.map((s) => s.id), ["bound"]);
  same("E3: Wertvolles behält seinen eigenen Hinweis (Auctionator)", states.find((s) => s.id === "valuables").reasonKey, "hintNoAuctionator");
  env.slash("/waymark");
  const hints = env.ev("ns.Hub.ui.hints:GetText()");
  const count = (re) => (hints.match(re) || []).length;
  same("E3: im Fenster steht der Hinweis genau einmal, der Auctionator-Hinweis auch", [count(/Ich kann gerade nicht erkennen/g), count(/Auctionator käme/g)], [1, 1]);
  const lines = hints.split("\n");
  same("E3: der Hinweisbereich zeigt jeden Text höchstens einmal", new Set(lines).size, lines.length);
  env.clean("E3");
}

// ---------------------------------------------------------------------------
// Plan: welcher Ablauf in welcher Variante
// ---------------------------------------------------------------------------

const BOTH = ["modern", "alt"];
const PLAN = [
  [ablauf01Start, BOTH],
  [ablauf02BankPost, BOTH],
  [ablauf06Kampf, BOTH],
  [ablauf07FehlendeTeile, BOTH],
  [ablauf07ItemDetailsNil, BOTH],
  [ablauf08FastNichts, ["nothing"]],
  [ablauf09GeheimeWerte, BOTH],
  [ablauf11Sprachen, BOTH],
  [zusatzCompat, BOTH],
  [zusatzBerufeWege, BOTH],
  [zusatzBerufsfenster, BOTH],
  [zusatzDaten, BOTH],
  [zusatzSlash, BOTH],
  [zusatzSafe, BOTH],
  [ablauf03Regeln, BOTH],
  [ablauf04ZweiterCharakter, BOTH],
  [ablauf05Ausblenden, BOTH],
  [ablauf07PreiseUndRezepte, BOTH],
  [ablauf07RegelFehler, BOTH],
  [zusatzEngineKampf, BOTH],
  [zusatzTexte, BOTH],
  [ablauf10Fenster, [...BOTH, "nothing"]],
  [zusatzMinikarte, BOTH],
  [ablauf11Fenstertexte, BOTH],
  [ablauf09GeheimeWerteFenster, BOTH],
  [zusatzMockMethoden, BOTH],
  [korrektur01Bewertung, BOTH],
  [korrektur09Waffen, BOTH],
  [korrektur02Erreichbar, BOTH],
  [korrektur03Sprache, BOTH],
  [korrektur04LeereListen, BOTH],
  [korrektur05Rezepte, BOTH],
  [korrektur11AlteDaten, BOTH],
  [korrektur10Veraltet, BOTH],
  [korrektur12Meldungen, BOTH],
  [korrekturKampfReihenfolge, BOTH],
  [korrekturGeheimeFlags, BOTH],
  [korrekturFenster, BOTH],
  [korrekturFenster2, BOTH],
  [korrekturA_NeuesStueckNull, BOTH],
  [korrekturD_NichtGeladenOderOhneWerte, BOTH],
  [korrekturB_Tooltip, BOTH],
  [korrekturC_GebundenUnbekannt, BOTH],
  [korrekturE1_WertlosesAngelegtes, BOTH],
  [korrekturE2_LeererPlatzBestes, BOTH],
  [korrekturE3_HinweisZentral, BOTH],
];

zusatzStatisch();
korrektur13Zeitgeber();

for (const [flow, variants] of PLAN) {
  for (const variant of variants) {
    context = { variant, flow: flow.name };
    try {
      flow(new Env(variant));
    } catch (error) {
      ok(`Ablauf bricht nicht ab`, false, String(error.message).split("\n")[0]);
    }
  }
}

// ---------------------------------------------------------------------------
// Geschützt aufgerufene, aber unbekannte Methoden: nur diese Erlaubnisliste ist in Ordnung
// (Methoden, die es je nach Spielfassung geben kann oder nicht; mit Begründung)
// ---------------------------------------------------------------------------

const PROTECTED_UNKNOWN_ALLOWED = [
  // ["Frame-Art:Methode", "Begründung"],
];

context = { variant: "statisch", flow: "Abschluss: geschützt-unbekannte Methoden" };
const protectedUnknown = new Set();
for (const e of allEnvs) for (const label of e.ev("Mock.unknownProtected")) protectedUnknown.add(label);
same("geschützt aufgerufene, unbekannte Methoden entsprechen genau der Erlaubnisliste", [...protectedUnknown].sort(), PROTECTED_UNKNOWN_ALLOWED.map((e) => e[0]).sort());

// ---------------------------------------------------------------------------
// Ergebnis
// ---------------------------------------------------------------------------

let totalChecks = 0;
let totalFailures = 0;
for (const [variant, { checks, failures: f }] of Object.entries(counts)) {
  console.log(`Variante ${variant}: ${checks} Prüfpunkte, ${f} Fehler`);
  totalChecks += checks;
  totalFailures += f;
}
console.log(`${totalChecks} Prüfpunkte, ${totalFailures} Fehler`);
process.exit(totalFailures > 0 ? 1 : 0);
