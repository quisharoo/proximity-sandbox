// Draws the house, the answers, the players and the monster.
import * as THREE from 'three';
import { BOARDS, EXIT, FRONT, H, ROOMS, SPOTS, START, W, at, roomAt } from '/shared/map.js';

const HIGH = 2.8, EYE = 1.6;
const PLAYER = [0x6fb7ff, 0xffd166, 0x8be28b, 0xff8fa3];
const canvas = document.getElementById('view');
const gl = new THREE.WebGLRenderer({ canvas, antialias: true, powerPreference: 'high-performance' });
const scene = new THREE.Scene();
scene.background = new THREE.Color(0x07060b);
scene.fog = new THREE.Fog(0x07060b, 5, 17);
export const camera = new THREE.PerspectiveCamera(72, 1, 0.05, 40);
camera.rotation.order = 'YXZ';
scene.add(camera);
scene.add(new THREE.HemisphereLight(0xa8b4e0, 0x3a2c22, 0.75));
const torch = new THREE.SpotLight(0xffe2b8, 9, 16, 0.62, 0.7, 0.75);
torch.position.set(0.15, -0.15, 0);
torch.target.position.set(0, -0.12, -1);
camera.add(torch, torch.target);

const flat = (color, extra) => new THREE.MeshLambertMaterial({ color, ...extra });

// --- the house -------------------------------------------------------------
const one = new THREE.BoxGeometry(1, 1, 1), m4 = new THREE.Matrix4(), tint = new THREE.Color();
function boxes(list) {                      // [x, y, z, sx, sy, sz, colour]
  const mesh = new THREE.InstancedMesh(one, flat(0xffffff), list.length);
  list.forEach(([x, y, z, sx, sy, sz, c], i) => {
    mesh.setMatrixAt(i, m4.makeScale(sx, sy, sz).setPosition(x, y, z));
    mesh.setColorAt(i, tint.set(c));
  });
  mesh.frustumCulled = false;
  scene.add(mesh);
}
const parts = [];
for (let z = 0; z < H; z++) for (let x = 0; x < W; x++) {
  const v = at(x, z), cx = x + 0.5, cz = z + 0.5;
  if (v === 2) continue;
  const door = !v && (x % 8 === 0 || z % 7 === 0);
  if (!v) parts.push([cx, -0.05, cz, 1, 0.1, 1, door ? 0x3b2f27 : new THREE.Color(ROOMS[roomAt(x, z)].color).multiplyScalar((x + z) % 2 ? 0.5 : 0.58)]);
  // The wall between two rooms is painted as thin faces, so each room keeps its own colour.
  if (v || door) parts.push([cx, v ? HIGH / 2 : HIGH - 0.3, cz, 1, v ? HIGH : 0.6, 1, 0x4a4038]);
  if (v) for (const [dx, dz] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
    const nx = x + dx, nz = z + dz;
    if (nx < 0 || nz < 0 || nx >= W || nz >= H || nx % 8 === 0 || nz % 7 === 0) continue;
    const c = ROOMS[roomAt(nx, nz)].color;
    parts.push([cx + dx * 0.505, HIGH / 2, cz + dz * 0.505, dx ? 0.02 : 1, HIGH, dz ? 0.02 : 1, c]);
    parts.push([cx + dx * 0.52, 0.09, cz + dz * 0.52, dx ? 0.03 : 1, 0.18, dz ? 0.03 : 1, 0x2a211b]);
  }
}
parts.push([W / 2, HIGH + 0.05, H / 2, W, 0.1, H, 0x2c2830], [W / 2, -0.12, H / 2, W, 0.1, H, 0x221c18]);
ROOMS.forEach((r, i) => {
  if (i === FRONT) return;
  for (const [dx, dz] of [[6, 0], [0, 5]]) {                       // tables
    const x = r.x0 + dx + 0.5, z = r.z0 + dz + 0.5;
    parts.push([x, 0.78, z, 1, 0.07, 1, 0x8a6240]);
    for (const [a, b] of [[-1, -1], [1, -1], [-1, 1], [1, 1]]) parts.push([x + a * 0.42, 0.38, z + b * 0.42, 0.08, 0.76, 0.08, 0x5e4029]);
  }
  parts.push([r.x0 + 6.5, 0.9, r.z0 + 5.5, 0.96, 1.8, 0.96, 0x4c3626], [r.x0 + 6.5, 0.9, r.z0 + 5.01, 0.03, 1.6, 0.02, 0x241812]);
  parts.push([r.x0 + 3.5, 0.005, r.z0 + 3, 3.4, 0.012, 2.4, new THREE.Color(r.color).multiplyScalar(1.1)]);   // rug
});
boxes(parts);

