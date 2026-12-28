// Menus, controls, and keeping this page in step with the server.
import { EXIT, EXIT_REACH, REACH, ROOMS, RUN, WALK, clear, dist, roomAt, slide } from '/shared/map.js';
import * as sound from './sound.js';
import * as voice from './voice.js';
import * as world from './world.js';

const $ = id => document.getElementById(id);
const touch = matchMedia('(pointer: coarse)').matches;
document.body.classList.toggle('touch', touch);
$('keys').textContent = touch
  ? 'Left thumb moves: push it all the way to run. Right thumb looks around.'
  : 'WASD to move, Shift to run, mouse to look, E or click to pick up and put down, Esc for the menu.';

let ws = null, me = 0, code = '', people = [], retry = 0, leaving = false;
let round = null, snaps = [], target = null, paused = false, clock = 0;
const self = { x: 0, z: 0, yaw: 0, pitch: 0, item: null, bob: 0, stride: 0 };
let look = +(localStorage.look ?? 1);

// --- connection ------------------------------------------------------------
const say = text => { $('message').textContent = text; };
const saved = () => { try { return JSON.parse(sessionStorage.seat ?? '{}'); } catch { return {}; } };
const send = m => { if (ws?.readyState === 1) ws.send(JSON.stringify(m)); };

function connect(join) {
  leaving = false;
  const s = ws = new WebSocket(`${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/ws`);
  s.onopen = () => send({ t: 'join', name: $('name').value, ...join });
  s.onmessage = e => { if (s === ws) receive(JSON.parse(e.data)); };
  s.onclose = e => {
    if (s !== ws || leaving) return;
    if (e.code === 4000) return home('You opened this game somewhere else.');
    if (code && retry < 8) {
      say('Reconnecting...');
      setTimeout(() => { if (s === ws) connect({ code, token: saved().token }); }, Math.min(4000, 400 * 2 ** retry++));
    } else home('Lost the connection. Try again.');
  };
}

const on = {
  joined(m) {
    retry = 0; me = m.id; code = m.code;
    sessionStorage.seat = JSON.stringify({ code, token: m.token });
    history.replaceState(null, '', '#' + code);
    voice.dropAll();
    voice.setup({ me, ice: m.ice, send: (to, data) => send({ t: 'rtc', to, data }), changed: list });
    say('');
    if (!round) show('lobby');
  },
  no(m) { home(m.why); },
  hello(m) { voice.call(m.id); },
  gone(m) { voice.drop(m.id); },
  rtc(m) { voice.signal(m.from, m.data); },
  lobby(m) { people = m.players; list(); if (!m.playing && round) finish(null); },
  round(m) {
    round = m; snaps = []; target = null; self.item = null;
    [, self.x, self.z] = m.at.find(a => a[0] === me);
    self.yaw = self.pitch = 0;
    world.build(m, me);
    if (m.boards.every(b => b.answer)) world.openDoor();
    show(null);
    toast('Find a question on a wall', 4);
    keepAwake();
    if (!touch) lock();
  },
  put(m) { self.x = m.x; self.z = m.z; },
  snap(m) {
    if (!round) return;
    m.at = performance.now();
    snaps.push(m);
    if (snaps.length > 12) snaps.shift();
    m.e.forEach(happened);
  },
  end(m) { finish(m); },
};
const receive = m => on[m.t]?.(m);

function home(why) {
  leaving = true;
  ws?.close();
  ws = null; code = ''; round = null; people = [];
  delete sessionStorage.seat;
  history.replaceState(null, '', location.pathname);
  voice.dropAll();
  if (document.pointerLockElement) document.exitPointerLock();
  $('go').disabled = false; $('go').textContent = 'Play with a friend';
  show('title'); say(why ?? '');
}

const nameOf = id => id === me ? 'You' : people.find(p => p.id === id)?.name ?? round?.players.find(p => p.id === id)?.name ?? 'Someone';

