// The game's scenery and brushes: night sky and nebula, star, planets, dust rings, darts, and ribbons that follow a mover.

import { prng } from '../game/toysystem';
import { bake, Glow, stamp } from './particles';
import type { View } from './toyshell';

type G = CanvasRenderingContext2D;
type RGB = [number, number, number];
export const TAU = Math.PI * 2;

const TILE = 512;
let layers: HTMLCanvasElement[] | null = null;

function starTile(seed: number, n: number, big: number): HTMLCanvasElement {
  return bake(TILE, (g) => {
    const r = prng(seed);
    for (let i = 0; i < n; i++) {
      const s = 0.4 + r() * r() * big, x = 2 + r() * (TILE - 4), y = 2 + r() * (TILE - 4);
      g.fillStyle = `rgba(${200 + 55 * r()},${215 + 40 * r()},255,${0.12 + 0.5 * r()})`;
      g.beginPath(); g.arc(x, y, s, 0, TAU); g.fill();
    }
  });
}

let sky: { g: CanvasGradient; H: number } | null = null;
let nebula: HTMLCanvasElement | null = null;

/** Far gas: a few big soft clouds, painted once and stretched over the whole sky. Painted strong and drawn faint: stretched, the steps of a faint picture show as a grid. */
function nebulaWash(): HTMLCanvasElement {
  return bake(256, (g) => {
    const r = prng(77), tints: RGB[] = [[96, 62, 170], [28, 96, 140], [150, 58, 84], [40, 62, 150], [24, 110, 110]];
    g.globalCompositeOperation = 'lighter';
    for (let i = 0; i < 11; i++) {
      const x = 30 + 196 * r(), y = 30 + 196 * r(), R = 46 + 70 * r(), [cr, cg, cb] = tints[i % tints.length], a = 0.3 + 0.35 * r();
      const f = g.createRadialGradient(x, y, 0, x, y, R);
      f.addColorStop(0, `rgba(${cr},${cg},${cb},${a})`); f.addColorStop(0.5, `rgba(${cr},${cg},${cb},${a * 0.45})`); f.addColorStop(1, `rgba(${cr},${cg},${cb},0)`);
      g.fillStyle = f; g.fillRect(0, 0, 256, 256);
    }
  });
}

/** Midnight behind everything, a wash of nebula, and two layers of stars that drift as the view does. */
export function drawSky(g: G, v: View) {
  if (!sky || sky.H !== v.H) {
    const f = g.createLinearGradient(0, 0, 0, v.H);
    f.addColorStop(0, '#050712'); f.addColorStop(0.6, '#090d1e'); f.addColorStop(1, '#070a18');
    sky = { g: f, H: v.H };
  }
  g.globalCompositeOperation = 'source-over';
  g.globalAlpha = 1;
  g.fillStyle = sky.g;
  g.fillRect(0, 0, v.W, v.H);
  // One picture, a little bigger than the screen, sliding a touch as the view does.
  nebula ??= nebulaWash();
  const side = Math.max(v.W, v.H) * 1.3, slide = (a: number) => Math.max(-0.1, Math.min(0.1, (a * v.scale * 0.03) / side)) * side;
  g.globalAlpha = 0.36;
  g.drawImage(nebula, (v.W - side) / 2 - slide(v.cx), (v.H - side) / 2 + slide(v.cy), side, side);
  g.globalAlpha = 1;
  layers ??= [starTile(11, 130, 0.7), starTile(29, 45, 1.2)];
  layers.forEach((t, k) => {
    const p = k ? 0.12 : 0.05, wrap = (a: number) => ((a % TILE) + TILE) % TILE;
    const x0 = wrap(-v.cx * v.scale * p) - TILE, y0 = wrap(v.cy * v.scale * p) - TILE;
    for (let x = x0; x < v.W; x += TILE) for (let y = y0; y < v.H; y += TILE) g.drawImage(t, x, y);
  });
}

let rays: HTMLCanvasElement | null = null;

