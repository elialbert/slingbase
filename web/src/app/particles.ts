// Light for the game: soft glow sprites baked once and stamped with additive blending (never shadowBlur), and a
// fixed pool of particles in flat arrays, so sparks cost no allocations while playing.

import type { View } from './toyshell';

export const enum Glow { Gold, Cyan, Violet, Crimson, White, Blue, Amber, Mint, Sky, Peri, Rose }
export const RGB: [number, number, number][] = [[255, 200, 96], [110, 236, 255], [190, 150, 255], [255, 84, 72], [235, 245, 255], [86, 150, 255], [255, 140, 70], [120, 255, 190], [110, 170, 255], [168, 150, 255], [255, 150, 196]];

const sprites: HTMLCanvasElement[] = [];

function bake(size: number, paint: (g: CanvasRenderingContext2D) => void): HTMLCanvasElement {
  const c = document.createElement('canvas');
  c.width = c.height = size;
  paint(c.getContext('2d')!);
  return c;
}

export function glowSprite(k: Glow): HTMLCanvasElement {
  return (sprites[k] ??= bake(64, (g) => {
    const [r, gg, b] = RGB[k], f = g.createRadialGradient(32, 32, 0, 32, 32, 32);
    f.addColorStop(0, `rgba(${Math.min(255, r + 90)},${Math.min(255, gg + 90)},${Math.min(255, b + 90)},1)`);
    f.addColorStop(0.14, `rgba(${r},${gg},${b},0.75)`);
    f.addColorStop(0.42, `rgba(${r},${gg},${b},0.2)`);
    f.addColorStop(1, `rgba(${r},${gg},${b},0)`);
    g.fillStyle = f;
    g.fillRect(0, 0, 64, 64);
  }));
}

export { bake };

/** Stamps a glow of radius `r` css px at screen (x, y). Set `lighter` yourself, once for many. */
export function stamp(g: CanvasRenderingContext2D, k: Glow, x: number, y: number, r: number, a: number) {
  if (a <= 0.004 || r <= 0) return;
  g.globalAlpha = a > 1 ? 1 : a;
  g.drawImage(glowSprite(k), x - r, y - r, 2 * r, 2 * r);
}

const CAP = 512, RINGS = 24;
/** Finds what a particle is drawn to; false if it is gone. */
export type Locate = (id: number, out: { x: number; y: number }) => boolean;

export class Particles {
  private x = new Float64Array(CAP);
  private y = new Float64Array(CAP);
  private vx = new Float64Array(CAP);
  private vy = new Float64Array(CAP);
  private age = new Float32Array(CAP);
  private life = new Float32Array(CAP);
  private size = new Float32Array(CAP);
  private bow = new Float32Array(CAP);
  private hue = new Uint8Array(CAP);
  /** What it flies to, or NONE for free flight. */
  private to = new Int32Array(CAP);
  private next = 0;
  private rx = new Float64Array(RINGS);
  private ry = new Float64Array(RINGS);
  private rAge = new Float32Array(RINGS).fill(1);
  private rLife = new Float32Array(RINGS).fill(1);
  private r0 = new Float32Array(RINGS);
  private r1 = new Float32Array(RINGS);
  private rHue = new Uint8Array(RINGS);
  private rOn = new Int32Array(RINGS);
  private rNext = 0;
  private at = { x: 0, y: 0 };
  static readonly NONE = -1e6;

  constructor(private locate: Locate) {}

  private slot(x: number, y: number, vx: number, vy: number, life: number, size: number, hue: Glow): number {
    const i = this.next;
    this.next = (i + 1) % CAP;
    this.x[i] = x; this.y[i] = y; this.vx[i] = vx; this.vy[i] = vy;
    this.age[i] = 0; this.life[i] = life; this.size[i] = size; this.hue[i] = hue;
    this.to[i] = Particles.NONE; this.bow[i] = 0;
    return i;
  }

  /** A spark flying free, in world units and game seconds; `size` in css px. */
  spark(x: number, y: number, vx: number, vy: number, life: number, size: number, hue: Glow) { this.slot(x, y, vx, vy, life, size, hue); }

