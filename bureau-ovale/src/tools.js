// Écrans d'ordinateur des agents : chaque agent montre son outil sur son écran.
// Ces écrans sont simples exprès : ils pourront être remplacés par les vraies
// interfaces de l'application Saraya (par exemple l'atelier de code).
import { LOGO, PHRASES, byId } from "./data.js";

const $ = (h) => { const t = document.createElement("template"); t.innerHTML = h.trim(); return t.content.firstChild; };
const esc = (s) => String(s).replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
let current = null;

export function isOpen() { return !!current; }
export function closeScreen() {
  if (!current) return;
  const { el, onClose } = current; current = null;
  el.classList.add("closing"); setTimeout(() => el.remove(), 220);
  onClose && onClose();
}

export function openScreen(id, prefill, api) {
  closeScreen();
  const a = byId[id];
  const el = $(`<div class="screenWrap" style="--c:${a.c}">
    <div class="monitor">
      <div class="bar">
        <span class="dots"><i></i><i></i><i></i></span>
        <span class="who"><span class="ic" style="background:${a.c}">${LOGO[id]}</span>Écran de ${esc(a.name)} · ${esc(a.tool || "Tâches")}</span>
        <button class="x" aria-label="Fermer">✕</button>
      </div>
      <div class="content"></div>
    </div>
    <div class="stand"></div>
  </div>`);
  document.body.appendChild(el);
  el.querySelector(".x").onclick = closeScreen;
  el.addEventListener("click", e => { if (e.target === el) closeScreen(); });
  current = { el, onClose: api.onClose };
  const box = el.querySelector(".content");
  (TOOLS[id] || TOOLS.sarah)(box, prefill || "", api, a);
}

