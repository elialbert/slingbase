import type { Input, SimEvent, World } from './world';

export interface Prediction {
  /** Step of each sample. */
  steps: number[];
  /** Per tracked id: interleaved x,y per sample. */
  tracks: Map<number, Float64Array>;
  events: SimEvent[];
  final: World;
}

/**
 * Runs the same step function on a reduced copy of `state` (massive bodies +
 * tracked ids) plus `extra` inputs, sampling tracked positions at the start and
 * every `every` steps. `state` is never mutated. Massless bodies don't pull, so
 * tracked bodies follow exactly what the full world would do.
 */
export function predict(state: World, extra: Input[], steps: number, every: number, track: number[], includeAllMassive = false): Prediction {
  const w = state.reduced(track);
  for (const i of extra) {
    if (i.kind !== 'spawn' && !w.body(i.kind === 'base' ? i.body : i.ship)) continue;
    w.schedule(i);
  }
  const ids = includeAllMassive ? [...new Set([...track, ...w.massive.map((i) => w.bodies[i].id)])] : track.slice();
  const n = Math.floor(steps / every) + 1;
  const bufs = ids.map(() => new Float64Array(n * 2));
  const stepList: number[] = [];
  let k = 0;
  const sample = () => {
    stepList.push(w.step);
    for (let t = 0; t < ids.length; t++) {
      const b = w.body(ids[t]);
      if (b) {
        bufs[t][2 * k] = b.x;
        bufs[t][2 * k + 1] = b.y;
      }
    }
    k++;
  };
  const events: SimEvent[] = [];
  sample();
  for (let s = 1; s <= steps; s++) {
    w.stepOnce(events);
    if (s % every === 0) sample();
  }
  const tracks = new Map<number, Float64Array>();
  ids.forEach((id, t) => tracks.set(id, bufs[t]));
  return { steps: stepList, tracks, events, final: w };
}
