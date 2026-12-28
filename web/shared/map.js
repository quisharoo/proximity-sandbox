// The house, used by both the server and the page. One tile is one metre; y is up.
export const W = 25, H = 22;
const RW = 8, RH = 7;                       // room pitch, including one wall

export const ROOMS = [
  { name: 'Library',  color: 0x7a5540 }, { name: 'Kitchen',    color: 0x86845a }, { name: 'Nursery', color: 0x8a5f78 },
  { name: 'Study',    color: 0x47705a }, { name: 'Hall',       color: 0x75695c }, { name: 'Bathroom', color: 0x4f7f8c },
  { name: 'Bedroom',  color: 0x5c5a8c }, { name: 'Front hall', color: 0x8a7346 }, { name: 'Cellar',  color: 0x5a5a5a },
];
export const FRONT = 7, LAIR = 8;

ROOMS.forEach((r, i) => { r.x0 = 1 + (i % 3) * RW; r.z0 = 1 + Math.floor(i / 3) * RH; });

// Pairs of neighbouring rooms with no doorway. Every room still has two ways out.
const SHUT = new Set(['1-2', '6-7']);

const solid = new Uint8Array(W * H);        // 0 floor, 1 wall, 2 furniture
export const at = (x, z) => (x < 0 || z < 0 || x >= W || z >= H) ? 1 : solid[z * W + x];
const set = (x, z, v) => { solid[z * W + x] = v; };

for (let z = 0; z < H; z++) for (let x = 0; x < W; x++) if (x % RW === 0 || z % RH === 0) set(x, z, 1);
for (let i = 0; i < 9; i++) {
  const { x0, z0 } = ROOMS[i];
  if (i % 3 < 2 && !SHUT.has(`${i}-${i + 1}`)) { set(x0 + 7, z0 + 2, 0); set(x0 + 7, z0 + 3, 0); }
  if (i < 6 && !SHUT.has(`${i}-${i + 3}`)) { set(x0 + 3, z0 + 6, 0); set(x0 + 4, z0 + 6, 0); }
}

// Two tables per room hold the answers. The question goes on the north wall.
export const SPOTS = [], BOARDS = [];
ROOMS.forEach((r, i) => {
  BOARDS.push({ room: i, x: r.x0 + 1.4, z: r.z0 + 0.06 });
  if (i === FRONT) return;
  for (const [dx, dz] of [[6, 0], [0, 5]]) {
    set(r.x0 + dx, r.z0 + dz, 2);
    SPOTS.push({ room: i, x: r.x0 + dx + 0.5, z: r.z0 + dz + 0.5 });
  }
  set(r.x0 + 6, r.z0 + 5, 2);               // a cupboard, for cover
});

export const EXIT = { x: ROOMS[FRONT].x0 + 4, z: ROOMS[FRONT].z0 + 6 };
export const START = { x: ROOMS[FRONT].x0 + 3.5, z: ROOMS[FRONT].z0 + 3 };
export const DEN = { x: ROOMS[LAIR].x0 + 3.5, z: ROOMS[LAIR].z0 + 3.5 };

export const WALK = 2.6, RUN = 4.4, RADIUS = 0.3, REACH = 2.1, EXIT_REACH = 2.6;

export const dist = (a, b) => Math.hypot(a.x - b.x, a.z - b.z);

export function roomAt(x, z) {
  return Math.min(2, Math.max(0, Math.floor(z / RH))) * 3 + Math.min(2, Math.max(0, Math.floor(x / RW)));
}

export function blocked(x, z, r = RADIUS) {
  for (let tz = Math.floor(z - r); tz <= Math.floor(z + r); tz++)
    for (let tx = Math.floor(x - r); tx <= Math.floor(x + r); tx++) {
      if (!at(tx, tz)) continue;
      const nx = Math.max(tx, Math.min(x, tx + 1)), nz = Math.max(tz, Math.min(z, tz + 1));
      if ((nx - x) ** 2 + (nz - z) ** 2 < r * r - 1e-9) return true;
    }
  return false;
}

// Slides along walls: each axis moves only if it is free.
export function slide(p, dx, dz) {
  const steps = Math.max(1, Math.ceil(Math.hypot(dx, dz) / 0.15));
  for (let i = 0; i < steps; i++) {
    if (!blocked(p.x + dx / steps, p.z)) p.x += dx / steps;
    if (!blocked(p.x, p.z + dz / steps)) p.z += dz / steps;
  }
}

// Only walls block sight and sound; furniture is low.
export function clear(a, b) {
  const n = Math.ceil(dist(a, b) / 0.1);
  for (let i = 1; i < n; i++)
    if (at(Math.floor(a.x + (b.x - a.x) * i / n), Math.floor(a.z + (b.z - a.z) * i / n)) === 1) return false;
  return true;
}

// Shortest way over floor tiles, as tile centres. Empty if there is none.
export function path(from, to) {
  const start = Math.floor(from.z) * W + Math.floor(from.x), end = Math.floor(to.z) * W + Math.floor(to.x);
  const came = new Int32Array(W * H).fill(-1);
  const queue = [start];
  came[start] = start;
  for (let q = 0; q < queue.length && came[end] < 0; q++) {
    const c = queue[q], x = c % W, z = (c - x) / W;
    for (const [dx, dz] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
      const n = (z + dz) * W + x + dx;
      if (at(x + dx, z + dz) || came[n] >= 0) continue;
      came[n] = c; queue.push(n);
    }
  }
  if (came[end] < 0) return [];
  const out = [];
  for (let c = end; c !== start; c = came[c]) out.push({ x: c % W + 0.5, z: Math.floor(c / W) + 0.5 });
  return out.reverse();
}
