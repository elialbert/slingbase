// Rail bodies follow a closed form of the step (world.ts, `Rail`), so where they
// will be needs no simulation.

import { predict, type Prediction } from './predict';
import type { World } from './world';

/**
 * Future positions of every massive body, sampled every `every` steps for
 * `steps` steps from now, as a Prediction (no events; `final` is `world`
 * itself and must not be stepped). Rails and pinned bodies are computed with
 * the engine's own arithmetic; if any massive body moves freely, all are
 * simulated as before.
 */
export function railFutures(world: World, steps: number, every: number): Prediction {
  const ms = world.massive;
  for (const k of ms) {
    const b = world.bodies[k];
    if (!b.pinned && !b.rail) return predict(world, [], steps, every, [], true);
  }
  const n = Math.floor(steps / every) + 1;
  const stepList = new Float64Array(n);
  const bufs = ms.map(() => new Float64Array(n * 2));
  // A body's host has a lower id, so it is earlier in `massive` and placed first.
  const slot = new Map<number, number>();
  ms.forEach((k, j) => slot.set(world.bodies[k].id, j));
  const dt = world.config.dt;
  for (let s = 0; s < n; s++) {
    const step = world.step + s * every;
    stepList[s] = step;
    const t = step * dt;
    for (let j = 0; j < ms.length; j++) {
      const b = world.bodies[ms[j]];
      const r = b.rail;
      const out = bufs[j];
      if (!r) { out[2 * s] = b.x; out[2 * s + 1] = b.y; continue; }
      const h = slot.get(r.host);
      const hx = h !== undefined ? bufs[h][2 * s] : 0, hy = h !== undefined ? bufs[h][2 * s + 1] : 0;
      const th = r.phase + r.w * t;
      out[2 * s] = hx + r.r * Math.cos(th);
      out[2 * s + 1] = hy + r.r * Math.sin(th);
    }
  }
  const tracks = new Map<number, Float64Array>();
  ms.forEach((k, j) => tracks.set(world.bodies[k].id, bufs[j]));
  return { steps: stepList, tracks, events: [], final: world };
}
