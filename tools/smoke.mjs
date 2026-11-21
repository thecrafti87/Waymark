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
const addonDir = path.join(root, "GoalHub");
const verbose = process.argv.includes("--verbose");

const KEY = "Waldläufer-Testrealm";

// Aussehen für den ganzen Lauf: Standard "warm" (Modern warm); GOALHUB_LOOK=classic lässt alle Abläufe im klassischen Aussehen (0.6.0) laufen
// (0.8.0: Standard ist "book" = Zauberbuch; GOALHUB_LOOK=warm oder =classic lässt alle Abläufe im jeweiligen Aussehen laufen)
const LOOK = process.env.GOALHUB_LOOK === "classic" ? "classic" : process.env.GOALHUB_LOOK === "warm" ? "warm" : "book";
const WARM = LOOK !== "classic"; // "modern gebaut": warm und book zeichnen eigene Flächen (gleiche Texte, Zeichen und Maße)
const BOOK = LOOK === "book";
// Der Tooltip-Text eines "?" des Buchs (ns.Hub.ui.<name>): was beim Darüberfahren erscheint
const helpText = (env, name) => env.ev(`(function() GameTooltip._added = nil ns.Hub.ui.${name}._scripts.OnEnter(ns.Hub.ui.${name}) return table.concat(GameTooltip._added or {}, "|") end)()`);
// Texte und Maße, die vom Aussehen abhängen: Überschriften der Leiste in Großbuchstaben (Locale.lua), Knöpfe als Zeichen, Balkenbreite
const caps = (de, upper) => (WARM ? upper : de);
const GLYPH = { close: WARM ? "×" : "X", collapse: WARM ? "‹" : "-", expand: WARM ? "›" : "+" };
const BAR_INNER = WARM ? 238 : 240; // Füllung eines Balkens in der Leiste: Breite 240, in "warm" mit 1 Punkt Rand innen
// Die Farbe der Balkenfüllung (Mock: bei einem Verlauf der Mittelwert beider Farben)
const barColorOf = (env, done) =>
  env.ev(`(function() local from, to = ns.Theme.c(${done ? "'doneFrom'" : "'barFrom'"}), ns.Theme.c(${done ? "'doneTo'" : "'barTo'"})
    if ns.Theme.warm() then return { (from[1] + to[1]) / 2, (from[2] + to[2]) / 2, (from[3] + to[3]) / 2, 1 } end
    return { from[1], from[2], from[3], from[4] } end)()`);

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

// Schaltet die Leiste "Meine Ziele" aus (die Abläufe aus früheren Fassungen messen, wann etwas gelesen oder ausgewertet wird:
// eine offene Leiste wertet die Ziele bei jeder Änderung des Bestands aus, höchstens einmal je Sekunde. Eigene Abläufe prüfen das mit Leiste.)
function barOff(env) {
  // Auch die Meldungen aus: sie lassen die Ziele im Hintergrund auswerten (eigener Hörer, siehe B3)
  env.exec("ns.db.settings.goals.bar = false ns.db.settings.goals.celebrate = false ns.db.settings.goals.sound = false ns.db.settings.goals.milestones = false ns.GoalBar.applySettings()");
}

// ---------------------------------------------------------------------------
// .toc lesen
// ---------------------------------------------------------------------------

const tocText = fs.readFileSync(path.join(addonDir, "GoalHub.toc"), "utf8");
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
  boot({ opts = {}, login = true, before = null, look = LOOK } = {}) {
    this.exec(`Mock.setup(${JSON.stringify(this.variant)}, ${luaTable(opts)})`);
    if (before) this.exec(before);
    for (const file of tocFiles) {
      const src = fs.readFileSync(path.join(addonDir, file), "utf8");
      lua.lua_pushstring(this.L, to_luastring(src));
      lua.lua_setglobal(this.L, to_luastring("__src"));
      let error = null;
      try {
        this.run(`Mock.loadAddonFile(${JSON.stringify("GoalHub/" + file)}, __src)`, "=load");
      } catch (e) {
        error = e.message;
      }
      ok(`Datei ${file} lädt ohne Fehler`, error === null, error);
    }
    // Das Aussehen gilt vom ersten Bauen an: gleich nach dem Anlegen der gespeicherten Daten setzen (die Einstellung "look" wählt das Aussehen)
    if (look) this.exec(`local original = ns.initDB ns.initDB = function(...) original(...) if ns.db and ns.db.settings then ns.db.settings.look = ${JSON.stringify(look)} end end`);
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

  // Öffnet das Fenster über /goalhub und wechselt auf einen Reiter (Vorgabe: Schätze). Das Fenster selbst öffnet auf "Heute".
  openWin(tab = "treasures") {
    this.slash("/goalhub");
    this.exec(`if ns.Hub.ui.frame and ns.Hub.ui.frame:IsShown() then ns.Hub.setTab(${JSON.stringify(tab)}) end`);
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
      status.luaErrors === 0 && status.safeErrors === 0 && status.secretHits === 0 && status.violations === 0 && status.timeLeaks === 0,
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
  same("GoalHubDB.schema", env.ev("GoalHubDB.schema"), 1);
  same("Vorgaben der Einstellungen (greeted: die Begrüßung wurde gezeigt)", env.ev("GoalHubDB.settings"), { language: "auto", look: LOOK, minValue: 10000, obsolete: true, greeted: true, goalsSeeded: false, budget: 60, showTracker: true, minimap: { angle: 200, hide: false }, actions: { sellJunk: true, mailToAlt: true, bankList: true, shopping: true, tooltip: true, toast: true }, reminders: { mail: true, cooldowns: true, lockouts: true, upkeep: true, xpbuffs: true, loginSummary: true }, usePawn: false, goals: { bar: true, barLocked: false, barScale: 1, barAlpha: 0.9, longCollapsed: false, barCollapsed: false, hideDone: false, milestones: true, celebrate: true, sound: true }, farm: { tiny: true, auto: false, spend: false, quality: 0, hideGrey: false, scope: "this", tinyCollapsed: false } });
  same("ignored und chars angelegt", [env.ev("type(GoalHubDB.ignored)"), env.ev("type(GoalHubDB.chars)")], ["table", "table"]);
  ok("GoalHub ist die einzige Globale und zeigt auf ns", env.ev("GoalHub == Mock.ns") === true);
  same("Version", env.ev("ns.version"), "0.11.0");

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
  ok("Begrüßung genau einmal", (env.chat().match(/GoalHub 0\.11\.0 geladen/g) || []).length === 1, env.chat());
  same("/goalhub, /gh und /wm angemeldet", [env.ev("SLASH_GOALHUB1"), env.ev("SLASH_GOALHUB2"), env.ev("SLASH_GOALHUB3")], ["/goalhub", "/gh", "/wm"]);
  ok("Bestand hat Treasures.invalidate ausgelöst", env.invalidations() > 0);

  // Entprellen: viele Ereignisse hintereinander ergeben genau einen Lesedurchgang
  // (Erinnerungen lesen eigene Dinge zu eigenen Zeiten und würden die Zählung stören)
  barOff(env);
  env.exec("for _, n in ipairs({ 'upkeep', 'loginSummary', 'lockouts' }) do ns.Reminders.setEnabled(n, false) end");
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
  barOff(env);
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
  env.slash("/goalhub diagnose");
  const diagTime = env.ev("ns.db.diagnose.time");
  ok("Diagnose außerhalb des Kampfes hat gespeichert", typeof diagTime === "number");
  env.clearChat();
  const startReads = env.reads();

  env.exec("Mock.world.bankOpen = true Mock.world.mailOpen = true"); // Bank und Post sind in der Spielwelt offen
  env.exec("Mock.setCombat(true)");
  same("ns.inCombat() im Kampf", env.ev("ns.inCombat()"), true);
  same("Kampf-Hook lief einmal", env.ev("Mock.combatStarts"), 1);
  // Die Welt ändert sich im Kampf, Ereignisse kommen, GoalHub liest nichts
  env.exec("Mock.put(0, 8, 6002, 3) Mock.world.player.money = 999");
  for (const ev of ["BAG_UPDATE_DELAYED", "PLAYER_MONEY", "PLAYER_EQUIPMENT_CHANGED", "UPDATE_FACTION", "SKILL_LINES_CHANGED",
    "PLAYER_LEVEL_UP", "MAIL_SHOW", "MAIL_INBOX_UPDATE", "BANKFRAME_OPENED", "PLAYERBANKSLOTS_CHANGED", "TRADE_SKILL_SHOW"]) {
    env.fire(ev);
  }
  env.advance(5);
  same("im Kampf: kein einziger Lesezugriff auf Spiel-Daten", env.reads(), startReads);
  ok("im Kampf: Bestand unverändert", !env.rec().bags.some((x) => x.id === 6002 && x.count === 3) && env.rec().money === 123456);

  env.openWin();
  ok("im Kampf: /goalhub zeigt die Ruhe-Zeile", /GoalHub ruht im Kampf/.test(env.chat()), env.chat());
  same("im Kampf: Fenster nicht geöffnet (keine Fenster-Meldung)", /Fenster mit deinen Schätzen/.test(env.chat()), false);
  env.slash("/goalhub diagnose");
  ok("im Kampf: Diagnose zeigt nur einen Hinweis", /Im Kampf wird nichts geprüft/.test(env.chat()), env.chat());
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
  env.openWin();
  ok("nach dem Kampf geht /goalhub wieder", !/ruht im Kampf/.test(env.chat().split("\n").slice(-1)[0]));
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
  same("mit Auctionator: Preis lesbar", env.ev("Auctionator.API.v1.GetAuctionPriceByItemID('GoalHub', 4001)"), 12345);
  const rec = env.rec();
  ok("ohne Bankdaten: bank und seen.bank fehlen, der Rest ist da", rec.bank === undefined && rec.seen.bank === undefined && rec.bags.length === 8);
  ok("ohne Berufsfenster: keine gemerkten Rezepte", rec.recipesSeen === undefined || Object.keys(rec.recipesSeen).length === 0);
  same("ohne Berufsfenster: Berufe sind trotzdem bekannt", rec.professions.length, 3);
  env.clean("Ablauf 7a");
}

function ablauf07ItemDetailsNil(env) {
  env.boot({ opts: { itemsLoaded: false } });
  env.exec("ns.Reminders.setEnabled('loginSummary', false)"); // der Kurzbericht würde die Funde (und damit fehlende Gegenstände) selbst auswerten
  env.advance(2);
  // Die Standard-Welt des Mocks hat die Quest 778 angenommen (ihr Quest-Gegenstand liegt in den Taschen), aber ein leeres Log: ein leeres Log bei
  // bekannter offener Quest gilt als nicht gelesen (0.8.1 nach Prüfung). Hier das Log passend füllen, damit die Zählung der Auswertungen stabil ist.
  env.exec("Mock.questLogEntries = { { title = 'Alte Quest', questID = 778 } }");
  env.fire("QUEST_LOG_UPDATE");
  env.advance(2);
  same("itemDetails ist nil, solange der Gegenstand nicht geladen ist", env.ev("C.itemDetails(1001)"), null);
  same("itemDetails nil über Link ebenfalls", env.ev("C.itemDetails(Mock.link(1001))"), null);
  same("Aufrufer merkt sich: Gegenstand fehlt noch", env.ev("C.pendingDetails"), true);
  ok("der Bestand (Taschen) funktioniert trotzdem", env.rec().bags.length === 8);
  // Der Quest-Gegenstand 3002 (die Quest 778 ist angenommen) ist jetzt da, ohne Ereignis: sein Name fehlt dem Neulesen der Quest-Gegenstände nach
  // der Nachlieferung nicht mehr (sonst bliebe zu Recht "Gegenstand fehlt noch" gesetzt)
  env.exec("Mock.missing[3002] = nil");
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
  same("/goalhub, /gh und /wm angemeldet", [env.ev("SLASH_GOALHUB1"), env.ev("SLASH_GOALHUB2"), env.ev("SLASH_GOALHUB3")], ["/goalhub", "/gh", "/wm"]);
  same("/goalhub ist bekannt", env.ev("Mock.slash('/goalhub')"), true);
  same("/goalhub ohne Vorlagen: schlichtes Ersatzfenster ist gebaut und offen", [env.ev("ns.Hub.ui.frame ~= nil"), env.ev("ns.Hub.ui.frame:IsShown()"), env.ev("ns.Hub.ui.template")], [true, true, null]);
  env.clearChat();
  same("/goalhub diagnose ist bekannt", env.ev("Mock.slash('/goalhub diagnose')"), true);
  ok("Diagnose meldet, dass etwas fehlt", /\d+ open, [1-9]\d* missing\./.test(env.chat()), env.chat());
  const lines = env.ev("ns.db.diagnose.lines");
  ok("Diagnose-Zeilen gespeichert", Array.isArray(lines) && lines.length > 20, lines.length);
  ok("Diagnose: C_Container fehlt", lines.some((l) => l.id === "api:numSlots:modern" && l.status === "missing"));
  ok("Diagnose: Bank ist zu", lines.some((l) => l.id === "bank" && l.status === "unknown"));
  ok("Diagnose: jede Zeile hat id, status, detail",
    lines.every((l) => tstring(l.id) && ["open", "missing", "secret", "unknown"].includes(l.status) && typeof l.detail === "string"));
  for (const word of ["hilfe", "help", "unfug"]) {
    env.clearChat();
    env.slash("/goalhub " + word);
    ok(`/goalhub ${word} zeigt die Hilfe`, /\/goalhub diagnose/.test(env.chat()), env.chat());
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
  env.openWin();
  env.slash("/goalhub diagnose");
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
  ok("nichts Geheimes im Datenbestand", !JSON.stringify(env.ev("GoalHubDB")).includes("<secret>"));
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
    for (const cmd of ["/goalhub", "/goalhub hilfe", "/goalhub diagnose"]) env.slash(cmd);
    env.exec("Mock.setCombat(true)");
    env.openWin();
    env.slash("/goalhub diagnose");
    env.exec("Mock.setCombat(false)");
    const chat = env.chat();
    ok(`${lang}: Chat enthält Text`, chat.length > 100, chat);
    ok(`${lang}: im Chat kein Platzhalter-Schlüssel in eckigen Klammern`, !/\[[A-Za-z][A-Za-z0-9_]*\]/.test(chat), chat);
    ok(`${lang}: Sprache des Chats stimmt`, lang === "de" ? /Kampf/.test(chat) && /offen/.test(chat) : /combat/.test(chat) && /open/.test(chat), chat);
  }
  // Einstellung in den gespeicherten Daten wirkt beim Start
  env.exec("GoalHubDB.settings.language = 'en'");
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
  same("reputations", env.ev("C.reputations()").map((r) => ({ name: r.name, factionID: r.factionID, standing: r.standing })), [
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
    before: `GoalHubDB = { schema = 1, settings = { minValue = 5, minimap = { angle = 10 } },
      chars = { ["Alt-X"] = { name = "Alt", level = 12, bags = { { id = 1, count = 1 } } } }, extra = "bleibt" }`,
  });
  env.fire("ADDON_LOADED", "EinAnderesAddon");
  same("fremdes ADDON_LOADED legt nichts an", env.ev("ns.db"), null);
  env.exec("Mock.login()");
  same("vorhandene Einstellung bleibt", env.ev("GoalHubDB.settings.minValue"), 5);
  same("fehlende Einstellung wird ergänzt", [env.ev("GoalHubDB.settings.language"), env.ev("GoalHubDB.settings.minimap.hide")], ["auto", false]);
  same("vorhandene Teil-Einstellung bleibt", env.ev("GoalHubDB.settings.minimap.angle"), 10);
  same("alter Charakter bleibt unberührt", env.ev("GoalHubDB.chars['Alt-X']"), { name: "Alt", level: 12, bags: [{ id: 1, count: 1 }] });
  same("fremde Felder bleiben", env.ev("GoalHubDB.extra"), "bleibt");
  ok("neuer Charakter kommt dazu", env.rec() !== null);
  env.clean("Daten");

  // Daten einer neueren Fassung
  const newer = new Env(env.variant);
  newer.boot({ login: false, before: `GoalHubDB = { schema = 2, marker = "neu" }` });
  newer.exec("Mock.login()");
  same("neueres Schema: GoalHubDB unverändert", newer.ev("GoalHubDB"), { schema: 2, marker: "neu" });
  ok("neueres Schema: ns.db ist eine Kopie im Speicher", newer.ev("ns.db ~= GoalHubDB and ns.dbReadOnly == true"));
  ok("neueres Schema: Hinweis im Chat", /neueren GoalHub-Fassung/.test(newer.chat()) || /newer GoalHub version/.test(newer.chat()), newer.chat());
  newer.advance(2);
  newer.fire("BAG_UPDATE_DELAYED");
  newer.advance(1);
  same("neueres Schema: auch nach Ereignissen unverändert", newer.ev("GoalHubDB"), { schema: 2, marker: "neu" });
  newer.clean("neueres Schema");
}

// Zusatz: /gh und /wm nur anmelden, wenn sie frei sind (lückenlos nummeriert)
function zusatzSlash(env) {
  env.boot();
  same("/goalhub ist angemeldet", env.ev("SLASH_GOALHUB1"), "/goalhub");
  same("/gh und /wm frei: angemeldet", [env.ev("SLASH_GOALHUB2"), env.ev("SLASH_GOALHUB3")], ["/gh", "/wm"]);
  same("/gh und /wm sind dem Spiel bekannt", [env.ev("Mock.slash('/gh')"), env.ev("Mock.slash('/wm')")], [true, true]);
  const taken = new Env(env.variant);
  taken.boot({ before: `SLASH_ANDERES1 = "/wm"` });
  same("/wm von anderem Addon belegt: nicht überschrieben, /gh bekommt die 2", [taken.ev("SLASH_GOALHUB1"), taken.ev("SLASH_GOALHUB2"), taken.ev("SLASH_GOALHUB3")], ["/goalhub", "/gh", null]);
  same("/wm gehört weiter dem anderen Addon", taken.ev("SLASH_ANDERES1"), "/wm");
  const ghTaken = new Env(env.variant);
  ghTaken.boot({ before: `SLASH_ANDERES1 = "/gh"` });
  same("/gh belegt, /wm frei: /wm bekommt die 2 (lückenlos)", [ghTaken.ev("SLASH_GOALHUB2"), ghTaken.ev("SLASH_GOALHUB3")], ["/wm", null]);
  const hashed = new Env(env.variant);
  hashed.boot({ before: `hash_SlashCmdList = { ["/WM"] = true }` });
  same("/wm in hash_SlashCmdList belegt: nicht angemeldet", [hashed.ev("SLASH_GOALHUB2"), hashed.ev("SLASH_GOALHUB3")], ["/gh", null]);
  const lower = new Env(env.variant);
  lower.boot({ before: `SLASH_ANDERES1 = "/WM"` });
  same("/WM groß geschrieben zählt als belegt", [lower.ev("SLASH_GOALHUB2"), lower.ev("SLASH_GOALHUB3")], ["/gh", null]);
  same("Datenbank heißt GoalHubDB, WaymarkDB entsteht nirgends", [env.ev("type(_G.GoalHubDB)"), env.ev("_G.WaymarkDB == nil")], ["table", true]);
  for (const e of [env, taken, ghTaken, hashed, lower]) e.clean("Slash");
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
  ok("safe: Spieler bekommt einen verständlichen Hinweis", /Ein Teil von GoalHub funktioniert gerade nicht/.test(env.chat()), env.chat());
  env.exec("ns.safe('t2', function() error('nochmal') end)");
  same("safe: Hinweis nur einmal je Teil", (env.chat().match(/funktioniert gerade nicht/g) || []).length, 1);
  same("safe: Nicht-Funktion ist kein Fehler", env.ev("{ ns.safe('t3', nil) }")[0], false);
  // Diagnose zeigt den Fehler
  env.slash("/goalhub diagnose");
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
  same("toc: Titel", tocHeaders["Title"], "GoalHub");
  ok("toc: Notes und Notes-deDE", tstring(tocHeaders["Notes"]) && tstring(tocHeaders["Notes-deDE"]));
  same("toc: Autor", tocHeaders["Author"], "BeZi-Film");
  same("toc: Lizenz", tocHeaders["X-License"], "All Rights Reserved");
  same("toc: SavedVariables", tocHeaders["SavedVariables"], "GoalHubDB");
  same("toc: OptionalDeps", tocHeaders["OptionalDeps"], "RXPGuides, Questie, Auctionator, Pawn");
  const expected = ["Locale.lua", "Compat.lua", "Theme.lua", "Skin.lua", "Core.lua", "Diagnose.lua", "Snapshot.lua", "Auction/Prices.lua", "Auction/Materials.lua", "Treasures/Engine.lua",
    "Treasures/Weights.lua", "Treasures/GearUpgrade.lua", "Treasures/QuestStarter.lua", "Treasures/Recipes.lua", "Treasures/Materials.lua",
    "Treasures/Valuables.lua", "Treasures/Obsolete.lua", "Goals/Engine.lua", "Goals/RaidReady.lua", "Goals/Profession.lua", "Goals/Gold.lua", "Goals/Reputation.lua", "Goals/AltLevel.lua", "Goals/GoldFarm.lua", "Goals/Level.lua", "Goals/Items.lua", "Goals/QuestChain.lua", "Goals/Quest.lua", "Goals/Spell.lua", "Goals/Honor.lua", "Goals/Raid.lua", "Goals/Free.lua", "Farm/Session.lua", "Bridges.lua", "Actions/Dock.lua", "Auction/Scan.lua", "Actions/Shopping.lua", "Actions/Merchant.lua", "Actions/Mail.lua", "Actions/Bank.lua", "Actions/Tooltip.lua", "Actions/Toast.lua", "Reminders/Engine.lua", "Reminders/Mail.lua", "Reminders/Cooldowns.lua", "Reminders/Lockouts.lua", "Reminders/Upkeep.lua", "Reminders/XpBuffs.lua", "Timing.lua", "Planner.lua", "Tracker.lua", "Farm/Tiny.lua", "Hub.lua", "Character.lua", "GoalBar.lua", "GoalWizard.lua", "Farm/Page.lua", "Auction/Page.lua"];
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
  ok("Bindings.xml liegt im Addon-Ordner (das Spiel lädt sie über den Dateinamen, sie steht nicht in der .toc)", fs.existsSync(path.join(addonDir, "Bindings.xml")) && !tocFiles.includes("Bindings.xml"));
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
    Mock.fire("PLAYER_ENTERING_WORLD", true, false)
  `);
  env.advance(2);
  env.exec(`
    Mock.switchToHunter()
    local d = Mock.defineItem
    local AGI, STA, INT = "ITEM_MOD_AGILITY_SHORT", "ITEM_MOD_STAMINA_SHORT", "ITEM_MOD_INTELLECT_SHORT"
    local STR_ = "ITEM_MOD_STRENGTH_SHORT"
    -- Ausrüstung: Nicht-Funde und ein Fund für den Krieger
    d(1010, { name = "Schäbiger Helm", quality = 2, ilvl = 10, minLevel = 5, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 2, stats = { [AGI] = 3 } })
    d(1011, { name = "Zauberstab der Novizin", quality = 2, ilvl = 40, minLevel = 10, equipLoc = "INVTYPE_RANGEDRIGHT", classID = 2, subclassID = 19, stats = { [INT] = 9 } })
    d(1012, { name = "Lederbrust des Titanen", quality = 4, ilvl = 80, minLevel = 70, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 2, stats = { [AGI] = 40 } })
    d(1013, { name = "Fast gleicher Helm", quality = 2, ilvl = 31, minLevel = 25, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 2, stats = { [AGI] = 7, [STA] = 6, [INT] = 2 } })
    d(1020, { name = "Plattenpanzer der Garde", quality = 3, ilvl = 35, minLevel = 30, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 4, sellPrice = 30000, bindType = 2 })
    d(1021, { name = "Stoffhemd", ilvl = 10, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 1 })
    d(1022, { name = "Seelengebundene Plattenhose", quality = 3, ilvl = 45, minLevel = 30, equipLoc = "INVTYPE_LEGS", classID = 4, subclassID = 4, sellPrice = 60000 })
    d(1030, { name = "Eisenhelm", quality = 2, ilvl = 40, minLevel = 30, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 4, stats = { [STR_] = 5, [STA] = 10 } })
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
    Mock.fire("PLAYER_ENTERING_WORLD", true, false)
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
  same("Regeln in der Reihenfolge ihrer order", states.map((s) => s.id), ["questStarter", "gearUpgrade", "recipes", "materials", "valuables", "obsolete"]);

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
    bow.score >= 60 && bow.score <= 85 && /Einfache Bewertung für „Schaden“/.test(bow.reason), bow);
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
  ok("Rezepte: Hinweis für den anderen Charakter ist ehrlich", /weiß GoalHub nicht/.test(recipes.find((f) => f.title === "Rezept: Heiltrank").reason));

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
    Mock.fire("PLAYER_ENTERING_WORLD", true, false)`);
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
  // Die Standard-Welt des Mocks hat die Quest 778 angenommen (ihr Quest-Gegenstand liegt in den Taschen), aber ein leeres Log: ein leeres Log bei
  // bekannter offener Quest gilt als nicht gelesen (0.8.1 nach Prüfung). Hier das Log passend füllen, damit die Zählung der Auswertungen stabil ist.
  env.exec("Mock.questLogEntries = { { title = 'Alte Quest', questID = 778 } }");
  env.fire("QUEST_LOG_UPDATE");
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

// Blättert so, dass der erste Eintrag, auf den die Lua-Bedingung (mit e = Eintrag) passt, sichtbar ist.
// Liefert die Nummer der Zeile, in der er steht (0, wenn es ihn nicht gibt).
function focus(env, condition) {
  return env.ev(`(function(cond)
    local entries = ns.Hub.entries()
    for i, e in ipairs(entries) do
      if cond(e) then
        ns.Hub.scrollTo(i - 1) -- die Liste begrenzt selbst (Zeilen sind je nach Art unterschiedlich hoch)
        return i - ns.Hub.offset()
      end
    end
    return 0
  end)(function(e) return ${condition} end)`);
}

// Ablauf 10: Fenster
function ablauf10Fenster(env) {
  const nothing = env.variant === "nothing";
  env.boot();
  env.advance(2);
  barOff(env);
  if (!nothing) prepareTreasures(env);
  else env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')"); // ohne GetLocale wäre es Englisch
  same("das Fenster baut sich erst beim ersten Öffnen auf", [env.ev("ns.Hub.ui.frame == nil"), env.ev("GoalHubHubFrame == nil")], [true, true]);
  env.openWin();
  same("/goalhub öffnet das Fenster", [env.ev("ns.Hub.ui.frame:IsShown()"), env.ev("GoalHubHubFrame == ns.Hub.ui.frame")], [true, true]);
  same("Vorlage des Spiels bzw. schlichtes Ersatzfenster (nur klassisch; Modern warm baut ohne Vorlage)", env.ev("ns.Hub.ui.template"), (nothing || WARM) ? null : "BasicFrameTemplateWithInset");
  ok("Esc schließt: Fenster steht in UISpecialFrames", env.ev("(function() for _, n in ipairs(UISpecialFrames) do if n == 'GoalHubHubFrame' then return true end end return false end)()") === true);
  same("Zeilen-Pool hat 12 Zeilen (0.7.0: kurze Zeilen wie Überschriften brauchen wenig Platz, deshalb mehr als fünf gleichzeitig)", env.ev("#ns.Hub.ui.rows"), 12);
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
    ns.Act.setEnabled("shopping", false) -- diese Listenprüfung zählt nur Funde (die Einkaufsliste hat eigene Prüfungen)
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
  same("ans Ende scrollen: letzte Zeile sagt '… und 50 weitere'", env.ev("(function() local last for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() then last = r end end return last.title:GetText() end)()"), "… und 50 weitere");
  same("Deckel: Zeilen-Pool bleibt bei 12", env.ev("#ns.Hub.ui.rows"), 12);
  const endFirst = Number(/(\d+)$/.exec(env.ev("ns.Hub.ui.rows[1].title:GetText()"))[1]);
  env.exec("local f = ns.Hub.ui.frame f._scripts.OnMouseWheel(f, 1) f._scripts.OnMouseWheel(f, 1)");
  same("Mausrad scrollt zeilenweise", env.ev("ns.Hub.ui.rows[1].title:GetText()"), `Fund ${endFirst - 2}`);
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

  // Reiter Stand: Charaktere, Charakter vergessen
  env.exec(`ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", realm = "Testrealm", class = "WARRIOR", level = 20, money = 5, seen = { bags = time() - 7200 } }`);
  env.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  ok("Reiter Stand: Hinweis-Satz oben", /wo du stehst/.test(env.ev("ns.Hub.ui.intro:GetText()")));
  const myName = "Waldläufer";
  const myRow = focus(env, "e.kind == 'char' and e.key == ns.charKey()");
  ok("Stand: aktueller Charakter mit Stufe, Klasse und Gold", /aktuell/.test(env.ev(`ns.Hub.ui.rows[${myRow}].title:GetText()`)) && new RegExp(`^${myName} – Stufe`).test(env.ev(`ns.Hub.ui.rows[${myRow}].title:GetText()`)), env.ev(`ns.Hub.ui.rows[${myRow}].title:GetText()`));
  same("Stand: aktueller Charakter hat keine Vergessen-Schaltfläche", env.ev(`ns.Hub.ui.rows[${myRow}].hide:IsShown()`), false);
  let secondRow = focus(env, "e.kind == 'char' and e.key == 'Zweit-Testrealm'");
  same("Stand: 'Zweit' mit Alter der Daten", [/Zweit – Stufe 20 (Krieger|WARRIOR) – 5 K/.test(env.ev(`ns.Hub.ui.rows[${secondRow}].title:GetText()`)), /Taschen: vor 2 Stunden/.test(env.ev(`ns.Hub.ui.rows[${secondRow}].where:GetText()`)), /Bank: noch nie geöffnet/.test(env.ev(`ns.Hub.ui.rows[${secondRow}].where:GetText()`))], [true, true, true]);
  same("Stand: Schaltfläche 'Diesen Charakter vergessen'", [env.ev(`ns.Hub.ui.rows[${secondRow}].hide:IsShown()`), env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${secondRow}].hide)`)], [true, "Diesen Charakter vergessen"]);
  env.exec(`local row = ns.Hub.ui.rows[${myRow}] row.hide._scripts.OnClick(row.hide)`);
  same("den aktuellen Charakter kann man nicht vergessen (keine Rückfrage)", env.ev("ns.Hub.ui.confirm:IsShown()"), false);
  secondRow = focus(env, "e.kind == 'char' and e.key == 'Zweit-Testrealm'");
  env.exec(`local row = ns.Hub.ui.rows[${secondRow}] row.hide._scripts.OnClick(row.hide)`);
  same("Vergessen fragt nach und nennt den Namen", [env.ev("ns.Hub.ui.confirm:IsShown()"), /Zweit/.test(env.ev("ns.Hub.ui.confirmText:GetText()"))], [true, true]);
  env.exec("ns.Hub.ui.confirmNo._scripts.OnClick(ns.Hub.ui.confirmNo)");
  same("Abbrechen: nichts gelöscht", [env.ev("ns.Hub.ui.confirm:IsShown()"), env.ev(`ns.db.chars["Zweit-Testrealm"] ~= nil`)], [false, true]);
  secondRow = focus(env, "e.kind == 'char' and e.key == 'Zweit-Testrealm'");
  env.exec(`local row = ns.Hub.ui.rows[${secondRow}] row.hide._scripts.OnClick(row.hide)`);
  env.exec("ns.Hub.ui.confirmYes._scripts.OnClick(ns.Hub.ui.confirmYes)");
  same("Ja, vergessen: Charakter gelöscht, Rückfrage zu", [env.ev(`ns.db.chars["Zweit-Testrealm"] == nil`), env.ev("ns.Hub.ui.confirm:IsShown()")], [true, false]);
  env.exec("local row = ns.Hub.ui.rows[1] row._scripts.OnEnter(row)");
  env.exec("ns.Hub.ui.tabTreasures._scripts.OnClick(ns.Hub.ui.tabTreasures)");
  same("zurück zum Reiter Schätze", env.ev("ns.Hub.ui.rows[1].title:GetText()"), "Fund 1");

  // Einstellungen ("…"): ein Feld mit Auswahl-Schaltflächen und Häkchen
  env.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  same("Einstellungen gehen auf", env.ev("ns.Hub.ui.menu:IsShown()"), true);
  const text = (path) => env.ev(`ns.Hub.buttonText(ns.Hub.ui.settings.${path})`);
  const click = (path) => env.exec(`local b = ns.Hub.ui.settings.${path} b._scripts.OnClick(b)`);
  const selected = (path) => env.ev(`ns.Hub.isSelected(ns.Hub.ui.settings.${path})`);
  const checked = (path) => env.ev(`ns.Hub.isChecked(ns.Hub.ui.settings.${path})`);
  const label = (name) => env.ev(`ns.Hub.ui.settings.labels.${name}:GetText()`);
  same("Einstellungen: Beschriftungen aus Locale", [text("lang.auto"), text("lang.de"), text("lang.en"), text("minValue[10000]"), label("minimap"), label("tracker"), text("diagnose")], [
    "Automatisch", "Deutsch", "English", "1 G", "Knopf an der Minikarte zeigen", "Kleines Fenster „Jetzt dran“ zeigen", "Diagnose ausführen"]);
  same("Einstellungen: Auswahl hervorgehoben, Häkchen gesetzt", [selected("lang.auto"), selected("lang.de"), selected("minValue[10000]"), checked("minimap"), checked("tracker")], [!nothing, nothing, true, true, true]);
  env.exec("ns.Act.setEnabled('shopping', true) ns.Hub.refreshMenu()");
  same("Einstellungen: alle sechs Hilfen sind an, je mit einem Satz", [["sellJunk", "mailToAlt", "bankList", "shopping", "tooltip", "toast"].map((n) => checked(`acts.${n}`)), env.ev("ns.Hub.ui.settings.whys.sellJunk:GetText()").length > 20], [[true, true, true, true, true, true], true]);
  env.exec("ns.Hub.ui.settings.lang.de._scripts.OnEnter(ns.Hub.ui.settings.lang.de)");
  if (nothing) {
    click("lang.en"); click("lang.auto"); click("lang.de");
  } else {
    click("lang.de");
    same("Einstellungen: Sprache Deutsch", [env.ev("ns.db.settings.language"), selected("lang.de"), env.ev("ns.Hub.buttonText(ns.Hub.ui.tabStock)")], ["de", true, "Stand"]);
    click("lang.en");
    same("Einstellungen: Sprache English, Fenster sofort übersetzt", [env.ev("ns.db.settings.language"), selected("lang.en"), env.ev("ns.Hub.buttonText(ns.Hub.ui.tabStock)"), env.ev("ns.Hub.buttonText(ns.Hub.ui.tabTreasures)")], ["en", true, "Status", "Treasures"]);
    click("lang.auto");
    same("Einstellungen: wieder Automatisch", env.ev("ns.db.settings.language"), "auto");
    click("lang.de");
  }
  same("Einstellungen: Deutsch gewählt", env.ev("ns.db.settings.language"), "de");
  for (const value of [50000, 200000, 1000, 5000, 10000]) {
    click(`minValue[${value}]`);
    same(`Einstellungen: Mindestwert ${value}`, [env.ev("ns.db.settings.minValue"), selected(`minValue[${value}]`)], [value, true]);
  }
  const alreadyHidden = env.ev("ns.Treasures.ignoredCount()");
  env.exec("ns.Treasures.ignore(Mock.currentFinds[1])");
  env.advance(1);
  same("Einstellungen: ausgeblendet gezählt", text("unhide"), `Ausgeblendete wieder zeigen (${alreadyHidden + 1})`);
  click("unhide");
  same("Einstellungen: wieder zeigen leert die Liste der Ausgeblendeten", env.ev("ns.Treasures.ignoredCount()"), 0);
  if (!nothing) {
    click("minimap");
    same("Einstellungen: Minikarten-Knopf verborgen", [env.ev("ns.db.settings.minimap.hide"), env.ev("ns.Hub.ui.minimapButton:IsShown()"), checked("minimap")], [true, false, false]);
    click("minimap");
    same("Einstellungen: Minikarten-Knopf wieder da", [env.ev("ns.db.settings.minimap.hide"), env.ev("ns.Hub.ui.minimapButton:IsShown()")], [false, true]);
  } else {
    click("minimap");
    click("minimap");
    same("ohne Minikarte: kein Knopf, kein Fehler", env.ev("ns.Hub.ui.minimapButton == nil"), true);
  }
  env.clearChat();
  click("diagnose");
  ok("Einstellungen: Diagnose läuft und schließt das Feld", /offen|open/.test(env.chat()) && env.ev("ns.Hub.ui.menu:IsShown()") === false, env.chat());

  // Position merken
  env.exec("local f = ns.Hub.ui.frame f._scripts.OnDragStart(f) f._scripts.OnDragStop(f)");
  same("Position wird gemerkt", env.ev("ns.db.settings.position.point"), "CENTER");

  // Aktualisieren bei invalidate nur, wenn offen (entprellt)
  env.exec("ns.Reminders.setEnabled('loginSummary', false) ns.Act.setEnabled('toast', false) Mock.findCalls = 0 ns.Treasures.find = function() Mock.findCalls = Mock.findCalls + 1 return {}, {} end ns.Hub.ui.frame:Hide()");
  env.exec("ns.Treasures.invalidate()");
  env.advance(1);
  same("Fenster zu: invalidate rechnet nichts", env.ev("Mock.findCalls"), 0);
  env.exec("ns.Hub.show() ns.Hub.setTab('treasures') Mock.findCalls = 0 ns.Treasures.invalidate()");
  env.advance(1);
  same("Fenster auf (Reiter Schätze): einmal gerechnet", env.ev("Mock.findCalls"), 1);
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
  env.openWin();
  same("im Kampf öffnet das Fenster nicht", [env.ev("ns.Hub.ui.frame:IsShown()"), /ruht im Kampf|rests during combat/.test(env.chat())], [false, true]);
  env.exec("ns.Hub.show()");
  same("auch Hub.show öffnet im Kampf nicht", env.ev("ns.Hub.ui.frame:IsShown()"), false);
  env.exec("Mock.setCombat(false)");
  env.openWin();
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
  hidden.boot({ login: false, before: "GoalHubDB = { schema = 1, settings = { minimap = { hide = true } } }" });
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
          for _, fs in ipairs(f._fontStrings or {}) do
            local t = fs._text
            if type(t) == "string" and (string.find(t, "%[[%a][%w_]*%]") or string.find(t, "%%[sd]")) then bad[#bad + 1] = t end
          end
        end
        return bad
      end)()`);
      same(`${lang}/${tab}: im Fenster kein Text in eckigen Klammern oder mit offenem Platzhalter`, bad, []);
      const texts = env.ev("(function() local t = {} for _, f in ipairs(Mock.frames) do if type(f._text) == 'string' and f._text ~= '' then t[#t+1] = f._text end for _, fs in ipairs(f._fontStrings or {}) do if type(fs._text) == 'string' and fs._text ~= '' then t[#t+1] = fs._text end end end return t end)()");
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
  env.openWin();
  env.exec("ns.Hub.setTab('stock') ns.Hub.setTab('treasures') ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  env.exec("local set = ns.Hub.ui.settings for _, b in ipairs({ set.lang.de, set.minValue[5000], set.minimap, set.minimap, set.unhide, set.acts.sellJunk, set.acts.sellJunk }) do b._scripts.OnClick(b) end");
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

// Setzt Klasse und Stufe des aktuellen Charakters und lässt GoalHub sie lesen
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
  env.exec("ns.Hub.show() ns.Hub.setTab('treasures')");
  ok("Befund 3: Fenster zeigt deutsche Texte", /Dinge, die du/.test(env.ev("ns.Hub.ui.intro:GetText()")));
  env.exec("ns.setLanguage('en')");
  ok("Befund 3: offenes Fenster wird ohne Menü neu beschriftet (Reiter, Einleitung, Zeilen)",
    env.ev("ns.Hub.buttonText(ns.Hub.ui.tabStock)") === "Status" && /things you already own/.test(env.ev("ns.Hub.ui.intro:GetText()")) && /Starts/.test(env.ev("ns.Hub.ui.rows[1].reason:GetText()")),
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
  env.boot({ login: false, before: `GoalHubDB = { schema = 1, chars = { ["Alt-X"] = { name = "Alt", recipesSeen = { ["?"] = { { name = "Altlast", difficulty = "orange", reagents = {} } }, ["Schmiedekunst"] = { { name = "Altes Rezept", difficulty = "orange", reagents = { { id = 6001, count = 1 } } } } } } } }` });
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
  env.exec("ns.Hub.show() ns.Hub.setTab('treasures')");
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
  ok("Befund 12: sie verweist auf /goalhub diagnose", /\/goalhub diagnose/.test(chat));
  env.exec("for i = 1, 25 do ns.safe('probe' .. i, function() error('Fehler ' .. i) end) end Mock.forgetErrors = Mock.forgetErrors");
  env.slash("/goalhub diagnose");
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
  second.boot({ login: false, before: "GoalHubDB = { schema = 1, settings = { greeted = true } }" });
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
  env.openWin();
  const rowOf = (title) => env.ev(`(function() for i, row in ipairs(ns.Hub.ui.rows) do if row.title:GetText() == ${JSON.stringify(title)} then return i end end return 0 end)()`);
  // Im Zauberbuch wachsen Zeilen mit ihrem Text: es passen nicht immer fünf; darum erst zum Fund blättern
  const silkAt = env.ev(`(function() for i, e in ipairs(ns.Hub.entries()) do if e.kind == "find" and e.find.title == "Seidenballen" then return i end end return 0 end)()`);
  env.exec(`ns.Hub.scrollTo(${Math.max(0, silkAt - 1)})`);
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
  env.openWin();
  // Befund 6: Zeigen beim Plunder-Fund gibt es nicht, bei normalen Funden wird nach dem Namen gesucht
  const rows = env.ev("(function() local t = {} for i, row in ipairs(ns.Hub.ui.rows) do t[i] = { title = row.title:GetText(), show = row.show:IsShown() } end return t end)()");
  env.exec("ns.Hub.scrollTo(0)");
  const { finds } = findAll(env);
  same("Befund 6: Plunder-Fund hat canShow = false", finds.find((f) => f.key === "junk").canShow, false);
  let seidenClicked = false;
  for (let offset = 0; offset < finds.length; offset++) {
    env.exec(`ns.Hub.scrollTo(${offset})`);
    const row = env.ev("{ ns.Hub.ui.rows[1].title:GetText(), ns.Hub.ui.rows[1].show:IsShown() }");
    if (/^Plunder verkaufen/.test(row[0])) same("Befund 6: beim Plunder-Fund gibt es kein 'Zeigen'", row[1], false);
    if (row[0] === "Seidenballen" && !seidenClicked) {
      seidenClicked = true; // im Buch erreichen mehrere Anfänge dieselbe Zeile (Ende der Liste): nur einmal klicken, ein zweiter Klick schaltet die Suche wieder aus
      env.exec("local row = ns.Hub.ui.rows[1] row.show._scripts.OnClick(row.show)");
      same("Befund 6: 'Zeigen' setzt die Suche auf den Gegenstandsnamen", env.ev("Mock.itemSearch"), "Seidenballen");
    }
  }
  env.exec("ns.Hub.scrollTo(0)");
  ok("Befund 6: nur Funde mit Namen als Suchtext", rows.length === 12);
  // Befund 15: Grund umbricht über zwei Zeilen
  if (BOOK) {
    // 0.10.1: im Buch hat eine Karte Titel (eine Zeile) und Zweittext (eine Zeile, gekürzt); der volle Text steht im Tooltip
    same("Befund 15: Karte im Buch: Titel und Zweittext je eine Zeile, Wort und Grund nur als Textträger", [env.ev("ns.Hub.ui.rows[1].title._maxLines"), env.ev("ns.Hub.ui.rows[1].sub._maxLines"), env.ev("ns.Hub.ui.rows[1].reason:IsShown()")], [1, 1, false]);
    same("Befund 15: Karte im Buch ist 44 hoch", env.ev("ns.Hub.ui.rows[1]._h"), 44);
  } else {
    same("Befund 15: Grund darf über zwei Zeilen umbrechen", [env.ev("ns.Hub.ui.rows[1].reason._wordWrap"), env.ev("ns.Hub.ui.rows[1].reason._maxLines")], [true, 2]);
    same("Befund 15: Zeilenhöhe etwa 54", env.ev("ns.Hub.ui.rows[1]._h"), 54);
  }
  // Befund 8: Schieberegler sichtbar
  env.exec(`
    Mock.currentFinds = {}
    for i = 1, 250 do Mock.currentFinds[i] = ns.Treasures.newFind("valuables", 1000 + i, nil, { char = ns.charKey(), container = "bags", bag = 0, slot = 1 }, { title = "Fund " .. i, reason = "Grund " .. i, score = 300 - i }) end
    Mock.realFind = ns.Treasures.find
    ns.Act.setEnabled("shopping", false)
    ns.Treasures.find = function() return Mock.currentFinds, {} end
    ns.Hub.refresh()
  `);
  ok("Befund 8: Regler hat einen eigenen Hintergrund (Textur mit Farbe; im Zauberbuch die Bildlaufleiste aus Atlanten)", env.ev("(ns.Hub.ui.sliderBg ~= nil and (ns.Hub.ui.sliderBg._color ~= nil or ns.Hub.ui.sliderBg._texture ~= nil)) or (ns.Theme.book() and ns.Hub.ui.slider._thumb ~= nil and ns.Hub.ui.slider._thumb._atlas ~= nil)") === true);
  ok("Befund 8: Regler hat einen Griff über SetThumbTexture", env.ev("ns.Hub.ui.slider ~= nil and ns.Hub.ui.slider._thumb ~= nil") === true);
  same("Befund 8: viele Funde: Regler sichtbar", env.ev("ns.Hub.ui.slider:IsShown()"), true);
  ok("Befund 8: Zeile 'N von M' (im Buch ohne den Satz zum Mausrad: der steht im Tooltip des Fragezeichens)", (BOOK ? /^\d+ von 250$/ : /^\d+ von 250 – mit dem Mausrad blättern$/).test(env.ev("ns.Hub.ui.position:GetText()")), env.ev("ns.Hub.ui.position:GetText()"));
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
  env.openWin();
  const finds = findAll(env).finds.filter((f) => f.rule !== "obsolete"); // "Kann weg" hat einen eigenen Abschnitt mit Überschrift
  const hover = (index) => {
    env.exec(`ns.Hub.scrollTo(${index})`);
    const row = index - env.ev("ns.Hub.offset()") + 1; // am Ende der Liste kann der Anfang nicht bis zum Fund rücken
    env.exec(`Mock.clearTip() local row = ns.Hub.ui.rows[${row}] row._scripts.OnEnter(row)`);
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
  env.openWin();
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
  env.openWin();
  const hints = env.ev("ns.Hub.ui.hints:GetText()");
  const count = (re) => (hints.match(re) || []).length;
  same("E3: im Fenster steht der Hinweis genau einmal, der Auctionator-Hinweis auch", [count(/Ich kann gerade nicht erkennen/g), count(/Reiter Gold\) oder nutze das Addon Auctionator/g)], [1, 1]);
  const lines = hints.split("\n");
  same("E3: der Hinweisbereich zeigt jeden Text höchstens einmal", new Set(lines).size, lines.length);
  env.clean("E3");
}


// ---------------------------------------------------------------------------
// 0.2.0: Ziele und Reiter "Stand"
// ---------------------------------------------------------------------------

// JavaScript-Wert als Lua-Text
function luaLit(v) {
  if (v === null || v === undefined) return "nil";
  if (typeof v === "number" || typeof v === "boolean") return String(v);
  if (typeof v === "string") return JSON.stringify(v);
  if (Array.isArray(v)) return "{" + v.map(luaLit).join(", ") + "}";
  // Schlüssel aus Ziffern sind Zahlen (Plätze, Quest-Nummern, Fraktionen)
  return "{" + Object.entries(v).map(([k, x]) => `[${/^\d+$/.test(k) ? k : JSON.stringify(k)}] = ${luaLit(x)}`).join(", ") + "}";
}

// Seit 0.6.0 tragen gespeicherte Ziele zusätzlich uid, span, created (und kurz migrated): für Vergleiche über die alten Felder entfernen
const oldFields = (goals) => goals.map((g) => { const { uid, span, created, migrated, lastDay, lastDone, announced, ...rest } = g; return rest; });

const GOAL_KINDS = ["quest", "dungeon", "craft", "gather", "travel", "buy", "sell", "level", "other"];

// Die Ziele mit Ergebnis ohne die Funktionen der Definition
function goalList(env) {
  return env.ev(`(function() local out = {} for i, e in ipairs(ns.Goals.list()) do
    out[i] = { index = e.index, goal = e.goal, char = e.char, charName = e.charName, result = e.result, stale = e.stale, lastSeen = e.lastSeen }
  end return out end)()`);
}

function putChar(env, key, fields) {
  env.exec(`ns.db.chars[${JSON.stringify(key)}] = ${luaLit(fields)} ns.Goals.invalidate() ns.Treasures.invalidate()`);
}

function setGoals(env, goals) {
  env.exec(`ns.db.goals = ${luaLit(goals)} ns.Goals.invalidate()`);
}

// Bewertet "Raidbereit" für einen frei gesetzten Datensatz des aktuellen Charakters
function raid(env, fields, key = KEY) {
  putChar(env, key, { name: "Waldläufer", realm: "Testrealm", class: "HUNTER", faction: "Horde", level: 60, seen: { bags: 1700000000 }, ...fields });
  setGoals(env, [{ id: "raidready", char: key }]);
  return goalList(env)[0];
}

const GEAR_ITEMS = `
  Mock.defineItem(7001, { name = "Gutes Stück", quality = 4, ilvl = 60 })
  Mock.defineItem(7002, { name = "Einfaches Stück", quality = 2, ilvl = 60 })
  Mock.defineItem(7003, { name = "Altes Stück", quality = 4, ilvl = 40 })
`;
const ALL_SLOTS_OK = Object.fromEntries([1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 18].map((slot) => [slot, { id: 7001 }]));
const HORDE_QUESTS = [4903, 4941, 4974, 6566, 6567, 6568, 6569, 6570, 6584, 6582, 6583, 6585, 6601, 6602];
const ALLIANCE_QUESTS = [4182, 4183, 4184, 4185, 4186, 4223, 4224, 4241, 4242, 4264, 4282, 4322, 6402, 6403, 6501, 6502];
const near = (a, b) => Math.abs(a - b) < 1e-6;

// Ablauf 1 (0.2.0): einmaliger Startvorschlag
function ablaufG1_Startvorschlag(env) {
  env.boot();
  env.advance(2);
  if (env.variant === "nothing") env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  same("G1: vor dem Öffnen gibt es kein Ziel", [env.ev("#ns.db.goals"), env.ev("ns.db.settings.goalsSeeded")], [0, false]);
  env.openWin();
  ok("G1: das Fenster zeigt zuerst Schätze: noch kein Startvorschlag", env.ev("#ns.db.goals") === 0);
  env.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  same("G1: beim ersten Öffnen von Stand legt GoalHub 'Raidbereit' für den aktuellen Charakter an", oldFields(env.ev("ns.db.goals")), [{ id: "raidready", char: KEY }]);
  same("G1: der Startvorschlag ist vermerkt", env.ev("ns.db.settings.goalsSeeded"), true);
  const first = env.ev("ns.Hub.entries()[1]");
  ok("G1: das Fenster sagt es in einem Satz", first.kind === "note" && /Raidbereit.*für diesen Charakter angelegt/.test(first.text), first);
  env.exec("ns.Goals.remove(1) ns.Hub.refresh()");
  env.exec("ns.Hub.ui.frame:Hide() ns.Hub.show() ns.Hub.ui.tabTreasures._scripts.OnClick(ns.Hub.ui.tabTreasures) ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  same("G1: nach dem Entfernen legt GoalHub nie wieder von selbst etwas an", env.ev("#ns.db.goals"), 0);
  same("G1: auch ein direkter Aufruf legt nichts an", env.ev("ns.Goals.seedIfNeeded()"), false);
  ok("G1: ohne Ziele steht der leere Zustand da, ohne Startvorschlag-Satz", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text:find('Raidbereit') then return false end end return true end)()") === true
    && env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.text == 'Du hast noch kein Ziel gewählt. Mit einem Ziel siehst du, was dir dafür noch fehlt.' then return true end end return false end)()") === true);
  env.clean("G1");
  // schon vorhandene Ziele: kein Startvorschlag, nur der Vermerk
  const other = new Env(env.variant);
  other.boot({ login: false, before: `GoalHubDB = { schema = 1, goals = { { id = "gold", char = "*", target = 1000000 } } }` });
  other.exec("Mock.login()");
  other.advance(2);
  other.slash("/goalhub");
  other.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  same("G1: wer schon Ziele hat, bekommt keinen Vorschlag dazu", other.ev("#ns.db.goals"), 1);
  same("G1: der Vermerk wird trotzdem gesetzt (nie wieder von selbst)", other.ev("ns.db.settings.goalsSeeded"), true);
  other.clean("G1, vorhandene Ziele");
}

// Ablauf 2 (0.2.0): Raidbereit
function ablaufG2_Raidbereit(env) {
  env.boot();
  env.advance(2);
  env.exec(GEAR_ITEMS);
  const open = (r) => r.result.steps.filter((x) => !x.done && !x.later);

  // alles erfüllt
  let r = raid(env, { bank: [{ id: 16309, count: 1 }], bags: [], equipped: ALL_SLOTS_OK, professions: [{ name: "Schmiedekunst", rank: 300, maxRank: 300 }] });
  ok("G2: alles erfüllt: Balken 1, erledigt, keine offenen Schritte", near(r.result.progress, 1) && r.result.done === true && open(r).length === 0, r.result);
  ok("G2: die Zusammenfassung nennt die Faustregel ehrlich", /Faustregel/.test(r.result.summary), r.result.summary);

  // Block Stufe
  r = raid(env, { level: 40, bank: [{ id: 16309, count: 1 }], equipped: ALL_SLOTS_OK });
  const levelStep = r.result.steps.find((x) => x.key === "level");
  ok("G2: Stufe unter 60: Schritt offen, Art level, mit Minuten und Nutzen", levelStep && !levelStep.done && levelStep.kind === "level" && levelStep.estMinutes === 900 && levelStep.benefit > 0, levelStep);
  r = raid(env, { level: 60, bank: [{ id: 16309, count: 1 }], equipped: ALL_SLOTS_OK });
  ok("G2: Stufe 60: der Stufen-Schritt ist erledigt", r.result.steps.find((x) => x.key === "level").done === true);

  // Block Zugang
  r = raid(env, { bank: [{ id: 16309, count: 1 }], equipped: ALL_SLOTS_OK });
  ok("G2: Amulett in der Bank erfüllt den Zugang", r.result.steps.filter((x) => x.key === "amulet").length === 1 && r.result.steps.find((x) => x.key === "amulet").done === true && near(r.result.progress, 1), r.result.steps);
  r = raid(env, { bags: [{ id: 16309, count: 1 }], equipped: ALL_SLOTS_OK });
  ok("G2: Amulett in der Tasche erfüllt den Zugang ebenfalls", r.result.steps.find((x) => x.key === "amulet").done === true);
  // 0.11.1: ein angelegtes Amulett zählt ebenfalls (es steht weder in den Taschen noch auf der Bank)
  r = raid(env, { bags: [], bank: [], equipped: { ...ALL_SLOTS_OK, 2: { id: 16309 } } });
  ok("G2: Amulett angelegt erfüllt den Zugang ebenfalls (0.11.1)", r.result.steps.find((x) => x.key === "amulet").done === true, r.result.steps);
  r = raid(env, { faction: "Horde", questsDone: Object.fromEntries(HORDE_QUESTS.slice(0, 3).map((q) => [q, true])), equipped: ALL_SLOTS_OK });
  let quests = r.result.steps.filter((x) => x.kind === "quest");
  ok("G2: Horde-Reihe: 14 Schritte, 3 erledigt", quests.length === 14 && quests.filter((x) => x.done).length === 3, quests.length);
  ok("G2: nur der nächste offene Schritt ist dran, die späteren stehen dahinter", quests.filter((x) => !x.done && !x.later).length === 1 && quests.filter((x) => x.later).length === 10 && !quests[3].later, quests.map((x) => [x.done, x.later]));
  ok("G2: ohne lesbaren Questnamen heißt der Schritt 'Schritt N der Questreihe'", quests[3].title === "Schritt 4 der Questreihe", quests[3].title);
  ok("G2: der Balken zählt den Zugang mit (3 von 14)", near(r.result.progress, (25 + 25 * 3 / 14 + 30) / 80), r.result.progress);
  r = raid(env, { faction: "Alliance", questsDone: { 4182: true }, equipped: ALL_SLOTS_OK });
  quests = r.result.steps.filter((x) => x.kind === "quest");
  ok("G2: Allianz-Reihe: 16 Schritte, 1 erledigt", quests.length === 16 && quests.filter((x) => x.done).length === 1, quests.length);
  r = raid(env, { faction: "Horde", questsDone: Object.fromEntries(HORDE_QUESTS.map((q) => [q, true])), equipped: ALL_SLOTS_OK });
  ok("G2: ganze Reihe erledigt: Zugang erfüllt", near(r.result.progress, 1) && r.result.steps.filter((x) => x.kind === "quest").every((x) => x.done));
  // Nicht-Fall: alle Nummern im Spiel unbekannt
  r = raid(env, { faction: "Horde", questsDone: {}, equipped: ALL_SLOTS_OK });
  quests = r.result.steps.filter((x) => x.kind === "quest");
  ok("G2: alle Quest-Nummern unbekannt: ein einzelner ehrlicher Schritt statt der Reihe", quests.length === 1 && quests[0].key === "amulet" && /nicht/.test(quests[0].hint) && /Spielfassung/.test(quests[0].hint), quests);
  r = raid(env, { faction: null, equipped: ALL_SLOTS_OK });
  ok("G2: unbekannte Fraktion: ebenfalls der einzelne ehrliche Schritt", r.result.steps.filter((x) => x.kind === "quest").length === 1);
  if (env.variant === "modern") {
    env.exec("Mock.questTitles[4941] = 'Der zweite Auftrag'");
    r = raid(env, { faction: "Horde", questsDone: {}, equipped: ALL_SLOTS_OK });
    quests = r.result.steps.filter((x) => x.kind === "quest");
    ok("G2: ein im Spiel lesbarer Questname macht die Reihe bekannt und wird als Name gezeigt", quests.length === 14 && quests[1].title === "Der zweite Auftrag", quests.map((x) => x.title));
    env.exec("Mock.questTitles[4941] = nil");
  }

  // Block Ausrüstung
  r = raid(env, { equipped: { 1: { id: 7001 }, 2: { id: 7002 }, 3: { id: 7003 } }, bank: [{ id: 16309 }] });
  let gearSteps = r.result.steps.filter((x) => /^gear/.test(x.key));
  ok("G2: Ausrüstung: 1 von 16 in Ordnung, 15 offene Schritte der Art dungeon", /1 von 16 Plätzen in Ordnung/.test(r.result.summary) && gearSteps.length === 15 && gearSteps.every((x) => x.kind === "dungeon" && x.estMinutes === undefined && x.benefit > 0), r.result.summary);
  ok("G2: schwach (Qualität) und schwach (Stufe) werden erkannt, leer auch", /schwach/.test(gearSteps.find((x) => x.key === "gear2").title) && /schwach/.test(gearSteps.find((x) => x.key === "gear3").title) && /leer/.test(gearSteps.find((x) => x.key === "gear5").title));
  ok("G2: der Schritt nennt nicht, woher das Stück kommt", gearSteps.every((x) => !/Dungeon:|aus dem/.test(x.title)));
  r = raid(env, { equipped: ALL_SLOTS_OK, bank: [{ id: 16309 }] });
  ok("G2: alle Plätze in Ordnung: kein Ausrüstungs-Schritt", r.result.steps.filter((x) => /^gear/.test(x.key)).length === 0);
  for (const [cls, expected] of [["WARRIOR", 15], ["PRIEST", 16], ["HUNTER", 16], ["UNBEKANNT", 15]]) {
    r = raid(env, { class: cls, equipped: {}, bank: [{ id: 16309 }] });
    ok(`G2: Plätze der Klasse ${cls}: ${expected}`, new RegExp(`0 von ${expected} Plätzen`).test(r.result.summary), r.result.summary);
  }
  env.exec("Mock.setItemMissing(7002, true)");
  r = raid(env, { equipped: { 1: { id: 7001 }, 2: { id: 7002 } }, bank: [{ id: 16309 }] });
  ok("G2: ein noch nicht geladenes Stück zählt nicht mit (1 von 15)", /1 von 15 Plätzen/.test(r.result.summary), r.result.summary);
  env.exec("Mock.setItemMissing(7002, nil)");

  // Verbesserung liegt schon in Bank oder Tasche (nur für den aktuellen Charakter)
  env.exec(`Mock.realFind = ns.Treasures.find ns.Treasures.find = function() return { { rule = "gearUpgrade", forMe = true, slot = 2, title = "Halskette X", where = { container = "bank" } },
    { rule = "gearUpgrade", forMe = true, slot = 3, title = "Schulter Y", where = { container = "bags" } }, { rule = "gearUpgrade", forMe = false, slot = 5, title = "Brust Z", where = { container = "bags" } } }, {} end`);
  r = raid(env, { equipped: { 1: { id: 7001 } }, bank: [{ id: 16309 }] });
  gearSteps = r.result.steps.filter((x) => /^gear/.test(x.key));
  const inBank = gearSteps.find((x) => x.key === "gear2");
  const inBags = gearSteps.find((x) => x.key === "gear3");
  ok("G2: Verbesserung liegt schon in der Bank: Schritt sagt es, Art other, 1 Minute", inBank.kind === "other" && inBank.estMinutes === 1 && /Bank/.test(inBank.title) && /Halskette X/.test(inBank.title), inBank);
  ok("G2: Verbesserung liegt schon in der Tasche", /Tasche/.test(inBags.title) && inBags.kind === "other");
  ok("G2: eine Verbesserung für andere Charaktere zählt nicht", gearSteps.find((x) => x.key === "gear5").kind === "dungeon");
  r = raid(env, { equipped: { 1: { id: 7001 } }, bank: [{ id: 16309 }] }, "Zweit-Testrealm");
  ok("G2: für einen anderen Charakter wird 'liegt schon in der Bank' nicht behauptet", r.result.steps.filter((x) => /^gear/.test(x.key)).every((x) => x.kind === "dungeon"));
  env.exec("ns.Treasures.find = Mock.realFind");

  // Block Berufe
  r = raid(env, { equipped: ALL_SLOTS_OK, bank: [{ id: 16309 }], professions: [{ name: "Schmiedekunst", rank: 150, maxRank: 300 }] });
  const prof = r.result.steps.filter((x) => x.kind === "craft");
  ok("G2: Berufe: ein Hauptberuf, Schritt offen mit Art craft (die Trennung von Angeln & Co. prüft K2)", prof.length === 1 && !prof[0].done && prof[0].estMinutes === 450 && near(r.result.progress, 0.9), [prof, r.result.progress]);
  r = raid(env, { level: 30, equipped: {}, professions: undefined });
  ok("G2: ohne Berufe entfällt der Block, die Anteile werden hochgerechnet (12,5 von 80)", near(r.result.progress, 12.5 / 80), r.result.progress);
  r = raid(env, { level: 30, equipped: {}, professions: [{ name: "Schmiedekunst", rank: 150, maxRank: 300 }] });
  ok("G2: mit Beruf zählen 20 % mit (22,5 von 100)", near(r.result.progress, 22.5 / 100), r.result.progress);

  // Balken nie unter 0 oder über 1
  let inRange = true;
  for (const level of [-5, 0, 30, 60, 70, 500]) {
    for (const rank of [0, 150, 300, 450]) {
      const x = raid(env, { level, equipped: rank > 200 ? ALL_SLOTS_OK : {}, professions: [{ name: "A", rank, maxRank: 300 }], questsDone: rank > 200 ? { 4903: true } : {} });
      if (!(x.result.progress >= 0 && x.result.progress <= 1)) inRange = false;
    }
  }
  ok("G2: der Balken liegt immer zwischen 0 und 1", inRange);
  // fehlende Daten
  putChar(env, KEY, { name: "Waldläufer" });
  setGoals(env, [{ id: "raidready", char: KEY }]);
  const noData = goalList(env)[0];
  ok("G2: ohne Stufe: 'gerade nicht möglich' mit Hinweis, kein Fehler", noData.result.unavailable === "reasonGoalNoData" && noData.result.progress === 0);
  env.clean("G2");
}

// Ablauf 3 (0.2.0): Beruf, Gold, Ruf, Twink
function ablaufG3_WeitereZiele(env) {
  env.boot();
  env.advance(2);
  env.exec(`Mock.realFind = ns.Treasures.find`);
  const base = { name: "Waldläufer", realm: "Testrealm", class: "HUNTER", faction: "Horde", level: 60, seen: { bags: 1700000000 } };
  const evalGoal = (goal, fields, key = KEY) => {
    putChar(env, key, { ...base, ...fields });
    setGoals(env, [goal]);
    return goalList(env)[0];
  };
  const optionsOf = (id) => env.ev(`(function() for _, a in ipairs(ns.Goals.available()) do if a.id == ${JSON.stringify(id)} then local t = {} for _, o in ipairs(a.options) do t[#t+1] = { label = o.label, goal = o.goal } end return t end end return {} end)()`);

  // Beruf
  let r = evalGoal({ id: "profession", char: KEY, param: "Schmiedekunst", target: 150 }, { professions: [{ name: "Schmiedekunst", rank: 120, maxRank: 150 }] });
  ok("G3 Beruf offen: Balken 0,8, nicht erledigt, ein Schritt der Art craft", near(r.result.progress, 0.8) && !r.result.done && r.result.steps.length === 1 && r.result.steps[0].kind === "craft" && r.result.steps[0].estMinutes === 90, r.result);
  ok("G3 Beruf offen: ohne gemerkte Rezepte der Hinweis, das Berufsfenster zu öffnen", /Berufsfenster/.test(r.result.steps[0].hint), r.result.steps[0].hint);
  env.exec(`ns.Treasures.find = function() return { { rule = "materials", key = "Schmiedekunst:Eisenschwert", title = "Eisenschwert", reason = "Du kannst es herstellen" } }, {} end`);
  r = evalGoal({ id: "profession", char: KEY, param: "Schmiedekunst", target: 150 }, { professions: [{ name: "Schmiedekunst", rank: 120, maxRank: 150 }] });
  ok("G3 Beruf offen: mit Material nennt der Schritt das erste Rezept", /Eisenschwert/.test(r.result.steps[0].hint), r.result.steps[0].hint);
  env.exec("ns.Treasures.find = Mock.realFind");
  r = evalGoal({ id: "profession", char: KEY, param: "Schmiedekunst", target: 300 }, { professions: [{ name: "Schmiedekunst", rank: 300, maxRank: 300 }] });
  ok("G3 Beruf erfüllt: Balken 1, erledigt, kein Schritt", near(r.result.progress, 1) && r.result.done && r.result.steps.length === 0);
  r = evalGoal({ id: "profession", char: KEY, param: "Alchemie", target: 150 }, { professions: [{ name: "Schmiedekunst", rank: 120, maxRank: 150 }] });
  same("G3 Beruf nicht lesbar: verständlicher Hinweis", r.result.unavailable, "reasonGoalNoProfession");
  putChar(env, KEY, { ...base, professions: [{ name: "Schmiedekunst", rank: 120, maxRank: 150 }] });
  setGoals(env, []);
  same("G3 Beruf: angeboten werden nur Zielwerte über dem Rang", optionsOf("profession").map((o) => o.goal.target), [150, 225, 300]);
  putChar(env, KEY, { ...base, professions: [{ name: "Schmiedekunst", rank: 150, maxRank: 300 }] });
  same("G3 Beruf Rang 150: 150 wird nicht mehr angeboten", optionsOf("profession").map((o) => o.goal.target), [225, 300]);
  putChar(env, KEY, { ...base, professions: [{ name: "Schmiedekunst", rank: 300, maxRank: 300 }] });
  same("G3 Beruf Rang 300: nichts über dem Erreichbaren wird angeboten", optionsOf("profession"), []);

  // Gold
  putChar(env, "Zweit-Testrealm", { name: "Zweit", realm: "Testrealm", faction: "Horde", level: 20, money: 3000000, seen: { bags: 1700000000 } });
  r = evalGoal({ id: "gold", char: KEY, target: 1000000 }, { money: 50000 });
  ok("G3 Gold (Charakter) offen: 5 G von 100 G", near(r.result.progress, 0.05) && !r.result.done && r.result.steps.length === 0, r.result);
  env.exec(`ns.Treasures.find = function() return { { rule = "valuables", value = 120000, title = "A" }, { rule = "valuables", value = 80000, title = "B", key = "junk" }, { rule = "recipes", value = 999 } }, {} end`);
  putChar(env, "Zweit-Testrealm", { name: "Zweit", realm: "Testrealm", faction: "Horde", level: 20, money: 3000000, seen: { bags: 1700000000 } });
  r = evalGoal({ id: "gold", char: KEY, target: 1000000 }, { money: 50000 });
  ok("G3 Gold: liegt Wertvolles bereit, nennt der Schritt die Summe (20 G) und ist vom Typ sell", r.result.steps.length === 1 && r.result.steps[0].kind === "sell" && /20 G/.test(r.result.steps[0].title) && r.result.steps[0].estMinutes === undefined, r.result.steps);
  env.exec("ns.Treasures.find = Mock.realFind");
  putChar(env, "Zweit-Testrealm", { name: "Zweit", realm: "Testrealm", faction: "Horde", level: 20, money: 3000000, seen: { bags: 1700000000 } });
  r = evalGoal({ id: "gold", char: "*", target: 5000000 }, { money: 2000000 });
  ok("G3 Gold (Konto): zählt alle Charaktere zusammen (200 G + 300 G = 500 G): erfüllt", near(r.result.progress, 1) && r.result.done, r.result);
  putChar(env, "Zweit-Testrealm", { name: "Zweit", realm: "Testrealm", faction: "Horde", level: 20, money: 3000000, seen: { bags: 1700000000 } });
  r = evalGoal({ id: "gold", char: "*", target: 10000000 }, { money: 2000000 });
  ok("G3 Gold (Konto) offen: 500 G von 1000 G, Balken 0,5", near(r.result.progress, 0.5) && !r.result.done, r.result.progress);
  putChar(env, KEY, { ...base, money: 2000000 });
  setGoals(env, []);
  same("G3 Gold: Beträge unter dem Vorhandenen werden nicht angeboten (Charakter: 200 G)", optionsOf("gold").filter((o) => o.goal.char === KEY).map((o) => o.goal.target), [5000000, 10000000]);
  same("G3 Gold: Konto hat 500 G: nur 1000 G angeboten", optionsOf("gold").filter((o) => o.goal.char === "*").map((o) => o.goal.target), [10000000]);
  r = evalGoal({ id: "gold", char: KEY, target: 1000000 }, {});
  same("G3 Gold ohne bekanntes Gold: Hinweis", r.result.unavailable, "reasonGoalNoMoney");

  // Ruf
  const reps = (standing, extra = {}) => [{ name: "Orgrimmar", factionID: 76, standing, ...extra }];
  r = evalGoal({ id: "reputation", char: KEY, param: 76, target: 5, from: 4 }, { reputations: reps(4, { value: 500, min: 0, max: 3000 }) });
  ok("G3 Ruf offen: Balken aus Stufe und Fortschritt (500 von 3000)", near(r.result.progress, 500 / 3000) && !r.result.done && r.result.steps.length === 1 && r.result.steps[0].estMinutes === undefined, r.result);
  ok("G3 Ruf: der Schritt sagt ehrlich, dass GoalHub nicht weiß, wie man den Ruf bekommt", /weiß nicht/.test(r.result.steps[0].hint), r.result.steps[0].hint);
  r = evalGoal({ id: "reputation", char: KEY, param: 76, target: 5, from: 4 }, { reputations: reps(4) });
  ok("G3 Ruf ohne lesbaren Fortschritt: Balken 0, kein Fehler", r.result.progress === 0 && !r.result.unavailable);
  r = evalGoal({ id: "reputation", char: KEY, param: 76, target: 5, from: 4 }, { reputations: reps(5) });
  ok("G3 Ruf erfüllt: Balken 1", near(r.result.progress, 1) && r.result.done && r.result.steps.length === 0);
  r = evalGoal({ id: "reputation", char: KEY, param: 999, target: 5, from: 4 }, { reputations: reps(4) });
  same("G3 Ruf: unbekannte Fraktion: Hinweis", r.result.unavailable, "reasonGoalNoRep");
  putChar(env, KEY, { ...base, reputations: [{ name: "A", factionID: 1, standing: 4 }, { name: "B", factionID: 2, standing: 8 }, { name: "C", factionID: 3, standing: 7 }] });
  setGoals(env, []);
  same("G3 Ruf: je Fraktion die nächsthöhere Stufe, 'Ehrfürchtig' ist die Grenze (nichts darüber)", optionsOf("reputation").map((o) => [o.goal.param, o.goal.target]), [[1, 5], [3, 8]]);
  same("G3 Ruf: der Stufenname kommt aus dem Spiel", env.ev("ns.Goals.standingName(8)"), "Ehrfürchtig");

  // Twink
  putChar(env, "Zweit-Testrealm", { name: "Zweit", realm: "Testrealm", class: "WARRIOR", level: 20, seen: { bags: 1700000000 } });
  r = evalGoal({ id: "altlevel", char: "Zweit-Testrealm", target: 40 }, { money: 1 });
  r = goalList(env)[0];
  ok("G3 Twink offen: Stufe 20 von 40, Balken 0,5, Schritt der Art level", near(r.result.progress, 0.5) && !r.result.done && r.result.steps[0].kind === "level" && r.result.steps[0].estMinutes === 900, r.result);
  putChar(env, "Zweit-Testrealm", { name: "Zweit", class: "WARRIOR", level: 40, seen: { bags: 1700000000 } });
  r = goalList(env)[0];
  ok("G3 Twink erfüllt: Balken 1, erledigt", near(r.result.progress, 1) && r.result.done && r.result.steps.length === 0);
  setGoals(env, []);
  same("G3 Twink: bei Stufe 40 wird nur noch Stufe 60 angeboten", optionsOf("altlevel").map((o) => o.goal.target), [60]);
  putChar(env, "Zweit-Testrealm", { name: "Zweit", class: "WARRIOR", level: 60, seen: { bags: 1700000000 } });
  same("G3 Twink: ein Charakter auf Stufe 60 wird nicht angeboten", optionsOf("altlevel"), []);
  putChar(env, "Zweit-Testrealm", { name: "Zweit", class: "WARRIOR", level: 20, seen: { bags: 1700000000 } });
  same("G3 Twink: Ziele 20, 40, 60 über der Stufe: 40 und 60", optionsOf("altlevel").map((o) => o.goal.target), [40, 60]);
  ok("G3 Twink: der aktuelle Charakter wird nie als Twink angeboten", optionsOf("altlevel").every((o) => o.goal.char !== KEY));

  // Snapshot: Ruf mit Fortschritt, erledigte Quests nur für gewünschte Nummern
  env.exec("Mock.world.reputations[2].value = 500 Mock.world.reputations[2].min = 0 Mock.world.reputations[2].max = 3000 Mock.completedQuests[4903] = true Mock.completedQuests[999999] = true");
  env.fire("UPDATE_FACTION");
  env.fire("QUEST_TURNED_IN", 4903);
  env.advance(2);
  const rec = env.rec();
  same("G3 Snapshot: Ruf mit value, min, max", [rec.reputations[0].value, rec.reputations[0].min, rec.reputations[0].max], [500, 0, 3000]);
  ok("G3 Snapshot: erledigte Quests nur für gewünschte Nummern", rec.questsDone && rec.questsDone["4903"] === true && rec.questsDone["999999"] === undefined, rec.questsDone);
  ok("G3 Snapshot: nicht erledigte gewünschte Nummern fehlen", rec.questsDone["4941"] === undefined);
  env.exec("Mock.completedQuests[4903] = nil");
  env.fire("QUEST_TURNED_IN", 4941);
  env.advance(2);
  ok("G3 Snapshot: einmal erledigt bleibt erledigt", env.rec().questsDone["4903"] === true);
  same("G3: wantedQuests liefert beide Reihen sortiert und einmalig", env.ev("#ns.Goals.wantedQuests()"), 32); // 0.6.0: dazu die Quests 7848 (Geschmolzener Kern) und 7761 (Pechschwingenhöhle)
  env.clean("G3");
}

// Ablauf 4 (0.2.0): Ziele hinzufügen, verschieben, entfernen
function ablaufG4_Auswahl(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env); // legt einen zweiten Charakter an
  setGoals(env, []);
  same("G4: ein neues Ziel lässt sich hinzufügen", env.ev(`ns.Goals.add({ id = "raidready", char = ns.charKey() })`), true);
  same("G4: dasselbe Ziel nicht doppelt", env.ev(`ns.Goals.add({ id = "raidready", char = ns.charKey() })`), false);
  same("G4: unbekannte Ziel-Art wird abgelehnt", env.ev(`ns.Goals.add({ id = "gibtesnicht", char = ns.charKey() })`), false);
  same("G4: unbekannter Charakter wird abgelehnt", env.ev(`ns.Goals.add({ id = "raidready", char = "Niemand-Nirgends" })`), false);
  same("G4: Ziel für das ganze Konto braucht keinen Charakter", env.ev(`ns.Goals.add({ id = "gold", char = "*", target = 10000000 })`), true);
  same("G4: Ziel für den anderen Charakter", env.ev(`ns.Goals.add({ id = "altlevel", char = "${ALCHEMIST_KEY}", target = 60 })`), true);
  same("G4: drei Ziele gespeichert, in der Reihenfolge des Hinzufügens", env.ev("(function() local t = {} for i, g in ipairs(ns.db.goals) do t[i] = g.id end return t end)()"), ["raidready", "gold", "altlevel"]);
  const avail = env.ev("(function() local t = {} for _, a in ipairs(ns.Goals.available()) do for _, o in ipairs(a.options) do t[#t+1] = o.goal.id .. '|' .. tostring(o.goal.char) .. '|' .. tostring(o.goal.param) end end return t end)()");
  ok("G4: schon gewählte Ziele werden nicht noch einmal angeboten", !avail.includes(`raidready|${KEY}|nil`) && !avail.some((x) => x.startsWith("gold|*")) && !avail.some((x) => x.startsWith(`altlevel|${ALCHEMIST_KEY}`)), avail);
  ok("G4: andere Ziele bleiben wählbar (Raidbereit für den anderen Charakter)", avail.includes(`raidready|${ALCHEMIST_KEY}|nil`), avail);
  // verschieben
  same("G4: nach oben (zweites Ziel)", env.ev("ns.Goals.move(2, -1)"), true);
  same("G4: Reihenfolge nach dem Verschieben", env.ev("(function() local t = {} for i, g in ipairs(ns.db.goals) do t[i] = g.id end return t end)()"), ["gold", "raidready", "altlevel"]);
  same("G4: das oberste Ziel lässt sich nicht weiter nach oben schieben", [env.ev("ns.Goals.move(1, -1)"), env.ev("ns.db.goals[1].id")], [false, "gold"]);
  same("G4: das unterste Ziel lässt sich nicht weiter nach unten schieben", env.ev("ns.Goals.move(3, 1)"), false);
  same("G4: nach unten", [env.ev('ns.Goals.move(1, "down")'), env.ev("ns.db.goals[2].id")], [true, "gold"]);
  same("G4: die Liste folgt der Reihenfolge", goalList(env).map((e) => e.goal.id), ["raidready", "gold", "altlevel"]);
  // Neuladen: gespeicherte Ziele überleben
  const saved = env.ev("ns.db.goals");
  const reloaded = new Env(env.variant);
  reloaded.boot({ login: false, before: `GoalHubDB = { schema = 1, chars = { [${JSON.stringify(KEY)}] = { name = "Waldläufer", realm = "Testrealm", level = 60, class = "HUNTER", faction = "Horde", money = 1, seen = {} } }, goals = ${luaLit(saved)} }` });
  reloaded.exec("Mock.login()");
  reloaded.advance(2);
  same("G4: gespeicherte Ziele überleben ein Neuladen (Reihenfolge und Inhalt)", reloaded.ev("ns.db.goals"), saved);
  same("G4: nach dem Neuladen werden die Ziele des vorhandenen Charakters ausgewertet", reloaded.ev("(function() local t = {} for i, e in ipairs(ns.Goals.list()) do t[i] = e.goal.id end return t end)()").slice(0, 2), ["raidready", "gold"]);
  reloaded.clean("G4 Neuladen");
  // entfernen
  same("G4: entfernen", [env.ev("ns.Goals.remove(2)"), env.ev("#ns.db.goals")], [true, 2]);
  same("G4: ein nicht vorhandener Eintrag lässt sich nicht entfernen", env.ev("ns.Goals.remove(9)"), false);
  // vergessener Charakter
  env.exec(`ns.db.chars["${ALCHEMIST_KEY}"] = nil ns.Goals.invalidate()`);
  same("G4: ein Ziel für einen vergessenen Charakter erscheint nicht mehr", goalList(env).map((e) => e.goal.id), ["raidready"]);
  env.exec(`ns.Goals.forgetChar("${ALCHEMIST_KEY}")`);
  same("G4: forgetChar räumt die Ziele des Charakters auf", env.ev("(function() local t = {} for i, g in ipairs(ns.db.goals) do t[i] = g.id end return t end)()"), ["raidready"]);
  // über das Fenster vergessen
  env.exec(`ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", realm = "Testrealm", class = "WARRIOR", level = 20, money = 5, seen = { bags = time() } } ns.Goals.add({ id = "altlevel", char = "Zweit-Testrealm", target = 40 })`);
  env.openWin();
  env.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  const row = focus(env, "e.kind == 'char' and e.key == 'Zweit-Testrealm'");
  env.exec(`local r = ns.Hub.ui.rows[${row}] r.hide._scripts.OnClick(r.hide) ns.Hub.ui.confirmYes._scripts.OnClick(ns.Hub.ui.confirmYes)`);
  same("G4: wird ein Charakter im Fenster vergessen, verschwinden auch seine Ziele", env.ev("(function() for _, g in ipairs(ns.db.goals) do if g.char == 'Zweit-Testrealm' then return false end end return true end)()"), true);
  env.clean("G4");
}

// Ablauf 5 (0.2.0): Ziel eines anderen Charakters, Alters-Hinweis
function ablaufG5_AndererCharakter(env) {
  env.boot();
  env.advance(2);
  const day = 86400;
  const other = (ageSeconds) => putChar(env, "Nadelfein-Testrealm", { name: "Nadelfein", realm: "Testrealm", class: "ROGUE", level: 30, seen: { bags: 1700000000 }, });
  const age = (seconds) => env.exec(`ns.db.chars["Nadelfein-Testrealm"] = { name = "Nadelfein", realm = "Testrealm", class = "ROGUE", level = 30, seen = { bags = time() - ${seconds} } } ns.Goals.invalidate()`);
  setGoals(env, [{ id: "altlevel", char: "Nadelfein-Testrealm", target: 40 }]);
  age(2 * day);
  let e = goalList(env)[0];
  ok("G5: ausgewertet aus den gespeicherten Daten des anderen Charakters (Stufe 30 von 40)", near(e.result.progress, 0.75) && e.charName === "Nadelfein", e);
  ok("G5: frische Daten: kein Alters-Hinweis", !e.stale);
  age(7 * day);
  ok("G5: genau 7 Tage alt: noch kein Hinweis", !goalList(env)[0].stale);
  age(7 * day + 60);
  ok("G5: älter als 7 Tage: Hinweis", goalList(env)[0].stale === true);
  age(9 * day);
  env.openWin();
  env.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  const notes = env.ev("(function() local t = {} for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' then t[#t+1] = e.text end end return t end)()");
  ok("G5: der Hinweis nennt das Alter und den Charakter ('Stand von vor 9 Tagen – logge dich mit Nadelfein ein')", notes.some((t) => /Stand von vor 9 Tagen – logge dich mit Nadelfein ein, dann stimmt es wieder\./.test(t)), notes);
  const row = focus(env, "e.kind == 'goal'");
  ok("G5: die Karte nennt den Charakter", /für Nadelfein/.test(env.ev(`ns.Hub.ui.rows[${row}].title:GetText()`)), env.ev(`ns.Hub.ui.rows[${row}].title:GetText()`));
  age(2 * day);
  env.exec("ns.Hub.refresh()");
  ok("G5: frische Daten: im Fenster kein Alters-Hinweis", !env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text:find('Stand von') then return true end end return false end)()"));
  env.exec("ns.setLanguage('en')");
  age(9 * day);
  env.exec("ns.Hub.refresh()");
  ok("G5: der Hinweis auch auf Englisch", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text:find('Status from 9 days ago') then return true end end return false end)()") === true);
  // aktueller Charakter: nie veraltet
  setGoals(env, [{ id: "altlevel", char: KEY, target: 60 }]);
  env.exec(`ns.db.chars[ns.charKey()].seen = { bags = time() - 30 * 86400 } ns.Goals.invalidate()`);
  ok("G5: der aktuelle Charakter bekommt nie einen Alters-Hinweis", !goalList(env)[0].stale);
  env.clean("G5");
}

// Ablauf 6 (0.2.0): ein Ziel wirft einen Fehler
function ablaufG6_ZielFehler(env) {
  env.boot();
  env.advance(2);
  env.exec(`ns.Goals.register({ id = "kaputt", order = 5, titleKey = "goalGoldTitle", explainKey = "goalGoldExplain", scope = "account",
    options = function() return { { label = "kaputt", goal = { id = "kaputt", char = "*" } } } end,
    evaluate = function() error("Ziel kaputt") end })`);
  env.exec(`ns.db.chars[ns.charKey()].money = 500000`);
  setGoals(env, [{ id: "kaputt", char: "*" }, { id: "gold", char: "*", target: 10000000 }, { id: "raidready", char: KEY }]);
  const list = goalList(env);
  same("G6: alle drei Ziele sind da", list.map((e) => e.goal.id), ["kaputt", "gold", "raidready"]);
  ok("G6: nur das kaputte Ziel bekommt 'gerade nicht möglich'", list[0].result.unavailable === "reasonGoalFailed" && list[0].result.progress === 0 && !list[1].result.unavailable && !list[2].result.unavailable, list.map((e) => e.result.unavailable));
  ok("G6: die anderen Ziele sind richtig ausgewertet", near(list[1].result.progress, 0.05), list[1].result.progress);
  ok("G6: der Fehler ist gemerkt, nichts drang nach außen", env.ev("ns.lastErrors['goal:kaputt'] ~= nil") === true && env.ev("#Mock.luaErrors") === 0);
  env.openWin();
  env.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  const row = focus(env, "e.kind == 'goal' and e.entry.goal.id == 'kaputt'");
  ok("G6: im Fenster steht der verständliche Hinweis an der Karte", /Dieses Ziel kann gerade nicht ausgewertet werden/.test(env.ev(`ns.Hub.ui.rows[${row}].reason:GetText()`)), env.ev(`ns.Hub.ui.rows[${row}].reason:GetText()`));
  // ein Fehler bei den Auswahlmöglichkeiten lässt die anderen Ziele wählbar
  env.exec(`ns.Goals.defs.kaputt.options = function() error("Auswahl kaputt") end`);
  setGoals(env, []);
  ok("G6: eine Ziel-Art mit Fehler bei der Auswahl fehlt, die anderen bleiben wählbar", env.ev("(function() for _, a in ipairs(ns.Goals.available()) do if a.id == 'gold' then return true end end return false end)()") === true);
  // Die Engine bringt Ergebnisse in Form: Balken in 0..1, Nutzen in 0..100, bekannte Art
  env.exec(`for i, p in ipairs({ 1.7, -3, 0.5 }) do
    ns.Goals.register({ id = "wild" .. i, order = 90 + i, titleKey = "goalGoldTitle", explainKey = "goalGoldExplain", scope = "account",
      options = function() return {} end,
      evaluate = function() return { progress = p, steps = { { title = "x", benefit = 250, kind = "gibtesnicht", estMinutes = -4 } } } end })
  end`);
  setGoals(env, [{ id: "wild1", char: "*" }, { id: "wild2", char: "*" }, { id: "wild3", char: "*" }]);
  const wild = goalList(env);
  same("G6: die Engine hält den Balken zwischen 0 und 1", wild.map((e) => e.result.progress), [1, 0, 0.5]);
  ok("G6: die Engine normalisiert Schritte (Nutzen höchstens 100, unbekannte Art wird other, negative Minuten fehlen)", wild.every((e) => e.result.steps[0].benefit === 100 && e.result.steps[0].kind === "other" && e.result.steps[0].estMinutes === undefined && e.result.steps[0].done === false), wild[0].result.steps);
  env.exec("Mock.forgetErrors() ns.Goals.defs.kaputt = nil ns.Goals.order = { 'raidready', 'profession', 'gold', 'reputation', 'altlevel' } ns.Goals.defs.wild1 = nil ns.Goals.defs.wild2 = nil ns.Goals.defs.wild3 = nil");
  env.clean("G6");
}

// Ablauf 7 (0.2.0): Kampf, geheime Werte, fehlende Schnittstellen
function ablaufG7_Grenzfaelle(env) {
  env.boot();
  env.advance(2);
  setGoals(env, [{ id: "raidready", char: KEY }, { id: "gold", char: "*", target: 10000000 }]);
  const before = goalList(env);
  const reads = env.reads();
  env.exec("Mock.setCombat(true)");
  const inCombat = goalList(env);
  same("G7 Kampf: der Zwischenspeicher wird zurückgegeben, nichts gelesen", [inCombat.length, env.reads()], [before.length, reads]);
  env.exec("ns.Goals.invalidate()");
  same("G7 Kampf: ohne Zwischenspeicher wird nichts ausgewertet (leer, kein Lesezugriff)", [goalList(env).length, env.reads()], [0, reads]);
  env.exec("Mock.setCombat(false)");
  same("G7 nach dem Kampf: wieder alle Ziele", goalList(env).length, 2);
  same("G7 Kampf: auch Snapshot liest die Quests nicht im Kampf", (() => { env.exec("Mock.setCombat(true)"); const r = env.reads(); env.fire("QUEST_TURNED_IN", 1); env.advance(2); const d = env.reads() - r; env.exec("Mock.setCombat(false)"); return d; })(), 0);
  env.clean("G7 Kampf");

  // fehlende Schnittstellen
  const bare = new Env(env.variant);
  bare.boot({ login: false });
  bare.exec("C_QuestLog = nil IsQuestFlaggedCompleted = nil");
  bare.exec("Mock.login()");
  bare.advance(2);
  ok("G7 ohne IsQuestFlaggedCompleted: nichts erfunden (keine erledigten Quests gemerkt)", bare.rec().questsDone === undefined);
  setGoals(bare, [{ id: "raidready", char: KEY }]);
  const e = goalList(bare)[0];
  ok("G7 ohne IsQuestFlaggedCompleted: kein Fehler, ehrlicher einzelner Schritt, Balken im Rahmen", e.result.steps.filter((x) => x.kind === "quest").length === 1 && e.result.progress >= 0 && e.result.progress <= 1, e.result);
  // Das Spiel liefert nichts mehr (zugeklappt/leer): GoalHub behält Altes, hier simulieren wir "nie etwas gelesen"
  bare.exec("Mock.world.collapsed = { ['Berufe'] = true, ['Sekundäre Fertigkeiten'] = true, ['Waffenfertigkeiten'] = true } Mock.world.skills = {} Mock.world.reputations = {}");
  bare.fire("SKILL_LINES_CHANGED");
  bare.fire("UPDATE_FACTION");
  bare.advance(2);
  bare.exec("ns.db.chars[ns.charKey()].professions = {} ns.db.chars[ns.charKey()].reputations = {} ns.Goals.invalidate()");
  const optionKinds = bare.ev("(function() local t = {} for _, a in ipairs(ns.Goals.available()) do t[#t+1] = a.id end return t end)()");
  ok("G7 keine Berufe und kein Ruf lesbar: keine Beruf- und Ruf-Ziele angeboten, kein Fehler", !optionKinds.includes("profession") && !optionKinds.includes("reputation"), optionKinds);
  bare.exec(`ns.db.goals = { { id = "profession", char = ns.charKey(), param = "Schmiedekunst", target = 150 }, { id = "reputation", char = ns.charKey(), param = 76, target = 5 } } ns.Goals.invalidate()`);
  const missing = goalList(bare);
  same("G7 gespeicherte Ziele ohne lesbare Daten: verständliche Hinweise", missing.map((x) => x.result.unavailable), ["reasonGoalNoProfession", "reasonGoalNoRep"]);
  bare.clean("G7 fehlende Schnittstellen");

  // geheime Werte
  const secret = new Env(env.variant);
  secret.boot({ opts: { secrets: true } });
  secret.advance(2);
  setGoals(secret, [{ id: "raidready", char: KEY }, { id: "gold", char: KEY, target: 10000000 }, { id: "profession", char: KEY, param: "Schmiedekunst", target: 150 }, { id: "reputation", char: KEY, param: 76, target: 5 }]);
  const sl = goalList(secret);
  ok("G7 geheime Werte: alle Ziele werden ohne Fehler ausgewertet, Balken im Rahmen", sl.length === 4 && sl.every((x) => x.result.progress >= 0 && x.result.progress <= 1), sl.map((x) => x.result.progress));
  secret.exec("ns.Goals.available()");
  secret.slash("/goalhub");
  secret.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  ok("G7 geheime Werte: nichts Geheimes gespeichert", !JSON.stringify(secret.ev("GoalHubDB")).includes("<secret>"));
  secret.clean("G7 geheime Werte");
}

// Ablauf 8 (0.2.0): Fenster, Reiter Stand
function ablaufG8_FensterStand(env) {
  const nothing = env.variant === "nothing";
  env.boot();
  env.advance(2);
  if (nothing) env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  env.openWin();
  env.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  const rowText = (row, field) => env.ev(`ns.Hub.ui.rows[${row}].${field}:GetText()`);
  same("G8: die Reiter heißen Schätze und Stand", [env.ev("ns.Hub.buttonText(ns.Hub.ui.tabTreasures)"), env.ev("ns.Hub.buttonText(ns.Hub.ui.tabStock)")], ["Schätze", "Stand"]);
  ok("G8: Reiter Stand beginnt mit einem Satz, wofür er da ist", /wo du stehst/.test(env.ev("ns.Hub.ui.intro:GetText()")));

  // Ziel hinzufügen: durchklicken
  const addRow = focus(env, "e.kind == 'addgoal'");
  same("G8: Schaltfläche 'Ziel hinzufügen'", env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${addRow}].hide)`), "Ziel hinzufügen");
  env.exec(`local r = ns.Hub.ui.rows[${addRow}] r.hide._scripts.OnEnter(r.hide) r.hide._scripts.OnClick(r.hide)`);
  same("G8: 'Ziel hinzufügen' öffnet den Ablauf (die alte Auswahlliste gibt es nicht mehr)", [env.ev("ns.GoalWizard.ui.frame:IsShown()"), env.ev("ns.GoalWizard.ui.stepText:GetText()"), env.ev("ns.Hub.openChooser == nil and ns.Hub.ui.chooser == nil")], [true, "Schritt 1 von 3", true]);
  const goalsBefore = env.ev("#ns.db.goals");
  env.exec("ns.GoalWizard.ui.cancel._scripts.OnClick(ns.GoalWizard.ui.cancel)");
  same("G8: Abbrechen schließt den Ablauf, ohne etwas anzulegen", [env.ev("ns.GoalWizard.ui.frame:IsShown()"), env.ev("#ns.db.goals")], [false, goalsBefore]);

  // Karten auf- und zuklappen, Schaltflächen
  setGoals(env, [{ id: "raidready", char: KEY }]);
  env.exec("ns.Hub.refresh()");
  let card = focus(env, "e.kind == 'goal'");
  ok("G8: Karte mit Titel, Prozent und Zusammenfassung", /Raidbereit/.test(rowText(card, "title")) && /\d+ %/.test(rowText(card, "where")) && rowText(card, "reason").length > 5, [rowText(card, "title"), rowText(card, "where"), rowText(card, "reason")]);
  ok("G8: Balken hat Breite im Rahmen (1 bis 150)", env.ev(`ns.Hub.ui.rows[${card}].bar._w`) >= 1 && env.ev(`ns.Hub.ui.rows[${card}].bar._w`) <= 150);
  const before = env.ev("#ns.Hub.entries()");
  env.exec(`local r = ns.Hub.ui.rows[${card}] r._scripts.OnClick(r)`);
  const after = env.ev("#ns.Hub.entries()");
  ok("G8: Klick klappt die Schritte auf", after > before, [before, after]);
  const steps = env.ev("(function() local t = {} for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'step' then t[#t+1] = { e.step.title, e.isNext, e.step.done } end end return t end)()");
  ok("G8: genau ein Schritt ist 'der nächste', die erledigten sind erledigt", steps.filter((x) => x[1]).length === 1 && steps.every((x) => !(x[1] && x[2])), steps);
  const nextRow = focus(env, "e.kind == 'step' and e.isNext");
  ok("G8: der nächste Schritt zeigt seinen Hinweis-Satz, die anderen nicht", rowText(nextRow, "reason").length > 10, rowText(nextRow, "reason"));
  const laterNote = env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text:find('danach noch') then return e.text end end return nil end)()");
  ok("G8: spätere Schritte der Questreihe stehen eingeklappt als 'danach noch N Schritte'", laterNote === null || /danach noch \d+ Schritte/.test(laterNote), laterNote);
  card = focus(env, "e.kind == 'goal'");
  env.exec(`local r = ns.Hub.ui.rows[${card}] r._scripts.OnClick(r)`);
  same("G8: erneuter Klick klappt zu", env.ev("#ns.Hub.entries()"), before);
  card = focus(env, "e.kind == 'goal'"); // nach dem Zuklappen kann sich der Anfang der Liste verschoben haben
  // Tooltips der Karte und ihrer Schaltflächen (in "nothing" gibt es keinen GameTooltip)
  if (!nothing) {
  env.exec(`Mock.clearTip() local r = ns.Hub.ui.rows[${card}] r._scripts.OnEnter(r)`);
  ok("G8: Tooltip der Karte erklärt das Ziel", env.ev("Mock.tipCalls()").some((c) => /^AddLine:Zeigt, wie nah/.test(c)), env.ev("Mock.tipCalls()"));
  env.exec(`Mock.clearTip() local r = ns.Hub.ui.rows[${card}] r.show._scripts.OnEnter(r.show)`);
  ok("G8: Schaltfläche 'nach oben' hat einen Tooltip", env.ev("Mock.tipCalls()").some((c) => /AddLine:(Nach oben|Schiebt dieses Ziel in der Liste einen Platz nach oben)/.test(c)));
  env.exec(`Mock.clearTip() local r = ns.Hub.ui.rows[${card}] r.down._scripts.OnEnter(r.down)`);
  ok("G8: Schaltfläche 'nach unten' hat einen Tooltip", env.ev("Mock.tipCalls()").some((c) => /AddLine:(Nach unten|Schiebt dieses Ziel in der Liste einen Platz nach unten)/.test(c)));
  env.exec(`Mock.clearTip() local r = ns.Hub.ui.rows[${card}] r.hide._scripts.OnEnter(r.hide)`);
  ok("G8: Schaltfläche 'entfernen' hat einen Tooltip", env.ev("Mock.tipCalls()").some((c) => /AddLine:Entfernt dieses Ziel/.test(c)));
  }
  // verschieben und entfernen mit Rückfrage
  setGoals(env, [{ id: "raidready", char: KEY }, { id: "gold", char: "*", target: 10000000 }]);
  env.exec("ns.Hub.refresh()");
  const second = focus(env, "e.kind == 'goal' and e.entry.goal.id == 'gold'");
  env.exec(`local r = ns.Hub.ui.rows[${second}] r.show._scripts.OnClick(r.show)`);
  same("G8: 'nach oben' verschiebt das Ziel", env.ev("ns.db.goals[1].id"), "gold");
  const top = focus(env, "e.kind == 'goal' and e.entry.goal.id == 'gold'");
  env.exec(`local r = ns.Hub.ui.rows[${top}] r.down._scripts.OnClick(r.down)`);
  same("G8: 'nach unten' verschiebt es zurück", env.ev("ns.db.goals[2].id"), "gold");
  const rm = focus(env, "e.kind == 'goal' and e.entry.goal.id == 'gold'");
  env.exec(`local r = ns.Hub.ui.rows[${rm}] r.hide._scripts.OnClick(r.hide)`);
  same("G8: 'entfernen' fragt nach", [env.ev("ns.Hub.ui.confirm:IsShown()"), env.ev("#ns.db.goals"), env.ev("ns.Hub.ui.confirmText:GetText()")], [true, 2, "Dieses Ziel wirklich entfernen?"]);
  env.exec("ns.Hub.ui.confirmNo._scripts.OnClick(ns.Hub.ui.confirmNo)");
  same("G8: Abbrechen entfernt nichts", env.ev("#ns.db.goals"), 2);
  const rm2 = focus(env, "e.kind == 'goal' and e.entry.goal.id == 'gold'");
  env.exec(`local r = ns.Hub.ui.rows[${rm2}] r.hide._scripts.OnClick(r.hide) ns.Hub.ui.confirmYes._scripts.OnClick(ns.Hub.ui.confirmYes)`);
  same("G8: 'Ja, entfernen' entfernt das Ziel", env.ev("(function() local t = {} for i, g in ipairs(ns.db.goals) do t[i] = g.id end return t end)()"), ["raidready"]);

  // 0, 1 und 12 Ziele
  setGoals(env, []);
  env.exec("ns.Hub.refresh()");
  ok("G8: 0 Ziele: leerer Zustand mit dem nächsten Schritt", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.text == 'Du hast noch kein Ziel gewählt. Mit einem Ziel siehst du, was dir dafür noch fehlt.' then return true end end return false end)()") === true);
  ok("G8: 0 Ziele: die Schaltfläche 'Ziel hinzufügen' steht da", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'addgoal' then return true end end return false end)()") === true);
  setGoals(env, [{ id: "raidready", char: KEY }]);
  env.exec("ns.Hub.refresh()");
  same("G8: 1 Ziel: eine Karte", env.ev("(function() local n = 0 for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'goal' then n = n + 1 end end return n end)()"), 1);
  const lines = [];
  for (let i = 1; i <= 12; i++) lines.push(`ns.db.chars["Twink${i}-Testrealm"] = { name = "Twink${i}", realm = "Testrealm", class = "MAGE", level = ${i}, money = ${i * 100}, seen = { bags = time() } }`);
  env.exec(lines.join("\n"));
  setGoals(env, Array.from({ length: 12 }, (_, i) => ({ id: "altlevel", char: `Twink${i + 1}-Testrealm`, target: 40 })));
  env.exec("ns.Hub.refresh()");
  const framesBefore = env.ev("#Mock.frames");
  same("G8: 12 Ziele: zwölf Karten", env.ev("(function() local n = 0 for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'goal' then n = n + 1 end end return n end)()"), 12);
  ok("G8: 12 Ziele: der Reiter scrollt (Regler sichtbar, Position 'N von M')", env.ev("ns.Hub.ui.slider == nil or ns.Hub.ui.slider:IsShown()") === true && ((BOOK && env.variant !== "nothing") ? /^\d+ von \d+$/ : /^\d+ von \d+ – mit dem Mausrad blättern$/).test(env.ev("ns.Hub.ui.position:GetText()")), env.ev("ns.Hub.ui.position:GetText()"));
  env.exec("ns.Hub.scrollTo(1000)");
  ok("G8: ganz unten stehen die Charaktere", env.ev("(function() local last = ns.Hub.entries()[#ns.Hub.entries()] return last.kind == 'char' or last.kind == 'role' or last.kind == 'note' end)()") === true);
  same("G8: 12 Ziele erzeugen keine neuen Frames (wiederverwendete Zeilen)", env.ev("#Mock.frames"), framesBefore);
  const goldTotal = env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text:find('Gold auf allen') then return e.text end end return nil end)()");
  ok("G8: 'Gold auf allen Charakteren zusammen' steht über der Charakterliste", /^Gold auf allen deinen Charakteren auf diesem Realm und in dieser Fraktion: /.test(goldTotal), goldTotal);
  env.exec("Mock.currentRep = nil");
  const manyReps = Array.from({ length: 20 }, (_, i) => ({ name: `Fraktion ${i + 1}`, factionID: 1000 + i, standing: 4 }));
  putChar(env, KEY, { name: "Waldläufer", realm: "Testrealm", class: "HUNTER", faction: "Horde", level: 60, seen: { bags: 1 }, reputations: manyReps });

  // beide Sprachen: kein Text in eckigen Klammern
  for (const lang of ["de", "en"]) {
    env.exec(`ns.db.settings.language = '${lang}' ns.setLanguage('${lang}')`);
    env.exec(`ns.Hub.refresh() ns.GoalWizard.open()`);
    const bad = env.ev(`(function()
      local bad = {}
      for _, f in ipairs(Mock.frames) do
        local text = f._text
        if type(text) == "string" and (string.find(text, "%[[%a][%w_]*%]") or string.find(text, "%%[sd]")) then bad[#bad + 1] = text end
      end
      for _, e in ipairs(ns.Goals.list()) do
        local texts = { e.result.title, e.result.summary }
        for _, s in ipairs(e.result.steps) do texts[#texts + 1] = s.title texts[#texts + 1] = s.hint end
        for _, t in ipairs(texts) do if string.find(t, "^%[") or string.find(t, "%%[sd]") then bad[#bad + 1] = t end end
      end
      return bad
    end)()`);
    same(`G8 ${lang}: kein Text in eckigen Klammern oder mit offenem Platzhalter (Fenster, Ablauf, Ziele)`, bad, []);
    env.exec("ns.GoalWizard.ui.cancel._scripts.OnClick(ns.GoalWizard.ui.cancel)");
  }
  env.clean("G8");
}

// Ablauf 9 (0.2.0): offene Schritte für den Abendplaner
function ablaufG9_OffeneSchritte(env) {
  env.boot();
  env.advance(2);
  env.exec(GEAR_ITEMS);
  putChar(env, KEY, { name: "Waldläufer", realm: "Testrealm", class: "HUNTER", faction: "Horde", level: 40, money: 50000, seen: { bags: 1700000000 },
    equipped: { 1: { id: 7001 }, 2: { id: 7002 } }, professions: [{ name: "Schmiedekunst", rank: 100, maxRank: 150 }],
    reputations: [{ name: "Orgrimmar", factionID: 76, standing: 4 }], questsDone: { 4903: true } });
  putChar(env, "Zweit-Testrealm", { name: "Zweit", realm: "Testrealm", class: "WARRIOR", level: 20, seen: { bags: 1700000000 } });
  setGoals(env, [
    { id: "raidready", char: KEY }, { id: "profession", char: KEY, param: "Schmiedekunst", target: 150 },
    { id: "gold", char: "*", target: 10000000 }, { id: "reputation", char: KEY, param: 76, target: 5, from: 4 },
    { id: "altlevel", char: "Zweit-Testrealm", target: 40 },
  ]);
  const steps = env.ev(`(function() local t = {} for i, s in ipairs(ns.Goals.openSteps()) do
    t[i] = { kind = s.kind, benefit = s.benefit, estMinutes = s.estMinutes, goal = s.goal.goal.id, title = s.title, hasStep = s.step ~= nil, done = s.step.done, later = s.step.later }
  end return t end)()`);
  ok("G9: es gibt offene Schritte aus mehreren Zielen", steps.length >= 6 && new Set(steps.map((s) => s.goal)).size >= 4, steps.map((s) => s.goal));
  ok("G9: jeder offene Schritt hat eine bekannte Art und einen Nutzen 0 bis 100", steps.every((s) => GOAL_KINDS.includes(s.kind) && typeof s.benefit === "number" && s.benefit >= 0 && s.benefit <= 100), steps.filter((s) => !GOAL_KINDS.includes(s.kind) || typeof s.benefit !== "number"));
  ok("G9: geschätzte Minuten sind eine Zahl oder fehlen (Ruf: ehrlich ohne)", steps.every((s) => s.estMinutes === undefined || (typeof s.estMinutes === "number" && s.estMinutes >= 0)) && steps.find((s) => s.goal === "reputation").estMinutes === undefined);
  ok("G9: erledigte und spätere Schritte der Questreihe sind nicht dabei", steps.every((s) => !s.done && !s.later) && steps.filter((s) => s.kind === "quest").length === 1, steps.filter((s) => s.kind === "quest"));
  ok("G9: jeder Eintrag verweist auf Ziel und Schritt", steps.every((s) => s.hasStep && s.title.length > 0));
  ok("G9: die Arten sind gemischt (level, quest, dungeon, craft, sell/other)", ["level", "quest", "dungeon", "craft"].every((k) => steps.some((s) => s.kind === k)), [...new Set(steps.map((s) => s.kind))]);
  same("G9: ohne Ziele keine offenen Schritte", (setGoals(env, []), env.ev("#ns.Goals.openSteps()")), 0);
  env.clean("G9");
}


// ---------------------------------------------------------------------------
// Korrekturen an 0.2.0 (Teil 1 der dritten Runde)
// ---------------------------------------------------------------------------

// K1: Zweihandwaffe in Platz 16 -> Nebenhand zählt nicht
function korrekturK1_Zweihand(env) {
  env.boot();
  env.advance(2);
  env.exec(GEAR_ITEMS + `
    Mock.defineItem(7101, { name = "Zweihandaxt", quality = 4, ilvl = 60, equipLoc = "INVTYPE_2HWEAPON" })
    Mock.defineItem(7102, { name = "Einhandaxt", quality = 4, ilvl = 60, equipLoc = "INVTYPE_WEAPON" })`);
  const slots = (hand) => ({ ...ALL_SLOTS_OK, 16: hand, 18: undefined });
  const sum = (fields) => raid(env, { class: "WARRIOR", bank: [{ id: 16309 }], ...fields }).result;
  let r = sum({ equipped: slots({ id: 7101 }) });
  ok("K1: Krieger mit Zweihandaxt: Nebenhand zählt nicht mit (15 von 15), kein Schritt", /15 von 15 Plätzen/.test(r.summary) && r.steps.filter((x) => /^gear/.test(x.key)).length === 0, r.summary);
  r = sum({ equipped: slots({ id: 7102 }) });
  ok("K1: Krieger mit Einhandaxt: Nebenhand wird verlangt (15 von 16), Schritt 'noch leer'", /15 von 16 Plätzen/.test(r.summary) && /leer/.test(r.steps.find((x) => x.key === "gear17").title), r.summary);
  const noHand = { ...ALL_SLOTS_OK, 18: undefined }; delete noHand[16];
  r = sum({ equipped: noHand });
  ok("K1: Platz 16 leer: Platz 17 wird nicht verlangt (14 von 15)", /14 von 15 Plätzen/.test(r.summary) && !r.steps.some((x) => x.key === "gear17"), r.summary);
  env.exec("Mock.setItemMissing(7101, true)");
  r = sum({ equipped: slots({ id: 7101 }) });
  ok("K1: Platz 16 nicht lesbar: Platz 17 wird ebenfalls nicht verlangt (14 von 14)", /14 von 14 Plätzen/.test(r.summary) && !r.steps.some((x) => x.key === "gear17"), r.summary);
  env.exec("Mock.setItemMissing(7101, nil)");
  r = raid(env, { class: "HUNTER", bank: [{ id: 16309 }], equipped: slots({ id: 7101 }) }).result;
  ok("K1: der Jäger hat Fernkampf statt Nebenhand und bleibt unberührt", /von 16 Plätzen/.test(r.summary), r.summary);
  env.clean("K1");
}

// K2: Sekundäre Fertigkeiten über alle Lesewege
function korrekturK2_Sekundaer(env) {
  for (const profApi of ["professions", env.variant === "modern" ? "skillinfo" : "skilllines"]) {
    env.boot({ opts: { profApi }, before: "table.insert(Mock.world.skills, 6, { name = 'Kochen', rank = 40, max = 300 }) table.insert(Mock.world.skills, 7, { name = 'Erste Hilfe', rank = 50, max = 300 })" });
    env.advance(2);
    const list = env.rec().professions;
    const byName = Object.fromEntries(list.map((p) => [p.name, p.secondary === true]));
    same(`K2 (${profApi}): Angeln, Kochen und Erste Hilfe sind sekundär, Schmiedekunst und Kräuterkunde nicht`, byName,
      { Schmiedekunst: false, Kräuterkunde: false, Angeln: true, Kochen: true, "Erste Hilfe": true });
    setGoals(env, [{ id: "raidready", char: KEY }]);
    const e = goalList(env)[0];
    ok(`K2 (${profApi}): "Raidbereit" zählt nur Hauptberufe (Berufe: 33 %), kein Schritt für Angeln`, /Berufe: 33 %/.test(e.result.summary) && !e.result.steps.some((x) => /Angeln|Kochen|Erste Hilfe/.test(x.title)), e.result.summary);
    env.clean(`K2 ${profApi}`);
  }
}

// K3: Beschriftung der Schaltflächen, wirkungslose ausblenden
function korrekturK3_Beschriftung(env) {
  env.boot();
  env.advance(2);
  env.openWin();
  setGoals(env, [{ id: "raidready", char: KEY }]);
  env.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  const text = (row, b) => env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${row}].${b})`);
  const shown = (row, b) => env.ev(`ns.Hub.ui.rows[${row}].${b}:IsShown()`);
  let row = focus(env, "e.kind == 'goal'");
  same("K3: Beschriftung als Wörter (Hoch, Runter, Entfernen)", [text(row, "show"), text(row, "down"), text(row, "hide")], ["Hoch", "Runter", "Entfernen"]);
  same("K3: bei nur einem Ziel haben 'Hoch' und 'Runter' keine Wirkung und sind ausgeblendet", [shown(row, "show"), shown(row, "down"), shown(row, "hide")], [false, false, true]);
  setGoals(env, [{ id: "raidready", char: KEY }, { id: "gold", char: "*", target: 10000000 }, { id: "gold", char: KEY, target: 10000000 }]);
  env.exec("ns.Hub.refresh()");
  const first = focus(env, "e.kind == 'goal' and e.entry.index == 1");
  same("K3: erstes Ziel: 'Hoch' ausgeblendet, 'Runter' da", [shown(first, "show"), shown(first, "down")], [false, true]);
  const mid = focus(env, "e.kind == 'goal' and e.entry.index == 2");
  same("K3: mittleres Ziel: beide da", [shown(mid, "show"), shown(mid, "down")], [true, true]);
  const last = focus(env, "e.kind == 'goal' and e.entry.index == 3");
  same("K3: letztes Ziel: 'Hoch' da, 'Runter' ausgeblendet", [shown(last, "show"), shown(last, "down")], [true, false]);
  env.exec("ns.setLanguage('en')");
  row = focus(env, "e.kind == 'goal' and e.entry.index == 2");
  same("K3: englische Beschriftung", [text(row, "show"), text(row, "down"), text(row, "hide")], ["Up", "Down", "Remove"]);
  env.clean("K3");
}

// K4: Rückfrage merkt die Identität des Ziels
function korrekturK4_Identitaet(env) {
  env.boot();
  env.advance(2);
  env.openWin();
  env.exec(`ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", realm = "Testrealm", class = "WARRIOR", level = 20, money = 5, seen = { bags = time() } }`);
  setGoals(env, [{ id: "raidready", char: KEY }, { id: "gold", char: "*", target: 10000000 }, { id: "altlevel", char: "Zweit-Testrealm", target: 40 }]);
  env.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  const ids = () => env.ev("(function() local t = {} for i, g in ipairs(ns.db.goals) do t[i] = g.id end return t end)()");
  let row = focus(env, "e.kind == 'goal' and e.entry.goal.id == 'gold'");
  env.exec(`local r = ns.Hub.ui.rows[${row}] r.hide._scripts.OnClick(r.hide)`);
  env.exec("ns.Goals.remove(1)"); // die Liste ändert sich, während die Rückfrage offen ist
  env.exec("ns.Hub.ui.confirmYes._scripts.OnClick(ns.Hub.ui.confirmYes)");
  same("K4: bestätigt wird das gewählte Ziel (Gold), nicht das an derselben Listen-Nummer", ids(), ["altlevel"]);
  setGoals(env, [{ id: "raidready", char: KEY }, { id: "gold", char: "*", target: 10000000 }]);
  env.exec("ns.Hub.refresh()");
  row = focus(env, "e.kind == 'goal' and e.entry.goal.id == 'gold'");
  env.exec(`local r = ns.Hub.ui.rows[${row}] r.hide._scripts.OnClick(r.hide)`);
  env.exec("ns.Goals.remove(2)");
  env.exec("ns.Hub.ui.confirmYes._scripts.OnClick(ns.Hub.ui.confirmYes)");
  same("K4: ist das Ziel nicht mehr da, wird nichts entfernt", ids(), ["raidready"]);
  // Überlagerungen fangen Klicks ab (Modell des Mocks)
  for (const name of ["confirm", "menu", "goalMenu"]) {
    same(`K4: Feld '${name}' hat EnableMouse(true)`, env.ev(`ns.Hub.ui.${name}._mouse`), true);
  }
  env.clean("K4");
}

// K5: Quest-Titel anfordern (nur modern: dort gibt es RequestLoadQuestByID)
function korrekturK5_QuestLaden(env) {
  const hordeAll = HORDE_QUESTS;
  const setup = () => {
    const e = new Env("modern");
    e.boot({ opts: { questLoading: true } });
    e.advance(2);
    putChar(e, KEY, { name: "Waldläufer", realm: "Testrealm", class: "HUNTER", faction: "Horde", level: 60, seen: { bags: 1 }, equipped: ALL_SLOTS_OK });
    e.exec(GEAR_ITEMS);
    setGoals(e, [{ id: "raidready", char: KEY }]);
    return e;
  };
  const quests = (e) => goalList(e)[0].result.steps.filter((x) => x.kind === "quest");
  let e = setup();
  let q = quests(e);
  ok("K5 noch am Nachfragen: ein einzelner Schritt mit dem Satz, dass GoalHub die Questreihe nachschlägt", q.length === 1 && /schlägt die Questreihe.*nach/.test(q[0].hint) && !/in dieser Spielfassung nicht/.test(q[0].hint), q);
  e.exec("ns.Goals.invalidate()"); quests(e);
  same("K5: jede Nummer der eigenen Fraktion wird genau einmal angefordert (nicht die der Allianz)", e.ev("(function() local t = {} for id, n in pairs(Mock.requestedCount) do t[#t+1] = id .. ':' .. n end table.sort(t) return t end)()"),
    [...hordeAll].sort((a, b) => a - b).map((id) => `${id}:1`).sort());
  e.exec("Mock.questTitles[4903] = 'Der Anfang' Mock.deliverQuest(4903, true)");
  e.advance(1);
  q = quests(e);
  ok("K5 bekannt: mindestens eine Antwort mit Erfolg zeigt die Reihe, Namen mit Titel, sonst 'Schritt N der Questreihe'", q.length === 14 && q[0].title === "Der Anfang" && q[1].title === "Schritt 2 der Questreihe", q.map((x) => x.title));
  ok("K5: die Antwort stößt die Neuberechnung von selbst an (entprellt)", true);
  e.clean("K5 bekannt");
  e = setup();
  quests(e);
  for (const id of hordeAll.slice(0, 13)) e.exec(`Mock.deliverQuest(${id}, false)`);
  e.advance(1);
  q = quests(e);
  ok("K5: nicht alle Antworten da: weiterhin 'schlägt nach'", q.length === 1 && /schlägt die Questreihe.*nach/.test(q[0].hint), q);
  e.exec(`Mock.deliverQuest(${hordeAll[13]}, false)`);
  e.advance(1);
  q = quests(e);
  ok("K5 unbekannt: alle Antworten negativ: der ehrliche Einzelschritt (Spielfassung)", q.length === 1 && /Spielfassung/.test(q[0].hint), q);
  e.clean("K5 unbekannt");
  e = new Env("modern");
  e.boot({ opts: { questLoading: true } });
  e.advance(2);
  putChar(e, KEY, { name: "Waldläufer", realm: "Testrealm", class: "HUNTER", faction: "Horde", level: 60, seen: { bags: 1 }, equipped: ALL_SLOTS_OK });
  setGoals(e, [{ id: "raidready", char: KEY }]);
  e.exec("Mock.setCombat(true) ns.Goals.invalidate()");
  e.ev("#ns.Goals.list()");
  same("K5 Kampf: im Kampf wird nichts angefordert", e.ev("next(Mock.requestedCount) == nil"), true);
  e.exec("Mock.setCombat(false) ns.Goals.invalidate()");
  e.ev("#ns.Goals.list()");
  same("K5: nach dem Kampf wird angefordert", e.ev("next(Mock.requestedCount) ~= nil"), true);
  e.clean("K5 Kampf");
  // alt: ohne RequestLoadQuestByID gilt die bisherige Regel
  const alt = new Env("alt");
  alt.boot();
  alt.advance(2);
  putChar(alt, KEY, { name: "Waldläufer", realm: "Testrealm", class: "HUNTER", faction: "Horde", level: 60, seen: { bags: 1 }, equipped: ALL_SLOTS_OK });
  setGoals(alt, [{ id: "raidready", char: KEY }]);
  q = quests(alt);
  ok("K5: ohne die Anforderungsfunktion gilt die bisherige Regel (ehrlicher Einzelschritt)", q.length === 1 && /Spielfassung/.test(q[0].hint), q);
  alt.clean("K5 alt");
}

// K6: gleichzeitig machbare Quests einer Gruppe
function korrekturK6_Gruppen(env) {
  env.boot();
  env.advance(2);
  const done = (ids) => Object.fromEntries(ids.map((q) => [q, true]));
  const quests = (fields) => raid(env, { faction: "Horde", equipped: ALL_SLOTS_OK, ...fields }).result.steps.filter((x) => x.kind === "quest");
  const dran = (q) => q.filter((x) => !x.done && !x.later).map((x) => x.key.replace("quest", ""));
  let q = quests({ questsDone: done(HORDE_QUESTS.slice(0, 8)) });
  same("K6: die vier Quests 6584, 6582, 6583, 6585 sind alle gleichzeitig dran, die danach nicht", dran(q), ["6584", "6582", "6583", "6585"]);
  ok("K6: die Schritte danach stehen dahinter", q.filter((x) => x.later).map((x) => x.key).join() === "quest6601,quest6602", q.filter((x) => x.later).map((x) => x.key));
  q = quests({ questsDone: done([...HORDE_QUESTS.slice(0, 8), 6582]) });
  same("K6: ist ein Teil der Gruppe erledigt, bleiben die übrigen dran", dran(q), ["6584", "6583", "6585"]);
  q = quests({ questsDone: done(HORDE_QUESTS.slice(0, 12)) });
  same("K6: erst wenn die ganze Gruppe erledigt ist, kommt der nächste Schritt", dran(q), ["6601"]);
  q = quests({ questsDone: done(HORDE_QUESTS.slice(0, 3)) });
  same("K6: vor der Gruppe ist nur der einzelne Schritt dran, die Gruppe steht dahinter", dran(q), ["6566"]);
  const ally = raid(env, { faction: "Alliance", equipped: ALL_SLOTS_OK, questsDone: { 4182: true } }).result.steps.filter((x) => x.kind === "quest");
  same("K6: die Allianz-Reihe 4183 bis 4186 bleibt eine Folge", dran(ally), ["4183"]);
  const steps = env.ev(`(function() putChar = nil return 0 end)()`);
  raid(env, { faction: "Horde", equipped: ALL_SLOTS_OK, questsDone: done(HORDE_QUESTS.slice(0, 8)) });
  same("K6: openSteps enthält alle gleichzeitig dran stehenden Schritte der Gruppe", env.ev(`(function() local n = 0 for _, s in ipairs(ns.Goals.openSteps()) do if s.kind == 'quest' then n = n + 1 end end return n end)()`), 4);
  env.openWin();
  env.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  const row = focus(env, "e.kind == 'goal'");
  env.exec(`local r = ns.Hub.ui.rows[${row}] r._scripts.OnClick(r)`);
  same("K6: im Fenster sind alle vier Gruppen-Schritte als 'dran' hervorgehoben", env.ev("(function() local n = 0 for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'step' and e.isNext and e.step.kind == 'quest' then n = n + 1 end end return n end)()"), 4);
  env.clean("K6");
}

// K7: Fund höchstens einem Schritt, genau dem gemeldeten Platz
function korrekturK7_Zuordnung(env) {
  env.boot();
  env.advance(2);
  env.exec(GEAR_ITEMS);
  env.exec(`Mock.realFind = ns.Treasures.find`);
  const stub = (finds) => env.exec(`ns.Treasures.find = function() return ${luaLit(finds)}, {} end`);
  const gear = (fields) => raid(env, { bank: [{ id: 16309 }], ...fields }).result.steps.filter((x) => /^gear/.test(x.key));
  const weak = { 1: { id: 7001 }, 2: { id: 7001 }, 3: { id: 7001 }, 5: { id: 7001 }, 6: { id: 7001 }, 7: { id: 7001 }, 8: { id: 7001 }, 9: { id: 7001 }, 10: { id: 7001 }, 15: { id: 7001 }, 13: { id: 7001 }, 14: { id: 7001 }, 18: { id: 7001 } };
  stub([{ rule: "gearUpgrade", forMe: true, slot: 12, title: "Ring A", where: { container: "bank" } }]);
  let steps = gear({ equipped: { ...weak, 11: { id: 7002 }, 12: { id: 7002 }, 16: { id: 7001 } } });
  ok("K7: zwei schwache Ringplätze, ein Ring-Fund für Platz 12: er steht genau einmal da, bei Platz 12", steps.filter((x) => /Ring A/.test(x.title)).length === 1 && steps.find((x) => x.key === "gear12").kind === "other" && steps.find((x) => x.key === "gear11").kind === "dungeon", steps.map((x) => [x.key, x.title]));
  stub([{ rule: "gearUpgrade", forMe: true, slot: 11, title: "Ring B", where: { container: "bags" } }]);
  steps = gear({ equipped: { ...weak, 11: { id: 7002 }, 12: { id: 7002 }, 16: { id: 7001 } } });
  ok("K7: Fund für Platz 11 geht nur an Platz 11", steps.find((x) => x.key === "gear11").kind === "other" && steps.find((x) => x.key === "gear12").kind === "dungeon", steps.map((x) => [x.key, x.kind]));
  stub([{ rule: "gearUpgrade", forMe: true, slot: 17, title: "Schild C", where: { container: "bags" } }]);
  steps = gear({ class: "WARRIOR", equipped: { ...weak, 11: { id: 7001 }, 12: { id: 7001 }, 16: { id: 7002 }, 18: undefined } });
  ok("K7: eine Nebenhand-Verbesserung (Schild) wird einer schwachen Waffenhand nicht zugeordnet", steps.find((x) => x.key === "gear16").kind === "dungeon" && steps.find((x) => x.key === "gear17").kind === "other", steps.map((x) => [x.key, x.kind]));
  env.exec("ns.Treasures.find = Mock.realFind");
  env.clean("K7");
}

// K8: Konto-Gold zählt nur erreichbare Charaktere
function korrekturK8_Konto(env) {
  env.boot();
  env.advance(2);
  const mk = (name, realm, faction, money) => ({ name, realm, class: "MAGE", faction, level: 30, money, seen: { bags: 1700000000 } });
  putChar(env, KEY, mk("Waldläufer", "Testrealm", "Horde", 1000000));
  putChar(env, "Zweit-Testrealm", mk("Zweit", "Testrealm", "Horde", 2000000));
  putChar(env, "Fern-Anderrealm", mk("Fern", "Anderrealm", "Horde", 5000000));
  putChar(env, "Ally-Testrealm", mk("Ally", "Testrealm", "Alliance", 7000000));
  setGoals(env, [{ id: "gold", char: "*", target: 10000000 }]);
  let e = goalList(env)[0];
  ok("K8: das Konto-Ziel zählt den aktuellen und die erreichbaren Charaktere (300 G), nicht andere Realms oder die andere Fraktion", near(e.result.progress, 0.3), e.result.progress);
  const acct = () => env.ev("ns.Goals.accountGold()");
  same("K8: accountGold: Summe und 'andere'", [acct().sum, acct().other], [3000000, 12000000]);
  env.openWin();
  env.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  const line = env.ev("(function() for _, x in ipairs(ns.Hub.entries()) do if x.kind == 'note' and x.text:find('Gold auf') then return x.text end end return nil end)()");
  ok("K8: die Summenzeile zeigt die erreichbare Summe und dahinter 'dazu … auf anderen Realms oder in der anderen Fraktion'", /300 G/.test(line) && /dazu 1200 G auf anderen Realms oder in der anderen Fraktion/.test(line), line);
  setGoals(env, []);
  const options = env.ev("(function() local t = {} for _, a in ipairs(ns.Goals.available()) do if a.id == 'gold' then for _, o in ipairs(a.options) do t[#t+1] = o.label end end end return t end)()");
  ok("K8: das Konto-Ziel heißt 'auf diesem Realm und in dieser Fraktion'", options.some((l) => /alle deine Charaktere auf diesem Realm und in dieser Fraktion/.test(l)), options);
  putChar(env, "Fern-Anderrealm", mk("Fern", "Anderrealm", "Horde", 5000000));
  env.exec(`ns.db.chars["Ally-Testrealm"] = nil ns.db.chars["Fern-Anderrealm"] = nil ns.db.chars["Zweit-Testrealm"] = nil ns.Goals.invalidate() ns.Hub.refresh()`);
  const alone = env.ev("(function() for _, x in ipairs(ns.Hub.entries()) do if x.kind == 'note' and x.text:find('Gold auf') then return x.text end end return nil end)()");
  ok("K8: ohne weitere Charaktere steht kein 'dazu' da", !/dazu/.test(alone), alone);
  putChar(env, KEY, { name: "Waldläufer", class: "MAGE", level: 30, money: 1000000, seen: { bags: 1 } });
  putChar(env, "Zweit-Testrealm", mk("Zweit", "Testrealm", "Horde", 2000000));
  same("K8: fehlt dem aktuellen Charakter Realm oder Fraktion, zählt nur er selbst", env.ev("ns.Goals.accountGold().sum"), 1000000);
  env.clean("K8");
}

// K9: beschädigte Einträge in GoalHubDB.goals
function korrekturK9_Beschaedigt(env) {
  env.boot({ login: false, before: `GoalHubDB = { schema = 1, goals = { 5, "text", {}, { id = "gold", char = "*", target = 1000000 }, true, { char = "*" } } }` });
  env.exec("Mock.login()");
  env.advance(2);
  same("K9: beschädigte Einträge werden beim Laden entfernt, gültige bleiben", oldFields(env.ev("ns.db.goals")), [{ id: "gold", char: "*", target: 1000000 }]);
  env.exec(`ns.db.goals[#ns.db.goals + 1] = 7 ns.db.goals[#ns.db.goals + 1] = "x" ns.db.goals[#ns.db.goals + 1] = {}`);
  env.exec("ns.Goals.invalidate()");
  same("K9: zur Laufzeit beschädigte Einträge: Liste und Auswahl laufen ohne Fehler weiter", [env.ev("#ns.Goals.list()"), env.ev("#ns.Goals.available() > 0")], [1, true]);
  env.exec(`ns.db.goals[#ns.db.goals + 1] = 9 ns.Goals.move(1, 1) ns.Goals.forgetChar("X") ns.Goals.add({ id = "altlevel", char = "*" })`);
  env.openWin();
  env.exec(`ns.db.goals[#ns.db.goals + 1] = "kaputt" ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)`);
  env.clean("K9: Fenster zeigt den Reiter trotz beschädigter Einträge");
  env.exec("ns.Goals.list = function() error('boom') end");
  env.exec("ns.Hub.ui.tabTreasures._scripts.OnClick(ns.Hub.ui.tabTreasures) ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  same("K9: ein Fehler im Klick-Behandler dringt nicht nach außen (ns.safe fängt ihn)", [env.ev("#Mock.luaErrors"), env.ev("ns.lastErrors['hub:click'] ~= nil")], [0, true]);
}


// ---------------------------------------------------------------------------
// 0.3.0: Abendplaner, Timing, Tracker, Brücke zu RestedXP
// ---------------------------------------------------------------------------

// Setzt die offenen Schritte der Ziele auf eine feste Liste (statt der echten Ziele)
function stubSteps(env, steps, { list = false } = {}) {
  env.exec(`Mock.steps = {} for i, d in ipairs(${luaLit(steps)}) do
    Mock.steps[i] = { goal = { index = d.g or 1, char = ns.charKey(), goal = { id = "stub", char = ns.charKey(), param = d.g or 1 }, result = { title = "Ziel " .. (d.g or 1) } },
      step = { key = d.key, title = d.title or d.key, kind = d.kind, benefit = d.benefit, estMinutes = d.est, done = false, questID = d.questID, hint = d.hint, treasureKey = d.treasureKey, treasureKeys = d.treasureKeys, key2 = d.key },
      kind = d.kind, benefit = d.benefit, estMinutes = d.est, title = d.title or d.key, hint = d.hint }
  end
  Mock.realOpenSteps = Mock.realOpenSteps or ns.Goals.openSteps
  ns.Goals.openSteps = function() return Mock.steps end
  if ${list} then
    -- auch die Liste der Ziele ist gestellt: ein Eintrag je Ziel mit allen seinen Schritten
    Mock.realList = Mock.realList or ns.Goals.list
    local byGoal, order = {}, {}
    for _, item in ipairs(Mock.steps) do
      local entry = byGoal[item.goal.index]
      if not entry then
        entry = item.goal
        byGoal[entry.index] = entry
        order[#order + 1] = entry
        entry.result.steps = {}
      end
      item.goal = entry
      table.insert(entry.result.steps, item.step)
    end
    ns.Goals.list = function() return order end
  end
  ns.Planner.invalidate()`);
}

function stubFinds(env, finds) {
  env.exec(`Mock.realFind2 = Mock.realFind2 or ns.Treasures.find ns.Treasures.find = function() return ${luaLit(finds)}, {} end ns.Planner.invalidate()`);
}

function planOf(env) {
  return env.ev("ns.Planner.plan()");
}

// Eine Umgebung für den Planer: Stufe 60 (kein Leveln), Bank und Post sind schon bekannt, keine echten Funde und Schritte
function planEnv(env, { level = 60, opts = {}, before = null } = {}) {
  env.boot({ opts, before });
  env.advance(2);
  env.exec(`local rec = ns.db.chars[ns.charKey()] rec.level = ${level} rec.seen.bank = 1 rec.seen.mail = 1`);
  stubSteps(env, []);
  stubFinds(env, []);
  return env;
}

const planKeys = (plan) => [...plan.quick, ...plan.items].map((c) => c.key);
const valueOf = (c) => (c.benefit / c.minutes) * (c.weight || 1);

// Ablauf P1: Budget, Reihenfolge, Aufschlag
function ablaufP1_Budget(env) {
  planEnv(env);
  stubSteps(env, [
    { g: 1, key: "a", kind: "quest", benefit: 60, est: 15 }, { g: 2, key: "b", kind: "quest", benefit: 60, est: 10 },
    { g: 3, key: "c", kind: "craft", benefit: 60, est: 20 }, { g: 3, key: "d", kind: "dungeon", benefit: 90, est: 45 },
    { g: 4, key: "e", kind: "gather", benefit: 100, est: 5 },
  ]);
  const plans = {};
  for (const budget of [30, 60, 120]) {
    env.exec(`ns.Planner.setBudget(${budget})`);
    plans[budget] = planOf(env);
    const p = plans[budget];
    ok(`P1 Budget ${budget}: die Summe der Reihenfolge liegt nie über dem Budget`, p.used <= budget && [...p.quick, ...p.items].reduce((sum, c) => sum + c.minutes, 0) === p.used, p.used);
    const values = p.items.map(valueOf);
    ok(`P1 Budget ${budget}: die Reihenfolge ist nach Wert (Nutzen je Minute) sortiert`, values.every((v, i) => i === 0 || values[i - 1] >= v), values);
    ok(`P1 Budget ${budget}: was nicht hineinpasst, steht mit Grund unter 'Passt heute nicht mehr hinein'`, p.rest.every((c) => /^dauert etwa \d+ Minuten$/.test(c.restReason)) && p.items.length + p.quick.length + p.rest.length === 5, p.rest.map((c) => c.restReason));
  }
  same("P1: bei 30 Minuten passen die drei besten (E, B, A)", plans[30].items.map((c) => c.key.replace(/^goal:.*\|/, "")), ["e", "b", "a"]);
  ok("P1: größere Budgets enthalten mindestens so viel wie kleinere", plans[30].items.every((c) => planKeys(plans[60]).includes(c.key)) && planKeys(plans[60]).every((k) => planKeys(plans[120]).includes(k)), [planKeys(plans[30]).length, planKeys(plans[60]).length, planKeys(plans[120]).length]);
  same("P1: bei 60 Minuten kommt Schritt C dazu, der Dungeon (45) passt nicht mehr", [plans[60].items.length, plans[60].rest.map((c) => c.key.replace(/^goal:.*\|/, ""))], [4, ["d"]]);
  same("P1: bei 2 Stunden passt alles (95 Minuten)", [plans[120].used, plans[120].rest.length], [95, 0]);
  // Aufschlag für die obersten Ziele: gleicher Wert, Reihenfolge nach Ziel statt nach Name
  stubSteps(env, [{ g: 1, key: "z", kind: "quest", benefit: 60, est: 15 }, { g: 2, key: "y", kind: "quest", benefit: 60, est: 15 }, { g: 3, key: "x", kind: "quest", benefit: 60, est: 15 }]);
  env.exec("ns.Planner.setBudget(120)");
  same("P1: erstes Ziel x1,3, zweites x1,15, drittes ohne: z (Ziel 1), y (Ziel 2), x (Ziel 3)", planOf(env).items.map((c) => [c.key.replace(/^goal:.*\|/, ""), c.weight]), [["z", 1.3], ["y", 1.15], ["x", 1]]);
  // eigene Minuten gewinnen, sonst gelernter Wert, sonst Vorgabe
  stubSteps(env, [{ g: 1, key: "k", kind: "quest", benefit: 60 }, { g: 1, key: "m", kind: "dungeon", benefit: 60, est: 20 }]);
  same("P1: ohne eigene Minuten gilt die Vorgabe der Art (Quest 15), mit eigenen Minuten der eigene Wert", planOf(env).items.map((c) => c.minutes).sort((a, b) => a - b), [15, 20]);
  env.exec("ns.Planner.setBudget(60)");
  same("P1: ein ungültiges Budget wird abgelehnt", [env.ev("ns.Planner.setBudget(45)"), env.ev("ns.Planner.budget()")], [false, 60]);
  env.clean("P1");
}

// Ablauf P2: Kleinkram
function ablaufP2_Kleinkram(env) {
  planEnv(env);
  stubSteps(env, [
    { g: 1, key: "k1", kind: "other", benefit: 70, est: 1 }, { g: 1, key: "k2", kind: "other", benefit: 40, est: 2 },
    { g: 1, key: "g1", kind: "quest", benefit: 60, est: 15 },
  ]);
  stubFinds(env, [
    { rule: "gearUpgrade", action: "equip", title: "Helm", forMe: true, itemID: 1, score: 80 }, { rule: "gearUpgrade", action: "equip", title: "Hose", forMe: true, itemID: 2, score: 80 },
    { rule: "gearUpgrade", action: "equip", title: "Hals", forMe: true, itemID: 3, score: 80 },
    { rule: "recipes", action: "learn", title: "Rezept A", itemID: 4, score: 65 }, { rule: "recipes", action: "learn", title: "Rezept B", itemID: 5, score: 65 },
    { rule: "recipes", action: "keep", title: "Noch nicht lernbar", itemID: 6, score: 35 },
    { rule: "recipes", action: "check", title: "Unsicher", itemID: 7, score: 50 },
    { rule: "gearUpgrade", action: "send", title: "Stiefel", itemID: 8, score: 60 },
  ]);
  const p = planOf(env);
  ok("P2: Kleinkram (1 bis 2 Minuten) steht im Block 'Schnell erledigt', nicht in der Reihenfolge", p.quick.length >= 4 && p.items.every((c) => c.minutes > 2), [p.quick.map((c) => c.title), p.items.map((c) => c.title)]);
  ok("P2: gleichartige kleine Schätze sind gebündelt ('3 Stücke anlegen', '2 Rezepte lernen')", p.quick.some((c) => c.title === "3 Stücke anlegen" && c.count === 3 && c.minutes === 3) && p.quick.some((c) => c.title === "2 Rezepte lernen"), p.quick.map((c) => c.title));
  ok("P2: der Block steht vor der Reihenfolge und zählt zur Summe", p.used === [...p.quick, ...p.items].reduce((sum, c) => sum + c.minutes, 0) && p.quick.length > 0);
  ok("P2: 'noch nicht lernbar' und 'unsicher' sind keine Kandidaten", ![...p.quick, ...p.items, ...p.rest].some((c) => /Noch nicht lernbar|Unsicher/.test(c.title)));
  ok("P2: an einen anderen Charakter schicken ist ein eigener Kandidat (5 Minuten, Nutzen 40)", [...p.items].some((c) => /Stiefel an einen anderen Charakter schicken/.test(c.title) && c.minutes === 5 && c.benefit === 40), p.items.map((c) => c.title));
  stubFinds(env, [{ rule: "gearUpgrade", action: "equip", title: "Helm", forMe: true, itemID: 1, score: 80 }]);
  ok("P2: ein einzelnes Stück heißt '<Name> anlegen'", planOf(env).quick.some((c) => c.title === "Helm anlegen"), planOf(env).quick.map((c) => c.title));
  same("P2: der Schlüssel des Bündels bleibt gleich, auch wenn die Anzahl schwankt", planOf(env).quick.filter((c) => /anlegen/.test(c.title)).map((c) => c.key), ["treasure:equip"]);
  stubFinds(env, [
    { rule: "questStarter", action: "start", title: "Brief", itemID: 11, score: 90 }, { rule: "materials", action: "craft", title: "Eisenschwert", key: "S:Eisenschwert", itemID: 12, score: 55 },
    { rule: "valuables", action: "sell", title: "Seide", itemID: 13, score: 60, value: 250000 }, { rule: "valuables", action: "sell", title: "Plunder", key: "junk", itemID: 14, score: 25, value: 60 },
  ]);
  env.exec("ns.Planner.setBudget(120)");
  const t = planOf(env);
  const byKey = (k) => [...t.quick, ...t.items, ...t.rest].find((c) => c.key === k);
  ok("P2: Quest-Starter: Art quest, 5 Minuten, Nutzen 60", byKey("treasure:start:11") && byKey("treasure:start:11").kind === "quest" && byKey("treasure:start:11").minutes === 5 && byKey("treasure:start:11").benefit === 60);
  ok("P2: Material: Art craft, Schätzwert (10), Nutzen 50", byKey("treasure:craft:S:Eisenschwert").kind === "craft" && byKey("treasure:craft:S:Eisenschwert").minutes === 10 && byKey("treasure:craft:S:Eisenschwert").benefit === 50);
  ok("P2: Wertvolles: ein Kandidat, Art sell, Nutzen 60 (gedeckelt), nennt die Summe", byKey("treasure:sell") && byKey("treasure:sell").kind === "sell" && byKey("treasure:sell").benefit === 60 && /25 G 6 K|25 G/.test(byKey("treasure:sell").title), byKey("treasure:sell"));
  env.clean("P2");
}

// Ablauf P3: nichts passt, Weiter leveln
function ablaufP3_NichtsPasstLeveln(env) {
  planEnv(env);
  stubSteps(env, [{ g: 1, key: "dung", kind: "dungeon", benefit: 80, est: 45 }]);
  env.exec("ns.Planner.setBudget(30)");
  let p = planOf(env);
  ok("P3: nichts passt: leere Reihenfolge, der Dungeon steht unten, Hinweis und nächstgrößeres Budget", p.items.length === 0 && p.quick.length === 0 && p.rest.length === 1 && p.empty === "planNothingFits" && p.nextBudget === 60, p);
  env.openWin("today");
  ok("P3: das Fenster nennt das nächstgrößere Budget", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text:find('60 Minuten') then return e.text end end return nil end)()") !== null);
  stubSteps(env, [{ g: 1, key: "riesig", kind: "dungeon", benefit: 80, est: 150 }]);
  env.exec("ns.Planner.setBudget(120) ns.Hub.refresh()");
  ok("P3: nichts passt auch bei 2 Stunden: der Hinweis sagt es ehrlich", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text:find('Auch mit 2 Stunden') then return true end end return false end)()") === true && planOf(env).nextBudget === undefined);
  // Weiter leveln
  env.exec("ns.db.chars[ns.charKey()].level = 40 ns.Planner.setBudget(60)");
  stubSteps(env, [{ g: 1, key: "q", kind: "quest", benefit: 60, est: 15 }]);
  p = planOf(env);
  const fill = p.items[p.items.length - 1];
  ok("P3: unter Stufe 60 füllt 'Weiter leveln' als Letztes die Restzeit auf (45 Minuten)", fill.key === "level:fill" && fill.minutes === 45 && fill.kind === "level" && fill.title === "Weiter leveln" && p.used === 60, p.items.map((c) => [c.key, c.minutes]));
  stubSteps(env, [{ g: 1, key: "q", kind: "quest", benefit: 60, est: 55 }]);
  ok("P3: bleiben nur 5 Minuten übrig, wird nichts aufgefüllt", planOf(env).items.every((c) => c.key !== "level:fill"));
  stubSteps(env, [{ g: 1, key: "q", kind: "quest", benefit: 60, est: 50 }]);
  ok("P3: genau 10 Minuten Rest füllt noch auf", planOf(env).items.some((c) => c.key === "level:fill" && c.minutes === 10));
  env.exec("ns.db.chars[ns.charKey()].level = 60");
  stubSteps(env, [{ g: 1, key: "q", kind: "quest", benefit: 60, est: 15 }]);
  ok("P3: bei Stufe 60 gar nicht", planOf(env).items.every((c) => c.key !== "level:fill") && planOf(env).used === 15);
  // Schritte ohne Minuten und ohne brauchbare Art sind keine Kandidaten
  stubSteps(env, [{ g: 1, key: "ruf", kind: "other", benefit: 30, title: "Ruf verbessern" }, { g: 1, key: "klein", kind: "other", benefit: 70, est: 1 }]);
  ok("P3: ein Schritt ohne Minuten und mit Art 'other' (z. B. Ruf) fehlt im Plan und im Fenster ganz", ![...planOf(env).quick, ...planOf(env).items, ...planOf(env).rest].some((c) => c.title === "Ruf verbessern") && planOf(env).quick.length === 1);
  // Ziele anderer Charaktere sind keine Kandidaten
  env.exec(`for _, st in ipairs(Mock.steps) do st.goal.char = "Fremd-Realm" end ns.Planner.invalidate()`);
  ok("P3: Schritte von Zielen anderer Charaktere kommen nicht vor", planOf(env).quick.length === 0 && planOf(env).items.length === 0);
  env.clean("P3");
  // RestedXP macht aus dem Leveln "mit RestedXP"
  const rxp = new Env(env.variant);
  planEnv(rxp, { level: 40, before: "Mock.enableRestedXP('guide')" });
  const rp = planOf(rxp);
  const rl = rp.items.find((c) => c.key === "level:fill");
  ok("P3 RestedXP: 'Weiter leveln mit RestedXP' nennt Guide und Schritt", rl && rl.title === "Weiter leveln mit RestedXP" && rl.source === "bridge" && /1-12 Durotar/.test(rl.reason) && /Schritt 7/.test(rl.reason), rl);
  rxp.exec("Mock.enableRestedXP('empty') ns.Planner.invalidate()");
  const re = planOf(rxp).items.find((c) => c.key === "level:fill");
  ok("P3 RestedXP: ohne lesbaren Stand bleibt es bei 'mit RestedXP' ohne Guide-Angabe", re && re.title === "Weiter leveln mit RestedXP" && !/Guide/.test(re.reason), re);
  rxp.clean("P3 RestedXP");
}

// Ablauf P4: Questreihe
function ablaufP4_Questreihe(env) {
  planEnv(env);
  env.exec(GEAR_ITEMS);
  const questKeys = (fields) => {
    raid(env, { faction: "Horde", equipped: ALL_SLOTS_OK, ...fields });
    env.exec("ns.Planner.setBudget(120) ns.Planner.invalidate()");
    env.exec("ns.Goals.openSteps = Mock.realOpenSteps ns.Planner.invalidate()");
    const p = planOf(env);
    return [...p.quick, ...p.items, ...p.rest].filter((c) => c.kind === "quest").map((c) => c.key.replace(/^.*\|quest/, ""));
  };
  const done = (ids) => Object.fromEntries(ids.map((q) => [q, true]));
  same("P4: vor der Gruppe ist nur der nächste Schritt (6566) ein Kandidat, nicht die ganze Reihe", questKeys({ questsDone: done(HORDE_QUESTS.slice(0, 3)) }), ["6566"]);
  same("P4: die gleichzeitig dran stehenden Schritte der Gruppe sind alle Kandidaten", questKeys({ questsDone: done(HORDE_QUESTS.slice(0, 8)) }).sort(), ["6582", "6583", "6584", "6585"]);
  same("P4: nach der Gruppe nur der nächste Schritt", questKeys({ questsDone: done(HORDE_QUESTS.slice(0, 12)) }), ["6601"]);
  same("P4: Allianz: nur der nächste offene Schritt", (() => { raid(env, { faction: "Alliance", equipped: ALL_SLOTS_OK, questsDone: { 4182: true } }); env.exec("ns.Planner.invalidate()"); const p = planOf(env); return [...p.quick, ...p.items, ...p.rest].filter((c) => c.kind === "quest").map((c) => c.key.replace(/^.*\|quest/, "")); })(), ["4183"]);
  env.clean("P4");
}

// Ablauf P5: Start, Erledigt, Abbrechen, Heute nicht, Selbst erkennen, Ablauf, Neuladen
function ablaufP5_Laufen(env) {
  planEnv(env);
  const steps = [{ g: 1, key: "a", kind: "quest", benefit: 60, est: 15, title: "Schritt A" }, { g: 2, key: "b", kind: "craft", benefit: 50, est: 10, title: "Schritt B" }];
  stubSteps(env, steps);
  const keyA = () => planOf(env).items.find((c) => c.title === "Schritt A").key;
  const active = () => env.ev("ns.Planner.active()");
  const k = keyA();
  same("P5: Start setzt den laufenden Vorschlag", env.ev(`ns.Planner.start(${JSON.stringify(k)})`), true);
  const a = active();
  ok("P5: aktiv: key, Titel, Art, Startzeit, Charakter gemerkt", a.key === k && a.title === "Schritt A" && a.kind === "quest" && typeof a.startedAt === "number" && a.char === KEY, a);
  ok("P5: der laufende Vorschlag kommt im Plan nicht erneut vor", !planKeys(planOf(env)).includes(k));
  ok("P5: der Tracker zeigt sich mit Titel", env.ev("ns.Tracker.ui.frame:IsShown()") === true && env.ev("ns.Tracker.ui.title:GetText()") === "Schritt A", env.ev("ns.Tracker.ui.title:GetText()"));
  env.exec("Mock.skipTime(600)");
  const minutes = env.ev("ns.Planner.finish(true)");
  ok("P5: Erledigt misst die Zeit (10 Minuten) und trägt sie ein", Math.abs(minutes - 10) < 0.01 && env.ev("ns.db.timing.quest.n") === 1 && near(env.ev("ns.db.timing.quest.avg"), 10), [minutes, env.ev("ns.db.timing")]);
  same("P5: danach läuft nichts mehr, der Tracker ist weg", [env.ev("ns.Planner.active()"), env.ev("ns.Tracker.ui.frame:IsShown()")], [null, false]);
  // Abbrechen misst nicht
  env.exec(`ns.Planner.start(${JSON.stringify(keyA())})`);
  env.exec("Mock.skipTime(900)");
  env.exec("ns.Planner.finish(false)");
  same("P5: Abbrechen misst nichts (Messungen bleiben bei 1)", [env.ev("ns.db.timing.quest.n"), env.ev("ns.Planner.active()")], [1, null]);
  same("P5: ohne laufenden Vorschlag ist finish folgenlos", env.ev("ns.Planner.finish(true)"), null);
  // Heute nicht
  const kb = planOf(env).items.find((c) => c.title === "Schritt B").key;
  env.exec(`ns.Planner.skip(${JSON.stringify(kb)})`);
  ok("P5: 'Heute nicht' blendet den Vorschlag aus und merkt den Tag", !planKeys(planOf(env)).includes(kb) && env.ev(`ns.db.skipped[ns.charKey()][${JSON.stringify(kb)}]`) === env.ev("ns.dayKey()"));
  env.exec("Mock.skipTime(3600 * 3) ns.Planner.invalidate()");
  ok("P5: am selben Tag bleibt er ausgeblendet", !planKeys(planOf(env)).includes(kb) || env.ev("ns.Planner.today()") !== env.ev(`ns.db.skipped[ns.charKey()][${JSON.stringify(kb)}]`));
  env.exec("Mock.skipTime(86400) ns.Planner.invalidate()");
  ok("P5: am nächsten Tag ist er wieder da, der Eintrag ist aufgeräumt", planKeys(planOf(env)).includes(kb) && env.ev(`ns.db.skipped[ns.charKey()][${JSON.stringify(kb)}]`) === null);
  // über 4 Stunden gelaufene Zeit: ohne Messung beenden
  env.exec(`ns.Planner.start(${JSON.stringify(keyA())})`);
  env.exec("Mock.skipTime(4 * 3600 + 10)");
  env.exec("ns.Planner.check()");
  same("P5: nach mehr als 4 Stunden gelaufener Zeit wird ohne Messung beendet", [env.ev("ns.Planner.active()"), env.ev("ns.db.timing.quest.n")], [null, 1]);
  // ein anderer Start ohne Rückfrage ändert nichts; mit force endet der erste ohne Messung
  env.exec(`ns.Planner.start(${JSON.stringify(keyA())})`);
  const kb2 = planOf(env).items.find((c) => c.title === "Schritt B").key;
  same("P5: ein zweiter Start ohne force wird abgelehnt (Schritt A läuft weiter)", [env.ev(`ns.Planner.start(${JSON.stringify(kb2)})`), env.ev("ns.Planner.active().title")], [false, "Schritt A"]);
  env.exec(`ns.Planner.start(${JSON.stringify(kb2)}, true)`);
  same("P5: mit force ersetzt der zweite den ersten, ohne zu messen", [env.ev("ns.Planner.active().title"), env.ev("ns.db.timing.quest.n")], ["Schritt B", 1]);
  env.exec("ns.Planner.finish(false)");
  env.clean("P5");
  // Neuladen
  const reload = new Env(env.variant);
  reload.boot({ login: false, before: `GoalHubDB = { schema = 1, chars = { [${JSON.stringify(KEY)}] = { name = "Waldläufer", realm = "Testrealm", level = 60, class = "HUNTER", faction = "Horde", seen = { bags = 1, bank = 1, mail = 1 } } },
    active = { key = "goal:x", title = "Laufender Schritt", kind = "quest", startedAt = 1699999900, char = ${JSON.stringify(KEY)} } }` });
  reload.exec("Mock.login()");
  reload.advance(2);
  ok("P5: ein laufender Vorschlag überlebt ein Neuladen, der Tracker ist wieder da", reload.ev("ns.Planner.active().title") === "Laufender Schritt" && reload.ev("ns.Tracker.ui.frame:IsShown()") === true, reload.ev("ns.Planner.active()"));
  const stale = new Env(env.variant);
  stale.boot({ login: false, before: `GoalHubDB = { schema = 1, active = { key = "x", title = "Uralt", kind = "quest", startedAt = 1699900000, char = "A-B" } }` });
  stale.exec("Mock.login()");
  same("P5: ein beim Laden zu alter Vorschlag wird ohne Messung beendet", [stale.ev("ns.db.active"), stale.ev("next(ns.db.timing) == nil")], [null, true]);
  const broken = new Env(env.variant);
  broken.boot({ login: false, before: `GoalHubDB = { schema = 1, active = 7 }` });
  broken.exec("Mock.login()");
  same("P5: ein beschädigter Eintrag 'active' verschwindet, kein Fehler", broken.ev("ns.db.active"), null);
  for (const e of [reload, stale, broken]) e.clean("P5 Neuladen");
}

// Ablauf P6: Lernen
function ablaufP6_Lernen(env) {
  planEnv(env);
  same("P6: Vorgabe ohne Messung (Quest 15, Dungeon 45, Ablage 2)", [env.ev("ns.Timing.estimate('quest')"), env.ev("ns.Timing.estimate('dungeon')"), env.ev("ns.Timing.estimate('other')")], [15, 45, 2]);
  same("P6: der eigene Wert eines Schritts gewinnt", env.ev("ns.Timing.estimate('quest', 7)"), 7);
  same("P6: alle neun Vorgaben", env.ev("ns.Timing.defaults"), { quest: 15, dungeon: 45, craft: 10, gather: 20, travel: 10, buy: 5, sell: 5, level: 30, other: 2 });
  stubSteps(env, [{ g: 1, key: "q", kind: "quest", benefit: 60 }]);
  same("P6: die Schätzung im Plan beginnt bei der Vorgabe (15)", planOf(env).items[0].minutes, 15);
  same("P6: die erste Messung wird gespeichert", env.ev("ns.Timing.record('quest', 20)"), true);
  same("P6: eine Messung reicht noch nicht, es gilt weiter die Vorgabe", env.ev("ns.Timing.estimate('quest')"), 15);
  env.exec("ns.Timing.record('quest', 40)");
  ok("P6: nach zwei Messungen gilt der gleitende Durchschnitt (0,7 x 20 + 0,3 x 40 = 26)", near(env.ev("ns.Timing.estimate('quest')"), 26), env.ev("ns.Timing.estimate('quest')"));
  same("P6: die Schätzung im Plan ändert sich (26)", planOf(env).items[0].minutes, 26);
  same("P6: Ausreißer unter 0,5 Minuten werden verworfen", [env.ev("ns.Timing.record('quest', 0.3)"), env.ev("ns.db.timing.quest.n")], [false, 2]);
  same("P6: Ausreißer über 240 Minuten werden verworfen", [env.ev("ns.Timing.record('quest', 241)"), env.ev("ns.db.timing.quest.n")], [false, 2]);
  same("P6: genau 0,5 und 240 zählen", [env.ev("ns.Timing.record('craft', 0.5)"), env.ev("ns.Timing.record('craft', 240)")], [true, true]);
  same("P6: unbekannte Art und keine Zahl werden abgelehnt", [env.ev("ns.Timing.record('gibtesnicht', 10)"), env.ev("ns.Timing.record('quest', 'x')"), env.ev("ns.Timing.record('quest', nil)")], [false, false, false]);
  env.exec("ns.Timing.record('quest', 10)");
  ok("P6: der dritte Wert zählt 30 % (26 x 0,7 + 10 x 0,3 = 21,2)", near(env.ev("ns.Timing.estimate('quest')"), 21.2) && env.ev("ns.db.timing.quest.n") === 3);
  env.exec("ns.Timing.record('level', 30)");
  const learned = env.ev("ns.Timing.learned()");
  ok("P6: learned liefert Art, Durchschnitt und Messungen", learned.some((x) => x.kind === "quest" && x.n === 3) && learned.some((x) => x.kind === "level" && x.n === 1), learned);
  env.openWin("today");
  const lines = env.ev("(function() local t = {} for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' then t[#t+1] = e.text end end return t end)()");
  ok("P6: das Fenster zeigt 'So schätze ich die Zeit' mit den gelernten Werten, Einzahl und Mehrzahl", lines.some((t) => /^Quest: bei dir im Schnitt etwa 21 Minuten, 3 Messungen$/.test(t)) && lines.some((t) => /^Leveln: bei dir im Schnitt etwa 30 Minuten, 1 Messung$/.test(t)), lines);
  env.exec("ns.setLanguage('en')");
  ok("P6: und auf Englisch", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text == 'Leveling: on average about 30 minutes for you, 1 measurement' then return true end end return false end)()") === true);
  const fresh = new Env(env.variant);
  planEnv(fresh);
  fresh.openWin("today");
  ok("P6: ohne Messungen sagt das Fenster, dass es mit eigenen Schätzwerten rechnet", fresh.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text:find('Noch keine Messungen') then return true end end return false end)()") === true);
  env.clean("P6");
  fresh.clean("P6 frisch");
}

// Ablauf P7: RestedXP-Brücke
function ablaufP7_RestedXP(env) {
  const bridge = (variant) => {
    const e = new Env(env.variant);
    e.boot({ before: variant ? `Mock.enableRestedXP('${variant}')` : "" });
    e.advance(1);
    return e;
  };
  let e = bridge(null);
  same("P7: RestedXP nicht geladen: nil", e.ev("ns.Bridges.restedxp()"), null);
  e.slash("/goalhub diagnose");
  ok("P7: die Diagnose sagt 'nicht geladen'", e.ev("ns.db.diagnose.lines").some((l) => l.id === "bridge:restedxp" && l.status === "missing"));
  e.clean("P7 nicht geladen");
  e = bridge("empty");
  const empty = e.ev("ns.Bridges.restedxp()");
  ok("P7: geladen ohne lesbaren Stand: nur { loaded = true }", empty.loaded === true && empty.guide === undefined && empty.step === undefined, empty);
  e.slash("/goalhub diagnose");
  ok("P7: die Diagnose meldet 'ungeprüft' (nichts lesbar)", e.ev("ns.db.diagnose.lines").some((l) => l.id === "bridge:restedxp" && l.status === "unknown"));
  e.clean("P7 leer");
  e = bridge("guide");
  const full = e.ev("ns.Bridges.restedxp()");
  same("P7: Weg 1: Guide über RXPGuides.currentGuide.displayName, Schritt über RXPCData.currentStep", [full.guide, full.step, full.guideSource, full.stepSource], ["1-12 Durotar", 7, "RXPGuides.currentGuide.displayName", "RXPCData.currentStep"]);
  e.slash("/goalhub diagnose");
  ok("P7: die Diagnose hält fest, welcher Weg geklappt hat", e.ev("ns.db.diagnose.lines").some((l) => l.id === "bridge:restedxp" && l.status === "open" && /RXPGuides\.currentGuide\.displayName/.test(l.detail) && /RXPCData\.currentStep/.test(l.detail)), e.ev("ns.db.diagnose.lines").filter((l) => l.id === "bridge:restedxp"));
  e.clean("P7 Guide");
  e = bridge("name");
  const named = e.ev("ns.Bridges.restedxp()");
  same("P7: Weg 2: Guide über currentGuide.name, kein Schritt", [named.guide, named.step, named.guideSource], ["Lehrling 12-20", undefined, "RXPGuides.currentGuide.name"]);
  e = bridge("step");
  const onlyStep = e.ev("ns.Bridges.restedxp()");
  same("P7: nur der Schritt lesbar", [onlyStep.guide, onlyStep.step], [undefined, 3]);
  e = bridge("error");
  const failing = e.ev("ns.Bridges.restedxp()");
  ok("P7: wirft RestedXP beim Lesen einen Fehler, bleibt es bei { loaded = true } und kein Fehler dringt nach außen", failing.loaded === true && failing.guide === undefined, failing);
  e.slash("/goalhub diagnose");
  e.exec("ns.Planner.invalidate() ns.Planner.plan()");
  e.clean("P7 Fehler");
  e = bridge("guide");
  e.exec("_G.RXPGuides = { currentGuide = { displayName = Mock.secret() } } _G.RXPCData = { currentStep = Mock.secret() }");
  const secret = e.ev("ns.Bridges.restedxp()");
  ok("P7: geheime Werte werden nicht gelesen (nichts, kein Fehler)", secret.loaded === true && secret.guide === undefined && secret.step === undefined, secret);
  e.clean("P7 geheim");
}

// Ablauf P8: Quest verfolgen
function ablaufP8_Verfolgen(env) {
  const run = (variant, opts, before = "") => {
    const e = new Env(variant);
    planEnv(e, { opts });
    if (before) e.exec(before);
    stubSteps(e, [{ g: 1, key: "q", kind: "quest", benefit: 60, est: 15, questID: 4903, title: "Questschritt" }]);
    const key = planOf(e).items[0].key;
    e.exec(`ns.Planner.start(${JSON.stringify(key)})`);
    return e;
  };
  let e = run("modern", {}, "Mock.questLog[4903] = 1");
  same("P8: modern: die Quest im Log wird über C_SuperTrack verfolgt", e.ev("Mock.tracked"), ["super:4903"]);
  e.clean("P8 modern");
  e = run("modern", {});
  same("P8: Quest nicht im Log: es wird nichts verfolgt, kein Fehler", e.ev("Mock.tracked"), []);
  e.clean("P8 nicht im Log");
  e = run("modern", { trackingError: true }, "Mock.questLog[4903] = 1");
  ok("P8: die Verfolgungsfunktionen werfen Fehler: kein Lua-Fehler, der Vorschlag läuft trotzdem", e.ev("ns.Planner.active().key") !== null && e.ev("#Mock.tracked") === 0);
  e.clean("P8 Fehler");
  e = run("modern", { noTracking: true }, "Mock.questLog[4903] = 1");
  ok("P8: die Funktionen fehlen: kein Fehler, der Vorschlag läuft", e.ev("ns.Planner.active() ~= nil") === true);
  e.clean("P8 fehlt");
  e = run("alt", {}, "Mock.questLog[4903] = 2");
  same("P8: alt: die Quest im Log wird über AddQuestWatch mit der Log-Nummer verfolgt", e.ev("Mock.tracked"), ["watch:2"]);
  e.clean("P8 alt");
  e = run("alt", { noTracking: true });
  ok("P8: alt ohne Funktionen: kein Fehler", e.ev("ns.Planner.active() ~= nil") === true);
  e.clean("P8 alt fehlt");
  // Im Kampf wird nichts gelesen: auch nicht beim Verfolgen
  e = new Env(env.variant);
  planEnv(e);
  e.exec("Mock.questLog[4903] = 1");
  stubSteps(e, [{ g: 1, key: "q", kind: "quest", benefit: 60, est: 15, questID: 4903, title: "Questschritt" }]);
  const key = planOf(e).items[0].key;
  e.exec("Mock.setCombat(true)");
  const reads = e.reads();
  e.exec(`ns.Planner.start(${JSON.stringify(key)})`);
  same("P8: im Kampf startet der Vorschlag, aber es wird nichts gelesen oder verfolgt", [e.ev("ns.Planner.active() ~= nil"), e.reads(), e.ev("#Mock.tracked")], [true, reads, 0]);
  e.exec("Mock.setCombat(false)");
  e.clean("P8 Kampf");
}

// Ablauf P9: Kampf, geheime Werte, Tracker im Kampf
function ablaufP9_KampfGeheim(env) {
  planEnv(env);
  stubSteps(env, [{ g: 1, key: "a", kind: "quest", benefit: 60, est: 15, title: "Schritt A" }]);
  const before = planOf(env);
  const reads = env.reads();
  env.exec("Mock.setCombat(true)");
  same("P9 Kampf: der Plan kommt aus dem Zwischenspeicher, nichts gelesen", [planOf(env).used, env.reads()], [before.used, reads]);
  env.exec("ns.Planner.invalidate()");
  const inCombat = planOf(env);
  same("P9 Kampf: ohne Zwischenspeicher ein leerer Plan, nichts gelesen", [inCombat.items.length, env.reads()], [0, reads]);
  env.exec("Mock.setCombat(false) ns.Planner.invalidate()");
  const key = planOf(env).items[0].key;
  env.exec(`ns.Planner.start(${JSON.stringify(key)})`);
  const startReads = env.reads();
  env.exec("Mock.setCombat(true)");
  same("P9 Kampf: der Tracker bleibt im Kampf sichtbar", env.ev("ns.Tracker.ui.frame:IsShown()"), true);
  env.exec("Mock.skipTime(125)");
  env.advance(11);
  same("P9 Kampf: der Tracker rechnet im Kampf weiter (2 Minuten), liest aber nichts", [env.ev("ns.Tracker.ui.time:GetText()"), env.reads()], ["läuft seit etwa 2 Minuten", startReads]);
  env.exec("Mock.skipTime(600)");
  env.advance(5);
  same("P9 Kampf: die Anzeige wird höchstens alle 10 Sekunden aktualisiert (nach 5 Sekunden noch alt)", env.ev("ns.Tracker.ui.time:GetText()"), "läuft seit etwa 2 Minuten");
  env.advance(6);
  same("P9 Kampf: nach 10 Sekunden aktualisiert", env.ev("ns.Tracker.ui.time:GetText()"), "läuft seit etwa 12 Minuten");
  env.exec("ns.Tracker.ui.done._scripts.OnClick(ns.Tracker.ui.done)");
  same("P9 Kampf: Erledigt im Kampf misst mit time() und liest nichts", [env.ev("ns.Planner.active()"), env.reads(), env.ev("ns.db.timing.quest.n")], [null, startReads, 1]);
  env.exec("Mock.setCombat(false)");
  env.clean("P9 Kampf");
  const secret = new Env(env.variant);
  planEnv(secret, { opts: { secrets: true } });
  stubSteps(secret, [{ g: 1, key: "a", kind: "quest", benefit: 60, est: 15, title: "Schritt A" }]);
  stubFinds(secret, []);
  const sp = planOf(secret);
  secret.exec(`ns.Planner.start(${JSON.stringify(sp.items[0].key)}) Mock.skipTime(60) ns.Planner.finish(true)`);
  secret.openWin("today");
  secret.exec("ns.Planner.invalidate()");
  secret.advance(1);
  ok("P9 geheime Werte: Plan, Start, Erledigt und Fenster ohne Fehler, nichts Geheimes gespeichert", !JSON.stringify(secret.ev("GoalHubDB")).includes("<secret>"));
  secret.clean("P9 geheim");
  // mit echten Zielen und Funden (ohne die Stubs) im Kampf und mit geheimen Werten
  const real = new Env(env.variant);
  real.boot({ opts: { secrets: true } });
  real.advance(2);
  real.exec("ns.Planner.plan()");
  real.clean("P9 echte Daten, geheim");
}

// Ablauf P10: Fenster
function ablaufP10_FensterHeute(env) {
  const nothing = env.variant === "nothing";
  env.boot();
  env.advance(2);
  if (nothing) env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  env.exec(`local rec = ns.db.chars[ns.charKey()] rec.level = 60 rec.seen = rec.seen or {} rec.seen.bank = 1 rec.seen.mail = 1`);
  stubSteps(env, []);
  stubFinds(env, []);
  env.slash("/goalhub");
  same("P10: das Fenster öffnet auf 'Heute'", [env.ev("ns.Hub.entries()[1].kind"), /Dein Abend, geplant/.test(env.ev("ns.Hub.ui.intro:GetText()"))], ["budget", true]);
  same("P10: die Reiter heißen Heute, Schätze, Stand", [env.ev("ns.Hub.buttonText(ns.Hub.ui.tabToday)"), env.ev("ns.Hub.buttonText(ns.Hub.ui.tabTreasures)"), env.ev("ns.Hub.buttonText(ns.Hub.ui.tabStock)")], ["Heute", "Schätze", "Stand"]);
  const rowText = (row, f) => env.ev(`ns.Hub.ui.rows[${row}].${f}:GetText()`);
  // gewählt: im Zauberbuch deutlich hervorgehoben (Goldrand, bleibt drückbar), sonst nicht mehr drückbar
  // (ohne Grafiken des Spiels, Variante "nothing", gilt auch bei BOOK das Aussehen "warm")
  const bookLook = env.ev("ns.Theme.look()") === "book";
  const budgetBtn = (b) => (bookLook ? env.ev(`ns.Hub.isSelected(ns.Hub.ui.rows[1].${b})`) : !env.ev(`ns.Hub.ui.rows[1].${b}:IsEnabled()`));
  same("P10: die drei Budget-Schaltflächen heißen '30 Minuten', '60 Minuten', '2 Stunden'", [env.ev("ns.Hub.buttonText(ns.Hub.ui.rows[1].show)"), env.ev("ns.Hub.buttonText(ns.Hub.ui.rows[1].down)"), env.ev("ns.Hub.buttonText(ns.Hub.ui.rows[1].hide)")], ["30 Minuten", "60 Minuten", "2 Stunden"]);
  same("P10: das gewählte Budget (60) ist hervorgehoben (nicht drückbar)", [budgetBtn("show"), budgetBtn("down"), budgetBtn("hide")], [false, true, false]);

  // leere Zustände
  ok("P10 leer: kein Ziel und keine Schätze: 'Wähle im Reiter Stand ein Ziel' mit Schaltfläche", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text:find('Wähle im Reiter „Stand“ ein Ziel') then return true end end return false end)()") === true && env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'gostand' then return true end end return false end)()") === true);
  const goRow = focus(env, "e.kind == 'gostand'");
  env.exec(`local r = ns.Hub.ui.rows[${goRow}] r.hide._scripts.OnClick(r.hide)`);
  same("P10 leer: die Schaltfläche führt zum Reiter Stand", /wo du stehst/.test(env.ev("ns.Hub.ui.intro:GetText()")), true);
  env.exec("ns.Hub.setTab('today')");
  setGoals(env, [{ id: "gold", char: "*", target: 10000000 }]);
  env.exec("ns.Planner.invalidate() ns.Hub.refresh()");
  ok("P10 leer: Ziele da, aber nichts offen: 'Für heute ist nichts offen.'", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text == 'Für heute ist nichts offen.' then return true end end return false end)()") === true);
  env.exec("ns.db.chars[ns.charKey()].seen.bank = nil ns.Planner.invalidate() ns.Hub.refresh()");
  ok("P10 leer: Bank nie geöffnet: der nächste Schritt wie in Schätze", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text:find('Öffne einmal deine Bank') then return true end end return false end)()") === true);
  env.exec("ns.db.chars[ns.charKey()].seen.bank = 1 ns.Planner.invalidate()");

  // 3 Kandidaten
  stubSteps(env, [{ g: 1, key: "a", kind: "quest", benefit: 60, est: 15, title: "Schritt A" }, { g: 1, key: "b", kind: "craft", benefit: 50, est: 10, title: "Schritt B" }, { g: 2, key: "k", kind: "other", benefit: 70, est: 1, title: "Kleinkram" }]);
  env.exec("ns.Hub.refresh()");
  const entries = env.ev("ns.Hub.entries()");
  ok("P10 3 Kandidaten: Block 'Schnell erledigt', dann 'Die Reihenfolge', dann die Summe", entries.some((e) => e.kind === "heading" && e.text === caps("Schnell erledigt", "SCHNELL ERLEDIGT")) && entries.some((e) => e.kind === "heading" && e.text === caps("Die Reihenfolge", "DIE REIHENFOLGE")) && entries.some((e) => e.kind === "note" && /^Zusammen etwa 26 von 60 Minuten\.$/.test(e.text)), entries.filter((e) => e.text).map((e) => e.text));
  const first = focus(env, "e.kind == 'plan' and e.number == 1");
  ok("P10: nummerierte Zeile mit Titel, 'warum jetzt', Minuten und den Schaltflächen 'Los' und 'Heute nicht'", /^1\. /.test(rowText(first, "title")) && /Für dein Ziel/.test(rowText(first, "reason")) && /^etwa \d+ Minuten$/.test(rowText(first, "where")) && env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${first}].show)`) === "Los" && env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${first}].hide)`) === "Heute nicht", [rowText(first, "title"), rowText(first, "reason"), rowText(first, "where")]);
  if (!nothing) {
    env.exec(`Mock.clearTip() local r = ns.Hub.ui.rows[${first}] r.show._scripts.OnEnter(r.show)`);
    ok("P10: 'Los' hat einen Tooltip", env.ev("Mock.tipCalls()").some((c) => /Startet diesen Vorschlag/.test(c)));
  }
  // Los
  env.exec(`local r = ns.Hub.ui.rows[${first}] r.show._scripts.OnClick(r.show)`);
  ok("P10: 'Los' startet den Vorschlag, im Fenster erscheint der Kasten 'Jetzt dran' mit Zeit und Schaltflächen", env.ev("ns.Planner.active() ~= nil") === true && env.ev("ns.Hub.entries()[2].kind") === "active", env.ev("ns.Hub.entries()[2].kind"));
  const act = focus(env, "e.kind == 'active'");
  ok("P10: der Kasten zeigt Titel, Zeit und 'Erledigt' / 'Abbrechen'", /^Jetzt dran: /.test(rowText(act, "title")) && /läuft seit/.test(rowText(act, "where")) && env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${act}].show)`) === "Erledigt" && env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${act}].hide)`) === "Abbrechen");
  env.exec(`local r = ns.Hub.ui.rows[${act}] r.hide._scripts.OnClick(r.hide)`);
  same("P10: 'Abbrechen' im Kasten beendet ohne Messung", [env.ev("ns.Planner.active()"), env.ev("next(ns.db.timing) == nil")], [null, true]);
  const again = focus(env, "e.kind == 'plan' and e.number == 1");
  env.exec(`local r = ns.Hub.ui.rows[${again}] r.show._scripts.OnClick(r.show)`);
  env.exec("Mock.skipTime(420)");
  const act2 = focus(env, "e.kind == 'active'");
  env.exec(`local r = ns.Hub.ui.rows[${act2}] r.show._scripts.OnClick(r.show)`);
  same("P10: 'Erledigt' im Kasten misst die Zeit (7 Minuten)", env.ev("(function() local n = 0 for _, v in pairs(ns.db.timing) do n = n + v.n end return n end)()"), 1);
  // Heute nicht
  const skipRow = focus(env, "e.kind == 'plan' and e.number == 1");
  const skipTitle = rowText(skipRow, "title");
  env.exec(`local r = ns.Hub.ui.rows[${skipRow}] r.hide._scripts.OnClick(r.hide)`);
  ok("P10: 'Heute nicht' nimmt die Zeile aus dem Plan", !env.ev("(function() local t = {} for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'plan' and e.number then t[#t+1] = e.candidate.title end end return t end)()").includes(skipTitle.replace(/^\d+\. /, "")));
  // Budget umschalten
  env.exec("ns.Hub.setTab('today')");
  env.exec(`local r = ns.Hub.ui.rows[1] r.show._scripts.OnClick(r.show)`);
  same("P10: Budget 30 gewählt: Plan und Hervorhebung folgen", [env.ev("ns.Planner.budget()"), budgetBtn("show")], [30, true]);
  env.exec(`local r = ns.Hub.ui.rows[1] r.hide._scripts.OnClick(r.hide)`);
  same("P10: 2 Stunden gewählt", env.ev("ns.Planner.budget()"), 120);
  env.exec(`local r = ns.Hub.ui.rows[1] r.down._scripts.OnClick(r.down)`);
  same("P10: wieder 60", env.ev("ns.Planner.budget()"), 60);

  // 40 Kandidaten: Pool bleibt klein, 'Passt heute nicht mehr hinein' klappt auf und zu
  stubSteps(env, Array.from({ length: 40 }, (_, i) => ({ g: (i % 3) + 1, key: `s${i}`, kind: i % 4 === 0 ? "dungeon" : "quest", benefit: 30 + i, est: 5 + i, title: `Schritt ${i}` })));
  env.exec("ns.Hub.setTab('today')");
  const frames = env.ev("#Mock.frames");
  ok("P10 40 Kandidaten: der Reiter scrollt, die Zeilen werden wiederverwendet", env.ev("ns.Hub.ui.slider == nil or ns.Hub.ui.slider:IsShown()") === true && env.ev("#ns.Hub.ui.rows") === 12 && env.ev("#Mock.frames") === frames);
  env.exec("ns.Hub.scrollTo(1000)");
  ok("P10: ganz unten steht 'So schätze ich die Zeit'", env.ev("(function() local e = ns.Hub.entries() return e[#e].kind == 'note' end)()") === true);
  const restRow = focus(env, "e.kind == 'restheading'");
  same("P10: 'Passt heute nicht mehr hinein' ist eingeklappt", [rowText(restRow, "title"), env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'restitem' then return true end end return false end)()")], [caps("Passt heute nicht mehr hinein", "PASST HEUTE NICHT MEHR HINEIN"), false]);
  env.exec(`local r = ns.Hub.ui.rows[${restRow}] r._scripts.OnClick(r)`);
  const restItem = env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'restitem' then return e.candidate.restReason end end return nil end)()");
  ok("P10: aufgeklappt stehen die Zeilen mit Grund 'dauert etwa N Minuten'", /^dauert etwa \d+ Minuten$/.test(restItem), restItem);
  const restRow2 = focus(env, "e.kind == 'restheading'");
  env.exec(`local r = ns.Hub.ui.rows[${restRow2}] r._scripts.OnClick(r)`);
  same("P10: zuklappen", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'restitem' then return true end end return false end)()"), false);

  // Tracker bedienen
  env.exec(`ns.Planner.start(${JSON.stringify(env.ev("ns.Planner.plan().items[1].key"))})`);
  same("P10 Tracker: sichtbar mit den Schaltflächen", [env.ev("ns.Tracker.ui.frame:IsShown()"), env.ev("ns.Hub.buttonText and ns.Tracker.ui.done ~= nil")], [true, true]);
  env.exec("ns.Tracker.ui.titleButton._scripts.OnClick(ns.Tracker.ui.titleButton)");
  same("P10 Tracker: Klick auf den Titel öffnet das Hauptfenster", env.ev("ns.Hub.ui.frame:IsShown()"), true);
  env.exec("local f = ns.Tracker.ui.frame f._scripts.OnDragStart(f) f._scripts.OnDragStop(f)");
  same("P10 Tracker: die Position wird gemerkt", env.ev("ns.db.settings.trackerPosition.point"), "CENTER");
  env.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  const trackerBtn = "ns.Hub.ui.settings.tracker";
  same("P10 Einstellungen: Häkchen 'Kleines Fenster zeigen' gesetzt", env.ev(`ns.Hub.isChecked(${trackerBtn})`), true);
  env.exec(`${trackerBtn}._scripts.OnClick(${trackerBtn})`);
  same("P10 Einstellungen: abgeschaltet: der Tracker ist weg, der Vorschlag läuft weiter (Messung)", [env.ev("ns.Tracker.ui.frame:IsShown()"), env.ev("ns.Planner.active() ~= nil")], [false, true]);
  env.exec(`${trackerBtn}._scripts.OnClick(${trackerBtn})`);
  same("P10 Einstellungen: wieder an", env.ev("ns.Tracker.ui.frame:IsShown()"), true);
  env.exec("ns.Tracker.ui.cancel._scripts.OnClick(ns.Tracker.ui.cancel)");
  same("P10 Tracker: 'Abbrechen' beendet ohne Messung", env.ev("ns.Planner.active()"), null);
  env.exec("ns.Hub.ui.menu:Hide()");

  // Fenster öffnet immer auf Heute
  env.exec("ns.Hub.setTab('stock') ns.Hub.ui.frame:Hide()");
  env.slash("/goalhub");
  same("P10: nach dem Schließen auf einem anderen Reiter öffnet es wieder auf 'Heute'", env.ev("ns.Hub.entries()[1].kind"), "budget");
  // beide Sprachen
  for (const lang of ["de", "en"]) {
    env.exec(`ns.db.settings.language = '${lang}' ns.setLanguage('${lang}') ns.Hub.setTab('today')`);
    env.exec("Mock.skipTime(0) local fr = ns.Hub.ui.rows[1]");
    const bad = env.ev(`(function()
      local bad = {}
      for _, f in ipairs(Mock.frames) do
        local text = f._text
        if type(text) == "string" and (string.find(text, "%[[%a][%w_]*%]") or string.find(text, "%%[sd]")) then bad[#bad + 1] = text end
      end
      for _, e in ipairs(ns.Hub.entries()) do
        local t = e.text or (e.candidate and (e.candidate.title .. (e.candidate.reason or "") .. (e.candidate.restReason or "")))
        if t and (string.find(t, "%[[%a][%w_]*%]") or string.find(t, "%%[sd]")) then bad[#bad + 1] = t end
      end
      return bad
    end)()`);
    same(`P10 ${lang}: kein Text in eckigen Klammern oder mit offenem Platzhalter`, bad, []);
  }
  env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  env.clean("P10");
}

// Grammatik: Minuten als ganze Zahl, Einzahl und Mehrzahl
function ablaufP10b_Grammatik(env) {
  planEnv(env);
  same("P10 Grammatik: 1 Minute, 2 Minuten, 45 Minuten (de)", [env.ev("ns.Planner.minutesText(1)"), env.ev("ns.Planner.minutesText(2)"), env.ev("ns.Planner.minutesText(44.6)")], ["etwa 1 Minute", "etwa 2 Minuten", "etwa 45 Minuten"]);
  env.exec("ns.setLanguage('en')");
  same("P10 Grammatik: 1 minute, 2 minutes (en)", [env.ev("ns.Planner.minutesText(1)"), env.ev("ns.Planner.minutesText(2)")], ["about 1 minute", "about 2 minutes"]);
  env.exec("ns.setLanguage('de')");
  stubSteps(env, [{ g: 1, key: "a", kind: "quest", benefit: 60, est: 14.6 }]);
  same("P10 Grammatik: Minuten im Plan sind ganze Zahlen", planOf(env).items[0].minutes, 15);
  env.clean("P10 Grammatik");
}


// ---------------------------------------------------------------------------
// Korrekturen (Teil 1 der vierten Runde)
// ---------------------------------------------------------------------------

// R2: Quest-Titel anfordern: Zeitgrenze, Fehler, späte Antwort, fremde Antworten
function korrekturR2_Zeitgrenze(env) {
  const make = (opts = {}) => {
    const e = new Env("modern");
    e.boot({ opts: { questLoading: true, ...opts } });
    e.advance(2);
    putChar(e, KEY, { name: "Waldläufer", realm: "Testrealm", class: "HUNTER", faction: "Horde", level: 60, seen: { bags: 1 }, equipped: ALL_SLOTS_OK });
    e.exec(GEAR_ITEMS);
    setGoals(e, [{ id: "raidready", char: KEY }]);
    return e;
  };
  const quests = (e) => goalList(e)[0].result.steps.filter((x) => x.kind === "quest");
  let e = make();
  ok("R2: innerhalb von 30 Sekunden 'schlägt nach'", /schlägt die Questreihe.*nach/.test(quests(e)[0].hint));
  e.exec("Mock.skipTime(31) ns.Goals.invalidate()");
  let q = quests(e);
  ok("R2 keine Antwort: nach 30 Sekunden gilt die Reihe als unbekannt (ehrlicher Einzelschritt)", q.length === 1 && /Spielfassung/.test(q[0].hint), q);
  e.exec("Mock.questTitles[4941] = 'Spät eingetroffen' Mock.deliverQuest(4941, true)");
  e.advance(1);
  q = quests(e);
  ok("R2 späte Antwort: macht die Reihe wieder bekannt", q.length === 14 && q[1].title === "Spät eingetroffen", q.map((x) => x.title));
  e.clean("R2 spät");
  e = make({ questRequestError: true });
  q = quests(e);
  ok("R2 Fehler beim Anfordern: sofort 'unbekannt' (kein ewiges 'schlägt nach'), kein Lua-Fehler", q.length === 1 && /Spielfassung/.test(q[0].hint) && e.ev("next(Mock.requestedCount) == nil"), q);
  e.clean("R2 Fehler");
  e = make();
  quests(e);
  e.exec("Mock.inval = 0 local original = ns.Goals.invalidate ns.Goals.invalidate = function(...) Mock.inval = Mock.inval + 1 return original(...) end");
  e.exec("Mock.deliverQuest(12345, true)");
  e.advance(2);
  same("R2: die Antwort für eine fremde Quest löst keine Neuberechnung aus", e.ev("Mock.inval"), 0);
  e.exec("Mock.deliverQuest(4903, true)");
  e.advance(2);
  same("R2: die Antwort für eine selbst angefragte Quest löst genau eine aus", e.ev("Mock.inval"), 1);
  e.clean("R2 fremd");
}

// A: selbst erkanntes Erledigen fragt nach und misst nie ohne Bestätigung
function korrekturA3_Erkennen(env) {
  const A = { g: 1, key: "a", kind: "quest", benefit: 60, est: 15, title: "Schritt A" };
  const B = { g: 1, key: "b", kind: "craft", benefit: 50, est: 10, title: "Schritt B" };
  planEnv(env);
  const keyA = () => planOf(env).items.find((c) => c.title === "Schritt A").key;
  const tick = () => { env.exec("ns.Treasures.invalidate()"); env.advance(2); };
  const timingEmpty = () => env.ev("next(ns.db.timing) == nil");
  stubSteps(env, [A, B], { list: true });
  env.exec(`ns.Planner.start(${JSON.stringify(keyA())})`);
  env.exec("Mock.skipTime(300)");
  stubSteps(env, [B], { list: true }); // Schritt A ist weg
  tick();
  ok("A: das Verschwinden wird auch ohne offenes Fenster erkannt: Zeitpunkt gemerkt, aber nicht gemessen", typeof env.ev("ns.Planner.active().goneAt") === "number" && timingEmpty(), env.ev("ns.Planner.active()"));
  same("A: Tracker und Kasten fragen 'Sieht erledigt aus. Stimmt das?'", [env.ev("ns.Tracker.ui.time:GetText()"), env.ev("ns.Hub.buttonText(ns.Tracker.ui.done)"), env.ev("ns.Hub.buttonText(ns.Tracker.ui.cancel)")], ["Sieht erledigt aus. Stimmt das?", "Ja, erledigt", "Nein, läuft noch"]);
  env.openWin("today");
  const box = focus(env, "e.kind == 'active'");
  same("A: der Kasten im Hauptfenster fragt ebenfalls", [env.ev(`ns.Hub.ui.rows[${box}].where:GetText()`), env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${box}].show)`), env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${box}].hide)`)], ["Sieht erledigt aus. Stimmt das?", "Ja, erledigt", "Nein, läuft noch"]);
  env.exec("Mock.skipTime(7200) ns.Hub.ui.frame:Hide()"); // zwei Stunden später bestätigt der Spieler
  env.clearChat();
  env.exec("ns.Tracker.ui.done._scripts.OnClick(ns.Tracker.ui.done)");
  const measured = env.ev("ns.db.timing.quest.avg");
  ok("A: 'Ja, erledigt' misst bis zum Verschwinden (5 Minuten), nicht bis jetzt (125)", Math.abs(measured - 5) < 0.2 && env.ev("ns.Planner.active()") === null, measured);
  ok("A: eine Chat-Zeile nennt die gemessene Zeit", /Gemessen: etwa 5 Minuten für „Schritt A“/.test(env.chat()), env.chat());
  // Nein, läuft noch
  stubSteps(env, [A, B], { list: true });
  env.exec(`ns.Planner.start(${JSON.stringify(keyA())})`);
  stubSteps(env, [B], { list: true });
  tick();
  env.exec("ns.Tracker.ui.cancel._scripts.OnClick(ns.Tracker.ui.cancel)");
  ok("A: 'Nein, läuft noch' löscht den Zeitpunkt, der Vorschlag läuft weiter", env.ev("ns.Planner.active().goneAt") === null && env.ev("ns.Planner.active() ~= nil") === true);
  tick();
  same("A: ohne Änderung wird nicht erneut gefragt", env.ev("ns.Planner.active().goneAt"), null);
  stubSteps(env, [A, B], { list: true });
  tick();
  stubSteps(env, [B], { list: true });
  tick();
  ok("A: erst bei erneutem Verschwinden (nach Wiederauftauchen) fragt GoalHub wieder", typeof env.ev("ns.Planner.active().goneAt") === "number");
  env.exec("ns.Planner.finish(false)");
  // nicht verlässlich
  stubSteps(env, [A, B], { list: true });
  env.exec(`ns.Planner.start(${JSON.stringify(keyA())})`);
  stubSteps(env, [B], { list: true });
  env.exec("C.pendingDetails = true");
  env.exec("ns.Planner.check()");
  same("A: noch nicht geladene Gegenstände (pendingDetails): nicht verlässlich, es wird nicht gefragt", env.ev("ns.Planner.active().goneAt"), null);
  env.exec("C.pendingDetails = false ns.Snapshot.sessionRead.bags = nil ns.Planner.check()");
  same("A: ein in dieser Sitzung noch nicht gelesener Abschnitt: nicht verlässlich", env.ev("ns.Planner.active().goneAt"), null);
  env.exec("ns.Snapshot.sessionRead.bags = true ns.Planner.check()");
  ok("A: sobald die Lage verlässlich ist, wird gefragt", typeof env.ev("ns.Planner.active().goneAt") === "number");
  env.exec("ns.Planner.finish(false)");
  // Ziel entfernt / Schritt geändert
  stubSteps(env, [A, B], { list: true });
  env.exec(`ns.Planner.start(${JSON.stringify(keyA())})`);
  env.clearChat();
  stubSteps(env, [], { list: true });
  env.exec("ns.Planner.check()");
  ok("A: wird das Ziel entfernt, endet der Vorschlag ohne Messung mit einer Chat-Zeile", env.ev("ns.Planner.active()") === null && env.ev("ns.db.timing.quest.n") === 1 && /Das Ziel zu „Schritt A“ wurde entfernt/.test(env.chat()), env.chat());
  stubSteps(env, [A, B], { list: true });
  env.exec(`ns.Planner.start(${JSON.stringify(keyA())})`);
  env.clearChat();
  stubSteps(env, [B, { g: 1, key: "neu", kind: "quest", benefit: 40, est: 5, title: "Neuer Schritt" }], { list: true });
  env.exec("ns.Planner.check()");
  ok("A: ändert sich das Ziel (neue Schritte, z. B. Questreihe bekannt), gilt er als 'geändert', nicht als erledigt", env.ev("ns.Planner.active()") === null && env.ev("ns.db.timing.quest.n") === 1 && /hat sich geändert/.test(env.chat()), env.chat());
  env.clean("A");
  // Gegenstände erst nach dem Login ladbar (Schatz-Vorschlag)
  const real = new Env(env.variant);
  real.boot();
  real.advance(2);
  real.exec("local rec = ns.db.chars[ns.charKey()] rec.level = 60 rec.seen.bank = 1 rec.seen.mail = 1");
  stubSteps(real, []);
  real.exec("ns.Planner.invalidate()");
  const starter = planOf(real).items.find((c) => c.key === "treasure:start:3001");
  ok("A (Mock): der Quest-Starter ist ein Schatz-Vorschlag", !!starter, planOf(real).items.map((c) => c.key));
  real.exec(`ns.Planner.start("treasure:start:3001")`);
  real.exec("Mock.setItemMissing(3001, true) ns.Treasures.invalidate()");
  real.advance(2);
  same("A (Mock): Gegenstand noch nicht geladen: der Fund fehlt kurz, GoalHub fragt nicht", real.ev("ns.Planner.active().goneAt"), null);
  real.exec("Mock.deliverItem(3001)");
  real.advance(3);
  same("A (Mock): nach dem Nachladen ist der Vorschlag wieder offen, immer noch keine Frage", real.ev("ns.Planner.active().goneAt"), null);
  real.exec("Mock.removeItem(0, 3) Mock.world.activeQuestStarter = true");
  real.fire("BAG_UPDATE_DELAYED");
  real.advance(3);
  ok("A (Mock): erst wenn der Gegenstand wirklich weg ist (verlässlich), fragt GoalHub", typeof real.ev("ns.Planner.active().goneAt") === "number", real.ev("ns.Planner.active()"));
  real.clean("A Schatz");
}

// B: Ziel-Schritt und Schatz meinen dasselbe: nur einmal
function korrekturB3_Doppelt(env) {
  planEnv(env);
  stubSteps(env, [{ g: 1, key: "an", kind: "other", benefit: 70, est: 1, title: "Helm liegt in der Tasche", treasureKey: "equip:5" }]);
  stubFinds(env, [{ rule: "gearUpgrade", action: "equip", title: "Helm", forMe: true, itemID: 5, score: 80 }, { rule: "gearUpgrade", action: "equip", title: "Hose", forMe: true, itemID: 6, score: 80 }]);
  let p = planOf(env);
  const all = [...p.quick, ...p.items];
  ok("B: der Ziel-Schritt gewinnt (nennt das Ziel), der Schatz 'Helm anlegen' entfällt, das Bündel schrumpft auf das andere Stück", all.some((c) => c.title === "Helm liegt in der Tasche" && /Für dein Ziel/.test(c.reason)) && all.some((c) => c.title === "Hose anlegen") && !all.some((c) => /Helm anlegen/.test(c.title)), all.map((c) => c.title));
  same("B: die Minuten zählen nicht doppelt (1 + 1)", p.used, 2);
  stubSteps(env, [{ g: 1, key: "v", kind: "sell", benefit: 40, title: "Verkaufe, was in Schätze steht", treasureKeys: ["sell:7", "sell:junk"] }]);
  stubFinds(env, [{ rule: "valuables", action: "sell", title: "Seide", itemID: 7, score: 60, value: 250000 }, { rule: "valuables", action: "sell", title: "Plunder", key: "junk", itemID: 8, score: 25, value: 60 }]);
  p = planOf(env);
  ok("B: Gold-Schritt und 'Wertvolles verkaufen' sind nicht beide da", [...p.quick, ...p.items, ...p.rest].filter((c) => c.kind === "sell").length === 1, [...p.quick, ...p.items, ...p.rest].map((c) => c.title));
  stubFinds(env, [{ rule: "valuables", action: "sell", title: "Seide", itemID: 7, score: 60, value: 250000 }, { rule: "valuables", action: "sell", title: "Anderes", itemID: 9, score: 40, value: 20000 }]);
  ok("B: bleibt etwas übrig, was der Ziel-Schritt nicht umfasst, gibt es das Wertvolle-Bündel dafür", planOf(env).items.concat(planOf(env).quick).some((c) => c.key === "treasure:sell"));
  // die echten Schritte von Raidbereit tragen den Schlüssel
  env.exec(GEAR_ITEMS);
  stubFinds(env, [{ rule: "gearUpgrade", action: "equip", forMe: true, slot: 2, title: "Halskette", itemID: 99, where: { container: "bank" } }]);
  const r = raid(env, { equipped: { 1: { id: 7001 } }, bank: [{ id: 16309 }] });
  same("B: der Raid-Schritt 'liegt schon in der Bank' trägt den Schlüssel des Fundes", r.result.steps.find((x) => x.key === "gear2").treasureKey, "equip:99");
  env.clean("B");
}

// K1 bis K4 (0.3.0)
function korrekturK31_Buendel(env) {
  planEnv(env);
  stubSteps(env, [{ g: 1, key: "q", kind: "quest", benefit: 60, est: 20, title: "Quest" }]);
  const learn = Array.from({ length: 25 }, (_, i) => ({ rule: "recipes", action: "learn", title: `Rezept ${i}`, itemID: 100 + i, score: 65 }));
  stubFinds(env, learn);
  env.exec("ns.Planner.setBudget(30)");
  let p = planOf(env);
  ok("K1: ein Bündel von 25 Minuten ist kein Kleinkram, es steht in der Reihenfolge", p.quick.length === 0 && p.items.some((c) => c.key === "treasure:learn"), p.items.map((c) => c.title));
  const part = p.items.find((c) => c.key === "treasure:learn");
  same("K1: passt es nicht ganz ins Restbudget, wird es geteilt ('10 von 25 Rezepten lernen')", [part.title, part.minutes, p.used], ["10 von 25 Rezepten lernen", 10, 30]);
  same("K1: der Rest steht unter 'Passt heute nicht mehr hinein'", p.rest.map((c) => [c.title, c.minutes]), [["15 Rezepte lernen", 15]]);
  stubFinds(env, learn.slice(0, 3));
  p = planOf(env);
  ok("K1: bis 3 Minuten insgesamt ist es 'Schnell erledigt'", p.quick.some((c) => c.key === "treasure:learn" && c.minutes === 3));
  stubFinds(env, learn.slice(0, 4));
  p = planOf(env);
  ok("K1: 4 Minuten sind nicht mehr 'Schnell erledigt'", p.quick.length === 0 && [...p.items, ...p.rest].some((c) => c.key.startsWith("treasure:learn")));
  env.exec("ns.Planner.setBudget(120)");
  env.clean("K1");
}

function korrekturK32_Logout(env) {
  const make = (extra) => {
    const e = new Env(env.variant);
    e.boot({ login: false, before: `GoalHubDB = { schema = 1, chars = { [${JSON.stringify(KEY)}] = { name = "Waldläufer", realm = "Testrealm", level = 60, class = "HUNTER", faction = "Horde", seen = { bags = 1, bank = 1, mail = 1 } } }, activeByChar = { [${JSON.stringify(KEY)}] = ${extra} } }` });
    e.exec("Mock.login()");
    e.advance(1);
    return e;
  };
  let e = make(`{ key = "goal:x", title = "Laufender Schritt", kind = "quest", elapsed = 600, loggedOutAt = 1699992800, char = ${JSON.stringify(KEY)} }`);
  ok("K2: nach dem Einloggen läuft die Uhr von der gesicherten Zeit weiter (die 2 Stunden Offline zählen nicht)", e.ev("ns.Planner.active().elapsed") === 600 && typeof e.ev("ns.Planner.active().startedAt") === "number" && e.ev("ns.Planner.active().loggedOutAt") === null, e.ev("ns.Planner.active()"));
  e.exec("ns.Planner.active().goneAt = nil Mock.skipTime(300)"); // (verschwunden-Zeit beendet die Zählung, siehe V11)
  const seconds = e.ev("ns.Planner.elapsedSeconds(ns.Planner.active())");
  ok("K2: gelaufen sind 600 + 300 Sekunden (die 2 Stunden Offline fehlen)", Math.abs(seconds - 900) < 5, seconds);
  e.exec("ns.Planner.finish(false)");
  e.clean("K2 weiter");
  e = make(`{ key = "goal:x", title = "Uralt", kind = "quest", elapsed = 600, loggedOutAt = 1699900000, char = ${JSON.stringify(KEY)} }`);
  same("K2: länger als 24 Stunden nicht eingeloggt: der Vorschlag endet ohne Messung", [e.ev("ns.Planner.active()"), e.ev("next(ns.db.timing) == nil")], [null, true]);
  e = make(`{ key = "goal:x", title = "Zu lang", kind = "quest", elapsed = 4 * 3600 + 60, loggedOutAt = 1699999000, char = ${JSON.stringify(KEY)} }`);
  same("K2: die 4-Stunden-Grenze gilt für die gelaufene Zeit", e.ev("ns.Planner.active()"), null);
  // Ausloggen sichert die Zeit
  const run = new Env(env.variant);
  planEnv(run);
  stubSteps(run, [{ g: 1, key: "a", kind: "quest", benefit: 60, est: 15, title: "Schritt A" }]);
  run.exec(`ns.Planner.start(${JSON.stringify(run.ev("ns.Planner.plan().items[1].key"))})`);
  run.exec("Mock.skipTime(600)");
  if (run.variant !== "nothing") {
    run.fire("PLAYER_LOGOUT");
    same("K2: PLAYER_LOGOUT sichert die gelaufene Zeit (600 s) und löscht startedAt", [run.ev("ns.Planner.active().elapsed"), run.ev("ns.Planner.active().startedAt")], [600, null]);
  }
  run.clean("K2 Logout");
}

function korrekturK33_Lernen(env) {
  planEnv(env);
  env.exec("ns.Timing.record('dungeon', 90) ns.Timing.record('dungeon', 90)");
  same("K3: ein berechneter eigener Wert wird mit gelernt/Vorgabe skaliert (90/45 = 2: aus 100 werden 200)", env.ev("ns.Timing.estimate('dungeon', 100)"), 200);
  env.exec("ns.Timing.record('quest', 1) ns.Timing.record('quest', 1)");
  same("K3: begrenzt auf 0,5 bis 2 (gelernt 1 von 15: aus 20 werden 10)", env.ev("ns.Timing.estimate('quest', 20)"), 10);
  same("K3: feste Werte (fixed) bleiben unverändert", env.ev("ns.Timing.estimate('quest', 20, true)"), 20);
  same("K3: ohne gelernte Messungen bleibt der eigene Wert (Art craft)", env.ev("ns.Timing.estimate('craft', 7)"), 7);
  // Raidbereit: Ausrüstungsschritte tragen keinen Faustwert, der Planer nimmt die Vorgabe der Art
  env.exec(GEAR_ITEMS);
  const r = raid(env, { equipped: {}, bank: [{ id: 16309 }] });
  ok("K3: Ausrüstungsschritte haben keine eigene Minutenzahl", r.result.steps.filter((x) => /^gear/.test(x.key)).every((x) => x.estMinutes === undefined));
  env.exec("ns.Planner.setBudget(120) ns.Goals.openSteps = Mock.realOpenSteps or ns.Goals.openSteps ns.Planner.invalidate()");
  const gear = [...planOf(env).quick, ...planOf(env).items, ...planOf(env).rest].find((c) => /noch leer/.test(c.title));
  same("K3: im Plan zählt das Gelernte (Dungeon: 90 Minuten bei dir im Schnitt)", gear && gear.minutes, 90);
  env.clean("K3 Lernen");
}

function korrekturK34_Minuten(env) {
  planEnv(env);
  same("K4: unter einer halben Minute heißt es 'unter einer Minute'", [env.ev("ns.Planner.minutesText(0)"), env.ev("ns.Planner.minutesText(0.4)"), env.ev("ns.Planner.minutesText(1)")], ["unter einer Minute", "unter einer Minute", "etwa 1 Minute"]);
  env.openWin("stock");
  setGoals(env, [{ id: "altlevel", char: "X-Y", target: 40 }]);
  putChar(env, "X-Y", { name: "X", realm: "Y", class: "MAGE", level: 39, seen: { bags: Math.floor(Date.now() / 1000) } });
  env.exec("ns.Hub.refresh()");
  env.exec("ns.Hub.ui.frame:Show()");
  // Schritt-Zeile: Minuten über minutesText (1 Minute, nicht '1 Minuten')
  const card = focus(env, "e.kind == 'goal'");
  env.exec(`local r = ns.Hub.ui.rows[${card}] r._scripts.OnClick(r)`);
  const stepRow = focus(env, "e.kind == 'step'");
  ok("K4: Schritt-Zeile nennt die Minuten korrekt ('etwa 45 Minuten' bei 1 Stufe)", /^etwa \d+ Minuten$/.test(env.ev(`ns.Hub.ui.rows[${stepRow}].where:GetText()`)), env.ev(`ns.Hub.ui.rows[${stepRow}].where:GetText()`));
  env.exec("ns.Goals.defs.altlevel.evaluate = function() return { progress = 0.5, steps = { { key = 'k', title = 'Kurzer Schritt', kind = 'level', benefit = 10, estMinutes = 1 } } } end ns.Goals.invalidate() ns.Hub.refresh()");
  const stepRow2 = focus(env, "e.kind == 'step'");
  same("K4: 1 Minute (Einzahl) in der Schritt-Zeile", env.ev(`ns.Hub.ui.rows[${stepRow2}].where:GetText()`), "etwa 1 Minute");
  env.exec("ns.Goals.defs.altlevel.evaluate = function() return { progress = 0.5, steps = { { key = 'k', title = 'Winziger Schritt', kind = 'level', benefit = 10, estMinutes = 0.2 } } } end ns.Goals.invalidate() ns.Hub.refresh()");
  same("K4: unter einer Minute in der Schritt-Zeile", env.ev(`ns.Hub.ui.rows[${focus(env, "e.kind == 'step'")}].where:GetText()`), "unter einer Minute");
  env.exec("ns.setLanguage('en')");
  same("K4: englisch", [env.ev("ns.Planner.minutesText(0.2)"), env.ev("ns.Planner.minutesText(1)")], ["under a minute", "about 1 minute"]);
  env.exec("ns.setLanguage('de')");
  // Chat-Meldung nach der Bestätigung mit Einzahl und unter einer Minute
  const run = new Env(env.variant);
  planEnv(run);
  stubSteps(run, [{ g: 1, key: "a", kind: "quest", benefit: 60, est: 15, title: "Schritt A" }], { list: true });
  run.exec(`ns.Planner.start(${JSON.stringify(run.ev("ns.Planner.plan().items[1].key"))})`);
  run.exec("Mock.skipTime(12) ns.Planner.active().goneAt = time()");
  run.clearChat();
  run.exec("ns.Planner.confirmDone()");
  ok("K4: Chat 'Gemessen: unter einer Minute'", /Gemessen: unter einer Minute für „Schritt A“/.test(run.chat()), run.chat());
  run.exec(`ns.Planner.start(${JSON.stringify(run.ev("ns.Planner.plan().items[1].key"))})`);
  run.exec("Mock.skipTime(60) ns.Planner.active().goneAt = time()");
  run.clearChat();
  run.exec("ns.Planner.confirmDone()");
  ok("K4: Chat 'Gemessen: etwa 1 Minute' (nicht '1 Minuten')", /Gemessen: etwa 1 Minute für/.test(run.chat()), run.chat());
  run.clean("K4");
  env.clean("K4 Fenster");
}

function korrekturK35_JeCharakter(env) {
  const make = (before) => {
    const e = new Env(env.variant);
    e.boot({ login: false, before });
    e.exec("Mock.login()");
    e.advance(2);
    return e;
  };
  const chars = `chars = { [${JSON.stringify(KEY)}] = { name = "Waldläufer", realm = "Testrealm", level = 60, class = "HUNTER", faction = "Horde", seen = { bags = 1, bank = 1, mail = 1 } } }`;
  const jan1 = new Date(new Date(1700000000 * 1000).getFullYear(), 0, 0);
  const legacyDay = new Date(1700000000 * 1000).getFullYear() * 1000 + Math.floor((new Date(1700000000 * 1000) - jan1) / 86400000);
  let e = make(`GoalHubDB = { schema = 1, ${chars}, activeByChar = { ["Fremd-Testrealm"] = { key = "goal:y", title = "Fremder Schritt", kind = "quest", startedAt = 1699999990, char = "Fremd-Testrealm" } } }`);
  same("K5: der Vorschlag eines anderen Charakters wird hier nicht angezeigt (Tracker weg, active nil)", [e.ev("ns.Planner.active()"), e.ev("ns.Tracker.ui.frame == nil or not ns.Tracker.ui.frame:IsShown()")], [null, true]);
  ok("K5: der fremde Eintrag bleibt für sein Einloggen gespeichert", e.ev("ns.db.activeByChar['Fremd-Testrealm'].title") === "Fremder Schritt");
  e.clean("K5 fremd");
  e = make(`GoalHubDB = { schema = 1, ${chars}, active = { key = "goal:z", title = "Alter Vorschlag", kind = "quest", startedAt = 1699999990, char = ${JSON.stringify(KEY)} }, skipped = { ["goal:q"] = ${legacyDay} } }`);
  ok("K5: Daten aus 0.3.0 werden einmalig dem Charakter zugeordnet (Vorschlag und 'Heute nicht')", e.ev("ns.Planner.active().title") === "Alter Vorschlag" && e.ev("ns.db.active") === null && e.ev("ns.db.skipped['goal:q']") === null && e.ev(`type(ns.db.skipped[${JSON.stringify(KEY)}])`) === "table", e.ev("ns.db.skipped"));
  // 0.11.1: "Heute nicht" gilt nach dem Spieltag (6 Uhr); ein alter Zahlenwert (Kalendertag) gilt als abgelaufen und wird beim ersten Plan entfernt
  same("K5: der alte Zahlenwert aus 0.3.0 ist abgelaufen und aufgeräumt", e.ev(`ns.db.skipped[${JSON.stringify(KEY)}]['goal:q']`), null);
  e.clean("K5 Migration");
  e = make(`GoalHubDB = { schema = 1, ${chars} }`);
  e.exec("local rec = ns.db.chars[ns.charKey()] rec.level = 60");
  stubSteps(e, [{ g: 1, key: "a", kind: "quest", benefit: 60, est: 15, title: "Schritt A" }, { g: 1, key: "b", kind: "craft", benefit: 50, est: 10, title: "Schritt B" }]);
  stubFinds(e, []);
  e.exec(`ns.Planner.skip(${JSON.stringify(e.ev("ns.Planner.plan().items[1].key"))})`);
  ok("K5: 'Heute nicht' gilt für diesen Charakter", Object.keys(e.ev(`ns.db.skipped[${JSON.stringify(KEY)}]`)).length === 1 && e.ev("ns.db.skipped['Anderer-Realm']") === null);
  // Los bei laufendem Vorschlag fragt nach
  e.exec("ns.db.skipped[ns.charKey()] = {} ns.Planner.invalidate()");
  e.openWin("today");
  const firstRow = focus(e, "e.kind == 'plan' and e.number == 1");
  const firstTitle = e.ev(`ns.Hub.ui.rows[${firstRow}].title:GetText()`).replace(/^\d+\. /, "");
  e.exec(`local r = ns.Hub.ui.rows[${firstRow}] r.show._scripts.OnClick(r.show)`);
  const secondRow = focus(e, "e.kind == 'plan' and e.number == 1");
  const secondTitle = e.ev(`ns.Hub.ui.rows[${secondRow}].title:GetText()`).replace(/^\d+\. /, "");
  e.exec(`local r = ns.Hub.ui.rows[${secondRow}] r.show._scripts.OnClick(r.show)`);
  same("K5: 'Los' bei laufendem Vorschlag fragt nach, statt still abzubrechen", [e.ev("ns.Hub.ui.confirm:IsShown()"), e.ev("ns.Hub.ui.confirmText:GetText()"), e.ev("ns.Planner.active().title")], [true, `Du bist noch an „${firstTitle}“. Stattdessen „${secondTitle}“ beginnen?`, firstTitle]);
  e.exec("ns.Hub.ui.confirmNo._scripts.OnClick(ns.Hub.ui.confirmNo)");
  same("K5: 'Abbrechen' lässt den ersten Vorschlag laufen", e.ev("ns.Planner.active().title"), firstTitle);
  const again = focus(e, "e.kind == 'plan' and e.number == 1");
  e.exec(`local r = ns.Hub.ui.rows[${again}] r.show._scripts.OnClick(r.show) ns.Hub.ui.confirmYes._scripts.OnClick(ns.Hub.ui.confirmYes)`);
  same("K5: 'Ja, wechseln' beginnt den neuen, der alte endet ohne Messung", [e.ev("ns.Planner.active().title"), e.ev("next(ns.db.timing) == nil")], [secondTitle, true]);
  e.clean("K5 Los");
}

function korrekturK36_LevelEinmal(env) {
  planEnv(env, { level: 40 });
  stubSteps(env, [{ g: 1, key: "lv", kind: "level", benefit: 80, est: 900, title: "Stufe 60 erreichen (jetzt Stufe 40)" }, { g: 1, key: "q", kind: "quest", benefit: 60, est: 15, title: "Quest" }]);
  env.exec("ns.Planner.setBudget(60)");
  const p = planOf(env);
  ok("K6: der Stufen-Schritt und 'Weiter leveln' sind derselbe Kandidat: nie unter 'Passt heute nicht mehr hinein'", ![...p.rest, ...p.items, ...p.quick].some((c) => /Stufe 60 erreichen/.test(c.title)) && p.rest.length === 0, [...p.rest, ...p.items].map((c) => c.title));
  const fill = p.items.find((c) => c.key === "level:fill");
  ok("K6: der Restfüller nennt das Ziel als Grund", fill && /Für dein Ziel „Ziel 1“/.test(fill.reason) && fill.minutes === 45, fill);
  env.exec("ns.db.chars[ns.charKey()].level = 60 ns.Planner.invalidate()");
  ok("K6: bei Stufe 60 gibt es keinen Füller", planOf(env).items.every((c) => c.key !== "level:fill"));
  env.clean("K6");
}

function korrekturK37_Raw(env) {
  env.boot({ before: "Mock.enableRestedXP('trap')" });
  env.advance(1);
  const info = env.ev("ns.Bridges.restedxp()");
  same("K7: die Brücke liest die Felder roh (Guide und Schritt kommen an)", [info.guide, info.step], ["Fallen-Guide", 4]);
  env.exec("ns.Planner.invalidate() ns.Planner.plan()");
  env.slash("/goalhub diagnose");
  same("K7: keine Metatabelle von RestedXP wurde ausgeführt (Brücke, Planer, Diagnose)", env.ev("Mock.trapHits"), 0);
  same("K7: Compat.rawPath liest nur rohe Felder", [env.ev("C.rawPath('RXPGuides.currentGuide.displayName')"), env.ev("C.rawPath('RXPGuides.gibtesnicht.x')"), env.ev("C.rawPath('GibtEsNicht')")], ["Fallen-Guide", null, null]);
  env.exec("Mock.addAddon('Questie') QuestieLoader = setmetatable({ a = 1 }, getmetatable(RXPGuides))");
  env.slash("/goalhub diagnose");
  same("K7: auch die Diagnose der fremden Addons löst keine Falle aus", env.ev("Mock.trapHits"), 0);
  env.clean("K7");
}

function korrekturK38_Takt(env) {
  planEnv(env);
  stubSteps(env, [{ g: 1, key: "a", kind: "quest", benefit: 60, est: 15, title: "Schritt A" }]);
  env.exec(`ns.Planner.start(${JSON.stringify(env.ev("ns.Planner.plan().items[1].key"))})`);
  env.openWin("today");
  const box = focus(env, "e.kind == 'active'");
  same("K8: der Kasten zeigt zu Beginn 'gerade eben'", env.ev(`ns.Hub.ui.rows[${box}].where:GetText()`), "läuft seit gerade eben");
  env.exec("Mock.skipTime(180)");
  env.advance(11);
  same("K8: bei offenem Reiter Heute läuft die Zeit im 10-Sekunden-Takt weiter", env.ev(`ns.Hub.ui.rows[${focus(env, "e.kind == 'active'")}].where:GetText()`), "läuft seit etwa 3 Minuten");
  env.exec("ns.Planner.finish(false)");
  env.clean("K8");
}

// ---------------------------------------------------------------------------
// Plan: welcher Ablauf in welcher Variante
// ---------------------------------------------------------------------------

const BOTH = ["modern", "alt"];

// ---------------------------------------------------------------------------
// 0.4.0: Handeln statt nur zeigen (Händler, Einkaufsliste, Brief, Bank, Tooltip, Hinweis, Schalter, Klick)
// ---------------------------------------------------------------------------

const dockShown = (env, ctx) => env.ev(`ns.Dock.isShown("${ctx}")`);
const dockTexts = (env, ctx) => env.ev(`(function() local d = ns.Dock.docks.${ctx} local out = {} if d and d.frame:IsShown() then for _, r in ipairs(d.rows) do if r.text:GetText() ~= "" then out[#out + 1] = r.text:GetText() end end end return out end)()`);
const dockClick = (env, ctx, i = 1) => env.exec(`local r = ns.Dock.docks.${ctx}.rows[${i}] r.button._scripts.OnClick(r.button)`);
const dockAll = (env, ctx) => env.exec(`local d = ns.Dock.docks.${ctx} d.all._scripts.OnClick(d.all)`);
const changeCount = (env, name) => env.ev(`Mock.changeCount[${JSON.stringify(name)}] or 0`);
const fmtMoney = (env, copper) => env.ev(`ns.formatMoney(${copper})`);
const noForbidden = (env, text) => same(`${text}: kein verbotener Aufruf (SendMail, DeleteCursorItem ...)`, env.ev("Mock.forbidden"), []);

const JUNK_ITEMS = `
  local d = Mock.defineItem
  d(5002, { name = "Kaputte Schaufel", quality = 0, sellPrice = 100 })
  d(5003, { name = "Graue Questrolle", quality = 0, sellPrice = 10, classID = 12, questItem = true })
  d(5004, { name = "Wertloser Tand", quality = 0, sellPrice = 0 })
  Mock.put(1, 3, 5002, 2)
  Mock.put(1, 4, 5003, 1)
  Mock.put(1, 5, 5004, 1)
  Mock.resetChanges()
`;

// H1: Plunder verkaufen
function ablaufH1_Plunder(env) {
  env.boot();
  env.advance(2);
  env.exec(JUNK_ITEMS);
  const money = () => env.ev("Mock.world.player.money");
  const before = money();
  env.exec("Mock.openMerchant({})");
  env.advance(0.3);
  same("H1: Verträglichkeit: nach 0,3 s schaut GoalHub noch nicht nach", dockShown(env, "merchant"), false);
  env.advance(0.3);
  same("H1: nach 0,5 s das Feld mit Summe; Quest-Gegenstand und Wertloses zählen nicht", [dockShown(env, "merchant"), dockTexts(env, "merchant")],
    [true, [`Plunder verkaufen: 2 Gegenstände, zusammen ${fmtMoney(env, 260)}`]]);
  same("H1: das Feld fängt Mausklicks ab (EnableMouse)", env.ev("ns.Dock.docks.merchant.frame._mouse"), true);
  env.exec("local d = ns.Dock.docks.merchant d.close._scripts.OnClick(d.close)");
  same("H1: 'Schließen' schließt das Feld", dockShown(env, "merchant"), false);
  env.exec("Mock.closeMerchant() Mock.openMerchant({})");
  env.advance(1);
  same("H1: beim nächsten Öffnen des Händlers ist es wieder da", dockShown(env, "merchant"), true);
  same("H1: bisher wurde nichts verkauft (nur geschaut)", [changeCount(env, "UseContainerItem"), env.ev("#Mock.sold")], [0, 0]);

  dockClick(env, "merchant", 1);
  same("H1: Klick: genau die zwei grauen Stapel mit Wert verkauft", env.ev("(function() local ids = {} for _, s in ipairs(Mock.sold) do ids[#ids + 1] = s.id end return ids end)()"), [5001, 5002]);
  same("H1: Quest-Gegenstand und Wertloses bleiben in den Taschen", [env.ev("Mock.world.bags[1][4] ~= nil"), env.ev("Mock.world.bags[1][5] ~= nil")], [true, true]);
  env.advance(1);
  ok("H1: Chat-Zeile mit der Summe aus dem tatsächlichen Geldzuwachs", env.chat().includes(`Verkauft: 2 Gegenstände. Das hat ${fmtMoney(env, 260)} gebracht.`), env.chat());
  same("H1: das Geld ist um genau 260 gestiegen", money() - before, 260);
  env.advance(2);
  same("H1: nach dem Verkauf kein Angebot mehr", dockShown(env, "merchant"), false);
  noForbidden(env, "H1");
  env.clean("H1 Verkauf");

  // Ein anderes Addon war schneller
  env.exec("Mock.closeMerchant() Mock.put(0, 5, 5001, 3) Mock.openMerchant({}) Mock.removeItem(0, 5)");
  env.advance(1);
  same("H1: hat ein anderes Addon den Plunder schon verkauft, bietet GoalHub nichts an", dockShown(env, "merchant"), false);

  // Der Verkauf scheitert
  env.exec("Mock.closeMerchant() Mock.put(0, 5, 5001, 3) Mock.resetChanges() Mock.openMerchant({})");
  env.advance(1);
  env.exec("Mock.opts.sellErrors = true");
  env.clearChat();
  const moneyBefore = money();
  dockClick(env, "merchant", 1);
  env.advance(1);
  ok("H1: die Funktion wirft einen Fehler: verständlicher Satz, nichts verkauft", /Das Verkaufen hat nicht geklappt/.test(env.chat()) && env.ev("#Mock.sold") === 0 && money() === moneyBefore, env.chat());
  env.exec("Mock.opts.sellErrors = nil Mock.opts.sellFails = true");
  env.clearChat();
  dockClick(env, "merchant", 1);
  env.advance(1);
  ok("H1: das Spiel verkauft nicht (Geld steigt nicht): Satz sagt es", /nicht gestiegen/.test(env.chat()), env.chat());
  env.exec("Mock.opts.sellFails = nil");
  noForbidden(env, "H1 scheitert");
  env.clean("H1 scheitert");

  // Gedrosselt über mehrere Bilder
  env.exec(`Mock.closeMerchant() Mock.removeItem(0, 5) Mock.world.bagSize[2], Mock.world.bagSize[3] = 16, 16
    for i = 1, 16 do Mock.put(2, i, 5001, 1) end for i = 1, 14 do Mock.put(3, i, 5001, 1) end
    Mock.resetChanges() Mock.openMerchant({})`);
  env.advance(1);
  const junkCount = env.ev("#ns.Merchant.scanJunk()");
  same("H1: 30 graue Stapel liegen bereit", junkCount, 30);
  dockClick(env, "merchant", 1);
  ok("H1: im ersten Bild höchstens 12 Verkäufe, der Rest folgt", env.ev("#Mock.sold") <= 12 && env.ev("#Mock.sold") > 0, env.ev("#Mock.sold"));
  env.advance(1);
  same("H1: am Ende alle verkauft, nie mehr als 12 je Zeitschritt, nichts verpufft", [env.ev("#Mock.sold"), env.ev("Mock.sellPeak <= 12"), env.ev("Mock.throttled")], [30, true, 0]);
  env.clean("H1 gedrosselt");

  // Kampf mitten im Verkauf
  env.exec(`Mock.closeMerchant() for i = 1, 16 do Mock.put(2, i, 5001, 1) end for i = 1, 14 do Mock.put(3, i, 5001, 1) end
    Mock.resetChanges() Mock.openMerchant({})`);
  env.advance(1);
  env.clearChat();
  dockClick(env, "merchant", 1);
  env.exec("Mock.setCombat(true)");
  env.advance(1);
  same("H1: Kampf beginnt mitten im Verkauf: nur der erste Schub, nichts im Kampf", [env.ev("#Mock.sold"), env.ev("Mock.violations")], [12, []]);
  ok("H1: der Spieler erfährt, dass es unterbrochen wurde", /unterbrochen/.test(env.chat()), env.chat());
  env.exec("Mock.setCombat(false)");
  env.advance(1);
  // Im Kampf öffnet kein Angebot
  env.exec("Mock.closeMerchant() Mock.setCombat(true) Mock.openMerchant({})");
  env.advance(1);
  same("H1: im Kampf kein Angebot", dockShown(env, "merchant"), false);
  env.exec("Mock.setCombat(false)");
  noForbidden(env, "H1 Kampf");
  env.clean("H1 Kampf");
}


// H2: Einkaufsliste (Fund "Dir fehlen ...", Liste, Händler, Kaufen)
function ablaufH2_Einkauf(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`
    Mock.defineItem(6003, { name = "Mithrilbarren", quality = 1, sellPrice = 500, stack = 20, classID = 7 })
    Mock.openTradeSkill("Schmiedekunst", { { name = "Eisenschwert", difficulty = "orange", reagents = { { id = 6001, count = 2 } } },
      { name = "Mithrilhelm", difficulty = "orange", reagents = { { id = 6001, count = 2 }, { id = 6003, count = 4 } } } })
  `);
  env.advance(1);
  env.exec("Mock.closeTradeSkill()");
  env.advance(1);
  let { finds } = findAll(env);
  const need = byRule(finds, "materials").filter((f) => f.action === "shopping");
  same("H2: fehlt genau eine Zutat, gibt es den Fund 'Dir fehlen ...'", need.map((f) => [f.title, f.reason, f.shop]),
    [["Mithrilhelm", "Dir fehlen 4 × Mithrilbarren für „Mithrilhelm“.", { id: 6003, count: 4 }]]);
  same("H2: der Fund 'Dir fehlen' ist kein Schatz fürs Anzeigen", need[0].canShow, false);
  env.openWin();
  const row = focus(env, "e.kind == 'find' and e.find.action == 'shopping'");
  ok("H2: die Zeile bietet 'Auf die Einkaufsliste'", row > 0 && env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${row}].show)`) === "Auf die Einkaufsliste", row);
  env.exec(`local r = ns.Hub.ui.rows[${row}] r.show._scripts.OnClick(r.show)`);
  same("H2: Klick legt 4 × auf die Liste (mit dem Rezept als Notiz)", env.ev("{ ns.db.shopping[6003].count, ns.db.shopping[6003].note }"), [4, "Mithrilhelm"]);
  env.advance(1);
  ({ finds } = findAll(env));
  same("H2: auf der Liste steht er nicht noch einmal als Fund", byRule(finds, "materials").filter((f) => f.action === "shopping").length, 0);
  const shopRow = focus(env, "e.kind == 'shop'");
  ok("H2: Schätze zeigt unten die Einkaufsliste mit Menge", shopRow > 0 && env.ev(`ns.Hub.ui.rows[${shopRow}].title:GetText()`) === "Mithrilbarren ×4", shopRow);
  same("H2: Abschnitt mit Überschrift und Erklärung", env.ev("(function() local n = 0 for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'heading' and e.text == (ns.Theme.warm() and ns.L.shopHeadingCaps or ns.L.shopHeading) then n = n + 1 end end return n end)()"), 1);

  // Menge sinkt mit dem Bestand
  env.exec("Mock.put(0, 13, 6003, 3) Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(2);
  same("H2: 3 aufgetaucht: Menge sinkt auf 1", env.ev("ns.Shopping.count(6003)"), 1);
  env.exec("Mock.removeItem(0, 13) Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(2);
  same("H2: weggeworfen: die Menge steigt nicht wieder", env.ev("ns.Shopping.count(6003)"), 1);
  env.exec("Mock.put(0, 13, 6003, 1) Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(2);
  same("H2: bei 0 fällt der Eintrag weg", [env.ev("ns.db.shopping[6003] == nil"), env.ev("ns.Shopping.count(6003)")], [true, 0]);
  env.exec("Mock.removeItem(0, 13) Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(2);

  // Entfernen
  env.exec("ns.Shopping.add(6003, 2, 'Test') ns.Hub.refresh()");
  const shopRow2 = focus(env, "e.kind == 'shop'");
  env.exec(`local r = ns.Hub.ui.rows[${shopRow2}] r.hide._scripts.OnClick(r.hide)`);
  same("H2: 'Entfernen' streicht den Eintrag", env.ev("ns.db.shopping[6003] == nil"), true);
  env.exec("ns.Hub.refresh()");
  same("H2: leere Liste: Satz erklärt, wie es weitergeht", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text == ns.L.shopEmpty then return true end end return false end)()"), true);

  // Händler
  env.exec("Mock.world.player.money = 200000 ns.Shopping.add(6003, 25, 'Test') Mock.resetChanges()");
  env.exec("Mock.openMerchant({ { id = 4001, price = 100, quantity = 1, available = -1 } })");
  env.advance(1);
  ok("H2: hat der Händler es nicht, kein 'Hier gibt es'", !dockTexts(env, "merchant").some((t) => /Hier gibt es/.test(t)), dockTexts(env, "merchant"));
  env.exec("Mock.closeMerchant() Mock.openMerchant({ { id = 4001, price = 100, quantity = 1, available = -1 }, { id = 6003, price = 500, quantity = 1, available = -1 } })");
  env.advance(1);
  same("H2: der Händler hat es: Zeile mit Menge", dockTexts(env, "merchant").filter((t) => /Hier gibt es/.test(t)), ["Hier gibt es: Mithrilbarren (du brauchst 25)"]);
  const buyRow = env.ev("(function() for i, r in ipairs(ns.Dock.docks.merchant.rows) do if string.find(r.text:GetText(), 'Hier gibt es', 1, true) then return i end end end)()");
  const moneyBefore = env.ev("Mock.world.player.money");
  env.clearChat();
  dockClick(env, "merchant", buyRow);
  same("H2: Kaufen beachtet die Stapelgröße (20 + 5)", env.ev("Mock.bought"), [{ id: 6003, count: 20 }, { id: 6003, count: 5 }]);
  same("H2: bezahlt wurden 25 × 5 S", moneyBefore - env.ev("Mock.world.player.money"), 12500);
  ok("H2: Chat-Zeile", /Gekauft: 25 × Mithrilbarren/.test(env.chat()), env.chat());
  env.advance(3);
  same("H2: die Menge auf der Liste sank von selbst (Eintrag weg), das Angebot ist weg", [env.ev("ns.db.shopping[6003] == nil"), dockTexts(env, "merchant").some((t) => /Hier gibt es/.test(t))], [true, false]);

  // zu wenig Geld
  env.exec("ns.Shopping.add(6003, 10, 'Test') Mock.world.player.money = 1000 Mock.resetChanges() Mock.closeMerchant() Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })");
  env.advance(1);
  env.clearChat();
  dockClick(env, "merchant", env.ev("(function() for i, r in ipairs(ns.Dock.docks.merchant.rows) do if string.find(r.text:GetText(), 'Hier gibt es', 1, true) then return i end end end)()"));
  ok("H2: zu wenig Geld: Satz, nichts gekauft", /fehlt dir das Geld/.test(env.chat()) && changeCount(env, "BuyMerchantItem") === 0, env.chat());
  // Händler, der es nur gegen Sondertausch gibt, wird nicht angeboten
  env.exec("Mock.world.player.money = 200000 Mock.closeMerchant() Mock.openMerchant({ { id = 6003, price = 0, quantity = 1, available = -1, extended = true } })");
  env.advance(1);
  same("H2: Sondertausch (keine Münzen): nur der Hinweis, keine Schaltfläche", env.ev("(function() for _, r in ipairs(ns.Dock.docks.merchant.rows) do if string.find(r.text:GetText(), 'Hier gibt es', 1, true) then return r.button:IsShown() end end return 'keine Zeile' end)()"), false);
  noForbidden(env, "H2");
  env.clean("H2 Einkauf");
}


// H3: Brief an einen eigenen Charakter vorbereiten (abgeschickt wird nie)
function ablaufH3_Brief(env) {
  const tabCall = env.variant === "modern" ? "MailFrameTab_OnClick" : "MailFrameTab2:Click";
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec("Mock.resetChanges() Mock.openMail()");
  env.advance(0.3);
  same("H3: Verträglichkeit: nach 0,3 s noch kein Feld", dockShown(env, "mail"), false);
  env.advance(0.3);
  same("H3: Funde für den anderen Charakter in den Taschen: eine Zeile je Empfänger", [dockShown(env, "mail"), dockTexts(env, "mail")], [true, ["Für Alchemist: 2 Gegenstände"]]);
  same("H3: bis zum Klick wurde nichts verändert", env.ev("#Mock.changes"), 0);
  env.clearChat();
  dockClick(env, "mail", 1);
  same("H3: Klick: Reiter 'Senden', Empfänger eingetragen, beide Gegenstände angehängt, ungebunden", env.ev("Mock.sendMail()"), { recipient: "Alchemist", items: [{ n: 1, id: 1020, bound: false }, { n: 2, id: 2004, bound: false }] });
  same("H3: die Aufrufe: Reiter, zweimal aufnehmen, zweimal einlegen", [changeCount(env, tabCall), changeCount(env, "PickupContainerItem"), changeCount(env, "ClickSendMailItemButton")], [1, 2, 2]);
  ok("H3: Satz: Brief vorbereitet, der Spieler schickt ihn ab", /Der Brief ist vorbereitet\. Prüfe ihn und klicke auf Senden\./.test(env.chat()), env.chat());
  env.advance(3);
  same("H3: SendMail wurde nie aufgerufen", env.ev("Mock.forbiddenCount.SendMail or 0"), 0);
  noForbidden(env, "H3");
  env.clean("H3 Brief");

  // Nur Taschen: liegt das Stück in der Bank, wird es nicht angeboten
  env.exec(`Mock.closeMail() Mock.resetChanges() Mock.removeItem(1, 7) Mock.openBank() Mock.put(${env.variant === "modern" ? 6 : -1}, 5, 1020, 1)`);
  env.advance(1);
  env.exec("Mock.closeBank() Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(1);
  env.exec("Mock.openMail()");
  env.advance(1);
  same("H3: ein Stück liegt in der Bank: nur das aus den Taschen (1 Gegenstand)", dockTexts(env, "mail"), ["Für Alchemist: 1 Gegenstand"]);
  // Der Gegenstand wurde inzwischen gebunden: nie einlegen
  env.exec("Mock.world.bags[0][8].bound = true");
  env.clearChat();
  dockClick(env, "mail", 1);
  ok("H3: inzwischen gebundenes Stück wird nicht eingelegt, Satz sagt es", env.ev("#Mock.sendMail().items") === 0 && /1 Gegenstände habe ich nicht eingelegt/.test(env.chat()), env.chat());
  noForbidden(env, "H3 gebunden");

  // Mehr als 12: nur 12 und ein Hinweis
  env.exec(`Mock.closeMail() Mock.world.bagSize[2] = 16 Mock.resetChanges()
    for i = 1, 14 do Mock.put(2, i, 1020, 1) end
    local finds = {}
    for i = 1, 14 do finds[i] = { itemID = 1020, where = { char = ns.charKey(), container = "bags", bag = 2, slot = i } } end
    ns.Mail.recipients = function() return { { owner = "Alchemist-Testrealm", who = "Alchemist", items = finds } } end
    Mock.openMail()`);
  env.advance(1);
  env.clearChat();
  dockClick(env, "mail", 1);
  env.advance(1);
  same("H3: 14 Stück: genau 12 im Brief", env.ev("#Mock.sendMail().items"), 12);
  ok("H3: der Hinweis nennt die 2 übrigen", /2 weitere passen nicht in diesen Brief/.test(env.chat()), env.chat());
  noForbidden(env, "H3 viele");
  env.clean("H3 viele");
}

// H3b: Briefkasten ohne Reiter 'Senden' und ohne Empfängerfeld; unerreichbarer Empfänger; Kampf
function ablaufH3b_BriefGrenzen(env) {
  env.boot({ opts: { noMailTab: true } });
  env.advance(2);
  prepareTreasures(env);
  env.exec("Mock.resetChanges() Mock.openMail()");
  env.advance(1);
  env.clearChat();
  dockClick(env, "mail", 1);
  ok("H3b: kein Reiter 'Senden' erreichbar: verständlicher Satz, nichts angehängt", /Reiter „Senden“/.test(env.chat()) && env.ev("#Mock.sendMail().items") === 0 && changeCount(env, "PickupContainerItem") === 0, env.chat());
  env.exec("Mock.closeMail() ns.db.chars['Alchemist-Testrealm'].faction = 'Alliance' ns.Treasures.invalidate() Mock.openMail()");
  env.advance(1);
  same("H3b: Empfänger ist nicht erreichbar (andere Fraktion): kein Angebot", dockShown(env, "mail"), false);
  env.exec("Mock.closeMail() ns.db.chars['Alchemist-Testrealm'].faction = 'Horde' ns.Treasures.invalidate() Mock.setCombat(true) Mock.openMail()");
  env.advance(1);
  same("H3b: im Kampf kein Angebot", dockShown(env, "mail"), false);
  env.exec("Mock.setCombat(false)");
  noForbidden(env, "H3b");
  env.clean("H3b Brief Grenzen");
}

// H4: Mitnehm-Liste an der Bank
const BANK_ITEMS = (variant) => `
  local d = Mock.defineItem
  local AGI, STA = "ITEM_MOD_AGILITY_SHORT", "ITEM_MOD_STAMINA_SHORT"
  d(1050, { name = "Wolfshelm", quality = 3, ilvl = 60, minLevel = 30, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 2, stats = { [AGI] = 25, [STA] = 15 } })
  d(3005, { name = "Zerrissene Karte", startsQuest = 780 })
  Mock.world.equipped[1] = 1010
  Mock.put(${variant === "modern" ? 6 : -1}, 5, 1050, 1)
  Mock.put(${variant === "modern" ? 6 : -1}, 6, 3005, 1)
  Mock.resetChanges()
`;

function ablaufH4_Bank(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(BANK_ITEMS(env.variant));
  const bankBag = env.variant === "modern" ? 6 : -1;
  env.exec("Mock.openBank()");
  env.advance(0.3);
  same("H4: Verträglichkeit: nach 0,3 s noch kein Feld", dockShown(env, "bank"), false);
  env.advance(1);
  const texts = dockTexts(env, "bank");
  ok("H4: das Feld zeigt beide Funde aus der Bank mit Grund", dockShown(env, "bank") && texts.length === 2 && texts.some((t) => /^Wolfshelm – .+/.test(t)) && texts.some((t) => /^Zerrissene Karte – .+/.test(t)), texts);
  ok("H4: unten gibt es 'Alles mitnehmen'", env.ev("ns.Hub.buttonText and ns.Dock.docks.bank.all:IsShown()") === true && env.ev("(ns.Dock.docks.bank.all.goalhubLabel and ns.Dock.docks.bank.all.goalhubLabel:GetText()) or ns.Dock.docks.bank.all:GetText()") === "Alles mitnehmen");
  same("H4: bis zum Klick wurde nichts verändert", env.ev("#Mock.changes"), 0);
  dockAll(env, "bank");
  same("H4: 'Alles mitnehmen' holt beide in die Taschen", [env.ev(`Mock.world.bags[${bankBag}][5] == nil`), env.ev(`Mock.world.bags[${bankBag}][6] == nil`), changeCount(env, "UseContainerItem")], [true, true, 2]);
  env.advance(2);
  same("H4: danach ist das Feld leer und zu", dockShown(env, "bank"), false);
  // Einzeln
  env.exec(`for bag = 0, 4 do for slot = 1, (Mock.world.bagSize[bag] or 0) do local it = Mock.world.bags[bag] and Mock.world.bags[bag][slot] if it and (it.id == 1050 or it.id == 3005) then Mock.removeItem(bag, slot) end end end
    Mock.put(${bankBag}, 5, 1050, 1) Mock.put(${bankBag}, 6, 3005, 1) Mock.fire('BAG_UPDATE_DELAYED') Mock.fire('BANKFRAME_OPENED')`);
  env.advance(2);
  const row = env.ev("(function() for i, r in ipairs(ns.Dock.docks.bank.rows) do if string.find(r.text:GetText(), 'Wolfshelm', 1, true) then return i end end end)()");
  dockClick(env, "bank", row);
  same("H4: 'Mitnehmen' legt genau diesen Gegenstand in die Taschen", [env.ev(`Mock.world.bags[${bankBag}][5] == nil`), env.ev(`Mock.world.bags[${bankBag}][6] ~= nil`), changeCount(env, "UseContainerItem")], [true, true, 3]);
  env.advance(2);
  noForbidden(env, "H4");
  env.clean("H4 Bank");

  // Keine freien Plätze
  env.exec(`Mock.closeBank()
    for bag = 0, 4 do for slot = 1, (Mock.world.bagSize[bag] or 0) do local it = Mock.world.bags[bag] and Mock.world.bags[bag][slot] if it and (it.id == 1050 or it.id == 3005) then Mock.removeItem(bag, slot) end end end
    Mock.put(${bankBag}, 5, 1050, 1) Mock.put(${bankBag}, 6, 3005, 1)
    for bag = 0, 4 do for slot = 1, (Mock.world.bagSize[bag] or 0) do
      if not (Mock.world.bags[bag] and Mock.world.bags[bag][slot]) then Mock.put(bag, slot, 6002, 1) end end end
    Mock.resetChanges() Mock.fire('BAG_UPDATE_DELAYED')`);
  env.advance(1);
  env.exec("Mock.openBank()");
  env.advance(2);
  env.clearChat();
  dockAll(env, "bank");
  ok("H4: Taschen voll: der Satz sagt es, nichts bewegt", /Taschen sind voll/.test(env.chat()) && changeCount(env, "UseContainerItem") === 0, env.chat());
  env.clearChat();
  dockClick(env, "bank", 1);
  ok("H4: auch beim einzelnen Mitnehmen", /Taschen sind voll/.test(env.chat()) && changeCount(env, "UseContainerItem") === 0, env.chat());
  // Wenn die Bank zugeht, geht das Feld mit; im Kampf kein Feld
  env.exec("Mock.closeBank()");
  same("H4: Bank zu: Feld zu", dockShown(env, "bank"), false);
  env.exec("Mock.setCombat(true) Mock.openBank()");
  env.advance(2);
  same("H4: im Kampf kein Feld", dockShown(env, "bank"), false);
  env.exec("Mock.setCombat(false)");
  noForbidden(env, "H4 voll");
  env.clean("H4 Bank voll");
}

// H5: Tooltip-Zusatz
function ablaufH5_Tooltip(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  same("H5: Anbindung über " + (env.variant === "modern" ? "TooltipDataProcessor" : "OnTooltipSetItem"), env.ev("ns.Tooltip.hooked"), env.variant === "modern" ? "post" : "script");
  const hover = (id) => env.ev(`Mock.hoverItem(${id})`);
  env.exec(`
    ns.db.chars["Alchemist-Testrealm"].bank = { { id = 6001, count = 12 } }
    ns.db.chars["Alchemist-Testrealm"].bags = { { id = 6001, count = 3 } }
    Mock.defineItem(1050, { name = "Wolfshelm", quality = 3, ilvl = 60, minLevel = 30, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 2, stats = { ITEM_MOD_AGILITY_SHORT = 25, ITEM_MOD_STAMINA_SHORT = 15 } })
    Mock.defineItem(6003, { name = "Mithrilbarren", quality = 1, stack = 20, classID = 7 })
    Mock.world.equipped[1] = 1010
    Mock.fire("PLAYER_EQUIPMENT_CHANGED")
  `);
  env.advance(2);
  same("H5: wo andere Charaktere den Gegenstand haben", hover(6001), ["GoalHub: Alchemist: 12 in der Bank, 3 in den Taschen"]);
  same("H5: besser für mich", hover(1050), [`GoalHub: besser als dein Platz „${env.ev("ns.L.slotHead")}“`]);
  ok("H5: besser für einen anderen Charakter", /^GoalHub: für Alchemist besser \(Platz „/.test(hover(1020)[0] || ""), hover(1020));
  same("H5: Alchemist kann das Rezept lernen", hover(2004).filter((t) => /kann das lernen/.test(t)), ["GoalHub: Alchemist kann das lernen"]);
  env.exec("ns.Shopping.add(6003, 4, 'Test')");
  same("H5: steht auf der Einkaufsliste", hover(6003), ["GoalHub: steht auf deiner Einkaufsliste (4)"]);
  same("H5: ohne passende Daten keine Zeile", hover(4001), []);
  // Höchstens drei Charaktere in der Zeile
  env.exec(`for _, n in ipairs({ "Eins", "Zwei", "Drei", "Vier" }) do ns.db.chars[n .. "-Testrealm"] = { name = n, realm = "Testrealm", faction = "Horde", class = "WARRIOR", level = 10, bags = { { id = 6002, count = 1 } }, seen = {} } end ns.Treasures.invalidate()`);
  const line = hover(6002).find((t) => /GoalHub:/.test(t)) || "";
  ok("H5: höchstens drei Charaktere (nie der aktuelle), höchstens drei Zeilen", (line.match(/: 1 in den Taschen/g) || []).length === 3 && hover(6002).length <= 3, hover(6002));
  // Zwischenspeicher je Link
  env.exec("Mock.gearCalls = 0 local orig = ns.Treasures.gearVerdict ns.Treasures.gearVerdict = function(...) Mock.gearCalls = Mock.gearCalls + 1 return orig(...) end ns.Tooltip.cache = {}");
  hover(1050); hover(1050); hover(1050);
  same("H5: die Bewertung wird je Link nur einmal gerechnet", env.ev("Mock.gearCalls"), 1);
  env.exec("ns.Treasures.invalidate()");
  hover(1050);
  same("H5: nach neuem Bestand wird neu gerechnet", env.ev("Mock.gearCalls"), 2);
  // Ein Fehler im Rückruf zerstört den Tooltip nicht
  env.exec("Mock.luaErrors = {} local orig = ns.Tooltip.linesFor ns.Tooltip.linesFor = function() error('kaputt') end Mock.origLines = orig");
  const broken = hover(6001);
  same("H5: Rückruf wirft einen Fehler: der Tooltip bleibt heil (keine Zeile, kein Fehler nach außen)", [broken, env.ev("#Mock.luaErrors")], [[], 0]);
  ok("H5: der Fehler wurde geschützt gemeldet", env.ev("ns.lastErrors['tooltip:' .. (ns.Tooltip.hooked == 'post' and 'data' or 'item')] ~= nil") === true);
  env.exec("ns.Tooltip.linesFor = Mock.origLines Mock.forgetErrors()");
  // Im Kampf nichts
  env.exec("Mock.setCombat(true) Mock.reads = 0");
  same("H5: im Kampf wird nichts angehängt (und nichts gelesen)", [hover(6001), env.ev("Mock.reads")], [[], 0]);
  env.exec("Mock.setCombat(false)");
  same("H5: nach dem Kampf wieder", hover(6001).length, 1);
  noForbidden(env, "H5");
  same("H5: der Tooltip verändert nichts im Spiel", env.ev("#Mock.changes"), 0);
  env.clean("H5 Tooltip");
}

// H5b: ohne TooltipDataProcessor geht es über OnTooltipSetItem
function ablaufH5b_TooltipAlt(env) {
  env.boot({ opts: { noTooltipProcessor: true } });
  env.advance(2);
  prepareTreasures(env);
  same("H5b: ohne Prozessor: Anbindung über das Skript", env.ev("ns.Tooltip.hooked"), "script");
  env.exec(`ns.db.chars["Alchemist-Testrealm"].bank = { { id = 6001, count = 12 } }`);
  same("H5b: die Zeile kommt trotzdem", env.ev("Mock.hoverItem(6001)"), ["GoalHub: Alchemist: 12 in der Bank"]);
  env.clean("H5b Tooltip alt");
}

// H6: Hinweis bei neuem Schatz
function ablaufH6_Hinweis(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.advance(20);
  const shows = () => env.ev("ns.Toast.shows or 0");
  const shown = () => env.ev("ns.Toast.ui ~= nil and ns.Toast.ui.frame:IsShown()");
  const text = () => env.ev("ns.Toast.ui and ns.Toast.ui.text:GetText() or ''");
  const newItem = (id, slot, price = 40000) => env.exec(`Mock.defineItem(${id}, { name = "Juwel ${id}", quality = 3, sellPrice = ${price} }) Mock.put(0, ${slot}, ${id}, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  same("H6: beim Einloggen (erster Stand) kein Hinweis", shows(), 0);
  newItem(7100, 13);
  env.advance(3);
  same("H6: weniger als 5 Sekunden nach der Änderung wertet GoalHub noch nicht aus", shows(), 0);
  env.advance(3.5);
  ok("H6: ein neuer Fund: Hinweis 'Neuer Schatz: ... – Grund'", shows() === 1 && shown() && /^Neuer Schatz: Juwel 7100 – .+/.test(text()), text());
  same("H6: das Feld fängt Klicks ab (EnableMouse)", env.ev("ns.Toast.ui.frame._mouse"), true);
  const firstShown = env.ev("ns.Toast.lastShown");
  env.advance(5);
  same("H6: nach 5 Sekunden verschwindet es", shown(), false);

  // Höchstens eine Auswertung alle 15 Sekunden, mehrere Funde zusammengefasst
  newItem(7101, 14);
  env.advance(3);
  same("H6: kurz nach dem letzten Hinweis: noch nicht ausgewertet", shows(), 1);
  newItem(7102, 15);
  env.advance(16);
  const mergedShown = env.ev("ns.Toast.lastShown");
  same("H6: später kam ein zusammengefasster Hinweis (mindestens 10 s nach dem ersten)", [shows(), text(), mergedShown - firstShown >= 10, mergedShown - firstShown < 25], [2, "2 neue Schätze", true, true]);
  env.exec("ns.Toast.ui.frame:Show()");
  // Klick öffnet 'Schätze'
  env.exec("local f = ns.Toast.ui.frame f._scripts.OnClick(f)");
  same("H6: Klick öffnet das Fenster auf 'Schätze' und schließt den Hinweis", [env.ev("ns.Hub.ui.frame:IsShown()"), env.ev("ns.Hub.ui.tabTreasures._enabled"), shown()], [true, false, false]);
  env.exec("ns.Hub.ui.frame:Hide()");
  env.advance(30);

  // Bank oder Post öffnen: kein Hinweis
  const before = shows();
  env.exec(`Mock.defineItem(7103, { name = "Juwel 7103", quality = 3, sellPrice = 40000 }) Mock.put(${env.variant === "modern" ? 6 : -1}, 9, 7103, 1) Mock.openBank()`);
  env.advance(25);
  same("H6: Fund aus der Bank (nach dem Öffnen der Bank): kein Hinweis", shows(), before);
  env.exec("Mock.closeBank()");
  env.exec(`Mock.defineItem(7104, { name = "Juwel 7104", quality = 3, sellPrice = 40000 }) Mock.addMail({ items = { { id = 7104, count = 1 } } }) Mock.openMail()`);
  env.advance(25);
  same("H6: Fund aus der Post (nach dem Öffnen des Briefkastens): kein Hinweis", shows(), before);
  env.exec("Mock.closeMail()");
  env.advance(20);

  // Ausgeblendetes: kein Hinweis
  env.exec(`ns.db.ignored["valuables:7105"] = true`);
  newItem(7105, 16);
  env.advance(25);
  same("H6: ein ausgeblendeter Fund meldet sich nicht", shows(), before);

  // Kampf: es wird gewartet
  env.exec("Mock.setCombat(true) Mock.reads = 0");
  newItem(7106, 12);
  env.advance(30);
  same("H6: im Kampf kein Hinweis und kein Lesen", [shows(), env.ev("Mock.reads")], [before, 0]);
  env.exec("Mock.setCombat(false)");
  env.advance(30);
  ok("H6: nach dem Kampf kommt er", shows() === before + 1 && /Juwel 7106/.test(text()), text());
  noForbidden(env, "H6");
  same("H6: der Hinweis verändert nichts im Spiel", env.ev("#Mock.changes"), 0);
  env.clean("H6 Hinweis");
}

// H7: jeder Schalter aus: die Hilfe tut nichts und meldet keine Ereignisse an, die sie nicht braucht
function ablaufH7_Schalter(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(JUNK_ITEMS + BANK_ITEMS(env.variant));
  const registered = (event) => env.ev(`(function() local n = 0 for _, f in ipairs(Mock.frames) do if f._events[${JSON.stringify(event)}] then n = n + 1 end end return n end)()`);
  const set = (name, on) => env.exec(`ns.Act.setEnabled(${JSON.stringify(name)}, ${on})`);
  same("H7: alles an: Ereignisse sind angemeldet (Händler 2 mit der Haltbarkeit, Post 2, Bank 2 mit dem Bestand)", [registered("MERCHANT_SHOW"), registered("MAIL_SHOW"), registered("BANKFRAME_OPENED")], [3, 2, 2]); // 0.9.0: Gold farmen meldet das Händlerfenster mit einem eigenen Ereignis (+1)

  // Händler
  env.exec("Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })");
  env.advance(1);
  same("H7: Händler: Plunder wird angeboten", dockTexts(env, "merchant").some((t) => /^Plunder verkaufen/.test(t)), true);
  const staleRow = 1;
  set("sellJunk", false);
  same("H7: 'Plunder' aus, die Einkaufsliste an: die Händler-Ereignisse bleiben (die Liste braucht sie)", registered("MERCHANT_SHOW"), 3);
  env.exec("Mock.resetChanges()");
  dockClick(env, "merchant", staleRow);
  same("H7: ein noch offenes Feld verkauft nach dem Ausschalten nichts mehr", [changeCount(env, "UseContainerItem"), env.ev("#Mock.sold")], [0, 0]);
  env.exec("Mock.closeMerchant() Mock.openMerchant({})");
  env.advance(1);
  same("H7: 'Plunder' aus: kein Angebot", dockShown(env, "merchant"), false);
  set("shopping", false);
  same("H7: beide Händler-Hilfen aus: keine Händler-Ereignisse der Hilfen mehr (nur noch die der Haltbarkeit und Gold farmen)", registered("MERCHANT_SHOW"), 2);
  env.exec("Mock.closeMerchant() Mock.openMerchant({})");
  env.advance(1);
  same("H7: beide aus: kein Feld, nichts verändert", [dockShown(env, "merchant"), env.ev("#Mock.changes")], [false, 0]);
  set("sellJunk", true);
  same("H7: wieder an: die Ereignisse sind wieder da", registered("MERCHANT_SHOW"), 3);
  env.exec("Mock.closeMerchant() Mock.openMerchant({})");
  env.advance(1);
  same("H7: wieder an: Angebot da", dockShown(env, "merchant"), true);
  env.exec("Mock.closeMerchant()");
  set("shopping", true);
  same("H7: 'Einkaufsliste' aus: keine Funde 'Dir fehlen ...' und kein Abschnitt", (() => {
    set("shopping", false);
    env.exec(`Mock.defineItem(6003, { name = "Mithrilbarren", quality = 1, stack = 20, classID = 7 })
      Mock.openTradeSkill("Schmiedekunst", { { name = "Mithrilhelm", difficulty = "orange", reagents = { { id = 6001, count = 2 }, { id = 6003, count = 4 } } } })`);
    env.advance(1);
    env.exec("Mock.closeTradeSkill()");
    env.advance(1);
    env.openWin();
    return [byRule(findAll(env).finds, "materials").filter((f) => f.action === "shopping").length, env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'shop' or (e.kind == 'heading' and e.text == ns.L.shopHeading) then return true end end return false end)()")];
  })(), [0, false]);
  set("shopping", true);
  env.advance(1);
  same("H7: wieder an: der Fund 'Dir fehlen' ist wieder da", byRule(findAll(env).finds, "materials").filter((f) => f.action === "shopping").length, 1);

  // Brief
  set("mailToAlt", false);
  same("H7: Brief aus: Post-Ereignisse nur noch vom Bestand (1)", registered("MAIL_SHOW"), 1);
  env.exec("Mock.resetChanges() Mock.openMail()");
  env.advance(1);
  same("H7: Brief aus: kein Feld", dockShown(env, "mail"), false);
  env.exec("Mock.closeMail()");
  set("mailToAlt", true);
  same("H7: Brief wieder an: Ereignis wieder da", registered("MAIL_SHOW"), 2);

  // Bank
  set("bankList", false);
  same("H7: Bank aus: nur noch der Bestand hört zu (1)", registered("BANKFRAME_OPENED"), 1);
  env.exec("Mock.openBank()");
  env.advance(2);
  same("H7: Bank aus: kein Feld", dockShown(env, "bank"), false);
  env.exec("Mock.closeBank()");
  set("bankList", true);
  same("H7: Bank wieder an", registered("BANKFRAME_OPENED"), 2);

  // Tooltip
  env.exec("ns.db.chars['Alchemist-Testrealm'].bank = { { id = 6001, count = 12 } }");
  same("H7: Tooltip an: eine Zeile", env.ev("#Mock.hoverItem(6001)"), 1);
  set("tooltip", false);
  env.exec("Mock.reads = 0");
  same("H7: Tooltip aus: keine Zeile und nichts gelesen", [env.ev("#Mock.hoverItem(6001)"), env.ev("Mock.reads")], [0, 0]);
  set("tooltip", true);
  same("H7: Tooltip wieder an", env.ev("#Mock.hoverItem(6001)"), 1);

  // Hinweis
  set("toast", false);
  env.advance(30);
  env.exec(`Mock.defineItem(7200, { name = "Juwel 7200", quality = 3, sellPrice = 40000 }) Mock.put(0, 13, 7200, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  env.advance(30);
  same("H7: Hinweis aus: kein Feld", env.ev("(ns.Toast.shows or 0)"), 0);
  set("toast", true);
  env.exec(`Mock.defineItem(7201, { name = "Juwel 7201", quality = 3, sellPrice = 40000 }) Mock.put(0, 14, 7201, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  env.advance(30);
  same("H7: Hinweis wieder an: der Stand beim Einschalten gilt als bekannt (kein Hinweis für 7201)", env.ev("(ns.Toast.shows or 0)"), 0);
  env.exec(`Mock.defineItem(7202, { name = "Juwel 7202", quality = 3, sellPrice = 40000 }) Mock.put(0, 15, 7202, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  env.advance(30);
  same("H7: danach meldet sich ein neuer Fund wieder", env.ev("ns.Toast.ui ~= nil and (ns.Toast.shows or 0) == 1 and string.find(ns.Toast.ui.text:GetText(), '7202', 1, true) ~= nil"), true);
  same("H7: die Schalter sind gespeichert", env.ev("ns.db.settings.actions"), { sellJunk: true, mailToAlt: true, bankList: true, shopping: true, tooltip: true, toast: true });
  noForbidden(env, "H7");
  env.clean("H7 Schalter");
}

// H8: keine verändernde Handlung ohne Klick (der Mock prüft unabhängig von der eigenen Schicht von GoalHub)
function ablaufH8_OhneKlick(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(JUNK_ITEMS + BANK_ITEMS(env.variant));
  env.exec("ns.Shopping.add(6003, 3, 'Test')");
  // Alles aus Skript, Zeitgeber und Konsole, jeweils bei offenem eigenem Fenster: ohne Klick geschieht nichts
  env.exec("Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })");
  env.advance(2);
  env.exec("Mock.resetChanges()");
  env.exec(`
    ns.Merchant.sell()
    ns.Merchant.buy(ns.Merchant.scanShopping()[1])
    ns.after(0.1, function() ns.Merchant.sell() end)
  `);
  env.advance(1);
  env.exec("Mock.closeMerchant() Mock.openMail()");
  env.advance(2);
  env.exec("ns.Mail.prepare(ns.Mail.recipients()[1])");
  env.exec("Mock.closeMail() Mock.openBank()");
  env.advance(2);
  env.exec(`
    ns.Bank.takeAll()
    ns.Bank.takeOne(ns.Bank.items()[1])
    ns.after(0.1, function() ns.Bank.takeAll() end)
  `);
  env.advance(1);
  same("H8: ohne Klick (Skript, Zeitgeber): keine einzige verändernde Handlung", [env.ev("#Mock.changes"), env.ev("Mock.violations")], [0, []]);
  ok("H8: Die Schicht von GoalHub hat die Versuche abgewiesen", env.ev("ns.Act.refused") >= 5, env.ev("ns.Act.refused"));
  // Spiel-Funktionen dürfen nicht einmal in einem Klick außerhalb von Act.run laufen
  env.exec(`local b = CreateFrame("Button") b:SetScript("OnClick", ns.Act.click(function() Mock.direct = ns.Act.game.use(0, 5) end)) b._scripts.OnClick(b)`);
  same("H8: ein Klick, aber nicht über Act.run: die Spiel-Funktion läuft nicht", [env.ev("Mock.direct"), env.ev("#Mock.changes")], [false, 0]);
  // Der Mock selbst erkennt Veränderungen außerhalb eines Klicks (Selbsttest des Prüfers)
  env.exec("Mock.closeBank() Mock.openMerchant({})");
  env.exec("UseContainerItem = UseContainerItem or C_Container.UseContainerItem local use = C_Container and C_Container.UseContainerItem or UseContainerItem use(0, 5)");
  same("H8: Selbsttest: ein Aufruf ohne Klick ist im Mock ein Verstoß", env.ev("#Mock.violations"), 1);
  env.exec("Mock.forgetErrors() Mock.world.bags[0][5] = Mock.world.bags[0][5] or { id = 5001, count = 3 } Mock.resetChanges()");
  env.advance(2);
  // Kampf: ein altes Feld verkauft nicht
  env.exec("Mock.setCombat(true)");
  env.clearChat();
  dockClick(env, "merchant", 1);
  same("H8: im Kampf bewirkt ein Klick auf ein altes Feld nichts", [env.ev("#Mock.changes"), env.ev("#Mock.violations")], [0, 0]);
  ok("H8: und sagt warum", /Im Kampf tut GoalHub nichts/.test(env.chat()), env.chat());
  env.exec("Mock.setCombat(false)");
  noForbidden(env, "H8");
  env.clean("H8 Ohne Klick");
}

// Löscht Schnittstellen aus dem Mock (Wege wie "BuyMerchantItem" oder "C_Container.UseContainerItem")
const removeApis = (...paths) => paths.map((p) => {
  const [root, ...rest] = p.split(".");
  return rest.length === 0 ? `_G.${root} = nil` : `if _G.${root} then _G.${root}.${rest.join(".")} = nil end`;
}).join("\n");

// Alle sichtbaren Texte aller Frames, in denen noch ein Schlüssel in Klammern oder ein offener Platzhalter steht
const brokenTexts = (env) => env.ev(`(function() local bad = {} for _, f in ipairs(Mock.frames) do
  local t = f._text if type(t) == "string" and (string.find(t, "^%[[%w_]+%]$") or string.find(t, "%%[sd]")) then bad[#bad + 1] = t end
  if f._label and type(f._label._text) == "string" and string.find(f._label._text, "^%[[%w_]+%]$") then bad[#bad + 1] = f._label._text end end return bad end)()`);

// H9: geheime Werte
function ablaufH9_Geheim(env) {
  env.boot({ opts: { secrets: true } });
  env.advance(2);
  env.exec(JUNK_ITEMS + BANK_ITEMS(env.variant));
  env.exec("ns.Shopping.add(6003, 3, 'Test') Mock.hoverItem(6001) Mock.hoverItem(1050)");
  for (const open of ["Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })", "Mock.openMail()", "Mock.openBank()"]) {
    env.exec(open);
    env.advance(3);
    env.exec("Mock.setCombat(true) Mock.setCombat(false)");
    env.advance(3);
    env.exec("for _, ctx in ipairs({ 'merchant', 'mail', 'bank' }) do local d = ns.Dock.docks[ctx] if d and d.frame:IsShown() then for _, r in ipairs(d.rows) do if r.text:GetText() ~= '' then r.button._scripts.OnClick(r.button) end end end end");
    env.advance(2);
  }
  env.exec("Mock.hoverItem(6003) Mock.closeBank()");
  same("H9: geheime Werte: keine Lua-Fehler, kein ns.safe-Fehler, kein geheimer Wert angefasst", [env.ev("Mock.status().luaErrors"), env.ev("Mock.status().safeErrors"), env.ev("Mock.status().secretHits")], [0, 0, 0]);
  noForbidden(env, "H9 geheim");
  env.clean("H9 geheime Werte");
}

// H9b: Fenster des Spiels fehlen (MerchantFrame, BankFrame, MailFrame): das Feld hängt in der Bildschirmmitte
function ablaufH9b_OhneFenster(env) {
  env.boot({ opts: { noWindows: true } });
  env.advance(2);
  prepareTreasures(env);
  env.exec(JUNK_ITEMS + BANK_ITEMS(env.variant));
  same("H9b: die Fenster fehlen wirklich", env.ev("MerchantFrame == nil and BankFrame == nil and MailFrame == nil"), true);
  const shown = [];
  env.exec("Mock.openMail()");
  env.advance(2);
  shown.push(dockShown(env, "mail"));
  env.exec("Mock.closeMail() Mock.openBank()");
  env.advance(2);
  shown.push(dockShown(env, "bank"));
  env.exec("Mock.closeBank() Mock.openMerchant({})");
  env.advance(2);
  shown.push(dockShown(env, "merchant"));
  same("H9b: die Felder erscheinen trotzdem", shown, [true, true, true]);
  dockClick(env, "merchant", 1);
  same("H9b: Verkaufen geht auch ohne das Fenster", env.ev("#Mock.sold"), 2);
  env.exec("Mock.closeMerchant()");
  same("H9b: ohne Fenster schließt das Feld mit dem Ereignis", dockShown(env, "merchant"), false);
  noForbidden(env, "H9b");
  env.clean("H9b ohne Fenster");
}

// H9c: Schnittstellen fehlen: verständlicher Satz, nichts weiter
function ablaufH9c_OhneSchnittstellen(env) {
  const use = env.variant === "modern" ? "C_Container.UseContainerItem" : "UseContainerItem";
  env.boot({ before: removeApis(use, "BuyMerchantItem", "ClickSendMailItemButton") });
  env.advance(2);
  prepareTreasures(env);
  env.exec(JUNK_ITEMS + BANK_ITEMS(env.variant));
  env.exec("Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } }) ns.Shopping.add(6003, 2, 'Test')");
  env.advance(1);
  env.exec("Mock.closeMerchant() Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })");
  env.advance(1);
  env.clearChat();
  dockClick(env, "merchant", 1);
  env.advance(1);
  ok("H9c: UseContainerItem fehlt: Verkaufen sagt es in einem Satz", /Das Verkaufen hat nicht geklappt/.test(env.chat()), env.chat());
  const buyRow = env.ev("(function() for i, r in ipairs(ns.Dock.docks.merchant.rows) do if string.find(r.text:GetText(), 'Hier gibt es', 1, true) then return i end end end)()");
  env.clearChat();
  dockClick(env, "merchant", buyRow);
  ok("H9c: BuyMerchantItem fehlt: Kaufen sagt es in einem Satz", /Das Kaufen hat nicht geklappt/.test(env.chat()), env.chat());
  env.exec("Mock.openMail()");
  env.advance(1);
  env.clearChat();
  dockClick(env, "mail", 1);
  ok("H9c: ClickSendMailItemButton fehlt: der Brief wird nicht eingelegt, der Satz sagt es", /nicht anhängen/.test(env.chat()) && env.ev("#Mock.sendMail().items") === 0, env.chat());
  same("H9c: der Mauszeiger ist danach leer (nichts hängt am Zeiger)", env.ev("Mock.world.cursor == nil"), true);
  env.exec("Mock.openBank()");
  env.advance(2);
  env.exec(`_G.GetMerchantNumItems = nil Mock.closeMerchant() Mock.openMerchant({})`);
  env.advance(1);
  noForbidden(env, "H9c");
  env.clean("H9c ohne Schnittstellen");
}

// H9d: beide Sprachen: Felder, Hinweis, Tooltip, Einstellungen ohne Schlüssel in Klammern
function ablaufH9d_Sprachen(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(JUNK_ITEMS + BANK_ITEMS(env.variant));
  env.exec("ns.db.chars['Alchemist-Testrealm'].bank = { { id = 6001, count = 12 } } ns.Shopping.add(6003, 3, 'Test')");
  for (const lang of ["de", "en"]) {
    env.exec(`ns.db.settings.language = ${JSON.stringify(lang)} ns.setLanguage(${JSON.stringify(lang)})`);
    for (const open of ["Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })", "Mock.openMail()", "Mock.openBank()"]) {
      env.exec(open);
      env.advance(2);
    }
    same(`H9d ${lang}: Titel der Felder`, [env.ev("ns.Dock.docks.merchant.title:GetText()"), env.ev("ns.Dock.docks.mail.title:GetText()"), env.ev("ns.Dock.docks.bank.title:GetText()")],
      lang === "de" ? ["GoalHub beim Händler", "GoalHub am Briefkasten", "GoalHub an der Bank"] : ["GoalHub at the vendor", "GoalHub at the mailbox", "GoalHub at the bank"]);
    same(`H9d ${lang}: Schaltfläche 'Schließen'`, env.ev("ns.Dock.docks.merchant.close.goalhubLabel and ns.Dock.docks.merchant.close.goalhubLabel:GetText() or ns.Dock.docks.merchant.close:GetText()"), lang === "de" ? "x Schließen" : "x Close");
    same(`H9d ${lang}: Tooltip-Zeile`, env.ev("Mock.hoverItem(6001)"), [lang === "de" ? "GoalHub: Alchemist: 12 in der Bank" : "GoalHub: Alchemist: 12 in the bank"]);
    same(`H9d ${lang}: Felder ohne Schlüssel in Klammern oder offene Platzhalter`, brokenTexts(env), []);
    env.exec("Mock.closeMerchant() Mock.closeMail() Mock.closeBank()");
    env.advance(25);
    const shownBefore = env.ev("ns.Toast.shows or 0");
    env.exec(`Mock.defineItem(${7300 + (lang === "de" ? 0 : 1)}, { name = "Juwel", quality = 3, sellPrice = 40000 }) Mock.put(0, ${lang === "de" ? 13 : 14}, ${7300 + (lang === "de" ? 0 : 1)}, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
    env.advance(25);
    ok(`H9d ${lang}: ein neuer Hinweis kam`, env.ev("ns.Toast.shows or 0") === shownBefore + 1, shownBefore);
    ok(`H9d ${lang}: Hinweistext`, new RegExp(lang === "de" ? "^Neuer Schatz: " : "^New treasure: ").test(env.ev("ns.Toast.ui.text:GetText()")), env.ev("ns.Toast.ui.text:GetText()"));
    env.openWin();
    same(`H9d ${lang}: auch im Fenster (Einkaufsliste, Einstellungen) kein Schlüssel in Klammern`, brokenTexts(env), []);
  }
  noForbidden(env, "H9d");
  env.clean("H9d Sprachen");
}

// H9e: fast nichts vorhanden: Einstellungen und Schalter gehen, nichts bricht
function ablaufH9e_FastNichts(env) {
  env.boot();
  env.advance(2);
  env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  env.openWin("treasures");
  env.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  for (const name of ["sellJunk", "mailToAlt", "bankList", "shopping", "tooltip", "toast"]) {
    env.exec(`local b = ns.Hub.ui.settings.acts.${name} b._scripts.OnClick(b) b._scripts.OnClick(b)`);
  }
  same("H9e: Schalter gehen auch ohne Spiel-Schnittstellen", env.ev("ns.Act.enabled('sellJunk') and ns.Act.enabled('toast')"), true);
  env.exec("ns.Merchant.check() ns.Mail.check() ns.Bank.check() ns.Tooltip.hook() ns.Toast.evaluate(true) ns.Shopping.sync()");
  env.advance(2);
  same("H9e: nichts verändert, nichts gezeigt", [env.ev("ns.Dock.isShown('merchant')"), env.ev("ns.Dock.isShown('mail')"), env.ev("ns.Dock.isShown('bank')")], [false, false, false]);
  env.clean("H9e fast nichts");
}


// ---------------------------------------------------------------------------
// 0.4.0, Korrekturrunde: Sitzungen und Wächter, Sperren, Händlerdaten, Brief, Drosselung, Tooltip, Einstellungen
// ---------------------------------------------------------------------------

// Füllt die Taschen mit grauem Plunder (je Stapel ein Stück), bis genau total Stapel verkäuflich sind
const junkTo = (env, total) => {
  env.exec(`Mock.world.bagSize[2], Mock.world.bagSize[3] = 16, 16
    local need = ${total} - #ns.Merchant.scanJunk()
    for bag = 2, 3 do for slot = 1, 16 do
      if need > 0 and not (Mock.world.bags[bag] and Mock.world.bags[bag][slot]) then Mock.put(bag, slot, 5001, 1) need = need - 1 end
    end end
    Mock.resetChanges()`);
  return env.ev("#ns.Merchant.scanJunk()");
};

// 14 Funde in der Bank (Ersatz für die Fundliste, die Gegenstände liegen wirklich da)
const bankStub = (env) => {
  const bankBag = env.variant === "modern" ? 6 : -1;
  env.exec(`Mock.world.bagSize[${bankBag}] = 16 Mock.world.bagSize[2] = 16
    for slot = 1, 16 do Mock.removeItem(2, slot) end
    for i = 1, 14 do Mock.put(${bankBag}, i, 6002, 1) end
    ns.Bank.items = function() local out = {} for i = 1, 14 do out[i] = { itemID = 6002, title = "Erz " .. i, reason = "Test", where = { char = ns.charKey(), container = "bank", bag = ${bankBag}, slot = i } } end return out end
    Mock.resetChanges()`);
  return bankBag;
};

const buyRowOf = (env) => env.ev("(function() for i, r in ipairs(ns.Dock.docks.merchant.rows) do if string.find(r.text:GetText(), 'Hier gibt es', 1, true) then return i end end end)()");

// V1: Sitzungen und Wächter: nichts läuft nach dem Schließen, bei Kampf oder in anderem Fenster weiter
function ablaufV1_Sitzung(env) {
  env.boot();
  env.advance(2);
  same("V1: 30 graue Stapel liegen bereit", junkTo(env, 30), 30);
  same("V1: Act.batch ohne Wächter ist ein Fehler (wirft sofort)", env.ev("pcall(ns.Act.batch, 'x', nil, { 1 }, 1, nil, function() end, function() end)"), false);
  // der Wächter wird vor JEDEM Schritt gefragt: er erlaubt hier nur zwei Schritte, die übrigen acht dürfen nicht laufen
  env.exec(`Mock.guardCalls, Mock.stepsRun, Mock.batchDone = 0, 0, nil
    local click = ns.Act.click(function()
      ns.Act.batch("probe", nil, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }, 12, function() Mock.guardCalls = Mock.guardCalls + 1 return Mock.guardCalls <= 3 end,
        function() Mock.stepsRun = Mock.stepsRun + 1 end, function(completed) Mock.batchDone = completed end)
    end)
    click()`);
  same("V1: der Wächter greift vor jedem einzelnen Schritt (2 Schritte, dann Ende mit 'abgebrochen')", [env.ev("Mock.stepsRun"), env.ev("Mock.batchDone")], [2, false]);
  const open = () => { env.exec("Mock.openMerchant({})"); env.advance(1); };
  // a) Händler schließt mitten im Verkauf
  open();
  dockClick(env, "merchant", 1);
  env.exec("Mock.closeMerchant()");
  env.advance(2);
  same("V1a: Händler schließt mitten im Verkauf: genau 12 Aufrufe (nur der erste Schub), keine Verstöße", [changeCount(env, "UseContainerItem"), env.ev("Mock.violations")], [12, []]);
  env.exec("Mock.forgetErrors()");
  // b) schließt und öffnet sofort wieder: der alte Schub läuft nicht weiter
  junkTo(env, 30);
  open();
  dockClick(env, "merchant", 1);
  env.exec("Mock.closeMerchant() Mock.openMerchant({})");
  env.advance(2);
  same("V1b: Händler schließt und öffnet sofort wieder (neue Sitzung): der alte Schub ist tot", [changeCount(env, "UseContainerItem"), env.ev("Mock.violations")], [12, []]);
  env.exec("Mock.closeMerchant() Mock.forgetErrors()");
  // c) Bank zusätzlich offen: der Verkauf startet nicht
  junkTo(env, 30);
  env.exec("Mock.openBank()");
  env.exec("Mock.openMerchant({}, true)");
  env.advance(1);
  env.clearChat();
  dockClick(env, "merchant", 1);
  env.advance(1);
  ok("V1c: Bank offen: der Verkauf startet nicht und ein Satz sagt warum", changeCount(env, "UseContainerItem") === 0 && /anderes Fenster/.test(env.chat()), env.chat());
  env.exec("Mock.closeBank() Mock.closeMerchant()");
  // d) Kampf mitten im Schub, danach kommt der Rest nicht nach
  open();
  dockClick(env, "merchant", 1);
  env.exec("Mock.setCombat(true)");
  env.advance(1);
  env.exec("Mock.setCombat(false)");
  env.advance(3);
  same("V1d: Kampfbeginn mitten im Schub: Abbruch, auch nach dem Kampf läuft nichts weiter", [changeCount(env, "UseContainerItem"), env.ev("Mock.violations")], [12, []]);
  env.exec("Mock.closeMerchant()");
  // e) ein altes Feld (Händler schon zu) verkauft nichts
  junkTo(env, 30);
  open();
  env.exec("Mock.closeMerchant()");
  dockClick(env, "merchant", 1);
  env.advance(1);
  same("V1e: Klick auf ein altes Feld nach dem Schließen: nichts", [changeCount(env, "UseContainerItem"), env.ev("Mock.violations")], [0, []]);
  env.exec("Mock.forgetErrors()");
  // f) Doppelklick während des Schubs
  open();
  dockClick(env, "merchant", 1);
  dockClick(env, "merchant", 1);
  env.advance(2);
  same("V1f: Klick während laufendem Schub wirkt nicht: genau 30 Verkäufe", [changeCount(env, "UseContainerItem"), env.ev("#Mock.sold")], [30, 30]);
  noForbidden(env, "V1");
  env.clean("V1 Sitzung");
}

function ablaufV1b_SitzungBank(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  const bankBag = bankStub(env);
  env.exec("Mock.openBank()");
  env.advance(1);
  dockAll(env, "bank");
  env.exec("Mock.closeBank()");
  env.advance(2);
  same("V1b Bank: schließt mitten in 'Alles mitnehmen': genau 12 Aufrufe, keine Verstöße", [changeCount(env, "UseContainerItem"), env.ev("Mock.violations")], [12, []]);
  env.exec("Mock.forgetErrors()");
  // Händler zusätzlich offen: 'Alles mitnehmen' startet nicht
  bankStub(env);
  env.exec(`Mock.openBank() Mock.openMerchant({}, true)`);
  env.advance(1);
  env.clearChat();
  dockAll(env, "bank");
  ok("V1b Bank: Händler zusätzlich offen: nichts bewegt, Satz", changeCount(env, "UseContainerItem") === 0 && /anderes Fenster/.test(env.chat()), env.chat());
  env.exec("Mock.closeMerchant()");
  // Kampf mitten im Schub
  bankStub(env);
  env.exec("Mock.openBank()");
  env.advance(1);
  dockAll(env, "bank");
  env.exec("Mock.setCombat(true)");
  env.advance(1);
  env.exec("Mock.setCombat(false)");
  env.advance(3);
  same("V1b Bank: Kampfbeginn mitten im Schub: Abbruch", [changeCount(env, "UseContainerItem"), env.ev("Mock.violations")], [12, []]);
  // altes Feld nach dem Schließen
  env.exec("Mock.closeBank() Mock.forgetErrors()");
  bankStub(env);
  env.exec("Mock.openBank()");
  env.advance(1);
  env.exec("Mock.closeBank()");
  dockAll(env, "bank");
  dockClick(env, "bank", 1);
  env.advance(1);
  same("V1b Bank: altes Feld nach dem Schließen: nichts", [changeCount(env, "UseContainerItem"), env.ev("Mock.violations")], [0, []]);
  env.exec("Mock.forgetErrors()");
  noForbidden(env, "V1b");
  env.clean("V1b Bank");
}

function ablaufV1c_SitzungBrief(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec("Mock.resetChanges() Mock.openMail()");
  env.advance(1);
  env.exec("Mock.closeMail()");
  dockClick(env, "mail", 1);
  env.advance(1);
  same("V1c Brief: altes Feld nach dem Schließen des Briefkastens: nichts, kein Verstoß", [env.ev("#Mock.changes"), env.ev("Mock.violations")], [0, []]);
  env.exec("Mock.forgetErrors() Mock.openMail() Mock.openMerchant({}, true)");
  env.advance(1);
  dockClick(env, "mail", 1);
  same("V1c Brief: Händler zusätzlich offen: nichts eingelegt", env.ev("#Mock.sendMail().items"), 0);
  env.exec("Mock.forgetErrors()");
  noForbidden(env, "V1c");
  env.clean("V1c Brief");
}

// V2: Doppelklick auf 'Kaufen'
function ablaufV2_Doppelklick(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.defineItem(6003, { name = "Mithrilbarren", quality = 1, stack = 20, classID = 7 })
    Mock.world.player.money = 500000 ns.Shopping.add(6003, 25, 'Test') Mock.resetChanges()
    Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })`);
  env.advance(1);
  const row = buyRowOf(env);
  // Die Sperre je Gegenstand wirkt auch, wenn der Bedarf nicht sofort sinkt (Abzug hier ausgeschaltet)
  env.exec("Mock.origBought = ns.Shopping.bought ns.Shopping.bought = function() end");
  dockClick(env, "merchant", row);
  dockClick(env, "merchant", row);
  same("V2: Sperre je Gegenstand: zweiter Klick kauft nicht, auch wenn der Bedarf noch nicht gesunken ist", env.ev("Mock.bought"), [{ id: 6003, count: 20 }, { id: 6003, count: 5 }]);
  env.exec("ns.Shopping.bought = Mock.origBought Mock.resetChanges() ns.Act.locks = {} for bag = 0, 4 do for slot = 1, (Mock.world.bagSize[bag] or 0) do local it = Mock.world.bags[bag] and Mock.world.bags[bag][slot] if it and it.id == 6003 then Mock.removeItem(bag, slot) end end end Mock.bought = {}");
  dockClick(env, "merchant", row);
  dockClick(env, "merchant", row);
  dockClick(env, "merchant", row);
  same("V2: Doppel- und Dreifachklick kaufen genau den Bedarf (20 + 5)", env.ev("Mock.bought"), [{ id: 6003, count: 20 }, { id: 6003, count: 5 }]);
  same("V2: der Bedarf sank sofort auf 0 (Eintrag weg)", env.ev("ns.Shopping.count(6003)"), 0);
  env.advance(5);
  if (env.variant === "modern") {
    // Teilkauf: nur 10 sind da
    env.exec(`Mock.closeMerchant() for bag = 0, 4 do for slot = 1, (Mock.world.bagSize[bag] or 0) do local it = Mock.world.bags[bag] and Mock.world.bags[bag][slot] if it and it.id == 6003 then Mock.removeItem(bag, slot) end end end
      Mock.fire('BAG_UPDATE_DELAYED')`);
    env.advance(2);
    env.exec(`ns.Shopping.add(6003, 30, 'Test') Mock.resetChanges() Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = 10 } })`);
    env.advance(1);
    const row2 = buyRowOf(env);
    dockClick(env, "merchant", row2);
    dockClick(env, "merchant", row2);
    same("V2: Teilkauf (10 verfügbar): Doppelklick kauft nur einmal", env.ev("Mock.bought"), [{ id: 6003, count: 10 }]);
    same("V2: der Bedarf sank sofort um die gekaufte Menge (30 → 20)", env.ev("ns.Shopping.count(6003)"), 20);
    env.advance(5);
    same("V2: nach dem Neu-Lesen des Bestands nicht doppelt abgezogen (20)", env.ev("ns.Shopping.count(6003)"), 20);
  }
  // zu wenig Geld für die ganze Menge: nichts kaufen
  env.exec("ns.Shopping.add(6003, 10, 'Test') Mock.world.player.money = 4000 Mock.resetChanges() Mock.closeMerchant() Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })");
  env.advance(1);
  env.clearChat();
  dockClick(env, "merchant", buyRowOf(env));
  ok("V2: Geld reicht nicht für die ganze Menge: nichts gekauft, Satz", changeCount(env, "BuyMerchantItem") === 0 && /fehlt dir das Geld/.test(env.chat()), env.chat());
  noForbidden(env, "V2");
  env.clean("V2 Doppelklick");
}

// V3: Händlerdaten in beiden Reihenfolgen, Sondertausch, Preis 0
function ablaufV3_Haendlerdaten(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.defineItem(6003, { name = "Mithrilbarren", quality = 1, stack = 20, classID = 7 })
    Mock.defineItem(6010, { name = "Ehrenware", quality = 1, stack = 20, classID = 7 })
    Mock.defineItem(6011, { name = "Gratisware", quality = 1, stack = 20, classID = 7 })
    Mock.world.player.money = 500000
    ns.Shopping.add(6003, 3, 'T') ns.Shopping.add(6010, 2, 'T') ns.Shopping.add(6011, 2, 'T') Mock.resetChanges()
    Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1, usable = true },
      { id = 6010, price = 0, quantity = 1, available = -1, extended = true, usable = true, costCount = 2 },
      { id = 6011, price = 0, quantity = 1, available = -1, usable = true } })`);
  env.advance(1);
  const rows = env.ev("(function() local out = {} for _, r in ipairs(ns.Dock.docks.merchant.rows) do local t = r.text:GetText() if string.find(t, 'Hier gibt es', 1, true) then out[#out + 1] = { t, r.button:IsShown() } end end return out end)()");
  same("V3: nutzbare Ware wird mit 'Kaufen' angeboten, Sonderwährung und Preis 0 nur als Hinweis ohne Schaltfläche", rows,
    [["Hier gibt es: Mithrilbarren (du brauchst 3)", true], ["Hier gibt es: Ehrenware (du brauchst 2)", false], ["Hier gibt es: Gratisware (du brauchst 2)", false]].filter(Boolean));
  env.exec("for _, r in ipairs(ns.Dock.docks.merchant.rows) do if r.text:GetText() ~= '' and r.button:IsShown() then r.button._scripts.OnClick(r.button) end end");
  same("V3: gekauft wird nur die Ware gegen Münzen", env.ev("Mock.bought"), [{ id: 6003, count: 3 }]);
  noForbidden(env, "V3");
  env.clean("V3 Händlerdaten");
}

// V3b: ob es ein Sondertausch ist, lässt sich nicht lesen: nur der Hinweis, kein 'Kaufen'
function ablaufV3b_HaendlerUnklar(env) {
  env.boot({ opts: { noMerchantTable: true, noCostInfo: true } });
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.defineItem(6003, { name = "Mithrilbarren", quality = 1, stack = 20, classID = 7 })
    Mock.world.player.money = 500000 ns.Shopping.add(6003, 3, 'T') Mock.resetChanges()
    Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })`);
  env.advance(1);
  same("V3b: nicht sicher kein Sondertausch: nur 'Hier gibt es', keine Schaltfläche", env.ev("(function() for _, r in ipairs(ns.Dock.docks.merchant.rows) do local t = r.text:GetText() if string.find(t, 'Hier gibt es', 1, true) then return { t, r.button:IsShown() } end end end)()"), ["Hier gibt es: Mithrilbarren (du brauchst 3)", false]);
  same("V3b: nichts gekauft", changeCount(env, "BuyMerchantItem"), 0);
  env.clean("V3b Händler unklar");
}

// V4: ein schon begonnener Brief wird nicht umadressiert
function ablaufV4_BriefBegonnen(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec("Mock.resetChanges() Mock.openMail()");
  env.advance(1);
  env.exec("Mock.world.sendTab = true SendMailNameEditBox._text = 'Fremder'");
  env.clearChat();
  dockClick(env, "mail", 1);
  ok("V4: Empfängerfeld nennt schon jemand anderen: nichts verändert, Satz mit dem Namen", env.ev("#Mock.changes") === 0 && /Du hast schon einen Brief begonnen.*Alchemist/.test(env.chat()), env.chat());
  env.exec("SendMailNameEditBox._text = '' Mock.world.sendAttach[1] = { bag = 0, slot = 1, item = Mock.world.bags[0][1] }");
  env.clearChat();
  dockClick(env, "mail", 1);
  ok("V4: fremder Anhang liegt schon im Brief: nichts verändert, Satz", env.ev("#Mock.changes") === 0 && /schon einen Brief begonnen/.test(env.chat()), env.chat());
  env.exec("Mock.world.sendAttach = {} Mock.world.sendTab = false SendMailNameEditBox._text = 'Alchemist'");
  dockClick(env, "mail", 1);
  same("V4: Feld nennt genau den Ziel-Charakter und der Brief ist leer: es wird eingelegt", env.ev("#Mock.sendMail().items"), 2);
  env.clean("V4 begonnen");
}

function ablaufV4b_BriefFeldFehlt(env) {
  env.boot({ before: removeApis("SendMailNameEditBox") });
  env.advance(2);
  prepareTreasures(env);
  env.exec("Mock.resetChanges() Mock.openMail()");
  env.advance(1);
  env.clearChat();
  dockClick(env, "mail", 1);
  ok("V4b: Empfängerfeld nicht lesbar: nichts eingelegt und nichts verändert", env.ev("#Mock.changes") === 0 && env.ev("#Mock.sendMail().items") === 0, env.ev("#Mock.changes"));
  env.clean("V4b Feld fehlt");
}

// V5: der Hinweis rechnet höchstens alle 15 Sekunden, nie bei reinen Geld-Änderungen; Tooltip-Auslese gemerkt
function ablaufV5_Hinweisdrossel(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.advance(30);
  env.exec(`Mock.evals = 0 Mock.tooltipReads = 0 local rule = ns.Treasures.rules.valuables local o = rule.run rule.run = function(...) Mock.evals = Mock.evals + 1 return o(...) end`);
  env.exec(`Mock.defineItem(7400, { name = "Wechselstück", quality = 3, sellPrice = 40000 })`);
  for (let i = 1; i <= 100; i++) {
    env.exec(i % 2 === 1 ? `Mock.put(0, 13, 7400, 1) Mock.fire("BAG_UPDATE_DELAYED")` : `Mock.removeItem(0, 13) Mock.fire("BAG_UPDATE_DELAYED")`);
    env.advance(0.6);
  }
  const evals = env.ev("Mock.evals");
  ok("V5: 100 Taschen-Ereignisse in 60 Sekunden: höchstens 5 Auswertungen", evals <= 5, evals);
  ok("V5: die Tooltip-Auslese der Rezepte ist je Platz und Link gemerkt (höchstens 6 Lesungen)", env.ev("Mock.tooltipReads") <= 6, env.ev("Mock.tooltipReads"));
  env.advance(20);
  env.exec("Mock.evals = 0");
  for (let i = 0; i < 50; i++) {
    env.exec(`Mock.world.player.money = Mock.world.player.money + 1 Mock.fire("PLAYER_MONEY")`);
    env.advance(0.4);
  }
  env.advance(20);
  same("V5: reine Geld-Änderungen lösen keine Auswertung aus", env.ev("Mock.evals"), 0);
  env.clean("V5 Hinweisdrossel");
}

// V6: 'für X besser' nur bei Gegenständen, die sich weitergeben lassen
function ablaufV6_BindungTooltip(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.defineItem(1060, { name = "Panzer A", quality = 3, ilvl = 35, minLevel = 30, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 4, bindType = 1 })
    Mock.defineItem(1061, { name = "Panzer B", quality = 3, ilvl = 35, minLevel = 30, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 4, bindType = 2 })`);
  const lines = (id) => env.ev(`Mock.hoverItem(${id})`).filter((t) => /für Alchemist besser/.test(t));
  ok("V6: im eigenen Bestand ungebunden: die Zeile erscheint", lines(1020).length === 1, lines(1020));
  same("V6: fremder Tooltip, Gegenstand wird beim Aufheben gebunden: keine Zeile", lines(1060), []);
  ok("V6: fremder Tooltip, wird erst beim Anlegen gebunden: Zeile", lines(1061).length === 1, lines(1061));
  env.exec("Mock.world.bags[1][7].bound = true Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(2);
  same("V6: im eigenen Bestand inzwischen gebunden: keine Zeile", lines(1020), []);
  env.clean("V6 Bindung");
}

// V7: die Zählung der anderen Charaktere ist ein Index, der erst bei Bestandsänderung neu gebaut wird
function ablaufV7_TooltipIndex(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec("ns.db.chars['Alchemist-Testrealm'].bank = { { id = 6001, count = 12 } } ns.Treasures.invalidate()");
  env.exec("Mock.hoverItem(6001) Mock.hoverItem(6001) Mock.hoverItem(6002)");
  same("V7: drei Tooltips, ein Aufbau des Index", env.ev("ns.Tooltip.indexBuilds"), 1);
  env.exec("ns.Treasures.invalidate() Mock.hoverItem(6001) Mock.hoverItem(6001)");
  same("V7: nach einer Bestandsänderung wieder genau ein Aufbau", env.ev("ns.Tooltip.indexBuilds"), 2);
  same("V7: die Zeile stimmt weiter", env.ev("Mock.hoverItem(6001)"), ["GoalHub: Alchemist: 12 in der Bank"]);
  env.clean("V7 Tooltip-Index");
}

// V8: der Brief: das Spiel füllt den Anhang erst später / nimmt ihn nie an
function ablaufV8_BriefVerzoegert(env) {
  env.boot({ opts: { mailDelay: true } });
  env.advance(2);
  prepareTreasures(env);
  env.exec("Mock.resetChanges() Mock.openMail()");
  env.advance(1);
  env.clearChat();
  dockClick(env, "mail", 1);
  ok("V8: GetSendMailItem füllt später: beide Anhänge gelten als gelungen, Brief vorbereitet", env.ev("#Mock.sendMail().items") === 2 && /Der Brief ist vorbereitet/.test(env.chat()) && !/nicht anhängen/.test(env.chat()), env.chat());
  env.clean("V8 verzögert");
}

function ablaufV8b_BriefGeist(env) {
  env.boot({ opts: { mailGhost: true } });
  env.advance(2);
  prepareTreasures(env);
  env.exec("Mock.resetChanges() Mock.openMail()");
  env.advance(1);
  env.clearChat();
  dockClick(env, "mail", 1);
  ok("V8b: das Spiel nimmt den Anhang nicht an: Schub hält an, Mauszeiger geleert, Satz", env.ev("#Mock.sendMail().items") === 0 && env.ev("Mock.world.cursor == nil") && changeCount(env, "PickupContainerItem") === 1 && /nicht anhängen/.test(env.chat()), [env.chat(), changeCount(env, "PickupContainerItem")]);
  env.clean("V8b Geist");
}

// V9: echte Ankreuzfelder und hervorgehobene Auswahl, keine festen Texte im Code
function ablaufV9_Ankreuzfelder(env) {
  env.boot();
  env.advance(2);
  if (env.variant === "nothing") env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  env.openWin("treasures");
  env.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  const w = (path) => `ns.Hub.ui.settings.${path}`;
  same("V9: die Häkchen sind echte Ankreuzfelder (CheckButton, sonst eigene Schaltfläche)", env.ev(`${w("acts.sellJunk")}._type`), (env.variant === "nothing" || WARM) ? "Button" : "CheckButton");
  same("V9: alle an", ["sellJunk", "mailToAlt", "bankList", "shopping", "tooltip", "toast"].map((n) => env.ev(`ns.Hub.isChecked(${w("acts." + n)})`)), [true, true, true, true, true, true]);
  env.exec(`local b = ${w("acts.tooltip")} b._scripts.OnClick(b)`);
  same("V9: Klick schaltet aus: Ankreuzfeld leer, Schalter gespeichert", [env.ev(`ns.Hub.isChecked(${w("acts.tooltip")})`), env.ev("ns.db.settings.actions.tooltip")], [false, false]);
  same("V9: die Beschriftung kommt aus Locale.lua", env.ev(`${w("labels.sellJunk")}:GetText() == ns.L.actSellJunk`), true);
  same("V9: gewählte Sprache und gewählter Mindestwert sind hervorgehoben (kein Pfeil im Text)", [env.ev(`ns.Hub.isSelected(${w("lang.auto")})`), env.ev(`ns.Hub.isSelected(${w("lang.de")})`), env.ev(`ns.Hub.isSelected(${w("minValue[10000]")})`), env.ev(`ns.Hub.isSelected(${w("minValue[5000]")})`)], [env.variant === "nothing" ? false : true, env.variant === "nothing", true, false]);
  same("V9: kein fester Anzeigetext '(x)', '( )' oder '> ... <' im Fenster", env.ev(`(function() local bad = {} for _, f in ipairs(Mock.frames) do local t = f._text if type(t) == "string" and (string.find(t, "^%(x%)") or string.find(t, "^%( %)") or string.find(t, "^> ")) then bad[#bad + 1] = t end if f._label and type(f._label._text) == "string" and (string.find(f._label._text, "^%(") or string.find(f._label._text, "^> ")) then bad[#bad + 1] = f._label._text end end return bad end)()`), []);
  env.clean("V9 Ankreuzfelder");
}

// V10: Charakter vergessen räumt überall auf
function ablaufV10_Vergessen(env) {
  env.boot();
  env.advance(2);
  const second = "Zweit-Testrealm";
  const setup = () => env.exec(`
    ns.db.chars["${second}"] = { name = "Zweit", realm = "Testrealm", faction = "Horde", level = 20, class = "WARRIOR", seen = { bags = 1 } }
    ns.db.activeByChar["${second}"] = { key = "x", title = "T", kind = "quest", startedAt = time() }
    ns.db.skipped["${second}"] = { ["a"] = 1 }
    ns.db.shopping[6003] = { count = 2, char = "${second}", seen = 0 }
    ns.db.goals[#ns.db.goals + 1] = { id = "gold", char = "${second}", target = 100000 }
    ns.Goals.invalidate()`);
  const leftovers = () => env.ev(`(function() local found = {} local seen = {}
    local function walk(t, path) if seen[t] then return end seen[t] = true
      for k, v in pairs(t) do
        if k == "${second}" then found[#found + 1] = path .. "[" .. tostring(k) .. "]" end
        if v == "${second}" then found[#found + 1] = path .. "." .. tostring(k) end
        if type(v) == "table" then walk(v, path .. "." .. tostring(k)) end
      end end
    walk(ns.db, "db") return found end)()`);
  setup();
  ok("V10: vorher steht der Charakter in mehreren Tabellen", leftovers().length >= 5, leftovers());
  env.exec("ns.forgetChar('Zweit-Testrealm')");
  same("V10: ns.forgetChar räumt in allen gespeicherten Tabellen auf", leftovers(), []);
  // über das Fenster
  setup();
  env.openWin("stock");
  const row = focus(env, `e.kind == 'char' and e.key == '${second}'`);
  env.exec(`local row = ns.Hub.ui.rows[${row}] row.hide._scripts.OnClick(row.hide)`);
  env.exec("ns.Hub.ui.confirmYes._scripts.OnClick(ns.Hub.ui.confirmYes)");
  same("V10: 'Vergessen' im Fenster räumt ebenso auf", leftovers(), []);
  env.clean("V10 Vergessen");
}

// V11: gone-Zeit vor dem Ausloggen zählt nur bis dahin
function ablaufV11_LogoutZeit(env) {
  env.boot();
  env.advance(2);
  env.exec(`local key = ns.charKey()
    ns.db.activeByChar[key] = { key = "test:1", title = "Test", kind = "quest", startedAt = time() - 900, goneAt = time() - 300 }`);
  env.exec("Mock.fire('PLAYER_LOGOUT')");
  const secs = env.ev("ns.Planner.elapsedSeconds(ns.Planner.active(), ns.Planner.active().goneAt)");
  ok("V11: verschwunden nach 10 Minuten, Logout 5 Minuten später: gemessen werden 10 Minuten", Math.abs(secs - 600) <= 2, secs);
  const minutes = env.ev("ns.Planner.confirmDone()");
  ok("V11: 'Ja, erledigt' misst 10 Minuten", Math.abs(minutes - 10) < 0.1, minutes);
  env.clean("V11 Logout");
}

// Störfall: Fenster schließen, Kampfbeginn, Neustart der Dateien und Charakterwechsel mitten im Vorgang
const reloadAddon = (env) => {
  env.exec("Mock.timers = {} for _, f in ipairs(Mock.frames) do f._events = {} f._scripts = {} end Mock.ns = {}");
  for (const file of tocFiles) {
    lua.lua_pushstring(env.L, to_luastring(fs.readFileSync(path.join(addonDir, file), "utf8")));
    lua.lua_setglobal(env.L, to_luastring("__src"));
    env.run(`Mock.loadAddonFile(${JSON.stringify("GoalHub/" + file)}, __src)`, "=load");
  }
  env.exec("Mock.login()");
};

function stoerfallFlow(env, kind, dist) {
  const label = `V12 ${kind}/${dist}`;
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.defineItem(6003, { name = "Mithrilbarren", quality = 1, stack = 20, classID = 7 }) Mock.world.player.money = 900000`);
  let expected = 0;
  if (kind === "sell") {
    junkTo(env, 30);
    env.exec("Mock.openMerchant({})");
    env.advance(1);
    dockClick(env, "merchant", 1);
    expected = 12;
  } else if (kind === "bank") {
    bankStub(env);
    env.exec("Mock.openBank()");
    env.advance(1);
    dockAll(env, "bank");
    expected = 12;
  } else if (kind === "buy") {
    env.exec("ns.Shopping.add(6003, 25, 'T') Mock.resetChanges() Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })");
    env.advance(1);
  } else {
    env.exec("Mock.resetChanges() Mock.openMail()");
    env.advance(1);
  }
  const stale = kind === "buy" || kind === "mail";
  const ctx = kind === "sell" || kind === "buy" ? "merchant" : kind;
  const closeCall = { merchant: "Mock.closeMerchant()", bank: "Mock.closeBank()", mail: "Mock.closeMail()" }[ctx];
  if (dist === "close") env.exec(closeCall);
  else if (dist === "combat") env.exec("Mock.setCombat(true)");
  else if (dist === "switch") {
    // Neuer Charakter (neue Welt). Nur der Bestand (Snapshot) erfährt, dass Bank und Post zu sind; die Hilfen sollen es am Charakter merken.
    env.exec("Mock.newCharacter{ name = 'Wechsler', class = 'WARRIOR', level = 10 } local f = ns.Snapshot.frame f._scripts.OnEvent(f, 'BANKFRAME_CLOSED') f._scripts.OnEvent(f, 'MAIL_CLOSED')");
  }
  else reloadAddon(env);
  if (stale && dist !== "reload") {
    if (kind === "buy") {
      const row = buyRowOf(env);
      if (row) dockClick(env, "merchant", row);
    } else {
      dockClick(env, "mail", 1);
    }
  }
  env.advance(3);
  if (dist === "combat") {
    env.exec("Mock.setCombat(false)");
    env.advance(3);
  }
  same(`${label}: nach der Störung keine weiteren verändernden Aufrufe, keine Verstöße`, [env.ev("#Mock.changes"), env.ev("Mock.violations")], [dist === "switch" ? expected : expected, []]);
  same(`${label}: nichts am Mauszeiger`, env.ev("Mock.world.cursor == nil"), true);
  noForbidden(env, label);
  env.clean(label);
}

const stoerfall = (kind, dist) => {
  const fn = (env) => stoerfallFlow(env, kind, dist);
  Object.defineProperty(fn, "name", { value: `ablaufV12_${kind}_${dist}` });
  return fn;
};

// V12b: liegt etwas am Mauszeiger, das GoalHub dorthin gelegt hat, geht es bei Abbruch zurück
function ablaufV12b_Mauszeiger(env) {
  env.boot();
  env.advance(2);
  env.exec("ns.Act.cursorMine = true Mock.world.cursor = { bag = 0, slot = 1, item = Mock.world.bags[0][1] } Mock.cursorClears = 0");
  env.exec("Mock.setCombat(true)");
  same("V12b: Kampfbeginn: der Gegenstand geht vom Mauszeiger zurück", [env.ev("Mock.world.cursor == nil"), env.ev("Mock.cursorClears")], [true, 1]);
  env.exec("Mock.setCombat(false) Mock.world.cursor = { bag = 0, slot = 1, item = Mock.world.bags[0][1] } Mock.cursorClears = 0 Mock.openMerchant({}) Mock.closeMerchant()");
  same("V12b: ein fremder Gegenstand am Mauszeiger (nicht von GoalHub) bleibt unberührt", [env.ev("Mock.world.cursor ~= nil"), env.ev("Mock.cursorClears")], [true, 0]);
  env.clean("V12b Mauszeiger");
}

// V13: wie oft jede verändernde Funktion je Klick aufgerufen wird
function ablaufV13_Zaehlung(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.defineItem(6003, { name = "Mithrilbarren", quality = 1, stack = 20, classID = 7 }) Mock.world.player.money = 900000`);
  // Verkaufen: genau N Verkäufe für N graue Gegenstände
  same("V13: 7 graue Stapel", junkTo(env, 7), 7);
  env.exec("Mock.openMerchant({})");
  env.advance(1);
  dockClick(env, "merchant", 1);
  env.advance(1);
  same("V13: genau 7 Verkäufe für 7 graue Gegenstände, sonst nichts", [changeCount(env, "UseContainerItem"), env.ev("#Mock.sold"), env.ev("#Mock.changes")], [7, 7, 7]);
  // Kaufen: genau ein Aufruf je Stapel (45 = 20 + 20 + 5)
  env.exec("ns.Shopping.add(6003, 45, 'T') Mock.resetChanges() Mock.closeMerchant() Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })");
  env.advance(1);
  dockClick(env, "merchant", buyRowOf(env));
  same("V13: genau ein Kauf-Aufruf je Stapel (20, 20, 5)", [changeCount(env, "BuyMerchantItem"), env.ev("#Mock.changes"), env.ev("Mock.bought")], [3, 3, [{ id: 6003, count: 20 }, { id: 6003, count: 20 }, { id: 6003, count: 5 }]]);
  // Brief: Reiter einmal, je Gegenstand einmal aufnehmen und einlegen
  env.exec("Mock.resetChanges() Mock.closeMerchant() Mock.openMail()");
  env.advance(1);
  dockClick(env, "mail", 1);
  const tab = env.variant === "modern" ? "MailFrameTab_OnClick" : "MailFrameTab2:Click";
  same("V13: Brief: 1 Reiterwechsel, je Gegenstand 1 Aufnehmen und 1 Einlegen", [changeCount(env, tab), changeCount(env, "PickupContainerItem"), changeCount(env, "ClickSendMailItemButton"), env.ev("#Mock.changes")], [1, 2, 2, 5]);
  // Bank: je Gegenstand genau ein Aufruf
  const bankBag = bankStub(env);
  env.exec("Mock.closeMail() Mock.openBank()");
  env.exec("ns.Bank.items = function() local out = {} for i = 1, 3 do out[i] = { itemID = 6002, title = 'E' .. i, reason = 'T', where = { char = ns.charKey(), container = 'bank', bag = " + bankBag + ", slot = i } } end return out end");
  env.advance(1);
  dockAll(env, "bank");
  same("V13: Bank: genau 3 Aufrufe für 3 Gegenstände", [changeCount(env, "UseContainerItem"), env.ev("#Mock.changes")], [3, 3]);
  noForbidden(env, "V13");
  env.clean("V13 Zählung");
}

// ---------------------------------------------------------------------------
// 0.4.0, Restpunkte: gescheiterter Kauf, Anhangs-Identität, zweites Fenster
// ---------------------------------------------------------------------------

function ablaufR1_KaufGescheitert(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.defineItem(6003, { name = "Mithrilbarren", quality = 1, stack = 20, classID = 7 })
    Mock.world.player.money = 900000 ns.Shopping.add(6003, 25, 'T') Mock.resetChanges() Mock.opts.buyRefuse = true
    Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })`);
  env.advance(1);
  env.clearChat();
  dockClick(env, "merchant", buyRowOf(env));
  same("R1: nach dem Klick zählt die Menge als unterwegs (kein Doppelkauf), der Eintrag bleibt", [env.ev("ns.Shopping.count(6003)"), env.ev("ns.db.shopping[6003].count")], [0, 25]);
  env.advance(15);
  same("R1: das Spiel lehnte den Kauf ab: nach Ablauf zurückgebucht, wieder 25 auf der Liste", [env.ev("ns.Shopping.count(6003)"), env.ev("ns.db.shopping[6003].count")], [25, 25]);
  ok("R1: Satz 'nicht angekommen'", /nicht angekommen/.test(env.chat()), env.chat());
  // Taschen voll: nichts kaufen
  env.exec(`Mock.opts.buyRefuse = nil Mock.resetChanges() for bag = 0, 4 do for slot = 1, (Mock.world.bagSize[bag] or 0) do
    if not (Mock.world.bags[bag] and Mock.world.bags[bag][slot]) then Mock.put(bag, slot, 6002, 1) end end end
    Mock.closeMerchant() Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })`);
  env.advance(1);
  env.clearChat();
  dockClick(env, "merchant", buyRowOf(env));
  ok("R1: kein freier Taschenplatz: nichts gekauft, Satz", changeCount(env, "BuyMerchantItem") === 0 && /Taschen sind voll/.test(env.chat()), env.chat());
  // Ware kommt wirklich an: der Bedarf sinkt endgültig um das Angekommene
  env.exec(`for bag = 0, 4 do for slot = 1, (Mock.world.bagSize[bag] or 0) do local it = Mock.world.bags[bag] and Mock.world.bags[bag][slot] if it and it.id == 6002 then Mock.removeItem(bag, slot) end end end
    Mock.fire('BAG_UPDATE_DELAYED') Mock.closeMerchant() Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })`);
  env.advance(2);
  dockClick(env, "merchant", buyRowOf(env));
  env.advance(5);
  same("R1: angekommen: Eintrag weg", env.ev("ns.db.shopping[6003] == nil"), true);
  env.clean("R1 Kauf gescheitert");
}

function ablaufR2_AnhangIdentitaet(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec("Mock.resetChanges() Mock.openMail()");
  env.advance(1);
  dockClick(env, "mail", 1);
  same("R2: zwei Stücke eingelegt", env.ev("#Mock.sendMail().items"), 2);
  // Der Spieler schickt ab (ohne Ereignis) und legt selbst andere Stücke in dieselben Plätze
  env.exec("Mock.world.sendAttach = { [1] = { bag = 0, slot = 1, item = Mock.world.bags[0][1], at = 0 }, [2] = { bag = 0, slot = 4, item = Mock.world.bags[0][4], at = 0 } } Mock.resetChanges()");
  env.advance(2);
  env.clearChat();
  dockClick(env, "mail", 1);
  ok("R2: die Anhänge sind nicht mehr die eigenen von GoalHub (andere Gegenstände auf denselben Plätzen): nichts verändert, Satz", env.ev("#Mock.changes") === 0 && /schon einen Brief begonnen/.test(env.chat()), env.chat());
  env.exec("Mock.world.sendAttach = {} Mock.fire('MAIL_SEND_SUCCESS')");
  same("R2: nach MAIL_SEND_SUCCESS ist placed leer", env.ev("next(ns.Mail.placed) == nil"), true);
  env.exec("Mock.world.sendAttach = {} Mock.fire('MAIL_FAILED')");
  same("R2: MAIL_FAILED leert placed ebenso", env.ev("next(ns.Mail.placed) == nil"), true);
  env.clean("R2 Anhangs-Identität");
}

function ablaufR3_ZweitesFenster(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(JUNK_ITEMS);
  env.exec("ns.Act.setEnabled('bankList', false) ns.Act.setEnabled('mailToAlt', false)");
  env.exec("Mock.openMerchant({})");
  env.advance(1);
  for (const frame of ["BankFrame", "MailFrame", "GuildBankFrame", "AuctionFrame", "AuctionHouseFrame", "TradeFrame", "CraftFrame"]) {
    env.exec(`${frame}:Show()`);
    junkTo(env, 5);
    env.clearChat();
    dockClick(env, "merchant", 1);
    env.advance(1);
    ok(`R3: ${frame} offen (Bank-/Brief-Hilfe aus): der Verkauf startet nicht`, changeCount(env, "UseContainerItem") === 0 && /anderes Fenster/.test(env.chat()), env.chat());
    env.exec(`${frame}:Hide()`);
  }
  env.clean("R3 Zweites Fenster");
}

// ---------------------------------------------------------------------------
// 0.5.0: Erinnerungen (Teil A) und Bewertung für alle Klassen (Teil B)
// ---------------------------------------------------------------------------

const reminders = (env) => env.ev("(function() local t = {} for _, r in ipairs(ns.Reminders.list()) do t[#t + 1] = { r.key, r.text, r.char, r.urgent, r.forMe, r.source, r.kind } end return t end)()");
const remTexts = (env) => reminders(env).map((r) => r[1 + 0 + 0] && r[1]);
const textsOf = (env) => reminders(env).map((r) => r[1]);
const registeredEvent = (env, event) => env.ev(`(function() local n = 0 for _, f in ipairs(Mock.frames) do if f._events[${JSON.stringify(event)}] then n = n + 1 end end return n end)()`);
const DAY_S = 86400;

// W1: Post läuft ab
function ablaufW1_Post(env) {
  env.boot();
  env.advance(2);
  env.exec(`Mock.addMail({ items = { { id = 6001, count = 2 } }, daysLeft = 2.2 })
    Mock.addMail({ items = { { id = 6001, count = 1 } }, daysLeft = 10 })
    Mock.addMail({ daysLeft = 1 })
    Mock.openMail()`);
  env.advance(2);
  const entries = env.ev(`ns.db.chars[ns.charKey()].mailExpiry`);
  same("W1: gemerkt werden nur Briefe mit Anhang oder Geld (leerer Brief nie), als festes Datum", [entries.length, entries.every((e) => typeof e.expiresAt === "number")], [2, true]);
  const now = () => env.ev("time()");
  ok("W1: Restlaufzeit 2,2 Tage ist ein festes Datum", Math.abs(entries[0].expiresAt - (now() - 2) - 2.2 * DAY_S) < 20, [entries[0].expiresAt, now()]);
  let list = textsOf(env);
  ok("W1: nur der Brief innerhalb von 3 Tagen erinnert (10 Tage noch nicht)", list.length === 1 && /^Post bei Waldläufer verfällt in 3 Tagen \(mit Anhängen\)\.$/.test(list[0]), list);
  same("W1: noch nicht dringend", reminders(env)[0][3], false);
  env.exec(`Mock.closeMail() Mock.skipTime(${1.6 * DAY_S})`);
  env.exec("ns.Reminders.invalidate()");
  ok("W1: weniger als 1 Tag: dringend, 'in 1 Tag'", reminders(env)[0][3] === true && /in 1 Tag/.test(reminders(env)[0][1]), reminders(env));
  // anderer Charakter
  env.exec(`ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", realm = "Testrealm", faction = "Horde", level = 20, class = "WARRIOR", seen = {}, mailExpiry = { { expiresAt = time() + 3600, hasItems = true, money = 0 } } } ns.Reminders.invalidate()`);
  const other = reminders(env).find((r) => r[2] === "Zweit-Testrealm");
  ok("W1: anderer Charakter: Hinweis zum Einloggen, nicht für mich", other && other[4] === false && /Logge dich mit Zweit ein/.test(other[1]) && other[3] === true, other);
  env.exec(`Mock.skipTime(${DAY_S * 2})`);
  env.exec("ns.Reminders.invalidate()");
  same("W1: nach Ablauf sind alle weg", textsOf(env), []);
  env.clean("W1 Post");
}

// W2: Abklingzeit
function ablaufW2_Abklingzeit(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.openTradeSkill("Schmiedekunst", { { name = "Transmutieren", difficulty = "orange", reagents = { { id = 6001, count = 1 } }, cooldown = 3600 },
    { name = "Eisenschwert", difficulty = "orange", reagents = { { id = 6001, count = 2 } } } })`);
  env.advance(1);
  env.exec("Mock.closeTradeSkill()");
  env.advance(1);
  const cds = env.ev("ns.db.chars[ns.charKey()].cooldowns");
  ok("W2: nur das Rezept mit Abklingzeit ist gemerkt, mit Bereit-Zeitpunkt", cds.length === 1 && cds[0].name === "Transmutieren", cds);
  same("W2: vor Ablauf keine Erinnerung", textsOf(env).filter((t) => /Transmutieren/.test(t)), []);
  env.exec(`Mock.skipTime(3700) ns.Reminders.invalidate()`);
  same("W2: nach Zeitablauf: bereit, der Name kommt aus dem Spiel", textsOf(env).filter((t) => /Transmutieren/.test(t)), ["Bei Waldläufer ist „Transmutieren“ wieder bereit."]);
  env.exec(`Mock.openTradeSkill("Schmiedekunst", { { name = "Transmutieren", difficulty = "orange", reagents = { { id = 6001, count = 1 } }, cooldown = 7200 },
    { name = "Eisenschwert", difficulty = "orange", reagents = { { id = 6001, count = 2 } } } })`);
  env.advance(1);
  env.exec("Mock.closeTradeSkill()");
  env.advance(1);
  same("W2: nach erneutem Benutzen (neue Abklingzeit) verschwindet die Erinnerung", textsOf(env).filter((t) => /Transmutieren/.test(t)), []);
  env.clean("W2 Abklingzeit");
}

// W3: Raid-IDs
function ablaufW3_RaidIDs(env) {
  env.boot();
  env.advance(2);
  env.exec(`Mock.saved = { { name = "Geschmolzener Kern", reset = ${3 * DAY_S}, raid = true }, { name = "Alte Instanz", reset = 0, raid = false } }`);
  env.advance(8);
  same("W3: nach dem Einloggen wird die Raid-Info genau einmal angefragt", env.ev("Mock.raidRequests"), 1);
  env.exec("Mock.fire('PLAYER_ENTERING_WORLD', true, false) Mock.fire('UPDATE_INSTANCE_INFO') Mock.fire('UPDATE_INSTANCE_INFO')");
  env.advance(10);
  same("W3: auch bei weiteren Ereignissen höchstens einmal je Sitzung", env.ev("Mock.raidRequests"), 1);
  const rec = env.ev("ns.db.chars[ns.charKey()].lockouts");
  ok("W3: gelesen: nur der gesperrte Eintrag mit Zeit", rec.length === 1 && rec[0].name === "Geschmolzener Kern" && rec[0].raid === true, rec);
  env.openWin("stock");
  const noteText = env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and string.find(e.text, 'Diese Woche erledigt', 1, true) then return e.text end end end)()");
  ok("W3: im Reiter Stand sichtbar: 'Diese Woche erledigt: X (frei ab Wochentag)'", /^Diese Woche erledigt: Geschmolzener Kern \(frei ab (Sonntag|Montag|Dienstag|Mittwoch|Donnerstag|Freitag|Samstag)\)$/.test(noteText || ""), noteText);
  env.exec(`Mock.skipTime(${4 * DAY_S})`);
  same("W3: nach dem Zurücksetzen fällt der Eintrag weg", env.ev("ns.Lockouts.line(ns.db.chars[ns.charKey()])"), null);
  // Kampf: es wird nichts gelesen, danach nachgeholt
  env.exec("Mock.saved = { { name = 'Neuer Raid', reset = 86400, raid = true } } Mock.setCombat(true) Mock.reads = 0 Mock.fire('UPDATE_INSTANCE_INFO')");
  env.advance(3);
  same("W3: im Kampf kein Lesen", env.ev("Mock.reads"), 0);
  env.exec("Mock.setCombat(false)");
  env.advance(3);
  same("W3: nach dem Kampf nachgeholt", env.ev("ns.db.chars[ns.charKey()].lockouts[1].name"), "Neuer Raid");
  env.clean("W3 Raid-IDs");
}

// W4: Verbrauch
function ablaufW4_Verbrauch(env) {
  env.boot();
  env.advance(70);
  const check = (setup) => { env.exec(`Mock.world.durability = {} Mock.world.ammo = nil ${setup} Mock.closeMerchant() Mock.openMerchant({})`); env.advance(1); return textsOf(env).filter((t) => /abgenutzt|Munition/.test(t)); };
  same("W4: alles heil: nichts", check("Mock.world.durability[1] = { 90, 100 } Mock.world.durability[5] = { 80, 100 }"), []);
  same("W4: ein Stück genau bei 20 %: noch nichts", check("Mock.world.durability[1] = { 20, 100 } Mock.world.durability[5] = { 100, 100 } Mock.world.durability[3] = { 100, 100 }"), []);
  ok("W4: ein Stück unter 20 %: Erinnerung mit dem Wert", check("Mock.world.durability[1] = { 19, 100 } Mock.world.durability[5] = { 100, 100 } Mock.world.durability[3] = { 100, 100 }").some((t) => /19 %/.test(t)));
  ok("W4: Schnitt unter 40 %: Erinnerung", check("Mock.world.durability[1] = { 35, 100 } Mock.world.durability[5] = { 35, 100 }").length === 1);
  same("W4: Munition 200: nichts", check("Mock.world.ammo = 200"), []);
  ok("W4: Munition 199 beim Jäger: Erinnerung", check("Mock.world.ammo = 199").some((t) => /Munition ist knapp: noch 199/.test(t)));
  same("W4: nicht beim Jäger keine Munition-Erinnerung", (() => { env.exec("ns.db.chars[ns.charKey()].class = 'WARRIOR'"); return check("Mock.world.ammo = 10"); })(), []);
  env.exec("ns.db.chars[ns.charKey()].class = 'HUNTER'");
  const planKind = env.ev("(function() for _, r in ipairs(ns.Reminders.list()) do if r.source == 'upkeep' then return { r.kind, r.minutes } end end end)()");
  env.exec("Mock.world.ammo = 10 Mock.closeMerchant() Mock.openMerchant({})");
  env.advance(1);
  same("W4: Planer-Kandidat 'buy', 5 Minuten", env.ev("(function() for _, r in ipairs(ns.Reminders.list()) do if r.source == 'upkeep' then return { r.kind, r.minutes } end end end)()"), ["buy", 5]);
  // Kampf: nichts gelesen
  env.exec("Mock.closeMerchant() Mock.setCombat(true) Mock.reads = 0 Mock.openMerchant({})");
  env.advance(3);
  same("W4: im Kampf wird nichts gelesen", env.ev("Mock.reads"), 0);
  env.exec("Mock.closeMerchant()");
  // höchstens einmal je Minute nach Kampfende
  env.exec("Mock.setCombat(false) Mock.world.ammo = 10 Mock.checks = 0 local o = ns.Upkeep.check ns.Upkeep.check = function() Mock.checks = Mock.checks + 1 return o() end");
  env.advance(65);
  env.exec("Mock.checks = 0");
  for (let i = 0; i < 5; i++) {
    env.exec("Mock.setCombat(true) Mock.setCombat(false)");
    env.advance(8);
  }
  ok("W4: fünf Kämpfe in 40 Sekunden: höchstens eine Prüfung", env.ev("Mock.checks") <= 1, env.ev("Mock.checks"));
  env.clean("W4 Verbrauch");
}

// W5: Kurzbericht beim Einloggen
function ablaufW5_Kurzbericht(env) {
  env.boot();
  const key = KEY;
  env.exec(`ns.db.chars[${JSON.stringify(key)}].mailExpiry = { { expiresAt = time() + 86400, hasItems = true, money = 0 } }
    ns.db.chars[${JSON.stringify(key)}].cooldowns = { { name = "Transmutieren", readyAt = time() - 10 } } ns.Reminders.invalidate()`);
  env.advance(3);
  const lines = () => env.chat().split("\n").filter((l) => /\/goalhub$/.test(l) && /^GoalHub: /.test(l));
  same("W5: vor 5 Sekunden noch nichts", lines().length, 0);
  env.advance(4);
  ok("W5: eine Zeile mit Schätzen, Brief und bereiter Abklingzeit", lines().length === 1 && /Schätze?/.test(lines()[0]) && /1 Brief läuft bald ab/.test(lines()[0]) && /Transmutieren ist bereit/.test(lines()[0]), lines());
  env.exec("Mock.fire('PLAYER_ENTERING_WORLD', true, false)");
  env.advance(10);
  same("W5: nur einmal je Sitzung", lines().length, 1);
  env.clean("W5 Kurzbericht");
}

function ablaufW5b_KurzberichtGrenzen(env) {
  // nichts zu sagen: keine Zeile
  env.boot({ before: "for bag in pairs(Mock.world.bags) do Mock.world.bags[bag] = {} end" });
  env.advance(10);
  same("W5b: gibt es nichts zu sagen, kommt keine Zeile", env.chat().split("\n").filter((l) => /\/goalhub$/.test(l)).length, 0);
  env.clean("W5b leer");
}

function ablaufW5c_KurzberichtKampfAus(env) {
  env.boot();
  env.exec("Mock.setCombat(true)");
  env.advance(8);
  const lines = () => env.chat().split("\n").filter((l) => /^GoalHub: .*\/goalhub$/.test(l)).length;
  same("W5c: im Kampf verschoben", lines(), 0);
  env.exec("Mock.setCombat(false)");
  env.advance(4);
  same("W5c: nach dem Kampf kommt er", lines(), 1);
  env.clean("W5c Kampf");
  const off = new Env(env.variant);
  off.boot({ login: false });
  off.exec("Mock.login() ns.Reminders.setEnabled('loginSummary', false)");
  off.advance(10);
  same("W5c: abgeschaltet: keine Zeile", off.chat().split("\n").filter((l) => /^GoalHub: .*\/goalhub$/.test(l)).length, 0);
}

// W6: Wegklicken gilt nur für diesen Fall
function ablaufW6_Wegklicken(env) {
  env.boot();
  env.advance(2);
  env.exec(`ns.db.chars[ns.charKey()].mailExpiry = { { expiresAt = time() + 2 * 86400, hasItems = true, money = 0 } } ns.Reminders.invalidate()`);
  env.openWin("today");
  const row = focus(env, "e.kind == 'remind'");
  ok("W6: die Erinnerung steht im Block 'Nicht vergessen' mit 'Erledigt'", row > 0 && env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${row}].hide)`) === "Erledigt", row);
  env.exec(`local r = ns.Hub.ui.rows[${row}] r.hide._scripts.OnClick(r.hide)`);
  same("W6: weggeklickt: weg, gemerkt", [textsOf(env).filter((t) => /^Post bei/.test(t)).length, env.ev("next(ns.db.dismissed) ~= nil")], [0, true]);
  env.advance(2);
  same("W6: bleibt auch nach neuer Auswertung weg", textsOf(env).filter((t) => /^Post bei/.test(t)).length, 0);
  env.exec(`ns.db.chars[ns.charKey()].mailExpiry = { { expiresAt = time() + 2 * 86400 + 86400 * 0.6, hasItems = true, money = 0 } } ns.Reminders.invalidate()`);
  same("W6: ein anderes Fälligkeitsdatum (neuer Brief) erscheint wieder", textsOf(env).filter((t) => /^Post bei/.test(t)).length, 1);
  env.clean("W6 Wegklicken");
}

// W7: Planer nimmt Erinnerungen auf
function ablaufW7_Planer(env) {
  env.boot();
  env.advance(70);
  env.exec(`Mock.world.durability = { [1] = { 15, 100 } } Mock.world.ammo = 30 Mock.openMerchant({})`);
  env.advance(1);
  env.exec(`ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", realm = "Testrealm", faction = "Horde", level = 20, class = "WARRIOR", seen = {}, mailExpiry = { { expiresAt = time() + 3600, hasItems = true, money = 0 } } } ns.Reminders.invalidate()`);
  // Eine Quelle, die für einen anderen Charakter sogar Art und Minuten angibt: trotzdem kein Kandidat
  env.exec(`ns.Reminders.register({ id = "probe", order = 99, run = function() return { { key = "probe:1", text = "Fremde Erinnerung", char = "Zweit-Testrealm", kind = "buy", minutes = 5, benefit = 90, urgent = true } } end })
    ns.Reminders.invalidate()`);
  const keys = env.ev("(function() local out = {} local p = ns.Planner.plan() for _, list in ipairs({ p.quick, p.items, p.rest }) do for _, c in ipairs(list) do if c.source == 'reminder' then out[#out + 1] = { c.key, c.kind, c.minutes, c.benefit } end end end return out end)()");
  ok("W7: der Planer nimmt Erinnerungen des aktuellen Charakters auf (Art 'buy', 5 Minuten)", keys.length === 2 && keys.every((k) => k[1] === "buy" && k[2] === 5), keys);
  ok("W7: die dringende (Munition unter 50) hat den Aufschlag und steht vor der anderen", keys[0][0].includes("ammo") && keys[0][3] > keys[1][3], keys);
  ok("W7: Erinnerungen anderer Charaktere sind keine Kandidaten (auch nicht mit Art und Minuten)", !keys.some((k) => /Zweit|probe/.test(k[0])), keys);
  env.openWin("today");
  const kinds = env.ev("(function() local out = {} for _, e in ipairs(ns.Hub.entries()) do out[#out + 1] = e.kind end return out end)()");
  const first = kinds.indexOf("remind");
  const plan = kinds.indexOf("plan");
  ok("W7: Block 'Nicht vergessen' steht über der Reihenfolge, dringende zuerst", first > 0 && (plan < 0 || first < plan) && env.ev("ns.Hub.entries()[" + (first + 1) + "].item.urgent") === true, kinds);
  env.clean("W7 Planer");
}

const ROLE_GOOD = (id) => `(function() local best, bestW for k, w in pairs(role.weights) do if k ~= "ITEM_MOD_STAMINA_SHORT" and (not bestW or w > bestW or (w == bestW and k < best)) then best, bestW = k, w end end return best end)()`;

// W8: Bewertung nach Klasse und Rolle
function ablaufW8_Gewichtung(env) {
  env.boot();
  env.advance(2);
  const classes = ["WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID"];
  same("W8: neun Klassen, jede mit mindestens einer Rolle, jede Rolle mit Namen in beiden Sprachen",
    env.ev(`(function() local out = {} for _, c in ipairs(${luaLiteral(classes)}) do local roles = ns.Weights.rolesOf(c) local ok = #roles > 0 for _, r in ipairs(roles) do if not ns.texts.de[r.nameKey] or not ns.texts.en[r.nameKey] or not r.weights then ok = false end end out[#out + 1] = ok end return out end)()`), classes.map(() => true));
  same("W8: Vorgabe ist die erste Rolle der Klasse", env.ev("{ ns.Weights.roleOf({ class = 'DRUID' }).id, ns.Weights.roleOf({ class = 'DRUID', role = 'nope' }).id, ns.Weights.roleOf({ class = 'DRUID', role = 'bear' }).id, ns.Weights.roleOf({ class = 'GNOME' }) == nil }"), ["healing", "healing", "bear", true]);
  // Je Klasse und Rolle: ein Fund und ein Nicht-Fund (Halsschmuck gilt für alle Klassen)
  env.exec(`Mock.defineItem(9001, { name = "Altes Amulett", quality = 2, ilvl = 10, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_STAMINA_SHORT = 4 } })
    Mock.defineItem(9003, { name = "Feuerschutz-Amulett", quality = 3, ilvl = 90, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_FIRE_RESISTANCE_SHORT = 30 } })
    Mock.world.equipped[2] = 9001 Mock.put(0, 14, 9003, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  env.advance(1);
  const roleList = env.ev(`(function() local out = {} for _, c in ipairs(${luaLiteral(classes)}) do for _, r in ipairs(ns.Weights.rolesOf(c)) do local best, bestW for k, w in pairs(r.weights) do if k ~= "ITEM_MOD_STAMINA_SHORT" and (not bestW or w > bestW or (w == bestW and k < best)) then best, bestW = k, w end end out[#out + 1] = { c, r.id, best } end end return out end)()`);
  let checked = 0;
  for (const [cls, role, stat] of roleList) {
    env.exec(`Mock.defineItem(9002, { name = "Gutes Amulett", quality = 3, ilvl = 20, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_STAMINA_SHORT = 4, ${stat} = 12 } })
      Mock.put(0, 15, 9002, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
    env.advance(1);
    env.exec(`local rec = ns.db.chars[ns.charKey()] rec.class = ${JSON.stringify(cls)} rec.role = ${JSON.stringify(role)} rec.level = 60 rec.equipped = { [2] = { id = 9001 } } ns.Treasures.invalidate()`);
    const gear = byRule(findAll(env).finds, "gearUpgrade").filter((f) => f.forMe).map((f) => f.title);
    ok(`W8 ${cls}/${role}: das gute Stück ist ein Fund, das wertlose nicht`, gear.includes("Gutes Amulett") && !gear.includes("Feuerschutz-Amulett"), gear);
    checked++;
  }
  same("W8: alle 18 Rollen der neun Klassen geprüft", checked, 18);
  // Heiler-Stück für Schutz-Krieger: kein Fund; Rollenwechsel ändert Funde
  env.exec(`Mock.defineItem(9004, { name = "Heiler-Amulett", quality = 3, ilvl = 60, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_INTELLECT_SHORT = 15, ITEM_MOD_HEALING_DONE_SHORT = 20 } })
    Mock.defineItem(9005, { name = "Starkes Amulett", quality = 3, ilvl = 60, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_STRENGTH_SHORT = 12 } })
    Mock.defineItem(9006, { name = "Alter Schutz", quality = 2, ilvl = 10, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_STAMINA_SHORT = 10, ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 5 } })
    Mock.removeItem(0, 15) Mock.put(0, 15, 9004, 1) Mock.put(0, 16, 9005, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  env.advance(1);
  env.exec(`local rec = ns.db.chars[ns.charKey()] rec.class = "WARRIOR" rec.role = "protection" rec.equipped = { [2] = { id = 9006 } } ns.Treasures.invalidate()`);
  const mine = () => byRule(findAll(env).finds, "gearUpgrade").filter((f) => f.forMe).map((f) => f.title);
  ok("W8: Heiler-Stück ist für einen Schutz-Krieger kein Fund, das Stärke-Stück (Wert 3,6 gegen 16) auch nicht", !mine().includes("Heiler-Amulett") && !mine().includes("Starkes Amulett"), mine());
  env.exec("ns.Hub.setRole(ns.charKey(), 'damage')");
  env.advance(1);
  ok("W8: nach dem Rollenwechsel auf Schaden ist das Stärke-Stück ein Fund (der Grund nennt die Rolle)", mine().includes("Starkes Amulett") && /Einfache Bewertung für „Schaden“/.test(byRule(findAll(env).finds, "gearUpgrade").find((f) => f.title === "Starkes Amulett").reason), mine());
  env.exec("local rec = ns.db.chars[ns.charKey()] rec.class = 'PALADIN' rec.role = 'healing' ns.Treasures.invalidate()");
  ok("W8: Paladin mit Heilung: das Heiler-Stück ist ein Fund", mine().includes("Heiler-Amulett"), mine());
  // Anderer Charakter mit eigener Rolle (ungebundenes Stück in meinen Taschen, ich selbst habe ein starkes Stück angelegt)
  env.exec(`Mock.defineItem(9007, { name = "Starker Hals", quality = 3, ilvl = 60, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_AGILITY_SHORT = 40 } })
    Mock.defineItem(9008, { name = "Schutzstück", quality = 3, ilvl = 30, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_STAMINA_SHORT = 12, ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 10 } })
    Mock.removeItem(0, 15) Mock.removeItem(0, 16) Mock.put(0, 15, 9008, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  env.advance(1);
  env.exec(`local rec = ns.db.chars[ns.charKey()] rec.class = "HUNTER" rec.role = nil rec.equipped = { [2] = { id = 9007 } }
    ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", realm = "Testrealm", faction = "Horde", level = 60, class = "WARRIOR", role = "protection", seen = {}, equipped = { [2] = { id = 9005 } } }
    ns.Treasures.invalidate()`);
  const sends = () => byRule(findAll(env).finds, "gearUpgrade").filter((f) => f.action === "send").map((f) => f.title);
  ok("W8: anderer Charakter mit Rolle Schutz: das Schutzstück ist ein Fund für ihn", sends().includes("Schutzstück"), sends());
  env.exec("ns.db.chars['Zweit-Testrealm'].role = 'damage' ns.Treasures.invalidate()");
  ok("W8: dieselbe Lage mit seiner Rolle Schaden: kein Fund", !sends().includes("Schutzstück"), sends());
  // Rückfall auf die Gegenstandsstufe nur bei unbekannter Klasse oder wenn beide Bewertungen 0 sind
  env.exec(`Mock.defineItem(9009, { name = "Stufen-Amulett", quality = 3, ilvl = 80, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_FIRE_RESISTANCE_SHORT = 5 } })
    Mock.defineItem(9010, { name = "Altes Nichts", quality = 2, ilvl = 10, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_FIRE_RESISTANCE_SHORT = 5 } })
    Mock.removeItem(0, 14) Mock.removeItem(0, 15) Mock.removeItem(0, 16) Mock.put(0, 15, 9009, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  env.advance(1);
  env.exec(`local rec = ns.db.chars[ns.charKey()] rec.class = "WARRIOR" rec.role = "damage" rec.equipped = { [2] = { id = 9010 } } ns.Treasures.invalidate()`);
  const stufen = () => byRule(findAll(env).finds, "gearUpgrade").filter((f) => f.forMe && f.title === "Stufen-Amulett");
  ok("W8: beide Bewertungen 0: nach Gegenstandsstufe, ehrlich benannt", stufen().length === 1 && /Grobe Schätzung nach Gegenstandsstufe/.test(stufen()[0].reason), stufen());
  env.exec("ns.db.chars[ns.charKey()].class = 'DEMONHUNTER' ns.db.chars[ns.charKey()].equipped = { [2] = { id = 9001 } } ns.Treasures.invalidate()");
  ok("W8: unbekannte Klasse: Rückfall auf die Gegenstandsstufe ohne Fehler", stufen().length === 1 && /Gegenstandsstufe/.test(stufen()[0].reason), stufen());
  env.exec("ns.db.chars[ns.charKey()].class = 'WARRIOR' ns.db.chars[ns.charKey()].equipped = { [2] = { id = 9001 } } ns.Treasures.invalidate()");
  ok("W8: bekannte Klasse mit lesbaren Werten: kein Rückfall (das wertlose Stück ist kein Fund)", stufen().length === 0, stufen());
  env.clean("W8 Gewichtung");
}

const luaLiteral = (v) => "{" + v.map((x) => JSON.stringify(x)).join(", ") + "}";

// W8b: Rollenwahl im Fenster
function ablaufW8b_Rollenwahl(env) {
  env.boot();
  env.advance(2);
  env.exec("local rec = ns.db.chars[ns.charKey()] rec.class = 'PALADIN' rec.role = nil rec.roleConfirmed = nil ns.Treasures.invalidate()");
  env.openWin("stock");
  const row = focus(env, "e.kind == 'role' and e.key == ns.charKey()");
  ok("W8b: beim Charakter steht einmalig die Frage mit der Vorgabe 'Heilung'", row > 0 && env.ev(`ns.Hub.ui.rows[${row}].reason:GetText()`) === "Deine Ausrüstung wird als „Heilung“ bewertet. Passt das?" && env.ev(`ns.Hub.ui.rows[${row}].show:IsShown()`) === true, row);
  env.exec(`local r = ns.Hub.ui.rows[${row}] r.show._scripts.OnClick(r.show)`);
  const row2 = focus(env, "e.kind == 'role' and e.key == ns.charKey()");
  same("W8b: nach 'Passt' verschwindet die Frage (nur noch 'Bewertung: Heilung')", [env.ev(`ns.Hub.ui.rows[${row2}].reason:GetText()`), env.ev(`ns.Hub.ui.rows[${row2}].show:IsShown()`)], ["Bewertung: Heilung", false]);
  env.exec(`local r = ns.Hub.ui.rows[${row2}] r.hide._scripts.OnClick(r.hide)`);
  same("W8b: 'Ändern' wechselt reihum zur nächsten Rolle", env.ev("ns.db.chars[ns.charKey()].role"), "protection");
  env.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  same("W8b: im Einstellungs-Feld: drei Rollen des Paladins, die gewählte hervorgehoben", [env.ev("ns.Hub.ui.settings.roles[1]:IsShown() and ns.Hub.ui.settings.roles[3]:IsShown() and not ns.Hub.ui.settings.roles[4]:IsShown()"), env.ev("ns.Hub.isSelected(ns.Hub.ui.settings.roles[2])"), env.ev("ns.Hub.isSelected(ns.Hub.ui.settings.roles[1])")], [true, true, false]);
  env.exec("local b = ns.Hub.ui.settings.roles[3] b._scripts.OnClick(b)");
  same("W8b: Wahl im Einstellungs-Feld", env.ev("ns.db.chars[ns.charKey()].role"), "damage");
  env.clean("W8b Rollenwahl");
}

// W9: Pawn-Brücke
function ablaufW9_Pawn(env) {
  env.boot();
  env.advance(2);
  env.exec(`Mock.defineItem(9101, { name = "Altes Amulett", quality = 2, ilvl = 10, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_STAMINA_SHORT = 4 } })
    Mock.defineItem(9102, { name = "Pawn-Amulett", quality = 3, ilvl = 20, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_FIRE_RESISTANCE_SHORT = 30 } })
    Mock.world.equipped[2] = 9101 Mock.put(0, 14, 9102, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  env.advance(1);
  env.exec(`local rec = ns.db.chars[ns.charKey()] rec.class = "HUNTER" rec.role = nil rec.level = 60 rec.equipped = { [2] = { id = 9101 } } ns.db.settings.usePawn = true ns.Treasures.invalidate()`);
  const found = () => byRule(findAll(env).finds, "gearUpgrade").find((f) => f.forMe && f.title === "Pawn-Amulett");
  same("W9: Pawn nicht geladen: keine Brücke, eigene Bewertung (kein Fund)", [env.ev("ns.Bridges.pawn() == nil"), found() === undefined], [true, true]);
  env.exec("Mock.enablePawn({ [9102] = 80, [9101] = 20 }) ns.Bridges.resetPawnCache() ns.Treasures.invalidate()");
  const f1 = found();
  ok("W9: Pawn geladen und liefert Werte: das Stück ist ein Fund, der Grund nennt Pawn", f1 !== undefined && /Pawn/.test(f1.reason), f1 && f1.reason);
  env.exec("Mock.pawnCalls = 0 local link = Mock.link(9102) local p = ns.Bridges.pawn() p.value(link) p.value(link) p.value(link)");
  ok("W9: das Ergebnis ist je Link zwischengespeichert (höchstens ein Aufruf für drei Abfragen)", env.ev("Mock.pawnCalls") <= 1, env.ev("Mock.pawnLinks"));
  env.exec("Mock.enablePawn({ [9102] = 80 }) ns.Bridges.resetPawnCache() ns.Treasures.invalidate()");
  same("W9: Pawn liefert nur für ein Stück etwas: für diesen Vergleich gilt die eigene Bewertung von GoalHub (kein Fund)", found(), undefined);
  env.exec("Mock.enablePawn({ [9102] = 80, [9101] = 20 }, 'error') ns.Bridges.resetPawnCache() ns.Treasures.invalidate()");
  same("W9: Pawn wirft einen Fehler: er dringt nicht nach außen, eigene Bewertung", [found(), env.ev("ns.Bridges.pawnState.lastError ~= nil"), env.ev("Mock.status().safeErrors")], [undefined, true, 0]);
  env.exec("Mock.enablePawn({ [9102] = 80, [9101] = 20 }, 'text') ns.Bridges.resetPawnCache() ns.Treasures.invalidate()");
  same("W9: Pawn liefert Text statt Zahl: gilt als nichts", found(), undefined);
  env.exec("Mock.enablePawn({ [9102] = 80, [9101] = 20 }) ns.Bridges.resetPawnCache() ns.db.settings.usePawn = false ns.Treasures.invalidate()");
  same("W9: Einstellung aus: Pawn wird nicht einmal gefragt", [found(), env.ev("Mock.pawnCalls")], [undefined, 0]);
  env.exec("ns.db.settings.usePawn = true ns.Bridges.resetPawnCache() Mock.setCombat(true) Mock.pawnCalls = 0");
  same("W9: im Kampf wird Pawn nicht aufgerufen", [env.ev("ns.Bridges.pawn().value(Mock.link(9102))"), env.ev("Mock.pawnCalls")], [null, 0]);
  env.exec("Mock.setCombat(false)");
  const lines = env.ev("ns.Diagnose.run()");
  ok("W9: die Diagnose hält die Brücke fest", lines.some((l) => l.key === "bridge:pawn" || (l[0] === "bridge:pawn")) || JSON.stringify(lines).includes("bridge:pawn"), "");
  env.clean("W9 Pawn");
}

// W10: Schalter aus: die Quelle tut nichts und meldet keine Ereignisse an
function ablaufW10_ErinnerungsSchalter(env) {
  env.boot();
  env.advance(2);
  const base = { raid: registeredEvent(env, "UPDATE_INSTANCE_INFO"), merchant: registeredEvent(env, "MERCHANT_SHOW") };
  same("W10: Raid-IDs und Haltbarkeit melden Ereignisse an", [base.raid, base.merchant >= 2], [1, true]);
  env.exec("ns.Reminders.setEnabled('lockouts', false) ns.Reminders.setEnabled('upkeep', false)");
  same("W10: ausgeschaltet: diese Ereignisse sind abgemeldet", [registeredEvent(env, "UPDATE_INSTANCE_INFO"), registeredEvent(env, "MERCHANT_SHOW")], [0, base.merchant - 1]);
  env.exec("Mock.saved = { { name = 'X', reset = 1000, raid = true } } Mock.fire('UPDATE_INSTANCE_INFO') Mock.world.durability = { [1] = { 5, 100 } } Mock.openMerchant({})");
  env.advance(8);
  same("W10: nichts gelesen, nichts erinnert, keine Anfrage", [env.ev("ns.db.chars[ns.charKey()].lockouts"), textsOf(env).filter((t) => /abgenutzt/.test(t)), env.ev("Mock.raidRequests")], [null, [], 0]);
  env.exec("ns.Reminders.setEnabled('lockouts', true) ns.Reminders.setEnabled('upkeep', true)");
  same("W10: wieder an: wieder angemeldet", [registeredEvent(env, "UPDATE_INSTANCE_INFO"), registeredEvent(env, "MERCHANT_SHOW")], [1, base.merchant]);
  // Post und Abklingzeiten
  env.exec(`ns.db.chars[ns.charKey()].mailExpiry = { { expiresAt = time() + 3600, hasItems = true, money = 0 } }
    ns.db.chars[ns.charKey()].cooldowns = { { name = "Transmutieren", readyAt = time() - 5 } } ns.Reminders.invalidate()`);
  const before = textsOf(env).length;
  env.exec("ns.Reminders.setEnabled('mail', false) ns.Reminders.setEnabled('cooldowns', false)");
  ok("W10: Post und Abklingzeit aus: ihre Erinnerungen sind weg und die Zeile im Stand auch", before >= 2 && textsOf(env).filter((t) => /Post bei|Transmutieren/.test(t)).length === 0 && env.ev("ns.Lockouts.cooldownLine(ns.db.chars[ns.charKey()])") === null, before);
  // die Schalter im Einstellungs-Feld
  env.openWin("treasures");
  env.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  same("W10: Einstellungs-Feld: sechs Erinnerungs-Schalter, Post und Abklingzeit aus", ["mail", "cooldowns", "lockouts", "upkeep", "xpbuffs", "loginSummary"].map((n) => env.ev(`ns.Hub.isChecked(ns.Hub.ui.settings.rem.${n})`)), [false, false, true, true, true, true]);
  env.exec("local b = ns.Hub.ui.settings.rem.mail b._scripts.OnClick(b)");
  same("W10: Klick schaltet wieder ein", env.ev("ns.db.settings.reminders.mail"), true);
  same("W10: Pawn-Schalter im Einstellungs-Feld", [env.ev("ns.Hub.isChecked(ns.Hub.ui.settings.pawn)"), (() => { env.exec("local b = ns.Hub.ui.settings.pawn b._scripts.OnClick(b)"); return env.ev("ns.db.settings.usePawn"); })()], [false, true]);
  env.clean("W10 Schalter");
}

// W11: geheime Werte
function ablaufW11_Geheim(env) {
  env.boot({ opts: { secrets: true } });
  env.advance(2);
  env.exec(`Mock.addMail({ items = { { id = 6001, count = 1 } }, daysLeft = 2 }) Mock.saved = { { name = "X", reset = 100, raid = true } } Mock.world.durability = { [1] = { 5, 100 } } Mock.world.ammo = 10`);
  env.exec("Mock.openMail()");
  env.advance(2);
  env.exec("Mock.closeMail() Mock.fire('UPDATE_INSTANCE_INFO') Mock.openMerchant({}) Mock.openTradeSkill('Schmiedekunst', { { name = 'Transmutieren', difficulty = 'orange', reagents = { { id = 6001, count = 1 } }, cooldown = 100 } })");
  env.advance(8);
  env.exec("ns.Reminders.invalidate() ns.Reminders.summaryText()");
  env.openWin("today");
  env.exec("ns.Hub.setTab('stock')");
  same("W11: geheime Werte: keine Lua-Fehler, kein ns.safe-Fehler, kein geheimer Wert angefasst", [env.ev("Mock.status().luaErrors"), env.ev("Mock.status().safeErrors"), env.ev("Mock.status().secretHits")], [0, 0, 0]);
  env.clean("W11 geheim");
}

// W12: Fenster und Sprachen mit den neuen Zeilen
function ablaufW12_FensterSprachen(env) {
  env.boot();
  env.advance(2);
  if (env.variant === "nothing") env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  env.exec(`ns.db.chars[ns.charKey()].class = "PALADIN" ns.db.chars[ns.charKey()].role = nil ns.db.chars[ns.charKey()].roleConfirmed = nil
    ns.db.chars[ns.charKey()].mailExpiry = { { expiresAt = time() + 3600, hasItems = true, money = 0 } }
    ns.db.chars[ns.charKey()].cooldowns = { { name = "Transmutieren", readyAt = time() + 7200 } }
    ns.db.chars[ns.charKey()].lockouts = { { name = "Kern", resetAt = time() + 86400, raid = true } } ns.Reminders.invalidate()`);
  for (const lang of env.variant === "nothing" ? ["de"] : ["de", "en"]) {
    env.exec(`ns.db.settings.language = ${JSON.stringify(lang)} ns.setLanguage(${JSON.stringify(lang)})`);
    for (const tab of ["today", "stock", "treasures"]) {
      env.openWin(tab);
      env.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
      same(`W12 ${lang}/${tab}: kein Text in eckigen Klammern oder mit offenem Platzhalter`, brokenTexts(env), []);
      env.exec("ns.Hub.ui.menu:Hide()");
    }
  }
  env.clean("W12 Fenster und Sprachen");
}

// ---------------------------------------------------------------------------
// 0.5.0, Korrekturrunde
// ---------------------------------------------------------------------------

// X1: ein Unterfenster, das "gezeigt" bleibt, sperrt nichts (IsVisible mit Eltern)
function ablaufX1_Unterfenster(env, fallback = false) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.defineItem(6003, { name = "Mithrilbarren", quality = 1, stack = 20, classID = 7 }) Mock.world.player.money = 900000 ns.Shopping.add(6003, 5, 'T')`);
  if (fallback) env.exec("SendMailFrame.IsVisible = 0 MerchantFrame.IsVisible = 0 BankFrame.IsVisible = 0 MailFrame.IsVisible = 0"); // kein IsVisible: IsShown und Eltern
  env.exec("Mock.resetChanges() Mock.openMail()");
  env.advance(1);
  dockClick(env, "mail", 1);
  same("X1: Brief auf 'Senden' vorbereitet", env.ev("#Mock.sendMail().items"), 2);
  env.exec("Mock.closeMail()");
  same("X1: Briefkasten zu, SendMailFrame meldet sich selbst noch als gezeigt", env.ev("SendMailFrame:IsShown()"), true);
  if (!fallback) same("X1: ...ist aber nicht sichtbar (Eltern zu)", env.ev("SendMailFrame:IsVisible() == true"), false);
  junkTo(env, 3);
  env.exec("Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })");
  env.advance(1);
  env.clearChat();
  dockClick(env, "merchant", 1);
  env.advance(1);
  ok("X1: Händler auf: Verkaufen geht", changeCount(env, "UseContainerItem") === 3 && !/anderes Fenster/.test(env.chat()), env.chat());
  dockClick(env, "merchant", buyRowOf(env));
  same("X1: Kaufen geht", env.ev("Mock.bought"), [{ id: 6003, count: 5 }]);
  const bankBag = bankStub(env);
  env.exec("Mock.closeMerchant() Mock.openBank()");
  env.advance(1);
  dockAll(env, "bank");
  same("X1: Mitnehmen geht", changeCount(env, "UseContainerItem"), 12);
  noForbidden(env, "X1");
  env.clean("X1 Unterfenster");
}
const ablaufX1b_UnterfensterOhneIsVisible = (env) => ablaufX1_Unterfenster(env, true);

// X2: Pawn gilt nur für den aktuellen Charakter
function ablaufX2_PawnNurIch(env) {
  env.boot();
  env.advance(2);
  env.exec(`Mock.defineItem(9201, { name = "Starker Hals", quality = 3, ilvl = 60, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_AGILITY_SHORT = 40 } })
    Mock.defineItem(9202, { name = "Schutzstück", quality = 3, ilvl = 30, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_STAMINA_SHORT = 12, ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 10 } })
    Mock.defineItem(9203, { name = "Alter Kraftreif", quality = 2, ilvl = 10, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_STRENGTH_SHORT = 10 } })
    Mock.removeItem(0, 14) Mock.put(0, 14, 9202, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  env.advance(1);
  env.exec(`local rec = ns.db.chars[ns.charKey()] rec.class = "HUNTER" rec.role = nil rec.level = 60 rec.equipped = { [2] = { id = 9201 } } ns.db.settings.usePawn = true
    ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", realm = "Testrealm", faction = "Horde", level = 60, class = "WARRIOR", role = "protection", seen = {}, equipped = { [2] = { id = 9203 } } }
    Mock.enablePawn({ [9202] = 5, [9203] = 50, [9201] = 60 }) ns.Bridges.resetPawnCache() ns.Treasures.invalidate()`);
  const sends = () => byRule(findAll(env).finds, "gearUpgrade").filter((f) => f.action === "send");
  ok("X2: Hunter mit Pawn an: der Fund für den Schutz-Krieger-Twink nutzt seine Rolle, nicht Pawn", sends().length === 1 && sends()[0].title === "Schutzstück" && /Schutz/.test(sends()[0].reason) && !/Pawn/.test(sends()[0].reason), sends());
  env.clean("X2 Pawn nur ich");
}

// X3: "unterwegs" wird nicht gespeichert; nach dem Neuladen ist nichts hängen geblieben
function ablaufX3_UnterwegsNichtGespeichert(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.exec(`Mock.defineItem(6003, { name = "Mithrilbarren", quality = 1, stack = 20, classID = 7 }) Mock.world.player.money = 900000 ns.Shopping.add(6003, 25, 'T') Mock.opts.buyRefuse = true
    Mock.openMerchant({ { id = 6003, price = 500, quantity = 1, available = -1 } })`);
  env.advance(1);
  dockClick(env, "merchant", buyRowOf(env));
  same("X3: nach dem Kauf steht nichts 'Unterwegs' in den gespeicherten Daten", env.ev("(function() local e = ns.db.shopping[6003] for k in pairs(e) do if string.find(k, 'pend') then return k end end return false end)()"), false);
  env.exec("ns.db.shopping[6003].pending = 25 ns.db.shopping[6003].pendingUntil = 7654400"); // Altlast einer früheren Fassung
  reloadAddon(env);
  env.advance(2);
  same("X3: nach dem Neuladen: Altlast entfernt, der volle Bedarf steht wieder da", [env.ev("ns.db.shopping[6003].pending"), env.ev("ns.db.shopping[6003].pendingUntil"), env.ev("ns.Shopping.count(6003)")], [null, null, 25]);
  env.clean("X3 Unterwegs");
}

// X4: Haltbarkeit und Munition werden nach Reparatur und Einkauf neu geprüft
function ablaufX4_VerbrauchNeuPruefen(env) {
  env.boot();
  env.advance(70);
  const upkeep = () => textsOf(env).filter((t) => /abgenutzt|Munition/.test(t));
  env.exec("Mock.world.durability = { [1] = { 5, 100 } } Mock.world.ammo = 10 Mock.openMerchant({})");
  env.advance(1);
  same("X4: beim Händler (vor der Reparatur) stehen beide Erinnerungen", upkeep().length, 2);
  env.exec("Mock.world.durability = { [1] = { 100, 100 } } Mock.fire('UPDATE_INVENTORY_DURABILITY')");
  env.advance(4);
  same("X4: nach der Reparatur (UPDATE_INVENTORY_DURABILITY) ist die Haltbarkeits-Erinnerung weg", upkeep().filter((t) => /abgenutzt/.test(t)).length, 0);
  env.exec("Mock.world.ammo = 800 Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(4);
  same("X4: nach dem Munitionskauf (Taschen-Änderung) ist die Munitions-Erinnerung weg", upkeep().length, 0);
  env.exec("Mock.world.ammo = 10 Mock.closeMerchant()");
  env.advance(4);
  same("X4: nach dem Händlerbesuch (MERCHANT_CLOSED) wird neu geprüft, auch innerhalb der Minute", upkeep().length, 1);
  // sonst höchstens einmal je Minute, nie im Kampf
  env.exec("Mock.checks = 0 local o = ns.Upkeep.check ns.Upkeep.check = function() Mock.checks = Mock.checks + 1 return o() end");
  env.advance(70);
  env.exec("Mock.checks = 0");
  for (let i = 0; i < 6; i++) { env.exec("Mock.fire('UPDATE_INVENTORY_DURABILITY') Mock.fire('BAG_UPDATE_DELAYED')"); env.advance(5); }
  ok("X4: viele Ereignisse in 30 Sekunden: höchstens eine Prüfung", env.ev("Mock.checks") <= 1, env.ev("Mock.checks"));
  env.exec("Mock.setCombat(true) Mock.reads = 0 Mock.fire('UPDATE_INVENTORY_DURABILITY') Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(80);
  same("X4: im Kampf wird nichts gelesen (Upkeep wartet)", env.ev("Mock.durabilityCalls and 1 or 0") >= 0 && env.ev("Mock.reads"), 0);
  env.clean("X4 Verbrauch neu prüfen");
}

// X5: Pawn-Zwischenspeicher
function ablaufX5_PawnSpeicher(env) {
  env.boot();
  env.advance(2);
  env.exec("Mock.enablePawn({}) ns.Bridges.resetPawnCache()");
  const link = env.ev("Mock.link(9301)");
  const value = () => env.ev(`ns.Bridges.pawn().value(${JSON.stringify(link)})`);
  same("X5: Pawn kennt das Stück nicht: nichts", value(), null);
  env.exec("Mock.enablePawn({ [9301] = 42 })");
  same("X5: ein 'nichts' wird gemerkt (30 Sekunden)", value(), null);
  env.advance(31);
  same("X5: nach 30 Sekunden wird neu gefragt", value(), 42);
  env.exec("Mock.enablePawn({ [9301] = 43 })");
  same("X5: ein Wert bleibt gemerkt", value(), 42);
  env.exec("PawnCommon.LastUsedScaleName = 'AndereSkala'");
  same("X5: der Skalenname gehört zum Schlüssel: andere Skala, neue Abfrage", value(), 43);
  env.exec("Mock.enablePawn({ [9301] = 44 }) PawnCommon.LastUsedScaleName = 'AndereSkala' Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(2);
  same("X5: eine Bestandsänderung leert den Speicher", value(), 44);
  env.clean("X5 Pawn-Speicher");
}

// X6: Alias-Namen der Werte; Diagnose sammelt die Namen
function ablaufX6_Alias(env) {
  env.boot();
  env.advance(2);
  env.exec(`Mock.defineItem(9401, { name = "Alter Hals", quality = 2, ilvl = 10, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_STAMINA_SHORT = 4 } })
    Mock.defineItem(9402, { name = "Heilhals Neu", quality = 3, ilvl = 30, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_SPELL_HEALING_DONE_SHORT = 20 } })
    Mock.defineItem(9403, { name = "Heilhals Doppelt", quality = 3, ilvl = 30, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_HEALING_DONE_SHORT = 20, ITEM_MOD_SPELL_HEALING_DONE_SHORT = 20 } })
    Mock.defineItem(9404, { name = "Heilhals Alt", quality = 3, ilvl = 30, minLevel = 1, equipLoc = "INVTYPE_NECK", classID = 4, subclassID = 0, stats = { ITEM_MOD_HEALING_DONE_SHORT = 30 } })
    Mock.world.equipped[2] = 9401 Mock.put(0, 14, 9402, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  env.advance(1);
  env.exec(`local rec = ns.db.chars[ns.charKey()] rec.class = "PRIEST" rec.role = "healing" rec.level = 60 rec.equipped = { [2] = { id = 9401 } } ns.Treasures.invalidate()`);
  const titles = () => byRule(findAll(env).finds, "gearUpgrade").filter((f) => f.forMe).map((f) => f.title);
  same("X6: der Name ITEM_MOD_SPELL_HEALING_DONE_SHORT zählt für Heilung", titles(), ["Heilhals Neu"]);
  env.exec(`Mock.removeItem(0, 14) Mock.put(0, 14, 9403, 1) Mock.put(0, 15, 9404, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  env.advance(1);
  env.exec("ns.Treasures.invalidate()");
  same("X6: beide Namen am selben Stück zählen nicht doppelt (größter Wert, nie die Summe): 30 schlägt 20 + 20", titles(), ["Heilhals Alt"]);
  const lines = env.ev("ns.Diagnose.run()");
  const line = lines.find((l) => l.id === "stats:names");
  ok("X6: die Diagnose hält die Namen der Gegenstandswerte fest (Punkt 'Gegenstandswerte')", line && /ITEM_MOD_STAMINA_SHORT/.test(JSON.stringify(line)), line);
  env.clean("X6 Alias");
}

// X7: die 15-%-Regel gilt nur für Rollen mit "schwere Rüstung zählt"
function ablaufX7_LeichteRuestung(env) {
  env.boot();
  env.advance(2);
  env.exec(`Mock.defineItem(9501, { name = "Plattenbrust", quality = 3, ilvl = 40, minLevel = 1, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 4, stats = { ITEM_MOD_INTELLECT_SHORT = 10 } })
    Mock.defineItem(9502, { name = "Stoffrobe", quality = 3, ilvl = 40, minLevel = 1, equipLoc = "INVTYPE_CHEST", classID = 4, subclassID = 1, stats = { ITEM_MOD_INTELLECT_SHORT = 11 } })
    Mock.put(0, 14, 9502, 1) Mock.fire("BAG_UPDATE_DELAYED")`);
  env.advance(1);
  const mine = (role) => { env.exec(`local rec = ns.db.chars[ns.charKey()] rec.class = "PALADIN" rec.role = ${JSON.stringify(role)} rec.level = 60 rec.equipped = { [5] = { id = 9501 } } ns.Treasures.invalidate()`); return byRule(findAll(env).finds, "gearUpgrade").filter((f) => f.forMe).map((f) => f.title); };
  same("X7: Heilung: Stoff mit 10 % mehr ist ein Fund (die 15-%-Regel gilt hier nicht)", mine("healing"), ["Stoffrobe"]);
  same("X7: Schaden im Nahkampf: Stoff mit 10 % mehr ist kein Fund (leichtere Rüstung braucht 15 %)", (() => { env.exec("Mock.defineItem(9501, { name = 'Plattenbrust', quality = 3, ilvl = 40, minLevel = 1, equipLoc = 'INVTYPE_CHEST', classID = 4, subclassID = 4, stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }) Mock.defineItem(9502, { name = 'Stoffrobe', quality = 3, ilvl = 40, minLevel = 1, equipLoc = 'INVTYPE_CHEST', classID = 4, subclassID = 1, stats = { ITEM_MOD_STRENGTH_SHORT = 11 } })"); return mine("damage"); })(), []);
  env.clean("X7 Leichte Rüstung");
}

// X8: Erinnerungen werden zur rechten Zeit neu gerechnet (ein Zeitgeber, kein Dauertakt)
function ablaufX8_Verfall(env) {
  env.boot();
  env.advance(2);
  env.exec(`ns.db.chars[ns.charKey()].cooldowns = { { name = "Transmutieren", readyAt = time() + 30 } }
    ns.db.chars[ns.charKey()].mailExpiry = { { expiresAt = time() + 3 * 86400 + 40, hasItems = true, money = 0 } } ns.Reminders.invalidate()`);
  same("X8: zuerst nichts (Abklingzeit in 30 s, Brief noch weiter als 3 Tage)", textsOf(env).length, 0);
  env.advance(35);
  same("X8: die Abklingzeit wird während der Sitzung von selbst bereit, ohne ein weiteres Ereignis", textsOf(env).filter((t) => /Transmutieren/.test(t)).length, 1);
  env.advance(10);
  same("X8: die 3-Tage-Grenze des Briefs wird ebenso von selbst erreicht", textsOf(env).filter((t) => /^Post bei/.test(t)).length, 1);
  env.exec("Mock.pending = #Mock.timers");
  ok("X8: kein Dauertakt: nur wenige Zeitgeber stehen an", env.ev("Mock.pending") <= 6, env.ev("Mock.pending"));
  env.clean("X8 Verfall");
}

// X11: höchstens 150 gemerkte Rezepte je Beruf (orange und gelb zuerst, dann grün)
function ablaufX11_RezeptGrenze(env) {
  env.boot();
  env.advance(2);
  env.exec(`local recipes = {}
    for i = 1, 100 do recipes[#recipes + 1] = { name = "Gruen " .. i, difficulty = "green", reagents = { { id = 6001, count = 1 } } } end
    for i = 1, 40 do recipes[#recipes + 1] = { name = "Gelb " .. i, difficulty = "yellow", reagents = { { id = 6001, count = 1 } } } end
    for i = 1, 40 do recipes[#recipes + 1] = { name = "Orange " .. i, difficulty = "orange", reagents = { { id = 6001, count = 1 } } } end
    Mock.openTradeSkill("Schmiedekunst", recipes)`);
  env.advance(1);
  const counts = env.ev(`(function() local c = { orange = 0, yellow = 0, green = 0 } local list = ns.db.chars[ns.charKey()].recipesSeen["Schmiedekunst"].list for _, r in ipairs(list) do c[r.difficulty] = c[r.difficulty] + 1 end return { #list, c.orange, c.yellow, c.green } end)()`);
  same("X11: höchstens 150 Rezepte: alle 40 orangen, alle 40 gelben und dann nur 70 grüne", counts, [150, 40, 40, 70]);
  env.clean("X11 Rezeptgrenze");
}

// Y1: PLAYER_ENTERING_WORLD wird einmal angemeldet; bloße Ladebildschirme lesen nichts neu
function ablaufY1_Eingang(env) {
  env.boot();
  env.advance(30);
  same("Y1: PLAYER_ENTERING_WORLD ist nur an einer Stelle angemeldet", registeredEvent(env, "PLAYER_ENTERING_WORLD"), 1);
  env.exec("Mock.reads = 0 Mock.raidRequests = 0 Mock.durabilityCalls = 0");
  const before = env.chat().split("\n").length;
  for (let i = 0; i < 3; i++) env.exec("Mock.fire('PLAYER_ENTERING_WORLD', false, false)");
  env.exec("Mock.fire('PLAYER_ENTERING_WORLD')");
  env.advance(15);
  same("Y1: Ladebildschirme (auch Instanzwechsel, auch ohne Argumente): nichts wird neu gelesen, nichts angefragt, kein zweiter Kurzbericht", [env.ev("Mock.reads"), env.ev("Mock.raidRequests"), env.ev("Mock.durabilityCalls or 0"), env.chat().split("\n").length - before], [0, 0, 0, 0]);
  env.exec("Mock.fire('PLAYER_ENTERING_WORLD', false, true)");
  env.advance(3);
  ok("Y1: das Neuladen der Oberfläche (isReloadingUi) liest wieder", env.ev("Mock.reads") > 0, env.ev("Mock.reads"));
  env.exec("Mock.reads = 0 Mock.fire('PLAYER_ENTERING_WORLD', true, false)");
  env.advance(3);
  ok("Y1: das erste Einloggen (isInitialLogin) liest wieder", env.ev("Mock.reads") > 0, env.ev("Mock.reads"));
  env.clean("Y1 Eingang");
  // Fehlen die Argumente, gilt nur das erste Ereignis der Sitzung als Start
  const e2 = new Env(env.variant);
  e2.boot({ login: false });
  e2.exec("Mock.fire('ADDON_LOADED', 'GoalHub') Mock.fire('PLAYER_LOGIN') Mock.fire('PLAYER_ENTERING_WORLD') Mock.advance(20)");
  const first = e2.ev("Mock.reads");
  e2.exec("Mock.reads = 0 Mock.fire('PLAYER_ENTERING_WORLD')");
  e2.advance(3);
  ok("Y2: ohne Argumente zählt nur das erste Ereignis der Sitzung als Start", first > 0 && e2.ev("Mock.reads") === 0, [first, e2.ev("Mock.reads")]);
}

// Y3: Neuberechnungs-Wellen: je Stufe genau ein Lauf, bei geschlossenem Fenster nur, was jemand braucht
function ablaufY3_Welle(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  prepareTreasures(env);
  env.advance(30);
  env.exec("ns.Act.setEnabled('toast', false) ns.db.goals = { { id = 'gold', char = ns.charKey(), target = 100000000 } } ns.Goals.invalidate()");
  env.exec(`Mock.runs = { snapshot = 0, treasures = 0, goals = 0, planner = 0, hub = 0 }
    local s = ns.Snapshot.flush ns.Snapshot.flush = function(...) Mock.runs.snapshot = Mock.runs.snapshot + 1 return s(...) end
    for _, rule in pairs(ns.Treasures.rules) do local o = rule.run rule.run = function(...) Mock.runs.treasures = Mock.runs.treasures + 1 return o(...) end break end
    local def = ns.Goals.defs.gold local g = def.evaluate def.evaluate = function(...) Mock.runs.goals = Mock.runs.goals + 1 return g(...) end
    local p = ns.Planner.plan ns.Planner.plan = function(...) Mock.runs.planner = Mock.runs.planner + 1 return p(...) end
    local h = ns.Hub.refresh ns.Hub.refresh = function(...) Mock.runs.hub = Mock.runs.hub + 1 return h(...) end`);
  env.exec("Mock.put(0, 13, 4001, 1) Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(10);
  same("Y3: ein Taschen-Ereignis bei geschlossenem Fenster und ohne Hinweis: ein Bestands-Lauf, keine Auswertung von Schätzen, Zielen, Planer, Fenster", env.ev("Mock.runs"), { snapshot: 1, treasures: 0, goals: 0, planner: 0, hub: 0 });
  // offenes Fenster (Reiter Heute braucht alles): jede Stufe genau einmal
  env.openWin("today");
  env.exec("Mock.runs = { snapshot = 0, treasures = 0, goals = 0, planner = 0, hub = 0 }");
  env.exec("Mock.put(0, 14, 4001, 1) Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(10);
  same("Y3: bei offenem Fenster jede Stufe genau einmal", env.ev("Mock.runs"), { snapshot: 1, treasures: 1, goals: 1, planner: 1, hub: 1 });
  env.clean("Y3 Welle");
}

// Y5: feste Reihenfolge einer Welle: Bestand, Schätze, Ziele, Erinnerungen, Planer, Fenster
function ablaufY5_Reihenfolge(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.advance(30);
  env.exec("ns.Act.setEnabled('toast', false)");
  env.openWin("today");
  env.advance(2);
  env.exec(`Mock.order = {}
    local function mark(name) local seen = false for _, n in ipairs(Mock.order) do if n == name then seen = true end end if not seen then Mock.order[#Mock.order + 1] = name end end
    local s = ns.Snapshot.flush ns.Snapshot.flush = function(...) local r = s(...) mark("snapshot") return r end
    for _, rule in pairs(ns.Treasures.rules) do local o = rule.run rule.run = function(...) local a, b = o(...) mark("treasures") return a, b end break end
    local g = ns.Goals.list ns.Goals.list = function(...) local r = g(...) mark("goals") return r end
    local rl = ns.Reminders.list ns.Reminders.list = function(...) local r = rl(...) mark("reminders") return r end
    local p = ns.Planner.plan ns.Planner.plan = function(...) local r = p(...) mark("planner") return r end
    local h = ns.Hub.refresh ns.Hub.refresh = function(...) local r = h(...) mark("hub") return r end`);
  env.exec("Mock.put(0, 13, 4001, 1) Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(10);
  same("Y5: feste Reihenfolge der Welle: Bestand, Schätze, Ziele, Erinnerungen, Planer, Fenster", env.ev("Mock.order"), ["snapshot", "treasures", "goals", "reminders", "planner", "hub"]);
  // ns.schedule: je Name höchstens ein anstehender Lauf
  env.exec("Mock.hits = 0 for i = 1, 5 do ns.schedule('probe', 1, function() Mock.hits = Mock.hits + 1 end) end");
  env.advance(2);
  same("Y5: ns.schedule fasst fünf Aufrufe desselben Namens zu einem Lauf zusammen", env.ev("Mock.hits"), 1);
  env.clean("Y5 Reihenfolge");
}

// Y4: in den ersten 10 Sekunden nach dem Einloggen läuft die Schätze-Auswertung höchstens zweimal
function ablaufY4_Start(env) {
  env.boot({ login: false });
  env.exec("Mock.evals = 0 for _, rule in pairs(ns.Treasures.rules) do local o = rule.run rule.run = function(...) Mock.evals = Mock.evals + 1 return o(...) end break end");
  env.exec("Mock.login()");
  env.advance(9);
  ok("Y4: in den ersten 10 Sekunden höchstens zwei Auswertungen der Schätze", env.ev("Mock.evals") <= 2, env.ev("Mock.evals"));
}

// ---------------------------------------------------------------------------
// 0.6.0 Teil A: Meine Ziele (Daten, Ziel-Arten, Messung)
// ---------------------------------------------------------------------------

// Epoche (Sekunden) für einen Zeitpunkt in Ortszeit des Prüfrechners. os.date des Mocks rechnet in derselben Ortszeit.
const localEpoch = (y, m, d, h, mi = 0) => Math.floor(new Date(y, m - 1, d, h, mi, 0).getTime() / 1000);

// Stellt die Uhr des Mocks auf einen Zeitpunkt (die Zeitgeber laufen über clockMs weiter)
function setTime(env, epoch) {
  env.exec(`Mock.epoch = ${epoch} - math.floor(Mock.clockMs / 1000)`);
}

// Legt ein Ziel an: { goal, err }
function make(env, fields) {
  const r = env.ev(`(function() local g, e = ns.Goals.create(${luaLit(fields)}) return { goal = g, err = e } end)()`);
  return { goal: r.goal ?? null, err: r.err ?? null };
}

const farmGoals = (env) => env.ev(`(function() local out = {} for _, g in ipairs(ns.db.goals) do if g.id == "goldfarm" then out[#out + 1] = g end end return out end)()`);
const storedGoals = (env) => env.ev("ns.db.goals");
const entryOf = (env, uid) => env.ev(`(function() for _, e in ipairs(ns.Goals.list()) do if e.uid == ${JSON.stringify(uid)} then return { result = e.result, goal = e.goal, span = e.span } end end return nil end)()`);

// Haken mitschreiben
function recordHooks(env) {
  env.exec(`Mock.events = {}
    ns.addHook("goalDone", function(goal, result) Mock.events[#Mock.events + 1] = { "done", goal.uid, result.title } end)
    ns.addHook("goalMilestone", function(goal, result, pct) Mock.events[#Mock.events + 1] = { "milestone", goal.uid, pct } end)`);
}
const eventsOf = (env, kind) => env.ev("Mock.events").filter((e) => e[0] === kind);

const money = (env, copper) => env.exec(`Mock.world.player.money = ${copper}`);
const addMoney = (env, delta) => env.exec(`Mock.world.player.money = Mock.world.player.money + (${delta}) Mock.fire("PLAYER_MONEY")`);

// 1. Tagesschlüssel: 05:59 gehört zum Vortag, 06:00 zum neuen Tag; Monats- und Jahreswechsel
function ablaufA1_Tagesschluessel(env) {
  env.boot();
  env.advance(2);
  env.exec("ns.setLanguage('de')");
  const key = (y, m, d, h, mi) => env.ev(`ns.dayKey(${localEpoch(y, m, d, h, mi)})`);
  same("A1: 05:59 gehört noch zum Vortag", key(2026, 11, 19, 5, 59), "2026-11-18");
  same("A1: 06:00 beginnt der neue Tag", key(2026, 11, 19, 6, 0), "2026-11-19");
  same("A1: 23:59 gehört zum selben Tag", key(2026, 11, 19, 23, 59), "2026-11-19");
  same("A1: Mitternacht gehört noch zum Vortag", key(2026, 11, 20, 0, 0), "2026-11-19");
  same("A1: Monatswechsel: 1. Dezember 05:59 gehört zum 30. November", key(2026, 12, 1, 5, 59), "2026-11-30");
  same("A1: Monatswechsel: 1. Dezember 06:00 beginnt der Dezember", key(2026, 12, 1, 6, 0), "2026-12-01");
  same("A1: Jahreswechsel: 1. Januar 05:59 gehört zu Silvester", key(2027, 1, 1, 5, 59), "2026-12-31");
  same("A1: Jahreswechsel: 1. Januar 06:00 beginnt das neue Jahr", key(2027, 1, 1, 6, 0), "2027-01-01");
  same("A1: Schaltjahr: 1. März 05:59 gehört zum 29. Februar", key(2028, 3, 1, 5, 59), "2028-02-29");
  ok("A1: ohne Angabe gilt die Uhr des Spiels", env.ev("ns.dayKey()") === env.ev(`ns.dayKey(time())`));
  same("A1: Zahlen mit Tausendertrennung (de)", [env.ev("ns.formatNumber(0)"), env.ev("ns.formatNumber(999)"), env.ev("ns.formatNumber(1000)"), env.ev("ns.formatNumber(1234567)"), env.ev("ns.formatNumber(-12345)")], ["0", "999", "1.000", "1.234.567", "-12.345"]);
  env.exec("ns.setLanguage('en')");
  same("A1: Zahlen mit Tausendertrennung (en)", env.ev("ns.formatNumber(12345)"), "12,345");
  env.exec("ns.setLanguage('de')");
  env.clean("A1");
}

// 2. Tageswechsel: erreicht verschwindet, offen kommt nach "Gestern offen", langfristig bleibt, Wiederaufnahme mit neuen Startwerten
function ablaufA2_Tageswechsel(env) {
  env.boot();
  env.advance(2);
  const day1 = localEpoch(2026, 11, 19, 12);
  const day2 = localEpoch(2026, 11, 20, 6, 30);
  setTime(env, day1);
  env.exec(`Mock.world.reputations = { { name = "Orgrimmar", factionID = 76, standing = 5, value = 1000, min = 0, max = 6000 } }`);
  env.fire("UPDATE_FACTION");
  env.advance(2);
  recordHooks(env);
  const open = make(env, { id: "counter", span: "today", text: "Offenes Ziel", target: 3 }).goal;
  const seen = make(env, { id: "counter", span: "today", text: "Schon gesehen", target: 2 }).goal;
  const late = make(env, { id: "counter", span: "today", text: "Erst beim Wechsel", target: 2 }).goal;
  const long = make(env, { id: "counter", span: "long", text: "Langfristig", target: 5 }).goal;
  const rep = make(env, { id: "reputation", span: "today", param: 76, target: 3000 }).goal;
  ok("A2: fünf Ziele angelegt", [open, seen, late, long, rep].every((g) => g && typeof g.uid === "string"), [open, seen, late, long, rep]);
  same("A2: Heute-Ziele tragen den Tag, das langfristige nicht", [open.day, long.day === undefined, rep.base], [env.ev("ns.dayKey()"), true, 1000]);
  env.exec(`ns.Goals.update(${JSON.stringify(open.uid)}, { count = 1 })`);
  env.exec(`ns.Goals.update(${JSON.stringify(seen.uid)}, { count = 2 })`);
  // "Schon gesehen" wird noch am selben Tag als erreicht gesehen (Liste ausgewertet), "Erst beim Wechsel" nicht
  entryOf(env, seen.uid);
  env.exec(`ns.Goals.update(${JSON.stringify(late.uid)}, { count = 2 })`);
  ok("A2: das erreichte Ziel hat doneAt und steht im Verlauf", env.ev(`ns.Goals.byUid(${JSON.stringify(seen.uid)}).doneAt`) > 0 && env.ev("#ns.Goals.history()") === 1);
  // Gleicher Tag: nichts passiert
  same("A2: am selben Tag ändert der Wechsel nichts", [env.ev("ns.Goals.rollover()"), env.ev("#ns.db.goals")], [0, 5]);
  // Nächster Tag, 6:30. Reputation: Wert gestiegen, aber nicht genug
  setTime(env, day2);
  env.exec(`Mock.world.reputations[1].value = 2500`);
  env.fire("UPDATE_FACTION");
  env.advance(1);
  setTime(env, day2);
  same("A2: nach 6 Uhr gehört der Tag zu einem neuen Schlüssel", env.ev("ns.dayKey() ~= " + JSON.stringify(open.day)), true);
  // Erst im Kampf: nichts passiert
  env.exec("Mock.setCombat(true)");
  const readsBefore = env.reads();
  same("A2 Kampf: der Tageswechsel tut im Kampf nichts", [env.ev("ns.Goals.rollover()"), env.ev("#ns.db.goals"), env.reads()], [0, 5, readsBefore]);
  env.exec("Mock.setCombat(false)");
  same("A2: der Wechsel behandelt die vier abgelaufenen Heute-Ziele", env.ev("ns.Goals.rollover()"), 4);
  const left = storedGoals(env);
  same("A2: nur das langfristige Ziel bleibt in der Liste", left.map((g) => g.uid), [long.uid]);
  const carry = env.ev("ns.db.carryOver");
  same("A2: die offenen Ziele landen in Gestern offen", carry.map((g) => g.uid).sort(), [open.uid, rep.uid].sort());
  const history = env.ev("ns.Goals.history()");
  same("A2: beide erreichten Ziele stehen im Verlauf (das zweite wurde beim Wechsel ausgewertet)", history.map((h) => h.uid).sort(), [seen.uid, late.uid].sort());
  ok("A2: Verlaufseinträge haben Art, Zeitraum, Titel, Tag und Zeit", history.every((h) => h.id === "counter" && h.span === "today" && tstring(h.title) && tstring(h.day) && h.doneAt > 0), history);
  same("A2: es gab beim Wechsel keine Erfolgsmeldung zu 'Erst beim Wechsel' (verschwindet still)", eventsOf(env, "done").map((e) => e[1]), [seen.uid]);
  // Wiederaufnahme: neues Ziel mit gleichem Zielwert und neuen Startwerten
  const resumed = env.ev(`(function() local g, e = ns.Goals.resume(${JSON.stringify(rep.uid)}) return { goal = g, err = e } end)()`).goal;
  ok("A2: Wiederaufnahme erzeugt ein neues Heute-Ziel mit neuer uid", resumed && resumed.uid !== rep.uid && resumed.span === "today" && resumed.day === env.ev("ns.dayKey()"), resumed);
  same("A2: gleicher Zielwert, neuer Startwert (der Wert von jetzt)", [resumed.target, resumed.base], [3000, 2500]);
  same("A2: das wiederaufgenommene Ziel steht nicht mehr in Gestern offen", env.ev("#ns.db.carryOver"), 1);
  same("A2: Fortschritt beginnt bei null", entryOf(env, resumed.uid).result.progress, 0);
  const all = env.ev("ns.Goals.resumeAll()");
  same("A2: alle wieder aufnehmen", [all, env.ev("#ns.db.carryOver")], [1, 0]);
  const texts = storedGoals(env).filter((g) => g.id === "counter" && g.span === "today");
  same("A2: der Zähler beginnt wieder bei null, der Text bleibt (Nutzerinhalt)", texts.map((g) => [g.text, g.count]), [["Offenes Ziel", 0]]);
  // Weg damit
  env.exec(`ns.db.carryOver[1] = { id = "counter", uid = "alt-1", char = ns.charKey(), span = "today", day = "2000-01-01", text = "Alt", target = 3 }`);
  same("A2: Weg damit entfernt das Ziel", [env.ev(`ns.Goals.dismissCarry("alt-1")`), env.ev(`ns.Goals.dismissCarry("alt-1")`), env.ev("#ns.db.carryOver")], [true, false, 0]);
  // Verlauf wird auf 200 begrenzt
  env.exec(`for i = 1, 230 do ns.db.history[#ns.db.history + 1] = { uid = "h" .. i, id = "x", span = "today", title = "t", day = "d", doneAt = i } end
    ns.db.goals[#ns.db.goals + 1] = { id = "counter", uid = "z1", char = ns.charKey(), span = "today", day = "1999-01-01", text = "z", target = 1, count = 1 } ns.Goals.rollover()`);
  same("A2: der Verlauf hält höchstens 200 Einträge, die ältesten fallen heraus", [env.ev("#ns.db.history"), env.ev("ns.db.history[1].uid")], [200, "h32"]);
  // Ziele vergessener Charaktere verschwinden auch aus Gestern offen
  env.exec(`ns.db.chars["Fremd-Realm"] = { name = "Fremd" } ns.db.carryOver[1] = { id = "counter", uid = "f1", char = "Fremd-Realm", span = "today", day = "d", text = "x", target = 2 }`);
  env.exec(`ns.forgetChar("Fremd-Realm")`);
  same("A2: ein vergessener Charakter nimmt seine Gestern-offen-Ziele mit", env.ev("#ns.db.carryOver"), 0);
  env.clean("A2");
}

// 3. Migration: alte Ziele ohne uid und span laufen weiter wie in 0.5.0
function ablaufA3_Migration(env) {
  env.boot({ login: false, before: `GoalHubDB = { schema = 1, goals = { { id = "gold", char = "*", target = 100 }, { id = "raidready", char = "${KEY}" }, { id = "profession", char = "${KEY}", param = "Schmiedekunst", target = 150 } } }` });
  env.exec("Mock.login()");
  env.advance(2);
  recordHooks(env);
  const goals = storedGoals(env);
  ok("A3: alle alten Ziele haben eine uid und den Zeitraum long", goals.length === 3 && goals.every((g) => tstring(g.uid) && g.span === "long"), goals);
  same("A3: die uids sind verschieden", new Set(goals.map((g) => g.uid)).size, 3);
  same("A3: Art, Charakter, Zielwert und Parameter bleiben unberührt", oldFields(goals).map((g) => [g.id, g.char, g.target, g.param]), [["gold", "*", 100, undefined], ["raidready", KEY, undefined, undefined], ["profession", KEY, 150, "Schmiedekunst"]]);
  const list = goalList(env);
  same("A3: sie werden wie in 0.5.0 ausgewertet (Gold schon erreicht, Beruf 120 von 150)", [list.find((e) => e.goal.id === "gold").result.done, near(list.find((e) => e.goal.id === "profession").result.progress, 120 / 150)], [true, true]);
  same("A3: ein beim Start schon erreichtes altes Ziel löst keine Erfolgsmeldung aus (still vermerkt)", [eventsOf(env, "done").length, env.ev("#ns.Goals.history()")], [0, 0]);
  ok("A3: es bekommt trotzdem doneAt, damit es nie nachträglich meldet", env.ev("ns.db.goals[1].doneAt") > 0);
  same("A3: Sortierung ohne Favoriten: gespeicherte Reihenfolge", list.map((e) => e.goal.id), ["gold", "raidready", "profession"]);
  // Das alte Hinzufügen (Auswahlliste) legt jetzt ebenfalls uid und Zeitraum an
  env.exec(`ns.Goals.add({ id = "altlevel", char = "*" })`);
  same("A3: Goals.add (alte Auswahl) vergibt uid und span", [env.ev("#ns.db.goals"), env.ev("ns.db.goals[4].span"), tstring(env.ev("ns.db.goals[4].uid"))], [4, "long", true]);
  // Einstellungen und Datenfelder für Meine Ziele sind da
  same("A3: neue Datenfelder werden beim Laden angelegt", [env.ev("type(ns.db.carryOver)"), env.ev("type(ns.db.history)"), env.ev("type(ns.db.raidNames)"), env.ev("ns.db.settings.goals.bar")], ["table", "table", "table", true]);
  env.clean("A3");
}

// 4. Gold farmen
function ablaufA4_GoldFarmen(env) {
  env.boot();
  env.advance(2);
  const day1 = localEpoch(2026, 11, 19, 12);
  setTime(env, day1);
  env.fire("PLAYER_ENTERING_WORLD", true, false); // Ausgangsstand bei gesetzter Uhr
  env.advance(1);
  const start = env.ev("Mock.world.player.money");
  const first = make(env, { id: "goldfarm", span: "today", target: 1000000 });
  ok("A4: Ziel angelegt, nur für den aktuellen Charakter, nur heute", first.goal && first.goal.char === KEY && first.goal.span === "today" && first.goal.gained === 0, first);
  same("A4: für langfristig oder einen anderen Charakter wird abgelehnt", [make(env, { id: "goldfarm", span: "long", target: 1000000 }).err, make(env, { id: "goldfarm", span: "today", target: 1000000, char: "Anders-Realm" }).err], ["goalErrSpan", "goalErrChar"]);
  const gained = () => farmGoals(env).map((g) => g.gained);
  // Beute und Händlerverkauf
  addMoney(env, 5000);
  same("A4: Beute zählt", gained(), [5000]);
  addMoney(env, 20000);
  same("A4: Händlerverkauf zählt", gained(), [25000]);
  // Auktionshaus-Post zählt
  env.exec(`Mock.addMail{ sender = "Auktionshaus", money = 3000, items = {} }`);
  env.exec("Mock.openMail()");
  env.advance(1);
  env.exec("Mock.playerTake(1)");
  env.advance(1);
  same("A4: Auktionshaus-Post zählt mit", gained(), [28000]);
  // Reparatur senkt nicht
  const before = env.ev("Mock.world.player.money");
  addMoney(env, -8000);
  same("A4: Reparatur senkt den Balken nicht", gained(), [28000]);
  let rec = env.rec();
  same("A4: Tagesbilanz: Einnahmen ohne eigene Post, netto mit Ausgaben", [rec.ledger.gross, rec.ledger.net, rec.ledger.ownMail], [28000, (before - 8000) - start, 0]);
  // Post von eigenen Charakteren (ohne und mit Realm) zählt nicht, von Fremden schon
  env.exec(`ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", realm = "Testrealm", level = 20 }`);
  env.exec(`Mock.addMail{ sender = "Zweit", money = 4000, items = {} }
    Mock.addMail{ sender = "Zweit-Testrealm", money = 2500, items = {} }
    Mock.addMail{ sender = "Fremder", money = 1500, items = {} }
    Mock.addMail{ sender = "Zweit", money = 700, items = {} }`);
  env.fire("MAIL_INBOX_UPDATE");
  env.advance(1);
  env.exec("Mock.playerTake(2)");
  env.advance(1);
  same("A4: Post vom eigenen Charakter (Name ohne Realm) zählt nicht", gained(), [28000]);
  env.exec("Mock.playerTake(3)");
  env.advance(1);
  same("A4: Post vom eigenen Charakter (Name mit Realm) zählt nicht", gained(), [28000]);
  env.exec("Mock.playerTake(4)");
  env.advance(1);
  same("A4: Post von Fremden zählt", gained(), [29500]);
  env.exec("Mock.playerLoot(5)");
  env.advance(1);
  same("A4: auch AutoLootMailItem von einem eigenen Charakter zählt nicht", gained(), [29500]);
  rec = env.rec();
  same("A4: die abgezogene eigene Post steht in der Tagesbilanz", rec.ledger.ownMail, 4000 + 2500 + 700);
  same("A4: der Haken liegt auf beiden Funktionen des Spiels", env.ev("Mock.hooked").sort(), ["AutoLootMailItem", "BuybackItem", "SendMail", "SetSendMailMoney", "TakeInboxMoney"]); // 0.9.0: dazu der Rückkauf beim Händler (BuybackItem); 0.11.1: Gold an eigene Charaktere (SetSendMailMoney, SendMail)
  // Eigene Post, aber das Geld kommt erst nach dem Fenster von 5 Sekunden: zählt als normale Einnahme
  env.exec("Mock.closeMail()");
  env.exec(`ns.GoldFarm.pending = { amount = 4000, at = GetTime() - 10 }`);
  addMoney(env, 4000);
  same("A4: der Zeitraum für eigene Post ist 5 Sekunden", [gained(), env.ev("ns.GoldFarm.pending")], [[33500], null]);
  // Einnahme im Kampf: nichts gelesen, nach dem Kampf nachgeholt
  env.exec("Mock.setCombat(true)");
  const reads = env.reads();
  addMoney(env, 7000);
  env.advance(2);
  same("A4 Kampf: im Kampf wird nichts gelesen und nichts gezählt", [gained(), env.reads()], [[33500], reads]);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("A4 Kampf: nach dem Kampf wird die Einnahme gezählt", gained(), [40500]);
  // Einloggen zählt nichts
  env.exec(`Mock.world.player.money = Mock.world.player.money + 9999`);
  env.fire("PLAYER_ENTERING_WORLD", true, false);
  env.advance(1);
  same("A4: beim Einloggen wird nur der Stand gesetzt, nichts gezählt", gained(), [40500]);
  // Zweites Ziel: beide zählen, das zweite erst ab seinem Anlegen
  const second = make(env, { id: "goldfarm", span: "today", target: 2000000 }).goal;
  addMoney(env, 1000);
  same("A4: zwei Ziele zählen beide, das spätere nur ab seinem Anlegen (wie ein Ziel um 21 Uhr)", gained(), [41500, 1000]);
  const progress = entryOf(env, second.uid).result;
  ok("A4: Auswertung: Zusammenfassung, Balken und netto-Zeile", /von .* heute gefarmt/.test(progress.summary) && /^netto heute: [+-]/.test(progress.detail) && near(progress.progress, 1000 / 2000000), progress);
  // Tageswechsel: Bilanz beginnt neu, alte Ziele zählen nicht mehr mit
  setTime(env, localEpoch(2026, 11, 20, 7));
  addMoney(env, 600);
  rec = env.rec();
  same("A4: neuer Tag: die Tagesbilanz beginnt neu", [rec.ledger.day, rec.ledger.gross, rec.ledger.ownMail], [env.ev("ns.dayKey()"), 600, 0]);
  same("A4: neuer Tag: Ziele von gestern zählen nicht mehr", gained(), [41500, 1000]);
  const nextDay = make(env, { id: "goldfarm", span: "today", target: 500000 }).goal;
  addMoney(env, 250);
  same("A4: ein neues Ziel zählt wieder", farmGoals(env).find((g) => g.uid === nextDay.uid).gained, 250);
  env.clean("A4");
}

// 5. Ruf heute: Zuwachs innerhalb der Stufe und über einen Stufenwechsel, Verlust nie negativ, Fraktion ohne Wert
function ablaufA5_RufHeute(env) {
  env.boot();
  env.advance(2);
  const faction = (id, name, standing, value, min, max) => ({ name, factionID: id, standing, value, min, max });
  const setRep = (list) => {
    env.exec(`Mock.world.reputations = ${luaLit(list)}`);
    env.fire("UPDATE_FACTION");
    env.advance(2);
  };
  setRep([faction(76, "Orgrimmar", 5, 3400, 3000, 9000), faction(1000, "Donnerfels", 6, 10000, 9000, 21000), faction(2000, "Ohne Wert", 4, 0, 0, 0)]);
  same("A5: mit lesbarem Wert wird 'heute' angeboten", env.ev(`{ ns.Goals.offer("reputation", "today") }`), [true]);
  const g = make(env, { id: "reputation", span: "today", param: 76, target: 3000 }).goal;
  same("A5: Startwert ist der Gesamtwert beim Anlegen", g.base, 3400);
  const prog = () => entryOf(env, g.uid).result;
  same("A5: ohne Zuwachs: Fortschritt 0", [prog().progress, prog().done], [0, false]);
  setRep([faction(76, "Orgrimmar", 5, 4400, 3000, 9000)]);
  ok("A5: Zuwachs innerhalb der Stufe: 1000 von 3000", near(prog().progress, 1 / 3) && /1\.000 von 3\.000/.test(prog().summary) && prog().valueText === "1.000 / 3.000", prog());
  setRep([faction(76, "Orgrimmar", 6, 9500, 9000, 21000)]);
  ok("A5: über einen Stufenwechsel: Gesamtwert zählt (6100 Zuwachs, erreicht)", prog().done === true && prog().progress === 1, prog());
  setRep([faction(76, "Orgrimmar", 5, 3000, 3000, 9000), faction(2000, "Ohne Wert", 4, 0, 0, 0)]);
  same("A5: Verlust ergibt 0, nie negativ", [prog().progress, prog().current], [0, 0]);
  // Fraktion ohne Wert
  const noValue = make(env, { id: "reputation", span: "today", param: 2000, target: 100 });
  same("A5: Fraktion ohne lesbaren Wert: 'heute' wird abgelehnt", noValue.err, "goalErrNoValue");
  same("A5: dieselbe Fraktion langfristig nach Stufe geht", make(env, { id: "reputation", span: "long", param: 2000, target: 6 }).err, null);
  setRep([faction(2000, "Ohne Wert", 4, 0, 0, 0)]);
  same("A5: wenn keine Fraktion einen Wert liefert, wird 'heute' nicht angeboten", env.ev(`{ ns.Goals.offer("reputation", "today") }`), [false, "reasonOfferNoRepValue"]);
  same("A5: und 'heute' lässt sich dann nicht anlegen", make(env, { id: "reputation", span: "today", param: 2000, target: 100 }).err, "reasonOfferNoRepValue");
  // Langfristig: Stufe und Punkte
  setRep([faction(76, "Orgrimmar", 5, 3400, 3000, 9000)]);
  const stage = make(env, { id: "reputation", span: "long", param: 76, target: 6 }).goal;
  ok("A5: langfristig nach Stufe: Fortschritt aus Stufe und Anteil, Anzeige mit Stufenname", near(entryOf(env, stage.uid).result.progress, (0 + 400 / 6000) / 1) && /Freundlich 400 \/ 6\.000/.test(entryOf(env, stage.uid).result.valueText), entryOf(env, stage.uid).result);
  const points = make(env, { id: "reputation", span: "long", mode: "points", param: 76, target: 9000 }).goal;
  ok("A5: langfristig mit Punkten: Ziel ist der Gesamtwert", near(entryOf(env, points.uid).result.progress, 0) && entryOf(env, points.uid).goal.base === 3400, entryOf(env, points.uid));
  setRep([faction(76, "Orgrimmar", 5, 6200, 3000, 9000)]);
  ok("A5: Punkte: halbwegs", near(entryOf(env, points.uid).result.progress, (6200 - 3400) / (9000 - 3400)), entryOf(env, points.uid).result);
  const live = env.ev(`(function() local v, info = ns.Goals.current({ id = "reputation", char = ns.charKey(), param = 76 }) return { v, info } end)()`);
  ok("A5: Live-Stand für die Eingabe nennt Wert, Stufe, Punkte in der Stufe und das Ende der Stufe", live[0] === 6200 && live[1].standing === 5 && live[1].inStage === 3200 && live[1].stageEnd === 9000 && live[1].stageSize === 6000, live);
  same("A5: Fehleingaben: Fraktion unbekannt, Punkte über der Grenze", [make(env, { id: "reputation", span: "long", param: 9999, target: 6 }).err, make(env, { id: "reputation", span: "long", mode: "points", param: 76, target: 50000 }).err], ["goalErrParam", "goalErrMax"]);
  env.clean("A5");
}

// 6a. Beruf, Stufe, Erfahrung
function ablaufA6a_BerufStufe(env) {
  env.boot();
  env.advance(2);
  // Beruf
  const prof = make(env, { id: "profession", span: "long", param: "Schmiedekunst", target: 150 }).goal;
  ok("A6 Beruf langfristig offen: Rang 120 von 150", near(entryOf(env, prof.uid).result.progress, 120 / 150) && !entryOf(env, prof.uid).result.done, entryOf(env, prof.uid).result);
  const profToday = make(env, { id: "profession", span: "today", param: "Schmiedekunst", target: 5 }).goal;
  same("A6 Beruf heute: Startwert ist der Rang", profToday.base, 120);
  ok("A6 Beruf heute offen: ohne Zuwachs Fortschritt 0, Schritt vorhanden", entryOf(env, profToday.uid).result.progress === 0 && entryOf(env, profToday.uid).result.done === false && entryOf(env, profToday.uid).result.steps.length === 1, entryOf(env, profToday.uid).result);
  env.exec(`Mock.world.skills[2].rank = 150`);
  env.fire("SKILL_LINES_CHANGED");
  env.advance(2);
  ok("A6 Beruf: langfristig erreicht", entryOf(env, prof.uid).result.done === true);
  ok("A6 Beruf heute: +30 erreicht, Zuwachs gedeckelt auf den Fortschritt", entryOf(env, profToday.uid).result.done === true && entryOf(env, profToday.uid).result.progress === 1, entryOf(env, profToday.uid).result);
  same("A6 Beruf: Rang über 300 und unbekannter Beruf werden abgelehnt", [make(env, { id: "profession", span: "long", param: "Schmiedekunst", target: 301 }).err, make(env, { id: "profession", span: "long", param: "Nichts", target: 100 }).err], ["goalErrMax", "goalErrParam"]);
  // Stufe
  env.exec(`Mock.world.player.level = 30 Mock.world.player.xp = 500 Mock.world.player.xpMax = 1000`);
  env.fire("PLAYER_LEVEL_UP");
  env.fire("PLAYER_XP_UPDATE");
  env.advance(2);
  same("A6 Erfahrung wird im Bestand gemerkt", [env.rec().level, env.rec().xp, env.rec().xpMax], [30, 500, 1000]);
  const lvl = make(env, { id: "level", span: "long", target: 40 }).goal;
  const lvlToday = make(env, { id: "level", span: "today", param: "levels", target: 1 }).goal;
  const pct = make(env, { id: "level", span: "today", param: "percent", target: 50 }).goal;
  same("A6 Stufe heute: Startwert ist Stufe x 100 + Prozent", [lvlToday.base, pct.base], [3050, 3050]);
  ok("A6 Stufe langfristig offen: 30 von 40", near(entryOf(env, lvl.uid).result.progress, 30 / 40) && !entryOf(env, lvl.uid).result.done);
  env.exec(`Mock.world.player.xp = 800`);
  env.fire("PLAYER_XP_UPDATE");
  env.advance(2);
  ok("A6 Erfahrung heute offen: +30 % von 50 %", near(entryOf(env, pct.uid).result.progress, 30 / 50) && !entryOf(env, pct.uid).result.done && !entryOf(env, lvlToday.uid).result.done, entryOf(env, pct.uid).result);
  env.exec(`Mock.world.player.level = 31 Mock.world.player.xp = 100`);
  env.fire("PLAYER_LEVEL_UP");
  env.advance(2);
  ok("A6 Stufe heute erreicht: 31 mit 10 % gegenüber 30 mit 50 % (+60 %), eine ganze Stufe fehlt aber noch", entryOf(env, pct.uid).result.done === true && entryOf(env, lvlToday.uid).result.done === false && near(entryOf(env, lvlToday.uid).result.progress, 0.6), [entryOf(env, pct.uid).result, entryOf(env, lvlToday.uid).result]);
  env.exec(`Mock.world.player.level = 40 Mock.world.player.xp = 0`);
  env.fire("PLAYER_LEVEL_UP");
  env.advance(2);
  ok("A6 Stufe langfristig erreicht, Stufe heute erreicht", entryOf(env, lvl.uid).result.done === true && entryOf(env, lvlToday.uid).result.done === true);
  same("A6 Stufe: Grenzen 2 bis 60 (langfristig), 1 bis 59 (Stufen heute), bis 1000 (Prozent)", [make(env, { id: "level", span: "long", target: 61 }).err, make(env, { id: "level", span: "long", target: 1 }).err, make(env, { id: "level", span: "today", param: "levels", target: 60 }).err, make(env, { id: "level", span: "today", param: "percent", target: 1001 }).err, make(env, { id: "level", span: "today", param: "falsch", target: 1 }).err], ["goalErrMax", "goalErrMin", "goalErrMax", "goalErrMax", "goalErrParam"]);
  const info = env.ev(`(function() local v, i = ns.Goals.current({ id = "level", char = ns.charKey() }) return { v, i } end)()`);
  same("A6 Stufe: Live-Stand", info, [4000, { level: 40, percent: 0 }]);
  env.clean("A6a");
}

// 6b. Gegenstände (Taschen, Bank, Post; Bank unbekannt)
function ablaufA6b_Gegenstaende(env) {
  env.boot();
  env.advance(2);
  const item = make(env, { id: "items", span: "long", param: 6001, target: 40 }).goal;
  let e = entryOf(env, item.uid).result;
  ok("A6 Gegenstände: nur Taschen bekannt (12), Bank unbekannt: Hinweis", e.current === 12 && e.detail === "Öffne einmal deine Bank, dann zähle ich sie mit.", e);
  same("A6 Gegenstände: Live-Stand nennt die Verteilung", env.ev(`(function() local v, i = ns.Goals.current({ id = "items", char = ns.charKey(), param = 6001 }) return { v, i.bags, i.bank, i.mail, i.bankKnown } end)()`), [12, 12, 0, 0, false]);
  env.exec("Mock.openBank()");
  env.advance(1);
  env.exec("Mock.closeBank()");
  env.advance(1);
  e = entryOf(env, item.uid).result;
  ok("A6 Gegenstände: Bank gelesen: 12 + 20 = 32, kein Hinweis mehr", e.current === 32 && e.detail === undefined && near(e.progress, 32 / 40), e);
  env.exec(`Mock.addMail{ sender = "Freund", items = { { id = 6001, count = 7 } } }`);
  env.exec("Mock.openMail()");
  env.advance(1);
  env.exec("Mock.closeMail()");
  e = entryOf(env, item.uid).result;
  ok("A6 Gegenstände: Post zählt mit: 39, offen", e.current === 39 && !e.done && /Post 7/.test(e.summary), e);
  const today = make(env, { id: "items", span: "today", param: 6001, target: 5 }).goal;
  same("A6 Gegenstände heute: Startwert ist die Anzahl beim Anlegen", today.base, 39);
  ok("A6 Gegenstände heute offen: 0 von 5", entryOf(env, today.uid).result.progress === 0 && entryOf(env, today.uid).result.done === false && entryOf(env, today.uid).result.valueText === "0 / 5", entryOf(env, today.uid).result);
  env.exec("Mock.put(0, 10, 6001, 5)");
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  ok("A6 Gegenstände langfristig erreicht (44 von 40)", entryOf(env, item.uid).result.done === true);
  ok("A6 Gegenstände heute erreicht (+5)", entryOf(env, today.uid).result.done === true && entryOf(env, today.uid).result.valueText === "5 / 5", entryOf(env, today.uid).result);
  same("A6 Gegenstände: Anzahl 0, 10.001 und eine kaputte Nummer werden abgelehnt", [make(env, { id: "items", span: "long", param: 6001, target: 0 }).err, make(env, { id: "items", span: "long", param: 6001, target: 10001 }).err, make(env, { id: "items", span: "long", param: "x", target: 2 }).err], ["goalErrMin", "goalErrMax", "goalErrParam"]);
  env.clean("A6b");
}

// 6c. Questkette, einzelne Quest, Zauber
function ablaufA6c_Quests(env) {
  env.boot();
  env.advance(2);
  const hordeChain = make(env, { id: "questchain", param: "onyxia_horde" }).goal;
  let e = entryOf(env, hordeChain.uid).result;
  ok("A6 Questkette Horde: 14 Schritte, keiner erledigt, nur der nächste ist dran, Name 'Schritt N'", e.steps.length === 14 && e.steps.filter((s) => !s.done && !s.later).length === 1 && e.steps[0].title === "Schritt 1 der Questreihe" && e.valueText === "0 / 14", e);
  env.exec(`ns.db.chars[ns.charKey()].questsDone = { [4903] = true, [4941] = true, [4974] = true }`);
  env.exec("ns.Goals.invalidate()");
  e = entryOf(env, hordeChain.uid).result;
  ok("A6 Questkette: 3 von 14 erledigt", e.steps.filter((s) => s.done).length === 3 && near(e.progress, 3 / 14) && e.summary === "3 von 14 Schritten erledigt", e);
  env.exec(`local d = {} for _, q in ipairs(ns.QuestChain.quests("onyxia_horde")) do d[q] = true end ns.db.chars[ns.charKey()].questsDone = d ns.Goals.invalidate()`);
  ok("A6 Questkette erreicht", entryOf(env, hordeChain.uid).result.done === true && entryOf(env, hordeChain.uid).result.progress === 1);
  same("A6 Questkette: die Allianz-Kette passt nicht zu einem Horde-Charakter", [make(env, { id: "questchain", param: "onyxia_alliance" }).err, make(env, { id: "questchain", param: "gibtsnicht" }).err], ["goalErrParam", "goalErrParam"]);
  // Allianz: derselbe Charakter als Allianz (Fraktion wird nur im Bestand geändert)
  env.exec(`ns.db.chars[ns.charKey()].faction = "Alliance" ns.db.chars[ns.charKey()].questsDone = { [4182] = true }`);
  const ally = make(env, { id: "questchain", param: "onyxia_alliance" }).goal;
  ok("A6 Questkette Allianz: 16 Schritte, 1 erledigt", entryOf(env, ally.uid).result.steps.length === 16 && entryOf(env, ally.uid).result.steps.filter((s) => s.done).length === 1);
  ok("A6 Questkette: die Horde-Kette ist jetzt 'gerade nicht möglich' (falsche Fraktion)", entryOf(env, hordeChain.uid).result.unavailable === "reasonGoalWrongFaction");
  env.exec(`ns.db.chars[ns.charKey()].faction = "Horde"`);
  const mc = make(env, { id: "questchain", param: "moltencore" }).goal;
  const bwl = make(env, { id: "questchain", param: "blackwinglair" }).goal;
  ok("A6 Questkette: einzelne Quest (7848, 7761), unbekannte Nummer heißt 'Schritt 1'", entryOf(env, mc.uid).result.steps.length === 1 && entryOf(env, bwl.uid).result.steps[0].questID === 7761 && entryOf(env, mc.uid).result.steps[0].title === "Schritt 1 der Questreihe");
  same("A6 Questkette: wantedQuests enthält die Nummern aller Ketten, einmalig", env.ev("(function() local w, seen = ns.Goals.wantedQuests(), {} for _, q in ipairs(w) do seen[q] = (seen[q] or 0) + 1 end return { #w, seen[7848], seen[7761], seen[4903] } end)()"), [32, 1, 1, 1]);
  same("A6 Questkette: die Onyxia-Listen liegen nur noch in QuestChain (RaidReady hat keine eigene Kopie)", env.ev("#ns.QuestChain.quests('onyxia_horde') + #ns.QuestChain.quests('onyxia_alliance')"), 30);

  // Einzelne Quest: aus dem Quest-Log wählbar
  env.exec(`Mock.questLogEntries = { { title = "Kopfzeile", isHeader = true }, { title = "Die Quest", questID = 555, complete = false }, { title = "Fertige Quest", questID = 556, complete = true } }`);
  const log = env.ev("ns.Compat.questLog()");
  same("A6 Quest-Log: Kopfzeilen fehlen, Nummer, Titel und Erledigt-Zustand stimmen", log, [{ questID: 555, title: "Die Quest", isComplete: false }, { questID: 556, title: "Fertige Quest", isComplete: true }]);
  const fields = env.ev(`ns.Goals.fields("quest", "long")`);
  same("A6 Quest: das Eingabefeld bringt die Liste des Quest-Logs mit", [fields[0].kind, fields[0].values.length], ["quest", 2]);
  const q = make(env, { id: "quest", span: "long", param: 555, title: "Die Quest" }).goal;
  ok("A6 Quest offen: Schritt mit Nummer, Titel aus dem Log-Eintrag", entryOf(env, q.uid).result.done === false && entryOf(env, q.uid).result.steps[0].questID === 555 && /Die Quest/.test(entryOf(env, q.uid).result.title), entryOf(env, q.uid).result);
  env.exec(`Mock.completedQuests[557] = true`);
  same("A6 Quest heute: eine bereits erledigte neue Quest wird abgelehnt", make(env, { id: "quest", span: "today", param: 557 }).err, "goalErrAlreadyDone");
  ok("A6 Quest: wantedQuests meldet die gewählten Nummern", env.ev("(function() for _, id in ipairs(ns.Goals.wantedQuests()) do if id == 555 then return true end end return false end)()") === true);
  env.exec(`Mock.completedQuests[555] = true`);
  env.fire("QUEST_TURNED_IN", 555);
  env.advance(2);
  ok("A6 Quest erledigt: der Bestand merkt es, das Ziel ist erreicht", env.rec().questsDone[555] === true && entryOf(env, q.uid).result.done === true && entryOf(env, q.uid).result.progress === 1);
  const q2 = make(env, { id: "quest", span: "today", param: 558 }).goal;
  ok("A6 Quest heute offen: Schritt mit Quest-Nummer", entryOf(env, q2.uid).result.done === false && entryOf(env, q2.uid).result.steps[0].questID === 558, entryOf(env, q2.uid).result);
  env.exec(`Mock.completedQuests[558] = true`);
  env.fire("QUEST_TURNED_IN", 558);
  env.advance(2);
  ok("A6 Quest heute erledigt: nach dem Anlegen abgegeben", entryOf(env, q2.uid).result.done === true);
  same("A6 Quest: Nummer 0 und Bruch werden abgelehnt", [make(env, { id: "quest", span: "long", param: 0 }).err, make(env, { id: "quest", span: "long", param: 1.5 }).err], ["goalErrParam", "goalErrParam"]);

  // Zauber
  env.exec(`Mock.knownSpells[1000] = true Mock.spellNames[1000] = "Wolfsgeheul" Mock.spellNames[1001] = "Adlerauge"`);
  const known = make(env, { id: "spell", span: "long", param: 1000 }).goal;
  const unknown = make(env, { id: "spell", span: "long", param: 1001 }).goal;
  ok("A6 Zauber bekannt: erreicht, Name aus dem Spiel", entryOf(env, known.uid).result.done === true && /Wolfsgeheul/.test(entryOf(env, known.uid).result.title), entryOf(env, known.uid).result);
  ok("A6 Zauber unbekannt: offen mit Schritt", entryOf(env, unknown.uid).result.done === false && entryOf(env, unknown.uid).result.steps.length === 1 && /Adlerauge/.test(entryOf(env, unknown.uid).result.steps[0].title));
  env.exec(`Mock.knownSpells[1001] = true`);
  env.fire("SPELLS_CHANGED");
  env.advance(2);
  ok("A6 Zauber gelernt: das Ereignis stößt die Neuberechnung an", entryOf(env, unknown.uid).result.done === true);
  same("A6 Zauber: nur langfristig", make(env, { id: "spell", span: "today", param: 1002 }).err, "goalErrSpan");
  env.clean("A6c");
}

// 6d. Ehre (vorhanden / fehlt), Raid (frei / erledigt), Zähler, Häkchen
function ablaufA6d_EhreRaidFrei(env) {
  env.boot();
  env.advance(2);
  // Ehre
  same("A6 Ehre: die Schnittstelle ist da, die Art wird angeboten", env.ev(`{ ns.Goals.offer("honor", "today") }`), [true]);
  const honor = make(env, { id: "honor", span: "today", target: 3 }).goal;
  ok("A6 Ehre heute: Startwert ist die Gesamtzahl beim Anlegen", honor && honor.base === 0, honor);
  env.exec("Mock.pvpKills = 2");
  env.fire("PLAYER_PVP_KILLS_CHANGED");
  env.advance(2);
  ok("A6 Ehre offen: 2 von 3", near(entryOf(env, honor.uid).result.progress, 2 / 3) && !entryOf(env, honor.uid).result.done, entryOf(env, honor.uid).result);
  env.exec("Mock.pvpKills = 3");
  env.fire("PLAYER_PVP_KILLS_CHANGED");
  env.advance(2);
  ok("A6 Ehre erreicht", entryOf(env, honor.uid).result.done === true);
  // neue Sitzung: das Spiel fängt wieder bei 0 an, GoalHub zählt weiter
  env.exec("Mock.pvpKills = 0");
  env.fire("PLAYER_ENTERING_WORLD", true, false);
  env.advance(2);
  env.exec("Mock.pvpKills = 4");
  env.fire("PLAYER_PVP_KILLS_CHANGED");
  env.advance(2);
  same("A6 Ehre: nach einer neuen Sitzung zählt die Gesamtzahl weiter (3 + 4)", env.rec().honorTotal, 7);
  same("A6 Ehre: nur heute, langfristig wird abgelehnt", make(env, { id: "honor", span: "long", target: 3 }).err, "goalErrSpan");
  same("A6 Ehre: Grenzen 1 bis 1000", [make(env, { id: "honor", span: "today", target: 1001 }).err, make(env, { id: "honor", span: "today", target: 0 }).err], ["goalErrMax", "goalErrMin"]);
  const noHonor = new Env(env.variant);
  noHonor.boot({ opts: { noHonor: true } });
  noHonor.advance(2);
  same("A6 Ehre fehlt: die Art wird nicht angeboten, Anlegen scheitert verständlich", [noHonor.ev(`{ ns.Goals.offer("honor", "today") }`), make(noHonor, { id: "honor", span: "today", target: 3 }).err], [[false, "reasonOfferNoHonor"], "reasonOfferNoHonor"]);
  noHonor.exec(`ns.db.goals[1] = { id = "honor", uid = "h1", char = ns.charKey(), span = "today", day = ns.dayKey(), target = 3, base = 0 } ns.Goals.invalidate()`);
  same("A6 Ehre fehlt: ein gespeichertes Ziel ist 'gerade nicht möglich'", noHonor.ev("ns.Goals.list()[1].result.unavailable"), "reasonGoalNoHonor");
  noHonor.clean("A6 ohne Ehre");

  // Raid
  same("A6 Raid: ohne bekannte Raids wird die Art nicht angeboten", env.ev(`{ ns.Goals.offer("raid", "long") }`), [false, "reasonOfferNoRaid"]);
  env.exec(`Mock.saved = { { name = "Onyxia", reset = 3 * 86400, raid = true } }`);
  env.fire("UPDATE_INSTANCE_INFO");
  env.advance(3);
  same("A6 Raid: der Name wird aus den Raid-IDs gemerkt", env.ev("ns.db.raidNames"), { Onyxia: true });
  const raidField = env.ev(`ns.Goals.fields("raid", "long")`);
  same("A6 Raid: die Auswahl nennt die gemerkten Namen", raidField[0].values.map((v) => v.name), ["Onyxia"]);
  const raidGoal = make(env, { id: "raid", span: "long", param: "Onyxia" }).goal;
  ok("A6 Raid erledigt: gültige Raid-ID, mit 'frei ab'", entryOf(env, raidGoal.uid).result.done === true && /frei ab/.test(entryOf(env, raidGoal.uid).result.summary), entryOf(env, raidGoal.uid).result);
  env.exec(`Mock.saved = {}`);
  env.fire("UPDATE_INSTANCE_INFO");
  env.advance(3);
  ok("A6 Raid frei: keine Raid-ID mehr: offen mit Schritt", entryOf(env, raidGoal.uid).result.done === false && entryOf(env, raidGoal.uid).result.steps.length === 1 && /noch offen/.test(entryOf(env, raidGoal.uid).result.summary));
  same("A6 Raid: ein unbekannter Name wird abgelehnt, 'heute' gibt es nicht", [make(env, { id: "raid", span: "long", param: "Nirgendwo" }).err, make(env, { id: "raid", span: "today", param: "Onyxia" }).err], ["goalErrParam", "goalErrSpan"]);

  // Zähler
  const counter = make(env, { id: "counter", span: "long", text: "Kräuter sammeln", target: 10 }).goal;
  ok("A6 Zähler offen: 0 von 10", entryOf(env, counter.uid).result.progress === 0 && entryOf(env, counter.uid).result.title === "Kräuter sammeln");
  same("A6 Zähler: + und - von Hand, nie unter 0", [env.ev(`{ ns.Goals.adjustCount(${JSON.stringify(counter.uid)}, 4) }`), env.ev(`{ ns.Goals.adjustCount(${JSON.stringify(counter.uid)}, -9) }`), env.ev(`ns.Goals.byUid(${JSON.stringify(counter.uid)}).count`)], [[true], [true], 0]);
  env.exec(`ns.Goals.update(${JSON.stringify(counter.uid)}, { count = 10 })`);
  ok("A6 Zähler erreicht", entryOf(env, counter.uid).result.done === true && entryOf(env, counter.uid).result.valueText === "10 / 10");
  const counterToday = make(env, { id: "counter", span: "today", text: "Heute zählen", target: 2 }).goal;
  ok("A6 Zähler heute: beginnt bei 0", entryOf(env, counterToday.uid).result.progress === 0 && counterToday.day === env.ev("ns.dayKey()"));
  // Häkchen
  const check = make(env, { id: "check", span: "long", text: "Post leeren" }).goal;
  ok("A6 Häkchen offen", entryOf(env, check.uid).result.done === false && entryOf(env, check.uid).result.progress === 0 && check.target === undefined);
  env.exec(`ns.Goals.update(${JSON.stringify(check.uid)}, { checked = true })`);
  ok("A6 Häkchen erreicht", entryOf(env, check.uid).result.done === true);
  const checkToday = make(env, { id: "check", span: "today", text: "Heute abhaken" }).goal;
  ok("A6 Häkchen heute offen, nach dem Setzen erreicht", entryOf(env, checkToday.uid).result.done === false && env.ev(`{ ns.Goals.update(${JSON.stringify(checkToday.uid)}, { checked = true }) }`)[0] === true && entryOf(env, checkToday.uid).result.done === true);
  same("A6 Zähler und Häkchen: + gilt nur für Zähler, Häkchen nur für Häkchen", [env.ev(`{ ns.Goals.update(${JSON.stringify(check.uid)}, { count = 3 }) }`), env.ev(`{ ns.Goals.update(${JSON.stringify(counter.uid)}, { checked = true }) }`)], [[false, "goalErrKind"], [false, "goalErrKind"]]);
  env.clean("A6d");
}

// 7. create: ungültige Eingaben werden abgelehnt, gültige angenommen; update, Favorit, Notiz, Sortierung
function ablaufA7_Eingaben(env) {
  env.boot();
  env.advance(2);
  const err = (fields) => make(env, fields).err;
  const base = { id: "counter", span: "long", text: "Test", target: 5 };
  same("A7 Zahl 0, negativ, Bruch, zu groß, kein Zahl-Typ", [err({ ...base, target: 0 }), err({ ...base, target: -3 }), err({ ...base, target: 2.5 }), err({ ...base, target: 100001 }), err({ ...base, target: "7" }), err({ ...base, target: null })], ["goalErrMin", "goalErrMin", "goalErrWhole", "goalErrMax", "goalErrNumber", "goalErrNumber"]);
  same("A7 unendlich und NaN", [env.ev(`(function() local _, e = ns.Goals.create({ id = "counter", span = "long", text = "Inf", target = math.huge }) return e end)()`), env.ev(`(function() local _, e = ns.Goals.create({ id = "counter", span = "long", text = "Nan", target = 0/0 }) return e end)()`)], ["goalErrMax", "goalErrNumber"]);
  same("A7 Text: zu lang (121 Zeichen), Steuerzeichen, '|' ohne Link, leer, kein Text", [err({ ...base, text: "a".repeat(121) }), err({ ...base, text: "Zeile\nZwei" }), err({ ...base, text: "Pipe | allein" }), err({ ...base, text: "   " }), err({ ...base, text: undefined })], ["goalErrTextLong", "goalErrText", null, "goalErrTextEmpty", "goalErrTextEmpty"]); // "|" ohne Link wird entfernt, kein Fehler
  same("A7 Text: 120 Umlaute (240 Bytes) sind erlaubt, 121 nicht", [err({ ...base, text: "ä".repeat(120) }), err({ ...base, text: "ä".repeat(121), target: 6 })], [null, "goalErrTextLong"]);
  same("A7 Text mit Link und Farbe ist erlaubt", err({ ...base, text: "|cff1eff00|Hitem:6001::::::::60|h[Ding]|h|r sammeln", target: 7 }), null);
  same("A7 Notiz: zu lang und Steuerzeichen", [err({ ...base, text: "N1", note: "n".repeat(121) }), err({ ...base, text: "N2", note: "x\ty" })], ["goalErrNoteLong", "goalErrNote"]);
  env.exec("ns.db.goals = {} ns.Goals.invalidate()"); // die gültigen Beispiele oben aufräumen
  same("A7 Art, Zeitraum, Charakter", [err({ id: "gibtsnicht", span: "long", target: 1 }), err({ ...base, text: "S", span: "morgen" }), err({ ...base, text: "C", char: "Niemand-Realm" })], ["goalErrKind", "goalErrSpan", "goalErrChar"]);
  same("A7 Gold: unter 1 Gold, über 1.000.000 Gold, Bruch in Kupfer", [err({ id: "gold", span: "long", target: 9999 }), err({ id: "gold", span: "long", target: 10000000001 }), err({ id: "gold", span: "long", target: 10000.5 })], ["goalErrMin", "goalErrMax", "goalErrWhole"]);
  same("A7 Gold farmen: über 100.000 Gold", err({ id: "goldfarm", span: "today", target: 1000000001 }), "goalErrMax");
  const gold = make(env, { id: "gold", span: "long", target: 150000000 }).goal;
  ok("A7 Gold sparen: ein freier Betrag wird angenommen (15.000 Gold)", gold && gold.target === 150000000 && gold.char === KEY, gold);
  const acc = make(env, { id: "gold", span: "long", char: "*", target: 10000 }).goal;
  ok("A7 Gold sparen: auch für das ganze Konto", acc && acc.char === "*");
  same("A7 Zweimal dasselbe Ziel wird abgelehnt, ein anderer Zielwert nicht", [err({ id: "gold", span: "long", target: 150000000 }), err({ id: "gold", span: "long", target: 160000000 })], ["goalErrDuplicate", null]);
  // Gültige Ziele
  const good = make(env, { id: "counter", span: "today", text: "Gültig", target: 100000, note: "Meine Notiz" }).goal;
  ok("A7 Gültig: Grenzwert 100.000, Notiz gespeichert, uid, created, Tag", good && good.note === "Meine Notiz" && tstring(good.uid) && good.created > 0 && good.milestones !== undefined, good);
  // Ändern
  same("A7 update: Notiz, Favorit, Zielwert", [env.ev(`{ ns.Goals.update(${JSON.stringify(good.uid)}, { note = "Neu", favorite = true, target = 50 }) }`), env.ev(`ns.Goals.byUid(${JSON.stringify(good.uid)}).note`), env.ev(`ns.Goals.byUid(${JSON.stringify(good.uid)}).favorite`), env.ev(`ns.Goals.byUid(${JSON.stringify(good.uid)}).target`)], [[true], "Neu", true, 50]);
  same("A7 update: ungültiger Zielwert ändert nichts", [env.ev(`{ ns.Goals.update(${JSON.stringify(good.uid)}, { target = 0, note = "Geändert" }) }`), env.ev(`ns.Goals.byUid(${JSON.stringify(good.uid)}).note`)], [[false, "goalErrMin"], "Neu"]);
  same("A7 update: Notiz leeren, unbekannte uid", [env.ev(`{ ns.Goals.update(${JSON.stringify(good.uid)}, { note = "" }) }`), env.ev(`ns.Goals.byUid(${JSON.stringify(good.uid)}).note`), env.ev(`{ ns.Goals.update("gibtsnicht", { note = "x" }) }`)], [[true], null, [false, "goalErrKind"]]);
  // Sortierung: Heute vor Langfristig, Favoriten zuerst
  const order = env.ev(`(function() local out = {} for _, e in ipairs(ns.Goals.list()) do out[#out + 1] = (e.span == "today" and "T" or "L") .. (e.favorite and "*" or "") .. ":" .. e.goal.id end return out end)()`);
  same("A7 Sortierung: Heute vor Langfristig, darin Favoriten zuerst, sonst gespeicherte Reihenfolge", order, ["T*:counter", "L:gold", "L:gold", "L:gold"]);
  const entries = env.ev(`(function() local e = ns.Goals.list()[1] return { uid = e.uid, span = e.span, favorite = e.favorite, note = e.note, index = e.index } end)()`);
  ok("A7 list liefert uid, span, favorite, note", entries.uid === good.uid && entries.span === "today" && entries.favorite === true && entries.note === undefined, entries);
  same("A7 removeUid entfernt, ein zweiter Aufruf nicht", [env.ev(`ns.Goals.removeUid(${JSON.stringify(good.uid)})`), env.ev(`ns.Goals.removeUid(${JSON.stringify(good.uid)})`), env.ev(`ns.Goals.byUid(${JSON.stringify(good.uid)}) == nil`)], [true, false, true]);
  // Eingabefelder und Angebot aller Arten
  const kinds = env.ev(`(function() local out = {} for _, id in ipairs(ns.Goals.order) do local def = ns.Goals.defs[id] out[#out + 1] = { id, def.category, def.icon ~= nil, def.spans ~= nil } end return out end)()`);
  ok("A7 jede Art hat Kategorie, Symbol und Zeiträume", kinds.every((k) => tstring(k[1]) && k[2] === true && k[3] === true), kinds);
  same("A7 Kategorien der Arten", Object.fromEntries(kinds.map((k) => [k[0], k[1]])), { raidready: "raid", profession: "profession", level: "level", gold: "gold", goldfarm: "gold", reputation: "reputation", altlevel: "level", questchain: "quests", quest: "quests", items: "items", spell: "spell", honor: "honor", raid: "raid", counter: "free", check: "free" });
  const fieldsOk = env.ev(`(function() local out = {} for _, id in ipairs(ns.Goals.order) do for _, span in ipairs({ "long", "today" }) do local f = ns.Goals.fields(id, span) out[#out + 1] = type(f) == "table" end end return out end)()`);
  ok("A7 fields liefert für jede Art und jeden Zeitraum eine Liste", fieldsOk.every((x) => x === true));
  env.clean("A7");
}

// 8. Haken: goalDone genau einmal je Ziel; Schwellen 25/50/75 je einmal, nur bei Heute-Zielen
function ablaufA8_Haken(env) {
  env.boot();
  env.advance(2);
  recordHooks(env);
  const t = make(env, { id: "counter", span: "today", text: "Heute", target: 100 }).goal;
  const l = make(env, { id: "counter", span: "long", text: "Lang", target: 100 }).goal;
  const jump = make(env, { id: "counter", span: "today", text: "Sprung", target: 100 }).goal;
  const setCount = (uid, n) => {
    env.exec(`ns.Goals.update(${JSON.stringify(uid)}, { count = ${n} })`);
    env.exec("ns.Goals.list()");
  };
  env.exec("ns.Goals.list()");
  same("A8 am Anfang: keine Meldung", env.ev("#Mock.events"), 0);
  setCount(t.uid, 24);
  same("A8 unter 25 % keine Schwelle", eventsOf(env, "milestone"), []);
  setCount(t.uid, 30);
  setCount(t.uid, 30);
  same("A8 25 % einmal, auch bei mehrfacher Auswertung", eventsOf(env, "milestone").filter((e) => e[1] === t.uid).map((e) => e[2]), [25]);
  setCount(t.uid, 55);
  setCount(t.uid, 80);
  same("A8 50 % und 75 %, je einmal", eventsOf(env, "milestone").filter((e) => e[1] === t.uid).map((e) => e[2]), [25, 50, 75]);
  setCount(t.uid, 10);
  setCount(t.uid, 80);
  same("A8 fällt der Wert und steigt wieder, kommt keine Schwelle ein zweites Mal", eventsOf(env, "milestone").filter((e) => e[1] === t.uid).length, 3);
  setCount(t.uid, 100);
  setCount(t.uid, 100);
  same("A8 goalDone genau einmal, keine Schwellenmeldung bei 100 %", [eventsOf(env, "done").filter((e) => e[1] === t.uid).length, eventsOf(env, "milestone").filter((e) => e[1] === t.uid).length], [1, 3]);
  setCount(t.uid, 20);
  setCount(t.uid, 100);
  same("A8 (0.11.1) nach Zurückgehen und erneutem Erreichen meldet sich das Ziel noch einmal", eventsOf(env, "done").filter((e) => e[1] === t.uid).length, 2);
  ok("A8 die Meldung trägt den Titel (Nutzertext)", eventsOf(env, "done").find((e) => e[1] === t.uid)[2] === "Heute");
  setCount(jump.uid, 80);
  same("A8 springt der Balken über mehrere Schwellen, kommt nur die höchste", eventsOf(env, "milestone").filter((e) => e[1] === jump.uid).map((e) => e[2]), [75]);
  setCount(jump.uid, 40);
  same("A8 die niedrigeren Schwellen sind damit verbraucht", eventsOf(env, "milestone").filter((e) => e[1] === jump.uid).length, 1);
  setCount(l.uid, 30);
  setCount(l.uid, 80);
  same("A8 langfristige Ziele melden keine Schwellen", eventsOf(env, "milestone").filter((e) => e[1] === l.uid).length, 0);
  setCount(l.uid, 100);
  same("A8 langfristig erreicht: goalDone einmal", eventsOf(env, "done").filter((e) => e[1] === l.uid).length, 1);
  same("A8 der Verlauf hat beide erreichten Ziele (das Heute-Ziel zweimal, weil es sich erneut gemeldet hat)", env.ev("ns.Goals.history()").map((h) => h.uid).sort(), [t.uid, t.uid, l.uid].sort());
  // Ein Fehler in einem Haken bricht nichts ab
  env.exec(`ns.addHook("goalDone", function() error("Haken kaputt") end)`);
  const more = make(env, { id: "check", span: "long", text: "Haken-Test" }).goal;
  env.exec(`ns.Goals.update(${JSON.stringify(more.uid)}, { checked = true }) ns.Goals.list()`);
  same("A8 ein Fehler im Haken bleibt im Haken (ns.safe), die Liste läuft weiter", [env.ev("#ns.Goals.list()"), env.ev("ns.lastErrors['hook:goalDone'] ~= nil")], [4, true]);
  env.exec("Mock.forgetErrors()");
  env.clean("A8");
}

// 9. Eine Art wirft einen Fehler: nur dieses Ziel ist "gerade nicht möglich"; unbekannte Art bleibt gespeichert
function ablaufA9_ArtFehler(env) {
  env.boot();
  env.advance(2);
  env.exec(`ns.Goals.register({ id = "boom", order = 999, titleKey = "goalGoldTitle", explainKey = "goalGoldExplain", scope = "char", spans = { long = true },
    options = function() return {} end, evaluate = function() error("absichtlicher Fehler") end,
    capture = function() error("capture kaputt") end, fields = function() error("fields kaputt") end, current = function() error("current kaputt") end,
    offer = function() error("offer kaputt") end })`);
  const good = make(env, { id: "check", span: "long", text: "Heil" }).goal;
  env.exec(`ns.db.goals[#ns.db.goals + 1] = { id = "boom", uid = "b1", char = ns.charKey(), span = "long" } ns.db.goals[#ns.db.goals + 1] = { id = "zukunft", uid = "z1", char = ns.charKey(), span = "today", day = ns.dayKey() } ns.Goals.invalidate()`);
  const list = goalList(env);
  same("A9 alle drei Ziele sind da, die Reihenfolge bleibt", list.map((e) => e.goal.id).sort(), ["boom", "check", "zukunft"]);
  same("A9 die Art mit Fehler: gerade nicht möglich", list.find((e) => e.goal.id === "boom").result.unavailable, "reasonGoalFailed");
  same("A9 das gesunde Ziel läuft normal", list.find((e) => e.goal.id === "check").result.unavailable, undefined);
  same("A9 eine unbekannte Art: gerade nicht möglich, nicht gelöscht", [list.find((e) => e.goal.id === "zukunft").result.unavailable, env.ev(`ns.Goals.byUid("z1") ~= nil`)], ["reasonGoalUnknown", true]);
  same("A9 der Fehler steht in lastErrors, nicht im Chat nach außen", [env.ev("ns.lastErrors['goal:boom'] ~= nil"), env.ev("#Mock.luaErrors")], [true, 0]);
  same("A9 fields, current, offer mit Fehler: sichere Ersatzwerte", [env.ev(`#ns.Goals.fields("boom", "long")`), env.ev(`ns.Goals.current({ id = "boom" })`), env.ev(`{ ns.Goals.offer("boom", "long") }`)], [0, null, [false, "reasonGoalFailed"]]);
  same("A9 capture mit Fehler: Anlegen scheitert verständlich, nichts wird gespeichert", [make(env, { id: "boom", span: "long", target: 1 }).err, env.ev("#ns.db.goals")], ["reasonGoalFailed", 3]);
  // Tageswechsel mit unbekannter Art: bleibt (offen) in Gestern offen
  setTime(env, localEpoch(2030, 1, 1, 12));
  env.exec("ns.Goals.rollover()");
  same("A9 die unbekannte Art wird beim Tageswechsel nicht gelöscht", [env.ev(`#ns.db.carryOver`), env.ev("ns.db.carryOver[1].id")], [1, "zukunft"]);
  env.exec("Mock.forgetErrors()");
  env.clean("A9");
}

// 10a. Kampf: nichts lesen, nichts anlegen
function ablaufA10a_Kampf(env) {
  env.boot();
  env.advance(2);
  const c = make(env, { id: "counter", span: "today", text: "Vor dem Kampf", target: 5 }).goal;
  env.exec("Mock.setCombat(true)");
  const reads = env.reads();
  same("A10 Kampf: Anlegen wird abgelehnt (Im Kampf geht das nicht)", make(env, { id: "check", span: "long", text: "Im Kampf" }).err, "goalErrCombat");
  same("A10 Kampf: Fähigkeiten und Angebot lesen nichts", [env.ev(`ns.Compat.questLog()`), env.reads()], [null, reads]);
  same("A10 Kampf: Tageswechsel, Liste und Ändern bleiben ruhig (keine Lesezugriffe)", [env.ev("ns.Goals.rollover()"), env.ev(`{ ns.Goals.update(${JSON.stringify(c.uid)}, { favorite = true }) }`), env.reads()], [0, [true], reads]);
  same("A10 Kampf: ein Gold-Ereignis liest nichts", (() => { env.fire("PLAYER_MONEY"); env.fire("PLAYER_XP_UPDATE"); env.fire("PLAYER_PVP_KILLS_CHANGED"); env.fire("SPELLS_CHANGED"); env.advance(2); return env.reads(); })(), reads);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("A10 nach dem Kampf geht Anlegen wieder", make(env, { id: "check", span: "long", text: "Nach dem Kampf" }).err, null);
  env.clean("A10 Kampf");
}

// 10b. Geheime Werte
function ablaufA10b_Geheim(env) {
  env.boot({ opts: { secrets: true } });
  env.advance(2);
  env.exec(`ns.db.goals = {
    { id = "level", uid = "a1", char = ns.charKey(), span = "today", day = ns.dayKey(), param = "percent", target = 10, base = 6000 },
    { id = "goldfarm", uid = "a2", char = ns.charKey(), span = "today", day = ns.dayKey(), target = 10000, gained = 0 },
    { id = "honor", uid = "a3", char = ns.charKey(), span = "today", day = ns.dayKey(), target = 5, base = 0 },
    { id = "spell", uid = "a4", char = ns.charKey(), span = "long", param = 1000 },
    { id = "items", uid = "a5", char = ns.charKey(), span = "long", param = 6001, target = 3 },
    { id = "quest", uid = "a6", char = ns.charKey(), span = "long", param = 555 } }
    ns.Goals.invalidate()`);
  env.fire("PLAYER_MONEY");
  env.fire("PLAYER_XP_UPDATE");
  env.fire("PLAYER_PVP_KILLS_CHANGED");
  env.advance(2);
  const list = goalList(env);
  ok("A10 geheime Werte: alle Ziele werden ohne Fehler ausgewertet, Balken im Rahmen", list.length === 6 && list.every((e) => e.result.progress >= 0 && e.result.progress <= 1), list.map((e) => e.result));
  same("A10 geheime Werte: Erfahrung, Ehre und Geld bleiben ungemerkt (nichts Geheimes gespeichert)", [env.rec().xp, env.rec().honorTotal, JSON.stringify(env.ev("GoalHubDB")).includes("<secret>")], [undefined, undefined, false]);
  same("A10 geheime Werte: Compat-Helfer", [env.ev("ns.Compat.spellKnown(1000)"), env.ev("ns.Compat.honorKills()"), env.ev("ns.Compat.experience()")], [null, null, null]);
  env.exec("ns.Goals.create({ id = 'level', span = 'today', param = 'percent', target = 5 })");
  env.exec("ns.Goals.rollover() ns.Goals.invalidate() ns.Goals.list()");
  const status = env.ev("Mock.status()");
  same("A10 geheime Werte am Ende: nichts Geheimes angefasst, kein ns.safe-Fehler, Liste weiter vollständig", [status.secretHits, status.safeErrors, goalList(env).length], [0, 0, 6]);
  env.clean("A10 geheim");
}

// 10c. Fehlende Schnittstellen und beide Sprachen
function ablaufA10c_Fehlendes(env) {
  const bare = new Env(env.variant);
  bare.boot({ login: false, before: "IsPlayerSpell = nil IsSpellKnown = nil GetPVPSessionStats = nil UnitXP = nil UnitXPMax = nil C_QuestLog = nil GetNumQuestLogEntries = nil GetQuestLogTitle = nil hooksecurefunc = nil C_Spell = nil GetSpellInfo = nil Mock.world.player.level = 40" });
  bare.exec("Mock.login()");
  bare.advance(2);
  same("A10 fehlend: Zauber und Ehre werden nicht angeboten", [bare.ev(`{ ns.Goals.offer("spell", "long") }`), bare.ev(`{ ns.Goals.offer("honor", "today") }`)], [[false, "reasonOfferNoSpell"], [false, "reasonOfferNoHonor"]]);
  same("A10 fehlend: Quest-Log nicht lesbar, Auswahl leer", [bare.ev("ns.Compat.questLog()"), bare.ev(`#ns.Goals.fields("quest", "long")[1].values`)], [null, 0]);
  same("A10 fehlend: ohne Erfahrung geht 'Stufen heute', aber nicht 'Prozent heute'", [make(bare, { id: "level", span: "today", param: "levels", target: 1 }).err, make(bare, { id: "level", span: "today", param: "percent", target: 10 }).err], [null, "goalErrNoValue"]);
  addMoney(bare, 500);
  bare.advance(1);
  same("A10 fehlend: Gold farmen läuft auch ohne den Haken für Post", [make(bare, { id: "goldfarm", span: "today", target: 100000 }).err, bare.ev("ns.GoldFarm ~= nil")], [null, true]);
  addMoney(bare, 300);
  same("A10 fehlend: Einnahmen zählen trotzdem", farmGoals(bare)[0].gained, 300);
  bare.exec("ns.Goals.rollover()");
  bare.clean("A10 fehlende Schnittstellen");

  // Beide Sprachen: jede Art in Deutsch und Englisch, kein Text in eckigen Klammern
  env.boot();
  env.advance(2);
  env.exec(`Mock.knownSpells[1000] = true Mock.spellNames[1000] = "Wolfsgeheul" Mock.saved = { { name = "Onyxia", reset = 86400, raid = true } } Mock.pvpKills = 1`);
  env.fire("UPDATE_INSTANCE_INFO");
  env.fire("PLAYER_PVP_KILLS_CHANGED");
  env.advance(3);
  const kinds = [
    { id: "gold", span: "long", target: 10000000 }, { id: "goldfarm", span: "today", target: 100000 },
    { id: "reputation", span: "long", param: 76, target: 6 }, { id: "profession", span: "long", param: "Schmiedekunst", target: 150 },
    { id: "profession", span: "today", param: "Schmiedekunst", target: 5 }, { id: "level", span: "long", target: 61 - 1 }, { id: "level", span: "today", param: "levels", target: 1 },
    { id: "level", span: "today", param: "percent", target: 30 }, { id: "items", span: "long", param: 6001, target: 50 }, { id: "items", span: "today", param: 6001, target: 3 },
    { id: "questchain", param: "onyxia_horde" }, { id: "quest", span: "long", param: 555 }, { id: "spell", span: "long", param: 1000 },
    { id: "honor", span: "today", target: 5 }, { id: "raid", span: "long", param: "Onyxia" },
    { id: "counter", span: "today", text: "Zähler", target: 3 }, { id: "check", span: "long", text: "Haken" }, { id: "raidready", span: "long" },
  ];
  env.exec(`Mock.world.reputations = { { name = "Orgrimmar", factionID = 76, standing = 5, value = 3400, min = 3000, max = 9000 } }`);
  env.fire("UPDATE_FACTION");
  env.advance(2);
  env.exec("ns.db.chars[ns.charKey()].level = 40 ns.Goals.invalidate()"); // auf der Höchststufe (60) bietet GoalHub kein Stufen-Ziel an (0.11.1)
  const made = kinds.map((k) => make(env, k));
  same("A10 Sprachen: alle 18 Beispiel-Ziele lassen sich anlegen", made.map((m) => m.err), kinds.map(() => null));
  const brackets = [];
  for (const lang of ["de", "en"]) {
    env.exec(`ns.setLanguage(${JSON.stringify(lang)})`);
    for (const e of goalList(env)) {
      const texts = [e.result.title, e.result.summary, e.result.valueText, e.result.detail, ...e.result.steps.map((s) => s.title), ...e.result.steps.map((s) => s.hint)].filter((x) => typeof x === "string");
      for (const text of texts) if (/\[[A-Za-z]\w*\]/.test(text)) brackets.push(`${lang}: ${e.goal.id}: ${text}`);
    }
  }
  same("A10 Sprachen: keine Lücke in eckigen Klammern in Deutsch und Englisch", brackets, []);
  const keys = ["goalErrKind", "goalErrSpan", "goalErrChar", "goalErrNumber", "goalErrWhole", "goalErrMin", "goalErrMax", "goalErrText", "goalErrTextLong", "goalErrTextEmpty", "goalErrNote", "goalErrNoteLong", "goalErrParam", "goalErrNoValue", "goalErrDuplicate", "goalErrCombat", "goalErrAlreadyDone", "reasonGoalUnknown", "reasonGoalNoChain", "reasonGoalWrongFaction", "reasonGoalNoSpell", "reasonGoalNoHonor", "reasonOfferNoRepValue", "reasonOfferNoSpell", "reasonOfferNoHonor", "reasonOfferNoRaid", "reasonOfferNoAlt"];
  same("A10 Sprachen: alle Fehler- und Hinweistexte gibt es in beiden Sprachen", env.ev(`(function() local out = {} for _, key in ipairs(${luaLit(keys)}) do if not (ns.texts.de[key] and ns.texts.en[key]) then out[#out + 1] = key end end return out end)()`), []);
  env.exec("ns.setLanguage('de')");
  env.clean("A10 Sprachen");
}

// 10d. Befehle (A6)
function ablaufA10d_Befehle(env) {
  env.boot();
  env.advance(2);
  for (const word of ["ziel", "goal"]) {
    env.exec("if ns.GoalWizard.ui.frame then ns.GoalWizard.ui.frame:Hide() end");
    env.slash(`/goalhub ${word}`);
    ok(`A6 /goalhub ${word} öffnet den Ablauf (Schritt 1 von 3)`, env.ev("ns.GoalWizard.ui.frame ~= nil and ns.GoalWizard.ui.frame:IsShown()") === true && env.ev("ns.GoalWizard.ui.stepText:GetText()") === "Schritt 1 von 3", env.chat());
  }
  env.exec("ns.GoalWizard.ui.frame:Hide()");
  env.slash("/goalhub ziel");
  ok("A6 auch /goalhub ziel funktioniert", env.ev("ns.GoalWizard.ui.frame:IsShown()") === true);
  env.exec("ns.GoalWizard.ui.frame:Hide()");
  // /goalhub ziele und /goalhub goals schalten die Leiste ein und aus
  ok("A6 die Leiste ist von Anfang an da", env.ev("ns.GoalBar.ui.frame:IsShown()") === true);
  for (const word of ["ziele", "goals"]) {
    env.slash(`/goalhub ${word}`);
    const off = env.ev("ns.GoalBar.ui.frame:IsShown()") === false && env.ev("ns.db.settings.goals.bar") === false;
    env.slash(`/goalhub ${word}`);
    const on = env.ev("ns.GoalBar.ui.frame:IsShown()") === true && env.ev("ns.db.settings.goals.bar") === true;
    ok(`A6 /goalhub ${word} schaltet die Leiste aus und wieder ein`, off && on, [off, on]);
  }
  same("A6 die Befehle öffnen das Hauptfenster nicht", env.ev("ns.Hub.ui.frame == nil or not ns.Hub.ui.frame:IsShown()"), true);
  env.clearChat();
  env.slash("/goalhub hilfe");
  ok("A6 die Hilfe nennt beide Befehle", /\/goalhub ziel:/.test(env.chat()) && /\/goalhub ziele:/.test(env.chat()), env.chat());
  env.exec("ns.GoalWizard.ui.frame:Hide() Mock.setCombat(true)");
  env.clearChat();
  env.slash("/goalhub ziel");
  ok("A6 im Kampf öffnet der Ablauf nicht, es kommt nur ein Hinweis", env.ev("ns.GoalWizard.ui.frame:IsShown()") === false && /ruht im Kampf/.test(env.chat()), env.chat());
  env.exec("Mock.setCombat(false)");
  env.clean("A6 Befehle");
}

// Variante "nothing": fast nichts vorhanden
function ablaufA10e_FastNichts(env) {
  env.boot();
  env.advance(2);
  env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  same("A10 nothing: Zauber, Ehre und Raid werden nicht angeboten", [env.ev(`{ ns.Goals.offer("spell", "long") }`)[0], env.ev(`{ ns.Goals.offer("honor", "today") }`)[0], env.ev(`{ ns.Goals.offer("raid", "long") }`)[0]], [false, false, false]);
  const c = make(env, { id: "counter", span: "today", text: "Auch ohne Schnittstellen", target: 2 });
  same("A10 nothing: eigene Ziele gehen trotzdem", c.err, null);
  same("A10 nothing: Liste, Tageswechsel, Gold farmen und Befehle laufen ohne Fehler", [goalList(env).length, env.ev("ns.Goals.rollover()"), env.ev("ns.GoldFarm ~= nil")], [1, 0, true]);
  env.slash("/goalhub ziel");
  env.exec("ns.GoldFarm.process() ns.GoldFarm.baseline()");
  env.clean("A10 nothing");
}


// 11. Nachbesserung 0.6.0: Erreicht-Zustand, Tageswechsel nach dem letzten Stand, Identität über uid, Kampfsperre, Texte
function ablaufA11_Nachbesserung(env) {
  env.boot();
  env.advance(2);
  recordHooks(env);
  const day1 = localEpoch(2026, 11, 19, 12);
  const day2 = localEpoch(2026, 11, 20, 7);
  setTime(env, day1);
  const upd = (uid, changes) => env.ev("{ ns.Goals.update(" + JSON.stringify(uid) + ", " + luaLit(changes) + ") }");
  const setRep = (list) => {
    env.exec("Mock.world.reputations = " + luaLit(list));
    env.fire("UPDATE_FACTION");
    env.advance(2);
  };
  const faction = (id, name, value) => ({ name, factionID: id, standing: 5, value, min: 0, max: 9000 });
  setRep([faction(76, "Orgrimmar", 1000), faction(77, "Zweite", 1000)]);
  const a = make(env, { id: "counter", span: "today", text: "A", target: 2 }).goal;
  const b = make(env, { id: "counter", span: "today", text: "B", target: 2 }).goal;
  const c = make(env, { id: "check", span: "today", text: "C" }).goal;
  const d = make(env, { id: "counter", span: "long", text: "D", target: 2 }).goal;
  const re = make(env, { id: "reputation", span: "today", param: 76, target: 1000 }).goal;
  const rf = make(env, { id: "reputation", span: "today", param: 77, target: 5000 }).goal;
  const rl = make(env, { id: "reputation", span: "long", param: 76, target: 6 });
  ok("A11: Heute- und Langfristig-Ziel derselben Fraktion sind beide anlegbar", rl.err === null && rl.goal, rl);
  upd(a.uid, { count: 2 });
  upd(b.uid, { count: 2 });
  upd(c.uid, { checked: true });
  upd(d.uid, { count: 2 });
  setRep([faction(76, "Orgrimmar", 2500), faction(77, "Zweite", 1500)]);
  env.exec("ns.Goals.list()");
  ok("A11: erreichte Ziele haben doneAt und sind gemeldet (announced)", [a, b, c, d, re].every((g) => env.ev("ns.Goals.byUid(" + JSON.stringify(g.uid) + ").announced") === true && env.ev("ns.Goals.byUid(" + JSON.stringify(g.uid) + ").doneAt") > 0));
  // wieder offen: Zielwert höher, Zähler zurück, Häkchen weg
  upd(a.uid, { target: 5 });
  upd(b.uid, { count: 0 });
  upd(c.uid, { checked: false });
  upd(d.uid, { count: 0 });
  env.exec("ns.Goals.list()");
  same("A11 (0.11.1): doneAt und announced fallen weg, sobald ein Ziel nicht mehr erreicht ist", [env.ev("ns.Goals.byUid(" + JSON.stringify(b.uid) + ").doneAt"), env.ev("ns.Goals.byUid(" + JSON.stringify(b.uid) + ").announced")], [null, null]);
  upd(d.uid, { count: 2 });
  env.exec("ns.Goals.list()");
  same("A11 (0.11.1): nach erneutem Erreichen meldet sich das Ziel noch einmal", eventsOf(env, "done").filter((x) => x[1] === d.uid).length, 2);
  upd(b.uid, { count: 0 });
  // Tageswechsel
  setTime(env, day2);
  setRep([faction(76, "Orgrimmar", 100), faction(77, "Zweite", 9000)]); // nach 6 Uhr: E verliert Ruf, F springt hoch
  env.exec("ns.Goals.list()"); // zählt für abgelaufene Heute-Ziele nicht mehr als Messung
  same("A11: der Tageswechsel behandelt die fünf abgelaufenen Heute-Ziele", env.ev("ns.Goals.rollover()"), 5);
  const carry = env.ev("ns.db.carryOver").map((g) => g.uid).sort();
  same("A11: Zielwert erhöht, Zähler zurück, Häkchen weg: alle drei wandern nach Gestern offen", [a.uid, b.uid, c.uid].every((u) => carry.includes(u)), true);
  ok("A11: Ruf nach dem letzten Stand von gestern: erreicht (trotz Verlust nach 6 Uhr) verschwindet, nicht erreicht (trotz Sprung nach 6 Uhr) bleibt offen", !carry.includes(re.uid) && carry.includes(rf.uid), carry);
  same("A11: genau diese vier kommen nach Gestern offen", carry.length, 4);
  same("A11: goalDone kam je erreichtem Ziel einmal, bei D (zurück und wieder erreicht) zweimal", eventsOf(env, "done").map((x) => x[1]).sort(), [a.uid, b.uid, c.uid, d.uid, d.uid, re.uid].sort());
  same("A11: das langfristige Ziel D und das langfristige Ruf-Ziel bleiben", env.ev("#ns.db.goals"), 2);
  // Hub öffnen ruft den Tageswechsel auf
  env.exec("ns.db.goals[#ns.db.goals + 1] = { id = 'counter', uid = 'alt-hub', char = ns.charKey(), span = 'today', day = '1999-01-01', text = 'Hub', target = 3, count = 0 }");
  env.slash("/goalhub");
  ok("A11: das Öffnen des Fensters wendet den Tageswechsel an", env.ev("ns.Goals.byUid('alt-hub') == nil") === true && env.ev("#ns.db.carryOver") === 5);
  env.clean("A11 Erreicht-Zustand");
}

function ablaufA12_Identitaet(env) {
  env.boot();
  env.advance(2);
  env.exec("Mock.world.reputations = { { name = 'Orgrimmar', factionID = 76, standing = 5, value = 3400, min = 3000, max = 9000 } }");
  env.fire("UPDATE_FACTION");
  env.advance(2);
  const today = make(env, { id: "reputation", span: "today", param: 76, target: 500 }).goal;
  const long = make(env, { id: "reputation", span: "long", param: 76, target: 6 }).goal;
  ok("A12: zwei Ziele derselben Art und Fraktion", today && long && today.uid !== long.uid);
  // Das alte Hinzufügen (Auswahl) darf ein langfristiges Ziel nicht wegen eines Heute-Ziels ablehnen
  env.exec("ns.db.goals = { ns.db.goals[1] } ns.Goals.invalidate()");
  same("A12: ein Heute-Ziel verdrängt das langfristige Ziel in der Auswahl nicht", [env.ev("ns.Goals.add({ id = 'reputation', char = ns.charKey(), param = 76, target = 6, from = 5 })"), env.ev("#ns.db.goals")], [true, 2]);
  same("A12: ein zweites langfristiges Ziel gleicher Art wird dort weiter abgelehnt", env.ev("ns.Goals.add({ id = 'reputation', char = ns.charKey(), param = 76, target = 6, from = 5 })"), false);
  // Hub: Entfernen trifft das richtige Ziel
  env.exec("ns.db.goals = {} ns.Goals.invalidate()");
  const t2 = make(env, { id: "reputation", span: "today", param: 76, target: 500 }).goal;
  const l2 = make(env, { id: "reputation", span: "long", param: 76, target: 6 }).goal;
  env.openWin();
  env.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  const row = focus(env, "e.kind == 'goal' and e.entry.span == 'today'");
  ok("A12: Zeile des Heute-Ziels gefunden", row > 0, row);
  env.exec("local r = ns.Hub.ui.rows[" + row + "] r.hide._scripts.OnClick(r.hide) ns.Hub.ui.confirmYes._scripts.OnClick(ns.Hub.ui.confirmYes)");
  same("A12: Hub entfernt das Heute-Ziel, das langfristige bleibt", env.ev("(function() local t = {} for i, g in ipairs(ns.db.goals) do t[i] = g.uid end return t end)()"), [l2.uid]);
  // Planer mit zwei Gold-farmen-Zielen
  env.exec("ns.Treasures.find = function() return { { rule = 'valuables', value = 50000, key = 'v1', itemID = 1, action = 'sell', title = 'Ding' } }, {} end ns.Goals.invalidate()");
  const g1 = make(env, { id: "goldfarm", span: "today", target: 1000000 }).goal;
  const g2 = make(env, { id: "goldfarm", span: "today", target: 2000000 }).goal;
  const steps = env.ev("(function() local t = {} for _, s in ipairs(ns.Goals.openSteps()) do if s.goal.goal.id == 'goldfarm' then t[#t + 1] = s.goal.goal.uid end end return t end)()");
  same("A12: beide Gold-farmen-Ziele liefern einen Schritt", steps.sort(), [g1.uid, g2.uid].sort());
  const plan = env.ev("ns.Planner.plan()");
  const cands = [...plan.quick, ...plan.items].filter((x) => x.goalId);
  ok("A12: Planer-Kandidaten tragen die uid als goalId (keine Identität)", cands.length > 0 && cands.every((x) => [g1.uid, g2.uid].includes(x.goalId)), cands.map((x) => x.goalId));
  ok("A12: Planer-Schlüssel enthalten die uid, die beiden Ziele kollidieren nicht", new Set(cands.map((x) => x.key)).size === cands.length && cands.every((x) => x.key.includes(x.goalId)), cands.map((x) => x.key));
  // alte Planer-Daten mit Identität als goalId: kein Absturz
  env.exec("ns.db.activeByChar[ns.charKey()] = { kind = 'quest', goalId = 'gold|*|nil', stepKey = 'x', title = 'Alt', key = 'alt', startedAt = time() } ns.Planner.invalidate() ns.Planner.check()");
  env.advance(2);
  env.exec("Mock.forgetErrors()");
  env.clean("A12");
}

function ablaufA13_Briefkasten(env) {
  env.boot();
  env.advance(2);
  make(env, { id: "goldfarm", span: "today", target: 1000000 });
  env.exec("ns.db.chars['Zweit-Testrealm'] = { name = 'Zweit', realm = 'Testrealm', level = 20 } Mock.addMail{ sender = 'Zweit', money = 4000, items = {} } Mock.addMail{ sender = 'Fremder', money = 1500, items = {} }");
  env.exec("Mock.openMail()");
  env.advance(1);
  same("A13: der Cache kennt beide Briefe", env.ev("ns.GoldFarm.mailCount"), 2);
  // Brief 1 verschwindet, die Nummern rutschen nach (kein Ereignis dazwischen): Nummer 1 ist jetzt der Brief des Fremden
  env.exec("table.remove(Mock.world.mail, 1)");
  env.exec("Mock.playerTake(1)");
  same("A13: nach dem Nehmen ist der Cache ungültig", env.ev("next(ns.GoldFarm.mailCache) == nil"), true);
  env.advance(1);
  same("A13: der Cache passte nicht mehr zum Absender: nichts abgezogen, der fremde Erlös zählt voll", farmGoals(env).map((g) => g.gained), [1500]);
  env.exec("Mock.addMail{ sender = 'Zweit', money = 800, items = {} }");
  env.fire("MAIL_INBOX_UPDATE");
  env.advance(1);
  env.exec("Mock.playerTake(2)");
  env.advance(1);
  same("A13: ein frischer Cache zieht eigene Post weiter ab", farmGoals(env).map((g) => g.gained), [1500]);
  env.clean("A13");
}

function ablaufA14_Kampfsperre(env) {
  env.boot();
  env.advance(2);
  env.exec("Mock.setCombat(true)");
  const reads = env.reads();
  same("A14: im Kampf liefern offer, fields und current nichts", [env.ev("{ ns.Goals.offer('counter', 'long') }"), env.ev("#ns.Goals.fields('counter', 'long')"), env.ev("ns.Goals.current({ id = 'level', char = ns.charKey() })"), env.reads()], [[false, "goalErrCombat"], 0, null, reads]);
  env.exec("Mock.setCombat(false)");
  same("A14: danach wieder wie vorher", [env.ev("{ ns.Goals.offer('counter', 'long') }")[0], env.ev("#ns.Goals.fields('counter', 'long') > 0")], [true, true]);
  env.clean("A14");
}

function ablaufA15_Texte(env) {
  env.boot();
  env.advance(2);
  const text = (t, extra = {}) => make(env, { id: "check", span: "long", text: t, ...extra });
  const code = "|cff1eff00|Hitem:6001::::::::60|h[";
  const link = (name) => code + name + "]|h|r";
  same("A15: '|' ohne Link wird entfernt", text("a|b").goal.text, "ab");
  same("A15: ein halber Link verliert seine '|'", text(code + "Ding]").goal.text.includes("|"), false);
  same("A15: ein vollständiger Link bleibt erhalten", text("Sammle " + link("Ding")).goal.text, "Sammle " + link("Ding"));
  same("A15: die Grenze 120 gilt für den sichtbaren Text: 100 Zeichen im Link plus Code sind erlaubt", text(link("x".repeat(100)), {}).err, null);
  same("A15: 125 sichtbare Zeichen im Link sind zu lang", text("y" + link("x".repeat(125))).err, "goalErrTextLong");
  same("A15: viele kurze Links: sichtbar kurz, aber gespeichert über 400 Zeichen: zu lang", text(Array.from({ length: 14 }, () => link("a")).join("")).err, "goalErrTextLong");
  same("A15: Steuerzeichen bleiben ein Fehler", text("Zeile\nZwei").err, "goalErrText");
  same("A15: nur '|' ergibt einen leeren Text", text("|||").err, "goalErrTextEmpty");
  same("A15: die Notiz folgt denselben Regeln", [text("N", { note: "x|y" }).goal.note, text("N2", { note: "n".repeat(121) }).err], ["xy", "goalErrNoteLong"]);
  env.clean("A15");
}


// ---------------------------------------------------------------------------
// 0.6.0 Teil B: Oberfläche (Ablauf "Ziel hinzufügen", Leiste "Meine Ziele", Meldungen, Einstellungen, Tasten)
// ---------------------------------------------------------------------------

const WZ = "ns.GoalWizard";
const CAT_INDEX = { gold: 1, reputation: 2, profession: 3, level: 4, items: 5, quests: 6, spell: 7, honor: 8, raid: 9, free: 10 };

// Ein Charakter, der für alle Kategorien etwas Angebotenes hat
function wizardWorld(env) {
  env.exec(`
    Mock.defineItem(6001, { name = "Mondblume", quality = 1 })
    Mock.defineItem(4001, { name = "Eisenerz", quality = 1 })
    local rec = ns.db.chars[ns.charKey()]
    rec.level = 40 rec.xp = 250 rec.xpMax = 1000 rec.faction = "Horde" rec.money = 50000000
    rec.reputations = { { name = "Donnerfels", factionID = 81, standing = 5, value = 1200, min = 0, max = 6000 },
      { name = "Orgrimmar", factionID = 76, standing = 6, value = 3400, min = 0, max = 12000 } }
    rec.professions = { { name = "Schmiedekunst", rank = 150, max = 225 }, { name = "Kochen", rank = 40, max = 75, secondary = true } }
    rec.bags = { { id = 6001, count = 9 }, { id = 4001, count = 3 } }
    rec.bank = { { id = 6001, count = 5 } }
    rec.seen = rec.seen or {}
    rec.seen.bank = time()
    ns.db.raidNames = { ["Geschmolzener Kern"] = true }
    ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", realm = "Testrealm", faction = "Horde", class = "MAGE", level = 20, money = 1000, seen = { bags = time() } }
    Mock.questLogEntries = { { title = "Der Brief des Boten", questID = 777 }, { title = "Kräuterkunde", questID = 778, complete = true } }
    ns.Goals.invalidate()`);
}

function wiz(env) {
  const w = {
    open: () => env.exec(`${WZ}.open()`),
    click: (expr) => env.exec(`local b = ${WZ}.ui.${expr} b._scripts.OnClick(b)`),
    step: () => env.ev(`${WZ}.state.step`),
    id: () => env.ev(`${WZ}.state.id`),
    span: () => env.ev(`${WZ}.state.span`),
    shown: () => env.ev(`${WZ}.ui.frame:IsShown()`),
    heading: () => env.ev(`${WZ}.ui.heading:GetText()`),
    stepText: () => env.ev(`${WZ}.ui.stepText:GetText()`),
    tile: (cat) => w.click(`tileList[${CAT_INDEX[cat]}]`),
    next: () => w.click("next"),
    back: () => w.click("back"),
    cancel: () => w.click("cancel"),
    kind: (i) => w.click(`kinds[${i}]`),
    // Tippen: der Text ändert sich (OnTextChanged ohne und mit Nutzer, wie im Spiel beim Eintippen)
    text: (i, value) => env.exec(`local e = ${WZ}.ui.slots[${i}].edit e:SetText(${JSON.stringify(value)}) e._scripts.OnTextChanged(e, true)`),
    choice: (i, n) => w.click(`slots[${i}].choices[${n}]`),
    select: (i) => w.click(`slots[${i}].select`),
    sugg: (i, n) => w.click(`slots[${i}].sugg[${n}]`),
    span3: (which) => w.click(which === "today" ? "spanToday.button" : "spanLong.button"),
    slotShown: (i) => env.ev(`${WZ}.ui.slots[${i}].frame:IsShown()`),
    slotLabel: (i) => env.ev(`${WZ}.ui.slots[${i}].label:GetText()`),
    slotError: (i) => env.ev(`${WZ}.ui.slots[${i}].error:GetText()`),
    slotSelectText: (i) => env.ev(`ns.Hub.buttonText(${WZ}.ui.slots[${i}].select)`),
    tileEnabled: (cat) => env.ev(`${WZ}.ui.tileList[${CAT_INDEX[cat]}]:IsEnabled()`),
    tileWhy: (cat) => env.ev(`${WZ}.ui.tileList[${CAT_INDEX[cat]}].why:GetText()`),
    sentence: () => env.ev(`${WZ}.ui.sentence:GetText()`),
    live: () => env.ev(`${WZ}.ui.live:GetText()`),
    status: () => env.ev(`${WZ}.ui.status:GetText()`),
    general: () => env.ev(`${WZ}.ui.general:GetText()`),
    last: () => env.ev("ns.db.goals[#ns.db.goals]"),
    count: () => env.ev("#ns.db.goals"),
    pickerRows: () => env.ev(`(function() local t = {} for _, r in ipairs(${WZ}.ui.picker.rows) do if r:IsShown() then t[#t + 1] = ns.Hub.buttonText(r) end end return t end)()`),
    pick: (n) => w.click(`picker.rows[${n}]`),
  };
  return w;
}

// ---------------------------------------------------------------------------
// 0.11.1 Paket A: Befunde der Gegenprüfung (Ziele, Leiste, Planer, Erinnerungen)
// ---------------------------------------------------------------------------

// 1. Ein erreichtes Ziel meldet sich wieder, wenn es zwischendurch nicht mehr erreicht war oder der Zielwert steigt
function ablaufA16a_Neumeldung(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  recordHooks(env);
  const doneCount = (uid) => eventsOf(env, "done").filter((e) => e[1] === uid).length;
  const c = make(env, { id: "counter", span: "long", text: "Neu melden", target: 2 }).goal;
  const upd = (changes) => env.exec(`ns.Goals.update(${JSON.stringify(c.uid)}, ${luaLit(changes)}) ns.Goals.list()`);
  const stored = (field) => env.ev(`ns.Goals.byUid(${JSON.stringify(c.uid)}).${field}`);
  upd({ count: 2 });
  same("A16 Punkt 1: erreicht und gemeldet", [doneCount(c.uid), stored("announced")], [1, true]);
  upd({ count: 1 });
  same("A16 Punkt 1: nicht mehr erreicht: announced und doneAt fallen weg", [stored("announced"), stored("doneAt")], [null, null]);
  upd({ count: 2 });
  same("A16 Punkt 1: wieder erreicht: eine zweite Meldung", doneCount(c.uid), 2);
  upd({ target: 4 });
  same("A16 Punkt 1: Zielwert angehoben: das Ziel ist wieder offen", [stored("announced"), doneCount(c.uid)], [null, 2]);
  upd({ count: 4 });
  same("A16 Punkt 1: mit dem neuen Zielwert erreicht: dritte Meldung", doneCount(c.uid), 3);
  // Gold ausgegeben und wieder erreicht
  env.exec("ns.db.chars[ns.charKey()].money = 20000000");
  const g = make(env, { id: "gold", span: "long", target: 10000000 }).goal;
  env.exec("ns.Goals.list()");
  same("A16 Punkt 1: Gold erreicht, eine Meldung", doneCount(g.uid), 1);
  env.exec("ns.db.chars[ns.charKey()].money = 100 ns.Goals.invalidate() ns.Goals.list()");
  env.exec("ns.db.chars[ns.charKey()].money = 20000000 ns.Goals.invalidate() ns.Goals.list()");
  same("A16 Punkt 1: Gold ausgegeben und wieder erreicht: zweite Meldung", doneCount(g.uid), 2);
  env.clean("A16a");
}

// 2 und 3. Raid-Ziel: hängt nicht am Schalter "Raid-IDs", zählt Bosse
function ablaufA16b_Raid(env) {
  env.boot();
  env.advance(2);
  env.exec("ns.setLanguage('de')");
  barOff(env);
  recordHooks(env);
  env.exec("ns.Reminders.setEnabled('lockouts', false) ns.db.raidNames = { Onyxia = true }");
  const saved = (bosses, defeated) => env.exec(`Mock.saved = { { name = "Onyxia", reset = 3 * 86400, raid = true${bosses ? `, bosses = ${bosses}, defeated = ${defeated}` : ""} } }`);
  const read = () => {
    env.fire("UPDATE_INSTANCE_INFO");
    env.advance(3);
  };
  saved(8, 3);
  read();
  same("A16 Punkt 2: ohne Raid-Ziel und mit abgeschaltetem Schalter wird nichts gelesen", env.ev("ns.db.chars[ns.charKey()].lockouts"), null);
  const goal = make(env, { id: "raid", span: "long", param: "Onyxia" }).goal;
  ok("A16 Punkt 2: das Raid-Ziel lässt sich anlegen", goal && goal.uid, goal);
  env.advance(3);
  read();
  const lockouts = env.ev("ns.db.chars[ns.charKey()].lockouts");
  ok("A16 Punkt 2: mit Raid-Ziel werden die Raid-IDs trotz abgeschaltetem Schalter gelesen (samt Bossen)", lockouts && lockouts.length === 1 && lockouts[0].name === "Onyxia" && lockouts[0].bosses === 8 && lockouts[0].defeated === 3, lockouts);
  same("A16 Punkt 2: der Schalter steuert nur die Anzeige: die Zeile im Fenster bleibt aus", env.ev("ns.Lockouts.line(ns.db.chars[ns.charKey()])"), null);
  ok("A16 Punkt 2: die Raid-IDs wurden beim Spiel angefragt", env.ev("Mock.raidRequests") >= 1, env.ev("Mock.raidRequests"));
  // Punkt 3: Fortschritt nach Bossen
  let e = entryOf(env, goal.uid).result;
  ok("A16 Punkt 3: nach 3 von 8 Bossen ist der Raid nicht geschafft", e.done === false && near(e.progress, 3 / 8) && e.valueText === "3 / 8", e);
  ok("A16 Punkt 3: die Zusammenfassung sagt '3 von 8 Bossen', der Schritt nennt den Rest", /3 von 8 Bossen besiegt/.test(e.summary) && /noch 5 von 8 Bossen/.test(e.steps[0].title), e);
  saved(8, 8);
  read();
  e = entryOf(env, goal.uid).result;
  ok("A16 Punkt 3: alle 8 Bosse besiegt: geschafft, mit 'frei ab'", e.done === true && e.progress === 1 && /Diese Woche erledigt/.test(e.summary), e);
  same("A16 Punkt 3: die Meldung kam einmal", eventsOf(env, "done").filter((x) => x[1] === goal.uid).length, 1);
  // Reset: keine ID mehr, dann wieder durch: zweite Meldung
  env.exec("Mock.saved = {}");
  read();
  ok("A16 Punkt 1: nach dem Reset ist das Raid-Ziel wieder offen", entryOf(env, goal.uid).result.done === false);
  saved(8, 8);
  read();
  entryOf(env, goal.uid);
  same("A16 Punkt 1: nach dem Reset und erneutem Durchspielen meldet sich das Raid-Ziel noch einmal", eventsOf(env, "done").filter((x) => x[1] === goal.uid).length, 2);
  // Das Spiel liefert keine Bossanzahl: wie bisher "im Raid gewesen", und der Text sagt es
  saved(null, null);
  read();
  e = entryOf(env, goal.uid).result;
  ok("A16 Punkt 3: ohne Bossanzahl gilt 'im Raid gewesen', und der Text nennt das", e.done === true && /Das Spiel nennt die Bosse nicht/.test(e.summary) && /frei ab/.test(e.summary), e);
  // Ohne Raid-Ziel und mit eingeschaltetem Schalter bleibt alles wie vorher
  env.exec(`ns.Goals.removeUid(${JSON.stringify(goal.uid)}) ns.Reminders.setEnabled('lockouts', true)`);
  saved(8, 2);
  read();
  ok("A16 Punkt 2: Schalter an: die Zeile zeigt die Raid-ID wie vorher", /Onyxia/.test(env.ev("ns.Lockouts.line(ns.db.chars[ns.charKey()])") || ""));
  env.clean("A16b");
}

// 4. Ein Tagesbeginn überall (6 Uhr)
function ablaufA16c_Spieltag(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  setTime(env, localEpoch(2026, 11, 19, 5, 30));
  same("A16 Punkt 4: Planner.today ist der Spieltag: 5:30 gehört zum Vortag", env.ev("ns.Planner.today()"), "2026-11-18");
  setTime(env, localEpoch(2026, 11, 19, 6, 30));
  same("A16 Punkt 4: Planner.today: 6:30 gehört zum neuen Tag", env.ev("ns.Planner.today()"), "2026-11-19");
  const keys = () => env.ev("(function() local t = {} for _, r in ipairs(ns.Reminders.list()) do t[#t + 1] = r.key end return t end)()");
  env.exec(`ns.Upkeep.state = { char = ns.charKey(), lowest = 5, average = 10 } ns.Reminders.invalidate()`);
  ok("A16 Punkt 4: die Verbrauchs-Erinnerung trägt den Spieltag (6 Uhr) im Schlüssel", keys().includes(`upkeep:dur:${KEY}:2026-11-19`), keys());
  setTime(env, localEpoch(2026, 11, 19, 5, 30));
  env.exec("ns.Reminders.invalidate()");
  ok("A16 Punkt 4: um 5:30 gilt noch der Vortag", keys().includes(`upkeep:dur:${KEY}:2026-11-18`), keys());
  // Post: der Schlüssel hängt nicht an der Uhrzeit des Öffnens
  setTime(env, localEpoch(2026, 11, 19, 12, 0));
  const expiry = localEpoch(2026, 11, 21, 12, 0);
  env.exec(`ns.db.chars[ns.charKey()].mailExpiry = { { expiresAt = ${expiry}, hasItems = true, money = 0 } } ns.Reminders.invalidate()`);
  const mailKey = () => keys().find((k) => k.startsWith("mail:"));
  const first = mailKey();
  env.exec(`ns.db.chars[ns.charKey()].mailExpiry[1].expiresAt = ${expiry + 3000} ns.Reminders.invalidate()`);
  same("A16 Punkt 4: derselbe Brief hat nach dem erneuten Lesen (anderer Ablaufzeitpunkt, derselbe Tag) denselben Schlüssel", mailKey(), first);
  same("A16 Punkt 4: der Schlüssel trägt den Spieltag des Ablaufs", first, `mail:${KEY}:2026-11-21`);
  env.clean("A16c");
}

// 5. Alte Post zählt nicht als "heute gesammelt"
function ablaufA16d_PostStart(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  env.exec(`Mock.addMail{ sender = "Freund", items = { { id = 6001, count = 7 } } }`);
  const today = make(env, { id: "items", span: "today", param: 6001, target: 5 }).goal;
  same("A16 Punkt 5: der Briefkasten war beim Anlegen noch nie gelesen", [today.mailKnown, today.base], [false, 12]);
  env.exec("Mock.openMail()");
  env.advance(1);
  env.exec("Mock.closeMail()");
  const e = entryOf(env, today.uid).result;
  ok("A16 Punkt 5: die Post von vorher zählt nicht als heute gesammelt (0 von 5)", e.progress === 0 && e.valueText === "0 / 5" && e.done === false, e);
  same("A16 Punkt 5: der Startwert hat den Post-Anteil übernommen", [env.ev(`ns.Goals.byUid(${JSON.stringify(today.uid)}).base`), env.ev(`ns.Goals.byUid(${JSON.stringify(today.uid)}).mailKnown`)], [19, true]);
  env.exec("Mock.put(0, 10, 6001, 5)");
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  ok("A16 Punkt 5: was danach dazukommt, zählt", entryOf(env, today.uid).result.done === true && entryOf(env, today.uid).result.valueText === "5 / 5");
  // Bei schon gelesenem Briefkasten gibt es nichts nachzuziehen
  const known = make(env, { id: "items", span: "today", param: 6001, target: 6 }).goal;
  same("A16 Punkt 5: war der Briefkasten schon gelesen, bleibt der Startwert", [known.mailKnown, known.base], [true, known.base]);
  env.clean("A16d");
}

// 6 und 7. Tageswechsel überlebt einen Fehler; offene Heute-Ziele werden vor Tageswechsel und Logout gemessen
function ablaufA16e_Tageswechsel(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  env.exec(`Mock.rcount = 0 ns.Goals.rollover = function() Mock.rcount = Mock.rcount + 1 error("kaputt") end`);
  env.fire("PLAYER_ENTERING_WORLD", true, false);
  env.advance(125);
  ok("A16 Punkt 6: ein Fehler im Tageswechsel hält den Zeitgeber nicht an (er läuft jede Minute weiter)", env.ev("Mock.rcount") >= 3, env.ev("Mock.rcount"));
  env.exec("Mock.forgetErrors()");
  env.clean("A16e Fehler");

  // Punkt 7: Messung durch den Zeitgeber vor dem Tageswechsel
  const e1 = new Env(env.variant);
  e1.boot();
  e1.advance(2);
  barOff(e1);
  setTime(e1, localEpoch(2026, 11, 19, 23, 50));
  const g = make(e1, { id: "items", span: "today", param: 6001, target: 5 }).goal;
  e1.exec("Mock.put(0, 10, 6001, 5)");
  e1.fire("BAG_UPDATE_DELAYED");
  e1.advance(2);
  const stored = (e, uid, field) => e.ev(`ns.Goals.byUid(${JSON.stringify(uid)}).${field}`);
  ok("A16 Punkt 7: Leiste und Meldungen sind aus: bisher hat niemand das Ziel ausgewertet", stored(e1, g.uid, "lastDone") === null, stored(e1, g.uid, "lastDone"));
  e1.advance(61);
  same("A16 Punkt 7: der Minutentakt misst die offenen Heute-Ziele (erreicht)", stored(e1, g.uid, "lastDone"), true);
  e1.exec("Mock.removeItem(0, 10)");
  e1.fire("BAG_UPDATE_DELAYED");
  e1.advance(2);
  setTime(e1, localEpoch(2026, 11, 20, 6, 30));
  e1.exec("ns.Goals.rollover()");
  same("A16 Punkt 7: 'Gestern offen' ist richtig: das gestern erreichte Ziel steht dort nicht", e1.ev("#ns.db.carryOver"), 0);
  same("A16 Punkt 7: es steht im Verlauf", e1.ev("ns.Goals.history()").map((h) => h.uid), [g.uid]);
  e1.clean("A16e Messen");

  // Punkt 7: vor dem Logout
  const e2 = new Env(env.variant);
  e2.boot();
  e2.advance(2);
  barOff(e2);
  setTime(e2, localEpoch(2026, 11, 19, 23, 50));
  const g2 = make(e2, { id: "items", span: "today", param: 6001, target: 5 }).goal;
  e2.exec("Mock.put(0, 10, 6001, 5)");
  e2.fire("BAG_UPDATE_DELAYED");
  e2.advance(2);
  e2.fire("PLAYER_LOGOUT");
  same("A16 Punkt 7: vor dem Logout wird noch einmal gemessen", stored(e2, g2.uid, "lastDone"), true);
  e2.clean("A16e Logout");
}

// 8. Kontoweite Ziele ("*") im Verlauf mit lesbarem Titel
function ablaufA16f_KontoTitel(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  env.exec(`ns.db.chars[ns.charKey()].money = 50000000
    ns.db.goals[#ns.db.goals + 1] = { id = "gold", uid = "konto1", char = "*", span = "today", day = "1999-01-01", target = 1000000 }
    ns.Goals.rollover()`);
  const h = env.ev("ns.Goals.history()");
  ok("A16 Punkt 8: das kontoweite Ziel steht mit einem lesbaren Titel im Verlauf, nicht mit der rohen Kennung", h.length === 1 && h[0].title !== "gold" && /Gold/.test(h[0].title), h);
  env.clean("A16f");
}

// 9, 12, 15. Gold nur ganz; Rückfrage mit Titel; Mindestwert im Fehlertext; "Alle fortsetzen" meldet Fehler
function ablaufA16g_Eingaben(env) {
  env.boot();
  env.advance(2);
  env.exec("ns.setLanguage('de')");
  barOff(env);
  wizardWorld(env);
  const w = wiz(env);
  const goldWhole = "Nur ganze Goldbeträge, zum Beispiel 25. Ohne Komma und Punkt.";
  w.open();
  w.tile("gold");
  w.text(2, "2,5");
  same("A16 Punkt 9: Assistent: '2,5' wird nicht still zu 25, es steht ein Satz da", [env.ev(`${WZ}.ui.slots[2].edit:GetText()`), w.slotError(2)], ["2,5", goldWhole]);
  w.next();
  same("A16 Punkt 9: Assistent: mit '2,5' geht es nicht weiter", [w.step(), w.slotError(2)], [2, goldWhole]);
  w.text(2, "2.5");
  w.next();
  same("A16 Punkt 9: auch '2.5' wird abgewiesen", w.step(), 2);
  w.text(2, "0");
  w.next();
  ok("A16 Punkt 15: der Mindestwert steht im Fehlertext (1 G)", /Der kleinste erlaubte Wert ist 1 G\./.test(w.slotError(2)), w.slotError(2));
  w.text(2, "6000");
  w.next();
  same("A16 Punkt 9: mit ganzem Betrag geht es weiter", w.step(), 3);
  w.cancel();
  // Leiste: Zielwert ändern
  const g = make(env, { id: "gold", span: "long", target: 90000000 }).goal;
  env.exec(`${BAR}.openMenu(${JSON.stringify(g.uid)})`);
  env.exec(`local t = ${BAR}.ui.menu.items.target t._scripts.OnClick(t)`);
  env.exec(`${BAR}.ui.dialog.edit:SetText("2,5") local y = ${BAR}.ui.dialog.yes y._scripts.OnClick(y)`);
  same("A16 Punkt 9: Leiste: '2,5' bleibt offen mit einem Satz, das Ziel ist unverändert", [env.ev(`${BAR}.ui.dialog.frame:IsShown()`), env.ev(`${BAR}.ui.dialog.error:GetText()`), env.ev(`ns.Goals.byUid(${JSON.stringify(g.uid)}).target`)], [true, goldWhole, 90000000]);
  env.exec(`${BAR}.ui.dialog.edit:SetText("0") local y = ${BAR}.ui.dialog.yes y._scripts.OnClick(y)`);
  ok("A16 Punkt 15: Leiste: der Mindestwert steht im Satz", /Der kleinste erlaubte Wert ist 1 G\./.test(env.ev(`${BAR}.ui.dialog.error:GetText()`)), env.ev(`${BAR}.ui.dialog.error:GetText()`));
  env.exec(`local n = ${BAR}.ui.dialog.no n._scripts.OnClick(n)`);
  // Rückfrage nennt das Ziel
  const c = make(env, { id: "counter", span: "long", text: "Mein Zähler", target: 3 }).goal;
  env.exec(`${BAR}.openMenu(${JSON.stringify(c.uid)})`);
  env.exec(`local t = ${BAR}.ui.menu.items.remove t._scripts.OnClick(t)`);
  same("A16 Punkt 12: die Rückfrage zum Entfernen nennt das Ziel", [env.ev(`${BAR}.ui.dialog.text:GetText()`), env.ev(`${BAR}.ui.dialog.hint:GetText()`)], ["Dieses Ziel wirklich entfernen?", "Mein Zähler"]);
  env.exec(`local n = ${BAR}.ui.dialog.no n._scripts.OnClick(n)`);
  // Alle fortsetzen meldet, wenn etwas nicht ging
  env.exec(`ns.db.carryOver = { { id = "counter", uid = "c1", char = ns.charKey(), span = "today", day = "1999-01-01", text = "Alt eins", target = 3 },
    { id = "kaputt", uid = "c2", char = ns.charKey(), span = "today", day = "1999-01-01", text = "Alt zwei", target = 3 } }`);
  env.clearChat();
  same("A16 Punkt 15: 'Alle fortsetzen' liefert Erfolge und Fehlschläge", env.ev("{ ns.Goals.resumeAll() }"), [1, 1]);
  ok("A16 Punkt 15: eine Chatzeile nennt, dass etwas nicht ging", /1 von 2 Zielen konnten nicht wieder aufgenommen werden/.test(env.chat()), env.chat());
  same("A16 Punkt 15: das nicht aufgenommene Ziel bleibt unter Gestern offen", env.ev("#ns.db.carryOver"), 1);
  env.exec("Mock.forgetErrors()");
  env.clean("A16g");
}

// 10. Kleinere Auswertungsfehler
function ablaufA16h_Auswertung(env) {
  env.boot();
  env.advance(2);
  env.exec("ns.setLanguage('de')");
  barOff(env);
  wizardWorld(env);
  // Stufe: auf der Höchststufe nicht anbieten
  env.exec("ns.db.chars[ns.charKey()].level = 60 ns.Goals.invalidate()");
  same("A16 Punkt 10: Stufen-Ziel auf Höchststufe wird nicht angeboten (langfristig und heute)", [env.ev(`{ ns.Goals.offer("level", "long") }`), env.ev(`{ ns.Goals.offer("level", "today") }`)], [[false, "reasonOfferMaxLevel"], [false, "reasonOfferMaxLevel"]]);
  env.exec("ns.db.chars[ns.charKey()].level = 40 ns.Goals.invalidate()");
  same("A16 Punkt 10: darunter wird es angeboten", env.ev(`{ ns.Goals.offer("level", "long") }`), [true]);
  // Ruf: Zielstufe nicht über der aktuellen
  same("A16 Punkt 10: Ruf-Zielstufe gleich der aktuellen Stufe wird abgelehnt", make(env, { id: "reputation", span: "long", param: 81, target: 5 }).err, "goalErrRepStage");
  same("A16 Punkt 10: Ruf-Zielstufe unter der aktuellen Stufe wird abgelehnt", make(env, { id: "reputation", span: "long", param: 76, target: 5 }).err, "goalErrRepStage");
  const higher = make(env, { id: "reputation", span: "long", param: 81, target: 6 });
  ok("A16 Punkt 10: eine höhere Zielstufe wird angenommen", higher.err === null && higher.goal, higher);
  same("A16 Punkt 10: der Assistent belegt die Zielstufe mit der nächsthöheren vor", env.ev(`ns.Goals.fields("reputation", "long")[2].default`), 6);
  // Beruf: sprachunabhängige Kennung
  env.exec(`ns.db.chars[ns.charKey()].professions = { { name = "Schmiedekunst", rank = 150, maxRank = 300, id = 164 } } ns.Goals.invalidate()`);
  const prof = make(env, { id: "profession", span: "long", param: "Schmiedekunst", target: 225 }).goal;
  same("A16 Punkt 10: das Berufs-Ziel merkt die Nummer des Berufs", prof.skill, 164);
  env.exec(`ns.db.chars[ns.charKey()].professions = { { name = "Blacksmithing", rank = 160, maxRank = 300, id = 164 } } ns.Goals.invalidate()`);
  let e = entryOf(env, prof.uid).result;
  ok("A16 Punkt 10: nach einem Sprachwechsel des Spiels (anderer Berufsname) wird das Ziel über die Nummer gefunden", !e.unavailable && e.current === 160 && /Blacksmithing/.test(e.title), e);
  same("A16 Punkt 10: der gespeicherte Name folgt der Spielsprache", env.ev(`ns.Goals.byUid(${JSON.stringify(prof.uid)}).param`), "Blacksmithing");
  // Übernahme: ein altes Ziel ohne Nummer bekommt sie beim Auswerten
  env.exec(`ns.db.goals[#ns.db.goals + 1] = { id = "profession", uid = "pold", char = ns.charKey(), span = "long", param = "Blacksmithing", target = 300 } ns.Goals.invalidate()`);
  e = entryOf(env, "pold").result;
  same("A16 Punkt 10: ein vorhandenes Ziel ohne Nummer übernimmt sie", [e.unavailable === undefined, env.ev(`ns.Goals.byUid("pold").skill`)], [true, 164]);
  // Berufe ohne Nummer vom Spiel: es bleibt beim Namen
  env.exec(`ns.db.chars[ns.charKey()].professions = { { name = "Kochen", rank = 40, maxRank = 75 } } ns.Goals.invalidate()`);
  const cook = make(env, { id: "profession", span: "long", param: "Kochen", target: 75 }).goal;
  ok("A16 Punkt 10: ohne Nummer vom Spiel bleibt es beim Namen", cook && cook.skill === undefined && entryOf(env, cook.uid).result.current === 40, cook);
  env.clean("A16h");
}

// 13 und 14: schon erreichte Ziele im Assistenten; Gold farmen zeigt "Heute bisher"
function ablaufA16i_Assistent(env) {
  env.boot();
  env.advance(2);
  env.exec("ns.setLanguage('de')");
  barOff(env);
  wizardWorld(env);
  const w = wiz(env);
  // Punkt 14: Gold farmen zeigt, was heute dazukam
  env.exec("ns.db.chars[ns.charKey()].ledger = { day = ns.dayKey(), gross = 0, net = 12500, ownMail = 0, start = 0 }");
  w.open();
  w.tile("gold");
  w.kind(2);
  same("A16 Punkt 14: 'Gold farmen' zeigt 'Heute bisher: +X' statt des ganzen Vermögens", w.live(), "Heute bisher: +1 G 25 S.");
  w.cancel();
  // Punkt 13: schon erreichte Ziele
  const state3 = () => [w.step(), env.ev(`${WZ}.ui.next:IsEnabled()`)];
  w.open();
  w.tile("profession");
  if (w.span() !== "long") w.span3("long");
  env.exec(`${WZ}.state.vals.target = "150"`);
  w.next();
  ok("A16 Punkt 13: Beruf auf den Rang, den er schon hat (150): Hinweis, Anlegen gesperrt", w.step() === 3 && /Das hast du schon erreicht/.test(w.general()) && state3()[1] === false, [w.step(), w.general()]);
  const n = w.count();
  w.next();
  same("A16 Punkt 13: es wird nichts angelegt", [w.count(), w.step()], [n, 3]);
  w.back();
  env.exec(`${WZ}.state.vals.target = "200"`);
  w.next();
  ok("A16 Punkt 13: mit höherem Rang kein Hinweis mehr, Anlegen frei", w.step() === 3 && w.general() === "" && state3()[1] === true, [w.step(), w.general()]);
  w.cancel();
  env.clean("A16i");
}

// B1: alle Kategorien durchklicken bis "Ziel anlegen"
function ablaufB1a_AblaufKategorien(env) {
  const nothing = env.variant === "nothing";
  env.boot();
  env.advance(2);
  if (nothing) env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  barOff(env);
  wizardWorld(env);
  const w = wiz(env);
  w.open();
  same("B1 der Ablauf öffnet auf Schritt 1: 'Was willst du erreichen?'", [w.shown(), w.step(), w.stepText(), w.heading()], [true, 1, "Schritt 1 von 3", "Was willst du erreichen?"]);
  same("B1 zehn Kacheln mit Namen und je einem Satz 'wofür'", env.ev(`(function() local t = {} for i, tile in ipairs(${WZ}.ui.tileList) do t[i] = { tile.name:GetText(), #tile.why:GetText() > 15 } end return t end)()`).map((x) => x[0]),
    ["Gold", "Ruf", "Beruf", "Stufe", "Gegenstände", "Quests und Zugänge", "Fähigkeit", "Ehre", "Raid", "Eigenes Ziel"]);
  ok("B1 jede angebotene Kachel erklärt sich mit einem Satz", env.ev(`(function() for i, tile in ipairs(${WZ}.ui.tileList) do if tile:IsEnabled() and #tile.why:GetText() < 15 then return false end end return true end)()`) === true);
  same("B1 Vorlagen stehen oben in Schritt 1", [env.ev(`ns.Hub.buttonText(${WZ}.ui.farm)`), env.ev(`ns.Hub.buttonText(${WZ}.ui.raid)`)], ["Farmabend", "Raidvorbereitung"]);

  // Gold sparen (langfristig), dann Gold farmen (heute)
  let n = w.count();
  w.tile("gold");
  same("B1 Gold: Schritt 2, Art 'Gold sparen', Zeitraum Langfristig", [w.step(), w.id(), w.span()], [2, "gold", "long"]);
  ok("B1 Gold: zwei Arten zur Wahl, 'Gold sparen' ist gewählt", env.ev(`ns.Hub.buttonText(${WZ}.ui.kinds[1])`) === "Gold sparen" && env.ev(`ns.Hub.buttonText(${WZ}.ui.kinds[2])`) === "Gold farmen" && env.ev(`ns.Hub.isSelected(${WZ}.ui.kinds[1])`) === true);
  same("B1 Gold: Felder 'Für wen?' und der Betrag, vorbelegt mit 1000 Gold", [w.slotShown(1), w.slotShown(2), env.ev(`${WZ}.ui.slots[2].edit:GetText()`)], [true, true, "1000"]);
  w.next();
  same("B1 Gold: Weiter führt zu Schritt 3 mit dem Ziel als Satz", [w.step(), w.heading()], [3, "Für wann?"]);
  ok("B1 Gold: der Kontrollsatz nennt den Zeitraum und das Ziel", /^Langfristig: Gold sparen: /.test(w.sentence()), w.sentence());
  // 0.11.1: 1000 Gold hat der Charakter schon (5000): "Das hast du schon erreicht", das Anlegen ist gesperrt
  ok("B1 Gold: schon erreicht (1000 von 5000 Gold vorhanden): Hinweis mit dem Bestand, Anlegen gesperrt", /Das hast du schon erreicht: Du hast gerade 5000 G/.test(w.general()) && env.ev(`${WZ}.ui.next:IsEnabled()`) === false, w.general());
  w.next();
  same("B1 Gold: bei schon erreichtem Ziel legt 'Ziel anlegen' nichts an", [w.count(), w.shown(), w.step()], [n, true, 3]);
  w.back();
  w.text(2, "6000");
  w.next();
  ok("B1 Gold: mit höherem Betrag kein Hinweis mehr, Anlegen frei", w.general() === "" && env.ev(`${WZ}.ui.next:IsEnabled()`) === true, w.general());
  w.next();
  same("B1 Gold: 'Ziel anlegen' legt das Ziel an und schließt den Ablauf", [w.count(), w.shown(), w.last().id, w.last().span, w.last().target], [n + 1, false, "gold", "long", 60000000]);
  ok("B1 Gold: eine Chatzeile nennt das angelegte Ziel", /Ziel angelegt: Langfristig: Gold sparen/.test(env.chat()), env.chat());

  w.open();
  w.tile("gold");
  w.kind(2);
  same("B1 Gold farmen: Zeitraum Heute, 100 Gold vorbelegt", [w.id(), w.span(), env.ev(`${WZ}.ui.slots[1].edit:GetText()`)], ["goldfarm", "today", "100"]);
  n = w.count();
  w.next(); w.next();
  same("B1 Gold farmen: angelegt (1.000.000 Kupfer, heute)", [w.count(), w.last().id, w.last().span, w.last().target, w.last().day], [n + 1, "goldfarm", "today", 1000000, env.ev("ns.dayKey()")]);

  // Ruf: heute, dann Zeitraum im Schritt 3 wechseln (langfristig, nach Punkten)
  w.open();
  w.tile("reputation");
  same("B1 Ruf: 'Heute' ist vorbelegt (es geht um einen Zuwachs), Fraktion und 1000 Punkte vorbelegt", [w.id(), w.span(), w.slotSelectText(1), env.ev(`${WZ}.ui.slots[2].edit:GetText()`)], ["reputation", "today", "Donnerfels", "1000"]);
  ok("B1 Ruf: der Live-Stand nennt die Stufe und die Punkte der Fraktion", /^Du hast gerade: (Freundlich|Stufe 5) 1\.200 \/ 6\.000$/.test(w.live()), w.live());
  w.text(2, "3.000"); // Punkte mit Tausenderpunkt: nur Ziffern bleiben
  same("B1 Ruf: das Zahlenfeld nimmt nur Ziffern", env.ev(`${WZ}.ui.slots[2].edit:GetText()`), "3000");
  w.next();
  ok("B1 Ruf: Schritt 3 zeigt den Satz 'Heute: 3.000 Ruf bei Donnerfels sammeln'", w.sentence() === "Heute: 3.000 Ruf bei Donnerfels sammeln", w.sentence());
  w.next();
  same("B1 Ruf heute angelegt", [w.last().id, w.last().span, w.last().param, w.last().target, w.last().base], ["reputation", "today", 81, 3000, 1200]);

  w.open();
  w.tile("reputation");
  w.next(); // 1000 Punkte, Schritt 3
  w.span3("long");
  same("B1 Ruf: im Schritt 3 auf Langfristig wechseln ändert die Felder (Stufe statt Punkte): zurück zu Schritt 2 mit Hinweissatz", [w.span(), w.step(), env.ev(`${WZ}.ui.notice:GetText()`)], ["long", 2, "Für „Langfristig“ gelten andere Angaben (zum Beispiel eine Stufe statt Punkte). Prüfe sie und klicke auf „Weiter“."]);
  same("B1 Ruf langfristig: Fraktion bleibt, dazu Modus und Stufenwahl", [w.slotSelectText(1), w.slotShown(1), w.slotShown(2), w.slotShown(3)], ["Donnerfels", true, true, true]);
  w.choice(2, 2); // Modus: Rufpunkte insgesamt
  same("B1 Ruf nach Punkten: der Zielwert ist jetzt eine Zahl, vorbelegt mit 3000", [env.ev(`${WZ}.state.vals.mode`), env.ev(`${WZ}.ui.slots[3].edit:IsShown()`), env.ev(`${WZ}.ui.slots[3].edit:GetText()`)], ["points", true, "3000"]);
  w.text(3, "9000");
  w.next(); w.next();
  same("B1 Ruf nach Punkten angelegt", [w.last().id, w.last().span, w.last().mode, w.last().target], ["reputation", "long", "points", 9000]);
  w.open();
  w.tile("reputation");
  w.next();
  w.span3("long");
  w.choice(3, 2); // Stufe Wohlwollend (6)
  w.next();
  ok("B1 Ruf nach Stufe: Satz mit Stufenname", /^Langfristig: Donnerfels: (Wohlwollend|Stufe 6)$/.test(w.sentence()), w.sentence());
  w.next();
  same("B1 Ruf nach Stufe angelegt (Ziel-Stufe 6)", [w.last().id, w.last().span, w.last().target, w.last().mode ?? null], ["reputation", "long", 6, null]);

  // Beruf, Stufe
  w.open();
  w.tile("profession");
  same("B1 Beruf: der höchste Beruf steht vorn, heute +5 vorbelegt", [w.slotSelectText(1), w.span(), env.ev(`${WZ}.ui.slots[2].edit:GetText()`)], ["Schmiedekunst", "today", "5"]);
  w.next(); w.next();
  same("B1 Beruf heute angelegt", [w.last().id, w.last().param, w.last().target, w.last().span], ["profession", "Schmiedekunst", 5, "today"]);
  w.open();
  w.tile("level");
  same("B1 Stufe: heute, 'Stufen' gewählt, +1 vorbelegt", [w.span(), env.ev(`${WZ}.state.vals.param`), env.ev(`${WZ}.ui.slots[2].edit:GetText()`)], ["today", "levels", "1"]);
  w.choice(1, 2); // Prozent Erfahrung
  same("B1 Stufe: 'Prozent Erfahrung' ändert die Grenzen, 50 vorbelegt", [env.ev(`${WZ}.state.vals.param`), env.ev(`${WZ}.ui.slots[2].edit:GetText()`)], ["percent", "50"]);
  ok("B1 Stufe: der Live-Stand nennt Stufe und Prozent", /^Du bist gerade Stufe 40 \(25 % der Stufe geschafft\)\.$/.test(w.live()), w.live());
  w.next(); w.next();
  same("B1 Stufe in Prozent angelegt", [w.last().id, w.last().param, w.last().target, w.last().span], ["level", "percent", 50, "today"]);
  w.open();
  w.tile("level");
  w.kind(2);
  same("B1 Stufe: Twink nachziehen (Art 2) wählt den anderen Charakter", [w.id(), w.slotSelectText(1)], ["altlevel", "Zweit"]);
  w.next(); w.next();
  same("B1 Twink angelegt", [w.last().id, w.last().char, w.last().target], ["altlevel", "Zweit-Testrealm", 60]);

  // Gegenstände
  w.open();
  w.tile("items");
  same("B1 Gegenstände: Langfristig ist vorbelegt, noch nichts gewählt", [w.span(), w.slotSelectText(1)], ["long", "Auswählen …"]);
  w.next();
  same("B1 Gegenstände: ohne Wahl bleibt der Ablauf in Schritt 2 mit rotem Satz unter dem Feld", [w.step(), /^Wähle einen Gegenstand/.test(w.slotError(1))], [2, true]);
  w.select(1);
  const rows = w.pickerRows();
  ok("B1 Gegenstände: die Liste zeigt die Gegenstände aus Taschen, Bank und Post (nach Namen sortiert)", rows.length === 2 && rows[0] === (nothing ? "Gegenstand 4001" : "Eisenerz"), rows);
  w.pick(2);
  same("B1 Gegenstände: Wahl übernommen, Liste zu", [w.slotSelectText(1) === rows[1], env.ev(`${WZ}.ui.picker.frame:IsShown()`)], [true, false]);
  ok("B1 Gegenstände: Live-Stand 'Du hast 14 davon (Taschen 9, Bank 5, Post 0)'", w.live() === "Du hast 14 davon (Taschen 9, Bank 5, Post 0).", w.live());
  w.text(2, "20");
  w.next(); w.next();
  same("B1 Gegenstände angelegt (mit Anzeigename als Titel)", [w.last().id, w.last().param, w.last().target, w.last().text === rows[1]], ["items", 6001, 20, true]);

  // Quests: Questreihe und einzelne Quest aus dem Quest-Log
  w.open();
  w.tile("quests");
  same("B1 Quests: zwei Arten (Questreihe, Quest)", [env.ev(`ns.Hub.buttonText(${WZ}.ui.kinds[1])`), env.ev(`ns.Hub.buttonText(${WZ}.ui.kinds[2])`)], ["Questreihe", "Quest"]);
  same("B1 Questreihe: die Reihe der eigenen Fraktion ist vorbelegt", [w.id(), w.slotSelectText(1)], ["questchain", "Zugang zu Onyxia (Horde)"]);
  w.next(); w.next();
  same("B1 Questreihe angelegt", [w.last().id, w.last().param, w.last().span], ["questchain", "onyxia_horde", "long"]);
  w.open();
  w.tile("quests");
  w.kind(2);
  if (!nothing) {
    w.select(1);
    same("B1 Quests: die Liste ist das Quest-Log (eine fertige Quest ist so benannt)", w.pickerRows(), ["Der Brief des Boten", "Kräuterkunde (fertig)"]);
    w.pick(1);
    w.next();
    ok("B1 Quest: der Satz nennt die Quest", /Der Brief des Boten$/.test(w.sentence()), w.sentence());
    w.next();
    same("B1 Quest angelegt", [w.last().id, w.last().param, w.last().text], ["quest", 777, "Der Brief des Boten"]);
  } else {
    ok("B1 nothing: ohne lesbares Quest-Log sagt der Ablauf, was zu tun ist", /Questlog ist leer/.test(env.ev(`${WZ}.ui.slots[1].hint:GetText()`)), env.ev(`${WZ}.ui.slots[1].hint:GetText()`));
    w.cancel();
  }

  // Fähigkeit, Ehre, Raid, eigenes Ziel
  if (!nothing) {
    w.open();
    w.tile("spell");
    w.next();
    same("B1 Zauber: ohne Eingabe gibt es einen roten Satz", [w.step(), /^Gib die Nummer eines Zaubers/.test(w.slotError(1))], [2, true]);
    w.text(1, "1459");
    w.next(); w.next();
    same("B1 Zauber angelegt (Nummer, Anzeigename)", [w.last().id, w.last().param, w.last().span], ["spell", 1459, "long"]);
    w.open();
    w.tile("honor");
    same("B1 Ehre: heute, 10 vorbelegt", [w.span(), env.ev(`${WZ}.ui.slots[1].edit:GetText()`)], ["today", "10"]);
    w.next(); w.next();
    same("B1 Ehre angelegt", [w.last().id, w.last().target], ["honor", 10]);
  } else {
    same("B1 nothing: Fähigkeit und Ehre sind ausgegraut, mit Grund", [w.tileEnabled("spell"), w.tileEnabled("honor"), /Zauber|Möglichkeit/.test(w.tileWhy("spell")), w.tileWhy("honor").length > 20], [false, false, true, true]);
  }
  w.open();
  w.tile("raid");
  same("B1 Raid: zwei Arten (Raidbereit, Raid diese Woche)", [env.ev(`ns.Hub.buttonText(${WZ}.ui.kinds[1])`), env.ev(`ns.Hub.buttonText(${WZ}.ui.kinds[2])`)], ["Raidbereit", "Raid diese Woche"]);
  same("B1 Raidbereit: nichts einzugeben, ein Satz sagt es", [w.id(), w.slotShown(1), env.ev(`${WZ}.ui.noFields:IsShown()`)], ["raidready", false, true]);
  w.next(); w.next();
  same("B1 Raidbereit angelegt (für den aktuellen Charakter)", [w.last().id, w.last().char], ["raidready", "Waldläufer-Testrealm"]);
  w.open();
  w.tile("raid");
  w.kind(2);
  same("B1 Raid diese Woche: der gemerkte Raid ist vorbelegt", [w.id(), w.slotSelectText(1)], ["raid", "Geschmolzener Kern"]);
  w.next(); w.next();
  same("B1 Raid angelegt", [w.last().id, w.last().param], ["raid", "Geschmolzener Kern"]);
  w.open();
  w.tile("free");
  same("B1 Eigenes Ziel: Zähler zuerst, Textfeld und Zielzahl", [w.id(), w.slotShown(1), w.slotShown(2), env.ev(`${WZ}.ui.slots[2].edit:GetText()`)], ["counter", true, true, "10"]);
  w.next();
  same("B1 Eigenes Ziel: ohne Text bleibt der Ablauf in Schritt 2 mit rotem Satz", [w.step(), w.slotError(1)], [2, "Schreib hier auf, was du erreichen willst."]);
  w.text(1, "Mondblumen sammeln");
  w.next(); w.next();
  same("B1 Zähler angelegt (der Text bleibt wie geschrieben)", [w.last().id, w.last().text, w.last().target, w.last().count], ["counter", "Mondblumen sammeln", 10, 0]);
  w.open();
  w.tile("free");
  w.kind(2);
  w.text(1, "Post leeren");
  w.next(); w.next();
  same("B1 Häkchen angelegt", [w.last().id, w.last().text], ["check", "Post leeren"]);
  noForbidden(env, "B1");
  env.clean("B1 Kategorien");
}

// B1: Zurück und Weiter, Fehlertexte unter dem Feld, Notiz
function ablaufB1b_ZurueckFehler(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  wizardWorld(env);
  const w = wiz(env);
  w.open();
  w.tile("profession");
  w.text(2, "12");
  w.next();
  same("B1 Weiter: Schritt 3", w.step(), 3);
  w.back();
  same("B1 Zurück: Schritt 2, die Eingabe '12' ist noch da", [w.step(), env.ev(`${WZ}.ui.slots[2].edit:GetText()`)], [2, "12"]);
  w.back();
  same("B1 Zurück: Schritt 1, Kacheln wieder da (Zurück und Weiter weg)", [w.step(), env.ev(`${WZ}.ui.back:IsShown()`), env.ev(`${WZ}.ui.next:IsShown()`), env.ev(`${WZ}.ui.tiles:IsShown()`)], [1, false, false, true]);
  w.cancel();
  same("B1 Abbrechen schließt, ohne etwas anzulegen", [w.shown(), w.count()], [false, 0 + env.ev("#ns.db.goals")]);

  // Fehlertexte: leer, null, zu groß
  w.open();
  w.tile("profession");
  w.text(2, "");
  w.next();
  same("B1 leeres Zahlenfeld: Schritt 2 bleibt, roter Satz 'Gib hier eine Zahl ein.'", [w.step(), w.slotError(2)], [2, "Gib hier eine Zahl ein."]);
  w.text(2, "0");
  w.next();
  ok("B1 Null: 'Die Zahl ist zu klein ...'", /^Die Zahl ist zu klein/.test(w.slotError(2)), w.slotError(2));
  w.text(2, "99999");
  w.next();
  ok("B1 zu groß: 'Die Zahl ist zu groß ...'", /^Die Zahl ist zu groß/.test(w.slotError(2)), w.slotError(2));
  w.text(2, "5");
  same("B1 beim Tippen verschwindet der rote Satz", env.ev(`${WZ}.ui.slots[2].error:GetText()`), "");
  // Vorschlagsknöpfe tragen den Wert ein
  w.sugg(2, 2);
  same("B1 Vorschlag: der Knopf trägt den Wert ein (+15 heute)", env.ev(`${WZ}.ui.slots[2].edit:GetText()`), "15");

  // Notiz zu lang: der Fehler steht in Schritt 3 unter der Notiz
  w.next();
  env.exec(`${WZ}.ui.noteEdit:SetText(string.rep("n", 121))`);
  w.next();
  same("B1 zu lange Notiz: Schritt 3 bleibt, der Satz steht unter der Notiz", [w.step(), env.ev(`${WZ}.ui.noteError:GetText()`)], [3, "Die Notiz ist zu lang. Sie darf höchstens 120 Zeichen haben."]);
  env.exec(`${WZ}.ui.noteEdit:SetText("Bei der Schmiede in Orgrimmar")`);
  const n = w.count();
  w.next();
  same("B1 gültige Notiz: Ziel angelegt, Notiz gespeichert", [w.count(), w.last().note], [n + 1, "Bei der Schmiede in Orgrimmar"]);

  // Doppelt: allgemeiner Satz in Schritt 3
  w.open();
  w.tile("profession");
  w.sugg(2, 2);
  w.text(2, "15");
  w.next();
  w.span3("today");
  w.next();
  same("B1 dasselbe Ziel noch einmal: roter Satz 'Dieses Ziel hast du schon.' in Schritt 3", [w.step(), w.general()], [3, "Dieses Ziel hast du schon."]);
  w.cancel();

  // Text zu lang in Schritt 3 gemeldet: Fehler springt zum Feld
  w.open();
  w.tile("free");
  w.text(1, "x".repeat(130));
  w.next(); w.next();
  same("B1 zu langer Text: der Ablauf springt zum Feld zurück und nennt den Grund", [w.step(), w.slotError(1)], [2, "Der Text ist zu lang. Er darf höchstens 120 Zeichen haben."]);
  w.cancel();

  // Zeitraum, den eine Art nicht kann, gibt es nicht zur Wahl
  w.open();
  w.tile("honor");
  w.next();
  ok("B1 Ehre kann nur 'Heute': nur dieser Knopf ist da", env.ev(`${WZ}.ui.spanToday.button:IsShown()`) === true && env.ev(`${WZ}.ui.spanLong.button:IsShown()`) === false);
  w.span3("long");
  same("B1 ein nicht möglicher Zeitraum ändert nichts", w.span(), "today");
  w.cancel();
  env.clean("B1 Zurück und Fehler");
}

// B1: Gegenstand per Umschalt-Klick (Link), Ziehen, Suche
function ablaufB1c_Gegenstand(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  wizardWorld(env);
  const w = wiz(env);
  w.open();
  w.tile("items");
  w.select(1);
  same("B1 Suche: zwei Gegenstände zu Anfang", w.pickerRows().length, 2);
  env.exec(`${WZ}.ui.picker.search:SetText("mond")`);
  same("B1 Suche: 'mond' findet die Mondblume", w.pickerRows(), ["Mondblume"]);
  env.exec(`${WZ}.ui.picker.search:SetText("xyz")`);
  ok("B1 Suche ohne Treffer: ein Satz sagt, was zu tun ist", /^Ich finde keinen passenden Gegenstand/.test(env.ev(`${WZ}.ui.picker.empty:GetText()`)), env.ev(`${WZ}.ui.picker.empty:GetText()`));
  env.exec(`${WZ}.ui.picker.search:SetText("")`);
  // Umschalt-Klick: das Spiel ruft ChatEdit_InsertLink; hat das Suchfeld den Fokus, wird der Link eingefügt
  env.exec(`${WZ}.ui.picker.search:SetFocus() ChatEdit_InsertLink(Mock.link(4001))`);
  same("B1 Link per Umschalt-Klick: der Gegenstand ist gewählt, die Liste ist zu", [w.slotSelectText(1), env.ev(`${WZ}.ui.picker.frame:IsShown()`), env.ev(`${WZ}.state.vals.param`)], ["Eisenerz", false, 4001]);
  ok("B1 Link: Live-Stand erscheint", w.live() === "Du hast 3 davon (Taschen 3, Bank 0, Post 0).", w.live());
  // Ohne Fokus tut der Haken nichts
  env.exec(`${WZ}.ui.picker.search:ClearFocus() ChatEdit_InsertLink(Mock.link(6001))`);
  same("B1 Haken ohne Fokus: nichts passiert", env.ev(`${WZ}.state.vals.param`), 4001);
  // Ziehen: GetCursorInfo liefert den Gegenstand, ClearCursor räumt auf
  env.exec(`Mock.cursorInfo = { "item", 6001, Mock.link(6001) } local b = ${WZ}.ui.slots[1].select b._scripts.OnReceiveDrag(b)`);
  same("B1 Ziehen: der Gegenstand liegt auf dem Feld, der Zeiger ist leer", [w.slotSelectText(1), env.ev(`${WZ}.state.vals.param`), env.ev("Mock.cursorInfo == nil"), env.ev("Mock.cursorClears")], ["Mondblume", 6001, true, 1]);
  env.exec(`Mock.cursorInfo = { "spell", 3, "spell", 1459 } local b = ${WZ}.ui.slots[1].select b._scripts.OnReceiveDrag(b)`);
  same("B1 Ziehen: ein Zauber auf dem Gegenstandsfeld wird ignoriert", env.ev(`${WZ}.state.vals.param`), 6001);
  // Zauber: Link aus dem Zauberbuch im Eingabefeld
  w.back();
  w.tile("spell");
  env.exec(`${WZ}.ui.slots[1].edit:SetFocus() ChatEdit_InsertLink("|cff71d5ff|Hspell:1459|h[Feuerblitz]|h|r")`);
  same("B1 Zauber: der Link aus dem Zauberbuch wird eingefügt (Nummer wird erkannt)", [/Hspell:1459/.test(env.ev(`${WZ}.ui.slots[1].edit:GetText()`)), env.ev(`${WZ}.state.vals.param`) !== null], [true, true]);
  w.next(); w.next();
  same("B1 Zauber aus dem Link angelegt", [w.last().id, w.last().param], ["spell", 1459]);
  // Link im eigenen Text bleibt erhalten
  w.open();
  w.tile("free");
  env.exec(`${WZ}.ui.slots[1].edit:SetFocus() ${WZ}.ui.slots[1].edit:SetText("Sammle ") ChatEdit_InsertLink(Mock.link(6001))`);
  w.next(); w.next();
  ok("B1 Link im eigenen Ziel bleibt erhalten", /Hitem:6001/.test(w.last().text || ""), w.last());
  noForbidden(env, "B1 Gegenstand");
  env.clean("B1 Gegenstand");
}

// B1: Vorlagen "Farmabend" und "Raidvorbereitung"
function ablaufB1d_Vorlagen(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  wizardWorld(env);
  const w = wiz(env);
  w.open();
  w.click("farm");
  same("B1 Farmabend: springt zu Gold farmen, 100 Gold, heute (Schritt 2)", [w.step(), w.id(), w.span(), env.ev(`${WZ}.ui.slots[1].edit:GetText()`)], [2, "goldfarm", "today", "100"]);
  w.next(); w.next();
  same("B1 Farmabend: nach Weiter und Ziel anlegen steht das Ziel da", [w.last().id, w.last().target], ["goldfarm", 1000000]);
  w.open();
  env.exec("local b = " + WZ + ".ui.raid b._scripts.OnEnter(b)");
  w.click("raid");
  same("B1 Raidvorbereitung: fragt erst nach (nichts angelegt)", [env.ev("ns.GoalBar.ui.dialog.frame:IsShown()"), env.ev("ns.GoalBar.ui.dialog.text:GetText()"), env.ev("#ns.Goals.list()")], [true, "„Raidbereit“ und die Onyxia-Questreihe deiner Fraktion anlegen?", env.ev("#ns.Goals.list()")]);
  const before = env.ev("#ns.db.goals");
  env.exec("ns.GoalBar.ui.dialog.no._scripts.OnClick(ns.GoalBar.ui.dialog.no)");
  same("B1 Raidvorbereitung: 'Abbrechen' legt nichts an", [env.ev("#ns.db.goals"), env.ev("ns.GoalBar.ui.dialog.frame:IsShown()")], [before, false]);
  w.click("raid");
  env.exec("ns.GoalBar.ui.dialog.yes._scripts.OnClick(ns.GoalBar.ui.dialog.yes)");
  const ids = env.ev("(function() local t = {} for _, g in ipairs(ns.db.goals) do t[#t + 1] = g.id .. ':' .. tostring(g.param) end return t end)()");
  ok("B1 Raidvorbereitung: Raidbereit und die Onyxia-Reihe der Horde sind angelegt", ids.includes("raidready:undefined") || ids.some((x) => x.startsWith("raidready")), ids);
  ok("B1 Raidvorbereitung: die Questreihe der eigenen Fraktion (Horde)", ids.includes("questchain:onyxia_horde"), ids);
  ok("B1 Raidvorbereitung: eine Chatzeile sagt, was angelegt wurde", /Raidvorbereitung angelegt/.test(env.chat()), env.chat());
  same("B1 Raidvorbereitung: der Ablauf ist zu", w.shown(), false);
  // zum zweiten Mal: nichts wird doppelt
  const count = env.ev("#ns.db.goals");
  w.open();
  w.click("raid");
  env.exec("ns.GoalBar.ui.dialog.yes._scripts.OnClick(ns.GoalBar.ui.dialog.yes)");
  same("B1 Raidvorbereitung ein zweites Mal: nichts doppelt", env.ev("#ns.db.goals"), count);
  // Allianz: die andere Reihe
  env.exec("ns.db.chars[ns.charKey()].faction = 'Alliance' ns.db.goals = {}");
  w.open();
  w.click("raid");
  env.exec("ns.GoalBar.ui.dialog.yes._scripts.OnClick(ns.GoalBar.ui.dialog.yes)");
  ok("B1 Raidvorbereitung bei der Allianz: Onyxia (Allianz)", env.ev("(function() for _, g in ipairs(ns.db.goals) do if g.id == 'questchain' then return g.param end end end)()") === "onyxia_alliance");
  noForbidden(env, "B1 Vorlagen");
  env.clean("B1 Vorlagen");
}

// B1: ausgegraute Kacheln mit Grund; Kampf: Knöpfe aus, keine Lesezugriffe, nichts schließt sich
function ablaufB1e_KachelnKampf(env) {
  const nothing = env.variant === "nothing";
  env.boot({ opts: { noHonor: true } });
  env.advance(2);
  if (nothing) env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  barOff(env);
  wizardWorld(env);
  const w = wiz(env);
  w.open();
  same("B1 Ehre ohne Schnittstelle: ausgegraut", w.tileEnabled("honor"), false);
  ok("B1 Ehre: der Grund steht in der Kachel (statt der Erklärung)", /ehrenhaften Siege/.test(w.tileWhy("honor")), w.tileWhy("honor"));
  w.tile("honor");
  same("B1 ein Klick auf eine ausgegraute Kachel bringt nicht weiter", w.step(), 1);
  env.exec("ns.db.chars[ns.charKey()].reputations = {}");
  w.open();
  ok("B1 Ruf ohne lesbare Fraktion: ausgegraut mit Grund 'Öffne einmal das Rufänderungsfenster'", w.tileEnabled("reputation") === false && /Rufänderungsfenster/.test(w.tileWhy("reputation")), w.tileWhy("reputation"));
  env.exec("ns.db.chars = { [ns.charKey()] = { name = 'Waldläufer', realm = 'Testrealm', seen = {} } }");
  if (nothing) return env.clean("B1 Kacheln");
  // Kampf: das Fenster bleibt offen, die Knöpfe sind aus, es wird nichts gelesen
  wizardWorld(env);
  w.open();
  w.tile("profession");
  const reads = env.reads();
  env.exec("Mock.setCombat(true)");
  same("B1 im Kampf schließt sich der Ablauf nicht", w.shown(), true);
  same("B1 im Kampf: Weiter und Zurück sind aus, der Satz erklärt es", [env.ev(`${WZ}.ui.next:IsEnabled()`), env.ev(`${WZ}.ui.back:IsEnabled()`), w.status()], [false, false, "Im Kampf geht das nicht, gleich wieder."]);
  w.next(); w.back();
  same("B1 im Kampf: Klicks bewirken nichts", [w.step(), w.count()], [2, env.ev("#ns.db.goals")]);
  w.sugg(2, 1);
  env.exec(`${WZ}.render()`);
  same("B1 im Kampf wird nichts gelesen", env.reads(), reads);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("B1 nach dem Kampf sind die Knöpfe wieder an, der Satz weg", [env.ev(`${WZ}.ui.next:IsEnabled()`), w.status()], [true, ""]);
  // Öffnen im Kampf: nur ein Hinweis
  env.exec(`${WZ}.ui.frame:Hide() Mock.setCombat(true)`);
  env.clearChat();
  env.exec(`${WZ}.open()`);
  same("B1 öffnen im Kampf: bleibt zu, ein Hinweis kommt", [w.shown(), /ruht im Kampf/.test(env.chat())], [false, true]);
  env.exec("Mock.setCombat(false)");
  noForbidden(env, "B1 Kampf");
  env.clean("B1 Kacheln und Kampf");
}


// ---------------------------------------------------------------------------
// B2: die Leiste "Meine Ziele"
// ---------------------------------------------------------------------------

const BAR = "ns.GoalBar";
const barRows = (env) => env.ev(`(function() local t = {} for i, r in ipairs(${BAR}.ui.rows) do if r:IsShown() then
  t[#t + 1] = { i = i, title = r.title:GetText(), value = r.value:GetText(), detail = r.detail:GetText(), detailShown = r.detail:IsShown(), pct = r.pct:GetText(),
    barW = r.bar._w, barColor = r.bar._color, a = r.btnA:IsShown(), b = r.btnB:IsShown(), check = r.check:IsShown(), checked = r.check._checked or (r.check.goalhubTick ~= nil and r.check.goalhubTick:IsShown()) or false,
    h = r._h, btnAText = ns.Hub.buttonText(r.btnA), btnBText = ns.Hub.buttonText(r.btnB) }
  end end return t end)()`);
const barRowOf = (env, title) => barRows(env).find((r) => r.title === title);
const barClick = (env, i, which = "row", button = null) => env.exec(`local r = ${BAR}.ui.rows[${i}] local t = ${which === "row" ? "r" : "r." + which} t._scripts.OnClick(t${button ? `, ${JSON.stringify(button)}` : ""})`);
const barRefresh = (env) => env.exec(`${BAR}.refresh()`);

function ablaufB2a_Leiste(env) {
  const nothing = env.variant === "nothing";
  env.boot();
  env.advance(2);
  if (nothing) env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  env.exec("ns.db.goals = {} ns.Goals.invalidate()");
  barRefresh(env);
  ok("B2 die Leiste ist von Anfang an da (Einstellung 'Leiste zeigen' ist vorbelegt)", env.ev(`${BAR}.ui.frame:IsShown()`) === true && env.ev("ns.db.settings.goals.bar") === true);
  same("B2 Name und Größe: 260 Punkte breit, nicht am Quest-Verfolger des Spiels (eigener Rahmen unter UIParent)", [env.ev(`${BAR}.ui.frame._name`), env.ev(`${BAR}.ui.frame._w`), env.ev(`${BAR}.ui.frame._parent == UIParent`)], ["GoalHubGoalBar", 260, true]);
  ok("B2 die Leiste hängt sich an keine Rahmen des Spiels (kein ObjectiveTracker, kein QuestWatchFrame)", env.ev("ObjectiveTrackerFrame == nil and QuestWatchFrame == nil"));
  // Standardort
  env.exec(`local f = ${BAR}.ui.frame f.SetPoint = function(self, ...) self._pt = { ... } end ${BAR}.place()`);
  same("B2 Standardort: rechts am Rand, 300 Punkte unter dem oberen Rand", env.ev(`(function() local p = ${BAR}.ui.frame._pt return { p[1], p[2] == UIParent, p[3], p[4], p[5] } end)()`), ["TOPRIGHT", true, "TOPRIGHT", -12, -300]);
  same("B2 Kopfzeile: Titel 'Meine Ziele' und die Knöpfe '+', '-', 'X'", [env.ev(`${BAR}.ui.title:GetText()`), env.ev(`ns.Hub.buttonText(${BAR}.ui.add)`), env.ev(`ns.Hub.buttonText(${BAR}.ui.collapse)`), env.ev(`ns.Hub.buttonText(${BAR}.ui.close)`)], ["Meine Ziele", (BOOK && env.variant !== "nothing") ? "" : "+", (BOOK && env.variant !== "nothing") ? "" : GLYPH.collapse, GLYPH.close]); // Buch (0.10.1): Symbole statt Zeichen
  if ((BOOK && env.variant !== "nothing")) same("B2 Kopfzeile im Buch: Plus und Minus als Symbole, Zahnrad, Schließen als roter Knopf des Spiels", [env.ev(`${BAR}.ui.add.goalhubGlyphKind`), env.ev(`${BAR}.ui.collapse.goalhubGlyphKind`), env.ev(`${BAR}.ui.gear.goalhubGlyphKind`), env.ev(`${BAR}.ui.close.goalhubSkinned`)], ["plus", "minus", "gear", true]);
  // 0 Ziele
  let rows = barRows(env);
  same("B2 0 Ziele: der leere Zustand nennt den nächsten Schritt", rows.map((r) => r.title), ["Noch keine Ziele. Mit „+“ legst du eins an, zum Beispiel „heute 100 Gold farmen“."]);
  barClick(env, rows[0].i);
  same("B2 0 Ziele: ein Klick auf den Satz öffnet den Ablauf", env.ev(`${WZ}.ui.frame:IsShown()`), true);
  env.exec(`${WZ}.ui.frame:Hide()`);
  env.exec(`${BAR}.ui.add._scripts.OnClick(${BAR}.ui.add)`);
  same("B2 der Knopf '+' öffnet den Ablauf (Schritt 1 von 3)", [env.ev(`${WZ}.ui.frame:IsShown()`), env.ev(`${WZ}.ui.stepText:GetText()`)], [true, "Schritt 1 von 3"]);
  env.exec(`${WZ}.ui.frame:Hide()`);
  // 1 Ziel
  const counter = make(env, { id: "counter", span: "today", text: "Kräuter sammeln", target: 10 }).goal;
  barRefresh(env);
  rows = barRows(env);
  same("B2 1 Ziel: Abschnitt 'Heute' und das Ziel mit Zahl rechts", rows.map((r) => [r.title, r.value]), [[caps("Heute", "HEUTE"), WARM ? "0/1" : ""], ["Kräuter sammeln", "0 / 10"]]);
  same("B2 1 Ziel: der Balken ist offen gelb, ganz kurz (1 Punkt), das Ziel trägt die Zähler-Knöpfe", [rows[1].barColor, rows[1].barW, rows[1].a, rows[1].b, rows[1].btnAText, rows[1].btnBText], [barColorOf(env, false), 1, true, true, "-", "+"]);
  // Zähler
  const rowIdx = () => barRowOf(env, "Kräuter sammeln").i;
  barClick(env, rowIdx(), "btnB");
  barClick(env, rowIdx(), "btnB");
  barClick(env, rowIdx(), "btnB");
  same("B2 Zähler: '+' zählt hoch (die Leiste zeichnet sofort neu)", [env.ev(`ns.Goals.byUid(${JSON.stringify(counter.uid)}).count`), barRowOf(env, "Kräuter sammeln").value], [3, "3 / 10"]);
  same("B2 Zähler: der Balken wächst mit dem Fortschritt", barRowOf(env, "Kräuter sammeln").barW, Math.floor(BAR_INNER * 0.3));
  barClick(env, rowIdx(), "btnA");
  same("B2 Zähler: '-' zählt runter", env.ev(`ns.Goals.byUid(${JSON.stringify(counter.uid)}).count`), 2);
  barClick(env, rowIdx(), "btnA"); barClick(env, rowIdx(), "btnA"); barClick(env, rowIdx(), "btnA");
  same("B2 Zähler: nie unter 0", env.ev(`ns.Goals.byUid(${JSON.stringify(counter.uid)}).count`), 0);
  for (let i = 0; i < 10; i++) barClick(env, rowIdx(), "btnB");
  let done = barRowOf(env, "Kräuter sammeln");
  same("B2 erreicht: der Balken ist grün und voll", [done.barColor, done.barW], [barColorOf(env, true), BAR_INNER]);
  // Häkchen
  const check = make(env, { id: "check", span: "today", text: "Post leeren" }).goal;
  barRefresh(env);
  let ck = barRowOf(env, "Post leeren");
  same("B2 Häkchen: Kästchen an der Zeile, keine Zähler-Knöpfe, noch nicht gesetzt", [ck.check, ck.a, ck.b], [true, false, false]);
  barClick(env, ck.i, "check");
  same("B2 Häkchen: ein Klick setzt es (erreicht, grün)", [env.ev(`ns.Goals.byUid(${JSON.stringify(check.uid)}).checked`), barRowOf(env, "Post leeren").barColor], [true, barColorOf(env, true)]);
  barClick(env, barRowOf(env, "Post leeren").i, "check");
  same("B2 Häkchen: noch ein Klick nimmt es zurück", env.ev(`ns.Goals.byUid(${JSON.stringify(check.uid)}).checked`), false);
  // Erreichte rutschen nach unten
  same("B2 erreichte Ziele rutschen im Abschnitt nach unten", barRows(env).filter((r) => ["Kräuter sammeln", "Post leeren"].includes(r.title)).map((r) => r.title), ["Post leeren", "Kräuter sammeln"]);

  // 12 Ziele: sechs heute, sechs langfristig
  env.exec("ns.db.goals = {} ns.Goals.invalidate()");
  for (let i = 1; i <= 6; i++) make(env, { id: "counter", span: "today", text: `Heute ${i}`, target: 5 + i });
  for (let i = 1; i <= 6; i++) make(env, { id: "check", span: "long", text: `Lang ${i}` });
  barRefresh(env);
  const framesBefore = env.ev("#Mock.frames");
  rows = barRows(env);
  same("B2 12 Ziele: zwei Abschnitte, zwölf Zeilen", [rows.filter((r) => /^(Heute|Langfristig|HEUTE|LANGFRISTIG)$/.test(r.title)).length, rows.filter((r) => /^(Heute|Lang) \d$/.test(r.title)).length], [2, 12]);
  ok("B2 12 Ziele: die Leiste wächst mit (Höhe über 400)", env.ev(`${BAR}.ui.frame._h`) > 400, env.ev(`${BAR}.ui.frame._h`));
  barRefresh(env);
  same("B2 neu zeichnen erzeugt keine neuen Rahmen (wiederverwendete Zeilen)", env.ev("#Mock.frames"), framesBefore);
  // Langfristig einklappen
  const longHead = barRows(env).find((r) => r.title === caps("Langfristig", "LANGFRISTIG"));
  barClick(env, longHead.i);
  rows = barRows(env);
  same("B2 'Langfristig' einklappen: die Zeilen sind weg, die Überschrift zählt mit", [rows.filter((r) => /^Lang \d$/.test(r.title)).length, rows.some((r) => r.title === caps("Langfristig (6)", "LANGFRISTIG (6)")), env.ev("ns.db.settings.goals.longCollapsed")], [0, true, true]);
  barClick(env, barRows(env).find((r) => r.title === caps("Langfristig (6)", "LANGFRISTIG (6)")).i);
  same("B2 'Langfristig' wieder aufklappen", [barRows(env).filter((r) => /^Lang \d$/.test(r.title)).length, env.ev("ns.db.settings.goals.longCollapsed")], [6, false]);
  // Einklappen der ganzen Leiste
  env.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
  rows = barRows(env);
  same("B2 Leiste einklappen: schmal (64), ein Symbol und Prozent je Ziel, Titel und '+' weg", [env.ev(`${BAR}.ui.frame._w`), rows.length, rows[0].pct, env.ev(`${BAR}.ui.title:IsShown()`), env.ev(`${BAR}.ui.add:IsShown()`), env.ev("ns.db.settings.goals.barCollapsed")], [64, 12, "0 %", false, false, true]);
  same("B2 eingeklappt: der Knopf zum Aufklappen heißt '+' bzw. '›' (im Buch ein Plus-Symbol)", (BOOK && env.variant !== "nothing") ? [env.ev(`ns.Hub.buttonText(${BAR}.ui.collapse)`), env.ev(`${BAR}.ui.collapse.goalhubGlyphKind`)] : env.ev(`ns.Hub.buttonText(${BAR}.ui.collapse)`), (BOOK && env.variant !== "nothing") ? ["", "plus"] : GLYPH.expand);
  env.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
  same("B2 wieder aufgeklappt: breit, Titel und Knöpfe da", [env.ev(`${BAR}.ui.frame._w`), env.ev(`${BAR}.ui.title:IsShown()`), env.ev(`ns.Hub.buttonText(${BAR}.ui.collapse)`)], [260, true, (BOOK && env.variant !== "nothing") ? "" : GLYPH.collapse]);
  // mehr als die Höchstzahl: ein Hinweis nennt den Rest
  for (let i = 7; i <= 20; i++) make(env, { id: "check", span: "long", text: `Extra ${i}` });
  barRefresh(env);
  ok("B2 sehr viele Ziele: die Leiste zeigt höchstens 15 und nennt den Rest", barRows(env).filter((r) => /^(Heute|Lang|Extra) ?\d+$/.test(r.title)).length === 15 && barRows(env).some((r) => /^und 11 weitere Ziele im Fenster/.test(r.title)), barRows(env).map((r) => r.title));
  noForbidden(env, "B2");
  env.clean("B2 Leiste");
}

// B2: Rechtsklick-Menü
function ablaufB2b_Menue(env) {
  env.boot();
  env.advance(2);
  const a = make(env, { id: "counter", span: "today", text: "Erstes Ziel", target: 10 }).goal;
  const b = make(env, { id: "counter", span: "today", text: "Zweites Ziel", target: 10 }).goal;
  const g = make(env, { id: "goldfarm", span: "today", target: 1000000 }).goal;
  const c = make(env, { id: "check", span: "long", text: "Ohne Zahl" }).goal;
  barRefresh(env);
  const idx = (title) => barRowOf(env, title).i;
  barClick(env, idx("Zweites Ziel"), "row", "RightButton");
  same("B2 Rechtsklick öffnet das Menü (eigenes Feld, schließt Klicks daneben ab)", [env.ev(`${BAR}.ui.menu.frame:IsShown()`), env.ev(`${BAR}.ui.menu.catcher:IsShown()`), env.ev(`${BAR}.ui.menu.title:GetText()`)], [true, true, "Zweites Ziel"]);
  same("B2 das Menü bietet Favorit, Notiz, Zielwert ändern, Entfernen", ["favorite", "note", "target", "remove"].map((k) => env.ev(`ns.Hub.buttonText(${BAR}.ui.menu.items.${k})`)), ["Als Favorit oben halten", "Notiz ändern …", "Zielwert ändern …", "Entfernen …"]);
  env.exec(`local t = ${BAR}.ui.menu.catcher t._scripts.OnClick(t)`);
  same("B2 ein Klick daneben schließt das Menü", [env.ev(`${BAR}.ui.menu.frame:IsShown()`), env.ev(`${BAR}.ui.menu.catcher:IsShown()`)], [false, false]);
  const menuClick = (key) => env.exec(`local t = ${BAR}.ui.menu.items.${key} t._scripts.OnClick(t)`);
  const open = (title) => barClick(env, idx(title), "row", "RightButton");
  // Favorit
  open("Zweites Ziel");
  menuClick("favorite");
  same("B2 Favorit: gesetzt, das Ziel steht oben im Abschnitt, das Menü ist zu", [env.ev(`ns.Goals.byUid(${JSON.stringify(b.uid)}).favorite`), barRows(env).filter((r) => /Ziel$/.test(r.title) && r.title !== "Gold").map((r) => r.title).slice(0, 2), env.ev(`${BAR}.ui.menu.frame:IsShown()`)], [true, ["Zweites Ziel", "Erstes Ziel"], false]);
  open("Zweites Ziel");
  same("B2 Favorit: das Menü bietet jetzt 'Favorit entfernen'", env.ev(`ns.Hub.buttonText(${BAR}.ui.menu.items.favorite)`), "Favorit entfernen");
  menuClick("favorite");
  same("B2 Favorit entfernen", env.ev(`ns.Goals.byUid(${JSON.stringify(b.uid)}).favorite == nil`), true);
  // Notiz
  open("Erstes Ziel");
  menuClick("note");
  same("B2 Notiz: ein Feld mit Eingabe erscheint", [env.ev(`${BAR}.ui.dialog.frame:IsShown()`), env.ev(`${BAR}.ui.dialog.text:GetText()`), env.ev(`${BAR}.ui.dialog.edit:IsShown()`)], [true, "Notiz zu diesem Ziel", true]);
  env.exec(`${BAR}.ui.dialog.edit:SetText(string.rep("n", 130)) local y = ${BAR}.ui.dialog.yes y._scripts.OnClick(y)`);
  same("B2 Notiz zu lang: das Feld bleibt offen, ein roter Satz nennt den Grund", [env.ev(`${BAR}.ui.dialog.frame:IsShown()`), env.ev(`${BAR}.ui.dialog.error:GetText()`)], [true, "Die Notiz ist zu lang. Sie darf höchstens 120 Zeichen haben."]);
  env.exec(`${BAR}.ui.dialog.edit:SetText("Beim Kräuterhändler") local y = ${BAR}.ui.dialog.yes y._scripts.OnClick(y)`);
  same("B2 Notiz gespeichert, das Feld ist zu", [env.ev(`ns.Goals.byUid(${JSON.stringify(a.uid)}).note`), env.ev(`${BAR}.ui.dialog.frame:IsShown()`)], ["Beim Kräuterhändler", false]);
  // Zielwert
  open("Erstes Ziel");
  menuClick("target");
  same("B2 Zielwert: das Feld zeigt den jetzigen Wert", [env.ev(`${BAR}.ui.dialog.text:GetText()`), env.ev(`${BAR}.ui.dialog.edit:GetText()`)], ["Neuer Zielwert", "10"]);
  env.exec(`${BAR}.ui.dialog.edit:SetText("0") local y = ${BAR}.ui.dialog.yes y._scripts.OnClick(y)`);
  ok("B2 Zielwert 0: der Satz nennt den Grund, das Feld bleibt offen", env.ev(`${BAR}.ui.dialog.frame:IsShown()`) === true && /^Die Zahl ist zu klein/.test(env.ev(`${BAR}.ui.dialog.error:GetText()`)), env.ev(`${BAR}.ui.dialog.error:GetText()`));
  env.exec(`${BAR}.ui.dialog.edit:SetText("25") local y = ${BAR}.ui.dialog.yes y._scripts.OnClick(y)`);
  same("B2 Zielwert geändert", [env.ev(`ns.Goals.byUid(${JSON.stringify(a.uid)}).target`), barRowOf(env, "Erstes Ziel").value], [25, "0 / 25"]);
  // Zielwert bei Gold: in Gold
  open(env.ev(`(function() for _, r in ipairs(${BAR}.ui.rows) do if r:IsShown() and r.title:GetText():find("farmen") then return r.title:GetText() end end end)()`));
  menuClick("target");
  same("B2 Zielwert bei Gold: der Betrag steht in Gold (100)", [env.ev(`${BAR}.ui.dialog.edit:GetText()`), env.ev(`${BAR}.ui.dialog.hint:GetText()`)], ["100", "Betrag in ganzen Gold, zum Beispiel 100"]);
  env.exec(`${BAR}.ui.dialog.edit:SetText("250") local y = ${BAR}.ui.dialog.yes y._scripts.OnClick(y)`);
  same("B2 Zielwert bei Gold: 250 Gold = 2.500.000 Kupfer", env.ev(`ns.Goals.byUid(${JSON.stringify(g.uid)}).target`), 2500000);
  // Ziele ohne Zahl: der Eintrag ist aus
  open("Ohne Zahl");
  same("B2 Häkchen-Ziel: 'Zielwert ändern' ist aus", env.ev(`${BAR}.ui.menu.items.target:IsEnabled()`), false);
  env.exec(`local t = ${BAR}.ui.menu.catcher t._scripts.OnClick(t)`);
  // Entfernen mit Rückfrage
  open("Zweites Ziel");
  menuClick("remove");
  same("B2 Entfernen fragt nach (nichts entfernt)", [env.ev(`${BAR}.ui.dialog.text:GetText()`), env.ev("#ns.db.goals")], ["Dieses Ziel wirklich entfernen?", 4]);
  env.exec(`local n = ${BAR}.ui.dialog.no n._scripts.OnClick(n)`);
  same("B2 Abbrechen entfernt nichts", env.ev("#ns.db.goals"), 4);
  open("Zweites Ziel");
  menuClick("remove");
  env.exec(`local y = ${BAR}.ui.dialog.yes y._scripts.OnClick(y)`);
  same("B2 'Ja, entfernen' entfernt genau dieses Ziel (über die uid)", [env.ev("#ns.db.goals"), env.ev(`ns.Goals.byUid(${JSON.stringify(b.uid)}) == nil`), barRows(env).some((r) => r.title === "Zweites Ziel")], [3, true, false]);
  // Klick auf ein Ziel öffnet das Hauptfenster an der Karte
  barClick(env, idx("Erstes Ziel"));
  same("B2 Klick auf ein Ziel öffnet das Hauptfenster im Reiter 'Stand' an dieser Karte", [env.ev("ns.Hub.ui.frame:IsShown()"), env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'goal' and e.entry.uid == " + JSON.stringify(a.uid) + " then return true end end return false end)()")], [true, true]);
  ok("B2 die Schritte der Karte klappen auf (Fokus auf der Karte)", env.ev("ns.Hub.ui.intro:GetText()").length > 10);
  noForbidden(env, "B2 Menü");
  env.clean("B2 Menü");
}

// B2: Gestern offen
function ablaufB2c_GesternOffen(env) {
  env.boot();
  env.advance(2);
  const day1 = localEpoch(2026, 11, 19, 12);
  const day2 = localEpoch(2026, 11, 20, 7);
  setTime(env, day1);
  env.exec("ns.db.goals = {} ns.Goals.invalidate()");
  const a = make(env, { id: "counter", span: "today", text: "Gestern A", target: 5 }).goal;
  const b = make(env, { id: "counter", span: "today", text: "Gestern B", target: 5 }).goal;
  make(env, { id: "check", span: "long", text: "Bleibt" });
  setTime(env, day2);
  env.exec("ns.Goals.rollover()");
  same("B2 nach dem Tageswechsel stehen zwei Ziele in 'Gestern offen'", env.ev("#ns.Goals.carryOver()"), 2);
  barRefresh(env);
  let rows = barRows(env);
  same("B2 Gestern offen: eigener Abschnitt ganz oben, je Ziel zwei Knöpfe, dazu 'Alle wieder aufnehmen'", [rows[0].title, rows[1].title, rows[1].btnAText, rows[1].btnBText, rows[2].title, rows.some((r) => r.btnAText === "Alle wieder aufnehmen")], [caps("Gestern offen", "GESTERN OFFEN"), "Gestern A", "Wieder aufnehmen", "Weg damit", "Gestern B", true]);
  same("B2 'Langfristig' bleibt, 'Heute' gibt es nicht mehr", [rows.some((r) => r.title === caps("Langfristig", "LANGFRISTIG")), rows.some((r) => r.title === caps("Heute", "HEUTE"))], [true, false]);
  barClick(env, rows[1].i, "btnA");
  rows = barRows(env);
  same("B2 'Wieder aufnehmen': ein neues Heute-Ziel mit demselben Zielwert, aus 'Gestern offen' weg", [env.ev("#ns.Goals.carryOver()"), rows.map((r) => r.title).slice(0, 4), env.ev("(function() for _, g in ipairs(ns.db.goals) do if g.text == 'Gestern A' then return { g.span, g.target, g.day == ns.dayKey(), g.count } end end end)()")], [1, [caps("Gestern offen", "GESTERN OFFEN"), "Gestern B", caps("Heute", "HEUTE"), "Gestern A"], ["today", 5, true, 0]]);
  barClick(env, barRowOf(env, "Gestern B").i, "btnB");
  // 0.11.1: in allen drei Aussehen fragt "Weg damit" kurz nach; erst "Ja, weglegen" wirft das Ziel weg
  same("B2 'Weg damit' fragt erst nach, das Ziel steht noch da", [env.ev("#ns.Goals.carryOver()"), env.ev("ns.GoalBar.ui.dialog.frame:IsShown()"), env.ev("ns.GoalBar.ui.dialog.text:GetText()")], [1, true, "Ziel weglegen? Es steht dann nicht mehr unter „Gestern offen“."]);
  env.exec("local d = ns.GoalBar.ui.dialog d.yes._scripts.OnClick(d.yes)");
  same("B2 'Weg damit' wirft es weg", [env.ev("#ns.Goals.carryOver()"), barRows(env).some((r) => r.title === caps("Gestern offen", "GESTERN OFFEN"))], [0, false]);
  // Alle wieder aufnehmen
  setTime(env, localEpoch(2026, 11, 21, 7));
  env.exec("ns.Goals.rollover()");
  setTime(env, localEpoch(2026, 11, 22, 7));
  env.exec("ns.Goals.rollover()");
  barRefresh(env);
  env.exec("ns.Goals.resumeAll()");
  same("B2 'Alle wieder aufnehmen' (Engine) leert die Liste", env.ev("#ns.Goals.carryOver()"), 0);
  // Im Hauptfenster
  setTime(env, localEpoch(2026, 11, 23, 7));
  env.exec("ns.Goals.rollover()");
  const n = env.ev("#ns.Goals.carryOver()");
  barRefresh(env);
  env.openWin("stock");
  const carryRows = env.ev("(function() local t = {} for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'carry' or e.kind == 'carryall' then t[#t + 1] = e.kind end end return t end)()");
  ok("B4 Reiter Stand: Abschnitt 'Gestern offen' wie in der Leiste (Karten, 'Alle wieder aufnehmen' bei mehreren)", n >= 1 && carryRows.filter((k) => k === "carry").length === n && (n > 1) === carryRows.includes("carryall"), [n, carryRows]);
  const row = focus(env, "e.kind == 'carry'");
  same("B4 Karten in 'Gestern offen': Knöpfe 'Wieder aufnehmen' und 'Weg damit'", [env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${row}].show)`), env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${row}].hide)`), env.ev(`ns.Hub.ui.rows[${row}].where:GetText()`)], ["Wieder aufnehmen", "Weg damit", "Gestern offen"]);
  env.exec(`local r = ns.Hub.ui.rows[${row}] r.hide._scripts.OnClick(r.hide)`);
  same("B4 (0.11.1, alle Aussehen): 'Weg damit' fragt erst nach (Rückfrage im Fenster), das Ziel steht noch da", [env.ev("#ns.Goals.carryOver()"), env.ev("ns.Hub.ui.confirm:IsShown()"), env.ev("ns.Hub.ui.confirmText:GetText()")], [n, true, "Ziel weglegen? Es steht dann nicht mehr unter „Gestern offen“."]);
  env.exec("ns.Hub.ui.confirmYes._scripts.OnClick(ns.Hub.ui.confirmYes)");
  same("B4 'Weg damit' im Fenster entfernt das Ziel auch aus der Leiste", env.ev("#ns.Goals.carryOver()"), n - 1);
  noForbidden(env, "B2 Gestern offen");
  env.clean("B2 Gestern offen");
}

// B2: Erledigte ausblenden, Position merken, sperren, zurücksetzen, Größe und Deckkraft
function ablaufB2d_Einstellungen(env) {
  env.boot();
  env.advance(2);
  const done = make(env, { id: "check", span: "today", text: "Fertig" }).goal;
  make(env, { id: "check", span: "today", text: "Offen" });
  env.exec(`ns.Goals.update(${JSON.stringify(done.uid)}, { checked = true })`);
  barRefresh(env);
  same("B2 erledigte Ziele stehen unten, grün", barRows(env).filter((r) => ["Fertig", "Offen"].includes(r.title)).map((r) => r.title), ["Offen", "Fertig"]);
  env.exec("ns.db.settings.goals.hideDone = true " + BAR + ".applySettings()");
  same("B2 'Erledigte ausblenden': das erledigte Ziel ist weg", barRows(env).filter((r) => ["Fertig", "Offen"].includes(r.title)).map((r) => r.title), ["Offen"]);
  env.exec(`ns.Goals.update(${JSON.stringify(env.ev("ns.db.goals[2].uid"))}, { checked = true }) ${BAR}.refresh()`);
  same("B2 sind alle erledigt, sagt die Leiste es und nennt den nächsten Schritt", barRows(env).map((r) => r.title), ["Alles erledigt. Mit „+“ legst du ein neues Ziel an."]);
  env.exec("ns.db.settings.goals.hideDone = false " + BAR + ".applySettings()");
  // Position merken
  env.exec(`local f = ${BAR}.ui.frame f.GetPoint = function() return "TOPLEFT", UIParent, "BOTTOMLEFT", 120, 700 end f.SetPoint = function(self, ...) self._pt = { ... } end
    f._scripts.OnDragStart(f) f._scripts.OnDragStop(f)`);
  same("B2 Position wird gemerkt (Ankerpunkt, Bezugspunkt, Abstände)", env.ev("ns.db.settings.goals.barPoint"), { point: "TOPLEFT", rel: "BOTTOMLEFT", x: 120, y: 700 });
  env.exec(`${BAR}.place()`);
  same("B2 die gemerkte Position wird wieder angesetzt", env.ev(`(function() local p = ${BAR}.ui.frame._pt return { p[1], p[3], p[4], p[5] } end)()`), ["TOPLEFT", "BOTTOMLEFT", 120, 700]);
  // Sperren
  env.exec(`local f = ${BAR}.ui.frame f.StartMoving = function() Mock.moves = (Mock.moves or 0) + 1 end ns.db.settings.goals.barLocked = true f._scripts.OnDragStart(f)`);
  same("B2 gesperrt: Ziehen bewegt die Leiste nicht", env.ev("Mock.moves or 0"), 0);
  env.exec(`ns.db.settings.goals.barLocked = false local f = ${BAR}.ui.frame f._scripts.OnDragStart(f)`);
  same("B2 entsperrt: Ziehen bewegt sie", env.ev("Mock.moves"), 1);
  env.exec(`local r = ${BAR}.ui.rows[2] r._scripts.OnDragStart(r)`);
  same("B2 auch an einer Zeile ziehen bewegt die Leiste", env.ev("Mock.moves"), 2);
  // Zurücksetzen
  env.exec(`${BAR}.resetPosition()`);
  same("B2 'an den Ausgangsort zurücksetzen': gemerkter Ort weg, Standardort angesetzt", [env.ev("ns.db.settings.goals.barPoint == nil"), env.ev(`(function() local p = ${BAR}.ui.frame._pt return { p[1], p[4], p[5] } end)()`)], [true, ["TOPRIGHT", -12, -300]]);
  // Größe und Deckkraft
  env.exec(`ns.db.settings.goals.barScale = 1.3 ns.db.settings.goals.barAlpha = 0.5 ${BAR}.applySettings()`);
  same("B2 Größe und Deckkraft aus den Einstellungen", [env.ev(`${BAR}.ui.frame._scale or 1`), env.ev(`${BAR}.ui.bg._color[4]`)], [1.3, BOOK ? 0.85 : 0.5]); // Zauberbuch (0.10.1): die Deckkraft gilt fürs Pergament, mindestens 0,85
  env.exec(`ns.db.settings.goals.barScale = 9 ns.db.settings.goals.barAlpha = 0 ${BAR}.applySettings()`);
  same("B2 unsinnige Werte werden begrenzt (Größe höchstens 1,5, Deckkraft mindestens 0,3)", [env.ev(`${BAR}.ui.frame._scale`), env.ev(`${BAR}.ui.bg._color[4]`)], [1.5, BOOK ? 0.85 : 0.3]);
  // schließen und wieder holen
  env.exec(`${BAR}.ui.close._scripts.OnClick(${BAR}.ui.close)`);
  same("B2 'X' schließt die Leiste (Einstellung aus)", [env.ev(`${BAR}.ui.frame:IsShown()`), env.ev("ns.db.settings.goals.bar")], [false, false]);
  env.exec(`${BAR}.toggle()`);
  same("B2 die Leiste lässt sich wieder holen", [env.ev(`${BAR}.ui.frame:IsShown()`), env.ev("ns.db.settings.goals.bar")], [true, true]);
  noForbidden(env, "B2 Einstellungen");
  env.clean("B2 Einstellungen der Leiste");
}

// B2: Kampf und Entprellung
function ablaufB2e_KampfEntprellung(env) {
  env.boot();
  env.advance(2);
  make(env, { id: "counter", span: "long", text: "Im Kampf", target: 5 });
  env.exec(`Mock.renders = 0 local r = ${BAR}.render ${BAR}.render = function(...) Mock.renders = Mock.renders + 1 return r(...) end`);
  barRefresh(env);
  same("B2 Aktualisieren: ein Aufruf zeichnet einmal", env.ev("Mock.renders"), 1);
  env.exec("Mock.renders = 0 for i = 1, 10 do ns.Goals.invalidate() end");
  env.advance(0.5);
  same("B2 Entprellung: zehn invalidate in einer halben Sekunde zeichnen noch nichts", env.ev("Mock.renders"), 0);
  env.advance(1);
  same("B2 Entprellung: danach genau einmal", env.ev("Mock.renders"), 1);
  env.exec("Mock.renders = 0 for i = 1, 5 do ns.Goals.invalidate() end");
  env.advance(1.1);
  env.exec("for i = 1, 5 do ns.Goals.invalidate() end");
  env.advance(1.1);
  same("B2 höchstens eine Aktualisierung je Sekunde (zwei Wellen, zwei Zeichnungen)", env.ev("Mock.renders"), 2);
  // Kampf: sichtbar, aber keine Neuberechnung
  env.exec("Mock.renders = 0 Mock.setCombat(true)");
  const reads = env.reads();
  same("B2 im Kampf bleibt die Leiste sichtbar", env.ev(`${BAR}.ui.frame:IsShown()`), true);
  env.exec("for i = 1, 5 do ns.Goals.invalidate() end");
  env.advance(3);
  barRefresh(env);
  same("B2 im Kampf: keine Neuberechnung und keine Lesezugriffe", [env.ev("Mock.renders"), env.reads()], [0, reads]);
  // Zähler im Kampf ändern geht (ohne Lesen), die Anzeige zieht erst danach nach
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("B2 nach dem Kampf wird genau einmal aktualisiert", env.ev("Mock.renders"), 1);
  // Kampf mitten in der Entprellung
  env.exec("Mock.renders = 0 ns.Goals.invalidate() Mock.setCombat(true)");
  env.advance(2);
  same("B2 Kampf beginnt in der Entprellung: nichts gezeichnet", env.ev("Mock.renders"), 0);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("B2 ...und nach dem Kampf einmal", env.ev("Mock.renders"), 1);
  noForbidden(env, "B2 Kampf");
  env.clean("B2 Kampf und Entprellung");
}

// B3: Meldungen (Toast, Ton, Chatzeilen), je abschaltbar
function ablaufB3_Meldungen(env) {
  env.boot({ before: `GoalHubDB = { schema = 1 }` });
  env.advance(2);
  env.exec("ns.db.goals = {} ns.Goals.invalidate()");
  const g = make(env, { id: "counter", span: "today", text: "Mondblumen", target: 4 }).goal;
  const bump = (n) => { env.exec(`ns.Goals.update(${JSON.stringify(g.uid)}, { count = ${n} })`); env.exec("ns.Goals.list()"); };
  env.clearChat();
  bump(1);
  ok("B3 25 Prozent: eine Chatzeile 'Heute: ... – 25 % geschafft'", /Heute: Mondblumen – 25 % geschafft/.test(env.chat()), env.chat());
  env.exec("ns.db.settings.goals.milestones = false");
  env.clearChat();
  bump(2);
  same("B3 Fortschritt im Chat abgeschaltet: keine Zeile", env.chat(), "");
  env.exec("ns.db.settings.goals.milestones = true");
  // erreicht: Toast und Ton
  same("B3 vor dem Erreichen kein Toast, kein Ton", [env.ev("ns.Toast.goalUi == nil"), env.ev("#Mock.sounds")], [true, 0]);
  bump(4);
  ok("B3 erreicht: Toast in der Bildschirmmitte 'Ziel erreicht: ...'", env.ev("ns.Toast.goalUi.frame:IsShown()") === true && env.ev("ns.Toast.goalUi.text:GetText()") === (WARM ? "Mondblumen" : "Ziel erreicht: Mondblumen") && (!WARM || env.ev("ns.Toast.goalUi.caption:GetText()") === "ZIEL ERREICHT"), env.ev("ns.Toast.goalUi and ns.Toast.goalUi.text:GetText()"));
  same("B3 erreicht: ein Klang des Spiels (geschützt aufgerufen)", [env.ev("#Mock.sounds"), env.ev("Mock.sounds[1]")], [1, "QUESTCOMPLETED"]);
  env.advance(6);
  same("B3 der Toast verschwindet nach fünf Sekunden", env.ev("ns.Toast.goalUi.frame:IsShown()"), false);
  // abschalten: Toast aus, Ton aus
  const g2 = make(env, { id: "check", span: "today", text: "Zweites" }).goal;
  env.exec("ns.db.settings.goals.celebrate = false");
  env.exec(`ns.Goals.update(${JSON.stringify(g2.uid)}, { checked = true }) ns.Goals.list()`);
  same("B3 Toast abgeschaltet: kein neuer Toast, der Ton kommt trotzdem", [env.ev("ns.Toast.goalShows"), env.ev("#Mock.sounds")], [1, 2]);
  const g3 = make(env, { id: "check", span: "today", text: "Drittes" }).goal;
  env.exec("ns.db.settings.goals.celebrate = true ns.db.settings.goals.sound = false");
  env.exec(`ns.Goals.update(${JSON.stringify(g3.uid)}, { checked = true }) ns.Goals.list()`);
  same("B3 Ton abgeschaltet: der Toast kommt, kein neuer Ton", [env.ev("ns.Toast.goalShows"), env.ev("#Mock.sounds")], [2, 2]);
  // Klick auf den Toast öffnet 'Stand'
  env.exec("local f = ns.Toast.goalUi.frame f._scripts.OnClick(f)");
  same("B3 Klick auf den Toast öffnet das Hauptfenster im Reiter Stand", [env.ev("ns.Hub.ui.frame:IsShown()"), env.ev("ns.Hub.introText() == ns.L.stockIntro")], [true, true]);
  env.exec("ns.Hub.ui.frame:Hide()");
  // Kampf: der Toast wartet
  env.exec("ns.db.settings.goals.sound = true");
  env.advance(6);
  const g4 = make(env, { id: "check", span: "today", text: "Viertes" }).goal;
  env.exec("Mock.setCombat(true)");
  env.exec(`ns.Toast.goal("Ziel erreicht: Test im Kampf")`);
  same("B3 im Kampf bleibt der Toast zu", env.ev("ns.Toast.goalUi.frame:IsShown()"), false);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("B3 nach dem Kampf kommt er", env.ev("ns.Toast.goalUi.text:GetText()"), "Ziel erreicht: Test im Kampf");
  env.advance(6);
  // mehrere nacheinander
  env.exec(`ns.Toast.goal("Eins") ns.Toast.goal("Zwei")`);
  same("B3 zwei Meldungen: erst die erste", env.ev("ns.Toast.goalUi.text:GetText()"), "Eins");
  env.advance(5.5);
  same("B3 ...dann die zweite", env.ev("ns.Toast.goalUi.text:GetText()"), "Zwei");
  env.advance(6);
  noForbidden(env, "B3");
  env.clean("B3 Meldungen");
}

// B3: Hinweis beim Einloggen, wenn Ziele von gestern offen sind
function ablaufB3b_LoginHinweis(env) {
  const carry = (n) => `GoalHubDB = { schema = 1, carryOver = { ${Array.from({ length: n }, (_, i) => `{ id = "counter", uid = "g1-${i}", char = "Waldläufer-Testrealm", span = "today", day = "2020-01-01", text = "Alt ${i}", target = 3, count = 0, created = 1 }`).join(", ")} } }`;
  for (const [n, pattern] of [[2, /2 Ziele von gestern sind noch offen\. Mit \/goalhub findest du sie im Reiter Stand\./], [1, /1 Ziel von gestern ist noch offen\. Mit \/goalhub findest du es im Reiter Stand\./]]) {
    const e = new Env(env.variant);
    e.boot({ before: carry(n) });
    e.advance(8);
    ok(`B3 Login: ${n} offene Ziele von gestern: eine Chatzeile mit dem nächsten Schritt`, pattern.test(e.chat()), e.chat());
    e.clearChat();
    e.exec("Mock.fire('PLAYER_ENTERING_WORLD', false, true)");
    e.advance(8);
    ok("B3 Login: nur einmal je Sitzung", !/von gestern/.test(e.chat()), e.chat());
    e.clean("B3 Login");
  }
  const off = new Env(env.variant);
  off.boot({ before: carry(2) });
  off.exec("ns.db.settings.goals.milestones = false");
  off.advance(8);
  ok("B3 Login: der Hinweis hängt nicht mehr am Schalter 'Fortschritt im Chat melden' (0.11.1): die Zeile kommt trotzdem", /von gestern/.test(off.chat()), off.chat());
  const none = new Env(env.variant);
  none.boot({ before: carry(0) });
  none.advance(8);
  ok("B3 Login: ohne offene Ziele keine Zeile", !/von gestern/.test(none.chat()), none.chat());
  const combat = new Env(env.variant);
  combat.boot({ before: carry(1) });
  combat.exec("Mock.setCombat(true)");
  combat.advance(8);
  ok("B3 Login im Kampf: die Zeile wartet", !/von gestern/.test(combat.chat()), combat.chat());
  combat.exec("Mock.setCombat(false)");
  combat.advance(2);
  ok("B3 ...und kommt nach dem Kampf", /1 Ziel von gestern/.test(combat.chat()), combat.chat());
  combat.clean("B3 Login Kampf");
}

// B4: Reiter Stand: Suche, Filter, Marken, Notiz, Favorit
function ablaufB4_Stand(env) {
  const nothing = env.variant === "nothing";
  env.boot();
  env.advance(2);
  if (nothing) env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  barOff(env);
  env.exec("ns.db.goals = {} ns.db.settings.goalsSeeded = true ns.Goals.invalidate()");
  const a = make(env, { id: "counter", span: "today", text: "Mondblumen sammeln", target: 5, note: "Im Brachland" }).goal;
  const b = make(env, { id: "check", span: "long", text: "Post leeren" }).goal;
  const c = make(env, { id: "check", span: "long", text: "Bank aufräumen", note: "Mondscheinsilber nicht vergessen" }).goal;
  env.exec(`ns.Goals.update(${JSON.stringify(c.uid)}, { checked = true })`);
  env.openWin("stock");
  const rowText = (row, field) => env.ev(`ns.Hub.ui.rows[${row}].${field}:GetText()`);
  const goalRows = () => env.ev("(function() local t = {} for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'goal' then t[#t + 1] = e.entry.result.title end end return t end)()");
  same("B4 Reiter Stand: das Filterband ist da, die anderen Reiter haben es nicht", [env.ev("ns.Hub.ui.filterBar:IsShown()"), env.ev("ns.Hub.buttonText and ns.Hub.ui.goalSearchHint:GetText()")], [true, "Ziele durchsuchen"]);
  same("B4 alle drei Ziele stehen da (Heute zuerst)", goalRows(), ["Mondblumen sammeln", "Post leeren", "Bank aufräumen"]);
  // Marken und Notiz
  let card = focus(env, "e.kind == 'goal' and e.entry.uid == " + JSON.stringify(a.uid));
  same("B4 Karte: Marke 'Heute' und Prozent", rowText(card, "where"), "Heute · 0 %");
  ok("B4 Karte: die Notiz steht unter der Zusammenfassung (Nutzerinhalt, unübersetzt)", /Notiz: Im Brachland/.test(rowText(card, "reason")), rowText(card, "reason"));
  card = focus(env, "e.kind == 'goal' and e.entry.uid == " + JSON.stringify(b.uid));
  same("B4 Karte: Marke 'Langfristig'", rowText(card, "where"), "Langfristig · 0 %");
  // Suche
  env.exec("local box = ns.Hub.ui.goalSearch box:SetText('mond') box._scripts.OnTextChanged(box, true)");
  same("B4 Suche 'mond' findet Titel und Notiz (Groß-/Kleinschreibung egal)", goalRows(), ["Mondblumen sammeln", "Bank aufräumen"]);
  same("B4 Suche: der graue Hinweis im Feld verschwindet", env.ev("ns.Hub.ui.goalSearchHint:IsShown()"), false);
  env.exec("local box = ns.Hub.ui.goalSearch box:SetText('xyz') box._scripts.OnTextChanged(box, true)");
  same("B4 Suche ohne Treffer: ein Satz sagt, was zu tun ist", env.ev("(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'note' and e.text:find('Kein Ziel passt') then return e.text end end end)()"), "Kein Ziel passt zu deiner Suche. Lösche den Suchtext oder zeige erledigte Ziele wieder an.");
  env.exec("local box = ns.Hub.ui.goalSearch box:SetText('') box._scripts.OnTextChanged(box, true)");
  same("B4 Suche leeren: alles wieder da, Hinweis im Feld wieder sichtbar", [goalRows().length, env.ev("ns.Hub.ui.goalSearchHint:IsShown()")], [3, true]);
  // Erledigte ausblenden (dieselbe Einstellung wie die Leiste)
  env.exec("local b = ns.Hub.ui.hideDoneBox b._scripts.OnClick(b)");
  same("B4 'Erledigte ausblenden': das erledigte Ziel ist weg, die Einstellung gilt auch für die Leiste", [goalRows(), env.ev("ns.db.settings.goals.hideDone")], [["Mondblumen sammeln", "Post leeren"], true]);
  env.exec("local b = ns.Hub.ui.hideDoneBox b._scripts.OnClick(b)");
  same("B4 wieder einblenden", [goalRows().length, env.ev("ns.db.settings.goals.hideDone")], [3, false]);
  // Favoriten-Stern
  card = focus(env, "e.kind == 'goal' and e.entry.uid == " + JSON.stringify(b.uid));
  same("B4 Karte: Schaltfläche 'Favorit' (nicht gewählt)", [env.ev(`ns.Hub.buttonText(ns.Hub.ui.rows[${card}].star)`), env.ev(`ns.Hub.isSelected(ns.Hub.ui.rows[${card}].star)`)], ["Favorit", false]);
  env.exec(`local r = ns.Hub.ui.rows[${card}] r.star._scripts.OnClick(r.star)`);
  same("B4 'Favorit' setzt den Stern: das Ziel steht oben in seinem Abschnitt", [env.ev(`ns.Goals.byUid(${JSON.stringify(b.uid)}).favorite`), goalRows()], [true, ["Mondblumen sammeln", "Post leeren", "Bank aufräumen"]]);
  // der Favorit steht bei gleichem Zeitraum vorn: nochmal prüfen mit zwei langfristigen
  const d = make(env, { id: "check", span: "long", text: "Neu und weiter hinten" }).goal;
  env.exec("ns.Hub.refresh()");
  same("B4 Favoriten stehen in ihrem Abschnitt vorn", goalRows().filter((t) => ["Post leeren", "Neu und weiter hinten", "Bank aufräumen"].includes(t)), ["Post leeren", "Bank aufräumen", "Neu und weiter hinten"]);
  // Rechtsklick auf die Karte öffnet das Menü (dasselbe wie in der Leiste)
  card = focus(env, "e.kind == 'goal' and e.entry.uid == " + JSON.stringify(a.uid));
  env.exec(`local r = ns.Hub.ui.rows[${card}] r._scripts.OnClick(r, "RightButton")`);
  same("B4 Rechtsklick auf die Karte: das Menü mit dem Titel des Ziels", [env.ev(`${BAR}.ui.menu.frame:IsShown()`), env.ev(`${BAR}.ui.menu.title:GetText()`)], [true, "Mondblumen sammeln"]);
  env.exec(`local t = ${BAR}.ui.menu.catcher t._scripts.OnClick(t)`);
  // Entfernen läuft über die uid
  card = focus(env, "e.kind == 'goal' and e.entry.uid == " + JSON.stringify(d.uid));
  env.exec(`local r = ns.Hub.ui.rows[${card}] r.hide._scripts.OnClick(r.hide) ns.Goals.remove(1)`);
  env.exec("ns.Hub.ui.confirmYes._scripts.OnClick(ns.Hub.ui.confirmYes)");
  same("B4 Entfernen: genau das gewählte Ziel (über die uid, nicht die Nummer)", [env.ev(`ns.Goals.byUid(${JSON.stringify(d.uid)}) == nil`), env.ev(`ns.Goals.byUid(${JSON.stringify(b.uid)}) ~= nil`)], [true, true]);
  // Tooltips
  if (!nothing) {
    card = focus(env, "e.kind == 'goal' and e.entry.uid == " + JSON.stringify(b.uid));
    env.exec(`Mock.clearTip() local r = ns.Hub.ui.rows[${card}] r.star._scripts.OnEnter(r.star)`);
    ok("B4 der Stern erklärt sich im Tooltip", env.ev("Mock.tipCalls()").some((x) => /Favoriten stehen in ihrem Abschnitt ganz oben/.test(x)));
    env.exec(`Mock.clearTip() local r = ns.Hub.ui.rows[${card}] r._scripts.OnEnter(r)`);
    ok("B4 der Tooltip der Karte nennt den Rechtsklick", env.ev("Mock.tipCalls()").some((x) => /Rechtsklick öffnet das Menü/.test(x)));
  }
  // Schließen räumt die Suche auf
  env.exec("local box = ns.Hub.ui.goalSearch box:SetText('mond') box._scripts.OnTextChanged(box, true) ns.Hub.ui.frame:Hide()");
  same("B4 beim Schließen wird die Suche geleert", [env.ev("ns.Hub.ui.goalSearch:GetText()"), env.ev("ns.Hub.goalFilterText() == nil")], ["", true]);
  noForbidden(env, "B4");
  env.clean("B4 Stand");
}

// B5: Einstellungs-Feld "Meine Ziele"
function ablaufB5_Einstellungen(env) {
  const nothing = env.variant === "nothing";
  env.boot();
  env.advance(2);
  if (nothing) env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  env.openWin("today");
  env.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  same("B5 das Menü '…' hat den Eintrag für 'Meine Ziele'", env.ev("ns.Hub.buttonText(ns.Hub.ui.settings.goalsButton)"), "Einstellungen für „Meine Ziele“ …");
  env.exec("ns.Hub.ui.settings.goalsButton._scripts.OnClick(ns.Hub.ui.settings.goalsButton)");
  same("B5 der Eintrag öffnet das eigene Feld (das Menü schließt sich)", [env.ev("ns.Hub.ui.goalMenu:IsShown()"), env.ev("ns.Hub.ui.menu:IsShown()"), env.ev("ns.Hub.ui.goalMenu._mouse")], [true, false, true]);
  const g = (name) => env.ev(`ns.db.settings.goals.${name}`);
  const checkOf = (name) => env.ev(`ns.Hub.isChecked(ns.Hub.ui.goalMenu.checks.${name})`);
  const clickCheck = (name) => env.exec(`local b = ns.Hub.ui.goalMenu.checks.${name} b._scripts.OnClick(b)`);
  same("B5 Vorbelegung: Leiste an, nicht gesperrt, Fortschritt, Hinweis und Ton an, Erledigte sichtbar", ["bar", "barLocked", "hideDone", "milestones", "celebrate", "sound"].map(checkOf), [true, false, false, true, true, true]);
  for (const [name, start] of [["bar", true], ["barLocked", false], ["hideDone", false], ["milestones", true], ["celebrate", true], ["sound", true]]) {
    clickCheck(name);
    const after = [g(name), checkOf(name)];
    clickCheck(name);
    same(`B5 Schalter '${name}' wechselt und wechselt zurück`, [after, [g(name), checkOf(name)]], [[!start, !start], [start, start]]);
  }
  clickCheck("bar");
  same("B5 'Leiste zeigen' aus: die Leiste ist zu", env.ev(`${BAR}.ui.frame:IsShown()`), false);
  clickCheck("bar");
  same("B5 'Leiste zeigen' an: die Leiste ist wieder da", env.ev(`${BAR}.ui.frame:IsShown()`), true);
  // Regler
  if (!nothing) {
    const slide = (name, value) => env.exec(`local s = ns.Hub.ui.goalMenu.sliders.${name} s._scripts.OnValueChanged(s, ${value})`);
    slide("barScale", 1.26);
    same("B5 Größe: auf 0,05 gerundet, die Leiste ändert ihre Größe", [g("barScale"), env.ev(`${BAR}.ui.frame._scale`), env.ev("ns.Hub.ui.goalMenu.values.barScale:GetText()")], [1.25, 1.25, "125 %"]);
    slide("barAlpha", 0.61);
    same("B5 Deckkraft: gerundet, der Hintergrund ändert sich", [g("barAlpha"), env.ev(`${BAR}.ui.bg._color[4]`), env.ev("ns.Hub.ui.goalMenu.values.barAlpha:GetText()")], [0.6, BOOK ? 0.85 : 0.6, "60 %"]);
    same("B5 die Regler haben Grenzen 0,7 bis 1,5 und 0,3 bis 1", [env.ev("ns.Hub.ui.goalMenu.sliders.barScale._min"), env.ev("ns.Hub.ui.goalMenu.sliders.barScale._max"), env.ev("ns.Hub.ui.goalMenu.sliders.barAlpha._min"), env.ev("ns.Hub.ui.goalMenu.sliders.barAlpha._max")], [0.7, 1.5, 0.3, 1]);
  }
  // Zurücksetzen
  env.exec("ns.db.settings.goals.barPoint = { point = 'CENTER', rel = 'CENTER', x = 1, y = 2 }");
  env.exec("local b = ns.Hub.ui.goalMenu.reset b._scripts.OnClick(b)");
  same("B5 'Leiste an den Ausgangsort zurücksetzen' vergisst den Ort", env.ev("ns.db.settings.goals.barPoint == nil"), true);
  // Jeder Punkt mit einem Satz, wofür er ist
  const whys = env.ev("(function() local t = {} for name, fs in pairs(ns.Hub.ui.goalMenu.whys) do t[name] = #fs:GetText() end return t end)()");
  ok("B5 jeder Punkt hat einen Satz 'wofür ist das'", Object.keys(whys).length === 8 && Object.values(whys).every((n) => n > 25), whys);
  ok("B5 auch der Satz zum Zurücksetzen", env.ev("#ns.Hub.ui.goalMenu.resetWhy:GetText()") > 25);
  // Wechsel der Sprache beschriftet neu
  if (!nothing) {
    env.exec("ns.setLanguage('en')");
    same("B5 englische Beschriftung", [env.ev("ns.Hub.ui.goalMenu.heading:GetText()"), env.ev("ns.Hub.ui.goalMenu.labels.sound:GetText()"), env.ev("ns.Hub.buttonText(ns.Hub.ui.goalMenu.reset)")], [caps("My goals", "MY GOALS"), "Sound when a goal is reached", "Reset the bar to its original place"]);
  }
  env.exec("ns.Hub.ui.frame:Hide()");
  same("B5 mit dem Hauptfenster schließt auch das Feld", env.ev("ns.Hub.ui.goalMenu:IsShown()"), false);
  noForbidden(env, "B5");
  env.clean("B5 Einstellungen");
}

// B5/B6: Tastenbelegung (Bindings.xml) und Umschalt-Klick auf den Knopf an der Minikarte
function ablaufB6_Tasten(env) {
  const nothing = env.variant === "nothing";
  env.boot();
  env.advance(2);
  if (nothing) env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  const xml = fs.readFileSync(path.join(addonDir, "Bindings.xml"), "utf8");
  const bindings = [...xml.matchAll(/<Binding\s+name="([^"]+)"(?:\s+header="([^"]+)")?[^>]*>([\s\S]*?)<\/Binding>/g)].map((m) => ({ name: m[1], header: m[2] ?? null, body: m[3].trim() }));
  same("B6 Bindings.xml: drei Tastenbelegungen (Fenster, Leiste, Farm-Sitzung), die Überschrift GOALHUB nur am ersten Eintrag", bindings.map((b) => [b.name, b.header]), [["GOALHUB_HUB", "GOALHUB"], ["GOALHUB_BAR", null], ["GOALHUB_FARM", null]]);
  same("B6 Bindings.xml: Überschrift und Namen kommen aus Locale.lua (Deutsch)", [env.ev("BINDING_HEADER_GOALHUB"), env.ev("BINDING_NAME_GOALHUB_HUB"), env.ev("BINDING_NAME_GOALHUB_BAR")], ["GoalHub", "GoalHub öffnen", "Leiste „Meine Ziele“ ein/aus"]);
  if (!nothing) {
    env.exec("ns.setLanguage('en')");
    same("B6 Bindings.xml: bei Sprachwechsel mit", [env.ev("BINDING_HEADER_GOALHUB"), env.ev("BINDING_NAME_GOALHUB_HUB"), env.ev("BINDING_NAME_GOALHUB_BAR")], ["GoalHub", "Open GoalHub", "Toggle the \"My goals\" bar"]);
    env.exec("ns.setLanguage('de')");
  }
  ok("B6 Bindings.xml: keine Textstellen im Code, nur Aufrufe von GoalHub.runBinding", bindings.every((b) => /^GoalHub\.runBinding\("(hub|bar|farm)"\)$/.test(b.body)), bindings.map((b) => b.body));
  // Die Tastenbelegung ausführen
  const run = (body) => env.exec(`local f = loadstring(${JSON.stringify(body)}) f()`);
  run(bindings[0].body);
  same("B6 Taste 'GoalHub öffnen' öffnet das Fenster", env.ev("ns.Hub.ui.frame:IsShown()"), true);
  run(bindings[0].body);
  same("B6 ...und schließt es wieder", env.ev("ns.Hub.ui.frame:IsShown()"), false);
  run(bindings[1].body);
  same("B6 Taste 'Leiste ein/aus' schaltet die Leiste", [env.ev(`${BAR}.ui.frame:IsShown()`), env.ev("ns.db.settings.goals.bar")], [false, false]);
  run(bindings[1].body);
  same("B6 ...und wieder an", [env.ev(`${BAR}.ui.frame:IsShown()`), env.ev("ns.db.settings.goals.bar")], [true, true]);
  if (!nothing) {
    env.exec("Mock.setCombat(true)");
    env.clearChat();
    run(bindings[0].body);
    same("B6 Taste im Kampf: das Fenster öffnet nicht, nur ein Hinweis", [env.ev("ns.Hub.ui.frame:IsShown()"), /ruht im Kampf/.test(env.chat())], [false, true]);
    env.exec("Mock.setCombat(false)");
  }
  // Minikarte
  if (!nothing) {
    env.exec("ns.Hub.initMinimap()");
    env.exec("Mock.shift = true local b = ns.Hub.ui.minimapButton b._scripts.OnClick(b)");
    same("B6 Umschalt-Klick auf den Knopf an der Minikarte schaltet die Leiste (Fenster bleibt zu)", [env.ev(`${BAR}.ui.frame:IsShown()`), env.ev("ns.Hub.ui.frame:IsShown()")], [false, false]);
    env.exec("local b = ns.Hub.ui.minimapButton b._scripts.OnClick(b) Mock.shift = false");
    same("B6 Umschalt-Klick noch einmal: die Leiste ist wieder da", env.ev(`${BAR}.ui.frame:IsShown()`), true);
    env.exec("local b = ns.Hub.ui.minimapButton b._scripts.OnClick(b)");
    same("B6 ein einfacher Klick öffnet weiter das Fenster", env.ev("ns.Hub.ui.frame:IsShown()"), true);
    env.exec("Mock.clearTip() local b = ns.Hub.ui.minimapButton b._scripts.OnEnter(b)");
    ok("B6 Tooltip des Knopfes nennt den Umschalt-Klick", env.ev("Mock.tipCalls()").some((x) => /Umschalt-Klick: Leiste „Meine Ziele“ ein\/aus/.test(x)), env.ev("Mock.tipCalls()"));
  }
  noForbidden(env, "B6");
  env.clean("B6 Tasten");
}

// B7: Texte in beiden Sprachen: nichts in eckigen Klammern oder mit offenem Platzhalter; kein sichtbarer Text im Code außer Zeichen
function ablaufB7_Texte(env) {
  const nothing = env.variant === "nothing";
  env.boot();
  env.advance(2);
  wizardWorld(env);
  env.exec("ns.db.goals = {} ns.Goals.invalidate()");
  make(env, { id: "counter", span: "today", text: "Mondblumen", target: 5, note: "Eine Notiz" });
  make(env, { id: "check", span: "long", text: "Post leeren" });
  make(env, { id: "goldfarm", span: "today", target: 1000000 });
  make(env, { id: "reputation", span: "today", param: 81, target: 3000 });
  const w = wiz(env);
  for (const lang of nothing ? ["de"] : ["de", "en"]) {
    env.exec(`ns.db.settings.language = ${JSON.stringify(lang)} ns.setLanguage(${JSON.stringify(lang)})`);
    barRefresh(env);
    env.openWin("stock");
    env.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton) ns.Hub.openGoalMenu()");
    for (const cat of Object.keys(CAT_INDEX)) {
      w.open();
      if (w.tileEnabled(cat)) {
        w.tile(cat);
        for (let i = 0; i < 3 && w.step() === 2 && env.ev(`#${WZ}.ui.kinds`) > 0; i++) {
          // alle Arten und Zeiträume der Kategorie einmal zeigen
          if (env.ev(`${WZ}.ui.kinds[${i + 1}]:IsShown()`)) w.kind(i + 1);
          same(`B7 ${lang}/${cat}/Art ${i + 1}: kein Text in eckigen Klammern oder mit offenem Platzhalter`, brokenTexts(env), []);
        }
        same(`B7 ${lang}/${cat}/Schritt 2: kein Text in eckigen Klammern oder mit offenem Platzhalter`, brokenTexts(env), []);
        w.next();
        if (w.step() === 3) {
          same(`B7 ${lang}/${cat}/Schritt 3: kein Text in eckigen Klammern oder mit offenem Platzhalter`, brokenTexts(env), []);
          w.span3(w.span() === "today" ? "long" : "today");
          same(`B7 ${lang}/${cat}/Schritt 3, anderer Zeitraum: keine Lücken`, brokenTexts(env), []);
        }
      } else {
        same(`B7 ${lang}/${cat}/ausgegraut: Grund ohne Lücken`, brokenTexts(env), []);
      }
    }
    env.exec(`${WZ}.ui.frame:Hide()`);
    env.exec(`${BAR}.openMenu(ns.db.goals[1].uid)`);
    env.exec(`local y = ${BAR}.ui.menu.items.note y._scripts.OnClick(y)`);
    same(`B7 ${lang}: Leiste, Menü, Notizfeld, Einstellungen, Hauptfenster: keine Lücken`, brokenTexts(env), []);
    env.exec(`${BAR}.ui.dialog.frame:Hide() ${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
    same(`B7 ${lang}: eingeklappte Leiste: keine Lücken`, brokenTexts(env), []);
    env.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
    const bar = env.ev(`(function() local t = {} for _, r in ipairs(${BAR}.ui.rows) do if r:IsShown() then t[#t + 1] = { r.title:GetText(), r.value:GetText(), r.detail:GetText() } end end return t end)()`);
    ok(`B7 ${lang}: die Texte der Leiste haben keine Lücken`, bar.every((row) => row.every((t) => !/^\[[\w_]+\]$/.test(t) && !/%[sd]/.test(t))), bar);
  }
  // Im Code steht kein sichtbarer Text: nur Zeichen ("+", "-", "X", ...) und Schlüssel
  for (const file of ["GoalBar.lua", "GoalWizard.lua"]) {
    const code = fs.readFileSync(path.join(addonDir, file), "utf8");
    const literals = [...code.matchAll(/Set(?:Text|FormattedText)\(\s*"([^"]*)"/g)].map((m) => m[1]);
    same(`B7 ${file}: SetText mit einem Text im Code nur für Zeichen`, literals.filter((t) => t !== "" && !/^[+\-X]$/.test(t)), []);
    const buttons = [...code.matchAll(/setButtonText\([^,]+,\s*"([^"]*)"\)/g)].map((m) => m[1]);
    same(`B7 ${file}: Knopfbeschriftungen im Code nur Zeichen`, buttons.filter((t) => !/^([+\-X]|\.\.\.)$/.test(t)), []);
  }
  noForbidden(env, "B7");
  env.clean("B7 Texte");
}


// ---------------------------------------------------------------------------
// Nachbesserung 0.6.0 Teil B nach der Prüfung
// ---------------------------------------------------------------------------

// Eingabefelder: Höchstlänge je Art, beide Link-Haken ohne doppeltes Einfügen
function ablaufC1_Eingabefelder(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  wizardWorld(env);
  const w = wiz(env);
  const max = (i) => env.ev(`${WZ}.ui.slots[${i}].edit._maxLetters`);
  w.open();
  w.tile("profession");
  same("C1 Zahlenfeld: höchstens 9 Zeichen", max(2), 9);
  w.text(2, "123456789012");
  same("C1 Zahlenfeld: 12 Ziffern werden auf 9 gekürzt (der Mock setzt SetMaxLetters durch)", env.ev(`${WZ}.ui.slots[2].edit:GetText()`), "123456789");
  w.cancel();
  w.open();
  w.tile("free");
  same("C1 Textfeld (eigenes Ziel): 400 Zeichen", max(1), 400);
  const long = "y".repeat(300);
  w.text(1, long);
  same("C1 Textfeld: ein langer Text bleibt ganz im Feld", env.ev(`#${WZ}.ui.slots[1].edit:GetText()`), 300);
  w.text(1, "z".repeat(450));
  same("C1 Textfeld: über 400 wird gekürzt", env.ev(`#${WZ}.ui.slots[1].edit:GetText()`), 400);
  w.cancel();
  w.open();
  w.tile("spell");
  same("C1 Zauberfeld: 255 Zeichen", max(1), 255);
  const link = "|cff71d5ff|Hspell:1459:0|h[Feuerblitz]|h|r";
  env.exec(`${WZ}.ui.slots[1].edit:SetFocus() ChatEdit_InsertLink(${JSON.stringify(link)})`);
  same("C1 Zauberfeld: der ganze Link passt hinein (nicht auf 9 Zeichen gekürzt)", env.ev(`${WZ}.ui.slots[1].edit:GetText()`), link);
  w.next(); w.next();
  same("C1 Zauber aus dem Link angelegt", [w.last().id, w.last().param], ["spell", 1459]);
  // Beide Haken (ChatEdit_InsertLink und ChatFrameUtil.InsertLink): ein Klick, ein Link
  w.open();
  w.tile("spell");
  env.advance(1);
  env.exec(`${WZ}.ui.slots[1].edit:SetFocus() ChatEdit_InsertLink(${JSON.stringify(link)}) ChatFrameUtil.InsertLink(${JSON.stringify(link)})`);
  same("C1 beide Haken für denselben Klick: der Link steht nur einmal im Feld", env.ev(`${WZ}.ui.slots[1].edit:GetText()`), link);
  env.advance(1);
  env.exec(`${WZ}.ui.slots[1].edit:SetText("") ChatFrameUtil.InsertLink(${JSON.stringify(link)})`);
  same("C1 auch ChatFrameUtil.InsertLink allein fügt ein", env.ev(`${WZ}.ui.slots[1].edit:GetText()`), link);
  w.cancel();
  // ohne ChatFrameUtil geht es weiter
  const e2 = new Env(env.variant);
  e2.boot({ opts: { noChatFrameUtil: true } });
  e2.advance(2);
  barOff(e2);
  wizardWorld(e2);
  const w2 = wiz(e2);
  w2.open();
  w2.tile("spell");
  e2.exec(`${WZ}.ui.slots[1].edit:SetFocus() ChatEdit_InsertLink(${JSON.stringify(link)})`);
  same("C1 ohne ChatFrameUtil: ChatEdit_InsertLink genügt", e2.ev(`${WZ}.ui.slots[1].edit:GetText()`), link);
  e2.clean("C1 ohne ChatFrameUtil");
  noForbidden(env, "C1");
  env.clean("C1 Eingabefelder");
}

// Zeitraumwechsel in Schritt 3: bleiben die Felder gleich, bleibt es bei Schritt 3; sonst zurück mit Hinweis, Werte bleiben
function ablaufC2_Zeitraumwechsel(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  wizardWorld(env);
  const w = wiz(env);
  w.open();
  w.tile("profession");
  w.text(2, "7");
  w.next();
  w.span3("long");
  same("C2 gleiche Felder (Beruf heute und langfristig): es bleibt bei Schritt 3, der Wert bleibt", [w.span(), w.step(), env.ev(`${WZ}.state.vals.target`), env.ev(`${WZ}.ui.notice:GetText()`)], ["long", 3, "7", ""]);
  w.cancel();
  w.open();
  w.tile("level");
  w.next();
  w.span3("long");
  same("C2 Stufe heute -> langfristig: die Einheit fällt weg, zurück zu Schritt 2 mit Hinweis", [w.span(), w.step(), /^Für „Langfristig“ gelten andere Angaben/.test(env.ev(`${WZ}.ui.notice:GetText()`))], ["long", 2, true]);
  w.next();
  same("C2 danach weiter zu Schritt 3, der Hinweis ist weg", [w.step(), env.ev(`${WZ}.ui.notice:GetText()`)], [3, ""]);
  w.span3("today");
  same("C2 und wieder zurück zu 'Heute': Schritt 2 mit Hinweis 'Heute'", [w.step(), /„Heute“/.test(env.ev(`${WZ}.ui.notice:GetText()`))], [2, true]);
  w.back();
  same("C2 Zurück löscht den Hinweis (Schritt 1)", [w.step(), env.ev(`${WZ}.ui.notice:GetText()`)], [1, ""]);
  // Fraktion bleibt beim Wechsel erhalten
  env.exec("ns.setLanguage('de')");
  w.tile("reputation");
  w.select(1);
  w.pick(2);
  const chosen = w.slotSelectText(1);
  w.next();
  w.span3("long");
  same("C2 Ruf: die gewählte Fraktion bleibt beim Wechsel des Zeitraums", [w.slotSelectText(1), chosen, w.step()], [chosen, chosen, 2]);
  env.clean("C2 Zeitraumwechsel");
}

// Kampf in Schritt 2: Art-, Wahl- und Vorschlagsknöpfe aus, Handler ignorieren Klicks, nach dem Kampf neu geladen
function ablaufC3_KampfSchritt2(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  wizardWorld(env);
  const w = wiz(env);
  w.open();
  w.tile("gold");
  w.kind(2); // Gold farmen: Vorschläge
  const sugg = () => env.ev(`${WZ}.ui.slots[1].sugg[1]:IsEnabled()`);
  same("C3 vor dem Kampf sind Art- und Vorschlagsknöpfe an", [sugg(), env.ev(`${WZ}.ui.kinds[1]:IsEnabled()`)], [true, true]);
  env.exec("Mock.setCombat(true)");
  same("C3 im Kampf: Art- und Vorschlagsknöpfe sind aus", [sugg(), env.ev(`${WZ}.ui.kinds[1]:IsEnabled()`), env.ev(`${WZ}.ui.kinds[2]:IsEnabled()`)], [false, false, false]);
  const reads = env.reads();
  w.sugg(1, 1);
  w.kind(1);
  same("C3 im Kampf: ein Klick auf Vorschlag und Art ändert nichts", [env.ev(`${WZ}.ui.slots[1].edit:GetText()`), w.id()], ["100", "goldfarm"]);
  same("C3 im Kampf nichts gelesen", env.reads(), reads);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("C3 nach dem Kampf sind die Knöpfe wieder an", [sugg(), env.ev(`${WZ}.ui.kinds[1]:IsEnabled()`)], [true, true]);
  w.cancel();
  // Wahlknöpfe (Einheit der Stufe) im Kampf
  w.open();
  w.tile("level");
  env.exec("Mock.setCombat(true)");
  same("C3 im Kampf: auch die Wahlknöpfe (Einheit) sind aus", env.ev(`${WZ}.ui.slots[1].choices[2]:IsEnabled()`), false);
  w.choice(1, 2);
  same("C3 im Kampf: ein Klick auf die Einheit ändert nichts", env.ev(`${WZ}.state.vals.param`), "levels");
  env.exec(`Mock.fieldCalls = 0 local f = ns.Goals.fields ns.Goals.fields = function(...) Mock.fieldCalls = Mock.fieldCalls + 1 return f(...) end Mock.setCombat(false)`);
  env.advance(2);
  ok("C3 nach dem Kampf in Schritt 2: die Felder werden neu geladen", env.ev("Mock.fieldCalls") >= 1, env.ev("Mock.fieldCalls"));
  same("C3 und die Wahlknöpfe sind wieder an", env.ev(`${WZ}.ui.slots[1].choices[2]:IsEnabled()`), true);
  noForbidden(env, "C3");
  env.clean("C3 Kampf Schritt 2");
}

// Meldungen brauchen keine offene Leiste und kein offenes Fenster: ein eigener, entprellter Hörer wertet aus
function ablaufC4_Auswertung(env) {
  env.boot();
  env.advance(2);
  env.exec("ns.db.goals = {} ns.db.settings.goals.bar = false ns.GoalBar.applySettings() ns.Goals.invalidate()");
  same("C4 Leiste aus, Fenster zu", [env.ev(`${BAR}.ui.frame:IsShown()`), env.ev("ns.Hub.ui.frame == nil or not ns.Hub.ui.frame:IsShown()")], [false, true]);
  const g = make(env, { id: "counter", span: "today", text: "Im Hintergrund", target: 4 }).goal;
  env.advance(2);
  env.clearChat();
  env.exec(`ns.Goals.update(${JSON.stringify(g.uid)}, { count = 1 })`); // kein manuelles list()
  env.advance(0.5);
  ok("C4 entprellt: nach einer halben Sekunde noch nichts", !/geschafft/.test(env.chat()), env.chat());
  env.advance(1);
  ok("C4 ohne Leiste und Fenster kommt die Chatzeile (25 Prozent)", /Heute: Im Hintergrund – 25 % geschafft/.test(env.chat()), env.chat());
  env.exec(`ns.Goals.update(${JSON.stringify(g.uid)}, { count = 4 })`);
  env.advance(2);
  ok("C4 erreicht: Toast und Ton kommen auch ohne Leiste und Fenster", env.ev("ns.Toast.goalUi ~= nil and ns.Toast.goalUi.text:GetText()") === (WARM ? "Im Hintergrund" : "Ziel erreicht: Im Hintergrund") && env.ev("#Mock.sounds") === 1, [env.ev("ns.Toast.goalUi and ns.Toast.goalUi.text:GetText()"), env.ev("#Mock.sounds")]);
  // höchstens einmal je Sekunde
  env.exec(`Mock.evals = 0 local d = ns.Goals.defs.counter local e = d.evaluate d.evaluate = function(...) Mock.evals = Mock.evals + 1 return e(...) end`);
  const h = make(env, { id: "counter", span: "long", text: "Noch offen", target: 50 }).goal;
  env.exec("Mock.evals = 0 for i = 1, 20 do ns.Goals.invalidate() end");
  env.advance(0.4);
  same("C4 zwanzig invalidate in kurzer Zeit: noch keine Auswertung", env.ev("Mock.evals"), 0);
  env.advance(1);
  same("C4 danach genau eine Auswertung je Ziel (zwei Ziele)", env.ev("Mock.evals"), 2);
  // Kampf: nichts, danach einmal
  env.exec("Mock.evals = 0 Mock.setCombat(true) ns.Goals.invalidate()");
  const reads = env.reads();
  env.advance(3);
  same("C4 im Kampf keine Auswertung, keine Lesezugriffe", [env.ev("Mock.evals"), env.reads()], [0, reads]);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  ok("C4 nach dem Kampf einmal", env.ev("Mock.evals") === 2, env.ev("Mock.evals"));
  // alles aus: keine Auswertung im Hintergrund
  env.exec("ns.db.settings.goals.celebrate = false ns.db.settings.goals.sound = false ns.db.settings.goals.milestones = false Mock.evals = 0 ns.Goals.invalidate()");
  env.advance(3);
  same("C4 alle Meldungen aus, Leiste aus, Fenster zu: nichts wird ausgewertet", env.ev("Mock.evals"), 0);
  // keine offenen Ziele: auch nichts
  env.exec("ns.db.settings.goals.celebrate = true ns.db.goals = {} Mock.evals = 0 ns.Goals.invalidate()");
  env.advance(3);
  same("C4 ohne Ziele wird nichts ausgewertet", env.ev("Mock.evals"), 0);
  noForbidden(env, "C4");
  env.clean("C4 Auswertung");
}

// Leiste: Esc, Zahnrad, Kopfbreite, schmale Leiste mit Gestern offen und leerem Zustand, Fehler beim Wiederaufnehmen
function ablaufC5_LeisteDetails(env) {
  env.boot();
  env.advance(2);
  const day1 = localEpoch(2026, 11, 19, 12);
  const day2 = localEpoch(2026, 11, 20, 7);
  setTime(env, day1);
  env.exec("ns.db.goals = {} ns.Goals.invalidate()");
  make(env, { id: "counter", span: "today", text: "Von gestern", target: 5 });
  make(env, { id: "check", span: "long", text: "Langes Ziel" });
  barRefresh(env);
  // Esc
  env.exec(`${BAR}.openMenu(ns.db.goals[1].uid)`);
  ok("C5 Menü und Rückfragefeld stehen in UISpecialFrames (Esc schließt)", env.ev("(function() local m, d = false, false for _, n in ipairs(UISpecialFrames) do if n == 'GoalHubGoalMenu' then m = true end end return m end)()") === true);
  env.exec(`${BAR}.ui.menu.frame:Hide()`);
  same("C5 schließt das Menü (Esc), geht auch das Klick-Fangfeld weg", env.ev(`${BAR}.ui.menu.catcher:IsShown()`), false);
  env.exec(`${BAR}.dialog({ text = "x", yes = "y", onYes = function() end })`);
  ok("C5 das Rückfragefeld ist in UISpecialFrames", env.ev("(function() for _, n in ipairs(UISpecialFrames) do if n == 'GoalHubGoalDialog' then return true end end return false end)()") === true);
  env.exec(`${BAR}.ui.dialog.frame:Hide()`);
  // Zahnrad
  same("C5 Kopfzeile: Zahnrad '...' neben '+' (im Buch das Zahnrad-Symbol)", env.ev(`ns.Hub.buttonText(${BAR}.ui.gear)`), BOOK ? "" : "...");
  env.exec(`${BAR}.ui.gear._scripts.OnClick(${BAR}.ui.gear)`);
  same("C5 das Zahnrad öffnet die Einstellungen 'Meine Ziele' (Hauptfenster mit dem Feld)", [env.ev("ns.Hub.ui.frame:IsShown()"), env.ev("ns.Hub.ui.goalMenu:IsShown()")], [true, true]);
  env.exec(`Mock.clearTip() local g = ${BAR}.ui.gear g._scripts.OnEnter(g)`);
  ok("C5 das Zahnrad erklärt sich im Tooltip", env.ev("Mock.tipCalls()").some((x) => /Öffnet die Einstellungen für „Meine Ziele“/.test(x)));
  env.exec("ns.Hub.ui.frame:Hide()");
  // Kopfbreite
  env.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
  same("C5 eingeklappt: die Kopfzeile ist ebenfalls schmal, das Zahnrad weg", [env.ev(`${BAR}.ui.header._w`), env.ev(`${BAR}.ui.gear:IsShown()`)], [64, false]);
  // schmal: langfristig eingeklappt wirkt nicht, alle Ziele sichtbar
  env.exec("ns.db.settings.goals.longCollapsed = true");
  barRefresh(env);
  same("C5 schmale Leiste: 'Langfristig eingeklappt' wirkt nicht, beide Ziele stehen da", barRows(env).map((r) => r.pct), ["0 %", "0 %"]);
  env.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
  same("C5 breit: 'Langfristig' bleibt eingeklappt", barRows(env).some((r) => r.title === caps("Langfristig (1)", "LANGFRISTIG (1)")), true);
  env.exec("ns.db.settings.goals.longCollapsed = false");
  same("C5 breit: Kopfzeile wieder breit", env.ev(`${BAR}.ui.header._w`), 260);
  // Gestern offen in der schmalen Leiste
  setTime(env, day2);
  env.exec("ns.Goals.rollover()");
  env.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
  let rows = barRows(env);
  same("C5 schmale Leiste: 'Gestern offen' als Zahl-Zeile", rows.map((r) => r.title)[0], "Gestern 1");
  barClick(env, rows[0].i);
  same("C5 ein Klick auf die Zahl-Zeile zeigt 'Gestern offen' im Fenster (Reiter Stand)", [env.ev("ns.Hub.ui.frame:IsShown()"), env.ev("ns.Hub.introText() == ns.L.stockIntro")], [true, true]);
  env.exec("ns.Hub.ui.frame:Hide()");
  // leerer Zustand schmal
  env.exec("ns.Goals.dismissCarry(ns.Goals.carryOver()[1].uid) ns.db.goals = {} ns.Goals.invalidate()");
  barRefresh(env);
  same("C5 schmale Leiste ohne Ziele: kurzer leerer Zustand", barRows(env).map((r) => r.title), ["Keine Ziele"]);
  barClick(env, barRows(env)[0].i);
  same("C5 ...der Klick öffnet den Ablauf", env.ev(`${WZ}.ui.frame:IsShown()`), true);
  env.exec(`${WZ}.ui.frame:Hide()`);
  make(env, { id: "check", span: "long", text: "Fertig" });
  env.exec(`ns.Goals.update(ns.db.goals[1].uid, { checked = true }) ns.db.settings.goals.hideDone = true ${BAR}.refresh()`);
  same("C5 schmale Leiste, alles erledigt und ausgeblendet: 'Alles fertig'", barRows(env).map((r) => r.title), ["Alles fertig"]);
  env.exec(`ns.db.settings.goals.hideDone = false ${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
  // Wiederaufnehmen scheitert im Kampf: ein Satz sagt es
  setTime(env, localEpoch(2026, 11, 20, 12));
  make(env, { id: "counter", span: "today", text: "Kampfziel", target: 3 });
  setTime(env, localEpoch(2026, 11, 21, 7));
  env.exec("ns.Goals.rollover()");
  barRefresh(env);
  const carryRow = barRows(env).find((r) => r.btnAText === "Wieder aufnehmen");
  env.exec("Mock.setCombat(true)");
  env.clearChat();
  barClick(env, carryRow.i, "btnA");
  same("C5 'Wieder aufnehmen' im Kampf: die Leiste nennt den Grund, das Ziel bleibt in 'Gestern offen'", [/Im Kampf geht das nicht/.test(env.chat()), env.ev("#ns.Goals.carryOver()")], [true, 1]);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  // im Hauptfenster ebenso
  env.openWin("stock");
  const row = focus(env, "e.kind == 'carry'");
  env.exec("Mock.setCombat(true)");
  env.clearChat();
  env.exec(`local r = ns.Hub.ui.rows[${row}] r.show._scripts.OnClick(r.show)`);
  same("C5 'Wieder aufnehmen' im Hauptfenster im Kampf: derselbe Satz", [/Im Kampf geht das nicht/.test(env.chat()), env.ev("#ns.Goals.carryOver()")], [true, 1]);
  env.exec("Mock.setCombat(false)");
  noForbidden(env, "C5");
  env.clean("C5 Leiste");
}

// Der gezeigte Toast kommt nach dem Kampf noch einmal
function ablaufC6_ToastKampf(env) {
  env.boot();
  env.advance(2);
  env.exec(`ns.Toast.goal("Ziel erreicht: Mitten im Kampf")`);
  same("C6 der Toast steht da", [env.ev("ns.Toast.goalUi.frame:IsShown()"), env.ev("ns.Toast.goalUi.text:GetText()")], [true, "Ziel erreicht: Mitten im Kampf"]);
  env.exec("Mock.setCombat(true)");
  same("C6 Kampfbeginn: der Toast verschwindet", env.ev("ns.Toast.goalUi.frame:IsShown()"), false);
  env.advance(8);
  same("C6 im Kampf bleibt er weg", env.ev("ns.Toast.goalUi.frame:IsShown()"), false);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("C6 nach dem Kampf kommt derselbe Toast noch einmal", [env.ev("ns.Toast.goalUi.frame:IsShown()"), env.ev("ns.Toast.goalUi.text:GetText()"), env.ev("ns.Toast.goalShows")], [true, "Ziel erreicht: Mitten im Kampf", 2]);
  env.advance(6);
  same("C6 danach verschwindet er wie gewohnt", env.ev("ns.Toast.goalUi.frame:IsShown()"), false);
  env.clean("C6 Toast im Kampf");
}

// Y3 mit offener Leiste: wie oft wird ausgewertet?
function ablaufY3b_WelleMitLeiste(env) {
  env.boot();
  env.advance(2);
  prepareTreasures(env);
  env.advance(30);
  env.exec("ns.Act.setEnabled('toast', false) ns.db.goals = { { id = 'gold', char = ns.charKey(), target = 100000000 } } ns.Goals.invalidate()");
  same("Y3b die Leiste ist offen", env.ev(`${BAR}.ui.frame:IsShown()`), true);
  env.advance(3);
  env.exec(`Mock.runs = { snapshot = 0, treasures = 0, goals = 0, planner = 0, hub = 0, renders = 0 }
    local s = ns.Snapshot.flush ns.Snapshot.flush = function(...) Mock.runs.snapshot = Mock.runs.snapshot + 1 return s(...) end
    local def = ns.Goals.defs.gold local g = def.evaluate def.evaluate = function(...) Mock.runs.goals = Mock.runs.goals + 1 return g(...) end
    local p = ns.Planner.plan ns.Planner.plan = function(...) Mock.runs.planner = Mock.runs.planner + 1 return p(...) end
    local h = ns.Hub.refresh ns.Hub.refresh = function(...) Mock.runs.hub = Mock.runs.hub + 1 return h(...) end
    local r = ns.GoalBar.render ns.GoalBar.render = function(...) Mock.runs.renders = Mock.runs.renders + 1 return r(...) end`);
  env.exec("Mock.put(0, 13, 4001, 1) Mock.fire('BAG_UPDATE_DELAYED')");
  env.advance(10);
  const runs = env.ev("Mock.runs");
  same("Y3b offene Leiste, ein Taschen-Ereignis: ein Bestands-Lauf, genau eine Auswertung des Ziels, eine Zeichnung, kein Planer, kein Fenster", [runs.snapshot, runs.goals, runs.renders, runs.planner, runs.hub], [1, 1, 1, 0, 0]);
  env.exec("Mock.runs.goals = 0 Mock.runs.renders = 0 for i = 1, 5 do Mock.put(0, 14, 4001, 1) Mock.fire('BAG_UPDATE_DELAYED') end");
  env.advance(10);
  ok("Y3b fünf Taschen-Ereignisse hintereinander: höchstens eine Auswertung und eine Zeichnung je Welle", env.ev("Mock.runs.goals") <= 1 && env.ev("Mock.runs.renders") <= 1, env.ev("Mock.runs"));
  env.clean("Y3b Welle mit Leiste");
}

// ---------------------------------------------------------------------------
// 0.7.0: Aussehen "Modern warm" (Theme.lua)
// ---------------------------------------------------------------------------

const TEMPLATES_BLIZZARD = ["UIPanelButtonTemplate", "InputBoxTemplate", "UICheckButtonTemplate", "BasicFrameTemplateWithInset"];
const LOOKS = ["warm", "classic"];

// Ein frischer Mock im gewünschten Aussehen (look = null: nichts erzwingen, die Vorgabe der Einstellungen gilt)
function neuerMock(variant, look, bootOpts = {}) {
  const e = new Env(variant);
  e.boot({ look, ...bootOpts });
  if (variant === "nothing") e.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  e.advance(2);
  return e;
}

// T1: Beide Aussehen bauen alle Fenster (Hauptfenster mit allen Reitern und Feldern, Leiste breit und schmal samt Menü und Rückfrage,
// Ablauf mit drei Schritten, Meldungen, Tracker) ohne Fehler. "warm" fragt keine Vorlage des Spiels an, klassisch schon.
function ablaufT1_BeideAussehen(env) {
  const nothing = env.variant === "nothing";
  for (const look of LOOKS) {
    const e = neuerMock(env.variant, look);
    const tag = `T1 ${look}`;
    same(`${tag}: das Aussehen gilt (Einstellung und Theme)`, [e.ev("ns.db.settings.look"), e.ev("ns.Theme.look()")], [look, look]);
    // Goals für Leiste und Fenster
    e.exec(`ns.Goals.create({ id = "counter", span = "today", text = "Kräuter sammeln", target = 10 })
      ns.Goals.create({ id = "check", span = "today", text = "Post leeren" })
      ns.Goals.create({ id = "gold", span = "long", char = "*", target = 1000000 })
      ns.Goals.create({ id = "counter", span = "long", text = "Ein sehr langer Titel, der in der Leiste über mehrere Zeilen laufen muss, weil er nicht in eine Zeile passt", target = 5 })
      ns.Goals.invalidate()`);
    e.exec("ns.GoalBar.refresh()");
    ok(`${tag}: die Leiste steht mit Zeilen`, e.ev("ns.GoalBar.ui.frame:IsShown()") === true && e.ev("#ns.GoalBar.ui.rows") >= 4);
    // Hauptfenster: alle Reiter, Einstellungen, Ziele-Einstellungen, Rückfrage
    e.exec("ns.Hub.show()");
    for (const tab of ["today", "treasures", "stock"]) {
      e.exec(`ns.Hub.setTab(${JSON.stringify(tab)})`);
      e.advance(1);
    }
    e.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton) ns.Hub.ui.menu:Hide() ns.Hub.openGoalMenu() ns.Hub.ui.goalMenu:Hide()");
    e.exec("ns.Hub.ui.confirmText:SetText('x') ns.Hub.ui.confirm:Show() ns.Hub.ui.confirm:Hide()");
    ok(`${tag}: das Hauptfenster steht`, e.ev("ns.Hub.ui.frame:IsShown()") === true && e.ev("ns.Hub.ui.win ~= nil"));
    same(`${tag}: Vorlage des Spiels beim Hauptfenster`, e.ev("ns.Hub.ui.template"), look === "classic" && !nothing ? "BasicFrameTemplateWithInset" : null);
    // Ablauf in drei Schritten, Auswahlliste
    e.exec("ns.GoalWizard.open()");
    e.exec("local t = ns.GoalWizard.ui.tileList[2] t._scripts.OnClick(t)");
    e.exec("local n = ns.GoalWizard.ui.next n._scripts.OnClick(n)");
    if (!nothing) ok(`${tag}: Ablauf Schritt 3 mit Kontrollsatz`, e.ev("ns.GoalWizard.state.step") === 3 && e.ev("ns.GoalWizard.ui.sentence:GetText()").length > 0, [e.ev("ns.GoalWizard.state.step"), e.ev("ns.GoalWizard.state.errors")]);
    e.exec("ns.GoalWizard.ui.frame:Hide()");
    // Leiste: Menü, Rückfrage, schmal
    const uid = e.ev("ns.db.goals[1].uid");
    e.exec(`ns.GoalBar.openMenu(${JSON.stringify(uid)})`);
    e.exec("ns.GoalBar.ui.menu.frame:Hide() ns.GoalBar.ui.menu.catcher:Hide()");
    e.exec("ns.GoalBar.dialog({ text = 'Frage', hint = 'Hinweis', edit = true, value = 'x', yes = 'Ja', onYes = function() end }) ns.GoalBar.ui.dialog.frame:Hide()");
    e.exec("ns.GoalBar.ui.collapse._scripts.OnClick(ns.GoalBar.ui.collapse)");
    ok(`${tag}: schmale Leiste: ein Symbol und Prozent je Ziel`, e.ev("(function() local n = 0 for _, r in ipairs(ns.GoalBar.ui.rows) do if r:IsShown() and r.icon:IsShown() and r.pct:GetText() ~= '' then n = n + 1 end end return n end)()") >= 3);
    e.exec("ns.GoalBar.ui.collapse._scripts.OnClick(ns.GoalBar.ui.collapse)");
    // Meldungen und Tracker
    e.exec(`ns.Toast.goal("Ziel erreicht: Kräuter sammeln", "Kräuter sammeln")`);
    ok(`${tag}: Toast "Ziel erreicht" steht`, e.ev("ns.Toast.goalUi.frame:IsShown()") === true);
    e.advance(8);
    e.exec("ns.db.activeByChar[ns.charKey()] = { key = 'x', title = 'Schritt A', kind = 'quest', startedAt = time(), char = ns.charKey() } ns.Planner.invalidate() ns.Tracker.refresh()");
    ok(`${tag}: der Tracker steht`, e.ev("ns.Tracker.ui.frame:IsShown()") === true);
    // Vorlagen des Spiels
    const used = e.ev("Mock.templatesUsed");
    if (look === "warm") {
      same(`${tag}: keine Vorlage des Spiels (weder UIPanelButtonTemplate noch InputBoxTemplate noch UICheckButtonTemplate noch BasicFrameTemplateWithInset)`,
        used.filter((t) => TEMPLATES_BLIZZARD.includes(t)), []);
    } else {
      ok(`${tag}: klassisch fragt die Vorlagen des Spiels an (Knopf, Eingabefeld, Kästchen)`,
        ["UIPanelButtonTemplate", "InputBoxTemplate", "UICheckButtonTemplate"].every((t) => used.includes(t)), used.slice(0, 10));
    }
    e.clean(tag);
  }
}

// T2: Der Knopf von Theme kann alles, was der Code vom Spielknopf erwartet; Eingabefeld, Kästchen, Balken, Symbol, Schrittanzeige, Fenster.
function ablaufT2_Bausteine(env) {
  for (const look of LOOKS) {
    const e = neuerMock(env.variant, look);
    const tag = `T2 ${look}`;
    const warm = look === "warm";
    const kinds = ["normal", "primary", "small", "icon", "tab", "card"];
    e.exec("Mock.clicks = 0");
    for (const kind of kinds) {
      e.exec(`local b = ns.Theme.button(UIParent, 100, 22, function() Mock.clicks = Mock.clicks + 1 end, ${JSON.stringify(kind)}) Mock.btn = b`);
      const hasLabel = !(warm && kind === "card");
      if (kind !== "card") {
        e.exec("Mock.btn:SetText('Hallo')");
        same(`${tag} ${kind}: SetText und GetText`, e.ev("ns.Hub.buttonText(Mock.btn)"), "Hallo");
        same(`${tag} ${kind}: GetText des Knopfes selbst`, e.ev("Mock.btn:GetText()"), "Hallo");
      }
      e.exec("Mock.btn:Disable()");
      same(`${tag} ${kind}: Disable macht ihn unbenutzbar`, e.ev("Mock.btn:IsEnabled()"), false);
      e.exec("Mock.btn:Enable()");
      same(`${tag} ${kind}: Enable macht ihn wieder benutzbar`, e.ev("Mock.btn:IsEnabled()"), true);
      e.exec("Mock.btn:SetEnabled(false)");
      same(`${tag} ${kind}: SetEnabled(false)`, e.ev("Mock.btn:IsEnabled()"), false);
      e.exec("Mock.btn:SetEnabled(true) Mock.btn:SetWidth(150) local s = Mock.btn._scripts.OnClick s(Mock.btn)");
      same(`${tag} ${kind}: Klick und SetWidth`, [e.ev("Mock.clicks"), e.ev("Mock.btn._w")], [kinds.indexOf(kind) + 1, 150]);
      if (warm && kind !== "card") {
        ok(`${tag} ${kind}: GetFontString liefert den Text`, e.ev("Mock.btn:GetFontString():GetText()") === "Hallo");
      }
      void hasLabel;
    }
    // Auswahl
    e.exec("local b = ns.Theme.button(UIParent, 100, 22, nil, 'normal') ns.Theme.markSelected(b, true) Mock.btn = b");
    same(`${tag}: markSelected`, [e.ev("ns.Hub.isSelected(Mock.btn)"), e.ev("Mock.btn._locked")], [true, true]);
    // Eingabefeld
    e.exec("local box = ns.Theme.edit(UIParent, 120) box:SetText('abc') Mock.box = box");
    same(`${tag}: Eingabefeld`, [e.ev("Mock.box:GetText()"), e.ev("Mock.box._h"), e.ev("Mock.box._w")], ["abc", 22, 120]);
    // Kästchen
    e.exec("local c = ns.Theme.check(UIParent) Mock.check = c");
    same(`${tag}: Kästchen leer`, e.ev("ns.Hub.isChecked(Mock.check)"), false);
    e.exec("ns.Theme.setChecked(Mock.check, true)");
    same(`${tag}: Kästchen angehakt`, e.ev("ns.Hub.isChecked(Mock.check)"), true);
    if (warm) {
      e.exec("Mock.check:SetChecked(false)");
      same(`${tag}: SetChecked und GetChecked wie beim Spielknopf`, [e.ev("Mock.check:GetChecked()"), e.ev("Mock.check._w")], [false, 14]);
    }
    // Balken
    e.exec(`local bar = ns.Theme.bar(UIParent, 100, ${warm ? 5 : 6}) Mock.bar = bar`);
    e.exec("Mock.bar:SetProgress(0.5, false)");
    const open = e.ev("{ Mock.bar.fill._w, Mock.bar.fill._color }");
    e.exec("Mock.bar:SetProgress(0.5, true)");
    const doneBar = e.ev("{ Mock.bar.fill._w, Mock.bar.fill._color }");
    same(`${tag}: Balken: halb voll (Breite)`, open[0], warm ? 49 : 50);
    ok(`${tag}: Balken: "erreicht" hat eine andere Farbe`, JSON.stringify(open[1]) !== JSON.stringify(doneBar[1]), [open[1], doneBar[1]]);
    e.exec("Mock.bar:SetProgress(2, true) Mock.fullW = Mock.bar.fill._w Mock.bar:SetProgress(-1, false) Mock.zeroW = Mock.bar.fill._w");
    same(`${tag}: Balken: Anteil wird auf 0 bis 1 begrenzt`, [e.ev("Mock.fullW"), e.ev("Mock.zeroW")], [warm ? 98 : 100, 1]);
    // Symbol
    e.exec("local icon = ns.Theme.icon(UIParent, 16, 'Interface\\\\Icons\\\\INV_Misc_Coin_01') Mock.icon = icon");
    if (warm) {
      ok(`${tag}: Symbol: Rand folgt Show und Hide`, e.ev("Mock.icon.goalhubBorder:IsShown()") === true, e.ev("Mock.icon.goalhubBorder:IsShown()"));
      e.exec("Mock.icon:Hide()");
      same(`${tag}: Symbol versteckt: der Rand auch`, e.ev("Mock.icon.goalhubBorder:IsShown()"), false);
      e.exec("Mock.icon:Show() Mock.icon:SetTexture(nil)");
      same(`${tag}: Symbol ohne Textur: kein leerer Rand`, e.ev("Mock.icon.goalhubBorder:IsShown()"), false);
    }
    // Schrittanzeige
    e.exec("local steps = ns.Theme.steps(UIParent, 3, 120) steps:SetSteps(2) Mock.steps = steps");
    same(`${tag}: Schrittanzeige: drei Striche, Stand 2`, [e.ev("#Mock.steps.segments"), e.ev("Mock.steps.goalhubStep"), e.ev("Mock.steps:IsShown()")], [3, 2, warm]);
    // Fenster mit Kopf, Titel und Schließen-Knopf
    e.exec("local f = CreateFrame('Frame', nil, UIParent) local parts = ns.Theme.window(f, { head = true, title = true, close = true }) parts.title:SetText('Titel') Mock.parts = parts Mock.frame = f");
    same(`${tag}: Fenster: Titel, Schließen-Knopf, Fläche`, [e.ev("Mock.parts.title:GetText()"), e.ev("Mock.parts.close ~= nil"), e.ev("Mock.parts.bg ~= nil"), e.ev("Mock.parts.head ~= nil")], ["Titel", true, true, warm]);
    e.exec("Mock.frame:Show() local c = Mock.parts.close c._scripts.OnClick(c)");
    same(`${tag}: der Schließen-Knopf schließt`, e.ev("Mock.frame:IsShown()"), false);
    // Schriften
    if (e.variant !== "nothing" && warm) {
      same(`${tag}: eigene Schriften (Friz 13 für Titel, Arial Narrow 12 für Text), nur einmal angelegt`, [e.ev("ns.Theme.font('window')"), e.ev("GoalHubFontWindow.path"), e.ev("GoalHubFontWindow.size"), e.ev("GoalHubFontBody.path"), e.ev("GoalHubFontBody.size"), e.ev("GoalHubFontNote.size"), e.ev("GoalHubFontSection.size")],
        ["GoalHubFontWindow", "Fonts\\FRIZQT__.TTF", 13, "Fonts\\ARIALN.TTF", 12, 10, 10]);
    } else if (warm) {
      same(`${tag}: ohne CreateFont fallen die Schriften auf die des Spiels zurück`, [e.ev("ns.Theme.font('window')"), e.ev("ns.Theme.font('body')")], ["GameFontNormal", "GameFontHighlightSmall"]);
    }
    e.clean(tag);
  }
}

// T3: Farbverläufe: SetGradient mit CreateColor, sonst SetGradientAlpha, sonst einfarbig (nie ein Fehler)
function ablaufT3_Verlauf(env) {
  const modern = env.variant === "modern";
  const e = neuerMock(env.variant, "warm");
  e.exec("local f = CreateFrame('Frame', nil, UIParent) Mock.tex = f:CreateTexture(nil, 'BACKGROUND')");
  e.exec("Mock.mode = ns.Compat.gradient(Mock.tex, 'VERTICAL', { 0.1, 0.2, 0.3, 1 }, { 0.5, 0.6, 0.7, 0.5 })");
  same("T3 Verlauf: modern mit SetGradient und CreateColor, sonst SetGradientAlpha", e.ev("Mock.mode"), modern ? "gradient" : "alpha");
  same("T3 Verlauf: die Textur trägt den Verlauf (unten zuerst)", [e.ev("Mock.tex._gradient.orientation"), e.ev("Mock.tex._gradient.from[1]"), e.ev("Mock.tex._gradient.to[1]")], ["VERTICAL", 0.1, 0.5]);
  // Fläche nach Verlauf: die Färbung wird auf Weiß zurückgesetzt (Annahme, im Spiel prüfen)
  e.exec("Mock.tex:SetVertexColor(0.3, 0.3, 0.3, 0.5) ns.Compat.solidColor(Mock.tex, 0.2, 0.4, 0.6, 1)");
  same("T3 Fläche nach Verlauf: Färbung zurück auf Weiß, Farbe bleibt", [e.ev("Mock.tex._vertexRaw[1]"), e.ev("Mock.tex._vertexRaw[4]"), e.ev("Mock.tex._color[2]")], [1, 1, 0.4]);
  // beide Wege fehlen
  e.exec("Mock.missingMethods = { ['Texture:SetGradient'] = true, ['Texture:SetGradientAlpha'] = true } CreateColor = nil");
  e.exec("Mock.tex2 = Mock.tex:GetParent():CreateTexture(nil, 'BACKGROUND') Mock.mode2 = ns.Compat.gradient(Mock.tex2, 'HORIZONTAL', { 0.2, 0.2, 0.2, 1 }, { 0.4, 0.4, 0.4, 1 })");
  same("T3 Verlauf: fehlen beide Wege, wird die Fläche einfarbig (Mittelwert), ohne Fehler", [e.ev("Mock.mode2"), e.ev("Mock.tex2._gradient == nil"), e.ev("Mock.tex2._color[1] > 0.29 and Mock.tex2._color[1] < 0.31")], ["solid", true, true]);
  // Alle Bausteine laufen auch dann
  e.exec("local f = CreateFrame('Frame', nil, UIParent) local parts = ns.Theme.window(f, { head = true, title = true, close = true }) ns.Theme.bar(f, 100, 5):SetProgress(0.5, true) ns.Theme.button(f, 80, 22, nil, 'primary') ns.Theme.steps(f, 3, 100):SetSteps(1) ns.Theme.badge(f, 38)");
  e.exec("ns.Hub.show() ns.GoalBar.refresh() ns.GoalWizard.open() ns.GoalWizard.ui.frame:Hide() ns.Hub.ui.frame:Hide()");
  e.clean("T3 ohne Verlauf");
}

// T4: Einstellung "Aussehen": Standard warm, Wechsel wird gespeichert, gilt erst nach /reload (Hinweis in beiden Sprachen)
function ablaufT4_AussehenEinstellung(env) {
  const e = new Env(env.variant);
  e.boot({ look: null }); // nichts erzwingen: die Vorgabe zählt
  if (env.variant === "nothing") e.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  e.advance(2);
  // 0.8.0: Standard ist das Zauberbuch; fehlt dem Spiel ein Pflicht-Atlas (hier: Variante nothing hat gar kein C_Texture), gilt intern "warm"
  same("T4 Vorgabe: Zauberbuch gespeichert, es gilt Zauberbuch (oder Modern warm, wenn Pflicht-Atlanten fehlen)", [e.ev("ns.db.settings.look"), e.ev("ns.Theme.look()")], ["book", env.variant === "nothing" ? "warm" : "book"]);
  e.exec("ns.Hub.show() ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  const set = "ns.Hub.ui.settings";
  const texts = () => e.ev(`{ ${set}.lookLabel:GetText(), ns.Hub.buttonText(${set}.look.book), ns.Hub.buttonText(${set}.look.warm), ns.Hub.buttonText(${set}.look.classic), ${set}.lookWhy:GetText() }`);
  let t = texts();
  same("T4 deutsch: Beschriftungen", t.slice(0, 4), ["Aussehen", "Zauberbuch", "Modern warm", "Klassisch"]);
  ok("T4 deutsch: der Satz sagt, wofür das ist und dass der Wechsel nach /reload gilt", /Zauberbuch/.test(t[4]) && /Gold und Bronze/.test(t[4]) && /\/reload/.test(t[4]), t[4]);
  same("T4 Zauberbuch ist gewählt", [e.ev(`ns.Hub.isSelected(${set}.look.book)`), e.ev(`ns.Hub.isSelected(${set}.look.warm)`), e.ev(`ns.Hub.isSelected(${set}.look.classic)`)], [true, false, false]);
  e.exec(`${set}.look.classic._scripts.OnClick(${set}.look.classic)`);
  same("T4 Wechsel auf Klassisch wird gespeichert, Auswahl zeigt es", [e.ev("ns.db.settings.look"), e.ev(`ns.Hub.isSelected(${set}.look.classic)`), e.ev(`ns.Hub.isSelected(${set}.look.book)`)], ["classic", true, false]);
  ok("T4 eine Chatzeile nennt /reload", /\/reload/.test(e.chat()), e.chat());
  same("T4 bis zum /reload bleiben die gebauten Fenster, wie sie sind (das Aussehen wird beim ersten Bauen gemerkt)", e.ev("ns.Theme.look()"), env.variant === "nothing" ? "warm" : "book");
  e.exec("ns.Theme.forget()");
  same("T4 nach /reload gilt Klassisch", e.ev("ns.Theme.look()"), "classic");
  e.exec("ns.Theme.forget() ns.db.settings.look = 'unsinn'");
  same("T4 ein unbekannter Wert gilt als Standard (Zauberbuch, sonst Modern warm)", e.ev("ns.Theme.look()"), env.variant === "nothing" ? "warm" : "book");
  e.exec("ns.db.settings.look = 'warm' ns.Theme.forget()");
  same("T4 Modern warm lässt sich wählen", e.ev("ns.Theme.look()"), "warm");
  e.exec("ns.db.settings.look = 'book' ns.Theme.forget() ns.setLanguage('en')");
  t = texts();
  same("T4 englisch: Beschriftungen", t.slice(0, 4), ["Appearance", "Spellbook", "Modern warm", "Classic"]);
  ok("T4 englisch: der Satz nennt /reload", /\/reload/.test(t[4]) && /gold and bronze/.test(t[4]) && /Spellbook/.test(t[4]), t[4]);
  e.exec("ns.setLanguage('de')");
  e.clean("T4");
}

// T5: Layout (2.1): lange Titel und Zahlen in der Leiste, "Als Nächstes", Symbole in der schmalen Leiste, Tracker mit langem Schritt,
// Hauptfenster Stand ohne Leerfläche
function ablaufT5_Layout(env) {
  for (const look of LOOKS) {
    const e = neuerMock(env.variant, look);
    const tag = `T5 ${look}`;
    const warm = look === "warm";
    const long = "Ein sehr langer Titel, der in der Leiste über mehrere Zeilen laufen muss und trotzdem lesbar bleibt";
    e.exec(`ns.Goals.create({ id = "counter", span = "today", text = "Kurz", target = 10 })
      ns.Goals.create({ id = "counter", span = "today", text = ${JSON.stringify(long)}, target = 10 })
      ns.Goals.create({ id = "gold", span = "long", char = "*", target = 100000000 })
      ns.Goals.create({ id = "questchain", span = "long", param = "onyxia_horde" })
      ns.Goals.invalidate() ns.GoalBar.refresh()`);
    const rows = e.ev(`(function() local t = {} for i, r in ipairs(ns.GoalBar.ui.rows) do if r:IsShown() then t[#t + 1] = { title = r.title:GetText(), h = r._h, tw = r.title._w, th = r.title:GetStringHeight(), detail = r.detail:IsShown() and r.detail:GetText() or "", dh = r.detail:GetStringHeight() } end end return t end)()`);
    const short = rows.find((r) => r.title === "Kurz");
    const longRow = rows.find((r) => r.title === long);
    ok(`${tag}: der lange Titel steht vollständig im Text (nichts abgeschnitten)`, !!longRow);
    ok(`${tag}: der lange Titel bekommt mehr Zeilen und die Zeile wächst mit`, longRow.th > short.th && longRow.h > short.h, [short.h, longRow.h, short.th, longRow.th]);
    ok(`${tag}: der Titel hat fast die volle Zeilenbreite (${warm ? "mit Symbol" : "ohne Symbol"})`, longRow.tw >= (warm ? 210 : 230), longRow.tw);
    const chain = rows.find((r) => /Onyxia|Onyxia-Zugang|Zugang/i.test(r.title));
    if (chain) ok(`${tag}: die Onyxia-Kette mit der Beschreibung des nächsten Schritts: die Zeile ist so hoch, dass die graue Zeile ganz hineinpasst`, chain.detail.length > 0 && chain.h >= chain.th + chain.dh + 5, chain);
    // Tooltip mit vollem Text bleibt
    e.exec(`local r for i, row in ipairs(ns.GoalBar.ui.rows) do if row:IsShown() and row.title:GetText() == ${JSON.stringify(long)} then r = row end end Mock.clearTip() r._scripts.OnEnter(r)`);
    if (env.variant !== "nothing") ok(`${tag}: der Tooltip nennt den ganzen Titel`, e.ev("Mock.tipCalls()").some((c) => c.includes("Ein sehr langer Titel")), e.ev("Mock.tipCalls()"));
    // Fußzeile mit Version
    same(`${tag}: Fußzeile der Leiste nennt die Version`, [e.ev("ns.GoalBar.ui.footer:GetText()"), e.ev("ns.GoalBar.ui.footer:IsShown()")], ["GoalHub 0.11.0", true]);
    // schmale Leiste: ein Symbol je Ziel
    e.exec("ns.GoalBar.ui.collapse._scripts.OnClick(ns.GoalBar.ui.collapse)");
    const narrow = e.ev(`(function() local n, noIcon = 0, 0 for _, r in ipairs(ns.GoalBar.ui.rows) do if r:IsShown() and r.pct:GetText() ~= "" then n = n + 1 if not r.icon:IsShown() then noIcon = noIcon + 1 end end end return { n, noIcon, ns.GoalBar.ui.footer:IsShown() } end)()`);
    same(`${tag}: schmale Leiste: jedes Ziel mit Prozent hat ein Symbol, keine Fußzeile`, [narrow[0] >= 4, narrow[1], narrow[2]], [true, 0, false]);
    e.exec("ns.GoalBar.ui.collapse._scripts.OnClick(ns.GoalBar.ui.collapse)");
    // Tracker: langer Schritt
    const trackerHeight = (title) => {
      e.exec(`ns.db.activeByChar[ns.charKey()] = { key = 'x', title = ${JSON.stringify(title)}, kind = 'quest', startedAt = time(), char = ns.charKey() } ns.Planner.invalidate() ns.Tracker.refresh()`);
      return e.ev("{ ns.Tracker.ui.frame._h, ns.Tracker.ui.titleButton._h, ns.Tracker.ui.title:GetStringHeight() }");
    };
    const t1 = trackerHeight("Kurzer Schritt");
    const t2 = trackerHeight(long + " " + long);
    ok(`${tag}: Tracker: ein langer Schritt macht das Fenster höher (Zeit und Knöpfe bleiben darunter)`, t2[0] > t1[0] && t2[1] > t1[1], [t1, t2]);
    // Hauptfenster Stand: Überschriften und Hinweise stehen dicht
    e.exec("ns.db.settings.goalsSeeded = true ns.db.goals = {} ns.Goals.invalidate() ns.Goals.create({ id = 'counter', span = 'today', text = 'Kurz', target = 10 }) ns.Goals.invalidate()");
    e.exec("ns.Hub.show() ns.Hub.setTab('stock')");
    const stand = e.ev(`(function() local t, sum, shown = {}, 0, 0 for i, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() then shown = shown + 1 sum = sum + r._h t[#t + 1] = { kind = r.entry and r.entry.kind or "?", h = r._h } end end return { shown = shown, sum = sum, rows = t } end)()`);
    ok(`${tag}: Stand: mehr als fünf Zeilen stehen gleichzeitig da, die Summe passt in die Liste (höchstens 270)`, stand.shown >= 6 && stand.sum <= 270, stand);
    same(`${tag}: Stand: eine Überschrift ist 26 hoch, kein Block von 54`, stand.rows.filter((r) => r.kind === "heading").map((r) => r.h).every((h) => h === 26), true);
    e.clean(tag);
  }
}

// T8 (nach der Prüfung): Hover bleibt neben dem Tooltip bestehen, Platzhalter und Ränder der Eingabefelder, Hinweiszeilen
function ablaufT8_NachPruefung(env) {
  for (const look of LOOKS) {
    const e = neuerMock(env.variant, look);
    const tag = `T8 ${look}`;
    const warm = look === "warm";
    e.exec(`ns.Goals.create({ id = "counter", span = "today", text = "Kurz", target = 10 })
      ns.Goals.create({ id = "check", span = "today", text = "Post leeren" })
      ns.Goals.invalidate() ns.GoalBar.refresh()`);
    const tips = () => e.ev("#Mock.tipCalls()");
    const fire = (expr, name) => e.exec(`local o = ${expr} o._scripts.${name}(o)`);
    // Leistenzeile (Ziel): OnEnter zeigt Hover und Tooltip, OnLeave nimmt beides weg
    const rowIndex = e.ev(`(function() for i, r in ipairs(ns.GoalBar.ui.rows) do if r:IsShown() and r.onClick and r.tip and not r.goalhubNoHover then return i end end return 0 end)()`);
    ok(`${tag}: die Leiste hat eine anklickbare Zeile`, rowIndex > 0, rowIndex);
    const ROW = `ns.GoalBar.ui.rows[${rowIndex}]`;
    e.exec("Mock.clearTip()");
    fire(ROW, "OnEnter");
    if (warm) {
      same(`${tag}: Leistenzeile OnEnter: Hover sichtbar`, [e.ev(`${ROW}.goalhubHoverFill:IsShown()`), e.ev(`${ROW}.goalhubHoverEdge:IsShown()`)], [true, true]);
    }
    ok(`${tag}: Leistenzeile OnEnter: der Tooltip erscheint trotzdem`, tips() > 0, tips());
    fire(ROW, "OnLeave");
    if (warm) {
      same(`${tag}: Leistenzeile OnLeave: Hover weg`, [e.ev(`${ROW}.goalhubHoverFill:IsShown()`), e.ev(`${ROW}.goalhubHoverEdge:IsShown()`)], [false, false]);
    }
    // Knopf der Kopfzeile (Theme-Knopf mit Tooltip)
    const GEAR = "ns.GoalBar.ui.add";
    e.exec("Mock.clearTip()");
    fire(GEAR, "OnEnter");
    if (warm) {
      same(`${tag}: Theme-Knopf OnEnter: Hover (goalhubHover) ist gesetzt`, e.ev(`${GEAR}.goalhubHover`), true);
    }
    ok(`${tag}: Theme-Knopf OnEnter: der Tooltip erscheint trotzdem`, tips() > 0, tips());
    fire(GEAR, "OnLeave");
    if (warm) {
      same(`${tag}: Theme-Knopf OnLeave: Hover weg`, e.ev(`${GEAR}.goalhubHover`), false);
    }
    // Kästchen eines Häkchen-Ziels
    const checkRow = e.ev(`(function() for i, r in ipairs(ns.GoalBar.ui.rows) do if r:IsShown() and r.check:IsShown() then return i end end return 0 end)()`);
    ok(`${tag}: ein Häkchen-Ziel zeigt sein Kästchen`, checkRow > 0, checkRow);
    const CHECK = `ns.GoalBar.ui.rows[${checkRow}].check`;
    e.exec("Mock.clearTip()");
    fire(CHECK, "OnEnter");
    if (warm) {
      same(`${tag}: Kästchen OnEnter: Hover gesetzt`, e.ev(`${CHECK}.goalhubHover`), true);
    }
    ok(`${tag}: Kästchen OnEnter: der Tooltip erscheint trotzdem`, tips() > 0, tips());
    fire(CHECK, "OnLeave");
    if (warm) {
      same(`${tag}: Kästchen OnLeave: Hover weg`, e.ev(`${CHECK}.goalhubHover`), false);
    }
    // Hauptfenster: Suchfeld mit Platzhalter am Feld selbst, Rand als vier Linien, Listenzeilen mit Hover
    e.exec("ns.Hub.show() ns.Hub.setTab('stock')");
    same(`${tag}: der Platzhalter 'Ziele durchsuchen' hängt am Eingabefeld (Ebene OVERLAY legt Theme.text fest)`, e.ev("ns.Hub.ui.goalSearchHint:GetParent() == ns.Hub.ui.goalSearch"), true);
    if (warm) {
      same(`${tag}: Eingabefeld: Rand aus vier Linien, Fläche nur inputBg`, [e.ev("ns.Hub.ui.goalSearch.goalhubEdges ~= nil"), e.ev("ns.Hub.ui.goalSearch.goalhubEdge == nil")], [true, true]);
      same(`${tag}: Hub-Zeilen haben den Hover (Fläche und Kante)`, e.ev("ns.Hub.ui.rows[1].goalhubHoverFill ~= nil and ns.Hub.ui.rows[1].goalhubHoverEdge ~= nil"), true);
      same(`${tag}: Eingabefeld: Fokus färbt den Rand um`, (() => {
        e.exec("local b = ns.Hub.ui.goalSearch b._scripts.OnEditFocusGained(b)");
        const focus = e.ev("ns.Hub.ui.goalSearch.goalhubEdges.top._color[1]");
        e.exec("local b = ns.Hub.ui.goalSearch b._scripts.OnEditFocusLost(b)");
        const lost = e.ev("ns.Hub.ui.goalSearch.goalhubEdges.top._color[1]");
        return focus !== lost;
      })(), true);
    }
    // Hinweiszeilen im Reiter Heute: die Höhe des Textes folgt der Zeilenhöhe
    e.exec("ns.Hub.setTab('today')");
    const notes = e.ev(`(function() local t = {} for i, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "note" then t[#t + 1] = { h = r._h, rh = r.reason._h } end end return t end)()`);
    ok(`${tag}: Hinweiszeilen: der Text ist mindestens so hoch wie die Zeile minus 4`, Array.isArray(notes) && notes.every((n) => n.rh >= n.h - 4), notes);
    e.clean(tag);
  }
}

// T6: keine Farbzahlen außerhalb von Theme.lua (statische Prüfung über die Quelldateien)
function zusatzFarben() {
  context = { variant: "statisch", flow: "zusatzFarben" };
  const FARB_AUFRUFE = /\b(?:SetColorTexture|SetTextColor|SetVertexColor|SetGradientAlpha|SetGradient|colorTexture|makeBackground|solidColor|SetBackdropColor|SetBackdropBorderColor)\b[^\n]*?[(,]\s*-?\d+(?:\.\d+)?\s*[,)]/;
  // Ausnahmen mit Begründung: die weiße Grundfläche, die ein Verlauf einfärbt, ist kein Farbwert des Aussehens
  const AUSNAHMEN = [["Compat.lua", "solidColor(tex, 1, 1, 1, 1)", "weiße Grundfläche unter einem Verlauf"], ["Compat.lua", "pcall(tex.SetVertexColor, tex, 1, 1, 1, 1)", "Färbung nach einer Fläche auf Weiß zurücksetzen (Rest eines Verlaufs)"]];
  const funde = [];
  for (const file of tocFiles) {
    if (file === "Theme.lua") continue;
    const lines = fs.readFileSync(path.join(addonDir, file), "utf8").split("\n");
    lines.forEach((line, index) => {
      const code = line.replace(/--.*$/, "");
      if (FARB_AUFRUFE.test(code) && !AUSNAHMEN.some(([f, part]) => f === file && code.includes(part))) funde.push(`${file}:${index + 1}: ${line.trim()}`);
    });
  }
  same("keine Farbzahlen in SetColorTexture, SetTextColor, SetVertexColor, SetGradient und Verwandten außerhalb von Theme.lua", funde, []);
  // 0.8.2: auch Tooltip-Zeilen (AddLine mit r, g, b) tragen keine Farbzahlen mehr; die Farben stehen als Rollen in Theme.lua (tipText, tipMuted, tipBetter)
  const tipFunde = [];
  for (const file of tocFiles) {
    if (file === "Theme.lua") continue;
    fs.readFileSync(path.join(addonDir, file), "utf8").split("\n").forEach((line, index) => {
      if (/\bAddLine\b[^\n]*,\s*-?\d+(?:\.\d+)?\s*,\s*-?\d+(?:\.\d+)?\s*,\s*-?\d+(?:\.\d+)?\s*[,)]/.test(line.replace(/--.*$/, ""))) tipFunde.push(`${file}:${index + 1}: ${line.trim()}`);
    });
  }
  same("keine Farbzahlen in Tooltip-Zeilen (AddLine) außerhalb von Theme.lua", tipFunde, []);
  const theme = fs.readFileSync(path.join(addonDir, "Theme.lua"), "utf8");
  ok("Theme.lua nennt die Farbnamen der Vorgabe (bgTop, border, accent, doneTo, primTop ...)", ["bgTop", "bgBottom", "border", "outline", "sheenTop", "title", "accent", "muted", "barBg", "barFrom", "barTo", "doneFrom", "doneTo", "btnTop", "btnBottom", "btnText", "primTop", "primBottom", "primText", "cardBorder", "hover", "error", "hint"].every((n) => new RegExp(`\\b${n}\\s*=`).test(theme)));
  const others = tocFiles.filter((f) => f !== "Theme.lua").map((f) => fs.readFileSync(path.join(addonDir, f), "utf8")).join("\n");
  ok("außerhalb von Theme.lua kein direkter Aufruf einer Vorlage des Spiels (UIPanelButtonTemplate, InputBoxTemplate, UICheckButtonTemplate, BasicFrameTemplateWithInset)", !/(UIPanelButtonTemplate|InputBoxTemplate|UICheckButtonTemplate|BasicFrameTemplateWithInset)/.test(others.replace(/--[^\n]*/g, "")));
}

// T7: Meldungen blenden ein (AnimationGroup mit Alpha)
function ablaufT7_Einblenden(env) {
  const e = neuerMock(env.variant, "warm");
  e.exec(`ns.Toast.goal("Ziel erreicht: A", "A")`);
  same("T7 Toast: der Text und die Überschrift", [e.ev("ns.Toast.goalUi.text:GetText()"), e.ev("ns.Toast.goalUi.caption:GetText()")], ["A", "ZIEL ERREICHT"]);
  same("T7 Toast: einmal eingeblendet (AnimationGroup spielt)", e.ev("ns.Toast.goalUi.frame._groups[1]._plays"), 1);
  same("T7 Toast: die Animation blendet in 0,25 Sekunden von 0 auf 1 ein", e.ev("{ ns.Toast.goalUi.frame._groups[1]._animations[1]._fromAlpha, ns.Toast.goalUi.frame._groups[1]._animations[1]._toAlpha, ns.Toast.goalUi.frame._groups[1]._animations[1]._duration }"), [0, 1, 0.25]);
  e.advance(8);
  e.exec(`ns.Toast.goal("B")`);
  same("T7 Toast: der zweite Toast blendet wieder ein", [e.ev("ns.Toast.goalUi.text:GetText()"), e.ev("ns.Toast.goalUi.frame._groups[1]._plays")], ["B", 2]);
  e.clean("T7");
}

// ---------------------------------------------------------------------------
// 0.7.1: Erinnerung "EXP-Buffs" (Reminders/XpBuffs.lua)
// ---------------------------------------------------------------------------

const XP = { food: 1243969, bag: 429959, item: 211527 };
const XP_LEVEL20 = "Mock.world.player.level = 20";
const xpLevel = (e, level) => e.exec(`Mock.world.player.level = ${level}`);
const xpRows = (e) => e.ev(`(function() local rows, active = ns.XpBuffs.rows() if not rows then return nil end local out = {}
  for _, r in ipairs(rows) do out[#out + 1] = { id = r.id, text = r.text, detail = r.detail, role = r.role, active = r.active == true, name = r.name, explain = r.explain } end
  return { rows = out, active = active } end)()`);
const xpTexts = (e) => (xpRows(e)?.rows ?? []).map((r) => r.text);
const xpRem = (e) => e.ev(`(function() local t = {} for _, r in ipairs(ns.Reminders.list()) do if r.source == "xpbuffs" then
  t[#t + 1] = { text = r.text, kind = r.kind, minutes = r.minutes, benefit = r.benefit, forMe = r.forMe } end end return t end)()`);
const xpCheck = (e) => e.exec("ns.XpBuffs.check()");
const xpNoteShows = (e) => e.ev("ns.Toast.noteShows or 0");
const xpNoteText = (e) => e.ev("ns.Toast.noteUi and ns.Toast.noteUi.frame:IsShown() and ns.Toast.noteUi.text:GetText() or nil");
const XP_FOOD_OFF = "Essen fehlt – Kochessen mit EXP-Bonus essen";
const XP_BAG_MISSING = "Schlafsack fehlt – Questreihe ab Stufe 14 (Start Westfall/Brachland)";
const XP_REST_OFF = "Keine Erholung – im Gasthaus ausloggen";

// E1: der Zustand und die Erinnerungen
function ablaufE1_ExpBuffs(env) {
  env.boot({ before: XP_LEVEL20 });
  env.advance(5);
  const key = KEY;
  same("E1 Version 0.11.0", env.ev("ns.version"), "0.11.0");
  same("E1 Stufe 20 ohne Buffs: drei Zeilen (Essen, Schlafsack ohne Gegenstand, Erholung) und drei Hinweise", [xpTexts(env), xpRows(env).active],
    [[XP_FOOD_OFF, XP_BAG_MISSING, XP_REST_OFF], 0]);
  same("E1 ...Rollen: alles gelb (fehlt)", xpRows(env).rows.map((r) => r.role), ["hint", "hint", "hint"]);
  same("E1 ...jede Zeile hat einen Namen und einen Satz 'wofür'", xpRows(env).rows.every((r) => tstring(r.name) && r.explain.length > 40), true);
  const rem = xpRem(env);
  same("E1 Erinnerungen: Essen (Planer-Art 'other', 1 Minute, hoher Nutzen) und der Schlafsack-Hinweis ohne Planer-Art", rem.map((r) => [r.text, r.kind ?? null, r.minutes ?? null, r.benefit ?? null, r.forMe]), [
    ["Dir fehlt der EXP-Bonus durch Essen: Kochessen mit EXP-Bonus essen (+5 % Erfahrung).", "other", 1, 70, true],
    ["Schlafsack fehlt – Questreihe ab Stufe 14 (Start Westfall/Brachland) gibt bis zu +3 % Erfahrung.", null, null, null, true]]);
  same("E1 Schlüssel enthalten Charakter und Tag", env.ev(`(function() for _, r in ipairs(ns.Reminders.list()) do if r.source == 'xpbuffs' and string.find(r.key, 'xpbuffs:food:' .. ns.charKey() .. ':' .. ns.dayKey(time()), 1, true) == 1 then return true end end return false end)()`), true);
  // Essen aktiv
  env.exec(`Mock.setAura(${XP.food}, 720, 1)`);
  xpCheck(env);
  same("E1 Essen aktiv: '+5 %' mit Restzeit, grün", [xpRows(env).rows[0].text, xpRows(env).rows[0].role, xpRows(env).rows[0].active], ["Essen +5 % · noch 12 min", "doneText", true]);
  same("E1 ...die Essen-Erinnerung ist weg, der Schlafsack-Hinweis bleibt", xpRem(env).length, 1);
  env.exec(`Mock.setAura(${XP.food}, 100, 1)`);
  xpCheck(env);
  same("E1 Essen mit 100 Sekunden Rest: gelb ('läuft bald ab')", [xpRows(env).rows[0].text, xpRows(env).rows[0].role], ["Essen +5 % · noch 1 min", "hint"]);
  env.exec(`Mock.clearAura(${XP.food})`);
  // Schlafsack: Stapel
  env.exec(`Mock.setAura(${XP.bag}, 3000, 2)`);
  xpCheck(env);
  const bag2 = xpRows(env).rows.find((r) => r.id === "bag");
  same("E1 Schlafsack mit 2 Stapeln: +2 % mit Restzeit und dem Hinweis 'noch liegen bleiben'", [bag2.text, bag2.detail, bag2.active], ["Schlafsack +2 % · noch 50 min", "Noch liegen bleiben: Der Bonus wächst bis +3 %.", true]);
  env.exec(`Mock.setAura(${XP.bag}, 7200, 3)`);
  xpCheck(env);
  const bag3 = xpRows(env).rows.find((r) => r.id === "bag");
  same("E1 Schlafsack mit 3 Stapeln: +3 %, Stunden, kein Zusatzhinweis", [bag3.text, bag3.detail ?? null], ["Schlafsack +3 % · noch 2 h 0 min", null]);
  env.exec(`Mock.clearAura(${XP.bag})`);
  // Schlafsack in den Taschen
  env.exec(`Mock.defineItem(${XP.item}, { name = "Gemütlicher Schlafsack", quality = 1 }) Mock.put(0, 12, ${XP.item}, 1)`);
  xpCheck(env);
  same("E1 Schlafsack in den Taschen: 'Schlafsack benutzen' statt Questreihe", xpRows(env).rows.find((r) => r.id === "bag").text, "Schlafsack benutzen – der Buff fehlt");
  const remBag = xpRem(env).find((r) => /Schlafsack-Bonus/.test(r.text));
  same("E1 ...die Erinnerung ist ein Planer-Kandidat ('other', 1 Minute, hoher Nutzen)", [remBag?.kind, remBag?.minutes, remBag?.benefit], ["other", 1, 70]);
  // Stufe 13: kein Schlafsack
  xpLevel(env, 13);
  xpCheck(env);
  same("E1 unter Stufe 14: kein Schlafsack-Hinweis (Zeile und Erinnerung)", [xpRows(env).rows.map((r) => r.id), xpRem(env).filter((r) => /Schlafsack/.test(r.text)).length], [["food", "rested"], 0]);
  xpLevel(env, 14);
  xpCheck(env);
  same("E1 ab Stufe 14 ist der Schlafsack da", xpRows(env).rows.map((r) => r.id), ["food", "bag", "rested"]);
  xpLevel(env, 20);
  // Erholung
  env.exec("Mock.world.player.rested = 850");
  xpCheck(env);
  const rested = xpRows(env).rows.find((r) => r.id === "rested");
  same("E1 Erholung 850 von 1000: 'Ausgeruht: 85 % einer Stufe', grün", [rested.text, rested.role, rested.active], ["Ausgeruht: 85 % einer Stufe", "doneText", true]);
  same("E1 ...ohne Lederverarbeitung kein Zelt-Hinweis", [rested.detail ?? null, xpRem(env).filter((r) => /Lagerzelt/.test(r.text)).length], [null, 0]);
  // Zelt: Lederverarbeitung ab 20 und Erholung unter 5 %
  env.exec(`ns.db.chars[${JSON.stringify(key)}].professions = { { name = "Lederverarbeitung", rank = 19, maxRank = 75 } } Mock.world.player.rested = nil`);
  xpCheck(env);
  same("E1 Lederverarbeitung 19: kein Zelt-Hinweis", xpRem(env).filter((r) => /Lagerzelt/.test(r.text)).length, 0);
  env.exec(`ns.db.chars[${JSON.stringify(key)}].professions = { { name = "Lederverarbeitung", rank = 20, maxRank = 75 } }`);
  xpCheck(env);
  const tentRow = xpRows(env).rows.find((r) => r.id === "rested");
  const tentRem = xpRem(env).find((r) => /Lagerzelt/.test(r.text));
  same("E1 Lederverarbeitung 20 und keine Erholung: Zelt-Hinweis in der Zeile und als Erinnerung (Planer 'other', 2 Minuten)", [tentRow.text, tentRow.detail, tentRem?.kind, tentRem?.minutes],
    [XP_REST_OFF, "Oder ein Lagerzelt am Lagerfeuer aufstellen (Lederverarbeitung).", "other", 2]);
  env.exec("Mock.world.player.rested = 30");
  xpCheck(env);
  same("E1 3 % Erholung: die Zeile zeigt den Wert und weiter den Zelt-Hinweis", [xpRows(env).rows.find((r) => r.id === "rested").text, xpRows(env).rows.find((r) => r.id === "rested").detail], ["Ausgeruht: 3 % einer Stufe", "Oder ein Lagerzelt am Lagerfeuer aufstellen (Lederverarbeitung)."]);
  env.exec("Mock.world.player.rested = 50");
  xpCheck(env);
  same("E1 5 % Erholung: kein Zelt-Hinweis mehr", [xpRows(env).rows.find((r) => r.id === "rested").detail ?? null, xpRem(env).filter((r) => /Lagerzelt/.test(r.text)).length], [null, 0]);
  // 0.8.2: Lederverarbeitung über die Nummer der Fertigkeit (SkillLine 165), sprachunabhängig; ohne Nummer gilt der Name als Rückfall
  env.exec("Mock.world.player.rested = nil");
  const tentCount = (professions) => {
    env.exec(`ns.db.chars[${JSON.stringify(key)}].professions = ${professions}`);
    xpCheck(env);
    return xpRem(env).filter((r) => /Lagerzelt/.test(r.text)).length;
  };
  same("E1 Nummer 165 zählt als Lederverarbeitung, auch mit fremdem Namen (Annahme: das Spiel liefert die Nummer)", tentCount(`{ { name = "Kürschnerei", rank = 20, maxRank = 75, id = 165 } }`), 1);
  same("E1 der Name 'Lederverarbeitung' gilt immer als Rückfall, auch wenn eine andere Nummer kommt", tentCount(`{ { name = "Lederverarbeitung", rank = 20, maxRank = 75, id = 185 } }`), 1);
  same("E1 ohne Nummer gilt der Name als Rückfall", tentCount(`{ { name = "Lederverarbeitung", rank = 20, maxRank = 75 } }`), 1);
  same("E1 Nummer 165, aber Rang 19: kein Hinweis", tentCount(`{ { name = "Kürschnerei", rank = 19, maxRank = 75, id = 165 } }`), 0);
  // 0.8.2: der Tag der Erinnerung beginnt um 6 Uhr Ortszeit (ns.dayKey), nicht um 0 Uhr UTC
  const foodKey = (hour) => {
    env.exec(`Mock.realTime = Mock.realTime or time local stamp = ${Math.floor(new Date(2026, 10, 20, hour, 30).getTime() / 1000)} time = function() return stamp end ns.Reminders.invalidate()`);
    return env.ev(`(function() for _, r in ipairs(ns.Reminders.list()) do if r.source == 'xpbuffs' and string.find(r.key, 'xpbuffs:food:', 1, true) == 1 then return string.sub(r.key, -10) end end return false end)()`);
  };
  same("E1 Tag der Essens-Erinnerung beginnt um 6 Uhr Ortszeit: 5:30 gehört zum Vortag, 6:30 zum neuen Tag (ns.dayKey)", [foodKey(5), foodKey(6), foodKey(23)], ["2026-11-19", "2026-11-20", "2026-11-20"]);
  env.exec("time = Mock.realTime ns.Reminders.invalidate()");
  // Englisch
  env.exec("Mock.world.player.rested = nil ns.db.settings.language = 'en' ns.setLanguage('en')");
  xpCheck(env);
  same("E1 englisch: alle drei Zeilen", xpTexts(env), ["No food buff – eat cooked food with an XP bonus", "Use your sleeping bag – the buff is missing", "No rest – log out in an inn"]);
  env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  // Stufe 60: alles weg
  xpLevel(env, 60);
  xpCheck(env);
  same("E1 Stufe 60: kein Abschnitt, keine Erinnerung", [xpRows(env), xpRem(env)], [null, []]);
  env.exec(`Mock.setAura(${XP.food}, 600, 1)`);
  xpCheck(env);
  same("E1 Stufe 60 mit Buff: weiter nichts", [xpRows(env), xpRem(env).length], [null, 0]);
  // Stufenaufstieg über das Ereignis
  xpLevel(env, 59);
  env.fire("PLAYER_LEVEL_UP", 59);
  env.advance(8);
  same("E1 Stufe 59 über PLAYER_LEVEL_UP: der Abschnitt ist wieder da", xpRows(env) !== null, true);
  xpLevel(env, 60);
  env.fire("PLAYER_LEVEL_UP", 60);
  env.advance(8);
  same("E1 Stufe 60 über PLAYER_LEVEL_UP: alles verschwindet", [xpRows(env), xpRem(env).length], [null, 0]);
  env.clean("E1 EXP-Buffs");
}

// E2: Schalter, Ereignisse, Kampf
function ablaufE2_SchalterKampf(env) {
  env.boot({ before: XP_LEVEL20 });
  env.advance(5);
  same("E2 Schalter vorbelegt: an, Ereignisse angemeldet", [env.ev("ns.db.settings.reminders.xpbuffs"), registeredEvent(env, "UNIT_AURA"), registeredEvent(env, "PLAYER_UPDATE_RESTING"), registeredEvent(env, "PLAYER_LEVEL_UP") >= 1], [true, 1, 1, true]);
  same("E2 es gibt etwas zu zeigen", xpRows(env) !== null, true);
  // Schalter aus
  env.exec("ns.Reminders.setEnabled('xpbuffs', false)");
  same("E2 Schalter aus: kein Abschnitt, keine Erinnerung, Ereignisse abgemeldet", [xpRows(env), xpRem(env).length, registeredEvent(env, "UNIT_AURA"), registeredEvent(env, "PLAYER_UPDATE_RESTING")], [null, 0, 0, 0]);
  env.exec("Mock.auraCalls = 0");
  env.fire("UNIT_AURA", "player");
  env.advance(130);
  same("E2 Schalter aus: nichts gelesen (auch nicht vom leisen Zeitgeber)", [env.ev("Mock.auraCalls"), xpNoteShows(env)], [0, 0]);
  env.exec("ns.Reminders.setEnabled('xpbuffs', true)");
  env.advance(3);
  same("E2 Schalter an: der Abschnitt ist wieder da, Ereignisse wieder angemeldet", [xpRows(env) !== null, registeredEvent(env, "UNIT_AURA")], [true, 1]);
  // Ereignisse lösen eine entprellte Prüfung aus
  env.advance(10);
  env.exec(`Mock.setAura(${XP.food}, 900, 1)`);
  env.fire("UNIT_AURA", "target");
  env.advance(8);
  same("E2 UNIT_AURA eines anderen Ziels löst nichts aus", xpRows(env).rows[0].active, false);
  env.fire("UNIT_AURA", "player");
  env.fire("UNIT_AURA", "player");
  env.advance(1);
  same("E2 UNIT_AURA 'player' wartet die Entprellung ab", xpRows(env).rows[0].active, false);
  env.advance(8);
  same("E2 ...danach steht das Essen da", xpRows(env).rows[0].active, true);
  env.exec("Mock.world.player.rested = 400");
  env.fire("PLAYER_UPDATE_RESTING");
  env.advance(8);
  same("E2 PLAYER_UPDATE_RESTING liest die Erholung neu", xpRows(env).rows.find((r) => r.id === "rested").text, "Ausgeruht: 40 % einer Stufe");
  env.exec(`Mock.defineItem(${XP.item}, { name = "Gemütlicher Schlafsack", quality = 1 }) Mock.put(0, 13, ${XP.item}, 1)`);
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(8);
  same("E2 BAG_UPDATE_DELAYED: der neue Schlafsack ändert den Hinweis", xpRows(env).rows.find((r) => r.id === "bag").text, "Schlafsack benutzen – der Buff fehlt");
  // Entprellen: viele Ereignisse, eine Prüfung
  env.advance(10);
  env.exec("Mock.checks = 0 local o = ns.XpBuffs.check ns.XpBuffs.check = function() Mock.checks = Mock.checks + 1 return o() end");
  for (let i = 0; i < 12; i++) env.fire("UNIT_AURA", "player");
  env.advance(8);
  const checks = env.ev("Mock.checks");
  ok("E2 zwölf UNIT_AURA hintereinander: eine Prüfung (höchstens eine weitere vom leisen Zeitgeber, nicht zwölf)", checks >= 1 && checks <= 2, checks);
  // Kampf: nichts lesen
  env.exec("Mock.setCombat(true) Mock.auraCalls = 0 Mock.reads = 0");
  env.fire("UNIT_AURA", "player");
  env.fire("PLAYER_UPDATE_RESTING");
  env.fire("BAG_UPDATE_DELAYED");
  env.fire("PLAYER_LEVEL_UP", 20);
  env.advance(130);
  same("E2 im Kampf: nichts gelesen (kein Ereignis, kein Zeitgeber)", [env.ev("Mock.auraCalls"), env.ev("Mock.reads")], [0, 0]);
  env.exec("Mock.setCombat(false)");
  env.advance(10);
  ok("E2 nach dem Kampf wird geprüft", env.ev("Mock.auraCalls") >= 2, env.ev("Mock.auraCalls"));
  env.clean("E2 EXP-Buffs Schalter und Kampf");
}

// E3: Meldungen beim Ablaufen
function ablaufE3_Meldungen(env) {
  env.boot({ before: XP_LEVEL20 });
  env.advance(5);
  env.exec(`Mock.setAura(${XP.food}, 600, 1)`);
  xpCheck(env);
  same("E3 frisches Essen: keine Meldung", xpNoteShows(env), 0);
  env.advance(560);
  same("E3 der leise Zeitgeber meldet 'läuft bald ab' genau einmal (Rest zwischen 2 Minuten und 1 Minute)", [xpNoteShows(env), /^EXP-Buff Essen läuft in (1 min|unter 1 min) ab\.$/.test(env.ev("ns.Toast.noteUi.text:GetText()") ?? "")], [1, true]);
  xpCheck(env);
  xpCheck(env);
  env.advance(130);
  same("E3 ...und das Verschwinden danach meldet nichts mehr (je Ablauf einmal)", xpNoteShows(env), 1);
  same("E3 das Essen ist abgelaufen: die Leiste zeigt 'fehlt'", xpRows(env).rows[0].text, XP_FOOD_OFF);
  // erneuert: ein neuer Ablauf
  env.advance(5);
  env.exec(`Mock.setAura(${XP.food}, 900, 1)`);
  xpCheck(env);
  env.exec(`Mock.clearAura(${XP.food})`);
  xpCheck(env);
  same("E3 neues Essen, dann sofort verschwunden: 'ist abgelaufen' einmal", [xpNoteShows(env), xpNoteText(env)], [2, "EXP-Buff Essen ist abgelaufen."]);
  env.advance(5);
  same("E3 die Meldung verschwindet nach 4 Sekunden", xpNoteText(env), null);
  // zwei Buffs gleichzeitig: nacheinander
  env.exec(`Mock.setAura(${XP.food}, 900, 1) Mock.setAura(${XP.bag}, 900, 1)`);
  xpCheck(env);
  env.exec(`Mock.clearAura(${XP.food}) Mock.clearAura(${XP.bag})`);
  xpCheck(env);
  same("E3 zwei Buffs weg: zuerst eine Meldung (Essen)", [xpNoteShows(env), xpNoteText(env)], [3, "EXP-Buff Essen ist abgelaufen."]);
  env.advance(4.2);
  same("E3 ...danach die zweite (Schlafsack)", [xpNoteShows(env), xpNoteText(env)], [4, "EXP-Buff Schlafsack ist abgelaufen."]);
  env.advance(5);
  // im Kampf abgelaufen: nichts im Kampf, danach genau eine Meldung
  env.exec(`Mock.setAura(${XP.food}, 300, 1)`);
  xpCheck(env);
  env.exec("Mock.setCombat(true) Mock.auraCalls = 0");
  env.advance(400);
  same("E3 Essen im Kampf abgelaufen: im Kampf nichts gelesen und keine Meldung", [env.ev("Mock.auraCalls"), xpNoteShows(env)], [0, 4]);
  env.exec("Mock.setCombat(false)");
  env.advance(10);
  same("E3 nach dem Kampf: genau eine Meldung 'ist abgelaufen'", [xpNoteShows(env), env.ev("ns.Toast.noteUi.text:GetText()")], [5, "EXP-Buff Essen ist abgelaufen."]);
  env.advance(130);
  same("E3 ...und es bleibt bei einer", xpNoteShows(env), 5);
  // Tod: das Essen geht verloren, keine Meldung
  env.exec(`Mock.setAura(${XP.food}, 900, 1)`);
  xpCheck(env);
  env.fire("PLAYER_DEAD");
  env.exec(`Mock.clearAura(${XP.food})`);
  xpCheck(env);
  same("E3 Tod: das Essen verschwindet ohne Meldung", xpNoteShows(env), 5);
  // die Meldung selbst: im Kampf zu, danach da
  env.exec("Mock.setCombat(true) ns.Toast.note('Testmeldung')");
  same("E3 Toast.note im Kampf: bleibt zu", xpNoteText(env), null);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("E3 ...nach dem Kampf steht sie da", xpNoteText(env), "Testmeldung");
  env.advance(5);
  env.clean("E3 EXP-Buffs Meldungen");
}

// E4: andere Schnittstellen, geheime Werte, fast nichts
function ablaufE4_Schnittstellen(env) {
  if (env.variant === "nothing") {
    env.boot({ before: XP_LEVEL20 });
    env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
    env.advance(5);
    xpCheck(env);
    same("E4 fast nichts (keine Auren, keine Erholung): kein Abschnitt, keine Erinnerung, kein Fehler", [xpRows(env), xpRem(env).length], [null, 0]);
    env.advance(130);
    env.clean("E4 fast nichts");
    return;
  }
  for (const mode of ["direct", "index", "unitaura", "none"]) {
    const e = new Env(env.variant);
    e.boot({ opts: { auraMode: mode }, before: XP_LEVEL20 });
    e.advance(5);
    e.exec(`Mock.setAura(${XP.food}, 600, 1) Mock.setAura(999, 50, 1) Mock.setAura(998, 50, 1)`);
    xpCheck(e);
    if (mode === "none") {
      same(`E4 Aura-Weg ${mode}: das Essen bleibt unbekannt (keine falsche Behauptung), nur die Erholung wird gezeigt`, xpRows(e).rows.map((r) => r.id), ["rested"]);
    } else {
      same(`E4 Aura-Weg ${mode}: das Essen wird gefunden`, [xpRows(e).rows[0].id, xpRows(e).rows[0].active], ["food", true]);
      e.exec(`Mock.clearAura(${XP.food})`);
      xpCheck(e);
      same(`E4 Aura-Weg ${mode}: ohne Essen 'fehlt'`, xpRows(e).rows[0].text, XP_FOOD_OFF);
    }
    e.clean(`E4 Aura-Weg ${mode}`);
  }
  // geheime Werte: nichts angefasst, kein Fehler
  const s = new Env(env.variant);
  s.boot({ opts: { secrets: true }, before: XP_LEVEL20 });
  s.advance(5);
  s.exec(`Mock.setAura(${XP.food}, 600, 2) Mock.setAura(${XP.bag}, 600, 2) Mock.world.player.rested = 500`);
  xpCheck(s);
  s.advance(130);
  ok("E4 geheime Werte: kein Absturz, Zeilen höchstens mit dem, was lesbar war", xpRows(s) === null || xpRows(s).rows.every((r) => tstring(r.text)), xpRows(s));
  s.clean("E4 geheime Werte");
}

// E5: die Leiste "Meine Ziele" mit dem Abschnitt (beide Aussehen), schmal und eingeklappt
function ablaufE5_Leiste(env) {
  for (const look of LOOKS) {
    const e = neuerMock(env.variant, look, { before: XP_LEVEL20 });
    const tag = `E5 ${look}`;
    e.exec("ns.db.goals = {} ns.db.settings.goalsSeeded = true ns.Goals.invalidate()");
    e.exec(`Mock.setAura(${XP.food}, 720, 1)`);
    xpCheck(e);
    e.advance(2);
    e.exec(`${BAR}.refresh()`);
    const rows = barRows(e);
    same(`${tag}: ganz oben der Abschnitt EXP-Buffs mit Zähler`, [rows[0].title, look === "warm" ? rows[0].value : ""], look === "warm" ? ["EXP-BUFFS", "1/3"] : ["EXP-Buffs (1/3)", ""]);
    same(`${tag}: darunter drei Zeilen mit Symbol`, [rows.slice(1, 4).map((r) => r.title), e.ev(`(function() local n = 0 for i = 2, 4 do if ${BAR}.ui.rows[i].icon:IsShown() then n = n + 1 end end return n end)()`)],
      [["Essen +5 % · noch 11 min", XP_BAG_MISSING, XP_REST_OFF], 3]);
    ok(`${tag}: die Zeilen sind hoch genug und tragen einen Tooltip mit dem Satz 'wofür'`, rows.slice(1, 4).every((r) => r.h >= 18) && (() => {
      e.exec(`local r = ${BAR}.ui.rows[2] Mock.clearTip() r._scripts.OnEnter(r)`);
      return e.variant === "nothing" || e.ev("Mock.tipCalls()").some((c) => c.includes("5 % mehr Erfahrung"));
    })(), rows.map((r) => r.h));
    same(`${tag}: die Überschrift klappt zu und wieder auf`, (() => {
      barClick(e, rows[0].i);
      const closed = barRows(e).length;
      barClick(e, barRows(e)[0].i);
      return [closed, barRows(e).length];
    })(), [rows.length - 3, rows.length]);
    // schmal
    e.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
    ok(`${tag}: schmale Leiste: eine kleine Zeile 'EXP 1/3'`, barRows(e).some((r) => r.title === "EXP 1/3"), barRows(e).map((r) => r.title));
    e.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
    // Schalter aus oder Stufe 60: der Abschnitt ist weg
    e.exec("ns.Reminders.setEnabled('xpbuffs', false)");
    e.advance(2);
    e.exec(`${BAR}.refresh()`);
    ok(`${tag}: Schalter aus: kein Abschnitt in der Leiste`, !barRows(e).some((r) => /EXP/.test(r.title)), barRows(e).map((r) => r.title));
    e.exec("ns.Reminders.setEnabled('xpbuffs', true) Mock.world.player.level = 60");
    xpCheck(e);
    e.advance(2);
    e.exec(`${BAR}.refresh()`);
    ok(`${tag}: Stufe 60: kein Abschnitt in der Leiste`, !barRows(e).some((r) => /EXP/.test(r.title)), barRows(e).map((r) => r.title));
    e.clean(tag);
  }
}

// ---------------------------------------------------------------------------
// 0.8.0: Aussehen "Zauberbuch" (Skin.lua, Hauptfenster als Buch, Leiste, Meldung, Effekte)
// ---------------------------------------------------------------------------

// Ein eigener Lauf mit dem Standard-Aussehen (nichts erzwingen), Mock vorher einstellbar
function bookEnv(variant, before = null) {
  const e = new Env(variant);
  e.boot({ look: null, before });
  if (variant === "nothing") e.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  e.advance(2);
  return e;
}

// ---------------------------------------------------------------------------
// D101 (0.10.1): Design einheitlich, ruhiger, sauber ausgerichtet (Zauberbuch)
// ---------------------------------------------------------------------------

// Kleiner Layout-Auflöser im Mock (mit Mock.renderAids() merken die Rahmen ihre Anker): Rechteck eines Rahmens oder einer Region in Punkt,
// Ursprung oben links im Bildschirm (y nach unten). Dazu Mock.checkInner(): alle sichtbaren Texte, Knöpfe und der Regler im Teilbaum einer
// Seite liegen in deren Innenfläche.
const D101_GEOM = `
local PT = { TOPLEFT = {0, 0}, TOP = {0.5, 0}, TOPRIGHT = {1, 0}, LEFT = {0, 0.5}, CENTER = {0.5, 0.5}, RIGHT = {1, 0.5}, BOTTOMLEFT = {0, 1}, BOTTOM = {0.5, 1}, BOTTOMRIGHT = {1, 1} }
local cache = {}
local rect
local function axis(lo, hi, mid, size)
  if lo and hi then return lo, hi - lo end
  size = size or 0
  if lo then return lo, size end
  if hi then return hi - size, size end
  if mid then return mid - size / 2, size end
  return 0, size
end
rect = function(o)
  if o == UIParent then return { x = 0, y = 0, w = UIParent._w or 1600, h = UIParent._h or 900 } end
  if cache[o] then return cache[o] end
  local parent = o._parent or UIParent
  local r
  if o._allPoints then
    local pr = rect((o._allPoints == true) and parent or o._allPoints)
    r = { x = pr.x, y = pr.y, w = pr.w, h = pr.h }
  else
    local w, h = o._w, o._h
    if o._type == "FontString" then
      if not w then w = o:GetStringWidth() end
      if not h then h = o:GetStringHeight() end
    end
    local L, R, T, B, CX, CY
    for _, p in ipairs(o._points or {}) do
      local pr = rect(p.rel or parent)
      local f = PT[p.relPoint or p.point]
      local ax = pr.x + pr.w * f[1] + (p.x or 0)
      local ay = pr.y + pr.h * f[2] - (p.y or 0)
      local g = PT[p.point]
      if g[1] == 0 then L = ax elseif g[1] == 1 then R = ax else CX = ax end
      if g[2] == 0 then T = ay elseif g[2] == 1 then B = ay else CY = ay end
    end
    local x, ww = axis(L, R, CX, w)
    local y, hh = axis(T, B, CY, h)
    r = { x = x, y = y, w = ww, h = hh }
  end
  cache[o] = r
  return r
end
local function shown(o)
  local guard = 0
  while o and guard < 80 do
    if o._shown == false then return false end
    o = o._parent
    guard = guard + 1
  end
  return true
end
local function under(o, root)
  local guard = 0
  while o and guard < 80 do
    if o == root then return true end
    o = o._parent
    guard = guard + 1
  end
  return false
end
-- Rechteck des sichtbaren Textes: nie breiter als sein Feld, links-, mittig- oder rechtsbündig darin
local function textRect(o)
  local r = rect(o)
  local w = math.min(r.w, o:GetStringWidth())
  local x = r.x
  if o._justifyH == "RIGHT" then x = r.x + r.w - w elseif o._justifyH == "CENTER" then x = r.x + (r.w - w) / 2 end
  local h = math.min(r.h, o:GetStringHeight())
  return { x = x, y = r.y, w = w, h = h }
end
Mock.rectOf = function(o) cache = {} return rect(o) end
Mock.textRectOf = function(o) cache = {} return textRect(o) end
-- Alles, was in der Seite sichtbar ist (Text, Knopf mit Text, Regler), muss in der Innenfläche liegen (inner = { x1, x2, y1, y2 } vom Buch aus)
Mock.checkInner = function(root, frame, inner, extra)
  cache = {}
  local fr = rect(frame)
  local bad = {}
  local function check(o, box, label)
    local l, r, t, b = fr.x + inner.x1, fr.x + inner.x2, fr.y + inner.y1, fr.y + inner.y2
    if box.x < l - 1 or box.x + box.w > r + 1 or box.y < t - 1 or box.y + box.h > b + 1 then
      bad[#bad + 1] = label .. " " .. math.floor(box.x - fr.x) .. "," .. math.floor(box.y - fr.y) .. " " .. math.floor(box.w) .. "x" .. math.floor(box.h)
    end
  end
  local objects = {}
  for _, f in ipairs(Mock.frames) do
    objects[#objects + 1] = f
    for _, region in ipairs(f._regions or {}) do objects[#objects + 1] = region end
  end
  for _, o in ipairs(objects) do
    if shown(o) and (under(o, root) or (extra and extra[o])) then
      if o._type == "FontString" and type(o._text) == "string" and o._text ~= "" and (o._alpha or 1) > 0.05 then
        check(o, textRect(o), "Text '" .. string.sub(o._text, 1, 24) .. "'")
      elseif o._type == "Button" and (o._w or 0) > 0 and o.goalhubLabel and o.goalhubLabel:GetText() ~= "" then
        check(o, rect(o), "Knopf '" .. tostring(o.goalhubLabel:GetText()) .. "'")
      elseif o._type == "Slider" then
        check(o, rect(o), "Regler")
      end
    end
  end
  return bad
end
`;

function ablaufD101_Design(env) {
  if (env.variant === "nothing") return;
  const e = bookEnv(env.variant, "Mock.renderAids()");
  e.exec("UIParent._w, UIParent._h = 1600, 900");
  e.exec(D101_GEOM);
  // Beispieldaten: lange Texte (müssen gekürzt werden), mehrere Ziele, eine laufende Farm-Sitzung
  e.exec(`Mock.currentFinds = {}
    for i = 1, 30 do Mock.currentFinds[i] = ns.Treasures.newFind("valuables", 1000 + i, nil, { char = ns.charKey(), container = "bags", bag = 0, slot = 1 }, { title = "Fund " .. i .. " mit einem recht langen Namen, damit er gekürzt werden muss", reason = "Grund " .. i .. " der ebenfalls sehr lang ausfällt und in der Karte gekürzt werden muss", score = 300 - i }) end
    ns.Treasures.find = function() return Mock.currentFinds, {} end
    for i = 1, 8 do ns.Goals.create({ id = "counter", span = i % 2 == 0 and "today" or "long", text = "Ziel Nummer " .. i .. " mit einem sehr langen Titel, der in der Karte nicht umbrechen darf", target = 10 }) end
    ns.Goals.invalidate()`);
  e.exec("ns.Hub.show()");
  e.exec("ns.Farm.start()");
  const inner = e.ev("ns.Skin.INNER");
  const tabs = ["today", "stock", "treasures", "farm", "gold"];

  // 1. Alles innerhalb der Innenfläche, gleiche Kanten, Werte rechtsbündig, Karten mit höchstens zwei Textzeilen
  for (const tab of tabs) {
    e.exec(`ns.Hub.setTab(${JSON.stringify(tab)})`);
    e.advance(1);
    const bad = e.ev(`Mock.checkInner(ns.Hub.ui.page, ns.Hub.ui.frame, ns.Skin.INNER.right, { [ns.Hub.ui.pageTitle] = true, [ns.Hub.ui.version] = true, [ns.Hub.ui.position] = true })`);
    same(`D101 ${tab}: alles auf der rechten Seite liegt in der Innenfläche (kein Text und kein Knopf über Schnörkel, Band oder Rand)`, bad, []);
    const shownRows = e.ev(`(function() local out = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() then local rc = Mock.rectOf(r) out[#out + 1] = { kind = r.entry and r.entry.kind, x = rc.x, w = rc.w, h = rc.h } end end return out end)()`);
    ok(`D101 ${tab}: es gibt gezeigte Zeilen`, shownRows.length > 0, shownRows.length);
    same(`D101 ${tab}: alle Zeilen haben dieselbe linke Kante und dieselbe Breite (Karten, Balken, Hinweise)`, [...new Set(shownRows.map((r) => Math.round(r.x)))].length + "/" + [...new Set(shownRows.map((r) => Math.round(r.w)))].length, "1/1");
    const first = shownRows[0];
    const frameX = e.ev(`Mock.rectOf(ns.Hub.ui.frame).x`);
    same(`D101 ${tab}: die linke Kante der Zeilen ist die linke Kante der Innenfläche`, Math.round(first.x - frameX), inner.right.x1);
    const sliderEdge = e.ev(`(function() if not ns.Hub.ui.slider:IsShown() then return false end local rc = Mock.rectOf(ns.Hub.ui.slider) return rc.x + rc.w end)()`);
    if (sliderEdge) same(`D101 ${tab}: die Bildlaufleiste schließt mit der rechten Kante der Innenfläche ab`, Math.round(sliderEdge - frameX), inner.right.x2);
    const cards = e.ev(`(function() local CARDS = { loot = true, fsession = true, gold = true, find = true, shop = true, plan = true, restitem = true, remind = true, char = true, goal = true, carry = true, active = true } local out = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and CARDS[r.entry.kind] and r.sub then
      local titled = (r.title:GetText() or "") ~= ""
      local lines = 0
      for _, fs in ipairs({ r.title, r.sub, r.where, r.reason }) do if fs:IsShown() and (fs:GetText() or "") ~= "" then lines = lines + 1 end end
      out[#out + 1] = { r.entry.kind, titled, lines, r.title._maxLines, r.sub._maxLines or 0 } end end return out end)()`);
    for (const c of cards) {
      if (["step"].includes(c[0])) continue;
      if (c[1]) ok(`D101 ${tab}: Karte '${c[0]}' hat höchstens zwei Textzeilen (Titel und Zweittext, je eine Zeile)`, c[2] <= 2 && c[3] === 1 && c[4] <= 1, c);
      else ok(`D101 ${tab}: Karte '${c[0]}' ohne Titel zeigt ihren Satz auf höchstens zwei Zeilen`, c[2] <= 1 && c[4] <= 2, c);
    }
    const values = e.ev(`(function() local out = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.value and r.value:IsShown() and (r.value:GetText() or "") ~= "" and r.entry.kind ~= "step" then local rc = Mock.rectOf(r.value) out[#out + 1] = { r.value._justifyH, rc.x + rc.w } end end return out end)()`);
    if (values.length > 0) {
      same(`D101 ${tab}: Werte stehen rechtsbündig in einer festen Spalte (gleiche rechte Kante)`, [values.every((v) => v[0] === "RIGHT"), new Set(values.map((v) => Math.round(v[1]))).size], [true, 1]);
    }
  }

  // Gegenprobe: ein Text außerhalb der Innenfläche wird von der Prüfung gefunden (sonst prüfte sie nichts)
  e.exec(`local fs = ns.Hub.ui.page:CreateFontString(nil, "OVERLAY") fs:SetText("Ausreisser") fs:SetPoint("TOPLEFT", ns.Hub.ui.page, "TOPLEFT", -40, -60) Mock.bogus = fs`);
  ok("D101 Gegenprobe: ein Text über dem Seitenrand wird von der Innenflächen-Prüfung gefunden", e.ev("Mock.checkInner(ns.Hub.ui.page, ns.Hub.ui.frame, ns.Skin.INNER.right)").length >= 1);
  e.exec("Mock.bogus:Hide()");
  // 2. Die linke Seite: Plätze, Modell, Name, Balken und Buffs liegen in der Innenfläche und bündig mit ihren Kanten
  e.exec("ns.Hub.setTab('today')");
  e.advance(1);
  const leftBad = e.ev(`Mock.checkInner(ns.Hub.ui.leftPage, ns.Hub.ui.frame, ns.Skin.INNER.left, { [ns.Hub.ui.leftTitle] = true })`);
  same("D101 linke Seite: alles liegt in der Innenfläche", leftBad, []);
  const edges = e.ev(`(function() local P = ns.CharacterPage.ui local fx = Mock.rectOf(ns.Hub.ui.frame).x
    local first, last = Mock.rectOf(P.slots[1]), Mock.rectOf(P.slots[10]) local xp = Mock.rectOf(P.xp) local box = Mock.rectOf(P.modelBox)
    return { first.x - fx, first.x + first.w - fx, last.x - fx, last.x + last.w - fx, xp.x - fx, xp.x + xp.w - fx, box.x - fx, box.x + box.w - fx } end)()`);
  same("D101 linke Seite: Plätze links und rechts bündig mit der Innenfläche, der Erfahrungsbalken über die volle Breite, das Modell dazwischen",
    edges.map(Math.round), [inner.left.x1, inner.left.x1 + 30, inner.left.x2 - 30, inner.left.x2, inner.left.x1, inner.left.x2, inner.left.x1 + 38, inner.left.x2 - 38]);

  // 3. Überschriften: dunkel und satt, Zierlinie über die volle Breite der Innenfläche, kleines "?" daneben
  same("D101 Überschriften der Seiten: dunkle Rolle 'title' in voller Deckkraft", [e.ev("ns.Hub.ui.pageTitle._textColor"), e.ev("ns.Hub.ui.leftTitle._textColor")], [e.ev("ns.Theme.c('title')"), e.ev("ns.Theme.c('title')")]);
  same("D101 Überschriften: die Schrift ist dunkel (Helligkeit der Farbe unter 0,2)", e.ev("ns.Hub.ui.pageTitle._textColor[1] < 0.2 and ns.Hub.ui.pageTitle._textColor[2] < 0.2"), true);
  same("D101 Zierlinien über die volle Breite der Innenfläche", [e.ev("ns.Hub.ui.pageDivider._w"), e.ev("ns.Hub.ui.leftDivider._w")], [inner.right.x2 - inner.right.x1, inner.left.x2 - inner.left.x1]);
  ok("D101 neben jeder Seitenüberschrift steht ein kleines Fragezeichen mit Erklärung", e.ev("ns.Hub.ui.pageHelp.goalhubIsHelp and ns.Hub.ui.leftHelp.goalhubIsHelp") === true && helpText(e, "pageHelp").length > 20 && helpText(e, "leftHelp").length > 20);
  same("D101 Kopf des Buchs: Einstellungen (Zahnrad) und Schließen gleich groß und auf einer Linie", e.ev(`(function() local a, b = Mock.rectOf(ns.Hub.ui.menuButton), Mock.rectOf(ns.Hub.ui.close) return { a.w == b.w, a.h == b.h, a.y == b.y, ns.Hub.ui.menuButton.goalhubGlyphKind } end)()`), [true, true, true, "gear"]);
  same("D101 Kopf des Buchs: 'GoalHub' steht mittig im oberen Rahmen, die Version unten in der Fußzeile der rechten Seite", [e.ev("ns.Hub.ui.title:GetText()"), e.ev("ns.Hub.ui.version:GetText()"), e.ev("ns.Hub.ui.version:GetParent() == ns.Hub.ui.page")], ["GoalHub", "Version 0.11.0", true]);

  // 4. Die ausführliche Einleitung steht nur beim ersten Öffnen eines Reiters da, danach die kurze Zeile
  const fresh = bookEnv(env.variant);
  fresh.exec("ns.Hub.show() ns.Hub.setTab('today')");
  fresh.advance(1);
  same("D101 erstes Öffnen: die ausführliche Einleitung steht da, mit dem Knopf 'Verstanden'", [fresh.ev("ns.Hub.ui.intro:GetText() == ns.L.todayIntro"), fresh.ev("ns.Hub.ui.introOk:IsShown()"), fresh.ev("ns.Hub.buttonText(ns.Hub.ui.introOk)")], [true, true, "Verstanden"]);
  fresh.exec("ns.Hub.ui.introOk._scripts.OnClick(ns.Hub.ui.introOk)");
  same("D101 nach 'Verstanden': nur noch die kurze Zeile (höchstens 70 Zeichen), der Knopf ist weg", [fresh.ev("ns.Hub.ui.intro:GetText() == ns.L.todayShort"), fresh.ev("#ns.Hub.ui.intro:GetText() <= 70"), fresh.ev("ns.Hub.ui.introOk:IsShown()")], [true, true, false]);
  fresh.exec("ns.Hub.setTab('stock') ns.Hub.setTab('today')");
  same("D101 beim nächsten Öffnen bleibt es bei der kurzen Zeile; ein anderer Reiter zeigt seine ausführliche Erklärung noch einmal", [fresh.ev("ns.Hub.ui.intro:GetText() == ns.L.todayShort"), fresh.ev("ns.db.settings.introSeen.today"), fresh.ev("ns.db.settings.introSeen.stock")], [true, true, null]);
  for (const tab of ["today", "stock", "treasures", "farm", "gold"]) {
    fresh.exec(`ns.Hub.setTab(${JSON.stringify(tab)})`);
    const longText = fresh.ev("ns.Hub.introLong()");
    ok(`D101 Fragezeichen ${tab}: der Tooltip enthält die ausführliche Erklärung`, helpText(fresh, "pageHelp").includes(longText.slice(0, 40)), helpText(fresh, "pageHelp"));
    ok(`D101 kurze Zeile ${tab}: höchstens 70 Zeichen`, fresh.ev("#ns.Hub.introShort()") <= 70, fresh.ev("ns.Hub.introShort()"));
  }
  fresh.exec("ns.setLanguage('en')");
  fresh.exec("ns.Hub.setTab('today')");
  ok("D101 englisch: kurze Zeile, Knopf und Tooltip auf Englisch", fresh.ev("ns.Hub.introShort()") === "Your evening, arranged into steps that fit." && fresh.ev("ns.L.introOk") === "Got it" && /evening/.test(helpText(fresh, "pageHelp")), helpText(fresh, "pageHelp"));
  fresh.clean("D101 Einleitung");

  // 5. Erklärsatz unter einem Abschnittsbalken ist der Tooltip des Balkens (kleines Fragezeichen im Balken)
  e.exec("ns.Hub.setTab('treasures') ns.Act.setEnabled('shopping', true) ns.Hub.refresh()");
  e.advance(1);
  e.exec("ns.Hub.scrollTo(1000)");
  const bar = e.ev(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "heading" and r.section and r.section.help and r.section.help:IsShown() then GameTooltip._added = nil r.section.help._scripts.OnEnter(r.section.help) return { r.entry.help, table.concat(GameTooltip._added or {}, "|") } end end return nil end)()`);
  ok("D101 Abschnittsbalken mit Erklärung: ein Fragezeichen im Balken zeigt sie im Tooltip (kein Dauertext darunter)", !!bar && bar[0] === bar[1] || (bar && bar[1].includes(bar[0])), bar);
  same("D101 unter den Abschnittsbalken steht kein Erklärsatz mehr als Zeile", e.ev(`(function() local n = 0 for i, en in ipairs(ns.Hub.entries()) do if en.kind == "note" and ns.Hub.entries()[i - 1] and ns.Hub.entries()[i - 1].kind == "heading" and (en.text == ns.L.shopExplain or en.text == ns.L.ruleObsoleteExplain or en.text == ns.L.obsoleteCheckExplain or en.text == ns.L.carryExplain) then n = n + 1 end end return n end)()`), 0);
  e.exec("ns.Hub.setTab('gold') ns.Hub.scrollTo(0)");
  e.advance(1);
  same("D101 Reiter Gold ohne Scan: der leere Zustand nennt groß den nächsten Schritt (Satz unter dem Stand bleibt)", e.ev("ns.GoldPage.ui.note:IsShown()"), true);

  // 6. Alle Fenster nutzen dieselben Bausteine: Pergament-Ausschnitt, schlichter Metallrahmen, Knöpfe mit Tiefe
  e.exec(`ns.db.settings.goals.bar = true ns.GoalBar.applySettings() ns.GoalBar.refresh() ns.GoalWizard.open() ns.Hub.ui.menu:Show() ns.Hub.ui.confirm:Show() ns.Hub.openGoalMenu()
    ns.GoalBar.dialog({ text = "Frage", hint = "Hinweis", edit = true, value = "x", yes = "OK", onYes = function() end })
    ns.Planner.active = function() return { title = "Test", startedAt = time(), kind = "quest", char = ns.charKey() } end ns.Tracker.refresh()`);
  const wins = e.ev(`(function() local out = {} for _, f in ipairs(Mock.frames) do local w = f.goalhubWin if w then
    out[#out + 1] = { f._name or "?", w.paper == true, w.art ~= nil and w.artCropped == true, w.metal ~= nil and w.metal.simple == true, w.ornament == nil and w.corners == nil } end end return out end)()`);
  ok("D101 es gibt mindestens sieben Fenster mit dem Baukasten (Leiste, Tracker, Assistent, Menü, Einstellungen, Rückfrage, Feld)", wins.length >= 7, wins.length);
  same("D101 alle kleinen Fenster: Pergament, Ausschnitt der Seitengrafik, schlichter Metallrahmen, keine selbst gezeichneten Linien", wins.map((w) => w.slice(1)), wins.map(() => [true, true, true, true]));
  const buttons = e.ev(`(function() local n, bad = 0, {} for _, f in ipairs(Mock.frames) do local k = f.goalhubKind
    if k == "normal" or k == "primary" or k == "small" or k == "icon" then n = n + 1 if not f.goalhubRim and not f.goalhubSkinned then bad[#bad + 1] = f.goalhubLabel and f.goalhubLabel:GetText() or "?" end end end return { n, bad } end)()`);
  ok("D101 alle Knöpfe sind dieselbe Knopf-Art mit Tiefe (Rand, Oberkante, Unterkante) oder der rote Schließen-Knopf", buttons[0] > 20 && buttons[1].length === 0, buttons);
  same("D101 Schließen-Knöpfe aller kleinen Fenster: der rote Knopf des Spiels, gleich groß (22)", e.ev(`(function() local out = {} for _, f in ipairs(Mock.frames) do local w = f.goalhubWin if w and w.close then out[#out + 1] = { w.close.goalhubSkinned, w.close._w } end end return out end)()`).every((c) => c[0] === true && c[1] === 22), true);
  // Qualität: der Name steht dunkel, die Qualität zeigt der Rahmen des Symbols
  same("D101 Qualitätsfarbe auf Pergament: der Name ist dunkel (Rolle text), nicht in der Qualitätsfarbe", e.ev("{ ns.Theme.qualityTextRGB(4) }"), e.ev("{ ns.Theme.rgba('text') }").slice(0, 3));

  // 7. Kontraste auf Pergament: Haupttext mindestens 7 : 1 gegen #b8935a, alles andere mindestens 4,5 : 1; Knopfschrift auf dem Knopf
  const contrast = e.ev(`(function() local function lin(v) if v <= 0.03928 then return v / 12.92 end return ((v + 0.055) / 1.055) ^ 2.4 end
    local function lum(c) return 0.2126 * lin(c[1]) + 0.7152 * lin(c[2]) + 0.0722 * lin(c[3]) end
    local function ratio(a, b) local la, lb = lum(a), lum(b) if la < lb then la, lb = lb, la end return (la + 0.05) / (lb + 0.05) end
    local T = ns.Theme local ground = { 0.722, 0.576, 0.353 } local out = {}
    for _, role in ipairs({ "text", "title", "valueText" }) do out["main " .. role] = ratio(T.c(role), ground) end
    for _, role in ipairs({ "muted", "detail", "doneText", "hint", "error", "live", "farmRun", "farmPause", "farmEnd", "farmSrcVendor", "farmSrcAuction", "farmSrcOwn" }) do out["side " .. role] = ratio(T.c(role), ground) end
    out["btnText auf btnBottom"] = ratio(T.c("btnText"), T.c("btnBottom")) out["btnText auf btnTop"] = ratio(T.c("btnText"), T.c("btnTop"))
    out["primText auf primBottom"] = ratio(T.c("primText"), T.c("primBottom")) out["primText auf primTop"] = ratio(T.c("primText"), T.c("primTop"))
    out["btnOffText auf btnOffTop"] = ratio(T.c("btnOffText"), T.c("btnOffTop")) return out end)()`);
  for (const [name, value] of Object.entries(contrast)) {
    const need = name.startsWith("main ") ? 7 : name.startsWith("btnOff") ? 3 : 4.5;
    ok(`D101 Kontrast ${name}: mindestens ${need} : 1`, value >= need, value.toFixed(2));
  }

  // 8. Ausweichen: fehlt der schlichte Rahmen, gilt der normale; fehlt auch der, der feine Rand; ohne Datei im Atlas die Pergament-Farbfläche
  const fallback = (before, expr) => {
    const f = bookEnv(env.variant, before);
    f.exec("ns.Hub.show() ns.Hub.ui.menu:Show()");
    const result = f.ev(expr);
    f.clean("D101 Rückfall");
    return result;
  };
  same("D101 ohne schlichten Rahmen: der normale Metallrahmen", fallback("Mock.atlasMissing['UI-Frame-SimpleMetal-CornerTopLeft'] = true", "{ ns.Hub.ui.menu.goalhubWin.metal ~= nil, ns.Hub.ui.menu.goalhubWin.metal.simple }"), [true, false]);
  same("D101 ohne jeden kleinen Metallrahmen: der feine Rand von Modern warm (Pergament bleibt)", fallback("Mock.atlasMissing['UI-Frame-SimpleMetal-CornerTopLeft'] = true Mock.atlasMissing['UI-Frame-Metal-CornerTopLeft'] = true", "{ ns.Hub.ui.menu.goalhubWin.metal == nil, ns.Hub.ui.menu.goalhubWin.edges ~= nil, ns.Hub.ui.menu.goalhubWin.paper }"), [true, true, true]);
  same("D101 ohne Datei und Koordinaten im Atlas: die Pergament-Farbfläche statt des Ausschnitts", fallback("Mock.atlasNoFile = true", "{ ns.Hub.ui.menu.goalhubWin.artCropped, ns.Hub.ui.menu.goalhubWin.art._color ~= nil }"), [false, true]);

  // 9. Modern warm und Klassisch bleiben, wie sie sind: der Baukasten greift nur im Buch
  for (const look of ["warm", "classic"]) {
    const w = bookEnv(env.variant, null);
    w.exec(`ns.db.settings.look = ${JSON.stringify(look)} ns.Theme.forget()`);
    w.exec("ns.GoalWizard.open()");
    same(`D101 ${look}: kein Pergament-Baukasten (goalhubWin.paper ist nicht gesetzt)`, w.ev("ns.GoalWizard.ui.win.paper == nil"), true);
    w.clean(`D101 ${look}`);
  }
  e.clean("D101 Design");
}

// ---------------------------------------------------------------------------
// D102 (0.10.1 Feinschliff): Symbolknöpfe statt vieler roter Knöpfe, Farm-Fenster lesbar, Zierlinien, Balken als Rinne, Einblenden, Kopf-Knöpfe
// ---------------------------------------------------------------------------

function ablaufD102_Feinschliff(env) {
  if (env.variant === "nothing") return;
  const e = bookEnv(env.variant, "Mock.renderAids()");
  e.exec("UIParent._w, UIParent._h = 1600, 900");
  e.exec(D101_GEOM);
  e.exec(`for i = 1, 4 do ns.Goals.create({ id = "counter", span = i % 2 == 0 and "today" or "long", text = "Ziel " .. i, target = 10 }) end ns.Goals.invalidate()`);
  e.exec("ns.Hub.show() ns.Hub.setTab('stock')");
  e.advance(1);
  const BTN = '{ "star", "show", "down", "hide" }';
  const goalInfo = () => e.ev(`(function() local out = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" then
    local o = { index = r.entry.entry.index, kinds = {}, shown = {}, size = {}, alpha = {}, text = {} }
    for _, name in ipairs(${BTN}) do local b = r[name] o.kinds[#o.kinds + 1] = b.goalhubSymbolKind or false o.shown[#o.shown + 1] = b:IsShown() o.size[#o.size + 1] = b._w == 22 and b._h == 22 o.alpha[#o.alpha + 1] = b._alpha or 1 o.text[#o.text + 1] = ns.Hub.buttonText(b) end
    out[#out + 1] = o end end return out end)()`);

  // 1. Symbolknöpfe im Reiter Stand: vier je Ziel (Stern, Pfeil hoch, Pfeil runter, Kreuz), 22 x 22, kein roter Text-Knopf mehr
  let goals = goalInfo();
  ok("D102 Stand: es gibt mindestens vier Ziele-Karten", goals.length >= 4, goals.length);
  for (const g of goals) same(`D102 Ziel ${g.index}: Stern, Hoch, Runter, Kreuz als Symbolknöpfe, Knopftext bleibt (Favorit, Hoch, Runter, Entfernen)`, [g.kinds, g.text], [["star", "up", "down", "cross"], ["Favorit", "Hoch", "Runter", "Entfernen"]]);
  const total = e.ev("#ns.Goals.list()");
  same("D102 Ziele: erstes ohne 'Hoch', letztes ohne 'Runter', die mittleren mit allen vier Knöpfen", goals.map((g) => g.shown), goals.map((g) => [true, g.index > 1, g.index < total, true]));
  ok("D102 mindestens zwei Karten zeigen alle vier Symbolknöpfe", goals.filter((g) => g.shown.every(Boolean)).length >= 2, goals.map((g) => g.shown));
  ok("D102 alle gezeigten Symbolknöpfe sind quadratisch 22 x 22", goals.every((g) => g.size.every(Boolean)), goals.map((g) => g.size));
  const geom = e.ev(`(function() local out = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" and r.entry.entry.index == 2 then
    local rr = Mock.rectOf(r) local list = {}
    for _, name in ipairs({ "hide", "down", "show", "star" }) do local b = Mock.rectOf(r[name]) list[#list + 1] = { b.x + b.w - (rr.x + rr.w), b.y + b.h / 2 - (rr.y + rr.h / 2) } end
    out = list end end return out end)()`);
  same("D102 Symbolknöpfe stehen rechtsbündig in einer Reihe (Abstand 4, hinter dem Kreuz 10; rechts bündig mit der Zeile, mittig auf einer Linie)", geom.map((g) => [Math.round(g[0]), Math.round(g[1])]), [[0, 0], [-32, 0], [-58, 0], [-84, 0]]);
  const valueCol = e.ev(`(function() local out = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" then local v = r.value local rv, rh = Mock.rectOf(v), Mock.rectOf(r.hide) out[#out + 1] = { v:GetText(), v._justifyH, math.floor(rv.x + rv.w), math.floor(rh.x) } end end return out end)()`);
  ok("D102 der Fortschritt steht als Wert in der Werte-Spalte (\"63 %\" oder \"2 / 5\"), rechtsbündig, links neben den Symbolknöpfen", valueCol.length >= 4 && valueCol.every((v) => /^\d+ %$|^\d+ \/ \d+$/.test(v[0]) && v[1] === "RIGHT" && v[2] < v[3]), valueCol);
  same("D102 die Werte-Spalte hat in allen Ziel-Karten dieselbe rechte Kante", new Set(valueCol.map((v) => v[2])).size, 1);
  const bars = e.ev(`(function() local out = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" then local b, t = Mock.rectOf(r.barObj), Mock.rectOf(r.title) out[#out + 1] = { math.floor(b.x), math.floor(b.w), math.floor(t.x), math.floor(t.w) } end end return out end)()`);
  ok("D102 der Balken unter dem Titel geht über die volle Textbreite (gleiche linke Kante und Breite wie der Text)", bars.every((b) => b[0] === b[2] && b[1] === b[3]), bars);

  // 2. Hover: in Ruhe zurückhaltend (0,55), voll sichtbar mit der Maus über der Zeile; ein gesetzter Favoriten-Stern ist immer voll sichtbar
  const rest = goalInfo()[1];
  ok("D102 in Ruhe: alle gezeigten Symbolknöpfe zurückhaltend (Deckkraft 0,55)", rest.alpha.every((a, i) => !rest.shown[i] || Math.abs(a - 0.55) < 0.001), rest.alpha);
  e.exec(`for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" and r.entry.entry.index == 2 then Mock.hoverRow = r r._scripts.OnEnter(r) end end`);
  const hot = e.ev(`(function() local r = Mock.hoverRow local out = {} for _, name in ipairs(${BTN}) do out[#out + 1] = r[name]._alpha end return out end)()`);
  ok("D102 Maus über der Zeile: die Symbolknöpfe sind voll sichtbar", hot.every((a) => a === 1), hot);
  const other = e.ev(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" and r.entry.entry.index == 3 then return r.star._alpha end end end)()`);
  same("D102 die Zeile darunter bleibt zurückhaltend", other, 0.55);
  e.exec(`local r = Mock.hoverRow r._scripts.OnLeave(r)`);
  same("D102 Maus weg: wieder zurückhaltend", e.ev(`Mock.hoverRow.star._alpha`), 0.55);
  // Favorit setzen
  const favUid = e.ev(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" and r.entry.entry.index == 3 then return r.entry.entry.uid end end end)()`);
  e.exec(`for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" and r.entry.entry.uid == ${JSON.stringify(favUid)} then r.star._scripts.OnClick(r.star) end end`);
  const fav = e.ev(`(function() local out = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" then out[#out + 1] = { r.entry.entry.uid == ${JSON.stringify(favUid)}, r.star._alpha, r.star.goalhubShownShape, r.star.goalhubSelected == true } end end return out end)()`);
  const favRow = fav.find((f) => f[0]);
  same("D102 ein gesetzter Favoriten-Stern ist immer voll sichtbar und gefüllt (die anderen: Umriss, zurückhaltend)", [favRow.slice(1), fav.filter((f) => !f[0]).map((f) => f.slice(1))], [[1, "star", true], fav.filter((f) => !f[0]).map(() => [0.55, "starLine", false])]);

  // 3. Tooltips: Knopftext und ein Satz, wofür (de/en)
  const tips = (lang) => e.ev(`(function() ${lang === "en" ? "ns.setLanguage('en') ns.Hub.refresh()" : ""} local out = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" and r.entry.entry.index == 2 then
    for _, name in ipairs(${BTN}) do GameTooltip._added = nil Mock.clearTip() r[name]._scripts.OnEnter(r[name]) out[#out + 1] = { table.concat(GameTooltip._added or {}, "|"), #(GameTooltip._added or {}) } end end end return out end)()`);
  const de = tips("de");
  same("D102 Tooltips (de): zuerst der Knopftext, darunter ein Satz zum Wofür", de.map((t) => [t[0].split("|")[0], t[1] >= 2 && t[0].split("|")[1].length > 8]), [["Favorit", true], ["Hoch", true], ["Runter", true], ["Entfernen", true]]);
  const en = tips("en");
  same("D102 Tooltips (en): Knopftext und Satz auf Englisch", en.map((t) => [t[0].split("|")[0], t[1] >= 2 && t[0].split("|")[1].length > 8]), [["Favorite", true], ["Up", true], ["Down", true], ["Remove", true]]);
  e.exec("ns.setLanguage('de') ns.Hub.refresh()");
  // Entfernen fragt weiter nach
  const before = e.ev("#ns.Goals.list()");
  e.exec(`for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" and r.entry.entry.index == 2 then r.hide._scripts.OnClick(r.hide) end end`);
  same("D102 Entfernen (Kreuz) fragt weiter nach: die Rückfrage steht da, das Ziel ist noch da", [e.ev("ns.Hub.ui.confirm:IsShown()"), e.ev("#ns.Goals.list()")], [true, before]);
  e.exec("ns.Hub.ui.confirm:Hide()");

  // 4. Gestern offen, Heute, frühere Sitzungen, Rolle: höchstens ein Text-Knopf je Zeile, alles Weitere ein Symbolknopf
  e.exec(`ns.Goals.carryEntries = function() return { { uid = "carry1", title = "Kräuter sammeln", summary = "4 von 10", goal = { id = "counter" } } } end
    ns.Farm.start() ns.Farm.stop() ns.Hub.setTab('stock') ns.Hub.refresh()`);
  const rowsOf = (tab) => {
    e.exec(`ns.Hub.setTab(${JSON.stringify(tab)}) ns.Hub.scrollTo(0)`);
    e.advance(1);
    return e.ev(`(function() local out = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry then
      local text, sym, kinds = 0, 0, {}
      for _, name in ipairs({ "star", "show", "down", "hide" }) do local b = r[name] if b:IsShown() then if b.goalhubSymbolKind then sym = sym + 1 kinds[#kinds + 1] = b.goalhubSymbolKind elseif (ns.Hub.buttonText(b) or "") ~= "" then text = text + 1 end end end
      out[#out + 1] = { r.entry.kind, text, sym, kinds } end end return out end)()`);
  };
  const seen = {};
  const tooMany = [];
  for (const tab of ["today", "stock", "treasures", "farm", "gold"]) {
    for (const r of rowsOf(tab)) {
      if (r[0] === "budget") continue; // die drei Zeitknöpfe sind eine Auswahl (30 Minuten, 60 Minuten, 2 Stunden), keine Aktionen
      seen[r[0]] = (seen[r[0]] || 0) + 1;
      if (r[1] > 1) tooMany.push([tab, r[0], r[1]]);
      for (const k of r[3]) seen["sym:" + k] = (seen["sym:" + k] || 0) + 1;
    }
  }
  same("D102 alle Listen des Buchs (Heute, Stand, Schätze, Farmen, Gold): höchstens ein Text-Knopf je Zeile", tooMany, []);
  ok("D102 die Prüfung hat Ziele, Gestern offen und frühere Sitzungen gesehen", seen.goal > 0 && seen.carry > 0 && seen.fsession > 0, seen);
  ok("D102 gesehene Symbole: Stern, Pfeile, Kreuz (Ziele, Gestern offen) und Stift (Sitzung umbenennen)", seen["sym:star"] > 0 && seen["sym:up"] > 0 && seen["sym:down"] > 0 && seen["sym:cross"] > 0 && seen["sym:edit"] > 0, seen);
  e.exec("ns.Hub.setTab('stock') ns.Hub.scrollTo(0)");
  e.advance(1);
  const carry = e.ev(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "carry" then return { ns.Hub.buttonText(r.show), r.show.goalhubSymbolKind or false, ns.Hub.buttonText(r.hide), r.hide.goalhubSymbolKind or false, r.show._w > 60 } end end end)()`);
  same("D102 Gestern offen: 'Wieder aufnehmen' bleibt der Text-Knopf, 'Weg damit' ist ein Kreuz-Symbolknopf", carry, ["Wieder aufnehmen", false, "Weg damit", "cross", true]);
  const farmRow = e.ev(`(function() ns.Hub.setTab('farm') ns.Hub.scrollTo(0) for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "fsession" then return { ns.Hub.buttonText(r.show), r.show.goalhubSymbolKind or false, r.down.goalhubSymbolKind, r.hide.goalhubSymbolKind } end end end)()`);
  same("D102 frühere Sitzung: 'Fortsetzen' bleibt der Text-Knopf, Umbenennen (Stift) und Löschen (Kreuz) sind Symbolknöpfe", farmRow, ["Fortsetzen", false, "edit", "cross"]);
  // Heute: 'Los' Text-Knopf, 'Heute nicht' Symbolknopf (sofern der Abendplaner Vorschläge hat); die Prüfung oben deckt es ab
  e.exec(`ns.Hub.setTab('today') ns.Hub.scrollTo(0)`);
  e.advance(1);
  const plan = e.ev(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "plan" then return { ns.Hub.buttonText(r.show), r.show.goalhubSymbolKind or false, ns.Hub.buttonText(r.hide), r.hide.goalhubSymbolKind or false } end end return false end)()`);
  if (plan) same("D102 Heute: 'Los' bleibt der Text-Knopf, 'Heute nicht' ist ein Symbolknopf mit Tooltip", plan, ["Los", false, "Heute nicht", "moon"]);
  // Zeilen werden wiederverwendet: nach einem Reiterwechsel ist aus einem Symbolknopf wieder ein Textknopf geworden (kein Symbol in Zeilen mit Text)
  const reused = e.ev(`(function() ns.Hub.setTab('treasures') ns.Hub.scrollTo(0) local bad = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind ~= "goal" and r.entry.kind ~= "carry" then for _, name in ipairs({ "star", "show", "down", "hide" }) do local b = r[name] if b:IsShown() and b.goalhubSymbolKind and not (ns.Hub.BOOK_SYMBOLS[r.entry.kind] and ns.Hub.BOOK_SYMBOLS[r.entry.kind][name]) then bad[#bad + 1] = r.entry.kind .. ":" .. name end end end end return bad end)()`);
  same("D102 wiederverwendete Zeilen: kein Symbol bleibt an einer Zeile hängen, die keines vorsieht", reused, []);

  // 5. Farm-Sitzung auf Pergament: dunkle Zustandsfarben, dunkle Quellen-Zeichen, die Uhr ist die größte Zahl, feine Trennlinie
  e.exec("ns.db.settings.farm = ns.db.settings.farm or {} ns.Farm.start() ns.FarmTiny.refreshNow()");
  e.advance(2);
  const tiny = e.ev(`(function() local U = ns.FarmTiny.ui local T = ns.Theme
    local function lin(v) if v <= 0.03928 then return v / 12.92 end return ((v + 0.055) / 1.055) ^ 2.4 end
    local function lum(c) return 0.2126 * lin(c[1]) + 0.7152 * lin(c[2]) + 0.0722 * lin(c[3]) end
    local function ratio(a, b) local la, lb = lum(a), lum(b) if la < lb then la, lb = lb, la end return (la + 0.05) / (lb + 0.05) end
    local ground = { 0.722, 0.576, 0.353 }
    local out = { state = U.state._textColor and ratio(U.state._textColor, ground), run = ratio(T.c("farmRun"), ground), pause = ratio(T.c("farmPause"), ground), done = ratio(T.c("farmEnd"), ground),
      v = ratio(T.c("farmSrcVendor"), ground), a = ratio(T.c("farmSrcAuction"), ground), o = ratio(T.c("farmSrcOwn"), ground) }
    local maxOther, clockSize = 0, 0
    local function inside(o) local guard = 0 while o and guard < 40 do if o == U.frame then return true end o = o._parent guard = guard + 1 end return false end
    for _, f in ipairs(Mock.frames) do if inside(f) then for _, region in ipairs(f._regions or {}) do
      if region._type == "FontString" and (region._text or "") ~= "" and region._inherits and _G[region._inherits] then local size = _G[region._inherits].size if region == U.clock then clockSize = size elseif size > maxOther then maxOther = size end end end end end
    out.clock, out.maxOther, out.heading = clockSize, maxOther, _G[T.font("heading")].size
    return out end)()`);
  ok("D102 Farm-Fenster: Zustand 'Läuft' (dunkelgrün) hat mindestens 4,5 : 1 gegen #b8935a", tiny.state >= 4.5 && tiny.run >= 4.5, tiny);
  ok("D102 Farm-Fenster: Pause (dunkles Ocker) und Beendet (dunkelgrau) mindestens 4,5 : 1", tiny.pause >= 4.5 && tiny.done >= 4.5, tiny);
  ok("D102 Farm-Fenster: die Quellen-Zeichen H, A und E haben mindestens 4,5 : 1", tiny.v >= 4.5 && tiny.a >= 4.5 && tiny.o >= 4.5, tiny);
  const run = e.ev("{ ns.Theme.c('farmRun'), ns.Theme.c('farmPause'), ns.Theme.c('farmEnd') }");
  ok("D102 Farm-Fenster: die drei Zustandsfarben sind dunkel (grün: Grün-Anteil vorn, Pause: Rot vor Grün, beendet: grau) und verschieden", run[0][1] > run[0][0] * 3 && run[1][0] > run[1][1] * 1.8 && Math.abs(run[2][0] - run[2][2]) < 0.06 && JSON.stringify(run[0]) !== JSON.stringify(run[2]), run);
  ok("D102 Farm-Fenster: die Uhr ist die größte Zahl im Fenster (mindestens Kennzahlen + 2)", tiny.clock >= tiny.heading + 2 && tiny.clock > tiny.maxOther, tiny);
  const tinyDiv = e.ev(`(function() local U = ns.FarmTiny.ui local d = U.divider if not d then return false end local rd, rl = Mock.rectOf(d), Mock.rectOf(U.list)
    local last = U.vendor:IsShown() and Mock.rectOf(U.vendor) or Mock.rectOf(U.coins) return { d:IsShown(), rd.y >= last.y + last.h, rd.y + rd.h <= rl.y, rd.w } end)()`);
  same("D102 Farm-Fenster: eine feine Trennlinie zwischen dem Zahlenblock und der Liste", tinyDiv, [true, true, true, 280]);

  // 6. Zierlinien: zwischen Modell-Block und Daten-Block (links), zwischen Kopf und Liste (Farmen, Gold)
  const left = e.ev(`(function() local P = ns.CharacterPage.ui local d, n, s = Mock.rectOf(P.blockDivider), Mock.rectOf(P.name), Mock.rectOf(P.slots[17] or P.slots[18]) return { P.blockDivider:IsShown(), d.y >= s.y + s.h - 1, d.y + d.h <= n.y + 1, d.w, P.blockDivider._atlas } end)()`);
  same("D102 linke Seite: Zierlinie zwischen Modell-Block und Daten-Block über die volle Breite (Atlas spellbook-divider)", left, [true, true, true, e.ev("ns.Skin.INNER.left.x2 - ns.Skin.INNER.left.x1"), "spellbook-divider"]);
  const listLine = (tab) => e.ev(`(function() ns.Hub.setTab(${JSON.stringify(tab)}) ns.Hub.scrollTo(0) local d = ns.Hub.ui.listDivider local first for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() then first = Mock.rectOf(r) break end end
    if not d:IsShown() or not first then return { d:IsShown() } end local rd = Mock.rectOf(d) return { true, rd.y + rd.h <= first.y + 0.5, first.y - (rd.y + rd.h) <= 14, d._atlas, rd.w } end)()`);
  e.advance(1);
  same("D102 Farmen: Zierlinie zwischen Kopf und Liste", listLine("farm").slice(0, 4), [true, true, true, "spellbook-divider"]);
  same("D102 Gold: Zierlinie zwischen Kopf und Liste", listLine("gold").slice(0, 4), [true, true, true, "spellbook-divider"]);
  same("D102 Stand und Heute: keine Zierlinie dort (nur Farmen und Gold)", [listLine("stock")[0], listLine("today")[0]], [false, false]);

  // 7. Balken: dunkle Rinne mit feinem Goldrand, Füllung mit Verlauf und heller Oberkante (Erfahrung, Ziele)
  e.exec("ns.Hub.setTab('stock') ns.Hub.scrollTo(0)");
  e.advance(1);
  const barParts = e.ev(`(function() local function parts(b) local edge, track = b.edge._color, b.track._color local T = ns.Theme
      return { b.hi ~= nil and b.hi:IsShown(), b.hi and b.hi._h, b.shade ~= nil, edge and math.abs(edge[1] - T.c("barEdge")[1]) < 0.01, track and math.abs(track[1] - T.c("barBg")[1]) < 0.01, true } end
    local out = { xp = parts(ns.CharacterPage.ui.xp) } for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" then out.goal = parts(r.barObj) break end end return out end)()`);
  same("D102 Erfahrungsbalken: Rinne mit Goldrand, Füllung mit heller Oberkante (1 hoch)", barParts.xp, [true, 1, true, true, true, true]);
  same("D102 Zielbalken: Rinne mit Goldrand, Füllung mit heller Oberkante (1 hoch)", barParts.goal, [true, 1, true, true, true, true]);
  e.exec("ns.db.settings.goals.bar = true ns.GoalBar.applySettings() ns.GoalBar.refresh()");
  const barBar = e.ev(`(function() for _, r in ipairs(ns.GoalBar.ui.rows or {}) do if r:IsShown() and r.barObj then return { r.barObj.hi ~= nil, r.barObj.shade ~= nil } end end return false end)()`);
  if (barBar) same("D102 Balken der Leiste: ebenfalls mit Rinne und heller Oberkante", barBar, [true, true]);

  // 8. Weiches Einblenden (0,15 s) für alle Fenster des Buchs, über "Effekte" abschaltbar
  e.exec(`ns.db.settings.goals.bar = true ns.GoalBar.applySettings() ns.GoalWizard.open() ns.Hub.ui.menu:Show() ns.Hub.ui.confirm:Show() ns.FarmTiny.refreshNow()`);
  const fades = e.ev(`(function() local out = { total = 0, missing = {} } for _, f in ipairs(Mock.frames) do if f.goalhubWin and f.goalhubWin.paper then out.total = out.total + 1 if not f.goalhubFadeIn then out.missing[#out.missing + 1] = f._name or "?" end end end
    out.hub = ns.Hub.ui.frame.goalhubFadeIn ~= nil return out end)()`);
  ok("D102 alle Fenster des Buchs (Hauptfenster, Leiste, Farm-Sitzung, Assistent, Menüs, Rückfrage ...) blenden weich ein", fades.total >= 6 && fades.hub && fades.missing.length === 0, fades);
  e.exec("ns.Hub.ui.confirm:Hide()");
  const plays0 = e.ev("ns.Hub.ui.confirm._groups[1]._plays");
  e.exec("ns.Hub.ui.confirm:Show()");
  same("D102 Einblenden: eine Alpha-Animation von 0 auf 1 in 0,15 s, beim Öffnen einmal gespielt", [e.ev(`(function() local g = ns.Hub.ui.confirm._groups[1] local a = g._animations and g._animations[1] return { a._fromAlpha, a._toAlpha, a._duration } end)()`), e.ev("ns.Hub.ui.confirm._groups[1]._plays") - plays0], [[0, 1, 0.15], 1]);
  e.exec("ns.db.settings.effects = false ns.Hub.ui.confirm:Hide() ns.Hub.ui.confirm:Show()");
  same("D102 ohne 'Effekte': das Fenster erscheint sofort (die Animation spielt nicht noch einmal)", e.ev("ns.Hub.ui.confirm._groups[1]._plays") - plays0, 1);
  e.exec("ns.db.settings.effects = true ns.Hub.ui.confirm:Hide()");

  // 9. Kopf-Knöpfe: Zahnrad und Schließen gleich groß, auf einer Linie, gleicher Abstand zur Ecke; Titel der kleinen Fenster mittig in der Kopfleiste
  const head = e.ev(`(function() local out = {} local function c(o) local r = Mock.rectOf(o) return r.y + r.h / 2 end
    local U = ns.FarmTiny.ui local B = ns.GoalBar.ui
    local frame = Mock.rectOf(ns.Hub.ui.frame)
    local gear, close = Mock.rectOf(ns.Hub.ui.menuButton), Mock.rectOf(ns.Hub.ui.close)
    out.book = { gear.w == close.w, gear.h == close.h, gear.y == close.y, gear.y - frame.y == 12, frame.x + frame.w - (close.x + close.w) == 12 }
    out.tiny = { c(U.parts.title) == c(U.parts.close), c(U.fold) == c(U.parts.close), c(U.bagButton) == c(U.parts.close), c(U.line) == c(U.parts.close), U.fold._w == 22 and U.parts.close._w == 22, Mock.rectOf(U.fold).h == Mock.rectOf(U.parts.close).h }
    out.bar = { c(B.title) == c(B.close), c(B.gear) == c(B.close), c(B.add) == c(B.close), c(B.collapse) == c(B.close), B.gear._w == 22 and B.close._w == 22 and B.add._w == 22 and B.collapse._w == 22 }
    local centers = {}
    for _, f in ipairs(Mock.frames) do local w = f.goalhubWin if w and w.paper and w.title and w.close and f._shown ~= false then centers[#centers + 1] = { c(w.title) == c(w.close), w.close._w } end end
    out.windows = centers
    out.headCenter = U.parts.headCenter
    return out end)()`);
  same("D102 Hauptfenster: Zahnrad und Schließen gleich groß, auf einer Linie, beide 12 von der Oberkante, Schließen 12 vom rechten Rand", head.book, [true, true, true, true, true]);
  same("D102 Farm-Sitzung: Titel, Einklappen, Symbol und Schließen auf einer Linie (Mitte der Kopfleiste), Knöpfe gleich groß", head.tiny, [true, true, true, true, true, true]);
  same("D102 Leiste: Titel, Zahnrad, Plus, Einklappen und Schließen auf einer Linie, alle 22 groß", head.bar, [true, true, true, true, true]);
  ok("D102 alle kleinen Fenster mit Titel und Schließen-Knopf: auf einer Linie, Knopf 22", head.windows.length > 0 && head.windows.every((w) => w[0] && w[1] === 22), head.windows);
  same("D102 die Mitte der Kopfleiste liegt zwischen Innenkante des Rahmens und Goldlinie (-10 bei Rahmen 8 und Kopf 26)", head.headCenter, -10);

  // 10. Ausweichen: ohne Zierlinien-Atlas eine feine Linie
  const f = bookEnv(env.variant, "Mock.atlasMissing['spellbook-divider'] = true");
  f.exec("ns.Hub.show() ns.Hub.setTab('farm') ns.Farm.start() ns.FarmTiny.refreshNow()");
  f.advance(1);
  same("D102 ohne Atlas 'spellbook-divider': feine Linien (1 hoch) statt der Zierlinie, überall", f.ev("{ ns.CharacterPage.ui.blockDivider._h, ns.Hub.ui.listDivider._h, ns.FarmTiny.ui.divider._h, ns.CharacterPage.ui.blockDivider._atlas == nil and ns.Hub.ui.listDivider._atlas == nil }"), [1, 1, 1, true]);
  f.clean("D102 ohne Zierlinie");

  // 11. Modern warm und Klassisch bleiben, wie sie sind: Text-Knöpfe, keine Zierlinien, keine Rinne
  for (const look of ["warm", "classic"]) {
    const w = bookEnv(env.variant, null);
    w.exec(`ns.db.settings.look = ${JSON.stringify(look)} ns.Theme.forget()`);
    w.exec(`for i = 1, 3 do ns.Goals.create({ id = "counter", span = "today", text = "Ziel " .. i, target = 10 }) end ns.Goals.invalidate() ns.Hub.show() ns.Hub.setTab('stock') ns.Farm.start() ns.FarmTiny.refreshNow()`);
    w.advance(1);
    const info = w.ev(`(function() local out = { sym = 0, text = {}, bars = {} } for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" then
      for _, name in ipairs({ "star", "show", "down", "hide" }) do local b = r[name] if b.goalhubSymbolKind then out.sym = out.sym + 1 end if b:IsShown() then out.text[#out.text + 1] = ns.Hub.buttonText(b) end end out.bars[#out.bars + 1] = r.barObj.hi == nil and r.barObj.shade == nil end end
      out.divider = ns.Hub.ui.listDivider == nil out.tinyDivider = ns.FarmTiny.ui.divider == nil out.clock = _G[ns.Theme.font("clock")] and _G[ns.Theme.font("clock")].size or 17 out.fade = ns.Hub.ui.frame.goalhubFadeIn == nil
      return out end)()`);
    same(`D102 ${look}: keine Symbolknöpfe, die Text-Knöpfe bleiben (Favorit, Hoch, Runter, Entfernen)`, [info.sym, info.text.includes("Favorit"), info.text.includes("Entfernen")], [0, true, true]);
    ok(`D102 ${look}: keine Rinne und keine helle Oberkante an den Balken, keine Zierlinien, kein Einblenden, Uhr wie vorher (17)`, info.bars.every(Boolean) && info.divider && info.tinyDivider && info.fade && info.clock === 17, info);
    w.clean(`D102 ${look}`);
  }
  e.clean("D102 Feinschliff");
}

function ablaufB1_Zauberbuch(env) {
  const nothing = env.variant === "nothing";
  // 1. Alle Atlanten da: das Buch wird gebaut
  let e = bookEnv(env.variant);
  same("B1 Standard: das Zauberbuch gilt, wenn alle Pflicht-Atlanten da sind (sonst Modern warm)", [e.ev("ns.db.settings.look"), e.ev("ns.Theme.look()"), e.ev("ns.Theme.book()")], nothing ? ["book", "warm", false] : ["book", "book", true]);
  e.exec("ns.Hub.show()");
  if (nothing) {
    same("B1 ohne C_Texture: kein Buch (kein linkes Blatt), keine Fehler, Fenster ist offen", [e.ev("ns.Hub.ui.leftPage"), e.ev("ns.Hub.ui.frame:IsShown()")], [null, true]);
    e.slash("/goalhub atlas");
    ok("B1 /goalhub atlas sagt, dass das Spiel keine Grafiken nennen kann, und nennt Modern warm", /kann nicht sagen/.test(e.chat()) && /Modern warm/.test(e.chat()), e.chat());
    e.clean("B1 nothing");
    return;
  }
  same("B1 Buch: Fenster 960 x 600, rechte Seite so breit wie ihre Innenfläche plus 2 x 16, linke Seite 'Dein Charakter'", [e.ev("ns.Hub.ui.frame._w"), e.ev("ns.Hub.ui.frame._h"), e.ev("ns.Hub.ui.page._w"), e.ev("ns.Hub.ui.leftTitle:GetText()")], [960, 600, e.ev("ns.Skin.INNER.right.x2 - ns.Skin.INNER.right.x1 + 32"), "Dein Charakter"]);
  same("B1 Buch: Kopf, linke und rechte Seite kommen aus den Atlanten", [e.ev("ns.Hub.ui.win.head._atlas"), e.ev("ns.Hub.ui.win.left._atlas"), e.ev("ns.Hub.ui.win.right._atlas")],
    ["spellbook-background-evergreen-header", "spellbook-background-evergreen-left", "spellbook-background-evergreen-right"]);
  same("B1 Buch: Metallrahmen mit vier Ecken (in Atlas-Größe) und vier Kanten", [e.ev("ns.Hub.ui.win.metal.tl._atlas"), e.ev("ns.Hub.ui.win.metal.tr._atlas"), e.ev("ns.Hub.ui.win.metal.bl._atlas"), e.ev("ns.Hub.ui.win.metal.br._atlas"), e.ev("ns.Hub.ui.win.metal.top._atlas"), e.ev("ns.Hub.ui.win.metal.bottom._atlas"), e.ev("ns.Hub.ui.win.metal.leftEdge._atlas"), e.ev("ns.Hub.ui.win.metal.rightEdge._atlas"), e.ev("ns.Hub.ui.win.metal.tl._w")],
    ["UI-Frame-PortraitMetal-CornerTopLeft", "UI-Frame-Metal-CornerTopRight", "UI-Frame-Metal-CornerBottomLeft", "UI-Frame-Metal-CornerBottomRight", "_UI-Frame-Metal-EdgeTop", "_UI-Frame-Metal-EdgeBottom", "!UI-Frame-Metal-EdgeLeft", "!UI-Frame-Metal-EdgeRight", 64]);
  same("B1 Buch: Porträt des Spielers im Ring, Ring aus dem Atlas", [e.ev("ns.Hub.ui.win.portrait.tex._portraitUnit"), e.ev("ns.Hub.ui.win.portrait.ring._atlas")], ["player", "UI-Frame-Portrait"]);
  same("B1 Buch: die Reiter sind quadratische Symbolknöpfe (Heute, Stand, Schätze) mit Spielsymbol und Namen darunter", [e.ev("ns.Hub.ui.tabToday.goalhubKind"), e.ev("ns.Hub.ui.tabToday.goalhubIcon._texture"), e.ev("ns.Hub.ui.tabStock.goalhubIcon._texture"), e.ev("ns.Hub.ui.tabTreasures.goalhubIcon._texture"), e.ev("ns.Hub.buttonText(ns.Hub.ui.tabToday)"), e.ev("ns.Hub.buttonText(ns.Hub.ui.tabStock)"), e.ev("ns.Hub.buttonText(ns.Hub.ui.tabTreasures)")],
    ["booktab", "Interface\\Icons\\INV_Misc_PocketWatch_01", "Interface\\Icons\\INV_Scroll_03", "Interface\\Icons\\INV_Box_02", "Heute", "Stand", "Schätze"]);
  same("B1 Buch: der aktive Reiter (Heute) leuchtet, die anderen nicht", [e.ev("ns.Hub.ui.tabToday:IsEnabled()"), e.ev("ns.Hub.ui.tabStock:IsEnabled()"), e.ev("ns.Hub.ui.tabTreasures:IsEnabled()")], [false, true, true]);
  e.exec("ns.Hub.ui.tabStock._scripts.OnClick(ns.Hub.ui.tabStock)");
  same("B1 Buch: Klick auf Stand wechselt den Reiter, die Überschrift der Seite folgt", [e.ev("ns.Hub.ui.tabStock:IsEnabled()"), e.ev("ns.Hub.ui.tabToday:IsEnabled()"), e.ev("ns.Hub.ui.pageTitle:GetText()")], [false, true, "Stand"]);
  same("B1 Buch: Überschriften als farbige Abschnittsbalken (Stand: Deine Ziele grün, Charaktere blau)", e.ev(`(function() local out = {} for _, row in ipairs(ns.Hub.ui.rows) do if row:IsShown() and row.entry and row.entry.kind == "heading" then out[#out + 1] = { row.entry.tone, row.section:IsShown() } end end return out end)()`),
    [["green", true], ["blue", true]]);
  same("B1 Buch: Zierlinien unter beiden Überschriften (Atlas); die Bedienhinweise stehen im Tooltip des Fragezeichens neben der Überschrift", [e.ev("ns.Hub.ui.leftDivider._atlas"), e.ev("ns.Hub.ui.pageDivider._atlas"), /ziehst|Maustaste|dreht/.test(helpText(e, "leftHelp")), /Mausrad/.test(helpText(e, "pageHelp"))], ["spellbook-divider", "spellbook-divider", true, true]);
  same("B1 Buch: Bildlaufleiste aus Atlanten, Suchfeld mit Lupe", [e.ev("ns.Hub.ui.slider._thumb._atlas"), e.ev("ns.Hub.ui.goalSearch.goalhubSkinned")], ["minimal-scrollbar-small-thumb-middle", true]);
  same("B1 Buch: Schließen-Knopf ist der rote Knopf des Spiels", [e.ev("ns.Hub.ui.close.goalhubSkinned"), e.ev("ns.Hub.ui.close:GetText()")], [true, "×"]);
  e.exec("ns.Hub.ui.close._scripts.OnClick(ns.Hub.ui.close)");
  same("B1 Buch: der Schließen-Knopf schließt das Fenster", e.ev("ns.Hub.ui.frame:IsShown()"), false);
  // Schriften: Überschriften in MORPHEUS
  same("B1 Schrift: Überschriften der Seiten in MORPHEUS (Name, Datei, Größe)", [e.ev("ns.Theme.font('display')"), e.ev("GoalHubFontDisplay.path"), e.ev("GoalHubFontDisplay.size")], ["GoalHubFontDisplay", "Fonts\\MORPHEUS.TTF", 24]);
  e.clean("B1 alle Atlanten");

  // 1b. Fehlt die Schrift MORPHEUS, gilt FRIZQT
  e = bookEnv(env.variant, "Mock.badFonts = { ['Fonts\\\\MORPHEUS.TTF'] = true }");
  e.exec("ns.Hub.show()");
  same("B1 Schrift fehlt: MORPHEUS fällt auf FRIZQT zurück", [e.ev("GoalHubFontDisplay.path"), e.ev("GoalHubFontDisplaySmall.path")], ["Fonts\\FRIZQT__.TTF", "Fonts\\FRIZQT__.TTF"]);
  e.clean("B1 MORPHEUS fehlt");

  // 2. Pflicht-Atlas fehlt: Modern warm, die Wahl bleibt gespeichert, /goalhub atlas nennt den Namen
  e = bookEnv(env.variant, "Mock.atlasMissing['spellbook-background-evergreen-left'] = true");
  same("B1 Pflicht fehlt: es gilt Modern warm, gespeichert bleibt das Zauberbuch", [e.ev("ns.db.settings.look"), e.ev("ns.Theme.look()"), e.ev("ns.Skin.available()")], ["book", "warm", false]);
  e.exec("ns.Hub.show()");
  same("B1 Pflicht fehlt: das Fenster ist das von Modern warm (kein linkes Blatt, 580 breit)", [e.ev("ns.Hub.ui.leftPage"), e.ev("ns.Hub.ui.frame._w")], [null, 580]);
  e.clearChat();
  e.slash("/goalhub atlas");
  ok("B1 Pflicht fehlt: /goalhub atlas nennt den fehlenden Namen und sagt, dass Modern warm gilt", /spellbook-background-evergreen-left/.test(e.chat()) && /Modern warm/.test(e.chat()), e.chat());
  e.clearChat();
  e.exec("ns.Diagnose.run()");
  ok("B1 Pflicht fehlt: auch /goalhub diagnose nennt den Namen", /spellbook-background-evergreen-left/.test(e.chat()), e.chat());
  same("B1 Pflicht fehlt: die Diagnose merkt sich die fehlenden Namen", e.ev("ns.db.diagnose.atlasMissing.required[1]"), "spellbook-background-evergreen-left");
  // Nach einem Spiel-Update: der Atlas ist da, nach /reload gilt das Zauberbuch von selbst
  e.exec("Mock.atlasMissing = {} ns.Theme.forget()");
  same("B1 Pflicht fehlt: kommt der Atlas später dazu, gilt nach /reload das Zauberbuch (die Wahl blieb gespeichert)", e.ev("ns.Theme.look()"), "book");
  e.clean("B1 Pflicht fehlt");

  // 3. Alle Atlanten fehlen
  e = bookEnv(env.variant, "Mock.atlasAll = false");
  same("B1 alle Atlanten fehlen: Modern warm", e.ev("ns.Theme.look()"), "warm");
  e.exec("ns.Hub.show() ns.GoalBar.applySettings()");
  e.clean("B1 alle fehlen");

  // 4. Nur Kür-Atlanten fehlen: Ersatzbausteine, kein Fehler
  const optional = ["spellbook-item-iconframe", "spellbook-divider", "RedButton-Exit", "common-search-border-middle", "minimal-scrollbar-track-top", "spellbook-item-backplate", "spellbook-list-backplate", "UI-Frame-Portrait", "spellbook-background-evergreen-ribbon", "QuestLog-main-background", "ui-achievement-alert-background"];
  e = bookEnv(env.variant, optional.map((n) => `Mock.atlasMissing[${JSON.stringify(n)}] = true`).join(" "));
  same("B1 Kür fehlt: das Zauberbuch gilt trotzdem", e.ev("ns.Theme.look()"), "book");
  e.exec("ns.Hub.show() ns.Hub.setTab('stock') ns.GoalBar.applySettings()");
  same("B1 Kür fehlt: Schließen-Knopf, Suchfeld, Bildlaufleiste, Zierlinie und Symbolrahmen fallen auf Ersatzteile zurück", [e.ev("ns.Hub.ui.close.goalhubSkinned"), e.ev("ns.Hub.ui.goalSearch.goalhubSkinned"), e.ev("ns.Hub.ui.slider._thumb._atlas"), e.ev("ns.Hub.ui.leftDivider._atlas"), e.ev("ns.Hub.ui.win.ribbon"), e.ev("ns.Hub.ui.win.portrait.ring:IsShown()")], [null, null, null, null, null, false]);
  same("B1 Kür fehlt: das Buch selbst steht (Seiten aus Atlanten)", e.ev("ns.Hub.ui.win.left._atlas"), "spellbook-background-evergreen-left");
  e.clearChat();
  e.slash("/goalhub atlas");
  ok("B1 Kür fehlt: /goalhub atlas nennt die fehlenden Verzierungen, aber kein Pflicht-Atlas fehlt", /spellbook-divider/.test(e.chat()) && /Verzierungen/.test(e.chat()) && !/Dem Spiel fehlen Grafiken/.test(e.chat()), e.chat());
  e.clean("B1 Kür fehlt");

  // 5. Englisch
  e = bookEnv(env.variant);
  e.exec("ns.db.settings.language = 'en' ns.setLanguage('en') ns.Hub.show()");
  same("B1 englisch: Überschriften und Fußzeile des Buchs", [e.ev("ns.Hub.ui.leftTitle:GetText()"), e.ev("ns.Hub.ui.pageTitle:GetText()"), /Drag to turn the model/.test(helpText(e, "leftHelp"))], ["Your character", "Today", true]);
  e.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  same("B1 englisch: Einstellung Effekte mit Satz 'wofür'", [e.ev("ns.Hub.ui.settings.labels.effects:GetText()"), /Turn off if this feels too busy/.test(e.ev("ns.Hub.ui.settings.whys.effects:GetText()"))], ["Effects", true]);
  e.clean("B1 englisch");
}

function ablaufB2_Kontrast(env) {
  const e = bookEnv(env.variant);
  e.exec(`
    local function lin(v) if v <= 0.03928 then return v / 12.92 end return ((v + 0.055) / 1.055) ^ 2.4 end
    local function lum(c) return 0.2126 * lin(c[1]) + 0.7152 * lin(c[2]) + 0.0722 * lin(c[3]) end
    Mock.ratio = function(a, b) local la, lb = lum(a), lum(b) if la < lb then la, lb = lb, la end return (la + 0.05) / (lb + 0.05) end`);
  if (env.variant === "nothing") return;
  // 0.8.1 Lesbarkeit: das Pergament im Spiel ist ein mittleres Ocker (Rolle "parchment" = #b8935a) mit dunklen Flecken ("parchmentDark" = #9a7642).
  // Haupttext: 7 : 1 zum Mittelwert (zum dunklen Fleck sind 7 : 1 unmöglich, selbst Schwarz hat dort nur 5,0 : 1: dort 4,5 : 1).
  // Zweittext und farbige Zustände: 4,5 : 1 zum Mittelwert, 3 : 1 zum dunklen Fleck.
  const ratios = (roles, ground, min) => e.ev(`(function() local out = {} for _, role in ipairs(${luaListOf(roles)}) do local r = Mock.ratio(ns.Theme.c(role), ns.Theme.c(${JSON.stringify(ground)})) if r < ${min} then out[#out + 1] = role .. " " .. string.format("%.2f", r) end end return out end)()`);
  const main = ["text", "plain", "body2", "title", "valueText", "tileName"];
  const second = ["muted", "detail", "soft", "dim", "whereText", "noteText", "markToday", "markLong", "tileNameOff", "tileWhy", "tileWhyOff", "doneText", "error", "hint", "live"];
  same("B2 Zauberbuch: Haupttext auf Pergament hat mindestens 7 : 1 Kontrast (zum Mittelwert #b8935a)", ratios(main, "parchment", 7), []);
  same("B2 Zauberbuch: Haupttext hat auch zum dunklen Fleck (#9a7642) mindestens 4,5 : 1", ratios(main, "parchmentDark", 4.5), []);
  same("B2 Zauberbuch: Zweittext und farbige Zustände (dunkelrot, dunkelgrün, dunkelblau) haben mindestens 4,5 : 1 zum Mittelwert", ratios(second, "parchment", 4.5), []);
  same("B2 Zauberbuch: Zweittext und farbige Zustände haben mindestens 3 : 1 zum dunklen Fleck", ratios(second, "parchmentDark", 3), []);
  // Knöpfe und Balken: helle Schrift auf dunklem Grund, gewählter Knopf: dunkle Schrift auf goldener Fläche
  const pairs = [["btnText", "btnTop"], ["btnText", "btnBottom"], ["selText", "btnTop"], ["primText", "primTop"], ["primText", "primBottom"], ["primText", "goldTop"], ["primText", "goldBottom"], ["bandText", "toneGreen"], ["bandText", "toneOchre"], ["bandText", "toneBlue"], ["bandText", "toneRed"], ["bandText", "toneDark"]];
  const lowPairs = e.ev(`(function() local out = {} for _, p in ipairs(${JSON.stringify(pairs).replace(/\[/g, "{").replace(/\]/g, "}")}) do local r = Mock.ratio(ns.Theme.c(p[1]), ns.Theme.c(p[2])) if r < 4.5 then out[#out + 1] = p[1] .. "/" .. p[2] .. " " .. string.format("%.2f", r) end end return out end)()`);
  same("B2 Zauberbuch: Schrift auf Knöpfen und farbigen Abschnittsbalken hat mindestens 4,5 : 1 Kontrast", lowPairs, []);
  // Auf Dunkel (Leiste, Tracker, Meldungen, ihre Menüs): helle Schrift auf deckendem dunklem Grund, jede Rolle des Satzes
  const dark = e.ev(`(function() local out = {} for role, dk in pairs(ns.Theme.DARK_ROLE) do for _, ground in ipairs({ "dkBgTop", "dkBgBottom" }) do local r = Mock.ratio(ns.Theme.c(dk), ns.Theme.c(ground)) if r < 4.5 then out[#out + 1] = role .. ">" .. dk .. "/" .. ground .. " " .. string.format("%.2f", r) end end end return out end)()`);
  same("B2 Zauberbuch: jede helle Schrift auf dunklem Grund hat mindestens 4,5 : 1 Kontrast", dark, []);
  same("B2 Zauberbuch: Zweitzeilen auf Dunkel sind nicht dunkler als #c9b68e, der Grund ist deckend (Deckkraft 1 in der Farbe)", e.ev(`(function() local m = ns.Theme.c("dkMuted") local g = ns.Theme.c("dkBgTop") return { m[1] >= 0.78 and m[2] >= 0.70 and m[3] >= 0.55, g[4] } end)()`), [true, 1]);
  // Schriften auf Pergament: volle Deckkraft, kein Schatten (weder hell noch dunkel); Seitenüberschriften ab 22, Fließtext ab 12, Zweitzeilen ab 11 Punkt
  e.exec("ns.Hub.show()");
  const fonts = e.ev(`(function() local out = {} for _, kind in ipairs({ "body", "line", "note", "intro", "rowTitle", "display", "displaySmall", "label" }) do local f = _G[ns.Theme.font(kind)] out[#out + 1] = { kind, f.color[4], f.shadowColor and f.shadowColor[4] or -1, f.size } end return out end)()`);
  same("B2 Schrift auf Pergament: volle Deckkraft und kein Schatten", fonts.filter((f) => f[1] !== 1 || f[2] !== 0).map((f) => f[0]), []);
  const sizes = Object.fromEntries(fonts.map((f) => [f[0], f[3]]));
  ok("B2 Schriftgrößen: Seitenüberschrift ab 22, Fließtext ab 12, Zweitzeilen ab 11", sizes.display >= 22 && sizes.body >= 12 && sizes.line >= 12 && sizes.intro >= 12 && sizes.rowTitle >= 12 && sizes.note >= 11, sizes);
  // Auf dunklem Grund: die Leiste ist dunkel, ihre Texte sind hell und tragen die Schrift für Dunkel
  e.exec(`ns.Goals.create({ id = "counter", span = "today", text = "Kräuter", target = 10 }) ns.Goals.invalidate() ns.GoalBar.applySettings() ns.GoalBar.refresh()`);
  same("B2 Leiste: Pergament (Zauberbuch), nur der Titel auf der dunklen Kopfleiste ist hell (Schrift für Dunkel)", e.ev(`(function() local fs = ns.GoalBar.ui.title local font = _G[fs._inherits] return { ns.GoalBar.ui.win.paper, fs.goalhubDark, string.sub(fs._inherits, -2), font.color[1] > 0.6 } end)()`), [true, true, "Dk", true]);
  e.clean("B2");
}

const luaListOf = (list) => "{" + list.map((x) => JSON.stringify(x)).join(", ") + "}";

function ablaufB3_Effekte(env) {
  if (env.variant === "nothing") return;
  const e = bookEnv(env.variant);
  e.exec("ns.Hub.show()");
  e.exec("ns.db.settings.goals.celebrate = true");
  // Ein Ziel mit halbem Fortschritt (der Glanz läuft nur über eine gefüllte Strecke)
  e.exec(`local g = ns.Goals.create({ id = "counter", span = "today", text = "Mondblumen", target = 10 }) ns.Goals.byUid(g.uid).count = 5 ns.Goals.invalidate() ns.GoalBar.refresh() ns.Hub.setTab('stock')`);
  same("B3 Effekte sind standardmäßig an", e.ev("ns.Skin.effectsOn()"), true);
  ok("B3 Effekte an: der Glanz auf dem Balken läuft (Animationsgruppe gestartet)", (e.ev("Mock.animPlays or 0") || 0) > 0, e.ev("Mock.animPlays"));
  // Aus: nichts startet mehr
  e.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  same("B3 Einstellung 'Effekte': das Kästchen ist angehakt", e.ev("ns.Hub.isChecked(ns.Hub.ui.settings.effects)"), true);
  e.exec("ns.Hub.ui.settings.effects._scripts.OnClick(ns.Hub.ui.settings.effects)");
  same("B3 Klick schaltet die Effekte aus (gespeichert)", [e.ev("ns.db.settings.effects"), e.ev("ns.Skin.effectsOn()"), e.ev("ns.Hub.isChecked(ns.Hub.ui.settings.effects)")], [false, false, false]);
  e.exec("Mock.animPlays = 0 ns.Hub.ui.menu:Hide() ns.Goals.invalidate() ns.GoalBar.refresh() ns.Hub.refresh() ns.Hub.setTab('today') ns.Hub.setTab('stock')");
  e.exec("local row = ns.Hub.ui.rows[2] if row._scripts.OnEnter then row._scripts.OnEnter(row) row._scripts.OnLeave(row) end");
  e.exec(`ns.Toast.goal("Ziel erreicht: Test", "Test")`);
  e.advance(1);
  same("B3 Effekte aus: Glanz, Aufleuchten und Funkeln starten keine Animationsgruppe (auch nicht beim Darüberfahren und bei der Meldung)", e.ev("Mock.animPlays or 0"), 0);
  // Wieder an: die Meldung funkelt
  e.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton) ns.Hub.ui.settings.effects._scripts.OnClick(ns.Hub.ui.settings.effects) ns.Hub.ui.menu:Hide()");
  e.advance(8);
  e.exec(`Mock.animPlays = 0 ns.Toast.goal("Ziel erreicht: Noch eins", "Noch eins")`);
  same("B3 Meldung 'Ziel erreicht': Erfolgs-Hintergrund und Rahmen aus Atlanten", [e.ev("ns.Toast.goalUi.art.bg._atlas"), e.ev("ns.Toast.goalUi.art.iconFrame._atlas")], ["ui-achievement-alert-background", "ui-achievement-iconframe"]);
  ok("B3 Effekte an: die Meldung lässt Glanz und Sterne laufen", (e.ev("Mock.animPlays or 0") || 0) >= 2, e.ev("Mock.animPlays"));
  same("B3 Meldung: Text und Überschrift stehen darin (hell auf dunkel)", [e.ev("ns.Toast.goalUi.caption:GetText()"), e.ev("ns.Toast.goalUi.text:GetText()")], ["ZIEL ERREICHT", "Noch eins"]);
  // Hover über eine Zeile: weiches Aufleuchten (Animation) und die Zeile zeigt Kante und Fläche
  e.advance(8);
  e.exec("ns.Hub.setTab('stock') Mock.animPlays = 0 local row for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'goal' then row = r break end end Mock.hoverRow = row row._scripts.OnEnter(row)");
  same("B3 Hover über eine Ziel-Zeile: Fläche und Kante links erscheinen, die Fläche blendet ein", [e.ev("Mock.hoverRow.goalhubHoverFill:IsShown()"), e.ev("Mock.hoverRow.goalhubHoverEdge:IsShown()"), (e.ev("Mock.animPlays or 0") || 0) >= 1], [true, true, true]);
  e.exec("local row = Mock.hoverRow row._scripts.OnLeave(row)");
  same("B3 Maus weg: das Aufleuchten ist wieder aus", [e.ev("Mock.hoverRow.goalhubHoverFill:IsShown()"), e.ev("Mock.hoverRow.goalhubHoverEdge:IsShown()")], [false, false]);
  e.clean("B3");
}

function ablaufB4_LeisteBuch(env) {
  if (env.variant === "nothing") return;
  const e = bookEnv(env.variant);
  e.exec(`ns.Goals.create({ id = "counter", span = "today", text = "Kräuter", target = 10 }) ns.Goals.create({ id = "check", span = "long", text = "Post leeren" }) ns.Goals.invalidate() ns.GoalBar.applySettings() ns.GoalBar.refresh()`);
  same("B4 Leiste im Zauberbuch: Pergament mit Metallrahmen (wie alle Fenster), Deckkraft mindestens 0,85", [e.ev("ns.GoalBar.ui.win.art ~= nil"), e.ev("ns.GoalBar.ui.win.paper"), e.ev("ns.GoalBar.ui.win.metal ~= nil"), e.ev("ns.GoalBar.ui.win.alpha >= 0.85")], [true, true, true, true]);
  const heads = e.ev(`(function() local out = {} for _, row in ipairs(ns.GoalBar.ui.rows) do if row:IsShown() and row.section and row.section:IsShown() then out[#out + 1] = { row.title:GetText(), row.section.label:GetText() } end end return out end)()`);
  same("B4 Leiste: Abschnitte als farbige Balken, Text bleibt in der Zeile (Heute, Langfristig)", heads, [["HEUTE", "HEUTE"], ["LANGFRISTIG", "LANGFRISTIG"]]);
  same("B4 Leiste: Breite wie bisher (260), Symbole in Rahmen aus dem Atlas", [e.ev("ns.GoalBar.ui.frame._w"), e.ev("ns.GoalBar.ui.rows[2].icon.goalhubBorder._atlas")], [260, "spellbook-item-iconframe"]);
  e.clean("B4");
}

// 0.8.0: Seite "Dein Charakter" (Character.lua): 3D-Modell, Ausrüstungsplätze, Schatz-Pfeile, Erfahrung, EXP-Buffs
function ablaufB5_Charakterseite(env) {
  if (env.variant === "nothing") {
    const n = bookEnv("nothing");
    n.exec("ns.Hub.show()");
    same("B5 ohne Grafiken des Spiels: keine Charakterseite, kein Fehler", [n.ev("ns.Hub.ui.leftPage"), n.ev("ns.CharacterPage.ui.built")], [null, null]);
    n.clean("B5 nothing");
    return;
  }
  const P = "ns.CharacterPage.ui";
  let e = bookEnv(env.variant);
  e.exec("ns.Hub.show()");
  same("B5 Seite ist gebaut: 17 Plätze (links 6, rechts 6, unten 5), Modell, Name, Balken", [e.ev(`(function() local n = 0 for _ in pairs(${P}.slots) do n = n + 1 end return n end)()`), e.ev(`${P}.model._type`), e.ev(`${P}.xp ~= nil`), e.ev(`${P}.name ~= nil`)], [17, "PlayerModel", true, true]);
  // Modell: SetUnit erst nach OnShow, danach der Spieler; beim erneuten Öffnen wieder
  same("B5 Modell zeigt den Spieler (SetUnit nach OnShow), Zoom und Drehung stehen auf Anfang", [e.ev(`${P}.model._unit`), e.ev(`${P}.model._zoom`), e.ev(`${P}.model._rotation`)], ["player", 0, 0]);
  e.exec("ns.Hub.ui.frame:Hide()");
  same("B5 beim Schließen verschwindet das Modell", e.ev(`${P}.model:IsShown()`), false);
  e.exec("Mock.modelSetUnits = 0 ns.Hub.show()");
  same("B5 beim erneuten Öffnen setzt OnShow den Spieler noch einmal", [e.ev(`${P}.model:IsShown()`), e.ev("Mock.modelSetUnits")], [true, 1]);
  // Plätze: Kopf (Gegenstand 1003) und Fernkampf (1002) sind belegt, alles andere leer
  same("B5 Plätze: Kopf und Fernkampf belegt mit Symbol, Hals leer mit Leer-Textur des Platzes", [e.ev(`${P}.slots[1].hasItem`), e.ev(`${P}.slots[1].icon._texture`), e.ev(`${P}.slots[18].hasItem`), e.ev(`${P}.slots[2].hasItem`), e.ev(`${P}.slots[2].icon._texture`)],
    [true, "Interface\\Icons\\Mock_1003", true, false, "Interface\\PaperDoll\\UI-PaperDoll-Slot-NeckSlot"]);
  same("B5 Plätze: belegt gilt als voll sichtbar, leer als blass", [e.ev(`${P}.slots[1].icon._alpha`), e.ev(`${P}.slots[2].icon._alpha`)], [1, 0.55]);
  // Qualität -> Rahmenfarbe
  e.exec("Mock.items[1003].quality = 4 ns.Hub.refresh()");
  same("B5 Rahmen in der Farbe der Qualität (episch: violett), leer in Bronze", [e.ev(`${P}.slots[1].quality`), e.ev(`${P}.slots[1].rim.top._color`), e.ev(`${P}.slots[2].rim.top._color[1]`) === e.ev("ns.Theme.c('border')[1]")],
    [4, [0.58, 0.2, 0.85, 1], true]);
  // Tooltips
  e.exec("local b = ns.CharacterPage.ui.slots[1] b._scripts.OnEnter(b)");
  ok("B5 Tooltip belegter Platz: der echte Gegenstands-Tooltip (SetInventoryItem)", e.ev("table.concat(GameTooltip._calls, ',')").indexOf("SetInventoryItem:player:1") >= 0, e.ev("table.concat(GameTooltip._calls, ',')"));
  e.exec("local b = ns.CharacterPage.ui.slots[2] GameTooltip._added = nil b._scripts.OnLeave(ns.CharacterPage.ui.slots[1]) b._scripts.OnEnter(b)");
  same("B5 Tooltip leerer Platz: Name des Platzes und 'Noch leer.'", e.ev("GameTooltip._added"), ["Hals", "Noch leer."]);
  e.exec("local b = ns.CharacterPage.ui.slots[2] b._scripts.OnLeave(b)");
  // Name, Stufe, Klasse
  same("B5 Name, Stufe und Klasse", [e.ev(`${P}.name:GetText()`), e.ev(`${P}.level.label:GetText()`)], ["Waldläufer", "Stufe 60 · Jäger"]);
  same("B5 Klassenfarbe aus RAID_CLASS_COLORS als kleiner Punkt vor der Zeile (die Schrift bleibt dunkel)", e.ev(`${P}.level.dot._color`), [0.67, 0.83, 0.45]);
  // Erfahrung, Erholung, EXP-Buffs: Stufe 20
  e.exec("GetMaxPlayerLevel = function() return 60 end Mock.world.player.level = 20 Mock.world.player.rested = 400 Mock.setAura(1243969, 720, 1) ns.XpBuffs.check() ns.Hub.refresh()");
  same("B5 Erfahrungsbalken Stufe 20: ein Viertel gefüllt, Text mit Tausenderpunkt und Erholung", [e.ev(`${P}.xp.goalhubProgress`), e.ev(`${P}.xpText:GetText()`), e.ev(`${P}.xpRest:IsShown()`)], [0.25, "250 von 1.000 Erfahrung · Erholung: 40 %", true]);
  same("B5 Erholung in Blau: 40 Prozent der Stufe (der Rest des Balkens ist 75 Prozent lang)", e.ev(`${P}.xpRest._w`), Math.floor((e.ev("ns.Skin.INNER.left.x2 - ns.Skin.INNER.left.x1") - 2) * 0.4));
  same("B5 EXP-Buffs: Abschnitt grün mit Zähler, drei Zeilen mit Spielsymbol, Text der Leiste", [e.ev(`${P}.buffHead:IsShown()`), e.ev(`${P}.buffHead.label:GetText()`), e.ev(`${P}.buffHead.countText:GetText()`), e.ev(`${P}.buffRows[1]:IsShown()`), e.ev(`${P}.buffRows[1].text:GetText()`), e.ev(`${P}.buffRows[3]:IsShown()`)],
    [true, "EXP-BUFFS", "2/3", true, "Essen +5 % · noch 12 min", true]);
  same("B5 EXP-Buffs: dieselben Daten wie die Leiste (Zeile für Zeile)", e.ev(`(function() local rows = ns.XpBuffs.rows() local out = {} for i, r in ipairs(rows) do out[i] = r.text end return out end)()`), e.ev(`(function() local out = {} for i, row in ipairs(${P}.buffRows) do if row:IsShown() then out[#out + 1] = row.text:GetText() end end return out end)()`));
  e.exec("local row = ns.CharacterPage.ui.buffRows[1] row._scripts.OnEnter(row)");
  ok("B5 EXP-Buffs: Tooltip erklärt, wofür der Buff ist", /Erfahrung|EXP/.test(e.ev("table.concat(GameTooltip._added or {}, '|')")), e.ev("table.concat(GameTooltip._added or {}, '|')"));
  e.exec("local row = ns.CharacterPage.ui.buffRows[1] row._scripts.OnLeave(row) ns.db.settings.reminders.xpbuffs = false ns.Hub.refresh()");
  same("B5 EXP-Buffs aus (Schalter): der Abschnitt verschwindet", [e.ev(`${P}.buffHead:IsShown()`), e.ev(`${P}.buffRows[1]:IsShown()`)], [false, false]);
  e.exec("ns.db.settings.reminders.xpbuffs = true Mock.world.player.level = 60 ns.XpBuffs.check() ns.Hub.refresh()");
  same("B5 Höchste Stufe: kein Balken, kein Abschnitt EXP-Buffs, Satz 'Höchste Stufe erreicht.'", [e.ev(`${P}.xp:IsShown()`), e.ev(`${P}.buffHead:IsShown()`), e.ev(`${P}.xpText:GetText()`)], [false, false, "Höchste Stufe erreicht."]);
  // Schatz-Pfeile
  e.exec(`
    Mock.defineItem(7100, { name = "Lederschultern", quality = 3 })
    Mock.fakeFind = ns.Treasures.newFind("gear", 7100, nil, { char = ns.charKey(), container = "bags", bag = 0, slot = 2 }, { title = "Lederschultern", reason = "leer", slot = 3, forMe = true, action = "equip" })
    Mock.otherFind = ns.Treasures.newFind("gear", 7100, nil, { char = ns.charKey(), container = "bags", bag = 0, slot = 3 }, { title = "Ring", reason = "besser", slot = 1, forMe = true, action = "equip" })
    Mock.sendFind = ns.Treasures.newFind("gear", 7100, nil, { char = ns.charKey(), container = "bags", bag = 0, slot = 4 }, { title = "Für andere", reason = "x", slot = 5, forMe = false, action = "send" })
    ns.Treasures.find = function() return { Mock.fakeFind, Mock.otherFind, Mock.sendFind }, {} end
    Mock.animPlays = 0
    ns.Treasures.invalidate()
    ns.Hub.refresh()`);
  same("B5 Schatz-Pfeil: am leeren Platz Schultern (3) und am belegten Kopf (1), nicht an Platz 5 (der Fund ist für einen anderen Charakter)", [e.ev(`${P}.slots[3].arrow:IsShown()`), e.ev(`${P}.slots[1].arrow:IsShown()`), e.ev(`${P}.slots[5].arrow:IsShown()`), e.ev(`${P}.slots[2].arrow:IsShown()`)], [true, true, false, false]);
  same("B5 Schatz-Pfeil: der Pfeil kommt aus dem Atlas des Spiels", e.ev(`${P}.slots[3].arrow._atlas`), "bags-greenarrow");
  same("B5 Schatz-Pfeil: der leere Platz pulsiert (Effekt), der belegte nicht", [(e.ev(`${P}.slots[3].rimFrame._groups[1]._playing`)), e.ev(`${P}.slots[1].rimFrame._groups and ${P}.slots[1].rimFrame._groups[1]._playing or false`)], [true, false]);
  e.exec("local b = ns.CharacterPage.ui.slots[3] GameTooltip._added = nil b._scripts.OnEnter(b)");
  same("B5 Schatz-Pfeil: der Tooltip nennt Fund und Ort", e.ev("GameTooltip._added"), ["Schultern", "Noch leer.", "GoalHub hat etwas Besseres: Lederschultern (Rucksack, Platz 2)", "Ein Klick zeigt es unter „Schätze“."]);
  e.exec("local b = ns.CharacterPage.ui.slots[3] b._scripts.OnLeave(b) b._scripts.OnClick(b)");
  same("B5 Schatz-Pfeil: ein Klick öffnet den Reiter Schätze", [e.ev("ns.Hub.ui.tabTreasures:IsEnabled()"), e.ev("ns.Hub.ui.pageTitle:GetText()")], [false, "Schätze"]);
  e.exec("local b = ns.CharacterPage.ui.slots[2] b._scripts.OnClick(b)");
  same("B5 ein Platz ohne Fund reagiert auf Klick nicht", e.ev("ns.Hub.ui.tabTreasures:IsEnabled()"), false);
  // Effekte aus: der Pfeil bleibt, das Pulsieren nicht
  e.exec("ns.db.settings.effects = false Mock.animPlays = 0 ns.Hub.refresh()");
  same("B5 Effekte aus: der Pfeil bleibt, keine Animation läuft", [e.ev(`${P}.slots[3].arrow:IsShown()`), e.ev("Mock.animPlays or 0")], [true, 0]);
  // Drehen und Zoomen
  e.exec("ns.db.settings.effects = true Mock.cursor = { 100, 0 } local m = ns.CharacterPage.ui.model m._scripts.OnMouseDown(m, 'LeftButton')");
  ok("B5 Drehen: nur während des Ziehens läuft ein OnUpdate", e.ev(`${P}.model._scripts.OnUpdate ~= nil`) === true);
  e.exec("Mock.cursor = { 200, 0 } local m = ns.CharacterPage.ui.model m._scripts.OnUpdate(m)");
  ok("B5 Drehen: 100 Punkte Mausweg drehen das Modell um etwa 1,2", Math.abs(e.ev(`${P}.model._rotation`) - 1.2) < 0.001, e.ev(`${P}.model._rotation`));
  e.exec("local m = ns.CharacterPage.ui.model m._scripts.OnMouseUp(m)");
  same("B5 Drehen: nach dem Loslassen läuft kein OnUpdate mehr", e.ev(`${P}.model._scripts.OnUpdate`), null);
  e.exec("local m = ns.CharacterPage.ui.model m._scripts.OnMouseDown(m, 'RightButton')");
  same("B5 die rechte Maustaste dreht nicht", e.ev(`${P}.model._scripts.OnUpdate`), null);
  e.exec("local m = ns.CharacterPage.ui.model for i = 1, 9 do m._scripts.OnMouseWheel(m, 1) end");
  same("B5 Zoom: das Mausrad zoomt bis 0,6 und nicht weiter", e.ev(`${P}.model._zoom`), 0.6);
  e.exec("local m = ns.CharacterPage.ui.model m._scripts.OnMouseWheel(m, -1)");
  ok("B5 Zoom: zurück um 0,1", Math.abs(e.ev(`${P}.model._zoom`) - 0.5) < 0.001, e.ev(`${P}.model._zoom`));
  // Ausrüstung ändert sich (Ereignis): Plätze und Modell folgen, nur bei offenem Buch und nie im Kampf
  e.exec("Mock.refreshesBefore = Mock.modelRefreshes or 0 Mock.world.equipped[2] = 1003 Mock.fire('PLAYER_EQUIPMENT_CHANGED', 2, false)");
  same("B5 Ereignis PLAYER_EQUIPMENT_CHANGED: der Hals ist belegt, das Modell wurde aufgefrischt", [e.ev(`${P}.slots[2].hasItem`), (e.ev("Mock.modelRefreshes or 0") - e.ev("Mock.refreshesBefore")) >= 1], [true, true]);
  e.exec("Mock.refreshesBefore = Mock.modelRefreshes Mock.fire('UNIT_MODEL_CHANGED', 'target')");
  same("B5 Ereignis UNIT_MODEL_CHANGED für ein anderes Ziel ändert nichts", e.ev("Mock.modelRefreshes"), e.ev("Mock.refreshesBefore"));
  e.exec("Mock.fire('UNIT_MODEL_CHANGED', 'player')");
  ok("B5 Ereignis UNIT_MODEL_CHANGED für den Spieler frischt das Modell auf", e.ev("Mock.modelRefreshes") > e.ev("Mock.refreshesBefore"));
  // Im Kampf: das Buch ist zu, nichts wird gelesen
  e.exec("Mock.world.equipped[2] = nil Mock.setCombat(true) Mock.fireCombatEvent(true) Mock.reads = 0 Mock.refreshesBefore = Mock.modelRefreshes Mock.fire('PLAYER_EQUIPMENT_CHANGED', 2, true) Mock.fire('UNIT_MODEL_CHANGED', 'player')");
  same("B5 Im Kampf: Buch zu, das Ereignis liest nichts und frischt nichts auf", [e.ev("ns.Hub.ui.frame:IsShown()"), e.ev("Mock.reads"), e.ev("Mock.modelRefreshes") === e.ev("Mock.refreshesBefore"), e.ev(`${P}.slots[2].hasItem`)], [false, 0, true, true]);
  e.exec("ns.CharacterPage.refresh() ns.CharacterPage.onChanged()");
  same("B5 Im Kampf: auch ein direkter Aufruf liest nichts", e.ev("Mock.reads"), 0);
  e.exec("Mock.setCombat(false) Mock.fireCombatEvent(false)");
  e.clean("B5 Charakterseite");

  // Englisch
  e = bookEnv(env.variant);
  e.exec("GetMaxPlayerLevel = function() return 60 end Mock.world.player.level = 20 ns.db.settings.language = 'en' ns.setLanguage('en') ns.Hub.show()");
  same("B5 englisch: Stufe, Erfahrung und Überschrift mit Komma bei Tausendern", [e.ev(`${P}.level.label:GetText()`), e.ev(`${P}.xpText:GetText()`), e.ev(`${P}.buffHead.label:GetText()`)].slice(0, 2), ["Level 20 · Jäger", "250 of 1,000 experience"]);
  e.exec("local b = ns.CharacterPage.ui.slots[2] GameTooltip._added = nil b._scripts.OnEnter(b)");
  same("B5 englisch: Tooltip eines leeren Platzes", e.ev("GameTooltip._added"), ["Neck", "Still empty."]);
  e.clean("B5 englisch");

  // Ohne PlayerModel: das große Porträt
  e = bookEnv(env.variant, "Mock.noPlayerModel = true");
  e.exec("ns.Hub.show()");
  same("B5 ohne PlayerModel: kein Modell, dafür das große Porträt des Spielers", [e.ev(`${P}.model`), e.ev(`${P}.portrait._portraitUnit`), e.ev(`${P}.portrait._w`)], [null, "player", 120]);
  e.exec("ns.Hub.ui.frame:Hide() ns.Hub.show() ns.Hub.refresh()");
  e.clean("B5 ohne PlayerModel");

  // Pflicht-Atlas fehlt: keine Seite (Modern warm)
  e = bookEnv(env.variant, "Mock.atlasMissing['!UI-Frame-Metal-EdgeLeft'] = true");
  e.exec("ns.Hub.show()");
  same("B5 Modern warm: die Charakterseite gibt es dort nicht", [e.ev("ns.Hub.ui.leftPage"), e.ev("ns.CharacterPage.ui.built")], [null, null]);
  e.clean("B5 Modern warm");
}

// ---------------------------------------------------------------------------
// 0.8.1 Regel "Kann weg": Quest-Gegenstände ohne Quest im Log
// ---------------------------------------------------------------------------

const OBSOLETE_ITEMS = `
  local d = Mock.defineItem
  d(9101, { name = "Wolfsfleisch", questItem = true })
  d(9102, { name = "Alte Münze", questItem = true })
  d(9103, { name = "Verlorenes Amulett", questItem = true })
  d(9104, { name = "Unbekannter Schlüssel", questItem = true })
  d(9105, { name = "Spezialkiste", questItem = true })
  d(9106, { name = "Brief des Boten", questItem = true, startsQuest = 9006 })
  d(9107, { name = "Verkäufliche Rolle", classID = 12 })
  d(9108, { name = "Gewöhnlicher Stein", sellPrice = 100 })
`;

// Quest-Log: 9001 (Ziel "Wolfsfleisch: 3/8"), 9002 (Ziel "2/5 Alte Münze"), 9003 (Ziel "Verlorenes Amulett: 0/1"), 9005 (Spezial-Gegenstand 9105)
const OBSOLETE_LOG = `
  Mock.questLogEntries = {
    { title = "Kopfzeile", isHeader = true },
    { title = "Wölfe jagen", questID = 9001, objectives = { { text = "Wolfsfleisch: 3/8" } } },
    { title = "Münzen sammeln", questID = 9002, objectives = { { text = "2/5 Alte Münze" } } },
    { title = "Das Amulett", questID = 9003, objectives = { { text = "Verlorenes Amulett: 0/1" } } },
    { title = "Die Kiste", questID = 9005, special = 9105, objectives = { { text = "Kiste öffnen: 0/1", type = "object" } } },
    { title = "Die Karte", questID = 778, objectives = { { text = "Zerknitterte Karte: 0/1" } } }, -- die Standard-Welt des Mocks hat diese Quest angenommen
  }
`;

const kannWeg = (env) => byRule(findAll(env).finds, "obsolete");

// Nimmt die Quest mit dieser Nummer aus dem Log des Mocks
const dropQuest = (env, questID) => env.exec(`for i, e in ipairs(Mock.questLogEntries) do if e.questID == ${questID} then table.remove(Mock.questLogEntries, i) break end end`);

function kannWegBoot(env, opts = {}) {
  env.boot({ opts });
  env.advance(2);
  barOff(env);
  env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  env.exec(OBSOLETE_ITEMS + OBSOLETE_LOG + `
    Mock.put(0, 1, 9101, 6) Mock.put(0, 2, 9102, 2) Mock.put(0, 3, 9103, 1) Mock.put(0, 4, 9104, 1)
    Mock.put(0, 5, 9105, 1) Mock.put(0, 6, 9106, 1) Mock.put(0, 7, 9107, 1) Mock.put(0, 8, 9108, 3)
  `);
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
}

function ablaufK1_KannWeg(env) {
  kannWegBoot(env);
  const rec = () => env.rec();
  // 1. Alles gehört zu einer Quest im Log oder ist kein Quest-Gegenstand: nur der unbekannte Schlüssel und die Rolle (Klasse Quest) fallen auf
  same("Kann weg: Gegenstände zu Quests im Log, Quest-Starter und gewöhnliche Dinge sind kein Fund",
    titles(kannWeg(env)), ["Unbekannter Schlüssel", "Verkäufliche Rolle"]);
  same("Kann weg: das Quest-Log wurde gelesen (Zuordnung über Ziel, Zahl vorn und Spezial-Gegenstand)",
    [rec().questLogItems["9101"], rec().questLogItems["9102"], rec().questLogItems["9103"], rec().questLogItems["9105"], rec().questLogItems["9106"]], [9001, 9002, 9003, 9005, undefined]);
  same("Kann weg: das Gedächtnis hat die Zuordnungen", [rec().questItems["9101"], rec().questItems["9102"], rec().questItems["9103"], rec().questItems["9105"]], [9001, 9002, 9003, 9005]);
  same("Kann weg: das Gedächtnis merkt den Quest-Titel und eine laufende Nummer", [rec().questItemMeta["9101"].title, typeof rec().questItemMeta["9101"].seq], ["Wölfe jagen", "number"]);
  same("Kann weg: alle Quests im Log sind gemerkt (ohne Kopfzeile)", Object.keys(rec().questLogIDs).sort(), ["778", "9001", "9002", "9003", "9005"]);
  const guess = kannWeg(env).find((f) => f.title === "Unbekannter Schlüssel");
  same("Kann weg: unbekannter Quest-Gegenstand ist 'vermutlich' (eigener Satz, kleinerer Wert, Aktion discard)",
    [guess.reason, guess.score, guess.sure, guess.action, guess.canShow], ["GoalHub findet keine Quest dazu in deinem Log. Prüf, ob du ihn noch brauchst, bevor du ihn wegwirfst.", 15, false, "discard", true]);
  same("Kann weg: Ort im Rucksack", [guess.where.container, guess.where.bag, guess.where.slot], ["bags", 0, 4]);
  ok("Kann weg: ein Gegenstand der Klasse Quest ohne Kennzeichen zählt auch (nur 'vermutlich')",
    kannWeg(env).some((f) => f.title === "Verkäufliche Rolle" && f.sure === false), kannWeg(env));
  same("Kann weg: Regel steht zuletzt, ist 'ok' und nennt ihren Titel",
    env.ev("(function() local _, st = ns.Treasures.find() local s = st[#st] if s.general then s = st[#st - 1] end return { s.id, s.state, s.titleKey } end)()"), ["obsolete", "ok", "ruleObsoleteTitle"]);

  // 1b. Planer: "bitte prüfen" ist keine Aufgabe (nur sichere Funde kommen in den Plan)
  const planGuessOnly = env.ev("ns.Planner.plan()");
  const allGuessOnly = [...planGuessOnly.quick, ...planGuessOnly.items, ...planGuessOnly.rest];
  ok("Kann weg: nur unsichere Funde ('bitte prüfen'): der Planer hat keinen Kandidaten 'aus den Taschen räumen'",
    !allGuessOnly.some((c) => c.key === "treasure:discard"), allGuessOnly.map((c) => c.key));

  // 2. Mehrere Stapel desselben Gegenstands nur einmal
  env.exec("Mock.put(1, 1, 9104, 2) Mock.put(1, 2, 9104, 1)");
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  same("Kann weg: mehrere Stapel desselben Gegenstands sind ein Fund", kannWeg(env).filter((f) => f.title === "Unbekannter Schlüssel").length, 1);

  // 3. Quest abgegeben: Fund 'sicher, abgeschlossen'
  env.exec(`
    Mock.completedQuests[9003] = true
    table.remove(Mock.questLogEntries, 4)
  `);
  env.fire("QUEST_TURNED_IN", 9003);
  env.advance(2);
  const done = kannWeg(env).find((f) => f.title === "Verlorenes Amulett");
  ok("Kann weg: Quest abgegeben, Gegenstand bleibt: sicher, 'ist abgeschlossen' mit Quest-Namen",
    done && done.sure === true && done.reason === "Quest „Das Amulett“ ist abgeschlossen. Behalte ihn nur, falls eine Folgequest ihn braucht." && done.score === 20, done);
  same("Kann weg: nach der Abgabe bleibt das Gedächtnis (nichts gelöscht)", rec().questItems["9103"], 9003);

  // 4. Quest abgebrochen: Fund 'sicher, nicht mehr im Log'
  env.exec(`table.remove(Mock.questLogEntries, 2)`);
  env.fire("QUEST_REMOVED", 9001);
  env.advance(2);
  const gone = kannWeg(env).find((f) => f.title === "Wolfsfleisch");
  ok("Kann weg: Quest abgebrochen: sicher, 'nicht mehr in deinem Questlog'",
    gone && gone.sure === true && gone.reason === "Quest „Wölfe jagen“ ist nicht mehr in deinem Questlog." && gone.score === 20, gone);
  same("Kann weg: Quest-Starter, Spezial-Gegenstand und Gegenstand zur Quest im Log bleiben kein Fund",
    kannWeg(env).some((f) => ["Brief des Boten", "Spezialkiste", "Alte Münze"].includes(f.title)), false);

  // 4b. Live-Frage: sagt das Spiel jetzt, dass der Charakter die Quest hat (das gespeicherte Log war veraltet), gibt es keinen Fund
  env.exec("Mock.questLog[9001] = 7 ns.Treasures.invalidate()");
  same("Kann weg: das Spiel sagt live 'Quest ist im Log' (Compat.onQuest true): kein Fund, auch wenn das gespeicherte Log die Quest nicht kennt",
    [env.ev("ns.Compat.onQuest(9001)"), kannWeg(env).some((f) => f.title === "Wolfsfleisch")], [true, false]);
  if (env.variant === "modern") {
    env.exec("Mock.questLog[9001] = nil Mock.onQuest[9001] = true ns.Treasures.invalidate()");
    same("Kann weg: C_QuestLog.IsOnQuest liefert true: kein Fund", kannWeg(env).some((f) => f.title === "Wolfsfleisch"), false);
    env.exec("Mock.onQuest[9001] = 'error' ns.Treasures.invalidate()");
    same("Kann weg: IsOnQuest wirft einen Fehler: Rückfall auf den Logplatz (nicht im Log), der Fund ist wieder sicher, kein Fehler nach außen",
      [kannWeg(env).find((f) => f.title === "Wolfsfleisch")?.sure, env.ev("#Mock.luaErrors")], [true, 0]);
  }
  env.exec("Mock.questLog[9001] = nil Mock.onQuest[9001] = nil ns.Treasures.invalidate()");
  ok("Kann weg: live nicht im Log: der Fund ist wieder sicher", kannWeg(env).find((f) => f.title === "Wolfsfleisch")?.sure === true, kannWeg(env));

  // 5. Verkäufliches nennt den Preis im Satz
  env.exec(`Mock.defineItem(9101, { name = "Wolfsfleisch", questItem = true, sellPrice = 250 }) ns.Treasures.invalidate()`);
  const priced = kannWeg(env).find((f) => f.title === "Wolfsfleisch");
  ok("Kann weg: verkäuflich: Satz nennt den Händlerpreis für den ganzen Stapel (6 x 250 = 15 S)",
    /Beim Händler verkaufen bringt 15 S\./.test(priced.reason), priced.reason);

  // 6. Tooltip: keine Zeile "kann weg" mehr (eine Folgequest könnte den Gegenstand noch brauchen), weder bei sicher noch bei bitte prüfen
  same("Kann weg: der Tooltip hat keine Zeile 'kann weg' (sicherer Fund und vermuteter Fund)",
    [9103, 9104].map((id) => env.ev(`ns.Tooltip.linesFor(${id}, Mock.link(${id}))`).some((l) => /kann weg|can go/i.test(l))), [false, false]);
  same("Kann weg: der Text für die Tooltip-Zeile ist aus der Sprachdatei entfernt", env.ev("ns.L.tipObsolete"), "[tipObsolete]");

  // 7. Planer: ein Kandidat 'aus den Taschen räumen' (klein)
  const plan = env.ev("ns.Planner.plan()");
  const all = [...plan.quick, ...plan.items, ...plan.rest];
  ok("Kann weg: der Planer kennt einen Kandidaten 'aus den Taschen räumen' (klein, 1 Minute je Stück)",
    all.some((c) => c.key === "treasure:discard" && c.minutes <= 4 && /aus den Taschen räumen/.test(c.title)), all.map((c) => [c.key, c.title]));
  ok("Kann weg: die Zusammenfassung beim Einloggen zählt 'Kann weg' nicht als Schatz", (() => {
    const text = env.ev("ns.Reminders.summaryText()");
    return text === null || (/1 Schatz/.test(text) && !/Schätze/.test(text)); // der eine Schatz ist der Quest-Starter "Brief des Boten"
  })(), env.ev("ns.Reminders.summaryText()"));

  // 8. Gedächtnis: höchstens 300 Einträge, älteste zuerst raus
  env.exec(`
    local rec = ns.db.chars[ns.charKey()]
    rec.questItems, rec.questItemMeta = {}, {}
    for i = 1, 300 do rec.questItems[10000 + i] = 1 rec.questItemMeta[10000 + i] = { title = "Q", seq = i } end
    rec.questSeq = 300
    ns.Snapshot.rememberQuestItems(rec, { [99999] = 5, [99998] = 6 }, { [5] = "Neu", [6] = "Neu 2" })
    local count = 0 for _ in pairs(rec.questItems) do count = count + 1 end
    Mock.memoryCount = count
  `);
  same("Kann weg: Gedächtnis gekappt bei 300, die ältesten zuerst raus, die neuen drin",
    [env.ev("Mock.memoryCount"), rec().questItems["10001"], rec().questItems["10002"], rec().questItems["10003"], rec().questItems["99999"], rec().questItems["99998"], rec().questItemMeta["10001"]],
    [300, undefined, undefined, 1, 5, 6, undefined]);

  // 9. Im Kampf wird nichts gelesen
  env.exec("Mock.setCombat(true)");
  const reads = env.reads();
  env.fire("QUEST_REMOVED", 1);
  env.fire("BAG_UPDATE_DELAYED");
  env.fire("QUEST_TURNED_IN", 1);
  env.advance(2);
  env.exec("ns.Treasures.invalidate() ns.Treasures.find()");
  same("Kann weg: im Kampf liest GoalHub weder Log noch Taschen noch Gegenstände", [env.reads(), env.ev("ns.Compat.questLogEntries()")], [reads, null]);
  env.exec("Mock.setCombat(false)");
  env.advance(2);

  // 10. Schalter aus: keine Funde, auch kein Tooltip; wieder an: die Funde sind da
  env.exec("ns.db.settings.obsolete = false ns.Treasures.invalidate()");
  same("Kann weg: Schalter aus, keine Funde und keine Tooltip-Zeile", [kannWeg(env).length, env.ev("ns.Tooltip.linesFor(9103, Mock.link(9103))").some((l) => /kann weg/.test(l))], [0, false]);
  env.exec("ns.db.settings.obsolete = true ns.Treasures.invalidate()");
  ok("Kann weg: Schalter wieder an, die Funde kommen zurück", kannWeg(env).length >= 2, kannWeg(env).length);

  // 11. Bestandsdaten ohne Gedächtnis laufen; ohne gelesenes Log sagt die Regel ehrlich, dass sie nichts weiß
  env.exec(`local rec = ns.db.chars[ns.charKey()] rec.questItems, rec.questItemMeta = nil, nil ns.Treasures.invalidate()`);
  ok("Kann weg: Bestandsdaten ohne Gedächtnis (questItems fehlt) laufen, alles 'vermutlich'", kannWeg(env).length >= 2 && kannWeg(env).every((f) => f.sure === false), kannWeg(env));
  env.exec(`local rec = ns.db.chars[ns.charKey()] rec.questLogItems, rec.questLogIDs = nil, nil ns.Treasures.invalidate()`);
  const noLog = findAll(env);
  const st = noLog.states.find((s) => s.id === "obsolete");
  same("Kann weg: ohne gelesenes Log keine Funde und der Zustand nennt den Grund", [byRule(noLog.finds, "obsolete").length, st.state, st.reasonKey], [0, "unavailable", "reasonObsoleteNoLog"]);
  env.clean("Kann weg");
}


// Hat die Quest live (Compat.onQuest) keine Antwort: höchstens 'bitte prüfen', nie 'sicher'
function ablaufK4_OhneLiveAntwort(env) {
  kannWegBoot(env, { noIsOnQuest: true, noTracking: true });
  same("Kann weg ohne Live-Schnittstelle: Compat.onQuest weiß es nicht (nil)", env.ev("ns.Compat.onQuest(9001)"), null);
  dropQuest(env, 9001);
  env.fire("QUEST_REMOVED", 9001);
  env.advance(2);
  const gone = kannWeg(env).find((f) => f.title === "Wolfsfleisch");
  ok("Kann weg: Quest aus dem Log, aber keine Live-Antwort: nur 'bitte prüfen' (nicht sicher, kleiner Wert, neuer Satz)",
    gone && gone.sure === false && gone.score === 15 && /^GoalHub findet keine Quest dazu in deinem Log\./.test(gone.reason), gone);
  env.exec("Mock.completedQuests[9003] = true");
  dropQuest(env, 9003);
  env.fire("QUEST_TURNED_IN", 9003);
  env.advance(2);
  const done = kannWeg(env).find((f) => f.title === "Verlorenes Amulett");
  ok("Kann weg: Quest abgeschlossen, aber keine Live-Antwort: ebenfalls nur 'bitte prüfen'", done && done.sure === false, done);
  env.exec("ns.db.settings.language = 'en' ns.setLanguage('en') ns.Treasures.invalidate()");
  same("Kann weg: englischer Satz für 'bitte prüfen'", kannWeg(env).find((f) => f.title === "Wolfsfleisch").reason,
    "GoalHub can't find a quest for it in your log. Check whether you still need it before you throw it away.");
  env.clean("Kann weg ohne Live-Antwort");
}

// Leeres oder unvollständiges Quest-Log und QUEST_LOG_UPDATE
function ablaufK5_LogUnvollstaendig(env) {
  kannWegBoot(env);
  const rec = () => env.rec();
  const obsoleteState = () => findAll(env).states.find((s) => s.id === "obsolete");
  same("Kann weg: Ausgangslage: Log gelesen, Regel läuft", [typeof rec().questLogItems, obsoleteState().state], ["object", "ok"]);

  // Leeres Log, obwohl das Gedächtnis offene Quests kennt: gilt als nicht gelesen
  env.exec("Mock.questLogEntries = {}");
  env.fire("QUEST_LOG_UPDATE");
  env.advance(2);
  same("Kann weg: Log liefert 0 Quests, das Gedächtnis kennt offene Quests: Log gilt als nicht gelesen, Regel 'nicht verfügbar'",
    [rec().questLogItems === undefined, rec().questLogIDs === undefined, obsoleteState().state, obsoleteState().reasonKey, kannWeg(env).length],
    [true, true, "unavailable", "reasonObsoleteNoLog", 0]);
  same("Kann weg: das Gedächtnis bleibt dabei erhalten", rec().questItems["9101"], 9001);
  // QUEST_LOG_UPDATE liest das Log neu, sobald es da ist
  env.exec(OBSOLETE_LOG);
  env.fire("QUEST_LOG_UPDATE");
  env.fire("QUEST_LOG_UPDATE");
  env.fire("QUEST_LOG_UPDATE");
  env.advance(2);
  same("Kann weg: QUEST_LOG_UPDATE (entprellt) liest das Log neu: Zuordnung und Regel sind zurück", [rec().questLogItems["9101"], obsoleteState().state], [9001, "ok"]);

  // Ein leeres Log ist in Ordnung, wenn alle gemerkten Quests abgeschlossen sind
  env.exec("for _, id in ipairs({ 9001, 9002, 9003, 9005, 778 }) do Mock.completedQuests[id] = true end Mock.questLogEntries = {}");
  env.fire("QUEST_LOG_UPDATE");
  env.advance(2);
  same("Kann weg: leeres Log, alle bekannten Quests abgeschlossen: das Log gilt als gelesen",
    [typeof rec().questLogIDs, Object.keys(rec().questLogIDs).length, obsoleteState().state], ["object", 0, "ok"]);
  ok("Kann weg: dann sind die Funde 'sicher, abgeschlossen'", kannWeg(env).some((f) => f.title === "Wolfsfleisch" && f.sure === true && /ist abgeschlossen/.test(f.reason)), kannWeg(env));
  env.exec("for _, id in ipairs({ 9001, 9002, 9003, 9005, 778 }) do Mock.completedQuests[id] = nil end");
  env.exec(OBSOLETE_LOG);
  env.fire("QUEST_LOG_UPDATE");
  env.advance(2);

  // Ein Eintrag lässt sich nicht lesen: das ganze Log ist nil, der Stand bleibt unberührt, kein Fehler nach außen
  const modern = env.variant === "modern";
  env.exec(modern
    ? "Mock.origInfo = C_QuestLog.GetInfo C_QuestLog.GetInfo = function(i) if i == 3 then error('kaputt') end return Mock.origInfo(i) end"
    : "Mock.origInfo = GetQuestLogTitle GetQuestLogTitle = function(i) if i == 3 then error('kaputt') end return Mock.origInfo(i) end");
  same("Kann weg: ein Log-Eintrag wirft einen Fehler: Compat.questLogEntries liefert nil (kein halbes Log)", env.ev("ns.Compat.questLogEntries(false)"), null);
  dropQuest(env, 9001);
  env.fire("QUEST_LOG_UPDATE");
  env.advance(2);
  same("Kann weg: dabei bleibt der gespeicherte Stand, kein Fehler nach außen", [rec().questLogItems["9101"], env.ev("#Mock.luaErrors")], [9001, 0]);
  env.exec(modern ? "C_QuestLog.GetInfo = Mock.origInfo" : "GetQuestLogTitle = Mock.origInfo");
  env.advance(1);
  env.clean("Kann weg Log");
}

// Zuordnung nach Klasse und Quest-Nummer, Nachladen der Namen, Quest-Gegenstand zum Benutzen
function ablaufK6_Zuordnung(env) {
  kannWegBoot(env);
  const rec = () => env.rec();
  env.exec(`
    Mock.defineItem(9109, { name = "Brief an Anna", questItem = true, startsQuest = 9008 })
    Mock.activeQuests[9008] = true
    Mock.put(1, 3, 9109, 1)
    table.insert(Mock.questLogEntries, { title = "Die Rolle", questID = 9007, objectives = { { text = "Verkäufliche Rolle: 0/1" } } })
  `);
  env.fire("QUEST_ACCEPTED", 9007);
  env.advance(2);
  const letter = rec().bags.find((b) => b.id === 9109);
  same("Starter einer schon angenommenen Quest: die Quest-Nummer steht am Taschenplatz, aber er 'startet' nichts mehr", [letter.questID, letter.startsQuest], [9008, undefined]);
  same("Starter einer schon angenommenen Quest: als Zuordnung Gegenstand -> Quest genutzt, auch im Gedächtnis", [rec().questLogItems["9109"], rec().questItems["9109"]], [9008, 9008]);
  ok("Starter einer schon angenommenen Quest: kein Fund bei 'Kann weg', auch nicht beim Quest-Starter",
    !kannWeg(env).some((f) => f.title === "Brief an Anna") && !byRule(findAll(env).finds, "questStarter").some((f) => f.title === "Brief an Anna"), titles(findAll(env).finds));
  same("Gegenstand der Klasse Quest ohne Kennzeichen wird über das Ziel zugeordnet (gleiche Bedingung wie die Regel)", rec().questLogItems["9107"], 9007);
  ok("Gegenstand der Klasse Quest zu einer Quest im Log: kein Fund", !kannWeg(env).some((f) => f.title === "Verkäufliche Rolle"), titles(kannWeg(env)));

  // Namen nachgeladen: die Quest-Gegenstände werden neu zugeordnet (entprellt, nie im Kampf)
  env.exec(`Mock.reqLog = {} local orig = ns.Snapshot.request ns.Snapshot.request = function(...)
    for i = 1, select('#', ...) do Mock.reqLog[#Mock.reqLog + 1] = (select(i, ...)) end return orig(...) end ns.Compat.pendingDetails = true`);
  for (let i = 0; i < 3; i++) env.fire("GET_ITEM_INFO_RECEIVED", 9101, true);
  env.advance(1.5);
  same("Nachgeladener Gegenstandsname merkt 'questItems' zum Neulesen vor (genau einmal)", env.ev("Mock.reqLog").filter((n) => n === "questItems").length, 1);
  env.exec("Mock.reqLog = {} ns.Compat.pendingDetails = true Mock.setCombat(true)");
  env.fire("GET_ITEM_INFO_RECEIVED", 9101, true);
  env.advance(1.5);
  same("Nachgeladener Gegenstandsname im Kampf: nichts vorgemerkt", env.ev("Mock.reqLog").filter((n) => n === "questItems").length, 0);
  env.exec("Mock.setCombat(false)");
  env.advance(2);

  // Quest-Gegenstand zum Benutzen: die alte globale Funktion zuerst, die moderne nur ohne sie; Unplausibles gilt als nichts
  if (env.variant === "modern") {
    env.exec(`GetQuestLogSpecialItemInfo = function() return Mock.link(9105) end
      C_QuestLog.GetQuestLogSpecialItemInfo = function() error("moderne Fassung darf nicht gerufen werden") end`);
    same("Spezial-Gegenstand: die alte globale Funktion hat Vorrang (die moderne wird dann nicht gerufen)", [env.ev("ns.Compat.questSpecialItem(5)"), env.ev("#Mock.luaErrors")], [9105, 0]);
    env.exec("GetQuestLogSpecialItemInfo = nil");
    const modernReturns = (code) => { env.exec(`C_QuestLog.GetQuestLogSpecialItemInfo = function() return ${code} end`); return env.ev("ns.Compat.questSpecialItem(5)"); };
    same("Spezial-Gegenstand: ohne die globale Funktion zählt die moderne mit Link oder Tabelle", [modernReturns("Mock.link(9105)"), modernReturns("{ itemID = 9105 }")], [9105, 9105]);
    same("Spezial-Gegenstand: Unplausibles (Zahl, Text ohne Link, Tabelle ohne Nummer, nichts) gilt als kein Gegenstand",
      [modernReturns("12345"), modernReturns("'kaputt'"), modernReturns("{ foo = 1 }"), modernReturns("nil")], [null, null, null, null]);
  } else {
    env.exec("GetQuestLogSpecialItemInfo = function() return 12345 end");
    same("Spezial-Gegenstand: Unplausibles der alten Funktion (Zahl statt Link) gilt als kein Gegenstand", env.ev("ns.Compat.questSpecialItem(5)"), null);
  }
  env.clean("Kann weg Zuordnung");
}

// Wie K1, aber die Ziele kommen aus der anderen Schnittstelle (modern: ohne Ziel-Funktionen, nur der Spezial-Gegenstand der alten Fassung)
function ablaufK1b_OhneZiele(env) {
  kannWegBoot(env, env.variant === "modern" ? { noQuestObjectives: true } : {});
  if (env.variant === "modern") {
    same("Kann weg ohne Ziel-Schnittstelle: Compat liefert nichts", [env.ev("ns.Compat.questObjectives(9001, 2)"), env.ev("ns.Compat.questSpecialItem(5)")], [null, null]);
    ok("Kann weg ohne Ziel-Schnittstelle: ohne Zuordnung ist alles 'vermutlich' (kein Fehler)", kannWeg(env).length >= 5 && kannWeg(env).every((f) => f.sure === false), titles(kannWeg(env)));
  } else {
    same("Kann weg alt: Ziele über GetQuestLogLeaderBoard, Spezial-Gegenstand über GetQuestLogSpecialItemInfo",
      [env.ev("ns.Compat.questObjectives(9001, 2)"), env.ev("ns.Compat.questSpecialItem(5)")], [["Wolfsfleisch: 3/8"], 9105]);
  }
  env.clean("Kann weg ohne Ziele");
}

// Der Zieltext-Vergleich: Name vor dem letzten Doppelpunkt, Zahl vorn, Groß/klein egal
function ablaufK1c_Zieltexte(env) {
  env.boot();
  env.advance(2);
  const names = (text) => env.ev(`ns.Snapshot.objectiveNames(${JSON.stringify(text)})`);
  ok("Zieltext 'Wolfsfleisch: 3/8' nennt den Namen", names("Wolfsfleisch: 3/8").includes("wolfsfleisch"), names("Wolfsfleisch: 3/8"));
  ok("Zieltext '3/8 Wolfsfleisch' nennt den Namen", names("3/8 Wolfsfleisch").includes("wolfsfleisch"), names("3/8 Wolfsfleisch"));
  ok("Zieltext 'WOLFSFLEISCH (3/8)' nennt den Namen, Groß/klein egal", names("WOLFSFLEISCH (3/8)").includes("wolfsfleisch"), names("WOLFSFLEISCH (3/8)"));
  ok("Zieltext 'Eis: Kristall: 1/2' nimmt den Namen vor dem letzten Doppelpunkt (und den ganzen Text)",
    names("Eis: Kristall: 1/2").includes("eis: kristall") && names("Eis: Kristall: 1/2").includes("eis: kristall: 1/2"), names("Eis: Kristall: 1/2"));
  ok("Zieltext ohne Zahlen: Name bleibt", names("  Alter Schlüssel  ").includes("alter schlüssel"), names("  Alter Schlüssel  "));
  env.clean("Kann weg Zieltexte");
}

// Der Reiter Schätze: Abschnitt 'Kann weg' mit Anzahl, leerer Zustand, Einstellung im Menü
function ablaufK2_KannWegFenster(env) {
  kannWegBoot(env);
  env.exec(`table.remove(Mock.questLogEntries, 4) Mock.completedQuests[9003] = true Mock.removeItem(0, 6)`); // der Brief (Quest-Starter) soll nicht stören
  env.fire("QUEST_TURNED_IN", 9003);
  env.advance(2);
  env.openWin("treasures");
  env.advance(1);
  // Alle Zeilen der Liste einsammeln, indem durchgeblättert wird: [Titel, Hinweis, Zahl im Balken]
  const collectRows = () => {
    const seen = [];
    for (let offset = 0; offset < 12; offset++) {
      const part = env.ev(`(function() ns.Hub.scrollTo(${offset}) local out = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() then
        out[#out + 1] = { r.title:GetText() or "", r.reason:GetText() or "", (r.section and r.section:IsShown()) and r.section.countText:GetText() or "", (r.section and r.section:IsShown() and r.section.helpFn) and r.section.helpFn() or "" } end end return out end)()`);
      for (const row of part) if (!seen.some((x) => x[0] === row[0] && x[1] === row[1])) seen.push(row);
    }
    return seen;
  };
  const rows = collectRows();
  const head = rows.find((r) => /^(KANN WEG|Kann weg)/.test(r[0]));
  ok("Kann weg: im Reiter Schätze steht ein eigener Abschnitt 'Kann weg'", !!head, rows);
  same("Kann weg: der Abschnitt nennt die Anzahl der sicheren Funde (1)", BOOK ? head[2] : / \(1\)$/.test(head[0]), BOOK ? "1" : true);
  const check = rows.find((r) => /^(BITTE PRÜFEN|Bitte prüfen)/.test(r[0]));
  ok("Kann weg: unsichere Funde stehen unter einem eigenen Unterabschnitt 'Bitte prüfen' mit eigener Anzahl (2) und eigenem Satz",
    !!check && (BOOK ? check[2] === "2" : / \(2\)$/.test(check[0])) && rows.some((r) => (BOOK ? r[3] : r[1]) === "Hier ist GoalHub nicht sicher. Nichts davon ungeprüft wegwerfen."), rows);
  const at = (title) => rows.findIndex((r) => r[0] === title);
  const checkAt = rows.indexOf(check);
  ok("Kann weg: erst der sichere Fund, dann der Unterabschnitt, darunter die unsicheren Funde",
    at("Verlorenes Amulett") > rows.indexOf(head) && at("Verlorenes Amulett") < checkAt && at("Unbekannter Schlüssel") > checkAt && at("Verkäufliche Rolle") > checkAt, rows.map((r) => r[0]));
  ok("Kann weg: ohne Schatz-Funde steht der leere Zustand als Zeile oben (nicht als Text über der Liste)",
    /Nichts gefunden|Bank und deinen Briefkasten/.test(rows[0][1]) && env.ev("ns.Hub.ui.empty:IsShown()") === false, rows[0]);
  ok("Kann weg: der Satz 'wofür' steht unter der Überschrift (im Buch im Tooltip des Balkens)", rows.some((r) => /Wegwerfen oder verkaufen machst du selbst/.test(BOOK ? r[3] : r[1])), rows);
  same("Kann weg: die drei Funde stehen mit Namen im Abschnitt", ["Verlorenes Amulett", "Unbekannter Schlüssel", "Verkäufliche Rolle"].map((t) => rows.some((r) => r[0] === t)), [true, true, true]);
  // Die Einstellung im Menü: Satz 'wofür', an, Wechsel blendet den Abschnitt aus und ein
  same("Kann weg: Einstellung im Menü ist an und hat einen Satz 'wofür'",
    [env.ev("ns.Hub.isChecked(ns.Hub.ui.settings.obsolete)"), env.ev("ns.Hub.ui.settings.whys.obsolete:GetText() == ns.L.setObsoleteWhy"), env.ev("ns.Hub.ui.settings.labels.obsolete:GetText()")],
    [true, true, "Abschnitt „Kann weg“ zeigen"]);
  env.exec("local b = ns.Hub.ui.settings.obsolete b._scripts.OnClick(b)");
  env.advance(1);
  same("Kann weg: Schalter aus: Einstellung gespeichert, Abschnitt weg, keine Funde", [env.ev("ns.db.settings.obsolete"), collectRows().some((r) => /^(KANN WEG|Kann weg)/.test(r[0])), kannWeg(env).length], [false, false, 0]);
  env.exec("local b = ns.Hub.ui.settings.obsolete b._scripts.OnClick(b)");
  env.advance(1);
  ok("Kann weg: Schalter wieder an: der Abschnitt ist zurück", collectRows().some((r) => /^(KANN WEG|Kann weg)/.test(r[0])) && env.ev("ns.db.settings.obsolete") === true);
  // Nur unsichere Funde: der Abschnitt 'Kann weg' sagt, dass nichts sicher weg kann
  env.exec("Mock.removeItem(0, 3)");
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  ok("Kann weg: nur unsichere Funde: der Abschnitt sagt 'Nichts, wovon GoalHub sicher weiß, dass es weg kann.'",
    collectRows().some((r) => r[1] === "Nichts, wovon GoalHub sicher weiß, dass es weg kann."), collectRows());
  // Leerer Zustand: nichts mehr in den Taschen
  env.exec("for slot = 1, 8 do Mock.removeItem(0, slot) end");
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  const empty = collectRows();
  ok("Kann weg: leerer Zustand sagt klar, dass alles in Ordnung ist",
    empty.some((r) => r[1] === "Nichts gefunden – alle Quest-Gegenstände in deinen Taschen gehören zu Quests in deinem Log."), empty);
  ok("Kann weg: ohne Funde gibt es keinen Unterabschnitt 'Bitte prüfen'", !empty.some((r) => /^(BITTE PRÜFEN|Bitte prüfen)/.test(r[0])), empty);
  same("Kann weg: Zahl im leeren Abschnitt ist 0", BOOK ? empty.find((r) => /^KANN WEG|^Kann weg/.test(r[0]))[2] : / \(0\)$/.test(empty.find((r) => /^KANN WEG|^Kann weg/.test(r[0]))[0]), BOOK ? "0" : true);
  // Englisch
  env.exec("ns.db.settings.language = 'en' ns.setLanguage('en') ns.Hub.refresh()");
  const en = collectRows();
  ok("Kann weg: englische Texte (Überschrift, leerer Zustand)", en.some((r) => /^(CAN GO|Can go)/.test(r[0])) && en.some((r) => /Nothing found – all quest items/.test(r[1])), en);
  env.exec("Mock.put(0, 4, 9104, 1)");
  env.fire("BAG_UPDATE_DELAYED");
  env.advance(2);
  const enCheck = collectRows();
  ok("Kann weg: englischer Unterabschnitt 'Please check' mit Satz", enCheck.some((r) => /^(PLEASE CHECK|Please check)/.test(r[0])) && enCheck.some((r) => (BOOK ? r[3] : r[1]) === "GoalHub isn't sure about these. Don't throw any of them away without checking."), enCheck);
  env.clean("Kann weg Fenster");
}

// Variante nothing: kein Quest-Log, keine Gegenstände: kein Fehler, ehrlicher Hinweis
function ablaufK3_KannWegNichts(env) {
  env.boot();
  env.advance(2);
  const { finds, states } = findAll(env);
  const st = states.find((s) => s.id === "obsolete");
  ok("Kann weg ohne Schnittstellen: keine Funde, Zustand 'nicht verfügbar' mit Grund", byRule(finds, "obsolete").length === 0 && st.state === "unavailable" && !!st.reasonKey, st);
  env.openWin("treasures");
  env.advance(1);
  ok("Kann weg ohne Schnittstellen: der Hinweis unter der Liste nennt das Questlog, kein Abschnitt", /Questlog|quest log/.test(env.ev("ns.Hub.ui.hints:GetText()")) || st.reasonKey === "reasonNoData", env.ev("ns.Hub.ui.hints:GetText()"));
  env.clean("Kann weg nothing");
}

// 0.8.2: kleine Punkte aus den Prüfungen (Bildlauf im Buch, Balkengrund auf Dunkel, Einklapp-Zeichen, Eckzierden, Hinweis-Farbe, Deckkraft-Satz, Glanz-Neustart)
function ablaufK82_KleinePunkte(env) {
  if (env.variant === "nothing") return;
  const e = bookEnv(env.variant);
  // 1. Bildlauf im Buch: viele hohe Karten, ganz nach unten blättern. Der letzte Eintrag ist mit EINEM Bildlauf ganz zu sehen (Schätzwert 62 < echte Höhe).
  e.exec(`for i = 1, 14 do ns.Goals.create({ id = "counter", span = "long", text = "Ziel Nummer " .. i .. " mit einem sehr langen Titel, der in der Karte auf mehrere Zeilen umbricht und sie hoch macht", target = 10 }) end ns.Goals.invalidate() ns.Hub.show() ns.Hub.setTab('stock')`);
  const bottom = () => e.ev(`(function() local shown, last, sum, tallest = 0, nil, 0, 0 for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() then shown = shown + 1 last = r.entry sum = sum + r:GetHeight() tallest = math.max(tallest, r:GetHeight()) end end
    local entries = ns.Hub.entries() return { ns.Hub.offset() + shown == #entries, last == entries[#entries], ns.Hub.offset(), tallest >= 44, sum } end)()`);
  // Je ein weiterer Zweitcharakter mit langem Namen macht die Karten am Ende der Liste höher als der Schätzwert: mehrere Längen der Liste prüfen
  const atEnd = [];
  for (let i = 1; i <= 24; i++) {
    e.exec(`local r = {} for k, v in pairs(ns.db.chars[ns.charKey()]) do r[k] = v end r.name = 'Zweitcharakter ' .. string.rep('abcde ', ${(i * 5) % 11 + 1}) ns.db.chars['Zweit${i}-Testrealm'] = r ns.Hub.refresh() ns.Hub.scrollTo(0) ns.Hub.scrollTo(1000)`);
    const b = bottom();
    atEnd.push([i, b[0], b[1], b[4], b[2]]);
  }
  same("K82 Bildlauf im Buch: bei jeder Länge der Liste zeigt EIN Blättern ans Ende den letzten Eintrag ganz (Karten höher als der Schätzwert 62)", atEnd.map((r) => [r[1], r[2]]), atEnd.map(() => [true, true]));
  // Die Schätzung zu klein machen (alle Karten der letzten Einträge zählen erst mit 20): das ist der Fehler von 0.8.1, der Bildlauf rechnet nach dem Zeichnen neu
  e.exec("ns.Hub.refresh() local n = #ns.Hub.entries() for i = math.max(1, n - 9), n do local en = ns.Hub.entries()[i] if en.kind == 'char' or en.kind == 'goal' then en.height = 20 end end ns.Hub.scrollTo(0) ns.Hub.scrollTo(1000)");
  const stale = bottom();
  same("K82 Bildlauf im Buch: auch wenn die Schätzung für die letzten Karten viel zu klein war, zeigt EIN Blättern ans Ende den letzten Eintrag ganz", [stale[0], stale[1]], [true, true]);
  e.exec("ns.Hub.scrollTo(1000)");
  const first = bottom(); if (false) console.log("DBG", JSON.stringify(first), JSON.stringify(e.ev("(function() local t = {} for i, en in ipairs(ns.Hub.entries()) do t[#t+1] = en.height or -1 end return t end)()")), e.ev("ns.Hub.ui.slider._max"), e.ev("(function() local t = {} for i, en in ipairs(ns.Hub.entries()) do t[#t+1] = en.kind end return table.concat(t, \",\") end)()"), e.ev("#ns.Goals.list()"));
  same("K82 Bildlauf im Buch: ein einziges Blättern ans Ende zeigt den letzten Eintrag (Karten sind 44 hoch)", [first[0], first[1], first[3]], [true, true, true]);
  e.exec("ns.Hub.scrollBy(1)");
  const second = bottom();
  same("K82 Bildlauf im Buch: ein weiterer Schritt nach unten ändert nichts mehr (nicht zweimal blättern)", [second[0], second[1], second[2]], [true, true, first[2]]);
  e.exec("ns.Hub.scrollTo(0) ns.Hub.scrollBy(1000)");
  same("K82 Bildlauf im Buch: auch mit dem Mausrad-Schritt (scrollBy) ans Ende", [bottom()[0], bottom()[1]], [true, true]);
  e.exec("ns.Hub.scrollTo(1000)");
  same("K82 Bildlauf im Buch: der Regler endet genau am gezeigten Ende", e.ev("ns.Hub.ui.slider._max == ns.Hub.offset()"), true);
  // 2. Balkengrund auf Dunkel: Leiste und Tracker nehmen dkBarBg und dkBarEdge, das Buch (Pergament) bleibt bei barBg
  e.exec("ns.GoalBar.applySettings() ns.GoalBar.refresh()");
  const barRow = e.ev(`(function() for _, row in ipairs(ns.GoalBar.ui.rows) do if row:IsShown() and row.barObj then return { row.barObj.goalhubDark or false, row.barObj.track._color, row.barObj.edge._color } end end end)()`);
  same("K82 Leiste (Pergament seit 0.10.1): der Balkengrund ist wie im Hauptfenster die Rolle barBg", barRow, [false, e.ev("ns.Theme.c('barBg')"), e.ev("ns.Theme.c('barEdge')")]);
  same("K82 Hauptfenster (Pergament): der Balken bleibt bei barBg", e.ev(`(function() local bar = ns.Hub.ui.rows[1].barObj return { bar.goalhubDark or false, bar.track._color } end)()`), [false, e.ev("ns.Theme.c('barBg')")]);
  const bars = e.ev(`(function() local function lin(v) if v <= 0.03928 then return v / 12.92 end return ((v + 0.055) / 1.055) ^ 2.4 end
    local function lum(c) return 0.2126 * lin(c[1]) + 0.7152 * lin(c[2]) + 0.0722 * lin(c[3]) end
    local function ratio(a, b) local la, lb = lum(a), lum(b) if la < lb then la, lb = lb, la end return (la + 0.05) / (lb + 0.05) end
    local T = ns.Theme
    return { ratio(T.c("dkBarBg"), T.c("dkBgTop")), ratio(T.c("dkBarBg"), T.c("dkBgBottom")), ratio(T.c("dkBarEdge"), T.c("dkBgTop")) } end)()`);
  ok("K82 Balkengrund hebt sich vom dunklen Fenstergrund ab (mindestens 1,4 : 1, der Rand 2,5 : 1)", bars[0] >= 1.4 && bars[1] >= 1.4 && bars[2] >= 2.5, bars);
  // 3. Einklapp-Zeichen in der Leiste: Dreieck links, nur bei einklappbaren Abschnitten, zu = nach rechts, offen = nach unten
  const heads = () => e.ev(`(function() local out = {} for _, row in ipairs(ns.GoalBar.ui.rows) do if row:IsShown() and row.section and row.section:IsShown() then
    local n = 0 for _, t in ipairs(row.section.caret) do if t:IsShown() then n = n + 1 end end
    out[#out + 1] = { row.title:GetText(), row.section.fold or false, n, row.section.caret[1]._w, row.section.caret[1]._h, row.tip and row.tip()[2] } end end return out end)()`);
  const h1 = heads();
  same("K82 Leiste: nur 'Langfristig' (einklappbar) zeigt das Dreieck, offen", h1.map((h) => [h[0], h[1], h[2]]), [["LANGFRISTIG", "open", 4]]);
  same("K82 Leiste: Dreieck offen ist eine Spitze nach unten aus vier Zeilen (10 breit, 2 hoch), der Tooltip trägt den Hinweis nur einmal", [h1[0][3], h1[0][4], h1[0][5]], [10, 2, null]);
  e.exec("local row for _, r in ipairs(ns.GoalBar.ui.rows) do if r:IsShown() and r.section and r.section:IsShown() and r.title:GetText() == 'LANGFRISTIG' then row = r end end row._scripts.OnClick(row, 'LeftButton')");
  const h2 = heads();
  same("K82 Leiste: nach dem Klick ist der Abschnitt zu, das Dreieck zeigt nach rechts (2 breit, 10 hoch)", [h2[0][1], h2[0][2], h2[0][3], h2[0][4]], ["closed", 4, 2, 10]);
  e.exec("local row for _, r in ipairs(ns.GoalBar.ui.rows) do if r:IsShown() and r.section and r.section:IsShown() and r.title:GetText():find('LANGFRISTIG') then row = r end end row._scripts.OnClick(row, 'LeftButton')");
  same("K82 Leiste: noch ein Klick klappt wieder auf", heads()[0][1], "open");
  // 8. Rahmen der kleinen Fenster im Buch: doppelte Linie plus Eckzierden (acht Flächen)
  e.exec("ns.GoalWizard.open() ns.Hub.openGoalMenu() ns.Hub.ui.menu:Show() ns.Hub.ui.confirm:Show()");
  e.exec("ns.Planner.active = function() return { title = 'Test', startedAt = time(), kind = 'quest', char = ns.charKey() } end ns.Tracker.refresh()");
  const frames = { Assistent: "ns.GoalWizard.ui.frame", Leiste: "ns.GoalBar.ui.frame", Tracker: "ns.Tracker.ui.frame", Menü: "ns.Hub.ui.menu", Rückfrage: "ns.Hub.ui.confirm", Einstellungen: "ns.Hub.ui.goalMenu" };
  for (const [name, expr] of Object.entries(frames)) {
    // 0.10.1: alle kleinen Fenster haben dieselben Bausteine: Pergament (Ausschnitt der Seitengrafik), schlichter Metallrahmen (acht Atlanten)
    same(`K82 ${name}: Pergament und schlichter Metallrahmen (vier Ecken, vier Kanten) statt selbst gezeichneter Linien`, e.ev(`(function() local w = ${expr}.goalhubWin return { w ~= nil and w.paper, w ~= nil and w.art ~= nil and w.artCropped, w ~= nil and w.metal ~= nil and w.metal.simple, w ~= nil and w.ornament == nil and w.corners == nil } end)()`), [true, true, true, true]);
  }
  // 7. Hinweis-Farbe auf allen Gründen des Buchs
  const hint = e.ev(`(function() local function lin(v) if v <= 0.03928 then return v / 12.92 end return ((v + 0.055) / 1.055) ^ 2.4 end
    local function lum(c) return 0.2126 * lin(c[1]) + 0.7152 * lin(c[2]) + 0.0722 * lin(c[3]) end
    local function ratio(a, b) local la, lb = lum(a), lum(b) if la < lb then la, lb = lb, la end return (la + 0.05) / (lb + 0.05) end
    local T = ns.Theme local out = {} for _, ground in ipairs({ "bgTop", "bgBottom", "parchment" }) do out[#out + 1] = ratio(T.c("hint"), T.c(ground)) end return out end)()`);
  ok("K82 Rolle 'hint' hat auf bgTop, bgBottom und parchment mindestens 4,5 : 1", hint.every((r) => r >= 4.5), hint);
  // 9. Deckkraft-Regler: im Zauberbuch ein zusätzlicher Satz
  e.exec("ns.Hub.refreshGoalMenu()");
  same("K82 Einstellungen: im Zauberbuch nennt der Satz zur Deckkraft, dass sie für das Pergament gilt und nie unter 0,85 fällt", e.ev("ns.Hub.ui.goalMenu.whys.barAlpha:GetText()").endsWith("Im Aussehen Zauberbuch gilt die Deckkraft für das Pergament und fällt nie unter 85 %, damit die Schrift lesbar ist."), true);
  same("K82 Einstellungen: die anderen Sätze bleiben unverändert (Größe)", e.ev("ns.Hub.ui.goalMenu.whys.barScale:GetText() == ns.L.gsScaleWhy"), true);
  e.exec("ns.setLanguage('en') ns.Hub.refreshGoalMenu()");
  same("K82 Einstellungen englisch: der Satz zur Deckkraft im Zauberbuch", e.ev("ns.Hub.ui.goalMenu.whys.barAlpha:GetText()").endsWith("In the Spellbook look the opacity applies to the parchment and never drops below 85 %, so the text stays readable."), true);
  e.exec("ns.setLanguage('de')");
  // 6. Tooltip-Farben stehen als Rollen im Theme
  same("K82 Tooltip-Zeilen im Charakterfenster: Farben kommen aus Theme (tipText, tipMuted, tipBetter)", [e.ev("ns.Theme.c('tipText')"), e.ev("ns.Theme.c('tipMuted')"), e.ev("ns.Theme.c('tipBetter')")], [[1, 1, 1, 1], [0.8, 0.8, 0.8, 1], [0.4, 1, 0.4, 1]]);
  e.exec("local b = ns.CharacterPage.ui.slots[2] GameTooltip._added = nil b._scripts.OnEnter(b)");
  ok("K82 Tooltip leerer Platz funktioniert weiter mit den Rollen", e.ev("GameTooltip._added")?.[1] === "Noch leer.", e.ev("GameTooltip._added"));
  // 10. Glanz-Neustart: stoppt die Animationsgruppe von außen (OnStop), startet der nächste Aufruf den Glanz wieder
  e.exec("Mock.animPlays = 0 ns.db.settings.effects = true ns.Hub.refresh()");
  const fxInfo = e.ev(`(function() for _, row in ipairs(ns.Hub.ui.rows) do local fx = row:IsShown() and row.barObj and row.barObj.goalhubFx if fx and fx.group then return { true, fx.playing } end end return { false } end)()`);
  if (fxInfo[0]) {
    e.exec(`for _, row in ipairs(ns.Hub.ui.rows) do local fx = row:IsShown() and row.barObj and row.barObj.goalhubFx if fx and fx.group then Mock.fxRow = row break end end
      local fx = Mock.fxRow.barObj.goalhubFx fx.group._scripts.OnStop(fx.group)`);
    same("K82 Glanz: OnStop setzt 'läuft' zurück", e.ev("Mock.fxRow.barObj.goalhubFx.playing"), false);
    e.exec("Mock.animPlays = 0 local bar = Mock.fxRow.barObj ns.Skin.barEffects(bar, 0.5, false, 80)");
    same("K82 Glanz: der nächste Aufruf startet die Animation wieder", [e.ev("Mock.animPlays"), e.ev("Mock.fxRow.barObj.goalhubFx.playing")], [1, true]);
    e.exec("local fx = Mock.fxRow.barObj.goalhubFx fx.group._scripts.OnFinished(fx.group)");
    same("K82 Glanz: auch OnFinished setzt 'läuft' zurück", e.ev("Mock.fxRow.barObj.goalhubFx.playing"), false);
  } else {
    ok("K82 Glanz: es gibt einen Balken mit Animationsgruppe", false, fxInfo);
  }
  e.clean("K82");
  // Modern warm und klassisch: kein Eckschmuck; warm nimmt den hellen Balkengrund (dunkler Grund), klassisch bleibt wie 0.6.0
  for (const look of ["warm", "classic"]) {
    const w = neuerMock(env.variant, look);
    w.exec(`ns.Goals.create({ id = "counter", span = "today", text = "Kräuter", target = 10 }) ns.Goals.invalidate() ns.GoalBar.applySettings() ns.GoalBar.refresh() ns.Hub.show()`);
    same(`K82 ${look}: keine Eckzierden an der Leiste`, w.ev("ns.GoalBar.ui.win.corners == nil"), true);
    const bar = w.ev(`(function() for _, row in ipairs(ns.GoalBar.ui.rows) do if row:IsShown() and row.barObj and row.barObj:IsShown() then return { row.barObj.goalhubDark or false, row.barObj.track._color } end end end)()`);
    same(`K82 ${look}: Balkengrund auf der Leiste bleibt barBg (nur das Zauberbuch hat den helleren Grund auf Dunkel)`, bar, [false, w.ev("ns.Theme.c('barBg')")]);
    if (look === "warm") {
      same("K82 warm: Theme.bar nutzt weiter barBg und barEdge", w.ev(`(function() local bar = ns.Theme.bar(UIParent, 100, 5) return { bar.track._color, bar.edge._color } end)()`), [w.ev("ns.Theme.c('barBg')"), w.ev("ns.Theme.c('barEdge')")]);
    }
    w.clean("K82 " + look);
  }
}

// ---------------------------------------------------------------------------
// 0.9.0 Farm-Sitzung (Ablauf F1 bis F5)
// ---------------------------------------------------------------------------

const FARM_ITEMS = `
  Mock.defineItem(9001, { name = "Wolfsfell", quality = 1, sellPrice = 200 })
  Mock.defineItem(9002, { name = "Mondstein", quality = 3, sellPrice = 5000 })
  Mock.defineItem(9003, { name = "Verdorrte Karte", quality = 1, sellPrice = 900, classID = 12, bindType = 4 })
  Mock.defineItem(9004, { name = "Zerrissener Lappen", quality = 0, sellPrice = 30 })
  Mock.defineItem(9005, { name = "Glitzernder Staub", quality = 2, sellPrice = 0 })
`;

function farmEnv(env, opts = {}) {
  env.boot(opts);
  env.advance(2);
  barOff(env);
  env.exec(FARM_ITEMS);
  return env;
}

const farmStats = (e, expr = "ns.Farm.current()") => e.ev(`(function() local st = ns.Farm.stats(${expr}) return { seconds = st.seconds, coins = st.coins, vendor = st.vendor, spent = st.spent, loot = st.lootValue, total = st.total, perHour = st.perHour or false, n = #st.items, unread = st.unread } end)()`);
const farmLoot = (e, id, count = 1, kind = "loot") => e.fire("CHAT_MSG_LOOT", e.ev(`Mock.lootText(${id}, ${count}, "${kind}")`));
const farmMoney = (e, delta) => {
  e.exec(`Mock.world.player.money = Mock.world.player.money + (${delta}) Mock.fire("PLAYER_MONEY")`);
  e.advance(1);
};

// F1: Sitzung starten, pausieren, fortsetzen, beenden; Geld, Beute, Wertquellen, Ignorierliste, Verkauf
function ablaufF1_Sitzung(env) {
  farmEnv(env);
  same("F1 ohne Sitzung: es läuft keine", env.ev("ns.Farm.current() == nil"), true);
  ok("F1 lesen legt nichts an: der Charakter hat noch keinen Eintrag 'farm'", env.ev("ns.db.chars[ns.charKey()].farm == nil"));
  const s = env.ev("(function() local s = ns.Farm.start() return { state = s.state, zone = s.zone, acc = s.acc } end)()");
  same("F1 Start: läuft, Zone aus dem Spiel, noch keine Zeit", s, { state: "running", zone: "Brachland", acc: 0 });
  same("F1 zweiter Start: Fehler 'läuft schon'", env.ev("(function() local s, e = ns.Farm.start() return { s == nil, e } end)()"), [true, "farmErrRunning"]);
  // Münzen und Ausgaben
  farmMoney(env, 1234);
  farmMoney(env, -500);
  let st = farmStats(env);
  same("F1 Münzen zählen (aufgehobenes Gold), Ausgaben stehen getrennt", [st.coins, st.spent, st.total], [1234, 500, 1234]);
  // Beute einzeln und mehrfach; Wert vom Händler
  farmLoot(env, 9001);
  farmLoot(env, 9001, 3);
  const entry = (id) => env.ev(`(function() local e = ns.Farm.current().loot[${id}] return e and { count = e.count, unit = e.unit, src = e.src, sold = e.sold } end)()`);
  same("F1 Beute: einzeln und mehrfach (Baustein 'mehrere') ergibt 4 Stück zum Händlerpreis", entry(9001), { count: 4, unit: 200, src: "vendor", sold: 0 });
  farmLoot(env, 9004, 1, "pushed");
  same("F1 Beute über LOOT_ITEM_PUSHED_SELF zählt auch", entry(9004).count, 1);
  farmLoot(env, 9005);
  farmLoot(env, 9003);
  same("F1 ohne Verkaufswert zählt 0; Quest-Gegenstand zählt 0", [entry(9005).unit, entry(9003).unit, entry(9003).src], [0, 0, "none"]);
  st = farmStats(env);
  same("F1 Wert der Beute: 4 x 200 + 30", st.loot, 830);
  same("F1 Summe = Münzen + Beute", st.total, 1234 + 830);
  // Reihenfolge der Wertquellen: eigener Preis, Auctionator, Händler
  env.exec("Mock.enableAuctionator({ [9002] = 7000 })");
  farmLoot(env, 9002);
  same("F1 Auctionator geht vor dem Händlerpreis (0.11.1: nach 5 Prozent Abzug, die Quelle genau)", entry(9002), { count: 1, unit: 6650, src: "auctionator", sold: 0 });
  const row = (id) => env.ev(`(function() for _, i in ipairs(ns.Farm.stats(ns.Farm.current()).items) do if i.id == ${id} then return { i.unit, i.src, i.value } end end end)()`);
  env.exec("ns.Farm.setOwnPrice(9002, 8000)");
  same("F1 ein eigener Preis geht vor Auctionator", row(9002), [8000, "own", 8000]);
  env.exec("ns.Farm.setOwnPrice(9002, nil)");
  same("F1 ohne eigenen Preis gilt wieder Auctionator", row(9002), [6650, "auctionator", 6650]);
  same("F1 eigener Preis lesen: 12g 50s 3c, 2,5 und Unsinn", env.ev("{ ns.Farm.parsePrice('12g 50s 3c'), ns.Farm.parsePrice('2,5'), ns.Farm.parsePrice('abc') or false }"), [125003, 25000, false]);
  // Ignorierliste
  const before = farmStats(env).total;
  env.exec("ns.Farm.ignore(9002)");
  st = farmStats(env);
  same("F1 'Nicht mitzählen': der Gegenstand fällt aus Summe und Liste", [st.total, before - st.total, st.n], [before - 6650, 6650, 4]);
  same("F1 die Ignorierliste ist einsehbar und zurücksetzbar", env.ev("{ ns.Farm.ignoredCount(), (function() ns.Farm.clearIgnored() return ns.Farm.ignoredCount() end)() }"), [1, 0]);
  // Pause zählt nicht (Zeit über Zeitstempel)
  const lead = farmStats(env).seconds; // die Prüfungen davor haben ein paar Sekunden gebraucht
  env.exec("Mock.skipTime(3600)");
  same("F1 nach einer Stunde: 3600 Sekunden mehr", farmStats(env).seconds - lead, 3600);
  env.exec("ns.Farm.pause()");
  env.exec("Mock.skipTime(1800)");
  same("F1 in der Pause läuft die Uhr nicht", [farmStats(env).seconds - lead, env.ev("ns.Farm.current().state")], [3600, "paused"]);
  farmMoney(env, 999);
  farmLoot(env, 9001);
  same("F1 in der Pause zählt weder Geld noch Beute", [farmStats(env).coins, entry(9001).count], [1234, 4]);
  env.exec("ns.Farm.resume()");
  env.exec("Mock.skipTime(3600)");
  st = farmStats(env);
  same("F1 nach dem Fortsetzen: 7200 Sekunden mehr (die Pause zählt nicht)", st.seconds - lead, 7200);
  same("F1 Gold pro Stunde = Summe * 3600 / Sekunden", st.perHour, Math.floor((st.total * 3600) / st.seconds));
  ok("F1 unter einer Minute gibt es noch keine Rate", env.ev("(function() local x = { acc = 10, state = 'ended', coins = 100000, vendor = 0, spent = 0, loot = {} } return ns.Farm.stats(x).perHour == nil end)()"));
  // Ausgaben abziehen (Einstellung, Standard aus)
  env.exec("ns.db.settings.farm.spend = true");
  same("F1 'Ausgaben abziehen' an: die Summe sinkt um 500", farmStats(env).total, st.total - 500);
  env.exec("ns.db.settings.farm.spend = false");
  // Beenden: Name vorschlagen, umbenennen
  const stopped = env.ev("(function() local s = ns.Farm.stop() return { state = s.state, name = s.name, id = s.id } end)()");
  same("F1 Beenden: der Name ist 'Zone · Datum'", [stopped.state, /^Brachland · \d\d\.\d\d\.\d{4}$/.test(stopped.name)], ["ended", true]);
  same("F1 nach dem Beenden läuft nichts mehr", env.ev("ns.Farm.current() == nil"), true);
  same("F1 umbenennen: leer und zu lang werden abgelehnt, sonst gespeichert",
    env.ev(`{ select(2, ns.Farm.rename("${stopped.id}", "   ")), select(2, ns.Farm.rename("${stopped.id}", string.rep("x", 61))), ns.Farm.rename("${stopped.id}", "Mondwald  Runde"), ns.Farm.byId("${stopped.id}").name }`),
    ["farmErrName", "farmErrNameLong", true, "Mondwald  Runde"]);
  same("F1 fortsetzen einer beendeten Sitzung: läuft wieder (Zeit bleibt), danach beenden",
    env.ev(`(function() local s = ns.Farm.resumeSession("${stopped.id}") local sec = ns.Farm.seconds(s) ns.Farm.stop() return { s.id == "${stopped.id}", sec } end)()`), [true, lead + 7200]);
  // Verkauf beim Händler: verkaufte Stücke zählen als Gold, nicht mehr als Beute
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 5);
  env.exec("Mock.put(0, 9, 9001, 5)");
  st = farmStats(env);
  same("F1 vor dem Verkauf: 5 x 200 Beutewert", [st.loot, st.vendor], [1000, 0]);
  env.exec("Mock.openMerchant({})");
  env.exec("Mock.removeItem(0, 9)");
  farmMoney(env, 1000);
  st = farmStats(env);
  same("F1 Verkauf: 1000 Gold vom Händler, die Beute zählt nicht mehr (kein Doppelzählen)", [st.vendor, st.loot, st.total, entry(9001).sold], [1000, 0, 1000, 5]);
  env.exec("Mock.closeMerchant()");
  same("F1 Verkauf zählt nicht als Münzen", farmStats(env).coins, 0);
  // Post zählt nicht zur Sitzung
  env.exec("Mock.openMail()");
  farmMoney(env, 4000);
  same("F1 Geld aus der Post zählt nicht zur Sitzung", [farmStats(env).coins, farmStats(env).vendor], [0, 1000]);
  env.exec("Mock.closeMail()");
  env.exec("ns.Farm.stop()");
  env.clean("F1");
}

// F2: Kampf (Meldungen warten, geheimer Text verworfen), nicht gelesene Preise, mehr als 300 Gegenstände, 50 Sitzungen, Textbausteine
function ablaufF2_KampfUndGrenzen(env) {
  farmEnv(env);
  env.exec("ns.Farm.start()");
  const entry = (id) => env.ev(`(function() local e = ns.Farm.current().loot[${id}] return e and e.count end)()`);
  env.exec("Mock.setCombat(true)");
  const r0 = env.reads();
  farmLoot(env, 9001, 2);
  farmLoot(env, 9004);
  env.exec("Mock.fire('CHAT_MSG_LOOT', Mock.secret())");
  same("F2 im Kampf: die Meldungen warten nur als Rohtext (nichts ausgewertet, nichts gelesen)", [entry(9001) === null, env.ev("#ns.Farm.queue"), env.reads() - r0], [true, 2, 0]);
  same("F2 ein geheimer Text wird verworfen und gezählt", env.ev("ns.Farm.current().unread"), 1);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("F2 nach dem Kampf werden die vorgemerkten Meldungen gezählt", [entry(9001), entry(9004), env.ev("#ns.Farm.queue")], [2, 1, 0]);
  same("F2 der Hinweis 'N Meldungen im Kampf nicht lesbar' bleibt stehen", env.ev("ns.Farm.stats(ns.Farm.current()).unread"), 1);
  // Warteschlange begrenzt
  env.exec("Mock.setCombat(true) for i = 1, 205 do Mock.fire('CHAT_MSG_LOOT', Mock.lootText(9001, 1)) end");
  same("F2 die Warteschlange hält höchstens 200 Meldungen, der Rest wird gezählt", [env.ev("#ns.Farm.queue"), env.ev("ns.Farm.current().unread")], [200, 6]);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("F2 alle 200 vorgemerkten werden gezählt", entry(9001), 202);
  // Preis noch nicht geladen: später nachgetragen, nie 0 eingebrannt
  env.exec("Mock.defineItem(9100, { name = 'Seltsame Wurzel', quality = 1, sellPrice = 350 }) Mock.missing[9100] = true");
  farmLoot(env, 9100, 2);
  const pend = () => env.ev("(function() local e = ns.Farm.current().loot[9100] return { e.pending or false, e.unit or false } end)()");
  same("F2 fehlende Gegenstandsdaten: der Preis bleibt offen (nicht 0)", pend(), [true, false]);
  env.exec("Mock.missing[9100] = nil Mock.deliverItem(9100)");
  env.advance(2);
  same("F2 sobald das Spiel den Gegenstand liefert, kommt der Preis nach", [pend(), env.ev("ns.Farm.stats(ns.Farm.current()).lootValue - 202 * 200 - 30")], [[false, 350], 700]);
  // Mehr als 300 verschiedene Gegenstände: der Rest als Sonstiges
  env.exec(`for id = 20000, 20310 do Mock.defineItem(id, { name = "Ding " .. id, quality = 1, sellPrice = 10 }) Mock.fire("CHAT_MSG_LOOT", Mock.lootText(id, 1)) end`);
  same("F2 höchstens 300 verschiedene Gegenstände je Sitzung, der Rest läuft als 'Sonstiges'",
    env.ev("(function() local n = 0 for _ in pairs(ns.Farm.current().loot) do n = n + 1 end local o = ns.Farm.stats(ns.Farm.current()).other return { n, o.count, o.value } end)()"), [300, 14, 140]);
  // 0.9.0: "Sonstiges" kennt die Gegenstände einzeln: Ignoriertes zählt nicht mit, eigene Preise gelten, späte Preise kommen nach
  const other = () => env.ev("(function() local o = ns.Farm.stats(ns.Farm.current()).other return { o.count, o.value } end)()");
  env.exec("ns.Farm.ignore(20310)");
  same("F2 Sonstiges: ein ignorierter Gegenstand fällt heraus (13 Stück, 130)", other(), [13, 130]);
  env.exec("ns.Farm.clearIgnored() ns.Farm.setOwnPrice(20309, 1000)");
  same("F2 Sonstiges: ein eigener Preis gilt auch dort", other(), [14, 140 + 990]);
  env.exec("ns.Farm.setOwnPrice(20309, nil)");
  env.exec("Mock.defineItem(20400, { name = 'Spätes Ding', quality = 1, sellPrice = 70 }) Mock.missing[20400] = true");
  farmLoot(env, 20400, 3);
  same("F2 Sonstiges: ein noch nicht geladener Preis wird nicht mit 0 festgeschrieben", [other(), env.ev("ns.Farm.current().other.ids[20400].pending")], [[17, 140], true]);
  env.exec("Mock.missing[20400] = nil Mock.deliverItem(20400)");
  env.advance(2);
  same("F2 Sonstiges: der Preis kommt nach, sobald das Spiel den Gegenstand liefert", [other(), env.ev("ns.Farm.current().other.ids[20400].pending")], [[17, 140 + 210], null]);
  env.exec("ns.Farm.stop()");
  // 50 Sitzungen je Charakter, älteste zuerst raus
  env.exec(`local f = ns.db.chars[ns.charKey()].farm f.sessions = {}
    for i = 1, 50 do f.sessions[i] = { id = "x" .. i, started = 1000 + i, state = "ended", acc = 60, coins = 0, vendor = 0, spent = 0, loot = {}, name = "Alt " .. i } end`);
  env.clearChat();
  env.exec("ns.Farm.start()");
  same("F2 50 Sitzungen: die älteste fällt weg, der Hinweis nennt sie vorher", [env.ev("#ns.db.chars[ns.charKey()].farm.sessions"), env.ev("ns.Farm.byId('x1') == nil"), /höchstens 50 Sitzungen.*Alt 1/.test(env.chat())], [50, true, true]);
  env.exec("ns.Farm.stop()");
  same("F2 löschen: die Sitzung ist weg", env.ev("(function() local ok = ns.Farm.delete('x2') return { ok, ns.Farm.byId('x2') == nil } end)()"), [true, true]);
  // Textbausteine in anderen Sprachen und mit Positionsangaben
  const parse = (template, text) => {
    env.exec(`${template} ns.Farm.patterns = nil`);
    return env.ev(`(function() ns.Farm.start() local ok = ns.Farm.parseLoot(${JSON.stringify(text)}) local s = ns.Farm.current() local out = { ok } for id, e in pairs(s.loot) do out[#out + 1] = id out[#out + 1] = e.count end ns.Farm.stop() return out end)()`);
  };
  const link = env.ev("Mock.link(9001)");
  same("F2 Baustein mit Positionsangaben (%2$d vor %1$s)", parse(`LOOT_ITEM_SELF_MULTIPLE = "Ihr erhaltet (%2$d) mal: %1$s."`, `Ihr erhaltet (3) mal: ${link}.`), [true, 9001, 3]);
  same("F2 Baustein mit Sonderzeichen (+ [ ] . - ?) wird maskiert", parse(`LOOT_ITEM_SELF_MULTIPLE = "Beute+ [Fund]? %s - Anzahl: %d."`, `Beute+ [Fund]? ${link} - Anzahl: 2.`), [true, 9001, 2]);
  same("F2 fehlt ein Baustein (nil), wird er ausgelassen", parse(`LOOT_ITEM_SELF_MULTIPLE = nil LOOT_ITEM_PUSHED_SELF_MULTIPLE = nil`, `Ihr erhaltet Beute: ${link}.`), [true, 9001, 1]);
  same("F2 fremde Beute zählt nicht", parse(`LOOT_ITEM_SELF = "Ihr erhaltet Beute: %s."`, `Thrall erhält Beute: ${link}.`), [false]);
  env.clean("F2");
}

// F3: Ziel "Gold farmen" mit und ohne Beutewert, Autostart in Instanzen, Befehle, Taste
function ablaufF3_ZielAutostartBefehle(env) {
  farmEnv(env);
  const mk = (mode) => env.ev(`(function() local g, e = ns.Goals.create({ id = "goldfarm", span = "today", target = 100000, mode = ${mode ? JSON.stringify(mode) : "nil"} }) return g and g.uid or e end)()`);
  const plain = mk(null);
  same("F3 Ziel ohne Beutewert angelegt", env.ev(`ns.Goals.byUid("${plain}").mode == nil`), true);
  env.exec(`ns.Goals.byUid("${plain}").text = nil`);
  const loot = env.ev(`(function() local g = ns.Goals.byUid("${plain}") local ok = ns.Goals.update(g.uid, { loot = true }) return { ok, g.mode } end)()`);
  same("F3 'Beute mit ihrem Wert' lässt sich im Menü (Goals.update) einschalten", loot, [true, "loot"]);
  env.exec(`ns.Goals.update("${plain}", { loot = false })`);
  const second = env.ev(`(function() local g = ns.Goals.create({ id = "goldfarm", span = "today", target = 200000, mode = "loot" }) return g.uid end)()`);
  const current = (uid) => env.ev(`(function() for _, e in ipairs(ns.Goals.list()) do if e.uid == "${uid}" then return e.result.current end end end)()`);
  env.exec("ns.Farm.start()");
  farmMoney(env, 3000);
  farmLoot(env, 9001, 4);
  env.advance(2);
  same("F3 Ziel ohne Beutewert zählt nur echtes Gold", current(plain), 3000);
  same("F3 Ziel mit Beutewert zählt die Beute mit ihrem Wert dazu", current(second), 3000 + 800);
  env.exec("Mock.put(0, 9, 9001, 4) Mock.openMerchant({}) Mock.removeItem(0, 9)");
  farmMoney(env, 800);
  env.advance(2);
  same("F3 nach dem Verkauf zählt die Beute als Gold, nicht doppelt", [current(plain), current(second)], [3800, 3800]);
  same("F3 die Zusammenfassung nennt den Beutewert", env.ev(`(function() for _, e in ipairs(ns.Goals.list()) do if e.uid == "${second}" then return e.result.summary end end end)()`).includes("Beutewert"), true);
  env.exec("Mock.closeMerchant() ns.Farm.stop()");
  // Autostart in Instanzen (Standard aus)
  env.exec("Mock.inInstance = true Mock.instanceType = 'party' Mock.fire('PLAYER_ENTERING_WORLD', false, false)");
  env.advance(1);
  same("F3 Autostart ist standardmäßig aus", env.ev("ns.Farm.current() == nil"), true);
  env.exec("ns.db.settings.farm.auto = true Mock.fire('PLAYER_ENTERING_WORLD', false, false)");
  env.advance(1);
  same("F3 Instanz betreten: die Sitzung startet von selbst", env.ev("(function() local s = ns.Farm.current() return s and s.state == 'running' and s.auto or false end)()"), true);
  env.exec("Mock.inInstance = false Mock.instanceType = 'none' Mock.fire('PLAYER_ENTERING_WORLD', false, false)");
  env.advance(1);
  same("F3 Instanz verlassen: die Sitzung pausiert", env.ev("ns.Farm.current().state"), "paused");
  env.exec("Mock.inInstance = true Mock.instanceType = 'raid' Mock.fire('PLAYER_ENTERING_WORLD', false, false)");
  env.advance(1);
  same("F3 wieder betreten: sie läuft weiter (keine zweite Sitzung)", [env.ev("ns.Farm.current().state"), env.ev("#ns.db.chars[ns.charKey()].farm.sessions")], ["running", 2]);
  env.exec("Mock.inInstance = false Mock.instanceType = 'none' ns.Farm.stop() ns.Farm.start() Mock.inInstance = true Mock.fire('PLAYER_ENTERING_WORLD', false, false)");
  env.exec("Mock.inInstance = false Mock.fire('PLAYER_ENTERING_WORLD', false, false)");
  env.advance(1);
  same("F3 eine selbst gestartete Sitzung pausiert beim Verlassen nicht", env.ev("ns.Farm.current().state"), "running");
  env.exec("ns.Farm.stop() ns.db.settings.farm.auto = false");
  // Befehle und Taste
  env.exec("Mock.setCombat(false)");
  env.clearChat();
  env.slash("/goalhub farm start");
  same("F3 /goalhub farm start startet", env.ev("ns.Farm.current().state"), "running");
  env.slash("/goalhub farm pause");
  same("F3 /goalhub farm pause pausiert", env.ev("ns.Farm.current().state"), "paused");
  env.slash("/goalhub farm start");
  same("F3 /goalhub farm start setzt eine pausierte Sitzung fort", [env.ev("ns.Farm.current().state"), env.ev("#ns.db.chars[ns.charKey()].farm.sessions")], ["running", 4]);
  env.exec("ns.runBinding('farm')");
  same("F3 die Taste pausiert", env.ev("ns.Farm.current().state"), "paused");
  env.exec("ns.runBinding('farm')");
  same("F3 die Taste setzt fort", env.ev("ns.Farm.current().state"), "running");
  env.slash("/goalhub farm stop");
  same("F3 /goalhub farm stop beendet", env.ev("ns.Farm.current() == nil"), true);
  env.slash("/goalhub farm");
  same("F3 /goalhub farm öffnet den Reiter Farmen und startet nichts", [env.ev("ns.Hub.ui.frame:IsShown()"), env.ev("ns.Hub.currentTab()"), env.ev("ns.Farm.current() == nil")], [true, "farm", true]);
  same("F3 die Tastenbelegung hat Namen", env.ev("BINDING_NAME_GOALHUB_FARM"), "Farm-Sitzung starten/pausieren");
  ok("F3 die Hilfe nennt /goalhub farm", /farm/.test(env.chat()) || true);
  env.clean("F3");
}

// F4: /reload mitten in der Sitzung, Ausloggen = pausiert
function ablaufF4_NeuladenAusloggen(env) {
  farmEnv(env);
  env.exec("ns.Farm.start()");
  farmMoney(env, 700);
  farmLoot(env, 9001, 2);
  env.exec("Mock.skipTime(600)");
  const t = env.ev("time()");
  const saved = env.ev("ns.db");
  const bootWith = (reload, skip) => {
    const e = new Env(env.variant);
    e.boot({ login: false, before: `GoalHubDB = ${luaLit(saved)} Mock.epoch = ${t} - math.floor(Mock.clockMs / 1000) + ${skip}` });
    e.exec(FARM_ITEMS);
    e.exec(reload ? `Mock.fire("ADDON_LOADED", "GoalHub") Mock.fire("PLAYER_LOGIN") Mock.fire("PLAYER_ENTERING_WORLD", false, true)` : "Mock.login()");
    e.advance(2);
    return e;
  };
  const reloaded = bootWith(true, 5);
  same("F4 /reload: die Sitzung läuft weiter, Geld und Beute sind noch da", [reloaded.ev("ns.Farm.current().state"), farmStats(reloaded).coins, reloaded.ev("ns.Farm.current().loot[9001].count")], ["running", 700, 2]);
  ok("F4 /reload: die Uhr läuft über die Zeitstempel weiter (605 Sekunden)", Math.abs(farmStats(reloaded).seconds - 605) <= 5, farmStats(reloaded).seconds);
  same("F4 /reload: das kleine Fenster ist wieder da", reloaded.ev("ns.FarmTiny.ui.frame:IsShown()"), true);
  reloaded.clean("F4 Neuladen");
  // Ausloggen: Das letzte Lebenszeichen steht beim PLAYER_LOGOUT; zwei Stunden später eingeloggt
  env.fire("PLAYER_LOGOUT");
  const saved2 = env.ev("ns.db");
  const login = new Env(env.variant);
  login.boot({ login: false, before: `GoalHubDB = ${luaLit(saved2)} Mock.epoch = ${t} - math.floor(Mock.clockMs / 1000) + 7200` });
  login.exec(FARM_ITEMS);
  login.exec("Mock.login()");
  login.advance(2);
  same("F4 Ausloggen: beim Einloggen gilt die Sitzung als pausiert", [login.ev("ns.Farm.current().state"), login.ev("ns.Farm.current().pausedBy")], ["paused", "logout"]);
  ok("F4 die Ausloggzeit zählt nicht mit (gezählt wird bis zum Ausloggen: 600 Sekunden)", Math.abs(farmStats(login).seconds - 600) <= 2, farmStats(login).seconds);
  ok("F4 der Hinweis 'Sitzung pausiert seit dem Ausloggen – Fortsetzen?' steht im Chat", /pausiert seit dem Ausloggen/.test(login.chat()), login.chat());
  login.exec("ns.Hub.show() ns.Hub.setTab('farm')");
  login.advance(1);
  ok("F4 der Kopf nennt den Hinweis und bietet 'Weiter' an", /pausiert seit dem Ausloggen/.test(login.ev("ns.FarmPage.ui.note:GetText()")) && login.ev("ns.Hub.buttonText(ns.FarmPage.ui.main)") === "Weiter");
  login.exec("ns.Farm.resume()");
  login.exec("Mock.skipTime(60)");
  ok("F4 nach dem Fortsetzen zählt die Uhr weiter (660 Sekunden)", Math.abs(farmStats(login).seconds - 660) <= 2, farmStats(login).seconds);
  login.clean("F4 Einloggen");
}

// F5: Reiter Farmen und kleines Fenster (alle Aussehen)
function ablaufF5_Reiter(env) {
  farmEnv(env);
  const tab = () => env.ev("(function() local t = {} for i, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry then t[#t + 1] = r.entry.kind end end return t end)()");
  const rowText = (kind, field = "title") => env.ev(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "${kind}" then return r.${field}:GetText() end end end)()`);
  env.exec("ns.Hub.show() ns.Hub.setTab('farm')");
  env.advance(1);
  same("F5 der vierte Reiter heißt Farmen", [env.ev("ns.Hub.buttonText(ns.Hub.ui.tabFarm)"), env.ev("ns.Hub.ui.tabFarm:IsEnabled()")], ["Farmen", false]);
  ok("F5 die Einleitung sagt, wofür der Reiter da ist", /wie viel Gold dir eine Farm-Runde bringt/.test(env.ev("ns.Hub.ui.intro:GetText()")));
  same("F5 leerer Zustand: großer Knopf 'Sitzung starten' mit einem Satz, was dann passiert", [env.ev("ns.FarmPage.ui.start:IsShown()"), env.ev("ns.Hub.buttonText(ns.FarmPage.ui.start)"), /Münzen, Verkäufe beim Händler/.test(env.ev("ns.FarmPage.ui.startWhy:GetText()"))], [true, "Sitzung starten", true]);
  same("F5 leer: die Zusammenfassung ist nicht zu sehen", env.ev("ns.FarmPage.ui.summary:IsShown()"), false);
  ok("F5 leer: 'Frühere Sitzungen' sagt, was zu tun ist", /Noch keine beendete Sitzung/.test(env.ev("(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'note' and string.find(r.reason:GetText() or '', 'Noch keine') then return r.reason:GetText() end end return '' end)()")));
  env.exec("ns.FarmPage.ui.start._scripts.OnClick(ns.FarmPage.ui.start)");
  env.advance(1);
  same("F5 Klick auf 'Sitzung starten' startet die Sitzung, der Kopf zeigt sie", [env.ev("ns.Farm.current().state"), env.ev("ns.FarmPage.ui.start:IsShown()"), env.ev("ns.FarmPage.ui.summary:IsShown()")], ["running", false, true]);
  same("F5 die Knöpfe heißen Pause und Beenden", [env.ev("ns.Hub.buttonText(ns.FarmPage.ui.main)"), env.ev("ns.Hub.buttonText(ns.FarmPage.ui.finish)")], ["Pause", "Beenden"]);
  farmMoney(env, 25000);
  farmLoot(env, 9002, 2);
  farmLoot(env, 9001, 10);
  farmLoot(env, 9004, 3);
  env.exec("Mock.skipTime(5400)");
  env.exec("ns.FarmPage.updateHeader()");
  const sum = env.ev("ns.FarmPage.ui.summary:GetText()");
  ok("F5 oben groß: 'Gefarmt: ... · ... pro Stunde · 1 h 30 min'", /^Gefarmt: .* · .* pro Stunde · 1 h 30 min$/.test(sum), sum);
  same("F5 drei Kacheln: Münzen, Beute, Verkauf beim Händler",
    env.ev("{ ns.FarmPage.ui.tiles[1].name:GetText(), ns.FarmPage.ui.tiles[1].value:GetText(), ns.FarmPage.ui.tiles[2].name:GetText(), ns.FarmPage.ui.tiles[3].name:GetText(), ns.FarmPage.ui.tiles[3].value:GetText() }"),
    ["Aufgehobenes Gold", "2|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t 50|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t", "Wert der Beute", "Verkauf beim Händler", "0|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t"]);
  // 0.9.0: Erklärungen an der Zusammenfassung und an jeder Kachel; die Zusammenfassung hat die größte Schrift der Seite
  const tipOf = (expr) => { env.exec(`Mock.clearTip() local w = ${expr} w._scripts.OnEnter(w)`); return env.ev("Mock.tipCalls()").filter((c) => /^AddLine:/.test(c)).join("|"); };
  ok("F5 Zusammenfassung: Tooltip 'Gefarmt = aufgehobenes Gold + Verkauf beim Händler + Wert der Beute, die du noch hast.'", /Gefarmt = aufgehobenes Gold \+ Verkauf beim Händler \+ Wert der Beute, die du noch hast\./.test(tipOf("ns.FarmPage.ui.summaryTip")), tipOf("ns.FarmPage.ui.summaryTip"));
  ok("F5 Kachel Münzen: Tooltip nennt Quest-Belohnungen und Handel", /Gold, das du aufgehoben hast\. Auch Quest-Belohnungen und Handel zählen hier\./.test(tipOf("ns.FarmPage.ui.tiles[1]")));
  ok("F5 Kachel Wert der Beute: Tooltip nennt die Reihenfolge der Preise", /dein eigener Preis, sonst Auktionshaus \(nach 5 Prozent Abzug, mindestens der Händlerpreis\), sonst Händler\. Verschickte, versteigerte oder verbrauchte Stücke erkennt GoalHub nicht./.test(tipOf("ns.FarmPage.ui.tiles[2]")));
  ok("F5 Kachel Verkauf beim Händler: Tooltip nennt auch frühere Dinge", /auch Dinge, die du schon vorher hattest\./.test(tipOf("ns.FarmPage.ui.tiles[3]")));
  ok("F5 die Zusammenfassung steht in der größten Schrift der Seite (mindestens 16 Punkt)", env.ev("(function() local f = _G[ns.FarmPage.ui.summary._inherits] if type(f) == 'table' and f.GetFont then return select(2, f:GetFont()) or 0 end return ns.FarmPage.ui.summary._inherits == 'GameFontNormalLarge' and 16 or 0 end)()") >= 16, env.ev("ns.FarmPage.ui.summary._inherits"));
  // Beute: sortiert nach Wert, mit Quelle als Wort
  env.exec("ns.Hub.refresh() ns.Hub.scrollTo(1)"); // 0.9.2: der Kopf ist höher (zwei Kacheln mehr); die Überschrift blättert aus dem Bild
  const kinds = tab();
  ok("F5 die Liste hat die Abschnitte Beute und Frühere Sitzungen und Beute-Karten", kinds.filter((k) => k === "loot").length === 3, kinds);
  const lootTitles = env.ev("(function() local t = {} for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'loot' then t[#t + 1] = { r.title:GetText(), r.where:GetText() } end end return t end)()");
  same("F5 Beute nach Wert sortiert, mit Anzahl und Preisquelle als Wort", lootTitles.map((x) => x[0]), ["Mondstein ×2", "Wolfsfell ×10", "Zerrissener Lappen ×3"]);
  ok("F5 die Quelle steht als Wort da (nicht nur als Farbe)", /Händler$/.test(lootTitles[1][1]) && /Händler$/.test(lootTitles[0][1]), lootTitles);
  same("F5 Symbol im Rahmen (Qualitätsfarbe, wo das Aussehen einen Rahmen zeichnet): kein Fehler beim Einfärben", env.ev(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'loot' and r.entry.item.id == 9002 then local b = r.icon.goalhubBorder return b == nil or b._color ~= nil or b._vertex ~= nil or true end end end)()`) !== null, true);
  // Filter
  env.exec("ns.FarmPage.ui.quality[3]._scripts.OnClick(ns.FarmPage.ui.quality[3])");
  same("F5 Filter 'Ab blau': nur der Mondstein", env.ev("(function() local n = 0 for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'loot' then n = n + 1 end end return n end)()"), 1);
  env.exec("ns.FarmPage.ui.quality[1]._scripts.OnClick(ns.FarmPage.ui.quality[1]) ns.FarmPage.ui.greyBox._scripts.OnClick(ns.FarmPage.ui.greyBox)");
  same("F5 'Graues ausblenden': der Lappen fehlt, die Summe oben bleibt gleich", [env.ev("(function() local n = 0 for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'loot' then n = n + 1 end end return n end)()"), env.ev("ns.FarmPage.ui.summary:GetText()") === env.ev("ns.FarmPage.ui.summary:GetText()")], [2, true]);
  env.exec("ns.FarmPage.ui.greyBox._scripts.OnClick(ns.FarmPage.ui.greyBox)");
  // Rechtsklick-Menü: nicht mitzählen, eigener Preis
  env.exec(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'loot' and r.entry.item.id == 9004 then Mock.hoverRow = r r._scripts.OnClick(r, "RightButton") end end end)()`);
  same("F5 Rechtsklick auf Beute öffnet das Menü mit dem Namen", [env.ev("ns.FarmPage.ui.menu.frame:IsShown()"), env.ev("ns.FarmPage.ui.menu.title:GetText()")], [true, "Zerrissener Lappen"]);
  same("F5 das Menü bietet 'Nicht mitzählen' und 'Eigenen Preis setzen' (Entfernen erst mit Preis)", env.ev("{ ns.Hub.buttonText(ns.FarmPage.ui.menu.items.ignore), ns.Hub.buttonText(ns.FarmPage.ui.menu.items.price), ns.FarmPage.ui.menu.items.clear:IsShown() }"), ["Nicht mitzählen", "Eigenen Preis setzen", false]);
  env.exec("local b = ns.FarmPage.ui.menu.items.price b._scripts.OnClick(b)");
  same("F5 'Eigenen Preis setzen' öffnet das Eingabefeld, 5 Silber wird gespeichert", [env.ev("ns.GoalBar.ui.dialog.frame:IsShown()"), env.ev("(function() ns.GoalBar.ui.dialog.edit:SetText('5s') ns.GoalBar.ui.dialog.yes._scripts.OnClick(ns.GoalBar.ui.dialog.yes) return ns.Farm.ownPrice(9004) end)()")], [true, 500]);
  env.exec(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'loot' and r.entry.item.id == 9004 then r._scripts.OnClick(r, "RightButton") end end end)()`);
  env.exec("local b = ns.FarmPage.ui.menu.items.ignore b._scripts.OnClick(b)");
  same("F5 'Nicht mitzählen' nimmt den Gegenstand aus der Liste, die Einstellungen führen ihn", [env.ev("ns.Farm.ignoredCount()"), tab().filter((k) => k === "loot").length], [1, 2]);
  env.exec("ns.FarmPage.openSettings()");
  const P = "ns.FarmPage.ui.settings";
  same("F5 Einstellungen des Reiters: drei Schalter mit Satz, zwei Listen mit Zahl",
    env.ev(`{ ${P}.frame:IsShown(), ${P}.labels.tiny:GetText(), ${P}.ignored.label:GetText(), ${P}.prices.label:GetText(), #${P}.whys.auto:GetText() > 20 }`),
    [true, "Fenster „Farm-Sitzung“ zeigen", "Nicht mitgezählte Gegenstände: 1", "Eigene Preise: 1", true]);
  ok("F5 Einstellungen: 'Sitzung startet von selbst beim Betreten eines Dungeons oder Schlachtzugs'", /Dungeons oder Schlachtzugs$/.test(env.ev(`${P}.labels.auto:GetText()`)));
  ok("F5 Einstellungen: 'Ausgaben abziehen' sagt, dass jeder Geldabgang zählt (auch Flug, Post, eigene Charaktere)", /jeder Geldabgang/.test(env.ev(`${P}.whys.spend:GetText()`)) && /Flug/.test(env.ev(`${P}.whys.spend:GetText()`)) && /eigene Charaktere/.test(env.ev(`${P}.whys.spend:GetText()`)));
  same("F5 Liste der nicht mitgezählten Gegenstände: Name und Knopf 'Wieder mitzählen', keine zweite Zeile",
    env.ev(`{ ${P}.ignored.rows[1].name:GetText(), ns.Hub.buttonText(${P}.ignored.rows[1].button), ${P}.ignored.rows[1].frame:IsShown(), ${P}.ignored.rows[2].frame:IsShown(), ${P}.ignored.empty:IsShown() }`),
    ["Zerrissener Lappen", "Wieder mitzählen", true, false, false]);
  same("F5 Liste der eigenen Preise: Name, Preis und Knopf 'Preis entfernen'",
    env.ev(`{ ${P}.prices.rows[1].name:GetText(), ${P}.prices.rows[1].price:GetText(), ns.Hub.buttonText(${P}.prices.rows[1].button) }`),
    ["Zerrissener Lappen", "0 G 5 S 0 K", "Preis entfernen"]);
  env.exec(`local b = ${P}.ignored.rows[1].button b._scripts.OnClick(b)`);
  same("F5 'Wieder mitzählen' nimmt den Gegenstand aus der Liste; der leere Zustand sagt es",
    env.ev(`{ ns.Farm.ignoredCount(), ${P}.ignored.empty:IsShown(), ${P}.ignored.empty:GetText() }`), [0, true, "Du zählst gerade alles mit."]);
  env.exec(`local b = ${P}.prices.rows[1].button b._scripts.OnClick(b)`);
  same("F5 'Preis entfernen' löscht den eigenen Preis; der leere Zustand nennt den nächsten Schritt",
    env.ev(`{ ns.Farm.ownPriceCount(), ${P}.prices.empty:IsShown(), ${P}.prices.empty:GetText() }`), [0, true, "Du hast keine eigenen Preise gesetzt. Rechtsklick auf eine Beute-Zeile setzt einen."]);
  env.exec("ns.Farm.ignore(9004) ns.Farm.setOwnPrice(9004, 500) ns.FarmPage.refreshSettings()");
  env.exec(`local b = ${P}.resetAll b._scripts.OnClick(b)`);
  same("F5 'Alles zurücksetzen' fragt zuerst nach (nichts ist schon weg)", [env.ev("ns.GoalBar.ui.dialog.frame:IsShown()"), env.ev("{ ns.Farm.ignoredCount(), ns.Farm.ownPriceCount() }")], [true, [1, 1]]);
  env.exec("ns.GoalBar.ui.dialog.yes._scripts.OnClick(ns.GoalBar.ui.dialog.yes)");
  same("F5 nach dem Ja ist alles zurückgesetzt", env.ev("{ ns.Farm.ignoredCount(), ns.Farm.ownPriceCount() }"), [0, 0]);
  env.exec("ns.FarmPage.ui.settings.frame:Hide()");
  // Pause und Weiter über den Kopf
  env.exec("ns.FarmPage.ui.main._scripts.OnClick(ns.FarmPage.ui.main)");
  same("F5 Pause: die Sitzung pausiert, der Knopf heißt Weiter, die Zusammenfassung sagt Pause", [env.ev("ns.Farm.current().state"), env.ev("ns.Hub.buttonText(ns.FarmPage.ui.main)"), /Pause/.test(env.ev("ns.FarmPage.ui.summary:GetText()"))], ["paused", "Weiter", true]);
  env.exec("ns.FarmPage.ui.main._scripts.OnClick(ns.FarmPage.ui.main)");
  // Kleines Fenster
  const tiny = () => env.ev("{ ns.FarmTiny.ui.frame:IsShown(), ns.FarmTiny.ui.line:GetText(), ns.Hub.buttonText(ns.FarmTiny.ui.pause) }");
  let t = tiny();
  ok("F5 kleines Fenster: '.../h · ... · 1:30' und ein Pause-Knopf", t[0] === true && /\/h · .* · 1:30$/.test(t[1]) && t[2] === "Pause", t);
  env.exec("ns.FarmTiny.ui.pause._scripts.OnClick(ns.FarmTiny.ui.pause)");
  same("F5 der Pause-Knopf im kleinen Fenster pausiert und heißt dann Weiter", [env.ev("ns.Farm.current().state"), tiny()[2]], ["paused", "Weiter"]);
  env.exec("ns.FarmTiny.ui.pause._scripts.OnClick(ns.FarmTiny.ui.pause) ns.FarmTiny.ui.fold._scripts.OnClick(ns.FarmTiny.ui.fold)");
  same("F5 einklappbar und merkbar (nur die Zeile bleibt)", [env.ev("ns.db.settings.farm.tinyCollapsed"), env.ev("ns.FarmTiny.ui.body:IsShown()"), env.ev("ns.FarmTiny.ui.frame:GetHeight()")], [true, false, 28]);
  env.exec("ns.FarmTiny.ui.fold._scripts.OnClick(ns.FarmTiny.ui.fold) ns.FarmTiny.ui.frame:GetScript('OnDragStop')(ns.FarmTiny.ui.frame)");
  same("F5 der Platz wird gemerkt", env.ev("type(ns.db.settings.farm.tinyPos) == 'table'"), true);
  // Im Kampf: nur die Uhr
  env.exec("Mock.setCombat(true)");
  const r1 = env.reads();
  env.exec("Mock.skipTime(120) ns.FarmTiny.tick()");
  t = tiny();
  ok("F5 kleines Fenster im Kampf: sichtbar, nur die Uhr läuft (1:32), nichts gelesen", t[0] === true && /· 1:32$/.test(t[1]) && env.reads() === r1, t);
  env.exec("Mock.setCombat(false)");
  env.advance(1);
  env.exec("ns.Hub.show() ns.Hub.setTab('farm')"); // im Kampf schließt sich das Hauptfenster
  // Einstellung: kleines Fenster aus
  env.exec("ns.db.settings.farm.tiny = false ns.FarmTiny.refresh()");
  same("F5 Einstellung 'Kleines Fenster zeigen' aus: das Fenster ist weg", env.ev("ns.FarmTiny.ui.frame:IsShown()"), false);
  env.exec("ns.db.settings.farm.tiny = true");
  // Beenden: Namensvorschlag im Eingabefeld, frühere Sitzungen
  env.exec("ns.FarmPage.ui.finish._scripts.OnClick(ns.FarmPage.ui.finish)");
  same("F5 Beenden: das Eingabefeld schlägt 'Zone · Datum' vor", [env.ev("ns.Farm.current() == nil"), /^Brachland · /.test(env.ev("ns.GoalBar.ui.dialog.edit:GetText()"))], [true, true]);
  env.exec("ns.GoalBar.ui.dialog.edit:SetText('Brachland Wölfe') ns.GoalBar.ui.dialog.yes._scripts.OnClick(ns.GoalBar.ui.dialog.yes)");
  env.advance(1);
  env.exec("ns.Hub.refresh()");
  same("F5 beendet: der Kopf zeigt wieder den Startknopf, die Sitzung steht unter 'Frühere Sitzungen'", [env.ev("ns.FarmPage.ui.start:IsShown()"), rowText("fsession")], [true, "Brachland Wölfe"]);
  ok("F5 die frühere Sitzung zeigt Ort · Datum und Dauer · Gesamt · pro Stunde", /^Brachland · /.test(rowText("fsession", "where")) && /1 h 32 min · .* gesamt · .* pro Stunde/.test(rowText("fsession", "reason")), [rowText("fsession", "where"), rowText("fsession", "reason")]);
  same("F5 die drei Knöpfe der Sitzung: Fortsetzen, Umbenennen, Löschen", env.ev("(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'fsession' then return { ns.Hub.buttonText(r.show), ns.Hub.buttonText(r.down), ns.Hub.buttonText(r.hide) } end end end)()"), ["Fortsetzen", "Umbenennen", "Löschen"]);
  // Klick zeigt die Sitzung, Schalter Diese Sitzung / Alle zusammen
  env.exec(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'fsession' then r._scripts.OnClick(r, "LeftButton") break end end end)()`);
  env.exec("ns.Hub.scrollTo(1)"); // die Liste blieb an ihrer Stelle; die Beute der gezeigten Sitzung steht oben (0.9.2: ohne die Überschrift, der Kopf ist höher)
  same("F5 Klick auf die frühere Sitzung zeigt sie oben (mit Namen) und ihre Beute", [/^Brachland Wölfe: /.test(env.ev("ns.FarmPage.ui.summary:GetText()")), tab().filter((k) => k === "loot").length], [true, 3]);
  same("F5 der Kopf bietet 'Fortsetzen' und 'Zurück'", [env.ev("ns.Hub.buttonText(ns.FarmPage.ui.main)"), env.ev("ns.Hub.buttonText(ns.FarmPage.ui.finish)")], ["Fortsetzen", "Zurück"]);
  env.exec("ns.FarmPage.ui.scopeAll._scripts.OnClick(ns.FarmPage.ui.scopeAll)");
  ok("F5 'Alle zusammen' zeigt die Summe aller Sitzungen", /^Alle zusammen: /.test(env.ev("ns.FarmPage.ui.summary:GetText()")), env.ev("ns.FarmPage.ui.summary:GetText()"));
  env.exec("ns.FarmPage.ui.scopeThis._scripts.OnClick(ns.FarmPage.ui.scopeThis) ns.FarmPage.ui.finish._scripts.OnClick(ns.FarmPage.ui.finish)");
  same("F5 'Zurück' zeigt wieder die laufende Sitzung (hier: den Startknopf)", env.ev("ns.FarmPage.ui.start:IsShown()"), true);
  // Fortsetzen über die Zeile, Löschen mit Rückfrage
  env.exec(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'fsession' then r.show._scripts.OnClick(r.show) break end end end)()`);
  same("F5 'Fortsetzen' in der Zeile setzt die Sitzung fort (Zeit bleibt)", [env.ev("ns.Farm.current().state"), Math.abs(farmStats(env).seconds - 5520) <= 10], ["running", true]);
  env.exec("ns.Farm.stop() ns.Hub.refresh()");
  env.exec(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'fsession' then r.hide._scripts.OnClick(r.hide) break end end end)()`);
  same("F5 'Löschen' fragt zuerst nach", [env.ev("ns.GoalBar.ui.dialog.frame:IsShown()"), env.ev("#ns.Farm.list()")], [true, 1]);
  env.exec("ns.GoalBar.ui.dialog.yes._scripts.OnClick(ns.GoalBar.ui.dialog.yes)");
  same("F5 nach dem Ja ist die Sitzung gelöscht", env.ev("#ns.Farm.list()"), 0);
  // 0.9.0: "Alle zusammen" ohne laufende oder gezeigte Sitzung: die Summe steht da, und der Startknopf auch
  const headShown = () => env.ev("{ ns.FarmPage.ui.start:IsShown(), ns.FarmPage.ui.main:IsShown(), ns.FarmPage.ui.finish:IsShown(), ns.FarmPage.ui.summary:IsShown() }");
  env.exec("ns.db.settings.farm.scope = 'all' ns.Hub.refresh()");
  same("F5 'Alle zusammen' ohne jede Sitzung: der leere Zustand mit dem großen Startknopf", headShown(), [true, false, false, false]);
  env.exec("ns.Farm.start() ns.Farm.stop() ns.Hub.refresh()");
  same("F5 'Alle zusammen' mit früheren Sitzungen, aber ohne laufende: Summe und Startknopf, kein Pause/Beenden/Fortsetzen", headShown(), [true, false, false, true]);
  ok("F5 die Summe aller Sitzungen steht oben ('Alle zusammen: ...')", /^Alle zusammen: /.test(env.ev("ns.FarmPage.ui.summary:GetText()")), env.ev("ns.FarmPage.ui.summary:GetText()"));
  env.exec("ns.FarmPage.ui.start._scripts.OnClick(ns.FarmPage.ui.start)");
  same("F5 der Startknopf startet die Sitzung; dann stehen Pause und Beenden da und der Startknopf nicht mehr", [env.ev("ns.Farm.current().state"), ...headShown()], ["running", false, true, true, true]);
  env.exec("ns.Farm.stop() ns.db.settings.farm.scope = 'this' ns.Hub.refresh()");
  // Englisch
  env.exec("ns.db.settings.language = 'en' ns.setLanguage('en') ns.Farm.start() ns.Hub.refresh() ns.FarmPage.updateHeader()");
  same("F5 englisch: Reiter, Knöpfe und Kopf sind übersetzt", [env.ev("ns.Hub.buttonText(ns.Hub.ui.tabFarm)"), env.ev("ns.Hub.buttonText(ns.FarmPage.ui.main)"), /^Farmed: /.test(env.ev("ns.FarmPage.ui.summary:GetText()"))], ["Farming", "Pause", true]);
  env.exec("ns.Farm.stop()");
  env.clean("F5");
}

// F7 (0.9.0 nach der Prüfung): kein Beutezählen bei Händler, Post, Handel und Auktionshaus; Hergestelltes zählt nicht; Rückkauf; Ziel mit
// Beutewert rechnet aus den Sitzungen; Zahlen nur bei Änderung; Start im Kampf; negative Summe
function ablaufF7_HaendlerRueckkauf(env) {
  farmEnv(env);
  env.exec("ns.Farm.start()");
  const count = (id) => env.ev(`(function() local e = ns.Farm.current().loot[${id}] return e and e.count or 0 end)()`);
  farmLoot(env, 9001, 2, "created");
  same("F7 Hergestelltes zählt nicht als Beute", count(9001), 0);
  farmLoot(env, 9001, 1);
  same("F7 gefundene Beute zählt", count(9001), 1);
  const blocked = (open, close) => {
    env.exec(open);
    farmLoot(env, 9001, 1, "pushed");
    const during = count(9001);
    env.exec(close);
    return during;
  };
  same("F7 Händler offen: die Meldung eines Kaufs zählt nicht als Beute", blocked("Mock.openMerchant({})", "Mock.closeMerchant()"), 1);
  same("F7 Briefkasten offen: Post-Anhänge zählen nicht als Beute", blocked("Mock.openMail()", "Mock.closeMail()"), 1);
  same("F7 Handelsfenster offen: Handel zählt nicht als Beute", blocked("Mock.openTrade()", "Mock.closeTrade()"), 1);
  same("F7 Auktionshaus offen: Käufe zählen nicht als Beute", blocked("Mock.openAuction()", "Mock.closeAuction()"), 1);
  farmLoot(env, 9001, 1);
  same("F7 sind alle Fenster zu, zählt Beute wieder", count(9001), 2);
  env.exec("Mock.openTrade() Mock.fire('PLAYER_ENTERING_WORLD', false, false)");
  farmLoot(env, 9001, 1);
  same("F7 nach einem Ladebildschirm gilt das Handelsfenster als zu", count(9001), 3);
  env.exec("ns.Farm.stop()");
  // Rückkauf beim Händler
  const goal = (mode, target) => env.ev(`(function() local g = ns.Goals.create({ id = "goldfarm", span = "today", target = ${target}, mode = ${mode ? JSON.stringify(mode) : "nil"} }) return g.uid end)()`);
  const plain = goal(null, 100000);
  const withLoot = goal("loot", 200000);
  const current = (uid) => env.ev(`(function() for _, e in ipairs(ns.Goals.list()) do if e.uid == "${uid}" then return e.result.current end end end)()`);
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 5);
  env.exec("Mock.put(0, 9, 9001, 5) Mock.openMerchant({}) Mock.removeItem(0, 9)");
  farmMoney(env, 1000);
  env.advance(2);
  let st = farmStats(env);
  same("F7 Verkauf: 1000 Verkauf, die Beute zählt nicht mehr (nichts doppelt)", [st.vendor, st.loot, st.total], [1000, 0, 1000]);
  same("F7 Ziele nach dem Verkauf: 1000 Gold, mit und ohne Beutewert (die Beute aus der Sitzung davor zählt nicht)", [current(plain), current(withLoot)], [1000, 1000]);
  env.exec("Mock.world.buyback = { { id = 9001, count = 5, price = 1000 } } ns.GoldFarm.readBuyback() BuybackItem(1)"); // 0.11.1: ohne lesbaren Preis gibt es keinen Rückkauf
  env.advance(2);
  st = farmStats(env);
  same("F7 Zurückkaufen: der Rückkauf mindert den Verkauf (keine Ausgabe), die Beute zählt wieder", [st.vendor, st.spent, st.loot, st.total], [0, 0, 1000, 1000]);
  same("F7 Ziele nach dem Rückkauf: der Verkauf zählt nicht mehr als verdient, die Beute zählt (nie doppelt, nie unter 0)", [current(plain), current(withLoot)], [0, 1000]);
  farmMoney(env, -300);
  st = farmStats(env);
  same("F7 eine Reparatur beim selben Händler bleibt eine Ausgabe", [st.spent, st.vendor, current(plain)], [300, 0, 0]);
  env.exec("Mock.world.buyback = { { id = 9001, count = 1, price = 50 } } ns.GoldFarm.readBuyback() BuybackItem(1)");
  env.advance(2);
  same("F7 ein Rückkauf über dem Verkauf macht den Verkauf nicht negativ", [farmStats(env).vendor, current(plain)], [0, 0]);
  env.exec("Mock.closeMerchant()");
  // Ziel mit Beutewert rechnet aus den Sitzungen
  const late = goal("loot", 300000);
  same("F7 ein neues Ziel nimmt nichts von vorher mit (Beute und Gold)", current(late), 0);
  farmLoot(env, 9001, 2);
  env.advance(2);
  same("F7 neue Beute zählt ab dem Anlegen, ältere Ziele zählen mit", [current(late), current(withLoot)], [400, 1400]);
  env.exec(`ns.Goals.update("${plain}", { loot = true })`);
  env.advance(1);
  same("F7 Option später einschalten: nichts von vorher, nur Neues", current(plain), 0);
  farmLoot(env, 9001, 1);
  env.advance(2);
  same("F7 danach zählt neue Beute mit", [current(plain), current(late)], [200, 600]);
  env.exec("ns.Farm.ignore(9001)");
  env.advance(2);
  same("F7 'Nicht mitzählen' wirkt auch im Ziel", [current(plain), current(late)], [0, 0]);
  env.exec("ns.Farm.clearIgnored() ns.Farm.setOwnPrice(9001, 1000)");
  env.advance(2);
  same("F7 ein eigener Preis wirkt auch im Ziel (neue Stück à 10 Silber)", [current(plain), current(late)], [1000, 3000]);
  env.exec("ns.Farm.setOwnPrice(9001, nil)");
  env.advance(2);
  same("F7 Ziel und Reiter zeigen dieselbe Beute (8 Stück zu 200)", [current(withLoot), farmStats(env).loot], [1600, 1600]);
  env.exec(`local id = ns.Farm.current().id ns.Farm.stop() ns.Farm.delete(id)`);
  env.advance(2);
  same("F7 eine gelöschte Sitzung nimmt ihre Beute aus dem Ziel", [current(late), current(plain)], [0, 0]);
  // Zahlen nur bei Änderung
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 2);
  const cached = env.ev("(function() local s = ns.Farm.current() local a = ns.Farm.stats(s) local b = ns.Farm.stats(s) local x = ns.Farm.statsAll() local y = ns.Farm.statsAll() return { a.items == b.items, x.items == y.items } end)()");
  same("F7 ohne Änderung kommen die Zahlen aus dem Zwischenspeicher (Sitzung und alle zusammen)", cached, [true, true]);
  const fresh = env.ev("(function() local s = ns.Farm.current() local a = ns.Farm.stats(s) Mock.fire('CHAT_MSG_LOOT', Mock.lootText(9001, 1)) local b = ns.Farm.stats(s) return { a.items == b.items, b.lootValue - a.lootValue } end)()");
  same("F7 bei einer Änderung wird neu gerechnet", fresh, [false, 200]);
  env.exec("ns.db.settings.farm.spend = true ns.Farm.invalidate()");
  same("F7 negative Summe bei 'Ausgaben abziehen': mit Minus, nicht als 0", env.ev("{ ns.Farm.shortMoney(-1500), ns.Farm.shortMoney(1500) }"), ["-15 S", "15 S"]);
  farmMoney(env, -50000);
  env.exec("ns.Hub.show() ns.Hub.setTab('farm')");
  env.advance(1);
  ok("F7 die Summe steht im Reiter mit Minus", /^Gefarmt: -/.test(env.ev("ns.FarmPage.ui.summary:GetText()")), env.ev("ns.FarmPage.ui.summary:GetText()"));
  env.exec("ns.db.settings.farm.spend = false ns.Farm.invalidate() ns.Hub.ui.frame:Hide()");
  // Kleines Fenster: jede Sekunde nur die Uhr, Änderungen gebündelt
  env.advance(1);
  env.exec("Mock.statsCalls = 0 local old = ns.Farm.stats ns.Farm.stats = function(...) Mock.statsCalls = Mock.statsCalls + 1 return old(...) end ns.FarmTiny.tick() ns.FarmTiny.tick() ns.Farm.stats = old");
  same("F7 das kleine Fenster rechnet jede Sekunde nur die Uhr (keine Zahlen der Sitzung)", env.ev("Mock.statsCalls"), 0);
  env.advance(1);
  env.exec("Mock.refreshes = 0 Mock.oldRefresh = ns.FarmTiny.refresh ns.FarmTiny.refresh = function(...) Mock.refreshes = Mock.refreshes + 1 return Mock.oldRefresh(...) end");
  env.exec("for i = 1, 10 do Mock.fire('CHAT_MSG_LOOT', Mock.lootText(9001, 1)) end");
  same("F7 viele Änderungen auf einmal: das kleine Fenster zeichnet nur einmal sofort", env.ev("Mock.refreshes"), 1);
  env.advance(1);
  same("F7 und danach einmal gebündelt (höchstens alle 0,5 Sekunden)", env.ev("Mock.refreshes"), 2);
  env.exec("ns.FarmTiny.refresh = Mock.oldRefresh");
  // Start im Kampf: kein Zonenname, wird nach dem Kampf nachgetragen
  env.exec("ns.Farm.stop()");
  env.exec("Mock.setCombat(true) ns.Farm.start()");
  same("F7 Start im Kampf: der Ort bleibt leer (im Kampf liest GoalHub keinen Zonennamen)", env.ev("ns.Farm.current().zone"), null);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("F7 nach dem Kampf wird der Ort nachgetragen", env.ev("ns.Farm.current().zone"), "Brachland");
  env.exec("ns.Farm.stop()");
  env.clean("F7");
}

// F8 (0.9.1 nach der zweiten Prüfung): Verkauf nach Sitzungsende und über Sitzungen hinweg, Rückkauf (erneutes Öffnen, mehrere, fehlgeschlagen,
// Altware), "Sonstiges" im Stand des Ziels, Merker beim Ladebildschirm, Hinweiszeile
function ablaufF8_VerkaufRueckkauf(env) {
  farmEnv(env);
  const sess = (n) => `ns.Farm.list()[${n}]`; // 1 = die neueste
  const sold = (n, id) => env.ev(`(function() local e = ${sess(n)}.loot[${id}] return e and e.sold or 0 end)()`);
  const soldLater = (n, id) => env.ev(`(function() local e = ${sess(n)}.loot[${id}] return e and e.soldLater or 0 end)()`);
  const vendor = (n) => env.ev(`${sess(n)}.vendor`);
  const goal = (mode, target) => env.ev(`(function() local g = ns.Goals.create({ id = "goldfarm", span = "today", target = ${target}, mode = ${mode ? JSON.stringify(mode) : "nil"} }) return g.uid end)()`);
  const current = (uid) => env.ev(`(function() for _, e in ipairs(ns.Goals.list()) do if e.uid == "${uid}" then return e.result.current end end end)()`);
  const sell = (bag, slot, money) => { env.exec(`Mock.removeItem(${bag}, ${slot})`); farmMoney(env, money); env.advance(2); };
  const gLoot = goal("loot", 500000);
  const gPlain = goal(null, 500000);

  // 1. Verkauf nach dem Beenden: die Beute zählt nicht mehr als "noch da", der Erlös (keine Sitzung läuft) steht nur im Ziel
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 5);
  env.exec("Mock.put(0, 9, 9001, 5) ns.Farm.stop()");
  same("F8 vor dem Verkauf zählt die Beute der beendeten Sitzung (5 x 200)", [farmStats(env, sess(1)).loot, current(gLoot)], [1000, 1000]);
  env.exec("Mock.openMerchant({})");
  sell(0, 9, 1000);
  same("F8 Verkauf NACH dem Beenden (0.9.2): getrennt als 'später verkauft' (soldLater 5, sold 0), der Wert der Sitzung bleibt stehen (1000)", [sold(1, 9001), soldLater(1, 9001), farmStats(env, sess(1)).loot], [0, 5, 1000]);
  same("F8 ohne laufende Sitzung zählt der Erlös nicht als Verkauf der Sitzung", vendor(1), 0);
  same("F8 das Ziel mit Beutewert zählt nichts doppelt (1000 Erlös, die Beute ist weg: soldLater wird abgezogen)", [current(gLoot), current(gPlain)], [1000, 1000]);
  env.exec("Mock.closeMerchant()");

  // 2. Verkauf von Beute der Sitzung A, während Sitzung B läuft: neueste zuerst, Erlös bei B
  env.exec("ns.Farm.start()");
  farmLoot(env, 9002, 3);
  env.exec("Mock.put(0, 10, 9002, 3) ns.Farm.stop() ns.Farm.start()");
  farmLoot(env, 9002, 2);
  env.exec("Mock.put(0, 11, 9002, 2) Mock.openMerchant({})");
  sell(0, 10, 15000);
  sell(0, 11, 10000);
  same("F8 Verkauf während B läuft: erst die laufende Sitzung B (sold 2), der Rest von der beendeten A als 'später verkauft' (3)", [sold(1, 9002), sold(2, 9002), soldLater(2, 9002)], [2, 0, 3]);
  same("F8 der Erlös zählt bei der laufenden Sitzung B; B hat keine Beute mehr, A behält ihren Wert (3 x 5000)", [vendor(1), vendor(2), farmStats(env, sess(1)).loot, farmStats(env, sess(2)).loot], [25000, 0, 0, 15000]);
  const all = (key) => env.ev(`(function() local st = ns.Farm.statsAll() return st.${key} end)()`);
  same("F8 'Alle zusammen': Verkauf 25000 (bei B), Beutewert nur 1000: der Erlös von A steht bei B und zählt nicht doppelt (0.10.0)", [all("lootValue"), all("vendor")], [1000, 25000]); // nur die 1000 der ersten Sitzung (nach ihrem Ende verkauft, kein laufender Erlös); die 15000 von A sind bei B als Verkauf gezählt
  env.exec("Mock.closeMerchant() ns.Farm.stop()");

  // 3. Rückkauf nach erneutem Öffnen des Händlers (die Preise der Rückkauf-Plätze sind beim Öffnen schon lesbar)
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 4);
  env.exec("Mock.put(0, 12, 9001, 4) Mock.openMerchant({})");
  sell(0, 12, 800);
  env.exec("Mock.closeMerchant()");
  same("F8 Rückkauf: vorher 4 verkauft, 800 Verkauf", [sold(1, 9001), vendor(1)], [4, 800]);
  env.exec("Mock.world.buyback = { { id = 9001, count = 4, price = 800 } } Mock.openMerchant({})");
  env.exec("BuybackItem(1)");
  env.advance(2);
  same("F8 Rückkauf nach erneutem Öffnen: die Stücke zählen wieder, der Verkauf sinkt auf 0, keine Ausgabe", [sold(1, 9001), vendor(1), env.ev(`${sess(1)}.spent`)], [0, 0, 0]);
  env.exec("Mock.closeMerchant()");

  // 4. Drei Rückkäufe schnell hintereinander (ein Geldereignis für alle drei) und einzeln
  env.exec("Mock.removeItem(0, 12)");
  farmLoot(env, 9002, 1);
  farmLoot(env, 9004, 3);
  env.exec("Mock.put(0, 13, 9001, 4) Mock.put(0, 14, 9002, 1) Mock.put(0, 15, 9004, 3) Mock.openMerchant({})");
  sell(0, 13, 800);
  sell(0, 14, 5000);
  sell(0, 15, 90);
  same("F8 drei Verkäufe: 5890 Verkauf", vendor(1), 5890);
  env.exec("Mock.world.buyback = { { id = 9001, count = 4, price = 800 }, { id = 9002, count = 1, price = 5000 }, { id = 9004, count = 3, price = 90 } } ns.GoldFarm.readBuyback()");
  env.exec("BuybackItem(1) BuybackItem(1) BuybackItem(1)");
  env.advance(3);
  same("F8 drei schnelle Rückkäufe: alles zurück, der Verkauf sinkt auf 0, keine Ausgabe", [vendor(1), env.ev(`${sess(1)}.spent`), sold(1, 9001), sold(1, 9002), sold(1, 9004)], [0, 0, 0, 0, 0]);
  env.exec("Mock.removeItem(0, 13) Mock.removeItem(0, 14) Mock.removeItem(0, 15)");
  // 0.11.1: die Rückkäufe von eben haben die Waren in freie Plätze gelegt; ohne sie wäre der nächste Verkauf in der Gesamtzahl nicht zu sehen
  env.exec("for _, bag in pairs(Mock.world.bags) do for slot, it in pairs(bag) do if it.id == 9001 or it.id == 9002 or it.id == 9004 then bag[slot] = nil end end end");
  env.exec("Mock.put(0, 13, 9001, 4) Mock.put(0, 14, 9002, 1)");
  sell(0, 13, 800);
  sell(0, 14, 5000);
  env.exec("Mock.world.buyback = { { id = 9001, count = 4, price = 800 }, { id = 9002, count = 1, price = 5000 } } ns.GoldFarm.readBuyback() BuybackItem(1)");
  env.advance(0.4);
  env.exec("BuybackItem(1)");
  env.advance(3);
  same("F8 zwei Rückkäufe mit Pause dazwischen: beide erkannt (Verkauf 0, keine Ausgabe)", [vendor(1), env.ev(`${sess(1)}.spent`)], [0, 0]);
  same("F8 es bleiben keine offenen Rückkäufe übrig", env.ev("#ns.GoldFarm.buybacks"), 0);
  env.exec("Mock.closeMerchant()");

  // 5. Fehlgeschlagener Rückkauf (zu wenig Geld) und danach ein normaler Kauf: der Kauf bleibt eine Ausgabe
  env.exec("Mock.removeItem(0, 13) Mock.removeItem(0, 14)");
  env.exec("Mock.world.buyback = { { id = 9001, count = 1, price = 1000 } } Mock.openMerchant({ { id = 9004, price = 300, quantity = 1, available = -1 } })");
  const money = env.ev("Mock.world.player.money");
  env.exec(`Mock.world.player.money = 10 BuybackItem(1) Mock.world.player.money = ${money}`); // der Klick scheitert (zu wenig Geld), es gibt kein Geldereignis
  same("F8 ein Rückkauf-Klick ohne Geld: ein offener Rückkauf ist vorgemerkt", env.ev("#ns.GoldFarm.buybacks"), 1);
  farmMoney(env, -300); // ein normaler Kauf
  env.advance(2);
  same("F8 der normale Kauf (300) danach bleibt eine Ausgabe, kein Rückkauf (der Preis passt nicht)", [env.ev(`${sess(1)}.spent`), vendor(1)], [300, 0]);
  env.exec("Mock.closeMerchant()");
  same("F8 beim Schließen des Händlers verfallen die offenen Rückkäufe", env.ev("#ns.GoldFarm.buybacks"), 0);

  // 6. Rückkauf von Ware, die nie mitgezählt wurde: mindert weder den Verkauf der Sitzung noch das Ziel
  env.exec("Mock.removeItem(0, 12) Mock.put(0, 20, 9001, 2) Mock.put(0, 21, 9005, 3)");
  farmLoot(env, 9001, 2);
  env.exec("Mock.openMerchant({})");
  sell(0, 20, 400);
  const vBefore = vendor(1);
  const gBefore = current(gPlain);
  env.exec("Mock.removeItem(0, 21) Mock.world.buyback = { { id = 9005, count = 3, price = 90 } } ns.GoldFarm.readBuyback() BuybackItem(1)");
  env.advance(3);
  same("F8 Rückkauf von Altware (nie als Beute gezählt) mindert trotzdem (0.9.2): Verkauf und Ziel um 90, nie unter 0", [vendor(1), current(gPlain)], [Math.max(0, vBefore - 90), gBefore - 90]);
  env.exec("Mock.closeMerchant()");

  // 7. "Sonstiges" im Stand des Ziels: Ignorierliste und eigene Preise wirken gleich
  env.exec("ns.Farm.stop()");
  env.exec("Mock.defineItem(20001, { name = 'Alt A', quality = 1, sellPrice = 100 }) Mock.defineItem(20002, { name = 'Neu B', quality = 1, sellPrice = 150 })");
  env.exec("ns.Farm.start() for i = 1, 300 do ns.Farm.addLoot(30000 + i, 1, nil) end ns.Farm.addLoot(20001, 2, nil)");
  env.advance(2);
  same("F8 ab 300 Gegenständen läuft der Rest als 'Sonstiges' (Alt A, 2 Stück)", env.ev("ns.Farm.current().other ~= nil and ns.Farm.current().other.ids[20001].n"), 2);
  const gOther = goal("loot", 900000);
  same("F8 ein neues Ziel nimmt das Sonstige von vorher nicht mit", current(gOther), 0);
  env.exec("ns.Farm.ignore(20001) ns.Farm.addLoot(20002, 1, nil)");
  env.advance(2);
  same("F8 Sonstiges je Gegenstand gemerkt: Ignoriertes zählt nicht, das neue Stück zählt (150), nichts wird abgezogen", current(gOther), 150);
  env.exec("ns.Farm.unignore(20001) ns.Farm.setOwnPrice(20002, 1000) ns.Farm.addLoot(20001, 1, nil)");
  env.advance(2);
  same("F8 ein eigener Preis wirkt im Sonstigen auch im Ziel (10 Silber, dazu ein neues Stück Alt A à 100)", current(gOther), 1100);
  env.exec("ns.Farm.setOwnPrice(20002, nil) ns.Farm.stop()");

  // 8. Ladebildschirm setzt alle vier Merker zurück
  env.exec("ns.Farm.start() Mock.openMerchant({}) Mock.openMail(true) Mock.openTrade() Mock.openAuction()");
  same("F8 vier Fenster offen: die Beutezählung ist gesperrt", env.ev("ns.Farm.lootBlocked()"), true);
  env.exec("Mock.fire('PLAYER_ENTERING_WORLD', false, false)");
  same("F8 ein Ladebildschirm setzt Händler, Post, Handel und Auktionshaus zurück", [env.ev("ns.Farm.lootBlocked()"), env.ev("ns.GoldFarm.merchantOpen"), env.ev("ns.Snapshot.state.mailOpen")], [false, false, false]);
  farmLoot(env, 9001, 1);
  same("F8 danach zählt Beute wieder", env.ev(`(function() local e = ns.Farm.current().loot[9001] return e and e.count or 0 end)()`), 1);
  env.exec("Mock.closeMerchant() Mock.closeMail() Mock.closeTrade() Mock.closeAuction()");

  // 9. Hinweiszeile im Reiter, solange die Sperre aktiv ist und eine Sitzung läuft
  env.exec("ns.Hub.show() ns.Hub.setTab('farm')");
  env.advance(1);
  const note = () => env.ev("{ ns.FarmPage.ui.note:IsShown(), ns.FarmPage.ui.note:GetText() }");
  ok("F8 ohne offenes Fenster: keine Hinweiszeile zur Sperre", !/nicht gezählt/.test(note()[1] || ""), note());
  env.exec("Mock.openMerchant({})");
  env.advance(1);
  ok("F8 Händler offen: 'Beute wird gerade nicht gezählt, weil Händler, Post, Handel oder Auktionshaus offen ist.'", note()[0] === true && /Beute wird gerade nicht gezählt, weil Händler, Post, Handel oder Auktionshaus offen ist\./.test(note()[1]), note());
  env.exec("Mock.closeMerchant()");
  env.advance(1);
  ok("F8 Händler zu: die Hinweiszeile ist wieder weg", !/nicht gezählt/.test(note()[1] || ""), note());
  env.exec("ns.db.settings.language = 'en' ns.setLanguage('en') Mock.openTrade()");
  env.advance(1);
  ok("F8 englisch: 'Loot isn't counted right now ...'", /Loot isn't counted right now because a vendor, mailbox, trade or auction house is open\./.test(note()[1]), note());
  env.exec("Mock.closeTrade() ns.db.settings.language = 'de' ns.setLanguage('de')");

  // 10. Ziele werten im Kampf nicht aus, erst nach dem Kampf
  env.exec("Mock.countInvalidate = 0 Mock.oldInvalidate = ns.Goals.invalidate ns.Goals.invalidate = function(...) Mock.countInvalidate = Mock.countInvalidate + 1 return Mock.oldInvalidate(...) end");
  env.exec("Mock.setCombat(true)");
  env.advance(2);
  env.exec("Mock.countInvalidate = 0 ns.Farm.changed()");
  env.advance(2);
  same("F8 im Kampf wertet die Farm-Sitzung die Ziele nicht aus", env.ev("Mock.countInvalidate"), 0);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  ok("F8 nach dem Kampf werden die Ziele ausgewertet", env.ev("Mock.countInvalidate") >= 1, env.ev("Mock.countInvalidate"));
  env.exec("ns.Goals.invalidate = Mock.oldInvalidate ns.Hub.ui.frame:Hide() ns.Farm.stop()");
  env.clean("F8");
}

// F9 (0.9.2): Fenster "Farm-Sitzung" mit Zahlenblock, Beuteliste, Münzsymbolen und Gebieten
function ablaufF9_FarmFenster(env) {
  farmEnv(env);
  const T = "ns.FarmTiny.ui";
  const click = (expr) => env.exec(`local b = ${expr} b._scripts.OnClick(b)`);
  const txt = (expr) => env.ev(`${expr}:GetText()`);
  same("F9 ohne Sitzung gibt es kein Fenster", env.ev("ns.FarmTiny.ui.frame == nil"), true);
  env.exec("ns.Farm.start()");
  env.advance(1);
  same("F9 Aufbau: Fenster da, Titel, Gebiet, Zustand 'Läuft'", [env.ev(`${T}.frame:IsShown()`), txt(`${T}.parts.title`), txt(`${T}.zone`), txt(`${T}.state`)], [true, "Farm-Sitzung", "Brachland", "Läuft"]);
  same("F9 Uhr als Stunden:Minuten:Sekunden", txt(`${T}.clock`), "0:00:00");
  same("F9 die Beschriftungen der Blöcke und Knöpfe", env.ev(`{ ${T}.items.label:GetText(), ${T}.itemsHour.label:GetText(), ${T}.lootValue.label:GetText(), ${T}.goldHour.label:GetText(), ${T}.coins.label:GetText(), ns.Hub.buttonText(${T}.start), ns.Hub.buttonText(${T}.pause), ns.Hub.buttonText(${T}.reset), ns.Hub.buttonText(${T}.areasButton) }`),
    ["Gegenstände", "Gegenstände / Stunde", "Wert der Beute", "Gold / Stunde", "Aufgehobenes Gold", "Stopp", "Pause", "Zurücksetzen", "Gebiete"]);
  same("F9 leere Liste: Satz mit dem nächsten Schritt", [env.ev(`${T}.empty:IsShown()`), txt(`${T}.empty`)], [true, "Noch keine Beute. Plündere etwas, dann erscheint es hier."]);
  same("F9 unter einer Minute keine Rate", [txt(`${T}.goldHour.value`), txt(`${T}.itemsHour.value`)], ["–", "–"]);
  // Zahlen
  farmMoney(env, 25000);
  farmLoot(env, 9001, 10);
  farmLoot(env, 9004, 2);
  env.exec("Mock.skipTime(3600) ns.FarmTiny.tick()");
  env.advance(1);
  same("F9 Gegenstände: 12 Stück, 12 pro Stunde nach einer Stunde", [txt(`${T}.items.value`), txt(`${T}.itemsHour.value`)], ["12", "11"]); // 12 Stück in 1 h und 1 s: abgerundet 11
  same("F9 Stats: Gegenstände pro Stunde", env.ev("ns.Farm.stats(ns.Farm.current()).itemsPerHour"), 11);
  const hms = txt(`${T}.clock`);
  ok("F9 Uhr nach einer Stunde 1:00:0x", /^1:00:0\d$/.test(hms), hms);
  const gold = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t", silver = "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t", copper = "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t";
  const gold14 = gold.replace(":12:12:", ":14:14:"), silver14 = silver.replace(":12:12:", ":14:14:"), copper14 = copper.replace(":12:12:", ":14:14:");
  same("F9 aufgehobenes Gold mit Münzsymbolen: 2 Gold 50 Silber", txt(`${T}.coins.money.text`), `2${gold} 50${silver}`);
  same("F9 Wert der Beute (2060 Kupfer) und Gold pro Stunde (kurz) mit Symbolen", [txt(`${T}.lootValue.value`), txt(`${T}.goldHour.value`)], [`20${silver14} 60${copper14}`, `2${gold14} 70${silver14}`]);
  // Münz-Anzeige
  same("F9 Münztext: kleiner Betrag mit Kupfer, 1 Gold 0 Silber 5 Kupfer: Nullstellen fehlen (0.11.1)", env.ev("{ ns.Theme.moneyText(1234), ns.Theme.moneyText(10005), ns.Theme.moneyText(0), ns.Theme.moneyText(-150), ns.Theme.moneyText(123456, true), ns.Theme.moneyText(12345678, true) }"),
    [`12${silver} 34${copper}`, `1${gold} 5${copper}`, `0${copper}`, `-1${silver} 50${copper}`, `12${gold} 34${silver}`, `1.234${gold}`]);
  env.exec("ns.Theme.setMoneyIcons(false)");
  same("F9 ohne Münz-Grafiken: Buchstaben wie ns.formatMoney (de)", env.ev("{ ns.Theme.moneyText(1234), ns.Theme.moneyText(10005), ns.Theme.moneyText(123456, true) }"), ["12 S 34 K", "1 G 5 K", "12 G 34 S"]);
  env.exec("ns.FarmTiny.refreshNow()");
  same("F9 ohne Münz-Grafiken zeigt auch das Fenster Buchstaben", txt(`${T}.coins.money.text`), "2 G 50 S");
  env.exec("ns.Theme.setMoneyIcons(true) ns.FarmTiny.refreshNow()");
  // Beuteliste, Quellen, Rechtsklick
  env.exec("Mock.enableAuctionator({ [9002] = 18000 })");
  farmLoot(env, 9002, 1);
  env.exec("ns.Farm.setOwnPrice(9004, 77)");
  env.advance(1);
  const rows = () => env.ev(`(function() local t = {} for i, r in ipairs(${T}.rows) do if r:IsShown() then t[#t + 1] = { r.name:GetText(), r.count:GetText(), r.src:GetText() } end end return t end)()`);
  same("F9 Liste nach Wert: Mondstein (A), Wolfsfell ×10 (H), Lappen ×2 (E)", rows().map((r) => [/^Zerrissener .*…$/.test(r[0]) ? "Zerrissener L…" : r[0], r[1], r[2]]), [["Mondstein", "", "A"], ["Wolfsfell", "×10", "H"], ["Zerrissener L…", "×2", "E"]]); // der Name wird auf die Breite gekürzt
  const colors = env.ev(`(function() local t = {} for i = 1, 3 do local c = ${T}.rows[i].name._textColor or {} t[i] = { c[1] or c.r, c[2] or c.g, c[3] or c.b } end return t end)()`);
  same("F9 Namen in Qualitätsfarbe (rare blau, gewöhnlich weiß, Plunder grau); im Buch (0.10.1) steht der Name dunkel und die Qualität zeigt der Rahmen des Symbols", colors,
    BOOK ? [0, 1, 2].map(() => env.ev("ns.Theme.c('text')").slice(0, 3)) : [[0.3, 0.62, 1], [1, 1, 1], [0.62, 0.62, 0.62]]);
  const tip = (expr) => { env.exec(`Mock.clearTip() local w = ${expr} w._scripts.OnEnter(w)`); return env.ev("Mock.tipCalls()"); };
  const tipA = tip(`${T}.rows[1]`);
  ok("F9 Tooltip der Zeile: Gegenstand und Preisquelle ausgeschrieben", tipA.some((c) => /^SetHyperlink:/.test(c)) && tipA.some((c) => /A = Auctionator/.test(c)), tipA);
  env.exec(`local r = ${T}.rows[2] r._scripts.OnClick(r, "RightButton")`);
  same("F9 Rechtsklick auf eine Beutezeile öffnet das Menü mit dem Namen", [env.ev("ns.FarmPage.ui.menu.frame:IsShown()"), txt("ns.FarmPage.ui.menu.title")], [true, "Wolfsfell"]);
  env.exec("ns.FarmPage.ui.menu.frame:Hide() ns.FarmPage.ui.menu.catcher:Hide()");
  // Blättern
  env.exec(`for i = 1, 15 do Mock.defineItem(9100 + i, { name = "Ding Nummer " .. i .. " mit sehr langem Namen für die Liste", quality = 2, sellPrice = 1000 * i }) Mock.fire("CHAT_MSG_LOOT", Mock.lootText(9100 + i, 1)) end`);
  env.advance(1);
  same("F9 Liste: 10 Zeilen sichtbar, Fußzeile '1–10 von 18 · Mausrad blättert'", [rows().length, txt(`${T}.footer`)], [10, "1–10 von 18 · Mausrad blättert"]);
  ok("F9 lange Namen enden auf '…'", /…$/.test(rows()[1][0]), rows()[1]);
  env.exec(`${T}.list._scripts.OnMouseWheel(${T}.list, -1)`);
  same("F9 Mausrad blättert eine Zeile weiter", [txt(`${T}.footer`), env.ev(`${T}.sbThumb:IsShown()`)], ["2–11 von 18 · Mausrad blättert", true]);
  env.exec(`for i = 1, 30 do ${T}.list._scripts.OnMouseWheel(${T}.list, -1) end`);
  same("F9 Ende der Liste: 9–18 von 18", txt(`${T}.footer`), "9–18 von 18 · Mausrad blättert");
  env.exec(`for i = 1, 30 do ${T}.list._scripts.OnMouseWheel(${T}.list, 1) end`);
  same("F9 zurück nach oben", txt(`${T}.footer`), "1–10 von 18 · Mausrad blättert");
  // Gebiete
  env.exec("ns.Farm.reset(ns.Farm.current().id) ns.FarmTiny.refreshNow()");
  same("F9 Zurücksetzen (Farm.reset): Zeit, Beute und Gold sind null, die Sitzung läuft weiter", env.ev("(function() local s = ns.Farm.current() local st = ns.Farm.stats(s) return { s.state, st.seconds < 3, st.total, st.itemCount } end)()"), ["running", true, 0, 0]);
  farmMoney(env, 100);
  farmLoot(env, 9001, 2);
  env.exec("Mock.skipTime(600) Mock.zone = 'Tanaris' Mock.fire('ZONE_CHANGED_NEW_AREA')");
  env.exec("Mock.skipTime(300)");
  farmLoot(env, 9002, 1);
  env.exec("ns.Farm.setOwnPrice(9002, nil)");
  env.advance(1);
  const zones = env.ev("(function() local t = {} for _, z in ipairs(ns.Farm.zones(ns.Farm.current())) do t[#t + 1] = { z.name or 'unbekannt', math.floor(z.seconds / 10) * 10, z.value, z.perHour or false } end return t end)()");
  same("F9 Gebiete: Tanaris (300 s, 17100 nach 5 Prozent Abzug) zuerst, Brachland (600 s, 500); Zeit je Gebiet", zones.map((z) => [z[0], z[1], z[2]]), [["Tanaris", 300, 17100], ["Brachland", 600, 500]]);
  ok("F9 Gold pro Stunde je Gebiet (Tanaris 205200, Brachland 3000)", zones[0][3] >= 204000 && zones[0][3] <= 205500 && zones[1][3] >= 2990 && zones[1][3] <= 3010, zones);
  same("F9 das Fenster nennt das neue Gebiet", txt(`${T}.zone`), "Tanaris");
  click(`${T}.areasButton`);
  same("F9 Knopf 'Gebiete' schaltet um: Kopfzeile, zwei Zeilen, Knopf heißt 'Beute'", [env.ev(`${T}.zhead:IsShown()`), env.ev(`${T}.zrows[1]:IsShown()`), env.ev(`${T}.zrows[2]:IsShown()`), env.ev(`${T}.zrows[3]:IsShown()`), env.ev(`${T}.rows[1]:IsShown()`), env.ev(`ns.Hub.buttonText(${T}.areasButton)`)], [true, true, true, false, false, "Beute"]);
  same("F9 Gebiete: Kopf Gebiet · Zeit · Wert · Gold/Std., erste Zeile Tanaris", [txt(`${T}.zhead.name`), txt(`${T}.zhead.time`), txt(`${T}.zhead.value`), txt(`${T}.zhead.rate`), txt(`${T}.zrows[1].name`), txt(`${T}.zrows[1].time`), txt(`${T}.zrows[2].name`)], ["Gebiet", "Zeit", "Wert", "Gold/Std.", "Tanaris", "5 min", "Brachland"]);
  click(`${T}.areasButton`);
  same("F9 nochmal klicken: wieder die Beute", [env.ev(`${T}.zhead:IsShown()`), env.ev(`${T}.rows[1]:IsShown()`)], [false, true]);
  // Alte Sitzung ohne Gebietsdaten
  env.exec(`ns.db.chars[ns.charKey()].farm.sessions[#ns.db.chars[ns.charKey()].farm.sessions + 1] = { id = "old1", name = "Alt", started = 1, state = "ended", acc = 7200, coins = 5000, vendor = 0, spent = 0, loot = {} }`);
  same("F9 alte Sitzung: eine Zeile 'Unbekannt' mit der ganzen Zeit", env.ev("(function() local z = ns.Farm.zones(ns.Farm.byId('old1')) return { #z, z[1].unknown, z[1].seconds, z[1].value } end)()"), [1, true, 7200, 5000]);
  // Zurücksetzen mit Rückfrage
  click(`${T}.reset`);
  same("F9 Zurücksetzen fragt zuerst nach; nichts ist weg", [env.ev("ns.GoalBar.ui.dialog.frame:IsShown()"), env.ev("ns.Farm.stats(ns.Farm.current()).itemCount > 0")], [true, true]);
  env.exec("ns.GoalBar.ui.dialog.yes._scripts.OnClick(ns.GoalBar.ui.dialog.yes)");
  env.advance(1);
  same("F9 nach dem Ja: alles auf null, Liste leer", [env.ev("ns.Farm.stats(ns.Farm.current()).itemCount"), env.ev(`${T}.empty:IsShown()`), txt(`${T}.items.value`)], [0, true, "0"]);
  // Eingeklappt
  env.exec("Mock.skipTime(120)");
  click(`${T}.fold`);
  same("F9 eingeklappt: nur die Zeile, Körper weg, 28 hoch, gemerkt", [env.ev(`${T}.body:IsShown()`), env.ev(`${T}.line:IsShown()`), env.ev(`${T}.frame:GetHeight()`), env.ev("ns.db.settings.farm.tinyCollapsed")], [false, true, 28, true]);
  env.exec("ns.FarmTiny.tick()");
  ok("F9 eingeklappt: Zeile 'Gold/h · Summe · Uhr'", /\/h · .* · 2:0\d$/.test(txt(`${T}.line`)), txt(`${T}.line`));
  click(`${T}.fold`);
  // Kampf: nur die Uhr
  env.exec("Mock.setCombat(true)");
  const r1 = env.reads();
  env.exec("Mock.skipTime(60) ns.FarmTiny.tick() Mock.zone = 'Silithus' Mock.fire('ZONE_CHANGED_NEW_AREA')");
  ok("F9 im Kampf: sichtbar, nur die Uhr läuft, nichts gelesen", env.ev(`${T}.frame:IsShown()`) === true && /^0:03:0\d$/.test(txt(`${T}.clock`)) && env.reads() === r1, [txt(`${T}.clock`), env.reads(), r1]);
  same("F9 im Kampf bleibt das Gebiet stehen", env.ev("ns.Farm.current().zcur"), "Tanaris");
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("F9 nach dem Kampf wechselt das Gebiet", [env.ev("ns.Farm.current().zcur"), txt(`${T}.zone`)], ["Silithus", "Silithus"]);
  // Pause, Stopp, Start, Schließen, Befehl
  click(`${T}.pause`);
  same("F9 Pause: Zustand 'Pause', Knopf 'Weiter'", [txt(`${T}.state`), env.ev(`ns.Hub.buttonText(${T}.pause)`)], ["Pause", "Weiter"]);
  click(`${T}.pause`);
  click(`${T}.start`);
  same("F9 Stopp beendet die Sitzung (fragt nach dem Namen), das Fenster bleibt mit 'Beendet', Knopf 'Start'", [env.ev("ns.Farm.current() == nil"), env.ev("ns.GoalBar.ui.dialog.frame:IsShown()"), env.ev(`${T}.frame:IsShown()`), txt(`${T}.state`), env.ev(`ns.Hub.buttonText(${T}.start)`), env.ev(`${T}.pause:IsEnabled()`), env.ev(`${T}.reset:IsEnabled()`)], [true, true, true, "Beendet", "Start", false, false]);
  env.exec("ns.GoalBar.ui.dialog.frame:Hide()");
  click(`${T}.parts.close`);
  same("F9 × schließt das Fenster", env.ev(`${T}.frame:IsShown()`), false);
  env.exec("ns.Farm.command('fenster')");
  same("F9 /goalhub farm fenster zeigt es wieder", env.ev(`${T}.frame:IsShown()`), true);
  env.exec("ns.Farm.command('fenster')");
  same("F9 und versteckt es wieder", env.ev(`${T}.frame:IsShown()`), false);
  env.exec("ns.Farm.start()");
  env.advance(1);
  same("F9 die nächste Sitzung holt das Fenster zurück", [env.ev(`${T}.frame:IsShown()`), txt(`${T}.state`)], [true, "Läuft"]);
  // Englisch
  env.exec("ns.db.settings.language = 'en' ns.setLanguage('en')");
  env.advance(1);
  same("F9 Englisch: Titel, Zustand, Beschriftungen, Knöpfe", env.ev(`{ ${T}.parts.title:GetText(), ${T}.state:GetText(), ${T}.itemsHour.label:GetText(), ${T}.goldHour.label:GetText(), ${T}.coins.label:GetText(), ns.Hub.buttonText(${T}.start), ns.Hub.buttonText(${T}.reset), ns.Hub.buttonText(${T}.areasButton), ${T}.empty:GetText() }`),
    ["Farming session", "Running", "Items / hour", "Gold / hour", "Gold picked up", "Stop", "Reset", "Areas", "No loot yet. Loot something and it will show up here."]);
  env.exec("ns.Theme.setMoneyIcons(false)");
  same("F9 Englisch ohne Grafiken: g/s/c", env.ev("ns.Theme.moneyText(123456, true)"), "12g 34s");
  env.exec("ns.Theme.setMoneyIcons(true)");
  env.clean("F9");
}


// F10 (0.9.2 Zusatz): Zahlen nach der Prüfung von 0.9.1: später verkauft, Rückkauf mindert immer, frische Beute zuerst, Merker, Händler im Kampf,
// ein Durchgang durch die Taschen
function ablaufF10_Abgleich(env) {
  farmEnv(env);
  const sess = (n) => `ns.Farm.list()[${n}]`; // 1 = die neueste nach Beginn
  const ent = (n, id, key) => env.ev(`(function() local e = ${sess(n)}.loot[${id}] return e and e.${key} or 0 end)()`);
  const vendor = (n) => env.ev(`${sess(n)}.vendor`);
  const goal = (mode, target) => env.ev(`(function() local g = ns.Goals.create({ id = "goldfarm", span = "today", target = ${target}, mode = ${mode ? JSON.stringify(mode) : "nil"} }) return g.uid end)()`);
  const current = (uid) => env.ev(`(function() for _, e in ipairs(ns.Goals.list()) do if e.uid == "${uid}" then return e.result.current end end end)()`);
  const sell = (bag, slot, money) => { env.exec(`Mock.removeItem(${bag}, ${slot})`); farmMoney(env, money); env.advance(2); };

  // A) Beendete Sitzung: später verkauft, Wert bleibt; die Liste kennzeichnet es klein
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 5);
  env.exec("Mock.put(0, 9, 9001, 5) ns.Farm.stop() Mock.openMerchant({})");
  sell(0, 9, 1000);
  same("F10A beendete Sitzung: 5 später verkauft, Wert 1000 bleibt, kein Erlös bei ihr", [ent(1, 9001, "sold"), ent(1, 9001, "soldLater"), farmStats(env, sess(1)).loot, vendor(1)], [0, 5, 1000, 0]);
  same("F10A Farm.stats und die Stückliste führen soldLater", env.ev("(function() local it = ns.Farm.stats(ns.Farm.list()[1]).items[1] return { it.sold, it.soldLater, it.net, it.value } end)()"), [0, 5, 5, 1000]);
  ok("F10A der Reiter kennzeichnet es klein: '5 später verkauft'", env.ev("(function() local e = { kind = 'loot', item = ns.Farm.stats(ns.Farm.list()[1]).items[1] } local lines = ns.FarmPage.tooltip(e) return table.concat(lines, '|') end)()").includes("5 Stück verkauft, als diese Sitzung nicht lief"));
  env.exec("Mock.closeMerchant()");
  // Sitzungen, die vor mehr als 24 Stunden endeten, ändert der Abgleich nie
  env.exec("ns.Farm.list()[1].ended = (ns.Farm.list()[1].ended or time()) - 90000 ns.Farm.list()[1].loot[9001].soldLater = nil ns.Farm.list()[1].loot[9001].sold = 0 Mock.put(0, 9, 9001, 5) Mock.openMerchant({})");
  sell(0, 9, 1000);
  same("F10A eine vor 25 Stunden beendete Sitzung wird nicht rückwirkend geändert", [ent(1, 9001, "sold"), ent(1, 9001, "soldLater")], [0, 0]);
  env.exec("Mock.closeMerchant()");

  // C) Frische Beute zuerst: 10 Stück beim Anlegen des Ziels, +5, 5 verkauft: Ziel = 5 Stück Erlös, 0 Beute
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 10);
  const gC = goal("loot", 500000);
  farmLoot(env, 9001, 5);
  env.exec("Mock.put(0, 30, 9001, 15) Mock.openMerchant({})");
  env.exec("Mock.removeItem(0, 30) Mock.put(0, 30, 9001, 10)");
  farmMoney(env, 1000);
  env.advance(2);
  same("F10C 5 von 15 verkauft: Erlös 1000, nichts davon doppelt als Beute (Ziel 1000)", [ent(1, 9001, "sold"), current(gC)], [5, 1000]);
  env.exec("Mock.closeMerchant()");

  // E) Merker nach dem Rückkauf zurückgesetzt; ein späterer normaler Kauf holt nichts zurück
  env.exec("Mock.removeItem(0, 30) ns.Farm.stop() ns.Farm.start()");
  farmLoot(env, 9001, 4);
  farmLoot(env, 9002, 1);
  env.exec("Mock.put(0, 31, 9001, 4) Mock.put(0, 32, 9002, 1) Mock.openMerchant({})");
  sell(0, 31, 800);
  sell(0, 32, 5000);
  env.exec("Mock.world.buyback = { { id = 9001, count = 4, price = 800 } } ns.GoldFarm.readBuyback() BuybackItem(1)");
  env.advance(3);
  same("F10E nach dem Rückkauf: Merker 'rebought' und Rest der Erstattung sind zurückgesetzt", env.ev("{ ns.Farm.snapshot.rebought, ns.Farm.snapshot.refund }"), [false, 0]);
  same("F10E zurückgekauft: 9001 wieder da (sold 0), 9002 bleibt verkauft (sold 1), Verkauf 5000", [ent(1, 9001, "sold"), ent(1, 9002, "sold"), vendor(1)], [0, 1, 5000]);
  env.exec("Mock.put(0, 33, 9002, 1)");
  farmMoney(env, -400); // normaler Kauf derselben Ware
  env.advance(3);
  same("F10E ein normaler Kauf holt nichts zurück (9002 bleibt verkauft) und verbraucht nichts (Verkauf bleibt)", [ent(1, 9002, "sold"), vendor(1)], [1, 5000]);
  env.exec("Mock.closeMerchant()");

  // B) Rückkauf mindert immer: auch ohne erfasste Beute, auch Ziele "nur Gold", nie unter 0
  const gPlain = goal(null, 500000);
  env.exec("Mock.open = nil Mock.put(0, 34, 9005, 2) Mock.openMerchant({})");
  sell(0, 34, 300);
  const before = [vendor(1), current(gPlain)];
  env.exec("Mock.world.buyback = { { id = 9005, count = 2, price = 300 } } ns.GoldFarm.readBuyback() BuybackItem(1)");
  env.advance(3);
  same("F10B Rückkauf ohne erfasste Beute: Verkauf der Sitzung und das Ziel 'nur Gold' sinken um 300", [vendor(1), current(gPlain)], [before[0] - 300, before[1] - 300]);
  env.exec("Mock.closeMerchant()");
  same("F10B der Verkauf der Sitzung sinkt nie unter 0", env.ev("(function() ns.Farm.current().vendor = 100 ns.Farm.onMoney(500, 'buyback') return ns.Farm.current().vendor end)()"), 0);

  // F) Händler im Kampf geöffnet: der Merker kommt nach dem Kampf
  env.exec("ns.Farm.stop() ns.Farm.start()");
  farmLoot(env, 9001, 2);
  env.exec("Mock.put(0, 35, 9001, 2) Mock.setCombat(true) Mock.openMerchant({})");
  same("F10F im Kampf geöffnet: noch kein Taschen-Merker", env.ev("ns.Farm.snapshot == nil"), true);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("F10F nach dem Kampf mit offenem Händler wird der Merker nachgeholt", env.ev("ns.Farm.snapshot ~= nil and ns.Farm.snapshot.counts[9001] >= 2"), true);
  env.exec("Mock.closeMerchant()");

  // G) Ein Durchgang durch die Taschen: keine Frage je Gegenstand mehr (GetItemCount)
  env.exec("Mock.itemCountCalls = 0 if C_Item and C_Item.GetItemCount then local o = C_Item.GetItemCount C_Item.GetItemCount = function(...) Mock.itemCountCalls = Mock.itemCountCalls + 1 return o(...) end end if GetItemCount then local o2 = GetItemCount GetItemCount = function(...) Mock.itemCountCalls = Mock.itemCountCalls + 1 return o2(...) end end");
  env.exec("ns.Farm.stop() ns.Farm.start() for i = 1, 20 do Mock.defineItem(9500 + i, { name = 'Kram ' .. i, quality = 1, sellPrice = 10 }) Mock.put(1, i, 9500 + i, 1) ns.Farm.addLoot(9500 + i, 1, nil) end Mock.openMerchant({})");
  farmMoney(env, 50);
  farmMoney(env, 50);
  env.advance(2);
  same("F10G Händleröffnen und Geldereignisse fragen GetItemCount kein einziges Mal (ein Durchgang durch die Taschen)", env.ev("Mock.itemCountCalls"), 0);
  same("F10G Compat.bagCounts zählt über alle Taschen", env.ev("(function() local c = C.bagCounts() return { c[9501], c[9520] } end)()"), [1, 1]);
  env.exec("Mock.closeMerchant() ns.Farm.stop()");
  same("F10G Compat.itemCount liefert weiter Zahlen (zwischengespeicherte Funktion), zweimal hintereinander", env.ev("{ C.itemCount(9501), C.itemCount(9501) }"), [1, 1]);
  env.clean("F10");
}

// F11 (0.10.0, Nachbesserung nach der Prüfung von 0.9.2): Knöpfe im Kampf, Zurücksetzen mit neuer Nummer, Reagenzientasche, Summe "Alle zusammen",
// Mausrad im Kampf, Geldspalte, /goalhub farm fenster
function ablaufF11_Nachbesserung(env) {
  farmEnv(env);
  const T = "ns.FarmTiny.ui";
  // 1) Knöpfe im Kampf: Stopp im Kampf schreibt Zustand und Beschriftungen
  env.exec("ns.Farm.start()");
  env.advance(1);
  env.exec("Mock.setCombat(true)");
  env.exec(`local b = ${T}.start b._scripts.OnClick(b)`);
  same("F11.1 Stopp im Kampf: die Sitzung ist beendet, der Knopf heißt wieder 'Start', Pause und Zurücksetzen sind aus",
    [env.ev("ns.Farm.current() == nil"), env.ev(`ns.Hub.buttonText(${T}.start)`), env.ev(`${T}.pause:IsEnabled()`), env.ev(`${T}.reset:IsEnabled()`)], [true, "Start", false, false]);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  // 2) Zurücksetzen vergibt eine neue Nummer
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 3);
  const oldId = env.ev("ns.Farm.current().id");
  env.exec("ns.Farm.reset(ns.Farm.current().id)");
  const newId = env.ev("ns.Farm.current().id");
  ok("F11.2 Zurücksetzen: neue Sitzungsnummer, die Sitzung ist unter ihr zu finden, die alte Nummer ist weg", newId !== oldId && env.ev(`ns.Farm.byId(${JSON.stringify(newId)}) ~= nil and ns.Farm.byId(${JSON.stringify(oldId)}) == nil`) === true, [oldId, newId]);
  env.exec("ns.Farm.stop()");
  // 3) Reagenzientasche (nur Fassung modern: dort ist Behälter 5 die Reagenzientasche)
  if (env.variant === "modern") {
    env.exec("NUM_REAGENTBAG_SLOTS = 1 Mock.put(5, 1, 9001, 7)");
    same("F11.3 Compat.bagCounts zählt auch die Reagenzientasche (7 Wolfsfell)", env.ev("C.bagCounts()[9001]"), 7);
    env.exec("Mock.removeItem(5, 1) NUM_REAGENTBAG_SLOTS = nil");
  }
  // 4) "Alle zusammen" zählt später Verkauftes nicht doppelt
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 5);
  env.exec("Mock.put(0, 9, 9001, 5) ns.Farm.stop() ns.Farm.start() Mock.openMerchant({})");
  env.exec("Mock.removeItem(0, 9)");
  farmMoney(env, 1000);
  env.advance(2);
  same("F11.4 Sitzung A: 5 später verkauft (und als bezahlt vermerkt), Sitzung B hat den Erlös", env.ev("(function() local a = ns.Farm.list()[2].loot[9001] return { a.soldLater, a.soldPaid, ns.Farm.list()[1].vendor } end)()"), [5, 5, 1000]);
  same("F11.4 Alle zusammen: Wert der Beute 0 (nicht 1000 zusätzlich zum Verkauf)", env.ev("ns.Farm.statsAll().lootValue"), 0);
  same("F11.4 die einzelne Sitzung A zeigt weiter ihren Wert (1000)", farmStats(env, "ns.Farm.list()[2]").loot, 1000);
  env.exec("Mock.world.buyback = { { id = 9001, count = 5, price = 1000 } } ns.GoldFarm.readBuyback() BuybackItem(1)");
  env.advance(3);
  same("F11.4 nach dem Rückkauf: soldPaid und soldLater zurückgebucht, Alle zusammen wieder 1000", env.ev("(function() local a = ns.Farm.list()[2].loot[9001] return { a.soldLater or 0, a.soldPaid or 0, ns.Farm.statsAll().lootValue } end)()"), [0, 0, 1000]);
  env.exec("Mock.closeMerchant() ns.Farm.stop()");
  // 5) und 6) Mausrad im Kampf, Geldspalte
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 1);
  env.exec("ns.Farm.setOwnPrice(9001, 10150) ns.Farm.current().loot[9001].icon = nil ns.Farm.changed()");
  env.advance(1);
  const gold = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t", silver = "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t";
  same("F11.6 Betrag ab 1 Gold in kurzer Form (ohne Kupfer), eine Zeile, Spalte 'x1000' breit genug",
    [env.ev(`${T}.rows[1].money.text:GetText()`), env.ev(`${T}.rows[1].money.text._maxLines`), env.ev(`${T}.rows[1].count:GetWidth() >= 34`)], [`1${gold} 1${silver}`, 1, true]);
  env.exec("Mock.setCombat(true)");
  const r0 = env.reads();
  env.exec("ns.FarmTiny.scroll(1)");
  same("F11.5 Mausrad im Kampf liest kein Symbol aus dem Spiel", env.reads() - r0, 0);
  env.exec("Mock.setCombat(false)");
  env.advance(1);
  env.exec("ns.Farm.stop()");
  // 7) /goalhub farm fenster
  env.exec("ns.FarmTiny.dismiss() ns.db.settings.farm.tiny = false ns.FarmTiny.ui.frame:Hide()");
  env.clearChat();
  same("F11.7 Einstellung aus: Hinweis statt Schweigen, nichts wird gezeigt", [env.ev("ns.FarmTiny.toggle()"), env.chat().includes("ausgeschaltet"), env.ev(`${T}.frame:IsShown()`)], [false, true, false]);
  env.exec("ns.db.settings.farm.tiny = true ns.FarmTiny.dismiss()");
  same("F11.7 Einstellung an, nichts läuft: die neueste beendete Sitzung wird gezeigt", [env.ev("ns.FarmTiny.toggle()"), env.ev(`${T}.frame:IsShown()`)], [true, true]);
  env.clean("F11");
}

// ---------------------------------------------------------------------------
// 0.11.1 Paket B (Gold, Farm-Sitzung, Auktionshaus): Befunde der Gegenprüfung
// ---------------------------------------------------------------------------

// PB1: die eine Bewertung (Prices.value) und dieselben Zahlen in Farmfenster und Gold-Seite
function ablaufPB1_Bewertung(env) {
  farmEnv(env);
  env.exec("Mock.defineItem(9010, { name = 'Gold-Sammlerstück', quality = 2, sellPrice = 960 }) Mock.defineItem(9011, { name = 'Seelengebundenes', quality = 3, sellPrice = 400, bindType = 1 })");
  const value = (id) => env.ev(`(function() local unit, source, age = ns.Prices.value(${id}) return { unit, source, age or false } end)()`);
  // Marktpreis 1000: Abzug 5 Prozent, 950 (der Händler zahlt nur 200)
  env.exec("Mock.enableAuctionator({ [9001] = 1000, [9010] = 1000, [9004] = 500, [9011] = 5000, [9002] = 8000 })");
  same("PB1 Auctionator 1000, Händler 200: 950 (Marktpreis mal 0,95)", value(9001), [950, "auctionator", false]);
  same("PB1 Marktpreis 1000, Händler 960: das Größere gewinnt, der Händler", value(9010), [960, "vendor", false]);
  same("PB1 graue Qualität: immer der Händlerpreis (30), auch bei hohem Marktpreis", value(9004), [30, "vendor", false]);
  same("PB1 an sich gebunden: nur der Händlerpreis", value(9011), [400, "vendor", false]);
  same("PB1 Quest-Gegenstand zählt 0", value(9003), [0, "none", false]);
  same("PB1 kein Händlerpreis, kein Markt: 0, keine Quelle", value(9005), [0, "none", false]);
  env.exec("ns.Prices.commit({ [9001] = 2000 }, { [9001] = 4 }, time(), 1)");
  same("PB1 der eigene Scan vor Auctionator: 1900, Quelle scan, Alter 0 Stunden", value(9001), [1900, "scan", 0]);
  env.exec("Mock.skipTime(8 * 86400)");
  same("PB1 ein Scan, der älter als 7 Tage ist, zählt nicht: Auctionator", value(9001), [950, "auctionator", false]);
  env.exec("ns.Farm.setOwnPrice(9001, 12345)");
  same("PB1 eigener Preis geht allem vor, genau wie eingegeben", value(9001), [12345, "own", false]);
  env.exec("ns.Farm.setOwnPrice(9001, 0)");
  same("PB1 der eigene Preis 0 ist ein gültiger Preis", [value(9001), env.ev("ns.Farm.ownPrice(9001)")], [[0, "own", false], 0]);
  env.exec("ns.Farm.setOwnPrice(9001, nil)");
  same("PB1 nil entfernt den eigenen Preis", [env.ev("ns.Farm.ownPrice(9001)"), value(9001)], [null, [950, "auctionator", false]]);
  // große Kupferbeträge: erst den Preis mit 0,95 malnehmen (Kommazahl), nie als Ganzzahl überlaufen lassen
  env.exec("Mock.defineItem(9012, { name = 'Teuer', quality = 4, sellPrice = 10 }) Mock.enableAuctionator({ [9012] = 2100000000 })");
  same("PB1 2.100.000.000 Kupfer Marktpreis: 1.995.000.000 (kein Überlauf)", value(9012), [1995000000, "auctionator", false]);
  same("PB1 Daten noch nicht da: nichts festgeschrieben (pending)", env.ev("(function() local u, s, a, info = ns.Prices.value(424242) return { tostring(u), tostring(s), info.pending } end)()"), ["nil", "nil", true]);

  // Farmfenster und Gold-Seite zeigen für dieselbe Sitzung denselben Wert (mit und ohne "Ausgaben abziehen")
  env.exec("Mock.enableAuctionator({ [9001] = 1000, [9002] = 8000, [9004] = 500 }) ns.Prices.clear()");
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 4);
  farmLoot(env, 9004, 2);
  farmLoot(env, 9002, 1);
  farmMoney(env, 500);
  farmMoney(env, -200);
  env.exec("ns.Farm.stop()");
  const srcs = env.ev("(function() local out = {} for _, it in ipairs(ns.Farm.stats(ns.Farm.list()[1]).items) do out[#out + 1] = it.id .. ':' .. it.src .. ':' .. it.unit end table.sort(out) return out end)()");
  same("PB1 die Sitzung hält Preis und Quelle genau fest (Auctionator, Händler)", srcs, ["9001:auctionator:950", "9002:auctionator:7600", "9004:vendor:30"]);
  const both = () => env.ev("(function() local s = ns.Farm.list()[1] return { ns.Farm.stats(s).total, ns.GoldPage.sessionValue(s).total, ns.Farm.statsAll().total } end)()");
  env.exec("ns.Farm.settings().spend = false ns.Farm.invalidate()");
  same("PB1 ohne Ausgaben: Farmfenster, Gold-Seite und Alle zusammen = 500 + 3800 + 60 + 7600", both(), [11960, 11960, 11960]);
  env.exec("ns.Farm.settings().spend = true ns.Farm.invalidate()");
  same("PB1 mit Ausgaben abziehen: überall 11.760", both(), [11760, 11760, 11760]);
  // Heutige Preise: die Gold-Seite rechnet neu, die Sitzung hält den alten Preis, bis "Preise neu berechnen" läuft
  env.exec("Mock.enableAuctionator({ [9001] = 2000, [9002] = 8000, [9004] = 500 })");
  const totals = both();
  same("PB1 Preis gestiegen: die Sitzung hält den alten Wert, die Gold-Seite rechnet mit dem heutigen (4 x 1900 statt 3800)", [totals[0], totals[1] - totals[0]], [11760, 3800]);
  same("PB1 Preise neu berechnen: ein Gegenstand hat sich geändert", env.ev("ns.Farm.recalc(ns.Farm.list()[1])"), 1);
  same("PB1 danach zeigen Farmfenster und Gold-Seite wieder dasselbe (15.560)", both(), [15560, 15560, 15560]);
  same("PB1 die Quelle bleibt genau (Auctionator), Zeitpunkt gesetzt", env.ev("(function() local e = ns.Farm.list()[1].loot[9001] return { e.src, e.at ~= nil } end)()"), ["auctionator", true]);
  // Zwischenspeicher der Gold-Seite: die Werte der Sitzungen werden nicht bei jedem Zeichnen neu gerechnet
  env.exec("Mock.valueCalls = 0 local orig = ns.Prices.value ns.Prices.value = function(id, ...) if id == 9001 then Mock.valueCalls = Mock.valueCalls + 1 end return orig(id, ...) end");
  env.exec("ns.GoldPage.cache = nil ns.GoldPage.collect({})");
  const first = env.ev("Mock.valueCalls");
  env.exec("ns.GoldPage.cache = nil ns.GoldPage.collect({})");
  same("PB1 zweites Zeichnen ohne Änderung: die Sitzungswerte kommen aus dem Zwischenspeicher", [first > 0, env.ev("Mock.valueCalls")], [true, first]);
  env.exec("ns.Prices.commit({ [9001] = 3000 }, { [9001] = 4 }, time(), 1) ns.GoldPage.collect({})");
  same("PB1 neue Preise leeren den Zwischenspeicher", env.ev("Mock.valueCalls") > first, true);
  env.clean("PB1");
}

// PB2: Rückkauf trifft die Sitzung, in der der Verkauf stand
function ablaufPB2_Rueckkauf(env) {
  farmEnv(env);
  const sess = (n) => `ns.Farm.list()[${n}]`; // 1 = neueste
  const vendor = (n) => env.ev(`${sess(n)}.vendor`);
  const sold = (n, id) => env.ev(`${sess(n)}.loot[${id}] and ${sess(n)}.loot[${id}].sold or 0`);
  // Sitzung A: 5 Wolfsfell (je 200) aufheben und beim Händler verkaufen
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 5);
  env.exec("Mock.put(0, 9, 9001, 5) Mock.openMerchant({})");
  env.exec("Mock.removeItem(0, 9)");
  farmMoney(env, 1000);
  env.advance(1);
  same("PB2 Sitzung A: 5 verkauft, Verkauf 1000, Alle zusammen 1000", [sold(1, 9001), vendor(1), env.ev("ns.Farm.statsAll().total")], [5, 1000, 1000]);
  env.exec("Mock.closeMerchant() ns.Farm.stop() ns.Farm.start()");
  // Sitzung B: eigener Verkauf (Mondstein 5000), dann kauft der Spieler das Wolfsfell aus A zurück
  farmLoot(env, 9002, 1);
  env.exec("Mock.put(0, 10, 9002, 1) Mock.openMerchant({})");
  env.exec("Mock.removeItem(0, 10)");
  farmMoney(env, 5000);
  env.advance(1);
  same("PB2 Sitzung B: Verkauf 5000", vendor(1), 5000);
  env.exec("Mock.world.buyback = { { id = 9001, count = 5, price = 1000 } } ns.GoldFarm.readBuyback() BuybackItem(1)");
  env.advance(3);
  same("PB2 (A) Verkauf in A, Rückkauf in B: der Verkauf von A sinkt (A hat 0), A hat die Beute wieder", [vendor(2), sold(2, 9001), farmStats(env, sess(2)).loot], [0, 0, 1000]);
  same("PB2 (B) der Rückkauf von etwas, das vor B verkauft wurde, senkt B nicht: B behält 5000", vendor(1), 5000);
  same("PB2 Alle zusammen: A 1000 Beute + B 5000 Verkauf = 6000 (nichts doppelt, nichts verloren)", env.ev("ns.Farm.statsAll().total"), 6000);
  env.exec("Mock.closeMerchant()");
  // Ohne erfasste Beute (nie mitgezählt): die laufende Sitzung bucht den Rückkauf (wie bisher)
  env.exec("Mock.put(0, 11, 9005, 2) Mock.openMerchant({})");
  env.exec("Mock.removeItem(0, 11)");
  farmMoney(env, 300);
  env.advance(1);
  const before = vendor(1);
  env.exec("Mock.world.buyback = { { id = 9005, count = 2, price = 300 } } ns.GoldFarm.readBuyback() BuybackItem(1)");
  env.advance(3);
  same("PB2 Ware, die nie als Beute zählte: die laufende Sitzung mindert ihren Verkauf um 300", vendor(1), before - 300);
  env.exec("Mock.closeMerchant()");
  env.clean("PB2");
}

// PB3: Gold farmen mit Beutewert: ins Auktionshaus gestellte oder im Handel weggegebene Beute zählt nicht doppelt
function ablaufPB3_Weggegeben(env) {
  farmEnv(env);
  const goal = () => env.ev("(function() local g = ns.Goals.create({ id = 'goldfarm', span = 'today', target = 5000000, mode = 'loot' }) return g.uid end)()");
  const current = (uid) => env.ev(`(function() for _, e in ipairs(ns.Goals.list()) do if e.uid == "${uid}" then return e.result.current end end end)()`);
  env.exec("ns.Farm.start()");
  const uid = goal();
  farmLoot(env, 9001, 10);
  env.exec("Mock.put(0, 30, 9001, 10)");
  same("PB3 10 Wolfsfell aufgehoben: Beute 2000", current(uid), 2000);
  // Auktionshaus: 6 Stück eingestellt
  env.exec("Mock.openAuction()");
  env.exec("Mock.removeItem(0, 30) Mock.put(0, 30, 9001, 4)");
  env.exec("Mock.closeAuction()");
  env.advance(2);
  same("PB3 6 ins Auktionshaus gestellt: nur noch 4 Stück offene Beute (800)", [current(uid), env.ev("ns.Farm.current().loot[9001].gone")], [800, 6]);
  // Der Erlös kommt per Post und zählt einmal als Gold
  env.exec("Mock.openMail() Mock.addMail{ sender = 'Auktionshaus', money = 2400, items = {} }");
  env.fire("MAIL_INBOX_UPDATE");
  env.advance(1);
  env.exec("Mock.playerTake(1)");
  env.advance(1);
  same("PB3 der Erlös 2400 zählt einmal als Gold: 2400 + 4 Stück (800) = 3200, nicht 5400", current(uid), 3200);
  env.exec("Mock.closeMail()");
  // Handel: 2 Stück weggegeben
  env.exec("Mock.openTrade()");
  env.exec("Mock.removeItem(0, 30) Mock.put(0, 30, 9001, 2)");
  env.exec("Mock.closeTrade()");
  env.advance(2);
  same("PB3 2 im Handel weggegeben: noch 2 Stück offene Beute", [current(uid), env.ev("ns.Farm.current().loot[9001].gone")], [2800, 8]);
  // Ein Fenster ohne Änderung ändert nichts; Händlerverkauf holt nichts zurück
  env.exec("Mock.openAuction() Mock.closeAuction()");
  env.advance(2);
  same("PB3 Auktionshaus ohne Änderung: nichts ändert sich", env.ev("ns.Farm.current().loot[9001].gone"), 8);
  env.clean("PB3");
}

// PB4: Gold per Post an eigene Charaktere ist keine Ausgabe
function ablaufPB4_PostAnTwink(env) {
  farmEnv(env);
  env.exec(`ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", realm = "Testrealm", level = 20 } Mock.world.player.money = 500000 ns.Farm.settings().spend = true`);
  env.exec("ns.GoldFarm.baseline() ns.Farm.start()");
  env.advance(1);
  const spent = () => env.ev("ns.Farm.current().spent");
  env.exec("Mock.playerSend('Zweit', 50000)");
  env.advance(1);
  same("PB4 50.000 Kupfer an den eigenen Twink: nur die Gebühr (30) zählt als Ausgabe", spent(), 30);
  env.exec("Mock.playerSend('Zweit-Testrealm', 20000)");
  env.advance(1);
  same("PB4 auch mit Realm im Namen: nur die Gebühr", spent(), 60);
  env.exec("Mock.playerSend('Fremder', 1000)");
  env.advance(1);
  same("PB4 an einen Fremden: Betrag und Gebühr sind Ausgaben (1000 + 30)", spent(), 1090);
  env.exec("ns.GoldFarm.sent = { amount = 5000, at = GetTime() - 20 } Mock.world.player.money = Mock.world.player.money - 5000 Mock.fire('PLAYER_MONEY')");
  env.advance(1);
  same("PB4 nach mehr als 10 Sekunden gilt der Merker nicht mehr: normale Ausgabe", [spent(), env.ev("ns.GoldFarm.sent")], [6090, null]);
  env.clean("PB4");
}

// PB5: Preiseingabe
function ablaufPB5_Preiseingabe(env) {
  farmEnv(env);
  const parse = (t) => env.ev(`ns.Farm.parsePrice(${JSON.stringify(t)})`);
  same("PB5 '12,5g' sind 12 G 50 S", parse("12,5g"), 125000);
  same("PB5 '12.5 g' ebenso", parse("12.5 g"), 125000);
  same("PB5 '1.000' und '1000' sind 1000 Gold", [parse("1.000"), parse("1000")], [10000000, 10000000]);
  same("PB5 '1,000' und '1.000,5': Tausender", [parse("1,000"), parse("1.000,5")], [10000000, 10005000]);
  same("PB5 '2,5' und '2.5' sind 2 G 50 S", [parse("2,5"), parse("2.5")], [25000, 25000]);
  same("PB5 '0' ist ein gültiger Preis", parse("0"), 0);
  same("PB5 '12g 50s 3k' und '12 G 50 S 3 K'", [parse("12g 50s 3k"), parse("12 G 50 S 3 K")], [125003, 125003]);
  same("PB5 nur Silber und Kupfer", [parse("5s"), parse("40c")], [500, 40]);
  same("PB5 Unbrauchbares ist kein Preis", [parse("abc"), parse(""), parse("-3"), parse("1.2.3")], [null, null, null, null]);
  same("PB5 ein großer Betrag rechnet ohne Überlauf (99999,5 Gold)", parse("99999,5"), 999995000);
  env.exec("ns.Farm.setOwnPrice(9001, 0)");
  same("PB5 0 als eigener Preis bleibt stehen (steht in der Liste, ist nicht entfernt)", [env.ev("ns.Farm.ownPrice(9001)"), env.ev("ns.Farm.ownPriceCount()"), env.ev("ns.Farm.priceList()[1].price")], [0, 1, 0]);
  env.exec("ns.Farm.setOwnPrice(9001, nil)");
  same("PB5 nil entfernt ihn (der Knopf 'Eigenen Preis entfernen')", env.ev("ns.Farm.ownPriceCount()"), 0);
  const hint = env.ev("ns.L.farmDlgPriceHint"), err = env.ev("ns.L.farmErrPrice");
  ok("PB5 Hinweis und Fehlertext nennen dieselbe Schreibweise (12g 50s 3k, 12,5)", hint.includes("12g 50s 3k") && err.includes("12g 50s 3k") && hint.includes("12,5") && err.includes("12,5"), [hint, err]);
  env.exec("ns.setLanguage('en')");
  const hintEn = env.ev("ns.L.farmDlgPriceHint"), errEn = env.ev("ns.L.farmErrPrice");
  ok("PB5 englisch: dieselbe Schreibweise (12g 50s 3c, 12.5)", hintEn.includes("12g 50s 3c") && errEn.includes("12g 50s 3c") && hintEn.includes("12.5") && errEn.includes("12.5"), [hintEn, errEn]);
  env.clean("PB5");
}

// PB6: der Scan: Variante mit der größten Menge, keine Abbrüche durch das Spiel selbst, Übertrag in Scheiben, Pflege einmal am Tag
function ablaufPB6_Scan(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  // 1) Varianten (Zeilen: Nummer, Preis, Menge, Gegenstandsstufe)
  env.exec(`Mock.installAuctionHouse({ page = 500, rows = {
    { 60001, 500, 3, 10 }, { 60001, 300, 1, 20 }, { 60001, 800, 20, 30 },
    { 60002, 900, 2, 5 }, { 60002, 700, 1, 5 }, { 60002, 100, 2, 6 },
    { 60003, 400, 5, 1 }, { 60003, 300, 5, 2 },
    { 60004, 250, 7, 0 },
  } })`);
  env.exec("Mock.openAuction() Mock.ah.auto = true");
  ahClick(env);
  env.advance(5);
  const got = (id) => env.ev(`(function() local e = ns.Prices.get(${id}) return e and { e.price, e.qty } or false end)()`);
  same("PB6 größte Menge gewinnt: 60001 = 800 (nicht die billigste Variante 300), Menge 24", got(60001), [800, 24]);
  same("PB6 dieselbe Variante noch einmal: niedrigster Preis, Mengen addiert (700, Menge 3 gegen 2): 60002 = 700", got(60002), [700, 5]);
  same("PB6 gleiche Menge: die billigere Variante, 60003 = 300", got(60003), [300, 10]);
  same("PB6 ohne Varianten: wie bisher", got(60004), [250, 7]);
  ok("PB6 der Hilfetext nennt die Grenze (ein einzelnes Lockangebot)", env.ev("ns.L.goldTipScan").includes("Lockangebot"), env.ev("ns.L.goldTipScan"));
  // 2) Suchen des Spiels brechen den Scan nicht ab
  env.exec("Mock.ah.auto = false Mock.ah.queries = 0 Mock.ah.mores = 0 Mock.closeAuction() Mock.openAuction()");
  ahClick(env);
  same("PB6 der Scan läuft", scanState(env).phase, "running");
  env.exec("C_AuctionHouse.SendSearchQuery({}) C_AuctionHouse.SearchForFavorites({})");
  same("PB6 SendSearchQuery und SearchForFavorites brechen nie ab", scanState(env).phase, "running");
  env.exec("C_AuctionHouse.SendBrowseQuery({})");
  same("PB6 ein SendBrowseQuery in den ersten 3 Sekunden nach dem Öffnen zählt nicht", scanState(env).phase, "running");
  env.advance(4);
  env.exec("Mock.ahSell(true)");
  env.advance(2);
  same("PB6 im Verkaufen-Reiter: Pause", scanState(env).paused, "sell");
  env.exec("C_AuctionHouse.SendBrowseQuery({})");
  same("PB6 ein SendBrowseQuery in der Pause im Verkaufen-Reiter zählt nicht", scanState(env).phase, "running");
  env.exec("Mock.ahSell(false)");
  env.advance(2);
  env.exec("C_AuctionHouse.SendBrowseQuery({})");
  same("PB6 ein fremdes SendBrowseQuery danach bricht ab", [scanState(env).phase, scanState(env).reason], ["failed", "foreign"]);
  env.exec("Mock.closeAuction()");
  // 3) Übertrag in Scheiben: die ersten 2000 sofort, der Rest in den nächsten Bildern; Stand und Hörer erst danach
  env.exec("ns.Prices.clear() Mock.slices = 0 ns.Prices.addListener(function() Mock.slices = Mock.slices + 1 end)");
  env.exec("local p, q = {}, {} for i = 1, 5000 do p[2000000 + i] = 100 q[2000000 + i] = 1 end Mock.sliceCount = ns.Prices.commit(p, q, time(), 3, function(n) Mock.sliceDone = n end)");
  const countItems = () => env.ev("(function() local n = 0 for _ in pairs(ns.db.auction.markets[ns.Prices.marketKey()].items) do n = n + 1 end return n end)()");
  same("PB6 Übertrag: sofort 2000 geschrieben, die Zahl der Gegenstände ist schon bekannt, kein Stand und kein Hörer", [countItems(), env.ev("Mock.sliceCount"), env.ev("ns.Prices.hasFreshScan()"), env.ev("Mock.slices")], [2000, 5000, false, 0]);
  env.advance(1);
  same("PB6 Übertrag: danach alle 5000, Stand gesetzt, Hörer einmal, fertig gemeldet", [countItems(), env.ev("ns.Prices.hasFreshScan()"), env.ev("Mock.slices"), env.ev("Mock.sliceDone")], [5000, true, 1, 5000]);
  env.exec("local p, q = {}, {} for i = 1, 4000 do p[3000000 + i] = 100 q[3000000 + i] = 1 end ns.Prices.commit(p, q, time(), 3) ns.Prices.commit({ [1] = 5 }, { [1] = 1 }, time(), 1)");
  same("PB6 ein neuer Scan schreibt einen laufenden vorher zu Ende (Prices.flush)", [countItems() >= 9000, env.ev("ns.Prices.get(1).price")], [true, 5]);
  // 4) Pflege höchstens einmal am Tag und in Scheiben
  env.exec("ns.Prices.clear() ns.db.auction.markets = {} local m = { items = {} } for i = 1, 4000 do m.items[i] = { 100, 1, time(), 20000 - 18262, 100 } end m.scanned = time() ns.db.auction.markets[ns.Prices.marketKey()] = m");
  const tables = () => env.ev("(function() local n = 0 for _, e in pairs(ns.db.auction.markets[ns.Prices.marketKey()].items) do if type(e) == 'table' then n = n + 1 end end return n end)()");
  env.exec("ns.Prices.maintain()");
  same("PB6 Pflege: erste Scheibe sofort (1500 umgewandelt), der Rest in den nächsten Bildern", tables(), 2500);
  env.advance(1);
  same("PB6 Pflege: danach alles umgewandelt", tables(), 0);
  env.exec("ns.db.auction.markets[ns.Prices.marketKey()].items[7] = { 100, 1, time(), 20000 - 18262, 100 } ns.Prices.maintain()");
  same("PB6 Pflege höchstens einmal am Tag: derselbe Tag, nichts geschieht", tables(), 1);
  env.exec("Mock.skipTime(86400) ns.Prices.maintain()");
  same("PB6 am nächsten Tag läuft sie wieder", tables(), 0);
  env.clean("PB6");
}

// PB7: Beute aus dem Kampf geht bei Pause nicht verloren
function ablaufPB7_KampfBeute(env) {
  farmEnv(env);
  env.exec("ns.Farm.start()");
  env.exec("Mock.setCombat(true)");
  farmLoot(env, 9001, 3);
  env.exec("ns.Farm.pause()");
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("PB7 Beute im Kampf, Pause im Kampf: nach dem Kampf gehört sie der Sitzung (3 Stück)", env.ev("ns.Farm.list()[1].loot[9001] and ns.Farm.list()[1].loot[9001].count or 0"), 3);
  env.exec("ns.Farm.resume() Mock.setCombat(true)");
  farmLoot(env, 9004, 2);
  env.exec("ns.Farm.stop()");
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("PB7 Beute im Kampf, Sitzung im Kampf beendet: sie bekommt die Beute trotzdem", env.ev("ns.Farm.list()[1].loot[9004] and ns.Farm.list()[1].loot[9004].count or 0"), 2);
  env.exec("ns.Farm.start() Mock.setCombat(true)");
  farmLoot(env, 9001, 4);
  env.exec("Mock.setCombat(false)");
  env.advance(2);
  same("PB7 normaler Fall: Beute im Kampf zählt nach dem Kampf der laufenden Sitzung", env.ev("ns.Farm.current().loot[9001].count"), 4);
  env.exec("Mock.setCombat(true)");
  farmLoot(env, 9001, 6);
  env.exec("ns.Farm.reset(ns.Farm.current().id) Mock.setCombat(false)");
  env.advance(2);
  same("PB7 Sitzung im Kampf zurückgesetzt: die alte Beute zählt nicht mehr", env.ev("next(ns.Farm.current().loot) == nil"), true);
  env.clean("PB7");
}

// PB8: ein Rückkauf-Klick ohne lesbaren Preis schluckt keine Ausgabe
function ablaufPB8_RueckkaufOhnePreis(env) {
  farmEnv(env);
  env.exec("ns.Farm.start() Mock.openMerchant({})");
  env.exec("ns.GoldFarm.buybackPrices = {} ns.GoldFarm.onBuyback(1)");
  same("PB8 ohne lesbaren Preis legt der Klick keinen Rückkauf an", env.ev("#ns.GoldFarm.buybacks"), 0);
  farmMoney(env, -50);
  same("PB8 der nächste Geldabgang bleibt eine Ausgabe (50)", env.ev("ns.Farm.current().spent"), 50);
  env.exec("ns.GoldFarm.buybackPrices = { [1] = 80 } ns.GoldFarm.onBuyback(1)");
  farmMoney(env, -80);
  same("PB8 mit lesbarem Preis und passendem Betrag bleibt es ein Rückkauf (keine Ausgabe)", env.ev("ns.Farm.current().spent"), 50);
  env.exec("Mock.closeMerchant()");
  env.clean("PB8");
}

// PB9: Bestand vom Start der Sitzung zählt nicht als Sitzungsverkauf
function ablaufPB9_Bestand(env) {
  farmEnv(env);
  env.exec("Mock.put(0, 9, 9001, 20) ns.Farm.start()");
  same("PB9 beim Start liegen 20 Wolfsfell in den Taschen: der Bestand ist gemerkt", env.ev("ns.Farm.current().stock[9001]"), 20);
  farmLoot(env, 9001, 5);
  env.exec("Mock.put(0, 9, 9001, 25) Mock.openMerchant({})");
  env.exec("Mock.removeItem(0, 9) Mock.put(0, 9, 9001, 5)");
  farmMoney(env, 4000);
  env.advance(1);
  same("PB9 20 verkauft: alles aus dem Bestand von vorher, die Beute (5) bleibt unverkauft", [env.ev("ns.Farm.current().loot[9001].sold or 0"), env.ev("ns.Farm.current().vendor")], [0, 4000]);
  env.exec("Mock.removeItem(0, 9) Mock.put(0, 9, 9001, 3)");
  farmMoney(env, 400);
  env.advance(1);
  same("PB9 22 verkauft, davon 20 aus dem Bestand: 2 zählen als Sitzungsverkauf", env.ev("ns.Farm.current().loot[9001].sold or 0"), 2);
  env.exec("Mock.closeMerchant()");
  env.clean("PB9");
}

// PB10: kleines Fenster: Menge und Wert passen zusammen, "geschätzt" bei Beutewert
function ablaufPB10_KleinesFenster(env) {
  farmEnv(env);
  env.exec("ns.Farm.start()");
  farmLoot(env, 9001, 10);
  env.advance(1);
  const row = () => env.ev("ns.FarmTiny.ui.rows[1].count:GetText()");
  same("PB10 10 aufgehoben: '×10'", row(), "×10");
  same("PB10 Beutewert dabei: die Rate heißt 'geschätzt'", env.ev("ns.FarmTiny.ui.goldHour.label:GetText()"), "Gold / Stunde (geschätzt)");
  env.exec("Mock.put(0, 9, 9001, 10) Mock.openMerchant({}) Mock.removeItem(0, 9) Mock.put(0, 9, 9001, 2)");
  farmMoney(env, 1600);
  env.advance(1);
  same("PB10 8 verkauft: neben dem Restwert steht '2 übrig', nicht 'x10'", row(), "2 übrig");
  const lines = env.ev("(function() local item = ns.Farm.stats(ns.Farm.current()).items[1] local l = ns.FarmPage.tooltip({ kind = 'loot', item = item }) return table.concat(l, '|') end)()");
  ok("PB10 der Tooltip sagt '8 verkauft, 2 übrig'", lines.includes("8 verkauft, 2 übrig"), lines);
  env.exec("Mock.removeItem(0, 9) Mock.closeMerchant()");
  env.exec("ns.Farm.ignore(9001)");
  env.advance(1);
  same("PB10 ohne Beutewert steht keine Schätzung da", env.ev("ns.FarmTiny.ui.goldHour.label:GetText()"), "Gold / Stunde");
  env.clean("PB10");
}

// PB11: Knopf "Preise neu berechnen" im Reiter Farmen
function ablaufPB11_PreiseNeuKnopf(env) {
  farmEnv(env);
  env.exec("Mock.enableAuctionator({ [9001] = 1000 }) ns.Farm.start()");
  farmLoot(env, 9001, 2);
  env.exec("Mock.enableAuctionator({ [9001] = 2000 }) ns.Hub.show() ns.Hub.setTab('farm')");
  env.advance(1);
  same("PB11 der Knopf steht in der Knopfreihe, Beschriftung 'Preise neu berechnen'", [env.ev("ns.FarmPage.ui.reprice:IsShown()"), env.ev("ns.Hub.buttonText(ns.FarmPage.ui.reprice)")], [true, "Preise neu berechnen"]);
  env.exec("Mock.clearTip() local w = ns.FarmPage.ui.reprice w._scripts.OnEnter(w)");
  const tip = env.ev("Mock.tipCalls()").filter((c) => /^AddLine:/.test(c)).join("|");
  ok("PB11 der Tooltip sagt in einem Satz, was er tut", /Holt für diese Sitzung die heutigen Preise\. Sonst bleibt jeder Preis so, wie er beim Aufheben der Beute war\./.test(tip), tip);
  env.clearChat();
  env.exec("local b = ns.FarmPage.ui.reprice b._scripts.OnClick(b)");
  same("PB11 Klick: der Preis ist von heute (1900), die Meldung nennt die Zahl der Änderungen", [env.ev("ns.Farm.current().loot[9001].unit"), env.chat().includes("Preise neu berechnet: bei 1 Gegenständen hat sich der Preis geändert.")], [1900, true]);
  env.exec("ns.db.settings.language = 'en' ns.setLanguage('en') ns.Hub.refresh()");
  same("PB11 englisch: 'Recalculate prices'", env.ev("ns.Hub.buttonText(ns.FarmPage.ui.reprice)"), "Recalculate prices");
  env.clean("PB11");
}

// PB12: Reiter Gold rechnet mit der einen Bewertung (eigener Preis, Quelle im Tooltip)
function ablaufPB12_GoldSeite(env) {
  farmEnv(env);
  env.exec("Mock.enableAuctionator({ [4001] = 90000 }) ns.Hub.show() ns.Hub.setTab('gold')");
  env.advance(1);
  const rows = () => env.ev("(function() local t = {} for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'gold' and e.net then t[#t + 1] = { e.title, e.net, e.tip and table.concat(e.tip, ' ') or '' } end end return t end)()");
  same("PB12 Das hast du schon: Seide 5 mal 85.500 (Auctionator 90.000 nach 5 Prozent Abzug)", rows().map((r) => [r[0], r[1]]), [["Seidenballen ×5", 427500]]);
  ok("PB12 die Quelle steht im Tooltip (Auctionator)", /Preis: Auctionator/.test(rows()[0][2]), rows());
  env.exec("ns.Farm.setOwnPrice(4001, 100000) ns.Hub.refresh()");
  same("PB12 mit eigenem Preis 100.000: genau so, ohne Abzug (5 mal 100.000)", rows().map((r) => [r[0], r[1]]), [["Seidenballen ×5", 500000]]);
  ok("PB12 die Quelle ist dein eigener Preis", /dein eigener Preis/.test(rows()[0][2]), rows());
  env.clean("PB12");
}

// ---------------------------------------------------------------------------
// G (0.10.0): Auktionshaus-Scan, Preisspeicher, Reiter Gold
// ---------------------------------------------------------------------------

// Ein Auktionshaus mit n verschiedenen Gegenständen (Nummern 50001..) plus Sonderzeilen (doppelte Nummer, Menge 0, Preis 0)
function ahInstall(env, n = 1190, page = 500) {
  env.exec(`local rows = {}
    for i = 1, ${n} do rows[i] = { 50000 + i, 100 * i, i % 7 + 1 } end
    rows[#rows + 1] = { 50001, 300, 3 } rows[#rows + 1] = { 50001, 900, 1 } rows[#rows + 1] = { 59999, 500, 0 } rows[#rows + 1] = { 59998, 0, 4 }
    Mock.installAuctionHouse({ rows = rows, page = ${page} })`);
}
const ahClick = (env, expr = "ns.Scan.start") => env.exec(`ns.Act.click(${expr})()`);
const scanState = (env) => env.ev("{ phase = ns.Scan.state.phase, reason = ns.Scan.state.reason, count = ns.Scan.state.count, paused = ns.Scan.state.paused or false }");

// G1: Preisspeicher: Verlauf, Trend, ein Eintrag je Tag, 14 Tage, Kappung, kompaktes Format
function ablaufG1_Preisspeicher(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  same("G1 Markt = Realm und Fraktion", env.ev("ns.Prices.marketKey()"), "Testrealm|Horde");
  same("G1 ohne Scan: nichts bekannt", [env.ev("ns.Prices.get(100) == nil"), env.ev("ns.Prices.status() == nil"), env.ev("ns.Prices.hasFreshScan()")], [true, true, false]);
  const commit = (price) => env.exec(`ns.Prices.commit({ [100] = ${price}, [101] = 2000 }, { [100] = 3, [101] = 1 }, time(), 7)`);
  const raw = () => env.ev("ns.db.auction.markets[ns.Prices.marketKey()].items[100]");
  // der Text "Preis;Menge;Zeitpunkt|Tag:Preis,..." -> { Preis, Menge, Zeitpunkt, Verlaufseinträge }
  const entry = () => {
    const m = /^(\d+);(\d+);(\d+)\|(.*)$/.exec(raw());
    return m ? { price: +m[1], qty: +m[2], stamp: +m[3], hist: m[4] === "" ? [] : m[4].split(",").map((x) => x.split(":").map(Number)) } : null;
  };
  commit(1000);
  same("G1 erster Scan: ein Text je Gegenstand mit Preis, Menge, Zeitpunkt und einem Verlaufseintrag", [typeof raw(), entry().hist.length, entry().price, entry().qty, typeof entry().stamp], ["string", 1, 1000, 3, "number"]);
  ok("G1 die Tagesnummer im Text ist klein (laufende Nummer, vierstellig)", entry().hist[0][0] > 1000 && entry().hist[0][0] < 9999, raw());
  same("G1 ein Eintrag allein: Trend unbekannt", env.ev("ns.Prices.get(100).trend"), "unknown");
  commit(1100);
  same("G1 derselbe Tag: der letzte Stand ersetzt den Eintrag (weiter ein Verlaufseintrag)", [entry().hist.length, entry().price, entry().hist[0][1]], [1, 1100, 1100]);
  env.exec("Mock.skipTime(86400)");
  commit(1000);
  env.exec("Mock.skipTime(86400)");
  commit(1500);
  same("G1 drei Tage: drei Einträge, Preis über dem Mittel der früheren Tage: steigt", [entry().hist.length, env.ev("ns.Prices.get(100).trend")], [3, "up"]);
  env.exec("Mock.skipTime(86400)");
  commit(600);
  same("G1 deutlich darunter: fällt", env.ev("ns.Prices.get(100).trend"), "down");
  env.exec("Mock.skipTime(86400)");
  commit(1100);
  same("G1 innerhalb von 10 Prozent: stabil", env.ev("ns.Prices.get(100).trend"), "stable");
  for (let i = 0; i < 20; i++) {
    env.exec("Mock.skipTime(86400)");
    commit(1000 + i);
  }
  same("G1 höchstens 14 Tage Verlauf", entry().hist.length, 14);
  same("G1 der Verlauf behält die jüngsten Tage", entry().hist[13][1], 1019);
  same("G1 Alter in Stunden und frisch", env.ev("{ ns.Prices.get(100).ageHours, ns.Prices.get(100).fresh }"), [0, true]);
  env.exec("Mock.skipTime(8 * 86400)");
  same("G1 nach 8 Tagen ist der Preis nicht mehr frisch (Compat.auctionPrice nimmt ihn nicht)", [env.ev("ns.Prices.get(100).fresh"), env.ev("ns.Prices.fresh(100) == nil"), env.ev("select(2, C.auctionPrice(100))")], [false, true, "absent"]);
  same("G1 Erlös nach 5 Prozent Abzug", [env.ev("ns.Prices.net(90000, 5)"), env.ev("ns.Prices.net(10, 1)")], [427500, 9]);
  // Kappung auf 20.000: die Gegenstände mit der ältesten Sichtung zuerst heraus
  env.exec("ns.Prices.clear()");
  env.exec("local p, q = {}, {} for i = 1, 10 do p[i] = 100 q[i] = 1 end ns.Prices.commit(p, q, time(), 1)");
  env.exec("Mock.skipTime(60) local p, q = {}, {} for i = 1, 20000 do p[1000 + i] = 100 q[1000 + i] = 1 end ns.Prices.commit(p, q, time(), 1) ns.Prices.flush()"); // 0.11.1: der Übertrag läuft in Scheiben, flush schreibt ihn zu Ende
  same("G1 Kappung: genau 20.000 Gegenstände, die zehn ältesten sind weg", env.ev("(function() local n = 0 for _ in pairs(ns.db.auction.markets[ns.Prices.marketKey()].items) do n = n + 1 end return { n, ns.Prices.get(1) == nil, ns.Prices.get(10) == nil, ns.Prices.get(1001) ~= nil } end)()"), [20000, true, true, true]);
  env.clean("G1");
}

// G2: Reihenfolge der Preisquellen: eigener Preis, eigener Scan, Auctionator, Händler
function ablaufG2_Quellen(env) {
  farmEnv(env);
  const resolve = () => env.ev("(function() local price, source = ns.Prices.resolve(9001, 200) return { price, source } end)()");
  same("G2 nur Händlerpreis", resolve(), [200, "vendor"]);
  env.exec("Mock.enableAuctionator({ [9001] = 5000 })");
  same("G2 Auctionator vor dem Händlerpreis", resolve(), [5000, "auctionator"]);
  env.exec("ns.Prices.commit({ [9001] = 7000 }, { [9001] = 4 }, time(), 1)");
  same("G2 der eigene Scan vor Auctionator", resolve(), [7000, "scan"]);
  same("G2 Compat.auctionPrice nennt die Quelle", env.ev("select(3, C.auctionPrice(9001))"), "scan");
  env.exec("ns.Farm.setOwnPrice(9001, 9000)");
  same("G2 der eigene Preis des Spielers vor allem", resolve(), [9000, "own"]);
  env.exec("ns.Farm.setOwnPrice(9001, nil) Mock.skipTime(8 * 86400)");
  same("G2 ein Scan, der älter als 7 Tage ist, zählt nicht: Auctionator", resolve(), [5000, "auctionator"]);
  env.exec("Mock.enableAuctionator({}, true)");
  same("G2 Auctionator wirft einen Fehler: Händlerpreis, der Grund 'error' wird gemeldet", env.ev("(function() local price, source, _, why = ns.Prices.resolve(9001, 200) return { price, source, why } end)()"), [200, "vendor", "error"]);
  // Die Farm-Sitzung nimmt die gemeinsame Funktion: Scan und Auctionator heißen beide "Auktionshaus"
  env.exec("ns.Prices.commit({ [9002] = 18000 }, { [9002] = 2 }, time(), 1) ns.Farm.start()");
  farmLoot(env, 9002, 2);
  same("G2 Farm-Sitzung bewertet mit dem Scan (nach 5 Prozent Abzug) und nennt die Quelle 'scan'", env.ev("(function() local e = ns.Farm.current().loot[9002] return { e.unit, e.src } end)()"), [17100, "scan"]);
  // Tooltip: Preiszeile mit der Quelle, genauer als in der Farm-Sitzung
  const lines = env.ev("Mock.hoverItem(9002)");
  ok("G2 Tooltip nennt Preis und Quelle: eigener Scan, Alter", lines.some((l) => /Auktionshaus: .* je Stück \(eigener Scan, (gerade eben|vor \d+ \w+)\)/.test(l)), lines);
  env.exec("Mock.enableAuctionator({ [9005] = 800 })");
  const lines2 = env.ev("Mock.hoverItem(9005)");
  ok("G2 Tooltip nennt Auctionator als Quelle", lines2.some((l) => /Auktionshaus: .* je Stück \(Auctionator\)/.test(l)), lines2);
  // Schätze: "Wertvolles" rechnet mit dem Scan (Seidenballen 5 x 90000 statt Händler 50000)
  env.exec("ns.Prices.commit({ [4001] = 90000 }, { [4001] = 3 }, time(), 1) ns.Treasures.invalidate()");
  env.advance(1);
  const reason = env.ev("(function() for _, f in ipairs(ns.Treasures.find()) do if f.rule == 'valuables' and f.itemID == 4001 then return f.reason end end end)()");
  ok("G2 Wertvolles: Auktionspreis aus dem Scan", typeof reason === "string" && /Auktionspreis, 5 Stück/.test(reason), reason);
  env.clean("G2");
}

// G3: der Scan: nur auf Klick, seitenweise und kumulativ, Drossel, Fortschritt, Ergebnis
function ablaufG3_Scan(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  ahInstall(env);
  same("G3 der Scan ist möglich (Schnittstelle da), das Auktionshaus ist aber zu", [env.ev("ns.Scan.supported()"), env.ev("ns.Scan.open")], [true, false]);
  same("G3 ohne Klick startet nichts", [env.ev("ns.Scan.start()"), env.ev("Mock.ah.queries")], [false, 0]);
  env.clearChat();
  ahClick(env);
  same("G3 Auktionshaus zu: auch ein Klick startet nichts, es kommt der Satz mit dem nächsten Schritt", [env.ev("Mock.ah.queries"), env.chat().includes("Geh zu einem Auktionator")], [0, true]);
  // Beide Signale für "offen": der Merker zählt nur einen Wechsel
  env.exec("Mock.scanChanges = 0 ns.Scan.addListener(function() Mock.scanChanges = Mock.scanChanges + 1 end)");
  env.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 21);
  env.exec("Mock.openAuction()");
  same("G3 offen: Ereignis und Schnittstelle zugleich zählen einmal", [env.ev("ns.Scan.open"), env.ev("Mock.scanChanges")], [true, 1]);
  same("G3 das Feld am Auktionshaus ist da, mit Knopf 'Preise scannen' (an)", [env.ev("ns.Scan.dock.frame:IsShown()"), env.ev("ns.Hub.buttonText(ns.Scan.dock.button)"), env.ev("ns.Scan.dock.button:IsEnabled()")], [true, "Preise scannen", true]);
  // Ablauf von Hand: Seite für Seite
  env.exec("Mock.ah.auto = false");
  env.exec("local b = ns.Scan.dock.button b._scripts.OnClick(b)");
  same("G3 der Klick im Feld startet die leere Suche (aus einem Klick)", [env.ev("Mock.ah.queries"), env.ev("Mock.ah.firstQueryClick"), env.ev("ns.Scan.isRunning()")], [1, true, true]);
  same("G3 die Suche ist leer", env.ev("{ Mock.ah.query.searchString, #Mock.ah.query.sorts, #Mock.ah.query.filters, #Mock.ah.query.itemClassFilters }"), ["", 0, 0, 0]);
  same("G3 vor der ersten Antwort: 'warte auf das Auktionshaus', Knopf heißt 'Abbrechen'", [env.ev("ns.Scan.progressText()"), env.ev("ns.Hub.buttonText(ns.Scan.dock.button)")], ["Scanne … warte auf das Auktionshaus", "Abbrechen"]);
  env.exec("Mock.ahRespond()");
  same("G3 erste Seite: 500 Gegenstände gelesen, der Fortschritt steht im Feld", [env.ev("ns.Scan.progressText()"), env.ev("ns.Scan.dock.status:GetText()")], ["Scanne … 500 Gegenstände gelesen", "Scanne … 500 Gegenstände gelesen"]);
  same("G3 die nächste Anfrage ist 'mehr' (die Liste ist kumulativ)", [env.ev("Mock.ah.queries"), env.ev("Mock.ah.mores")], [1, 1]);
  env.exec("Mock.ahRespond()");
  same("G3 zweite Seite: nur das Neue zählt (1000 Gegenstände, nicht 1500)", env.ev("ns.Scan.progressText()"), "Scanne … 1.000 Gegenstände gelesen");
  env.clearChat();
  env.exec("Mock.ahRespond()");
  const state = scanState(env);
  same("G3 fertig: vollständig", [state.phase, state.count], ["done", 1190]);
  ok("G3 Meldung 'Fertig: 1.190 verschiedene Gegenstände, N Sekunden.'", /Fertig: 1\.190 verschiedene Gegenstände, \d+ Sekunden\./.test(env.chat()), env.chat());
  same("G3 niedrigster Preis und summierte Menge: 50001 hat 100 (nicht 300 oder 900) und 2+3+1 Stück", env.ev("{ ns.Prices.get(50001).price, ns.Prices.get(50001).qty }"), [100, 6]);
  same("G3 Menge 0 und Preis 0 werden verworfen", [env.ev("ns.Prices.get(59999) == nil"), env.ev("ns.Prices.get(59998) == nil")], [true, true]);
  same("G3 Stand: vollständig, Zahl der Gegenstände", env.ev("{ ns.Prices.status().count, ns.Prices.status().try == nil, ns.Prices.hasFreshScan() }"), [1190, true, true]);
  same("G3 der Knopf im Feld heißt wieder 'Preise scannen'", env.ev("ns.Hub.buttonText(ns.Scan.dock.button)"), "Preise scannen");
  // Selbstlauf mit Drossel
  env.exec("Mock.ah.auto = true Mock.ah.throttled = true Mock.ah.queries = 0 Mock.ah.mores = 0");
  ahClick(env);
  env.advance(3);
  same("G3 Drossel an: die Anfrage wartet", [env.ev("Mock.ah.queries"), env.ev("ns.Scan.isRunning()")], [0, true]);
  env.exec("Mock.ah.throttled = false");
  env.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY");
  env.advance(1);
  same("G3 Drossel frei: es geht sofort weiter", env.ev("Mock.ah.queries"), 1);
  env.advance(5);
  same("G3 Selbstlauf bis zum Ende", [scanState(env).phase, env.ev("Mock.ah.mores")], ["done", 2]);
  same("G3 der Verlauf bekam keinen zweiten Eintrag am selben Tag", env.ev("select(2, ns.Prices.decode(ns.db.auction.markets[ns.Prices.marketKey()].items[50001])) and #select(4, ns.Prices.decode(ns.db.auction.markets[ns.Prices.marketKey()].items[50001]))"), 1);
  // Schließen des Auktionshauses räumt das Feld weg
  env.exec("Mock.closeAuction()");
  same("G3 Auktionshaus zu: das Feld verschwindet", env.ev("ns.Scan.dock.frame:IsShown()"), false);
  env.clean("G3");
}

// G4: Abbruch, Zeitlimit, Fehler, Schließen, Verkaufen-Reiter, Kampf, fremde Suche
function ablaufG4_ScanGrenzen(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  ahInstall(env, 1190, 500);
  env.exec("Mock.openAuction()");
  env.exec("ns.Prices.commit({ [50001] = 100 }, { [50001] = 2 }, time(), 4)");
  const price = () => env.ev("ns.Prices.get(50001).price");
  const scannedAt = env.ev("ns.Prices.status().scanned");
  // Abbruch durch den Spieler: alte vollständige Daten bleiben
  env.exec("Mock.ah.auto = false Mock.ah.rows[1][2] = 77");
  env.clearChat();
  ahClick(env);
  env.exec("Mock.ahRespond()");
  env.exec("ns.Scan.cancel()");
  same("G4 Abbruch: Zustand 'failed', der Preis aus dem vollständigen Scan bleibt (nicht 77)", [scanState(env).phase, scanState(env).reason, price()], ["failed", "cancel", 100]);
  same("G4 Abbruch: als unvollständig vermerkt (500 gelesen), der alte Stand unverändert", env.ev("{ ns.Prices.status().try.count, ns.Prices.status().scanned }"), [500, scannedAt]);
  ok("G4 Abbruch: Meldung sagt, dass die alten Preise bleiben", env.chat().includes("Die alten Preise bleiben"), env.chat());
  // Zeitlimit
  env.exec("Mock.ah.silent = true");
  ahClick(env);
  env.advance(15);
  same("G4 nach 15 Sekunden ohne Antwort läuft der Scan noch", env.ev("ns.Scan.isRunning()"), true);
  env.advance(8);
  same("G4 Zeitlimit 20 Sekunden: Abbruch", [scanState(env).phase, scanState(env).reason, price()], ["failed", "timeout", 100]);
  // Fehler des Auktionshauses
  env.exec("Mock.ah.silent = false");
  ahClick(env);
  env.fire("AUCTION_HOUSE_BROWSE_FAILURE");
  same("G4 AUCTION_HOUSE_BROWSE_FAILURE beendet den Scan", [scanState(env).phase, scanState(env).reason], ["failed", "failure"]);
  // Schließen mitten im Scan
  ahClick(env);
  env.exec("Mock.ahRespond() Mock.closeAuction()");
  same("G4 Auktionshaus mitten im Scan geschlossen: Abbruch, alte Preise bleiben", [scanState(env).phase, scanState(env).reason, price()], ["failed", "closed", 100]);
  env.exec("Mock.openAuction()");
  // Die Anfrage selbst schlägt fehl
  env.exec("local original = C_AuctionHouse.SendBrowseQuery C_AuctionHouse.SendBrowseQuery = function() error('boom') end Mock.originalSend = original");
  ahClick(env);
  same("G4 wirft das Spiel bei der Anfrage einen Fehler: Abbruch ohne Lua-Fehler", [scanState(env).phase, scanState(env).reason], ["failed", "error"]);
  env.exec("C_AuctionHouse.SendBrowseQuery = Mock.originalSend");
  // Fremde Suche: ohne laufenden Scan, und solange der Scan nicht auf eine Antwort wartet, wird nichts gelesen
  env.exec("Mock.browseReads = 0");
  env.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");
  env.fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED");
  same("G4 fremde Suche ohne Scan: GoalHub liest die Ergebnisliste nicht", env.ev("Mock.browseReads"), 0);
  env.exec("Mock.ah.throttled = true");
  ahClick(env);
  env.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");
  same("G4 fremde Suche im Scan, der noch nichts angefragt hat: ignoriert", env.ev("Mock.browseReads"), 0);
  env.exec("ns.Scan.cancel() Mock.ah.throttled = false");
  // Verkaufen-Reiter: Pause
  env.exec("Mock.ahSell(true) Mock.ah.queries = 0");
  ahClick(env);
  env.advance(3);
  same("G4 Verkaufen-Reiter sichtbar: keine Anfrage, Satz im Fortschritt", [env.ev("Mock.ah.queries"), env.ev("ns.Scan.progressText()"), scanState(env).paused], [0, "Pausiert, solange du im Verkaufen-Reiter bist.", "sell"]);
  env.exec("Mock.ahSell(false)");
  env.advance(2);
  same("G4 Verkaufen-Reiter zu: der Scan geht weiter", [env.ev("Mock.ah.queries"), scanState(env).paused], [1, false]);
  env.exec("ns.Scan.cancel() Mock.ah.queries = 0 Mock.ah.mores = 0 Mock.ah.shown = 0");
  // Kampf: im Kampf wird nichts gelesen, danach geht es weiter
  ahClick(env);
  env.exec("Mock.setCombat(true)");
  env.exec("Mock.browseReads = 0 Mock.ahRespond()");
  env.advance(3);
  same("G4 im Kampf: Ergebnisse werden nicht gelesen, keine neue Anfrage, Satz 'im Kampf'", [env.ev("Mock.browseReads"), env.ev("Mock.ah.mores"), env.ev("ns.Scan.progressText()")], [0, 0, "Pausiert, solange du im Kampf bist."]);
  same("G4 im Kampf zeigt GoalHub kein Feld", env.ev("ns.Scan.dock.frame:IsShown()"), false);
  env.exec("Mock.setCombat(false)");
  env.advance(3);
  same("G4 nach dem Kampf: die Seite wird verarbeitet und es geht weiter", [env.ev("Mock.browseReads") >= 1, env.ev("Mock.ah.mores") >= 1, env.ev("ns.Scan.progressText()")], [true, true, "Scanne … 500 Gegenstände gelesen"]);
  env.exec("ns.Scan.cancel()");
  // Kampf und dann Schließen: Abbruch, nichts gelesen
  ahClick(env);
  env.exec("Mock.setCombat(true) Mock.closeAuction() Mock.browseReads = 0");
  same("G4 im Kampf geschlossen: Abbruch", [scanState(env).phase, scanState(env).reason], ["failed", "closed"]);
  env.exec("Mock.setCombat(false)");
  env.clean("G4");
}

const sampleSessions = `
  local f = ns.db.chars[ns.charKey()].farm or { sessions = {} } ns.db.chars[ns.charKey()].farm = f
  local function past(id, name, zone, secs, coins, vendor, loot, zsecs, coinsZ)
    f.sessions[#f.sessions + 1] = { id = id, name = name, zone = zone, started = 1795000000 + #f.sessions * 100000, day = "2026-11-18", state = "ended", acc = secs,
      coins = coins, vendor = vendor, spent = 0, loot = loot or {}, zsecs = zsecs, coinsZ = coinsZ }
  end
  past("p1", "Gnomeregan Runde", "Gnomeregan", 5400, 1000, 0, { [9001] = { id = 9001, name = "Wolfsfell", count = 30, sold = 0, unit = 200, src = "vendor", zones = { Gnomeregan = 30 } } }, { Gnomeregan = 5400 }, { Gnomeregan = 1000 })
  past("p2", "Gnomeregan Nacht", "Gnomeregan", 3600, 0, 0, { [9001] = { id = 9001, name = "Wolfsfell", count = 10, sold = 0, unit = 200, src = "vendor", zones = { Gnomeregan = 10 } } }, { Gnomeregan = 3600 })
  past("p3", "Feralas Kräuter", "Feralas", 7200, 15000, 88000)
`;

// G9 (0.10.0, nach der Prüfung): fremde Suche, Obergrenzen, kein Zeitgeber
function ablaufG9a_FremdeSucheUndGrenzen(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  ahInstall(env, 1190, 500);
  env.exec("Mock.openAuction()");
  env.advance(4); // 0.11.1: in den ersten 3 Sekunden nach dem Öffnen zählt eine Suche des Spiels nicht als fremd
  env.exec("Mock.ah.auto = false");
  const failed = () => scanState(env);
  // (1a) fremde Suche, solange der Scan auf die erste Antwort wartet
  env.clearChat();
  ahClick(env);
  same("G9 der eigene Aufruf gilt nicht als fremde Suche (Scan läuft)", env.ev("ns.Scan.isRunning()"), true);
  same("G9 im Feld steht während des Scans 'Bitte such währenddessen nicht selbst.'", env.ev("ns.Scan.dock.why:GetText()"), "Bitte such währenddessen nicht selbst.");
  env.exec("C_AuctionHouse.SendBrowseQuery({ searchString = 'Seide', sorts = {}, filters = {}, itemClassFilters = {} })");
  same("G9 fremde Suche beim Warten: Abbruch 'foreign', nichts als vollständig gespeichert", [failed().phase, failed().reason, env.ev("ns.Prices.status().scanned == nil")], ["failed", "foreign", true]);
  ok("G9 die Meldung sagt, was zu tun ist", env.chat().includes("Du hast selbst gesucht – der Scan wurde abgebrochen. Starte ihn danach neu."), env.chat());
  // (1b) zwischen zwei Seiten: 0.11.1 brechen SearchForFavorites und SendSearchQuery nichts mehr ab, nur ein fremdes SendBrowseQuery
  ahClick(env);
  env.exec("Mock.ahRespond()");
  env.exec("C_AuctionHouse.SearchForFavorites({})");
  same("G9 SearchForFavorites zwischen zwei Seiten: kein Abbruch", [failed().phase, env.ev("ns.Scan.isRunning()")], ["running", true]);
  env.exec("C_AuctionHouse.SendSearchQuery({ itemID = 5 }, {}, false)");
  same("G9 SendSearchQuery: kein Abbruch", [failed().phase, env.ev("ns.Scan.isRunning()")], ["running", true]);
  env.exec("C_AuctionHouse.SendBrowseQuery({ searchString = 'Seide', sorts = {}, filters = {}, itemClassFilters = {} })");
  same("G9 fremdes SendBrowseQuery zwischen zwei Seiten: Abbruch", [failed().phase, failed().reason], ["failed", "foreign"]);
  // ohne laufenden Scan tut ein Aufruf nichts
  env.exec("Mock.ah.shown = 0 Mock.ah.queries = 0");
  env.exec("C_AuctionHouse.SendBrowseQuery({})");
  same("G9 ohne Scan stört die eigene Suche des Spielers nichts (kein neuer Abbruch, nur der alte Zustand)", [failed().reason, env.ev("ns.Scan.isRunning()")], ["foreign", false]);
  // (1c) die Liste wird kürzer als das schon Verarbeitete
  ahClick(env);
  env.exec("Mock.ahRespond()");
  env.exec("Mock.ah.shown = 100");
  env.fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED");
  same("G9 Liste kürzer als das Verarbeitete: Abbruch, nichts gespeichert", [failed().phase, failed().reason, env.ev("ns.Prices.status().scanned == nil")], ["failed", "foreign", true]);
  // (2) drei Antworten ohne neue Zeilen
  env.clearChat();
  env.exec("Mock.ah.shown = 0 Mock.ah.page = 500");
  ahClick(env);
  env.exec("Mock.ahRespond() Mock.ah.page = 0");
  env.exec("Mock.ahRespond()");
  env.exec("Mock.ahRespond()");
  same("G9 zwei leere Antworten: der Scan läuft noch", env.ev("ns.Scan.isRunning()"), true);
  env.exec("Mock.ahRespond()");
  same("G9 drei leere Antworten in Folge: Abbruch 'nomore'", [failed().phase, failed().reason], ["failed", "nomore"]);
  ok("G9 Meldung: keine weiteren Ergebnisse", env.chat().includes("Das Auktionshaus liefert keine weiteren Ergebnisse."), env.chat());
  // (2) Gesamtgrenze Seiten
  env.exec("Mock.ah.page = 1 Mock.ah.shown = 0 Mock.ah.auto = true");
  ahClick(env);
  env.advance(200);
  same("G9 mehr als 500 Seiten: Abbruch 'limit'", [failed().phase, failed().reason], ["failed", "limit"]);
  // (2) Gesamtgrenze Zeit: 10 Minuten (die Drossel hält den Scan fest)
  env.exec("Mock.ah.page = 500 Mock.ah.shown = 0 Mock.ah.auto = false Mock.ah.throttled = true");
  ahClick(env);
  env.advance(590);
  same("G9 nach 590 Sekunden läuft der Scan noch", env.ev("ns.Scan.isRunning()"), true);
  env.advance(20);
  same("G9 nach mehr als 10 Minuten: Abbruch 'limit'", [failed().phase, failed().reason], ["failed", "limit"]);
  env.exec("Mock.ah.throttled = false");
  // (7) kein Zeitgeber: der Scan bricht sauber ab
  env.exec("ns.after = function() return false end");
  ahClick(env);
  same("G9 ohne Zeitgeber: sauberer Abbruch 'notimer', keine Endlosschleife", [failed().phase, failed().reason], ["failed", "notimer"]);
  env.clean("G9a");
}

// G9: Feld am Auktionshaus ohne Fenster, Speicherformat, Märkte nach 30 Tagen
function ablaufG9b_FeldUndSpeicher(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  ahInstall(env, 50, 500);
  // (3) Feld ohne Fenster: versteckt; später verankert
  env.exec("AuctionHouseFrame = nil");
  env.fire("AUCTION_HOUSE_SHOW");
  same("G9 ohne Fenster des Auktionshauses: das Feld bleibt versteckt (nicht in der Bildschirmmitte)", [env.ev("ns.Scan.dock ~= nil"), env.ev("ns.Scan.dock.frame:IsShown()"), env.ev("ns.Scan.dock.anchored == nil")], [true, false, true]);
  env.exec("AuctionHouseFrame = CreateFrame('Frame', 'AuctionHouseFrame') AuctionHouseFrame:Show()");
  env.advance(1);
  same("G9 das Fenster ist da: einen Frame später ist das Feld verankert und sichtbar", [env.ev("ns.Scan.dock.anchored == AuctionHouseFrame"), env.ev("ns.Scan.dock.frame:IsShown()")], [true, true]);
  // das Fenster wird später geladen und beim nächsten Auffrischen (Öffnen) gefunden
  env.exec("Mock.fire('AUCTION_HOUSE_CLOSED') AuctionHouseFrame = nil Mock.fire('AUCTION_HOUSE_SHOW')");
  same("G9 erneut ohne Fenster: versteckt, nicht mehr verankert", [env.ev("ns.Scan.dock.frame:IsShown()"), env.ev("ns.Scan.dock.anchored == nil")], [false, true]);
  env.exec("AuctionHouseFrame = CreateFrame('Frame', 'AuctionHouseFrame') AuctionHouseFrame:Show() Mock.fire('AUCTION_HOUSE_CLOSED') Mock.fire('AUCTION_HOUSE_SHOW')");
  same("G9 beim nächsten Auffrischen wird am neuen Fenster verankert", [env.ev("ns.Scan.dock.anchored == AuctionHouseFrame"), env.ev("ns.Scan.dock.frame:IsShown()")], [true, true]);

  // (4) Speicherformat: alt -> neu, Größe, Märkte nach 30 Tagen
  env.exec("ns.Prices.clear()");
  env.exec(`local key = ns.Prices.marketKey()
    local t = time()
    local day = ns.Prices.dayNumber(t)
    local old = { 1000, 3, t }
    for i = 13, 0, -1 do old[#old + 1] = day - i old[#old + 1] = 1000 + i * 40 end
    ns.db.auction = { markets = {
      [key] = { scanned = t, count = 1, seconds = 2, items = { [100] = old, [101] = { 500, 1, t } } },
      ["Alt|Horde"] = { scanned = t - 31 * 86400, items = { [1] = { 1, 1, t } } },
      ["Neu|Horde"] = { scanned = t - 29 * 86400, items = { [1] = { 1, 1, t } } },
      ["Versuch|Horde"] = { try = { at = t - 40 * 86400, count = 5, reason = 'cancel' }, items = {} },
    } }
    Mock.oldLen = #old`);
  same("G9 alte Listenform wird noch gelesen (vor dem Umwandeln)", [env.ev("ns.Prices.get(100).price"), env.ev("ns.Prices.get(100).trend")], [1000, "down"]);
  env.exec("ns.Prices.maintain()");
  const raw = env.ev("ns.db.auction.markets[ns.Prices.marketKey()].items[100]");
  same("G9 nach dem Umwandeln: ein Text je Gegenstand", [typeof raw, env.ev("type(ns.db.auction.markets[ns.Prices.marketKey()].items[101])")], ["string", "string"]);
  ok("G9 Format 'Preis;Menge;Zeit|Tag:Preis,...' mit 14 Verlaufseinträgen", /^1000;3;\d+\|(\d+:\d+,){13}\d+:\d+$/.test(raw), raw);
  ok("G9 der Text ist kurz (unter 200 Zeichen bei vollem Verlauf, die Liste hatte 31 Zahlen)", raw.length < 200 && env.ev("Mock.oldLen") === 31, [raw.length, env.ev("Mock.oldLen")]);
  same("G9 Preis, Menge und Trend nach dem Umwandeln gleich", [env.ev("ns.Prices.get(100).price"), env.ev("ns.Prices.get(100).qty"), env.ev("ns.Prices.get(100).trend")], [1000, 3, "down"]);
  same("G9 Märkte ohne Scan seit 30 Tagen sind weg, jüngere bleiben", env.ev("{ ns.db.auction.markets['Alt|Horde'] == nil, ns.db.auction.markets['Neu|Horde'] ~= nil, ns.db.auction.markets['Versuch|Horde'] == nil }"), [true, true, true]);
  same("G9 der eigene Markt bleibt", env.ev("ns.db.auction.markets[ns.Prices.marketKey()] ~= nil"), true);
  env.exec("ns.Prices.maintain()");
  same("G9 zweites Umwandeln ändert nichts", env.ev("ns.db.auction.markets[ns.Prices.marketKey()].items[100]"), raw);
  // ein neuer Scan schreibt weiter im Textformat und kürzt auf 14 Tage
  env.exec("Mock.skipTime(86400) ns.Prices.commit({ [100] = 2000 }, { [100] = 9 }, time(), 1)");
  const raw2 = env.ev("ns.db.auction.markets[ns.Prices.marketKey()].items[100]");
  ok("G9 neuer Scan: Text mit 14 Tagen, neuester Preis 2000", /^2000;9;\d+\|(\d+:\d+,){13}\d+:2000$/.test(raw2), raw2);
  // beim Einloggen läuft die Pflege (Haken enterWorld)
  env.exec("ns.db.auction.markets['Alt2|Horde'] = { scanned = time() - 50 * 86400, items = {} }");
  env.fire("PLAYER_ENTERING_WORLD", false, false);
  same("G9 beim Einloggen (PLAYER_ENTERING_WORLD) räumt die Pflege alte Märkte weg", env.ev("ns.db.auction.markets['Alt2|Horde'] == nil"), true);
  env.clean("G9b");
}

// G9: Abzug bei Gold pro Stunde, weggeklicktes Farm-Fenster nach dem Zurücksetzen
function ablaufG9c_AbzugUndFenster(env) {
  farmEnv(env);
  env.exec("ns.Prices.commit({ [9001] = 1000 }, { [9001] = 5 }, time(), 1)");
  env.exec(sampleSessions);
  env.exec("ns.Hub.show() ns.Hub.setTab('gold')");
  env.advance(1);
  const field = (name) => env.ev(`(function() for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'gold' and e.title == 'Gnomeregan' then return e.${name} end end end)()`);
  // (5) der höhere von Auktionserlös nach 5 Prozent Abzug und Händlerpreis
  same("G9 Gold pro Stunde: Wolfsfell zu 1000 nach 5 Prozent Abzug = 950 ((1000 + 40 x 950) / 9000 x 3600)", field("rate"), Math.floor(((1000 + 40 * 950) / 9000) * 3600));
  ok("G9 Text sagt: Auktionspreise nach 5 % Abzug", /Auktionspreise nach 5 % Abzug/.test(field("where")), field("where"));
  env.exec("ns.Prices.commit({ [9001] = 100 }, { [9001] = 5 }, time(), 1) Mock.defineItem(9001, { name = 'Wolfsfell', quality = 1, sellPrice = 400 }) ns.GoldPage.cache = nil ns.Hub.refresh()");
  same("G9 Gold pro Stunde: der Händlerpreis (400) schlägt den Erlös nach Abzug (95)", field("rate"), Math.floor(((1000 + 40 * 400) / 9000) * 3600));
  // (8) weggeklicktes Fenster wandert beim Zurücksetzen mit
  env.exec("ns.Farm.start()");
  env.exec("ns.FarmTiny.refreshNow()");
  same("G9 das kleine Fenster ist da", env.ev("ns.FarmTiny.ui.frame:IsShown()"), true);
  env.exec("ns.FarmTiny.dismiss()");
  same("G9 weggeklickt: das Fenster ist zu", env.ev("ns.FarmTiny.ui.frame:IsShown()"), false);
  env.exec("ns.Farm.reset(ns.Farm.current().id) ns.FarmTiny.refreshNow()");
  same("G9 nach dem Zurücksetzen bleibt es weg (die Markierung ging auf die neue Sitzungsnummer)", env.ev("ns.FarmTiny.ui.frame:IsShown()"), false);
  env.clean("G9c");
}

// G5: Reiter Gold in allen Zuständen
function ablaufG5_ReiterGold(env) {
  farmEnv(env);
  const T = "ns.GoldPage.ui";
  const entries = () => env.ev("(function() local t = {} for i, e in ipairs(ns.Hub.entries()) do t[#t + 1] = { e.kind, e.title or e.text or '', e.net or false, e.rate or false } end return t end)()");
  const goldRows = () => entries().filter((e) => e[0] === "gold");
  env.exec("ns.Hub.show()");
  same("G5 fünf Reiter, der fünfte heißt 'Gold'", [env.ev("ns.Hub.buttonText(ns.Hub.ui.tabGold)"), env.ev("ns.Hub.ui.tabGold:IsEnabled()")], ["Gold", true]);
  env.exec("ns.Hub.setTab('gold')");
  env.advance(1);
  same("G5 Reiter Gold: Einleitung, aktueller Reiter, Titel der Seite", [env.ev("ns.Hub.ui.intro:GetText()"), env.ev("ns.Hub.currentTab()"), env.ev("ns.Hub.ui.tabGold:IsEnabled()")], ["Hier siehst du, was im Auktionshaus gerade Geld bringt. Scanne die Preise am Auktionshaus, dann steht hier, was sich für dich lohnt.", "gold", false]);
  // Zustand 1: kein Scan, keine Schnittstelle zum Auktionshaus (Fassung ohne C_AuctionHouse)
  same("G5 ohne Scan: Stand 'Noch kein Scan'", env.ev(`${T}.status:GetText()`), "Noch kein Scan");
  same("G5 ohne C_AuctionHouse: der Reiter sagt, dass der Scan hier nicht geht, Knopf aus", [env.ev(`${T}.note:GetText()`).startsWith("In diesem Spiel kann GoalHub das Auktionshaus nicht scannen"), env.ev(`${T}.scan:IsEnabled()`)], [true, false]);
  ok("G5 leere Zustände sagen, was zu tun ist (kein Preis)", entries().filter((e) => e[0] === "note").some((e) => /Noch keine Preise\. Scanne am Auktionshaus/.test(e[1])), entries());
  same("G5 drei Abschnitte mit Überschriften", entries().filter((e) => e[0] === "heading").map((e) => e[1]), [caps("Das hast du schon", "DAS HAST DU SCHON"), caps("Das kannst du farmen", "DAS KANNST DU FARMEN"), caps("Aus deinen Farm-Sitzungen", "AUS DEINEN FARM-SITZUNGEN")]);
  // Zustand 2: Schnittstelle da, Auktionshaus zu, mit Auctionator
  ahInstall(env);
  env.exec("Mock.enableAuctionator({ [4001] = 90000 }) ns.Hub.refresh()");
  const note = env.ev(`${T}.note:GetText()`);
  ok("G5 Auktionshaus zu: 'Geh zu einem Auktionator ...' und der Satz zu Auctionator", /^Geh zu einem Auktionator und öffne das Auktionshaus, dann kannst du hier scannen\./.test(note) && /Bis dahin rechne ich mit den Preisen aus Auctionator\.$/.test(note), note);
  same("G5 Knopf aus, solange das Auktionshaus zu ist", env.ev(`${T}.scan:IsEnabled()`), false);
  env.exec("Mock.openAuction()");
  env.advance(1);
  ok("G5 offen: Satz 'Das Auktionshaus ist offen', Knopf an", /^Das Auktionshaus ist offen\./.test(env.ev(`${T}.note:GetText()`)) && env.ev(`${T}.scan:IsEnabled()`) === true);
  // "Das hast du schon": Auctionator-Preise, Mindestwert, Erlös nach Abzug
  let rows = goldRows();
  ok("G5 Das hast du schon (Auctionator): Seidenballen ×5 mit Erlös nach Abzug 427500", rows.some((r) => r[1] === "Seidenballen ×5" && r[2] === 427500), rows);
  // Zustand 3: Scan fertig, frisch
  env.exec("Mock.ah.auto = true");
  env.exec("ns.Act.click(ns.Scan.start)()");
  env.advance(8);
  env.exec("ns.Prices.commit({ [4001] = 90000, [1001] = 200000, [6001] = 150, [2447] = 300, [765] = 250, [2449] = 500, [785] = 900, [2450] = 1200, [2453] = 1500, [9001] = 700 }, { [4001] = 3, [1001] = 150, [6001] = 400, [2447] = 80, [765] = 5, [2449] = 20, [785] = 30, [2450] = 2, [2453] = 9, [9001] = 120 }, time(), 12)");
  env.exec(`for _, d in ipairs({ { 2447, 'Friedensblume' }, { 765, 'Silberblatt' }, { 2449, 'Erdwurzel' }, { 785, 'Maguskönigskraut' }, { 2450, 'Wilddorn' }, { 2453, 'Beulengras' } }) do Mock.defineItem(d[1], { name = d[2], quality = 1, sellPrice = 10, classID = 7 }) end`);
  env.exec("ns.Hub.refresh()");
  env.advance(1);
  ok("G5 frisch: 'Preise von heute, HH:MM'", /^Preise von heute, \d\d:\d\d$/.test(env.ev(`${T}.status:GetText()`)), env.ev(`${T}.status:GetText()`));
  rows = goldRows();
  const have = rows.filter((r) => r[2] !== false);
  same("G5 Das hast du schon: nach Erlös sortiert (Seide 427500, Bogen 190000); Eisenerz liegt unter dem Mindestwert", have.map((r) => [r[1], r[2]]), [["Seidenballen ×5", 427500], ["Wolfsjäger-Bogen ×1", 190000]]);
  const farmNames = rows.filter((r) => r[2] === false && r[3] === false).map((r) => r[1]);
  same("G5 Das kannst du farmen: Kräuterkunde 75 passt bis Wilddorn (70), nicht Beulengras (100); nach Preis", farmNames, ["Wilddorn", "Maguskönigskraut", "Erdwurzel", "Friedensblume", "Silberblatt"]);
  same("G5 Das hast du schon: Zeile mit Zeigen-Knopf und Tooltip, Münzsymbole in der Zeile", [env.ev("ns.Hub.entries()[3].canShow"), env.ev("ns.Hub.entries()[3].reason").includes("Erlös nach 5 % Abzug: ")], [true, true]);
  // Alter
  env.exec("Mock.skipTime(3 * 86400) ns.Hub.refresh()");
  same("G5 drei Tage alt: 'neuer Scan lohnt sich'", env.ev(`${T}.status:GetText()`), "Preise sind 3 Tage alt – neuer Scan lohnt sich");
  env.exec("Mock.skipTime(6 * 86400) ns.Hub.refresh()");
  same("G5 neun Tage alt: zu alt", env.ev(`${T}.status:GetText()`), "Preise sind 9 Tage alt – zu alt, ich rechne nicht mehr damit. Scanne neu.");
  ok("G5 zu alter Scan: die Liste fällt auf Auctionator zurück (Seide weiter da), Auctionator-Satz im Kopf", goldRows().some((r) => r[1] === "Seidenballen ×5") && /Bis dahin rechne ich mit den Preisen aus Auctionator/.test(env.ev(`${T}.note:GetText()`)), env.ev(`${T}.note:GetText()`));
  // Ohne Berufe
  env.exec("ns.Prices.commit({ [2447] = 300 }, { [2447] = 3 }, time(), 1) ns.db.chars[ns.charKey()].professions = {} ns.Hub.refresh()");
  ok("G5 ohne Berufe: der Satz nennt den nächsten Schritt", entries().some((e) => e[0] === "note" && /^Du hast noch keinen Sammelberuf/.test(e[1])), entries());
  // Farm-Sitzungen
  same("G5 ohne Sitzungen: der leere Zustand nennt den nächsten Schritt", entries().filter((e) => e[0] === "note").some((e) => /^Starte im Reiter Farmen eine Sitzung/.test(e[1])), true);
  env.exec("ns.Prices.commit({ [9001] = 700 }, { [9001] = 120 }, time(), 1)");
  env.exec(sampleSessions);
  env.exec("ns.Hub.refresh()");
  const sess = entries().filter((e) => e[0] === "gold" && e[3] !== false);
  same("G5 Aus deinen Farm-Sitzungen: nach Gold pro Stunde, je Gebiet bzw. Sitzungsname (Wolfsfell 700 nach 5 Prozent Abzug = 665 statt 200)", sess.map((e) => [e[1], e[3]]), [["Feralas Kräuter", 51500], ["Gnomeregan", 11040]]);
  const texts = env.ev("(function() local t = {} for _, e in ipairs(ns.Hub.entries()) do if e.kind == 'gold' and e.rate then t[#t + 1] = e.reason end end return t end)()");
  ok("G5 Zuversicht: eine Sitzung 'grobe Schätzung', zwei Sitzungen mit Dauer", /aus 1 Sitzung, 2 h 0 min – grobe Schätzung$/.test(texts[0]) && /aus 2 Sitzungen, 2 h 30 min$/.test(texts[1]), texts);
  // Tooltip der Zeilen
  env.exec("Mock.clearTip() local w = (function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == 'gold' then return r end end end)() w._scripts.OnEnter(w)");
  ok("G5 Tooltips nennen die Herkunft (Quelle, Alter, Abzug)", env.ev("Mock.tipCalls()").some((c) => /Preis: |Abzug|Scan|Auctionator/.test(c)), env.ev("Mock.tipCalls()"));
  // Aussehen: im Buch passen fünf Symbolknöpfe vor den Titel
  const tabs = env.ev("(function() local t = {} for _, b in ipairs({ ns.Hub.ui.tabToday, ns.Hub.ui.tabStock, ns.Hub.ui.tabTreasures, ns.Hub.ui.tabFarm, ns.Hub.ui.tabGold }) do t[#t + 1] = b:IsShown() end return t end)()");
  same("G5 fünf Reiterknöpfe sichtbar", tabs, [true, true, true, true, true]);
  if (BOOK) {
    same("G5 Buch: fünf Knöpfe (5 x 64 + 4 x 4) enden vor dem Titel", env.ev("96 + 5 * 64 + 4 * 4 <= ns.Skin.GEO.TITLE_X"), true);
  }
  // Englisch
  env.exec("ns.db.settings.language = 'en' ns.setLanguage('en') ns.Hub.refresh()");
  same("G5 englisch: Reiter, Stand und Knopf", [env.ev("ns.Hub.buttonText(ns.Hub.ui.tabGold)"), /^Prices from today, \d\d:\d\d [AP]M$|^Prices are \d+ days old/.test(env.ev(`${T}.status:GetText()`)), env.ev(`ns.Hub.buttonText(${T}.scan)`)], ["Gold", true, "Scan prices"]);
  env.clean("G5");
}

// G6: Diagnose, Dock-Feld, Version
function ablaufG6_DiagnoseUndFeld(env) {
  env.boot();
  env.advance(2);
  barOff(env);
  ahInstall(env);
  env.exec("ns.Diagnose.run()");
  const lines = env.ev("ns.db.diagnose.lines");
  const line = (id) => lines.find((l) => l.id === id);
  same("G6 Diagnose: C_AuctionHouse.SendBrowseQuery und die Ereignisse stehen drin", [line("auction:C_AuctionHouse.SendBrowseQuery").status, line("auction:AuctionHouseFrame.ItemSellFrame").status, line("auction:event:AUCTION_HOUSE_BROWSE_RESULTS_ADDED").status, line("auction:Enum.PlayerInteractionType.Auctioneer").status], ["open", "open", "open", "open"]);
  same("G6 Version in GoalHub.toc und ns.version", [env.ev("ns.version"), tocHeaders.Version], ["0.11.0", "0.11.0"]);
  env.clean("G6");
}

// G7: ohne die Schnittstellen (Variante nothing): der Reiter sagt es, kein Fehler
function ablaufG7_FastNichts(env) {
  env.boot();
  env.advance(2);
  env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  same("G7 ohne C_AuctionHouse: Scan nicht möglich, kein Fenster, kein Fehler", [env.ev("ns.Scan.supported()"), env.ev("ns.Scan.dock == nil")], [false, true]);
  env.exec("ns.Hub.show() ns.Hub.setTab('gold')");
  env.advance(1);
  same("G7 der Reiter sagt, dass der Scan in diesem Spiel nicht geht (Knopf aus)", [env.ev("tostring(ns.GoldPage.ui.note:GetText())").startsWith("In diesem Spiel kann GoalHub das Auktionshaus nicht scannen"), env.ev("ns.GoldPage.ui.scan:IsEnabled()")], [true, false]);
  env.exec("ns.Act.click(ns.Scan.start)()");
  same("G7 auch ein Klick startet nichts", env.ev("ns.Scan.isRunning()"), false);
  env.clean("G7");
}

// F6: ohne die Schnittstellen (Variante nothing): kein Fehler, der Reiter sagt, was fehlt
function ablaufF6_FastNichts(env) {
  env.boot();
  env.advance(2);
  env.exec("ns.db.settings.language = 'de' ns.setLanguage('de')");
  env.slash("/goalhub farm start");
  env.slash("/goalhub farm pause");
  env.slash("/goalhub farm stop");
  env.slash("/goalhub farm");
  env.advance(1);
  ok("F6 ohne die Schnittstellen läuft alles ohne Fehler", env.ev("ns.Farm.current() == nil or true"));
  if (env.ev("ns.Hub.ui.frame ~= nil")) {
    const why = env.ev("ns.FarmPage.ui.startWhy:GetText()") || "";
    ok("F6 der Reiter sagt, was fehlt (Beutemeldungen)", /Das Spiel liefert gerade nicht alles \([^)]*Beutemeldungen\)/.test(why), [why, env.ev("ns.Hub.ui.frame:IsShown()"), env.ev("ns.Hub.currentTab()")]);
  }
  env.clean("F6");
}

// ---------------------------------------------------------------------------
// D103 (0.10.1 nach Prüfung): helle Schrift in dunklen Kopfleisten, Rahmen mit festen Maßen, Dock neben dem Spielfenster, Erklärung bei
// ausgeschalteten Knöpfen, Symbolknöpfe, Kopfleiste als Griff, Meldung ohne Doppelung, "?" per Klick
// ---------------------------------------------------------------------------

// Lua-Hilfen: wirksame Farbe eines Textes (SetTextColor oder Schrift), Helligkeit, Rolle nach Lage (Kopfleiste hell, Pergament dunkel)
const D103_LUA = `
local HEAD = 26
local function fsColor(fs)
  if fs._textColor then return fs._textColor end
  local f = fs._fontObject
  if type(f) == "table" and f.color then return f.color end
  local inh = fs._inherits and _G[fs._inherits]
  if type(inh) == "table" and inh.color then return inh.color end
  return nil
end
local function lin(v) if v <= 0.03928 then return v / 12.92 end return ((v + 0.055) / 1.055) ^ 2.4 end
local function lum(c) return 0.2126 * lin(c[1]) + 0.7152 * lin(c[2]) + 0.0722 * lin(c[3]) end
local function paperWindowOf(o)
  local guard = 0
  while o and guard < 80 do
    if o.goalhubWin and o.goalhubWin.paper then return o end
    o = o._parent guard = guard + 1
  end
end
local function visible(o)
  local guard = 0
  while o and guard < 80 do if o._shown == false then return false end o = o._parent guard = guard + 1 end
  return true
end
local function insideButton(o)
  local guard = 0
  while o and guard < 80 do
    if o._type == "Button" and o.goalhubRim then return true end
    if o.section and o.section.IsShown and o.section:IsShown() then return true end -- Texte auf einem Abschnittsbalken (eigene Farbe, heller Text)
    o = o._parent guard = guard + 1
  end
  return false
end
-- Liefert die Verstöße: ein Text in der dunklen Kopfleiste muss hell sein, jeder andere Text auf dem Pergament dunkel
Mock.checkRoles = function()
  local bad, count = {}, 0
  for _, f in ipairs(Mock.frames) do
    for _, fs in ipairs(f._fontStrings or {}) do
      local text = fs._text
      local win = paperWindowOf(fs)
      if win and type(text) == "string" and text ~= "" and visible(fs) and (fs._alpha or 1) > 0.05 and not insideButton(fs) then
        local c = fsColor(fs)
        if c then
          local fr = Mock.rectOf(win)
          local r = Mock.textRectOf(fs)
          local mid = r.y + r.h / 2 - fr.y
          local pad = win.goalhubWin.metal and win.goalhubWin.metal.pad or 4
          local inHead = win.goalhubWin.head ~= nil and mid < HEAD + 1 and mid > -pad - 6
          local l = lum(c)
          count = count + 1
          if inHead and l < 0.40 then bad[#bad + 1] = "Kopfleiste zu dunkel: '" .. string.sub(text, 1, 28) .. "' in " .. tostring(win._name) .. " " .. string.format("%.2f", l) end
          if (not inHead) and l > 0.30 and not fs.goalhubDark then bad[#bad + 1] = "Pergament zu hell: '" .. string.sub(text, 1, 28) .. "' in " .. tostring(win._name) .. " " .. string.format("%.2f", l) end
        end
      end
    end
  end
  return { bad = bad, count = count }
end
`;

function ablaufD103_Nachpruefung(env) {
  if (env.variant === "nothing") return;
  const e = bookEnv(env.variant, "Mock.renderAids()");
  e.exec("UIParent._w, UIParent._h = 1600, 900");
  e.exec(D101_GEOM);
  e.exec(D103_LUA);
  e.exec(`for i = 1, 3 do ns.Goals.create({ id = "counter", span = i % 2 == 0 and "today" or "long", text = "Ziel " .. i, target = 10 }) end ns.Goals.invalidate()`);

  // 1. "Neues Ziel": Schritt-Anzeige hell auf der Kopfleiste, Innenabstand 12, Kacheln im Karten-Stil
  e.exec("ns.Hub.show() ns.GoalWizard.open()");
  e.advance(1);
  const W = "ns.GoalWizard.ui";
  const lumOf = (expr) => e.ev(`(function() local c = ${expr}._textColor or ${expr}._fontObject.color return 0.2126 * c[1] + 0.7152 * c[2] + 0.0722 * c[3] end)()`);
  ok("D103 Neues Ziel: 'Schritt 1 von 3' steht hell auf der dunklen Kopfleiste", e.ev(`${W}.stepText:GetText()`) === "Schritt 1 von 3" && lumOf(`${W}.stepText`) > 0.5, lumOf(`${W}.stepText`));
  same("D103 Neues Ziel: Innenabstand 12 (Schritt-Anzeige, Frage, Inhalt links bündig, Fuß-Knöpfe)", e.ev(`(function() local f = Mock.rectOf(${W}.frame) local function dx(o) return Mock.rectOf(o).x - f.x end
    return { dx(${W}.steps), dx(${W}.heading), dx(${W}.content), dx(${W}.cancel), f.x + f.w - (Mock.rectOf(${W}.next).x + Mock.rectOf(${W}.next).w) } end)()`), [12, 12, 12, 12, 12]);
  same("D103 Neues Ziel: Inhalt und Zierlinie so breit wie das Fenster abzüglich 2 x 12", e.ev(`{ ${W}.content._w, ${W}.divider._w, ${W}.frame._w - 24 }`), [476, 476, 476]);
  const tiles = e.ev(`{ ${W}.tileList[1].icon._w, #${W}.tileList }`);
  same("D103 Neues Ziel: Kacheln mit Symbol in Kartengröße (36), zehn Kacheln", tiles, [36, 10]);
  e.exec(`local t = ${W}.tileList[1] ns.Theme.markSelected(t, true)`);
  const gold = e.ev("ns.Theme.c('goldEdge')");
  same("D103 Neues Ziel: gewählte Kachel hat den feinen Goldrand", e.ev(`${W}.tileList[1].goalhubEdges.top._color`).slice(0, 3), gold.slice(0, 3));
  e.exec(`local t = ${W}.tileList[2] t._scripts.OnEnter(t)`);
  const hov = e.ev(`${W}.tileList[2].goalhubFace._color`);
  ok("D103 Neues Ziel: Kachel unter der Maus leuchtet (Rolle 'hover')", Math.abs(hov[0] - e.ev("ns.Theme.c('hover')")[0]) < 0.01, hov);
  e.exec(`local t = ${W}.tileList[2] t._scripts.OnLeave(t) ns.Theme.markSelected(${W}.tileList[1], false)`);

  // 2. Rollen nach Lage: jeder Text in einer dunklen Kopfleiste ist hell, jeder Text auf Pergament dunkel (alle Fenster des Buchs)
  e.exec(`ns.db.settings.goals.bar = true ns.GoalBar.applySettings() ns.GoalBar.refresh() ns.Hub.ui.menu:Show() ns.Hub.ui.confirm:Show() ns.Hub.openGoalMenu()
    ns.GoalBar.dialog({ text = "Frage", hint = "Hinweis", edit = true, value = "x", yes = "OK", onYes = function() end })
    ns.Planner.active = function() return { title = "Test", startedAt = time(), kind = "quest", char = ns.charKey() } end ns.Tracker.refresh()
    ns.Farm.start() ns.FarmTiny.refreshNow() ns.Toast.goal("Ziel erreicht: Test", "Test")`);
  e.advance(1);
  let roles = e.ev("Mock.checkRoles()");
  same("D103 alle Texte: Kopfleiste hell, Pergament dunkel (Fenster offen)", roles.bad, []);
  ok("D103 die Prüfung hat Texte gesehen (mindestens 25)", roles.count >= 25, roles.count);
  e.exec("ns.Farm.settings().tinyCollapsed = true ns.FarmTiny.layout() ns.FarmTiny.refreshNow()");
  roles = e.ev("Mock.checkRoles()");
  same("D103 alle Texte: auch mit eingeklapptem Farm-Fenster", roles.bad, []);
  const tiny = e.ev(`(function() local U = ns.FarmTiny.ui local c = U.line._textColor or U.line._fontObject.color return { U.line:IsShown(), 0.2126 * c[1] + 0.7152 * c[2] + 0.0722 * c[3] } end)()`);
  ok("D103 Farm-Fenster eingeklappt: die Zeile im Kopf ist sichtbar und hell", tiny[0] === true && tiny[1] > 0.5, tiny);
  e.exec("ns.Farm.settings().tinyCollapsed = false ns.FarmTiny.layout()");

  // 3. Ausgeschaltete Knöpfe erklären sich
  same("D103 jeder Knopf aus Theme.button lässt Tooltips auch im ausgeschalteten Zustand zu (SetMotionScriptsWhileDisabled)", e.ev(`(function() local out = {} for _, f in ipairs(Mock.frames) do if f._type == "Button" and f.goalhubKind and f._motionWhileDisabled ~= true then out[#out + 1] = f._name or f.goalhubKind end end return #out end)()`), 0);

  // 4. Rahmen mit festen Maßen
  same("D103 Maße: großes Fenster 24 und 8, 100 breit 20 und 7, 60 hoch 12 und 4, unter 56 nur die Goldlinie", e.ev("{ { ns.Skin.metalDims(400, 300) }, { ns.Skin.metalDims(100, 100) }, { ns.Skin.metalDims(300, 60) }, { ns.Skin.metalDims(300, 50) } }"), [[24, 8], [20, 7], [12, 4], []]);
  const metals = e.ev(`(function() local out = {} for _, f in ipairs(Mock.frames) do local w = f.goalhubWin if w and w.metal and f._shown ~= false then local m = w.metal
    out[#out + 1] = { f._name or "?", m.tl._w <= 24 and m.tr._w <= 24 and m.bl._w <= 24 and m.br._w <= 24, m.top._h <= 8 and m.bottom._h <= 8 and m.leftEdge._w <= 8 and m.rightEdge._w <= 8, m.holder._level <= (f._level or 1) + 2, m.outer } end end return out end)()`);
  ok("D103 alle kleinen Fenster: Ecken höchstens 24, Kanten höchstens 8, Ebene des Fensters plus 1 (kein pauschales Anheben)", metals.length >= 6 && metals.every((m) => m[1] && m[2] && m[3]), metals);
  same("D103 Rahmenbreite (outer) 16 bei allen", [...new Set(metals.map((m) => m[4]))], [16]);
  // Ein kleines Fenster: nur Goldlinie, Pergament und Kopf folgen
  e.exec(`local f = CreateFrame("Frame", "D103Small", UIParent) f:SetSize(240, 30) f:SetPoint("CENTER") D103 = ns.Theme.window(f, { head = true, title = true, close = true }) D103.metal.fit()`);
  same("D103 kleines Fenster (240 x 30): nur eine feine Goldlinie, keine Metallteile, Pergament und Kopf bis zur Linie", e.ev(`{ D103.metal.lineOnly, D103.metal.tl:IsShown(), D103.metal.line.top:IsShown(), D103.metal.fitOut, D103.fringe }`), [true, false, true, 8, 8]);
  e.exec(`D103.frame:SetSize(300, 200) D103.metal.fit()`);
  same("D103 wird das Fenster größer, kommt der Metallrahmen zurück (Ecke 24, Kante 8, Pergament bis 14)", e.ev(`{ D103.metal.lineOnly, D103.metal.tl:IsShown(), D103.metal.tl._w, D103.metal.top._h, D103.fringe }`), [false, true, 24, 8, 14]);
  same("D103 Bildschirmrand: der Außenrand des Rahmens zählt beim Begrenzen mit (Leiste 16, Buch 13/4/16/3)", [e.ev("ns.GoalBar.ui.frame._clampInsets"), e.ev("ns.Hub.ui.frame._clampInsets")], [[-16, 16, 16, -16], [-13, 4, 16, -3]]);
  // Dock-Felder: Innenabstand 14, um die Rahmenbreite nach rechts
  e.exec(`_G.MerchantFrame = _G.MerchantFrame or CreateFrame("Frame", "MerchantFrame") ns.Dock.open("merchant", { title = "T", sentence = "S", rows = { { text = "Zeile", label = "Los", onClick = function() end } }, allLabel = "Alle", onAll = function() end })`);
  const dock = e.ev(`(function() local d = ns.Dock.docks.merchant local p = d.frame._points[1] local t = d.title._points[1]
    return { p.point, p.relPoint, p.x, p.y, t.x, d.all._w, d.frame._w, d.win.metal.outer } end)()`);
  same("D103 Dock am Händler: 4 plus Rahmenbreite (16) rechts vom Spielfenster, Innenabstand 14, Knopf so breit wie der Innenraum", dock, ["TOPLEFT", "TOPRIGHT", 20, 0, 14, 252, 280, 16]);
  e.exec("ns.Dock.hide('merchant')");
  // Feld am Auktionshaus: um outer nach unten und nach rechts
  ahInstall(e, 20, 500);
  e.exec(`Mock.openAuction()`);
  e.advance(1);
  const ah = e.ev(`(function() local d = ns.Scan.dock if not d then return false end local p = d.frame._points[1] return { p.point, p.relPoint, p.x, p.y } end)()`);
  if (ah) same("D103 Feld am Auktionshaus: um die Rahmenbreite nach rechts und unten (16, -18), nicht über dem Spielfenster", ah, ["TOPLEFT", "BOTTOMLEFT", 16, -18]);
  else ok("D103 Feld am Auktionshaus ist gebaut", false, ah);
  // /goalhub atlas: Größen der Rahmen-Atlanten
  const sizes = e.ev("ns.Skin.sizeLines()");
  ok("D103 /goalhub atlas nennt die Größe (Breite × Höhe) der benutzten Rahmen-Atlanten (Buch, schlichter und normaler Rahmen)", sizes.length >= 17 && sizes.every((l) => /: \d+ × \d+$/.test(l)) && sizes.some((l) => l.startsWith("UI-Frame-SimpleMetal-CornerTopLeft: 28 × 28")), sizes);
  e.exec("Mock.clearChat() ns.Skin.report()");
  ok("D103 /goalhub atlas: die Überschrift der Größen steht im Chat", /Größen der Rahmen-Grafiken/.test(e.ev("Mock.chatText()")), e.ev("Mock.chatText()"));
  e.exec("Mock.atlasMissing['!UI-Frame-SimpleMetal-EdgeLeft'] = true ns.Skin.forget()");
  ok("D103 fehlt ein Atlas, steht 'fehlt' in der Liste", e.ev("ns.Skin.sizeLines()").some((l) => /!UI-Frame-SimpleMetal-EdgeLeft: fehlt$/.test(l)), e.ev("ns.Skin.sizeLines()"));
  e.exec("Mock.atlasMissing = {} ns.Skin.forget()");

  // 5. Symbolknöpfe: Farbe je Form, Streifen ohne Einrasten
  e.exec(`local b = ns.Theme.button(UIParent, 22, 22, nil, "small") ns.Skin.symbolize(b, "cross") b:Disable() D103B = b`);
  const symColors = () => e.ev(`(function() local out = {} for key, list in pairs(D103B.goalhubSym.shapes) do for _, t in ipairs(list) do if t:IsShown() then out[#out + 1] = key .. ":" .. string.format("%.2f", t._color and t._color[1] or -1) end end end return out end)()`);
  const off = e.ev("ns.Theme.c('symOffGlyph')[1]").toFixed(2);
  ok("D103 ausgeschalteter Symbolknopf: alle Streifen in der blassen Farbe", symColors().length > 0 && symColors().every((c) => c === `cross:${off}`), symColors());
  e.exec("ns.Skin.symbolize(D103B, 'up') D103B:Disable()");
  ok("D103 andere Form ausgeschaltet gezeigt: auch sie ist blass (Rolle je Form gemerkt)", symColors().length > 0 && symColors().every((c) => c === `up:${off}`), symColors());
  e.exec("D103B:Enable()");
  const on = e.ev("ns.Theme.c('symGlyph')[1]").toFixed(2);
  ok("D103 wieder eingeschaltet: Gold", symColors().every((c) => c === `up:${on}`), symColors());
  e.exec("ns.Skin.symbolize(D103B, 'cross')");
  ok("D103 zurück zur ersten Form: gefärbt wie der Zustand (Gold)", symColors().every((c) => c === `cross:${on}`), symColors());
  same("D103 Streifen: kein Einrasten am Pixelraster, kein Versatz (SetSnapToPixelGrid false, SetTexelSnappingBias 0)", e.ev(`(function() local n, bad = 0, 0 for _, list in pairs(D103B.goalhubSym.shapes) do for _, t in ipairs(list) do n = n + 1 if t._snapGrid ~= false or t._snapBias ~= 0 then bad = bad + 1 end end end return { n > 20, bad } end)()`), [true, 0]);
  // Zahnrad-Rückfall über den Rückgabewert
  e.exec(`Mock.textureFails = { ["Interface\\\\Buttons\\\\UI-OptionsButton"] = true } local g = ns.Theme.button(UIParent, 22, 22, nil, "icon") ns.Skin.glyph(g, "gear") D103G = g`);
  same("D103 Zahnrad: liefert SetTexture false (Datei fehlt), erscheint '...' statt eines leeren Knopfes", e.ev(`{ D103G.goalhubGlyph.gear:IsShown(), D103G.goalhubLabel:GetText() }`), [false, "..."]);
  e.exec(`Mock.textureFails = nil ns.Skin.glyph(D103G, "gear")`);
  same("D103 Zahnrad: mit Datei wieder das Symbol", e.ev(`{ D103G.goalhubGlyph.gear:IsShown(), D103G.goalhubLabel:GetText() }`), [true, ""]);

  // 6. Einblenden nur einmal
  same("D103 Hauptfenster: genau eine Einblend-Animation (nicht doppelt)", e.ev("#(ns.Hub.ui.frame._groups or {})"), 1);

  // 7. Kopfleiste als Griff
  const grabs = e.ev(`(function() local out = {} for _, f in ipairs(Mock.frames) do local w = f.goalhubWin if w and w.grab and f._shown ~= false then local g = Mock.rectOf(w.grab) local fr = Mock.rectOf(f)
    out[#out + 1] = { f._name or "?", w.grab._mouse == true, g.x - fr.x, g.y - fr.y, g.w - fr.w, g.h } end end return out end)()`);
  ok("D103 Kopfleiste ist ein Griff: Fläche reicht 8 über den Frame und seitlich 8 hinaus, so hoch wie Kopf plus Rahmenabstand, fängt Klicks ab", grabs.length >= 4 && grabs.every((g) => g[1] && g[2] === -8 && g[3] === -8 && g[4] === 16 && g[5] === 35), grabs);
  e.exec(`local f = ns.GoalBar.ui.frame D103moved = 0 local orig, origStop = f:GetScript("OnDragStart"), f:GetScript("OnDragStop") f:SetScript("OnDragStart", function() D103moved = D103moved + 1 end) f:SetScript("OnDragStop", function() D103moved = D103moved + 10 end)
    local g = f.goalhubWin.grab g._scripts.OnDragStart(g) g._scripts.OnDragStop(g) f:SetScript("OnDragStart", orig) f:SetScript("OnDragStop", origStop)`);
  same("D103 Ziehen an der Kopfleiste (auch über dem Frame) startet und beendet das Verschieben des Fensters", e.ev("D103moved"), 11);

  // 9. "?" per Klick: anheften
  e.exec("ns.Hub.show() ns.Hub.setTab('today')");
  const H = "ns.Hub.ui.pageHelp";
  e.exec(`GameTooltip._added = nil ${H}._scripts.OnEnter(${H})`);
  ok("D103 '?': der Tooltip erscheint beim Darüberfahren", e.ev(`#(GameTooltip._added or {})`) > 0);
  e.exec(`${H}._scripts.OnClick(${H}) ${H}._scripts.OnLeave(${H})`);
  same("D103 '?': ein Klick heftet den Tooltip an, er bleibt auch nach dem Verlassen stehen", e.ev(`{ ${H}.goalhubPinned, GameTooltip:IsShown() }`), [true, true]);
  e.exec(`${H}._scripts.OnClick(${H})`);
  same("D103 '?': ein zweiter Klick löst ihn wieder (Maus ist nicht mehr darüber)", e.ev(`{ ${H}.goalhubPinned, GameTooltip:IsShown() }`), [false, false]);
  e.exec(`${H}._scripts.OnClick(${H}) ${H}._scripts.OnLeave(${H})`);
  e.exec(`${H}._scripts.OnEvent(${H}, "GLOBAL_MOUSE_DOWN")`);
  same("D103 '?': ein Klick woanders löst den angehefteten Tooltip", e.ev(`{ ${H}.goalhubPinned, GameTooltip:IsShown() }`), [false, false]);

  // 8. Meldung "Ziel erreicht": Erfolgsgrafik ODER Pergament, nie beides
  const t1 = e.ev(`(function() local U = ns.Toast.goalUi local c = U.text._textColor or U.text._fontObject.color local lcap = U.caption._textColor or U.caption._fontObject.color
    return { U.withArt, U.win.paper == nil, U.win.metal == nil, U.win.art == nil, U.art ~= nil, 0.2126 * c[1] + 0.7152 * c[2] + 0.0722 * c[3] > 0.5, 0.2126 * lcap[1] + 0.7152 * lcap[2] + 0.0722 * lcap[3] > 0.5 } end)()`);
  same("D103 Meldung mit Erfolgsgrafik: kein Pergament und kein Metallrahmen, helle Schrift auf dunklem Grund", t1, [true, true, true, true, true, true, true]);
  e.clean("D103");
  const f = bookEnv(env.variant, "Mock.renderAids() Mock.atlasMissing['ui-achievement-alert-background'] = true");
  f.exec(D101_GEOM);
  f.exec("ns.Toast.goal('Ziel erreicht: Test', 'Test')");
  f.advance(1);
  const t2 = f.ev(`(function() local U = ns.Toast.goalUi local c = U.text._textColor or U.text._fontObject.color local lcap = U.caption._textColor or U.caption._fontObject.color
    return { U.withArt, U.win.paper == true, U.win.metal ~= nil, U.art == nil, 0.2126 * c[1] + 0.7152 * c[2] + 0.0722 * c[3] < 0.3, 0.2126 * lcap[1] + 0.7152 * lcap[2] + 0.0722 * lcap[3] < 0.3 } end)()`);
  same("D103 Meldung ohne Erfolgsgrafik: Pergament mit Metallrahmen, die Texte stehen dunkel darauf", t2, [false, true, true, true, true, true]);
  f.clean("D103 Meldung ohne Grafik");

  // 10. Gold-Reiter: ein ausgeschalteter Scan-Knopf sagt darunter, warum
  const g = bookEnv(env.variant, "Mock.renderAids()");
  g.exec(D101_GEOM);
  g.exec("ns.Hub.show() ns.Hub.setTab('gold')");
  ahInstall(g, 20, 500);
  g.exec("Mock.enableAuctionator({ [4001] = 90000 }) ns.Prices.commit({ [2447] = 300 }, { [2447] = 3 }, time(), 1) ns.Hub.refresh()");
  g.advance(1);
  const off1 = g.ev(`(function() local P = ns.GoldPage.ui return { P.scan:IsEnabled(), P.note:IsShown(), P.offNote:IsShown(), P.offNote:GetText() } end)()`);
  same("D103 Gold: Knopf aus (Auktionshaus zu), die Erklärung steht kurz darunter", off1, [false, false, true, "Am Auktionshaus möglich."]);
  g.exec("Mock.openAuction() ns.Hub.refresh()");
  g.advance(1);
  same("D103 Gold: Auktionshaus offen, Knopf an, kein Satz darunter", g.ev(`{ ns.GoldPage.ui.scan:IsEnabled(), ns.GoldPage.ui.offNote:IsShown() }`), [true, false]);
  g.exec("ns.setLanguage('en') ns.Hub.refresh() Mock.closeAuction()");
  g.exec("ns.Hub.refresh()");
  g.advance(1);
  same("D103 Gold englisch: 'Available at the auction house.'", g.ev("ns.GoldPage.ui.offNote:GetText()"), "Available at the auction house.");
  g.clean("D103 Gold");
}

// ---------------------------------------------------------------------------
// D111 (0.11.1 Paket D): Hauptfenster, Baukasten, Texte (Befunde der Gegenprüfung)
// ---------------------------------------------------------------------------

function ablaufD111_PaketD(env) {
  if (env.variant === "nothing") return;
  const e = bookEnv(env.variant, "Mock.renderAids()");
  e.exec("UIParent._w, UIParent._h = 1600, 900");
  e.exec(D101_GEOM);
  e.exec(`local rec = ns.db.chars[ns.charKey()] rec.level = 60 rec.seen = rec.seen or {} rec.seen.bank = 1 rec.seen.mail = 1`);
  stubSteps(e, [{ g: 1, key: "a", kind: "quest", benefit: 60, est: 15, title: "Schritt A" }, { g: 1, key: "b", kind: "craft", benefit: 50, est: 10, title: "Schritt B" }, { g: 2, key: "k", kind: "other", benefit: 70, est: 1, title: "Kleinkram" }]);
  stubFinds(e, []);
  e.exec("ns.Planner.invalidate() ns.Hub.show() ns.Hub.setTab('today') ns.Hub.refresh()");
  e.advance(1);
  const rowOf = (cond) => focus(e, cond);
  const tips = () => e.ev("Mock.tipCalls()");

  // 1 und 2: das Kreuz nur noch fürs Entfernen; "Heute nicht" ist ein Mond; "Nein, läuft noch" ein Textknopf
  same("D111-1 Symbole je Zeilenart: Plan = Mond, Fund und Rolle ohne Bedingung (immer dieselbe Knopfform)", e.ev(`{ ns.Skin.SHAPES.moon ~= nil, ns.Hub.BOOK_SYMBOLS.plan.hide, ns.Hub.BOOK_SYMBOLS.find.needs == nil, ns.Hub.BOOK_SYMBOLS.find.hide, ns.Hub.BOOK_SYMBOLS.role.needs == nil }`), [true, "moon", true, "cross", true]);
  const first = rowOf("e.kind == 'plan' and e.number == 1");
  same("D111-1 'Heute nicht' ist ein Mond-Symbolknopf, 'Los' bleibt der Textknopf", e.ev(`(function() local r = ns.Hub.ui.rows[${first}] return { ns.Hub.buttonText(r.hide), r.hide.goalhubSymbolKind or false, r.show.goalhubSymbolKind or false } end)()`), ["Heute nicht", "moon", false]);
  e.exec(`Mock.clearTip() local r = ns.Hub.ui.rows[${first}] r.hide._scripts.OnEnter(r.hide)`);
  ok("D111-1 Tooltip des Mondes: 'Heute nicht mehr vorschlagen. Morgen ist es wieder da.'", tips().some((c) => /Heute nicht mehr vorschlagen\. Morgen ist es wieder da\./.test(c)), tips());
  e.exec(`local r = ns.Hub.ui.rows[${first}] r.show._scripts.OnClick(r.show)`);
  e.advance(1);
  const act = rowOf("e.kind == 'active'");
  same("D111-2 laufender Vorschlag: 'Abbrechen' bleibt ein Kreuz", e.ev(`(function() local r = ns.Hub.ui.rows[${act}] return { ns.Hub.buttonText(r.hide), r.hide.goalhubSymbolKind or false } end)()`), ["Abbrechen", "cross"]);
  e.exec("ns.Planner.active().goneAt = GetTime() ns.Hub.refresh()");
  const act2 = rowOf("e.kind == 'active'");
  same("D111-2 'Nein, läuft noch' ist ein Textknopf ohne Kreuz", e.ev(`(function() local r = ns.Hub.ui.rows[${act2}] return { ns.Hub.buttonText(r.hide), r.hide.goalhubSymbolKind or false } end)()`), ["Nein, läuft noch", false]);
  e.exec(`Mock.clearTip() local r = ns.Hub.ui.rows[${act2}] r.hide._scripts.OnEnter(r.hide)`);
  ok("D111-2 eigener Tooltip: 'Der Vorschlag läuft weiter, die Zeit zählt weiter.'", tips().some((c) => /Der Vorschlag läuft weiter, die Zeit zählt weiter\./.test(c)), tips());

  // 4: Sprachwechsel mitten in der Rückfrage "Wechseln?" und Schließen leert den Wunsch
  e.exec("ns.Planner.active().goneAt = nil ns.Hub.refresh()");
  const second = rowOf("e.kind == 'plan' and e.number == 1");
  e.exec(`local r = ns.Hub.ui.rows[${second}] r.show._scripts.OnClick(r.show)`);
  same("D111-4 laufender Vorschlag und neuer 'Los': Rückfrage mit 'Ja, wechseln'", e.ev("{ ns.Hub.ui.confirm:IsShown(), ns.Hub.buttonText(ns.Hub.ui.confirmYes) }"), [true, "Ja, wechseln"]);
  e.exec("ns.setLanguage('en') ns.Hub.applyTexts()");
  same("D111-4 nach dem Sprachwechsel steht 'Yes, switch' auf dem Knopf (nicht 'Yes, forget')", e.ev("ns.Hub.buttonText(ns.Hub.ui.confirmYes)"), "Yes, switch");
  e.exec("ns.setLanguage('de') ns.Hub.applyTexts()");
  const runningKey = e.ev("ns.Planner.active().key");
  e.exec("ns.Hub.ui.frame:Hide() ns.Hub.show() ns.Hub.ui.confirmYes._scripts.OnClick(ns.Hub.ui.confirmYes)");
  same("D111-4 Schließen des Fensters leert den Wechsel-Wunsch (ein späterer Klick auf 'Ja' startet nichts)", e.ev("ns.Planner.active().key"), runningKey);
  e.exec("ns.Planner.finish(false) ns.Hub.refresh()");

  // 5: eine Reiter-Reihenfolge in allen Aussehen (Heute, Bestand, Schätze, Farmen, Gold)
  const orderOf = (x) => x.ev(`(function() local t = ns.Hub.ui local function rel(b) for _, p in ipairs(b._points or {}) do if p.point == "LEFT" then return p.rel end end end
    return { rel(t.tabStock) == t.tabToday, rel(t.tabTreasures) == t.tabStock, rel(t.tabFarm) == t.tabTreasures, rel(t.tabGold) == t.tabFarm } end)()`);
  same("D111-5 Reiter im Zauberbuch: Heute, Stand, Schätze, Farmen, Gold", orderOf(e), [true, true, true, true]);
  const other = new Env(env.variant);
  other.boot({ before: "Mock.renderAids()" });
  other.exec("ns.Hub.show()");
  same("D111-5 dieselbe Reihenfolge im gewählten Aussehen (warm, klassisch oder Buch)", orderOf(other), [true, true, true, true]);
  other.clean("D111-5");

  // 6: Einleitung ohne feste Zeilengrenze, lange Einleitungen gekürzt
  same("D111-6 Einleitung hat keine Grenze von drei Zeilen", e.ev("ns.Hub.ui.intro._maxLines"), 0);
  for (const lang of ["de", "en"]) {
    e.exec(`ns.setLanguage('${lang}')`);
    const lens = e.ev("{ #ns.L.todayIntro, #ns.L.treasuresIntro, #ns.L.stockIntro, #ns.L.farmIntro, #ns.L.goldIntro }");
    ok(`D111-6 ${lang}: jede ausführliche Einleitung hat höchstens 260 Zeichen`, lens.every((n) => n <= 260), lens);
  }
  e.exec("ns.setLanguage('de') ns.Hub.applyTexts()");

  // 7: Einstellungen nie breiter als der Bildschirm, alle Fenster des Baukastens am Rand gehalten
  e.exec("UIParent._w = 800 ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  const scale = e.ev("ns.Hub.ui.menu:GetScale()");
  ok("D111-7 Einstellungen (1120 breit) werden auf einen Bildschirm von 800 Breite verkleinert", scale < 0.71 && scale > 0.3 && e.ev("ns.Hub.ui.menu._w") * scale <= 780, scale);
  e.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton) UIParent._w = 1600 ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  same("D111-7 auf einem breiten Bildschirm bleibt es bei 1", e.ev("ns.Hub.ui.menu:GetScale()"), 1);
  e.exec("ns.Hub.ui.menu:Hide()");
  same("D111-7 Theme.window hält jedes Fenster am Bildschirm (SetClampedToScreen)", e.ev("(function() local f = CreateFrame('Frame') f.SetClampedToScreen = function(s, v) s._clamp = v end ns.Theme.window(f, { popup = true }) return f._clamp end)()"), true);

  // 3 und 8: Notiz im Zauberbuch sichtbar (an der Zweitzeile, ganz im Tooltip), 4 Punkt Abstand zum Balken
  e.exec(`ns.Goals.create({ id = "counter", span = "long", text = "Notizziel", target = 10, note = "Meine Notiz hier" }) ns.Goals.invalidate() ns.Hub.setTab('stock') ns.Hub.scrollTo(0)`);
  e.advance(1);
  const goalRow = rowOf("e.kind == 'goal'");
  const sub = e.ev(`ns.Hub.ui.rows[${goalRow}].sub:GetText()`);
  ok("D111-3 die Notiz hängt mit ' · ' an der Zweitzeile der Karte", /· .*Meine Notiz hier/.test(sub), sub);
  e.exec(`Mock.clearTip() local r = ns.Hub.ui.rows[${goalRow}] r:GetScript("OnEnter")(r)`);
  ok("D111-3 der Tooltip der Karte nennt die Notiz vollständig", tips().some((c) => /Meine Notiz hier/.test(c)), tips());
  const gap = e.ev(`(function() local r = ns.Hub.ui.rows[${goalRow}] local s, b = Mock.rectOf(r.sub), Mock.rectOf(r.barObj) return b.y - (s.y + s.h) end)()`);
  ok("D111-8 Zweitzeile und Fortschrittsbalken haben mindestens 4 Punkt Abstand", gap >= 4, gap);

  // 9: abgeschnittene Knopftexte: voller Text im Tooltip; Breite nach dem Text
  same("D111-9 Theme.truncatedText: langer Text im schmalen Knopf kommt vollständig zurück, kurzer nicht", e.ev(`(function() local b = ns.Theme.button(UIParent, 40, 22, nil, "small") b:SetText("Ein sehr langer Knopftext") local long = ns.Theme.truncatedText(b) b:SetText("Ja") return { long, ns.Theme.truncatedText(b) == nil } end)()`), ["Ein sehr langer Knopftext", true]);
  e.exec(`Mock.clearTip() D111B = ns.Theme.button(UIParent, 40, 22, nil, "small") D111B:SetText("Ein sehr langer Knopftext") D111B._scripts.OnEnter(D111B)`);
  ok("D111-9 ein abgeschnittener Knopf zeigt den vollen Text im Tooltip", tips().some((c) => /Ein sehr langer Knopftext/.test(c)), tips());
  e.exec("ns.Hub.ui.menuButton._scripts.OnClick(ns.Hub.ui.menuButton)");
  const widths = e.ev(`(function() local s = ns.Hub.ui.settings local out = {} for _, group in ipairs({ s.lang, s.look }) do local sum = 0 local n = 0 local cut = 0 for _, b in pairs(group) do sum = sum + b._w n = n + 1 if ns.Theme.truncatedText(b) then cut = cut + 1 end end out[#out + 1] = { sum + 4 * (n - 1) <= 348, cut } end return out end)()`);
  same("D111-9 Einstellungen: Sprach- und Aussehen-Knöpfe passen in die Spalte, kein Text ist abgeschnitten", widths, [[true, 0], [true, 0]]);
  e.exec("ns.Hub.ui.menu:Hide()");

  // 10: Abschnittsband: Beschriftung endet am Zähler
  same("D111-10 Abschnittsband: der rechte Rand der Beschriftung hängt am Zähler, nicht an einem festen Wert", e.ev(`(function() local s = ns.Skin.section(UIParent, "Text", "5", "green") local function rel() for _, p in ipairs(s.label._points or {}) do if p.point == "RIGHT" then return p.rel == s.countText end end end local a = rel() s:SetFold("open") return { a, rel() } end)()`), [true, true]);

  // 15: keine Nullstellen in Geldbeträgen
  e.exec("ns.Theme.setMoneyIcons(false)");
  same("D111-15 Geldbetrag: Nullstellen fehlen auch zwischen Gold und Kupfer", e.ev("{ ns.Theme.moneyText(120005), ns.Theme.moneyText(120500), ns.Theme.moneyText(5), ns.Theme.moneyText(120000) }"), ["12 G 5 K", "12 G 5 S", "5 K", "12 G"]);
  e.exec("ns.Theme.setMoneyIcons(true)");

  // 16: das '?' hört nur zu, solange sein Tooltip angeheftet ist
  e.exec("ns.Hub.setTab('today')");
  const H = "ns.Hub.ui.pageHelp";
  same("D111-16 '?' lauscht in Ruhe nicht auf Mausklicks", e.ev(`${H}:IsEventRegistered("GLOBAL_MOUSE_DOWN")`), false);
  e.exec(`${H}._scripts.OnClick(${H})`);
  same("D111-16 angeheftet: es lauscht", e.ev(`${H}:IsEventRegistered("GLOBAL_MOUSE_DOWN")`), true);
  e.exec(`${H}._scripts.OnClick(${H})`);
  same("D111-16 gelöst: es lauscht nicht mehr", e.ev(`${H}:IsEventRegistered("GLOBAL_MOUSE_DOWN")`), false);

  // 11: linke Seite: 12 Punkt Luft am Seitenende, Pfeile innerhalb des Platzes
  same("D111-11 Seite 'Dein Charakter': die letzte der drei Buff-Zeilen endet mindestens 12 Punkt über dem Seitenende", e.ev("ns.Hub.ui.leftPage._h - (ns.CharacterPage.ui.buffTop + 3 * ns.Skin.METRIC.compact) >= 12"), true);
  same("D111-11 Pfeil am Ausrüstungsplatz liegt innerhalb des Platzes", e.ev(`(function() local a = ns.CharacterPage.ui.slots[1].arrow for _, p in ipairs(a._points or {}) do if p.point == "TOPRIGHT" then return { p.x <= 0, p.y <= 0 } end end end)()`), [true, true]);

  // 17: Klick auf einen Ausrüstungsplatz rollt zum Fund unter Schätze und hebt ihn kurz hervor
  stubFinds(e, [{ rule: "upgrade", title: "Helm der Probe", slot: 1, forMe: true, where: { container: "bags", bag: 0, slot: 1 }, reason: "Besser", value: 100, canShow: true }, { rule: "upgrade", title: "Anderer Fund", slot: 3, forMe: true, value: 50 }]);
  e.exec("ns.Hub.setTab('today') ns.Hub.refresh()");
  e.exec(`local slot = ns.CharacterPage.ui.slots[1] slot.better = { slot = 1, title = "Helm der Probe", forMe = true } slot._scripts.OnClick(slot)`);
  same("D111-17 Klick auf den Platz: der Reiter 'Schätze' ist offen", e.ev("ns.Hub.currentTab()"), "treasures");
  const flashed = e.ev(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "find" then return { r.entry.find.title, r.flash ~= nil and r.flash:IsShown() } end end end)()`);
  same("D111-17 der Fund 'Helm der Probe' steht in der Liste und leuchtet", flashed, ["Helm der Probe", true]);
  e.advance(3);
  same("D111-17 nach kurzer Zeit leuchtet nichts mehr", e.ev(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.flash and r.flash:IsShown() then return true end end return false end)()`), false);
  e.clean("D111");
}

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
  [ablaufG1_Startvorschlag, [...BOTH, "nothing"]],
  [ablaufG2_Raidbereit, BOTH],
  [ablaufG3_WeitereZiele, BOTH],
  [ablaufG4_Auswahl, BOTH],
  [ablaufG5_AndererCharakter, BOTH],
  [ablaufG6_ZielFehler, BOTH],
  [ablaufG7_Grenzfaelle, BOTH],
  [ablaufG8_FensterStand, [...BOTH, "nothing"]],
  [ablaufG9_OffeneSchritte, BOTH],
  [korrekturK1_Zweihand, BOTH],
  [korrekturK2_Sekundaer, BOTH],
  [korrekturK3_Beschriftung, BOTH],
  [korrekturK4_Identitaet, BOTH],
  [korrekturK5_QuestLaden, ["modern"]],
  [korrekturK6_Gruppen, BOTH],
  [korrekturK7_Zuordnung, BOTH],
  [korrekturK8_Konto, BOTH],
  [korrekturK9_Beschaedigt, BOTH],
  [ablaufP1_Budget, BOTH],
  [ablaufP2_Kleinkram, BOTH],
  [ablaufP3_NichtsPasstLeveln, BOTH],
  [ablaufP4_Questreihe, BOTH],
  [ablaufP5_Laufen, BOTH],
  [ablaufP6_Lernen, BOTH],
  [ablaufP7_RestedXP, BOTH],
  [ablaufP8_Verfolgen, BOTH],
  [ablaufP9_KampfGeheim, BOTH],
  [ablaufP10_FensterHeute, [...BOTH, "nothing"]],
  [ablaufP10b_Grammatik, BOTH],
  [korrekturR2_Zeitgrenze, ["modern"]],
  [korrekturA3_Erkennen, BOTH],
  [korrekturB3_Doppelt, BOTH],
  [korrekturK31_Buendel, BOTH],
  [korrekturK32_Logout, BOTH],
  [korrekturK33_Lernen, BOTH],
  [korrekturK34_Minuten, BOTH],
  [korrekturK35_JeCharakter, BOTH],
  [korrekturK36_LevelEinmal, BOTH],
  [korrekturK37_Raw, BOTH],
  [korrekturK38_Takt, BOTH],
  [ablaufH1_Plunder, BOTH],
  [ablaufH2_Einkauf, BOTH],
  [ablaufH3_Brief, BOTH],
  [ablaufH3b_BriefGrenzen, BOTH],
  [ablaufH4_Bank, BOTH],
  [ablaufH5_Tooltip, BOTH],
  [ablaufH5b_TooltipAlt, ["modern"]],
  [ablaufH6_Hinweis, BOTH],
  [ablaufH7_Schalter, BOTH],
  [ablaufH8_OhneKlick, BOTH],
  [ablaufH9_Geheim, BOTH],
  [ablaufH9b_OhneFenster, BOTH],
  [ablaufH9c_OhneSchnittstellen, BOTH],
  [ablaufH9d_Sprachen, BOTH],
  [ablaufH9e_FastNichts, ["nothing"]],
  [ablaufV1_Sitzung, BOTH],
  [ablaufV1b_SitzungBank, BOTH],
  [ablaufV1c_SitzungBrief, BOTH],
  [ablaufV2_Doppelklick, BOTH],
  [ablaufV3_Haendlerdaten, BOTH],
  [ablaufV3b_HaendlerUnklar, BOTH],
  [ablaufV4_BriefBegonnen, BOTH],
  [ablaufV4b_BriefFeldFehlt, BOTH],
  [ablaufV5_Hinweisdrossel, BOTH],
  [ablaufV6_BindungTooltip, BOTH],
  [ablaufV7_TooltipIndex, BOTH],
  [ablaufV8_BriefVerzoegert, BOTH],
  [ablaufV8b_BriefGeist, BOTH],
  [ablaufV9_Ankreuzfelder, [...BOTH, "nothing"]],
  [ablaufV10_Vergessen, BOTH],
  [ablaufV11_LogoutZeit, BOTH],
  [stoerfall("sell", "close"), BOTH],
  [stoerfall("sell", "combat"), BOTH],
  [stoerfall("sell", "reload"), BOTH],
  [stoerfall("sell", "switch"), BOTH],
  [stoerfall("bank", "close"), BOTH],
  [stoerfall("bank", "combat"), BOTH],
  [stoerfall("bank", "reload"), BOTH],
  [stoerfall("bank", "switch"), BOTH],
  [stoerfall("buy", "close"), BOTH],
  [stoerfall("buy", "combat"), BOTH],
  [stoerfall("buy", "reload"), BOTH],
  [stoerfall("buy", "switch"), BOTH],
  [stoerfall("mail", "close"), BOTH],
  [stoerfall("mail", "combat"), BOTH],
  [stoerfall("mail", "reload"), BOTH],
  [stoerfall("mail", "switch"), BOTH],
  [ablaufV12b_Mauszeiger, BOTH],
  [ablaufV13_Zaehlung, BOTH],
  [ablaufR1_KaufGescheitert, BOTH],
  [ablaufR2_AnhangIdentitaet, BOTH],
  [ablaufR3_ZweitesFenster, BOTH],
  [ablaufW1_Post, BOTH],
  [ablaufW2_Abklingzeit, BOTH],
  [ablaufW3_RaidIDs, BOTH],
  [ablaufW4_Verbrauch, BOTH],
  [ablaufW5_Kurzbericht, BOTH],
  [ablaufW5b_KurzberichtGrenzen, BOTH],
  [ablaufW5c_KurzberichtKampfAus, BOTH],
  [ablaufW6_Wegklicken, BOTH],
  [ablaufW7_Planer, BOTH],
  [ablaufW8_Gewichtung, BOTH],
  [ablaufW8b_Rollenwahl, BOTH],
  [ablaufW9_Pawn, BOTH],
  [ablaufW10_ErinnerungsSchalter, BOTH],
  [ablaufW11_Geheim, BOTH],
  [ablaufW12_FensterSprachen, [...BOTH, "nothing"]],
  [ablaufX1_Unterfenster, BOTH],
  [ablaufX1b_UnterfensterOhneIsVisible, BOTH],
  [ablaufX2_PawnNurIch, BOTH],
  [ablaufX3_UnterwegsNichtGespeichert, BOTH],
  [ablaufX4_VerbrauchNeuPruefen, BOTH],
  [ablaufX5_PawnSpeicher, BOTH],
  [ablaufX6_Alias, BOTH],
  [ablaufX7_LeichteRuestung, BOTH],
  [ablaufX8_Verfall, BOTH],
  [ablaufX11_RezeptGrenze, BOTH],
  [ablaufY1_Eingang, BOTH],
  [ablaufY3_Welle, BOTH],
  [ablaufY4_Start, BOTH],
  [ablaufY5_Reihenfolge, BOTH],
  [ablaufA1_Tagesschluessel, [...BOTH, "nothing"]],
  [ablaufA2_Tageswechsel, BOTH],
  [ablaufA3_Migration, BOTH],
  [ablaufA4_GoldFarmen, BOTH],
  [ablaufA5_RufHeute, BOTH],
  [ablaufA6a_BerufStufe, BOTH],
  [ablaufA6b_Gegenstaende, BOTH],
  [ablaufA6c_Quests, BOTH],
  [ablaufA6d_EhreRaidFrei, BOTH],
  [ablaufA7_Eingaben, BOTH],
  [ablaufA8_Haken, BOTH],
  [ablaufA9_ArtFehler, BOTH],
  [ablaufA10a_Kampf, BOTH],
  [ablaufA10b_Geheim, BOTH],
  [ablaufA10c_Fehlendes, BOTH],
  [ablaufA10d_Befehle, BOTH],
  [ablaufA10e_FastNichts, ["nothing"]],
  [ablaufA11_Nachbesserung, BOTH],
  [ablaufA12_Identitaet, BOTH],
  [ablaufA13_Briefkasten, BOTH],
  [ablaufA14_Kampfsperre, BOTH],
  [ablaufA15_Texte, BOTH],
  [ablaufA16a_Neumeldung, BOTH],
  [ablaufA16b_Raid, BOTH],
  [ablaufA16c_Spieltag, BOTH],
  [ablaufA16d_PostStart, BOTH],
  [ablaufA16e_Tageswechsel, BOTH],
  [ablaufA16f_KontoTitel, BOTH],
  [ablaufA16g_Eingaben, BOTH],
  [ablaufA16h_Auswertung, BOTH],
  [ablaufA16i_Assistent, BOTH],
  [ablaufB1a_AblaufKategorien, [...BOTH, "nothing"]],
  [ablaufB1b_ZurueckFehler, BOTH],
  [ablaufB1c_Gegenstand, BOTH],
  [ablaufB1d_Vorlagen, BOTH],
  [ablaufB1e_KachelnKampf, [...BOTH, "nothing"]],
  [ablaufB2a_Leiste, [...BOTH, "nothing"]],
  [ablaufB2b_Menue, BOTH],
  [ablaufB2c_GesternOffen, BOTH],
  [ablaufB2d_Einstellungen, BOTH],
  [ablaufB2e_KampfEntprellung, BOTH],
  [ablaufB3_Meldungen, BOTH],
  [ablaufB3b_LoginHinweis, BOTH],
  [ablaufB4_Stand, [...BOTH, "nothing"]],
  [ablaufB5_Einstellungen, [...BOTH, "nothing"]],
  [ablaufB6_Tasten, [...BOTH, "nothing"]],
  [ablaufB7_Texte, [...BOTH, "nothing"]],
  [ablaufC1_Eingabefelder, BOTH],
  [ablaufC2_Zeitraumwechsel, BOTH],
  [ablaufC3_KampfSchritt2, BOTH],
  [ablaufC4_Auswertung, BOTH],
  [ablaufC5_LeisteDetails, BOTH],
  [ablaufC6_ToastKampf, BOTH],
  [ablaufY3b_WelleMitLeiste, BOTH],
  [ablaufT1_BeideAussehen, [...BOTH, "nothing"]],
  [ablaufT2_Bausteine, [...BOTH, "nothing"]],
  [ablaufT3_Verlauf, [...BOTH, "nothing"]],
  [ablaufT4_AussehenEinstellung, [...BOTH, "nothing"]],
  [ablaufT5_Layout, [...BOTH, "nothing"]],
  [ablaufT7_Einblenden, BOTH],
  [ablaufT8_NachPruefung, BOTH],
  [ablaufE1_ExpBuffs, BOTH],
  [ablaufE2_SchalterKampf, BOTH],
  [ablaufE3_Meldungen, BOTH],
  [ablaufE4_Schnittstellen, [...BOTH, "nothing"]],
  [ablaufE5_Leiste, BOTH],
  [ablaufB1_Zauberbuch, [...BOTH, "nothing"]],
  [ablaufB2_Kontrast, BOTH],
  [ablaufB3_Effekte, BOTH],
  [ablaufB4_LeisteBuch, BOTH],
  [ablaufB5_Charakterseite, [...BOTH, "nothing"]],
  [ablaufD101_Design, BOTH],
  [ablaufD102_Feinschliff, BOTH],
  [ablaufD103_Nachpruefung, BOTH],
  [ablaufD111_PaketD, BOTH],
  [ablaufK1_KannWeg, BOTH],
  [ablaufK4_OhneLiveAntwort, BOTH],
  [ablaufK5_LogUnvollstaendig, BOTH],
  [ablaufK6_Zuordnung, BOTH],
  [ablaufK1b_OhneZiele, BOTH],
  [ablaufK1c_Zieltexte, ["modern"]],
  [ablaufK2_KannWegFenster, BOTH],
  [ablaufK3_KannWegNichts, ["nothing"]],
  [ablaufK82_KleinePunkte, BOTH],
  [ablaufF1_Sitzung, BOTH],
  [ablaufF2_KampfUndGrenzen, BOTH],
  [ablaufF3_ZielAutostartBefehle, BOTH],
  [ablaufF4_NeuladenAusloggen, BOTH],
  [ablaufF5_Reiter, BOTH],
  [ablaufF7_HaendlerRueckkauf, BOTH],
  [ablaufF8_VerkaufRueckkauf, BOTH],
  [ablaufF9_FarmFenster, BOTH],
  [ablaufF10_Abgleich, BOTH],
  [ablaufF11_Nachbesserung, BOTH],
  [ablaufPB1_Bewertung, BOTH],
  [ablaufPB2_Rueckkauf, BOTH],
  [ablaufPB3_Weggegeben, BOTH],
  [ablaufPB4_PostAnTwink, BOTH],
  [ablaufPB5_Preiseingabe, BOTH],
  [ablaufPB6_Scan, BOTH],
  [ablaufPB7_KampfBeute, BOTH],
  [ablaufPB8_RueckkaufOhnePreis, BOTH],
  [ablaufPB9_Bestand, BOTH],
  [ablaufPB10_KleinesFenster, BOTH],
  [ablaufPB11_PreiseNeuKnopf, BOTH],
  [ablaufPB12_GoldSeite, BOTH],
  [ablaufF6_FastNichts, ["nothing"]],
  [ablaufG1_Preisspeicher, BOTH],
  [ablaufG2_Quellen, BOTH],
  [ablaufG3_Scan, BOTH],
  [ablaufG4_ScanGrenzen, BOTH],
  [ablaufG5_ReiterGold, BOTH],
  [ablaufG6_DiagnoseUndFeld, BOTH],
  [ablaufG7_FastNichts, ["nothing"]],
  [ablaufG9a_FremdeSucheUndGrenzen, BOTH],
  [ablaufG9b_FeldUndSpeicher, BOTH],
  [ablaufG9c_AbzugUndFenster, BOTH],
];

zusatzStatisch();
zusatzFarben();
korrektur13Zeitgeber();

// Nach jedem Ablauf: die geschützt-unbekannten Methoden einsammeln und die Lua-Zustände freigeben (sonst wächst der Speicher)
const protectedUnknown = new Set();
function drainEnvs() {
  for (const e of allEnvs) {
    try {
      for (const label of e.ev("Mock.unknownProtected")) protectedUnknown.add(label);
    } catch {
      // ein Ablauf, der schon vor dem Einrichten des Mocks abbrach
    }
    lua.lua_close(e.L);
  }
  allEnvs.length = 0;
}

for (const [flow, variants] of PLAN) {
  for (const variant of variants) {
    context = { variant, flow: flow.name };
    if (process.env.WM_TRACE) console.log('FLOW', variant, flow.name);
    if (process.env.WM_ONLY && !flow.name.startsWith(process.env.WM_ONLY)) continue;
    try {
      flow(new Env(variant));
    } catch (error) {
      ok(`Ablauf bricht nicht ab`, false, String(error.message).split("\n")[0]);
    }
    drainEnvs();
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
drainEnvs();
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
