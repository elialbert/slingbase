// Draws the game (docs/toy-cycler-skimming.md §3.2, §4). Reads the session; never changes it.
// Light is baked sprites stamped additively and plain strokes: no shadowBlur, nothing allocated per frame
// but a few short strings.

import { attuned, ATLAS, auraOf, cometAt, cometNow, CYCLER, DUNE, FIRST_STATION, gateAxis, headingOf, holdOf, isStation, lagrange, orbitAt, reachOf, seedsOwned, seedsReady, slotsReady, takes, tankOf, TIDE, type CyclerSession, type Load, type Orbit, type PathReading, type Probe, type SeedKind } from '../game/cycler';
import { orbitRate, trackAt } from '../game/toysystem';
import type { Prediction } from '../sim/predict';
import { Glow, RGB, stamp, type Particles } from './particles';
import { dart, drawDust, drawPlanet, drawSky, drawStar, drawTrack, drawTrail, dustRing, glint, TAU, wake, type Dust, type Shift, type Trail } from './toydraw';
import type { ToyShell, View } from './toyshell';

type G = CanvasRenderingContext2D;

/** A path worked out ahead, and what it meets. */
export interface ShownPath { id: number; pred: Prediction; read: PathReading; /** First sample that is on the path. */ from: number; crashed: boolean }

/** What the thumb is doing, for drawing. */
export interface AimView {
  x0: number; y0: number; x: number; y: number; power: number; locked: boolean;
  /** Body it acts on, and whether the finger began on it (or is steering from somewhere else). */
  from: number; on: boolean;
  /** The push as it stands: a unit direction in the world, and how much. */
  want: { dx: number; dy: number; dv: number } | null;
  /** Turning a gate: the way it would push, radians round from the way it is going; null until the pull is long enough. */
  turn: number | null;
  /** How much of the pull (0..1, as `power`) leaves the probe's attunement alone; 0: nothing to mark. */
  gentle: number;
}

/** Whose pill it is, and the buttons a pill can have. */
export type PillKind = 'probe' | 'seed' | 'relay' | 'gate' | 'tide';
export type PillButton = 'x' | 'retire' | 'deploy' | 'reclaim' | 'dart' | 'relaySeed' | 'gateSeed';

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
  /** What a pull anywhere acts on (a probe, TIDE or -1), when it was picked and when that lapses (real seconds, as `time`). */
  picked: { id: number; at: number; until: number };
  /** The probe in the light, and how far everything else has dimmed for it, 0..1. */
  spot: { id: number; k: number };
  /** The pill at the bottom while something is picked: how far in it is, whose it is, its buttons, what is pressed and how far a held one has got (0..1). */
  pill: { k: number; id: number; kind: PillKind; buttons: PillButton[]; down: '' | PillButton; hold: number };
  /**
   * 0..1, fading: Tide took ore in / lit a slot / was asked for a probe it hasn't got / a stage began; a probe whipped
   * round Dune, Atlas; per station slot, a relay is beaming / a gate fired / it has just unfolded; something was
   * refused; something new is on Tide's pill.
   */
  fx: { home: number; slot: number; empty: number; stage: number; lens: number[]; beam: number[]; gate: number[]; born: number[]; deny: number; chip: number };
  /** What Tide flings next. */
  load: Load;
  /** Worth a minute Tide is taking in, eased. */
  flow: number;
  /** A seed in hand or about to be flung: its kind (L-points are shown), the probe it is (or -1), and the track it would settle on now. */
  build: { seed: '' | SeedKind; of: number; track: { orbit: Orbit; snap: number } | null };
}

/** Each probe's own colour, so a loop can be told from another at a glance. Heavy probes are gold. */
const ACCENTS: Glow[] = [Glow.Cyan, Glow.Mint, Glow.Sky, Glow.Peri, Glow.Rose];
export const accentOf = (p: { id: number; heavy: boolean; seed?: string }): Glow => (p.seed === 'gate' ? Glow.Cyan : p.heavy || p.seed ? Glow.Gold : ACCENTS[p.id % ACCENTS.length]);
const css = (k: Glow, a = 1) => `rgba(${RGB[k][0]},${RGB[k][1]},${RGB[k][2]},${a})`;
const wakes = new Map<Glow, string[]>();
const wakeOf = (k: Glow) => { let w = wakes.get(k); if (!w) wakes.set(k, (w = wake(RGB[k]))); return w; };
/** An attuned probe's wake: gold-white all the way. */
const TUNED = wake([255, 214, 140], [255, 244, 210]);

export const PILL = { w: 292, h: 58, /** Buttons: how far either side of the middle, and how near counts. */ dx: 116, r: 32 };
export const pillAt = (v: View, safe: number) => ({ x: v.W / 2, y: v.H - Math.max(14, safe) - 14 - PILL.h / 2 });

const at = { x: 0, y: 0 }, off = { x: 0, y: 0 };
const gradeGlow = (grade: number) => (grade >= 6 ? Glow.White : grade >= 5 ? Glow.Violet : grade >= 3 ? Glow.Cyan : Glow.Gold);
const SLINGERS = [DUNE, ATLAS];

let dust: { d: Dust; w: number }[] | null = null;
/** Each rock's outline: five or six corners, each a little nearer or further than the last. */
const shapes: Float32Array[] = [];
function shapeOf(k: number): Float32Array {
  return (shapes[k] ??= Float32Array.from({ length: 5 + (k % 2) }, (_, i) => 0.72 + 0.5 * Math.abs(Math.sin(k * 12.9898 + i * 78.233))));
}

export function drawCycler(g: G, f: CyclerFrame) {
  const { s, shell, now, time } = f, v = shell.view, w = s.world, st = s.state, c = st.cfg, dt = w.config.dt, M = CYCLER.star.mass;
  const shift: Shift = (step, out) => shell.shift(w, now, step, out);
  drawSky(g, v);

  // The belts: gossamer dust turning with their rocks, and the planets' tracks.
  dust ??= [
    { d: dustRing(3, 112, 130, [255, 186, 120]), w: orbitRate(M, 121) },
    { d: dustRing(5, CYCLER.belt[0], CYCLER.belt[0] + CYCLER.belt[1], [255, 205, 128]), w: orbitRate(M, CYCLER.belt[0] + CYCLER.belt[1] / 2) },
    { d: dustRing(8, 315, 360, [110, 220, 255]), w: orbitRate(M, 337) },
  ];
  g.globalCompositeOperation = 'lighter';
  for (const q of dust) drawDust(g, v, q.d, q.w * now * dt, 0.9);
  g.globalCompositeOperation = 'source-over';
  for (const p of CYCLER.planets) drawTrack(g, v, p.r, 1, `rgba(${p.color},0.13)`);

  drawStar(g, v, CYCLER.star.radius, 92, time);
  drawLens(g, f);
  drawBuild(g, f);
  drawStations(g, f);

  for (const q of f.paths) drawPath(g, f, q.p, q.alpha, q.aiming, shift);

  drawRocks(g, f);

  for (const p of CYCLER.planets) {
    if (p.id === TIDE) continue;
    trackAt(w.body(p.id)!.rail!, now, dt, at);
    drawPlanet(g, v, at.x, at.y, CYCLER.drawn[p.id], p.color, p.id === ATLAS, p.id === ATLAS);
  }
  drawTide(g, f);
  drawComet(g, f, shift);

  // Probes: a wake, threads to whatever they are skimming, a halo that warms as the hold fills, a dart.
  const spot = f.spot.k > 0.01 ? f.spot.id : -1;
  for (const p of st.probes) {
    const b = w.body(p.id), t = f.trails.get(p.id);
    if (!b) continue;
    const i = w.index(p.id), bx = w.startX[i] + (b.x - w.startX[i]) * f.part, by = w.startY[i] + (b.y - w.startY[i]) * f.part;
    const lit = spot < 0 || p.id === spot ? 1 : 1 - 0.62 * f.spot.k, hue = accentOf(p), tuned = attuned(p, c), big = p.heavy ? 1.45 : 1;
    const hold = holdOf(p, c), load = p.cargo / hold, reach = reachOf(p.heavy, tuned, c), over = !p.seed && p.over > now ? Math.min(1, ((p.over - now) * dt) / 2) : 0;
    if (t) drawTrail(g, v, t, bx, by, shift, 3 * big, 0.85 * lit, tuned ? TUNED : wakeOf(hue));
    const x = v.sx(bx), y = v.sy(by);
    if (x < -80 || y < -80 || x > v.W + 80 || y > v.H + 80) continue;
    g.globalCompositeOperation = 'lighter';
    g.lineCap = 'round';
    if (p.seed) {
      // A seed: a folded diamond, turning slowly, with a slow pulse. It takes nothing on the way.
      const spin = time * 0.9 + p.id, d = 8.5 + 0.8 * Math.sin(time * 3 + p.id);
      stamp(g, hue, x, y, 20, (0.6 + 0.15 * Math.sin(time * 3 + p.id)) * lit);
      stamp(g, Glow.White, x, y, 7, 0.9 * lit);
      g.globalCompositeOperation = 'source-over';
      g.globalAlpha = lit; g.fillStyle = p.seed === 'gate' ? '#e9fdff' : '#fff1cf'; g.strokeStyle = css(hue); g.lineWidth = 1.6; g.lineJoin = 'round';
      g.beginPath(); diamond(g, x, y, d, spin); g.fill(); g.stroke();
      g.beginPath(); diamond(g, x, y, d * 0.45, -spin); g.stroke();
      g.globalAlpha = 1;
      if (f.picked.id === p.id || f.aim?.from === p.id) drawReticle(g, f, p, x, y, Math.atan2(-b.vy, b.vx), b.fuel / tankOf(p, c), 0);
      continue;
    }
    drawSiphons(g, f, p, bx, by, x, y, reach, lit);
    stamp(g, hue, x, y, 13 * big, 0.55 * lit);
    stamp(g, Glow.Gold, x, y, (9 + 17 * load) * big, 0.95 * load * lit);
    if (tuned) { stamp(g, Glow.White, x, y, 17 * big, (0.36 + 0.1 * Math.sin(time * 2.4 + p.id)) * lit); glint(g, x, y, 15 * big, (0.5 + 0.3 * Math.sin(time * 1.7 + p.id)) * lit); }
    // The skim halo, where it is more than usual: electric and turning in overdrive, a steady gold-white once attuned.
    const R = reach * v.scale;
    if (over > 0) {
      stamp(g, Glow.Cyan, x, y, R * 1.25, 0.3 * over * lit);
      g.globalAlpha = 0.75 * over * lit; g.strokeStyle = '#7df3ff'; g.lineWidth = 1.6;
      g.setLineDash([5, 6]); g.lineDashOffset = -time * 34;
      g.beginPath(); g.arc(x, y, R, 0, TAU); g.stroke();
      g.setLineDash([]);
    } else if (tuned) {
      g.globalAlpha = 0.3 * lit; g.strokeStyle = '#ffe9b8'; g.lineWidth = 1;
      g.beginPath(); g.arc(x, y, R, 0, TAU); g.stroke();
    }
    g.globalCompositeOperation = 'source-over';
    g.globalAlpha = lit;
    // The dart: nose to where it is going.
    const ang = Math.atan2(-b.vy, b.vx);
    g.fillStyle = p.heavy ? '#fff1cf' : '#f6fcff'; g.strokeStyle = css(hue); g.lineWidth = 1.4; g.lineJoin = 'round';
    g.beginPath(); dart(g, x, y, ang, 7.5 * big, 4.6 * big); g.fill(); g.stroke();
    g.globalAlpha = 1;
    if (f.picked.id === p.id || f.aim?.from === p.id) drawReticle(g, f, p, x, y, ang, b.fuel / c.probeTank, R);
  }
  f.sparks.frame(g, v, f.game);
  if (f.aim) drawAim(g, f, f.aim);
  if (f.pill.k > 0.01) drawPill(g, f);
}

