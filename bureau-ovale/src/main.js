// Bureau ovale Saraya : la 3D, le chat et Sarah qui répartit le travail.
// Le chat et la 3D partagent la même équipe : ce qui est écrit dans l'un se voit dans l'autre.
import * as THREE from "three";
import { OrbitControls } from "three/examples/jsm/controls/OrbitControls.js";
import { AGENTS, byId, LOGO, ROOMS, OVAL, VISIT, MEET, pathToOval } from "./data.js";
import { buildWorld } from "./scene.js";
import { makeRobot, updateRobot, go, teleport, face } from "./robots.js";
import { openScreen, closeScreen, isOpen, speakText } from "./tools.js";

const $ = s => document.querySelector(s);

// Pont vers l'application : Android (window.SarayaAndroid) ou iPhone (webkit.messageHandlers.saraya).
// Sans application (navigateur), native = null et la page utilise les outils du navigateur.
const pending = {}; let reqId = 0;
const iosH = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.saraya;
const native = window.SarayaAndroid ? {
  speak: (t, p) => window.SarayaAndroid.speak(t, p),
  stop: () => window.SarayaAndroid.stopSpeaking(),
  listen: () => window.SarayaAndroid.listen(),
  reply: async t => window.SarayaAndroid.reply(t) || null,
} : iosH ? {
  speak: (t, p) => iosH.postMessage({ type: "speak", text: t, pitch: p }),
  stop: () => iosH.postMessage({ type: "stop" }),
  listen: () => iosH.postMessage({ type: "listen" }),
  reply: t => new Promise(res => {
    const id = ++reqId; pending[id] = res; iosH.postMessage({ type: "reply", id, text: t });
    setTimeout(() => { if (pending[id]) { delete pending[id]; res(null); } }, 8000);
  }),
} : null;
const stageEl = $("#stage"), overlay = $("#overlay"), chat = $("#chat");

/* ============================ Rendu 3D ============================ */
const renderer = new THREE.WebGLRenderer({ antialias: true, powerPreference: "high-performance" });
renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
renderer.outputColorSpace = THREE.SRGBColorSpace;
renderer.toneMapping = THREE.ACESFilmicToneMapping; renderer.toneMappingExposure = 1.05;
renderer.shadowMap.enabled = true; renderer.shadowMap.type = THREE.PCFSoftShadowMap;
stageEl.appendChild(renderer.domElement);

const scene = new THREE.Scene();
scene.background = new THREE.Color("#eef3ea");
scene.fog = new THREE.Fog("#eef3ea", 45, 90);
const camera = new THREE.PerspectiveCamera(38, 1, 0.1, 200);
scene.add(new THREE.HemisphereLight("#ffffff", "#c9b99c", 1.0));
const sun = new THREE.DirectionalLight("#fff4e0", 2.2);
sun.position.set(9, 20, 12); sun.castShadow = true;
const mobile = matchMedia("(pointer:coarse)").matches;
sun.shadow.mapSize.set(mobile ? 1024 : 2048, mobile ? 1024 : 2048);
Object.assign(sun.shadow.camera, { left: -17, right: 17, top: 13, bottom: -13, near: 1, far: 60 });
sun.shadow.bias = -0.0005; sun.shadow.normalBias = 0.02;
scene.add(sun);
scene.add(new THREE.AmbientLight("#ffffff", 0.25));

buildWorld(scene);

const controls = new OrbitControls(camera, renderer.domElement);
controls.enableDamping = true; controls.dampingFactor = 0.08;
controls.minDistance = 5; controls.maxDistance = 48;
controls.minPolarAngle = 0.25; controls.maxPolarAngle = 1.22;
controls.target.set(0, 0, 0.5);

function resize() {
  const w = stageEl.clientWidth, h = stageEl.clientHeight; if (!w || !h) return;
  renderer.setSize(w, h); camera.aspect = w / h; camera.updateProjectionMatrix();
  document.body.classList.toggle("narrow", w < 560);
}
function homeView() {
  const w = stageEl.clientWidth, h = stageEl.clientHeight, portrait = h > w * 1.1;
  if (portrait) { // téléphone en hauteur : on regarde depuis le côté, le bâtiment tient en hauteur
    const dist = Math.min(48, 30 / Math.max(0.42, w / h));
    camera.position.set(-dist * 0.55, dist * 0.84, 0.5);
  } else {
    const dist = Math.max(22, 26 * Math.min(1.4, 1.6 / (w / h)));
    camera.position.set(0, dist * 0.78, dist * 0.68);
  }
  controls.target.set(0, 0, 0.5); focus = null;
}
addEventListener("resize", resize);

