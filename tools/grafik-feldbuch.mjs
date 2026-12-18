// Eigene Vektormotive des Feldbuchs. Nur zum Neuzeichnen der mitgelieferten TGAs.
// node tools/grafik-feldbuch.mjs [Pfad zu Edge/Chromium]. Keine Netz- oder Spielressourcen.
import {spawnSync} from "node:child_process";
import {existsSync, mkdtempSync, writeFileSync, rmSync} from "node:fs";
import {tmpdir} from "node:os";
import {dirname, join} from "node:path";
import {fileURLToPath, pathToFileURL} from "node:url";

const out = join(dirname(fileURLToPath(import.meta.url)), "../GoalHub/Media");
const browser = process.argv[2] || [
  "C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe",
  "C:/Program Files/Google/Chrome/Application/chrome.exe", "/usr/bin/chromium",
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
].find(existsSync);
if (!browser) throw Error("Zum Zeichnen den lokalen Pfad zu Edge oder Chromium angeben.");

const paths = {
today:'M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1 1m12 12 1 1M5 19l1-1M18 6l1-1 M17 12a5 5 0 1 0-10 0 5 5 0 0 0 10 0Z',
char:'M12 2 4 5v6q0 7 8 11 8-4 8-11V5Z M9 10a3 3 0 1 0 6 0 3 3 0 1 0-6 0M7 17q5-6 10 0',
loot:'M3 11V8q0-4 4-4h10q4 0 4 4v3M3 11h18v9H3ZM7 5v6m10-6v6m-7 0v4h4v-4',
farm:'M3 20 17 6M14 4q5 1 6 7m-5-7 2-2 5 5-2 3M5 6q4 1 6 4m4 5 5 5m-4-1 3-3M4 3l6 1-1 4-4 1Z',
gold:'M3 6c0-4 13-4 13 0S3 10 3 6M3 6v10q0 3 7 3M16 6v3M3 11q1 2 6 2M21.5 16a5 5 0 1 1-10 0 5 5 0 1 1 10 0ZM16.5 14v4',
info:'M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0ZM12 10v7m0-11v.4',
pin:'M12 22S4 14 4 9a8 8 0 1 1 16 0c0 5-8 13-8 13ZM9 9a3 3 0 1 0 6 0 3 3 0 0 0-6 0',
bag:'M4 18V10q0-5 8-5t8 5v8q0 3-3 3H7q-3 0-3-3Zm5-13q0-3 3-3t3 3M5 9q7 6 14 0m-9 3v3h4v-3m-7 4v3m10-3v3',
arrows:'M5 20 20 5m-6 0 7-2-2 7-2-4ZM4 21l1-6 4-4-1 5 5-1-4 4ZM4 11 12 3M5 6l7-3-2 5M14 20l5-5',
pause:'M8 5v14m8-14v14M6 5h4v14H6ZM14 5h4v14h-4Z',
play:'M6 4l13 8-13 8Z',end:'M5 5h14v14H5Z',
mini:'M3 4h18v16H3ZM13 12h8v8h-8Z',large:'M8 4H4v4m12-4h4v4m0 8v4h-4M4 16v4h4M5 5l5 5m4 4 5 5M5 19l5-5m4-4 5-5',
star:'M12 2l2.4 7.6L22 12l-7.6 2.4L12 22l-2.4-7.6L2 12l7.6-2.4ZM4 2v4M2 4h4M19 18v4m-2-2h4',
alert:'M12 3 2 21h20ZM12 10v4m0 3v.4',down:'M12 3v17m-6-6 6 6 6-6',ok:'m4 12 5 5L20 6',
map:'M3 5 9 2l6 3 6-3v17l-6 3-6-3-6 3ZM9 2v17M15 5v17',
back:'M18 12H5m7-7-7 7 7 7',
};