/** Threads of light from a probe to every rock, mote and aura it is trading with. */
function drawSiphons(g: G, f: CyclerFrame, p: Probe, bx: number, by: number, x: number, y: number, reach: number, lit: number) {
  const { s, now, time } = f, v = f.shell.view, st = s.state, c = st.cfg, dt = s.world.config.dt, r = Math.hypot(bx, by);
  const hold = holdOf(p, c);
  {
    for (let k = 0; k < st.rocks.length; k++) {
      const q = st.rocks[k];
      if (!(q.ore > 0) || Math.abs(q.r - r) >= reach || !takes(p.cargo, p.worth, hold, q.grade)) continue;
      trackAt(q, now, dt, at);
      const d = Math.hypot(bx - at.x, by - at.y);
      if (d < reach) thread(g, x, y, v.sx(at.x), v.sy(at.y), gradeGlow(q.grade), Math.min(1, 0.3 + 1.3 * (1 - d / reach)) * lit, k * 1.7, time, 1);
    }
    const comet = cometNow(c, now * dt);
    if (comet && takes(p.cargo, p.worth, hold, comet.grade)) {
      const far = reach * CYCLER.comet.reach;
      for (let j = 0; j < CYCLER.comet.motes; j++) {
        if (st.comet.n === comet.n && !(st.comet.ore[j] > 0)) continue;
        cometAt(comet, now * dt - j * CYCLER.comet.lag, at);
        const d = Math.hypot(bx - at.x, by - at.y);
        if (d < far) thread(g, x, y, v.sx(at.x), v.sy(at.y), j % 2 ? Glow.Violet : Glow.White, Math.min(1, 0.4 + 1.3 * (1 - d / far)) * lit, j * 2.3, time, 1.3);
      }
    }
  }
  // Handing over: a thicker gold thread, running the other way.
  if (p.cargo > 0) {
    trackAt(s.world.body(TIDE)!.rail!, now, dt, at);
    let near = Math.hypot(bx - at.x, by - at.y) < auraOf(st) && (now - p.born) * dt > CYCLER.launchGrace;
    for (let k = 0; !near && k < st.stations.length; k++) {
      if (st.stations[k].kind !== 'relay') continue;
      orbitAt(st.stations[k].orbit, now, dt, at);
      near = Math.hypot(bx - at.x, by - at.y) < c.relayRadius;
    }
    if (near) thread(g, v.sx(at.x), v.sy(at.y), x, y, Glow.Gold, lit, p.id, time, 1.8);
  }
}

/** A bowed thread from (x1, y1) to (x0, y0) with a bead of light running along it toward (x0, y0). */
function thread(g: G, x0: number, y0: number, x1: number, y1: number, hue: Glow, a: number, phase: number, time: number, weight: number) {
  const dx = x1 - x0, dy = y1 - y0, bow = 0.24 * Math.sin(time * 2.6 + phase), cx = (x0 + x1) / 2 - dy * bow, cy = (y0 + y1) / 2 + dx * bow;
  g.strokeStyle = css(hue);
  g.beginPath(); g.moveTo(x0, y0); g.quadraticCurveTo(cx, cy, x1, y1);
  g.globalAlpha = 0.17 * a; g.lineWidth = 5 * weight; g.stroke();
  g.globalAlpha = 0.9 * a; g.lineWidth = 1.1 * weight; g.stroke();
  for (let n = 0; n < 2; n++) {
    const t = (time * 1.9 + phase * 0.37 + n * 0.5) % 1, u = 1 - t;
    stamp(g, n ? hue : Glow.White, t * t * x0 + 2 * u * t * cx + u * u * x1, t * t * y0 + 2 * u * t * cy + u * u * y1, 4.2 * weight, a);
  }
  stamp(g, hue, x1, y1, 7 * weight, 0.7 * a);
}

/** Rocks: faceted crystals turning slowly, and over each a glint as bright as the ore it has left. */
function drawRocks(g: G, f: CyclerFrame) {
  const { s, now, time } = f, v = f.shell.view, st = s.state, dt = s.world.config.dt;
  g.globalCompositeOperation = 'source-over';
  g.globalAlpha = 1;
  const size = (r: number) => Math.max(2.1, r * v.scale * 1.15);
  // Three stones, each all at once; then every lit facet at once, and every dark one.
  for (const [lo, hi, fill] of [[0, 3, '#85746f'], [3, 5, '#5f8894'], [5, 99, '#8672ad']] as const) {
    g.fillStyle = fill;
    g.beginPath();
    for (let k = 0; k < st.rocks.length; k++) {
      const r = st.rocks[k];
      if (r.grade < lo || r.grade >= hi) continue;
      trackAt(r, now, dt, at);
      const x = v.sx(at.x), y = v.sy(at.y), q = size(r.radius), sh = shapeOf(k), spin = time * (0.12 + 0.05 * (k % 5)) * (k % 2 ? 1 : -1) + k;
      if (x < -20 || y < -20 || x > v.W + 20 || y > v.H + 20) continue;
      for (let i = 0; i < sh.length; i++) { const a = spin + (i * TAU) / sh.length, px = x + q * sh[i] * Math.cos(a), py = y + q * sh[i] * Math.sin(a); if (i) g.lineTo(px, py); else g.moveTo(px, py); }
      g.closePath();
    }
    g.fill();
  }
  for (const [first, fill] of [[0, 'rgba(255,255,255,0.34)'], [2, 'rgba(4,6,20,0.38)']] as const) {
    g.fillStyle = fill;
    g.beginPath();
    for (let k = 0; k < st.rocks.length; k++) {
      const r = st.rocks[k], q = size(r.radius);
      if (q < 2.6) continue;
      trackAt(r, now, dt, at);
      const x = v.sx(at.x), y = v.sy(at.y), sh = shapeOf(k), spin = time * (0.12 + 0.05 * (k % 5)) * (k % 2 ? 1 : -1) + k;
      if (x < -20 || y < -20 || x > v.W + 20 || y > v.H + 20) continue;
      g.moveTo(x, y);
      for (let i = first; i < first + 2; i++) { const a = spin + (i * TAU) / sh.length; g.lineTo(x + q * sh[i] * Math.cos(a), y + q * sh[i] * Math.sin(a)); }
      g.closePath();
    }
    g.fill();
  }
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
    // Now and then a facet catches the star.
    const flash = Math.sin(time * (0.5 + (k % 5) * 0.13) + k * 4.1);
    if (flash > 0.9) glint(g, x, y, (7 + 2.5 * r.radius) * px, (flash - 0.9) * 9 * full);
  }
  g.globalCompositeOperation = 'source-over';
  g.globalAlpha = 1;
}