// --- writing ---------------------------------------------------------------
function sign(text, { w, h, size, ink = '#241a10', paper = '#efe3c8', font = 'Georgia, serif' }) {
  const c = document.createElement('canvas'), k = 256;
  c.width = w * k; c.height = h * k;
  const g = c.getContext('2d');
  if (paper) { g.fillStyle = paper; g.fillRect(0, 0, c.width, c.height); }
  g.fillStyle = ink; g.textAlign = 'center'; g.textBaseline = 'middle';
  let px = size * k, lines;
  for (;; px *= 0.92) {
    g.font = `700 ${px}px ${font}`;
    lines = [''];
    for (const word of text.split(' ')) {
      const next = (lines.at(-1) + ' ' + word).trim();
      if (g.measureText(next).width > c.width * 0.9 && lines.at(-1)) lines.push(word); else lines[lines.length - 1] = next;
    }
    if (lines.length * px * 1.15 < c.height * 0.92 && lines.every(l => g.measureText(l).width < c.width * 0.94)) break;
  }
  lines.forEach((l, i) => g.fillText(l, c.width / 2, c.height / 2 + (i - (lines.length - 1) / 2) * px * 1.15));
  const t = new THREE.CanvasTexture(c);
  t.colorSpace = THREE.SRGBColorSpace;
  t.anisotropy = 4;
  return t;
}

// Room names over the doorways, seen from the room you're leaving.
for (let z = 1; z < H - 1; z++) for (let x = 1; x < W - 1; x++) {
  const across = x % 8 === 0 && z % 7 === 3, down = z % 7 === 0 && x % 8 === 4;
  if (at(x, z) || !(across || down)) continue;
  for (const s of [-1, 1]) {
    const into = across ? roomAt(x + s, z) : roomAt(x, z + s);
    const m = new THREE.Mesh(new THREE.PlaneGeometry(1.5, 0.36), new THREE.MeshBasicMaterial({ map: sign(ROOMS[into].name, { w: 1.5, h: 0.36, size: 0.24, paper: '#1d1712', ink: '#e8b877' }) }));
    if (across) { m.position.set(x + 0.5 - s * 0.53, 2.46, z + 1); m.rotation.y = -s * Math.PI / 2; }
    else { m.position.set(x + 1, 2.46, z + 0.5 - s * 0.53); m.rotation.y = s > 0 ? Math.PI : 0; }
    scene.add(m);
  }
}

const door = new THREE.Mesh(new THREE.BoxGeometry(2, 2.3, 0.12), flat(0x7a2f22));
door.position.set(EXIT.x, 1.15, EXIT.z - 0.05);
const exitSign = new THREE.Mesh(new THREE.PlaneGeometry(1.5, 0.36), new THREE.MeshBasicMaterial({ map: sign('WAY OUT', { w: 1.5, h: 0.36, size: 0.24, paper: '#1d1712', ink: '#8be28b' }) }));
exitSign.position.set(EXIT.x, 2.55, EXIT.z - 0.03);
exitSign.rotation.y = Math.PI;
const moon = new THREE.PointLight(0xa9c8ff, 0, 9, 1);
moon.position.set(EXIT.x, 1.6, EXIT.z - 0.6);
scene.add(door, exitSign, moon);

// --- things that change each round -----------------------------------------
const stuff = new THREE.Group();
scene.add(stuff);
let boards = [], items = [], bodies = new Map();
const tones = [0xc9553d, 0x3f7fae, 0x5b9a5b, 0xb98a2f, 0x8a5fa8];