function happened(e) {
  if (e.type === 'right') { round.boards[e.board].answer = e.answer; world.solve(e.board, e.answer); sound.right(); toast(`Right! ${e.answer}. ${left()}`, 3); }
  else if (e.type === 'wrong') { sound.wrong(); toast(e.by === me ? `Not ${e.answer}. It heard that!` : 'Wrong answer. It heard that!', 3); }
  else if (e.type === 'wake') { sound.wake(); toast('It\'s awake', 3); }
  else if (e.type === 'open') { setTimeout(sound.open, 700); world.openDoor(); toast('The front door is open. Get out!', 5); }
  else if (e.type === 'caught') {
    sound.caught();
    toast(e.by === me ? 'It got you! 15 seconds lost' : `It got ${nameOf(e.by)}! 15 seconds lost`, 3.5);
    if (e.by === me) { self.x = e.x; self.z = e.z; self.yaw = 0; $('hurt').animate([{ opacity: 1 }, { opacity: 0 }], 1800); navigator.vibrate?.(300); }
  } else if (e.by === me) sound.take();
}
const left = () => { const n = round.boards.filter(b => !b.answer).length; return n ? `${n} to go` : ''; };

const time = s => `${Math.floor(Math.ceil(s) / 60)}:${String(Math.ceil(s) % 60).padStart(2, '0')}`;
function finish(m) {
  round = null; paused = false;
  if (document.pointerLockElement) document.exitPointerLock();
  $('result').hidden = $('detail').hidden = !m;
  if (m) {
    const caught = m.players.reduce((n, p) => n + p.caught, 0);
    $('result').textContent = m.won ? `You got out in ${time(300 - m.left)}` : 'Out of time';
    const best = +(localStorage.best ?? 0);
    if (m.won && m.left > best) localStorage.best = m.left;
    $('detail').textContent = `${m.solved} of 5 right, caught ${caught === 1 ? 'once' : caught + ' times'}.` + (m.won && m.left > best ? ' Your best yet!' : best ? ` Your best is ${time(300 - best)}.` : '');
  }
  show('lobby'); list();
}

// --- menus -----------------------------------------------------------------
function show(id) {
  for (const s of document.querySelectorAll('#screen > section')) s.hidden = s.id !== id;
  $('screen').hidden = !id;
  $('hud').hidden = !round;
  document.body.classList.toggle('playing', !id);
  if (id !== 'pause') paused = false;
}

function list() {
  $('people').replaceChildren(...people.map(p => {
    const li = document.createElement('li'), note = document.createElement('span'), v = voice.peers.get(p.id)?.state;
    li.append(p.name, note);
    note.textContent = p.id === me ? 'You' : !p.here ? 'Dropped out' : v === 'connected' ? 'Voice connected' : v === 'failed' ? 'Voice can\'t connect. Try other wifi' : 'Connecting voice...';
    return li;
  }));
  $('start').textContent = $('result').hidden ? (people.length < 2 ? 'Try it alone' : 'Start') : 'Play again';
  $('micText').textContent = voice.micProblem || 'Say something. Talking should reach the middle, shouting the red.';
  $('meter').hidden = $('gainRow').hidden = !!voice.micProblem;
}

async function enter(join) {
  $('go').disabled = true; $('go').textContent = 'Allow the microphone...';
  await voice.begin();
  $('go').textContent = 'Joining...';
  $('result').hidden = $('detail').hidden = true;
  connect(join);
}
const invited = () => location.hash.slice(1).toUpperCase().match(/^[A-Z]{4}$/)?.[0];
$('name').value = localStorage.name ?? '';
$('go').onclick = () => {
  localStorage.name = $('name').value;
  const seat = saved(), c = invited();
  enter(c ? { code: c, token: seat.code === c ? seat.token : undefined } : {});
};
$('name').onkeydown = e => { if (e.key === 'Enter') $('go').click(); };
if (invited()) $('go').textContent = 'Join your friend';
addEventListener('hashchange', () => { if (invited() && invited() !== code) location.reload(); });