/** Dune's and Atlas's reach: a faint lens that shimmers when a probe whips through. */
function drawLens(g: G, f: CyclerFrame) {
  const { s, now, time } = f, v = f.shell.view, w = s.world, dt = w.config.dt;
  g.globalCompositeOperation = 'lighter';
  for (let k = 0; k < SLINGERS.length; k++) {
    const id = SLINGERS[k], zone = CYCLER.drawn[id] * CYCLER.slingZone;
    trackAt(w.body(id)!.rail!, now, dt, at);
    const px = at.x, py = at.y, x = v.sx(px), y = v.sy(py), R = zone * v.scale, hit = f.fx.lens[k];
    let inside = 0;
    for (const p of s.state.probes) { const b = w.body(p.id); if (b && Math.hypot(b.x - px, b.y - py) < zone) inside = 1; }
    const a = 0.05 + 0.07 * inside + 0.5 * hit;
    stamp(g, Glow.Cyan, x, y, R * 1.15, a * (0.9 + 0.1 * Math.sin(time * 9 + k)));
    g.strokeStyle = css(Glow.Cyan, 0.07 + 0.12 * inside + 0.6 * hit); g.lineWidth = 1 + 1.5 * hit; g.globalAlpha = 1;
    g.beginPath(); g.arc(x, y, R * (1 - 0.12 * hit), 0, TAU); g.stroke();
    if (hit > 0.02) for (let q = 0; q < 3; q++) {
      const a0 = time * (2.2 + q) + q * 2.1;
      g.globalAlpha = hit * 0.8; g.lineWidth = 1.4;
      g.beginPath(); g.arc(x, y, R * (0.45 + 0.2 * q), a0, a0 + 1.1); g.stroke();
    }
  }
  g.globalAlpha = 1;
  g.globalCompositeOperation = 'source-over';
}

/** Adds a diamond to the path: four corners `r` from (x, y), the first at `ang`. */
function diamond(g: G, x: number, y: number, r: number, ang: number) {
  for (let i = 0; i < 4; i++) { const a = ang + (i * TAU) / 4, px = x + r * Math.cos(a), py = y + r * Math.sin(a); if (i) g.lineTo(px, py); else g.moveTo(px, py); }
  g.closePath();
}

/** Strokes a whole orbit: an ellipse with the star at one focus. */
function strokeOrbit(g: G, v: View, o: Orbit) {
  const c = -o.a * o.e;
  g.beginPath();
  g.ellipse(v.sx(c * Math.cos(o.peri)), v.sy(c * Math.sin(o.peri)), o.a * v.scale, o.a * Math.sqrt(1 - o.e * o.e) * v.scale, -o.peri, 0, TAU);
  g.stroke();
}

/**
 * With a seed in hand, or one about to be flung: a soft ring at every L4 and L5 (the one that would take it
 * lit), and otherwise the track it would settle on if unfolded this instant.
 */
function drawBuild(g: G, f: CyclerFrame) {
  const B = f.build;
  if (!B.seed) return;
  const v = f.shell.view, c = f.s.state.cfg, dt = f.s.world.config.dt, hue = B.seed === 'gate' ? Glow.Cyan : Glow.Gold, snap = B.track?.snap ?? 0;
  g.globalCompositeOperation = 'lighter';
  g.lineCap = 'butt';
  for (const l of lagrange()) {
    orbitAt(l.orbit, f.now, dt, at);
    const x = v.sx(at.x), y = v.sy(at.y), R = c.snapRadius * v.scale, on = snap === l.side * l.planet;
    if (x < -R || y < -R || x > v.W + R || y > v.H + R) continue;
    stamp(g, hue, x, y, R * 1.2, on ? 0.34 + 0.1 * Math.sin(f.time * 6) : 0.07);
    g.globalAlpha = 1; g.strokeStyle = css(hue, on ? 0.95 : 0.3); g.lineWidth = on ? 1.8 : 1;
    g.setLineDash(on ? [] : [3, 7]); g.lineDashOffset = f.time * 6;
    g.beginPath(); g.arc(x, y, R * (on ? 1 - 0.06 * Math.sin(f.time * 6) : 1), 0, TAU); g.stroke();
    g.setLineDash([]);
    g.beginPath(); diamond(g, x, y, on ? 5 : 3, f.time * 0.6); g.stroke();
  }
  if (B.track && !snap) {
    g.strokeStyle = css(hue, 0.6); g.lineWidth = 1.3;
    g.setLineDash([7, 8]); g.lineDashOffset = -f.time * 14;
    strokeOrbit(g, v, B.track.orbit);
    g.setLineDash([]);
  }
  g.globalAlpha = 1;
  g.globalCompositeOperation = 'source-over';
}

/**
 * What has been unfolded. A relay: a gold beacon with its reach, that throws what it is given to Tide. A gate:
 * an electric ring across its axis, with chevrons marching the way it pushes. Each with a faint line of the
 * track it keeps to.
 */
function drawStations(g: G, f: CyclerFrame) {
  const { s, now, time } = f, v = f.shell.view, st = s.state, c = st.cfg, dt = s.world.config.dt;
  for (const y0 of st.stations) {
    const k = y0.id - FIRST_STATION, born = f.fx.born[k], open = 1 - born * born, picked = f.picked.id === y0.id || f.aim?.from === y0.id;
    const gate = y0.kind === 'gate', hue = gate ? Glow.Cyan : Glow.Gold;
    orbitAt(y0.orbit, now, dt, at);
    const wx = at.x, wy = at.y, x = v.sx(wx), y = v.sy(wy);
    g.globalCompositeOperation = 'lighter';
    // Its track (an L-point's is the planet's own, drawn already).
    if (!y0.snap || picked) { g.globalAlpha = 1; g.strokeStyle = css(hue, picked ? 0.4 : 0.1); g.lineWidth = 1; strokeOrbit(g, v, y0.orbit); }
    if (gate) {
      const R = c.gateRadius * v.scale * open, fire = f.fx.gate[k], aim = f.aim?.from === y0.id && f.aim.turn !== null ? f.aim.turn : y0.turn;
      const a = -(headingOf(y0.orbit, now, dt) + aim), ux = Math.cos(a), uy = Math.sin(a);
      stamp(g, Glow.Cyan, x, y, R * 1.5, 0.16 + 0.05 * Math.sin(time * 2.1 + k) + 0.7 * fire);
      // The ring, seen a little from the side: brightest across the axis.
      g.strokeStyle = css(Glow.Cyan, 0.3 + 0.6 * fire); g.lineWidth = 1 + 1.5 * fire; g.globalAlpha = 1;
      g.beginPath(); g.arc(x, y, R, 0, TAU); g.stroke();
      g.strokeStyle = '#bff8ff'; g.lineWidth = 2.4 + 2 * fire; g.lineCap = 'round';
      for (const side of [1, -1]) { g.beginPath(); g.arc(x, y, R, a + (side * Math.PI) / 2 - 0.62, a + (side * Math.PI) / 2 + 0.62); g.stroke(); }
      // Chevrons marching through it, the way it pushes.
      g.lineJoin = 'round'; g.lineWidth = 1.8;
      for (let q = 0; q < 3; q++) {
        const t = (time * 0.9 + q / 3) % 1, d = (t - 0.5) * 2 * R * 0.9, h = Math.max(3.2, R * 0.3), px = x + ux * d, py = y + uy * d;
        g.globalAlpha = Math.sin(Math.PI * t) * (0.75 + 0.25 * fire);
        g.beginPath(); g.moveTo(px - ux * h - uy * h, py - uy * h + ux * h); g.lineTo(px, py); g.lineTo(px - ux * h + uy * h, py - uy * h - ux * h); g.stroke();
      }
      g.globalAlpha = 1;
      if (fire > 0.02) { stamp(g, Glow.White, x, y, R * (2.2 - fire), fire); glint(g, x, y, R * 2.2, fire); }
    } else {
      const R = c.relayRadius * v.scale * open, beam = f.fx.beam[k], spin = time * 0.7, d = 6.5;
      stamp(g, Glow.Gold, x, y, R * 1.25, 0.2 + 0.05 * Math.sin(time * 1.3 + k) + 0.5 * Math.min(1, beam));
      g.globalAlpha = 1; g.strokeStyle = css(Glow.Gold, 0.3 + 0.5 * Math.min(1, beam)); g.lineWidth = 1.2;
      g.beginPath(); g.arc(x, y, R, 0, TAU); g.stroke();
      g.setLineDash([3, 9]); g.lineDashOffset = time * 12; g.strokeStyle = css(Glow.White, 0.25);
      g.beginPath(); g.arc(x, y, R * 0.8, 0, TAU); g.stroke(); g.setLineDash([]);
      if (beam > 0.01) {
        // The long throw home: an arc bowed away from the star, with light running down it.
        const B = Math.min(1, beam);
        trackAt(s.world.body(TIDE)!.rail!, now, dt, at);
        const tx = v.sx(at.x), ty = v.sy(at.y), mx = (wx + at.x) / 2, my = (wy + at.y) / 2, far = Math.hypot(mx, my) || 1, bow = 0.3 * Math.hypot(at.x - wx, at.y - wy);
        const cx = v.sx(mx + (mx / far) * bow), cy = v.sy(my + (my / far) * bow);
        g.strokeStyle = 'rgb(255,214,130)'; g.lineCap = 'round';
        g.beginPath(); g.moveTo(x, y); g.quadraticCurveTo(cx, cy, tx, ty);
        g.globalAlpha = 0.14 * B; g.lineWidth = 9; g.stroke();
        g.globalAlpha = 0.9 * B; g.lineWidth = 1.6; g.stroke();
        for (let n = 0; n < 4; n++) {
          const t = (time * 0.9 + n / 4) % 1, u = 1 - t, qx = u * u * x + 2 * u * t * cx + t * t * tx, qy = u * u * y + 2 * u * t * cy + t * t * ty;
          stamp(g, Glow.Gold, qx, qy, 11, B); stamp(g, Glow.White, qx, qy, 5, B);
        }
      }
      stamp(g, Glow.White, x, y, 9, 0.8);
      // The buoy: two squares turning through each other.
      g.globalCompositeOperation = 'source-over';
      g.globalAlpha = 1; g.strokeStyle = '#fff3d0'; g.lineWidth = 1.5;
      g.beginPath(); diamond(g, x, y, d, spin); diamond(g, x, y, d, -spin + Math.PI / 4); g.stroke();
    }
    g.globalCompositeOperation = 'source-over';
    // In hand: the same turning reticle a probe gets.
    if (picked) {
      const fade = f.aim ? 1 : Math.max(0, Math.min(1, (f.picked.until - time) / 1.2)), since = time - f.picked.at, R = 24, spin = time * 0.55;
      g.lineCap = 'round';
      if (f.picked.id === y0.id && since < 0.4) { g.strokeStyle = css(hue, 0.95 * (1 - since / 0.4)); g.lineWidth = 2.5; g.beginPath(); g.arc(x, y, 66 - (66 - R) * (1 - (1 - since / 0.4) ** 3), 0, TAU); g.stroke(); }
      g.globalAlpha = fade; g.strokeStyle = css(hue, 0.95); g.lineWidth = 2;
      for (let q = 0; q < 4; q++) { g.beginPath(); g.arc(x, y, R, spin + (q * TAU) / 4, spin + (q * TAU) / 4 + 0.92); g.stroke(); }
    }
    g.globalAlpha = 1;
  }
}

