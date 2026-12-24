import { World, type Input, type SimEvent, type WorldSnapshot } from './world';
import type { Prediction } from './predict';

/**
 * A prediction that can grow: it keeps its working world (a reduced clone, as
 * in `predict`) and steps it on as far as asked, a slice at a time, sampling
 * tracked positions every `every` steps from its start. Samples, events and the
 * first tracked body's per-step state from before a given step can be
 * dropped, so a path that follows the real world forward costs only the steps
 * that passed, not the whole horizon again.
 *
 * Determinism makes this exact: what it holds for steps ≥ s is bit for bit
 * what a fresh `predict` made at s would hold (on the same sample grid), as
 * long as the real world has done nothing the working world didn't foresee.
 * `matches` checks that: the first tracked body's position, velocity and fuel
 * against what the working world had at that step, and the real world's
 * pending inputs for it against those known at the start.
 */
/** A Forecast as plain data (see `Forecast.toData`). */
export interface ForecastData {
  w: WorldSnapshot; start: number; every: number; ids: number[]; until: number;
  stopped: boolean; hit: boolean; stepBuf: Float64Array; bufs: Float64Array[]; k0: number; kn: number;
  evs: SimEvent[]; evAt: number[]; e0: number; rec: Float64Array; recBase: number; recLen: number;
  pendingSteps: number[]; version: number; tag: unknown;
}

export class Forecast {
  /** The working world: steps ahead of the real one, never shared. */
  readonly w: World;
  readonly start: number;
  readonly every: number;
  readonly ids: number[];
  readonly until: number;
  /** `until` docked or crashed and a sample was taken after it: no more steps. */
  stopped = false;
  private hit = false;

  // Samples: kept in [k0, kn) of growing buffers.
  private stepBuf: Float64Array;
  private bufs: Float64Array[];
  private k0 = 0;
  private kn = 0;
  // Events, with the step the working world reached when each was emitted.
  private evs: SimEvent[] = [];
  private evAt: number[] = [];
  private e0 = 0;
  // Per-step state (x, y, vx, vy, fuel) of ids[0], for steps [recBase, w.step].
  private rec: Float64Array;
  private recBase: number;
  private recLen = 0;
  /** Steps of the real world's pending inputs for ids[0] when this was made. */
  private pendingSteps: number[];
  private cached: Prediction | null = null;
  /** Bumps whenever the visible result changes. */
  version = 0;
  /**
   * Rules that sit on the engine and act through its inputs (a game's, not the engine's): called after every
   * step with the working world, to schedule what the real rules would. It must be a pure function of that
   * world and of `tag`. A function can't go to a worker, so `tag` (plain data) goes instead, and whoever
   * takes the forecast over makes `after` from it again.
   */
  after: ((w: World) => void) | null = null;
  tag: unknown = null;

  constructor(state: World, extra: Input[], every: number, track: number[], includeAllMassive = false, until = -1, capacity = 64, record = true) {
    const w = state.reduced(track);
    for (const i of extra) {
      if (i.kind !== 'spawn' && !w.body(i.kind === 'base' ? i.body : i.ship)) continue;
      w.schedule(i);
    }
    this.w = w;
    this.start = w.step;
    this.every = Math.max(1, every);
    this.until = until;
    this.ids = includeAllMassive ? [...new Set([...track, ...w.massive.map((i) => w.bodies[i].id)])] : track.slice();
    const cap = Math.max(2, capacity);
    this.stepBuf = new Float64Array(cap);
    this.bufs = this.ids.map(() => new Float64Array(cap * 2));
    this.rec = new Float64Array(record && track.length ? 5 * 256 : 0);
    this.recBase = w.step;
    const lead = track[0];
    this.pendingSteps = [];
    for (const p of state.pending) if (p.kind !== 'spawn' && (p.kind === 'base' ? p.body : p.ship) === lead) this.pendingSteps.push(p.step);
    this.record();
    this.sample();
  }

  /**
   * Everything this forecast holds, as plain data for postMessage: a worker
   * can take it, extend it, and send it back (`fromData`), and it goes on
   * exactly as if it had been extended here. The data shares this forecast's
   * buffers; don't use the forecast after sending it.
   */
  toData(): ForecastData {
    return {
      w: this.w.snapshot(), start: this.start, every: this.every, ids: this.ids, until: this.until,
      stopped: this.stopped, hit: this.hit, stepBuf: this.stepBuf, bufs: this.bufs, k0: this.k0, kn: this.kn,
      evs: this.evs, evAt: this.evAt, e0: this.e0, rec: this.rec, recBase: this.recBase, recLen: this.recLen,
      pendingSteps: this.pendingSteps, version: this.version, tag: this.tag,
    };
  }

  /** A forecast from `toData()` data (taken over, not copied). */
  static fromData(d: ForecastData): Forecast {
    const f = Object.create(Forecast.prototype) as Forecast;
    Object.assign(f, { ...d, w: World.fromSnapshot(d.w), cached: null, after: null });
    return f;
  }

  /** The working world's step: everything up to here is known. */
  get head(): number { return this.w.step; }

  /**
   * Steps on toward `target` (a step number), at most `maxSteps` steps.
   * Returns the steps taken.
   */
  extend(target: number, maxSteps = Infinity): number {
    const w = this.w;
    let n = 0;
    while (!this.stopped && w.step < target && n < maxSteps) {
      const before = this.evs.length;
      w.stepOnce(this.evs);
      this.after?.(w);
      n++;
      for (let e = before; e < this.evs.length; e++) {
        this.evAt.push(w.step);
        if (this.until >= 0 && !this.hit) {
          const ev = this.evs[e];
          if ((ev.type === 'docked' && ev.ship === this.until) || (ev.type === 'collision' && ev.body === this.until)) this.hit = true;
        }
      }
      this.record();
      if ((w.step - this.start) % this.every === 0) {
        this.sample();
        if (this.hit) this.stopped = true;
      }
    }
    if (n > 0) { this.cached = null; this.version++; }
    return n;
  }

