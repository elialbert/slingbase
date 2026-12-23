// Trips by time: which burn, made when, brings a robot to a body at a chosen
// moment. The player slides the arrival, the fleet looks for its next run, and
// both ask here.
//
// Two stages, both deterministic arithmetic on bodies whose tracks are known in
// closed form (rails):
//   lambert   the star's pull alone: microseconds, for comparing hundreds of trips.
//   aim       Newton on the arrival point with every heavy body's pull, the
//             launch pad and the burn's length counted: about a millisecond.
// Neither is ever what flies. A trip is offered or launched only after the
// engine itself has flown it on a copy (tryTrip, or the app's own forecast).

import type { CourseInput } from './course';
import { AttachMode, Kind, type Body, type SimEvent, type World } from '../sim/world';

export const STEPS = 120;

export interface Vec { x: number; y: number }
interface State { x: number; y: number; vx: number; vy: number }

/** Where every massive body will be: closed form, so any step can be asked for directly. */
export class Sky {
  readonly dt: number;
  readonly G: number;
  /** The body everything goes round. */
  readonly star: Body;
  /** The others that pull hard enough to bend a path (rocks don't). */
  readonly heavy: Body[];
  /** The ones too light to matter until a path runs into them. */
  readonly light: Body[];
  private by = new Map<number, Body>();
  constructor(readonly w: World) {
    this.dt = w.config.dt;
    this.G = w.config.G;
    const ms = w.massive.map((k) => w.bodies[k]);
    for (const b of ms) this.by.set(b.id, b);
    this.star = ms.reduce((a, b) => (b.mass > a.mass ? b : a));
    this.heavy = ms.filter((b) => b !== this.star && b.mass >= 1);
    this.light = ms.filter((b) => b !== this.star && b.mass < 1);
  }
  get mu(): number { return this.G * this.star.mass; }
  body(id: number): Body | undefined { return this.by.get(id); }
  /** False for a body that isn't on a rail (nor pinned): its future isn't known here. */
  knows(id: number): boolean { const b = this.by.get(id); return !!b && (b.pinned || (!!b.rail && this.knows(b.rail.host))); }
  /** A body's place and velocity at a step (any real number). */
  at(id: number, step: number, out: State = { x: 0, y: 0, vx: 0, vy: 0 }): State {
    const b = this.by.get(id)!;
    const r = b.rail;
    if (!r) { out.x = b.x; out.y = b.y; out.vx = 0; out.vy = 0; return out; }
    this.at(r.host, step, out);
    const th = r.phase + r.w * step * this.dt, c = Math.cos(th), s = Math.sin(th);
    out.x += r.r * c; out.y += r.r * s;
    out.vx -= r.r * r.w * s; out.vy += r.r * r.w * c;
    return out;
  }
}

// ---- the star alone

/**
 * The one orbit under one round that goes counter-clockwise from (x1, y1) to (x2, y2) in `tof` seconds
 * about a mass at the origin: its velocity at each end, into `out`. False when there is none.
 * (D. Izzo, "Revisiting Lambert's problem", 2015.)
 */
