// Draws the breathe toy (docs/toy-orbit-breathing.md §3, §4). Reads the session; never changes it.

import { ATLAS, BREATHE, moteAt, reachOf, SHIP, solarRate, TIDE, type BreatheSession } from '../game/breathe';
import { trackAt } from '../game/toysystem';
import type { OrbitElements } from '../sim/osculating';
import type { Prediction } from '../sim/predict';
import { Glow, stamp, type Particles } from './particles';
import { drawPlanet, drawSky, drawStar, drawTrack, drawTrail, TAU, type Shift, type Trail } from './toydraw';
import type { ToyShell } from './toyshell';

type G = CanvasRenderingContext2D;

export interface Ring { o: OrbitElements; pts: Float64Array; n: number; closed: boolean }

export interface BreatheFrame {
  s: BreatheSession;
  shell: ToyShell;
  now: number;
  part: number;
  time: number;
  game: number;
  trail: Trail;
  sparks: Particles;
  /** The orbit it is on this instant, and the one it will be on once past the planets near it. */
  ring: Ring | null;
  after: Ring | null;
  /** The real road past the planets for the next few seconds, and how much it matters (0..1). */
  bend: Prediction | null;
  bendK: number;
  thrust: { x: number; y: number; power: number; locked: boolean } | null;
  /** The thumb: where it came down and where it is, css px. */
  thumb: { x0: number; y0: number; x: number; y: number } | null;
  /** How fast the far side is growing (+) or shrinking (−), −1..1. */
  swell: number;
  /** 0..1, fading. */
  glow: { bank: number; surge: number };
  /** Per mote, 0..1: fading in after coming back. */
  moteIn: Float32Array;
}

const at = { x: 0, y: 0 }, off = { x: 0, y: 0 };
const VALUE_GLOW: Record<number, Glow> = { 1: Glow.Amber, 2: Glow.Gold, 4: Glow.Cyan, 8: Glow.Violet };
export const moteGlow = (value: number): Glow => VALUE_GLOW[value] ?? Glow.White;