/* ------------------------------------------------------------------ */
const TOOLS = {
  /* Yohan : traduction français ⇄ hébreu */
  yohan(box, prefill, api) {
    box.innerHTML = `
      <div class="row"><button class="pill on" data-d="fr">Français → Hébreu</button><button class="pill" data-d="he">Hébreu → Français</button></div>
      <textarea class="in" rows="3" placeholder="Écris le texte à traduire…">${esc(prefill)}</textarea>
      <div class="row"><button class="go">Traduire</button><button class="ghost speak">🔊 Écouter</button><button class="ghost copy">Copier</button></div>
      <div class="out" dir="rtl"></div>
      <p class="note">Hors ligne, Yohan connaît les mots et phrases courants. Les phrases longues demandent le moteur de traduction de Saraya.</p>`;
    let dir = "fr";
    const out = box.querySelector(".out"), inp = box.querySelector(".in");
    box.querySelectorAll(".pill").forEach(p => p.onclick = () => {
      dir = p.dataset.d; box.querySelectorAll(".pill").forEach(q => q.classList.toggle("on", q === p));
      out.setAttribute("dir", dir === "fr" ? "rtl" : "ltr");
    });
    const run = async () => {
      const txt = inp.value.trim(); if (!txt) return;
      out.textContent = "…";
      let res = null;
      if (api.engine.translate) { try { res = await api.engine.translate(txt, dir === "fr" ? "fr" : "he", dir === "fr" ? "he" : "fr"); } catch (e) { res = null; } }
      if (!res) res = offlineTranslate(txt, dir);
      out.textContent = res.text;
      if (res.missing && res.missing.length) api.say("yohan", `Je n'ai pas encore « ${res.missing.slice(0, 3).join(", ")} » dans mon dictionnaire hors ligne.`);
      else api.say("yohan", "Voilà ta traduction !");
    };
    box.querySelector(".go").onclick = run;
    box.querySelector(".copy").onclick = () => copy(out.textContent);
    box.querySelector(".speak").onclick = () => speakText(out.textContent, dir === "fr" ? "he-IL" : "fr-FR");
    if (prefill) run();
  },

  /* Raphaël : atelier de code avec aperçu du site */
  raphael(box, prefill, api) {
    const title = prefill ? prefill.replace(/^(un|une|le|la|mon|ma)\s+/i, "") : "Mon site";
    const starter = `<!doctype html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
  body{margin:0;font-family:system-ui,sans-serif;background:linear-gradient(135deg,#fdf2f8,#eef2ff);color:#1f2330}
  header{padding:40px 24px;text-align:center}
  h1{margin:0 0 8px;font-size:32px}
  .btn{display:inline-block;margin-top:14px;padding:12px 22px;border-radius:999px;background:#ff5fa2;color:#fff;text-decoration:none;font-weight:700}
  .cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(160px,1fr));gap:14px;padding:0 24px 40px}
  .card{background:#fff;border-radius:16px;padding:18px;box-shadow:0 6px 20px rgba(0,0,0,.06)}
</style>
</head>
<body>
<header>
  <h1>${esc(title.charAt(0).toUpperCase() + title.slice(1))}</h1>
  <p>Site créé par Raphaël, l'agent développeur de Saraya.</p>
  <a class="btn" href="#">Découvrir</a>
</header>
<div class="cards">
  <div class="card"><b>Rapide</b><p>Une page légère.</p></div>
  <div class="card"><b>Joli</b><p>Des couleurs douces.</p></div>
  <div class="card"><b>Mobile</b><p>Marche sur téléphone.</p></div>
</div>
</body>
</html>`;
    box.innerHTML = `
      <div class="row tabs"><button class="pill on" data-t="code">Code</button><button class="pill" data-t="view">Aperçu</button><button class="ghost dl" style="margin-left:auto">Télécharger</button></div>
      <textarea class="code" spellcheck="false"></textarea>
      <iframe class="view" sandbox="allow-scripts" title="Aperçu du site"></iframe>
      <div class="row"><button class="go">▶ Lancer le site</button></div>`;
    const code = box.querySelector(".code"), view = box.querySelector(".view");
    code.value = starter;
    const show = t => { box.querySelectorAll(".tabs .pill").forEach(p => p.classList.toggle("on", p.dataset.t === t)); code.style.display = t === "code" ? "" : "none"; view.style.display = t === "view" ? "" : "none"; };
    box.querySelectorAll(".tabs .pill").forEach(p => p.onclick = () => { if (p.dataset.t === "view") view.srcdoc = code.value; show(p.dataset.t); });
    box.querySelector(".go").onclick = () => { view.srcdoc = code.value; show("view"); api.say("raphael", "Le site est lancé, regarde l'aperçu !"); };
    box.querySelector(".dl").onclick = () => download("site.html", code.value, "text/html");
    view.srcdoc = code.value; show("view");
  },

  /* Tom : recherche */
  tom(box, prefill, api) {
    const notes = localStorage.getItem("saraya.tom.notes") || "";
    box.innerHTML = `
      <input class="in" placeholder="Que veux-tu chercher ?" value="${esc(prefill)}">
      <div class="row"><button class="go">🔎 Chercher sur le web</button><button class="ghost wiki">Wikipédia</button><button class="ghost news">Actualités</button></div>
      <label class="lab">Notes de Tom</label>
      <textarea class="notes" rows="5" placeholder="Les résultats importants…">${esc(notes)}</textarea>
      <p class="note">Les recherches s'ouvrent dans le navigateur. Le résumé automatique demandera le moteur de Saraya.</p>`;
    const q = () => encodeURIComponent(box.querySelector(".in").value.trim());
    const open = url => { if (!q()) return; window.open(url, "_blank", "noopener"); api.say("tom", "J'ouvre la recherche pour toi."); };
    box.querySelector(".go").onclick = () => open("https://duckduckgo.com/?q=" + q());
    box.querySelector(".wiki").onclick = () => open("https://fr.wikipedia.org/w/index.php?search=" + q());
    box.querySelector(".news").onclick = () => open("https://news.google.com/search?hl=fr&gl=FR&ceid=FR:fr&q=" + q());
    box.querySelector(".notes").oninput = e => localStorage.setItem("saraya.tom.notes", e.target.value);
  },

  /* Nathan : messages et réseaux sociaux */
  nathan(box, prefill, api) {
    box.innerHTML = `
      <div class="row plat">${[["X", 280], ["Instagram", 2200], ["TikTok", 2200], ["SMS", 160], ["E-mail", 5000]].map(([n, m], i) => `<button class="pill ${i ? "" : "on"}" data-m="${m}">${n}</button>`).join("")}</div>
      <textarea class="in" rows="5" placeholder="Écris ton message…">${esc(prefill)}</textarea>
      <div class="count"></div>
      <div class="tags"></div>
      <div class="row"><button class="go">Partager</button><button class="ghost copy">Copier</button></div>`;
    let max = 280;
    const inp = box.querySelector(".in"), count = box.querySelector(".count"), tags = box.querySelector(".tags");
    const upd = () => {
      const n = [...inp.value].length; count.textContent = `${n} / ${max} caractères`; count.classList.toggle("over", n > max);
      const words = [...new Set(inp.value.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").match(/[a-z]{5,}/g) || [])].slice(0, 5);
      tags.innerHTML = words.map(w => `<button class="tag">#${w}</button>`).join("");
      tags.querySelectorAll(".tag").forEach(t => t.onclick = () => { inp.value += (inp.value.endsWith(" ") ? "" : " ") + t.textContent; upd(); });
    };
    box.querySelectorAll(".plat .pill").forEach(p => p.onclick = () => { max = +p.dataset.m; box.querySelectorAll(".plat .pill").forEach(q => q.classList.toggle("on", q === p)); upd(); });
    inp.oninput = upd; upd();
    box.querySelector(".copy").onclick = () => { copy(inp.value); api.say("nathan", "Message copié !"); };
    box.querySelector(".go").onclick = async () => {
      if (navigator.share) { try { await navigator.share({ text: inp.value }); } catch (e) { /* annulé */ } }
      else { copy(inp.value); api.say("nathan", "Le partage n'existe pas ici, j'ai copié le message."); }
    };
  },

  /* Ethel : palettes de couleurs */
  ethel(box, prefill, api) {
    const named = { rose: "#ff5fa2", rouge: "#ef4444", bleu: "#3b6cf6", vert: "#10b981", violet: "#8b5cf6", jaune: "#facc15", orange: "#f59e0b", noir: "#1f2330", gris: "#8a8f9c" };
    const start = Object.keys(named).find(k => prefill.toLowerCase().includes(k));
    box.innerHTML = `
      <div class="row"><input type="color" class="col" value="${start ? named[start] : "#ff5fa2"}"><button class="pill on" data-h="ana">Douce</button><button class="pill" data-h="comp">Contraste</button><button class="pill" data-h="tri">Joyeuse</button></div>
      <div class="pal"></div>
      <div class="mock"><b>Aperçu</b><p>Un exemple de carte avec ta palette.</p><span>Bouton</span></div>
      <p class="note">Touche une couleur pour copier son code.</p>`;
    let mode = "ana";
    const pal = box.querySelector(".pal"), col = box.querySelector(".col"), mock = box.querySelector(".mock");
    const render = () => {
      const [h, s, l] = hexToHsl(col.value);
      const hs = mode === "ana" ? [h, h + 25, h - 25, h + 50, h] : mode === "comp" ? [h, h + 180, h, h + 180, h] : [h, h + 120, h + 240, h + 60, h];
      const ls = mode === "ana" ? [l, l + 12, l - 10, 92, 18] : [l, l, 88, 30, 96];
      const cols = hs.map((x, i) => hslToHex(x, Math.min(90, s), Math.max(8, Math.min(96, ls[i]))));
      pal.innerHTML = cols.map(c => `<button style="background:${c}" data-c="${c}"><span>${c}</span></button>`).join("");
      pal.querySelectorAll("button").forEach(b => b.onclick = () => { copy(b.dataset.c); api.say("ethel", `Couleur ${b.dataset.c} copiée 🎨`); });
      mock.style.cssText = `background:${cols[3]};color:${cols[4]};border-color:${cols[0]}`;
      mock.querySelector("span").style.cssText = `background:${cols[0]};color:#fff`;
    };
    col.oninput = render;
    box.querySelectorAll(".pill").forEach(p => p.onclick = () => { mode = p.dataset.h; box.querySelectorAll(".pill").forEach(q => q.classList.toggle("on", q === p)); render(); });
    render();
  },

  /* Sarah : tableau des tâches de l'équipe */
  sarah(box, prefill, api) {
    const list = api.tasks();
    box.innerHTML = `<p class="lab">Tâches confiées à l'équipe</p>
      ${list.length ? `<ul class="tasks">${list.slice().reverse().map(t => `<li style="--c:${byId[t.agent].c}"><b>${esc(byId[t.agent].name)}</b> ${esc(t.what)}<small>${t.time}</small></li>`).join("")}</ul>`
        : `<p class="note">Aucune tâche pour l'instant. Demande par exemple « crée-moi un site » ou « lance la traduction ».</p>`}`;
  },
};

/* ------------------------------ Aides ------------------------------ */
const norm = s => s.toLowerCase().replace(/[’]/g, "'").trim();
function offlineTranslate(txt, dir) {
  const dict = dir === "fr" ? PHRASES : PHRASES.map(([f, h]) => [h, f]);
  const map = new Map(dict.map(([k, v]) => [norm(k), v]));
  const whole = map.get(norm(txt).replace(/[!?.,;:]+$/, ""));
  if (whole) return { text: whole, missing: [] };
  // sinon : mot à mot, en essayant d'abord les expressions de 2 ou 3 mots
  const words = norm(txt).replace(/[!?.,;:«»"]/g, " ").split(/\s+/).filter(Boolean);
  const out = [], missing = [];
  for (let i = 0; i < words.length;) {
    let hit = null;
    for (let n = 3; n >= 1 && !hit; n--) { const k = words.slice(i, i + n).join(" "); if (map.has(k)) hit = [map.get(k), n]; }
    if (hit) { out.push(hit[0]); i += hit[1]; } else { out.push(words[i]); missing.push(words[i]); i++; }
  }
  return { text: out.join(" "), missing };
}
export function speakText(text, lang) {
  if (!("speechSynthesis" in window) || !text) return;
  const u = new SpeechSynthesisUtterance(text); u.lang = lang;
  speechSynthesis.cancel(); speechSynthesis.speak(u);
}
function copy(t) {
  const old = () => { // dans les applications, le presse-papiers moderne peut être bloqué
    const a = document.createElement("textarea"); a.value = t; a.style.cssText = "position:fixed;opacity:0";
    document.body.appendChild(a); a.select(); try { document.execCommand("copy"); } catch (e) { /* rien */ } a.remove();
  };
  if (navigator.clipboard && window.isSecureContext) navigator.clipboard.writeText(t).catch(old); else old();
}
function download(name, text, type) {
  const url = URL.createObjectURL(new Blob([text], { type }));
  const l = document.createElement("a"); l.href = url; l.download = name; l.click(); setTimeout(() => URL.revokeObjectURL(url), 1000);
}
function hexToHsl(hex) {
  const n = parseInt(hex.slice(1), 16); let r = (n >> 16) / 255, g = (n >> 8 & 255) / 255, b = (n & 255) / 255;
  const mx = Math.max(r, g, b), mn = Math.min(r, g, b); let h = 0, s = 0; const l = (mx + mn) / 2;
  if (mx !== mn) { const d = mx - mn; s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn);
    h = mx === r ? (g - b) / d + (g < b ? 6 : 0) : mx === g ? (b - r) / d + 2 : (r - g) / d + 4; h *= 60; }
  return [h, s * 100, l * 100];
}
function hslToHex(h, s, l) {
  h = ((h % 360) + 360) % 360; s /= 100; l /= 100;
  const k = n => (n + h / 30) % 12, a = s * Math.min(l, 1 - l);
  const f = n => Math.round(255 * (l - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1))))).toString(16).padStart(2, "0");
  return "#" + f(0) + f(8) + f(4);
}
