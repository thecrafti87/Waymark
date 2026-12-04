// Simulator-Server: npm run simulator [-- <Port>] [--ohne-spielgrafik] [--kein-browser]
// Lauscht nur auf 127.0.0.1. Liefert nur die Dateien der Seite und PNG/TTF aus dem lokalen Spielgrafik-Ordner (nichts wird kopiert).
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import { CSS, SCENE_BG } from "../spiegel-kern.mjs";
import { Session, gfxDir } from "./sitzung.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const portArg = args.find((a) => /^\d+$/.test(a)) || (args.includes("--port") ? args[args.indexOf("--port") + 1] : null);
const wanted = Number(portArg) || 4870;

const PAGES = { "/": ["seite.html", "text/html"], "/client.js": ["client.js", "text/javascript"], "/seite.css": ["seite.css", "text/css"] };

const session = new Session({ gfx: !args.includes("--ohne-spielgrafik") });

// Pfad im Spielgrafik-Ordner prüfen: keine "..", nur PNG und TTF, das Ziel muss wirklich im Ordner liegen
export function gfxFile(urlPath, dir = gfxDir) {
  let rel;
  try {
    rel = decodeURIComponent(urlPath.slice("/gfx/".length));
  } catch {
    return null;
  }
  const parts = rel.split(/[\\/]/);
  if (parts.some((p) => p === ".." || p === "." || p === "" || p.includes(":") || p.includes("\0"))) return null;
  if (!/\.(png|ttf)$/i.test(rel)) return null;
  try {
    const base = fs.realpathSync(dir);
    const file = fs.realpathSync(path.join(base, ...parts));
    return file.startsWith(base + path.sep) ? file : null;
  } catch {
    return null;
  }
}

function send(res, status, type, body) {
  res.writeHead(status, { "Content-Type": type + (/^(text|application\/json)/.test(type) ? "; charset=utf-8" : ""), "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" });
  res.end(body);
}

let lastSent = "";
function answer(res, full) {
  const frame = session.frame();
  const body = JSON.stringify(frame);
  if (!full && body === lastSent) return send(res, 200, "application/json", '{"unchanged":true}');
  lastSent = body;
  send(res, 200, "application/json", body);
}

let port = wanted;
const server = http.createServer((req, res) => {
  // Nur Anfragen an die eigene Adresse (schützt vor fremden Webseiten, die auf 127.0.0.1 zeigen)
  const host = String(req.headers.host || "");
  if (host !== `127.0.0.1:${port}` && host !== `localhost:${port}`) return send(res, 403, "text/plain", "verboten");
  const url = (req.url || "/").split("?")[0];
  // Fremde Seiten im selben Browser sollen die Schnittstelle auch nicht blind aufrufen
  const from = req.headers["sec-fetch-site"];
  if (url.startsWith("/api/") && from && from !== "same-origin" && from !== "none") return send(res, 403, "text/plain", "verboten");
  try {
    if (req.method === "GET") {
      if (PAGES[url]) return send(res, 200, PAGES[url][1], fs.readFileSync(path.join(here, PAGES[url][0])));
      if (url === "/spiegel.css") return send(res, 200, "text/css", `${CSS}\n.stage .bg{background:${SCENE_BG}}`);
      if (url === "/api/options") return send(res, 200, "application/json", JSON.stringify(session.options()));
      if (url === "/api/frame") return answer(res, true);
      if (url.startsWith("/gfx/")) {
        const file = gfxFile(url);
        if (!file) return send(res, 404, "text/plain", "nicht gefunden");
        return send(res, 200, /\.ttf$/i.test(file) ? "font/ttf" : "image/png", fs.readFileSync(file));
      }
      return send(res, 404, "text/plain", "nicht gefunden");
    }
    if (req.method === "POST" && url === "/api/act") {
      // application/json erzwingt bei fremden Herkünften eine Vorabfrage, die hier nie erlaubt wird
      if (!String(req.headers["content-type"] || "").startsWith("application/json")) return send(res, 415, "text/plain", "nur JSON");
      let data = "";
      req.setEncoding("utf8"); // Umlaute über Stückgrenzen hinweg
      req.on("data", (chunk) => {
        data += chunk;
        if (data.length > 65536) req.destroy();
      });
      req.on("end", () => {
        try {
          const action = JSON.parse(data);
          session.act(action);
          answer(res, action.type !== "tick" && action.type !== "hover");
        } catch (error) {
          console.error(error);
          send(res, 500, "application/json", JSON.stringify({ error: String(error.message) }));
        }
      });
      return;
    }
    send(res, 405, "text/plain", "nicht erlaubt");
  } catch (error) {
    console.error(error);
    send(res, 500, "text/plain", String(error.message));
  }
});

server.on("error", (error) => {
  if (error.code === "EADDRINUSE" && port < wanted + 10) {
    console.log(`Port ${port} ist belegt, nehme ${port + 1}`);
    server.listen(++port, "127.0.0.1");
  } else {
    console.error(`Simulator konnte nicht starten: ${error.message}`);
    process.exit(1);
  }
});

server.on("listening", () => {
  const address = `http://127.0.0.1:${port}/`;
  console.log(`GoalHub Simulator läuft: ${address}`);
  console.log(session.gfx.active ? "Mit echter Spielgrafik (lokaler Ordner)." : "Ohne Spielgrafik (Ersatzflächen).");
  console.log("Beenden mit Strg+C.");
  if (args.includes("--kein-browser")) return;
  const [cmd, cmdArgs] = process.platform === "win32" ? ["cmd", ["/c", "start", "", address]] : process.platform === "darwin" ? ["open", [address]] : ["xdg-open", [address]];
  spawn(cmd, cmdArgs, { stdio: "ignore", detached: true }).on("error", () => console.log("Bitte die Adresse selbst im Browser öffnen.")).unref();
});

server.listen(port, "127.0.0.1");
