// The microphone, a direct call to each player, and how their voices sound from where you stand.
import { clear, dist } from '/shared/map.js';

export let ctx = null;
export let level = 0;                       // how loud you are: 0 silent, about 0.4 talking, 1 shouting
export const peers = new Map();
export const settings = { gain: +(localStorage.gain ?? 1), muted: false };
export let micProblem = '';

let mic = null, analyser, samples, me = 0, ice = [], send = () => {}, changed = () => {};

// Has to run from a tap. Playing without a microphone is allowed.
export async function begin() {
  ctx ??= new (window.AudioContext ?? window.webkitAudioContext)();
  ctx.resume();
  if (mic?.getAudioTracks()[0]?.readyState === 'live') return;
  if (!navigator.mediaDevices?.getUserMedia) {
    micProblem = window.isSecureContext ? 'This browser can\'t use the mic. Open the link in Safari or Chrome.' : 'The mic only works on a secure (https) link.';
    return;
  }
  try {
    // Automatic gain would make whispers and shouts the same, so it's off.
    mic = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: false } });
    micProblem = '';
  } catch (e) {
    micProblem = e.name === 'NotFoundError' ? 'No microphone found.' : 'The mic is blocked. Allow it for this site in your browser settings, then reload.';
    return;
  }
  analyser = ctx.createAnalyser();
  analyser.fftSize = 1024;
  samples = new Float32Array(analyser.fftSize);
  ctx.createMediaStreamSource(mic).connect(analyser);
  mute(settings.muted);
}

export function mute(on) { settings.muted = on; mic?.getAudioTracks().forEach(t => { t.enabled = !on; }); }
export function setGain(v) { settings.gain = v; localStorage.gain = v; }

// Call once a frame.
export function listen(dt) {
  if (!mic || settings.muted) return level = 0;
  analyser.getFloatTimeDomainData(samples);
  let sum = 0;
  for (const s of samples) sum += s * s;
  const db = 20 * Math.log10(Math.sqrt(sum / samples.length) * settings.gain + 1e-6);
  const now = Math.max(0, Math.min(1, (db + 50) / 38));
  level += (now - level) * Math.min(1, dt * (now > level ? 18 : 5));
  return level;
}

export function setup(options) { ({ me, ice, send, changed } = options); }

// On a new link the older player calls the newer one.
export function call(id) { if (id !== me) connect(id, true); }

function connect(id, caller) {
  drop(id);
  const pc = new RTCPeerConnection({ iceServers: ice });
  const p = { id, pc, caller, waiting: [], early: [], state: 'connecting', level: 0 };
  peers.set(id, p);
  if (mic) pc.addTrack(mic.getAudioTracks()[0], mic);
  else if (caller) pc.addTransceiver('audio', { direction: 'recvonly' });
  // Candidates can turn up before the offer or answer has gone out, and the other side would drop them.
  pc.onicecandidate = e => { if (!e.candidate) return; if (p.early) p.early.push(e.candidate); else send(id, { ice: e.candidate }); };
  pc.ontrack = e => play(p, e.streams[0] ?? new MediaStream([e.track]));
  pc.onconnectionstatechange = () => {
    if (peers.get(id) !== p) return;
    p.state = pc.connectionState;
    changed();
    if (p.state === 'failed' && caller) setTimeout(() => { if (peers.get(id) === p) connect(id, true); }, 3000);
  };
  if (caller) pc.createOffer().then(o => pc.setLocalDescription(o)).then(() => describe(p)).catch(console.error);
  return p;
}

export async function signal(id, data) {
  try {
    if (data?.sdp?.type === 'offer') {
      const p = connect(id, false);
      await p.pc.setRemoteDescription(data.sdp);
      await p.pc.setLocalDescription(await p.pc.createAnswer());
      describe(p);
      flush(p);
    } else if (data?.sdp) {
      const p = peers.get(id);
      if (!p || p.pc.signalingState !== 'have-local-offer') return;
      await p.pc.setRemoteDescription(data.sdp);
      flush(p);
    } else if (data?.ice) {
      const p = peers.get(id);
      if (p?.pc.remoteDescription) await p.pc.addIceCandidate(data.ice); else p?.waiting.push(data.ice);
    }
  } catch (e) { console.warn('voice', e); }
}

function describe(p) {
  send(p.id, { sdp: p.pc.localDescription });
  for (const c of p.early ?? []) send(p.id, { ice: c });
  p.early = null;
}

function flush(p) { for (const c of p.waiting.splice(0)) p.pc.addIceCandidate(c).catch(() => {}); }

export function drop(id) {
  const p = peers.get(id);
  if (!p) return;
  peers.delete(id);
  p.pc.close();
  p.gain?.disconnect();
  if (p.tag) p.tag.srcObject = null;
}

export function dropAll() { for (const id of [...peers.keys()]) drop(id); }

function play(p, stream) {
  // Chrome only feeds a call into Web Audio while a (silent) audio element is playing it too.
  p.tag = new Audio();
  p.tag.muted = true;
  p.tag.srcObject = stream;
  p.tag.play().catch(() => {});
  const src = ctx.createMediaStreamSource(stream);
  p.meter = ctx.createAnalyser();
  p.filter = ctx.createBiquadFilter(); p.filter.type = 'lowpass';
  p.pan = ctx.createStereoPanner();
  p.gain = ctx.createGain();
  src.connect(p.meter);
  src.connect(p.filter).connect(p.pan).connect(p.gain).connect(ctx.destination);
  place(p, null);
}

// Louder voices carry further; walls muffle. With no positions (in the lobby) everyone is close.
export function place(p, from, to, yaw, loud = 0) {
  if (!p.gain) return;
  let volume = 1, cutoff = 18000, pan = 0;
  if (from) {
    const d = dist(from, to), open = clear(from, to), reach = (6 + 12 * loud) * (open ? 1 : 0.65);
    volume = Math.max(0, 1 - d / reach) ** 1.5 * (open ? 1.3 : 0.9);
    cutoff = open ? 18000 : 1100;
    pan = side(from, to, yaw);
  }
  const t = ctx.currentTime;
  p.volume = volume;
  p.gain.gain.setTargetAtTime(volume, t, 0.08);
  p.filter.frequency.setTargetAtTime(cutoff, t, 0.08);
  p.pan.pan.setTargetAtTime(pan, t, 0.05);
}

// -1 left to 1 right.
export function side(from, to, yaw) {
  const dx = to.x - from.x, dz = to.z - from.z, d = Math.hypot(dx, dz);
  return d < 0.3 ? 0 : 0.8 * (dx * Math.cos(yaw) - dz * Math.sin(yaw)) / d;
}
