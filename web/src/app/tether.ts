// Miss tethers (docs/core-loop.md, Part 1a): for a predicted path, the bodies
// it passes near without docking, where the robot is at the closest approach
// and where the body is at that same moment. The aim draws a line between the
// two, so the player can see how a shot misses and steer toward the catch.
//
// Pure: reads a Prediction's samples (the aim and coast previews track every
// massive body, so the body positions are the engine's own, not an estimate)
// and the world's capture radii. No canvas, no DOM; tests call it directly.

import type { Prediction } from '../sim/predict';
import { Kind, type World } from '../sim/world';

export interface Tether {
  body: number;
  /** Step of the closest approach, refined between samples (fractional). */
  step: number;
  /** The sample nearest it: its step, and the robot-minus-body vector there (the snap solver's start). */
  at: number;
  rx: number; ry: number;
  /** Robot and body positions at the closest approach (world coordinates). */
  sx: number; sy: number;
  bx: number; by: number;
  /** Miss distance, the body's capture radius, and their ratio (1 = grazing the ring). */
  dist: number;
  cap: number;
  ratio: number;
}

export interface TetherOptions {
  /** Show a miss within this many capture radii. */
  reach: number;
  /** Most tethers returned. */
  max: number;
  /** The body the robot is leaving (-1: none): its samples in the first `leaveSteps` steps don't count. */
  leave: number;
  leaveSteps: number;
  /** The path's end: the step of its first dock or crash (Infinity: none). Later samples don't count. */
  end: number;
  /** Bodies never tethered: the one the path docks with or crashes into. */
  skip: readonly number[];
  /** The tethers shown last time. One stays unless a newcomer's ratio beats it by `margin` (0.15: 15%). */
  prev: readonly Tether[];
  margin: number;
}

/**
 * The nearest misses on `p`'s path for `ship`, best (smallest miss ÷ capture radius) first.
 * Only bodies that can catch (massive, not pinned: the star never does) and only true passes:
 * a minimum at the path's first or last counted sample (still leaving, or still closing when the
 * path ends) is not a miss yet. The minimum sample is refined with a parabola through the squared
 * distances of it and its two neighbours (exact for straight-line relative motion), so a tether
 * slides smoothly as the finger moves instead of jumping a sample at a time.
 */
export function findTethers(p: Prediction, world: World, ship: number, o: TetherOptions): Tether[] {
  const tr = p.tracks.get(ship);
  const n = p.steps.length;
  if (!tr || n < 3 || o.max <= 0 || !(o.reach > 0)) return [];
  let last = n - 1;
  while (last > 0 && p.steps[last] > o.end) last--;
  const s0 = p.steps[0];
  const out: Tether[] = [];
  for (const [id, bt] of p.tracks) {
    if (id === ship || o.skip.includes(id)) continue;
    const b = world.body(id);
    if (!b || b.kind !== Kind.Massive || b.pinned || !(b.radius > 0)) continue;
    const cap = world.captureRadius(b);
    const lim = o.reach * cap;
    let k0 = 0;
    if (id === o.leave) while (k0 < last && p.steps[k0] - s0 < o.leaveSteps) k0++;
    let best = Infinity, bk = -1;
    for (let k = k0; k <= last; k++) {
      const dx = tr[2 * k] - bt[2 * k], dy = tr[2 * k + 1] - bt[2 * k + 1];
      const d2 = dx * dx + dy * dy;
      if (d2 < best) { best = d2; bk = k; }
    }
    if (bk <= k0 || bk >= last || best > (lim * 1.5) ** 2) continue;
    // Parabola through d² at bk−1, bk, bk+1: its vertex u ∈ [−1, 1] (in samples from bk).
    const d2 = (k: number) => (tr[2 * k] - bt[2 * k]) ** 2 + (tr[2 * k + 1] - bt[2 * k + 1]) ** 2;
    const dm = d2(bk - 1), d0 = best, dp = d2(bk + 1);
    const curv = dm - 2 * d0 + dp;
    const u = curv > 0 ? Math.max(-1, Math.min(1, (dm - dp) / (2 * curv))) : 0;
    // Positions at u by the same quadratic through the three samples.
    const q = (a: Float64Array, j: number) => {
      const m = a[2 * (bk - 1) + j], c = a[2 * bk + j], pp = a[2 * (bk + 1) + j];
      return c + u * (pp - m) / 2 + u * u * (pp - 2 * c + m) / 2;
    };
    const sx = q(tr, 0), sy = q(tr, 1), bx = q(bt, 0), by = q(bt, 1);
    const dist = Math.hypot(sx - bx, sy - by);
    if (dist > lim) continue;
    const every = p.steps[bk + 1] - p.steps[bk];
    out.push({
      body: id, step: p.steps[bk] + u * every, at: p.steps[bk],
      rx: tr[2 * bk] - bt[2 * bk], ry: tr[2 * bk + 1] - bt[2 * bk + 1],
      sx, sy, bx, by, dist, cap, ratio: dist / cap,
    });
  }
  // Hysteresis: an incumbent's ratio counts as if it were `margin` smaller. Ties go to the lower id.
  const held = new Set(o.prev.map((t) => t.body));
  const score = (t: Tether) => held.has(t.body) ? t.ratio / (1 + o.margin) : t.ratio;
  out.sort((a, b) => score(a) - score(b) || a.body - b.body);
  return out.slice(0, o.max);
}

/**
 * How a path misses the body it is meant for: its closest approach to `target` after leaving `leave`,
 * whatever else it passes nearer, so the aim always has something to steer by. Unlike findTethers a
 * path still closing when it ends counts (the end is the nearest it gets). Null with no samples.
 */
export function missTo(p: Prediction, world: World, ship: number, target: number, leave: number, leaveSteps: number, end: number): Tether | null {
  const tr = p.tracks.get(ship), tt = p.tracks.get(target), b = world.body(target);
  if (!tr || !tt || !b) return null;
  let best = Infinity, k = -1;
  for (let i = 0; i < p.steps.length && p.steps[i] <= end; i++) {
    if (target === leave && p.steps[i] - p.steps[0] < leaveSteps) continue;
    const dx = tr[2 * i] - tt[2 * i], dy = tr[2 * i + 1] - tt[2 * i + 1], d2 = dx * dx + dy * dy;
    if (d2 < best) { best = d2; k = i; }
  }
  if (k < 0) return null;
  const cap = world.captureRadius(b), dist = Math.sqrt(best);
  return {
    body: target, step: p.steps[k], at: p.steps[k], rx: tr[2 * k] - tt[2 * k], ry: tr[2 * k + 1] - tt[2 * k + 1],
    sx: tr[2 * k], sy: tr[2 * k + 1], bx: tt[2 * k], by: tt[2 * k + 1], dist, cap, ratio: dist / cap,
  };
}