$('share').onclick = async () => {
  const url = location.href, was = $('share').textContent;
  try {
    if (touch && navigator.share) return await navigator.share({ title: 'Don\'t Wake It', text: 'Play Don\'t Wake It with me. Wear headphones.', url });
    await navigator.clipboard.writeText(url);
    $('share').textContent = 'Link copied';
  } catch (e) { if (e.name === 'AbortError') return; $('share').textContent = url; return; }
  setTimeout(() => { $('share').textContent = was; }, 2000);
};
$('start').onclick = () => { voice.ctx?.resume(); send({ t: 'start' }); };
$('gain').value = voice.settings.gain; $('gain').oninput = e => voice.setGain(+e.target.value);
$('look').value = look; $('look').oninput = e => { look = localStorage.look = +e.target.value; };
$('mute').onclick = () => { voice.mute(!voice.settings.muted); $('mute').textContent = voice.settings.muted ? 'Unmute my mic' : 'Mute my mic'; };
$('resume').onclick = () => { show(null); if (!touch) lock(); };
$('quit').onclick = () => { send({ t: 'leave' }); home(); };
$('menu').onclick = pause;
function pause() { if (!round || paused) return; show('pause'); paused = true; if (document.pointerLockElement) document.exitPointerLock(); }

let toastTimer;
function toast(text, seconds) {
  $('toast').textContent = text; $('toast').classList.add('on');
  clearTimeout(toastTimer); toastTimer = setTimeout(() => $('toast').classList.remove('on'), seconds * 1000);
}

let awake = null;
async function keepAwake() { try { awake = await navigator.wakeLock?.request('screen'); } catch { /* not vital */ } }
document.addEventListener('visibilitychange', () => {
  if (document.hidden) return;
  voice.ctx?.resume();
  if (round && (!awake || awake.released)) keepAwake();
});
document.addEventListener('pointerdown', () => { if (voice.ctx && voice.ctx.state !== 'running') voice.ctx.resume(); });

// --- controls --------------------------------------------------------------
const keys = new Set(), stick = { id: null, x: 0, y: 0, dx: 0, dy: 0 }, looking = { id: null };
const view = $('view');
const lock = () => { try { view.requestPointerLock()?.catch?.(() => {}); } catch { /* click to look instead */ } };
const turn = (dx, dy, k) => {
  self.yaw -= dx * k * look;
  self.pitch = Math.max(-1.3, Math.min(1.3, self.pitch - dy * k * look));
};
const playing = () => round && !paused;

