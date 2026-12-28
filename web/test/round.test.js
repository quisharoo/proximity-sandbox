// Two bots play a whole round through the real server, sockets and all.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { after, before, test } from 'node:test';
import WebSocket from 'ws';
import { EXIT, SPOTS, WALK, blocked, dist, path } from '../shared/map.js';
import { QUESTIONS } from '../server/questions.js';

const SPEED = 5, STEP = 50 / SPEED;
const sockets = [];
let server, url;
before(async () => {
  server = spawn(process.execPath, ['server/index.js'], { env: { ...process.env, SPEED, PORT: '0', HOST: '127.0.0.1' } });
  server.stderr.pipe(process.stderr);
  const [line] = await once(server.stdout, 'data');
  url = String(line).match(/http:\S+/)[0];
});
after(() => { sockets.forEach(s => s.terminate()); server.kill(); });

async function bot(join) {
  const ws = new WebSocket(url.replace('http', 'ws') + '/ws');
  sockets.push(ws);
  const b = { ws, seen: [], puts: 0, x: 0, z: 0, send: m => ws.send(JSON.stringify(m)) };
  b.wait = async f => { for (let i = 0; i < 400; i++) { const m = b.seen.find(f); if (m) return m; await new Promise(r => setTimeout(r, 25)); } throw Error('timed out: ' + f); };
  ws.on('message', d => {
    const m = JSON.parse(d);
    if (m.t === 'snap') { b.snap = m; b.events = [...(b.events ?? []), ...m.e]; const p = m.p.find(p => p[0] === b.id); if (p && dist(b, { x: p[1], z: p[2] }) > 3) { b.x = p[1]; b.z = p[2]; b.moved = true; } }
    else b.seen.push(m);
    if (m.t === 'joined') Object.assign(b, { id: m.id, code: m.code, token: m.token });
    if (m.t === 'round') { b.round = m; const a = m.at.find(a => a[0] === b.id); b.x = a[1]; b.z = a[2]; }
    if (m.t === 'put') { b.puts++; b.x = m.x; b.z = m.z; }
  });
  await once(ws, 'open');
  b.send({ t: 'join', ...join });
  return b;
}
const beside = s => ({ x: s.x, z: s.z + (blocked(s.x, s.z + 1) ? -1 : 1) });
// Walks quietly, and sets off again if it is caught on the way.
async function walk(b, to) {
  let last = performance.now();
  while (dist(b, to) > 0.6) {
    let [n] = [...path(b, to), to];
    // Straighten up first, so it doesn't clip a corner.
    if (n !== to && Math.abs(n.x - b.x) > 0.05 && Math.abs(n.z - b.z) > 0.05) n = { x: Math.floor(b.x) + 0.5, z: Math.floor(b.z) + 0.5 };
    const now = performance.now(), d = dist(b, n), s = Math.min(d, WALK * 0.95 * SPEED * (now - last) / 1000);
    last = now;
    if (d > 0) { b.x += (n.x - b.x) * s / d; b.z += (n.z - b.z) * s / d; }
    b.send({ t: 'pos', x: b.x, z: b.z, yaw: 0, pitch: 0, level: 0 });
    await new Promise(r => setTimeout(r, STEP));
  }
}

test('two players join by code, split the work and get out', { timeout: 60_000 }, async () => {
  const a = await bot({ name: 'A' }); await a.wait(m => m.t === 'joined');
  const b = await bot({ name: '<b>B</b>', code: a.code.toLowerCase() }); await b.wait(m => m.t === 'joined');
  a.send({ t: 'start' });
  await a.wait(m => m.t === 'round'); await b.wait(m => m.t === 'round');
  assert.ok(!JSON.stringify(a.round).includes('right'), 'the page is not told the right answers');

  const late = await bot({ name: 'L', code: a.code });
  assert.match((await late.wait(m => m.t === 'no')).why, /middle of a round/);

  while (!a.snap || !b.snap) await new Promise(r => setTimeout(r, 25));
  const todo = [...a.round.boards];
  const work = async me => {
    for (let q; (q = todo.shift());) {
      const right = QUESTIONS.find(x => x[0] === q.text)[1], id = me.round.items.find(i => i.label === right).id;
      while (!me.events.some(e => e.type === 'right' && e.board === q.id)) {
        const at = me.snap.i[id];
        if (at !== me.id) { const s = { x: at[0], z: at[1] }; await walk(me, SPOTS.some(p => p.x === s.x && p.z === s.z) ? beside(s) : s); }
        else await walk(me, { x: q.x, z: q.z + 1 });
        me.send({ t: 'use', id });
        await new Promise(r => setTimeout(r, 4 * STEP));
      }
    }
  };
  await Promise.all([work(a), work(b)]);
  await Promise.all([a, b].map((p, i) => walk(p, { x: EXIT.x - 0.5 + i, z: EXIT.z - 1 })));
  const end = await a.wait(m => m.t === 'end');
  assert.ok(a.puts + b.puts < 5, `put back ${a.puts}+${b.puts} times`);
  assert.equal(end.won, true); assert.equal(end.solved, 5);
  console.log(`won with ${Math.round(end.left)} s left, caught ${end.players.map(p => p.caught)}, put back ${a.puts}+${b.puts}`);
});

test('a dropped phone gets its place back; strangers and other sites do not', async () => {
  const a = await bot({ name: 'A' }); await a.wait(m => m.t === 'joined');
  const b = await bot({ name: 'B', code: a.code }); await b.wait(m => m.t === 'joined');
  a.send({ t: 'start' }); await b.wait(m => m.t === 'round');
  b.ws.terminate();
  await a.wait(m => m.t === 'lobby' && m.players.some(p => p.id === b.id && !p.here));
  const again = await bot({ name: 'B', code: a.code, token: b.token });
  assert.equal((await again.wait(m => m.t === 'joined')).id, b.id);
  await again.wait(m => m.t === 'round');

  for (const junk of ['', '{', 'null', '[]', '5', '{"t":"pos"}', '{"t":"use","id":{}}', '{"t":"rtc","to":99}']) a.ws.send(junk);
  a.send({ t: 'pos', x: 1e9, z: 'x' });
  const evil = new WebSocket(url.replace('http', 'ws') + '/ws', { origin: 'https://evil.example' });
  await once(evil, 'close');
  for (const p of ['/../package.json', '/%2e%2e/package.json', '/shared/../server/questions.js', '/three/../../../package.json'])
    assert.equal((await fetch(url + p)).status, 404, p);
  assert.equal(await (await fetch(url + '/health')).text(), 'ok');
});
