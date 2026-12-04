// Baut die Vergleichsseite design/spiegel-lokal/vergleich.html: je Fenster echter Screenshot und Spiegel, nebeneinander oder übereinander.
// Die Seite verweist nur auf lokale Dateien (nie ins Repo).
import fs from "node:fs";

export function pngSize(file) {
  const head = fs.readFileSync(file).subarray(0, 24);
  return { w: head.readUInt32BE(16), h: head.readUInt32BE(20) };
}

export function comparisonHtml(windows, version) {
  const sections = windows.map((w) => `<section id="${w.id}"><h2>${w.title}</h2>
<div class="bar"><label><input type="checkbox" class="over"> übereinander legen</label>
<label class="mix">Spiegel <input type="range" min="0" max="100" value="50"> <span>50 %</span></label>
<label class="diff"><input type="checkbox" class="df"> nur Unterschiede (dunkel = gleich)</label>
<button type="button">blinken</button></div>
<div class="pair" style="--w:${w.w}px;--h:${w.h}px">
<figure class="real"><figcaption>Spiel (Screenshot)</figcaption><img src="${w.shot}" width="${w.w}" height="${w.h}" alt="Screenshot ${w.title}"></figure>
<figure class="mirror"><figcaption>Spiegel</figcaption><iframe src="${w.page}" width="${w.w}" height="${w.h}" scrolling="no" title="Spiegel ${w.title}"></iframe></figure>
</div></section>`).join("\n");
  return `<!doctype html>
<html lang="de"><head><meta charset="utf-8"><title>GoalHub: Spiel und Spiegel im Vergleich</title>
<style>
body{margin:0;padding:16px;background:#0b0d12;color:#ddd;font:14px "Segoe UI",system-ui,sans-serif}
h1{font-size:18px;margin:0 0 4px}h2{font-size:15px;margin:24px 0 6px}p{color:#8f99aa;margin:0}
.bar{display:flex;gap:18px;align-items:center;margin-bottom:8px;flex-wrap:wrap}
.pair{display:flex;gap:16px;align-items:flex-start;overflow-x:auto}
figure{margin:0}figcaption{font-size:12px;color:#9fb3c8;margin-bottom:4px;height:16px}
img,iframe{display:block;border:0}
.mix,.diff,.bar button{display:none}
.over-on .mix,.over-on .diff,.over-on .bar button{display:inline-flex;gap:6px;align-items:center}
.over-on .pair{display:grid}
.over-on figure{grid-area:1/1}
.over-on figcaption{visibility:hidden}
.over-on .mirror{opacity:var(--mix,.5);pointer-events:none}
.over-on.diff-on .mirror{opacity:1;mix-blend-mode:difference}
</style></head>
<body>
<h1>Spiel und Spiegel im Vergleich</h1>
<p>Fassung ${version}. Links das echte Spiel, rechts der Spiegel mit nachgebildeten Beispieldaten. „Übereinander legen“ zeigt Versatz und Breiten. Neu bauen: <code>npm run spiegel:vergleich</code>.</p>
${sections}
<script>
document.querySelectorAll("section").forEach((s) => {
  const mix = (v) => { s.style.setProperty("--mix", v / 100); s.querySelector(".mix input").value = v; s.querySelector(".mix span").textContent = v + " %"; };
  s.querySelector(".over").addEventListener("change", (e) => s.classList.toggle("over-on", e.target.checked));
  s.querySelector(".df").addEventListener("change", (e) => s.classList.toggle("diff-on", e.target.checked));
  s.querySelector(".mix input").addEventListener("input", (e) => mix(+e.target.value));
  let timer = null;
  s.querySelector("button").addEventListener("click", (e) => {
    if (timer) { clearInterval(timer); timer = null; e.target.textContent = "blinken"; mix(50); return; }
    let on = false; e.target.textContent = "anhalten";
    timer = setInterval(() => { on = !on; mix(on ? 100 : 0); }, 700);
  });
});
if (location.hash === "#ueber") document.querySelectorAll(".over").forEach((c) => c.click());
</script>
</body></html>
`;
}