addEventListener('keydown', e => {
  if (!playing()) return;
  keys.add(e.code);
  if (e.code === 'KeyE' && !e.repeat) use();
  if (['Space', 'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(e.code)) e.preventDefault();
});
addEventListener('keyup', e => keys.delete(e.code));
addEventListener('blur', () => keys.clear());
document.addEventListener('pointerlockchange', () => { if (!document.pointerLockElement && !touch && round) pause(); });
document.addEventListener('mousemove', e => { if (playing() && document.pointerLockElement) turn(e.movementX, e.movementY, 0.0023); });

view.addEventListener('pointerdown', e => {
  if (!playing()) return;
  if (e.pointerType === 'mouse') { if (document.pointerLockElement) use(); else lock(); return; }
  view.setPointerCapture(e.pointerId);
  if (e.clientX < innerWidth / 2 && stick.id === null) {
    Object.assign(stick, { id: e.pointerId, x: e.clientX, y: e.clientY, dx: 0, dy: 0 });
    $('stick').hidden = false; $('stick').style.left = e.clientX + 'px'; $('stick').style.top = e.clientY + 'px'; knob();
  } else if (looking.id === null) Object.assign(looking, { id: e.pointerId, x: e.clientX, y: e.clientY });
});
view.addEventListener('pointermove', e => {
  if (e.pointerId === stick.id) {
    const dx = e.clientX - stick.x, dy = e.clientY - stick.y, k = 60 / Math.max(60, Math.hypot(dx, dy));
    stick.dx = dx * k / 60; stick.dy = dy * k / 60; knob();
  } else if (e.pointerId === looking.id) { turn(e.clientX - looking.x, e.clientY - looking.y, 0.0062); looking.x = e.clientX; looking.y = e.clientY; }
});
const lift = e => {
  if (e.pointerId === stick.id) { stick.id = null; stick.dx = stick.dy = 0; $('stick').hidden = true; }
  if (e.pointerId === looking.id) looking.id = null;
};
view.addEventListener('pointerup', lift);
view.addEventListener('pointercancel', lift);
function knob() {
  $('stick').firstElementChild.style.transform = `translate(${stick.dx * 60}px, ${stick.dy * 60}px)`;
  $('stick').classList.toggle('run', Math.hypot(stick.dx, stick.dy) > 0.92);
}
$('use').onpointerdown = e => { e.preventDefault(); use(); };
function use() { if (target) send({ t: 'use', id: target.item }); }

function walk(dt) {
  let x = stick.dx, y = stick.dy, run = Math.hypot(x, y) > 0.92;
  const k = (...c) => c.some(c => keys.has(c));
  if (k('KeyW', 'ArrowUp')) y -= 1;
  if (k('KeyS', 'ArrowDown')) y += 1;
  if (k('KeyA', 'ArrowLeft')) x -= 1;
  if (k('KeyD', 'ArrowRight')) x += 1;
  if (k('ShiftLeft', 'ShiftRight')) run = true;
  const size = Math.hypot(x, y);
  if (size < 0.15) { self.stride = 0; self.bob *= 0.8; return; }
  const speed = run ? RUN : WALK * Math.min(1, size / 0.8), c = Math.cos(self.yaw), s = Math.sin(self.yaw), was = { x: self.x, z: self.z };
  x /= size; y /= size;
  slide(self, (x * c + y * s) * speed * dt, (y * c - x * s) * speed * dt);
  const before = Math.floor(self.stride);
  self.stride += dist(self, was) / (run ? 1.05 : 0.8);
  self.bob = Math.abs(Math.sin(self.stride * Math.PI)) * 0.035;
  if (Math.floor(self.stride) > before) sound.step(run ? 0.5 : 0.16, 0);
}

// --- what everyone else is doing, a moment ago so it moves smoothly ----------
function past(now) {
  const t = now - 110;
  let b = snaps.length - 1;
  while (b > 0 && snaps[b - 1].at >= t) b--;
  const B = snaps[b], A = snaps[Math.max(0, b - 1)];
  const k = B === A ? 1 : Math.max(0, Math.min(1, (t - A.at) / (B.at - A.at)));
  const mix = (p, q, i) => p[i] + (q[i] - p[i]) * k;
  const arc = (p, q, i) => p[i] + Math.atan2(Math.sin(q[i] - p[i]), Math.cos(q[i] - p[i])) * k;
  const pair = (p, q, f) => Math.hypot(q[f] - p[f], q[f + 1] - p[f + 1]) > 2 ? q : p;       // don't slide across the house
  const players = new Map();
  for (const q of B.p) {
    const p = pair(A.p.find(a => a[0] === q[0]) ?? q, q, 1);
    players.set(q[0], { x: mix(p, q, 1), z: mix(p, q, 2), yaw: arc(p, q, 3), pitch: mix(p, q, 4), level: mix(p, q, 5) });
  }
  const m = pair(A.m, B.m, 0);
  return { players, monster: { x: mix(m, B.m, 0), z: mix(m, B.m, 1), yaw: arc(m, B.m, 2), mode: B.m[3] } };
}

function aim(latest) {
  self.item = latest.p.find(p => p[0] === me)?.[6] ?? null;
  const board = round.boards.find(b => !b.answer && dist(self, b) < REACH && clear(self, { x: b.x, z: b.z + 0.1 }));
  const label = id => round.items.find(i => i.id === id).label;
  if (self.item !== null && board) return { text: `Answer: ${label(self.item)}` };
  let best = null, score = 0.55;            // roughly in front of you
  latest.i.forEach((s, id) => {
    if (!Array.isArray(s)) return;
    const o = { x: s[0], z: s[1] }, d = dist(self, o);
    if (d > REACH || !clear(self, o)) return;
    const f = d < 0.5 ? 1 : (-(o.x - self.x) * Math.sin(self.yaw) - (o.z - self.z) * Math.cos(self.yaw)) / d;
    if (f > score) { score = f; best = id; }
  });
  if (best !== null) return { item: best, text: `${self.item === null ? 'Take' : 'Swap for'} ${label(best)}` };
  return self.item !== null ? { text: `Put down ${label(self.item)}`, drop: true } : null;
}

const steps = new Map();
function hearSteps(players) {
  for (const [id, p] of players) {
    if (id === me) continue;
    const s = steps.get(id) ?? { x: p.x, z: p.z, gone: 0 }, d = dist(p, s);
    s.gone += d < 1 ? d : 0; s.x = p.x; s.z = p.z;
    if (s.gone > 0.9) { s.gone = 0; sound.step(0.4 * Math.max(0, 1 - dist(self, p) / 9) ** 1.5 * (clear(self, p) ? 1 : 0.4), voice.side(self, p, self.yaw)); }
    steps.set(id, s);
  }
}

let last = performance.now(), sent = 0, fps = 60;
function bar(el, level) { el.firstElementChild.style.transform = `scaleX(${level})`; el.className = level > 0.55 ? 'shout' : level > 0.12 ? 'talk' : ''; }

function frame(now) {
  requestAnimationFrame(frame);
  const dt = Math.min(0.1, (now - last) / 1000);
  last = now;
  fps += (1 / Math.max(dt, 0.001) - fps) * 0.02;
  const level = voice.listen(dt);
  if (!$('lobby').hidden) bar($('meter'), level);
  if (!round || !snaps.length) {
    sound.monster(self, 0, { x: 0, z: 0 }, false);
    for (const p of voice.peers.values()) voice.place(p, null);
    return world.idle(now / 1000);
  }
  if (!paused) walk(dt);
  if (now - sent > 48) { sent = now; send({ t: 'pos', x: self.x, z: self.z, yaw: self.yaw, pitch: self.pitch, level }); }

  const latest = snaps.at(-1), { players, monster } = past(now);
  world.draw({ ...self, me, players, items: latest.i, monster }, now / 1000);
  for (const [id, peer] of voice.peers) { const p = players.get(id); if (p) voice.place(peer, self, p, self.yaw, p.level); }
  sound.monster(self, self.yaw, monster, true);
  hearSteps(players);

  target = aim(latest);
  $('use').hidden = !target;
  if (target) $('use').textContent = target.text + (touch ? '' : '  (E)');
  const near = round.boards.find(b => !b.answer && dist(self, b) < 3.2 && clear(self, { x: b.x, z: b.z + 0.1 }));
  $('question').hidden = !near;
  if (near) $('question').textContent = near.text;
  const shown = Math.ceil(latest.left);
  if (shown !== clock) { clock = shown; $('clock').textContent = time(latest.left); $('clock').classList.toggle('low', shown <= 30); }
  const done = round.boards.filter(b => b.answer).length;
  $('score').textContent = done < 5 ? `${done} of 5` : dist(self, EXIT) < EXIT_REACH ? 'Waiting for the others' : 'Get out!';
  $('room').textContent = ROOMS[roomAt(self.x, self.z)].name;
  bar($('noise'), level);
}
requestAnimationFrame(frame);

// For the browser test.
window.dwi = { self, voice, get round() { return round; }, get snap() { return snaps.at(-1); }, get fps() { return fps; }, get people() { return people; } };
