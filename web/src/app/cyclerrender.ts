// Draws the cycler toy (docs/toy-cycler-skimming.md §3.2, §4). Reads the session; never changes it.

import { ATLAS, CYCLER, slotsReady, TIDE, type CyclerSession, type PathReading } from '../game/cycler';
import { trackAt } from '../game/toysystem';
import type { Prediction } from '../sim/predict';
import { Glow, stamp, type Particles } from './particles';
import { drawPlanet, drawSky, drawStar, drawTrack, drawTrail, TAU, type Shift, type Trail } from './toydraw';
import type { ToyShell } from './toyshell';

type G = CanvasRenderingContext2D;

/** A path worked out ahead, and what it meets. */
export interface ShownPath { id: number; pred: Prediction; read: PathReading; /** First sample that is on the path. */ from: number; crashed: boolean }

/** What the thumb is doing, for drawing. */
export interface AimView { x0: number; y0: number; x: number; y: number; power: number; locked: boolean; /** Body it starts from. */ from: number; /** 0..1: how near a held finger is to letting the probe go. */ letGo: number }

export interface CyclerFrame {
  s: CyclerSession;
  shell: ToyShell;
  /** The moment drawn: a step and a fraction. */
  now: number;
  part: number;
  time: number;
  game: number;
  trails: Map<number, Trail>;
  sparks: Particles;
  paths: { p: ShownPath; alpha: number; aiming: boolean }[];
  aim: AimView | null;
  /** What a pull anywhere acts on (a probe, TIDE or -1), and when it was picked (real seconds, as `time`). */
  picked: { id: number; at: number };
  /** 0..1, fading: Tide just took ore in / just lit a slot / was asked for a probe it hasn't got. */
  glow: { home: number; slot: number; empty: number };
}

const at = { x: 0, y: 0 }, off = { x: 0, y: 0 };
const gradeGlow = (grade: number) => (grade >= 5 ? Glow.Violet : grade >= 3 ? Glow.Cyan : Glow.Gold);