/* ============================ Mascottes ============================ */
const robots = {};
for (const a of AGENTS) {
  const r = makeRobot(a); robots[a.id] = r; scene.add(r.root);
  teleport(r, a.home, a.boss ? { x: 0, z: 5 } : { x: a.home.x - a.side, z: a.home.z });
}
const deskLook = a => a.boss ? { x: 0, z: 5 } : { x: a.home.x - a.side, z: a.home.z };

/* ============================ Étiquettes ============================ */
const tags = {}, bubbles = {}, roomTags = [];
for (const a of AGENTS) {
  const t = document.createElement("div"); t.className = "tag"; t.style.setProperty("--c", a.c);
  t.innerHTML = `<span class="ic" style="background:${a.c}">${LOGO[a.id]}</span><span><b>${a.name.toUpperCase()}</b><small class="st">${a.boss ? "Patronne" : "à son bureau"}</small></span>`;
  t.onclick = () => tapAgent(a.id);
  overlay.appendChild(t); tags[a.id] = t;
}
for (const r of ROOMS.concat([{ name: "Bureau ovale · Sarah", cx: 0, cz: -3.4, accent: "#ff5fa2" }])) {
  const d = document.createElement("div"); d.className = "roomTag"; d.textContent = r.name; d.style.setProperty("--c", r.accent);
  overlay.appendChild(d); roomTags.push({ d, p: new THREE.Vector3(r.cx, 2.25, r.cz - (r.d ? r.d / 2 - 0.2 : 0)) });
}
function setStatus(id, s) { robots[id].status = s; tags[id].querySelector(".st").textContent = s; }

const v = new THREE.Vector3();
function project(p, out) {
  v.copy(p).project(camera);
  out.x = (v.x + 1) / 2 * stageEl.clientWidth; out.y = (1 - v.y) / 2 * stageEl.clientHeight; out.vis = v.z < 1;
  return out;
}
const tmp = {};
function placeOverlay() {
  const W = stageEl.clientWidth;
  for (const id in robots) {
    const r = robots[id];
    project(v.set(r.pos.x, 1.75, r.pos.z), tmp);
    const t = tags[id]; t.style.transform = `translate(${tmp.x}px,${tmp.y}px) translate(-50%,-100%)`; t.style.display = tmp.vis ? "" : "none";
    const b = bubbles[id];
    if (b) {
      const half = b.offsetWidth / 2, bx = Math.max(half + 6, Math.min(W - half - 6, tmp.x));
      b.style.transform = `translate(${bx}px,${tmp.y - 34}px) translate(-50%,-100%)`;
      b.style.setProperty("--tail", (tmp.x - bx) + "px");
    }
  }
  for (const rt of roomTags) { project(rt.p, tmp); rt.d.style.transform = `translate(${tmp.x}px,${tmp.y}px) translate(-50%,-50%)`; rt.d.style.display = tmp.vis ? "" : "none"; }
}

/* ============================ Caméra qui suit ============================ */
let focus = null, userHold = 0;
controls.addEventListener("start", () => { userHold = 5; });
function follow(target) { focus = target; }
function updateFocus(dt) {
  if (userHold > 0) { userHold -= dt; return; }
  if (!focus) return;
  const p = focus.pos ? focus.pos : focus;
  const goal = new THREE.Vector3(p.x, 0, p.z + 0.3);
  const delta = goal.sub(controls.target).multiplyScalar(Math.min(1, dt * 2.5));
  controls.target.add(delta); camera.position.add(delta);
}

/* ============================ Boucle ============================ */
let last = performance.now();
const textMode = () => document.body.classList.contains("textmode");
function loop(now) {
  const dt = Math.min(0.2, (now - last) / 1000); last = now;
  for (const id in robots) updateRobot(robots[id], dt);   // la vie continue même en mode texte
  if (!textMode()) { updateFocus(dt); controls.update(); renderer.render(scene, camera); placeOverlay(); }
  requestAnimationFrame(loop);
}

