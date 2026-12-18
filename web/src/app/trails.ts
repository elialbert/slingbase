// Past trails. Every trailed body is sampled at the same steps (multiples of
// `every`), so any trail can be re-expressed in any reference frame by
// looking up the frame body's position at the same step.

export class Ring {
  /** x,y pairs. */
  buf: Float64Array;
  /** Step of the oldest sample, and count. */
  first = 0;
  count = 0;
  start = 0; // ring index of oldest
  constructor(public cap: number, public every: number) {
    this.buf = new Float64Array(cap * 2);
  }
  push(step: number, x: number, y: number) {
    if (this.count && step !== this.first + this.count * this.every) {
      // Gap (spawn, rewind past the buffer): restart.
      this.count = 0;
    }
    if (this.count === 0) { this.first = step; this.start = 0; }
    if (this.count < this.cap) {
      const i = (this.start + this.count) % this.cap;
      this.buf[2 * i] = x; this.buf[2 * i + 1] = y;
      this.count++;
    } else {
      this.buf[2 * this.start] = x; this.buf[2 * this.start + 1] = y;
      this.start = (this.start + 1) % this.cap;
      this.first += this.every;
    }
  }
  /** Drop samples after `step`. */
  truncate(step: number) {
    if (!this.count) return;
    const last = this.first + (this.count - 1) * this.every;
    if (last <= step) return;
    const keep = Math.floor((step - this.first) / this.every) + 1;
    this.count = Math.max(0, Math.min(this.count, keep));
  }
  /** k-th sample (0 = oldest). */
  x(k: number) { return this.buf[2 * ((this.start + k) % this.cap)]; }
  y(k: number) { return this.buf[2 * ((this.start + k) % this.cap) + 1]; }
  stepAt(k: number) { return this.first + k * this.every; }
  /** Index of the sample at `step`, or -1. */
  indexOf(step: number): number {
    const k = (step - this.first) / this.every;
    return k >= 0 && k < this.count && Number.isInteger(k) ? k : -1;
  }
}

export class Trails {
  rings = new Map<number, Ring>();
  constructor(public every = 6, public cap = 2400) {}
  record(step: number, id: number, x: number, y: number) {
    if (step % this.every !== 0) return;
    let r = this.rings.get(id);
    if (!r) { r = new Ring(this.cap, this.every); this.rings.set(id, r); }
    r.push(step, x, y);
  }
  truncate(step: number) {
    for (const r of this.rings.values()) r.truncate(step);
  }
  clear() { this.rings.clear(); }
}
