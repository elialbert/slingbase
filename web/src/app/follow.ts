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
  /** The step `f` runs to (its horizon when it was made). */
  private fTarget = 0;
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
   * `local`: fill on this thread even with a runner. `finish` (the aim path): a new key doesn't throw
   * away the forecast under way; it runs to the end and shows, then the next starts from the latest
   * key. The path shown is always whole, at most one behind the finger, instead of restarting on
   * every move: on a slow phone a restarted path never got as far as a far target while the finger moved.
   */
  update(world: World, key: string, horizon: number, make: () => Forecast, more: () => boolean = () => true, local = false, finish = false): Prediction | null {
    this.lastSteps = 0;
    const r = !local && this.runner?.ok ? this.runner : null;
    if (finish && !r && this.f && key !== this.key && this.f.matches(world)) {
      // Finish the one under way first (if its key's path isn't shown yet).
      const old = this.f;
      old.dropBefore(world.step);
      while (!old.stopped && old.head < this.fTarget) {
        this.lastSteps += old.extend(this.fTarget, SLICE);
        if (!more()) break;
      }
      if (!old.stopped && old.head < this.fTarget) return this.show(old, false);
      this.show(old, true);
      if (!more()) return this.shown;
    }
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
      this.fTarget = world.step + horizon;
      this.restarts++;
    }
    const f = this.f;
    f.dropBefore(world.step);
    const target = world.step + horizon;
    this.fTarget = target;
    while (!f.stopped && f.head < target) {
      this.lastSteps += f.extend(target, SLICE);
      if (!more()) break;
    }
    return this.show(f, f.stopped || f.head >= target);
  }

  /** Shows `f` once it is done or longer than the path shown (or nothing is). */
  private show(f: Forecast, complete: boolean): Prediction | null {
    if (this.shownFrom !== f && (complete || !this.shown || f.length >= this.shown.steps.length)) this.shownFrom = f;
    if (this.shownFrom === f && (this.shownVersion !== f.version || this.shown !== f.prediction())) {
      this.shown = f.prediction();
      this.shownVersion = f.version;
      this.version++;
    }
    return this.shown;
  }
}
