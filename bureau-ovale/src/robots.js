// Mascottes Saraya : petits robots cubes, avec marche, parole et clignement des yeux.
import * as THREE from "three";
import { RoundedBoxGeometry } from "three/examples/jsm/geometries/RoundedBoxGeometry.js";
import { mat, emblemTexture } from "./scene.js";

function rbox(parent, w, h, d, material, x, y, z, r = 0.06) {
  const m = new THREE.Mesh(new RoundedBoxGeometry(w, h, d, 3, r), material);
  m.position.set(x, y, z); m.castShadow = true; m.receiveShadow = true; parent.add(m); return m;
}
function pivot(parent, x, y, z) { const g = new THREE.Group(); g.position.set(x, y, z); parent.add(g); return g; }

export function makeRobot(a) {
  const root = new THREE.Group();           // position au sol + orientation
  const body = pivot(root, 0, 0, 0);        // sautille
  const main = mat(a.c), headM = mat(a.head), dark = mat("#2b2f3a");
  const glow = mat(a.glow, { emissive: a.glow, emissiveIntensity: 0.9 });

  // jambes (articulées à la hanche)
  const legL = pivot(body, -0.12, 0.24, 0), legR = pivot(body, 0.12, 0.24, 0);
  rbox(legL, 0.14, 0.24, 0.15, dark, 0, -0.12, 0, 0.04);
  rbox(legR, 0.14, 0.24, 0.15, dark, 0, -0.12, 0, 0.04);
  // corps
  rbox(body, 0.52, 0.38, 0.4, main, 0, 0.42, 0, 0.08);
  const chest = new THREE.Mesh(new THREE.CircleGeometry(0.11, 32), new THREE.MeshStandardMaterial({ map: emblemTexture(a.id, "rgba(0,0,0,.25)"), transparent: true }));
  chest.position.set(0, 0.42, 0.202); body.add(chest);
  // bras
  const armL = pivot(body, -0.31, 0.58, 0), armR = pivot(body, 0.31, 0.58, 0);
  rbox(armL, 0.1, 0.3, 0.13, mat(a.c, { color: new THREE.Color(a.c).multiplyScalar(0.85) }), 0, -0.14, 0, 0.04);
  rbox(armR, 0.1, 0.3, 0.13, mat(a.c, { color: new THREE.Color(a.c).multiplyScalar(0.85) }), 0, -0.14, 0, 0.04);
  // tête avec écran-visage
  const head = pivot(body, 0, 0.62, 0);
  rbox(head, 0.74, 0.58, 0.62, headM, 0, 0.29, 0, 0.11);
  rbox(head, 0.6, 0.4, 0.04, mat("#151a26", { roughness: 0.3 }), 0, 0.29, 0.3, 0.06);
  const eyeL = rbox(head, 0.09, 0.13, 0.02, glow, -0.13, 0.33, 0.325, 0.02);
  const eyeR = rbox(head, 0.09, 0.13, 0.02, glow, 0.13, 0.33, 0.325, 0.02);
  const mouth = rbox(head, 0.14, 0.03, 0.02, glow, 0, 0.2, 0.325, 0.01);
  const top = new THREE.Mesh(new THREE.CircleGeometry(0.17, 32), new THREE.MeshStandardMaterial({ map: emblemTexture(a.id, "rgba(255,255,255,.25)"), transparent: true }));
  top.rotation.x = -Math.PI / 2; top.position.set(0, 0.585, 0); head.add(top);
  const back = new THREE.Mesh(new THREE.CircleGeometry(0.15, 32), new THREE.MeshStandardMaterial({ map: emblemTexture(a.id, "rgba(0,0,0,.2)"), transparent: true }));
  back.rotation.y = Math.PI; back.position.set(0, 0.3, -0.312); head.add(back);
  // antenne
  const ant = new THREE.Mesh(new THREE.CylinderGeometry(0.015, 0.015, 0.16, 8), dark); ant.position.set(0, 0.66, 0); head.add(ant);
  const bulb = new THREE.Mesh(new THREE.SphereGeometry(0.055, 16, 12), mat(a.boss ? "#ffd34d" : a.c, { emissive: a.boss ? "#ffb800" : a.c, emissiveIntensity: 0.5 }));
  bulb.position.set(0, 0.75, 0); head.add(bulb);
  if (a.boss) { // couronne de la patronne
    const gold = mat("#ffcf3f", { metalness: 0.4, roughness: 0.35 });
    for (let i = 0; i < 5; i++) {
      const ang = i / 5 * Math.PI * 2, c = new THREE.Mesh(new THREE.ConeGeometry(0.06, 0.16, 4), gold);
      c.position.set(Math.cos(ang) * 0.2, 0.66, Math.sin(ang) * 0.17); c.castShadow = true; head.add(c);
    }
    const ring = new THREE.Mesh(new THREE.TorusGeometry(0.2, 0.025, 8, 24), gold); ring.rotation.x = Math.PI / 2; ring.scale.z = 0.85; ring.position.y = 0.59; head.add(ring);
  }
  root.traverse(o => { if (o.isMesh) o.userData.agentId = a.id; });

  return {
    a, root, body, legL, legR, armL, armR, head, eyeL, eyeR, mouth,
    pos: new THREE.Vector3(a.home.x, 0, a.home.z), rot: 0, targetRot: 0,
    path: [], speed: 2.4, walking: false, talking: false, blink: 2 + Math.random() * 3, t: Math.random() * 10,
    lookAfter: null, arrive: null, status: "à son bureau",
  };
}

