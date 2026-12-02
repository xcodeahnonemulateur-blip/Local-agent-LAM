// Construction du bâtiment : sols, murs, fenêtres, portes et mobilier.
import * as THREE from "three";
import { RoundedBoxGeometry } from "three/examples/jsm/geometries/RoundedBoxGeometry.js";
import { LOGO, AGENTS, ROOMS, OVAL } from "./data.js";

export const WALL_H = 1.7;
const WALL_T = 0.16;
const mats = new Map();
export function mat(color, o = {}) {
  const key = color + JSON.stringify(o);
  if (!mats.has(key)) mats.set(key, new THREE.MeshStandardMaterial({ color, roughness: 0.78, metalness: 0, ...o }));
  return mats.get(key);
}
const GLASS = new THREE.MeshStandardMaterial({ color: "#bfe4f7", roughness: 0.1, metalness: 0.1, transparent: true, opacity: 0.28, depthWrite: false });

export function canvasTex(w, h, draw) {
  const c = document.createElement("canvas"); c.width = w; c.height = h;
  const g = c.getContext("2d"); draw(g, c);
  const t = new THREE.CanvasTexture(c); t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = 4;
  t.userData.ctx = g; t.userData.canvas = c;
  return t;
}
export function svgImage(svg, cb) {
  const img = new Image();
  img.onload = () => cb(img);
  img.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(svg);
}
// Emblème rond : fond de couleur + logo blanc
export function emblemTexture(id, color) {
  const t = canvasTex(256, 256, g => {
    g.fillStyle = color; g.beginPath(); g.arc(128, 128, 120, 0, Math.PI * 2); g.fill();
    g.lineWidth = 10; g.strokeStyle = "rgba(255,255,255,.85)"; g.stroke();
  });
  svgImage(LOGO[id], img => { t.userData.ctx.drawImage(img, 52, 52, 152, 152); t.needsUpdate = true; });
  return t;
}

export function box(parent, w, h, d, color, x = 0, y = 0, z = 0, o = {}) {
  const geo = o.round ? new RoundedBoxGeometry(w, h, d, 3, o.round) : new THREE.BoxGeometry(w, h, d);
  const m = new THREE.Mesh(geo, o.material || mat(color, o.matOpts));
  m.position.set(x, y + h / 2, z);
  m.castShadow = o.cast !== false; m.receiveShadow = true;
  parent.add(m);
  return m;
}
function cyl(parent, rt, rb, h, color, x, y, z, seg = 20) {
  const m = new THREE.Mesh(new THREE.CylinderGeometry(rt, rb, h, seg), mat(color));
  m.position.set(x, y + h / 2, z); m.castShadow = true; m.receiveShadow = true; parent.add(m); return m;
}

