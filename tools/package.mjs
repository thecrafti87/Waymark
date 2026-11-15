// Baut dist/Waymark/ und dist/Waymark-<Version>.zip.
// Prüft vorher, dass die Version in der .toc, in ns.version (Core.lua) und im obersten Eintrag
// von CHANGELOG.md zusammenpasst.
import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "..");
const addonDir = path.join(root, "Waymark");
const distDir = path.join(root, "dist");

function fail(message) {
  console.error("package: " + message);
  process.exit(1);
}

// Versionen lesen
const toc = fs.readFileSync(path.join(addonDir, "Waymark.toc"), "utf8");
const tocVersion = /^##\s*Version:\s*(\S+)/m.exec(toc)?.[1];
const core = fs.readFileSync(path.join(addonDir, "Core.lua"), "utf8");
const coreVersion = /ns\.version\s*=\s*"([^"]+)"/.exec(core)?.[1];
const changelog = fs.readFileSync(path.join(root, "CHANGELOG.md"), "utf8");
const changelogVersion = /^##\s+(\d+\.\d+\.\d+)/m.exec(changelog)?.[1];

if (!tocVersion) fail("In Waymark.toc steht keine Version.");
if (tocVersion !== coreVersion || tocVersion !== changelogVersion) {
  fail(`Die Versionen passen nicht zusammen: .toc ${tocVersion}, ns.version ${coreVersion}, CHANGELOG.md ${changelogVersion}.`);
}
console.log(`package: Version ${tocVersion} (.toc, ns.version und CHANGELOG.md stimmen überein)`);

// Ordner kopieren (ohne Systemdateien)
fs.rmSync(distDir, { recursive: true, force: true });
fs.mkdirSync(distDir, { recursive: true });
fs.cpSync(addonDir, path.join(distDir, "Waymark"), {
  recursive: true,
  filter: (source) => !/(^|[\\/])(\.DS_Store|Thumbs\.db)$/.test(source),
});
console.log("package: dist/Waymark/ gebaut");

// Zip bauen: erst zip, dann tar -a, sonst nur der Ordner
const zipName = `Waymark-${tocVersion}.zip`;
const attempts = [
  ["zip", ["-r", "-q", zipName, "Waymark", "-x", "*.DS_Store"]],
  ["tar", ["-a", "-c", "-f", zipName, "Waymark"]],
];
let zipped = false;
for (const [command, args] of attempts) {
  try {
    execFileSync(command, args, { cwd: distDir, stdio: "ignore" });
    zipped = fs.existsSync(path.join(distDir, zipName));
  } catch {
    zipped = false;
  }
  if (zipped) {
    console.log(`package: dist/${zipName} gebaut (mit ${command})`);
    break;
  }
}
if (!zipped) {
  console.log("package: Hinweis: weder zip noch tar konnten ein Archiv bauen. Der Ordner dist/Waymark/ ist fertig, bitte von Hand packen.");
}