export function drawCycler(g: G, f: CyclerFrame) {
  const { s, shell, now, time } = f, v = shell.view, w = s.world, st = s.state, dt = w.config.dt;
  const shift: Shift = (step, out) => shell.shift(w, now, step, out);
  drawSky(g, v);

  // The belts, as breath on glass, and the planets' tracks.
  drawTrack(g, v, 121, 22 * v.scale, 'rgba(255,190,110,0.022)');
  drawTrack(g, v, CYCLER.belt[0] + CYCLER.belt[1] / 2, (CYCLER.belt[1] + 8) * v.scale, 'rgba(255,205,120,0.035)');
  drawTrack(g, v, 337, 50 * v.scale, 'rgba(120,225,255,0.026)');
  for (const p of CYCLER.planets) drawTrack(g, v, p.r, 1, `rgba(${p.color},0.13)`);

  drawStar(g, v, CYCLER.star.radius, 92, time);

  for (const q of f.paths) drawPath(g, f, q.p, q.alpha, q.aiming, shift);

  // Rocks: a lump of stone, and over it a glint as bright as the ore it has left.
  g.globalAlpha = 1;
  g.fillStyle = '#8a7a78';
  g.beginPath();
  for (const r of st.rocks) {
    trackAt(r, now, dt, at);
    const x = v.sx(at.x), y = v.sy(at.y), q = Math.max(1, r.radius * v.scale * 0.62);
    g.moveTo(x + q, y); g.arc(x, y, q, 0, TAU);
  }
  g.fill();
  g.globalCompositeOperation = 'lighter';
  const px = Math.max(0.75, Math.min(1.6, v.scale));
  for (let k = 0; k < st.rocks.length; k++) {
    const r = st.rocks[k], full = r.ore / r.cap;
    trackAt(r, now, dt, at);
    const x = v.sx(at.x), y = v.sy(at.y);
    if (x < -20 || y < -20 || x > v.W + 20 || y > v.H + 20) continue;
    const tw = 0.8 + 0.2 * Math.sin(time * (1.1 + (k % 7) * 0.23) + k * 2.4);
    stamp(g, gradeGlow(r.grade), x, y, (5.5 + 1.6 * r.radius) * px * (0.6 + 0.4 * full), (0.12 + 0.75 * full) * tw);
    if (r.grade >= 3) stamp(g, Glow.Gold, x, y, 6 * px, 0.45 * full * tw);
  }

  g.globalCompositeOperation = 'source-over';
  g.globalAlpha = 1;

  for (const p of CYCLER.planets) {
    if (p.id === TIDE) continue;
    trackAt(w.body(p.id)!.rail!, now, dt, at);
    drawPlanet(g, v, at.x, at.y, CYCLER.drawn[p.id], p.color, p.id === ATLAS);
  }
  drawTide(g, f);

  // Probes: a ribbon, then a halo that warms as the hold fills, then a bright core.
  for (const p of st.probes) {
    const b = w.body(p.id), t = f.trails.get(p.id);
    if (!b) continue;
    const i = w.index(p.id), bx = w.startX[i] + (b.x - w.startX[i]) * f.part, by = w.startY[i] + (b.y - w.startY[i]) * f.part;
    if (t) drawTrail(g, v, t, bx, by, shift, 3, 0.8);
    const x = v.sx(bx), y = v.sy(by), load = p.cargo / st.cfg.cargoCap;
    g.globalCompositeOperation = 'lighter';
    stamp(g, Glow.Cyan, x, y, 13, 0.55);
    stamp(g, Glow.Gold, x, y, 9 + 17 * load, 0.95 * load);
    stamp(g, Glow.White, x, y, 6.5, 1);
    g.globalCompositeOperation = 'source-over';
    g.globalAlpha = 1;
    // Just picked: a ring from outside the thumb closes on it.
    const since = f.time - f.picked.at;
    if (f.picked.id === p.id && since < 0.5) {
      const k = 1 - (1 - since / 0.5) ** 3;
      g.strokeStyle = `rgba(190,248,255,${0.95 * (1 - since / 0.5)})`; g.lineWidth = 2.5;
      g.beginPath(); g.arc(x, y, 62 - 47 * k, 0, TAU); g.stroke();
    }
    // Nudges left: a thin arc, only while it is the one in hand.
    if (f.picked.id === p.id || f.aim?.from === p.id || f.paths.some((q) => q.p.id === p.id)) {
      g.strokeStyle = 'rgba(110,236,255,0.18)'; g.lineWidth = 2;
      g.beginPath(); g.arc(x, y, 15, 0, TAU); g.stroke();
      g.strokeStyle = 'rgba(110,236,255,0.9)';
      g.beginPath(); g.arc(x, y, 15, -Math.PI / 2, -Math.PI / 2 + (TAU * b.fuel) / st.cfg.probeTank); g.stroke();
    }
  }
  f.sparks.frame(g, v, f.game);
  if (f.aim) drawAim(g, f, f.aim);
}

