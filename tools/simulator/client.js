"use strict";
// Die Seite des Simulators: zeigt das Bild vom Server und schickt Maus und Tastatur zurück. Eigener Code, keine Bibliotheken.
const $ = (id) => document.getElementById(id);
const box = $("box"), stage = $("stage"), picture = $("picture"), hitLayer = $("hits"), typing = $("typing");
let screenSize = { w: 1600, h: 900 };
let scale = 1;
let hits = [];
let hovered = null;
let mouse = null;
let editSeq = null;
let seenMessage = "";

// Alle Anfragen nacheinander; Mausüber und Takt werden verworfen, solange etwas läuft
let queue = Promise.resolve();
let pending = 0;
function send(action) {
  const soft = action.type === "hover" || action.type === "tick";
  if (soft && pending > 0) return;
  pending++;
  if (!soft) stage.classList.add("busy");
  queue = queue.then(async () => {
    try {
      const res = await fetch("/api/act", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(action) });
      const data = await res.json();
      if (data.error) showMessages([{ id: Date.now(), text: "Fehler im Simulator: " + data.error }]);
      else if (!data.unchanged) draw(data);
    } catch {
      showMessages([{ id: "weg", text: "Der Simulator-Server antwortet nicht. Läuft „npm run simulator“ noch?" }]);
    }
    pending--;
    if (!pending) stage.classList.remove("busy");
    // Nach einem Klick liegt unter der Maus oft etwas Neues
    if (!pending && mouse && !soft) hoverAt(mouse.x, mouse.y);
  });
}

function fill(select, list, key = "key") {
  for (const item of list) select.add(new Option(item.label, item[key]));
}

function fit() {
  scale = Math.min(1, (document.documentElement.clientWidth - 30) / screenSize.w);
  box.style.transform = `scale(${scale})`;
  stage.style.width = screenSize.w * scale + "px";
  stage.style.height = screenSize.h * scale + "px";
}

function draw(data) {
  $("defs").innerHTML = data.defs;
  if ($("fonts").textContent !== data.fontCss) $("fonts").textContent = data.fontCss;
  picture.innerHTML = data.html;
  hits = data.hits;
  hitLayer.textContent = "";
  hits.forEach((h, i) => {
    const el = document.createElement("div");
    el.className = `hit ${h.kind}${h.click ? " click" : ""}`;
    el.style.cssText = `left:${h.x}px;top:${h.y}px;width:${h.w}px;height:${h.h}px;z-index:${i + 1}${h.solid ? "" : ";pointer-events:none"}`;
    el.dataset.i = i;
    hitLayer.appendChild(el);
  });
  const edit = data.focus != null && hits.find((h) => h.seq === data.focus && h.edit);
  if (edit) {
    const fresh = editSeq !== edit.seq;
    editSeq = edit.seq;
    typing.hidden = false;
    typing.style.cssText = `left:${edit.x}px;top:${edit.y}px;width:${edit.w}px;height:${Math.max(edit.h, 20)}px`;
    // pending zählt die laufende Anfrage noch mit: bei <= 1 ist nichts Neueres unterwegs
    if (fresh || (pending <= 1 && typing.value !== edit.edit.text)) typing.value = edit.edit.text;
    typing.dataset.multi = edit.edit.multi ? "1" : "";
    // Fokus nur holen, wenn im Addon ein neues Feld dran ist (sonst nie aus der Leiste oben wegziehen)
    if (fresh) {
      typing.focus();
      typing.select();
    }
  } else {
    editSeq = null;
    typing.hidden = true;
  }
  $("look").value = data.look;
  $("lang").value = data.lang;
  $("world").value = data.world;
  $("combat").checked = data.combat;
  const chat = $("chat");
  const lines = data.chat.join("<br>");
  if (chat.dataset.last !== lines) {
    chat.dataset.last = lines;
    chat.innerHTML = lines || '<span style="color:#7d8798">Noch nichts. Probier rechts oben /goalhub help.</span>';
    chat.scrollTop = chat.scrollHeight;
  }
  showMessages(data.messages);
}

function showMessages(messages) {
  const key = messages.map((m) => m.id).join(",");
  if (key === seenMessage) return;
  seenMessage = key;
  const host = $("messages");
  host.textContent = "";
  for (const m of messages.slice(-3)) {
    const el = document.createElement("div");
    el.className = "message";
    el.textContent = m.text;
    const close = document.createElement("button");
    close.textContent = "×";
    close.title = "Meldung schließen";
    close.onclick = () => el.remove();
    el.appendChild(close);
    host.appendChild(el);
  }
}