/** The star: a white-hot core in a corona that breathes, with long faint rays turning slowly through each other. */
export function drawStar(g: G, v: View, radius: number, corona: number, t: number) {
  const x = v.sx(0), y = v.sy(0), r = Math.max(5, radius * v.scale), R = corona * v.scale;
  rays ??= bake(512, (c) => {
    const q = prng(5);
    c.translate(256, 256);
    c.globalCompositeOperation = 'lighter';
    for (let i = 0; i < 46; i++) {
      const a = q() * TAU, w = 0.015 + 0.05 * q(), L = 110 + 145 * q(), f = c.createRadialGradient(0, 0, 10, 0, 0, L);
      f.addColorStop(0, 'rgba(255,190,100,0.16)'); f.addColorStop(1, 'rgba(255,140,60,0)');
      c.fillStyle = f;
      c.beginPath(); c.moveTo(0, 0); c.arc(0, 0, L, a - w, a + w); c.closePath(); c.fill();
    }
  });
  g.globalCompositeOperation = 'lighter';
  const br = 1 + 0.03 * Math.sin(t * 0.9) + 0.02 * Math.sin(t * 2.3);
  stamp(g, Glow.Amber, x, y, R * 1.25 * br, 0.5);
  stamp(g, Glow.Gold, x, y, r * 4.2 * (2 - br), 0.75);
  for (const s of [1, -1]) {
    g.save();
    g.translate(x, y); g.rotate(s * t * 0.025 + s);
    g.globalAlpha = 0.6;
    g.drawImage(rays, -R, -R, 2 * R, 2 * R);
    g.restore();
  }
  g.globalCompositeOperation = 'source-over';
  g.globalAlpha = 1;
  const f = g.createRadialGradient(x, y, 0, x, y, r);
  f.addColorStop(0, '#fffdf2'); f.addColorStop(0.55, '#ffe9b0'); f.addColorStop(1, '#ffb655');
  g.fillStyle = f;
  g.beginPath(); g.arc(x, y, r, 0, TAU); g.fill();
}

const balls = new Map<string, HTMLCanvasElement>();

/** A planet lit from the +x side: turned to face the star when it is drawn. */
function ball(c: RGB, bands: boolean): HTMLCanvasElement {
  const key = `${c}|${bands}`;
  let b = balls.get(key);
  if (!b) {
    b = bake(160, (g) => {
      const [r, gg, bl] = c, R = 60;
      g.translate(80, 80);
      // Thin air, brightest on the day side.
      const air = g.createRadialGradient(8, 0, R * 0.9, 4, 0, R * 1.3);
      air.addColorStop(0, `rgba(${r},${gg},${bl},0.55)`); air.addColorStop(1, `rgba(${r},${gg},${bl},0)`);
      g.fillStyle = air; g.fillRect(-80, -80, 160, 160);
      g.beginPath(); g.arc(0, 0, R, 0, TAU); g.clip();
      g.fillStyle = `rgb(${r * 0.5},${gg * 0.5},${bl * 0.55})`; g.fillRect(-80, -80, 160, 160);
      if (bands) for (let i = -5; i < 6; i++) { g.fillStyle = `rgba(${i % 2 ? 255 : 20},${i % 2 ? 235 : 20},${i % 2 ? 255 : 70},0.13)`; g.fillRect(i * 12 + 3, -80, 7, 160); }
      const day = g.createRadialGradient(R * 0.75, 0, 0, R * 0.55, 0, R * 1.35);
      day.addColorStop(0, `rgba(${Math.min(255, r + 80)},${Math.min(255, gg + 80)},${Math.min(255, bl + 60)},0.95)`);
      day.addColorStop(0.55, `rgba(${r},${gg},${bl},0.5)`); day.addColorStop(1, `rgba(${r},${gg},${bl},0)`);
      g.fillStyle = day; g.fillRect(-80, -80, 160, 160);
      const night = g.createLinearGradient(R * 0.5, 0, -R, 0);
      night.addColorStop(0, 'rgba(3,5,16,0)'); night.addColorStop(0.5, 'rgba(3,5,16,0.55)'); night.addColorStop(1, 'rgba(3,5,16,0.92)');
      g.fillStyle = night; g.fillRect(-80, -80, 160, 160);
    });
    balls.set(key, b);
  }
  return b;
}

/** Half of a tilted ring of light round a planet at screen (x, y): the far half goes under the ball, the near half over it. */
function ringHalf(g: G, x: number, y: number, r: number, c: RGB, near: boolean) {
  g.save();
  g.translate(x, y); g.rotate(-0.38);
  g.globalCompositeOperation = 'lighter';
  for (const [k, w, a] of [[1.62, 0.3, 0.5], [1.95, 0.16, 0.32], [2.2, 0.08, 0.2]]) {
    g.strokeStyle = `rgba(${Math.min(255, c[0] + 70)},${Math.min(255, c[1] + 70)},${Math.min(255, c[2] + 20)},${a * (near ? 1 : 0.55)})`;
    g.lineWidth = Math.max(0.8, r * w);
    g.beginPath(); g.ellipse(0, 0, r * k, r * k * 0.3, 0, near ? 0 : Math.PI, near ? Math.PI : TAU); g.stroke();
  }
  g.restore();
}

