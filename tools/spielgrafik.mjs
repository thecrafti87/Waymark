// Echte Spielgrafik für den Spiegel (tools/render-ui.mjs) – nur lokal.
//
// Die Dateien liegen in einem Ordner AUSSERHALB des Repos (Standard <Benutzerordner>\Werkzeuge\goalhub-spielgrafik, über die Umgebungsvariable
// GOALHUB_SPIELGRAFIK änderbar): interface/**/*.png (Pfade kleingeschrieben wie im Spiel), fonts/*.ttf und atlas.json. Sie gehören Blizzard:
// nichts davon kommt ins Repo, ins Paket oder in die HTML-Dateien. Die Seiten verweisen nur per file:///-Adresse auf den Ordner.
//
// Dieses Modul liefert:
//   gfx.active                    gibt es den Ordner (und ist der Schalter --ohne-spielgrafik nicht gesetzt)?
//   gfx.fontFaceCss()             @font-face-Regeln (file:///) für die Schriften, die es gibt
//   gfx.fontFamily(pfad)          CSS-Schriftfamilie für einen Schriftpfad des Spiels (oder null: dann der Ersatz)
//   gfx.measure(pfad, text, größe) echte Breite eines Textes in Punkt, aus den Tabellen head, hhea, hmtx und cmap der TTF-Datei
//   gfx.wrapLines(pfad, text, größe, breite) Zeilenzahl bei Umbruch an Leerzeichen
//   gfx.textureCss(...)           Ersatz für SetTexture("Interface\\...") mit Ausschnitt (TexCoord), Farbe (Vertexfarbe)
//   gfx.atlasHtml(...)            Ersatz für SetAtlas(name) mit Ausschnitt aus atlas.json, Kacheln für Kanten
//   gfx.missing                   was gesucht wurde und fehlte (für die Liste am Ende)
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

export const DEFAULT_DIR = path.join(os.homedir(), "Werkzeuge", "goalhub-spielgrafik");

// Die Schriften des Spiels: Dateiname ohne Endung (klein) -> Familienname im CSS
const FONT_FILES = ["frizqt__", "arialn", "morpheus", "skurri", "frizqt___cyr", "morpheus_cyr", "skurri_cyr"];

const num = (v) => Math.round(v * 100) / 100;

// ---------------------------------------------------------------------------
// TTF lesen: nur das, was für Vorschubbreiten nötig ist (head, hhea, hmtx, cmap Format 4 und 12)
// ---------------------------------------------------------------------------

export function readFont(file) {
  const buf = fs.readFileSync(file);
  const u16 = (o) => buf.readUInt16BE(o);
  const i16 = (o) => buf.readInt16BE(o);
  const u32 = (o) => buf.readUInt32BE(o);
  const tables = {};
  const count = u16(4);
  for (let i = 0; i < count; i++) {
    const o = 12 + i * 16;
    tables[buf.toString("latin1", o, o + 4)] = { offset: u32(o + 8), length: u32(o + 12) };
  }
  for (const need of ["head", "hhea", "hmtx", "cmap"]) if (!tables[need]) throw new Error(`${file}: Tabelle ${need} fehlt`);
  const unitsPerEm = u16(tables.head.offset + 18);
  const hMetrics = u16(tables.hhea.offset + 34);
  const hmtx = tables.hmtx.offset;
  const advance = (gid) => u16(hmtx + 4 * Math.min(gid, hMetrics - 1));
  // cmap: ein Unicode-Teil (Plattform 3/10, 3/1 oder 0/x) bevorzugen
  const cmap = tables.cmap.offset;
  const subtables = [];
  for (let i = 0; i < u16(cmap + 2); i++) subtables.push({ platform: u16(cmap + 4 + i * 8), encoding: u16(cmap + 6 + i * 8), offset: cmap + u32(cmap + 8 + i * 8) });
  const pick = subtables.find((s) => s.platform === 3 && s.encoding === 10) || subtables.find((s) => s.platform === 3 && s.encoding === 1) || subtables.find((s) => s.platform === 0) || subtables[0];
  const format = u16(pick.offset);
  let glyphOf;
  if (format === 4) {
    const segX2 = u16(pick.offset + 6);
    const seg = segX2 / 2;
    const endO = pick.offset + 14;
    const startO = endO + segX2 + 2;
    const deltaO = startO + segX2;
    const rangeO = deltaO + segX2;
    glyphOf = (cp) => {
      if (cp > 0xffff) return 0;
      for (let i = 0; i < seg; i++) {
        if (cp <= u16(endO + 2 * i)) {
          const start = u16(startO + 2 * i);
          if (cp < start) return 0;
          const range = u16(rangeO + 2 * i);
          if (range === 0) return (cp + i16(deltaO + 2 * i)) & 0xffff;
          const g = u16(rangeO + 2 * i + range + 2 * (cp - start));
          return g === 0 ? 0 : (g + i16(deltaO + 2 * i)) & 0xffff;
        }
      }
      return 0;
    };
  } else if (format === 12) {
    const groups = u32(pick.offset + 12);
    glyphOf = (cp) => {
      for (let i = 0; i < groups; i++) {
        const o = pick.offset + 16 + i * 12;
        if (cp >= u32(o) && cp <= u32(o + 4)) return u32(o + 8) + (cp - u32(o));
      }
      return 0;
    };
  } else {
    throw new Error(`${file}: cmap-Format ${format} wird nicht gelesen`);
  }
  const cache = new Map();
  return {
    unitsPerEm,
    // Vorschubbreite eines Zeichens in Schrifteinheiten (fehlt es, die des Platzhalterzeichens 0)
    advance(cp) {
      let w = cache.get(cp);
      if (w === undefined) {
        w = advance(glyphOf(cp));
        cache.set(cp, w);
      }
      return w;
    },
  };
}

