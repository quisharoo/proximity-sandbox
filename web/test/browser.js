// Two real browsers, one of them a phone, join by link, talk and play. Saves pictures in test-output/.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdirSync, writeFileSync } from 'node:fs';
import { chromium, devices } from 'playwright';
import { path } from '../shared/map.js';

mkdirSync('test-output', { recursive: true });
// TARGET=https://... tests a hosted copy instead of starting one here.
let url = process.env.TARGET, server;
if (!url) {
  server = spawn(process.execPath, ['server/index.js'], { env: { ...process.env, PORT: '0', HOST: '127.0.0.1', ICE_SERVERS: '[]' } });
  server.stderr.pipe(process.stderr);
  process.on('exit', () => server.kill());
  url = String((await once(server.stdout, 'data'))[0]).match(/http:\S+/)[0];
}
const browser = await chromium.launch({ executablePath: process.env.BROWSER, args: ['--allow-loopback-in-peer-connection', '--autoplay-policy=no-user-gesture-required', '--use-angle=metal'] });
const problems = [];
async function open(options) {
  const c = await browser.newContext({ ...options, permissions: ['microphone'] });
  c.setDefaultTimeout(8000);
  // Chrome's own fake microphone never answers on a Mac without mic permission, so a tone stands in for a voice.
  await c.addInitScript(() => {
    navigator.mediaDevices.getUserMedia = async () => {
      const x = new AudioContext(), o = x.createOscillator(), g = x.createGain(), d = x.createMediaStreamDestination();
      o.frequency.value = 300; g.gain.value = 0.1; o.connect(g).connect(d); o.start();
      return d.stream;
    };
  });
  const p = await c.newPage();
  p.on('pageerror', e => problems.push(e.message));
  p.on('console', m => { if (['error', 'warning'].includes(m.type())) problems.push(m.text() + ' ' + m.location().url); });
  return p;
}
const shot = (p, name) => p.screenshot({ path: `test-output/${name}.png` });

// Drives the page's own player along the floor, through the same collision and server checks.
async function go(p, to, near = 0.4) {
  for (let i = 0; i < 400; i++) {
    const at = await p.evaluate(() => ({ x: dwi.self.x, z: dwi.self.z }));
    const d = Math.hypot(at.x - to.x, at.z - to.z);
    if (d < near) return;
    let [n] = [...path(at, to), to];
    if (n !== to && Math.abs(n.x - at.x) > 0.12 && Math.abs(n.z - at.z) > 0.12) n = { x: Math.floor(at.x) + 0.5, z: Math.floor(at.z) + 0.5 };
    await p.evaluate(n => { dwi.self.yaw = Math.atan2(-(n.x - dwi.self.x), -(n.z - dwi.self.z)); dispatchEvent(new KeyboardEvent('keydown', { code: 'KeyW' })); }, n);
    await p.waitForTimeout(40);
  }
  throw Error('got stuck');
}
const stop = p => p.evaluate(() => dispatchEvent(new KeyboardEvent('keyup', { code: 'KeyW' })));