const compass = '<defs><linearGradient id="metal" x1="0" x2=".8" y1="0" y2="1"><stop stop-color="#f8c573"/><stop offset=".35" stop-color="#fff5c3"/><stop offset=".67" stop-color="#b68134"/><stop offset="1" stop-color="#f3cd85"/></linearGradient><symbol id="crest" viewBox="0 0 64 64"><path d="M32 1 43 14 60 17 54 34 58 51 41 51 32 63 22 51 6 51 10 34 4 17 21 14Z" fill="#573e28" stroke="url(#metal)" stroke-width="1.5"/><circle cx="32" cy="32" r="24" fill="#0d2826" stroke="url(#metal)" stroke-width="3"/><circle cx="32" cy="32" r="19" fill="none" stroke="#cfac6b" stroke-dasharray="1 3" stroke-width="2"/><path d="M32 4 38 26 56 32 38 37 32 60 26 37 8 32 26 26Z" fill="url(#metal)" stroke="#654124" stroke-width="1.2"/><path d="M32 5 32 31 26 26ZM32 57 32 32 38 37ZM10 32 32 32 26 37ZM54 32 32 32 38 26Z" fill="#956539"/><path d="M25 32 32 24 39 32 32 40Z" fill="#8ad2a6" stroke="#1b382e" stroke-width="2"/></symbol></defs><use href="#crest"/>';
const view = `<defs>
<linearGradient id="sk" x2=".16" y2="1"><stop stop-color="#203d3d"/><stop offset=".36" stop-color="#b6814c"/><stop offset=".68" stop-color="#f9bf6e"/><stop offset="1" stop-color="#be6b33"/></linearGradient>
<radialGradient id="sun"><stop stop-color="#fffab4" stop-opacity=".96"/><stop offset=".42" stop-color="#ffc057" stop-opacity=".63"/><stop offset="1" stop-color="#ffac46" stop-opacity="0"/></radialGradient>
<linearGradient id="low" x2=".1" y2="1"><stop stop-color="#3c5441"/><stop offset="1" stop-color="#11231e"/></linearGradient>
<g id="tree"><path fill="currentColor" d="M-5 2q-3-12 0-29l-9-13-19-10 21 7 8 9 1-11-8-11q8 2 12 12L2-33 10-42 30-50 13-40 5-30 2-17 3-5 8 0Z"/><path fill="currentColor" d="M-55-49q3-5 11-5-1-3 5-4 3-5 12-3 7-4 17 0 14-7 18-2 15-2 20 4 10-3 12 1 12 0 13 6 9-1 11 5H50q-7 4-16 0-3 4-14 3L6-49q-8 3-14 0l-20 2q-15 3-19-1l-9 2-9-2Z"/><path fill="currentColor" d="M-36-54q-1-9 9-10 2-4 8-3 3-5 11-2 12-7 18 2 9-1 10 5 6 0 9 5ZM-38-48q4 8 22 5l7-8ZM15-45q6 4 16 1l14-4-5-4Z"/></g></defs>
<path fill="url(#sk)" d="M0 0H600V204H0Z"/><circle cx="408" cy="90" r="151" fill="url(#sun)"/><circle cx="408" cy="90" r="32" fill="#ffefae"/>
<g fill="#f3d9a1" opacity=".49"><path d="M155 39h45l17-5 53-2 29-8 47 5-29 3-4 3h47l-46 6-82-1ZM358 53h65l13-3h40l32 4-48 2-17 1ZM423 68h56l11-3 41 5-35 3-35-1-16-2ZM288 69l32-7h25l31 5Z"/></g>
<path fill="#c47d48" d="M0 94 160 60 286 88 310 83 331 86 353 81 361 70 377 69 380 78 393 83 425 99 453 95 467 87 486 92 520 83 552 64 600 61V204H0Z"/>
<path fill="#9a5c36" d="M0 109 217 81 289 100 316 98 355 108 371 106 397 111 426 108 457 104 471 91 478 76 486 75 493 64 510 61 516 77 529 86 556 87 580 64 600 63V204H0Z"/>
<path fill="#ecaa52" opacity=".77" d="M423 123 410 131 370 138 352 132 295 129 310 114 391 115Z"/>
<path fill="#775135" d="m0 115 152-26 83-6 28-14 21-1 4-16 9-5 22 3 3 10 9 4 9 21 14 14 64 20 15 15L0 190Z"/><path fill="#f2bc71" opacity=".56" d="m319 50 3 10 9 4 9 21 14 14-20-10-7-22-9-4-9 2 4-12ZM507 61l-11 5-6 10-8 2-5 12 4-15 8-2 4-9Z"/>
<path fill="url(#low)" d="M0 116q230-53 367 18l53 2 48-18 25-2 37-6 70-32v128H0Z"/>
<g color="#3a4b39"><use href="#tree" transform="translate(378 137) scale(.3)"/><use href="#tree" transform="translate(422 138) scale(.24)"/><use href="#tree" transform="translate(436 138) scale(.28)"/><use href="#tree" transform="translate(500 130) scale(.52)"/></g>
<path fill="#213627" d="M0 108q169-29 311 12l76 24 39 5 46-14 43-20 87-9v98H0Z"/>
<path fill="#bba167" opacity=".56" d="m411 137 19 2-28 7 11 2 19-1 12 6-60 12 16 10 15 7-13 12-48 4 37-18-27-15 8-5 54-8-43-4 39-9Z"/>
<g color="#14281f"><use href="#tree" transform="translate(325 147) scale(.59)"/><use href="#tree" transform="translate(531 157) scale(1.48) skewX(-5)"/><use href="#tree" transform="translate(581 151) scale(.62)"/></g>
<path fill="#0d231c" d="M0 141 289 136 302 133 350 158 410 175 450 163 508 143 533 141 590 120 600 121V208H0Z"/>
<g fill="none" stroke="#313523" stroke-width="2" stroke-linecap="round"><path d="M351 41q5 0 8 4 3-6 9-6M337 48q4 0 6 3 3-4 7-4M370 29q3-1 5 2 2-3 5-3"/></g>
<path fill="#0c1a14" d="m600 64-15 45 4-2-15 28 1-15-6 6-2-21-3 31-23 27-27-10-30 27-51 8-16 16h183Z"/>`;

