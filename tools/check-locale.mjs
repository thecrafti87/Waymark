// Prüft die Übersetzungen (sechs Sprachen: de, en, fr, es, ru, pt):
//  - gleiche Schlüssel in allen Sprachen, kein leerer Text
//  - gleiche Platzhalter (%s, %d, {0} ...) in gleicher Reihenfolge
//  - gleiche Steuercodes (|c...|r, |n, |H..|h, \n) in gleicher Reihenfolge, kein einzelnes "|" mehr als im Deutschen
//  - kein Text der neuen Sprachen ist noch wortgleich Englisch (Ausnahmen: tools/locale-ausnahmen.json)
//  - Warnung (kein Fehler): Zeilen, die deutlich länger sind als Deutsch UND Englisch
//  - jeder im Code benutzte Schlüssel existiert, kein Schlüssel bleibt ungenutzt
// Aufruf: node tools/check-locale.mjs            alles prüfen
//         node tools/check-locale.mjs fr         Lücken und Probleme einer Sprache auflisten (fr, es, ru, pt, auch de, en)
//         node tools/check-locale.mjs fr --alle  ohne Kürzung der Listen
import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";
import fengari from "fengari";
import { root, luaFiles, stripLua } from "./check-lua51.mjs";

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;

const ALL = ["de", "en", "fr", "es", "ru", "pt"];
const NEW_LANGS = ["fr", "es", "ru", "pt"];
// Dateien der neuen Sprachen (Locale\frFR.lua usw.): Code -> Dateiname
const FILES = { fr: "frFR.lua", es: "esES.lua", ru: "ruRU.lua", pt: "ptBR.lua" };
// Namen, die in jeder Sprache gleich bleiben
const NAMES = new Set(["GoalHub", "Questie", "RestedXP", "Auctionator", "AtlasLoot", "TomTom", "Pawn", "Discord", "Retail", "Classic", "Forever", "Blizzard", "RXP"]);

/** Lädt Locale.lua und alle Sprachdateien in einer eigenen Lua-Umgebung und liest ns.texts aus. */
export function loadTexts() {
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);
  const files = [path.join(root, "GoalHub", "Locale.lua")];
  for (const code of NEW_LANGS) {
    const f = path.join(root, "GoalHub", "Locale", FILES[code]);
    if (fs.existsSync(f)) files.push(f);
  }
  const sources = files.map((f) => fs.readFileSync(f, "utf8"));
  const dump = `
    local ns = {}
    for i, src in ipairs(__srcs) do
      local chunk = assert(load(src, "@" .. __names[i]))
      chunk("GoalHub", ns)
    end
    local out = {}
    for lang, tbl in pairs(ns.texts) do
      for key, value in pairs(tbl) do
        out[#out + 1] = lang .. "\\t" .. tostring(key) .. "\\t" .. type(value) .. "\\t" .. (tostring(value):gsub("\\n", "\\\\n"))
      end
    end
    return table.concat(out, "\\n")
  `;
  // Quellen als Lua-Tabelle übergeben
  lua.lua_createtable(L, sources.length, 0);
  sources.forEach((src, i) => {
    lua.lua_pushstring(L, to_luastring(src));
    lua.lua_rawseti(L, -2, i + 1);
  });
  lua.lua_setglobal(L, to_luastring("__srcs"));
  lua.lua_createtable(L, files.length, 0);
  files.forEach((f, i) => {
    lua.lua_pushstring(L, to_luastring(path.relative(root, f).replace(/\\/g, "/")));
    lua.lua_rawseti(L, -2, i + 1);
  });
  lua.lua_setglobal(L, to_luastring("__names"));
  const buf = to_luastring(dump);
  let status = lauxlib.luaL_loadbuffer(L, buf, buf.length, to_luastring("=dump"));
  if (status === lua.LUA_OK) status = lua.lua_pcall(L, 0, 1, 0);
  if (status !== lua.LUA_OK) {
    throw new Error("Locale-Dateien lassen sich nicht laden: " + to_jsstring(lua.lua_tostring(L, -1)));
  }
  const text = to_jsstring(lua.lua_tostring(L, -1));
  const texts = {};
  for (const row of text.split("\n")) {
    if (!row) continue;
    const [lang, key, kind, ...rest] = row.split("\t");
    (texts[lang] ||= {})[key] = { kind, value: rest.join("\t") };
  }
  // Reihenfolge der deutschen Tabelle (Lua-Tabellen kennen keine), für die Listen fehlender Schlüssel
  const src = sources[0];
  const deBlock = src.slice(src.indexOf("local de = {"), src.indexOf("local en = {"));
  texts.__order = [...deBlock.matchAll(/^ {2}([A-Za-z_]\w*) = /gm)].map((m) => m[1]);
  return texts;
}