export function build(round, me) {
  stuff.traverse(o => { o.geometry?.dispose(); o.material?.map?.dispose(); o.material?.dispose(); });
  stuff.clear();
  bodies = new Map();
  boards = round.boards.map(b => {
    const mesh = new THREE.Mesh(new THREE.PlaneGeometry(2.3, 1.15), new THREE.MeshBasicMaterial({ color: 0xc9c2b4 }));
    mesh.position.set(b.x, 1.6, b.z);
    stuff.add(mesh);
    const board = { ...b, mesh };
    write(board);
    return board;
  });
  items = round.items.map(i => {
    const g = new THREE.Group();
    const box = new THREE.Mesh(new THREE.BoxGeometry(0.46, 0.3, 0.3), flat(tones[i.id % tones.length]));
    const label = new THREE.Sprite(new THREE.SpriteMaterial({ map: sign(i.label, { w: 1.5, h: 0.38, size: 0.27 }), depthWrite: false }));
    label.scale.set(1.05, 0.266, 1);
    label.position.y = 0.4;
    g.add(box, label);
    stuff.add(g);
    return { ...i, g, label };
  });
  round.players.forEach((p, i) => {
    if (p.id === me) return;
    const g = new THREE.Group(), c = PLAYER[i % PLAYER.length];
    const body = new THREE.Mesh(new THREE.CapsuleGeometry(0.27, 0.75, 4, 12), flat(c, { emissive: c, emissiveIntensity: 0.12 }));
    body.position.y = 0.66;
    const head = new THREE.Group();
    head.position.y = 1.45;
    head.add(new THREE.Mesh(new THREE.SphereGeometry(0.23, 16, 12), flat(0xf0d2b4, { emissive: 0xf0d2b4, emissiveIntensity: 0.12 })));
    for (const s of [-1, 1]) { const e = new THREE.Mesh(new THREE.SphereGeometry(0.035, 8, 6), new THREE.MeshBasicMaterial({ color: 0x111111 })); e.position.set(s * 0.08, 0.04, -0.21); head.add(e); }
    const mouth = new THREE.Mesh(new THREE.SphereGeometry(0.05, 10, 8), new THREE.MeshBasicMaterial({ color: 0x5a1a1a }));
    mouth.position.set(0, -0.08, -0.2);
    const lamp = new THREE.PointLight(0xffd9a0, 1.6, 4.5, 1.4);
    lamp.position.set(0, 0, -0.5);
    head.add(mouth, lamp);
    const tag = new THREE.Sprite(new THREE.SpriteMaterial({ map: sign(p.name, { w: 1.5, h: 0.3, size: 0.24, paper: '', ink: '#ffffff' }), depthWrite: false }));
    tag.scale.set(1.1, 0.22, 1); tag.position.y = 1.95;
    g.add(body, head, tag);
    g.visible = false;
    stuff.add(g);
    bodies.set(p.id, { g, head, mouth });
  });
  door.visible = true; moon.intensity = 0;
}

function write(b) {
  b.mesh.material.map?.dispose();
  b.mesh.material.map = b.answer ? sign(b.answer, { w: 2.3, h: 1.15, size: 0.3, paper: '#3f6b45', ink: '#eaffea' }) : sign(b.text, { w: 2.3, h: 1.15, size: 0.24 });
  b.mesh.material.needsUpdate = true;
}

export function solve(id, answer) { const b = boards[id]; b.answer = answer; write(b); }
export function openDoor() { door.visible = false; moon.intensity = 14; }