export function drawPlanet(g: G, v: View, x: number, y: number, radius: number, color: RGB, bands: boolean, ring = false) {
  const r = Math.max(3.5, radius * v.scale), k = (r * 80) / 60, sx = v.sx(x), sy = v.sy(y);
  if (ring) ringHalf(g, sx, sy, r, color, false);
  g.save();
  g.translate(sx, sy);
  g.rotate(Math.atan2(y, -x)); // to the star at the origin (screen y is down)
  g.drawImage(ball(color, bands), -k, -k, 2 * k, 2 * k);
  g.restore();
  if (ring) ringHalf(g, sx, sy, r, color, true);
}

/** A belt's dust, painted once: a soft band with streaks and specks. `R`: the world radius its edge stands for. */
export interface Dust { tex: HTMLCanvasElement; R: number }

export function dustRing(seed: number, inner: number, outer: number, [cr, cg, cb]: RGB): Dust {
  const S = 640, R = outer + 14, k = S / 2 / R;
  const tex = bake(S, (g) => {
    const r = prng(seed), mid = (inner + outer) / 2, half = (outer - inner) / 2 + 10;
    g.translate(S / 2, S / 2);
    const f = g.createRadialGradient(0, 0, (mid - half) * k, 0, 0, (mid + half) * k);
    f.addColorStop(0, `rgba(${cr},${cg},${cb},0)`); f.addColorStop(0.3, `rgba(${cr},${cg},${cb},0.05)`); f.addColorStop(0.5, `rgba(${cr},${cg},${cb},0.085)`);
    f.addColorStop(0.72, `rgba(${cr},${cg},${cb},0.04)`); f.addColorStop(1, `rgba(${cr},${cg},${cb},0)`);
    g.fillStyle = f;
    g.beginPath(); g.arc(0, 0, (mid + half) * k, 0, TAU); g.arc(0, 0, (mid - half) * k, 0, TAU, true); g.fill();
    g.lineCap = 'round';
    for (let i = 0; i < 520; i++) {
      const rad = mid + half * 0.9 * (r() + r() - 1), a = r() * TAU;
      g.strokeStyle = `rgba(${cr},${cg},${cb},${0.02 + 0.075 * r()})`; g.lineWidth = 0.5 + 1.6 * r();
      g.beginPath(); g.arc(0, 0, rad * k, a, a + 0.02 + 0.14 * r()); g.stroke();
    }
    for (let i = 0; i < 300; i++) {
      const rad = (mid + half * (r() + r() - 1)) * k, a = r() * TAU;
      g.fillStyle = `rgba(${Math.min(255, cr + 40)},${Math.min(255, cg + 40)},${Math.min(255, cb + 40)},${0.08 + 0.3 * r() * r()})`;
      g.beginPath(); g.arc(rad * Math.cos(a), rad * Math.sin(a), 0.4 + 0.8 * r(), 0, TAU); g.fill();
    }
  });
  return { tex, R };
}

/** A dust ring round the star, turned by `angle` (the way the planets go). One drawImage. */
export function drawDust(g: G, v: View, d: Dust, angle: number, alpha: number) {
  const k = d.R * v.scale;
  g.save();
  g.translate(v.sx(0), v.sy(0)); g.rotate(-angle);
  g.globalAlpha = alpha;
  g.drawImage(d.tex, -k, -k, 2 * k, 2 * k);
  g.restore();
  g.globalAlpha = 1;
}

let flare: HTMLCanvasElement | null = null;

/** A four-point glint, as off a facet. Additive; set `lighter` yourself. */
export function glint(g: G, x: number, y: number, r: number, a: number) {
  if (a <= 0.01) return;
  flare ??= bake(64, (c) => {
    c.translate(32, 32);
    c.globalCompositeOperation = 'lighter';
    for (const turn of [0, Math.PI / 2]) {
      c.save(); c.rotate(turn);
      const f = c.createLinearGradient(-32, 0, 32, 0);
      f.addColorStop(0, 'rgba(255,255,255,0)'); f.addColorStop(0.5, 'rgba(255,255,255,0.95)'); f.addColorStop(1, 'rgba(255,255,255,0)');
      c.fillStyle = f;
      c.beginPath(); c.moveTo(-32, 0); c.quadraticCurveTo(0, -2.2, 32, 0); c.quadraticCurveTo(0, 2.2, -32, 0); c.fill();
      c.restore();
    }
  });
  g.globalAlpha = a > 1 ? 1 : a;
  g.drawImage(flare, x - r, y - r, 2 * r, 2 * r);
}