const placeholders = (s) => (s.match(/%[-+ #0]*\d*(?:\.\d+)?[sdfxXcgeEGi%]|\{\d+\}/g) || []).filter((p) => p !== "%%");
// Steuercodes des Spiels und Zeilenumbruch, in der Reihenfolge ihres Auftretens
const CODE_RE = /\|c[0-9a-fA-F]{8}|\|r|\|n|\|H[^|]*\|h|\|h|\|T[^|]*\|t|\|A[^|]*\|a|\\n/g;
const codes = (s) => s.match(CODE_RE) || [];
const barePipes = (s) => (s.replace(CODE_RE, "").replace(/\|\|/g, "").match(/\|/g) || []).length;
// Text ohne Platzhalter und Steuercodes, zum Vergleich mit dem Englischen
const plain = (s) => s.replace(CODE_RE, " ").replace(/%[-+ #0]*\d*(?:\.\d+)?[sdfxXcgeEGi%]|\{\d+\}/g, " ");

function exceptions() {
  const file = path.join(root, "tools", "locale-ausnahmen.json");
  if (!fs.existsSync(file)) return {};
  return JSON.parse(fs.readFileSync(file, "utf8"));
}

/** Prüft eine Sprache gegen de und en. Liefert { problems: [], warnings: [], missing: [] }. */
export function checkLanguage(code, texts, ex = exceptions()) {
  const problems = [];
  const warnings = [];
  const missing = [];
  const de = texts.de;
  const en = texts.en;
  const tr = texts[code] || {};
  const order = texts.__order && texts.__order.length ? texts.__order : Object.keys(de);
  let checks = 0;
  const allowed = new Set(ex[code] || []);
  for (const key of order) {
    checks++;
    if (!(key in tr)) {
      missing.push(key);
      continue;
    }
    const entry = tr[key];
    // Ausnahme: die Tausendertrennung darf nur aus einem (geschützten) Leerzeichen bestehen
    if (entry.kind !== "string" || (entry.value.trim() === "" && key !== "thousandsSeparator")) {
      problems.push(`${code}.${key} ist kein Text oder leer`);
      continue;
    }
    if (/^\[.*\]$/.test(entry.value)) problems.push(`${code}.${key} sieht aus wie ein Platzhalter in Klammern`);
    if (/TODO|FIXME|XXX/.test(entry.value)) problems.push(`${code}.${key} enthält einen Platzhalter-Text (TODO)`);
    const pd = placeholders(de[key].value).join(" ");
    const pt = placeholders(entry.value).join(" ");
    if (pd !== pt) problems.push(`${code}.${key}: Platzhalter (${pt || "keine"}) passen nicht zum Deutschen (${pd || "keine"})`);
    const cd = codes(de[key].value).join(" ");
    const ct = codes(entry.value).join(" ");
    if (cd !== ct) problems.push(`${code}.${key}: Steuercodes (${ct || "keine"}) passen nicht zum Deutschen (${cd || "keine"})`);
    if (barePipes(entry.value) !== barePipes(de[key].value)) problems.push(`${code}.${key}: einzelnes "|" (anders als im Deutschen)`);
    if (code !== "de" && code !== "en" && key in en) {
      if (entry.value === en[key].value && de[key].value !== en[key].value && !allowed.has(key) && !/^facName\d+$/.test(key)) {
        const words = (plain(entry.value).match(/[\p{L}]{3,}/gu) || []).filter((w) => !NAMES.has(w));
        if (words.length > 0) problems.push(`${code}.${key}: noch wortgleich Englisch ("${entry.value.slice(0, 60)}")`);
      }
      const len = [...entry.value].length;
      const ref = Math.max([...de[key].value].length, [...en[key].value].length);
      if (len > 24 && len > ref * 1.5) warnings.push(`${code}.${key}: ${len} Zeichen, Deutsch/Englisch höchstens ${ref}`);
    }
  }
  for (const key of Object.keys(tr)) {
    checks++;
    if (!(key in de)) problems.push(`${code}.${key} gibt es im Deutschen nicht`);
  }
  return { problems, warnings, missing, checks };
}

function report(code, texts, all) {
  const { problems, warnings, missing } = checkLanguage(code, texts);
  const total = Object.keys(texts.de).length;
  const have = texts[code] ? Object.keys(texts[code]).length : 0;
  const cut = (list) => (all ? list : list.slice(0, 60));
  console.log(`check-locale ${code}: ${have} von ${total} Texten da, ${missing.length} fehlen, ${problems.length} Probleme, ${warnings.length} Längen-Warnungen`);
  if (missing.length) {
    console.log("Fehlende Schlüssel (Reihenfolge der deutschen Tabelle), mit dem deutschen Text:");
    for (const key of cut(missing)) console.log(`  ${key} = ${texts.de[key].value.slice(0, 90)}`);
    if (!all && missing.length > 60) console.log(`  ... und ${missing.length - 60} weitere (--alle zeigt sie alle)`);
  }
  for (const p of cut(problems)) console.log("  Problem: " + p);
  if (!all && problems.length > 60) console.log(`  ... und ${problems.length - 60} weitere Probleme`);
  for (const w of cut(warnings)) console.log("  Warnung: " + w);
  return missing.length + problems.length;
}

function main() {
  const args = process.argv.slice(2);
  const all = args.includes("--alle");
  const only = args.find((a) => !a.startsWith("--"));
  const texts = loadTexts();
  if (only) {
    if (!ALL.includes(only)) {
      console.error(`check-locale: unbekannte Sprache "${only}" (erlaubt: ${ALL.join(", ")})`);
      process.exit(2);
    }
    process.exit(report(only, texts, all) > 0 ? 1 : 0);
  }

  const problems = [];
  let checks = 0;
  const fail = (msg) => problems.push(msg);

  // Die Sprachdateien in der .toc und auf der Platte müssen übereinstimmen
  const toc = fs.readFileSync(path.join(root, "GoalHub", "GoalHub.toc"), "utf8");
  const tocLocale = [...toc.matchAll(/^Locale[\\/]([A-Za-z]+\.lua)\s*$/gm)].map((m) => m[1]);
  const onDisk = fs.existsSync(path.join(root, "GoalHub", "Locale")) ? fs.readdirSync(path.join(root, "GoalHub", "Locale")).filter((f) => f.endsWith(".lua")) : [];
  checks++;
  if (JSON.stringify([...tocLocale].sort()) !== JSON.stringify([...onDisk].sort())) {
    fail(`Sprachdateien: .toc (${tocLocale.join(", ") || "keine"}) und Ordner Locale (${onDisk.join(", ") || "leer"}) passen nicht zusammen`);
  }
  const languages = ["de", "en", ...NEW_LANGS.filter((c) => onDisk.includes(FILES[c]))];

  const deKeys = Object.keys(texts.de);
  const enKeys = Object.keys(texts.en);

  for (const key of deKeys) {
    checks++;
    if (!(key in texts.en)) fail(`Schlüssel "${key}" fehlt in en`);
  }
  for (const key of enKeys) {
    checks++;
    if (!(key in texts.de)) fail(`Schlüssel "${key}" fehlt in de`);
  }
  for (const lang of ["de", "en"]) {
    for (const [key, entry] of Object.entries(texts[lang])) {
      checks++;
      if (entry.kind !== "string" || entry.value.trim() === "") fail(`${lang}.${key} ist kein Text oder leer`);
      if (/^\[.*\]$/.test(entry.value)) fail(`${lang}.${key} sieht aus wie ein Platzhalter in Klammern`);
    }
  }
  for (const key of deKeys) {
    if (!(key in texts.en)) continue;
    checks++;
    const a = placeholders(texts.de[key].value).join(" ");
    const b = placeholders(texts.en[key].value).join(" ");
    if (a !== b) fail(`Schlüssel "${key}": Platzhalter in de (${a || "keine"}) und en (${b || "keine"}) passen nicht zusammen`);
    const ca = codes(texts.de[key].value).join(" ");
    const cb = codes(texts.en[key].value).join(" ");
    if (ca !== cb) fail(`Schlüssel "${key}": Steuercodes in de (${ca || "keine"}) und en (${cb || "keine"}) passen nicht zusammen`);
  }

  // Die neuen Sprachen
  let warned = 0;
  const ex = exceptions();
  for (const code of languages.filter((c) => NEW_LANGS.includes(c))) {
    const r = checkLanguage(code, texts, ex);
    checks += r.checks;
    for (const key of r.missing) fail(`${code}: Schlüssel "${key}" fehlt`);
    for (const p of r.problems) fail(p);
    warned += r.warnings.length;
  }

  // Benutzung im Code
  const used = new Set();
  const literal = new Set();
  for (const file of luaFiles()) {
    if (path.basename(path.dirname(file)) === "Locale" || path.basename(file) === "Locale.lua") continue;
    const rel = path.relative(root, file);
    const code = stripLua(fs.readFileSync(file, "utf8"), { keepStrings: true });
    for (const m of code.matchAll(/\bL\s*\.\s*([A-Za-z_]\w*)/g)) {
      used.add(m[1]);
      checks++;
      if (!(m[1] in texts.de)) fail(`${rel}: L.${m[1]} existiert nicht in Locale.lua`);
    }
    for (const m of code.matchAll(/\bL\s*\[\s*["']([^"']+)["']\s*\]/g)) {
      used.add(m[1]);
      checks++;
      if (!(m[1] in texts.de)) fail(`${rel}: L["${m[1]}"] existiert nicht in Locale.lua`);
    }
    // Diagnose.lua baut den Fehlerbericht mit E (immer Englisch): E.bugXyz
    for (const m of code.matchAll(/\bE\s*\.\s*(bug[A-Za-z_]\w*)/g)) {
      used.add(m[1]);
      checks++;
      if (!(m[1] in texts.en)) fail(`${rel}: E.${m[1]} existiert nicht in Locale.lua`);
    }
    // Schlüssel, die als Text im Code stehen (z. B. titleKey = "ruleGearTitle")
    for (const m of code.matchAll(/["']([A-Za-z_]\w*)["']/g)) literal.add(m[1]);
  }
  for (const key of deKeys) {
    checks++;
    if (!used.has(key) && !literal.has(key)) fail(`Schlüssel "${key}" wird im Code nirgends benutzt`);
  }

  if (problems.length > 0) {
    for (const p of problems.slice(0, 200)) console.error("check-locale: " + p);
    if (problems.length > 200) console.error(`check-locale: ... und ${problems.length - 200} weitere`);
    console.error(`check-locale: ${problems.length} Probleme`);
    process.exit(1);
  }
  const counts = languages.map((c) => `${c} ${Object.keys(texts[c]).length}`).join(", ");
  console.log(`check-locale: ${checks} Prüfpunkte, Sprachen: ${counts}, alles passt` + (warned ? ` (${warned} Längen-Warnungen, mit "node tools/check-locale.mjs <code>" ansehen)` : ""));
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main();