export function drawBreathe(g: G, f: BreatheFrame) {
  const { s, shell, now, time } = f, v = shell.view, w = s.world, st = s.state, dt = w.config.dt;
  const shift: Shift = (step, out) => shell.shift(w, now, step, out);
  drawSky(g, v);
  st.streams.forEach((q) => { if (q.e === 0) drawTrack(g, v, q.a, 16 * v.scale, `rgba(${q.color},0.028)`); });
  const deep = st.streams.find((q) => q.e > 0);
  if (deep) {
    const c = deep.a * deep.e;
    g.strokeStyle = `rgba(${deep.color},0.028)`; g.lineWidth = 16 * v.scale;
    g.beginPath(); g.ellipse(v.sx(-c * Math.cos(deep.peri)), v.sy(-c * Math.sin(deep.peri)), deep.a * v.scale, deep.a * Math.sqrt(1 - deep.e ** 2) * v.scale, -deep.peri, 0, TAU); g.stroke();
  }
  for (const p of BREATHE.planets) drawTrack(g, v, p.r, 1, `rgba(${p.color},0.11)`);
  drawStar(g, v, BREATHE.star.radius, st.cfg.solarRadius, time);

  const b = w.body(SHIP), i = w.index(SHIP);
  const bx = b ? w.startX[i] + (b.x - w.startX[i]) * f.part : 0, by = b ? w.startY[i] + (b.y - w.startY[i]) * f.part : 0;

  if (b && f.ring) {
    // In a planet's own frame an orbit round the star means little: it steps back.
    const inFrame = shell.focus >= 0 && shell.focus !== SHIP ? 1 - 0.75 * shell.frameMix : 1;
    drawRing(g, f, f.ring, (1 - 0.6 * f.bendK) * inFrame, true);
    if (f.bend && f.bendK > 0) {
      if (f.after) drawRing(g, f, f.after, 0.55 * f.bendK * inFrame, false);
      drawBend(g, f, f.bend, f.bendK, bx, by, shift);
    }
  }

  // Motes.
  g.globalCompositeOperation = 'lighter';
  const px = Math.max(0.8, Math.min(1.5, v.scale));
  for (let k = 0; k < st.motes.length; k++) {
    const m = st.motes[k], a = f.moteIn[k];
    if (a <= 0) continue;
    moteAt(st, m, now, dt, at);
    const x = v.sx(at.x), y = v.sy(at.y);
    if (x < -20 || y < -20 || x > v.W + 20 || y > v.H + 20) continue;
    const q = st.streams[m.stream].value, tw = 0.75 + 0.25 * Math.sin(time * 2.1 + k * 1.7);
    stamp(g, moteGlow(q), x, y, (8 + 1.2 * Math.log2(q + 1)) * px * (1 + 0.8 * (1 - a)), 0.85 * a * tw);
    stamp(g, Glow.White, x, y, 2.6 * px, 0.8 * a);
  }
  g.globalAlpha = 1;
  g.globalCompositeOperation = 'source-over';

  for (const p of BREATHE.planets) {
    trackAt(w.body(p.id)!.rail!, now, dt, at);
    const R = BREATHE.drawn[p.id], x = v.sx(at.x), y = v.sy(at.y);
    if (p.id === TIDE) {
      const A = st.cfg.deliveryRadius * v.scale;
      g.globalCompositeOperation = 'lighter';
      stamp(g, Glow.Blue, x, y, A * 1.25, 0.34 + 0.05 * Math.sin(time * 1.3));
      stamp(g, Glow.Gold, x, y, A * 1.4, 0.7 * f.glow.bank);
      g.globalAlpha = 1; g.lineWidth = 1.2; g.strokeStyle = `rgba(120,200,255,${0.2 + 0.4 * f.glow.bank})`;
      g.beginPath(); g.arc(x, y, A, 0, TAU); g.stroke();
      // All that was brought home: rings of light, each one filling after the last.
      let left = st.banked, need = 40;
      for (let q = 0; q < 6 && left > 0; q++) {
        const k = Math.min(1, left / need);
        g.strokeStyle = `rgba(255,210,122,${0.85 - 0.1 * q})`; g.lineWidth = 2;
        g.beginPath(); g.arc(x, y, Math.max(6, R * v.scale) + 5 + 3.5 * q, -Math.PI / 2, -Math.PI / 2 + TAU * k); g.stroke();
        left -= need; need *= 1.8;
      }
      g.globalCompositeOperation = 'source-over';
    } else if (b) {
      // Its pull, felt: ripples on the side facing the ship.
      const d = Math.hypot(bx - at.x, by - at.y), zone = R * BREATHE.slingZone * 1.5;
      if (d < zone) {
        const k = 1 - d / zone, a = Math.atan2(-(by - at.y), bx - at.x);
        g.globalCompositeOperation = 'lighter'; g.strokeStyle = `rgb(${p.color})`; g.lineWidth = 1.5;
        for (let q = 0; q < 4; q++) {
          const u = (q / 4 + time * 0.35) % 1;
          g.globalAlpha = k * 0.6 * Math.sin(Math.PI * u);
          g.beginPath(); g.arc(x, y, (R * 1.3 + u * (zone * 0.6 - R)) * v.scale, a - 0.7, a + 0.7); g.stroke();
        }
        g.globalAlpha = 1; g.globalCompositeOperation = 'source-over';
      }
    }
    drawPlanet(g, v, at.x, at.y, R, p.color, p.id === ATLAS);
  }

  if (b) {
    drawTrail(g, v, f.trail, bx, by, shift, 3.2, 0.75);
    drawShip(g, f, bx, by, b.vx, b.vy, b.fuel, shift);
  }
  f.sparks.frame(g, v, f.game);
  if (f.thumb && st.cfg.controlStyle === 'joystick') {
    const t = f.thumb, dx = t.x - t.x0, dy = t.y - t.y0, d = Math.hypot(dx, dy), k = d > 75 ? 75 / d : 1;
    g.strokeStyle = 'rgba(200,225,255,0.16)'; g.lineWidth = 1.5;
    g.beginPath(); g.arc(t.x0, t.y0, 75, 0, TAU); g.stroke();
    g.fillStyle = 'rgba(200,225,255,0.22)';
    g.beginPath(); g.arc(t.x0 + dx * k, t.y0 + dy * k, 17, 0, TAU); g.fill();
  }
}

