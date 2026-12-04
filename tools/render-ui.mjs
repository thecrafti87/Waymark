// Frame-Spiegel: lässt den ECHTEN Addon-Code im Probelauf (fengari + tools/wow-mock.lua) die Fenster mit Beispieldaten öffnen
// und zeichnet daraus HTML-Dateien (design/spiegel/*.html), die im Browser so nah wie möglich wie im Spiel aussehen.
//
// Das ist ein Werkzeug für Gestaltung, keine Prüfung: es gehört nicht zu "npm run check".
//
//   npm run spiegel                 alle Szenen auf Deutsch nach design/spiegel/
//   node tools/render-ui.mjs --sprache fr       eine Sprache (de, en, fr, es, ru, pt) nach design/spiegel/<code>/ (alt: --lang)
//   node tools/render-ui.mjs --only leiste,hub  nur diese Szenen
//   node tools/render-ui.mjs --out <Ordner>     anderer Zielordner
//   node tools/render-ui.mjs --look classic     klassisches Aussehen (0.6.0) nach design/spiegel/klassisch/ (npm run spiegel -- --look classic)
//   node tools/render-ui.mjs --ohne-spielgrafik  ohne die echten Spielgrafiken (nur Ersatzflächen und Ersatzschrift)
//   npm run spiegel:vergleich       Vergleichsseite design/spiegel-lokal/vergleich.html: Screenshot aus dem Spiel und Spiegel nebeneinander
//                                   oder übereinander. Screenshots aus design/spiegel-lokal/referenz/ (sonst: -- --referenz <Ordner>).
//                                   Die nachgestellten Daten stehen in tools/spiegel-referenz.mjs.
//   Echte Spielgrafiken und Schriften liegen NUR lokal (Ordner GOALHUB_SPIELGRAFIK, Standard siehe tools/spielgrafik.mjs), nie im Repo;
//   die HTML-Dateien verweisen nur per file:///, es wird nichts eingebettet oder kopiert. Fehlendes bleibt Ersatz und steht am Ende in einer Liste.
//   node tools/render-ui.mjs --look warm        Modern warm (0.7.x) nach design/spiegel/warm/ (Standard ist das Zauberbuch: design/spiegel/)
//
// Ablauf: Mock mit Zeichenhilfen (Mock.renderAids) -> Addon laden -> Szene herstellen -> Mock.dumpUI() liefert alle Rahmen und
// Regionen mit Ankern, Größen, Farben und Texten -> Layout-Auflöser macht daraus absolute Rechtecke (UIParent = 1600 x 900,
// Ursprung unten links wie in WoW) -> HTML mit absolut positionierten Elementen in Zeichenreihenfolge.
//
// Mit Spielgrafik misst auch das Addon selbst mit den echten Schriften (Mock.measure), Atlas-Größen kommen aus atlas.json, und die Schriftgrößen
// sind an Screenshots geeicht (UI-Skalierung 1,2, siehe tools/spielgrafik.mjs).
// Grenzen (stehen auch in jeder Datei unten): ohne Spielgrafik Ersatzflächen und geschätzte Schriftbreite; nie Porträt, 3D-Modell, Animationen
// oder Mausüber-Zustände des Spiels.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import fengari from "fengari";
import { createGfx, DEFAULT_DIR } from "./spielgrafik.mjs";
import { REFERENCES } from "./spiegel-referenz.mjs";
import { comparisonHtml, pngSize } from "./spiegel-vergleich.mjs";

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "..");
const addonDir = path.join(root, "GoalHub");

const args = process.argv.slice(2);
const argValue = (name, fallback) => {
  const i = args.indexOf(name);
  return i >= 0 && args[i + 1] ? args[i + 1] : fallback;
};
// 0.17.1: --sprache <code> (de, en, fr, es, ru, pt); --lang bleibt als altes Wort gültig. Ausgabe für alles außer Deutsch nach <Ordner>/<code>/
const LANG = argValue("--sprache", argValue("--lang", "de"));
const LOCALES = { de: "deDE", en: "enUS", fr: "frFR", es: "esES", ru: "ruRU", pt: "ptBR" };
if (!LOCALES[LANG]) {
  console.error(`Abbruch: unbekannte Sprache "${LANG}" (erlaubt: ${Object.keys(LOCALES).join(", ")})`);
  process.exit(1);
}
const ONLY = argValue("--only", "").split(",").map((s) => s.trim()).filter(Boolean);
const LOOK_ARG = argValue("--look", "book");
const LOOK = LOOK_ARG === "classic" ? "classic" : LOOK_ARG === "warm" ? "warm" : "book";
// 0.15.1: Mit echter Spielgrafik schreibt der Spiegel nach design/spiegel-lokal/ (steht in .gitignore, die Seiten verweisen per file:/// auf lokale Dateien);
// ins getrackte design/spiegel/ kommt nur, was ohne Spielgrafik entstanden ist (--ohne-spielgrafik oder Ordner fehlt).
const GFX = createGfx({ dir: process.env.GOALHUB_SPIELGRAFIK || DEFAULT_DIR, enabled: !args.includes("--ohne-spielgrafik") });
const BASE_DIR = GFX.active ? "design/spiegel-lokal" : "design/spiegel";
const sameDir = (a, b) => (process.platform === "win32" ? a.toLowerCase() === b.toLowerCase() : a === b);
const underDir = (p, dir) => sameDir(p, dir) || (process.platform === "win32" ? p.toLowerCase().startsWith((dir + path.sep).toLowerCase()) : p.startsWith(dir + path.sep));
const OUT = path.resolve(root, argValue("--out", (LANG === "de" ? BASE_DIR : `${BASE_DIR}/${LANG}`) + (LOOK === "classic" ? "/klassisch" : LOOK === "warm" ? "/warm" : "")));
{
  // Getrackte Dateien bekommen nie file:///-Pfade: mit echter Spielgrafik nie nach design/spiegel/ schreiben, auch nicht mit --out
  const tracked = path.resolve(root, "design/spiegel");
  if (GFX.active && underDir(OUT, tracked)) {
    console.error(`Abbruch: Mit echter Spielgrafik darf nicht nach ${tracked} geschrieben werden (getrackte Dateien bekommen keine file:///-Pfade). Nimm design/spiegel-lokal/ oder --ohne-spielgrafik.`);
    process.exit(1);
  }
  console.log(`Spiegel: ${GFX.active ? "mit echter Spielgrafik (lokal, nicht im Repo)" : "ohne Spielgrafik (Ersatz)"}, Ausgabe nach ${OUT}`);
}
const SCREEN = { w: 1600, h: 900 };

// ---------------------------------------------------------------------------
// Lua-Umgebung (kleine Fassung der Hilfen aus tools/smoke.mjs)
// ---------------------------------------------------------------------------

const tocText = fs.readFileSync(path.join(addonDir, "GoalHub.toc"), "utf8");
const tocFiles = tocText.split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("#")).map((l) => l.replace(/\\/g, "/"));
const VERSION = (/^##\s*Version:\s*(.*)$/m.exec(tocText) || [])[1]?.trim() || "?";

function luaLit(v) {
  if (v === null || v === undefined) return "nil";
  if (typeof v === "number" || typeof v === "boolean") return String(v);
  if (typeof v === "string") return JSON.stringify(v);
  if (Array.isArray(v)) return "{" + v.map(luaLit).join(", ") + "}";
  return "{" + Object.entries(v).map(([k, x]) => `[${/^\d+$/.test(k) ? k : JSON.stringify(k)}] = ${luaLit(x)}`).join(", ") + "}";
}

class Env {
  constructor() {
    this.L = lauxlib.luaL_newstate();
    lualib.luaL_openlibs(this.L);
    this.run(fs.readFileSync(path.join(here, "wow-mock.lua"), "utf8"), "@tools/wow-mock.lua");
  }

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
    return JSON.parse(this.run(`local ns = Mock.ns; local C = ns.Compat; return Mock.json(${expression})`, "=ev"));
  }

  advance(seconds) {
    this.exec(`Mock.advance(${seconds})`);
  }

  // Mit den echten Schriften misst auch das Addon selbst (GetStringWidth/Height) richtig: Umbrüche, Knopfbreiten und Zeilenhöhen wie im Spiel
  useRealFontMetrics() {
    if (!GFX.active) return;
    const L = this.L;
    // Atlas-Größen aus atlas.json statt der Schätzung im Mock: das Addon setzt die Rahmenteile in ihrer Größe
    this.exec(`Mock.atlasSizes = ${luaLit(GFX.atlasSizes())}`);
    lua.lua_pushcfunction(L, (S) => {
      lua.lua_pushnumber(S, GFX.sizeFactor(lua.lua_tojsstring(S, 1), lua.lua_tonumber(S, 2)));
      return 1;
    });
    lua.lua_setglobal(L, to_luastring("__lineFactor"));
    this.exec("Mock.lineFactor = __lineFactor");
    lua.lua_pushcfunction(L, (S) => {
      const text = lua.lua_tojsstring(S, 1);
      const font = lua.lua_tojsstring(S, 2);
      const size = lua.lua_tonumber(S, 3);
      const width = GFX.measure(font, text, size);
      if (width == null) lua.lua_pushnil(S);
      else lua.lua_pushnumber(S, width);
      return 1;
    });
    lua.lua_setglobal(L, to_luastring("__measure"));
    this.exec("Mock.measure = __measure");
  }

  // Richtet den Mock (Variante "modern", also wie Forever) mit Zeichenhilfen ein, lädt alle Addon-Dateien und loggt ein
  boot() {
    this.exec(`Mock.setup("modern", { locale = ${JSON.stringify(LOCALES[LANG])} })`);
    this.exec("Mock.renderAids()");
    this.useRealFontMetrics();
    // Spielbildschirm und Minikarte (der Mock gibt beiden keine Größe)
    this.exec(`UIParent._w, UIParent._h = ${SCREEN.w}, ${SCREEN.h}
      Minimap:SetSize(140, 140) Minimap:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -24, -24)`);
    for (const file of tocFiles) {
      const src = fs.readFileSync(path.join(addonDir, file), "utf8");
      lua.lua_pushstring(this.L, to_luastring(src));
      lua.lua_setglobal(this.L, to_luastring("__src"));
      this.run(`Mock.loadAddonFile(${JSON.stringify("GoalHub/" + file)}, __src)`, "=load");
    }
    this.exec(`local original = Mock.ns.initDB Mock.ns.initDB = function(...) original(...) if Mock.ns.db and Mock.ns.db.settings then Mock.ns.db.settings.look = ${JSON.stringify(LOOK)} end end`);
    this.exec("Mock.login()");
    if (LANG !== "de") this.exec(`ns.db.settings.language = '${LANG}' ns.setLanguage('${LANG}')`);
    this.advance(2);
  }

  close() {
    lua.lua_close(this.L);
  }
}

const localEpoch = (y, m, d, h, min = 0) => Math.floor(new Date(y, m - 1, d, h, min).getTime() / 1000);
const setTime = (env, epoch) => env.exec(`Mock.epoch = ${epoch} - math.floor(Mock.clockMs / 1000)`);

function make(env, fields) {
  const r = env.ev(`(function() local g, e = ns.Goals.create(${luaLit(fields)}) return { goal = g, err = e } end)()`);
  if (!r.goal) warn(`Beispielziel nicht angelegt: ${JSON.stringify(fields)} -> ${r.err}`);
  return r.goal;
}

const sceneWarnings = []; // Texte, die am Ende genannt werden
function warn(text) {
  if (!sceneWarnings.includes(text)) sceneWarnings.push(text);
}

// Ein Charakter mit Beispieldaten für alle Szenen (deutsch, Variante "modern")
function sampleWorld(env) {
  env.exec(`
    Mock.defineItem(6001, { name = "Mondblume", quality = 1 })
    local rec = ns.db.chars[ns.charKey()]
    rec.level = 60 rec.faction = "Horde" rec.money = 32000000
    rec.reputations = { { name = "Donnerfels", factionID = 81, standing = 5, value = 1200, min = 0, max = 6000 },
      { name = "Orgrimmar", factionID = 76, standing = 6, value = 3400, min = 0, max = 12000 } }
    rec.professions = { { name = "Alchemie", rank = 225, max = 300 }, { name = "Kräuterkunde", rank = 300, max = 300 },
      { name = "Angeln", rank = 150, max = 300, secondary = true } }
    rec.questsDone = {}
    rec.seen = rec.seen or {}
    ns.db.raidNames = { ["Geschmolzener Kern"] = true }
    ns.db.chars["Zweit-Testrealm"] = { name = "Zweit", realm = "Testrealm", faction = "Horde", class = "MAGE", level = 20, money = 1000, seen = { bags = time() } }
    ns.Goals.invalidate()`);
}

// Beispieldaten für die Seite "Dein Charakter" im Zauberbuch: Stufe 34, Erholung, ein paar Gegenstände, ein besserer Fund für die Schultern
function sampleCharacter(env) {
  env.exec(`
    LOCALIZED_CLASS_NAMES_MALE = { HUNTER = "Jäger", MAGE = "Magier" }
    local P = Mock.world.player
    P.level, P.xp, P.xpMax, P.rested = 34, 7200, 12000, 2400
    local items = { [1] = { "Helm des Wolfsjägers", 3 }, [2] = { "Amulett der Ruhe", 2 }, [15] = { "Umhang aus Wolfsleder", 2 }, [5] = { "Brustplatte der Ausdauer", 3 },
      [9] = { "Armschienen des Spähers", 1 }, [10] = { "Handschuhe der Jagd", 2 }, [6] = { "Gürtel aus Kettengeflecht", 2 }, [7] = { "Beinschienen der Bergwacht", 3 },
      [8] = { "Stiefel des Pfadfinders", 1 }, [11] = { "Ring der Findigkeit", 4 }, [13] = { "Talisman der Wildnis", 3 }, [16] = { "Wolfsjäger-Bogen", 3 }, [18] = { "Kurzbogen", 2 } }
    local id = 7000
    for slot, def in pairs(items) do
      id = id + 1
      Mock.defineItem(id, { name = def[1], quality = def[2] })
      Mock.world.equipped[slot] = id
    end
    Mock.defineItem(7100, { name = "Lederschultern des Wolfs", quality = 3 })
    local better = ns.Treasures.newFind("gear", 7100, nil, { char = ns.charKey(), container = "bags", bag = 0, slot = 2 },
      { title = "Lederschultern des Wolfs", reason = "Dein Platz „Schultern“ ist noch leer.", slot = 3, forMe = true, action = "equip" })
    local betterRing = ns.Treasures.newFind("gear", 7100, nil, { char = ns.charKey(), container = "bags", bag = 0, slot = 3 },
      { title = "Silberring der Findigkeit", reason = "Besser", slot = 12, forMe = true, action = "equip" })
    ns.Treasures.find = function() return { better, betterRing }, {} end
    Mock.setAura(1243969, 720, 1) Mock.setAura(429959, 3000, 2)
    ns.XpBuffs.check()`);
}

// Beispieldaten für den Abschnitt "Kann weg" (0.8.1) im Reiter Schätze: zwei sichere Funde und ein vermuteter, die Regel steht mit ihrem Zustand in der Liste.
// Legt sich um die jeweils geltende Fundliste (echte Regeln oder die Beispielfunde von sampleCharacter).
function sampleObsolete(env) {
  env.exec(`
    Mock.defineItem(7201, { name = "Wolfsfleisch", quality = 1 })
    Mock.defineItem(7202, { name = "Verlorenes Amulett", quality = 1, sellPrice = 1200 })
    Mock.defineItem(7203, { name = "Zerrissene Karte", quality = 1 })
    local L = ns.L
    local where = function(slot) return { char = ns.charKey(), container = "bags", bag = 0, slot = slot } end
    local finds = {
      ns.Treasures.newFind("obsolete", 7202, nil, where(6), { title = "Verlorenes Amulett", score = 20, sure = true, action = "discard",
        reason = string.format(L.obsoleteDone, "Das Amulett der Ahnen") .. " " .. string.format(L.obsoleteSell, ns.formatMoney(1200)) }),
      ns.Treasures.newFind("obsolete", 7201, nil, where(5), { title = "Wolfsfleisch", score = 20, sure = true, action = "discard",
        reason = string.format(L.obsoleteGone, "Wölfe jagen") }),
      ns.Treasures.newFind("obsolete", 7203, nil, where(9), { title = "Zerrissene Karte", score = 15, sure = false, action = "discard", reason = L.obsoleteGuess }),
    }
    local base = ns.Treasures.find
    ns.Treasures.find = function()
      local baseFinds, baseStates = base()
      local out, states = {}, {}
      for _, f in ipairs(baseFinds) do if f.rule ~= "obsolete" then out[#out + 1] = f end end
      for _, f in ipairs(finds) do out[#out + 1] = f end
      for _, st in ipairs(baseStates) do if st.id ~= "obsolete" then states[#states + 1] = st end end
      states[#states + 1] = { id = "obsolete", state = "ok", count = #finds, titleKey = "ruleObsoleteTitle", explainKey = "ruleObsoleteExplain" }
      return out, states
    end
    ns.Treasures.invalidate()`);
}

// Die Beispielziele der Szenen "Meine Ziele": gestern 1 offen, heute 4, langfristig 3
function sampleGoals(env) {
  const day1 = localEpoch(2026, 11, 19, 12);
  const day2 = localEpoch(2026, 11, 20, 7);
  const evening = localEpoch(2026, 11, 20, 19, 30);
  env.exec("ns.db.goals = {} ns.Goals.invalidate()");
  setTime(env, day1);
  const old = make(env, { id: "counter", span: "today", text: "Kräuter sammeln", target: 10 });
  if (old) env.exec(`ns.Goals.byUid(${JSON.stringify(old.uid)}).count = 4`);
  setTime(env, day2);
  env.exec("ns.Goals.rollover()");
  setTime(env, evening);
  const farm = make(env, { id: "goldfarm", span: "today", target: 1000000 });
  if (farm) env.exec(`ns.Goals.byUid(${JSON.stringify(farm.uid)}).gained = 630000`);
  const rep = make(env, { id: "reputation", span: "today", param: 81, target: 3000 });
  if (rep) env.exec("ns.db.chars[ns.charKey()].reputations[1].value = 3300");
  const counter = make(env, { id: "counter", span: "today", text: "Mondblumen sammeln", target: 5 });
  if (counter) env.exec(`ns.Goals.byUid(${JSON.stringify(counter.uid)}).count = 2`);
  make(env, { id: "check", span: "today", text: "Post leeren" });
  make(env, { id: "questchain", span: "long", param: "onyxia_horde" });
  env.exec("ns.db.chars[ns.charKey()].questsDone = { [4903] = true, [4941] = true, [4974] = true }");
  make(env, { id: "gold", span: "long", char: "*", target: 100000000 });
  const prof = make(env, { id: "profession", span: "long", param: "Alchemie", target: 300 });
  if (prof) env.exec("ns.db.chars[ns.charKey()].professions[1].rank = 300");
  env.exec("ns.Goals.invalidate() ns.GoalBar.refresh()");
  env.advance(2);
  env.exec("ns.GoalBar.refresh()");
}

// ---------------------------------------------------------------------------
// Layout-Auflöser: Anker -> absolute Rechtecke (x links, y UNTEN, y wächst nach oben wie in WoW)
// ---------------------------------------------------------------------------

const STRATA = { BACKGROUND: 0, LOW: 1, MEDIUM: 2, HIGH: 3, DIALOG: 4, FULLSCREEN: 5, FULLSCREEN_DIALOG: 6, TOOLTIP: 7 };
const LAYER = { BACKGROUND: 0, BORDER: 1, ARTWORK: 2, OVERLAY: 3, HIGHLIGHT: 4 };
const H_OF = { TOPLEFT: "L", LEFT: "L", BOTTOMLEFT: "L", TOP: "C", CENTER: "C", BOTTOM: "C", TOPRIGHT: "R", RIGHT: "R", BOTTOMRIGHT: "R" };
const V_OF = { TOPLEFT: "T", TOP: "T", TOPRIGHT: "T", LEFT: "M", CENTER: "M", RIGHT: "M", BOTTOMLEFT: "B", BOTTOM: "B", BOTTOMRIGHT: "B" };
const CHAR_WIDTH = 0.55; // Schätzung der Zeichenbreite in Schriftgrößen
const LINE_HEIGHT = 1.2;

