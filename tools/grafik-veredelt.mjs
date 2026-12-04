// Erzeugt die eigenen Grafiken des Aussehens "Veredelt": die Raute der Häkchen (aus und an).
// Selbst gezeichnet (nur Rechnen, keine Vorlage, keine Spielgrafik, keine Pakete). Aufruf: node tools/grafik-veredelt.mjs
import { writeFileSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const SIZE = 32; // Zweierpotenz, wie es das Spiel für TGA braucht
const SAMPLES = 4; // je Bildpunkt 4 x 4 Proben für glatte Kanten
const ziel = join(dirname(fileURLToPath(import.meta.url)), "..", "GoalHub", "Media");

const hex = (s) => [0, 2, 4].map((i) => parseInt(s.slice(i, i + 2), 16));

// Ringe von außen nach innen: [äußerer Abstand vom Mittelpunkt (Raute: |x|+|y|), Farbe]
const RAUTEN = {
  "raute-aus": [[15.5, hex("6b4f1d")], [12.2, hex("f4ead0")]],
  "raute-an": [[15.5, hex("6b4f1d")], [12.2, hex("f0cd6e")], [9.2, hex("9c2f1f")]],
};

function farbe(ringe, dx, dy) {
  const abstand = Math.abs(dx) + Math.abs(dy);
  let treffer = null;
  for (const [grenze, rgb] of ringe) {
    if (abstand <= grenze) treffer = rgb;
  }
  return treffer;
}

function tga(ringe) {
  const kopf = Buffer.alloc(18);
  kopf[2] = 2; // unkomprimiert, Echtfarbe
  kopf.writeUInt16LE(SIZE, 12);
  kopf.writeUInt16LE(SIZE, 14);
  kopf[16] = 32;
  kopf[17] = 0x28; // 8 Bit Deckkraft, erste Zeile oben
  const daten = Buffer.alloc(SIZE * SIZE * 4);
  for (let y = 0; y < SIZE; y++) {
    for (let x = 0; x < SIZE; x++) {
      const summe = [0, 0, 0];
      let treffer = 0;
      for (let sy = 0; sy < SAMPLES; sy++) {
        for (let sx = 0; sx < SAMPLES; sx++) {
          const rgb = farbe(ringe, x + (sx + 0.5) / SAMPLES - SIZE / 2, y + (sy + 0.5) / SAMPLES - SIZE / 2);
          if (rgb) {
            treffer++;
            for (let k = 0; k < 3; k++) summe[k] += rgb[k];
          }
        }
      }
      const i = (y * SIZE + x) * 4;
      // am Rand die Farbe des Rands behalten, nur die Deckkraft sinkt (TGA: Blau, Grün, Rot, Deckkraft)
      const basis = treffer ? summe.map((v) => Math.round(v / treffer)) : ringe[0][1];
      daten[i] = basis[2];
      daten[i + 1] = basis[1];
      daten[i + 2] = basis[0];
      daten[i + 3] = Math.round((treffer / (SAMPLES * SAMPLES)) * 255);
    }
  }
  return Buffer.concat([kopf, daten]);
}

mkdirSync(ziel, { recursive: true });
for (const [name, ringe] of Object.entries(RAUTEN)) {
  writeFileSync(join(ziel, `${name}.tga`), tga(ringe));
  console.log(`GoalHub/Media/${name}.tga geschrieben (${SIZE} x ${SIZE})`);
}