try {
  const a = await open({ viewport: { width: 1280, height: 760 } });
  await a.goto(url); await a.waitForTimeout(400); await shot(a, '1-title');
  await a.fill('#name', 'Colm'); await a.click('#go');
  await a.waitForSelector('#lobby:not([hidden])');
  const link = a.url();
  assert.match(link, /#[A-Z]{4}$/);

  const b = await open(devices['iPhone 14 landscape'] ?? devices['iPhone 14']);
  await b.goto(link);
  assert.equal(await b.textContent('#go'), 'Join your friend');
  await b.fill('#name', 'Friend'); await b.tap('#go');
  for (const p of [a, b]) await p.waitForFunction(() => dwi.voice.peers.size === 1 && [...dwi.voice.peers.values()][0].state === 'connected' && dwi.people.length === 2, null, { timeout: 15000 });
  const heard = p => p.evaluate(async () => {
    const m = [...dwi.voice.peers.values()][0].meter, d = new Float32Array(m.fftSize);
    let top = 0;
    for (let i = 0; i < 60; i++) { m.getFloatTimeDomainData(d); top = Math.max(top, ...d.map(Math.abs)); await new Promise(r => setTimeout(r, 40)); }
    return top;
  });
  const [ha, hb] = await Promise.all([heard(a), heard(b)]);
  console.log('voice received, peak level:', ha.toFixed(3), hb.toFixed(3));
  assert.ok(ha > 0.01 && hb > 0.01, 'both sides hear sound');
  await a.waitForTimeout(300); await shot(a, '2-lobby'); await shot(b, '2-lobby-phone');

  await a.click('#start');
  for (const p of [a, b]) await p.waitForFunction(() => dwi.snap);
  await a.waitForTimeout(600); await shot(a, '3-start'); await shot(b, '3-start-phone');
  const volume = p => p.evaluate(() => [...dwi.voice.peers.values()][0].volume);
  const close = await volume(a);

  // The phone walks with a thumb.
  const box = await b.evaluate(() => ({ x: dwi.self.x, z: dwi.self.z, w: innerWidth, h: innerHeight }));
  const cdp = await b.context().newCDPSession(b), finger = (type, x, y) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' ? [] : [{ x, y }] });
  await finger('touchStart', box.w * 0.2, box.h * 0.6); await finger('touchMove', box.w * 0.2, box.h * 0.6 - 40);
  await b.waitForTimeout(500); await shot(b, '4-thumb-phone'); await finger('touchEnd');
  assert.ok(await b.evaluate(z => z - dwi.self.z, box.z) > 0.5, 'the thumb stick moves you');
  const yaw = await b.evaluate(() => dwi.self.yaw);
  await finger('touchStart', box.w * 0.7, box.h * 0.4); await finger('touchMove', box.w * 0.7 + 60, box.h * 0.4); await finger('touchEnd');
  assert.ok(await b.evaluate(y => dwi.self.yaw < y - 0.2, yaw), 'the other thumb looks');

  // The laptop reads a question, then fetches one of its answers.
  await a.evaluate(() => dwi.voice.mute(true));
  const { boards } = await a.evaluate(() => ({ boards: dwi.round.boards }));
  const q = boards.map(q => ({ ...q, d: path(box, { x: q.x, z: q.z + 1.4 }).length })).sort((x, y) => x.d - y.d)[0];
  await go(a, { x: q.x, z: q.z + 1.5 }); await stop(a);
  await a.evaluate(() => { dwi.self.yaw = 0; }); await a.waitForTimeout(300);
  assert.equal(await a.textContent('#question'), q.text); await shot(a, '5-question');
  const far = await volume(a);
  console.log('friend\'s voice, side by side and then apart:', close.toFixed(2), far.toFixed(2));
  assert.ok(far < close);

  const s = await a.evaluate(() => dwi.snap.i.map((s, i) => ({ x: s[0], z: s[1], i }))), me = await a.evaluate(() => ({ x: dwi.self.x, z: dwi.self.z }));
  const near = o => { for (const dz of [1, -1]) { const t = { x: o.x, z: o.z + dz }, r = path(me, t); if (r.length) return { t, n: r.length, o }; } };
  const pick = s.map(near).filter(Boolean).sort((x, y) => x.n - y.n)[0];
  await go(a, pick.t); await stop(a);
  await a.evaluate(o => { dwi.self.yaw = Math.atan2(-(o.x - dwi.self.x), -(o.z - dwi.self.z)); dwi.self.pitch = -0.35; }, pick.o);
  await a.waitForTimeout(300); await shot(a, '6-answer');
  assert.match(await a.textContent('#use'), /^Take /);
  await a.evaluate(() => dispatchEvent(new KeyboardEvent('keydown', { code: 'KeyE' })));
  await a.waitForFunction(() => dwi.self.item !== null, null, { timeout: 3000 });
  await a.evaluate(() => { dwi.self.pitch = 0; }); await a.waitForTimeout(300); await shot(a, '7-carrying');

  // A phone that loses signal comes back to the same round.
  await b.reload(); await b.tap('#go');
  await b.waitForFunction(() => dwi.snap && [...dwi.voice.peers.values()][0]?.state === 'connected', null, { timeout: 15000 });
  console.log('frames a second:', Math.round(await a.evaluate(() => dwi.fps)), Math.round(await b.evaluate(() => dwi.fps)));
  await b.evaluate(() => document.getElementById('menu').click()); await shot(b, '8-menu-phone');
  // A posed picture of the monster and a friend, since neither stands still for a test.
  const pose = await a.evaluate(async () => {
    const w = await import('/world.js');
    w.draw({ ...dwi.self, x: 12.5, z: 11.8, yaw: 0, pitch: 0, bob: 0, me: 1, items: dwi.snap.i, players: new Map([[2, { x: 11.3, z: 9.2, yaw: 2.8, pitch: 0, level: 0.6 }]]), monster: { x: 13.4, z: 8.9, yaw: Math.PI - 0.2, mode: 'hunt' } }, 1);
    return document.getElementById('view').toDataURL().split(',')[1];
  });
  writeFileSync('test-output/9-monster.png', Buffer.from(pose, 'base64'));
  assert.deepEqual(problems, []);
  console.log('ok');
} catch (e) { for (const c of browser.contexts()) for (const p of c.pages()) { console.log(await p.evaluate(() => [document.getElementById('go').textContent, document.getElementById('message').textContent, dwi.voice.micProblem, dwi.voice.ctx?.state, ...[...dwi.voice.peers.values()].map(p => [p.state, p.pc.signalingState, p.pc.iceConnectionState, p.waiting.length, p.pc.localDescription?.sdp.match(/a=candidate.*/g)?.join(' | ')].join(' '))])); await shot(p, 'failed-' + browser.contexts().indexOf(c)); }
  console.error(e, problems); process.exitCode = 1; } finally { await browser.close(); server?.kill(); }