/** The living ring: brightest just ahead of the ship, fading round behind it; beads at its nearest and farthest. */
function drawRing(g: G, f: BreatheFrame, r: Ring, alpha: number, main: boolean) {
  const v = f.shell.view, p = r.pts, n = r.n, o = r.o, plunge = o.rp < BREATHE.star.radius * 1.15;
  g.globalCompositeOperation = 'lighter';
  g.lineJoin = 'round'; g.lineCap = 'butt';
  const CH = 3, danger = BREATHE.star.radius * 5;
  for (let i = 0; i < n - 1; i += CH) {
    const end = Math.min(n - 1, i + CH), q = i / n, x = p[2 * i], y = p[2 * i + 1], R = Math.hypot(x, y);
    // Energy going in shows on the far side, where it goes.
    const far = o.ra < Infinity && o.ra > o.rp ? Math.max(0, (R - o.rp) / (o.ra - o.rp)) : 0, lift = Math.abs(f.swell) * far * (main ? 1 : 0);
    const hot = plunge && R < danger;
    g.strokeStyle = hot ? 'rgb(255,96,60)' : lift > 0.05 && f.swell > 0 ? 'rgb(150,240,255)' : lift > 0.05 ? 'rgb(255,190,140)' : r.closed ? 'rgb(118,176,255)' : 'rgb(196,150,255)';
    g.beginPath();
    g.moveTo(v.sx(x), v.sy(y));
    for (let j = i + 1; j <= end; j++) g.lineTo(v.sx(p[2 * j]), v.sy(p[2 * j + 1]));
    const a = alpha * (0.3 + 0.7 * (1 - q) ** 1.3) * (hot ? 1.3 : 1);
    g.globalAlpha = Math.min(1, a * (0.15 + 0.35 * lift)); g.lineWidth = 6 + 8 * lift; g.stroke();
    g.globalAlpha = Math.min(1, a * (0.85 + 0.15 * lift)); g.lineWidth = 1.5 + lift; g.stroke();
  }
  // Beads fade out as the orbit rounds off: on a circle there is no near or far.
  const k = alpha * Math.min(1, o.e / 0.04), c = Math.cos(o.omega), s = Math.sin(o.omega);
  if (!plunge) stamp(g, Glow.Gold, v.sx(o.rp * c), v.sy(o.rp * s), 13, 0.95 * k);
  if (r.closed) stamp(g, Glow.Blue, v.sx(-o.ra * c), v.sy(-o.ra * s), 15 + 6 * Math.abs(f.swell), 0.95 * k);
  if (!plunge) stamp(g, Glow.White, v.sx(o.rp * c), v.sy(o.rp * s), 5, k);
  if (r.closed) stamp(g, Glow.White, v.sx(-o.ra * c), v.sy(-o.ra * s), 5, k);
  g.globalAlpha = 1;
  g.globalCompositeOperation = 'source-over';
}

/** The first seconds of the real road, over the ring, where a planet bends it. */
function drawBend(g: G, f: BreatheFrame, p: Prediction, k: number, bx: number, by: number, shift: Shift) {
  const v = f.shell.view, t = p.tracks.get(SHIP)!, n = p.steps.length;
  g.globalCompositeOperation = 'lighter';
  g.strokeStyle = 'rgb(120,244,255)'; g.lineJoin = 'round'; g.lineCap = 'butt';
  let x = v.sx(bx), y = v.sy(by);
  const CH = 8;
  for (let i = 1; i < n; i += CH) {
    g.beginPath(); g.moveTo(x, y);
    for (let j = i; j < Math.min(n, i + CH); j++) { shift(p.steps[j], off); x = v.sx(t[2 * j] + off.x); y = v.sy(t[2 * j + 1] + off.y); g.lineTo(x, y); }
    const a = k * (1 - 0.75 * (i / n));
    g.globalAlpha = a * 0.22; g.lineWidth = 8; g.stroke();
    g.globalAlpha = a; g.lineWidth = 2; g.stroke();
  }
  if (p.events.some((e) => e.type === 'collision' && e.body === SHIP)) stamp(g, Glow.Crimson, x, y, 24 + 5 * Math.sin(f.time * 8), k);
  g.globalAlpha = 1;
  g.globalCompositeOperation = 'source-over';
}

