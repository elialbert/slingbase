// What both toys draw the same way: night sky, star, planets, and ribbons that follow a mover.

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

/** Midnight behind everything, with two layers of stars that drift as the view does. */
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

export function drawPlanet(g: G, v: View, x: number, y: number, radius: number, color: RGB, bands: boolean) {
  const r = Math.max(3.5, radius * v.scale), k = (r * 80) / 60;
  g.save();
  g.translate(v.sx(x), v.sy(y));
  g.rotate(Math.atan2(y, -x)); // to the star at the origin (screen y is down)
  g.drawImage(ball(color, bands), -k, -k, 2 * k, 2 * k);
  g.restore();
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
  n = 0;
  private head = 0;
  constructor(readonly cap: number) {
    this.x = new Float64Array(cap); this.y = new Float64Array(cap); this.v = new Float32Array(cap); this.at = new Float64Array(cap);
  }
  push(step: number, x: number, y: number, speed: number) {
    const i = this.head;
    this.x[i] = x; this.y[i] = y; this.v[i] = speed; this.at[i] = step;
    this.head = (i + 1) % this.cap;
    if (this.n < this.cap) this.n++;
  }
  /** Index of the k-th newest. */
  back(k: number) { return (this.head - 1 - k + 2 * this.cap) % this.cap; }
  clear() { this.n = 0; }
}

// Sapphire where it is slow, blazing white-cyan where it is fast.
const HEAT = Array.from({ length: 24 }, (_, i) => {
  const k = i / 23, mix = (a: number, b: number, c: number) => Math.round(k < 0.6 ? a + ((b - a) * k) / 0.6 : b + ((c - b) * (k - 0.6)) / 0.4);
  return `rgb(${mix(44, 70, 225)},${mix(84, 200, 252)},${mix(214, 255, 255)})`;
});
const heat = (speed: number) => HEAT[Math.max(0, Math.min(23, Math.round(((speed - 14) / 46) * 23)))];

const off = { x: 0, y: 0 };
export type Shift = (step: number, out: { x: number; y: number }) => void;

/** A tapering ribbon behind a mover at (x, y), brightest at its head. */
export function drawTrail(g: G, v: View, t: Trail, x: number, y: number, shift: Shift, width: number, alpha: number) {
  if (!t.n) return;
  g.globalCompositeOperation = 'lighter';
  g.lineCap = 'butt';
  g.lineJoin = 'round';
  const CH = 10;
  let px = v.sx(x), py = v.sy(y);
  for (let k = 0; k < t.n; k += CH) {
    const q = 1 - k / t.cap, i0 = t.back(k);
    g.strokeStyle = heat(t.v[i0]);
    g.beginPath();
    g.moveTo(px, py);
    for (let j = k; j < Math.min(t.n, k + CH); j++) {
      const i = t.back(j);
      shift(t.at[i], off);
      px = v.sx(t.x[i] + off.x); py = v.sy(t.y[i] + off.y);
      g.lineTo(px, py);
    }
    if (k < t.cap * 0.35) { g.globalAlpha = alpha * 0.16 * q; g.lineWidth = width * 3.4 * q; g.stroke(); }
    g.globalAlpha = alpha * q * q; g.lineWidth = Math.max(0.6, width * q); g.stroke();
  }
  g.globalAlpha = 1;
  g.globalCompositeOperation = 'source-over';
}