const stripCodes = (text) =>
  String(text).replace(/\|c[0-9a-fA-F]{8}/g, "").replace(/\|r/g, "").replace(/\|T[^|]*\|t/g, "").replace(/\|H[^|]*\|h/g, "").replace(/\|h/g, "").replace(/\|n/g, "\n").replace(/\|\|/g, "|");

class Layout {
  constructor(nodes) {
    this.nodes = nodes;
    this.byId = new Map(nodes.map((n) => [n.id, n]));
    this.root = nodes.find((n) => n.name === "UIParent");
    this.rects = new Map();
    this.busy = new Set();
    this.scales = new Map();
    this.warnings = [];
  }

  warn(text) {
    if (!this.warnings.includes(text)) this.warnings.push(text);
  }

  label(n) {
    return `${n.name || n.kind}${n.origin ? " (" + n.origin + ")" : ""}`;
  }

  parentOf(n) {
    if (n === this.root) return null;
    return (n.parent != null ? this.byId.get(n.parent) : null) || this.root;
  }

  scale(n) {
    if (this.scales.has(n.id)) return this.scales.get(n.id);
    let s = 1;
    if (n !== this.root) {
      const parent = this.parentOf(n);
      s = (n.region ? 1 : (n.scale ?? 1)) * (parent ? this.scale(parent) : 1);
    }
    this.scales.set(n.id, s);
    return s;
  }

  fontSize(n) {
    return n.font?.size || 12;
  }

  // Größe eines Textes: Breite nach Zeichenzahl, bei Umbruch auf die verfügbare Breite
  textMetrics(n, width) {
    const size = this.fontSize(n) * this.scale(n);
    const lines = stripCodes(n.text || "").split("\n");
    // Echte Schrift: Breite aus den Tabellen der TTF-Datei, Umbruch an Leerzeichen (sonst die Schätzung unten)
    const fontPath = n.font?.path || "FRIZQT__";
    if (GFX.active && GFX.measure(fontPath, "x", size) != null) {
      const factor = GFX.sizeFactor(fontPath, this.fontSize(n));
      const widths = lines.map((l) => GFX.measure(fontPath, l, size, factor));
      let real = 0;
      for (const line of lines) real += n.wordWrap !== false && width ? GFX.wrapLines(fontPath, line, size, Math.max(width, 1), factor) : 1;
      if (n.maxLines) real = Math.min(real, n.maxLines);
      return { width: Math.max(...widths), height: real * size * factor, lines: real };
    }
    const widest = Math.max(...lines.map((l) => [...l].length)) * CHAR_WIDTH * size;
    let count = 0;
    for (const line of lines) {
      const w = [...line].length * CHAR_WIDTH * size;
      count += n.wordWrap !== false && width ? Math.max(1, Math.ceil(w / Math.max(width, 1))) : 1;
    }
    if (n.maxLines) count = Math.min(count, n.maxLines);
    return { width: widest, height: count * size * LINE_HEIGHT, lines: count };
  }

  // Löst eine Achse aus Ankerpunkten auf. cons: [{ k: "L"|"C"|"R" (oder T/M/B), v }], size: bekannte Größe oder null.
  // Gibt { start, size, derived } zurück; start ist die kleinere Koordinate (links bzw. unten).
  solve(cons, size, lo, mid, hi) {
    const a = cons.find((c) => c.k === lo);
    const b = cons.find((c) => c.k === hi);
    const c = cons.find((x) => x.k === mid);
    if (a && b) return { start: Math.min(a.v, b.v), size: Math.abs(b.v - a.v), derived: true };
    if (size != null) {
      if (a) return { start: a.v, size };
      if (b) return { start: b.v - size, size };
      if (c) return { start: c.v - size / 2, size };
    }
    if (c && (a || b)) {
      const o = a || b;
      const half = Math.abs(c.v - o.v);
      return { start: c.v - half, size: half * 2, derived: true };
    }
    return null;
  }

  rect(n) {
    if (this.rects.has(n.id)) return this.rects.get(n.id);
    if (this.busy.has(n.id)) {
      this.warn(`Zyklus bei den Ankern: ${this.label(n)}`);
      return null;
    }
    this.busy.add(n.id);
    let result = null;
    try {
      result = this.compute(n);
    } finally {
      this.busy.delete(n.id);
    }
    this.rects.set(n.id, result);
    return result;
  }

  compute(n) {
    const es = this.scale(n);
    if (n === this.root) return { x: 0, y: 0, w: SCREEN.w, h: SCREEN.h };
    if (n.allPoints != null) {
      const target = n.allPoints === 0 ? this.parentOf(n) : this.byId.get(n.allPoints);
      const r = target && this.rect(target);
      if (!r) {
        this.warn(`SetAllPoints auf unauflösbaren Bezug: ${this.label(n)}`);
        return null;
      }
      return { ...r };
    }
    const holder = n.region && n.parent != null ? this.byId.get(n.parent) : null;
    if ((!n.points || n.points.length === 0) && holder && holder.thumb === n.id && n.w != null && n.h != null) {
      // Griff eines Schiebereglers: das Spiel setzt ihn selbst an die Stelle des Werts
      const pr = this.rect(holder);
      if (!pr) return null;
      const w = n.w * es;
      const h = n.h * es;
      const frac = holder.max > holder.min ? Math.max(0, Math.min(1, ((holder.value ?? holder.min) - holder.min) / (holder.max - holder.min))) : 0;
      if (String(holder.orientation).toUpperCase() === "HORIZONTAL") return { x: pr.x + frac * (pr.w - w), y: pr.y + (pr.h - h) / 2, w, h };
      return { x: pr.x + (pr.w - w) / 2, y: pr.y + pr.h - h - frac * (pr.h - h), w, h };
    }
    if (!n.points || n.points.length === 0) {
      if (n.visible && (n.text || n.color || n.texture != null || n.gradient || n.atlas)) this.warn(`ohne Anker, wird im Spiel nicht gezeigt: ${this.label(n)}`);
      return null;
    }
    const xs = [];
    const ys = [];
    for (const p of n.points) {
      const relNode = p.rel != null ? this.byId.get(p.rel) : this.parentOf(n);
      if (!relNode) {
        this.warn(`Anker auf unbekannten Bezug: ${this.label(n)}`);
        return null;
      }
      const rr = this.rect(relNode);
      if (!rr) {
        this.warn(`Anker auf Region ohne Rechteck: ${this.label(n)} -> ${this.label(relNode)}`);
        return null;
      }
      const rp = p.rp || p.p;
      const rx = rr.x + { L: 0, C: rr.w / 2, R: rr.w }[H_OF[rp] || "C"];
      const ry = rr.y + { B: 0, M: rr.h / 2, T: rr.h }[V_OF[rp] || "M"];
      xs.push({ k: H_OF[p.p] || "C", v: rx + (p.x || 0) * es });
      ys.push({ k: V_OF[p.p] || "M", v: ry + (p.y || 0) * es });
    }
    let w = n.w != null ? n.w * es : null;
    let h = n.h != null ? n.h * es : null;
    let X = this.solve(xs, w, "L", "C", "R");
    const isText = n.kind === "FontString";
    if (isText && n.h === 0) h = null; // wie im Spiel: Höhe 0 bei Text heißt "so hoch wie der Text"
    if (isText && n.w === 0) w = null;
    if (isText && n.w === 0) X = this.solve(xs, null, "L", "C", "R");
    if (!X && isText && n.text) {
      w = this.textMetrics(n, null).width;
      X = this.solve(xs, w, "L", "C", "R");
    }
    if (!X) X = { start: xs[0].v, size: w ?? 0 };
    if (isText && n.text && h == null) {
      h = this.textMetrics(n, X.size).height;
    }
    let Y = this.solve(ys, h, "B", "M", "T");
    if (!Y) Y = { start: ys[0].v - (ys[0].k === "T" ? 0 : 0), size: h ?? 0 };
    if (!Y.derived && h == null && !isText) {
      // Höhe unbekannt und nur ein Anker: die Fläche hängt am Ankerpunkt
      Y = { start: ys[0].k === "T" ? ys[0].v : ys[0].v, size: 0 };
    }
    return { x: X.start, y: Y.start, w: X.size, h: Y.size };
  }

  strata(n) {
    if (n.region) return this.strata(this.parentOf(n));
    if (n.strata && STRATA[n.strata] != null) return STRATA[n.strata];
    if (n === this.root) return STRATA.MEDIUM;
    return this.strata(this.parentOf(n));
  }

  level(n) {
    if (n.region) return this.level(this.parentOf(n));
    if (n.level != null) return n.level;
    if (n === this.root) return 0;
    return this.level(this.parentOf(n)) + 1;
  }

  alpha(n) {
    let a = 1;
    for (let cur = n, guard = 0; cur && guard < 60; cur = this.parentOf(cur), guard++) a *= cur.alpha ?? 1;
    return a;
  }

  // Rechteck, auf das Kinder zugeschnitten werden (nächster Vorfahr, der Kinder beschneidet; ScrollFrames immer)
  clipOf(n) {
    let clip = null;
    for (let cur = this.parentOf(n), guard = 0; cur && guard < 60; cur = this.parentOf(cur), guard++) {
      if (cur.clips || cur.kind === "ScrollFrame") {
        const r = this.rect(cur);
        if (r) clip = clip ? intersect(clip, r) : r;
      }
    }
    return clip;
  }
}

function intersect(a, b) {
  const x = Math.max(a.x, b.x);
  const y = Math.max(a.y, b.y);
  const x2 = Math.min(a.x + a.w, b.x + b.w);
  const y2 = Math.min(a.y + a.h, b.y + b.h);
  return { x, y, w: Math.max(0, x2 - x), h: Math.max(0, y2 - y) };
}

// ---------------------------------------------------------------------------
// HTML zeichnen
// ---------------------------------------------------------------------------

const esc = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
const num = (v) => Math.round(v * 100) / 100;
const rgba = (c, extraAlpha = 1) => {
  const [r, g, b, a = 1] = c;
  return `rgba(${Math.round(r * 255)},${Math.round(g * 255)},${Math.round(b * 255)},${num(a * extraAlpha)})`;
};

// Wow-Text in HTML: Farbcodes |cAARRGGBB ... |r, |n, ||, Texturen/Links entfernt
function wowHtml(text) {
  let out = "";
  let open = 0;
  const s = String(text);
  for (let i = 0; i < s.length; i++) {
    if (s[i] === "|") {
      const next = s[i + 1];
      if (next === "c" && /^[0-9a-fA-F]{8}/.test(s.slice(i + 2, i + 10))) {
        const hex = s.slice(i + 4, i + 10);
        out += `<span style="color:#${hex}">`;
        open++;
        i += 9;
        continue;
      }
      if (next === "r") {
        if (open > 0) {
          out += "</span>";
          open--;
        }
        i += 1;
        continue;
      }
      if (next === "n") {
        out += "<br>";
        i += 1;
        continue;
      }
      if (next === "|") {
        out += "|";
        i += 1;
        continue;
      }
      if (next === "T") {
        const end = s.indexOf("|t", i);
        if (end > 0) {
          // Münzsymbole der Geld-Anzeige (0.9.2): ein runder Punkt in Gold, Silber oder Kupfer; andere Einbettungen entfallen
          const tag = s.slice(i, end);
          const coin = /Gold/i.test(tag) ? "#e8c24a" : /Silver/i.test(tag) ? "#c9ccd2" : /Copper/i.test(tag) ? "#c27a43" : null;
          if (coin) out += `<i style="display:inline-block;width:0.8em;height:0.8em;border-radius:50%;background:${coin};box-shadow:0 0 0 1px rgba(0,0,0,.55);margin:0 0 0 2px;vertical-align:-1px"></i>`;
          i = end + 1;
          continue;
        }
      }
      if (next === "H") {
        const end = s.indexOf("|h", i + 2);
        if (end > 0) {
          i = end + 1;
          continue;
        }
      }
      if (next === "h") {
        i += 1;
        continue;
      }
    }
    if (s[i] === "\n") out += "<br>";
    else out += esc(s[i]);
  }
  return out + "</span>".repeat(open);
}

const fallbackFamily = (p) => (/ARIALN/i.test(p || "") ? "'Arial Narrow',Arial,sans-serif" : /MORPHEUS/i.test(p || "") ? "'Palatino Linotype','Book Antiqua',Georgia,serif" : "Georgia,'Times New Roman',serif");
// Mit der echten Schrift aus dem lokalen Ordner (ohne Pfad gilt Friz Quadrata wie im Spiel); sonst der Ersatz
const fontFamily = (p) => GFX.fontFamily?.(p || "FRIZQT__", fallbackFamily(p)) || fallbackFamily(p);
const fontExtra = (p) => (!GFX.fontFamily?.(p || "FRIZQT__", "") && /MORPHEUS/i.test(p || "") ? ";font-style:italic;font-weight:600" : "");

// Texturpfad -> Ersatzfläche. Liefert { css, label } oder null, wenn der Pfad nicht erkannt wird.
function textureStand(tex, vertex, ctx) {
  const t = String(tex);
  const tint = vertex ? rgba(vertex) : null;
  if (/WHITE8X8/i.test(t)) return { css: `background:${tint || "#fff"}` };
  const icon = /Interface[\\/]Icons[\\/](.+)$/i.exec(t);
  if (icon) {
    const name = icon[1].split("_").filter((part) => !/^(INV|Trade|Spell|Ability|Misc|Item|Weapon|Armor|Potion|Food|\d+)$/i.test(part))[0] || icon[1];
    let hash = 0;
    for (const ch of icon[1]) hash = (hash * 31 + ch.charCodeAt(0)) >>> 0;
    const hue = hash % 360;
    return { css: `background:linear-gradient(135deg,hsl(${hue},45%,42%),hsl(${hue},45%,24%));border:1px solid #000;color:#fff;font:600 11px Georgia,serif;display:grid;place-items:center`, text: name[0]?.toUpperCase() || "?" };
  }
  if (/PaperDoll[\\/]UI-PaperDoll-Slot/i.test(t)) return { css: "background:radial-gradient(circle at 50% 40%,#5b4a30,#2c2214);border-radius:2px" };
  if (/^Portrait:/i.test(t)) return { css: "background:radial-gradient(circle at 50% 38%,#e8c9a0 0 22%,transparent 23%),radial-gradient(ellipse at 50% 100%,#5b6f8a 0 38%,transparent 39%),linear-gradient(#7aa0c8,#3d5a7a);border-radius:50%" };
  if (/UI-CheckBox-Up|UI-CheckBox-Down/i.test(t)) return { css: "background:#1b140d;border:2px solid #8a7a52;border-radius:3px;box-sizing:border-box" };
  if (/UI-CheckBox-Check/i.test(t)) return { css: "color:#ffd100;font:700 18px Georgia,serif;display:grid;place-items:center", text: "✓" };
  if (/UI-Panel-Button|UI-DialogBox-Button|Buttons[\\/]UI-Panel/i.test(t)) return { css: BUTTON_CSS };
  if (/DialogFrame|UI-DialogBox|Tooltips[\\/]UI-Tooltip|UI-Panel-Background|ChatFrame/i.test(t)) return { css: "background:#17120d;border:1px solid #7d6a3c;box-sizing:border-box" };
  if (/UI-OptionsButton/i.test(t)) return { css: "color:#ffe9a8;font:700 15px Georgia;display:grid;place-items:center", text: "⚙" };
  if (/Interface[\\/]Buttons[\\/]/i.test(t)) return { css: "background:#3a3a46;border:1px solid #777;box-sizing:border-box", label: t.split(/[\\/]/).pop() };
  ctx.warn(`Textur nicht nachgebaut (graue Ersatzfläche): ${t}`);
  return { css: "background:repeating-linear-gradient(45deg,#555 0 4px,#444 4px 8px);opacity:.8", label: t.split(/[\\/]/).pop() };
}

// Atlas des Spiels -> Ersatzfläche (Spiegel: Spielgrafiken angenähert). Liefert { css, inner? } oder null.
// Seit 0.11.1 gibt es im Standard-Aussehen keine Buch-Atlanten mehr: Flächen, Karten und Linien sind eigene Farbflächen und kommen aus den Knoten.
const ATLAS_CSS = {
  "UI-Frame-Portrait": { css: "border-radius:50%;border:4px solid #c9a050;box-shadow:inset 0 0 0 2px #000,0 0 0 1px #000,0 2px 6px rgba(0,0,0,.5)" },
  "UI-Frame-PortraitMetal-CornerTopLeft": { css: "background:radial-gradient(circle at 38px 39px,transparent 0 31px,#e2c072 32px,#7a5a22 38px,transparent 39px),linear-gradient(135deg,transparent 0 55%,rgba(122,90,34,.0) 56%)" },
  "UI-Frame-Metal-CornerTopRight": { css: "background:linear-gradient(225deg,#e2c072,#7a5a22);border:1px solid #2a1a08;border-radius:3px 12px 3px 3px;opacity:.9" },
  "UI-Frame-Metal-CornerBottomLeft": { css: "background:linear-gradient(45deg,#e2c072,#7a5a22);border:1px solid #2a1a08;border-radius:3px 3px 3px 12px;opacity:.9" },
  "UI-Frame-Metal-CornerBottomRight": { css: "background:linear-gradient(315deg,#e2c072,#7a5a22);border:1px solid #2a1a08;border-radius:3px 3px 12px 3px;opacity:.9" },
  "UI-Frame-SimpleMetal-CornerTopLeft": { css: "background:linear-gradient(135deg,#e2c072,#7a5a22);border:1px solid #2a1a08;border-radius:6px 3px 3px 3px;opacity:.95" },
  "UI-Frame-SimpleMetal-CornerTopRight": { css: "background:linear-gradient(225deg,#e2c072,#7a5a22);border:1px solid #2a1a08;border-radius:3px 6px 3px 3px;opacity:.95" },
  "UI-Frame-SimpleMetal-CornerBottomLeft": { css: "background:linear-gradient(45deg,#e2c072,#7a5a22);border:1px solid #2a1a08;border-radius:3px 3px 3px 6px;opacity:.95" },
  "UI-Frame-SimpleMetal-CornerBottomRight": { css: "background:linear-gradient(315deg,#e2c072,#7a5a22);border:1px solid #2a1a08;border-radius:3px 3px 6px 3px;opacity:.95" },
  "_UI-Frame-SimpleMetal-EdgeTop": { css: "background:linear-gradient(180deg,#dcb968,#8a6a2c 60%,#4f3913);box-shadow:inset 0 -1px 0 #000" },
  "_UI-Frame-SimpleMetal-EdgeBottom": { css: "background:linear-gradient(0deg,#dcb968,#8a6a2c 60%,#4f3913);box-shadow:inset 0 1px 0 #000" },
  "!UI-Frame-SimpleMetal-EdgeLeft": { css: "background:linear-gradient(90deg,#dcb968,#8a6a2c 60%,#4f3913);box-shadow:inset -1px 0 0 #000" },
  "!UI-Frame-SimpleMetal-EdgeRight": { css: "background:linear-gradient(270deg,#dcb968,#8a6a2c 60%,#4f3913);box-shadow:inset 1px 0 0 #000" },
  "_UI-Frame-Metal-EdgeTop": { css: "background:linear-gradient(180deg,#dcb968,#8a6a2c 60%,#4f3913);box-shadow:inset 0 -1px 0 #000" },
  "_UI-Frame-Metal-EdgeBottom": { css: "background:linear-gradient(0deg,#dcb968,#8a6a2c 60%,#4f3913);box-shadow:inset 0 1px 0 #000" },
  "!UI-Frame-Metal-EdgeLeft": { css: "background:linear-gradient(90deg,#dcb968,#8a6a2c 60%,#4f3913);box-shadow:inset -1px 0 0 #000" },
  "!UI-Frame-Metal-EdgeRight": { css: "background:linear-gradient(270deg,#dcb968,#8a6a2c 60%,#4f3913);box-shadow:inset 1px 0 0 #000" },
  "RedButton-Exit": { css: "background:linear-gradient(#cf3d2d,#7b170f);border:2px solid #dcb968;border-radius:4px;box-shadow:0 0 0 1px #000", inner: '<span style="position:absolute;inset:0;display:grid;place-items:center;color:#ffe9a8;font:700 16px Georgia">×</span>' },
  "RedButton-exit-pressed": { css: "background:linear-gradient(#7b170f,#4e0d08);border:2px solid #b8913f;border-radius:4px" },
  "RedButton-Highlight": { css: "background:rgba(255,200,120,.35);border-radius:4px" },
  "common-search-border-left": { css: "background:rgba(0,0,0,.45);border:1px solid #6b5a38;border-right:0;border-radius:9px 0 0 9px" },
  "common-search-border-right": { css: "background:rgba(0,0,0,.45);border:1px solid #6b5a38;border-left:0;border-radius:0 9px 9px 0" },
  "common-search-border-middle": { css: "background:rgba(0,0,0,.45);border-top:1px solid #6b5a38;border-bottom:1px solid #6b5a38" },
  "common-search-magnifyingglass": { css: "", inner: '<i style="position:absolute;left:1px;top:1px;width:8px;height:8px;border:2px solid #b3a58a;border-radius:50%"></i><i style="position:absolute;left:8px;top:9px;width:5px;height:2px;background:#b3a58a;transform:rotate(45deg)"></i>' },
  "minimal-scrollbar-track-top": { css: "background:rgba(0,0,0,.45);border-radius:4px 4px 0 0" },
  "!minimal-scrollbar-track-middle": { css: "background:rgba(0,0,0,.45)" },
  "minimal-scrollbar-track-bottom": { css: "background:rgba(0,0,0,.45);border-radius:0 0 4px 4px" },
  "minimal-scrollbar-small-thumb-top": { css: "background:#a8844a;border-radius:4px 4px 0 0" },
  "minimal-scrollbar-small-thumb-middle": { css: "background:linear-gradient(90deg,#b8935a,#7a5a24);border-radius:1px" },
  "minimal-scrollbar-small-thumb-bottom": { css: "background:#7a5a24;border-radius:0 0 4px 4px" },
  "ui-achievement-alert-background": { css: "background:linear-gradient(180deg,#3d2e1c,#1d150c);border:2px solid #b8913f;border-radius:6px;box-shadow:inset 0 0 0 1px #000,inset 0 0 14px rgba(255,200,100,.2)" },
  "ui-achievement-alert-glow-glow": { css: "box-shadow:0 0 16px 4px rgba(255,200,90,.5);border-radius:8px" },
  "ui-achievement-alert-glow-shine": { css: "background:linear-gradient(90deg,transparent,rgba(255,255,255,.6),transparent)" },
  "ui-achievement-iconframe": { css: "border:2px solid #dcb968;border-radius:4px;box-shadow:0 0 0 1px #000,0 0 8px rgba(255,200,90,.5)" },
  "bags-greenarrow": { css: "background:linear-gradient(#b4f07a,#3c9a1e);clip-path:polygon(50% 0,100% 55%,70% 55%,70% 100%,30% 100%,30% 55%,0 55%);filter:drop-shadow(0 0 1px #000)" },
};