function drawShip(g: G, f: BreatheFrame, bx: number, by: number, vx: number, vy: number, fuel: number, shift: Shift) {
  const { s, time } = f, v = f.shell.view, c = s.state.cfg, x = v.sx(bx), y = v.sy(by), T = f.thrust, sun = Math.min(1, solarRate(c, Math.hypot(bx, by)) / 5);
  g.globalCompositeOperation = 'lighter';
  // The haul: fireflies in the wake, one each.
  const tail = s.state.tail, tr = f.trail;
  for (let i = 0; i < Math.min(70, tail.length); i++) {
    const k = 2 + i * 0.8, lo = Math.floor(k), hi = lo + 1;
    if (hi >= tr.n) break;
    const p = tr.back(lo), q = tr.back(hi), u = k - lo;
    shift(tr.at[p], off);
    const wob = 4.5 * Math.sin(time * 3.1 + i * 1.9), dx = tr.x[p] - tr.x[q], dy = tr.y[p] - tr.y[q], d = Math.hypot(dx, dy) || 1;
    const tx = v.sx(tr.x[p] + (tr.x[q] - tr.x[p]) * u + off.x) + (dy / d) * wob, ty = v.sy(tr.y[p] + (tr.y[q] - tr.y[p]) * u + off.y) + (dx / d) * wob;
    stamp(g, moteGlow(tail[tail.length - 1 - i]), tx, ty, 6.5 + 1.2 * Math.sin(time * 5 + i), 0.95);
  }
  stamp(g, Glow.Cyan, x, y, 26, 0.4);
  stamp(g, Glow.Gold, x, y, 34, 0.8 * sun);
  stamp(g, Glow.Cyan, x, y, 44, 0.8 * f.glow.surge);
  // How far the magnet reaches, only while a flow is on.
  if (s.state.flow > 1) {
    g.strokeStyle = 'rgb(255,214,120)'; g.globalAlpha = Math.min(0.5, 0.08 * s.state.flow); g.lineWidth = 1.2;
    g.beginPath(); g.arc(x, y, reachOf(s.state) * v.scale, 0, TAU); g.stroke();
  }
  // Plasma: a ring round the ship, as full as it is.
  const k = fuel / c.maxPlasma, low = k < 0.15;
  g.lineCap = 'round'; g.lineWidth = 3; g.globalAlpha = 0.16; g.strokeStyle = 'rgb(110,236,255)';
  g.beginPath(); g.arc(x, y, 17, 0, TAU); g.stroke();
  g.globalAlpha = low ? 0.6 + 0.4 * Math.sin(time * 9) : 0.95;
  g.strokeStyle = f.glow.surge > 0.05 ? 'rgb(170,250,255)' : sun > 0.05 ? 'rgb(255,205,110)' : low ? 'rgb(255,130,90)' : 'rgb(90,215,255)';
  if (k > 0.01) { g.beginPath(); g.arc(x, y, 17, -Math.PI / 2, -Math.PI / 2 + TAU * k); g.stroke(); }

  const pro = Math.atan2(-vy, vx);
  if (f.thumb) {
    // Compass: which way is ahead, which way is back, and where the push goes.
    g.strokeStyle = 'rgb(190,220,255)'; g.lineWidth = 1; g.globalAlpha = 0.16;
    g.beginPath(); g.arc(x, y, 36, 0, TAU); g.stroke();
    for (const a of [pro, pro + Math.PI]) {
      const on = !!T?.locked && Math.cos(Math.atan2(-T.y, T.x) - a) > 0.9;
      stamp(g, on ? Glow.White : Glow.Cyan, x + 36 * Math.cos(a), y + 36 * Math.sin(a), on ? 13 : 7, on ? 1 : 0.7);
    }
    if (T && T.power > 0) {
      const a = Math.atan2(-T.y, T.x);
      g.globalAlpha = 0.9; g.lineWidth = 2.5; g.strokeStyle = 'rgb(225,245,255)';
      g.beginPath(); g.arc(x, y, 36, a - 0.1 - 0.16 * T.power, a + 0.1 + 0.16 * T.power); g.stroke();
    }
  }
  const burning = !!T && T.power > 0 && fuel > 0.05, way = burning ? Math.atan2(-T.y, T.x) : pro;
  g.save();
  g.translate(x, y); g.rotate(way);
  if (burning) {
    const L = (16 + 26 * T.power) * (0.85 + 0.15 * Math.sin(time * 71) + 0.08 * Math.sin(time * 43)), q = g.createLinearGradient(-6, 0, -6 - L, 0);
    q.addColorStop(0, 'rgba(235,253,255,0.95)'); q.addColorStop(0.35, 'rgba(110,226,255,0.6)'); q.addColorStop(1, 'rgba(90,120,255,0)');
    g.globalAlpha = 1; g.fillStyle = q;
    g.beginPath(); g.moveTo(-5, -3.6); g.quadraticCurveTo(-6 - L * 0.5, -3, -6 - L, 0); g.quadraticCurveTo(-6 - L * 0.5, 3, -5, 3.6); g.closePath(); g.fill();
  }
  g.globalCompositeOperation = 'source-over'; g.globalAlpha = 1;
  g.fillStyle = '#f4fbff';
  g.beginPath(); g.moveTo(10, 0); g.lineTo(-6.5, -5.4); g.lineTo(-3.4, 0); g.lineTo(-6.5, 5.4); g.closePath(); g.fill();
  g.restore();
}