export function lambert(mu: number, x1: number, y1: number, x2: number, y2: number, tof: number, out: { ax: number; ay: number; bx: number; by: number }): boolean {
  const r1 = Math.hypot(x1, y1), r2 = Math.hypot(x2, y2), c = Math.hypot(x2 - x1, y2 - y1);
  if (!(tof > 0) || !(c > 1e-9) || !(r1 > 0) || !(r2 > 0)) return false;
  const s = (r1 + r2 + c) / 2;
  let l = Math.sqrt(Math.max(0, 1 - c / s));
  if (x1 * y2 - y1 * x2 < 0) l = -l; // more than half way round
  const l2 = l * l, l3 = l2 * l, l5 = l3 * l2;
  const T = Math.sqrt((2 * mu) / (s * s * s)) * tof;
  const T0 = Math.acos(l) + l * Math.sqrt(1 - l2), T1 = (2 / 3) * (1 - l3);
  let x = T >= T0 ? Math.pow(T0 / T, 2 / 3) - 1 : T <= T1 ? (2.5 * T1 * (T1 - T)) / (T * (1 - l5)) + 1 : Math.pow(T0 / T, Math.log2(T0 / T1)) - 1;
  if (T >= T0 && T < 1.2 * T0) x = Math.min(x, 0);
  let y = 0;
  for (let it = 0; it < 12; it++) {
    const E = 1 - x * x;
    y = Math.sqrt(1 - l2 * E);
    let t: number;
    if (Math.abs(E) < 0.02) {
      // Near a parabola the closed form loses its digits: Battin's series.
      const eta = y - l * x, S1 = 0.5 * (1 - l - x * eta);
      let q = 1, term = 1;
      for (let k = 0; k < 40 && Math.abs(term) > 1e-14; k++) { term *= ((3 + k) * (1 + k) * S1) / ((2.5 + k) * (k + 1)); q += term; }
      t = (eta * eta * eta * (4 / 3) * q + 4 * l * eta) / 2;
    } else {
      const psi = E > 0 ? Math.acos(Math.max(-1, Math.min(1, x * y + l * E))) : Math.asinh((y - x * l) * Math.sqrt(-E));
      t = (psi / Math.sqrt(Math.abs(E)) - x + l * y) / E;
    }
    const f = t - T;
    if (Math.abs(f) < 1e-10 * Math.max(1, T)) break;
    const e = Math.abs(E) < 1e-6 ? 1e-6 : E;
    const d1 = (3 * t * x - 2 + (2 * l3 * x) / y) / e;
    const d2 = (3 * t + 5 * x * d1 + (2 * (1 - l2) * l3) / (y * y * y)) / e;
    const d3 = (7 * x * d2 + 8 * d1 - (6 * (1 - l2) * l5 * x) / (y * y * y * y * y)) / e;
    const step = (f * (d1 * d1 - (f * d2) / 2)) / (d1 * (d1 * d1 - f * d2) + (d3 * f * f) / 6);
    if (!Number.isFinite(step)) return false;
    x = Math.max(-0.9999, x - step);
    if (Math.abs(step) < 1e-11) break;
  }
  y = Math.sqrt(1 - l2 * (1 - x * x));
  const g = Math.sqrt((mu * s) / 2), rho = (r1 - r2) / c, sig = Math.sqrt(Math.max(0, 1 - rho * rho));
  const vr1 = (g * (l * y - x - rho * (l * y + x))) / r1, vr2 = (-g * (l * y - x + rho * (l * y + x))) / r2;
  const vt = g * sig * (y + l * x), vt1 = vt / r1, vt2 = vt / r2;
  const ux = x1 / r1, uy = y1 / r1, wx = x2 / r2, wy = y2 / r2;
  out.ax = vr1 * ux - vt1 * uy; out.ay = vr1 * uy + vt1 * ux;
  out.bx = vr2 * wx - vt2 * wy; out.by = vr2 * wy + vt2 * wx;
  return Number.isFinite(out.ax + out.ay + out.bx + out.by);
}

/** Where a trip starts: docked on a body, `dist` from its centre; or already flying (`free`: only from this very step). */
export interface Start { host: number; dist: number; free: State | null; step: number }

export function startOf(w: World, ship: number): Start | null {
  const b = w.body(ship);
  if (!b) return null;
  if (!b.attach) return { host: -1, dist: 0, free: { x: b.x, y: b.y, vx: b.vx, vy: b.vy }, step: w.step };
  if (b.attach.mode !== AttachMode.Dock) return null;
  return { host: b.attach.host, dist: Math.hypot(b.attach.ox, b.attach.oy), free: null, step: w.step };
}

/** A trip compared by the star's pull alone. Steps are absolute. */
export interface Cell { dep: number; arr: number; fuel: number; bx: number; by: number }

