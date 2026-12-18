// Selbsttest des Simulators ohne Browser: node tools/simulator/selbsttest.mjs
// Klickt über dieselben Wege wie die Seite (Session.act) und prüft die Wirkung im Addon. Gehört nicht zu "npm run check".
import { Session } from "./sitzung.mjs";

let failed = 0;
const check = (ok, text, extra = "") => {
  if (!ok) failed++;
  console.log(`${ok ? "ok    " : "FEHLER"} ${text}${extra ? ` (${extra})` : ""}`);
};
const time = (label, fn) => {
  const t = Date.now();
  const result = fn();
  console.log(`       ${label}: ${Date.now() - t} ms`);
  return result;
};

const s = time("Start", () => new Session());
let f = time("Zeichnen", () => s.frame());
check(f.messages.length === 0, "Start ohne Meldungen", f.messages.map((m) => m.text).join(" / "));
const ev = (x) => s.env.ev(x);

// Klick auf einen Rahmen, beschrieben durch einen Lua-Ausdruck
const clickOn = (expr, button = "left") => {
  const seq = ev(`(${expr})._seq`);
  const hit = s.frame().hits.find((h) => h.seq === seq);
  if (!hit) return false;
  s.act({ type: "click", seq, button, x: hit.x + hit.w / 2, y: hit.y + hit.h / 2, label: expr });
  return true;
};

const tabs = ["tabToday", "tabTreasures", "tabStock", "tabFarm", "tabGold"];
console.log("       Reiter:", JSON.stringify(tabs));
for (const k of tabs) {
  const ok = time(`Reiter ${k}`, () => clickOn(`Mock.ns.Hub.ui.${k}`));
  f = s.frame();
  check(ok && f.messages.length === 0, `Reiter ${k} angeklickt`, f.messages.map((m) => m.text).join(" / "));
}

s.act({ type: "slash", line: "/goalhub help" });
f = s.frame();
check(f.chat.length > 3, "/goalhub help schreibt in den Chat", `${f.chat.length} Zeilen`);

for (const { id } of s.options().windows) {
  s.act({ type: "window", id });
  f = s.frame();
  check(f.messages.length === 0, `Fenster ${id}`, f.messages.map((m) => m.text).join(" / "));
  s.act({ type: "reset" });
}

s.act({ type: "world", value: "farm" });
check(clickOn("Mock.ns.Hub.ui.tabFarm"), "Farmbeispiel über den Reiter geöffnet");
const forecast = ev("(function() local t = Mock.ns.FarmJournal.ui.meters return { t[1].time:GetText(), t[2].time:GetText() } end)()");
check(forecast[0] === "~12 min" && forecast[1] === "~38 min", "Farmbeispiel rechnet mit sechs Minuten Verbrauch", forecast.join(" / "));
const supplyButton = "Mock.ns.FarmJournal.ui.map";
check(!ev("Mock.userWaypoint") && clickOn(supplyButton) && ev("Mock.userWaypoint and Mock.userWaypoint.map") === 1413, "Kartenpunkt beim Beispielhändler nur nach Klick");
check(clickOn(supplyButton) && !ev("Mock.userWaypoint"), "Zweiter Klick entfernt den eigenen Händlerpunkt");
check(s.frame().messages.length === 0, "Farmsitzung ohne Simulatorfehler");
s.act({ type: "reset" });

for (const { key } of s.looks.looks) {
  s.act({ type: "look", value: key });
  f = s.frame();
  check(f.look === key && ev("Mock.ns.Theme.look()") === key && f.messages.length === 0, `Aussehen ${key}`, f.messages.map((m) => m.text).join(" / "));
}
s.act({ type: "lang", value: "en" });
check(ev("Mock.ns.lang") === "en", "Sprache Englisch");
check(JSON.stringify(s.options().looks) !== "[]", "Aussehen-Namen", s.options().looks.map((l) => l.label).join(", "));

s.act({ type: "combat", value: true });
s.act({ type: "slash", line: "/goalhub" });
f = s.frame();
check(f.combat && !ev("GoalHubHubFrame:IsShown()"), "Im Kampf bleibt das Hauptfenster zu", f.chat.at(-1));
s.act({ type: "combat", value: false });

// Eine Funktion, die der Mock nicht kennt: Meldung statt Absturz
s.act({ type: "reset" });
s.env.exec(`local b = CreateFrame("Button", "SimProbe", UIParent) b:SetSize(80, 20) b:SetPoint("CENTER") b:SetScript("OnClick", function() ReloadUI() end)`);
clickOn("SimProbe");
f = s.frame();
check(f.messages.some((m) => m.text.includes("braucht das Spiel") && m.text.includes("ReloadUI")), "Fehlende Funktion gibt eine Meldung", f.messages[0]?.text);
s.act({ type: "slash", line: "/goalhub" });
check(s.frame().html.length > 1000, "Danach läuft der Simulator weiter");

s.close();
console.log(failed ? `${failed} Prüfungen fehlgeschlagen` : "Selbsttest: alles in Ordnung");
process.exit(failed ? 1 : 0);
