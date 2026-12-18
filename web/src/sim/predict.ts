import type { Input, SimEvent, World } from './world';
import { Forecast } from './forecast';

export interface Prediction {
  /** Step of each sample (evenly spaced). */
  steps: ArrayLike<number>;
  /** Per tracked id: interleaved x,y per sample. */
  tracks: Map<number, Float64Array>;
  events: SimEvent[];
  final: World;
}

/**
 * Runs the same step function on a reduced copy of `state` (massive bodies +
 * tracked ids) plus `extra` inputs, sampling tracked positions at the start and
 * every `every` steps. `state` is never mutated. Massless bodies don't pull, so
 * tracked bodies follow exactly what the full world would do. With `until`
 * (a ship id) it stops early, one sample after that ship docks or crashes.
 */
export function predict(state: World, extra: Input[], steps: number, every: number, track: number[], includeAllMassive = false, until = -1): Prediction {
  const f = new Forecast(state, extra, every, track, includeAllMassive, until, Math.floor(steps / Math.max(1, every)) + 1, false);
  f.extend(state.step + steps);
  return f.prediction();
}