function drawTide(g: G, f: CyclerFrame) {
  const { s, shell, now, time } = f, v = shell.view, st = s.state, p = CYCLER.planets[0];
  trackAt(s.world.body(TIDE)!.rail!, now, s.world.config.dt, at);
  const x = v.sx(at.x), y = v.sy(at.y), R = auraOf(st) * v.scale, r = Math.max(7, CYCLER.drawn[TIDE] * v.scale), up = st.stage >= 1 ? 1 : 0;
  g.globalCompositeOperation = 'lighter';
  stamp(g, Glow.Blue, x, y, R * 1.25, 0.34 + 0.1 * up + 0.05 * Math.sin(time * 1.3));
  stamp(g, Glow.Gold, x, y, R * 1.3, 0.6 * f.fx.home + 0.6 * f.fx.slot);
  stamp(g, Glow.White, x, y, R * 1.9, 0.5 * f.fx.stage);
  g.strokeStyle = `rgba(120,200,255,${0.2 + 0.4 * f.fx.home})`; g.lineWidth = 1.2; g.globalAlpha = 1;
  g.beginPath(); g.arc(x, y, R, 0, TAU); g.stroke();
  // What Tide is taking in a minute, as light (never as a number here): quiet blue, then a warm gold rim, then a
  // second ring turning outside it, then glints running round both. It swells as the loops are tuned and
  // settles when they drift.
  const tier = (lo: number, hi: number) => { const k = Math.max(0, Math.min(1, (f.flow / CYCLER.flowFull - lo) / (hi - lo))); return k * k * (3 - 2 * k); };
  const warm = tier(0.1, 0.24), aurora = tier(0.24, 0.55), shine = tier(0.55, 1);
  if (warm > 0.01) {
    stamp(g, Glow.Gold, x, y, R * 1.35, 0.3 * warm + 0.2 * aurora);
    g.strokeStyle = `rgba(255,208,120,${0.85 * warm})`; g.lineWidth = 1.4 + 1.4 * warm;
    g.beginPath(); g.arc(x, y, R * 1.04, 0, TAU); g.stroke();
    stamp(g, Glow.White, x, y, r * (2.2 + 1.8 * warm + 1.5 * shine), 0.3 * warm + 0.3 * shine);
  }
  if (aurora > 0.01) {
    g.strokeStyle = `rgba(255,226,170,${0.8 * aurora})`; g.lineWidth = 1.8;
    g.setLineDash([14, 10, 3, 10]); g.lineDashOffset = -time * 16;
    g.beginPath(); g.arc(x, y, R * 1.17, 0, TAU); g.stroke();
    g.setLineDash([]);
    stamp(g, Glow.Gold, x, y, R * 2, (0.26 * aurora + 0.2 * shine) * (0.85 + 0.15 * Math.sin(time * 1.7)));
  }
  if (shine > 0.01) for (let q = 0; q < 7; q++) {
    const a = time * (q % 2 ? 0.5 : -0.36) + (q * TAU) / 7, d = R * (q % 2 ? 1.17 : 1.04), tw = 0.55 + 0.45 * Math.sin(time * 3.1 + q * 1.9);
    glint(g, x + d * Math.cos(a), y + d * Math.sin(a), 10 + 7 * shine, shine * tw);
  }
  // The collector, once it has grown: a second ring of dashes turning inside the aura.
  if (up) {
    g.strokeStyle = 'rgba(150,220,255,0.4)'; g.lineWidth = 1.6;
    g.setLineDash([9, 13]); g.lineDashOffset = time * 9;
    g.beginPath(); g.arc(x, y, R * 0.9, 0, TAU); g.stroke();
    g.setLineDash([]);
  }
  // How near the next stage is: the aura's rim brightens round from the top.
  const stages = CYCLER.stages, sc = st.cfg.stageScale;
  if (sc > 0 && st.stage < stages.length) {
    // (by what is banked, or by its best minute where the stage can come that way: whichever is further on)
    const lo = st.stage ? stages[st.stage - 1].total * sc : 0, by = stages[st.stage].flow;
    const k = Math.max(0, Math.min(1, Math.max((st.total - lo) / (stages[st.stage].total * sc - lo), by ? st.flow.peak / (by * sc) : 0)));
    if (k > 0.004) { g.strokeStyle = 'rgba(214,240,255,0.5)'; g.lineWidth = 1.6; g.lineCap = 'round'; g.beginPath(); g.arc(x, y, R, -Math.PI / 2, -Math.PI / 2 + TAU * k); g.stroke(); }
  }
  g.globalCompositeOperation = 'source-over';
  drawPlanet(g, v, at.x, at.y, r / v.scale, p.color, false);

  // Picked: the next pull anywhere launches from here.
  if (f.picked.id === TIDE || f.aim?.from === TIDE) {
    const fade = f.aim ? 1 : Math.min(1, (f.picked.until - time) / 1.2), spin = time * 0.7;
    g.strokeStyle = `rgba(216,251,255,${0.9 * fade})`; g.lineWidth = 2; g.lineCap = 'round';
    for (let q = 0; q < 4; q++) { g.beginPath(); g.arc(x, y, r + 24, spin + (q * TAU) / 4, spin + (q * TAU) / 4 + 0.95); g.stroke(); }
  }

  // How near the next slot is, as a gold halo.
  const h = r + 6, k = Math.min(1, st.banked / st.goal);
  g.lineWidth = 2.5; g.lineCap = 'round';
  g.strokeStyle = 'rgba(255,200,96,0.14)';
  g.beginPath(); g.arc(x, y, h, 0, TAU); g.stroke();
  if (k > 0.005) { g.strokeStyle = '#ffd27a'; g.beginPath(); g.arc(x, y, h, -Math.PI / 2, -Math.PI / 2 + TAU * k); g.stroke(); }

  // One pip a slot: bright when a probe is ready, dim while it is out. The next to fly is first; a heavy one is big and gold.
  const ready = slotsReady(st), n = st.slots, d = h + 8, spin = time * 0.25, shake = f.fx.empty * 3 * Math.sin(time * 60), heavy = f.load === 'heavy';
  g.globalCompositeOperation = 'lighter';
  for (let i = 0; i < n; i++) {
    const a = spin + (i * TAU) / n, qx = x + shake + d * Math.cos(a), qy = y + d * Math.sin(a);
    if (i < ready) {
      if (!i && heavy) { stamp(g, Glow.Gold, qx, qy, 14 + 2 * Math.sin(time * 3), 1); stamp(g, Glow.White, qx, qy, 6.5, 1); }
      else { stamp(g, Glow.Cyan, qx, qy, 9 + 1.5 * Math.sin(time * 3 + i), 0.95); stamp(g, Glow.White, qx, qy, 4.5, 1); }
    } else stamp(g, f.fx.empty > 0 ? Glow.Crimson : Glow.Blue, qx, qy, 5.5, 0.4 + 0.5 * f.fx.empty);
  }
  // Seeds, on a ring of their own turning the other way: a gold diamond for a relay, a cyan ring for a gate.
  // Bright at home, a faint outline while away. The one that will be flung next is bigger, with a ring round it.
  const owned = seedsOwned(st, 'relay') + seedsOwned(st, 'gate');
  let i = 0;
  for (const kind of ['relay', 'gate'] as const) {
    const have = seedsOwned(st, kind), home = seedsReady(st, kind), hue = kind === 'gate' ? Glow.Cyan : Glow.Gold;
    for (let q = 0; q < have; q++, i++) {
      const a = -time * 0.18 + (i * TAU) / owned + 0.6, qx = x + (d + 14) * Math.cos(a), qy = y + (d + 14) * Math.sin(a), here = q < home, next = here && !q && f.load === kind;
      const size = next ? 6.5 + 0.8 * Math.sin(time * 4) : 4.5;
      if (here) { stamp(g, hue, qx, qy, next ? 17 : 11, 0.95); stamp(g, Glow.White, qx, qy, next ? 6 : 4, here ? 1 : 0); }
      g.globalAlpha = here ? 1 : 0.35; g.strokeStyle = css(hue); g.lineWidth = here ? 1.6 : 1;
      g.beginPath();
      if (kind === 'gate') g.arc(qx, qy, size * 0.85, 0, TAU); else diamond(g, qx, qy, size, time * 0.5);
      g.stroke();
      if (next) { g.globalAlpha = 0.8; g.lineWidth = 1.2; g.beginPath(); g.arc(qx, qy, 12, 0, TAU); g.stroke(); }
    }
  }
  g.globalAlpha = 1;
  g.globalCompositeOperation = 'source-over';
}

