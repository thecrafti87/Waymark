// Eine laufende Simulator-Sitzung: Lua-Umgebung (Mock + echter Addon-Code), Aktionen, Zeichnen. Ohne HTTP, damit der Selbsttest sie direkt nutzt.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import fengari from "fengari";
import { createGfx, DEFAULT_DIR } from "../spielgrafik.mjs";
import { configure, readLooks, LOCALES, SCREEN, Env, Layout, intersect, renderStage, richLook, wowHtml, VERSION } from "../spiegel-kern.mjs";
import { WORLDS, WINDOWS } from "./welten.mjs";

const { lua, lauxlib, to_luastring, to_jsstring } = fengari;

// Lua-Wert direkt aus dem Stapel lesen: um ein Vielfaches schneller als ihn in Lua als JSON zu schreiben
function readValue(L, index, depth = 0) {
  const type = lua.lua_type(L, index);
  if (type === lua.LUA_TSTRING) return to_jsstring(lua.lua_tostring(L, index));
  if (type === lua.LUA_TNUMBER) return lua.lua_tonumber(L, index);
  if (type === lua.LUA_TBOOLEAN) return !!lua.lua_toboolean(L, index);
  if (type !== lua.LUA_TTABLE || depth > 8) return null;
  const table = lua.lua_absindex(L, index);
  const out = {};
  let keys = 0;
  let max = 0;
  lua.lua_pushnil(L);
  while (lua.lua_next(L, table)) {
    const numeric = lua.lua_type(L, -2) === lua.LUA_TNUMBER;
    const key = numeric ? lua.lua_tonumber(L, -2) : to_jsstring(lua.lua_tostring(L, -2));
    if (numeric && Number.isInteger(key) && key >= 1) max = Math.max(max, key);
    keys++;
    out[key] = readValue(L, -1, depth + 1);
    lua.lua_pop(L, 1);
  }
  // Wie Mock.json: leer oder lückenlos durchnummeriert ist eine Liste
  if (keys === max) return Array.from({ length: max }, (_, i) => out[i + 1]);
  return out;
}
const here = path.dirname(fileURLToPath(import.meta.url));
const SIM_LUA = fs.readFileSync(path.join(here, "sim.lua"), "utf8");
const LANG_NAMES = { de: "Deutsch", en: "English", fr: "Français", es: "Español", ru: "Русский", pt: "Português" };
const INTERACTIVE = new Set(["Button", "CheckButton", "EditBox", "Slider"]);
const CLICKISH = ["OnClick", "OnEnter", "OnMouseDown", "OnMouseUp"];
const STRATA = { BACKGROUND: 0, LOW: 1, MEDIUM: 2, HIGH: 3, DIALOG: 4, FULLSCREEN: 5, FULLSCREEN_DIALOG: 6, TOOLTIP: 7 };

// file:///-Adressen der lokalen Spielgrafik so umschreiben, dass der Server sie ausliefert (/gfx/...). Gleiche Kodierung wie in spielgrafik.mjs.
export const gfxDir = path.resolve(process.env.GOALHUB_SPIELGRAFIK || DEFAULT_DIR);
const gfxPrefix = "file:///" + gfxDir.replace(/\\/g, "/").split("/").map((s, i) => (i === 0 ? s : encodeURIComponent(s))).join("/") + "/";
const serveUrls = (text) => String(text || "").split(gfxPrefix).join("/gfx/");

export class Session {
  constructor({ gfx = true } = {}) {
    this.gfx = createGfx({ dir: gfxDir, enabled: gfx });
    this.looks = readLooks();
    this.look = this.looks.standard;
    this.lang = "de";
    this.world = WORLDS[0].id;
    this.messages = [];
    this.messageId = 0;
    this.start();
  }

  start(saved) {
    this.env?.close();
    configure({ lang: this.lang, look: this.look, gfx: this.gfx });
    this.labels = null;
    const env = new Env();
    this.env = env;
    env.boot({ beforeLoad: () => env.run(SIM_LUA, "@tools/simulator/sim.lua") });
    const world = WORLDS.find((w) => w.id === this.world) || WORLDS[0];
    this.guard(`Beispieldaten „${world.label}“`, () => world.build(env));
    if (saved) {
      this.guard("Gespeicherte Daten übernehmen", () => {
        this.setString("__saved", saved.db);
        env.exec(`SIM.restore(load(__saved)()) ns.db.settings.look = ${JSON.stringify(this.look)} ns.db.settings.language = ${JSON.stringify(this.lang)}
          ns.setLanguage(${JSON.stringify(this.lang)}) ns.Goals.invalidate() if ns.Farm and ns.Farm.invalidate then ns.Farm.invalidate() end ns.GoalBar.applySettings() ns.GoalBar.refresh()`);
        if (saved.hub) env.exec("ns.Hub.show()");
      });
    } else {
      this.guard("Hauptfenster öffnen", () => env.exec("ns.db.settings.goals.bar = true ns.GoalBar.applySettings() ns.Hub.show()"));
    }
    env.advance(1);
    this.lastTime = Date.now();
    this.collect(`Start (${world.label})`);
  }