const lam = { ax: 0, ay: 0, bx: 0, by: 0 }, sa: State = { x: 0, y: 0, vx: 0, vy: 0 }, sb: State = { x: 0, y: 0, vx: 0, vy: 0 };

/** What landing takes from the tank at arrival speed `v` beyond the target's own pull; Infinity when it is refused. */
export function landingCost(sky: Sky, to: number, v: number): number {
  const t = sky.body(to)!, c = sky.w.config;
  if (v > (t.base ? c.baseDockSpeed : c.dockSpeed) * 0.97) return Infinity;
  if (t.base && c.baseBrakeFree) return 0;
  return Math.sqrt(v * v + (2 * sky.G * t.mass) / Math.max(1, t.radius * 2));
}

/** What a departure burn takes from the tank: off a base's launcher, only what is over the speed it gives for nothing. */
export function burnCost(sky: Sky, from: Start, dv: number): number {
  return from.host >= 0 && sky.body(from.host)!.base ? Math.max(0, dv - sky.w.config.launchFree) : dv;
}

/** How much faster than `v` a ship must leave its pad to have `v` left once clear of the host, as a ratio (`pull`: the share of the host's mass counted). */
function padSpeed(sky: Sky, from: Start, v: number, pull: number): number {
  const h = from.host >= 0 ? sky.body(from.host)! : undefined;
  if (!h?.base || !(v > 1e-9)) return 1;
  return Math.sqrt(v * v + (2 * sky.G * h.mass * pull) / from.dist) / v;
}

/** The burn and fuel of leaving at `dep` to be at `to` at `arr`. Null when no orbit does it or the landing is refused. */
export function roughTrip(sky: Sky, from: Start, to: number, dep: number, arr: number): Cell | null {
  if (from.free) Object.assign(sa, from.free); else sky.at(from.host, dep, sa);
  sky.at(to, arr, sb);
  const s = sky.star;
  if (!lambert(sky.mu, sa.x - s.x, sa.y - s.y, sb.x - s.x, sb.y - s.y, (arr - dep) * sky.dt, lam)) return null;
  let bx = lam.ax - sa.vx, by = lam.ay - sa.vy;
  const k = padSpeed(sky, from, Math.hypot(bx, by), 1);
  bx *= k; by *= k;
  const fuel = burnCost(sky, from, Math.hypot(bx, by)) + landingCost(sky, to, Math.hypot(lam.bx - sb.vx, lam.by - sb.vy));
  return Number.isFinite(fuel) ? { dep, arr, fuel, bx, by } : null;
}

// ---- with everything's pull

export interface Trip {
  from: number;
  to: number;
  dep: number;
  /** When the path meets the target's centre; the robot has braked and docked a moment before or after. */
  arr: number;
  /** The burn, world Δv. */
  bx: number;
  by: number;
  /** Burn and landing, as worked out here. */
  fuel: number;
}

/** 4 of position and velocity, then the same for its change with each part of the burn. */
const N = 12;
const y0 = new Float64Array(N), yt = new Float64Array(N), k1 = new Float64Array(N), k2 = new Float64Array(N), k3 = new Float64Array(N), k4 = new Float64Array(N);

/**
 * The burn that brings the ship to `to`'s centre at `arr`, from a first guess (or the star-only one).
 * Null when it doesn't settle, or the path runs into something. `path`: filled with x, y every few steps.
 */
