// The fleet on trips by time (Rules.trips). A lane is a style, not a recording:
// how long the player's trip out took and how long the way home did. Each time a
// robot is ready it plans a run of its own in that style: in today's sky, the
// departure and flights about that long that bring home the most ore a second,
// both legs worked out and paid for before it leaves. So a robot always has
// a next trip, and never sets off on one it can't come back from.

import { payloadFor, type LoadRules } from './lanevariants';
import { aim, burnCost, roughTrip, Sky, startOf, STEPS, tryTrip, type Cell, type Start, type Trip } from './trips';
import type { World } from '../sim/world';

/** Flights this much shorter or longer than the lane's still count as the same kind of trip; and when none of those will do. */
export const BAND = { near: [0.75, 1.3], far: [0.4, 2.2] } as const;
/** A run is asked for this many steps before the soonest it can leave: that long to work it out in, a slice a frame. */
export const LEAD = { out: 240, back: 120 } as const;
/** How far ahead departures are looked at, s, and between them. */
const WAIT = 45, WAIT_FAR = 80, EVERY = 1.5;
/** Rough trips are out by a few Δv; one this much over the limit may still do. */
const SLACK = 5;
/** Trips worked out in full before settling for the best of them. */
const TRIES_OUT = 9, TRIES_BACK = 4, TRIES_HOME = 14;

export interface RunRules extends LoadRules { tank: number; reserve: number; mineRate: number; accel: number }

/** What a robot needs worked out: a pure function of this. Never changed once made. */
export interface RunAsk {
  kind: 'out' | 'back';
  ship: number;
  home: number;
  rock: number;
  /** The lane's flight times, steps (0: any). */
  out: number;
  back: number;
  grade: number;
  /** The most it may take on: what isn't spoken for on the rock. */
  ore: number;
  /** back: the way home planned before it left, tried first. */
  plan: Trip | null;
  far: boolean;
  /** The step the answer is used at. */
  due: number;
  world: World;
}

export interface RunPlan {
  trip: Trip;
  /** out: the way home it counts on, the fuel to leave with and the hold beside it. */
  home: Trip | null;
  load: number;
  cap: number;
}

/** A robot's place in its run. */
export interface Run {
  /** The lane (route id), or -1: only going home. */
  lane: number;
  ask: RunAsk | null;
  /** Planned way home. */
  home: Trip | null;
  /** Asked in a row with no answer, and when to ask again. */
  misses: number;
  again: number;
}

export const cloneRun = (r: Run): Run => ({ ...r });

const span = (style: number, far: boolean): [number, number] => {
  const lo = 7 * STEPS, hi = 60 * STEPS;
  if (!(style > 0)) return [lo, hi];
  const b = far ? BAND.far : BAND.near;
  return [Math.max(lo * 0.5, style * b[0]), Math.min(hi, Math.max(lo, style * b[1]))];
};

/** Every rough trip leaving from `from` to `until` (steps), its flight in [lo, hi], costing at most `most`. */
function* sweep(sky: Sky, at: Start, to: number, from: number, until: number, lo: number, hi: number, most: number, every = EVERY): Generator<void, Cell[]> {
  const out: Cell[] = [], step = Math.max(STEPS, (hi - lo) / 9);
  for (let dep = from; dep <= until; dep += every * STEPS) {
    for (let f = lo; f <= hi + 1; f += step) {
      const c = roughTrip(sky, at, to, Math.round(dep), Math.round(dep + f));
      if (c && c.fuel <= most) out.push(c);
    }
    yield;
  }
  return out;
}

/** Takes the best of `cs` by `score` (more is better), then the best not close to one taken, up to `n`. */
export function spread<T extends { dep: number; arr: number }>(cs: T[], score: (c: T) => number, n: number): T[] {
  const rest = cs.map((c) => ({ c, v: score(c) })).filter((x) => x.v > -Infinity).sort((a, b) => b.v - a.v || a.c.arr - b.c.arr || a.c.dep - b.c.dep), out: T[] = [];
  for (const { c } of rest) {
    if (out.length >= n) break;
    if (!out.some((o) => Math.abs(o.dep - c.dep) < 2 * STEPS && Math.abs(o.arr - c.arr) < 2.5 * STEPS)) out.push(c);
  }
  return out;
}

export function* planRun(a: RunAsk, R: RunRules): Generator<void, RunPlan | null> {
  const w = a.world, sky = new Sky(w), start = startOf(w, a.ship);
  if (!start || start.free || !sky.knows(a.rock) || !sky.knows(a.home)) return null;
  return a.kind === 'out' ? yield* planOut(a, R, sky, start) : yield* planBack(a, R, sky, start);
}

