// The shift view (docs/core-loop.md, Part 1.5): while aiming, time is colour.
// One ramp maps "seconds from now" to a colour (the near future blue-white,
// the far future a deep dim red) and everything the view draws takes its
// colour from it: every rail body's future path (its streak), the robot's
// ribbon, the dots along its path and the ghosts in the ribbon. Where the
// ribbon crosses a streak in the same colour, robot and body are there at the
// same moment.
//
// Pure: no canvas, no DOM. Streak positions use the engine's own expression
// for a rail (world.ts `Rail`: host + r·(cos θ, sin θ), θ = phase + w·(step·dt)),
// so a streak is exactly where the body will be. Tests call these directly.

import type { Prediction } from '../sim/predict';
import type { World } from '../sim/world';
import type { RGB } from './arcadelook';
import { findTethers } from './tether';

/** A ramp stop: position 0..1 along the ramp, and its colour. */
export type RampStop = [number, RGB];

/** When the path-end verdicts (catch brackets, too-fast diamond, dud ring, crash X) show. */
export type VerdictMode = 'always' | 'late' | 'never';

const STEPS_PER_SEC = 120;

/**
 * Seconds from now → time band, 0..bands-1. Bands are spaced by the square of their index
 * (band i starts at maxSec·(i/bands)²): narrow in the near future, where the eye compares
 * colours most, wide far out. Past maxSec: the last band.
 */
export function shiftBand(sec: number, bands: number, maxSec: number): number {
  const n = Math.max(1, Math.round(bands));
  if (!(sec > 0) || !(maxSec > 0)) return 0;
  return Math.min(n - 1, Math.floor(Math.sqrt(sec / maxSec) * n));
}

/** The first second of band `i` (bands as `shiftBand`). */
export function bandStartSec(i: number, bands: number, maxSec: number): number {
  const n = Math.max(1, Math.round(bands));
  const u = Math.max(0, Math.min(1, i / n));
  return maxSec * u * u;
}

/** The ramp at u (0..1): linear between stops, clamped at the ends. Writes `out`. */
export function rampColor(u: number, stops: readonly RampStop[], out: RGB = [0, 0, 0]): RGB {
  const x = Math.max(0, Math.min(1, u));
  let i = 0;
  while (i < stops.length - 2 && x > stops[i + 1][0]) i++;
  const [u0, c0] = stops[i], [u1, c1] = stops[Math.min(i + 1, stops.length - 1)];
  const t = u1 > u0 ? Math.max(0, Math.min(1, (x - u0) / (u1 - u0))) : 0;
  out[0] = c0[0] + (c1[0] - c0[0]) * t;
  out[1] = c0[1] + (c1[1] - c0[1]) * t;
  out[2] = c0[2] + (c1[2] - c0[2]) * t;
  return out;
}

/** Colour of band `i`: the ramp at the band's middle. */
export function bandColor(i: number, bands: number, stops: readonly RampStop[], out: RGB = [0, 0, 0]): RGB {
  const n = Math.max(1, Math.round(bands));
  return rampColor(n > 1 ? i / (n - 1) : 0, stops, out);
}

/** The one time-to-colour: seconds from now → the colour of its band. Streaks, ribbon, dots and ghosts all use it. */
export function timeColor(sec: number, bands: number, maxSec: number, stops: readonly RampStop[], out: RGB = [0, 0, 0]): RGB {
  return bandColor(shiftBand(sec, bands, maxSec), bands, stops, out);
}

/**
 * Where rail body `id` is at `step` (may be fractional, for drawing between steps), by the
 * engine's own expression, host first. Null for a body that is neither on a rail nor pinned.
 */
export function railAt(world: World, id: number, step: number): [number, number] | null {
  const b = world.body(id);
  if (!b) return null;
  if (b.pinned) return [b.x, b.y];
  const r = b.rail;
  if (!r) return null;
  let hx = 0, hy = 0;
  if (r.host >= 0) {
    const h = railAt(world, r.host, step);
    if (!h) return null;
    [hx, hy] = h;
  }
  const th = r.phase + r.w * (step * world.config.dt);
  return [hx + r.r * Math.cos(th), hy + r.r * Math.sin(th)];
}