/** A comet: a white-violet head, a glittering tail of the dust still on it, and a faint line of where it is going. */
function drawComet(g: G, f: CyclerFrame, shift: Shift) {
  const { s, now, time } = f, v = f.shell.view, st = s.state, dt = s.world.config.dt, t = now * dt;
  const k = cometNow(st.cfg, t);
  if (!k) return;
  const N = CYCLER.comet.motes, lag = CYCLER.comet.lag, mine = st.comet.n === k.n;
  // Fades in and out at the edge of the system.
  const edge = Math.min(1, (k.span - Math.abs(t - k.t0)) / 2.5);
  g.globalCompositeOperation = 'lighter';
  g.lineCap = 'round'; g.lineJoin = 'round';
  // Where it is going: brighter while a hand is on something, which is when it matters.
  const lead = (f.aim || f.picked.id >= 0 ? 0.55 : 0.22) * edge;
  for (let i = 1; i <= 26; i++) {
    const tt = t + i * 0.45;
    if (Math.abs(tt - k.t0) >= k.span) break;
    cometAt(k, tt, at); shift(tt / dt, off);
    stamp(g, Glow.Violet, v.sx(at.x + off.x), v.sy(at.y + off.y), 3.2, lead * (1 - i / 27));
  }
  // The tail: first a long soft plume, then the dust itself.
  cometAt(k, t, at);
  const hx = v.sx(at.x), hy = v.sy(at.y);
  let px = hx, py = hy;
  g.lineCap = 'butt';
  g.strokeStyle = 'rgb(176,160,255)';
  for (let i = 1; i <= 26; i++) {
    cometAt(k, t - i * lag * 0.8, at);
    const x = v.sx(at.x), y = v.sy(at.y), q = 1 - i / 27;
    g.beginPath(); g.moveTo(px, py); g.lineTo(x, y);
    g.globalAlpha = 0.13 * q * edge; g.lineWidth = 4 + 9 * (1 - q); g.stroke();
    g.globalAlpha = 0.7 * q * q * edge; g.lineWidth = 0.8 + 1.6 * q; g.stroke();
    px = x; py = y;
  }
  for (let j = N - 1; j >= 0; j--) {
    const cap = j ? CYCLER.comet.ore : CYCLER.comet.head, left = mine ? st.comet.ore[j] / cap : 1;
    if (left <= 0) continue;
    cometAt(k, t - j * lag, at);
    const x = v.sx(at.x), y = v.sy(at.y), tw = 0.7 + 0.3 * Math.sin(time * 9 + j * 1.9);
    stamp(g, j % 2 ? Glow.Violet : Glow.White, x, y, (j ? 7 : 12) * (0.6 + 0.4 * left), (0.35 + 0.6 * left) * tw * edge);
    if (j) glint(g, x, y, 9, 0.8 * left * tw * edge);
  }
  stamp(g, Glow.Violet, hx, hy, 34, 0.7 * edge);
  stamp(g, Glow.White, hx, hy, 12, edge);
  glint(g, hx, hy, 34 + 5 * Math.sin(time * 5), 0.9 * edge);
  g.globalAlpha = 1;
  g.globalCompositeOperation = 'source-over';
}

/**
 * The road ahead: a ribbon that fades with every lap, with light running down it at the pace the probe will
 * (quick by the star, slow far out); gold where it will skim, violet where that is a comet's dust, cyan round a
 * slingshot, a bead and a ghost of Tide at every pass home, a red burst if it ends in a crash.
 */