function drawTide(g: G, f: CyclerFrame) {
  const { s, shell, now, time } = f, v = shell.view, st = s.state, p = CYCLER.planets[0];
  trackAt(s.world.body(TIDE)!.rail!, now, s.world.config.dt, at);
  const x = v.sx(at.x), y = v.sy(at.y), R = st.cfg.deliveryRadius * v.scale, r = Math.max(7, CYCLER.drawn[TIDE] * v.scale);
  g.globalCompositeOperation = 'lighter';
  stamp(g, Glow.Blue, x, y, R * 1.25, 0.34 + 0.05 * Math.sin(time * 1.3));
  stamp(g, Glow.Gold, x, y, R * 1.3, 0.6 * f.glow.home + 0.6 * f.glow.slot);
  g.strokeStyle = `rgba(120,200,255,${0.2 + 0.4 * f.glow.home})`; g.lineWidth = 1.2; g.globalAlpha = 1;
  g.beginPath(); g.arc(x, y, R, 0, TAU); g.stroke();
  g.globalCompositeOperation = 'source-over';
  drawPlanet(g, v, at.x, at.y, r / v.scale, p.color, false);

  if (f.picked.id === TIDE) { g.strokeStyle = 'rgba(216,251,255,0.85)'; g.lineWidth = 1.8; g.beginPath(); g.arc(x, y, r + 22, 0, TAU); g.stroke(); }

  // How near the next slot is, as a gold halo.
  const h = r + 6, k = Math.min(1, st.banked / st.goal);
  g.lineWidth = 2.5; g.lineCap = 'round';
  g.strokeStyle = 'rgba(255,200,96,0.14)';
  g.beginPath(); g.arc(x, y, h, 0, TAU); g.stroke();
  if (k > 0.005) { g.strokeStyle = '#ffd27a'; g.beginPath(); g.arc(x, y, h, -Math.PI / 2, -Math.PI / 2 + TAU * k); g.stroke(); }

  // One pip a slot: bright when a probe is ready, dim while it is out.
  const ready = slotsReady(st), n = st.slots, d = h + 8, spin = time * 0.25, shake = f.glow.empty * 3 * Math.sin(time * 60);
  g.globalCompositeOperation = 'lighter';
  for (let i = 0; i < n; i++) {
    const a = spin + (i * TAU) / n, qx = x + shake + d * Math.cos(a), qy = y + d * Math.sin(a);
    if (i < ready) { stamp(g, Glow.Cyan, qx, qy, 9 + 1.5 * Math.sin(time * 3 + i), 0.95); stamp(g, Glow.White, qx, qy, 4.5, 1); }
    else stamp(g, f.glow.empty > 0 ? Glow.Crimson : Glow.Blue, qx, qy, 5.5, 0.4 + 0.5 * f.glow.empty);
  }
  g.globalAlpha = 1;
  g.globalCompositeOperation = 'source-over';
}

/**
 * The road ahead: a ribbon that fades with every lap, gold where it will skim, cyan round a slingshot, a bead
 * at every pass home, a red burst if it ends in a crash.
 */