export function aim(sky: Sky, from: Start, to: number, dep: number, arr: number, accel: number, guess?: Vec, path?: number[]): Trip | null {
  let b = guess ? settle(sky, from, to, dep, arr, accel, guess, 1, path) : null;
  if (!b) {
    // From the star-only orbit, the planets' pull is brought in bit by bit.
    const r = roughTrip(sky, from, to, dep, arr);
    if (!r) return null;
    b = settle(sky, from, to, dep, arr, accel, { x: r.bx, y: r.by }, 1, path);
    if (!b) {
      let at: Vec & Partial<Settled> = { x: r.bx, y: r.by }, k = 0, h = 0.5;
      const v = Math.hypot(r.bx, r.by), e2 = from.host >= 0 && sky.body(from.host)!.base ? (2 * sky.G * sky.body(from.host)!.mass) / from.dist : 0;
      const at0 = Math.sqrt(Math.max(0.01, v * v - e2)) / v;
      at = { x: r.bx * at0, y: r.by * at0 };
      for (let first = true; k < 1 || first;) {
        const q = first ? 0 : Math.min(1, k + h);
        const g = Math.hypot(at.x, at.y), up = Math.sqrt(g * g + e2 * (q - k)) / g;
        const next = settle(sky, from, to, dep, arr, accel, { x: at.x * up, y: at.y * up }, q, path);
        if (next) { at = next; k = q; first = false; } else if (first || (h /= 2) < 0.1) return null;
      }
      b = at as Settled;
    }
  }
  if (b.hit || shoot(sky, from, to, dep, arr, accel, b.x, b.y, path, 1, true).hit) return null;
  const fuel = burnCost(sky, from, Math.hypot(b.x, b.y)) + landingCost(sky, to, b.v);
  return Number.isFinite(fuel) ? { from: from.host, to, dep, arr, bx: b.x, by: b.y, fuel } : null;
}

/** The smallest burn tried, Δv. */
const LEAST = 0.02;

interface Settled extends Vec { /** Arrival speed beyond the target's own. */ v: number; hit: boolean }

/** Newton on the arrival point, with the planets pulling at `pull` of their strength. */
function settle(sky: Sky, from: Start, to: number, dep: number, arr: number, accel: number, guess: Vec, pull: number, path?: number[]): Settled | null {
  let bx = guess.x, by = guess.y;
  const t = sky.at(to, arr);
  let off = shoot(sky, from, to, dep, arr, accel, bx, by, path, pull);
  for (let it = 0; it < 12; it++) {
    const ex = off.x - t.x, ey = off.y - t.y, miss = Math.hypot(ex, ey);
    if (miss < 0.3) return { x: bx, y: by, v: Math.hypot(off.vx - t.vx, off.vy - t.vy), hit: off.hit };
    // In angle and size, not x and y: the pad turns with the burn, so where the path starts is all in its direction.
    const g = Math.hypot(bx, by), th = Math.atan2(by, bx), ux = bx / g, uy = by / g;
    const gx = off.xx * ux + off.xy * uy, gy = off.yx * ux + off.yy * uy, ax = g * (off.xy * ux - off.xx * uy), ay = g * (off.yy * ux - off.yx * uy);
    const det = gx * ay - ax * gy;
    if (!(Math.abs(det) > 1e-9)) return null;
    let dg = -(ay * ex - ax * ey) / det, da = -(-gy * ex + gx * ey) / det;
    if (!Number.isFinite(dg + da)) return null;
    const k = Math.min(1, 6 / Math.abs(dg), 0.7 / Math.abs(da));
    dg *= k; da *= k;
    let ok = false;
    for (let h = 1; h > 0.05; h /= 2) {
      const q = Math.max(LEAST, g + dg * h), w = th + da * h, nx = Math.cos(w) * q, ny = Math.sin(w) * q;
      const next = shoot(sky, from, to, dep, arr, accel, nx, ny, path, pull);
      if (Math.hypot(next.x - t.x, next.y - t.y) < miss) { bx = nx; by = ny; off = next; ok = true; break; }
    }
    if (!ok) return null;
  }
  return null;
}

interface Shot extends State {
  /** The end point's change with the burn's x and y: d(x)/d(bx) is xx, d(x)/d(by) is xy. */
  xx: number; xy: number; yx: number; yy: number;
  /** It ran into the star or a planet. */
  hit: boolean;
}