/* ============================ Conversation partagée ============================ */
const history = [];
function avatar(a) {
  return `<svg class="av" viewBox="0 0 40 40"><rect x="2" y="4" width="36" height="33" rx="9" fill="${a.head}"/><rect x="6" y="9" width="28" height="20" rx="6" fill="#151a26"/>
  <rect x="12" y="13.5" width="5" height="7" rx="1.5" fill="${a.glow}"/><rect x="23" y="13.5" width="5" height="7" rx="1.5" fill="${a.glow}"/>
  <path d="M16 23.5q4 3 8 0" stroke="${a.glow}" stroke-width="2" fill="none" stroke-linecap="round"/>${a.boss ? '<path d="M11 5V0l4 3 5-4 5 4 4-3v5z" fill="#ffcf3f"/>' : ""}</svg>`;
}
function addMsg(who, text) {
  history.push({ who, text });
  const d = document.createElement("div"); d.className = who === "me" ? "msg me" : "msg";
  if (who === "me") { const b = document.createElement("div"); b.className = "b"; b.textContent = text; d.appendChild(b); }
  else {
    const a = byId[who]; d.style.setProperty("--c", a.c); d.insertAdjacentHTML("beforeend", avatar(a));
    const b = document.createElement("div"); b.className = "b"; const n = document.createElement("b"); n.textContent = a.name;
    b.appendChild(n); b.appendChild(document.createTextNode(text)); d.appendChild(b);
  }
  chat.appendChild(d); chat.scrollTop = chat.scrollHeight;
  updateMini();
}
function sysMsg(t) { history.push({ who: "sys", text: t }); const d = document.createElement("div"); d.className = "sys"; d.textContent = t; chat.appendChild(d); chat.scrollTop = chat.scrollHeight; updateMini(); }
function updateMini() { // dernière ligne visible en mode 3D
  const m = history[history.length - 1]; if (!m) return;
  $("#mini").textContent = m.who === "me" ? "Toi : " + m.text : m.who === "sys" ? m.text : byId[m.who].name + " : " + m.text;
}

let voiceOn = false;
const PITCH = { sarah: 1.15, yohan: 0.9, raphael: 1.0, tom: 0.85, nathan: 1.05, ethel: 1.25 };
function say(id, text) {
  return new Promise(res => {
    addMsg(id, text);
    const r = robots[id];
    if (bubbles[id]) bubbles[id].remove();
    const b = document.createElement("div"); b.className = "bubble"; b.style.setProperty("--c", byId[id].c); b.textContent = text;
    overlay.appendChild(b); bubbles[id] = b;
    r.talking = true;
    let done = false;
    const end = () => {
      if (done) return; done = true; r.talking = false;
      setTimeout(() => { if (bubbles[id] === b) { b.remove(); delete bubbles[id]; } }, 2200);
      res();
    };
    if (voiceOn && native) { // voix du téléphone
      native.speak(text, PITCH[id] || 1);
      setTimeout(end, Math.min(9000, 1500 + text.length * 70));
    } else if (voiceOn && "speechSynthesis" in window) {
      const u = new SpeechSynthesisUtterance(text); u.lang = "fr-FR"; u.pitch = PITCH[id] || 1; u.rate = 1.05;
      u.onend = end; u.onerror = end; speechSynthesis.speak(u);
      setTimeout(end, 12000);
    } else setTimeout(end, Math.min(4200, 1100 + text.length * 38));
  });
}
const wait = ms => new Promise(r => setTimeout(r, ms));