// Panoramabild rechts und ein quadratischer, eigenständig beschnittener Ausschnitt für die Seitenleiste.
const wood = view
  .replace(/<g id="tree">.*?<\/g>/, '<g id="tree" fill="currentColor"><path d="M-2 2H3L4-12 30-10 15-26 24-24 10-42 17-39 1-78-14-42-9-44-24-25-14-28-29-8-4-12Z"/></g>')
  .replaceAll("#9a5c36","#446760").replaceAll("#c47d48","#749184").replaceAll("#775135","#405e53")
  .replaceAll("#b6814c","#608c8a").replaceAll("#f9bf6e","#f4cd8a").replaceAll("#be6b33","#bb9e68")
  .replaceAll("#f2bc71","#aecbaf").replaceAll("#ecaa52","#d6db9d");
const gold = "#f4ce79";
const media = [];
function add(name, width, height, box, body) {
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="'+width+'" height="'+height+'" viewBox="'+box+'" preserveAspectRatio="none">'+body+'</svg>';
  media.push({name, width, height, svg: Buffer.from(svg).toString("base64")});
}
for (const [name, scene] of [["savanne",view],["wald",wood]]) {
  const fade = '<defs><linearGradient id="l"><stop stop-color="#102921"/><stop offset=".25" stop-color="#102921" stop-opacity=".96"/><stop offset=".67" stop-color="#102921" stop-opacity="0"/></linearGradient><linearGradient id="b" x2="0" y2="1"><stop stop-color="#102921" stop-opacity="0"/><stop offset="1" stop-color="#102921"/></linearGradient></defs>';
  add(name, 512, 128, "0 8 600 184",scene+fade+'<path fill="url(#l)" d="M0 0H600V204H0Z"/><path fill="url(#b)" d="M0 114H600V204H0Z"/>');
  add(name+"-seite", 256, 128, "222 1 373 202",scene+fade+'<path fill="url(#b)" d="M0 96H600V203H0Z"/>');
}
add("kompass",64,64,"0 0 64 64",compass);
add("beschlag",32,32,"0 0 32 32",'<path d="M1 16 16 1l15 15-15 15Z" fill="#573e26" stroke="#241a0e"/><path d="M3 16 16 3l13 13-13 13Z" stroke="#ffda91" stroke-width="2" fill="#97683b"/><path d="m9 16 7-7 7 7-7 7Z" stroke="#4a2d15" stroke-width="1.5" fill="#ffda91"/><path d="m16 9 7 7-7 7Z" fill="#bb8036"/>');
add("markt", 64,64,"-2 -2 44 44",'<circle cx="20" cy="20" r="21" fill="#40291c" stroke="#d7a866"/>'+'<path d="M6 15h28v18H6Z" fill="#97683b" stroke="#e2b05d"/><path d="M7 8h26l5 11H2Z" fill="#c5964f" stroke="#69391f"/><path d="M7 8h6l-3 11H2Zm10 0h6l1 11h-8Zm11 0h5l5 11h-7Z" fill="#9f4332"/><path d="M8 21h24v7H8ZM13 4h14v5H13Z" fill="#30251b"/><path d="M5 29h30" fill="none" stroke="#e4bd7d" stroke-width="3"/><circle cx="14" cy="26" r="3" fill="#f0be65"/><circle cx="26" cy="25" r="4" fill="#9fae7a"/>');
for (const k of ["today","char","loot","farm","gold","bag","arrows","info","star","alert","pin"]) {
  add("zeichen-"+k,32,32,"0 0 24 24",'<path stroke-linecap="round" stroke-linejoin="round" fill="none" stroke="'+(k==="star"?"#934917":gold)+'" stroke-width="1.85" d="'+paths[k]+'"/>');
}