// --- the monster -----------------------------------------------------------
const thing = new THREE.Group();
{
  const skin = flat(0x15121b);
  const body = new THREE.Mesh(new THREE.ConeGeometry(0.5, 2.1, 9), skin); body.position.y = 1.05;
  const head = new THREE.Mesh(new THREE.SphereGeometry(0.3, 14, 10), skin); head.position.set(0, 2.1, -0.08); head.scale.set(0.85, 1.2, 0.9);
  const maw = new THREE.Mesh(new THREE.SphereGeometry(0.13, 12, 8), new THREE.MeshBasicMaterial({ color: 0xff3a22 })); maw.position.set(0, 1.98, -0.27); maw.scale.set(0.8, 1.7, 0.5); maw.name = 'maw';
  thing.add(body, head, maw);
  for (const s of [-1, 1]) {                                     // big ears, no eyes
    const ear = new THREE.Mesh(new THREE.ConeGeometry(0.16, 0.62, 7), flat(0x3a2630)); ear.position.set(s * 0.36, 2.35, 0); ear.rotation.z = -s * 0.75;
    const arm = new THREE.Mesh(new THREE.CylinderGeometry(0.045, 0.03, 1.5, 6), skin); arm.position.set(s * 0.42, 1.05, -0.22); arm.rotation.set(0.35, 0, s * 0.18);
    thing.add(ear, arm);
  }
  const glow = new THREE.PointLight(0xff3a22, 1.5, 4, 1.2); glow.position.set(0, 1.9, -0.5);
  thing.add(glow);
  thing.visible = false;
  scene.add(thing);
}

// --- every frame -----------------------------------------------------------
export function draw(view, time) {
  camera.position.set(view.x, EYE + view.bob, view.z);
  camera.rotation.set(view.pitch, view.yaw, 0);
  for (const [id, b] of bodies) {
    const p = view.players.get(id);
    b.g.visible = !!p;
    if (!p) continue;
    b.g.position.set(p.x, 0, p.z);
    b.g.rotation.y = p.yaw;
    b.head.rotation.x = p.pitch * 0.7;
    b.mouth.scale.y = 0.3 + p.level * 2.6;
  }
  items.forEach((it, i) => {
    const s = view.items[i];
    it.g.visible = !!s;
    if (!s) return;
    if (Array.isArray(s)) {
      const table = SPOTS.some(t => t.x === s[0] && t.z === s[1]);
      it.g.position.set(s[0], table ? 0.97 : 0.15, s[1]);
      it.g.rotation.y = 0; it.g.scale.setScalar(1);
      it.label.visible = Math.hypot(s[0] - view.x, s[1] - view.z) < 5;
    } else if (s === view.me) {
      const c = Math.cos(view.yaw), n = Math.sin(view.yaw);
      it.g.position.set(view.x + 0.3 * c - 0.75 * n, EYE - 0.42 + view.bob, view.z - 0.3 * n - 0.75 * c);
      it.g.rotation.y = view.yaw; it.g.scale.setScalar(0.55); it.label.visible = false;
    } else {
      const p = view.players.get(s);
      it.g.visible = !!p;
      if (p) { it.g.position.set(p.x - 0.45 * Math.sin(p.yaw), 0.95, p.z - 0.45 * Math.cos(p.yaw)); it.g.rotation.y = p.yaw; it.g.scale.setScalar(0.8); it.label.visible = Math.hypot(p.x - view.x, p.z - view.z) < 5; }
    }
  });
  const m = view.monster;
  thing.visible = !!m;
  if (m) {
    const asleep = m.mode === 'sleep' || m.mode === 'gone', hunting = m.mode === 'hunt';
    thing.position.set(m.x, Math.sin(time * (hunting ? 11 : 2)) * 0.04, m.z);
    thing.rotation.set(hunting ? -0.18 : 0, m.yaw, Math.sin(time * (hunting ? 9 : 1.5)) * 0.04);
    thing.scale.setScalar(1).setY(asleep ? 0.62 : 1);
    thing.getObjectByName('maw').scale.y = asleep ? 0.3 : hunting ? 1.9 + Math.sin(time * 14) * 0.5 : 1;
  }
  gl.render(scene, camera);
}

// Behind the menus: a slow look round the front hall.
export function idle(time) {
  camera.position.set(START.x, EYE, START.z - 1);
  camera.rotation.set(0, Math.sin(time * 0.12) * 0.7, 0);
  gl.render(scene, camera);
}

function fit() {
  gl.setPixelRatio(Math.min(devicePixelRatio, 2));
  gl.setSize(innerWidth, innerHeight, false);
  camera.aspect = innerWidth / innerHeight;
  camera.fov = camera.aspect < 1 ? 82 : 70;
  camera.updateProjectionMatrix();
}
addEventListener('resize', fit);
fit();