  // "/reload": gespeicherte Daten behalten, Lua neu starten (nur so wechselt das Aussehen, wie im Spiel)
  reload({ look, lang } = {}) {
    let saved = null;
    this.guard("Daten merken", () => {
      saved = { db: this.env.run("return SIM.save()"), hub: this.env.ev("(GoalHubHubFrame and GoalHubHubFrame:IsShown()) and true or false") };
      // Ein im Addon gewähltes Aussehen oder eine Sprache gelten nach dem Neustart
      const chosen = this.env.ev("{ look = ns.db.settings.look, lang = ns.db.settings.language }");
      if (!look && this.looks.looks.some((l) => l.key === chosen.look)) this.look = chosen.look;
      if (!lang && Object.hasOwn(LOCALES, chosen.lang)) this.lang = chosen.lang;
    });
    if (look) this.look = look;
    if (lang) this.lang = lang;
    this.start(saved);
  }

  setString(name, value) {
    const L = this.env.L;
    lua.lua_pushstring(L, to_luastring(String(value)));
    lua.lua_setglobal(L, to_luastring(name));
  }

  note(text) {
    if (this.messages.at(-1)?.text === text) return;
    this.messages.push({ id: ++this.messageId, text });
    if (this.messages.length > 20) this.messages.shift();
  }

  needsGame(what, detail) {
    this.note(`Diese Aktion braucht das Spiel: ${what}. Der Simulator läuft weiter. (Technisch: ${String(detail).slice(0, 300)})`);
  }

  guard(what, fn) {
    try {
      fn();
      return true;
    } catch (error) {
      this.needsGame(what, error.message);
      return false;
    }
  }

  collect(what) {
    this.guard(what, () => {
      const problems = this.env.ev("SIM.problems()");
      for (const p of problems) this.needsGame(what, p);
    });
  }

  tick() {
    const now = Date.now();
    const seconds = Math.min(5, Math.floor((now - this.lastTime) / 100) / 10);
    if (seconds < 0.1) return;
    this.lastTime = now;
    this.guard("Zeit läuft", () => this.env.advance(seconds));
    this.collect("Zeitgesteuerte Aktion");
  }

  // Eine Aktion aus dem Browser. Zahlen werden geprüft, Texte nur als Werte übergeben (nie als Lua-Code).
  act(a) {
    const n = (v) => (Number.isFinite(+v) ? +v : 0);
    const seq = a.seq == null ? "nil" : String(Math.trunc(n(a.seq)));
    const x = n(a.x);
    const y = SCREEN.h - n(a.y);
    const button = a.button === "right" ? "RightButton" : "LeftButton";
    const label = String(a.label || a.type).slice(0, 80);
    const env = () => this.env;
    const exec = (code) => this.guard(label, () => env().exec(code));
    if (a.type !== "tick" && a.type !== "hover") this.messages = [];
    switch (a.type) {
      case "tick": break;
      case "hover": exec(`SIM.hover(${seq}, ${x}, ${y})`); break;
      case "click": exec(`SIM.click(${seq}, "${button}", ${x}, ${y}) Mock.advance(0.3)`); break;
      case "wheel": exec(`SIM.wheel(${seq}, ${n(a.delta) > 0 ? 1 : -1}) Mock.advance(0.1)`); break;
      case "slider": exec(`SIM.slider(${seq}, ${n(a.fraction)})`); break;
      case "text":
        this.setString("__text", String(a.text ?? "").slice(0, 8000));
        exec(`SIM.text(${seq}, __text) Mock.advance(0.1)`);
        break;
      case "key": exec(`SIM.key(${seq}, "${["enter", "escape", "tab"].includes(a.key) ? a.key : "enter"}") Mock.advance(0.3)`); break;
      case "escape": exec("SIM.escape()"); break;
      case "window": this.openWindow(a.id); break;
      case "slash": this.slash(String(a.line || "").trim()); break;
      case "look": if (this.looks.looks.some((l) => l.key === a.value)) this.reload({ look: a.value }); break;
      case "lang": if (Object.hasOwn(LOCALES, a.value)) this.reload({ lang: a.value }); break;
      case "world": if (WORLDS.some((w) => w.id === a.value)) { this.world = a.value; this.start(); } break;
      case "reset": this.look = this.looks.standard; this.lang = "de"; this.world = WORLDS[0].id; this.start(); break;
      case "combat":
        exec(`Mock.setCombat(${a.value ? "true" : "false"}) Mock.advance(1)`);
        break;
      default: this.note(`Unbekannte Aktion: ${a.type}`);
    }
    if (a.type !== "tick") this.collect(label);
    this.tick();
  }

  openWindow(id) {
    const w = WINDOWS.find((x) => x.id === id);
    if (!w) return;
    if (this.env.ev("Mock.ns.inCombat()")) {
      this.note("Im Kampf bleibt GoalHub zu. Gib /goalhub ins Befehlsfeld ein, dann siehst du, was das Addon selbst dazu sagt.");
      return;
    }
    this.guard(w.label, () => this.env.exec(w.lua + " Mock.advance(0.5)"));
  }