function drawPath(g: G, f: CyclerFrame, p: ShownPath, alpha: number, aiming: boolean, shift: Shift) {
  const v = f.shell.view, w = f.s.world, dt = w.config.dt, t = p.pred.tracks.get(p.id)!, steps = p.pred.steps, n = steps.length, { read } = p;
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
  // Light running down the road. Samples are evenly spaced in time, so even steps along them are the probe's own pace.
  const run = (f.time * 80) % span, PULSES = 6;
  for (let q = 0; q < PULSES; q++) {
    const u = from + ((run + (q * span) / PULSES) % span), i = Math.floor(u), k = u - i;
    if (i >= n - 1) continue;
    const x0 = X(i), y0 = Y(i), x1 = X(i + 1), y1 = Y(i + 1), x = x0 + (x1 - x0) * k, y = y0 + (y1 - y0) * k, a = alpha * fade(i);
    stamp(g, Glow.Sky, x, y, 11, 0.55 * a);
    stamp(g, Glow.White, x, y, 4.2, 0.95 * a);
    if (i > from + 2) stamp(g, Glow.Sky, X(i - 2), Y(i - 2), 6, 0.35 * a);
  }
  // Gold swells: how much lights up is how good the throw is.
  for (let i = from; i < n; i += 2) {
    const q = Math.max(read.glow[i], i + 1 < n ? read.glow[i + 1] : 0);
    if (q <= 0) continue;
    const k = Math.min(1, q / 16), rich = read.rich[i] || (i + 1 < n && read.rich[i + 1]);
    stamp(g, rich ? Glow.Violet : Glow.Gold, X(i), Y(i), (5 + 13 * Math.sqrt(k)) * (rich ? 1.3 : 1), alpha * (0.18 + 0.4 * k) * (0.5 + 0.5 * fade(i)) * (rich ? 1.6 : 1));
  }
  // Where it meets the comet: the comet as it will be then.
  if (read.cometAt >= from) {
    const i = read.cometAt, k = cometNow(f.s.state.cfg, steps[i] * dt);
    if (k) {
      cometAt(k, steps[i] * dt, at); shift(steps[i], off);
      const x = v.sx(at.x + off.x), y = v.sy(at.y + off.y), a = alpha * Math.max(0.5, fade(i));
      stamp(g, Glow.Violet, x, y, 22, 0.6 * a); stamp(g, Glow.White, x, y, 8, 0.7 * a); glint(g, x, y, 20, 0.7 * a);
    }
  }
  if (aiming) {
    for (let k = 0; k < read.rockAt.length; k++) {
      const i = read.rockAt[k];
      if (i < from || read.rockOre[k] < 0.4) continue;
      const r = f.s.state.rocks[k];
      trackAt(r, steps[i], dt, at);
      shift(steps[i], off);
      stamp(g, gradeGlow(r.grade), v.sx(at.x + off.x), v.sy(at.y + off.y), 7 + Math.min(9, read.rockOre[k]), 0.7 * alpha * fade(i));
    }
  }
  // Passes home: the more of these, the better the loop closes on itself. Behind each, where Tide (or the relay) will be then.
  const pulse = 0.5 + 0.5 * Math.sin(f.time * 5), tide = CYCLER.planets[0];
  let lap = 0;
  for (let m = 0; m < read.returns.length; m++) {
    const i = read.returns[m], where = read.returnAt[m];
    if (i < from) continue;
    const x = X(i), y = Y(i), a = alpha * Math.max(0.55, fade(i)), d = 6 + 1.5 * pulse;
    if (lap < 5) {
      const relay = isStation(where) ? f.s.state.stations.find((q) => q.id === where) : undefined;
      if (where !== TIDE && !relay) continue;
      if (relay) orbitAt(relay.orbit, steps[i], dt, at); else trackAt(w.body(TIDE)!.rail!, steps[i], dt, at);
      shift(steps[i], off);
      const gx = at.x + off.x, gy = at.y + off.y, R = (relay ? f.s.state.cfg.relayRadius : auraOf(f.s.state)) * v.scale;
      g.globalAlpha = 0.34 * a; g.strokeStyle = relay ? 'rgb(255,200,96)' : 'rgb(120,200,255)'; g.lineWidth = 1;
      g.beginPath(); g.arc(v.sx(gx), v.sy(gy), R, 0, TAU); g.stroke();
      if (!relay) { g.globalAlpha = 0.5 * a; drawPlanet(g, v, gx, gy, CYCLER.drawn[TIDE], tide.color, false); }
      else stamp(g, Glow.Gold, v.sx(gx), v.sy(gy), 9, 0.7 * a);
    }
    stamp(g, Glow.Cyan, x, y, 20 + 5 * pulse, 0.8 * a);
    stamp(g, Glow.Gold, x, y, 11, 0.9 * a);
    g.globalAlpha = a; g.strokeStyle = '#d8fbff'; g.lineWidth = 1.8;
    g.beginPath(); g.moveTo(x, y - d); g.lineTo(x + d, y); g.lineTo(x, y + d); g.lineTo(x - d, y); g.closePath(); g.stroke();
    // One ring for each pass before it.
    for (let q = 0; q < Math.min(3, lap); q++) { g.globalAlpha = 0.5 * a; g.lineWidth = 1; g.beginPath(); g.arc(x, y, 12 + 4 * q, 0, TAU); g.stroke(); }
    lap++;
  }
  // Gates it threads: the gate as it will be then, and a spark where the road bends.
  for (let m = 0; m < read.gates.length; m++) {
    const i = read.gates[m], y0 = f.s.state.stations.find((q) => q.id === read.gateAt[m]);
    if (i < from || !y0) continue;
    orbitAt(y0.orbit, steps[i], dt, at); shift(steps[i], off);
    const gx = v.sx(at.x + off.x), gy = v.sy(at.y + off.y), a = alpha * Math.max(0.55, fade(i)), R = f.s.state.cfg.gateRadius * v.scale;
    const ang = -gateAxis(y0, steps[i], dt), ux = Math.cos(ang), uy = Math.sin(ang);
    stamp(g, Glow.Cyan, gx, gy, R * 1.4, 0.4 * a);
    g.globalAlpha = 0.8 * a; g.strokeStyle = '#9ff6ff'; g.lineWidth = 1.4; g.lineCap = 'round';
    g.beginPath(); g.arc(gx, gy, R, 0, TAU); g.stroke();
    g.beginPath(); g.moveTo(gx - ux * R * 0.5, gy - uy * R * 0.5); g.lineTo(gx + ux * R * 1.5, gy + uy * R * 1.5); g.stroke();
    stamp(g, Glow.White, X(i), Y(i), 9 + 3 * pulse, 0.9 * a);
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

/**
 * Round the probe in hand, for as long as it is: a slowly turning reticle in its own colour, a tick ahead and a
 * shorter one behind (the two ways a push changes an orbit most), its skim reach, and the nudges it has left.
 */
function drawReticle(g: G, f: CyclerFrame, p: Probe, x: number, y: number, ang: number, fuel: number, reach: number) {
  const time = f.time, hue = accentOf(p), aiming = f.aim?.from === p.id, since = time - f.picked.at;
  const fade = aiming ? 1 : Math.max(0, Math.min(1, (f.picked.until - time) / 1.2)), R = 22, spin = time * 0.55;
  if (fade <= 0) return;
  g.lineCap = 'round';
  // Just picked: a ring from outside the thumb closes onto the reticle.
  if (f.picked.id === p.id && since < 0.4) {
    const k = 1 - (1 - since / 0.4) ** 3;
    g.strokeStyle = css(hue, 0.95 * (1 - since / 0.4)); g.lineWidth = 2.5;
    g.beginPath(); g.arc(x, y, 66 - (66 - R) * k, 0, TAU); g.stroke();
  }
  g.globalAlpha = 0.16 * fade; g.strokeStyle = css(hue); g.lineWidth = 1;
  g.beginPath(); g.arc(x, y, Math.max(R + 6, reach), 0, TAU); g.stroke();
  g.globalAlpha = fade; g.strokeStyle = css(hue, 0.95); g.lineWidth = 2;
  for (let q = 0; q < 4; q++) { g.beginPath(); g.arc(x, y, R, spin + (q * TAU) / 4, spin + (q * TAU) / 4 + 0.92); g.stroke(); }
  // Ahead and behind.
  const c = Math.cos(ang), s = Math.sin(ang);
  g.strokeStyle = '#ffffff'; g.lineWidth = 2.2;
  g.beginPath(); g.moveTo(x + c * (R + 3), y + s * (R + 3)); g.lineTo(x + c * (R + 10), y + s * (R + 10)); g.stroke();
  g.strokeStyle = css(hue, 0.7); g.lineWidth = 1.6;
  g.beginPath(); g.moveTo(x - c * (R + 3), y - s * (R + 3)); g.lineTo(x - c * (R + 7), y - s * (R + 7)); g.stroke();
  // Nudges left.
  g.strokeStyle = 'rgba(255,255,255,0.14)'; g.lineWidth = 2.4;
  g.beginPath(); g.arc(x, y, 15, 0, TAU); g.stroke();
  g.strokeStyle = fuel < 0.2 ? '#ff9a6a' : '#eafcff';
  if (fuel > 0.004) { g.beginPath(); g.arc(x, y, 15, -Math.PI / 2, -Math.PI / 2 + TAU * Math.min(1, fuel)); g.stroke(); }
  g.globalAlpha = 1;
}

/** The pull: a band from where the finger began to where it is, and at the body an arrow the way it will be pushed. */
function drawAim(g: G, f: CyclerFrame, a: AimView) {
  const v = f.shell.view, w = f.s.world;
  let x: number, y: number, want = a.want;
  const i = w.index(a.from), b = w.bodies[i], gate = isStation(a.from) ? f.s.state.stations.find((q) => q.id === a.from) : undefined;
  if (gate) {
    // Turning a gate: the arrow is the way it will push.
    orbitAt(gate.orbit, f.now, w.config.dt, at); x = v.sx(at.x); y = v.sy(at.y);
    if (a.turn !== null) { const ang = headingOf(gate.orbit, f.now, w.config.dt) + a.turn; want = { dx: Math.cos(ang), dy: Math.sin(ang), dv: 0 }; }
  } else if (!b) return;
  else if (b.rail) { trackAt(b.rail, f.now, w.config.dt, at); x = v.sx(at.x); y = v.sy(at.y); }
  else { x = v.sx(w.startX[i] + (b.x - w.startX[i]) * f.part); y = v.sy(w.startY[i] + (b.y - w.startY[i]) * f.part); }
  g.lineCap = 'round'; g.lineJoin = 'round';
  // Steering from somewhere else: the band is under the thumb, where the pull is, with a ring where it began.
  // Cool for a touch, amber for all of it (and never through green).
  const ax = a.on ? x : a.x0, ay = a.on ? y : a.y0, k = gate ? 0 : a.power, rgb = `${Math.round(120 + 135 * k)},${Math.round(236 - 66 * k)},${Math.round(255 - 175 * k)}`;
  if (!a.on) {
    g.strokeStyle = 'rgba(216,251,255,0.55)'; g.lineWidth = 1.5;
    g.beginPath(); g.arc(ax, ay, 11, 0, TAU); g.stroke();
    g.beginPath(); g.arc(ax, ay, 2, 0, TAU); g.stroke();
  }
  if (!(a.power > 0) || !want) return;
  // Light enough to leave an attunement alone: the arrow is gold-white, up to a notch across it.
  const soft = a.gentle > 0 && a.power <= a.gentle;
  const dx = a.x - a.x0, dy = a.y - a.y0, col = a.locked ? '#ffffff' : soft ? '#ffe9b8' : `rgb(${rgb})`;
  g.strokeStyle = `rgba(${rgb},${a.locked ? 0.95 : 0.6})`;
  g.lineWidth = 2 + 2.5 * a.power;
  g.setLineDash([2, 7]);
  g.beginPath(); g.moveTo(ax, ay); g.lineTo(ax + dx, ay + dy); g.stroke();
  g.setLineDash([]);
  // The push itself: longer the harder, white when dead ahead or dead astern.
  const ux = want.dx, uy = -want.dy, s0 = a.from === TIDE ? Math.max(7, CYCLER.drawn[TIDE] * v.scale) + 26 : gate ? f.s.state.cfg.gateRadius * v.scale + 8 : 29, L = gate ? 34 : 16 + 44 * a.power, ex = x + ux * (s0 + L), ey = y + uy * (s0 + L), head = 8 + 3 * a.power;
  g.globalCompositeOperation = 'lighter';
  stamp(g, a.locked ? Glow.White : Glow.Cyan, ex, ey, 14 + 6 * a.power, 0.6);
  g.globalCompositeOperation = 'source-over';
  g.globalAlpha = 1; g.strokeStyle = col; g.fillStyle = col; g.lineWidth = 2.6;
  g.beginPath(); g.moveTo(x + ux * s0, y + uy * s0); g.lineTo(ex - ux * head * 0.6, ey - uy * head * 0.6); g.stroke();
  g.beginPath(); g.moveTo(ex, ey); g.lineTo(ex - ux * head - uy * head * 0.55, ey - uy * head + ux * head * 0.55); g.lineTo(ex - ux * head + uy * head * 0.55, ey - uy * head - ux * head * 0.55); g.closePath(); g.fill();
  if (a.gentle > 0) {
    const d = s0 + 16 + 44 * a.gentle;
    g.strokeStyle = soft ? '#ffe9b8' : 'rgba(255,233,184,0.6)'; g.lineWidth = 2;
    g.beginPath(); g.moveTo(x + ux * d - uy * 6, y + uy * d + ux * 6); g.lineTo(x + ux * d + uy * 6, y + uy * d - ux * 6); g.stroke();
  }
}

/**
 * While something is picked: a pill at the bottom edge in its colour. ✕ lets go. What else is on it depends on
 * whose it is (`pillButtons`); buttons that can't be taken back (retire, unfold, fold up) act only when held, a
 * ring closing round them meanwhile.
 *
 * A probe's: its hold (gold, as full as it is, and brighter the richer the ore), its nudge fuel (in its own
 * colour), one pip for each untouched load home on the way to attuning, all it has ever brought home; retire.
 * A seed's: its fuel; unfold (gold, dim where it can't settle); call home.
 * A station's: what a relay has sent home, or which way a gate pushes; fold up.
 * Tide's: what it is taking in a minute, and a chip for each thing it can fling, the chosen one lit.
 */
function drawPill(g: G, f: CyclerFrame) {
  const v = f.shell.view, k = f.pill.k, st = f.s.state, c = st.cfg, kind = f.pill.kind, time = f.time;
  const p = kind === 'probe' || kind === 'seed' ? st.probes.find((q) => q.id === f.pill.id) : undefined, y0 = kind === 'relay' || kind === 'gate' ? st.stations.find((q) => q.id === f.pill.id) : undefined;
  const hue = p ? accentOf(p) : kind === 'gate' ? Glow.Cyan : kind === 'relay' ? Glow.Gold : Glow.Sky;
  const { x, y: yy } = pillAt(v, f.shell.safeBottom), y = yy + (1 - k) * 26, w = Math.min(PILL.w, v.W - 16), h = PILL.h;
  const shake = f.fx.deny * 4 * Math.sin(time * 55);
  g.globalCompositeOperation = 'source-over';
  g.globalAlpha = k;
  g.fillStyle = 'rgba(10,15,32,0.86)'; g.strokeStyle = css(hue, 0.6); g.lineWidth = 1.2;
  g.beginPath(); g.roundRect(x - w / 2, y - h / 2, w, h, h / 2); g.fill(); g.stroke();
  g.lineCap = 'round'; g.lineJoin = 'round';
  const x0 = x - 62, bw = 74;
  const bar = (bx: number, by: number, wide: number, part: number, fill: string, edge: string) => {
    g.fillStyle = 'rgba(255,255,255,0.09)'; g.beginPath(); g.roundRect(bx, by - 3.5, wide, 7, 3.5); g.fill();
    if (part > 0.01) { g.fillStyle = fill; g.beginPath(); g.roundRect(bx, by - 3.5, Math.max(7, wide * part), 7, 3.5); g.fill(); }
    if (edge) { g.strokeStyle = edge; g.lineWidth = 1.2; g.beginPath(); g.roundRect(bx - 2, by - 5.5, wide + 4, 11, 5.5); g.stroke(); }
  };
  const number = (n: number, nx: number, ny: number, size = 12) => {
    g.fillStyle = '#ffd27a'; g.font = `600 ${size}px ui-monospace, SFMono-Regular, Menlo, monospace`; g.textAlign = 'left'; g.textBaseline = 'middle';
    g.fillText(String(Math.round(n)), nx, ny);
  };
  if (p && kind === 'probe') {
    const b = f.s.world.body(p.id), hold = holdOf(p, c), load = Math.min(1, p.cargo / hold), grade = p.cargo > 0.01 ? p.worth / p.cargo : 0;
    const fuel = b ? Math.min(1, b.fuel / c.probeTank) : 0, over = p.over > f.now;
    // Whose it is: its dart, in its colour (bigger for a heavy one).
    g.fillStyle = p.heavy ? '#fff1cf' : '#f6fcff'; g.strokeStyle = css(hue); g.lineWidth = 1.4;
    g.beginPath(); dart(g, x0 - 14, y + 1, -Math.PI / 2, p.heavy ? 10 : 8, p.heavy ? 6.5 : 5); g.fill(); g.stroke();
    // Two bars: what it carries, and the nudges it has left. Belt ore is a dull gold, the outer ring's brighter, trojan and comet dust white-hot.
    const rich = Math.max(0, Math.min(1, (grade - 1) / 5));
    bar(x0, y - 8, bw, load, `rgb(255,${Math.round(176 + 70 * rich)},${Math.round(70 + 170 * rich)})`, over ? `rgba(125,243,255,${0.65 + 0.3 * Math.sin(time * 8)})` : '');
    bar(x0, y + 8, bw, fuel, fuel < 0.2 ? '#ff9a6a' : css(hue), '');
    // Loads home in a row with no nudge: lit one by one, and all gold-white once it has attuned.
    const need = Math.max(1, Math.round(c.attuneAfter)), tuned = attuned(p, c), px = x0 + bw + 14;
    for (let i = 0; i < Math.min(need, 5); i++) {
      const qx = px + i * 11, lit = i < p.streak;
      g.beginPath(); diamond(g, qx, y - 8, 4, 0);
      if (lit) { g.fillStyle = tuned ? '#fff3d0' : '#ffd27a'; g.fill(); } else { g.strokeStyle = 'rgba(255,220,150,0.4)'; g.lineWidth = 1; g.stroke(); }
    }
    number(p.brought, px - 4, y + 9);
  } else if (p) {
    // A seed: itself, and the nudges it has left to shape an orbit with.
    const b = f.s.world.body(p.id), fuel = b ? Math.min(1, b.fuel / c.seedTank) : 0;
    g.fillStyle = p.seed === 'gate' ? '#e9fdff' : '#fff1cf'; g.strokeStyle = css(hue); g.lineWidth = 1.4;
    g.beginPath(); diamond(g, x0 - 14, y, 8, time * 0.6); g.fill(); g.stroke();
    bar(x0, y, 58, fuel, fuel < 0.2 ? '#ff9a6a' : css(hue), '');
  } else if (y0 && kind === 'relay') {
    g.strokeStyle = '#fff3d0'; g.lineWidth = 1.5;
    g.beginPath(); diamond(g, x0 - 12, y, 8, time * 0.7); diamond(g, x0 - 12, y, 8, -time * 0.7 + Math.PI / 4); g.stroke();
    // All it has sent home.
    number(y0.relayed, x0 + 8, y + 1, 15);
  } else if (y0) {
    // A gate: which way it pushes, with straight ahead (the way the gate itself goes) up.
    const a = -Math.PI / 2 - y0.turn, cx = x0 + 8, ux = Math.cos(a), uy = Math.sin(a);
    g.strokeStyle = 'rgba(159,246,255,0.35)'; g.lineWidth = 1.2;
    g.beginPath(); g.arc(cx, y, 17, 0, TAU); g.stroke();
    for (let q = 0; q < 4; q++) { const t = (q * TAU) / 4; g.beginPath(); g.moveTo(cx + 17 * Math.cos(t), y + 17 * Math.sin(t)); g.lineTo(cx + 21 * Math.cos(t), y + 21 * Math.sin(t)); g.stroke(); }
    g.strokeStyle = '#bff8ff'; g.fillStyle = '#bff8ff'; g.lineWidth = 2.2;
    g.beginPath(); g.moveTo(cx - ux * 9, y - uy * 9); g.lineTo(cx + ux * 7, y + uy * 7); g.stroke();
    g.beginPath(); g.moveTo(cx + ux * 13, y + uy * 13); g.lineTo(cx + ux * 5 - uy * 5, y + uy * 5 + ux * 5); g.lineTo(cx + ux * 5 + uy * 5, y + uy * 5 - ux * 5); g.closePath(); g.fill();
    // (a pull anywhere turns it: three small chevrons say so)
    g.strokeStyle = 'rgba(191,248,255,0.5)'; g.lineWidth = 1.5;
    for (let q = 0; q < 3; q++) { const qx = cx + 36 + q * 9 + 2 * Math.sin(time * 3 - q); g.beginPath(); g.moveTo(qx - 3, y - 5); g.lineTo(qx + 2, y); g.lineTo(qx - 3, y + 5); g.stroke(); }
  } else if (kind === 'tide') {
    // What Tide is taking in a minute: the only place it is a number. Under it, how near that is to all its light.
    const lo = x - w / 2 + 50;
    number(f.flow, lo, y - 7, 15);
    bar(lo, y + 11, 44, Math.min(1, f.flow / CYCLER.flowFull), '#ffd27a', '');
  }
  for (const b of pillButtons(v, f.pill.buttons)) {
    const bx = x + b.dx + (b.which === f.pill.down || f.pill.down === '' ? shake : 0), on = f.pill.down === b.which, hold = on ? f.pill.hold : 0;
    g.globalAlpha = k;
    if (b.which === 'x') {
      const d = 6.5;
      g.fillStyle = `rgba(216,251,255,${on ? 0.22 : 0.07})`;
      g.beginPath(); g.arc(bx, y, 20, 0, TAU); g.fill();
      g.strokeStyle = '#e6f6ff'; g.lineWidth = 2.2;
      g.beginPath(); g.moveTo(bx - d, y - d); g.lineTo(bx + d, y + d); g.moveTo(bx + d, y - d); g.lineTo(bx - d, y + d); g.stroke();
    } else if (b.which === 'retire') {
      // Retire: a dart coming apart (a seed: called home). Held, a red ring closes round it.
      g.fillStyle = `rgba(255,96,80,${0.1 + 0.25 * hold})`;
      g.beginPath(); g.arc(bx, y, 20, 0, TAU); g.fill();
      g.fillStyle = '#ff8a78';
      g.beginPath(); dart(g, bx + 3, y - 3, -Math.PI / 4, 6.5, 4); g.fill();
      for (let i = 0; i < 3; i++) { g.globalAlpha = k * (0.85 - 0.25 * i); g.beginPath(); g.arc(bx - 3.5 - 3.6 * i, y + 3.5 + 3.6 * i, 1.7 - 0.3 * i, 0, TAU); g.fill(); }
      g.globalAlpha = k;
      g.strokeStyle = 'rgba(255,106,88,0.3)'; g.lineWidth = 2.4;
      g.beginPath(); g.arc(bx, y, 20, 0, TAU); g.stroke();
      if (hold > 0) { g.strokeStyle = '#ff6a58'; g.lineWidth = 3; g.beginPath(); g.arc(bx, y, 20, -Math.PI / 2, -Math.PI / 2 + TAU * hold); g.stroke(); }
    } else if (b.which === 'deploy') {
      // Unfold: the biggest thing on the pill. A diamond opening into a ring; dim where the seed can't settle.
      const can = !!f.build.track, gate = p?.seed === 'gate', rgb = gate ? '125,243,255' : '255,208,120', breathe = can ? 0.5 + 0.5 * Math.sin(time * 3.4) : 0;
      g.globalAlpha = k * (can ? 1 : 0.4);
      g.fillStyle = `rgba(${rgb},${0.14 + 0.1 * breathe + 0.3 * hold})`;
      g.beginPath(); g.arc(bx, y, 24, 0, TAU); g.fill();
      g.strokeStyle = `rgba(${rgb},${0.45 + 0.3 * breathe})`; g.lineWidth = 2;
      g.beginPath(); g.arc(bx, y, 24, 0, TAU); g.stroke();
      g.strokeStyle = gate ? '#e9fdff' : '#fff1cf'; g.lineWidth = 2;
      g.beginPath(); diamond(g, bx, y, 6.5 + 5 * hold, Math.PI / 2 * hold); g.stroke();
      g.lineWidth = 1.4;
      for (let q = 0; q < 4; q++) { const a = (q * TAU) / 4 + TAU / 8, r0 = 11 + 4 * hold, r1 = 15 + 5 * hold + 1.5 * breathe; g.beginPath(); g.moveTo(bx + r0 * Math.cos(a), y + r0 * Math.sin(a)); g.lineTo(bx + r1 * Math.cos(a), y + r1 * Math.sin(a)); g.stroke(); }
      if (hold > 0) { g.strokeStyle = gate ? '#7df3ff' : '#ffd27a'; g.lineWidth = 3.4; g.beginPath(); g.arc(bx, y, 24, -Math.PI / 2, -Math.PI / 2 + TAU * hold); g.stroke(); }
    } else if (b.which === 'reclaim') {
      // Fold up: the station drawn back into a seed, an arrow curling home. Amber: it comes back, nothing is lost.
      g.fillStyle = `rgba(255,170,90,${0.1 + 0.25 * hold})`;
      g.beginPath(); g.arc(bx, y, 20, 0, TAU); g.fill();
      g.strokeStyle = '#ffbe7a'; g.lineWidth = 1.8;
      g.beginPath(); diamond(g, bx, y, 5 - 1.5 * hold, 0); g.stroke();
      g.beginPath(); g.arc(bx, y, 11, -2.4, 1.3); g.stroke();
      const ax = bx + 11 * Math.cos(-2.4), ay = y + 11 * Math.sin(-2.4);
      g.beginPath(); g.moveTo(ax + 5, ay + 1.5); g.lineTo(ax, ay); g.lineTo(ax + 1, ay + 5.5); g.stroke();
      g.strokeStyle = 'rgba(255,170,90,0.3)'; g.lineWidth = 2.4;
      g.beginPath(); g.arc(bx, y, 20, 0, TAU); g.stroke();
      if (hold > 0) { g.strokeStyle = '#ffaa5a'; g.lineWidth = 3; g.beginPath(); g.arc(bx, y, 20, -Math.PI / 2, -Math.PI / 2 + TAU * hold); g.stroke(); }
    } else {
      // Tide's chips: what it can fling. The chosen one is lit; one with nothing at home is dim; a new one pulses.
      const seed: '' | SeedKind = b.which === 'relaySeed' ? 'relay' : b.which === 'gateSeed' ? 'gate' : '';
      const chosen = seed ? f.load === seed : f.load === 'light' || f.load === 'heavy', have = seed ? seedsReady(st, seed) > 0 : slotsReady(st) > 0;
      const rgb = seed === 'gate' ? '125,243,255' : seed ? '255,208,120' : f.load === 'heavy' ? '255,208,120' : '190,236,255';
      const fresh = f.fx.chip > 0 && (st.stage === 3 ? !seed : st.stage === 4 ? seed === 'gate' : seed === 'relay') ? 0.5 + 0.5 * Math.sin(time * 7) : 0;
      g.globalAlpha = k * (have || chosen ? 1 : 0.4);
      g.fillStyle = `rgba(${rgb},${chosen ? 0.26 : on ? 0.18 : 0.06 + 0.12 * fresh})`;
      g.beginPath(); g.arc(bx, y, 20, 0, TAU); g.fill();
      g.strokeStyle = `rgba(${rgb},${chosen ? 0.95 : 0.3 + 0.6 * fresh})`; g.lineWidth = chosen ? 2.2 : 1.2;
      g.beginPath(); g.arc(bx, y, 20 + 3 * fresh, 0, TAU); g.stroke();
      g.strokeStyle = `rgb(${rgb})`; g.fillStyle = seed === 'gate' ? '#e9fdff' : seed ? '#fff1cf' : f.load === 'heavy' ? '#fff1cf' : '#f6fcff'; g.lineWidth = 1.5;
      g.beginPath();
      if (seed === 'gate') { g.arc(bx, y, 8, 0, TAU); g.stroke(); g.beginPath(); g.moveTo(bx - 3.5, y - 4); g.lineTo(bx + 1.5, y); g.lineTo(bx - 3.5, y + 4); g.stroke(); }
      else if (seed) { diamond(g, bx, y, 8.5, 0); g.fill(); g.stroke(); }
      else { const heavy = f.load === 'heavy'; dart(g, bx, y + 1, -Math.PI / 2, heavy ? 10.5 : 8, heavy ? 6.8 : 5); g.fill(); g.stroke(); }
    }
  }
  g.globalAlpha = 1;
}

/** Where a pill's two outer buttons are: how far either side of its middle, on a screen this wide. */
export const pillDx = (v: View) => PILL.dx - (PILL.w - Math.min(PILL.w, v.W - 16)) / 2;

/**
 * Where each of a pill's buttons is, as an offset from its middle. ✕ is at the left end; the rest are packed
 * from the right end, far enough apart for a thumb (unfold is bigger, so it gets more room).
 */
export function pillButtons(v: View, buttons: PillButton[]): { which: PillButton; dx: number }[] {
  const D = pillDx(v), rest = buttons.filter((b) => b !== 'x'), gap = rest.includes('deploy') ? 72 : 48;
  return buttons.map((which) => ({ which, dx: which === 'x' ? -D : D - (rest.length - 1 - rest.indexOf(which)) * gap }));
}