/**
 * A streak is drawn for at most one lap (a little less, so its head and tail don't meet): an inner
 * planet laps several times in a long look ahead, and overlapping laps would mix the colours.
 * Seconds from now that a rail of angular speed `w` (rad/s) takes for it.
 */
export function lapSec(w: number): number {
  return w !== 0 ? (2 * Math.PI * 0.95) / Math.abs(w) : Infinity;
}

/** A streak's kind: planets and the moon read as clear strokes, rocks as a soft band. */
export interface StreakBody {
  id: number;
  rock: boolean;
  /** Around a pinned body (or the origin): its streak is circular arcs about (hx, hy). */
  fixed: boolean;
  hx: number; hy: number;
  r: number; w: number; phase: number;
}

/** The rail bodies that get a streak (every rail body; pinned ones don't move). */
export function streakBodies(world: World, isRock: (id: number) => boolean): StreakBody[] {
  const out: StreakBody[] = [];
  for (const k of world.massive) {
    const b = world.bodies[k];
    const r = b.rail;
    if (b.pinned || !r) continue;
    const h = r.host >= 0 ? world.body(r.host) : null;
    const fixed = r.host < 0 || !!h?.pinned;
    out.push({ id: b.id, rock: isRock(b.id), fixed, hx: fixed && h ? h.x : 0, hy: fixed && h ? h.y : 0, r: r.r, w: r.w, phase: r.phase });
  }
  return out;
}

/** Position on a path at a fractional step, linear between samples; null outside the path. */
export function pathAt(p: Prediction, id: number, step: number): [number, number] | null {
  const tr = p.tracks.get(id);
  const n = p.steps.length;
  if (!tr || n === 0) return null;
  const s0 = p.steps[0];
  if (step < s0 || step > p.steps[n - 1]) return null;
  if (n === 1) return [tr[0], tr[1]];
  const every = p.steps[1] - s0;
  const f = (step - s0) / every;
  const k = Math.min(n - 2, Math.floor(f)), u = f - k;
  return [tr[2 * k] + (tr[2 * k + 2] - tr[2 * k]) * u, tr[2 * k + 1] + (tr[2 * k + 3] - tr[2 * k + 1]) * u];
}

/**
 * The ribbon: the span between the two side paths (the finger moved ribbonPx either way).
 * Sampled on the left path's steps; it ends where either side ends (a side that docks or
 * crashes early ends its edge there: nothing is joined across), or at `end` (the centre
 * path's own dock or crash: past it there is no path to widen).
 */
export interface Ribbon {
  steps: number[];
  /** Interleaved x, y of the left and right edges at each step. */
  l: number[];
  r: number[];
}

export function makeRibbon(left: Prediction | null, right: Prediction | null, ship: number, end = Infinity): Ribbon | null {
  if (!left || !right) return null;
  const lt = left.tracks.get(ship);
  if (!lt || left.steps.length < 2 || right.steps.length < 2) return null;
  const out: Ribbon = { steps: [], l: [], r: [] };
  for (let k = 0; k < left.steps.length; k++) {
    const s = left.steps[k];
    if (s > end) break;
    const q = pathAt(right, ship, s);
    if (!q) { if (out.steps.length) break; continue; }
    out.steps.push(s);
    out.l.push(lt[2 * k], lt[2 * k + 1]);
    out.r.push(q[0], q[1]);
  }
  return out.steps.length >= 2 ? out : null;
}

/** The ribbon's half-width at `step` (world units): half the gap between its edges; null outside it. */
export function ribbonHalfWidth(rb: Ribbon | null, step: number): number | null {
  if (!rb) return null;
  const n = rb.steps.length;
  if (step < rb.steps[0] || step > rb.steps[n - 1]) return null;
  let k = 0;
  while (k < n - 2 && rb.steps[k + 1] < step) k++;
  const span = rb.steps[k + 1] - rb.steps[k];
  const u = span > 0 ? Math.max(0, Math.min(1, (step - rb.steps[k]) / span)) : 0;
  const w = (j: number) => Math.hypot(rb.l[2 * j] - rb.r[2 * j], rb.l[2 * j + 1] - rb.r[2 * j + 1]) / 2;
  return w(k) + (w(k + 1) - w(k)) * u;
}