/* ------------------------- Textures de sol ------------------------- */
function woodTex(base) {
  const t = canvasTex(512, 512, g => {
    g.fillStyle = base; g.fillRect(0, 0, 512, 512);
    for (let row = 0; row < 8; row++) {
      const off = (row % 2) * 128;
      for (let x = -128; x < 512; x += 256) {
        g.fillStyle = `rgba(${row % 3 ? 90 : 60},50,20,${0.04 + ((row * 7 + x) % 5) * 0.012})`;
        g.fillRect(x + off, row * 64, 256, 64);
        g.strokeStyle = "rgba(70,45,20,.22)"; g.lineWidth = 2; g.strokeRect(x + off, row * 64, 256, 64);
      }
    }
  });
  t.wrapS = t.wrapT = THREE.RepeatWrapping;
  return t;
}
function tileTex() {
  const t = canvasTex(256, 256, g => {
    g.fillStyle = "#efe9de"; g.fillRect(0, 0, 256, 256);
    g.strokeStyle = "rgba(150,135,110,.35)"; g.lineWidth = 3;
    for (let i = 0; i <= 256; i += 128) { g.beginPath(); g.moveTo(i, 0); g.lineTo(i, 256); g.moveTo(0, i); g.lineTo(256, i); g.stroke(); }
    g.fillStyle = "rgba(255,255,255,.35)"; g.fillRect(4, 4, 120, 120); g.fillRect(132, 132, 120, 120);
  });
  t.wrapS = t.wrapT = THREE.RepeatWrapping; t.repeat.set(14, 10);
  return t;
}
function carpetTex() {
  const t = canvasTex(1024, 800, g => {
    const W = 1024, H = 800;
    g.fillStyle = "#e8d6b0"; g.fillRect(0, 0, W, H);
    const ell = (rx, ry, fill) => { g.beginPath(); g.ellipse(W / 2, H / 2, rx, ry, 0, 0, Math.PI * 2); g.fillStyle = fill; g.fill(); };
    ell(500, 390, "#d6b35a"); ell(486, 376, "#22355c"); ell(470, 360, "#d6b35a"); ell(462, 352, "#2b4677");
    const gr = g.createRadialGradient(W / 2, H / 2, 40, W / 2, H / 2, 420);
    gr.addColorStop(0, "rgba(255,255,255,.12)"); gr.addColorStop(1, "rgba(0,0,0,.15)");
    g.fillStyle = gr; g.beginPath(); g.ellipse(W / 2, H / 2, 462, 352, 0, 0, Math.PI * 2); g.fill();
    g.strokeStyle = "rgba(214,179,90,.6)"; g.lineWidth = 4;
    g.beginPath(); g.ellipse(W / 2, H / 2, 300, 225, 0, 0, Math.PI * 2); g.stroke();
    for (let i = 0; i < 24; i++) { // petites étoiles dorées
      const a = i / 24 * Math.PI * 2; const x = W / 2 + Math.cos(a) * 380, y = H / 2 + Math.sin(a) * 288;
      g.fillStyle = "#d6b35a"; g.beginPath(); g.arc(x, y, 7, 0, Math.PI * 2); g.fill();
    }
    g.fillStyle = "#d6b35a"; g.font = "700 34px Arial"; g.textAlign = "center";
    g.fillText("S A R A Y A", W / 2, H / 2 + 190);
  });
  svgImage(LOGO.saraya, img => { t.userData.ctx.drawImage(img, 1024 / 2 - 130, 800 / 2 - 150, 260, 260); t.needsUpdate = true; });
  return t;
}

/* ------------------------- Murs ------------------------- */
// Mur droit de (x1,z1) à (x2,z2). door = largeur de la porte (au milieu). windows = fenêtres.
function wall(parent, x1, z1, x2, z2, { door = 0, windows = false, color = "#f4eee3", h = WALL_H } = {}) {
  const L = Math.hypot(x2 - x1, z2 - z1), ang = Math.atan2(z2 - z1, x2 - x1);
  const g = new THREE.Group(); g.position.set(x1, 0, z1); g.rotation.y = -ang; parent.add(g);
  const piece = (a, b, kind) => { // morceau de a à b le long du mur
    const len = b - a; if (len <= 0.01) return; const cx = (a + b) / 2;
    if (kind === "win") {
      box(g, len, 0.75, WALL_T, color, cx, 0, 0);
      const gl = box(g, len, h - 0.95, 0.04, "", cx, 0.75, 0, { material: GLASS, cast: false }); gl.renderOrder = 2;
      box(g, len, 0.2, WALL_T, color, cx, h - 0.2, 0);
      box(g, 0.05, h - 0.95, 0.06, "#ffffff", cx, 0.75, 0); // montant
    } else box(g, len, h, WALL_T, color, cx, 0, 0);
    box(g, len + 0.02, 0.05, WALL_T + 0.06, "#c9b79a", cx, h, 0); // chapeau du mur
  };
  if (door) {
    const a = (L - door) / 2;
    piece(0, a, "solid"); piece(a + door, L, "solid");
    box(g, 0.08, h + 0.05, WALL_T + 0.08, "#b8946a", a, 0, 0); box(g, 0.08, h + 0.05, WALL_T + 0.08, "#b8946a", a + door, 0, 0);
  } else if (windows) {
    const n = Math.max(1, Math.floor((L - 0.6) / 2.2));
    const seg = (L - 0.6) / n;
    piece(0, 0.3, "solid");
    for (let i = 0; i < n; i++) { const s = 0.3 + i * seg; piece(s, s + 0.35, "solid"); piece(s + 0.35, s + seg - 0.35, "win"); piece(s + seg - 0.35, s + seg, "solid"); }
    piece(L - 0.3, L, "solid");
  } else piece(0, L, "solid");
  return g;
}