// Einmal mit der eingebauten SVG-Engine rastern. Die Spiel- und die Entwicklungsversion
// benutzen dieselben unkomprimierten, von links oben gespeicherten BGRA-Texturen.
const dir = mkdtempSync(join(tmpdir(),"gh-feldbuch-"));
try {
  const html = join(dir,"zeichnen.html");
  writeFileSync(html,`<!doctype html><meta charset="utf-8"><body><script>
    async function draw({width,height,svg,name}) {
      const i = new Image();
      i.src = "data:image/svg+xml;base64,"+svg;
      await i.decode();
      const c = document.createElement('canvas');
      c.width=width;c.height=height;
      const ctx=c.getContext('2d');
      ctx.drawImage(i,0,0);
      const rgba=ctx.getImageData(0,0,width,height).data;
      let s='';
      for(let j=0;j<rgba.length;j+=8192) s+=String.fromCharCode(...rgba.subarray(j,j+8192));
      return btoa(s);
    }
    Promise.all(${JSON.stringify(media)}.map(draw)).then(data=>document.body.textContent=JSON.stringify(data));
    </script>`);
  const result = spawnSync(browser,["--headless=new","--disable-gpu","--no-first-run","--disable-background-networking",
    "--disable-extensions","--user-data-dir="+join(dir,"profil"),"--virtual-time-budget=5000","--dump-dom",
    pathToFileURL(html).href],{encoding:"utf8", windowsHide:true, maxBuffer:8*1024*1024,timeout:60000});
  const data = result.stdout?.match(/<body>(\["[A-Za-z0-9+/=",]+\])<\/body>/);
  if (!data || result.status !== 0) throw result.error || Error("Zeichnen fehlgeschlagen: "+result.stderr.slice(-400));
  const images=JSON.parse(data[1]);
  if(images.length!==media.length) throw Error("Unvollständige Ausgabe");
  for (const [j,{name,width,height}] of media.entries()) {
    const bytes=Buffer.from(images[j],"base64");
    if (bytes.length!==width*height*4 || !bytes.some((v,i)=>i%4===3 && v>0)) throw Error("Fehler in "+name);
    for(let i=0;i<bytes.length;i+=4) [bytes[i],bytes[i+2]]=[bytes[i+2],bytes[i]];
    const header=Buffer.alloc(18);
    header[2]=2; header.writeUInt16LE(width,12); header.writeUInt16LE(height,14);
    header[16]=32; header[17]=0x28;
    writeFileSync(join(out,name+".tga"),Buffer.concat([header,bytes]));
  }
  console.log(media.length+" Feldbuch-Motive gezeichnet.");
} finally {
  rmSync(dir,{recursive:true,force:true,maxRetries:5,retryDelay:300});
}
