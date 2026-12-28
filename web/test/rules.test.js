import assert from 'node:assert/strict';
import { test } from 'node:test';
import { BOARDS, DEN, EXIT, FRONT, LAIR, REACH, ROOMS, SPOTS, START, blocked, clear, dist, path, slide } from '../shared/map.js';
import { QUESTIONS } from '../server/questions.js';
import { PENALTY, Round, SECONDS, layout, voiceNoise } from '../server/round.js';

// Small repeatable random numbers.
const seeded = s => () => { s = (s + 0x6D2B79F5) | 0; let t = Math.imul(s ^ s >>> 15, 1 | s); t ^= t + Math.imul(t ^ t >>> 7, 61 | t); return ((t ^ t >>> 14) >>> 0) / 2 ** 32; };
const round = (ids = [1, 2]) => new Round(ids, seeded(1));
const run = (r, seconds) => { for (let i = 0; i < seconds * 20; i++) r.tick(0.05); };
const put = (r, id, at) => { const p = r.players.get(id); p.x = at.x; p.z = at.z; p.safe = 0; return p; };
const beside = s => ({ x: s.x, z: s.z + (blocked(s.x, s.z + 1) ? -1 : 1) });

test('every room, table, question and the exit can be reached', () => {
  for (const r of ROOMS) assert.ok(path(START, { x: r.x0 + 3.5, z: r.z0 + 3 }).length || r === ROOMS[FRONT], r.name);
  for (const s of SPOTS) assert.ok(!blocked(beside(s).x, beside(s).z) && dist(beside(s), s) < REACH);
  for (const b of BOARDS) assert.ok(!blocked(b.x, b.z + 1), ROOMS[b.room].name);
  assert.ok(!blocked(EXIT.x, EXIT.z - 1));
});

test('questions are well formed', () => {
  for (const q of QUESTIONS) { assert.equal(new Set(q).size, 4); q.slice(1).forEach(a => assert.ok(a.length <= 16, a)); }
});

test('2000 houses: 15 answers, one right per question, never in the question\'s own room', () => {
  for (let s = 0; s < 2000; s++) {
    const { boards, items } = layout(seeded(s));
    assert.equal(items.length, 15);
    assert.equal(new Set(items.map(i => i.label)).size, 15);
    assert.equal(new Set(items.map(i => `${i.x},${i.z}`)).size, 15);
    for (const b of boards) {
      const mine = items.filter(i => i.q === b.id);
      assert.equal(mine.filter(i => i.right).length, 1);
      assert.ok(mine.every(i => i.home.room !== b.room));
    }
  }
});

test('you cannot walk through walls or speed', () => {
  const r = round(), p = put(r, 1, START);
  slide(p, 0, 50);
  assert.ok(!blocked(p.x, p.z) && p.z < EXIT.z);
  put(r, 1, START);
  const m = { yaw: 0, pitch: 0, level: 0 };
  assert.equal(r.move(1, { ...m, x: 0.5, z: 0.5 }), false);
  assert.equal(r.move(1, { ...m, x: START.x + 5, z: START.z }), false);
  assert.equal(r.move(1, { ...m, x: NaN, z: 1 }), false);
  assert.equal(r.move(1, { ...m, x: START.x + 0.3, z: START.z }), true);
});

test('right answers stay, wrong ones go home and make a racket', () => {
  const r = round(), b = r.boards[0];
  const good = r.items.find(i => i.q === b.id && i.right), bad = r.items.find(i => i.q === b.id && !i.right);
  put(r, 1, beside(bad)); r.use(1, bad.id);
  assert.equal(bad.by, 1);
  put(r, 1, { x: b.x, z: b.z + 1 }); r.use(1);
  assert.ok(!b.solved && bad.by === null && bad.x === bad.home.x);
  assert.ok(r.heard);
  put(r, 1, beside(good)); r.use(1, good.id);
  put(r, 1, { x: b.x, z: b.z + 1 }); r.use(1);
  assert.ok(b.solved && good.gone);
});

test('two people cannot hold the same answer', () => {
  const r = round(), it = r.items[0];
  put(r, 1, beside(it)); put(r, 2, beside(it));
  r.use(1, it.id); r.use(2, it.id);
  assert.equal(it.by, 1);
  assert.notEqual(r.players.get(2).item, it.id);
});

test('silence lets it sleep, then it wakes by itself', () => {
  const r = round(); run(r, 40);
  assert.equal(r.monster.mode, 'sleep');
  run(r, 8);
  assert.notEqual(r.monster.mode, 'sleep');
});

test('it hunts a shout from the next room, not a whisper, and never a silent player', () => {
  const near = { x: ROOMS[5].x0 + 3.5, z: ROOMS[5].z0 + 2 };
  for (const [level, wakes] of [[0, false], [0.15, false], [1, true]]) {
    const r = round(); put(r, 1, near).level = level; run(r, 1);
    assert.equal(r.monster.mode !== 'sleep', wakes, `level ${level}`);
  }
  assert.equal(voiceNoise(0.05), 0);
});

test('being caught costs time, drops what you hold and sends it home', () => {
  const r = round(), it = r.items[0], p = put(r, 1, beside(it));
  r.use(1, it.id);
  Object.assign(p, { x: DEN.x, z: DEN.z + 1.5, level: 1 });
  const before = r.left; run(r, 2);
  assert.equal(p.caught, 1);
  assert.equal(p.item, null);
  assert.ok(it.by === null && !blocked(p.x, p.z));
  assert.ok(before - r.left > PENALTY);
  assert.equal(p.x, START.x);
});

test('you only win together, with every answer, at the door', () => {
  const r = round(); r.boards.forEach(b => { b.solved = true; });
  put(r, 1, { x: EXIT.x, z: EXIT.z - 1 }); put(r, 2, { x: EXIT.x, z: EXIT.z - 4 }); r.tick(0.05);
  assert.equal(r.over, null);
  r.leave(2); r.tick(0.05);
  assert.equal(r.over.won, true);
  const lost = round(); run(lost, SECONDS + 1);
  assert.equal(lost.over.won, false);
});

test('walls block sight', () => {
  assert.ok(!clear({ x: 2, z: 2 }, { x: 2, z: 10 }));
  assert.ok(clear({ x: 2, z: 2 }, { x: 6, z: 2 }));
  assert.equal(LAIR, 8);
});