/* ------------------------- Mobilier ------------------------- */
export function plant(parent, x, z, s = 1) {
  const g = new THREE.Group(); g.position.set(x, 0, z); g.scale.setScalar(s); parent.add(g);
  cyl(g, 0.2, 0.15, 0.36, "#e9e1d3", 0, 0, 0);
  cyl(g, 0.19, 0.19, 0.03, "#6b4a2b", 0, 0.34, 0);
  const leaf = mat("#3f9a5a", { flatShading: true }), leaf2 = mat("#57b56f", { flatShading: true });
  [[0, 0.75, 0, 0.32, leaf], [0.15, 0.6, 0.1, 0.22, leaf2], [-0.14, 0.62, -0.08, 0.24, leaf2], [0.02, 1.0, 0.02, 0.2, leaf2]].forEach(([px, py, pz, r, m]) => {
    const b = new THREE.Mesh(new THREE.IcosahedronGeometry(r, 0), m); b.position.set(px, py, pz); b.castShadow = true; g.add(b);
  });
  return g;
}
function bookshelf(parent, x, z, rot, w = 1.6) {
  const g = new THREE.Group(); g.position.set(x, 0, z); g.rotation.y = rot; parent.add(g);
  box(g, w, 1.5, 0.34, "#8a5a35", 0, 0, 0);
  const cols = ["#e5484d", "#3b82f6", "#f59e0b", "#10b981", "#8b5cf6", "#f4f1ea", "#ec4899"];
  for (let s = 0; s < 3; s++) {
    box(g, w - 0.1, 0.4, 0.05, "#6e4527", 0, 0.1 + s * 0.46, 0.15, { cast: false });
    let px = -w / 2 + 0.12;
    while (px < w / 2 - 0.15) {
      const bw = 0.05 + Math.random() * 0.06, bh = 0.24 + Math.random() * 0.12;
      box(g, bw, bh, 0.22, cols[(Math.random() * cols.length) | 0], px + bw / 2, 0.1 + s * 0.46, 0.18, { cast: false });
      px += bw + 0.012;
    }
  }
  return g;
}
export function desk(parent, x, z, rot, a, { w = 1.5, d = 0.7, big = false } = {}) {
  const g = new THREE.Group(); g.position.set(x, 0, z); g.rotation.y = rot; parent.add(g);
  const wood = big ? "#7a4a2a" : "#a8764a";
  box(g, w, 0.07, d, wood, 0, 0.72, 0, { round: 0.02 });
  if (big) {
    box(g, w - 0.08, 0.7, d - 0.1, wood, 0, 0.02, 0);
    box(g, w - 0.04, 0.04, d - 0.06, "#d6b35a", 0, 0.02, 0, { cast: false });
    const p = new THREE.Mesh(new THREE.PlaneGeometry(0.5, 0.5), new THREE.MeshStandardMaterial({ map: emblemTexture("saraya", "#ff5fa2"), transparent: true }));
    p.position.set(0, 0.38, d / 2 - 0.045 + 0.002); g.add(p);
    // le logo Saraya en entier
    const tex = canvasTex(256, 256, () => {}); svgImage(LOGO.saraya, img => { tex.userData.ctx.drawImage(img, 0, 0, 256, 256); tex.needsUpdate = true; });
    p.material = new THREE.MeshStandardMaterial({ map: tex, transparent: true });
  } else {
    box(g, 0.05, 0.72, d - 0.08, "#8c5f3a", -w / 2 + 0.06, 0, 0);
    box(g, 0.05, 0.72, d - 0.08, "#8c5f3a", w / 2 - 0.06, 0, 0);
    box(g, w - 0.1, 0.4, 0.04, "#8c5f3a", 0, 0.32, d / 2 - 0.06);
    // logo de l'agent devant le bureau
    const p = new THREE.Mesh(new THREE.CircleGeometry(0.16, 32), new THREE.MeshStandardMaterial({ map: emblemTexture(a.id, a.c) }));
    p.position.set(0, 0.52, d / 2 - 0.035); g.add(p);
  }
  // écran tourné vers l'agent (l'agent est derrière, côté -z)
  const scr = new THREE.Group(); scr.position.set(big ? 0.55 : 0, 0.79, -d / 2 + 0.18); g.add(scr);
  box(scr, 0.08, 0.16, 0.08, "#2a2f3d", 0, 0, 0);
  box(scr, big ? 0.6 : 0.56, 0.36, 0.04, "#2a2f3d", 0, 0.14, 0);
  const s = new THREE.Mesh(new THREE.PlaneGeometry(big ? 0.54 : 0.5, 0.3), mat(a.c, { emissive: a.c, emissiveIntensity: 0.55 }));
  s.position.set(0, 0.32, -0.021); s.rotation.y = Math.PI; scr.add(s);
  box(g, 0.42, 0.02, 0.14, "#dfe3ea", big ? 0.4 : 0, 0.79, -d / 2 + 0.36, { cast: false }); // clavier
  if (big) { box(g, 0.16, 0.1, 0.16, "#2f6b45", -0.7, 0.79, -0.05); plant(g, -0.7, -0.05, 0.25).position.y = 0.79; }
  return g;
}
function sofa(parent, x, z, rot, color, w = 1.7) {
  const g = new THREE.Group(); g.position.set(x, 0, z); g.rotation.y = rot; parent.add(g);
  box(g, w, 0.4, 0.8, color, 0, 0.04, 0, { round: 0.08 });
  box(g, w, 0.5, 0.22, color, 0, 0.3, -0.3, { round: 0.08 });
  box(g, 0.2, 0.3, 0.8, color, -w / 2 + 0.1, 0.36, 0, { round: 0.08 });
  box(g, 0.2, 0.3, 0.8, color, w / 2 - 0.1, 0.36, 0, { round: 0.08 });
  box(g, 0.34, 0.26, 0.12, "#f4d06f", -w / 4, 0.44, -0.12, { round: 0.05 });
  return g;
}
function floorLamp(parent, x, z) {
  cyl(parent, 0.18, 0.2, 0.04, "#3a3f4c", x, 0, z);
  cyl(parent, 0.02, 0.02, 1.4, "#3a3f4c", x, 0.04, z, 8);
  const sh = cyl(parent, 0.12, 0.24, 0.3, "#fff6dc", x, 1.4, z);
  sh.material = mat("#fff3d0", { emissive: "#ffe6a0", emissiveIntensity: 0.6 });
}
function rug(parent, x, z, w, d, color, rot = 0) {
  const m = new THREE.Mesh(new RoundedBoxGeometry(w, 0.02, d, 2, 0.05), mat(color));
  m.position.set(x, 0.012, z); m.rotation.y = rot; m.receiveShadow = true; parent.add(m);
}

