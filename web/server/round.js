// One round, with no networking: players, answers, noise and the thing in the cellar.
import { BOARDS, DEN, EXIT, EXIT_REACH, FRONT, LAIR, REACH, ROOMS, RUN, SPOTS, START, WALK,
  blocked, clear, dist, path } from '../shared/map.js';
import { QUESTIONS } from './questions.js';

export const SECONDS = 300, PENALTY = 15;
const SLEEP = 45;                           // wakes by itself after this long
const CATCH = 0.95, SAFE = 5;               // metres; seconds of grace after being caught
const ROAM = 1.7, HUNT = 3.5;               // m/s: a hunt beats walking, running beats a hunt
const LISTEN = 2.5;                         // seconds it waits where it heard something

export function shuffle(list, rng) {
  const a = [...list];
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(rng() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}

// How far a voice carries to the monster, in metres. Level is 0 (silent) to 1 (shouting).
export const voiceNoise = level => level < 0.12 ? 0 : 2 + level * 16;

// Five questions in five rooms. An answer never starts in the room its question is in.
export function layout(rng) {
  for (;;) {
    const picked = [], used = new Set();
    for (const q of shuffle(QUESTIONS, rng)) {
      if (picked.length === 5) break;
      if (q.slice(1).some(a => used.has(a))) continue;
      q.slice(1).forEach(a => used.add(a));
      picked.push(q);
    }
    const walls = shuffle(BOARDS.filter(b => b.room !== LAIR), rng);
    const boards = picked.map((q, i) => ({ id: i, text: q[0], ...walls[i], solved: false }));
    const spots = shuffle(SPOTS, rng);
    const items = [];
    picked.forEach((q, qi) => q.slice(1).forEach((label, ai) => {
      const s = spots.findIndex(s => s.room !== boards[qi].room);
      if (s < 0) return;
      const [spot] = spots.splice(s, 1);
      items.push({ label, q: qi, right: ai === 0, home: spot, x: spot.x, z: spot.z, by: null, gone: false });
    }));
    if (items.length < 15) continue;
    // Shuffled so an item's number says nothing about whether it is right.
    return { boards, items: shuffle(items, rng).map((it, id) => ({ ...it, id })) };
  }
}

export class Round {
  constructor(ids, rng = Math.random) {
    this.rng = rng;
    Object.assign(this, layout(rng));
    this.left = SECONDS;
    this.age = 0;
    this.over = null;                       // { won, left }
    this.events = [];
    this.players = new Map();
    ids.forEach((id, i) => this.players.set(id, {
      id, x: START.x - 0.9 + i * 0.6, z: START.z, yaw: 0, pitch: 0, level: 0, step: 0, item: null,
      safe: SAFE, here: true, caught: 0, budget: 1, moved: 0,
    }));
    this.monster = { ...DEN, yaw: 0, mode: 'sleep', route: [], wait: 0 };
  }

  say(type, data = {}) { this.events.push({ type, ...data }); }
  get solved() { return this.boards.filter(b => b.solved).length; }

  // The page moves its own player; the server refuses walls and speeding.
  // Returns false when the page has to be put back.
  move(id, m) {
    const p = this.players.get(id);
    if (!p || this.over) return true;
    if (![m.x, m.z, m.yaw, m.pitch, m.level].every(Number.isFinite)) return false;
    p.yaw = m.yaw; p.pitch = m.pitch; p.level = Math.max(0, Math.min(1, m.level));
    const d = dist(p, m);
    if (d > p.budget || blocked(m.x, m.z, 0.25)) return false;
    p.budget -= d; p.moved += d;
    p.x = m.x; p.z = m.z;
    return true;
  }

  drop(p) {
    if (p.item === null) return;
    const it = this.items[p.item];
    it.by = null; it.x = p.x; it.z = p.z;
    p.item = null;
  }

  leave(id) {
    const p = this.players.get(id);
    if (p) { this.drop(p); p.here = false; p.level = 0; }
  }

  back(id) { const p = this.players.get(id); if (p) { p.here = true; p.budget = 1; } }

  // One button does it all: answer the question here, else swap or pick up, else put down.
  use(id, wanted) {
    const p = this.players.get(id);
    if (!p || !p.here || this.over) return;
    const board = this.boards.find(b => !b.solved && dist(p, b) < REACH && clear(p, { x: b.x, z: b.z + 0.1 }));
    if (p.item !== null && board) {
      const it = this.items[p.item];
      p.item = null; it.by = null;
      if (it.right && it.q === board.id) {
        it.gone = true; board.solved = true; board.answer = it.label;
        this.say('right', { by: id, board: board.id, answer: it.label, room: board.room });
        this.noise(board, 6);
        if (this.solved === this.boards.length) this.say('open');
      } else {
        it.x = it.home.x; it.z = it.home.z;
        this.say('wrong', { by: id, x: board.x, z: board.z, answer: it.label });
        this.noise(board, 60);
      }
      return;
    }
    const near = this.items.filter(it => !it.gone && it.by === null && dist(p, it) < REACH && clear(p, it))
      .sort((a, b) => (b.id === wanted) - (a.id === wanted) || dist(p, a) - dist(p, b))[0];
    this.drop(p);
    if (near) { near.by = id; p.item = near.id; this.say('take', { by: id }); }
    else this.say('drop', { by: id });
  }

  // Walls soak up some of the sound. The monster goes for whatever is loudest to it.
  noise(from, reach) {
    const m = this.monster;
    if (m.mode === 'gone' || reach <= 0) return;
    const heard = reach * (clear(from, m) ? 1 : 0.7) - dist(from, m);
    if (heard > 0 && (!this.heard || heard > this.heard.heard)) this.heard = { heard, x: from.x, z: from.z };
  }

  go(to, mode) { this.monster.mode = mode; this.monster.route = path(this.monster, to); }

  tick(dt) {
    if (this.over) return;
    this.age += dt;
    this.left -= dt;
    for (const p of this.players.values()) {
      if (!p.here) continue;
      p.safe = Math.max(0, p.safe - dt);
      p.budget = Math.min(3, p.budget + RUN * 1.15 * dt);
      p.step = p.step * 0.7 + (p.moved / dt) * 0.3;
      p.moved = 0;
      if (p.safe > 0) continue;
      this.noise(p, Math.max(voiceNoise(p.level), p.step > WALK * 1.15 ? 8 : p.step > 0.6 ? 2.5 : 0));
    }
    this.hunt(dt);
    this.heard = null;

    const here = [...this.players.values()].filter(p => p.here);
    if (this.solved === this.boards.length && here.length && here.every(p => dist(p, EXIT) < EXIT_REACH))
      this.over = { won: true, left: Math.max(0, this.left) };
    else if (this.left <= 0) { this.left = 0; this.over = { won: false, left: 0 }; }
  }

  hunt(dt) {
    const m = this.monster;
    if (m.mode === 'gone') {                // back in the cellar after a catch
      if ((m.wait -= dt) <= 0) m.mode = 'listen';
      return;
    }
    if (this.heard) {
      if (m.mode === 'sleep') this.say('wake');
      else if (m.mode !== 'hunt') this.say('hunt');
      const h = this.heard;
      this.go(h, 'hunt');
      m.wait = LISTEN;
    } else if (m.mode === 'sleep') {
      if (this.age < SLEEP) return;
      this.say('wake');
      m.mode = 'listen'; m.wait = 0;
    }
    if (m.route.length === 0) {
      if ((m.wait -= dt) > 0) { m.mode = 'listen'; m.yaw += dt * 1.5; }
      else {
        const r = ROOMS[Math.floor(this.rng() * ROOMS.length)];
        this.go({ x: r.x0 + 2 + this.rng() * 3, z: r.z0 + 1 + this.rng() * 3 }, 'roam');
        m.wait = 1;
      }
    }
    let step = (m.mode === 'hunt' ? HUNT : ROAM) * dt;
    while (m.route.length && step > 0) {
      const n = m.route[0], d = dist(m, n);
      if (d > 0.01) m.yaw = Math.atan2(-(n.x - m.x), -(n.z - m.z));
      if (d <= step) { m.x = n.x; m.z = n.z; m.route.shift(); step -= d; }
      else { m.x += (n.x - m.x) * step / d; m.z += (n.z - m.z) * step / d; step = 0; }
    }
    for (const p of this.players.values()) {
      if (!p.here || p.safe > 0 || dist(p, m) > CATCH || !clear(p, m)) continue;
      this.drop(p);
      p.x = START.x; p.z = START.z; p.safe = SAFE; p.caught++; p.budget = 1; p.step = 0;
      this.left = Math.max(0, this.left - PENALTY);
      this.say('caught', { by: p.id, x: p.x, z: p.z });
      Object.assign(m, DEN, { mode: 'gone', wait: 8, route: [] });
      break;
    }
  }
}