/** A body that will be inside the ribbon when the robot passes. */
export interface Ghost {
  body: number;
  /** Step of the pass (fractional). */
  step: number;
  /** Where the body is then (world coordinates). */
  bx: number; by: number;
  /** Miss distance from the centre path, and the body's capture radius. */
  dist: number;
  cap: number;
}

export interface GhostOptions {
  max: number;
  /** As TetherOptions: the body being left, its ignored first steps, the path's end, bodies skipped. */
  leave: number;
  leaveSteps: number;
  end: number;
  skip: readonly number[];
}

/**
 * Ghosts in the ribbon: each body's closest pass to the centre path `p` (findTethers), kept
 * when the miss is within the ribbon's half-width at that moment plus the body's capture
 * radius. Nearest (smallest miss) first, at most `max`. `half(step)` is the ribbon's
 * half-width (0 where there is none: then only a pass within the capture ring counts).
 */
export function findGhosts(p: Prediction, world: World, ship: number, half: (step: number) => number, o: GhostOptions): Ghost[] {
  if (!(o.max > 0)) return [];
  const all = findTethers(p, world, ship, { reach: Infinity, max: Infinity, leave: o.leave, leaveSteps: o.leaveSteps, end: o.end, skip: o.skip, prev: [], margin: 0 });
  const out: Ghost[] = [];
  for (const t of all) {
    if (t.dist <= Math.max(0, half(t.step)) + t.cap) out.push({ body: t.body, step: t.step, bx: t.bx, by: t.by, dist: t.dist, cap: t.cap });
  }
  out.sort((a, b) => a.dist - b.dist || a.body - b.body);
  return out.slice(0, Math.round(o.max));
}

/**
 * A crossing: a body that will be near the robot's path when the robot is there. The only part of a
 * streak drawn when ArcadeApp.streaks is 'near' is around it, with the body's ghost at that moment.
 */
export interface Crossing {
  body: number;
  /** Step of the robot's closest pass (fractional): the ghost is the body where it is then. */
  step: number;
  /** Where the body is then. */
  bx: number; by: number;
  /** How wide the meeting is, world units: the ribbon's half-width there plus the body's capture radius. */
  hw: number;
}

/**
 * Crossings on path `p`: each body's closest pass to the robot at the same moment (findTethers),
 * kept when the miss is within `reach` (world units) of the meeting's width. Time-matched: a body
 * whose orbit the path crosses while the body is elsewhere is not a crossing. Nearest first.
 */
export function findCrossings(p: Prediction, world: World, ship: number, half: (step: number) => number, reach: number, o: GhostOptions): Crossing[] {
  return findGhosts(p, world, ship, (s) => Math.max(0, half(s)) + reach, o)
    .map((g) => ({ body: g.body, step: g.step, bx: g.bx, by: g.by, hw: Math.max(0, half(g.step)) + g.cap }));
}

/**
 * Whether a path-end verdict shows. A crash X always shows while aiming (a crash loses the
 * robot for good). Otherwise, while aiming, only 'always' shows verdicts; while coasting,
 * 'always' shows them, 'never' doesn't, and 'late' only within `verdictSec` game seconds.
 */
export function verdictShows(kind: 'crash' | 'dock' | 'warn' | 'dud' | 'fuel', aiming: boolean, mode: VerdictMode, secAway: number, verdictSec: number): boolean {
  // 'fuel' (the tank can't pay for the landing) is a fact about the tank, not a verdict on the aim: it always shows.
  if (kind === 'fuel') return true;
  if (aiming) return kind === 'crash' || mode === 'always';
  if (mode === 'always') return true;
  if (mode === 'never') return false;
  return secAway <= verdictSec;
}

/** Seconds from `now` to `step`. */
export function secFrom(now: number, step: number): number {
  return (step - now) / STEPS_PER_SEC;
}