/* ============================ Sarah, la patronne ============================ */
const INTENTS = [
  ["yohan", /tradu|hébreu|hebreu|ivrit|en anglais|langue/i],
  ["raphael", /\bcod|site|appli|programm|\bbug|html|développ|dévelop|page web/i],
  ["nathan", /message|mail|sms|whatsapp|poste|publi|réseau|instagram|tiktok|facebook|twitter|écri[st]|rédig/i],
  ["ethel", /design|logo|dessin|couleur|palette|image|affiche|créa/i],
  ["tom", /cherch|recherch|actu|info|wiki|voyage|histoire|qui est|c'est quoi|météo/i],
];
const deaccent = s => s.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase();
function pickAgent(text) {
  const t = deaccent(text);
  for (const a of AGENTS) if (!a.boss && new RegExp("\\b" + deaccent(a.name) + "\\b").test(t)) return a.id;
  for (const [id, re] of INTENTS) if (re.test(text)) return id;
  return null;
}
function extract(id, text) {
  let m;
  const quoted = text.match(/[«"“]([^»"”]+)[»"”]/) || text.match(/:\s*(.+)$/);
  if (quoted) return quoted[1].trim();
  if (id === "yohan" && (m = text.match(/tradu\w*\s+(?:(?:moi|de|du|des|la phrase|le texte|le mot|ça|ceci)\s+)*(.+)/i))) {
    const s = m[1].replace(/\s*(en|vers l'?|vers)\s*(hébreu|hebreu|français|francais)\s*$/i, "").trim();
    return /^(tout de suite|maintenant|stp|s'il te pla[iî]t)?$/i.test(s) ? "" : s;
  }
  if (id === "raphael" && (m = text.match(/site\s*(?:internet|web)?\s*(?:pour|de|sur|d')\s*(.+)/i))) return m[1].trim();
  if (id === "tom" && (m = text.match(/(?:cherche|recherche|trouve)\w*\s+(?:moi\s+)?(?:des infos|les actualités|l'actualité)?\s*(?:sur|de|du|des)?\s*(.+)/i))) return m[1].trim();
  if (id === "nathan" && (m = text.match(/message\s+(?:à\s+\S+\s+)?(?:pour\s+(?:lui\s+)?dire\s+(?:que\s+)?)?(.+)/i))) return m[1].trim();
  if (id === "ethel") return text;
  return "";
}

const tasks = [];
let queue = Promise.resolve(), busy = 0;
function enqueue(job) { busy++; queue = queue.then(job).catch(e => console.error(e)).finally(() => busy--); return queue; }

async function delegate(id, text) {
  const a = byId[id], sarah = robots.sarah, r = robots[id];
  const what = extract(id, text);
  tasks.push({ agent: id, what: text, time: new Date().toLocaleTimeString("fr-FR", { hour: "2-digit", minute: "2-digit" }) });
  follow(sarah);
  await say("sarah", `Compris ! ${a.name}, viens me voir s'il te plaît, j'ai besoin de toi pour ${a.job}.`);
  // l'agent se lève et va voir Sarah
  sysMsg(`${a.name} se lève et va voir Sarah`);
  setStatus(id, "va voir Sarah"); follow(r);
  const route = pathToOval(a).concat([VISIT[a.side]]);
  await go(r, route, sarah.pos);
  face(sarah, r.pos);
  follow({ x: 0, z: -1 });
  await say("sarah", `${a.name}, on nous demande : « ${text} ». C'est pour toi.`);
  await say(id, `D'accord Sarah, je m'en occupe tout de suite !`);
  face(sarah, { x: 0, z: 5 });
  // il retourne à son bureau
  sysMsg(`${a.name} retourne à son bureau`);
  setStatus(id, "retourne à son bureau"); follow(r);
  await go(r, route.slice().reverse().slice(1).concat([a.home]), deskLook(a));
  setStatus(id, "travaille");
  await say(id, `Je suis à mon bureau. Je t'affiche mon écran !`);
  showScreen(id, what);
}
function showScreen(id, prefill) {
  setStatus(id, "travaille");
  openScreen(id, prefill, {
    say: (aid, t) => say(aid, t),
    engine: window.SarayaBureau.engine,
    tasks: () => tasks,
    onClose: () => { if (!byId[id].boss) setStatus(id, "à son bureau"); },
  });
}

let meeting = false;
async function startMeeting() {
  if (meeting) return say("sarah", "On est déjà en réunion 🙂");
  meeting = true; $("#banner").classList.add("on");
  sysMsg("— Réunion dans le bureau ovale —");
  follow(robots.sarah);
  await say("sarah", "Tout le monde dans le bureau ovale, réunion ! 📣");
  const sarahP = robots.sarah.pos;
  await Promise.all(AGENTS.filter(a => !a.boss).map((a, i) => wait(i * 350).then(() => {
    setStatus(a.id, "va en réunion");
    return go(robots[a.id], pathToOval(a).concat([MEET[a.id]]), sarahP).then(() => setStatus(a.id, "en réunion"));
  })));
  follow({ x: 0, z: -0.5 });
  await say("sarah", "Merci d'être là. On fait le point, chacun son tour !");
  await say("yohan", "Les traductions français–hébreu sont prêtes.");
  await say("raphael", "L'application avance, je corrige les derniers bugs.");
  await say("tom", "J'ai rassemblé les actualités importantes du jour.");
  await say("nathan", "Les messages et les vidéos de la semaine sont prêts.");
  await say("ethel", "Et moi j'ai de nouvelles idées de design !");
  await say("sarah", "Parfait, l'équipe ! Écris « fin » pour qu'on retourne aux bureaux.");
}
async function endMeeting() {
  if (!meeting) return say("sarah", "Il n'y a pas de réunion en cours.");
  await say("sarah", "Fin de la réunion, merci à tous ! 👏");
  await Promise.all(AGENTS.filter(a => !a.boss).map((a, i) => wait(i * 250).then(() => {
    setStatus(a.id, "retourne à son bureau");
    const back = [MEET[a.id]].concat(pathToOval(a).reverse(), [a.home]);
    return go(robots[a.id], back, deskLook(a)).then(() => setStatus(a.id, "à son bureau"));
  })));
  meeting = false; $("#banner").classList.remove("on");
  sysMsg("— Chacun est retourné à son bureau —");
}

async function sarahAnswers(text) {
  follow(robots.sarah);
  const eng = window.SarayaBureau.engine;
  if (/^(bonjour|salut|coucou|bonsoir)/i.test(text.trim())) return say("sarah", "Bonjour ! Je suis Sarah, la patronne. Dis-moi ce que tu veux et j'envoie le bon agent.");
  if (/^merci/i.test(text.trim())) return say("sarah", "Avec plaisir ! L'équipe est toujours là pour toi.");
  if (eng.reply) { // moteur de l'application, s'il est branché
    try { const ans = await eng.reply("sarah", text, history); if (ans && String(ans).trim()) return say("sarah", String(ans).trim()); } catch (e) { /* repli */ }
  }
  return say("sarah", "Je répartis le travail dans l'équipe. Demande par exemple : « crée-moi un site », « lance la traduction », « cherche les actualités », « écris un message » ou « fais-moi une palette de couleurs ».");
}

function handle(text) {
  text = text.trim(); if (!text) return;
  addMsg("me", text);
  enqueue(async () => {
    if (/^(fin|fin de (la )?réunion|retour)\b/i.test(text)) return endMeeting();
    if (/réunion|reunion|meeting/i.test(text)) return startMeeting();
    if (/tâches|taches|liste des/i.test(text)) { await say("sarah", "Voici les tâches de l'équipe."); return showScreen("sarah", ""); }
    if (meeting) await endMeeting();
    const id = pickAgent(text);
    if (id) return delegate(id, text);
    return sarahAnswers(text);
  });
}

/* ============================ Toucher un agent ============================ */
const ray = new THREE.Raycaster(), ndc = new THREE.Vector2();
let downAt = null;
renderer.domElement.addEventListener("pointerdown", e => { downAt = { x: e.clientX, y: e.clientY }; });
renderer.domElement.addEventListener("pointerup", e => {
  if (!downAt || Math.hypot(e.clientX - downAt.x, e.clientY - downAt.y) > 8) return;
  const rc = renderer.domElement.getBoundingClientRect();
  ndc.set((e.clientX - rc.left) / rc.width * 2 - 1, -((e.clientY - rc.top) / rc.height) * 2 + 1);
  ray.setFromCamera(ndc, camera);
  const hit = ray.intersectObjects(Object.values(robots).map(r => r.root), true)[0];
  if (hit) tapAgent(hit.object.userData.agentId);
});
function tapAgent(id) {
  const a = byId[id];
  follow(robots[id]);
  if (busy) return say(id, `Je suis ${a.name}. On termine d'abord la tâche en cours !`);
  if (a.boss) { enqueue(async () => { await say("sarah", "Je suis Sarah, la patronne. Voici les tâches de l'équipe."); showScreen("sarah", ""); }); return; }
  enqueue(async () => {
    if (robots[id].pos.distanceTo(new THREE.Vector3(a.home.x, 0, a.home.z)) > 0.2) return say(id, `Je suis ${a.name}, je m'occupe de ${a.job}.`);
    await say(id, `Je suis ${a.name}, je m'occupe de ${a.job}. Voici mon écran !`);
    showScreen(id, "");
  });
}

/* ============================ Interface ============================ */
$("#form").onsubmit = e => { e.preventDefault(); const i = $("#input"); handle(i.value); i.value = ""; };
const chips = [["🌐 Crée-moi un site", "Crée-moi un site pour ma boutique"], ["🔤 Lance la traduction", "Lance la traduction de bonjour"],
  ["🔎 Cherche les actus", "Cherche les actualités sur l'intelligence artificielle"], ["✉️ Écris un message", "Écris un message : Bonne journée à tous !"],
  ["🎨 Une palette", "Fais-moi une palette de couleurs rose"], ["📣 Réunion", "Réunion"], ["🚪 Fin", "Fin"]];
for (const [label, msg] of chips) { const b = document.createElement("button"); b.type = "button"; b.className = "chip"; b.textContent = label; b.onclick = () => handle(msg); $("#chips").appendChild(b); }

const b3d = $("#b3d"), bText = $("#bText");
b3d.onclick = () => { document.body.classList.remove("textmode"); b3d.classList.add("on"); bText.classList.remove("on"); resize(); };
bText.onclick = () => { document.body.classList.add("textmode"); bText.classList.add("on"); b3d.classList.remove("on"); chat.scrollTop = chat.scrollHeight; };
$("#mini").onclick = () => bText.onclick();
$("#home").onclick = () => homeView();
$("#zin").onclick = () => { camera.position.lerp(controls.target, 0.25); };
$("#zout").onclick = () => { camera.position.sub(controls.target).multiplyScalar(1.3).add(controls.target); };

// Voix : l'utilisateur parle, les agents répondent à voix haute
$("#voice").onclick = () => {
  voiceOn = !voiceOn; $("#voice").classList.toggle("on", voiceOn);
  if (!voiceOn) { if (native) native.stop(); else if ("speechSynthesis" in window) speechSynthesis.cancel(); }
};
const SR = window.SpeechRecognition || window.webkitSpeechRecognition;
$("#mic").onclick = () => {
  if (native) { // micro du téléphone
    voiceOn = true; $("#voice").classList.add("on"); $("#mic").classList.add("rec");
    native.listen(); return;
  }
  if (!SR) { sysMsg("Le micro n'est pas disponible dans ce navigateur. Dans l'application, il passera par la reconnaissance vocale du téléphone."); return; }
  const rec = new SR(); rec.lang = "fr-FR"; rec.interimResults = false;
  voiceOn = true; $("#voice").classList.add("on");
  $("#mic").classList.add("rec");
  rec.onresult = e => handle(e.results[0][0].transcript);
  rec.onend = () => $("#mic").classList.remove("rec");
  rec.onerror = () => $("#mic").classList.remove("rec");
  rec.start();
};

/* ============================ Pour brancher le vrai moteur ============================
   SarayaBureau.engine.reply     = async (agentId, texte, historique) => "réponse de Sarah"
   SarayaBureau.engine.translate = async (texte, "fr", "he") => "traduction"
   SarayaBureau.send("crée-moi un site")   // envoyer un message comme l'utilisateur          */
window.SarayaBureau = {
  engine: native ? { reply: (id, t) => native.reply(t) } : {},
  send: handle, say, agents: AGENTS, history, tasks, openScreen: showScreen, closeScreen,
  // appelés par l'application Android / iPhone
  heard: t => { $("#mic").classList.remove("rec"); if (t) handle(t); },
  micEnded: msg => { $("#mic").classList.remove("rec"); if (msg) sysMsg(msg); },
  resolve: (id, value) => { const f = pending[id]; if (f) { delete pending[id]; f(value || null); } },
  back: () => { if (isOpen()) { closeScreen(); return true; } if (textMode()) { b3d.onclick(); return true; } return false; },
};

resize(); homeView();
requestAnimationFrame(loop);
sysMsg("Bienvenue dans le bureau ovale de Saraya — toute l'équipe voit cette discussion");
setTimeout(() => say("sarah", "Bonjour ! Je suis Sarah, la patronne. Dis-moi ce que tu veux, j'envoie le bon agent."), 700);
