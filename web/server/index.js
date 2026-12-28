// Serves the page, keeps the rooms, runs the rounds and introduces players' voices to each other.
// Voices themselves go directly between players.
import { randomBytes, randomInt } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { extname, join, normalize, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { gzipSync } from 'node:zlib';
import { WebSocketServer } from 'ws';
import { Round } from './round.js';

const PORT = +(process.env.PORT ?? 8787), HOST = process.env.HOST ?? '127.0.0.1';
const MAX_PLAYERS = 4, MAX_ROOMS = 200, MAX_MESSAGES = 120;   // messages per second, each player
const AWAY = 45_000;                        // a locked phone may come back within this
const TICK = 50;
const SPEED = +(process.env.SPEED ?? 1);      // the tests play faster than real time
// STUN lets players find each other. Some networks also need a TURN relay: set ICE_SERVERS to add one.
const ICE = JSON.parse(process.env.ICE_SERVERS ?? '[{"urls":"stun:stun.l.google.com:19302"}]');

const root = fileURLToPath(new URL('..', import.meta.url));
const DIRS = { '/shared/': 'shared', '/three/': 'node_modules/three/build' };
const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.svg': 'image/svg+xml' };

const packed = new Map();                   // three.js is big, so it is squeezed once and kept
const http = createServer(async (req, res) => {
  try {
    const url = decodeURIComponent(new URL(req.url, 'http://x').pathname);
    if (url === '/health') return res.end('ok');
    const dir = Object.keys(DIRS).find(d => url.startsWith(d));
    const base = join(root, dir ? DIRS[dir] : 'public');
    const file = normalize(join(base, dir ? url.slice(dir.length) : url === '/' ? 'index.html' : url));
    if (!file.startsWith(base + sep) || !TYPES[extname(file)]) throw 0;
    let body = await readFile(file);
    const zip = /\bgzip\b/.test(req.headers['accept-encoding'] ?? '');
    if (zip && dir === '/three/') { if (!packed.has(file)) packed.set(file, gzipSync(body)); body = packed.get(file); }
    else if (zip) body = gzipSync(body);
    res.writeHead(200, {
      'Content-Type': TYPES[extname(file)], 'Cache-Control': dir === '/three/' ? 'max-age=86400' : 'no-cache',
      ...(zip && { 'Content-Encoding': 'gzip' }), 'Vary': 'Accept-Encoding',
      'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer',
      'Permissions-Policy': 'microphone=(self)',
    });
    res.end(body);
  } catch { res.writeHead(404).end('Not found'); }
});

const rooms = new Map();
const LETTERS = 'BCDFGHJKLMNPQRSTVWXZ';     // no vowels, so no accidental words

class Room {
  constructor() {
    do this.code = Array.from({ length: 4 }, () => LETTERS[randomInt(LETTERS.length)]).join(''); while (rooms.has(this.code));
    this.players = [];
    this.round = null;
    this.nextId = 1;
    rooms.set(this.code, this);
  }

  send(msg, except) { const s = JSON.stringify(msg); for (const p of this.players) if (p !== except && p.ws?.readyState === 1) p.ws.send(s); }

  lobby() {
    this.send({ t: 'lobby', players: this.players.map(p => ({ id: p.id, name: p.name, here: !!p.ws })), playing: !!this.round });
  }

  add(ws, name) {
    const p = { id: this.nextId++, name, ws, token: randomBytes(12).toString('hex'), timer: null };
    this.players.push(p);
    return p;
  }

  start() {
    this.stop();
    this.round = new Round(this.players.map(p => p.id));
    for (const p of this.players) if (!p.ws) this.round.leave(p.id);
    this.send(this.setup());
    this.last = performance.now();
    this.clock = setInterval(() => this.tick(), TICK / SPEED);
  }

  stop() { clearInterval(this.clock); this.round = null; }

  // Never says which answers are right.
  setup() {
    const r = this.round;
    return {
      t: 'round',
      boards: r.boards.map(b => ({ id: b.id, text: b.text, x: b.x, z: b.z, room: b.room, answer: b.answer ?? null })),
      items: r.items.map(i => ({ id: i.id, label: i.label })),
      players: this.players.map(p => ({ id: p.id, name: p.name })),
      at: [...r.players.values()].map(p => [p.id, p.x, p.z]),
    };
  }

  tick() {
    const now = performance.now(), r = this.round;
    r.tick(Math.min(0.25, (now - this.last) / 1000 * SPEED));
    this.last = now;
    const n = v => Math.round(v * 100) / 100;
    this.send({
      t: 'snap', left: n(r.left),
      p: [...r.players.values()].filter(p => p.here).map(p => [p.id, n(p.x), n(p.z), n(p.yaw), n(p.pitch), n(p.level), p.item, p.safe > 0 ? 1 : 0]),
      i: r.items.map(i => i.gone ? 0 : i.by !== null ? i.by : [n(i.x), n(i.z)]),
      m: [n(r.monster.x), n(r.monster.z), n(r.monster.yaw), r.monster.mode],
      e: r.events.splice(0),
    });
    if (r.over) {
      this.send({ t: 'end', ...r.over, solved: r.solved, players: [...r.players.values()].map(p => ({ id: p.id, caught: p.caught })) });
      this.stop();
      this.players = this.players.filter(p => p.ws || (clearTimeout(p.timer), false));
      this.lobby();
    }
  }

  remove(p) {
    this.players = this.players.filter(q => q !== p);
    clearTimeout(p.timer);
    this.send({ t: 'gone', id: p.id });
    if (this.players.length) return this.lobby();
    this.stop();
    rooms.delete(this.code);
  }

  lost(p) {
    p.ws = null;
    this.round?.leave(p.id);
    p.timer = setTimeout(() => this.remove(p), AWAY);
    this.lobby();
  }
}

const wss = new WebSocketServer({ server: http, path: '/ws', maxPayload: 32 * 1024 });
wss.on('error', e => { console.error(e.message); process.exit(1); });
wss.on('connection', (ws, req) => {
  // Only this page may open a connection.
  try { if (req.headers.origin && new URL(req.headers.origin).host !== req.headers.host) return ws.close(); } catch { return ws.close(); }
  let room = null, me = null, count = 0, second = 0;
  const reply = msg => ws.send(JSON.stringify(msg));
  ws.alive = true;
  ws.on('pong', () => { ws.alive = true; });
  ws.on('error', () => {});
  ws.on('close', () => { if (me && me.ws === ws) room.lost(me); });

  ws.on('message', data => {
    const now = Math.floor(Date.now() / 1000);
    if (now !== second) { second = now; count = 0; }
    if (++count > MAX_MESSAGES * SPEED) return ws.close(1008, 'Too many messages');
    let m;
    try { m = JSON.parse(data); } catch { return; }
    if (!m || typeof m !== 'object') return;

    if (m.t === 'join' && !me) {
      const name = String(m.name ?? '').replace(/\s+/g, ' ').trim().slice(0, 16) || 'Player';
      if (m.code) {
        room = rooms.get(String(m.code).toUpperCase());
        if (!room) return reply({ t: 'no', why: 'That game has ended. Start a new one.' });
        me = room.players.find(p => p.token === m.token) ?? null;
        if (me) {
          clearTimeout(me.timer);
          me.ws?.close(4000, 'Opened somewhere else');
          me.ws = ws;
        } else {
          if (room.round) return reply({ t: 'no', why: 'They\'re in the middle of a round. Try again when it ends.' });
          if (room.players.length >= MAX_PLAYERS) return reply({ t: 'no', why: 'That game is full.' });
          me = room.add(ws, name);
        }
      } else {
        if (rooms.size >= MAX_ROOMS) return reply({ t: 'no', why: 'Too many games right now. Try again soon.' });
        room = new Room();
        me = room.add(ws, name);
      }
      reply({ t: 'joined', code: room.code, id: me.id, token: me.token, ice: ICE });
      if (room.round) { room.round.back(me.id); reply(room.setup()); }
      room.send({ t: 'hello', id: me.id }, me);   // everyone already here calls the newcomer
      return room.lobby();
    }
    if (!me || me.ws !== ws) return;
    if (m.t === 'start' && !room.round) room.start();
    else if (m.t === 'pos' && room.round) {
      if (!room.round.move(me.id, m)) { const p = room.round.players.get(me.id); if (p) reply({ t: 'put', x: p.x, z: p.z }); }
    } else if (m.t === 'use') room.round?.use(me.id, m.id);
    else if (m.t === 'rtc') {
      const to = room.players.find(p => p.id === m.to);
      if (to?.ws?.readyState === 1) to.ws.send(JSON.stringify({ t: 'rtc', from: me.id, data: m.data }));
    } else if (m.t === 'leave') { const p = me; me = null; room.round?.leave(p.id); room.remove(p); ws.close(); }
  });
});

setInterval(() => { for (const ws of wss.clients) { if (!ws.alive) { ws.terminate(); continue; } ws.alive = false; ws.ping(); } }, 15_000).unref();

http.listen(PORT, HOST, () => console.log(`Don't Wake It: http://${HOST === '127.0.0.1' ? 'localhost' : HOST}:${http.address().port}`));
