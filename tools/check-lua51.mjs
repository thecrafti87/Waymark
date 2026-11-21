// Prüft, dass in GoalHub/**/*.lua nur Lua-5.1-Sprachumfang vorkommt.
// Kommentare und Zeichenketten werden vorher ausgeblendet, damit nur echter Code geprüft wird.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
export const root = path.resolve(here, "..");

/**
 * Blendet Kommentare (und, wenn keepStrings falsch ist, auch Zeichenketten) aus.
 * Zeilenumbrüche bleiben erhalten, damit Zeilennummern stimmen.
 */
export function stripLua(src, { keepStrings = false } = {}) {
  let out = "";
  let i = 0;
  const n = src.length;
  const blank = (text) => text.replace(/[^\n]/g, " ");
  // Lange Klammer: [[ ... ]] oder [==[ ... ]==]. Liefert Ende (Index nach der schließenden Klammer) oder -1.
  const longBracketEnd = (start) => {
    const m = /^\[(=*)\[/.exec(src.slice(start, start + 40));
    if (!m) return null;
    const close = "]" + m[1] + "]";
    const end = src.indexOf(close, start + m[0].length);
    return { open: m[0].length, end: end === -1 ? n : end + close.length };
  };
  while (i < n) {
    const c = src[i];
    if (c === "-" && src[i + 1] === "-") {
      const lb = src[i + 2] === "[" ? longBracketEnd(i + 2) : null;
      if (lb) {
        out += blank(src.slice(i, lb.end));
        i = lb.end;
      } else {
        let end = src.indexOf("\n", i);
        if (end === -1) end = n;
        out += blank(src.slice(i, end));
        i = end;
      }
    } else if (c === '"' || c === "'") {
      let j = i + 1;
      while (j < n && src[j] !== c && src[j] !== "\n") {
        if (src[j] === "\\") j++;
        j++;
      }
      const end = Math.min(j + 1, n);
      const piece = src.slice(i, end);
      out += keepStrings ? piece : c + blank(piece.slice(1, -1)) + (piece.endsWith(c) && piece.length > 1 ? c : "");
      i = end;
    } else if (c === "[" && (src[i + 1] === "[" || src[i + 1] === "=")) {
      const lb = longBracketEnd(i);
      if (lb) {
        const piece = src.slice(i, lb.end);
        out += keepStrings ? piece : blank(piece);
        i = lb.end;
      } else {
        out += c;
        i++;
      }
    } else {
      out += c;
      i++;
    }
  }
  return out;
}

export function luaFiles(dir = path.join(root, "GoalHub")) {
  const result = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) result.push(...luaFiles(full));
    else if (entry.name.endsWith(".lua")) result.push(full);
  }
  return result.sort();
}

// Verbotener Sprachumfang: [Muster, Erklärung]
const RULES = [
  [/\bgoto\b/, "goto gibt es in Lua 5.1 nicht"],
  [/::\s*[A-Za-z_]\w*\s*::/, "Marken (::name::) gibt es in Lua 5.1 nicht"],
  [/\/\//, "// (Ganzzahl-Division) gibt es in Lua 5.1 nicht"],
  [/&/, "& (Bit-Operator) gibt es in Lua 5.1 nicht"],
  [/\|/, "| (Bit-Operator) gibt es in Lua 5.1 nicht"],
  [/<</, "<< (Bit-Operator) gibt es in Lua 5.1 nicht"],
  [/>>/, ">> (Bit-Operator) gibt es in Lua 5.1 nicht"],
  [/~(?!=)/, "~ (Bit-Operator) gibt es in Lua 5.1 nicht (nur ~= ist erlaubt)"],
  [/<\s*(const|close)\s*>/, "Attribute <const>/<close> gibt es in Lua 5.1 nicht"],
  [/\btable\s*\.\s*(unpack|pack|move)\b/, "table.unpack/pack/move gibt es in Lua 5.1 nicht (unpack ist global)"],
  [/\bmath\s*\.\s*(type|tointeger|ult)\b/, "math.type/tointeger/ult gibt es in Lua 5.1 nicht"],
  [/\bstring\s*\.\s*(pack|unpack|packsize)\b/, "string.pack/unpack gibt es in Lua 5.1 nicht"],
  [/\butf8\b/, "utf8 gibt es in Lua 5.1 nicht"],
  [/\bbit32\b/, "bit32 gibt es in Lua 5.1 nicht"],
  [/\b(os|io|debug|package)\s*\./, "os/io/debug/package gibt es im Spiel nicht"],
  [/\brequire\s*\(/, "require gibt es im Spiel nicht"],
];

export function checkSource(src) {
  const problems = [];
  const code = stripLua(src);
  const lines = code.split("\n");
  lines.forEach((line, index) => {
    for (const [pattern, why] of RULES) {
      if (pattern.test(line)) problems.push({ line: index + 1, why });
    }
  });
  return problems;
}

function main() {
  const files = luaFiles();
  let problems = 0;
  for (const file of files) {
    const src = fs.readFileSync(file, "utf8");
    const rel = path.relative(root, file);
    if (src.charCodeAt(0) === 0xfeff) {
      console.error(`${rel}: Datei beginnt mit einer BOM (soll UTF-8 ohne BOM sein)`);
      problems++;
    }
    if (src.includes("\r")) {
      console.error(`${rel}: enthält CR-Zeichen (Zeilenenden sollen LF sein)`);
      problems++;
    }
    for (const p of checkSource(src)) {
      console.error(`${rel}:${p.line}: ${p.why}`);
      problems++;
    }
  }
  // Bindings.xml (Tastenbelegung) wird nicht in der .toc genannt, das Spiel lädt sie über den Dateinamen: gleiche Hygiene wie bei Lua
  const bindings = path.join(root, "GoalHub", "Bindings.xml");
  if (!fs.existsSync(bindings)) {
    console.error("GoalHub/Bindings.xml fehlt (Tastenbelegung)");
    problems++;
  } else {
    const xml = fs.readFileSync(bindings, "utf8");
    if (xml.charCodeAt(0) === 0xfeff) {
      console.error("GoalHub/Bindings.xml: Datei beginnt mit einer BOM (soll UTF-8 ohne BOM sein)");
      problems++;
    }
    if (xml.includes("\r")) {
      console.error("GoalHub/Bindings.xml: enthält CR-Zeichen (Zeilenenden sollen LF sein)");
      problems++;
    }
    const opens = (xml.match(/<Binding[\s>]/g) || []).length;
    const closes = (xml.match(/<\/Binding>/g) || []).length;
    if (opens === 0 || opens !== closes || !/^\s*<Bindings>[\s\S]*<\/Bindings>\s*$/.test(xml)) {
      console.error("GoalHub/Bindings.xml: der Aufbau stimmt nicht (<Bindings> mit je zugemachten <Binding>)");
      problems++;
    }
  }
  if (problems > 0) {
    console.error(`check-lua51: ${problems} Verstöße in ${files.length} Dateien`);
    process.exit(1);
  }
  console.log(`check-lua51: ${files.length} Dateien, kein Verstoß gegen den Lua-5.1-Sprachumfang`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main();
