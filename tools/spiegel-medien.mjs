// Nur unsere nicht komprimierten 32-Bit-Texturen. Auch ohne WoW-Installation
// soll die Vorschau exakt dieselben Feldbuchgrafiken wie das Paket verwenden.
import fs from "node:fs";
import {deflateSync} from "node:zlib";

function chunk(type, data) {
  const b = Buffer.alloc(12 + data.length);
  b.writeUInt32BE(data.length);
  b.write(type,4);
  data.copy(b,8);
  let crc = ~0;
  for (const byte of b.subarray(4,b.length - 4)) {
    crc ^= byte;
    for (let k=0;k<8;k++) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
  }
  b.writeUInt32BE((~crc) >>> 0, b.length - 4);
  return b;
}

function readMedia(name) {
  const t = fs.readFileSync(new URL("../GoalHub/Media/" + name + ".tga",import.meta.url));
  const w = t.readUInt16LE(12), h = t.readUInt16LE(14);
  if (!w || !h || t[0] || t[1] || t[2] !== 2 || t[16] !== 32 || (t[17] & 0xf0) !== 32 ||
      t.length !== 18+w*h*4 || w*h>1024*1024) return null;
  const header = Buffer.alloc(13);
  header.writeUInt32BE(w); header.writeUInt32BE(h,4); header[8]=8; header[9]=6;
  const pixels = Buffer.alloc(h*(1+w*4));
  for (let y=0, j=18, n=0;y<h;y++) {
    n++; // Filtertyp 0
    for (let x=0;x<w;x++, j+=4) {
      pixels[n++]=t[j+2]; pixels[n++]=t[j+1]; pixels[n++]=t[j]; pixels[n++]=t[j+3];
    }
  }
  return Buffer.concat([Buffer.from("89504e470d0a1a0a","hex"),chunk("IHDR",header),
    chunk("IDAT",deflateSync(pixels)),chunk("IEND",Buffer.alloc(0))]).toString("base64");
}

const cache = new Map();
export function addonTexture(texture) {
  if (typeof texture === "number") return sampleItem(texture);
  if (typeof texture !== "string") return null;
  const m = /^interface\/addons\/goalhub\/media\/([a-z0-9-]+)(?:\.tga)?$/i.exec(texture.replaceAll("\\","/"));
  if (!m) return null;
  const name=m[1].toLowerCase();
  if (!cache.has(name)) {
    let png;
    try { png=readMedia(name); } catch { /* unbekanntes Motiv: gewohnte Ersatzdarstellung */ }
    cache.set(name,png ? "background:url(data:image/png;base64,"+png+") center/100% 100% no-repeat" : null);
  }
  return cache.get(name);
}

// Die sechs gezeichneten Beispielobjekte aus dem Entwurf existieren nur im Mock.
// Spielen, Paket und SavedVariables werden keine Gegenstandsnummern hinzugefügt.
const examples = new Map([
  [109006, ["#a846d4", '<path d="M6 0Q7 17 20 20Q33 15 36 0" fill="none" stroke="#e7b66c" stroke-width="3" stroke-dasharray="3 1"/><path d="M20 11l13 10-5 12-8 6-9-6-4-12Z" fill="#7c4f24" stroke="#ffe590" stroke-width="2"/><path d="M20 14l8 9-8 11-8-11Z" fill="#e1a3ff" stroke="#633981"/><path d="m20 14 1 11 7-2-8 11Z" fill="#813ade"/><path d="M20 11v9m-4-4h8" stroke="#fff5c3" stroke-width="1.5"/>']],
  [109002, ["#358bdb", '<path d="M4 22 13 7 28 4 37 15 27 33 12 36Z" fill="#8bcff3" stroke="#e3fbff" stroke-width="1.6"/><path d="M28 4 25 15 18 28 12 36 27 33 37 15Z" fill="#3f7caf"/><path d="M4 22 16 19 25 15 28 4 13 7Z" fill="#c1ebff"/><path d="M13 7 16 19 4 22 12 36 18 28 16 19 25 15 37 15 18 28 27 33" stroke="#ddf6ff" stroke-width=".8" fill="none"/><path d="m11 5 2 4 6 1-6 2-2 5-1-4-5-2 5-2Z" fill="white"/>']],
  [109001, ["#da8d43", '<path d="m3 8 7-5 6 6 9-2 5-5 7 6-6 6 1 12 6 6-8 5-7-5-8 2-7 4-6-6 6-8 1-9Z" fill="#cc8846" stroke="#fdd88b"/><path d="M6 8 17 16 15 26 10 30 20 28 30 34 27 21 30 13 23 10 16 13Z" fill="#7e4627"/><path d="m10 11 6 2 8-2 4-5M8 30l11-5 10 5M22 15l-1 5" fill="none" stroke="#efb16b" stroke-width="1.6"/>']],
  [109007, ["#d1ac7d", '<path d="M4 29 6 10 29 4 37 11 36 31 16 37Z" fill="#d2c19a" stroke="#745942"/><path d="m6 11 11 5 20-5-8-7Z" fill="#fff5d5"/><path d="M17 16v21l19-6 1-20Z" fill="#ae936d"/><path d="M5 18l12 5 19-6M5 24l12 5 19-6" fill="none" stroke="#ffeacc" stroke-width="2"/><path d="M12 7 27 13 26 34M21 5 10 12 9 31" fill="none" stroke="#7b4b28" stroke-width="3"/>']],
  [109004, ["#998871", '<path d="m2 32 6-18 7-2 6-7 16 4-5 10-3-3-1 14-8 5-2-4-5 4-2-3-3 5Z" fill="#a5a18e" stroke="#d4cdb0"/><path d="M8 14l10 3 7 5 8-12-5 18-6 1-7-4-4-3-6 6Zm8 16 1-8 3 5Zm3-21 7 2-4 3Z" fill="#595349"/>']],
  [109005, ["#4abb68", '<path d="m4 34 9-6 6-10 7 7 8 2 4 7Z" stroke="#bceea1" fill="#52975d"/><path fill="#ceffc0" d="m14 4 2 6 6 2-6 2-2 7-2-7-6-2 6-2Zm15 8 1 4 5 2-5 1-1 5-2-5-4-1 4-2ZM19 24l2 3 4 2-4 1-2 4-1-4-4-1 4-2Z"/>']],
]);
function sampleItem(texture) {
  const example = examples.get(texture);
  if (!example) return null;
  const [color, shape] = example;
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 40"><path fill="'+color+'" d="M0 0h40v40H0Z"/><path fill="#110d08" opacity=".58" d="M0 0h40v40H0Z"/>'+shape+'</svg>';
  return "background:url(data:image/svg+xml;base64,"+Buffer.from(svg).toString("base64")+") center/100% 100% no-repeat";
}
