// A preview path that follows the real world forward. Each frame it drops what
// has passed and steps its forecast on by what the real world just did, a few
// steps, instead of predicting the whole horizon again. It starts over only
// when its key changes (selection, target, session revision, ...) or the real
// world leaves the forecast (an input it didn't know about). A new forecast
// fills in budgeted slices; until it is longer than the one shown, the old one
// stays up.
//
// With a runner (src/app/runner.ts) a new forecast is filled in a worker
// instead: it goes out whole, the old path stays up meanwhile, and once it
// comes back it is followed here as before.

import { Forecast } from '../sim/forecast';
import type { Prediction } from '../sim/predict';
import type { World } from '../sim/world';
import type { ForecastRunner } from './runner';

/** Steps past the horizon a worker is asked for, so the world can move on while it works. */
const LEAD = 240;

/** Steps per slice between budget checks. */
const SLICE = 64;

export class Follower {
  private f: Forecast | null = null;
  private key = '';
  /** Shown result; may belong to an older forecast while a new one fills. */
  shown: Prediction | null = null;
  /** Bumps when `shown` changes. */
  version = 0;
  private shownFrom: Forecast | null = null;
  private shownVersion = -1;
  /** Engine steps run in the last `update` (work counter, for tests and the perf overlay). */
  lastSteps = 0;
  /** Forecasts started (full recomputes). */
  restarts = 0;
  /** Key of the forecast out in the worker (null: none). */
  private awaiting: string | null = null;
  private seq = 0;

  /** `runner`: fill new forecasts in a worker, on `channel`. */
  constructor(private runner: ForecastRunner | null = null, private channel = '') {}

  /** The forecast being followed, if any. */
  get forecast(): Forecast | null { return this.f; }

  clear() {
    this.f = null;
    this.key = '';
    if (this.awaiting !== null) { this.runner?.cancel(this.channel); this.awaiting = null; }
    if (this.shown) { this.shown = null; this.version++; }
    this.shownFrom = null;
  }

  /**
   * Brings the path up to `world.step + horizon`. `make` builds a fresh forecast
   * from the real world; `more` says whether there is budget for another slice.
   * Returns the path to show.
   */
  /**
   * `local`: fill on this thread even with a runner. `fresh`: show a new forecast at once, however
   * short, instead of keeping the old path up until the new one is longer (the aim path: it should
   * follow the finger, not lag behind it).
   */
  update(world: World, key: string, horizon: number, make: () => Forecast, more: () => boolean = () => true, local = false, fresh = false): Prediction | null {
    this.lastSteps = 0;
    const r = !local && this.runner?.ok ? this.runner : null;
    if (!this.f || key !== this.key || !this.f.matches(world)) {
      if (r) {
        // Off to the worker, unless the one out there is for this key already.
        if (this.awaiting !== key) {
          const f = make();
          const seq = ++this.seq;
          this.awaiting = key;
          this.restarts++;
          r.run(this.channel, f, world.step + horizon + LEAD, (back) => {
            if (seq !== this.seq) return;
            this.awaiting = null;
            this.f = back;
            this.key = key;
          });
        }
        this.f = null;
        return this.shown;
      }
      if (this.awaiting !== null) { this.runner?.cancel(this.channel); this.awaiting = null; this.seq++; }
      this.f = make();
      this.key = key;
      this.restarts++;
    }
    const f = this.f;
    f.dropBefore(world.step);
    const target = world.step + horizon;
    while (!f.stopped && f.head < target) {
      this.lastSteps += f.extend(target, SLICE);
      if (!more()) break;
    }
    const complete = f.stopped || f.head >= target;
    // The new forecast takes over once it is done or longer than the old path.
    if (this.shownFrom !== f && (fresh || complete || !this.shown || f.length >= this.shown.steps.length)) this.shownFrom = f;
    if (this.shownFrom === f && (this.shownVersion !== f.version || this.shown !== f.prediction())) {
      this.shown = f.prediction();
      this.shownVersion = f.version;
      this.version++;
    }
    return this.shown;
  }
}
