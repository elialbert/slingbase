// Release snap (docs/core-loop.md, Part 1b): a burn close to the finger's that
// docks with the body a tether points at. Newton steps on the miss vector at
// the tether's closest-approach sample, as Game.correction does (rules.ts),
// but varying the aim's own burn, aimed into the capture ring rather than at
// the body's centre (through the centre is a crash on a planet).
//
// Every candidate is a real prediction made by the caller's `make`: the same
// Forecast the aim preview would make for that burn. A snap is only returned
// once such a prediction docks cleanly with the target, and that forecast
// comes back with it, so the aim shows (and a release commits) exactly what
// was verified. Deterministic: predictions on cloned worlds only.
//
// It is a generator, yielding every SLICE engine steps, so the app can spread
// it over frames inside the aim's budget; `snapNow` runs it to the end.

import type { Forecast } from '../sim/forecast';
import type { SimEvent } from '../sim/world';

/** Engine steps between yields. */
const SLICE = 64;
/** Finite-difference step for the Jacobian, Δv (as Game.correction). */
const EPS = 0.05;
/** Aim the miss at this fraction of the capture radius, on the side it already passes: well inside the ring (a Newton step lands near, not on, its aim), and no further than that (the smallest change that catches). */
const AIM_IN = 0.7;
/** A trial run that hasn't docked this many steps after the closest-approach sample won't (3 s): stop it there. */
const DOCK_WINDOW = 360;

export interface SnapProblem {
  ship: number;
  /** The tethered body to dock with, and the body the robot is leaving (-1: none). */
  target: number;
  leave: number;
  /** The finger's burn. */
  dvx: number; dvy: number;
  /** The tether's sample step and the robot-minus-target vector there on the finger's path. */
  at: number;
  rx: number; ry: number;
  /** The target's capture radius. */
  cap: number;
  /** Most Δv the snapped burn may have (the drag's maximum, and the tank). */
  maxDv: number;
  /** Most it may differ from the finger's burn. */
  snapDv: number;
  /** Newton steps tried. */
  iters: number;
  /** A fresh aim forecast for a burn (not yet extended), and the step the aim preview runs it to. */
  make: (dvx: number, dvy: number) => { f: Forecast; until: number };
}

export interface Snap {
  dvx: number; dvy: number;
  body: number;
  /** The verifying forecast, run to its end (stopped at the dock, or to `until`). */
  f: Forecast;
  until: number;
}

/** How a path ends for `ship`: the first dock, crash or refused catch, in order. */
function outcome(evs: readonly SimEvent[], ship: number): { docked: number; bad: boolean } {
  for (const e of evs) {
    if (e.type === 'collision' && e.body === ship) return { docked: -1, bad: true };
    if (e.type === 'dockFailed' && e.ship === ship) return { docked: -1, bad: true };
    if (e.type === 'docked' && e.ship === ship) return { docked: e.body, bad: false };
  }
  return { docked: -1, bad: false };
}

/** The sample at step `at` of a forecast: robot minus target, or null if the path stopped before it. */
function relAt(f: Forecast, ship: number, target: number, at: number): [number, number] | null {
  const p = f.prediction();
  if (!p.steps.length) return null;
  const k = Math.round((at - p.steps[0]) / f.every);
  if (k < 0 || k >= p.steps.length || p.steps[k] !== at) return null;
  const a = p.tracks.get(ship), t = p.tracks.get(target);
  if (!a || !t) return null;
  return [a[2 * k] - t[2 * k], a[2 * k + 1] - t[2 * k + 1]];
}

export function* snapGen(q: SnapProblem): Generator<void, Snap | null> {
  if (q.iters <= 0 || !(q.snapDv > 0) || !(q.maxDv > 0)) return null;
  const run = function* (dvx: number, dvy: number, to: number) {
    const m = q.make(dvx, dvy);
    const stop = Math.min(to, m.until);
    while (!m.f.stopped && m.f.head < stop) { m.f.extend(stop, SLICE); yield; }
    return m;
  };
  // A run that docked: a snap if it docked cleanly with the target, finished as the aim preview would.
  const caught = function* (m: { f: Forecast; until: number }, dvx: number, dvy: number) {
    const o = outcome(m.f.prediction().events, q.ship);
    if (o.bad || o.docked !== q.target || o.docked === q.leave) return null;
    while (!m.f.stopped && m.f.head < m.until) { m.f.extend(m.until, SLICE); yield; }
    const after = outcome(m.f.prediction().events, q.ship);
    if (after.bad || after.docked !== q.target) return null;
    return { dvx, dvy, body: q.target, f: m.f, until: m.until };
  };
  // The Jacobian of the miss vector at `at` against the burn, from two nudged runs. A nudge
  // can already catch (the finger was at the ring's edge): then that is the snap.
  const r0x = q.rx, r0y = q.ry;
  const probe = function* (dvx: number, dvy: number) {
    const m = yield* run(dvx, dvy, q.at);
    const r = relAt(m.f, q.ship, q.target, q.at);
    return { r, hit: r ? null : yield* caught(m, dvx, dvy) };
  };
  const px = yield* probe(q.dvx + EPS, q.dvy);
  if (px.hit) return px.hit;
  const py = yield* probe(q.dvx, q.dvy + EPS);
  if (py.hit) return py.hit;
  const ex = px.r, ey = py.r;
  if (!ex || !ey) return null;
  const j11 = (ex[0] - r0x) / EPS, j21 = (ex[1] - r0y) / EPS;
  const j12 = (ey[0] - r0x) / EPS, j22 = (ey[1] - r0y) / EPS;
  const det = j11 * j22 - j12 * j21;
  if (!(Math.abs(det) > 1e-9)) return null;
  // Where the miss vector should end up: into the ring on the side it passes now.
  const d0 = Math.hypot(r0x, r0y);
  if (!(d0 > 0)) return null;
  const want = Math.min(AIM_IN * q.cap, 0.5 * d0) / d0;
  const tx = r0x * want, ty = r0y * want;
  let cx = q.dvx, cy = q.dvy, rx = r0x, ry = r0y;
  for (let i = 0; i < q.iters; i++) {
    // Chord Newton: the first Jacobian throughout (each step then costs one prediction).
    const ux = tx - rx, uy = ty - ry;
    cx += (j22 * ux - j12 * uy) / det;
    cy += (-j21 * ux + j11 * uy) / det;
    if (Math.hypot(cx - q.dvx, cy - q.dvy) > q.snapDv) return null;
    if (Math.hypot(cx, cy) > q.maxDv) return null;
    // Run past the closest approach far enough to see a catch; a catch stops the forecast.
    const m = yield* run(cx, cy, q.at + DOCK_WINDOW);
    const o = outcome(m.f.prediction().events, q.ship);
    if (o.bad) return null;
    if (o.docked >= 0) return yield* caught(m, cx, cy);
    const r = relAt(m.f, q.ship, q.target, q.at);
    if (!r) return null;
    // Not getting closer: give up rather than wander.
    if (Math.hypot(r[0] - tx, r[1] - ty) >= Math.hypot(rx - tx, ry - ty)) return null;
    rx = r[0]; ry = r[1];
  }
  return null;
}

/** Runs the solver to the end at once. */
export function snapNow(q: SnapProblem): Snap | null {
  const g = snapGen(q);
  for (;;) { const r = g.next(); if (r.done) return r.value; }
}