/** Adds a dart to the path: a chevron at (x, y) pointing along `ang` (screen radians). */
export function dart(g: G, x: number, y: number, ang: number, len: number, wid: number) {
  const c = Math.cos(ang), s = Math.sin(ang);
  g.moveTo(x + c * len, y + s * len);
  g.lineTo(x - c * len * 0.75 - s * wid, y - s * len * 0.75 + c * wid);
  g.lineTo(x - c * len * 0.3, y - s * len * 0.3);
  g.lineTo(x - c * len * 0.75 + s * wid, y - s * len * 0.75 - c * wid);
  g.closePath();
}

/** A faint line round the star: a planet's track, or a soft band of dust. */
export function drawTrack(g: G, v: View, r: number, width: number, style: string) {
  g.strokeStyle = style;
  g.lineWidth = width;
  g.beginPath(); g.arc(v.sx(0), v.sy(0), r * v.scale, 0, TAU); g.stroke();
}

/** Where something has been: the last N places, every few steps, in fixed arrays. */
export class Trail {
  readonly x: Float64Array;
  readonly y: Float64Array;
  readonly v: Float32Array;
  readonly at: Float64Array;
  /** How full the hold was, 0..1. */
  readonly load: Float32Array;
  n = 0;
  private head = 0;
  constructor(readonly cap: number) {
    this.x = new Float64Array(cap); this.y = new Float64Array(cap); this.v = new Float32Array(cap); this.at = new Float64Array(cap); this.load = new Float32Array(cap);
  }
  push(step: number, x: number, y: number, speed: number, load = 0) {
    const i = this.head;
    this.x[i] = x; this.y[i] = y; this.v[i] = speed; this.at[i] = step; this.load[i] = load;
    this.head = (i + 1) % this.cap;
    if (this.n < this.cap) this.n++;
  }
  /** Index of the k-th newest. */
  back(k: number) { return (this.head - 1 - k + 2 * this.cap) % this.cap; }
  clear() { this.n = 0; }
}

/** A wake's colours by how full the hold was: the probe's own hue, deep when empty, through white-hot to molten gold when full. */
export function wake(cool: RGB, full: RGB = [255, 176, 48]): string[] {
  const deep: RGB = [cool[0] * 0.4 + 16, cool[1] * 0.45 + 30, cool[2] * 0.6 + 80];
  const stops: [number, RGB][] = [[0, deep], [0.3, cool], [0.58, [255, 236, 190]], [1, full]];
  return Array.from({ length: 16 }, (_, i) => {
    const k = Math.min(1, (i / 15) * 1.1);
    let n = 1;
    while (n < stops.length - 1 && stops[n][0] < k) n++;
    const [k0, a] = stops[n - 1], [k1, b] = stops[n], e = (k - k0) / (k1 - k0);
    return `rgb(${Math.round(a[0] + (b[0] - a[0]) * e)},${Math.round(a[1] + (b[1] - a[1]) * e)},${Math.round(a[2] + (b[2] - a[2]) * e)})`;
  });
}

const off = { x: 0, y: 0 };
export type Shift = (step: number, out: { x: number; y: number }) => void;

/** A tapering ribbon behind a mover at (x, y), brightest at its head and where it was fast, coloured from `hues` by its load. */
export function drawTrail(g: G, v: View, t: Trail, x: number, y: number, shift: Shift, width: number, alpha: number, hues: string[]) {
  if (!t.n) return;
  g.globalCompositeOperation = 'lighter';
  g.lineCap = 'butt';
  g.lineJoin = 'round';
  const CH = 10;
  let px = v.sx(x), py = v.sy(y);
  for (let k = 0; k < t.n; k += CH) {
    const q = 1 - k / t.cap, i0 = t.back(k);
    const fast = 0.62 + 0.38 * Math.max(0, Math.min(1, (t.v[i0] - 14) / 46));
    g.strokeStyle = hues[Math.max(0, Math.min(hues.length - 1, Math.round(t.load[i0] * (hues.length - 1))))];
    g.beginPath();
    g.moveTo(px, py);
    for (let j = k; j < Math.min(t.n, k + CH); j++) {
      const i = t.back(j);
      shift(t.at[i], off);
      px = v.sx(t.x[i] + off.x); py = v.sy(t.y[i] + off.y);
      g.lineTo(px, py);
    }
    if (k < t.cap * 0.35) { g.globalAlpha = alpha * 0.11 * q * fast * (1 + 0.6 * t.load[i0]); g.lineWidth = width * 3 * q * (1 + 0.4 * t.load[i0]); g.stroke(); }
    g.globalAlpha = alpha * q * q * fast; g.lineWidth = Math.max(0.6, width * q); g.stroke();
  }
  g.globalAlpha = 1;
  g.globalCompositeOperation = 'source-over';
}