const angleTo = (from, to) => Math.atan2(to.x - from.x, to.z - from.z);
function lerpAngle(a, b, k) { let d = b - a; while (d > Math.PI) d -= 2 * Math.PI; while (d < -Math.PI) d += 2 * Math.PI; return a + d * k; }

export function go(r, points, lookAt) {
  return new Promise(res => {
    r.path = points.map(p => new THREE.Vector3(p.x, 0, p.z));
    r.lookAfter = lookAt || null; r.arrive = res; r.walking = true;
  });
}
export function teleport(r, p, lookAt) {
  r.pos.set(p.x, 0, p.z); r.path = []; r.walking = false;
  if (lookAt) r.rot = r.targetRot = angleTo(p, lookAt);
  if (r.arrive) { const f = r.arrive; r.arrive = null; f(); }
}
export function face(r, p) { r.targetRot = angleTo(r.pos, p); }

export function updateRobot(r, dt) {
  r.t += dt;
  if (r.path.length) {
    const tgt = r.path[0], d = tgt.clone().sub(r.pos); d.y = 0;
    const dist = d.length(), step = r.speed * dt;
    r.targetRot = Math.atan2(d.x, d.z);
    if (dist <= step) { r.pos.copy(tgt); r.path.shift(); }
    else r.pos.addScaledVector(d.normalize(), step);
    if (!r.path.length) {
      r.walking = false;
      if (r.lookAfter) r.targetRot = angleTo(r.pos, r.lookAfter);
      if (r.arrive) { const f = r.arrive; r.arrive = null; setTimeout(f, 250); }
    }
  }
  r.rot = lerpAngle(r.rot, r.targetRot, Math.min(1, dt * 9));
  r.root.position.copy(r.pos); r.root.rotation.y = r.rot;

  if (r.walking) {
    const s = Math.sin(r.t * 13);
    r.legL.rotation.x = s * 0.6; r.legR.rotation.x = -s * 0.6;
    r.armL.rotation.x = -s * 0.5; r.armR.rotation.x = s * 0.5;
    r.body.position.y = Math.abs(Math.cos(r.t * 13)) * 0.05;
    r.head.rotation.z = 0;
  } else {
    r.legL.rotation.x = r.legR.rotation.x = 0;
    r.body.position.y = Math.sin(r.t * 2.2) * 0.015;
    if (r.talking) {
      r.armR.rotation.x = -0.6 + Math.sin(r.t * 6) * 0.35; r.armL.rotation.x = 0;
      r.head.rotation.x = Math.sin(r.t * 7) * 0.05;
    } else { r.armL.rotation.x *= 0.85; r.armR.rotation.x *= 0.85; r.head.rotation.x *= 0.9; }
  }
  r.mouth.scale.y = r.talking ? 1 + Math.abs(Math.sin(r.t * 16)) * 3.5 : 1;
  r.blink -= dt;
  const closed = r.blink < 0.12;
  r.eyeL.scale.y = r.eyeR.scale.y = closed ? 0.15 : 1;
  if (r.blink < 0) r.blink = 2.5 + Math.random() * 3.5;
}