function* planOut(a: RunAsk, R: RunRules, sky: Sky, start: Start): Generator<void, RunPlan | null> {
  const t0 = a.due + 5, wait = (a.far ? WAIT_FAR : WAIT) * STEPS;
  const [lo, hi] = span(a.out, a.far), [blo, bhi] = span(a.back || a.out, a.far || !a.back);
  const outs = yield* sweep(sky, start, a.rock, t0, t0 + wait, lo, hi, R.tank + SLACK);
  if (!outs.length) return null;
  // Ways home from the rock, whenever it might be ready to come.
  const pad: Start = { host: a.rock, dist: sky.body(a.rock)!.radius * 1.5, free: null, step: t0 };
  const homes = yield* sweep(sky, pad, a.home, t0 + lo, t0 + wait + hi + WAIT * STEPS, blo, bhi, R.tank + SLACK);
  homes.sort((p, q) => p.arr - q.arr || p.dep - q.dep);
  const hold = (fuel: number) => Math.min(payloadFor(R, fuel + R.reserve), a.ore);
  const ready = (arr: number, cap: number) => arr + Math.ceil((cap / R.mineRate) * STEPS) + LEAD.back + STEPS;
  /** The best way home after landing at `arr` with `spent` gone: worth a second over the whole run. */
  const best = (arr: number, spent: number, slack: number): { v: number; h: Cell | null } => {
    let v = -Infinity, h: Cell | null = null;
    for (const q of homes) {
      if (q.dep < arr) continue;
      const fuel = spent + q.fuel;
      if (fuel + R.reserve > R.tank + slack) continue;
      const cap = hold(Math.min(fuel, R.tank - R.reserve));
      if (!(cap > 0) || q.dep < ready(arr, cap)) continue;
      const r = (cap * a.grade) / (q.arr - t0);
      if (r > v) { v = r; h = q; }
    }
    return { v, h };
  };
  const score = new Map<Cell, number>();
  for (const [i, c] of outs.entries()) { score.set(c, best(c.arr, c.fuel, SLACK).v); if (i % 16 === 0) yield; }
  // Worked out in full, best first by what they turn out to be.
  const done: { trip: Trip; v: number }[] = [];
  for (const c of spread(outs, (q) => score.get(q)!, TRIES_OUT)) {
    const trip = aim(sky, start, a.rock, c.dep, c.arr, R.accel);
    yield;
    if (trip) { const v = best(trip.arr, trip.fuel, SLACK).v; if (v > -Infinity) done.push({ trip, v }); }
  }
  done.sort((p, q) => q.v - p.v || p.trip.arr - q.trip.arr);
  let top: (RunPlan & { v: number }) | null = null;
  for (const d of done.slice(0, 4)) {
    if (top && top.v >= d.v) break;
    const backs = homes.filter((q) => q.dep >= d.trip.arr && d.trip.fuel + q.fuel + R.reserve <= R.tank + SLACK);
    const rate = (q: { dep: number; arr: number }, fuel: number) => {
      const cap = hold(Math.min(d.trip.fuel + fuel, R.tank - R.reserve));
      return cap > 0 && q.dep >= ready(d.trip.arr, cap) ? (cap * a.grade) / (q.arr - t0) : -Infinity;
    };
    let mine: (RunPlan & { v: number }) | null = null;
    for (const q of spread(backs, (x) => rate(x, x.fuel), TRIES_BACK)) {
      const h = aim(sky, pad, a.home, q.dep, q.arr, R.accel);
      yield;
      if (!h) continue;
      const total = d.trip.fuel + h.fuel;
      if (total + R.reserve > R.tank) continue;
      const v = rate(h, h.fuel);
      if (v > (mine?.v ?? top?.v ?? -Infinity)) mine = { trip: d.trip, home: h, load: Math.min(R.tank, total + R.reserve), cap: hold(total), v };
    }
    // What was worked out is only a promise until the engine has flown it, out and home again.
    if (!mine) continue;
    const there = yield* tryTrip(a.world, a.ship, mine.trip, R.accel, mine.load);
    if (!there) continue;
    if (yield* tryTrip(there, a.ship, mine.home!, R.accel, there.body(a.ship)!.fuel)) top = mine;
  }
  return top && { trip: top.trip, home: top.home, load: top.load, cap: top.cap };
}

function* planBack(a: RunAsk, R: RunRules, sky: Sky, start: Start): Generator<void, RunPlan | null> {
  const fuel = a.world.body(a.ship)!.fuel, t0 = a.due + 1;
  const flown = function* (t: Trip | null): Generator<void, RunPlan | null> {
    if (!t || burnCost(sky, start, Math.hypot(t.bx, t.by)) > fuel - 0.05) return null;
    return (yield* tryTrip(a.world, a.ship, t, R.accel, fuel)) ? { trip: t, home: null, load: fuel, cap: 0 } : null;
  };
  // As planned before it left, if the moment hasn't passed: only the spot it stands on differs.
  if (a.plan && a.plan.dep >= t0) {
    const p = yield* flown(aim(sky, start, a.home, a.plan.dep, a.plan.arr, R.accel, { x: a.plan.bx, y: a.plan.by }));
    if (p) return p;
  }
  const [lo, hi] = span(a.back || a.out, a.far || !a.back);
  const cs = yield* sweep(sky, start, a.home, t0, t0 + (a.far ? WAIT_FAR : WAIT) * STEPS, lo, hi, fuel + SLACK);
  // The soonest home that the tank covers; doubtful ones later.
  for (const c of spread(cs, (q) => -(q.arr + Math.max(0, q.fuel + 2 - fuel) * 3 * STEPS), TRIES_HOME)) {
    const t = aim(sky, start, a.home, c.dep, c.arr, R.accel);
    yield;
    const p = yield* flown(t);
    if (p) return p;
  }
  return null;
}