function drawPath(g: G, f: CyclerFrame, p: ShownPath, alpha: number, aiming: boolean, shift: Shift) {
  const v = f.shell.view, t = p.pred.tracks.get(p.id)!, steps = p.pred.steps, n = steps.length, { read } = p;
  let from = p.from;
  while (from < n - 1 && steps[from] < f.now) from++;
  if (from >= n - 1) return;
  const X = (i: number) => { shift(steps[i], off); return v.sx(t[2 * i] + off.x); }, Y = (i: number) => v.sy(t[2 * i + 1] + off.y);
  // (Y uses the shift X just worked out for the same sample.)
  const span = n - from, fade = (i: number) => (1 - (i - from) / span) ** 1.15 * 0.88 + 0.12;
  g.globalCompositeOperation = 'lighter';
  g.lineJoin = 'round'; g.lineCap = 'butt';
  const CH = Math.max(10, Math.ceil(span / 48));
  for (let i = from; i < n - 1; i += CH) {
    const end = Math.min(n - 1, i + CH), a = alpha * fade(i), sling = read.sling[i] || read.sling[end];
    g.beginPath();
    g.moveTo(X(i), Y(i));
    for (let j = i + 1; j <= end; j++) g.lineTo(X(j), Y(j));
    g.strokeStyle = sling ? 'rgb(60,240,255)' : 'rgb(120,170,255)';
    g.globalAlpha = a * (sling ? 0.3 : 0.15); g.lineWidth = sling ? 9 : 6.5; g.stroke();
    g.globalAlpha = a * (sling ? 1 : 0.75); g.lineWidth = sling ? 2 : 1.5; g.stroke();
  }
  // Gold swells: how much lights up is how good the throw is.
  for (let i = from; i < n; i += 2) {
    const q = Math.max(read.glow[i], i + 1 < n ? read.glow[i + 1] : 0);
    if (q <= 0) continue;
    const k = Math.min(1, q / 16);
    stamp(g, Glow.Gold, X(i), Y(i), 5 + 13 * Math.sqrt(k), alpha * (0.18 + 0.4 * k) * (0.5 + 0.5 * fade(i)));
  }
  if (aiming) {
    for (let k = 0; k < read.rockAt.length; k++) {
      const i = read.rockAt[k];
      if (i < from || read.rockOre[k] < 0.4) continue;
      const r = f.s.state.rocks[k];
      trackAt(r, steps[i], f.s.world.config.dt, at);
      shift(steps[i], off);
      stamp(g, gradeGlow(r.grade), v.sx(at.x + off.x), v.sy(at.y + off.y), 7 + Math.min(9, read.rockOre[k]), 0.7 * alpha * fade(i));
    }
  }
  // Passes home: the more of these, the better the loop closes on itself.
  const pulse = 0.5 + 0.5 * Math.sin(f.time * 5);
  let lap = 0;
  for (const i of read.returns) {
    if (i < from) continue;
    const x = X(i), y = Y(i), a = alpha * Math.max(0.55, fade(i)), d = 6 + 1.5 * pulse;
    stamp(g, Glow.Cyan, x, y, 20 + 5 * pulse, 0.8 * a);
    stamp(g, Glow.Gold, x, y, 11, 0.9 * a);
    g.globalAlpha = a; g.strokeStyle = '#d8fbff'; g.lineWidth = 1.8;
    g.beginPath(); g.moveTo(x, y - d); g.lineTo(x + d, y); g.lineTo(x, y + d); g.lineTo(x - d, y); g.closePath(); g.stroke();
    // One ring for each pass before it.
    for (let q = 0; q < Math.min(3, lap); q++) { g.globalAlpha = 0.5 * a; g.lineWidth = 1; g.beginPath(); g.arc(x, y, 12 + 4 * q, 0, TAU); g.stroke(); }
    lap++;
  }
  if (p.crashed) {
    const i = n - 1, x = X(i), y = Y(i);
    stamp(g, Glow.Crimson, x, y, 24 + 5 * pulse, alpha);
    g.globalAlpha = alpha; g.strokeStyle = '#ff8a78'; g.lineWidth = 2;
    g.beginPath();
    for (let q = 0; q < 8; q++) { const a = (q * TAU) / 8; g.moveTo(x + 5 * Math.cos(a), y + 5 * Math.sin(a)); g.lineTo(x + (q % 2 ? 9 : 13) * Math.cos(a), y + (q % 2 ? 9 : 13) * Math.sin(a)); }
    g.stroke();
  }
  g.globalAlpha = 1;
  g.globalCompositeOperation = 'source-over';
}

function drawAim(g: G, f: CyclerFrame, a: AimView) {
  const v = f.shell.view, w = f.s.world;
  let x: number, y: number;
  const i = w.index(a.from), b = w.bodies[i];
  if (!b) return;
  if (b.rail) { trackAt(b.rail, f.now, w.config.dt, at); x = v.sx(at.x); y = v.sy(at.y); }
  else { x = v.sx(w.startX[i] + (b.x - w.startX[i]) * f.part); y = v.sy(w.startY[i] + (b.y - w.startY[i]) * f.part); }
  g.lineCap = 'round';
  if (a.power > 0) {
    // The band being pulled: from the body toward the thumb, warmer the harder.
    const dx = a.x - a.x0, dy = a.y - a.y0, hue = 190 - 150 * a.power;
    g.strokeStyle = `hsla(${hue},95%,72%,${a.locked ? 0.95 : 0.55})`;
    g.lineWidth = 2 + 2.5 * a.power;
    g.setLineDash([2, 7]);
    g.beginPath(); g.moveTo(x, y); g.lineTo(x + dx, y + dy); g.stroke();
    g.setLineDash([]);
    if (a.locked) { g.globalCompositeOperation = 'lighter'; stamp(g, Glow.White, x + dx, y + dy, 12, 0.8); g.globalAlpha = 1; g.globalCompositeOperation = 'source-over'; }
  }
  if (a.letGo > 0) {
    g.strokeStyle = '#ff6a58'; g.lineWidth = 3;
    g.beginPath(); g.arc(x, y, 24, -Math.PI / 2, -Math.PI / 2 + TAU * a.letGo); g.stroke();
  }
}