/** Samples of a path (aim's `path`) are this many steps apart. */
export const PATH_EVERY = 24;

/** Flies a burn from `dep` to `arr`. The target's own pull is left out: it only draws the robot in, and aiming at the centre of a point mass has no answer. */
function shoot(sky: Sky, from: Start, to: number, dep: number, arr: number, accel: number, bx: number, by: number, path?: number[], pull = 1, rocks = false): Shot {
  const b = Math.max(1e-6, Math.hypot(bx, by)), ux = bx / b, uy = by / b;
  const y = y0;
  const h = from.free ?? sky.at(from.host, dep);
  const host = from.free ? undefined : sky.body(from.host)!;
  // d(û)/d(burn): the part across it, over its length.
  const nxx = (uy * uy) / b, nxy = (-ux * uy) / b, nyy = (ux * ux) / b, D = from.dist;
  if (host?.base) {
    // The launcher's push (Config.launchFree): at once, straight out from a pad on that side.
    y[0] = h.x + ux * D; y[1] = h.y + uy * D; y[2] = h.vx + bx; y[3] = h.vy + by;
    y[4] = nxx * D; y[5] = nxy * D; y[6] = 1; y[7] = 0;
    y[8] = nxy * D; y[9] = nyy * D; y[10] = 0; y[11] = 1;
  } else {
    // A burn of some length is a kick half way through it: the same, seen from after, as a start that much further back.
    const back = b / (2 * accel), k = 1 / (2 * accel);
    y[0] = h.x + ux * D - bx * back; y[1] = h.y + uy * D - by * back; y[2] = h.vx + bx; y[3] = h.vy + by;
    y[4] = nxx * D - k * (b + bx * ux); y[5] = nxy * D - k * by * ux; y[6] = 1; y[7] = 0;
    y[8] = nxy * D - k * bx * uy; y[9] = nyy * D - k * (b + by * uy); y[10] = 0; y[11] = 1;
  }
  const S = sky.star, mu = sky.mu, hs = sky.heavy.filter((q) => q.id !== to), p: State = { x: 0, y: 0, vx: 0, vy: 0 };
  let hit = false, near = 0;
  const f = (s: number, a: Float64Array, d: Float64Array) => {
    let ax = 0, ay = 0, gxx = 0, gxy = 0, gyy = 0;
    near = Infinity;
    for (let j = -1; j < hs.length; j++) {
      let px = S.x, py = S.y, m = mu, rad = S.radius;
      if (j >= 0) { const q = hs[j]; sky.at(q.id, s, p); px = p.x; py = p.y; m = sky.G * q.mass * pull; rad = q.radius; }
      const dx = px - a[0], dy = py - a[1], r2 = dx * dx + dy * dy, r = Math.sqrt(r2);
      if (r < rad + 0.5 && (j < 0 || hs[j].id !== from.host)) hit = true;
      const i3 = 1 / Math.max(1, r2 * r), i5 = 3 * i3 / Math.max(1, r2);
      ax += m * dx * i3; ay += m * dy * i3;
      gxx += m * (dx * dx * i5 - i3); gxy += m * dx * dy * i5; gyy += m * (dy * dy * i5 - i3);
      near = Math.min(near, r * Math.sqrt(r / m));
    }
    d[0] = a[2]; d[1] = a[3]; d[2] = ax; d[3] = ay;
    for (let c = 4; c < N; c += 4) {
      d[c] = a[c + 2]; d[c + 1] = a[c + 3];
      d[c + 2] = gxx * a[c] + gxy * a[c + 1]; d[c + 3] = gxy * a[c] + gyy * a[c + 1];
    }
  };
  if (path) path.length = 0;
  let s = dep, next = dep;
  const dt = sky.dt;
  if (!from.free) {
    // The engine's step off the dock has no pull in its first half (a docked ship has none to carry over).
    f(dep, y, k1);
    y[2] -= (k1[2] * dt) / 2; y[3] -= (k1[3] * dt) / 2;
  }
  const small = rocks ? sky.light.filter((q) => q.id !== to && q.id !== from.host) : [], was = small.map(() => [0, 0]);
  while (s < arr) {
    // Rocks in the way: how near the straight piece since the last step came to each.
    for (const [j, q] of small.entries()) {
      sky.at(q.id, s, p);
      const rx = y[0] - p.x, ry = y[1] - p.y, o = was[j], mx = rx - o[0], my = ry - o[1], u = s > dep ? Math.max(0, Math.min(1, -(o[0] * mx + o[1] * my) / (mx * mx + my * my || 1))) : 1;
      if (Math.hypot(o[0] + mx * u, o[1] + my * u) < q.radius + 0.7) hit = true;
      o[0] = rx; o[1] = ry;
    }
    if (path && s >= next) { path.push(y[0], y[1]); next += PATH_EVERY; }
    f(s, y, k1);
    // A twentieth of the local swing time at most, so a close pass is followed closely.
    let n = Math.min(12, Math.max(0.5, (near * 0.05) / dt), arr - s);
    if (path) n = Math.min(n, Math.max(1e-6, next - s));
    const hh = n * dt;
    for (let i = 0; i < N; i++) yt[i] = y[i] + (hh / 2) * k1[i];
    f(s + n / 2, yt, k2);
    for (let i = 0; i < N; i++) yt[i] = y[i] + (hh / 2) * k2[i];
    f(s + n / 2, yt, k3);
    for (let i = 0; i < N; i++) yt[i] = y[i] + hh * k3[i];
    f(s + n, yt, k4);
    for (let i = 0; i < N; i++) y[i] += (hh / 6) * (k1[i] + 2 * k2[i] + 2 * k3[i] + k4[i]);
    s += n;
  }
  if (path) path.push(y[0], y[1]);
  return { x: y[0], y: y[1], vx: y[2], vy: y[3], xx: y[4], yx: y[5], xy: y[8], yy: y[9], hit };
}