  /** A spark that leaves (x, y) drifting at (vx, vy) and is drawn into `to`, bowing sideways by `bow` of the way. */
  draw_in(x: number, y: number, vx: number, vy: number, to: number, life: number, size: number, hue: Glow, bow: number) {
    const i = this.slot(x, y, vx, vy, life, size, hue);
    this.to[i] = to; this.bow[i] = bow;
  }

  /** `n` sparks thrown along (dx, dy) ± spread, on top of (vx, vy). */
  jet(n: number, x: number, y: number, vx: number, vy: number, dx: number, dy: number, speed: number, spread: number, life: number, size: number, hue: Glow) {
    const a0 = Math.atan2(dy, dx);
    for (let k = 0; k < n; k++) {
      const a = a0 + (Math.random() - 0.5) * 2 * spread, v = speed * (0.35 + 0.65 * Math.random());
      this.slot(x, y, vx + Math.cos(a) * v, vy + Math.sin(a) * v, life * (0.5 + 0.5 * Math.random()), size * (0.6 + 0.6 * Math.random()), hue);
    }
  }

  /** A ring opening from r0 to r1 world units, riding on body `on` (or staying put). */
  ring(x: number, y: number, r0: number, r1: number, life: number, hue: Glow, on = Particles.NONE) {
    const i = this.rNext;
    this.rNext = (i + 1) % RINGS;
    this.rx[i] = x; this.ry[i] = y; this.r0[i] = r0; this.r1[i] = r1; this.rAge[i] = 0; this.rLife[i] = life; this.rHue[i] = hue; this.rOn[i] = on;
  }

  /** Draws everything, moved on by `dt` game seconds. */
  frame(g: CanvasRenderingContext2D, v: View, dt: number) {
    g.globalCompositeOperation = 'lighter';
    const at = this.at;
    for (let i = 0; i < CAP; i++) {
      if (this.age[i] >= this.life[i]) continue;
      this.age[i] += dt;
      const p = this.age[i] / this.life[i];
      if (p >= 1) continue;
      this.x[i] += this.vx[i] * dt; this.y[i] += this.vy[i] * dt;
      let x = this.x[i], y = this.y[i], a = (1 - p) * (1 - p), r = this.size[i] * (1 - 0.5 * p);
      if (this.to[i] !== Particles.NONE) {
        if (!this.locate(this.to[i], at)) { this.age[i] = this.life[i]; continue; }
        const q = p * p, side = this.bow[i] * Math.sin(Math.PI * q), ex = at.x - x, ey = at.y - y;
        x += ex * q - ey * side; y += ey * q + ex * side;
        a = 0.55 + 0.45 * q; r = this.size[i] * (p > 0.9 ? 1.7 : 1);
      }
      stamp(g, this.hue[i], v.sx(x), v.sy(y), r, a);
    }
    for (let i = 0; i < RINGS; i++) {
      if (this.rAge[i] >= this.rLife[i]) continue;
      this.rAge[i] += dt;
      const p = this.rAge[i] / this.rLife[i];
      if (p >= 1) continue;
      if (this.rOn[i] !== Particles.NONE && this.locate(this.rOn[i], at)) { this.rx[i] = at.x; this.ry[i] = at.y; }
      const q = 1 - (1 - p) * (1 - p), r = (this.r0[i] + (this.r1[i] - this.r0[i]) * q) * v.scale, [cr, cg, cb] = RGB[this.rHue[i]];
      g.strokeStyle = `rgb(${cr},${cg},${cb})`;
      g.beginPath();
      g.arc(v.sx(this.rx[i]), v.sy(this.ry[i]), r, 0, 2 * Math.PI);
      g.globalAlpha = 0.16 * (1 - p); g.lineWidth = 9 * (1 - p) + 2; g.stroke();
      g.globalAlpha = 0.8 * (1 - p); g.lineWidth = 1.5; g.stroke();
    }
    g.globalAlpha = 1;
    g.globalCompositeOperation = 'source-over';
  }

  /** Sparks alive (tests and the frame-rate script). */
  get live(): number { let n = 0; for (let i = 0; i < CAP; i++) if (this.age[i] < this.life[i]) n++; return n; }
}