const BUTTON_CSS = "background:linear-gradient(#8a2216,#4a0e08);border:1px solid #a98a3a;border-radius:3px;box-sizing:border-box;box-shadow:inset 0 0 0 1px rgba(255,210,100,.25)";
const TEMPLATE_FRAME = /^(BasicFrameTemplate|BasicFrameTemplateWithInset|ButtonFrameTemplate|DialogBoxFrame|UIPanelDialogTemplate|PortraitFrameTemplate|SimplePanelTemplate)$/;

// Sperrflächen (0.11.1): nur noch die großen Metallecken unten (die Fläche selbst hat keine Schnörkel mehr). Kein Text und kein Knopf darf darüber liegen.
// Maße in Punkt vom linken oberen Eck des Fensters, geschätzt (Annahme: Ecken etwa 64 mal 60); im Spiegel schraffiert, Überlappungen stehen als Warnung.
const KEEP_OUT = [
  { name: "Metallecke unten links", x: 0, y: 540, w: 64, h: 60 },
  { name: "Metallecke unten rechts", x: 896, y: 540, w: 64, h: 60 },
];

// Baut aus den aufgelösten Knoten die HTML-Elemente einer Bühne.
// opts.only: Frame-Namen, deren Teilbaum gezeigt wird (sonst alles Sichtbare); opts.title; opts.padding
function renderStage(dump, opts = {}) {
  if (process.env.SPIEGEL_DUMP) {
    // Zum Suchen von Fehlern: die rohen Knoten jeder Bühne als JSON ablegen
    fs.mkdirSync(process.env.SPIEGEL_DUMP, { recursive: true });
    fs.writeFileSync(path.join(process.env.SPIEGEL_DUMP, `${String(opts.title).replace(/[^\wäöüÄÖÜß-]+/g, "_")}.json`), JSON.stringify(dump.nodes));
  }
  const lay = new Layout(dump.nodes);
  const { nodes } = lay;
  const roots = (opts.only || []).map((name) => nodes.find((n) => n.name === name)).filter(Boolean);
  for (const name of opts.only || []) if (!nodes.some((n) => n.name === name)) lay.warn(`Bühne "${opts.title}": Frame ${name} nicht gefunden`);
  const inFocus = (n) => {
    if (roots.length === 0) return true;
    for (let cur = n, guard = 0; cur && guard < 60; cur = lay.parentOf(cur), guard++) if (roots.includes(cur)) return true;
    return false;
  };

  const items = [];
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  const extend = (r) => {
    minX = Math.min(minX, r.x);
    minY = Math.min(minY, r.y);
    maxX = Math.max(maxX, r.x + r.w);
    maxY = Math.max(maxY, r.y + r.h);
  };

  const drawable = [];
  for (const n of nodes) {
    if (n === lay.root || !n.visible || !inFocus(n)) continue;
    if (n.region && n.layer === "HIGHLIGHT") continue; // nur beim Darüberfahren
    if (n.kind === "GameTooltip") continue;
    drawable.push(n);
  }

  for (const n of drawable) {
    const r = lay.rect(n);
    if (!r) continue;
    const es = lay.scale(n);
    const parent = lay.parentOf(n);
    const frameTpl = n.template && !n.region ? n.template : null;
    const isMinimap = n.name === "Minimap";
    const draws = !!(n.color || n.texture != null || n.atlas || n.gradient || n.text || n.bd || n.bdColor || frameTpl || n.barColor || n.kind === "StatusBar" || n.kind === "PlayerModel" || isMinimap);
    if (!draws) continue;
    if ((r.w <= 0 || r.h <= 0) && !(n.region && n.kind === "FontString" && n.text)) {
      lay.warn(`Größe 0, nichts zu zeichnen: ${lay.label(n)}`);
      continue;
    }
    if (r.x + r.w < -20 || r.x > SCREEN.w + 20 || r.y + r.h < -20 || r.y > SCREEN.h + 20) lay.warn(`weit außerhalb des Bildschirms: ${lay.label(n)} bei ${Math.round(r.x)},${Math.round(r.y)}`);
    const alpha = lay.alpha(n);
    const sortKey = [lay.strata(n.region ? parent : n), lay.level(n.region ? parent : n), (n.region ? parent : n).seq, n.region ? 1 + (LAYER[n.layer] ?? 2) : 0, n.region ? n.sub || 0 : 0, n.seq];
    items.push({ n, r, es, alpha, sortKey, parent });
    if (n.kind === "EditBox" && n.text && !n.template) {
      // Gutachten: Im Spiel liegt der Text eines Eingabefelds über dessen eigenen Texturen (Hintergrund, Rand). Als eigener Eintrag mit späterem
      // Sortierschlüssel ausgeben, sonst deckt die Fläche (ein eigener Eintrag mit höherem z-index) den Text ab und er wirkt dunkel.
      items.push({ n, r, es, alpha, sortKey: [sortKey[0], sortKey[1], sortKey[2], 1 + LAYER.OVERLAY, 1000, n.seq], parent, textOnly: true });
    }
    extend(r);
    if (n.kind === "FontString" && n.text) {
      // Text ragt bei zu großer Schätzung über das Rechteck: für den Ausschnitt egal
    }
  }
  items.sort((a, b) => {
    for (let i = 0; i < a.sortKey.length; i++) if (a.sortKey[i] !== b.sortKey[i]) return a.sortKey[i] - b.sortKey[i];
    return 0;
  });

  // Sperrflächen: einzeichnen und Überlappungen melden (nur Aussehen "Dunkel", nur wenn das Hauptfenster gezeigt wird)
  const keepZones = [];
  const hubNode = LOOK === "book" ? nodes.find((n) => n.name === "GoalHubHubFrame" && n.visible) : null;
  if (hubNode && roots.includes(hubNode) && opts.keepCheck !== false) {
    const fr = lay.rect(hubNode);
    for (const z of KEEP_OUT) keepZones.push({ ...z, r: { x: fr.x + z.x, y: fr.y + fr.h - (z.y + z.h), w: z.w, h: z.h } });
    const overlap = (a, b) => Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x) > 3 && Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y) > 3;
    const seen = new Set();
    const hubStrata = lay.strata(hubNode);
    for (const { n, r, alpha, parent } of items) {
      if (alpha < 0.05) continue;
      if (lay.strata(n.region ? parent : n) > hubStrata) continue; // Menüs, Rückfragen und andere Fenster darüber liegen auf eigenem Grund
      const isText = n.kind === "FontString" && n.text && n.text !== "";
      const isButton = n.kind === "Button" && n.name == null && n.text;
      if (!isText && !isButton) continue;
      let box = r;
      if (isText) {
        const m = lay.textMetrics(n, r.w);
        const w = Math.min(r.w, m.width);
        const j = String(n.justifyH || "LEFT").toUpperCase();
        box = { x: j === "RIGHT" ? r.x + r.w - w : j === "CENTER" ? r.x + (r.w - w) / 2 : r.x, y: r.y + r.h - Math.min(r.h, m.height), w, h: Math.min(r.h, m.height) };
      }
      for (const z of keepZones) {
        if (overlap(box, z.r)) {
          const key = `${z.name}|${n.text}`;
          if (seen.has(key)) continue;
          seen.add(key);
          lay.warn(`Sperrfläche „${z.name}“ überlappt: ${lay.label(n)} „${String(n.text).slice(0, 40)}“ bei ${Math.round(box.x - fr.x)},${Math.round(fr.y + fr.h - box.y - box.h)}`);
        }
      }
    }
  }

  // Tooltip(s)
  const tips = [];
  for (const n of nodes) {
    if (!n.tip || !n.visible) continue;
    if (roots.length && !inFocus(n) && !opts.withTooltip) continue;
    const owner = n.tip.owner != null ? lay.byId.get(n.tip.owner) : null;
    const or = owner && lay.rect(owner);
    const lines = n.tip.lines.map((text, i) => ({ text, rich: n.tip.rich?.[i + 1] || {} }));
    const size = 12;
    let width = 0;
    let height = 16;
    for (const line of lines) {
      const w = [...stripCodes(line.text)].length * CHAR_WIDTH * size;
      const wrap = line.rich.wrap ? Math.max(1, Math.ceil(w / 300)) : 1;
      width = Math.max(width, Math.min(w, line.rich.wrap ? 300 : w));
      height += wrap * size * LINE_HEIGHT + 2;
    }
    width += 20;
    let x = 1200;
    let y = 100;
    const mode = n.tip.anchor || "ANCHOR_RIGHT";
    if (or) {
      if (mode === "ANCHOR_RIGHT") [x, y] = [or.x + or.w, or.y + or.h];
      else if (mode === "ANCHOR_LEFT") [x, y] = [or.x - width, or.y + or.h];
      else if (mode === "ANCHOR_TOP") [x, y] = [or.x + or.w / 2 - width / 2, or.y + or.h];
      else if (mode === "ANCHOR_BOTTOM") [x, y] = [or.x + or.w / 2 - width / 2, or.y - height];
      else if (mode === "ANCHOR_TOPLEFT") [x, y] = [or.x, or.y + or.h];
      else if (mode === "ANCHOR_BOTTOMRIGHT") [x, y] = [or.x + or.w, or.y - height];
      else if (mode === "ANCHOR_CURSOR") [x, y] = [or.x + or.w / 2, or.y + or.h / 2];
      else [x, y] = [or.x + or.w, or.y + or.h];
    }
    tips.push({ x, y, w: width, h: height, lines });
    extend({ x, y, w: width, h: height });
  }

  if (!isFinite(minX)) {
    lay.warn(`Bühne "${opts.title}": nichts zu zeichnen`);
    return { html: "", w: 200, h: 60, cropX: 0, cropTop: 0, warnings: lay.warnings, count: 0 };
  }
  const pad = opts.padding ?? 14;
  const crop = { x: Math.floor(minX - pad), y: Math.floor(minY - pad), w: Math.ceil(maxX - minX + 2 * pad), h: Math.ceil(maxY - minY + 2 * pad) };
  const top = SCREEN.h - (crop.y + crop.h); // HTML-Oberkante des Ausschnitts, vom Bildschirm-Oberrand
  const px = (v) => `${num(v)}px`;
  const place = (r) => `left:${px(r.x - crop.x)};top:${px(SCREEN.h - (r.y + r.h) - top)};width:${px(r.w)};height:${px(r.h)}`;

  const out = [];
  let z = 1;
  for (const { n, r, es, alpha, parent, textOnly } of items) {
    if (textOnly) {
      const tc = n.textColor || n.font?.color;
      const label = `<span class="lab" style="${tc ? `color:${rgba(tc)};` : ""}justify-content:flex-start;padding-left:6px;font:${px((n.font?.size || 12) * es)} ${fontFamily(n.font?.path || "ARIALN")};text-shadow:none;">${wowHtml(n.text)}</span>`;
      let style = `${place(r)};z-index:${z++}`;
      if (alpha < 0.999) style += `;opacity:${num(alpha)}`;
      out.push(`<div class="n f k-EditBox" style="${style};pointer-events:none" data-a="${esc((n.name || "") + " | Text")}">${label}</div>`);
      continue;
    }
    const info = esc([n.name || "", n.kind + (n.template ? ":" + n.template : ""), n.origin || "", `${Math.round(r.x)},${Math.round(r.y)} ${Math.round(r.w)}x${Math.round(r.h)}`, n.text ? n.text.slice(0, 60) : ""].join(" | "));
    let style = `${place(r)};z-index:${z++}`;
    if (alpha < 0.999) style += `;opacity:${num(alpha)}`;
    const clip = lay.clipOf(n);
    if (clip) {
      const c = intersect(clip, r);
      if (c.w < r.w - 0.5 || c.h < r.h - 0.5 || c.x > r.x + 0.5 || c.y > r.y + 0.5) {
        const left = Math.max(0, c.x - r.x);
        const bottom = Math.max(0, c.y - r.y);
        const right = Math.max(0, r.x + r.w - (c.x + c.w));
        const topC = Math.max(0, r.y + r.h - (c.y + c.h));
        style += `;clip-path:inset(${px(topC)} ${px(right)} ${px(bottom)} ${px(left)})`;
      }
    }
    let cls = n.region ? (n.kind === "Texture" ? "n t" : "n s") : "n f";
    let inner = "";
    let css = "";

    if (n.name === "Minimap") {
      out.push(`<div class="n scenery" style="${place(r)};z-index:0;border-radius:50%;background:radial-gradient(#4f7340,#2c3d24);border:3px solid #6b5a33;opacity:.9" data-a="Minimap (nur Kulisse)"></div>`);
    }

    if (n.kind === "Texture") {
      let realTex = null;
      let desatDone = false;
      if (n.gradient) {
        const { from: c1, to: c2 } = n.gradient;
        const dir = String(n.gradient.orientation).toUpperCase() === "HORIZONTAL" ? "to right" : "to top";
        css = `background:linear-gradient(${dir},${rgba(c1)},${rgba(c2)})`;
      } else if (n.color) {
        css = `background:${rgba(n.color)}`;
      } else if (n.texture != null && GFX.active && !(typeof n.texture === "string" && /WHITE8X8/i.test(n.texture)) && (realTex = GFX.textureCss(n.texture, n.texCoord, n.vertex, r, n.desat))) {
        css = realTex.css;
        desatDone = true;
      } else if (n.texture != null) {
        const st = typeof n.texture === "number" ? { css: "background:repeating-linear-gradient(45deg,#555 0 4px,#444 4px 8px);opacity:.8", label: "#" + n.texture } : textureStand(n.texture, n.vertex, lay);
        css = st.css;
        if (st.text) inner = esc(st.text);
        if (st.label) inner = `<i class="lbl">${esc(st.label)}</i>`;
      } else if (n.atlas && GFX.active && (realTex = GFX.atlasHtml(n.atlas, n.texCoord, n.vertex, r, es, n.desat))) {
        css = realTex.css;
        inner = realTex.inner;
        desatDone = true;
      } else if (n.atlas) {
        const stand = ATLAS_CSS[n.atlas];
        if (stand) {
          css = stand.css;
          if (stand.inner) inner = stand.inner;
        } else {
          css = "background:repeating-linear-gradient(45deg,#556 0 4px,#445 4px 8px);opacity:.8";
          inner = `<i class="lbl">${esc(n.atlas)}</i>`;
          lay.warn(`Atlas nicht nachgebaut (Ersatzfläche): ${n.atlas}`);
        }
      }
      if (n.desat && !desatDone) css += ";filter:grayscale(1)";
      if (String(n.blend).toUpperCase() === "ADD") css += ";mix-blend-mode:screen";
    } else if (n.kind === "FontString") {
      const fs = (n.font?.size || 12) * es;
      const drawn = fs * (GFX.active ? GFX.sizeFactor(n.font?.path || "FRIZQT__", n.font?.size || 12) : 1); // so groß, wie das Spiel sie rundet
      const lineHeight = GFX.active ? drawn : fs * LINE_HEIGHT; // im Spiel ist die Zeile so hoch wie die Schrift
      const color = n.textColor || n.font?.color || [1, 1, 1, 1];
      const justify = (n.justifyH || "CENTER").toLowerCase();
      const v = n.justifyV || "MIDDLE";
      const metrics = lay.textMetrics(n, r.w);
      // Schätzt die Schätzung einen Einzeiler, wird nicht umbrochen (die Ersatzschrift darf nicht allein deshalb umbrechen)
      const wrap = n.wordWrap !== false && metrics.lines > 1;
      css = `font:${n.font?.flags && /BOLD/i.test(n.font.flags) ? "700 " : ""}${px(drawn)}/${px(lineHeight)} ${fontFamily(n.font?.path)}${fontExtra(n.font?.path)};color:${rgba(color)};text-align:${justify};display:flex;flex-direction:column;justify-content:${v === "TOP" ? "flex-start" : v === "BOTTOM" ? "flex-end" : "center"};white-space:${wrap ? "normal" : "nowrap"}`;
      if (n.font?.shadow) {
        const so = n.font.shadowOffset || [1, -1];
        if ((n.font.shadow[3] ?? 1) > 0) css += `;text-shadow:${so[0]}px ${-so[1]}px 0 ${rgba(n.font.shadow)}`;
      } else if (/FRIZ/i.test(n.font?.path || "") || n.font?.name) css += ";text-shadow:1px 1px 0 #000";
      let spanStyle = "";
      if (n.maxLines === 1) spanStyle = ' style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap"';
      else if (n.maxLines > 1) spanStyle = ` style="display:-webkit-box;-webkit-line-clamp:${n.maxLines};-webkit-box-orient:vertical;overflow:hidden"`;
      // Morpheus sitzt im Browser tiefer als im Spiel (andere Grundlinie): angleichen
      const lift = GFX.active && /MORPHEUS/i.test(n.font?.path || "") ? "position:relative;top:-0.17em" : "";
      if (lift) spanStyle = spanStyle ? spanStyle.replace('style="', `style="${lift};`) : ` style="${lift}"`;
      inner = `<span${spanStyle}>${wowHtml(n.text || "")}</span>`;
      if (n.w == null && n.points && n.points.length === 1 && !n.maxLines) css += ";overflow:visible"; // Breite war nur geschätzt: nichts abschneiden
    } else {
      // Frames: Vorlage, Hintergrund, Rand, Balken, Beschriftung
      const parts = [];
      const tpl = n.template || "";
      if (TEMPLATE_FRAME.test(tpl)) {
        parts.push("background:linear-gradient(#2d241a,#18120c);border:2px solid #8f7c4a;border-radius:4px;box-sizing:border-box;box-shadow:0 4px 18px rgba(0,0,0,.6),inset 0 0 0 1px #000");
        inner += `<i class="inset" style="left:8px;right:8px;top:${Math.min(28, r.h / 3)}px;bottom:8px"></i><i class="x" style="right:4px;top:4px"></i>`;
      } else if (/^UIPanelButtonTemplate/.test(tpl) || /Button.*Template/.test(tpl) && n.kind === "Button" && !/Check/.test(tpl)) {
        parts.push(BUTTON_CSS);
        if (n.enabled === false) parts.push("filter:grayscale(1) brightness(.7)");
        const label = n.text ? wowHtml(n.text) : "";
        inner += `<span class="lab" style="color:${n.enabled === false ? "#8a8a8a" : "#ffd100"};font-size:${px(12 * es)}">${label}</span>`;
        if (n.locked || n.selected) parts.push("box-shadow:inset 0 0 0 2px #ffd100");
      } else if (/^InputBoxTemplate/.test(tpl)) {
        parts.push("background:rgba(0,0,0,.55);border:1px solid #5b5340;border-radius:3px;box-sizing:border-box");
        inner += `<span class="lab" style="left:6px;justify-content:flex-start;font:14px ${fontFamily(n.font?.path || "ARIALN")};color:#fff;text-align:left">${wowHtml(n.text || "")}</span>`;
      } else if (/^UICheckButtonTemplate/.test(tpl)) {
        parts.push("background:#1b140d;border:2px solid #8a7a52;border-radius:3px;box-sizing:border-box");
        if (n.checked) inner += `<span class="lab" style="color:#ffd100;font:700 ${px(Math.min(22, r.h))} Georgia,serif">✓</span>`;
      } else if (tpl && !/BackdropTemplate/.test(tpl)) {
        lay.warn(`Vorlage nicht nachgebaut: ${tpl}`);
      }
      if (n.bd || n.bdColor || n.bdBorder) {
        const bgFile = n.bd?.bgFile ? String(n.bd.bgFile) : "";
        const bg = n.bdColor ? rgba(n.bdColor) : /WHITE8X8/i.test(bgFile) ? "#fff" : bgFile ? "rgba(16,14,20,.92)" : "transparent";
        const edge = n.bd?.edgeSize ? Math.max(1, n.bd.edgeSize) : 1;
        const border = n.bdBorder ? rgba(n.bdBorder) : n.bd?.edgeFile ? "#7d6a3c" : "transparent";
        parts.push(`background:${bg};border:${px(edge)} solid ${border};box-sizing:border-box`);
      }
      if (n.kind === "PlayerModel") {
        // Das 3D-Modell: im Spiegel eine Kulisse mit Umriss (Spielgrafik angenähert)
        parts.push("background:radial-gradient(ellipse at 50% 30%,rgba(70,50,30,.55),rgba(27,18,11,.9) 70%),linear-gradient(#261a10,#1b120b);box-shadow:inset 0 0 0 1px rgba(0,0,0,.5)");
        inner += '<i style="position:absolute;left:50%;top:14%;width:15%;height:11%;margin-left:-7.5%;border-radius:50%;background:#5b6f8a"></i><i style="position:absolute;left:50%;top:27%;width:34%;height:46%;margin-left:-17%;border-radius:40% 40% 8% 8%;background:linear-gradient(#6d83a3,#3d5272)"></i><i class="lbl" style="left:4px;bottom:2px">3D-Modell</i>';
      }
      if (n.kind === "StatusBar") {
        const frac = n.max > n.min ? Math.max(0, Math.min(1, ((n.value ?? n.min) - n.min) / (n.max - n.min))) : 0;
        parts.push("background:rgba(0,0,0,.5);border:1px solid #000;box-sizing:border-box");
        inner += `<i class="fill" style="width:${num(frac * 100)}%;background:${rgba(n.barColor || [0.1, 0.8, 0.2, 1])}"></i>`;
      }
      if (n.kind === "Button" && n.text && !tpl) {
        const tc = n.textColor || n.font?.color;
        inner += `<span class="lab" style="${tc ? `color:${rgba(tc)};` : ""}">${wowHtml(n.text)}</span>`;
      }
      css = parts.join(";");
      cls += ` k-${n.kind}`;
    }
    out.push(`<div class="${cls}" style="${style};${css}" data-a="${info}">${inner}</div>`);
  }

  for (const z of keepZones) {
    out.push(`<div class="n keepout" style="${place(z.r)};z-index:99998;background:repeating-linear-gradient(45deg,rgba(255,255,255,.0) 0 5px,rgba(255,60,60,.16) 5px 7px);border:1px dashed rgba(255,80,80,.45);pointer-events:none" data-a="Sperrfläche: ${esc(z.name)}"></div>`);
  }
  for (const t of tips) {
    const html = t.lines.map((line, i) => {
      const c = line.rich.r != null ? `color:${rgba([line.rich.r, line.rich.g, line.rich.b, 1])}` : i === 0 ? "color:#fff" : "color:#ffd100";
      return `<div style="${c}">${wowHtml(line.text)}</div>`;
    }).join("");
    out.push(`<div class="n tip" style="left:${px(t.x - crop.x)};top:${px(SCREEN.h - (t.y + t.h) - top)};width:${px(t.w)};z-index:${z++}" data-a="GameTooltip">${html}</div>`);
  }
  const focusRect = roots.length ? lay.rect(roots[0]) : null;
  // Linke obere Ecke des ersten gezeigten Fensters, in UI-Punkten ab der linken oberen Ecke des Ausschnitts (für den Vergleich)
  const focus = focusRect ? { x: focusRect.x - crop.x, y: SCREEN.h - (focusRect.y + focusRect.h) - top, w: focusRect.w, h: focusRect.h } : null;
  return { focus, html: out.join("\n"), w: crop.w, h: crop.h, cropX: crop.x, cropTop: top, warnings: lay.warnings, count: out.length };
}