  /**
   * Forgets samples before `step`, events emitted while stepping to `step` or
   * earlier, and per-step state before it.
   */
  dropBefore(step: number) {
    let k = this.k0;
    while (k < this.kn && this.stepBuf[k] < step) k++;
    let e = this.e0;
    while (e < this.evs.length && this.evAt[e] <= step) e++;
    if (k !== this.k0 || e !== this.e0) { this.cached = null; this.version++; }
    this.k0 = k;
    this.e0 = e;
    if (e > 1024 && e * 2 > this.evs.length) {
      this.evs = this.evs.slice(e);
      this.evAt = this.evAt.slice(e);
      this.e0 = 0;
    }
    const drop = Math.min(this.recLen, Math.max(0, step - this.recBase));
    if (drop > 0) {
      this.rec.copyWithin(0, 5 * drop, 5 * this.recLen);
      this.recBase += drop;
      this.recLen -= drop;
    }
  }

  /**
   * Whether the real world, at its current step, is still on this forecast: the
   * first tracked body is where (and as fast, and as fuelled as) the working
   * world had it, and nothing new is scheduled for it. False if the forecast
   * has already dropped or not yet reached that step.
   */
  matches(real: World): boolean {
    const s = real.step;
    if (s < this.recBase || s >= this.recBase + this.recLen) return false;
    const b = real.body(this.ids[0]);
    if (!b) return false;
    const r = this.rec, o = 5 * (s - this.recBase);
    if (r[o] !== b.x || r[o + 1] !== b.y || r[o + 2] !== b.vx || r[o + 3] !== b.vy || !(r[o + 4] === b.fuel || (r[o + 4] !== r[o + 4] && b.fuel !== b.fuel))) return false;
    let i = 0;
    for (const p of real.pending) {
      if (p.kind === 'spawn' || (p.kind === 'base' ? p.body : p.ship) !== this.ids[0]) continue;
      while (i < this.pendingSteps.length && this.pendingSteps[i] < s) i++;
      if (i >= this.pendingSteps.length || this.pendingSteps[i] !== p.step) return false;
      i++;
    }
    while (i < this.pendingSteps.length && this.pendingSteps[i] < s) i++;
    return i === this.pendingSteps.length;
  }

  /** Sample count held. */
  get length(): number { return this.kn - this.k0; }

  /** The held samples and events as a Prediction (views; valid until the next extend/drop). */
  prediction(): Prediction {
    if (this.cached) return this.cached;
    const tracks = new Map<number, Float64Array>();
    this.ids.forEach((id, t) => tracks.set(id, this.bufs[t].subarray(2 * this.k0, 2 * this.kn)));
    const events = this.e0 === 0 ? this.evs.slice() : this.evs.slice(this.e0);
    this.cached = { steps: this.stepBuf.subarray(this.k0, this.kn), tracks, events, final: this.w };
    return this.cached;
  }

  private sample() {
    if (this.kn === this.stepBuf.length) this.compact();
    const w = this.w, k = this.kn++;
    this.stepBuf[k] = w.step;
    for (let t = 0; t < this.ids.length; t++) {
      const b = w.body(this.ids[t]);
      if (b) {
        this.bufs[t][2 * k] = b.x;
        this.bufs[t][2 * k + 1] = b.y;
      }
    }
  }

  /** Full: moves the held samples to the front, into buffers twice the size if they're over half full. */
  private compact() {
    const k0 = this.k0, kn = this.kn, cap = this.stepBuf.length;
    const size = (kn - k0) * 2 > cap ? cap * 2 : cap;
    const move = (a: Float64Array, width: number): Float64Array => {
      if (size === cap) { a.copyWithin(0, k0 * width, kn * width); return a; }
      const out = new Float64Array(size * width);
      out.set(a.subarray(k0 * width, kn * width));
      return out;
    };
    this.stepBuf = move(this.stepBuf, 1);
    this.bufs = this.bufs.map((b) => move(b, 2));
    this.k0 = 0;
    this.kn = kn - k0;
  }

  private record() {
    if (!this.rec.length) return;
    const b = this.w.body(this.ids[0]);
    if (5 * (this.recLen + 1) > this.rec.length) {
      const n = new Float64Array(this.rec.length * 2);
      n.set(this.rec.subarray(0, 5 * this.recLen));
      this.rec = n;
    }
    const o = 5 * this.recLen++;
    const r = this.rec;
    if (b) { r[o] = b.x; r[o + 1] = b.y; r[o + 2] = b.vx; r[o + 3] = b.vy; r[o + 4] = b.fuel; }
    else { r[o] = r[o + 1] = r[o + 2] = r[o + 3] = r[o + 4] = NaN; }
  }
}

/** Buffers in forecast data that can move between threads (postMessage transfer list) instead of being copied. */
export function forecastBuffers(d: ForecastData): ArrayBuffer[] {
  const out = new Set<ArrayBuffer>();
  for (const a of [d.stepBuf, d.rec, d.w.acc, d.w.startX, d.w.startY, ...d.bufs]) out.add(a.buffer as ArrayBuffer);
  return [...out];
}