// ---------------------------------------------------------------------------

function walk(dir, base, out) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, base, out);
    else out.add(path.relative(base, full).replace(/\\/g, "/").toLowerCase());
  }
}

const fileUrl = (dir, rel) => "file:///" + path.join(dir, rel).replace(/\\/g, "/").split("/").map((s, i) => (i === 0 ? s : encodeURIComponent(s))).join("/");

export function createGfx({ dir, enabled }) {
  const gfx = { active: false, dir, missing: new Set(), used: 0, filters: new Map() };
  if (!enabled || !dir || !fs.existsSync(dir)) return gfx;
  let atlas = {};
  try {
    atlas = JSON.parse(fs.readFileSync(path.join(dir, "atlas.json"), "utf8"));
  } catch {
    // ohne atlas.json bleiben nur Dateien und Schriften
  }
  const files = new Set();
  if (fs.existsSync(path.join(dir, "interface"))) walk(path.join(dir, "interface"), dir, files);
  const fonts = new Map();
  for (const name of FONT_FILES) {
    const file = path.join(dir, "fonts", name + ".ttf");
    if (!fs.existsSync(file)) continue;
    try {
      fonts.set(name, { family: `WoW ${name}`, url: fileUrl(dir, "fonts/" + name + ".ttf"), reader: readFont(file) });
    } catch (error) {
      console.log(`  Schrift ${name}.ttf nicht lesbar: ${error.message}`);
    }
  }
  gfx.active = files.size > 0 || fonts.size > 0;
  gfx.fileCount = files.size;
  gfx.fontCount = fonts.size;
  gfx.atlasCount = Object.keys(atlas).length;

  const fontOf = (p) => {
    const base = String(p || "FRIZQT__").split(/[\\/]/).pop().replace(/\.ttf$/i, "").toLowerCase();
    return fonts.get(base) || null;
  };

  gfx.fontFaceCss = () =>
    [...fonts.values()].map((f) => `@font-face{font-family:"${f.family}";src:url("${f.url}") format("truetype")}`).join("\n");

  gfx.fontFamily = (p, fallback) => {
    const f = fontOf(p);
    return f ? `'${f.family}',${fallback}` : null;
  };

  // Größe eines Atlas in UI-Punkten: Ausschnitte mit "-2x" im Namen sind doppelt aufgelöst (am Screenshot geprüft: Ecke oben links = 75 Punkt)
  const logical = (a) => {
    const f = /-2x$/i.test(a.member || "") ? 0.5 : 1;
    return { w: (a.w || a.r - a.l) * f, h: (a.h || a.b - a.t) * f };
  };
  gfx.atlasSizes = () => Object.fromEntries(Object.entries(atlas).map(([name, a]) => [name, logical(a)]));

  // Das Spiel rundet Schriften auf ganze Bildpunkte (mit den Hinting-Tabellen) und schreibt dadurch etwas größer als die reine TTF-Rechnung.
  // Die Faktoren sind an Screenshots der Fassung 0.17.2 geeicht (UI-Skalierung 1,2): [Schriftgröße im Addon, Faktor], dazwischen die nächste.
  const GAME_SCALE = {
    arialn: [[10, 1.03], [11, 1.03], [12, 1.065], [13, 1.1], [14, 1.07], [17, 1.05]],
    frizqt__: [[10, 1.05], [11, 1.05], [13, 1.08], [17, 1.06]],
    morpheus: [[16, 1.04]],
  };
  gfx.sizeFactor = (p, size) => {
    const base = String(p || "FRIZQT__").split(/[\\/]/).pop().replace(/\.ttf$/i, "").toLowerCase().replace(/_cyr$|___cyr$/, "");
    const table = GAME_SCALE[base === "frizqt" ? "frizqt__" : base];
    if (!table || !fontOf(p)) return 1;
    let best = table[0];
    for (const row of table) if (Math.abs(row[0] - size) < Math.abs(best[0] - size)) best = row;
    return best[1];
  };

  // Breite eines Textes (eine Zeile) in Punkt; factor aus sizeFactor (size selbst ist schon mit der Frame-Skalierung verrechnet)
  gfx.measure = (p, text, size, factor = gfx.sizeFactor(p, size)) => {
    const f = fontOf(p);
    if (!f) return null;
    let units = 0;
    for (const ch of String(text)) units += f.reader.advance(ch.codePointAt(0));
    return (units * size * factor) / f.reader.unitsPerEm;
  };

  // Zeilen eines Textes bei Umbruch an Leerzeichen auf die Breite; null, wenn die Schrift fehlt
  gfx.wrapLines = (p, text, size, width, factor = gfx.sizeFactor(p, size)) => {
    const space = gfx.measure(p, " ", size, factor);
    if (space == null) return null;
    let lines = 1;
    let used = 0;
    for (const word of String(text).split(" ")) {
      const w = gfx.measure(p, word, size, factor);
      if (used > 0 && used + space + w > width) {
        lines++;
        used = w;
      } else {
        used = used > 0 ? used + space + w : w;
      }
    }
    return lines;
  };

  // Eine Datei des Spiels per Pfad ("Interface\\Icons\\INV_Misc_Coin_01", mit oder ohne .blp/.tga) -> relativer Pfad der PNG oder null
  const fileFor = (p) => {
    const rel = String(p).replace(/\\/g, "/").replace(/\.(blp|tga|png)$/i, "").toLowerCase() + ".png";
    return files.has(rel) ? rel : null;
  };

  const tintId = (c) => {
    const key = c.map((v) => num(v)).join(",");
    if (!gfx.filters.has(key)) gfx.filters.set(key, `gt${gfx.filters.size + 1}`);
    return gfx.filters.get(key);
  };
  const isWhite = (c) => !c || (c[0] > 0.995 && c[1] > 0.995 && c[2] > 0.995 && (c[3] ?? 1) > 0.995);

  // SVG-Filter für die Vertexfarben (multipliziert Rot, Grün, Blau und Deckkraft), am Anfang der Seite einzufügen
  gfx.defsHtml = () => {
    if (gfx.filters.size === 0) return "";
    const items = [...gfx.filters].map(([key, id]) => {
      const [r, g, b, a = 1] = key.split(",").map(Number);
      return `<filter id="${id}" color-interpolation-filters="sRGB"><feColorMatrix type="matrix" values="${r} 0 0 0 0  0 ${g} 0 0 0  0 0 ${b} 0 0  0 0 0 ${a} 0"/></filter>`;
    });
    return `<svg width="0" height="0" style="position:absolute" aria-hidden="true"><defs>${items.join("")}</defs></svg>`;
  };

  // Ausschnitt aus Texturkoordinaten: { l, r, t, b, flipH, flipV } in 0..1 oder null (ganzes Bild)
  const cropOf = (tc) => {
    if (!Array.isArray(tc) || tc.length < 4) return null;
    let l, r, t, b, flipH, flipV;
    if (tc.length >= 8) {
      const [ulx, uly, llx, lly, urx, ury, lrx, lry] = tc;
      l = Math.min(ulx, llx, urx, lrx);
      r = Math.max(ulx, llx, urx, lrx);
      t = Math.min(uly, lly, ury, lry);
      b = Math.max(uly, lly, ury, lry);
      flipH = ulx > urx;
      flipV = uly > lly;
    } else {
      [l, r, t, b] = tc;
      flipH = l > r;
      flipV = t > b;
      [l, r] = [Math.min(l, r), Math.max(l, r)];
      [t, b] = [Math.min(t, b), Math.max(t, b)];
    }
    if (r - l <= 0 || b - t <= 0) return null;
    return { l, r, t, b, flipH, flipV };
  };

  const flipCss = (crop) => {
    const parts = [];
    if (crop?.flipH) parts.push("scaleX(-1)");
    if (crop?.flipV) parts.push("scaleY(-1)");
    return parts.length ? `;transform:${parts.join(" ")}` : "";
  };

  // SetTexture("Interface\\...") -> { css } oder null (dann bleibt der Ersatz; der Pfad steht in gfx.missing)
  gfx.textureCss = (texture, texCoord, vertex, rect, desat) => {
    if (typeof texture !== "string") {
      gfx.missing.add(`Datei-Nummer ${texture}`);
      return null;
    }
    const rel = fileFor(texture);
    if (!rel) {
      // Prüfstücke des Probelaufs (Mock_...) und das Porträt des Spielers (gerendertes 3D-Bild) sind keine Dateien: nicht melden
      if (!/Mock_|^Portrait:/i.test(texture)) gfx.missing.add(texture.replace(/\\/g, "/"));
      return null;
    }
    gfx.used++;
    const crop = cropOf(texCoord);
    let css = `background-image:url('${fileUrl(dir, rel)}');background-repeat:no-repeat`;
    if (crop) {
      const bw = rect.w / (crop.r - crop.l);
      const bh = rect.h / (crop.b - crop.t);
      css += `;background-size:${num(bw)}px ${num(bh)}px;background-position:${num(-crop.l * bw)}px ${num(-crop.t * bh)}px${flipCss(crop)}`;
    } else {
      css += ";background-size:100% 100%";
    }
    const filters = [];
    if (desat) filters.push("grayscale(1)");
    if (!isWhite(vertex)) filters.push(`url(#${tintId(vertex)})`);
    if (filters.length) css += `;filter:${filters.join(" ")}`;
    return { css };
  };

  // SetAtlas(name) -> { css, inner } oder null. Ausschnitt aus dem Atlas-Bild (atlas.json); Kanten (Flags 4 = waagrecht, 2 = senkrecht) werden gekachelt:
  // die Kachel hat die Spielgröße des Atlas in der Kachelrichtung, in der anderen die Größe des Elements.
  gfx.atlasHtml = (name, texCoord, vertex, rect, es, desat) => {
    const a = atlas[name];
    if (!a || !a.png || !files.has(String(a.png).toLowerCase())) {
      gfx.missing.add(`Atlas ${name}`);
      return null;
    }
    gfx.used++;
    const url = fileUrl(dir, a.png);
    const cw = a.r - a.l;
    const ch = a.b - a.t;
    const crop = cropOf(texCoord);
    const piece = (w, h) => {
      const sx = w / cw;
      const sy = h / ch;
      return `background-image:url('${url}');background-repeat:no-repeat;background-size:${num(a.aw * sx)}px ${num(a.ah * sy)}px;background-position:${num(-a.l * sx)}px ${num(-a.t * sy)}px`;
    };
    let css = "";
    let inner = "";
    const mirroredPart = crop && (crop.flipH || crop.flipV); // gespiegelte Teile streckt das Spiel (kein Kacheln, siehe Skin.lua)
    if ((a.flags & 4) && rect.w > 0 && !mirroredPart) {
      // waagrecht gekachelt
      const tile = Math.max(1, logical(a).w * es);
      const n = Math.ceil(rect.w / tile);
      css = "overflow:hidden";
      for (let i = 0; i < n; i++) inner += `<i style="position:absolute;left:${num(i * tile)}px;top:0;width:${num(tile + 0.6)}px;height:100%;${piece(tile, rect.h)}"></i>`;
    } else if ((a.flags & 2) && rect.h > 0 && !mirroredPart) {
      const tile = Math.max(1, logical(a).h * es);
      const n = Math.ceil(rect.h / tile);
      css = "overflow:hidden";
      for (let i = 0; i < n; i++) inner += `<i style="position:absolute;top:${num(i * tile)}px;left:0;height:${num(tile + 0.6)}px;width:100%;${piece(rect.w, tile)}"></i>`;
    } else {
      css = piece(rect.w, rect.h);
    }
    const filters = [];
    // Die Metallrahmen sind im Spiel (Forever) bronzefarben, die exportierten Bilder grau: an den Screenshot angeglichen
    if (/Metal/i.test(name)) filters.push(/EdgeTop|Corner.*Top/i.test(name) ? "sepia(.9) saturate(1.8) brightness(.8)" : "sepia(.85) saturate(1.7) brightness(.95)");
    if (desat) filters.push("grayscale(1)");
    if (!isWhite(vertex)) filters.push(`url(#${tintId(vertex)})`);
    if (filters.length) css += `;filter:${filters.join(" ")}`;
    // gespiegelte Teile (SetTexCoord nach SetAtlas, wie bei den fünf fehlenden Namen des schlichten Rahmens): umdrehen
    css += flipCss(crop);
    return { css, inner };
  };

  gfx.footer = () =>
    `Echte Spielgrafik aktiv: ${gfx.fileCount} Bilddateien, ${gfx.atlasCount} Atlanten und ${gfx.fontCount} Schriften aus dem lokalen Ordner (nicht im Repo; die Seiten verweisen nur per file:///). Was dort fehlt, bleibt Ersatz.`;
  return gfx;
}