// ---- flown by the engine

/** What a trip asks of the engine: to the pad facing its burn (docked ships), the target, the burn. */
export function tripInputs(ship: number, t: { dep: number; to: number; bx: number; by: number }, accel: number, docked: boolean): CourseInput[] {
  const dv = Math.hypot(t.bx, t.by), step = t.dep;
  const out: CourseInput[] = [];
  if (docked) out.push({ kind: 'pad', ship, step, ang: Math.atan2(t.by, t.bx) });
  out.push({ kind: 'target', ship, step, target: t.to, lock: true }, { kind: 'burn', ship, step, dx: t.bx / dv, dy: t.by / dv, dv, accel });
  return out;
}

/** Engine steps between yields of a trial flight. */
const SLICE = 64;

/** The world after flying `t` on a copy of `w` with `fuel` in the tank at departure, just docked at the target; null when it doesn't get there. */
export function* tryTrip(w: World, ship: number, t: Trip, accel: number, fuel: number): Generator<void, World | null> {
  const sw = w.reduced([ship, t.to]), sink: SimEvent[] = [];
  sw.schedule({ kind: 'fuel', ship, step: t.dep, fuel });
  for (const i of tripInputs(ship, t, accel, !!w.body(ship)!.attach)) sw.schedule(i);
  const end = t.arr + 4 * STEPS;
  while (sw.step < end) {
    sw.stepOnce(sink);
    sink.length = 0;
    const b = sw.body(ship)!;
    if (sw.step > t.dep + 1 && b.attach) return b.attach.mode === AttachMode.Dock && b.attach.host === t.to ? sw : null;
    if (sw.step % SLICE === 0) yield;
  }
  return null;
}

/** Bodies a trip can go to. */
export const reachable = (b: Body): boolean => b.kind === Kind.Massive && !b.pinned && b.radius > 0 && !!b.rail;