/* ------------------------- Le bâtiment ------------------------- */
export function buildWorld(scene) {
  const root = new THREE.Group(); scene.add(root);

  // terrain et socle du bâtiment
  const ground = new THREE.Mesh(new THREE.CircleGeometry(60, 48), mat("#cfe3c4"));
  ground.rotation.x = -Math.PI / 2; ground.position.y = -0.31; ground.receiveShadow = true; root.add(ground);
  box(root, 28.6, 0.3, 19.6, "#d3c8b6", 0, -0.31, 0, { round: 0.1 });
  const hall = new THREE.Mesh(new THREE.PlaneGeometry(28.2, 19.2), new THREE.MeshStandardMaterial({ map: tileTex(), roughness: 0.6 }));
  hall.rotation.x = -Math.PI / 2; hall.position.y = 0.0; hall.receiveShadow = true; root.add(hall);

  // mur extérieur bas tout autour (avec entrée devant)
  const X = 14, Z = 9.6;
  wall(root, -X, -Z, X, -Z, { windows: true, color: "#ebe3d4" });
  wall(root, -X, Z, -1.2, Z, { h: 0.5, color: "#ebe3d4" }); wall(root, 1.2, Z, X, Z, { h: 0.5, color: "#ebe3d4" });
  wall(root, -X, -Z, -X, Z, { windows: true, color: "#ebe3d4" }); wall(root, X, -Z, X, Z, { windows: true, color: "#ebe3d4" });

  // les 4 bureaux
  for (const r of ROOMS) {
    const x0 = r.cx - r.w / 2, x1 = r.cx + r.w / 2, z0 = r.cz - r.d / 2, z1 = r.cz + r.d / 2;
    const floor = new THREE.Mesh(new THREE.PlaneGeometry(r.w, r.d), new THREE.MeshStandardMaterial({ map: woodTex(r.floor), roughness: 0.7 }));
    floor.material.map.repeat.set(r.w / 3, r.d / 3);
    floor.rotation.x = -Math.PI / 2; floor.position.set(r.cx, 0.005, r.cz); floor.receiveShadow = true; root.add(floor);
    const innerX = r.side < 0 ? x1 : x0, outerX = r.side < 0 ? x0 : x1;
    const outerZ = r.cz < 0 ? z0 : z1, innerZ = r.cz < 0 ? z1 : z0;
    wall(root, innerX, z0, innerX, z1, { door: 1.5 });               // porte côté couloir
    wall(root, x0, innerZ, x1, innerZ, {});                           // mur côté centre
    wall(root, x0, outerZ, x1, outerZ, { windows: true });            // fenêtres dehors
    // (le mur extérieur du bâtiment ferme le dernier côté)
    rug(root, r.cx + r.side * 0.4, r.cz, 3.2, 2.4, r.accent + "", 0);
    root.children[root.children.length - 1].material = mat(r.accent, { roughness: 1 });
    root.children[root.children.length - 1].material = new THREE.MeshStandardMaterial({ color: new THREE.Color(r.accent).lerp(new THREE.Color("#ffffff"), 0.55), roughness: 1 });
    plant(root, outerX - r.side * -0.55 * -1 + (r.side < 0 ? 0.55 : -0.55), outerZ + (r.cz < 0 ? 0.55 : -0.55), 0.9);
  }
  // décor propre à chaque bureau
  bookshelf(root, -9.5, -8.0, 0);                     // traduction : bibliothèque de dictionnaires
  cyl(root, 0.28, 0.28, 0.02, "#6b4a2b", -7.6, 0, -7.6); // globe
  const globe = new THREE.Mesh(new THREE.SphereGeometry(0.26, 24, 16), mat("#4aa3df")); globe.position.set(-7.6, 0.9, -7.6); globe.castShadow = true; root.add(globe);
  cyl(root, 0.02, 0.02, 0.62, "#6b4a2b", -7.6, 0.02, -7.6, 6);
  sofa(root, 12.2, -7.4, -Math.PI / 4, "#9fb7d6", 1.4);  // développement : canapé
  box(root, 0.5, 0.9, 0.5, "#2a2f3d", 7.6, 0, -7.6);    // serveur
  box(root, 0.44, 0.04, 0.02, "#38f5a0", 7.6, 0.7, -7.34, { matOpts: { emissive: "#38f5a0", emissiveIntensity: 1 } });
  bookshelf(root, 9.5, 8.3, Math.PI, 2.2);               // recherche : grande bibliothèque
  floorLamp(root, 7.4, 7.9);
  // studio : chevalet et caméra
  box(root, 0.06, 1.3, 0.06, "#8a5a35", -7.4, 0, 7.8); box(root, 0.8, 0.6, 0.04, "#ffffff", -7.4, 0.65, 7.72);
  box(root, 0.3, 0.06, 0.12, "#ef4444", -7.55, 1.0, 7.7, { cast: false }); box(root, 0.2, 0.06, 0.12, "#3b6cf6", -7.25, 0.85, 7.7, { cast: false });
  cyl(root, 0.02, 0.02, 1.2, "#2b2f3a", -12.6, 0, 3.6, 6); box(root, 0.3, 0.2, 0.2, "#2b2f3a", -12.6, 1.2, 3.6);

  // bureau ovale de Sarah
  const carpet = new THREE.Mesh(new THREE.CircleGeometry(1, 64), new THREE.MeshStandardMaterial({ map: carpetTex(), roughness: 1 }));
  carpet.rotation.x = -Math.PI / 2; carpet.scale.set(OVAL.rx, OVAL.rz, 1); carpet.position.y = 0.008; carpet.receiveShadow = true; root.add(carpet);
  const N = 44;
  for (let i = 0; i < N; i++) {
    const t0 = i / N * Math.PI * 2, t1 = (i + 1) / N * Math.PI * 2, tm = (t0 + t1) / 2;
    const near = Math.abs(Math.sin(tm)) < 0.22 && Math.abs(Math.cos(tm)) > 0.9; // portes gauche et droite
    if (near) continue;
    const x0 = Math.cos(t0) * OVAL.rx, z0 = Math.sin(t0) * OVAL.rz, x1 = Math.cos(t1) * OVAL.rx, z1 = Math.sin(t1) * OVAL.rz;
    const front = Math.sin(tm) > 0.15; // côté caméra : muret + verre pour bien voir dedans
    if (front) {
      const L = Math.hypot(x1 - x0, z1 - z0) + 0.04, ang = Math.atan2(z1 - z0, x1 - x0);
      const g = new THREE.Group(); g.position.set((x0 + x1) / 2, 0, (z0 + z1) / 2); g.rotation.y = -ang; root.add(g);
      box(g, L, 0.55, WALL_T, "#f6f0e4", 0, 0, 0);
      box(g, L, 0.05, WALL_T + 0.06, "#d6b35a", 0, 0.55, 0);
      const gl = box(g, L, 1.1, 0.03, "", 0, 0.6, 0, { material: GLASS, cast: false }); gl.renderOrder = 2;
      box(g, L + 0.02, 0.05, 0.07, "#d6b35a", 0, 1.7, 0, { cast: false });
    } else {
      const win = i % 3 === 1;
      wall(root, x0 - (x1 - x0) * 0.02, z0 - (z1 - z0) * 0.02, x1 + (x1 - x0) * 0.02, z1 + (z1 - z0) * 0.02,
        { h: 2.1, color: "#f8f3ea", windows: false });
      if (win) { // grandes fenêtres derrière Sarah
        const L = Math.hypot(x1 - x0, z1 - z0) * 0.7, ang = Math.atan2(z1 - z0, x1 - x0);
        const g = new THREE.Group(); g.position.set((x0 + x1) / 2 * 0.985, 0, (z0 + z1) / 2 * 0.985); g.rotation.y = -ang; root.add(g);
        box(g, L, 1.15, 0.03, "#9fd0ef", 0, 0.6, 0, { cast: false, matOpts: { emissive: "#bfe4f7", emissiveIntensity: 0.35 } });
        box(g, L + 0.1, 0.06, 0.06, "#ffffff", 0, 0.57, 0, { cast: false }); box(g, 0.04, 1.15, 0.05, "#ffffff", 0, 0.6, 0, { cast: false });
      }
    }
  }
  // poteaux dorés de chaque porte du bureau ovale
  for (const s of [-1, 1]) for (const dz of [-0.75, 0.75]) cyl(root, 0.07, 0.07, 2.1, "#d6b35a", s * OVAL.rx * 0.995, 0, dz, 12);

  desk(root, 0, OVAL.deskZ, 0, AGENTS[0], { w: 2.4, d: 0.95, big: true });
  bookshelf(root, 0, -3.05, 0, 1.8);
  plant(root, -1.75, -2.5, 0.85); plant(root, 1.75, -2.5, 0.85);
  sofa(root, -2.85, 1.55, Math.PI / 2, "#f2e6cf", 1.5); sofa(root, 2.85, 1.55, -Math.PI / 2, "#f2e6cf", 1.5);
  cyl(root, 0.5, 0.5, 0.05, "#7a4a2a", 0, 0.4, 2.1, 32); cyl(root, 0.06, 0.06, 0.4, "#7a4a2a", 0, 0, 2.1, 8);
  box(root, 0.22, 0.12, 0.16, "#ffffff", 0.1, 0.45, 2.1, { round: 0.03 });

  // couloirs : plantes et bancs
  plant(root, -5.2, -8.6, 1); plant(root, 5.2, -8.6, 1); plant(root, -5.2, 8.6, 1); plant(root, 5.2, 8.6, 1);
  plant(root, -2.2, 8.7, 0.8); plant(root, 2.2, 8.7, 0.8);
  sofa(root, 0, -8.7, 0, "#c7d3e6", 2.2);

  // bureaux des agents (devant eux, tourné vers la porte)
  for (const a of AGENTS) {
    if (a.boss) continue;
    const dir = -a.side; // l'agent regarde vers le couloir
    desk(root, a.home.x + dir * 0.85, a.home.z, dir > 0 ? Math.PI / 2 : -Math.PI / 2, a);
  }
  return root;
}
