// Cos and sin of every rail's angle, by step: shared by a world and all its
// clones (and every world built with the same rails), so predictions and robot
// trial flights stop paying for trig the first one already did.
//
// Values are computed with exactly the expression `World.placeRails` used
// (θ = phase + w·(step·dt)), so a world using the table steps bit for bit as
// one that doesn't. Memory is capped: blocks of BLOCK steps, at most `cap`
// blocks, the oldest dropped first.

/** Steps per block. */
export const EPH_BLOCK = 512;
/** Blocks kept per table: 32 × 512 steps covers a 100 s preview plus some
 *  robot flights; ≈ 0.8 KB per step for the arcade's 49 rails, ≈ 13 MB. */
export const EPH_CAP = 32;
/** Tables kept (one per distinct rail set; a scenario switch makes a new one). */
const TABLES = 4;

export class Ephemeris {
  readonly n: number;
  private phase: Float64Array;
  private w: Float64Array;
  private dt: number;
  private blocks = new Map<number, Float64Array>();
  private lastId = -1;
  private last: Float64Array | null = null;
  cap = EPH_CAP;
  /** Blocks computed (for tests and the bench). */
  fills = 0;

  constructor(phase: Float64Array, w: Float64Array, dt: number) {
    this.n = phase.length;
    this.phase = phase;
    this.w = w;
    this.dt = dt;
  }

  /** The block holding `step`: cos at [2·(n·(step % EPH_BLOCK) + j)], sin after it, for rail j. */
  block(step: number): Float64Array {
    const id = Math.floor(step / EPH_BLOCK);
    if (id === this.lastId && this.last) return this.last;
    let b = this.blocks.get(id);
    if (!b) {
      b = this.fill(id);
      if (this.blocks.size >= this.cap) {
        const oldest = this.blocks.keys().next().value as number;
        this.blocks.delete(oldest);
      }
      this.blocks.set(id, b);
    }
    this.lastId = id;
    this.last = b;
    return b;
  }

  private fill(id: number): Float64Array {
    this.fills++;
    const n = this.n, out = new Float64Array(EPH_BLOCK * n * 2);
    const s0 = id * EPH_BLOCK;
    for (let s = 0; s < EPH_BLOCK; s++) {
      const t = (s0 + s) * this.dt;
      const o = 2 * n * s;
      for (let j = 0; j < n; j++) {
        const th = this.phase[j] + this.w[j] * t;
        out[o + 2 * j] = Math.cos(th);
        out[o + 2 * j + 1] = Math.sin(th);
      }
    }
    return out;
  }
}

const tables = new Map<string, Ephemeris>();

/** The shared table for these rails (in this order), made on first use. */
export function ephemerisFor(phase: Float64Array, w: Float64Array, dt: number): Ephemeris {
  let key = `${dt}`;
  for (let j = 0; j < phase.length; j++) key += `|${phase[j]},${w[j]}`;
  let e = tables.get(key);
  if (!e) {
    e = new Ephemeris(phase, w, dt);
    if (tables.size >= TABLES) tables.delete(tables.keys().next().value as string);
    tables.set(key, e);
  }
  return e;
}
