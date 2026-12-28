// Every sound effect is made here, so there are no files to download.
import { clear, dist } from '/shared/map.js';
import { ctx, side } from './voice.js';

let noise, growl;

function hiss() {
  if (noise) return noise;
  noise = ctx.createBuffer(1, ctx.sampleRate, ctx.sampleRate);
  const d = noise.getChannelData(0);
  for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1;
  return noise;
}

function out(volume, pan = 0) {
  const g = ctx.createGain(), p = ctx.createStereoPanner();
  g.gain.value = volume; p.pan.value = pan;
  g.connect(p).connect(ctx.destination);
  return g;
}

function burst(to, { freq, q = 1, at = 0, length, type = 'bandpass' }) {
  const s = ctx.createBufferSource(), f = ctx.createBiquadFilter(), g = ctx.createGain(), t = ctx.currentTime + at;
  s.buffer = hiss(); s.loop = true;
  f.type = type; f.frequency.value = freq; f.Q.value = q;
  g.gain.setValueAtTime(1, t); g.gain.exponentialRampToValueAtTime(0.001, t + length);
  s.connect(f).connect(g).connect(to);
  s.start(t, Math.random()); s.stop(t + length);
}

function tone(to, { from, end = from, at = 0, length, type = 'sine' }) {
  const o = ctx.createOscillator(), g = ctx.createGain(), t = ctx.currentTime + at;
  o.type = type;
  o.frequency.setValueAtTime(from, t); o.frequency.exponentialRampToValueAtTime(end, t + length);
  g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(1, t + 0.02); g.gain.exponentialRampToValueAtTime(0.001, t + length);
  o.connect(g).connect(to); o.start(t); o.stop(t + length);
}

export function step(volume, pan) { if (ctx && volume > 0.01) burst(out(volume, pan), { freq: 140 + Math.random() * 60, length: 0.09, type: 'lowpass' }); }
export function take() { if (ctx) tone(out(0.12), { from: 420, end: 640, length: 0.12 }); }
export function right() { if (ctx) [523, 659, 784].forEach((f, i) => tone(out(0.14), { from: f, at: i * 0.11, length: 0.5 })); }
export function wrong() {
  if (!ctx) return;
  const o = out(0.7);
  burst(o, { freq: 900, length: 0.5 });
  for (let i = 0; i < 7; i++) burst(o, { freq: 700 + Math.random() * 3000, q: 6, at: i * 0.1 + Math.random() * 0.06, length: 0.25 });
}
export function wake() { if (ctx) tone(out(0.4), { from: 48, end: 110, length: 2.2, type: 'sawtooth' }); }
export function caught() { if (ctx) { const o = out(0.6); tone(o, { from: 320, end: 50, length: 0.9, type: 'sawtooth' }); burst(o, { freq: 500, length: 0.9 }); } }
export function open() { if (ctx) { const o = out(0.4); tone(o, { from: 90, end: 60, length: 0.7, type: 'square' }); burst(o, { freq: 300, length: 0.7 }); } }

// It breathes all the time, so you can tell which side it's on.
export function monster(me, yaw, m, on) {
  if (!ctx) return;
  if (!growl) {
    const s = ctx.createBufferSource(), f = ctx.createBiquadFilter(), wob = ctx.createOscillator(), depth = ctx.createGain(), breath = ctx.createGain();
    growl = { gain: ctx.createGain(), pan: ctx.createStereoPanner(), wob };
    s.buffer = hiss(); s.loop = true;
    f.type = 'bandpass'; f.frequency.value = 190; f.Q.value = 3;
    breath.gain.value = 0.55; depth.gain.value = 0.45;
    wob.connect(depth).connect(breath.gain);
    growl.gain.gain.value = 0;
    s.connect(f).connect(breath).connect(growl.gain).connect(growl.pan).connect(ctx.destination);
    s.start(); wob.start();
  }
  const d = on ? dist(me, m) : 99, t = ctx.currentTime;
  const v = Math.max(0, 1 - d / 13) ** 2 * (clear(me, m) ? 2.6 : 1.3) * (m.mode === 'sleep' ? 0.5 : 1);
  growl.gain.gain.setTargetAtTime(v, t, 0.1);
  growl.pan.pan.setTargetAtTime(side(me, m, yaw), t, 0.1);
  growl.wob.frequency.setTargetAtTime(m.mode === 'hunt' ? 2.2 : 0.35, t, 0.2);
}
