// Web Worker (docs/performance-plan.md, Phase 4): extends forecasts off the
// main thread. A forecast arrives as `Forecast.toData()` data with a target
// step, is stepped there, and goes back the same way; the main thread then
// follows it forward a few steps a frame as usual. Stepping a forecast here or
// there gives the same bits (test/forecast.test.ts). See src/app/runner.ts.

import { gateHook, type GateTag } from '../game/cycler';
import { Forecast, forecastBuffers } from '../sim/forecast';
import type { ForecastDone, ForecastJob } from './runner';

const ctx = self as unknown as { onmessage: ((e: MessageEvent<ForecastJob>) => void) | null; postMessage(m: ForecastDone, t: Transferable[]): void };
ctx.onmessage = (e) => {
  const t0 = performance.now();
  const f = Forecast.fromData(e.data.data);
  // Cycler's sling gates: the same rule the game runs after each step (game/cycler.ts).
  if (f.tag) f.after = gateHook(f.tag as GateTag);
  const steps = f.extend(e.data.target);
  const data = f.toData();
  ctx.postMessage({ id: e.data.id, data, ms: performance.now() - t0, steps }, forecastBuffers(data));
};