// ---------------------------------------------------------------------------
// Szenen
// ---------------------------------------------------------------------------

const BAR = "ns.GoalBar";
const WZ = "ns.GoalWizard";

// Jede Szene liefert Bühnen: { title, note?, ...renderStage-Ergebnis }
const SCENES = [
  {
    id: "leiste",
    title: "Leiste „Meine Ziele“",
    intro: "Die Leiste am rechten Rand mit Beispielzielen: Gestern offen, Heute, Langfristig. Daneben dieselbe Leiste schmal (eingeklappt) und leer.",
    build(env) {
      env.boot();
      sampleWorld(env);
      sampleGoals(env);
      const stages = [];
      const only = ["GoalHubGoalBar"];
      stages.push({ title: "Mit Zielen (Beispieldaten)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Leiste" }) });
      // schmal: eingeklappt
      env.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
      stages.push({ title: "Eingeklappt (schmal), mit Zielen", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Leiste schmal" }) });
      env.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
      // leer
      env.exec("ns.db.goals = {} ns.Goals.invalidate() ns.GoalBar.refresh()");
      stages.push({ title: "Leer: der nächste Schritt wird genannt", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Leiste leer" }) });
      env.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
      stages.push({ title: "Leer und schmal", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Leiste leer schmal" }) });
      return stages;
    },
  },
  {
    id: "leiste-leveln",
    title: "Leiste „Meine Ziele“ beim Leveln (EXP-Buffs)",
    intro: "Der Abschnitt „EXP-Buffs“ ganz oben in der Leiste für einen Charakter unter Stufe 60: mit aktiven Buffs, mit allem fehlend (und Zelt-Hinweis), kurz vor dem Ablaufen, eingeklappt, schmal, dazu die kleine Meldung beim Ablaufen.",
    build(env) {
      env.boot();
      sampleWorld(env);
      sampleGoals(env);
      const only = ["GoalHubGoalBar"];
      const stages = [];
      const refresh = () => {
        env.exec("ns.XpBuffs.check()");
        env.advance(2);
        env.exec(`${BAR}.refresh()`);
      };
      const shot = (title, extra = {}) => stages.push({ title, ...renderStage(env.ev("Mock.dumpUI()"), { only, title, ...extra }) });
      // Die Leiste ist mit Beispielzielen und dem neuen Abschnitt hoch: oben am Rand, damit sie ganz auf den Bildschirm passt (im Spiel klemmt sie sich selbst an)
      env.exec(`ns.db.settings.goals.barPoint = { point = "TOPRIGHT", rel = "TOPRIGHT", x = -12, y = -30 } ${BAR}.place()`);
      env.exec("Mock.world.player.level = 20 Mock.defineItem(211527, { name = \"Schlafsack\", quality = 1 })");
      // 1. Essen aktiv, Schlafsack mit 2 Stapeln, Erholung 40 %
      env.exec("Mock.setAura(1243969, 720, 1) Mock.setAura(429959, 3000, 2) Mock.world.player.rested = 400");
      refresh();
      shot("Mit Buffs: Essen 12 min, Schlafsack +2 %, Erholung 40 %");
      // 2. alles fehlt, Lederverarbeitung 25: Zelt-Hinweis
      env.exec("Mock.clearAura(1243969) Mock.clearAura(429959) Mock.world.player.rested = nil local rec = ns.db.chars[ns.charKey()] rec.professions[#rec.professions + 1] = { name = \"Lederverarbeitung\", rank = 25, max = 75 }");
      refresh();
      shot("Alles fehlt (Lederverarbeitung 25: Zelt-Hinweis)");
      // 3. Schlafsack in den Taschen, Essen läuft gleich ab
      env.exec("Mock.put(0, 12, 211527, 1) Mock.setAura(1243969, 90, 1) Mock.world.player.rested = 850");
      refresh();
      shot("Schlafsack in der Tasche, Essen läuft gleich ab, Erholung 85 %");
      // 4. eingeklappt
      env.exec("ns.db.settings.goals.xpCollapsed = true " + BAR + ".refresh()");
      shot("Abschnitt eingeklappt (Zähler in der Überschrift)");
      env.exec("ns.db.settings.goals.xpCollapsed = false " + BAR + ".refresh()");
      // 5. schmal
      env.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
      shot("Schmale Leiste: kleine Zeile „EXP 2/3“");
      env.exec(`${BAR}.ui.collapse._scripts.OnClick(${BAR}.ui.collapse)`);
      // 6. kleine Meldung
      env.exec(`ns.Toast.note(${JSON.stringify(LANG === "en" ? "XP buff food has run out." : "EXP-Buff Essen ist abgelaufen.")})`);
      stages.push({ title: "Kleine Meldung beim Ablaufen (4 Sekunden)", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubNote"], title: "Meldung", padding: 30 }) });
      return stages;
    },
  },
  {
    id: "restzeit",
    title: "Restzeit der Ziele („Wie lange noch?“)",
    intro: "Die Leiste „Meine Ziele“ und das Fenster mit der Restzeit: bei Gold und Gegenständen aus den eigenen Farm-Sitzungen, sonst aus dem eigenen Verlauf des Ziels. Unten die Einstellungen „Restzeit anzeigen“ und „Ein Abend dauert“.",
    build(env) {
      env.boot();
      sampleWorld(env);
      sampleGoals(env);
      env.exec("Mock.defineItem(9001, { name = \"Seidenstoff\", quality = 1 }) Mock.enableAuctionator({ [9001] = 25000 })");
      // Vier Farm-Sitzungen mit je einer Stunde (85 Gold pro Stunde), zwei Gegnertypen; der Seidenstoff fällt 5 mal je Stunde
      const sessions = Array.from({ length: 4 }, (_, i) => ({
        id: `r${i}`, started: 1700000000 - i * 86400, state: "ended", acc: 3600, coins: 850000, vendor: 0, spent: 0, unread: 0, day: "2026-11-19",
        loot: { 9001: { id: 9001, count: 5, sold: 0, unit: 0, src: "none" } },
        types: { Wildtier: { n: 10, coins: 600000, rest: 0, items: {}, names: {} }, Untote: { n: 10, coins: 250000, rest: 0, items: {}, names: {} } },
      }));
      env.exec(`local rec = ns.db.chars[ns.charKey()] rec.farm = { sessions = ${luaLit(sessions)} } ns.Farm.changed()`);
      env.exec(`ns.db.chars[ns.charKey()].bags = { { id = 9001, count = 2 } }`);
      make(env, { id: "items", span: "long", param: 9001, target: 12 });
      // Der Ruf-Verlauf: 20 Minuten Spielzeit, 600 Punkte
      env.exec(`ns.db.online = { [ns.charKey()] = 7200 } ns.Eta.state.last = GetTime()`);
      env.exec(`for _, g in ipairs(ns.db.goals) do if g.id == "reputation" then g.eta = { { 6000, 0 }, { 7200, 600 } } end if g.id == "counter" and g.text == "Mondblumen sammeln" then g.eta = { { 5000, 0 }, { 7200, 2 } } end end`);
      env.exec(`ns.db.settings.goals.barPoint = { point = "TOPRIGHT", rel = "TOPRIGHT", x = -12, y = -30 } ${BAR}.place()`); // die Leiste ist mit der Restzeit hoch: oben am Rand
      env.exec("ns.Goals.invalidate() ns.GoalBar.refresh()");
      env.advance(1);
      env.exec("ns.GoalBar.refresh()");
      const stages = [];
      stages.push({ title: "Leiste mit der Restzeit über der grauen Zeile", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubGoalBar"], title: "Leiste mit Restzeit" }) });
      // Das Fenster: Reiter Stand, das Gold-Ziel aufgeklappt (mit der Grundlage als Hinweis)
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings() ns.Hub.show() ns.Hub.setTab('stock')");
      env.advance(1);
      env.exec(`(function() for i, e in ipairs(ns.Hub.entries()) do if e.kind == "goal" and e.entry.goal.id == "items" then ns.Hub.scrollTo(i - 1) return end end end)()`);
      env.exec(`(function() for _, r in ipairs(ns.Hub.ui.rows) do if r:IsShown() and r.entry and r.entry.kind == "goal" and r.entry.entry.goal.id == "items" then r._scripts.OnClick(r, "LeftButton") return end end end)()`);
      stages.push({ title: "Fenster: Reiter Stand, das Gegenstands-Ziel aufgeklappt (Restzeit, Grundlage, Kaufpreis)", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubHubFrame"], title: "Fenster mit Restzeit" }) });
      env.exec("ns.Hub.openGoalMenu()");
      stages.push({ title: "Einstellungen „Meine Ziele“: Restzeit anzeigen, Ein Abend dauert", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubHubFrame"], title: "Einstellungen", keepCheck: false }) });
      return stages;
    },
  },
  {
    id: "ablauf",
    title: "Eingabe-Ablauf „Neues Ziel“",
    intro: "Der Ablauf in drei Schritten: 1 Was willst du erreichen? 2 Einzelheiten (hier: Ruf, heute) 3 Für wann? mit Kontrollsatz.",
    build(env) {
      env.boot();
      sampleWorld(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings()");
      const only = ["GoalHubGoalWizard"];
      const click = (expr) => env.exec(`local b = ${WZ}.ui.${expr} b._scripts.OnClick(b)`);
      const stages = [];
      env.exec(`${WZ}.open()`);
      stages.push({ title: "Schritt 1", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Ablauf 1" }) });
      click("tileList[2]"); // Ruf: heute vorbelegt
      stages.push({ title: "Schritt 2 (Ruf, heute)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Ablauf 2" }) });
      click("next");
      stages.push({ title: "Schritt 3", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Ablauf 3" }) });
      return stages;
    },
  },
  {
    id: "ausruestung",
    title: "Ausrüstungsplaner",
    intro: "Das Fenster zum Planen eines Ausrüstungssets: die Figur mit den Plätzen (grün angelegt, gelb liegt bereit, rot fehlt), in der Mitte der gewählte Platz mit der Auswahl aus dem Bestand, unten das Teilen. Dazu die Kachel im Assistenten und der Knopf „Set bearbeiten“ am Ziel.",
    build(env) {
      env.boot();
      sampleWorld(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings() ns.db.goals = {} ns.Goals.invalidate()");
      const items = [
        [8001, "Helm der Wildnis", "INVTYPE_HEAD", 4, 3], [8002, "Halskette der Ruhe", "INVTYPE_NECK", 4, 0], [8003, "Schulterstücke des Jägers", "INVTYPE_SHOULDER", 4, 3],
        [8004, "Umhang des Spähers", "INVTYPE_CLOAK", 4, 1], [8005, "Brustpanzer der Ausdauer", "INVTYPE_CHEST", 4, 3], [8009, "Handschuhe der Jagd", "INVTYPE_HAND", 4, 3],
        [8011, "Beinschienen der Bergwacht", "INVTYPE_LEGS", 4, 3], [8013, "Ring der Findigkeit", "INVTYPE_FINGER", 4, 0], [8014, "Siegelring des Waldes", "INVTYPE_FINGER", 4, 0],
        [8015, "Talisman der Wildnis", "INVTYPE_TRINKET", 4, 0], [8017, "Zweihandaxt der Tiefe", "INVTYPE_2HWEAPON", 2, 1], [8021, "Wolfsjäger-Bogen", "INVTYPE_RANGED", 2, 2],
        [8031, "Helm der Tiefe", "INVTYPE_HEAD", 4, 3],
      ];
      env.exec(items.map(([id, name, loc, cls, sub]) => `Mock.defineItem(${id}, { name = ${JSON.stringify(name)}, quality = 3, equipLoc = ${JSON.stringify(loc)}, classID = ${cls}, subclassID = ${sub} })`).join(" "));
      env.exec(`local rec = ns.db.chars[ns.charKey()] rec.class = "HUNTER"
        rec.equipped = { [1] = { id = 8001 }, [2] = { id = 8002 }, [13] = { id = 8015 } }
        rec.bags = { { id = 8003, count = 1, bag = 0, slot = 1 }, { id = 8031, count = 1, bag = 0, slot = 2 } } rec.bank = { { id = 8009, count = 1, bag = 6, slot = 1 } } rec.mail = {}
        ns.Goals.invalidate()`);
      const only = ["GoalHubGearPlanner"];
      const stages = [];
      const shot = (title) => stages.push({ title, ...renderStage(env.ev("Mock.dumpUI()"), { only, title }) });
      env.exec("ns.GearPlanner.open()");
      shot("Neues Set, noch leer (die Erklärung steht oben, der nächste Schritt in der Mitte)");
      env.exec(`local P = ns.GearPlanner P.adoptEquipped() P.assign(3, 8003) P.assign(5, 8005) P.assign(9, "8004") P.assign(10, 8009) P.assign(7, 8011) P.assign(12, 8014) P.assign(16, 8017) P.assign(18, 8021) P.state.name = "Raid-Set Phase 1" P.state.selected = 1 P.render()`);
      shot("Gefülltes Set: Kopf gewählt, die Liste zeigt den Helm der Tiefe aus den Taschen (grün angelegt, gelb liegt bereit, rot fehlt)");
      env.exec(`local P = ns.GearPlanner P.assign(9, "8004") P.state.selected = 5 P.ui.share:SetText(P.exportText()) P.render()`);
      shot("Platz Brust gewählt (fehlt noch), die Meldung zum letzten Versuch, das Teilen-Feld mit dem Text");
      env.exec("ns.GearPlanner.save() ns.GoalWizard.open()");
      stages.push({ title: "Der Assistent mit der neuen Kachel „Ausrüstungsset“", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubGoalWizard"], title: "Assistent" }) });
      return stages;
    },
  },
  {
    id: "bibliothek",
    title: "Seite „Fertige Ziele“",
    intro: "Links die Gruppen, in der Mitte die Liste mit Suchfeld, rechts die Vorschau mit den Schritten und dem Knopf „Zu meinen Zielen hinzufügen“. Das Fenster ist hier 820 Pixel breit.",
    build(env) {
      env.boot();
      sampleWorld(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings() ns.db.goals = {} ns.Goals.invalidate()");
      const only = ["GoalHubGoalWizard"];
      const LIB = `${WZ}.ui.lib`;
      const click = (expr) => env.exec(`local b = ${LIB}.${expr} b._scripts.OnClick(b)`);
      const search = (text) => env.exec(`local e = ${LIB}.search e:SetText(${JSON.stringify(text)}) e._scripts.OnTextChanged(e, true)`);
      // Wählt einen Eintrag: Gruppe "Alle", blättern bis die Zeile da ist, anklicken (wie lwPick im Probelauf)
      const pick = (key) => {
        click("cats[1]");
        const rowOf = () => env.ev(`(function() for i, r in ipairs(${LIB}.rows) do if r:IsShown() and r.entry and r.entry.key == ${JSON.stringify(key)} then return i end end return 0 end)()`);
        for (let guard = 0; guard < 20 && rowOf() === 0; guard++) click("next");
        const row = rowOf();
        if (row === 0) warn(`Szene bibliothek: Eintrag ${key} nicht in der Liste gefunden`);
        else click(`rows[${row}]`);
      };
      const stages = [];
      const stage = (title) => stages.push({ title, ...renderStage(env.ev("Mock.dumpUI()"), { only, title: `Fertige Ziele ${stages.length + 1}` }) });
      env.exec(`${WZ}.openLibrary()`);
      stage("Gruppe „Alle“, nichts gewählt");
      pick("key_strat");
      stage("Anleitung gewählt: Vorschau der Schritte (Dungeon-Schlüssel)");
      pick("mount60");
      stage("Anleitung mit mehreren Schritten (Reittier, von Hand abzuhaken)");
      search("schlüssel");
      stage("Suche „schlüssel“ mit Treffern");
      search("xyzzy");
      stage("Suche ohne Treffer (leerer Zustand)");
      search("");
      env.exec("ns.db.chars[ns.charKey()].professions = {} ns.Goals.invalidate()");
      click("cats[4]"); // Berufe
      stage("Gruppe „Berufe“ ohne Beruf (leerer Zustand)");
      env.exec("ns.db.chars[ns.charKey()].professions = { { name = \"Alchemie\", rank = 225, max = 300 } } ns.db.chars[ns.charKey()].money = 5000000 ns.Goals.invalidate()");
      pick("gold1000");
      click("preview.add");
      stage("Ziel schon angelegt, vorher noch offen (Zeile „Schon bei deinen Zielen“, Knopf aus)");
      // 0.15.0: der große Katalog (rund 100 Ziele): zwölf Zeilen je Seite, die Zähler der Gruppen, der Filter „Nur Passendes“
      click("cats[1]");
      stage("0.15.0: Gruppe „Alle“ mit dem großen Katalog (zwölf Zeilen je Seite, Zähler links, Knopf „Nur Passendes“ neben der Suche)");
      click("fit");
      stage("0.15.0: Filter „Nur Passendes“ an: ohne Vorhandenes, ohne „ab Stufe N“, die Zähler folgen");
      click("fit");
      click("cats[10]"); // Raid
      pick("stock_titans");
      stage("0.15.0: Gruppe „Raid“, ein Vorrat (Fläschchen) gewählt: die Vorschau sagt, was GoalHub misst");
      click("cats[7]"); // Ruf
      stage("0.15.0: Gruppe „Ruf“ mit Ehrfürchtig und Respektvoll je Fraktion");
      search("vorrat");
      stage("0.15.0: Suche „vorrat“ über alle Gruppen");
      return stages;
    },
  },
  {
    id: "teilen",
    title: "Ziele teilen und Wowhead-Link",
    intro: "Das Fenster „Ziele teilen“: links Weitergeben (Ziele mit Haken wählen, Text zum Kopieren erzeugen), dann Einlesen (Text einfügen, Vorschau, Übernehmen). Dazu das kleine Feld mit dem Wowhead-Link und die Knöpfe im Hauptfenster (Ziele teilen, Wowhead-Link, Link kopieren am Schritt). Beispieldaten.",
    build(env) {
      env.boot();
      sampleWorld(env);
      sampleCharacter(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings() ns.db.goals = {} ns.Goals.invalidate()");
      env.exec(`Mock.defineItem(6001, { name = "Mondblume", quality = 1 }) Mock.defineItem(19364, { name = "Ashkandi, Großschwert der Bruderschaft", quality = 4 })
        local rec = ns.db.chars[ns.charKey()] rec.bags = rec.bags or {} rec.seen = rec.seen or {} rec.seen.reputations = time()`);
      env.exec(`ns.Library.add("gold100") ns.Library.add("key_brd") ns.Library.add("stock_titans") ns.Library.add("wpn_reaper")
        ns.Goals.create({ id = "level", target = 45 }) ns.Goals.create({ id = "items", param = 6001, target = 20 })
        ns.Goals.create({ id = "counter", text = "Kisten im Auktionshaus prüfen", target = 5 }) ns.Goals.create({ id = "check", text = "Gilde nach Raidtermin fragen" })
        ns.Goals.create({ id = "questchain", param = "moltencore" }) ns.Goals.invalidate()`);
      const stages = [];
      const hubOnly = ["GoalHubHubFrame"];
      const shareOnly = ["GoalHubShareWindow"];
      const shot = (title, only) => stages.push({ title, ...renderStage(env.ev("Mock.dumpUI()"), { only, title }) });
      const SW = "ns.ShareWindow";
      const click = (name) => env.exec(`local b = ${SW}.ui.${name} b._scripts.OnClick(b)`);
      // Hauptfenster: die Zeile unter den Zielen mit "Ziele teilen"
      env.exec("ns.Hub.show() ns.Hub.setTab('stock')");
      env.advance(1);
      env.exec(`(function() for i, e in ipairs(ns.Hub.entries()) do if e.kind == "addgoal" then ns.Hub.scrollTo(math.max(0, i - 3)) return end end end)()`);
      shot("Hauptfenster, Reiter Stand: unter den Zielen die Knöpfe „Ziele teilen“, „Fertige Ziele“ und „Ziel hinzufügen“", hubOnly);
      env.exec("ns.Hub.ui.frame:Hide()");
      // Weitergeben
      env.exec(`${SW}.open()`);
      shot("Ziele teilen: Weitergeben, alle Ziele mit Haken, Name der Liste", shareOnly);
      env.exec(`${SW}.pickAll(false) local r = ${SW}.ui.rows[1] r.check._scripts.OnClick(r.check) r = ${SW}.ui.rows[3] r.check._scripts.OnClick(r.check)`);
      env.exec(`${SW}.ui.titleEdit:SetText("Für die Gilde") ${SW}.ui.titleEdit._scripts.OnTextChanged(${SW}.ui.titleEdit, true)`);
      click("make");
      shot("Weitergeben: zwei Ziele gewählt, der Text ist erzeugt und markiert", shareOnly);
      env.exec(`${SW}.pickAll(true)`);
      click("make");
      env.exec(`${SW}.state.page = 2 ${SW}.render()`);
      shot("Weitergeben: alle gewählt, zweite Seite der Liste, Text für alle Ziele", shareOnly);
      // Einlesen (mit Text, der bekannte, schon vorhandene und unbekannte Zeilen mischt)
      const mixed = ["GH1:list:Raid-Start der Gilde", "GH1:lib:gold100", "GH1:lib:basic_bags", "GH1:level:long::50::", "GH1:profession:long:Alchemie:225::", "GH1:items:long:13510:3::",
        "GH1:lib:gibtesnicht", "GH1:nuke:long::1::", "GH1:counter:long::10::Fl%C3%A4schchen kaufen", "kaputte Zeile"].join("\\n");
      click("modeTake");
      env.exec(`${SW}.ui.share:SetText("${mixed}")`);
      shot("Einlesen: Text eingefügt, noch keine Vorschau („Übernehmen“ geht noch nicht)", shareOnly);
      click("previewButton");
      shot("Einlesen: Vorschau mit „wird angelegt“, „schon vorhanden“ und „unbekannt, übersprungen“", shareOnly);
      click("apply");
      shot("Einlesen: nach „Übernehmen“ (Meldung, danach ist alles „schon vorhanden“)", shareOnly);
      env.exec(`${SW}.hide()`);
      // Wowhead-Link: ein Gegenstands-Ziel und eine Anleitung mit Gegenstands-Schritt aufklappen
      env.exec(`for _, g in ipairs(ns.db.goals) do if g.id == "items" or g.id == "guide" or g.id == "questchain" then ns.Hub.showGoal(g.uid) end end`);
      env.advance(1);
      env.exec(`(function() for i, e in ipairs(ns.Hub.entries()) do if e.kind == "wowlink" then ns.Hub.scrollTo(math.max(0, i - 4)) return end end end)()`);
      shot("Hauptfenster: aufgeklapptes Gegenstands-Ziel mit dem Knopf „Wowhead-Link: Gegenstand“ und Schritten mit „Link kopieren“", hubOnly);
      env.exec(`(function() for i, e in ipairs(ns.Hub.entries()) do if e.kind == "step" and e.step.questID then ns.Hub.scrollTo(math.max(0, i - 3)) return end end end)()`);
      shot("Hauptfenster: Schritte einer Questreihe, jeder mit „Link kopieren“", hubOnly);
      env.exec("ns.Hub.ui.frame:Hide()");
      env.exec(`ns.LinkBox.open("quest", 7785)`);
      shot("Das Feld „Wowhead-Link“: der Link ist markiert zum Kopieren, mit den Hinweisen", ["GoalHubLinkBox"]);
      return stages;
    },
  },
  {
    id: "hub",
    title: "Hauptfenster",
    intro: "Das Hauptfenster in den Reitern Stand (mit den Beispielzielen), Heute (Abendplaner), Schätze und den Einstellungen „Meine Ziele“.",
    build(env) {
      env.boot();
      sampleWorld(env);
      sampleGoals(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings()");
      if (LOOK === "book") sampleCharacter(env);
      sampleObsolete(env);
      const only = ["GoalHubHubFrame"];
      const stages = [];
      env.exec("ns.Hub.show()");
      for (const [tab, label] of [["stock", "Reiter Stand"], ["today", "Reiter Heute (Abendplaner)"], ["treasures", "Reiter Schätze"]]) {
        env.exec(`ns.Hub.setTab(${JSON.stringify(tab)})`);
        env.advance(1);
        stages.push({ title: label, ...renderStage(env.ev("Mock.dumpUI()"), { only, title: label }) });
      }
      // 0.8.2: ganz nach unten geblättert, der letzte Eintrag ist ganz zu sehen
      env.exec("ns.Hub.setTab('stock') ns.Hub.scrollTo(1000)");
      env.advance(1);
      stages.push({ title: "Reiter Stand, ganz nach unten geblättert (0.8.2)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Reiter Stand unten" }) });
      env.exec("ns.Hub.scrollTo(0)");
      env.exec("ns.Hub.openGoalMenu()");
      stages.push({ title: "Einstellungen „Meine Ziele“", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Einstellungen", keepCheck: false }) });
      // Das Menü „…“ mit der Spalte „Allgemein“: Sprache und Aussehen mit dem Satz „Ein Wechsel gilt nach /reload“
      env.exec("ns.Hub.ui.goalMenu:Hide() ns.Hub.ui.menu:Show() ns.Hub.refreshMenu()");
      stages.push({ title: "Menü „…“: Allgemein mit der Einstellung „Aussehen“", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Menü Allgemein", keepCheck: false }) });
      return stages;
    },
  },
  {
    id: "einstellungen",
    title: "Einstellungen: Menü „…“ mit der Sprachwahl und „Meine Ziele“ (0.17.1)",
    intro: "Das Menü „…“ mit den sieben Knöpfen der Sprachwahl (Automatisch, Deutsch, English, Français, Español, Русский, Português) und dem Satz darunter, dazu die Einstellungen „Meine Ziele“. Beispieldaten.",
    build(env) {
      env.boot();
      sampleWorld(env);
      sampleGoals(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings()");
      const only = ["GoalHubHubFrame"];
      const stages = [];
      env.exec("ns.Hub.show() ns.Hub.ui.menu:Show() ns.Hub.refreshMenu()");
      env.advance(1);
      stages.push({ title: "Menü „…“: Allgemein mit der Sprachwahl", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Menü Allgemein", keepCheck: false }) });
      env.exec("ns.Hub.toggleLanguageList()");
      env.advance(1);
      stages.push({ title: "Menü „…“ mit geöffneter Sprachliste (sieben Sprachen, Hinweissatz darunter)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Sprachliste", keepCheck: false }) });
      env.exec("ns.Hub.closeLanguageList() ns.Hub.ui.menu:Hide() ns.Hub.openGoalMenu()");
      env.advance(1);
      stages.push({ title: "Einstellungen „Meine Ziele“", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Einstellungen", keepCheck: false }) });
      return stages;
    },
  },
  {
    id: "kannweg",
    title: "Schätze: Abschnitt „Kann weg“",
    intro: "Der Reiter Schätze, bis zum Abschnitt „Kann weg“ geblättert (0.8.1): Quest-Gegenstände, deren Quest erledigt oder nicht mehr im Questlog ist, mit Grund. Beispieldaten.",
    build(env) {
      env.boot();
      sampleWorld(env);
      sampleGoals(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings()");
      if (LOOK === "book") sampleCharacter(env);
      sampleObsolete(env);
      env.exec("ns.Hub.show() ns.Hub.setTab('treasures')");
      env.advance(1);
      // Bis die Überschrift "Kann weg" in der ersten Zeile steht (davor stehen je nach Aussehen andere Funde)
      env.exec(`for offset = 0, 40 do ns.Hub.scrollTo(offset) local row = ns.Hub.ui.rows[1] local text = row and row:IsShown() and row.title:GetText() or ""
        if string.find(text, "KANN WEG", 1, true) or string.find(text, "Kann weg", 1, true) then break end end`);
      env.advance(1);
      const stages = [{ title: "Reiter Schätze, Abschnitt „Kann weg“", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubHubFrame"], title: "Kann weg" }) }];
      // Das Menü „…“ mit dem neuen Schalter
      env.exec("ns.Hub.ui.menu:Show() ns.Hub.refreshMenu()");
      stages.push({ title: "Menü „…“: Schalter „Kann weg“ unter den Hilfen", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubHubFrame"], title: "Menü Kann weg", keepCheck: false }) });
      return stages;
    },
  },
  {
    id: "farm",
    title: "Reiter Farmen und kleines Fenster (0.9.0)",
    intro: "Der Reiter Farmen im Hauptfenster: leer (Startknopf und Satz), mit laufender Sitzung (Zusammenfassung, Kacheln, Beute mit Wert und Quelle, Filter), mit früheren Sitzungen und angeklickter Sitzung, dazu das kleine Fenster „Farm-Sitzung“. Beispieldaten.",
    build(env) {
      env.boot();
      sampleWorld(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings()");
      if (LOOK === "book") sampleCharacter(env);
      env.exec(`
        Mock.defineItem(9001, { name = "Wolfsfell", quality = 1, sellPrice = 200 })
        Mock.defineItem(9002, { name = "Mondstein", quality = 3, sellPrice = 5000 })
        Mock.defineItem(9004, { name = "Zerrissener Lappen", quality = 0, sellPrice = 30 })
        Mock.defineItem(9005, { name = "Glitzernder Staub", quality = 2, sellPrice = 0 })
        Mock.defineItem(9006, { name = "Runenverziertes Amulett der Ahnen", quality = 4, sellPrice = 12000 })
        Mock.defineItem(9007, { name = "Leinenstoff", quality = 1, sellPrice = 55 })
        Mock.enableAuctionator({ [9002] = 18000, [9006] = 450000 })`);
      const only = ["GoalHubHubFrame"];
      const stages = [];
      env.exec("ns.Hub.show() ns.Hub.setTab('farm')");
      env.advance(1);
      stages.push({ title: "Reiter Farmen: leer (Startknopf und Satz)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Farmen leer" }) });
      // Früher beendete Sitzungen
      env.exec(`local f = ns.db.chars[ns.charKey()].farm or { sessions = {} } ns.db.chars[ns.charKey()].farm = f
        local function past(id, name, zone, started, secs, coins, vendor, loot)
          f.sessions[#f.sessions + 1] = { id = id, name = name, zone = zone, started = started, day = "2026-11-18", state = "ended", acc = secs, coins = coins, vendor = vendor, spent = 0, loot = loot or {} }
        end
        past("p1", "Gnomeregan Runde", "Gnomeregan", 1795000000, 5400, 72000, 310000, { [9006] = { id = 9006, name = "Runenverziertes Amulett der Ahnen", quality = 4, count = 1, sold = 0, unit = 450000, src = "auction" } })
        past("p2", "Brachland · 19.11.2026", "Brachland", 1795080000, 2700, 41000, 0, { [9001] = { id = 9001, name = "Wolfsfell", quality = 1, count = 30, sold = 0, unit = 200, src = "vendor" } })
        past("p3", "Feralas Kräuter", "Feralas", 1795160000, 7200, 15000, 88000)`);
      // Laufende Sitzung mit Beute
      env.exec(`ns.Farm.start()`);
      env.exec(`Mock.world.player.money = Mock.world.player.money + 63400 Mock.fire("PLAYER_MONEY")`);
      env.advance(1);
      for (const [id, n] of [[9002, 2], [9006, 1], [9001, 24], [9007, 41], [9005, 3], [9004, 8]]) env.exec(`Mock.fire("CHAT_MSG_LOOT", Mock.lootText(${id}, ${n}))`);
      // 0.12.2 Gegnertypen: geplünderte Leichen mit Typ (Marker über LOOT_OPENED/LOOT_CLOSED), je Typ mit eigener Beute
      env.exec(`
        local seq = 0
        local function corpses(ctype, name, count, id, n, coins)
          for i = 1, count do
            seq = seq + 1
            local guid = "Creature-0-1-1-1-" .. seq .. "-0000000A"
            Mock.units.target = ctype and { guid = guid, ctype = ctype, name = name } or nil
            Mock.openLoot({ guid })
            Mock.fire("CHAT_MSG_LOOT", Mock.lootText(id, n))
            if coins and i <= 3 then Mock.world.player.money = Mock.world.player.money + coins Mock.fire("PLAYER_MONEY") end
            Mock.closeLoot()
            Mock.advance(3)
          end
        end
        corpses("Humanoid", "Defias-Räuber", 14, 9007, 3, 900)
        corpses("Beast", "Hungriger Wolf", 22, 9001, 1)
        corpses("Undead", "Zerfallender Knochenkrieger", 11, 9004, 2)
        corpses(nil, nil, 4, 9004, 1)
        for i = 1, 3 do
          Mock.openLoot({ "GameObject-0-1-1-1-" .. i .. "-0000000A" })
          Mock.fire("CHAT_MSG_LOOT", Mock.lootText(9002, 1))
          Mock.closeLoot()
          Mock.advance(3)
        end
        Mock.units.target = nil`);
      env.exec(`Mock.world.player.money = Mock.world.player.money - 4000 Mock.fire("PLAYER_MONEY")`);
      env.exec("Mock.skipTime(5520)");
      env.advance(1);
      env.exec("ns.Hub.setTab('farm') ns.Farm.changed()");
      env.advance(1);
      stages.push({ title: "Reiter Farmen: laufende Sitzung mit Beute", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Farmen läuft" }) });
      // 0.16.0: ein Live-Tipp (gilt 90 Sekunden): im Farm-Reiter eine Zeile, im kleinen Fenster unter den Knöpfen
      env.exec(`local s = ns.Farm.current() ns.Farm.tip = { sid = s.id, key = "worse", text = string.format(ns.L.farmTipWorse, ns.Farm.shortMoney(42000), ns.Farm.shortMoney(81000)), at = time() } ns.Farm.changed()`);
      env.advance(1);
      stages.push({ title: "Reiter Farmen: mit einem Live-Tipp („Hier läuft es schlechter als dein Schnitt“, eine Zeile unter den Knöpfen)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Farmen Tipp" }) });
      env.exec("ns.Hub.scrollTo(1000)");
      env.advance(1);
      stages.push({ title: "Reiter Farmen: ganz nach unten geblättert (die Beute, darunter der Verweis auf den Reiter Gold: Gegnertypen und Sitzungen)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Farmen unten" }) });
      // 0.16.2: Die Gegnertypen stehen im Reiter Gold (zwischen Farmplätzen und Beste Zeiten)
      env.exec(`ns.Hub.setTab('gold') ns.Hub.scrollTo((function() for i, e in ipairs(ns.Hub.entries()) do if e.kind == "heading" and string.find(string.lower(e.text), "gegnertypen", 1, true) then return i - 1 end end return 0 end)())`);
      env.advance(1);
      stages.push({ title: "Reiter Gold: Abschnitt „Gegnertypen“ (Rangliste Gold pro Stunde, 0.12.2; seit 0.16.2 hier)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Gold Gegnertypen" }) });
      env.exec(`ns.Hub.scrollTo((function() for i, e in ipairs(ns.Hub.entries()) do if e.kind == "ctype" then return i - 1 end end return 0 end)())`);
      env.advance(1);
      stages.push({ title: "Reiter Gold: die Rangliste der Gegnertypen weiter unten (die unteren haben zu wenig Daten)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Gold Gegnertypen Liste" }) });
      env.exec("ns.Hub.setTab('farm') ns.Hub.scrollTo(0)");
      stages.push({ title: "Fenster „Farm-Sitzung“ (mit Live-Tipp unter den Knöpfen)", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubFarmFrame"], title: "Farm klein", padding: 30 }) });
      // Rechtsklick-Menü der Beute und Einstellungen
      env.exec("Mock.cursor = { 800, 450 } ns.FarmPage.openMenu(ns.Farm.stats(ns.Farm.current()).items[1])");
      stages.push({ title: "Rechtsklick-Menü der Beute", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubHubFrame", "GoalHubFarmMenu"], title: "Farm Menü" }) });
      env.exec("ns.FarmPage.ui.menu.frame:Hide() ns.FarmPage.ui.menu.catcher:Hide() ns.Farm.ignore(9004) ns.Farm.ignore(9005) ns.Farm.setOwnPrice(9007, 120) ns.Farm.setOwnPrice(9001, 310) ns.FarmPage.openSettings()");
      stages.push({ title: "Einstellungen des Reiters (Ignorierliste und eigene Preise einsehbar)", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubHubFrame"], title: "Farm Einstellungen" }) });
      // 0.16.2: eine frühere Sitzung aus Gold geöffnet (Fortsetzen, Zurück zu Gold, Umbenennen, Löschen), danach "Alle Sitzungen zusammen" (über Deine Ausbeute)
      env.exec("ns.FarmPage.ui.settings.frame:Hide() ns.Farm.clearIgnored() ns.Farm.clearOwnPrices() ns.Farm.stop() ns.Hub.setTab('farm') ns.Hub.refresh() ns.Hub.scrollTo(0)");
      env.exec(`ns.GoldPage.openSession(ns.Farm.list()[1].id)`);
      env.advance(1);
      stages.push({ title: "Reiter Farmen: eine frühere Sitzung, aus Gold geöffnet (Fortsetzen, Zurück zu Gold, Umbenennen, Löschen)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Farmen Sitzung" }) });
      env.exec("ns.GoldPage.openAll()");
      env.advance(1);
      stages.push({ title: "Reiter Farmen: Alle Sitzungen zusammen (aus „Deine Ausbeute“ geöffnet), keine Sitzung läuft (Startknopf neben „Zurück zu Gold“)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Farmen alle" }) });
      return stages;
    },
  },
  {
    id: "farmfenster",
    title: "Fenster „Farm-Sitzung“ (0.9.2)",
    intro: "Das Fenster während einer Sitzung: Gebiet, Zustand und Uhr, Zahlenblock mit Münzsymbolen, Beuteliste (45 Stücke, 10 Zeilen, Mausrad) und die vier Knöpfe; dann die Ansicht „Gebiete“, eingeklappt und eine frische Sitzung ohne Beute. Beispieldaten.",
    build(env) {
      env.boot();
      sampleWorld(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings()");
      if (LOOK === "book") sampleCharacter(env);
      const items = [
        ["Düsterschneide", 4, 650000, 1], ["Blitzende Schuppe", 1, 5480, 10], ["Seidenstoff", 1, 5180, 28], ["Langer weicher Schweif", 1, 3224, 4],
        ["Jazeraintarmschienen", 2, 3000, 1], ["Twilightkutte", 3, 2740, 1], ["Bussardflügel", 1, 1614, 6], ["Gespaltene Zunge", 1, 1596, 7],
        ["Glänzender polierter Splitter", 1, 1430, 2], ["Gehärtetes Lederschild", 2, 1300, 1], ["Runenverzierter Armreif", 3, 9800, 1],
        ["Wolfsfell", 1, 1100, 12], ["Mondstein", 3, 5000, 2], ["Leinenstoff", 1, 550, 41], ["Zerrissener Lappen", 0, 30, 18], ["Glitzernder Staub", 2, 900, 3],
        ["Rostiger Dolch", 0, 120, 6], ["Spinnenseide", 1, 700, 9], ["Dunkler Kristall", 2, 2100, 2], ["Wollstoff", 1, 400, 33], ["Eberhauer", 1, 330, 15],
        ["Bleicher Knochen", 0, 45, 22], ["Kräuterbündel", 1, 800, 8], ["Starkes Leder", 1, 640, 14], ["Silberner Ring", 2, 2600, 1], ["Verbeulter Helm", 0, 210, 3],
        ["Feuerblume", 1, 1250, 5], ["Mondtau", 1, 90, 40], ["Zahn des Ebers", 1, 260, 11], ["Schimmernde Perle", 2, 3900, 2], ["Alte Münze", 0, 15, 30],
        ["Schleimiger Klumpen", 0, 25, 20], ["Gelber Edelstein", 2, 1800, 3], ["Dornenranke", 1, 150, 17], ["Knochenmehl", 1, 70, 25], ["Verfaulter Pilz", 0, 10, 12],
        ["Sturmglas", 2, 2400, 2], ["Eisenerz", 1, 500, 16], ["Kupferbarren", 1, 380, 19], ["Zähes Fleisch", 1, 60, 27], ["Federkiel", 1, 120, 9],
        ["Wolfsfang", 1, 200, 10], ["Flickenteppich", 0, 35, 4], ["Verzauberter Splitter", 3, 7500, 1], ["Brauner Pilz", 1, 55, 13],
      ];
      env.exec(items.map(([name, q, price], i) => `Mock.defineItem(${9300 + i}, { name = ${JSON.stringify(name)}, quality = ${q}, sellPrice = ${price} })`).join(" "));
      env.exec("Mock.zone = 'Flusslande' ns.Farm.start()");
      env.advance(1);
      const loot = (id, n) => env.exec(`Mock.fire("CHAT_MSG_LOOT", Mock.lootText(${id}, ${n}))`);
      items.slice(0, 30).forEach(([, , , n], i) => loot(9300 + i, n));
      env.exec(`Mock.world.player.money = Mock.world.player.money + 12800 Mock.fire("PLAYER_MONEY")`);
      env.exec("Mock.skipTime(3900)");
      env.exec("Mock.zone = 'Westfall' Mock.fire('ZONE_CHANGED_NEW_AREA')");
      items.slice(30).forEach(([, , , n], i) => loot(9330 + i, n));
      env.exec(`Mock.world.player.money = Mock.world.player.money + 4300 Mock.fire("PLAYER_MONEY")`);
      env.exec("Mock.skipTime(2400)");
      env.exec("Mock.zone = 'Flusslande' Mock.fire('ZONE_CHANGED_NEW_AREA')");
      env.exec("Mock.skipTime(19)");
      env.exec("ns.Farm.current().vendor = 25000 ns.Farm.setOwnPrice(9300, 700000) ns.Farm.changed()");
      env.advance(1);
      const only = ["GoalHubFarmFrame"];
      const stages = [{ title: "Laufend, 45 Beutestücke (Liste nach Wert, Mausrad blättert)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Farmfenster", padding: 30 }) }];
      env.exec("local b = ns.FarmTiny.ui.areasButton b._scripts.OnClick(b)");
      env.advance(1);
      stages.push({ title: "Ansicht „Gebiete“: Zeit, Wert und Gold pro Stunde je Gebiet", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Farmfenster Gebiete", padding: 30 }) });
      env.exec("local b = ns.FarmTiny.ui.areasButton b._scripts.OnClick(b) ns.FarmTiny.ui.list._scripts.OnMouseWheel(ns.FarmTiny.ui.list, -1) ns.FarmTiny.ui.list._scripts.OnMouseWheel(ns.FarmTiny.ui.list, -1) ns.FarmTiny.ui.list._scripts.OnMouseWheel(ns.FarmTiny.ui.list, -1)");
      env.advance(1);
      stages.push({ title: "Pause, Liste ein Stück weiter geblättert", ...renderStage((env.exec("ns.Farm.pause()"), env.advance(1), env.ev("Mock.dumpUI()")), { only, title: "Farmfenster Pause", padding: 30 }) });
      env.exec("ns.Farm.resume() ns.FarmTiny.ui.fold._scripts.OnClick(ns.FarmTiny.ui.fold)");
      env.advance(1);
      stages.push({ title: "Eingeklappt: eine Zeile", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Farmfenster eingeklappt", padding: 30 }) });
      env.exec("ns.FarmTiny.ui.fold._scripts.OnClick(ns.FarmTiny.ui.fold) ns.Farm.stop() ns.Farm.start()");
      env.advance(1);
      stages.push({ title: "Frische Sitzung: leer (Satz mit dem nächsten Schritt)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Farmfenster leer", padding: 30 }) });
      return stages;
    },
  },
  {
    id: "heute",
    title: "Reiter Heute: „Was farme ich heute?“ (0.16.1)",
    intro: "Der Reiter Heute mit dem Abschnitt „Was farme ich heute?“ (höchstens drei Vorschläge mit Satz und Knopf): zuerst leer (der nächste Schritt steht da), dann mit Vorrat, bestem Platz und Markt-Tipp, danach der Reiter Gold mit der einen Zeile, die auf Heute verweist. Beispieldaten.",
    build(env) {
      env.boot();
      sampleWorld(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings() ns.db.goals = {} ns.Goals.invalidate()");
      if (LOOK === "book") sampleCharacter(env);
      setTime(env, localEpoch(2026, 11, 27, 8));
      const only = ["GoalHubHubFrame"];
      const stages = [];
      const shot = (title) => stages.push({ title, ...renderStage(env.ev("Mock.dumpUI()"), { only, title }) });
      env.exec("ns.Hub.show() ns.Hub.setTab('today')");
      env.advance(1);
      shot("Reiter Heute ohne Daten: der Abschnitt nennt den nächsten Schritt (Preise scannen, Sitzung starten, Vorrat anlegen)");
      env.exec(`for _, d in ipairs({ { 13457, 'Großer Feuerschutztrank' }, { 13446, 'Erheblicher Heiltrank' }, { 13444, 'Erheblicher Manatrank' }, { 13463, 'Traumblatt' }, { 2447, 'Friedensblume' } }) do Mock.defineItem(d[1], { name = d[2], quality = 1, sellPrice = 400, classID = 0 }) end
        local rec = ns.db.chars[ns.charKey()]
        rec.bags = { { id = 13457, count = 9, bag = 0, slot = 1 }, { id = 13446, count = 5, bag = 0, slot = 2 } } rec.seen.bags = time()
        ns.db.recipes[13444] = { makes = 1, reagents = { [13463] = 5 } }
        ns.db.recipes[13446] = { makes = 1, reagents = { [2447] = 2 } }
        ns.Supply.save(nil, "Vorrat für Onyxias Hort", "onyxia", { [13457] = 10, [13446] = 5, [13444] = 3 })
        ns.Prices.commit({ [13463] = 3000, [13444] = 80000, [2447] = 3000 }, { [13463] = 40, [13444] = 4, [2447] = 40 }, time() - 2 * 86400, 14)
        ns.Prices.commit({ [13463] = 3200, [13444] = 82000, [2447] = 3200 }, { [13463] = 40, [13444] = 4, [2447] = 40 }, time() - 86400, 14)
        ns.Prices.commit({ [13463] = 5000, [13444] = 81000, [2447] = 5000 }, { [13463] = 38, [13444] = 4, [2447] = 40 }, time(), 14)
        local f = rec.farm or { sessions = {} } rec.farm = f
        local function sp(sub, secs, coins, slot) return { k = "Brachland|" .. sub, z = "Brachland", u = sub, secs = secs, kills = 40, idle = 0, vis = 1, items = 10, coins = coins, probes = 12, withOthers = 0, maxOthers = 0, tapped = 0, tod = { [slot] = { s = secs, k = 40 } } } end
        f.sessions[#f.sessions + 1] = { id = "vm", state = "ended", started = time() - 86400, day = ns.dayKey(time() - 86400), acc = 7200, coins = 300000, vendor = 0, spent = 0, loot = {}, zone = "Brachland", zcur = "Brachland", name = "Spots",
          spots = { sp("Mondlichtung", 3600, 100000, 2), sp("Eisenbogen", 3600, 200000, 4) } }
        ns.Farm.changed() ns.Goals.invalidate() ns.FarmToday.invalidate() ns.Hub.refresh()`);
      env.advance(1);
      env.exec("ns.Hub.scrollTo(0)");
      env.advance(1);
      shot("Reiter Heute mit drei Vorschlägen: Vorrat (mit Termin und Zahl), bester Platz zur jetzigen Tageszeit, Markt-Tipp");
      env.exec("ns.Hub.setTab('gold') ns.Hub.scrollTo(0)");
      env.advance(1);
      shot("Reiter Gold: oben nur die Zeile „Was sich heute lohnt“ mit dem Knopf zum Reiter Heute");
      // 0.17.0: Besorgen als Materialübersicht: was die Ziele noch brauchen, wo es liegt, der beste Weg, die Summe
      env.exec(`local rec = ns.db.chars[ns.charKey()]
        ns.db.chars["Twink-Testrealm"] = { name = "Kräuterfee", realm = "Testrealm", faction = "Horde", level = 38, class = "DRUID", seen = { bags = time() - 3 * 86400, bank = time() - 3 * 86400 }, bags = {}, mail = {},
          bank = { { id = 13463, count = 12, bag = 5, slot = 1 } } }
        Mock.defineItem(7010, { name = "Mithrilbarren", quality = 1, sellPrice = 400, classID = 7 })
        rec.bags[#rec.bags + 1] = { id = 7010, count = 4, bag = 0, slot = 5 }
        ns.Goals.create({ id = "items", span = "long", param = 7010, target = 20 })
        ns.Act.setEnabled("shopping", true) ns.Shopping.add(13444, 3, "Vorrat")
        ns.Needs.invalidate() ns.Goals.invalidate() ns.Hub.showNeeds()`);
      env.advance(1);
      shot("Reiter Heute, Abschnitt „Besorgen“: je Gegenstand eine Zeile mit „Für: …“, „Liegt bei: …“, dem besten Weg und der Fehlmenge; unten die Summe");
      env.exec("ns.Needs.view = 'goal' ns.Hub.showNeeds()");
      env.advance(1);
      shot("Besorgen „Nach Ziel“: eine Kopfzeile je Ziel, darunter die Gegenstände");
      env.exec("ns.Needs.view = 'item' ns.db.goals = {} ns.Goals.invalidate() ns.Needs.invalidate() ns.Shopping.remove(13444) ns.Hub.showNeeds()");
      env.advance(1);
      shot("Besorgen leer: „Deine Ziele brauchen gerade nichts.“ mit dem Knopf zum Reiter Stand");
      return stages;
    },
  },
  {
    id: "vorrat",
    title: "Fenster „Raid-Vorrat“ (0.16.1)",
    intro: "Das Fenster zum Planen eines Raid-Vorrats in drei Schritten (wofür, als was, welche Dinge mit Menge), dann das Ziel im Reiter Stand mit den fehlenden Dingen als Schritten und der Assistent mit der neuen Kachel. Beispieldaten.",
    build(env) {
      env.boot();
      sampleWorld(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings() ns.db.goals = {} ns.Goals.invalidate()");
      setTime(env, localEpoch(2026, 11, 27, 8));
      env.exec(`for _, d in ipairs({ { 13457, 'Großer Feuerschutztrank' }, { 13446, 'Erheblicher Heiltrank' }, { 13444, 'Erheblicher Manatrank' }, { 14530, 'Schwerer Runenstoffverband' }, { 13452, 'Elixier des Mungos' }, { 13454, 'Großes Arkanelixier' }, { 13512, 'Fläschchen der obersten Macht' }, { 13463, 'Traumblatt' } }) do Mock.defineItem(d[1], { name = d[2], quality = 1, sellPrice = 400, classID = 0 }) end
        local rec = ns.db.chars[ns.charKey()]
        rec.bags = { { id = 13457, count = 4, bag = 0, slot = 1 }, { id = 13446, count = 5, bag = 0, slot = 2 } } rec.seen.bags = time()
        ns.db.recipes[13457] = { makes = 1, reagents = { [13463] = 3 } }
        ns.Goals.invalidate()`);
      const only = ["GoalHubSupplyWindow"];
      const stages = [];
      const shot = (title, frames) => stages.push({ title, ...renderStage(env.ev("Mock.dumpUI()"), { only: frames || only, title }) });
      env.exec("ns.SupplyWindow.open()");
      shot("Neuer Vorrat: Onyxia, Rolle Schaden, die Liste ist mit den Vorschlägen angehakt (Gegenstände, die das Spiel nicht kennt, fehlen)");
      env.exec("local W = ns.SupplyWindow W.setEvent(nil) W.setRole('healer') W.addItem('13512') W.render()");
      shot("Ohne Termin, Rolle Heiler, dazu ein eigener Gegenstand per Nummer");
      env.exec(`local W = ns.SupplyWindow W.setEvent("onyxia") W.setRole("dps") W.setQty(13457, 10) W.save() W.render()`);
      shot("Gespeichert: die Meldung nennt den Reiter Stand, der Knopf „Fehlendes auf die Einkaufsliste“ ist jetzt an");
      env.exec("ns.SupplyWindow.hide() ns.Hub.show() ns.Hub.setTab('stock')");
      env.advance(1);
      env.exec(`ns.Hub.showGoal(ns.Supply.listFor(ns.charKey())[1].uid)`);
      env.advance(1);
      shot("Reiter Stand: der Vorrat aufgeklappt, jeder Schritt sagt, was fehlt und was Kaufen oder Herstellen braucht", ["GoalHubHubFrame"]);
      env.exec("ns.Hub.ui.frame:Hide() ns.GoalWizard.open()");
      env.advance(1);
      shot("Der Assistent mit der neuen Kachel „Raid-Vorrat“", ["GoalHubGoalWizard"]);
      return stages;
    },
  },
  {
    id: "gold",
    title: "Reiter Gold: Auswertung der Farmplätze und Feld am Auktionshaus (0.16.0)",
    intro: "Der Reiter Gold: leer (keine Farm-Sitzung, noch kein Scan), mit wenigen Daten (alte Sitzungen ohne Plätze), mit vielen Daten (Ausbeute, Farmplätze mit Balken, Sitzungen, beste Zeiten), danach das Auktionshaus (Das hast du schon, Das kannst du farmen, Aus deinen Farm-Sitzungen), während des Scans (Fortschritt) und das kleine Feld am Auktionshaus. Beispieldaten.",
    build(env) {
      env.boot();
      sampleWorld(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings()");
      env.exec("ns.__realFind = ns.Treasures.find"); // sampleCharacter ersetzt die Fundliste durch Beispielfunde; die echte Regel "Wertvolles" braucht die Schätze unten
      if (LOOK === "book") sampleCharacter(env);
      const items = [
        [7001, "Seidenballen", 3, 50000, 14, 90000, 3], [7002, "Wolfsjäger-Bogen", 3, 15000, 1, 200000, 2], [7003, "Runenverziertes Amulett der Ahnen", 4, 12000, 1, 450000, 1],
        [7004, "Mondstein", 3, 5000, 6, 18000, 40], [7005, "Mithrilbarren", 2, 900, 22, 4200, 160], [7006, "Mondblume", 1, 40, 80, 250, 400],
        [7007, "Dickes Leder", 1, 200, 30, 330, 120], [7008, "Feuerblüte", 1, 100, 12, 1900, 9],
      ];
      env.exec(items.map(([id, name, q, sell]) => `Mock.defineItem(${id}, { name = ${JSON.stringify(name)}, quality = ${q}, sellPrice = ${sell}, classID = 7 })`).join(" "));
      env.exec(items.map(([id, , , , count], i) => `Mock.put(0, ${10 + i}, ${id}, ${count})`).join(" ") + " Mock.fire('BAG_UPDATE_DELAYED')");
      env.exec(`for _, d in ipairs({ { 2447, 'Friedensblume' }, { 2449, 'Erdwurzel' }, { 785, 'Maguskönigskraut' }, { 2450, 'Wilddorn' }, { 3356, 'Königsblut' }, { 3818, 'Blassblatt' },
        { 3821, 'Golddorn' }, { 8838, 'Sonnengras' }, { 13463, 'Traumblatt' }, { 13467, 'Eiskappe' } }) do Mock.defineItem(d[1], { name = d[2], quality = 1, sellPrice = 10, classID = 7 }) end`);
      const only = ["GoalHubHubFrame"];
      const stages = [];
      env.exec("AuctionHouseFrame:SetSize(800, 520) AuctionHouseFrame:SetPoint('CENTER', UIParent, 'CENTER', 0, 60)");
      const rows = 3400;
      env.exec(`local rows = {} for i = 1, ${rows} do rows[i] = { 60000 + i, 100 + i * 7, i % 9 + 1 } end Mock.installAuctionHouse({ rows = rows, page = 500 })`);
      env.advance(1);
      env.exec("ns.Hub.show() ns.Hub.setTab('gold')");
      env.advance(1);
      stages.push({ title: "Reiter Gold: leer, noch keine Farm-Sitzung und kein Scan (der nächste Schritt steht da)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Gold leer" }) });
      // Scan fertig: Preise, Sitzungen
      env.exec(`Mock.ah.auto = false
        local p, q = {}, {}
        local prices = { [7001] = { 90000, 3 }, [7002] = { 200000, 2 }, [7003] = { 450000, 1 }, [7004] = { 18000, 40 }, [7005] = { 4200, 160 }, [7006] = { 250, 400 }, [7007] = { 330, 120 }, [7008] = { 1900, 9 },
          [2447] = { 320, 210 }, [2449] = { 540, 90 }, [785] = { 900, 30 }, [2450] = { 1250, 4 }, [3356] = { 2100, 18 }, [3818] = { 2900, 60 }, [3821] = { 6100, 120 }, [8838] = { 11800, 7 }, [13463] = { 28000, 5 }, [13467] = { 21000, 33 } }
        for id, v in pairs(prices) do p[id], q[id] = v[1], v[2] end
        ns.Prices.commit(p, q, time() - 86400, 14)
        for id, v in pairs(prices) do p[id] = math.floor(v[1] * (id == 7004 and 0.8 or (id == 3821 and 1.3 or 1.02))) end
        Mock.skipTime(3600 * 4)
        ns.Prices.commit(p, q, time(), 14)
        Mock.defineItem(9001, { name = "Wolfsfell", quality = 1, sellPrice = 200 })
        Mock.defineItem(9002, { name = "Mondstein", quality = 3, sellPrice = 5000 })
        local f = ns.db.chars[ns.charKey()].farm or { sessions = {} } ns.db.chars[ns.charKey()].farm = f
        local function past(id, name, zone, secs, coins, vendor, loot, zsecs, coinsZ)
          f.sessions[#f.sessions + 1] = { id = id, name = name, zone = zone, started = 1795000000 + #f.sessions * 100000, day = "2026-11-18", state = "ended", acc = secs,
            coins = coins, vendor = vendor, spent = 0, loot = loot or {}, zsecs = zsecs, coinsZ = coinsZ }
        end
        past("p1", "Gnomeregan Runde", "Gnomeregan", 5400, 72000, 310000, { [7003] = { id = 7003, name = "Runenverziertes Amulett der Ahnen", quality = 4, count = 1, sold = 0, unit = 450000, src = "auction", zones = { Gnomeregan = 1 } } }, { Gnomeregan = 5400 }, { Gnomeregan = 72000 })
        past("p2", "Gnomeregan Nacht", "Gnomeregan", 3600, 12000, 0, { [9001] = { id = 9001, name = "Wolfsfell", quality = 1, count = 30, sold = 0, unit = 200, src = "vendor", zones = { Gnomeregan = 30 } } }, { Gnomeregan = 3600 }, { Gnomeregan = 12000 })
        past("p3", "Feralas Kräuter", "Feralas", 7200, 15000, 88000, { [3821] = { id = 3821, name = "Golddorn", quality = 1, count = 40, sold = 0, unit = 5800, src = "auction" } })
        past("p4", "Brachland · 19.11.2026", "Brachland", 1500, 41000, 0, { [9001] = { id = 9001, name = "Wolfsfell", quality = 1, count = 14, sold = 0, unit = 200, src = "vendor" } })
        ns.Hub.refresh()`);
      env.advance(1);
      env.exec("ns.Hub.scrollTo(0)");
      env.advance(1);
      stages.push({ title: "Reiter Gold: wenige Daten (nur alte Sitzungen, die Plätze rechnen mit den Gebieten)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Gold wenige Daten" }) });
      const toHeading = (word) => env.exec(`(function() for i, e in ipairs(ns.Hub.entries()) do if e.kind == "heading" and string.find(string.lower(e.text), ${JSON.stringify(word)}, 1, true) then ns.Hub.scrollTo(i - 1) return end end end)()`);
      toHeading("das kannst du farmen");
      env.advance(1);
      stages.push({ title: "Reiter Gold: nach einem Scan, unten: der Verweis auf „Wertvolles“ im Reiter Schätze und „Das kannst du farmen“", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Gold farmen" }) });
      // 0.16.2: "Das hast du schon" ist als "Wertvolles" in den Reiter Schätze umgezogen: alle Charaktere, Händlerwert und Auktionspreis, ein Satz zum Verkaufen
      env.exec(`ns.db.chars["Twink-Testrealm"] = { name = "Twink", realm = "Testrealm", faction = "Horde", level = 24, class = "MAGE", seen = { bags = time(), bank = time(), mail = time() },
        bags = { { id = 7003, count = 1, bag = 0, slot = 1, bound = false }, { id = 7004, count = 5, bag = 0, slot = 2, bound = false } }, bank = { { id = 7001, count = 6, bag = 5, slot = 1, bound = false } }, mail = {} }
        ns.Treasures.find = ns.__realFind ns.Treasures.invalidate() ns.Hub.setTab('treasures') ns.Hub.refresh()
        for i, e in ipairs(ns.Hub.entries()) do if e.kind == "find" and e.find.rule == "valuables" then ns.Hub.scrollTo(i - 1) break end end`);
      env.advance(1);
      stages.push({ title: "Reiter Schätze: Wertvolles bei allen Charakteren (Fundort, Auktions- und Händlerpreis, wo sich der Verkauf lohnt)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Schätze Wertvolles" }) });
      env.exec("ns.Hub.setTab('gold') ns.Hub.scrollTo(0)");
      env.advance(1);
      // Viele Daten: Sitzungen mit Farmplätzen, Konkurrenz-Proben und Tagesabschnitten (0.16.0)
      const spotsWorld = [
        // Sitzung: Tage zurück, Plätze [Gebiet, Teilgebiet, Sekunden, Gegner, Leerlauf, Münzen, Proben, mit Fremden, höchstens, vergeben, Tagesabschnitt]
        { id: "v1", days: 0, spots: [["Feralas", "Mondlichtung", 5400, 640, 380, 118000, 36, 2, 1, 4, 3], ["Feralas", "Nordwacht", 1500, 150, 600, 21000, 9, 6, 3, 9, 3]] },
        { id: "v2", days: 1, spots: [["Feralas", "Mondlichtung", 3600, 410, 200, 82000, 24, 1, 1, 2, 4], ["Tanaris", "Dünenmeer", 3000, 260, 700, 47000, 20, 15, 4, 31, 4]] },
        { id: "v3", days: 2, spots: [["Brachland", "Kreuzung", 4200, 700, 120, 61000, 28, 3, 2, 6, 2], ["Feralas", "Mondlichtung", 2400, 280, 150, 51000, 16, 0, 0, 1, 2]] },
        { id: "v4", days: 4, spots: [["Tanaris", "Dünenmeer", 3300, 230, 900, 39000, 22, 17, 5, 40, 3], ["Brachland", "Kreuzung", 1800, 310, 60, 30000, 12, 2, 1, 2, 1]] },
        { id: "v5", days: 6, spots: [["Feralas", "Sumpf von Rotschlamm", 2100, 90, 1100, 16000, 14, 1, 1, 0, 4], ["Brachland", "Kreuzung", 600, 100, 20, 9000, 4, 0, 0, 0, 1]] },
      ];
      env.exec(`do
        local f = ns.db.chars[ns.charKey()].farm
        f.sessions = {}
        local world = ${luaLit(spotsWorld)}
        local zoneOf = { Feralas = "Feralas", Tanaris = "Tanaris", Brachland = "Brachland" }
        for _, w in ipairs(world) do
          local started = time() - w.days * 86400 - 7200
          local s = { id = w.id, state = "ended", started = started, ended = started + 7000, day = ns.dayKey(started), acc = 0, coins = 0, vendor = 0, spent = 0, loot = {}, spots = {}, types = {}, zone = w.spots[1][1], name = nil }
          for i, d in ipairs(w.spots) do
            local zone, sub, secs, kills, idle, coins, probes, others, maxO, tapped, period = unpack(d)
            local tod = {}
            tod[period + (w.days % 3 == 2 and 4 or 0)] = { s = secs, k = kills, v = coins + kills * 60 }
            local sp = { k = zone .. "|" .. sub, z = zone, u = sub, secs = secs, kills = kills, idle = idle, vis = 1 + (i % 2), items = kills, coins = coins, val = coins + kills * 60,
              probes = probes, withOthers = others, maxOthers = maxO, tapped = tapped, tod = tod, types = { Beast = math.floor(kills * 0.6), Humanoid = math.floor(kills * 0.4) } }
            if sub ~= "Sumpf von Rotschlamm" then sp.map, sp.mx, sp.my, sp.mn = 1448, 0.35 + i * 0.07, 0.52, 6 end -- 0.17.0: Position für "Auf Karte zeigen" (der Sumpf hat keine: ausgegrauter Knopf)
            s.spots[i] = sp
            s.acc = s.acc + secs
            s.coins = s.coins + coins
            s.types.Beast = s.types.Beast or { n = 0, coins = 0, rest = 0, items = {}, names = {} }
            s.types.Beast.n = s.types.Beast.n + kills
            s.loot[9001 + i] = s.loot[9001 + i] or { id = 9001 + i, name = "Wolfsfell", quality = 1, count = 0, sold = 0, unit = 60, src = "vendor", spots = {} }
            s.loot[9001 + i].count = s.loot[9001 + i].count + kills
            s.loot[9001 + i].spots[i] = kills
          end
          f.sessions[#f.sessions + 1] = s
        end
        ns.Farm.changed()
        ns.Hub.refresh()
      end`);
      env.exec("ns.Hub.scrollTo(0)");
      env.advance(1);
      stages.push({ title: "Reiter Gold: viele Daten, oben: Ausbeute (heute, 7 Tage, insgesamt) und Farmplätze mit Balken nach Gold pro Stunde", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Gold viele Daten" }) });
      toHeading("deine farmpl");
      env.advance(1);
      stages.push({ title: "Reiter Gold: die Farmplätze mit Gegnerdichte, Leerlauf und Konkurrenz", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Gold Farmplätze" }) });
      toHeading("deine sitzungen");
      env.advance(1);
      stages.push({ title: "Reiter Gold: Deine Sitzungen (ein Klick öffnet sie im Reiter Farmen)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Gold Sitzungsliste" }) });
      toHeading("beste zeiten");
      env.advance(1);
      stages.push({ title: "Reiter Gold: Beste Zeiten (Tagesabschnitte im Vergleich)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Gold Zeiten" }) });
      // Scan läuft
      env.exec("Mock.openAuction() ns.Hub.scrollTo(0) ns.Act.click(ns.Scan.start)() Mock.ahRespond() Mock.ahRespond()");
      env.advance(1);
      stages.push({ title: "Reiter Gold: der Scan läuft (Fortschritt, Knopf „Abbrechen“)", ...renderStage(env.ev("Mock.dumpUI()"), { only, title: "Gold scannt" }) });
      stages.push({ title: "Feld am Auktionshaus während des Scans", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubAuctionDock"], title: "Feld scannt", padding: 30 }) });
      env.exec("ns.Scan.cancel() ns.Hub.ui.frame:Hide()");
      env.advance(1);
      stages.push({ title: "Feld am Auktionshaus, bereit zum Scannen", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubAuctionDock"], title: "Feld bereit", padding: 30 }) });
      return stages;
    },
  },
  {
    id: "meldungen",
    title: "Meldungen, Menü, Rückfrage, Tracker, Minikarte",
    intro: "Kleine Elemente einzeln: Toast „Ziel erreicht“, Rechtsklick-Menü an der Leiste, Rückfragefeld, Tracker „Jetzt dran“ und der Minikarten-Knopf mit Tooltip.",
    build(env) {
      env.boot();
      sampleWorld(env);
      sampleGoals(env);
      const stages = [];
      env.exec(`ns.Toast.goal(${JSON.stringify(LANG === "en" ? "Goal reached: Gather moonflowers" : "Ziel erreicht: Mondblumen sammeln")})`);
      stages.push({ title: "Toast „Ziel erreicht“", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubGoalToast"], title: "Toast", padding: 30 }) });
      env.advance(8);
      // Rechtsklick-Menü an einem Heute-Ziel
      const uid = env.ev(`(function() for _, g in ipairs(ns.db.goals) do if g.text == "Mondblumen sammeln" then return g.uid end end end)()`);
      env.exec("Mock.cursor = { 1380, 500 }");
      env.exec(`${BAR}.openMenu(${JSON.stringify(uid)})`);
      stages.push({ title: "Rechtsklick-Menü an der Leiste", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubGoalBar", "GoalHubGoalMenu"], title: "Menü" }) });
      env.exec(`${BAR}.ui.menu.frame:Hide() if ${BAR}.ui.menu.catcher then ${BAR}.ui.menu.catcher:Hide() end`);
      // Rückfragefeld (Ziel entfernen)
      env.exec(`${BAR}.dialog({ text = ns.L.menuRemove and "Ziel „Mondblumen sammeln“ wirklich entfernen?" or "?", hint = "Das lässt sich nicht rückgängig machen.", edit = false, yes = ns.L.btnOk, onYes = function() end })`);
      stages.push({ title: "Rückfragefeld", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubGoalDialog"], title: "Rückfrage" }) });
      env.exec(`${BAR}.ui.dialog.frame:Hide()`);
      // Rückfragefeld mit Eingabe
      env.exec(`${BAR}.dialog({ text = "Notiz zum Ziel", hint = "Zum Beispiel: nur in den Pestländern.", edit = true, value = "Vor dem Raid", yes = ns.L.btnOk, onYes = function() end })`);
      stages.push({ title: "Rückfragefeld mit Eingabe", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubGoalDialog"], title: "Rückfrage mit Eingabe" }) });
      env.exec(`${BAR}.ui.dialog.frame:Hide()`);
      // Tracker "Jetzt dran"
      env.exec("local item = ns.Planner.plan().items[1] if item then ns.Planner.start(item.key) end Mock.skipTime(7 * 60) ns.Tracker.update()");
      stages.push({ title: "Tracker „Jetzt dran“", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["GoalHubTrackerFrame"], title: "Tracker", padding: 30 }) });
      // Minikarten-Knopf mit Tooltip
      const mini = env.ev(`(function() for i, f in ipairs(Mock.frames) do if f._parent == Minimap and f._type == "Button" then return i end end end)()`);
      if (mini) {
        env.exec(`local b = Mock.frames[${mini}] local s = b._scripts.OnEnter if s then s(b) end`);
        stages.push({ title: "Minikarten-Knopf mit Tooltip", ...renderStage(env.ev("Mock.dumpUI()"), { only: ["Minimap"], title: "Minikarte", withTooltip: true, padding: 30 }) });
      } else {
        warn("Minikarten-Knopf nicht gefunden");
      }
      return stages;
    },
  },
  {
    id: "sozial",
    title: "Gemeinsam spielen: soziale Ziele (0.17.0)",
    intro: "Soziale Ziele mit Fortschritt im Reiter Stand (Gilde, Freunde, Handel, Gruppe), der Assistent mit der neuen Kachel „Gemeinsam spielen“ und die Auswahl der Unterart. Beispieldaten.",
    build(env) {
      env.boot();
      sampleWorld(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings() ns.db.goals = {} ns.Goals.invalidate() Mock.friends = 3 Mock.guild = false");
      if (LOOK === "book") sampleCharacter(env);
      env.advance(4);
      env.exec(`ns.Goals.create({ id = "social", span = "long", param = "guild", target = 1 })
        ns.Goals.create({ id = "social", span = "long", param = "friends", target = 5 })
        ns.Goals.create({ id = "social", span = "long", param = "trades", target = 3 })
        ns.Goals.create({ id = "social", span = "long", param = "groups", target = 3 })
        ns.Goals.create({ id = "social", span = "long", param = "emotes", target = 10 })`);
      env.exec(`Mock.fire("TRADE_ACCEPT_UPDATE", 1, 1) Mock.fire("TRADE_CLOSED") Mock.fire("GROUP_JOINED") Mock.fire("GROUP_JOINED")
        for i = 1, 4 do Mock.fire("CHAT_MSG_TEXT_EMOTE", "Du winkst.", "Waldläufer") end
        Mock.fire("FRIENDLIST_UPDATE")`);
      env.advance(4);
      const stages = [];
      const shot = (title, only) => stages.push({ title, ...renderStage(env.ev("Mock.dumpUI()"), { only, title }) });
      env.exec("ns.Hub.show() ns.Hub.setTab('stock') for _, g in ipairs(ns.db.goals) do if g.id == 'social' then ns.Hub.showGoal(g.uid) end end ns.Hub.scrollTo(0)");
      env.advance(1);
      shot("Reiter Stand: soziale Ziele mit Fortschritt und dem nächsten Schritt (Gilde, Freunde, Handel, Gruppe, Emotes)", ["GoalHubHubFrame"]);
      env.exec("ns.Hub.ui.frame:Hide() ns.GoalWizard.open()");
      shot("Der Assistent mit der neuen Kachel „Gemeinsam spielen“", ["GoalHubGoalWizard"]);
      env.exec(`local b = ${WZ}.ui.tileList[13] b._scripts.OnClick(b)`);
      shot("Schritt 2: die Unterart wählen und den Zielwert setzen", ["GoalHubGoalWizard"]);
      env.exec(`${WZ}.hide()`);
      return stages;
    },
  },
  {
    id: "fehler",
    title: "Fehler melden und Zum Weitersagen (0.17.0)",
    intro: "Das Fenster „Fehler melden“ (zwei freiwillige Fragen, der ganze Text zum Kopieren ohne Namen) und die Seite „Zum Weitersagen“ im Fenster „Ziele teilen“ mit der Rückfrage vor dem Gildenchat. Beispieldaten.",
    build(env) {
      env.boot();
      sampleWorld(env);
      sampleCharacter(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings() ns.db.goals = {} ns.Goals.invalidate() Mock.guild = true");
      env.exec(`ns.db.chars["Twink-Testrealm"] = { name = "Kräuterfee", realm = "Testrealm", faction = "Horde", level = 38, class = "DRUID", seen = {}, bags = {}, bank = {}, mail = {} }
        ns.safe("hub:click", function() error("attempt to index a nil value (field 'row')") end)
        ns.safe("farm:probe", function() error("bad argument #1 to 'floor'") end)`);
      const stages = [];
      const shot = (title, only) => stages.push({ title, ...renderStage(env.ev("Mock.dumpUI()"), { only, title }) });
      env.exec("ns.BugBox.open()");
      shot("Fehler melden: Version, Spielfassung, Sprache, Aussehen, Diagnose und die letzten Fehler; Namen sind ersetzt", ["GoalHubBugBox"]);
      env.exec(`ns.BugBox.ui.e1:SetText("Ein Ziel hinzufügen") ns.BugBox.ui.e1._scripts.OnTextChanged(ns.BugBox.ui.e1, true)
        ns.BugBox.ui.e2:SetText("Das Fenster blieb leer") ns.BugBox.ui.e2._scripts.OnTextChanged(ns.BugBox.ui.e2, true)`);
      shot("Fehler melden mit zwei Antworten", ["GoalHubBugBox"]);
      env.exec("ns.BugBox.hide()");
      env.exec(`ns.Goals.create({ id = "counter", span = "long", text = "Kräuter für den Raid", target = 40 })
        ns.Goals.create({ id = "gold", span = "long", target = 100000000 }) ns.Goals.create({ id = "level", span = "long", target = 45 })
        for _, g in ipairs(ns.db.goals) do if g.id == "counter" then ns.Goals.adjustCount(g.uid, 28) end end ns.Goals.invalidate()`);
      env.exec("ns.ShareWindow.openTell()");
      shot("Zum Weitersagen: lesbarer Text mit Fortschritt, markiert zum Kopieren; Knopf „In den Gildenchat schreiben“", ["GoalHubShareWindow"]);
      env.exec("ns.ShareWindow.ui.guild._scripts.OnClick(ns.ShareWindow.ui.guild)");
      shot("Rückfrage vor dem Gildenchat: die Zeile, die gesendet würde", ["GoalHubShareWindow"]);
      env.exec("ns.ShareWindow.hide()");
      return stages;
    },
  },
  {
    id: "vorfuehren",
    title: "Vorführmodus: die Hinweisleiste",
    intro: "Die kleine Leiste oben beim Vorführen (0.15.1): im automatischen Weg mit Fortschritt und „Abbrechen“, im Weg von Hand mit dem Hinweis auf die Druck-Taste und dem Knopf „Weiter“, dazu dieselbe Leiste in einem langen Stationsnamen.",
    build(env) {
      env.boot();
      sampleWorld(env);
      env.exec("ns.db.settings.goals.bar = false ns.GoalBar.applySettings()");
      const stages = [];
      const only = ["GoalHubShowcaseBar"];
      const shot = (title) => stages.push({ title, ...renderStage(env.ev("Mock.dumpUI()"), { only, title, padding: 20 }) });
      env.exec("ns.Showcase.start()");
      env.advance(0.3);
      shot("Automatischer Weg: Fortschritt „1 von 15“, Knopf „Abbrechen“");
      // von Hand: kein Screenshot() mehr, nach 3 Sekunden ohne Bestätigung
      env.exec("ns.Showcase.abort('user') Mock.screenshotMode = 'silent' ns.Showcase.start()");
      env.advance(1.3);
      env.advance(3.2);
      shot("Weg von Hand (nach 3 s ohne Bestätigung): Hinweis zur Druck-Taste, Knopf „Weiter“");
      env.exec("ns.Showcase.ui.next._scripts.OnClick(ns.Showcase.ui.next)");
      env.advance(0.8);
      env.advance(1.2);
      env.exec("ns.Showcase.ui.next._scripts.OnClick(ns.Showcase.ui.next)");
      env.advance(0.8);
      env.advance(1.2);
      env.exec("ns.Showcase.ui.next._scripts.OnClick(ns.Showcase.ui.next)");
      env.advance(0.8);
      env.advance(1.2);
      shot("Station 4: weiter von Hand");
      env.exec("ns.Showcase.abort('user') ns.db.settings.language = 'en' ns.setLanguage('en') Mock.screenshotMode = 'silent' ns.Showcase.start()");
      env.advance(1.3);
      env.advance(3.2);
      shot("Englisch, von Hand");
      env.exec("ns.Showcase.abort('user')");
      return stages;
    },
  },
];

// ---------------------------------------------------------------------------
// Seiten schreiben
// ---------------------------------------------------------------------------

const CSS = `
:root{--acc:#d9a93f}
*{box-sizing:border-box}
body{margin:0;background:#0b0d12;color:#ddd;font-family:"Segoe UI",system-ui,sans-serif}
.ctl{position:sticky;top:0;z-index:99999;display:flex;flex-wrap:wrap;gap:14px;align-items:center;padding:10px 16px;background:#111419;border-bottom:1px solid #262b35;font-size:13px}
.ctl b{color:#fff;font-size:14px}.ctl a{color:var(--acc)}
.ctl label{display:flex;align-items:center;gap:6px;color:#aab}
.ctl select{background:#181c24;color:#ddd;border:1px solid #333a47;border-radius:4px;padding:2px 4px}
#hover{margin-left:auto;font:12px ui-monospace,Consolas,monospace;color:#9fb3c8;max-width:55%;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}
.intro{padding:10px 16px;font-size:13px;color:#8f99aa;border-bottom:1px solid #1d222b}
.stagewrap{padding:16px}
.stagewrap h2{font:600 13px "Segoe UI";color:#cfd6e2;margin:0 0 6px}
.approx{display:inline-block;margin-left:10px;padding:1px 8px;border:1px solid #6b5a33;border-radius:10px;color:#e0c07a;font:600 11px "Segoe UI"}
.stage{position:relative;overflow:hidden;border:1px solid #2a303c;border-radius:4px;margin-bottom:6px}
.stage .bg{position:absolute;inset:0}
.stage .inner{position:absolute;inset:0}
.stage .box{position:absolute;left:0;top:0;transform-origin:0 0}
.n{position:absolute;box-sizing:border-box;font-kerning:none;text-rendering:geometricPrecision}
.n.s>span{display:block}
.n.f .lab{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;font-family:Georgia,serif;text-shadow:1px 1px 0 #000}
.n .lbl{font:9px ui-monospace,Consolas,monospace;color:#cbd;position:absolute;left:1px;bottom:0;max-width:100%;overflow:hidden;white-space:nowrap}
.n .inset{position:absolute;background:rgba(0,0,0,.35);border:1px solid #3a2f1c}
.n .x{position:absolute;width:20px;height:20px;background:linear-gradient(#a23224,#5b130c);border:1px solid #c9a24a;border-radius:3px}
.n .x::after{content:"×";position:absolute;inset:0;display:grid;place-items:center;color:#ffd100;font:700 16px Georgia}
.n .fill{position:absolute;left:0;top:0;bottom:0}
.n.tip{background:rgba(10,10,20,.93);border:1px solid #7a6a40;border-radius:3px;padding:8px 10px;font:12px/1.2 Georgia,serif;text-shadow:1px 1px 0 #000}
.n.t.has-icon{display:grid;place-items:center}
.n.keepout{display:none}
body.frames .n.keepout{display:block}
body.frames .n.f{outline:1px dashed rgba(0,230,255,.8);outline-offset:-1px}
body.frames .n.s{outline:1px dotted rgba(255,80,220,.75);outline-offset:-1px}
body.frames .n.t{outline:1px dotted rgba(255,220,0,.6);outline-offset:-1px}
.warn{margin:4px 16px 14px;font-size:12px;color:#c9a56a}
.warn ul{margin:2px 0 0 18px;padding:0}
footer{padding:14px 16px 40px;font-size:12px;color:#7d8798;border-top:1px solid #1d222b}
.cards{display:grid;grid-template-columns:repeat(auto-fill,minmax(280px,1fr));gap:12px;padding:16px}
.cards a{display:block;padding:14px;border:1px solid #2a303c;border-radius:6px;background:#12161d;color:#dde;text-decoration:none}
.cards a:hover{border-color:var(--acc)}.cards small{display:block;color:#8f99aa;margin-top:4px}
`;

const SCENE_BG = `radial-gradient(ellipse at 30% 110%,#2b3b22 0,#1d2a18 35%,transparent 60%),radial-gradient(ellipse at 80% 100%,#3a3322 0,transparent 55%),linear-gradient(#5b7da3 0,#9fb7c9 38%,#7b8a6a 52%,#3d4a2c 70%,#222b1a 100%)`;

const SCRIPT = `
const body=document.body,hover=document.getElementById('hover');
document.getElementById('frames').addEventListener('change',e=>body.classList.toggle('frames',e.target.checked));
document.getElementById('zoom').addEventListener('change',e=>{document.querySelectorAll('.stage').forEach(s=>{const z=+e.target.value;const b=s.querySelector('.box');b.style.transform='scale('+z+')';s.style.width=(s.dataset.w*z)+'px';s.style.height=(s.dataset.h*z)+'px'})});
document.addEventListener('mouseover',e=>{const t=e.target.closest('[data-a]');hover.textContent=t?t.dataset.a:''});
document.getElementById('zoom').dispatchEvent(new Event('change'));
const only=/^#s(\\d+)$/.exec(location.hash);if(only){document.querySelectorAll('.stagewrap').forEach((e,i)=>{if(i!==+only[1]-1)e.style.display='none'})}
`;

const APPROX = GFX.active ? "Spiegel: echte Spielgrafik, Rest Ersatz" : "Spiegel: Spielgrafiken angenähert";
const GFX_FOOTER = GFX.active ? GFX.footer() : "Spielgrafik: nicht aktiv (Ersatzflächen und Ersatzschrift).";
const NOT_CAN = GFX.active
  ? `Was der Spiegel nicht kann: Porträt und 3D-Modell, Symbole, die im lokalen Grafikordner fehlen (Ersatzflächen), die genaue Farbe der Metallrahmen (angeglichen), Schriftbreiten nur auf wenige Punkte genau (geeicht auf UI-Skalierung 1,2), Animationen, Darüberfahren und Drücken, Schriftglättung des Spiels.`
  : `Was der Spiegel ohne Spielgrafik nicht kann: echte Blizzard-Texturen (Knöpfe, Rahmen, Symbole sind Ersatzflächen), die genaue Schriftbreite (Ersatzschrift, Textbreiten geschätzt), Animationen, Darüberfahren und Drücken, Schriftglättung des Spiels, UI-Skalierung des Spielers. Er zeigt, was der Code baut (Anker, Größen, Farben, Texte, Reihenfolge) – ob es im Spiel genauso aussieht, muss weiter im Spiel geprüft werden.`;

function pageHtml({ title, intro, stages, back = true }) {
  const stageHtml = stages.map((s) => {
    const warnings = s.warnings?.length ? `<div class="warn">Hinweise zum Zeichnen:<ul>${s.warnings.map((w) => `<li>${esc(w)}</li>`).join("")}</ul></div>` : "";
    return `<section class="stagewrap"><h2>${esc(s.title)}${LOOK === "book" ? `<span class="approx">${APPROX}</span>` : ""}</h2>
<div class="stage" data-w="${s.w}" data-h="${s.h}" style="width:${s.w}px;height:${s.h}px"><div class="box" style="width:${s.w}px;height:${s.h}px">
<div class="bg" style="background:${SCENE_BG};background-size:${SCREEN.w}px ${SCREEN.h}px;background-position:${-s.cropX}px ${-s.cropTop}px"></div>
<div class="inner">
${s.html}
</div></div></div>${warnings}</section>`;
  }).join("\n");
  return `<!doctype html>
<html lang="${LANG}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>GoalHub Spiegel – ${esc(title)}</title>
<style>${CSS}
${GFX.fontFaceCss?.() || ""}</style>
</head>
<body>
${GFX.defsHtml?.() || ""}
<div class="ctl"><b>GoalHub Spiegel</b>${back ? '<a href="index.html">Übersicht</a>' : ""}
<label><input type="checkbox" id="frames"> Rahmen der Frames zeigen</label>
<label>Zoom <select id="zoom"><option value="0.5">50 %</option><option value="0.75">75 %</option><option value="1" selected>100 %</option><option value="1.5">150 %</option><option value="2">200 %</option></select></label>
<span id="hover">Mit der Maus über ein Teil fahren: Name, Art, Datei:Zeile, Maße</span></div>
<div class="intro">${esc(title)} – ${esc(intro)} Version ${esc(VERSION)}, Sprache ${LANG}.${LOOK === "book" ? ` <b>${APPROX}</b> ${GFX.active ? "" : "(Metallrahmen und Knöpfe des Spiels sind hier Ersatzflächen)."}` : ""}</div>
${stageHtml}
<footer>${esc(GFX_FOOTER)}<br>${esc(NOT_CAN)}</footer>
<script>${SCRIPT}</script>
</body></html>
`;
}

function indexHtml(done) {
  const date = new Date().toISOString().slice(0, 10);
  const cards = done.map((s) => `<a href="${s.id}.html"><b>${esc(s.title)}</b><small>${esc(s.intro)}</small></a>`).join("\n");
  return `<!doctype html>
<html lang="${LANG}">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>GoalHub Spiegel</title><style>${CSS}</style></head>
<body>
<div class="ctl"><b>GoalHub Spiegel</b><span>Version ${esc(VERSION)} · Stand ${date} · Sprache ${LANG}</span></div>
<div class="intro">Die echten Fenster des Addons, im Probelauf mit Beispieldaten geöffnet und als HTML gezeichnet. Neu bauen mit <code>npm run spiegel</code>.</div>
<div class="cards">
${cards}
</div>
<footer>${esc(NOT_CAN)}</footer>
</body></html>
`;
}

// ---------------------------------------------------------------------------
// Lauf
// ---------------------------------------------------------------------------

if (args.includes("--vergleich")) {
  writeComparison();
  process.exit(0);
}

function writeComparison() {
  const refDir = path.resolve(root, argValue("--referenz", "design/spiegel-lokal/referenz"));
  const outDir = path.resolve(root, argValue("--out", "design/spiegel-lokal"));
  if (underDir(outDir, path.resolve(root, "design/spiegel"))) {
    console.error("Abbruch: Der Vergleich enthält Screenshots und gehört nicht ins getrackte design/spiegel/.");
    process.exit(1);
  }
  fs.mkdirSync(outDir, { recursive: true });
  const windows = [];
  for (const ref of REFERENCES) {
    if (ONLY.length && !ONLY.includes(ref.id)) continue;
    const shot = path.join(refDir, ref.ref);
    if (!fs.existsSync(shot)) {
      console.log(`  ${ref.id}: Screenshot fehlt (${shot}), übersprungen`);
      continue;
    }
    const size = pngSize(shot);
    const env = new Env();
    let stage;
    try {
      env.boot();
      ref.build(env);
      stage = renderStage(env.ev("Mock.dumpUI()"), { only: [ref.frame], title: ref.id, keepCheck: false });
    } finally {
      env.close();
    }
    const page = `ref-${ref.id}.html`;
    fs.writeFileSync(path.join(outDir, page), referenceHtml(ref, stage, size), "utf8");
    windows.push({ id: ref.id, title: ref.title, page, shot: path.relative(outDir, shot).replace(/\\/g, "/"), ...size });
    for (const w of stage.warnings) console.log(`  ${ref.id}: ${w}`);
    console.log(`  ${page}: ${stage.count} Teile, Fenster ${Math.round(stage.focus.w)}x${Math.round(stage.focus.h)} Punkt`);
  }
  fs.writeFileSync(path.join(outDir, "vergleich.html"), comparisonHtml(windows, VERSION), "utf8");
  console.log(`Vergleichsseite: ${path.join(outDir, "vergleich.html")}`);
}

// Eine Bühne genau in der Größe des Screenshots, ohne Bedienleiste: so lassen sich beide übereinander legen
function referenceHtml(ref, s, size) {
  const k = ref.scale;
  const left = ref.anchor[0] - s.focus.x * k;
  const top = ref.anchor[1] - s.focus.y * k;
  return `<!doctype html>
<html lang="de"><head><meta charset="utf-8"><title>Spiegel ${esc(ref.title)}</title>
<style>${CSS}
${GFX.fontFaceCss?.() || ""}
html,body{margin:0;padding:0;width:${size.w}px;height:${size.h}px;overflow:hidden}
.shot{position:relative;width:${size.w}px;height:${size.h}px;overflow:hidden;background:#27402a}
.shot .box{position:absolute;left:${num(left)}px;top:${num(top)}px;width:${s.w}px;height:${s.h}px;transform:scale(${k});transform-origin:0 0}</style></head>
<body>${GFX.defsHtml?.() || ""}<div class="shot"><div class="box">
${s.html}
</div></div></body></html>
`;
}

fs.mkdirSync(OUT, { recursive: true });
const done = [];
const allWarnings = [];
for (const scene of SCENES) {
  if (ONLY.length && !ONLY.includes(scene.id)) continue;
  const env = new Env();
  let stages;
  try {
    stages = scene.build(env);
  } finally {
    env.close();
  }
  for (const s of stages) for (const w of s.warnings || []) allWarnings.push(`${scene.id}/${s.title}: ${w}`);
  fs.writeFileSync(path.join(OUT, `${scene.id}.html`), pageHtml({ title: scene.title, intro: scene.intro, stages }), "utf8");
  done.push(scene);
  console.log(`  ${scene.id}.html: ${stages.length} Bühnen, ${stages.reduce((a, s) => a + s.count, 0)} Teile`);
}
if (!ONLY.length || ONLY.length === SCENES.length) {
  fs.writeFileSync(path.join(OUT, "index.html"), indexHtml(done), "utf8");
}
console.log(`Spiegel geschrieben: ${OUT}`);
for (const f of fs.readdirSync(OUT).filter((f) => f.endsWith(".html"))) console.log("  " + path.join(OUT, f));
const warnings = [...sceneWarnings.map((w) => "Szene: " + w), ...allWarnings];
if (GFX.active) {
  console.log(`Spielgrafik: ${GFX.used} Teile mit echter Grafik, ${GFX.missing.size} fehlende Spielgrafik${GFX.missing.size ? " (bleibt Ersatz):" : "."}`);
  for (const m of [...GFX.missing].sort()) console.log("  - " + m);
} else {
  console.log("Spielgrafik: nicht aktiv (Ordner fehlt oder --ohne-spielgrafik)");
}
console.log(`Warnungen: ${warnings.length}`);
for (const w of warnings.slice(0, 40)) console.log("  - " + w);
if (warnings.length > 40) console.log(`  ... und ${warnings.length - 40} weitere`);