  slash(line) {
    if (!line) return;
    this.setString("__line", line);
    if (/^\/reload\b/i.test(line)) return this.reload();
    this.guard(line, () => {
      this.env.exec("print('> ' .. __line)");
      const known = this.env.ev("Mock.slash(__line) and true or false");
      if (!known) this.env.exec("print('Diesen Befehl kennt der Simulator nicht (nur Befehle des Addons und /reload).')");
      this.env.advance(0.5);
    });
  }

  // Wie Mock.dumpUI(), nur die sichtbaren Teile und was sie zum Anordnen brauchen
  dump() {
    const L = this.env.L;
    if (lauxlib.luaL_dostring(L, to_luastring("return Mock.dumpUI(true)")) !== lua.LUA_OK) {
      const message = to_jsstring(lua.lua_tostring(L, -1));
      lua.lua_pop(L, 1);
      throw new Error(message);
    }
    const dump = readValue(L, -1);
    lua.lua_pop(L, 1);
    return dump;
  }

  // Unsichtbare Klickflächen über den Rahmen, die im Spiel auf die Maus reagieren, in Zeichenreihenfolge
  hits(dump, info) {
    const lay = new Layout(dump.nodes);
    const nomouse = new Set(info.nomouse);
    const editBySeq = new Map(info.edits.map((e) => [e.seq, e]));
    const out = [];
    for (const n of dump.nodes) {
      if (n.region || n === lay.root || !n.visible || nomouse.has(n.seq) || n.name === "UIParent") continue;
      const scripts = n.scripts || [];
      const solid = INTERACTIVE.has(n.kind) || n.mouse === true || CLICKISH.some((s) => scripts.includes(s));
      const wheel = scripts.includes("OnMouseWheel");
      if (!solid && !wheel) continue;
      let r = lay.rect(n);
      if (!r) continue;
      const clip = lay.clipOf(n);
      if (clip) r = intersect(r, clip);
      if (r.w <= 0 || r.h <= 0) continue;
      out.push({
        seq: n.seq, x: Math.round(r.x), y: Math.round(SCREEN.h - r.y - r.h), w: Math.round(r.w), h: Math.round(r.h),
        solid, wheel, kind: n.kind, click: scripts.includes("OnClick") && n.enabled !== false,
        edit: editBySeq.get(n.seq), name: [n.name || n.kind, n.origin || "", n.text || ""].join(" | ").slice(0, 160),
        sort: [lay.strata(n), lay.level(n), n.seq],
      });
    }
    out.sort((a, b) => a.sort[0] - b.sort[0] || a.sort[1] - b.sort[1] || a.sort[2] - b.sort[2]);
    return out.map(({ sort, ...h }) => h);
  }

  chatLines() {
    const lines = this.env.ev("(function() local t = {} for i = math.max(1, #Mock.chat - 79), #Mock.chat do t[#t + 1] = tostring(Mock.chat[i]) end return t end)()");
    return (Array.isArray(lines) ? lines : []).map(wowHtml);
  }

  // Das aktuelle Bild samt Klickflächen
  frame() {
    let picture = { html: "", warnings: [] };
    let hits = [];
    let focus = null;
    this.guard("Zeichnen", () => {
      configure({ lang: this.lang, look: this.look, gfx: this.gfx });
      const dump = this.dump();
      const info = this.env.ev("SIM.info()");
      info.edits = Array.isArray(info.edits) ? info.edits : [];
      info.nomouse = Array.isArray(info.nomouse) ? info.nomouse : [];
      const hovered = this.env.ev("SIM.hovered and SIM.hovered._seq or false") || null;
      picture = renderStage(dump, { title: "Simulator", fullScreen: true, keepCheck: false, hoverSeq: hovered });
      hits = this.hits(dump, info);
      focus = info.edits.find((e) => e.focus)?.seq ?? null;
    });
    let combat = false;
    let chat = [];
    this.guard("Chat lesen", () => {
      combat = this.env.ev("Mock.ns.inCombat() and true or false");
      chat = this.chatLines();
      if (!this.labels) {
        this.labels = this.looks.looks.map((l) => ({ key: l.key, label: this.env.ev(`tostring(Mock.ns.L[${JSON.stringify(l.textKey)}] or ${JSON.stringify(l.key)})`) }));
      }
    });
    return {
      html: serveUrls(picture.html), defs: serveUrls(this.gfx.defsHtml?.() || ""), fontCss: serveUrls(this.gfx.fontFaceCss?.() || ""),
      hits, focus, chat, combat, messages: this.messages,
      look: this.look, lang: this.lang, world: this.world,
    };
  }

  options() {
    return {
      version: VERSION,
      gfx: !!this.gfx.active,
      screen: SCREEN,
      looks: this.labels || this.looks.looks.map((l) => ({ key: l.key, label: l.key })),
      langs: Object.keys(LOCALES).map((key) => ({ key, label: LANG_NAMES[key] || key })),
      worlds: WORLDS.map(({ id, label, why }) => ({ id, label, why })),
      windows: WINDOWS.map(({ id, label }) => ({ id, label })),
      rich: richLook(),
    };
  }

  close() {
    this.env?.close();
    this.env = null;
  }
}
