// Prüft die Übersetzungen: gleiche Schlüssel in de und en, gleiche Platzhalter,
// jeder im Code benutzte Schlüssel existiert, kein Schlüssel bleibt ungenutzt.
import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";
import fengari from "fengari";
import { root, luaFiles, stripLua } from "./check-lua51.mjs";

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;

/** Lädt Locale.lua in einer eigenen Lua-Umgebung und liest ns.texts.de / ns.texts.en aus. */
function loadTexts() {
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);
  const file = path.join(root, "GoalHub", "Locale.lua");
  const src = fs.readFileSync(file, "utf8");
  const dump = `
    local ns = {}
    local chunk = assert(load(__src, "@GoalHub/Locale.lua"))
    chunk("GoalHub", ns)
    local out = {}
    for _, lang in ipairs({ "de", "en" }) do
      for key, value in pairs(ns.texts[lang]) do
        out[#out + 1] = lang .. "\\t" .. tostring(key) .. "\\t" .. type(value) .. "\\t" .. tostring(value):gsub("\\n", "\\\\n")
      end
    end
    return table.concat(out, "\\n")
  `;
  lua.lua_pushstring(L, to_luastring(src));
  lua.lua_setglobal(L, to_luastring("__src"));
  const buf = to_luastring(dump);
  let status = lauxlib.luaL_loadbuffer(L, buf, buf.length, to_luastring("=dump"));
  if (status === lua.LUA_OK) status = lua.lua_pcall(L, 0, 1, 0);
  if (status !== lua.LUA_OK) {
    throw new Error("Locale.lua lässt sich nicht laden: " + to_jsstring(lua.lua_tostring(L, -1)));
  }
  const text = to_jsstring(lua.lua_tostring(L, -1));
  const texts = { de: {}, en: {} };
  for (const row of text.split("\n")) {
    const [lang, key, kind, ...rest] = row.split("\t");
    texts[lang][key] = { kind, value: rest.join("\t") };
  }
  return texts;
}

const placeholders = (s) => (s.match(/%[-+ #0]*\d*(?:\.\d+)?[sdfxXcgeEGi%]/g) || []).filter((p) => p !== "%%");

function main() {
  const problems = [];
  let checks = 0;
  const fail = (msg) => problems.push(msg);

  const texts = loadTexts();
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
  }

  // Benutzung im Code
  const used = new Set();
  const literal = new Set();
  for (const file of luaFiles()) {
    if (path.basename(file) === "Locale.lua") continue;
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
    // Schlüssel, die als Text im Code stehen (z. B. titleKey = "ruleGearTitle")
    for (const m of code.matchAll(/["']([A-Za-z_]\w*)["']/g)) literal.add(m[1]);
  }
  for (const key of deKeys) {
    checks++;
    if (!used.has(key) && !literal.has(key)) fail(`Schlüssel "${key}" wird im Code nirgends benutzt`);
  }

  if (problems.length > 0) {
    for (const p of problems) console.error("check-locale: " + p);
    console.error(`check-locale: ${problems.length} Probleme`);
    process.exit(1);
  }
  console.log(`check-locale: ${checks} Prüfpunkte, ${deKeys.length} Texte in Deutsch und Englisch, alles passt`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main();