// Oberstes Teil unter der Maus (Bildschirmpunkte), das passt
function topHit(x, y, test) {
  for (let i = hits.length - 1; i >= 0; i--) {
    const h = hits[i];
    if (x >= h.x && x < h.x + h.w && y >= h.y && y < h.y + h.h && test(h)) return h;
  }
  return null;
}

function point(event) {
  const r = box.getBoundingClientRect();
  return { x: Math.round((event.clientX - r.left) / scale), y: Math.round((event.clientY - r.top) / scale) };
}

function hoverAt(x, y) {
  const h = topHit(x, y, (e) => e.solid);
  const seq = h ? h.seq : null;
  $("status").textContent = h ? h.name : `Bildschirm ${x}, ${y}`;
  if (seq === hovered) return;
  if (pending) return;
  hovered = seq;
  send({ type: "hover", seq, x, y });
}

stage.addEventListener("mousemove", (event) => {
  if (event.target === typing) return;
  mouse = point(event);
  hoverAt(mouse.x, mouse.y);
});
stage.addEventListener("mouseleave", () => {
  mouse = null;
  if (hovered != null) {
    hovered = null;
    send({ type: "hover", seq: null, x: 0, y: 0 });
  }
});

function click(event, button) {
  if (event.target === typing) return;
  event.preventDefault();
  const p = point(event);
  const h = topHit(p.x, p.y, (e) => e.solid);
  hovered = h ? h.seq : null;
  if (h && h.kind === "Slider") return send({ type: "slider", seq: h.seq, fraction: (p.x - h.x) / h.w, label: h.name });
  send({ type: "click", seq: h ? h.seq : null, button, x: p.x, y: p.y, label: h ? h.name : "Klick" });
}
stage.addEventListener("click", (event) => click(event, "left"));
stage.addEventListener("contextmenu", (event) => click(event, "right"));

let wheelWait = false;
stage.addEventListener("wheel", (event) => {
  const p = point(event);
  const h = topHit(p.x, p.y, (e) => e.wheel);
  if (!h) return;
  event.preventDefault();
  if (wheelWait || pending > 1) return;
  wheelWait = true;
  setTimeout(() => (wheelWait = false), 80);
  send({ type: "wheel", seq: h.seq, delta: -event.deltaY, label: h.name });
}, { passive: false });

typing.addEventListener("input", () => editSeq != null && send({ type: "text", seq: editSeq, text: typing.value, label: "Tippen" }));
typing.addEventListener("keydown", (event) => {
  event.stopPropagation();
  const key = event.key === "Escape" ? "escape" : event.key === "Tab" ? "tab" : event.key === "Enter" && !(typing.dataset.multi && event.shiftKey) ? "enter" : null;
  if (!key || editSeq == null) return;
  event.preventDefault();
  send({ type: "key", seq: editSeq, key, label: "Taste " + event.key });
});
document.addEventListener("keydown", (event) => {
  if (event.key === "Escape" && event.target !== typing) send({ type: "escape", label: "Esc" });
});

$("window").addEventListener("change", (e) => {
  if (e.target.value) send({ type: "window", id: e.target.value, label: e.target.selectedOptions[0].text });
  e.target.value = "";
});
for (const id of ["look", "lang", "world"]) {
  $(id).addEventListener("change", (e) => send({ type: id, value: e.target.value, label: "Umschalten" }));
}
$("combat").addEventListener("change", (e) => send({ type: "combat", value: e.target.checked, label: "Im Kampf" }));
$("reload").addEventListener("click", () => send({ type: "slash", line: "/reload", label: "/reload" }));
$("reset").addEventListener("click", () => send({ type: "reset", label: "Zurücksetzen" }));
$("slash").addEventListener("submit", (event) => {
  event.preventDefault();
  const line = $("command").value.trim() || "/goalhub";
  send({ type: "slash", line, label: line });
});
window.addEventListener("resize", fit);

(async () => {
  const first = await (await fetch("/api/frame")).json();
  const options = await (await fetch("/api/options")).json();
  screenSize = options.screen;
  $("version").textContent = `nicht das Spiel · GoalHub ${options.version}${options.gfx ? "" : " · ohne Spielgrafik"}`;
  fill($("window"), options.windows, "id");
  fill($("look"), options.looks);
  fill($("lang"), options.langs);
  fill($("world"), options.worlds, "id");
  $("world").title = options.worlds.map((w) => `${w.label}: ${w.why}`).join("\n");
  fit();
  draw(first);
  setInterval(() => document.hidden || send({ type: "tick" }), 4000);
})();
