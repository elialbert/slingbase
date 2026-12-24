// Canvas2D renderer. Everything is drawn in "view" coordinates: world
// position minus the (blended) frame origin at the same step, then scaled.

import { TripDesk } from './tripdesk';
import { hill, elements } from '../sim/kepler';
import { AttachMode, Kind, type Body } from '../sim/world';
import type { Prediction } from '../sim/predict';
import type { App, Readout } from './app';
import { STEPS_PER_SEC } from './app';
import { fmtEta } from './fmt';
import { ARCADE_LOOK as L, type RGB, type Tier } from './arcadelook';
import { bandColor, bandStartSec, lapSec, pathAt, railAt, secFrom, shiftBand, streakBodies, timeColor, type StreakBody } from './shift';

// Colour strings are made per draw call, thousands a frame: memoised, with alpha to 1/1000.
const cssMemo = new Map<number, string>();
const css = (c: RGB, a = 1): string => {
  const r = Math.round(c[0] * 255), g = Math.round(c[1] * 255), b = Math.round(c[2] * 255), q = Math.round(Math.min(1, Math.max(0, a)) * 1000);
  const key = ((r * 256 + g) * 256 + b) * 1001 + q;
  let s = cssMemo.get(key);
  if (s === undefined) {
    if (cssMemo.size > 8192) cssMemo.clear();
    s = `rgba(${r},${g},${b},${q / 1000})`;
    cssMemo.set(key, s);
  }
  return s;
};

/** A soft round glow (radial fade from `c` at `a0` to clear), drawn once into a sprite and stamped with drawImage. */
const glowMemo = new Map<string, HTMLCanvasElement>();
function glowSprite(c: RGB, inner: number): HTMLCanvasElement {
  const key = `${c.join()}:${inner}`;
  let s = glowMemo.get(key);
  if (!s) {
    s = document.createElement('canvas');
    s.width = s.height = 128;
    const g = s.getContext('2d')!;
    const gr = g.createRadialGradient(64, 64, 64 * inner, 64, 64, 64);
    gr.addColorStop(0, css(c, 1));
    gr.addColorStop(1, css(c, 0));
    g.fillStyle = gr;
    g.beginPath(); g.arc(64, 64, 64, 0, Math.PI * 2); g.fill();
    glowMemo.set(key, s);
  }
  return s;
}
const mix = (a: RGB, b: RGB, t: number): RGB => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];
/** Fade steps of a dotted path (one fill each). */
const DOT_BANDS = 16;
/** Starfield: tints, and brightness steps (one fill per tint and step). */
const STAR_TINTS: RGB[] = [[1, 0.85, 0.7], [0.75, 0.85, 1], [1, 1, 1]];
const STAR_BINS = 24;
/** Ore steps for small rocks' colour (one fill each). */
const ROCK_ORE_STEPS = 8;
/** Most fade chunks in a trail, and screen px per chunk below that. */
const TRAIL_CHUNKS = 24;
const TRAIL_CHUNK_PX = 24;
/** Adaptive resolution: frames slower than this (median) lower the pixel ratio by a step, down to the floor. */
const SLOW_FRAME_MS = 22;
const DPR_STEP = 0.25;
const DPR_MIN = 1;
const WHITE: RGB = [1, 1, 1];
const BLACK: RGB = [0, 0, 0];
const GOLD: RGB = [1, 0.78, 0.35];
const RED: RGB = [1, 0.36, 0.33];
const GREEN: RGB = [0.45, 1, 0.66];
const AMBER: RGB = [1, 0.66, 0.25];
const CYAN: RGB = [0.55, 0.92, 1];

export const SHIP_COLORS: RGB[] = [
  [0.55, 0.92, 1], [1, 0.7, 0.35], [0.7, 1, 0.55], [1, 0.55, 0.75], [0.75, 0.7, 1], [1, 0.95, 0.5], [0.5, 1, 0.85], [1, 0.6, 0.5],
];

export function shipColor(id: number): RGB {
  return SHIP_COLORS[(id * 7 + 3) % SHIP_COLORS.length];
}

/** Arcade fuel gauge colour at a fraction of a tank: FUEL, turning WARN when low and DANGER near empty. Written into `out`. */
function fuelColor(f: number, out: RGB): RGB {
  const C = L.color, F = L.fuel;
  let a = C.fuel, b = C.fuel, t = 0;
  if (f < F.empty) { a = C.danger; b = C.warn; t = Math.max(0, f / Math.max(1e-9, F.empty)); }
  else if (f < F.low) { a = C.warn; b = C.fuel; t = (f - F.empty) / Math.max(1e-9, F.low - F.empty); }
  for (let i = 0; i < 3; i++) out[i] = a[i] + (b[i] - a[i]) * t;
  return out;
}
const fuelNow: RGB = [0, 0, 0], fuelAfter: RGB = [0, 0, 0];
/** Arcade pulse, 0..1, at `hz` (phase-shifted by `ph` radians). */
const pulse = (t: number, hz: number, ph = 0): number => 0.5 + 0.5 * Math.sin(t * hz * Math.PI * 2 + ph);

interface Star { x: number; y: number; r: number; a: number; d: number; tw: number; tint: number }

/** Preview tag for a docking: a base's free catch, or the ship's own brake and what it costs. */
export function dockLabel(name: string, r: Readout, tsec: string): string {
  const v = r.arrival ? ` · in at ${r.arrival.excess.toFixed(1)} of ${r.arrival.limit}` : '';
  if (r.arrival?.caught) return `caught by ${name}${v} · free · ${tsec}s`;
  if (!r.arrival) return `lands on ${name} · ${tsec}s`;
  return `dock · ${name}${v} · brake Δv ${r.value.toFixed(1)} · ${tsec}s`;
}

export interface Fx { kind: 'dock' | 'crash' | 'launch' | 'deliver' | 'burn'; x: number; y: number; t0: number; color: RGB; text?: string }

export class Renderer {
  ctx: CanvasRenderingContext2D;
  stars: Star[] = [];
  private starBins: number[][] = Array.from({ length: STAR_TINTS.length * STAR_BINS }, () => []);
  private bg: CanvasGradient | null = null;
  private bgH = -1;
  nebula: HTMLCanvasElement | null = null;
  fx: Fx[] = [];
  /** Arcade: no text anywhere; capture rings on every base; fuel shown as a ring around the robot. */
  arcade = false;
  /** Arcade: the replacement robot being built (a ring filling around its base), or null. Set by the page. */

  constructor(public canvas: HTMLCanvasElement, public app: App) {
    this.ctx = canvas.getContext('2d')!;
    const rnd = (() => { let s = 1234567; return () => ((s = (s * 16807) % 2147483647) / 2147483647); })();
    for (let i = 0; i < 900; i++) {
      const d = rnd();
      const hue = rnd();
      const tint = hue < 0.15 ? 0 : hue < 0.3 ? 1 : 2;
      this.stars.push({ x: rnd() * 4096, y: rnd() * 4096, r: 0.35 + d * d * 1.3, a: 0.15 + rnd() * 0.6 * (0.4 + d), d: 0.01 + d * 0.05, tw: rnd() * 6.28, tint });
    }
  }

  /**
   * Pixel ratio cap. Starts at min(device, 2) (or `?dpr=`); lowered a step by `adapt` while frames are
   * slow, since a phone's fill rate falls before its CPU does. Not raised again until a resize.
   */
  private dprCap = 0;
  private slow: number[] = [];
  private lastDraw = 0;
  private adaptAt = 0;

  resize() {
    const want = Number(new URLSearchParams(location.search).get('dpr'));
    this.dprCap = want > 0 ? want : Math.min(window.devicePixelRatio || 1, 2);
    this.slow = [];
    this.applyDpr();
  }

  /** Call once a frame: drops the pixel ratio by DPR_STEP (to DPR_MIN) when the median of the last 90 frames is over SLOW_FRAME_MS. */
  adapt(now: number) {
    const iv = now - this.lastDraw;
    this.lastDraw = now;
    if (iv <= 0 || iv > 250) return; // a stall or a hidden tab: not frame rate
    this.slow.push(iv);
    if (this.slow.length < 90) return;
    const s = this.slow.slice().sort((x, y) => x - y), med = s[45];
    this.slow = [];
    // Steady 30 fps is a capped frame rate (iOS Low Power Mode), not a slow one: leave it.
    const capped = Math.abs(med - 1000 / 30) < 1.5 && s[81] - s[9] < 3;
    if (!capped && med > SLOW_FRAME_MS && this.dprCap > DPR_MIN && now > this.adaptAt && !new URLSearchParams(location.search).has('dpr')) {
      this.dprCap = Math.max(DPR_MIN, this.dprCap - DPR_STEP);
      this.adaptAt = now + 3000;
      this.applyDpr();
      console.info(`[perf] frames slow (median ${med.toFixed(1)} ms): pixel ratio now ${this.dprCap}`);
    }
  }

  private applyDpr() {
    const a = this.app;
    const dpr = this.dprCap;
    a.dpr = dpr;
    a.W = this.canvas.clientWidth;
    a.H = this.canvas.clientHeight;
    this.canvas.width = Math.round(a.W * dpr);
    this.canvas.height = Math.round(a.H * dpr);
    this.nebula = null;
  }

  private makeNebula() {
    const a = this.app;
    const c = document.createElement('canvas');
    c.width = Math.max(1, Math.round(a.W / 2));
    c.height = Math.max(1, Math.round(a.H / 2));
    const g = c.getContext('2d')!;
    const blobs: [number, number, number, RGB, number][] = [
      [0.2, 0.25, 0.7, [0.25, 0.12, 0.45], 0.22],
      [0.85, 0.7, 0.8, [0.05, 0.25, 0.4], 0.2],
      [0.6, 0.1, 0.5, [0.35, 0.1, 0.25], 0.12],
      [0.1, 0.9, 0.6, [0.08, 0.2, 0.3], 0.15],
    ];
    for (const [x, y, r, col, al] of blobs) {
      const R = r * Math.max(c.width, c.height);
      const gr = g.createRadialGradient(x * c.width, y * c.height, 0, x * c.width, y * c.height, R);
      gr.addColorStop(0, css(col, al));
      gr.addColorStop(1, css(col, 0));
      g.fillStyle = gr;
      g.fillRect(0, 0, c.width, c.height);
    }
    this.nebula = c;
  }

  // ------------------------------------------------------------------ draw

  draw() {
    const d0 = performance.now();
    this.drawAll();
    // The app sizes the aim's prediction slice to what drawing leaves of a frame (App.aimBudget).
    this.app.drawMs = this.app.drawMs * 0.9 + (performance.now() - d0) * 0.1;
  }

  private drawAll() {
    const a = this.app;
    const g = this.ctx;
    this.adapt(performance.now());
    a.updateCamera();
    g.setTransform(a.dpr, 0, 0, a.dpr, 0, 0);
    this.background();
    const T = a.t;
    const ed = a.editing;
    const readouts = ed ? a.aimReadouts : a.coastReadouts;
    if (T.pullZones && !this.arcade) this.pullZones();
    // The shift view (shift.ts): how far it is eased in, smoothed; what it dims is drawn at (1 − dim·k).
    const sk = this.shiftEase();
    const A0 = this.arcade ? a.settings.arcade : undefined;
    const dimK = 1 - L.shift.dim * sk;
    // What the view draws (streaks, ribbon, ghosts): eased while aiming; steady, quieter, for a selected robot in flight.
    const vk = ed ? sk : a.shiftCoast && A0?.shift ? Math.max(sk, L.shift.coastK) : sk;
    if (T.showFutures && dimK > 0.02) this.futures(dimK);
    this.trails();
    if (this.arcade) {
      this.lanes(dimK);
      const dock = readouts.find((r) => r.kind === 'dock');
      const ship = ed ? ed.ship : a.selected;
      this.captureRings(dock && !this.app.fallsBack(ship, readouts) && a.verdictOn('dock', dock.step) ? dock.body : -1, dimK);
      this.buildRings();
      if (vk > 0) this.shiftStreaks(vk);
      if (vk > 0 && a.ribbon) this.shiftRibbon(vk);
    }
    else { this.markers(); this.ghost(); }
    this.bodies();
    if (vk > 0) this.shiftPast(vk);
    const pred = ed ? a.aimPred : a.coastPred;
    if (a.draft && a.draftBase) this.basePath(a.draftBase, a.draft.ship);
    if (pred) this.prediction(pred, ed ? ed.ship : a.selected, readouts, !!ed);
    if (this.arcade) this.landing(pred, ed ? ed.ship : a.selected);
    if (vk > 0) this.shiftGhosts(vk);
    if (!this.arcade) this.selection();
    if (a.aim) this.aim();
    if (a.draft) { this.draftMarks(); this.wayHome(); }
    this.effects();
    if (T.labels) this.labels();
  }

  /** A radial fade of `c` from alpha `a` at `inner`·R to clear at R, as a cached sprite (inner in steps of 1/20). */
  private glow(x: number, y: number, R: number, inner: number, c: RGB, a: number) {
    if (!(R > 0) || a <= 0) return;
    const g = this.ctx;
    g.globalAlpha = Math.min(1, a);
    g.drawImage(glowSprite(c, Math.round(Math.min(1, Math.max(0, inner)) * 20) / 20), x - R, y - R, 2 * R, 2 * R);
    g.globalAlpha = 1;
  }

  /** A robot's colour: in arcade the one you fly is SELF; the rest keep their own. */
  private robotColor(id: number): RGB {
    return this.arcade && id === this.app.game.pilot ? L.color.self : shipColor(id);
  }

  /**
   * Arcade: stroke the current path at a tier's weight, alpha × `k`. ACT and STATUS lines get a halo
   * (the same path stroked wider and faint underneath) instead of a shadowBlur, unless `halo` is false.
   */
  private stroke(c: RGB, tier: Tier, k = 1, halo = true) {
    const g = this.ctx;
    const a = tier.a * k;
    if (halo && tier !== L.ambient && L.halo.a > 0) {
      g.strokeStyle = css(c, a * L.halo.a);
      g.lineWidth = tier.w + L.halo.w;
      g.stroke();
    }
    g.strokeStyle = css(c, a);
    g.lineWidth = tier.w;
    g.stroke();
  }

  /** Arcade: four corner brackets of a square of half-size `s` around (x, y), each arm `arm` px, as a path. */
  private brackets(x: number, y: number, s: number, arm: number) {
    const g = this.ctx;
    g.beginPath();
    for (let i = 0; i < 4; i++) {
      const sx = i & 1 ? 1 : -1, sy = i & 2 ? 1 : -1;
      g.moveTo(x + sx * s, y + sy * (s - arm));
      g.lineTo(x + sx * s, y + sy * s);
      g.lineTo(x + sx * (s - arm), y + sy * s);
    }
  }

  private V(x: number, y: number, ox: number, oy: number): [number, number] {
    return this.app.toScreen(x - ox, y - oy);
  }

  private background() {
    const a = this.app;
    const g = this.ctx;
    if (!this.bg || this.bgH !== a.H) {
      this.bg = g.createLinearGradient(0, 0, 0, a.H);
      this.bg.addColorStop(0, '#04060c');
      this.bg.addColorStop(1, '#070a14');
      this.bgH = a.H;
    }
    g.fillStyle = this.bg;
    g.fillRect(0, 0, a.W, a.H);
    if (!this.nebula) this.makeNebula();
    const s = a.t.starfield;
    if (s <= 0) return;
    g.globalAlpha = 0.9 * Math.min(1, s);
    const [ox, oy] = a.originNow();
    const px = ((a.cx + ox) * a.zoom * 0.004) % a.W;
    const py = ((a.cy + oy) * a.zoom * 0.004) % a.H;
    g.drawImage(this.nebula!, -px - a.W * 0.05, py - a.H * 0.05, a.W * 1.1, a.H * 1.1);
    g.globalAlpha = 1;
    const cxp = (a.cx + ox) * a.zoom, cyp = (a.cy + oy) * a.zoom;
    const tt = a.realTime;
    // One fill per (tint, brightness step): stars binned to 1/STAR_BINS of brightness.
    const bins = this.starBins;
    for (const b of bins) b.length = 0;
    for (const st of this.stars) {
      let x = (st.x - cxp * st.d) % 4096; if (x < 0) x += 4096;
      let y = (st.y + cyp * st.d) % 4096; if (y < 0) y += 4096;
      if (x > a.W || y > a.H) continue;
      const tw = 0.75 + 0.25 * Math.sin(tt * 1.3 + st.tw);
      const q = Math.min(STAR_BINS - 1, Math.round(st.a * tw * STAR_BINS));
      bins[st.tint * STAR_BINS + q].push(x, y, st.r * 1.4);
    }
    for (let i = 0; i < bins.length; i++) {
      const b = bins[i];
      if (!b.length) continue;
      g.fillStyle = css(STAR_TINTS[(i / STAR_BINS) | 0], ((i % STAR_BINS) / STAR_BINS) * Math.min(1, s));
      g.beginPath();
      for (let k = 0; k < b.length; k += 3) g.rect(b[k], b[k + 1], b[k + 2], b[k + 2]);
      g.fill();
    }
  }

  /** Hill sphere ("pull zone") of each planet around the primary. */
  private pullZones() {
    const a = this.app;
    const w = a.world;
    const g = this.ctx;
    const star = w.bodies[w.massive[0]];
    if (!star) return;
    const [ox, oy] = a.originNow();
    g.setLineDash([3, 5]);
    for (const k of w.massive) {
      const b = w.bodies[k];
      if (b === star) continue;
      const look = a.look(b.id);
      if (look.role !== 'planet') continue;
      // Planet + its moons barycentre vs the star.
      const el = elements(a.settings.config.G * star.mass, b.x - star.x, b.y - star.y, b.vx - star.vx, b.vy - star.vy);
      if (!(el.a > 0 && el.e < 1)) continue;
      const rh = hill(el.a, el.e, b.mass, star.mass);
      const R = rh * a.zoom;
      if (R < 10 || R > 4 * Math.max(a.W, a.H)) continue;
      const [bx, by] = a.posOf(b);
      const [sx, sy] = this.V(bx, by, ox, oy);
      const sel = a.selected === b.id || a.hovered === b.id;
      g.strokeStyle = css(look.color, sel ? 0.35 : 0.13);
      g.lineWidth = 1;
      g.beginPath(); g.arc(sx, sy, R, 0, Math.PI * 2); g.stroke();
      if (sel && R > 30) {
        g.fillStyle = css(look.color, 0.5);
        g.font = '10px ui-sans-serif, system-ui';
        g.textAlign = 'center';
        g.fillText('pull zone', sx, sy - R - 4);
      }
    }
    g.setLineDash([]);
  }

  /** Future paths of the massive bodies. */
  private futures(dimK = 1) {
    const a = this.app;
    const p = a.sysPred;
    if (!p || p.steps.length < 2) return;
    const g = this.ctx;
    const look0 = (id: number, step: number): [number, number] | null => {
      const tr = p.tracks.get(id);
      if (!tr) return null;
      const k = Math.round((step - p.steps[0]) / (p.steps[1] - p.steps[0]));
      if (k < 0 || k >= p.steps.length) return null;
      return [tr[2 * k], tr[2 * k + 1]];
    };
    // Only draw from "now" on.
    const every = p.steps[1] - p.steps[0];
    const k0 = Math.max(0, Math.ceil((a.world.step - p.steps[0]) / every));
    const n = p.steps.length;
    const origins: [number, number][] = [];
    for (let k = k0; k < n; k++) origins.push(a.originAt(p.steps[k], look0));
    g.lineWidth = 1.2;
    for (const [id, tr] of p.tracks) {
      const b = a.world.body(id);
      if (!b || b.pinned) continue;
      const look = a.look(id);
      if ((look.role === 'moon' && a.zoom < 2) || look.role === 'rock') continue;
      const chunks = 8;
      const span = (n - k0) / chunks;
      for (let c = 0; c < chunks; c++) {
        const s0 = k0 + Math.floor(c * span), s1 = Math.min(n - 1, k0 + Math.floor((c + 1) * span));
        g.strokeStyle = css(look.color, 0.32 * dimK * (1 - c / chunks));
        g.beginPath();
        for (let k = s0; k <= s1; k++) {
          const [ox, oy] = origins[k - k0];
          const [x, y] = this.V(tr[2 * k], tr[2 * k + 1], ox, oy);
          if (k === s0) g.moveTo(x, y); else g.lineTo(x, y);
        }
        g.stroke();
      }
    }
  }

  private trails() {
    const a = this.app;
    const g = this.ctx;
    const rings = a.trails.rings;
    const lookup = (id: number, step: number): [number, number] | null => {
      const r = rings.get(id);
      if (!r) return null;
      const k = r.indexOf(step);
      return k < 0 ? null : [r.x(k), r.y(k)];
    };
    const [onx, ony] = a.originNow();
    const stepNow = a.world.step;
    const scale = a.t.trailScale;
    for (const [id, r] of rings) {
      const b = a.world.body(id);
      if (!b || b.pinned || r.count < 2 || a.hidden.has(id)) continue;
      const look = a.look(id);
      let secs = look.trail * scale;
      if (b.kind === Kind.Ship) secs = Math.max(secs, 12 * scale);
      if (secs <= 0) continue;
      const want = Math.min(r.count, Math.ceil((secs * STEPS_PER_SEC) / r.every));
      const k0 = r.count - want;
      const pts: number[] = [];
      for (let k = k0; k < r.count; k++) {
        const st = r.stepAt(k);
        if (st > stepNow) break;
        const [ox, oy] = a.originAt(st, lookup);
        const [x, y] = this.V(r.x(k), r.y(k), ox, oy);
        pts.push(x, y);
      }
      // Join to the live position.
      const [bx, by] = a.posOf(b);
      const [lx, ly] = this.V(bx, by, onx, ony);
      pts.push(lx, ly);
      const m = pts.length / 2;
      if (m < 2) continue;
      // Off screen: nothing to draw. Short on screen: fewer fade chunks (strokes).
      let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity, len = 0;
      for (let i = 0; i < m; i++) {
        const x = pts[2 * i], y = pts[2 * i + 1];
        if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y;
        if (i) len += Math.abs(x - pts[2 * i - 2]) + Math.abs(y - pts[2 * i - 1]);
      }
      if (x1 < -4 || y1 < -4 || x0 > a.W + 4 || y0 > a.H + 4) continue;
      const chunks = Math.max(1, Math.min(TRAIL_CHUNKS, m - 1, Math.ceil(len / TRAIL_CHUNK_PX)));
      const col = b.kind === Kind.Ship ? this.robotColor(id) : look.color;
      g.lineWidth = b.kind === Kind.Ship ? 1.4 : 1.6;
      g.lineCap = 'round';
      for (let c = 0; c < chunks; c++) {
        const i0 = Math.floor((c * (m - 1)) / chunks), i1 = Math.floor(((c + 1) * (m - 1)) / chunks);
        const f = (c + 1) / chunks;
        g.strokeStyle = css(col, 0.55 * f * f);
        g.beginPath();
        g.moveTo(pts[2 * i0], pts[2 * i0 + 1]);
        for (let i = i0 + 1; i <= i1; i++) g.lineTo(pts[2 * i], pts[2 * i + 1]);
        g.stroke();
      }
    }
  }

  /** Markets (inhabited planets) and deposits. */
  private markers() {
    const a = this.app;
    const g = this.ctx;
    const game = a.game;
    const [ox, oy] = a.originNow();
    const t = a.realTime;
    for (const m of game.markets) {
      const b = a.world.body(m.body);
      if (!b) continue;
      const [x, y] = this.V(...a.posOf(b), ox, oy);
      const r = a.drawRadius(b) + 7;
      g.save();
      g.translate(x, y);
      g.rotate(t * 0.3);
      g.strokeStyle = css(AMBER, 0.75);
      g.lineWidth = 1.5;
      g.setLineDash([4, 4]);
      g.beginPath(); g.arc(0, 0, r, 0, Math.PI * 2); g.stroke();
      g.setLineDash([]);
      for (let i = 0; i < 4; i++) {
        g.rotate(Math.PI / 2);
        g.fillStyle = css(AMBER, 0.9);
        g.fillRect(r - 1, -1.5, 4, 3);
      }
      g.restore();
    }
    // Puzzle markers: the escape line, and beacons on targets not yet reached.
    const P = game.puzzle;
    if (P && P.kind === 'escape') {
      const st = a.world.body(1);
      if (st) {
        const [x, y] = this.V(...a.posOf(st), ox, oy);
        g.save();
        g.setLineDash([10, 8]);
        g.lineDashOffset = -t * 12;
        g.strokeStyle = css(GREEN, 0.5);
        g.lineWidth = 1.5;
        g.beginPath(); g.arc(x, y, P.radius * a.zoom, 0, Math.PI * 2); g.stroke();
        g.restore();
      }
    }
    if (P && P.kind === 'reach') {
      for (const id of P.targets) {
        const b = a.world.body(id);
        if (!b) continue;
        const done = game.visited.includes(id);
        const [x, y] = this.V(...a.posOf(b), ox, oy);
        const r = a.drawRadius(b) + 9 + (done ? 0 : 3 * Math.sin(t * 3));
        g.strokeStyle = css(done ? GREEN : GOLD, done ? 0.7 : 0.85);
        g.lineWidth = 2;
        g.beginPath(); g.arc(x, y, r, 0, Math.PI * 2); g.stroke();
        if (done) {
          g.fillStyle = css(GREEN, 0.9);
          g.font = '600 11px system-ui, sans-serif';
          g.textAlign = 'center';
          g.fillText('✓', x, y - r - 4);
        }
      }
    }
    for (const d of game.deposits) {
      if (P) break; // no mining in puzzles
      const b = a.world.body(d.body);
      if (!b || d.ore <= 0) continue;
      if (b.kind === Kind.Rock) continue; // drawn with the rock
      const [x, y] = this.V(...a.posOf(b), ox, oy);
      const r = a.drawRadius(b) + 4;
      const f = d.ore / Math.max(1, d.initial);
      g.strokeStyle = css(GOLD, 0.25 + 0.4 * f);
      g.lineWidth = 2;
      g.beginPath(); g.arc(x, y, r, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * f); g.stroke();
    }
  }

  private bodies() {
    const a = this.app;
    const w = a.world;
    const [ox, oy] = a.originNow();
    const star = w.bodies[w.massive[0]];
    const [stx, sty] = star ? a.posOf(star) : [0, 0];
    // Rocks first (many, tiny).
    const g = this.ctx;
    const dep = new Map<number, number>();
    for (const d of a.game.deposits) dep.set(d.body, d.ore / Math.max(1, d.initial));
    // Batched: one path for the bare rocks, one per ore step (ROCK_ORE_STEPS), one for the glints.
    const bare = new Path2D(), glints = new Path2D();
    const ore = new Map<number, Path2D>();
    let anyBare = false, anyGlint = false;
    for (const k of w.rocks) {
      const b = w.bodies[k];
      const [x, y] = this.V(...a.posOf(b), ox, oy);
      if (x < -10 || y < -10 || x > a.W + 10 || y > a.H + 10) continue;
      const f = dep.get(b.id) ?? 0;
      const r = Math.max(b.radius * a.zoom, 1.3 + f * 0.9);
      let p = bare;
      if (f > 0) {
        const q = Math.max(1, Math.round(f * ROCK_ORE_STEPS));
        p = ore.get(q) ?? new Path2D();
        ore.set(q, p);
      } else anyBare = true;
      p.moveTo(x + r, y); p.arc(x, y, r, 0, Math.PI * 2);
      if (f > 0.5 && r < 4) { glints.moveTo(x + r * 2.6, y); glints.arc(x, y, r * 2.6, 0, Math.PI * 2); anyGlint = true; }
    }
    if (anyBare) { g.fillStyle = 'rgba(150,145,140,0.6)'; g.fill(bare); }
    for (const [q, p] of ore) { g.fillStyle = css(mix([0.55, 0.52, 0.5], GOLD, 0.35 + 0.65 * (q / ROCK_ORE_STEPS)), 0.95); g.fill(p); }
    if (anyGlint) { g.fillStyle = css(GOLD, 0.15); g.fill(glints); }
    // A ship diving through the body it launched from goes behind it: drawn before the bodies.
    const behind = (sb: Body): boolean => {
      if (sb.departing < 0) return false;
      const hb = w.body(sb.departing);
      if (!hb) return false;
      const [hx, hy] = a.posOf(hb), [sx, sy] = a.posOf(sb);
      const d = Math.hypot(sx - hx, sy - hy);
      return (sb.diving || d < hb.radius) && d * a.zoom < a.drawRadius(hb);
    };
    for (const k of w.ships) if (behind(w.bodies[k])) this.ship(w.bodies[k], ox, oy);
    for (const k of w.massive) {
      const b = w.bodies[k];
      const look = a.look(b.id);
      const [px, py] = a.posOf(b);
      const [x, y] = this.V(px, py, ox, oy);
      const r = a.drawRadius(b);
      if (x < -r * 8 - 50 || y < -r * 8 - 50 || x > a.W + r * 8 + 50 || y > a.H + r * 8 + 50) continue;
      if (look.role === 'star') this.star(x, y, r, look.color);
      else if (look.role === 'rock') this.rock(x, y, this.arcade ? Math.max(r, 3) : r, look.color, b.id, dep.get(b.id) ?? 0);
      else if (this.arcade) { this.planet(x, y, r, look, Math.atan2(sty - py, stx - px), b); this.deliveries(x, y, r, b.id); }
      else this.planet(x, y, r, look, Math.atan2(sty - py, stx - px), b);
    }
    for (const k of w.ships) if (!behind(w.bodies[k])) this.ship(w.bodies[k], ox, oy);
  }

  /** A massive rock (arcade asteroids): a lumpy, slowly turning grey stone, its shape fixed by its id. */
  private rock(x: number, y: number, r: number, c: RGB, id: number, ore: number) {
    const g = this.ctx;
    const n = 7;
    const spin = this.app.realTime * (0.15 + (id % 5) * 0.05) * (id % 2 ? 1 : -1);
    g.beginPath();
    for (let i = 0; i < n; i++) {
      const th = spin + (i / n) * Math.PI * 2;
      const k = 0.72 + 0.28 * Math.abs(Math.sin(id * 12.9898 + i * 78.233));
      const px = x + Math.cos(th) * r * k, py = y + Math.sin(th) * r * k;
      if (i === 0) g.moveTo(px, py); else g.lineTo(px, py);
    }
    g.closePath();
    // Ore shows as gold in the stone and a glint around it; a mined-out rock is dull.
    g.fillStyle = css(ore > 0 ? mix(c, this.arcade ? L.color.cargo : GOLD, 0.15 + 0.45 * ore) : mix(c, BLACK, 0.35), 0.95);
    g.fill();
    g.strokeStyle = css(mix(c, BLACK, 0.5), 0.8);
    g.lineWidth = 1;
    g.stroke();
    if (ore > 0) {
      const tw = 0.6 + 0.4 * Math.sin(this.app.realTime * 2.3 + id);
      if (this.arcade) this.glow(x, y, r * (1.6 + ore), 0.5 / (1.6 + ore), L.color.cargo, L.ore.glowA * ore * tw);
      else this.glow(x, y, r * (2 + 1.5 * ore), 0.5 / (2 + 1.5 * ore), GOLD, 0.3 * ore * tw);
    }
  }

  /** Arcade: ore delivered to a planet shows as lights circling it, one per load. */
  private deliveries(x: number, y: number, r: number, id: number) {
    const a = this.app;
    const mk = a.rules.market(a.game, id);
    const n = Math.min(L.lightsMax, Math.floor((mk?.delivered ?? 0) / (a.settings.lab?.lightWorth || a.settings.rules.cargoCap) + 1e-6));
    if (n <= 0) return;
    const g = this.ctx;
    const R = r + 5;
    const spin = a.realTime * 0.4;
    // Small square pips, one fill.
    g.fillStyle = css(L.color.cargo, 0.75);
    g.beginPath();
    for (let i = 0; i < n; i++) {
      const th = spin + (i / n) * Math.PI * 2;
      g.rect(x + Math.cos(th) * R - 1.25, y + Math.sin(th) * R - 1.25, 2.5, 2.5);
    }
    g.fill();
    if (n >= L.lightsMax) {
      // Full: the planet is lit.
      g.beginPath(); g.arc(x, y, R + 3, 0, Math.PI * 2);
      this.stroke(L.color.cargo, L.status, 0.6 + 0.25 * pulse(a.realTime, L.pulseHz));
    }
  }

  /**
   * Arcade lanes: a thread between the two ends of every learned lane, bowed
   * to one side so a lane and its way back sit apart, with dashes running
   * along it. Its strength is how likely a robot is to fly it soon
   * (rules.laneOdds): barely there with no one waiting, firming up as a
   * robot's window nears and its trial runs fit, solid while flown. Eased
   * per frame so lanes fade rather than blink.
   */
  private lanes(dimK = 1) {
    const a = this.app;
    const g = this.ctx;
    const t = a.realTime;
    const ease = 1 - Math.exp(-(t - this.lanePrevT) * 3);
    this.lanePrevT = t;
    g.save();
    g.setLineDash([4, 6]);
    g.lineDashOffset = -t * 14;
    for (const rt of a.game.routes) {
      if (!a.world.body(rt.from) || !a.world.body(rt.to)) continue;
      const want = a.rules.laneOdds(a.game, a.world, rt);
      if (rt.retired && want < 1) continue; // a better lane took over; a robot may still be finishing on it
      // Lanes kept side by side bow further out one by one; the ones robots have orders for stand out.
      const nth = a.game.routes.filter((q) => q.from === rt.from && q.to === rt.to && q.id < rt.id).length;
      const used = !(a.settings.rules.laneAlternatives > 0) || a.game.ships.some((s) => s.orders.includes(rt.id));
      const was = this.laneShown.get(rt.id) ?? want;
      const o = was + (want - was) * Math.min(1, Math.max(0, ease));
      this.laneShown.set(rt.id, o);
      const [x0, y0] = a.bodyScreen(rt.from);
      const [x1, y1] = a.bodyScreen(rt.to);
      const dx = x1 - x0, dy = y1 - y0, len = Math.hypot(dx, dy);
      if (len < 4) continue;
      const bow = Math.min(40, len * 0.15) * (1 + 0.55 * nth);
      const cx = (x0 + x1) / 2 - (dy / len) * bow, cy = (y0 + y1) / 2 + (dx / len) * bow;
      g.strokeStyle = css(L.color.cargo, dimK * (used ? 1 : 0.5) * (L.lane.aMin * (used && nth + a.settings.rules.laneAlternatives > 0 ? 3 : 1) + (L.lane.aMax - L.lane.aMin) * o));
      g.lineWidth = L.lane.w + L.lane.wGain * o;
      g.beginPath(); g.moveTo(x0, y0); g.quadraticCurveTo(cx, cy, x1, y1); g.stroke();
    }
    g.restore();
  }
  /** Eased lane strengths (route id → 0..1) and the time they were last eased. */
  private laneShown = new Map<number, number>();
  private lanePrevT = 0;

  /**
   * Arcade robot marks: the pilot's fuel disc; every robot's cargo as a gold
   * arc; a robot that can't get on with its lane pulses red.
   */
  private arcadeRobot(b: Body, x: number, y: number) {
    const a = this.app;
    const g = this.ctx;
    // The robot being aimed is the pilot: grabbing it takes over, which applies once time runs again.
    const pilot = b.id === (a.editing?.ship ?? a.game.pilot);
    if (pilot) this.fuelRing(b, x, y);
    const s = a.rules.ship(a.game, b.id);
    if (!s) return;
    // Not while you're aiming it (the take-over applies once time runs again).
    if (a.editing?.ship !== b.id && a.rules.inTrouble(a.game, a.world, s)) {
      // In trouble: DANGER brackets breathing round it.
      const u = pulse(a.realTime, L.pulseHz, b.id);
      this.brackets(x, y, 12 + 2 * u, 5);
      this.stroke(L.color.danger, L.status, 0.6 + 0.4 * u);
    }
    const cap = a.rules.capOf(s);
    const f = cap > 0 ? Math.min(1, s.cargo / cap) : 0;
    if (f > 0.01) {
      const R = pilot ? L.fuel.px + 4 : 10;
      g.beginPath(); g.arc(x, y, R, -Math.PI / 2, -Math.PI / 2 + f * Math.PI * 2);
      this.stroke(L.color.cargo, L.status, pilot ? 1.2 : 1);
    }
  }

  private star(x: number, y: number, r: number, c: RGB) {
    const g = this.ctx;
    const glow = this.app.t.starGlow;
    const pulse = 1 + 0.03 * Math.sin(this.app.realTime * 1.7);
    const R = r * 9 * glow * pulse + 30 * glow;
    const gr = g.createRadialGradient(x, y, r * 0.5, x, y, R);
    gr.addColorStop(0, css(mix(c, WHITE, 0.6), 0.9));
    gr.addColorStop(0.08, css(c, 0.55));
    gr.addColorStop(0.3, css(mix(c, [1, 0.4, 0.1], 0.5), 0.14));
    gr.addColorStop(1, css(c, 0));
    g.fillStyle = gr;
    g.beginPath(); g.arc(x, y, R, 0, Math.PI * 2); g.fill();
    const core = g.createRadialGradient(x, y, 0, x, y, r);
    core.addColorStop(0, '#fff');
    core.addColorStop(0.7, css(mix(c, WHITE, 0.7)));
    core.addColorStop(1, css(c));
    g.fillStyle = core;
    g.beginPath(); g.arc(x, y, r, 0, Math.PI * 2); g.fill();
  }

  private planet(x: number, y: number, r: number, look: { color: RGB; bands?: boolean; ring?: boolean; role: string }, light: number, b: Body) {
    const g = this.ctx;
    const c = look.color;
    // Halo.
    const hr = r * 2.4 + 4;
    this.glow(x, y, hr, (r * 0.8) / hr, c, 0.22);
    const lx = Math.cos(light), ly = -Math.sin(light);
    if (look.ring) {
      g.strokeStyle = css(mix(c, WHITE, 0.3), 0.35);
      g.lineWidth = Math.max(1, r * 0.25);
      g.beginPath(); g.ellipse(x, y, r * 2.1, r * 0.62, -0.35, Math.PI, Math.PI * 2); g.stroke();
    }
    // Lit disc: bright toward the star, dark limb away.
    const gr = g.createRadialGradient(x + lx * r * 0.55, y + ly * r * 0.55, r * 0.05, x, y, r * 1.25);
    gr.addColorStop(0, css(mix(c, WHITE, 0.45)));
    gr.addColorStop(0.45, css(c));
    gr.addColorStop(0.85, css(mix(c, BLACK, 0.75)));
    gr.addColorStop(1, css(mix(c, BLACK, 0.9)));
    g.fillStyle = gr;
    g.beginPath(); g.arc(x, y, r, 0, Math.PI * 2); g.fill();
    if (look.bands && r > 5) {
      g.save();
      g.beginPath(); g.arc(x, y, r, 0, Math.PI * 2); g.clip();
      g.translate(x, y); g.rotate(-0.35);
      for (let i = -3; i <= 3; i++) {
        g.fillStyle = css(i % 2 ? mix(c, WHITE, 0.3) : mix(c, BLACK, 0.4), 0.18);
        g.fillRect(-r, (i / 3.5) * r - r * 0.07, 2 * r, r * 0.14);
      }
      g.restore();
    }
    if (look.ring) {
      g.strokeStyle = css(mix(c, WHITE, 0.3), 0.55);
      g.lineWidth = Math.max(1, r * 0.25);
      g.beginPath(); g.ellipse(x, y, r * 2.1, r * 0.62, -0.35, 0, Math.PI); g.stroke();
    }
    // Rim light.
    g.strokeStyle = css(mix(c, WHITE, 0.5), 0.35);
    g.lineWidth = 1;
    g.beginPath(); g.arc(x, y, r, -light - 1.1, -light + 1.1); g.stroke();
    void b;
  }

  /** Heading for drawing a ship: thrust if burning/aiming, else velocity relative to frame. */
  private heading(b: Body): number {
    const a = this.app;
    const ed = a.editing;
    if (ed && ed.ship === b.id && (ed.dvx || ed.dvy)) return Math.atan2(ed.dvy, ed.dvx);
    const burn = a.world.burns.find((u) => u.ship === b.id);
    if (burn) return Math.atan2(burn.dy, burn.dx);
    if (b.attach) {
      const h = a.world.body(b.attach.host);
      if (h) return Math.atan2(b.attach.oy, b.attach.ox);
    }
    let vx = b.vx, vy = b.vy;
    const f = a.frame >= 0 ? a.world.body(a.frame) : null;
    if (f && f !== b) { vx -= f.vx; vy -= f.vy; }
    return Math.atan2(vy, vx);
  }

  private ship(b: Body, ox: number, oy: number) {
    const a = this.app;
    const g = this.ctx;
    if (a.hidden.has(b.id)) return;
    const [x, y] = this.V(...a.posOf(b), ox, oy);
    if (x < -40 || y < -40 || x > a.W + 40 || y > a.H + 40) return;
    if (this.arcade && b.attach?.mode !== AttachMode.Crash) this.arcadeRobot(b, x, y);
    const crashed = b.attach?.mode === AttachMode.Crash;
    const col = crashed ? [0.45, 0.45, 0.48] as RGB : this.robotColor(b.id);
    const h = this.heading(b);
    const s = Math.max(5.5, b.radius * a.zoom);
    const t = a.realTime;
    const burning = a.world.burns.some((u) => u.ship === b.id && !u.free);
    const st = a.rules.ship(a.game, b.id);
    // A base's catcher reeling the ship in: a pulsing tether instead of a flame.
    const caught = a.world.burns.find((u) => u.ship === b.id && u.free && u.brake !== undefined);
    const host = caught ? a.world.body(caught.brake!) : undefined;
    if (host) {
      const [hx, hy] = this.V(...a.posOf(host), ox, oy);
      g.save();
      g.setLineDash([3, 3]);
      g.lineDashOffset = -t * 30;
      g.beginPath(); g.moveTo(hx, hy); g.lineTo(x, y);
      if (this.arcade) this.stroke(L.color.safe, L.status);
      else {
        g.strokeStyle = css(AMBER, 0.55 + 0.3 * Math.sin(t * 18));
        g.lineWidth = 1.5;
        g.stroke();
      }
      g.restore();
    }
    g.save();
    g.translate(x, y);
    // Glow.
    this.glow(0, 0, s * 3.2, 0, col, crashed ? 0.1 : 0.35);
    g.rotate(-h);
    if (burning) {
      const fl = s * (1.6 + 0.5 * Math.sin(t * 40) + 0.3 * Math.sin(t * 23));
      const fg = g.createLinearGradient(-s * 0.9, 0, -s * 0.9 - fl, 0);
      fg.addColorStop(0, 'rgba(255,240,200,0.95)');
      fg.addColorStop(0.4, 'rgba(255,150,60,0.8)');
      fg.addColorStop(1, 'rgba(255,80,30,0)');
      g.fillStyle = fg;
      g.beginPath();
      g.moveTo(-s * 0.8, -s * 0.38);
      g.lineTo(-s * 0.9 - fl, 0);
      g.lineTo(-s * 0.8, s * 0.38);
      g.closePath();
      g.fill();
    }
    // Body: rounded box, robot head facing +x.
    const bw = s * 1.7, bh = s * 1.3;
    g.fillStyle = css(mix(col, BLACK, 0.25));
    g.strokeStyle = css(mix(col, WHITE, 0.4));
    g.lineWidth = 1;
    g.beginPath();
    g.roundRect(-bw / 2, -bh / 2, bw, bh, s * 0.35);
    g.fill(); g.stroke();
    // Antenna.
    g.strokeStyle = css(mix(col, WHITE, 0.3), 0.9);
    g.beginPath(); g.moveTo(-bw * 0.2, -bh / 2); g.lineTo(-bw * 0.35, -bh / 2 - s * 0.6); g.stroke();
    const blink = crashed ? 0.2 : 0.5 + 0.5 * Math.sin(t * 4 + b.id);
    g.fillStyle = st?.auto ? css(AMBER, blink) : css(GREEN, blink);
    g.beginPath(); g.arc(-bw * 0.35, -bh / 2 - s * 0.6, Math.max(1, s * 0.16), 0, Math.PI * 2); g.fill();
    // Visor + eyes.
    g.fillStyle = 'rgba(5,10,20,0.9)';
    g.beginPath(); g.roundRect(bw * 0.02, -bh * 0.32, bw * 0.4, bh * 0.64, s * 0.2); g.fill();
    if (crashed) {
      g.strokeStyle = 'rgba(255,90,80,0.9)';
      g.lineWidth = 1;
      for (const ey of [-0.15, 0.15]) {
        const cx = bw * 0.24, cy = bh * ey, e = s * 0.12;
        g.beginPath(); g.moveTo(cx - e, cy - e); g.lineTo(cx + e, cy + e); g.moveTo(cx + e, cy - e); g.lineTo(cx - e, cy + e); g.stroke();
      }
    } else {
      const blinkEye = Math.sin(t * 0.7 + b.id * 3) > 0.985 ? 0.2 : 1;
      g.fillStyle = css(mix(col, WHITE, 0.6));
      for (const ey of [-0.16, 0.16]) {
        g.beginPath(); g.ellipse(bw * 0.25, bh * ey, s * 0.12, s * 0.12 * blinkEye, 0, 0, Math.PI * 2); g.fill();
      }
    }
    // Cargo pip.
    if (st && st.cargo > 0) {
      const f = Math.min(1, st.cargo / Math.max(1, a.rules.capOf(st)));
      g.fillStyle = css(GOLD, 0.9);
      g.fillRect(-bw * 0.42, bh * 0.5 - 2.5, bw * 0.84 * f, 2);
    }
    g.restore();
  }

  // ----------------------------------------------------------- prediction

  private prediction(p: Prediction, ship: number, readouts: Readout[], aiming: boolean) {
    const a = this.app;
    const g = this.ctx;
    const tr = p.tracks.get(ship);
    if (!tr || p.steps.length < 2) return;
    const every = p.steps[1] - p.steps[0];
    const lookup = (id: number, step: number): [number, number] | null => {
      const t = p.tracks.get(id);
      if (!t) return null;
      const k = Math.round((step - p.steps[0]) / every);
      if (k < 0 || k >= p.steps.length) return null;
      return [t[2 * k], t[2 * k + 1]];
    };
    let end = p.steps.length - 1;
    for (const r of readouts) if (r.kind === 'collision' || r.kind === 'dock') end = Math.min(end, Math.round((r.step - p.steps[0]) / every));
    const b = a.world.body(ship);
    // Arcade: a shot that only falls back home is drawn faint and grey, so it doesn't read as a catch
    // (a verdict: only when verdicts show, ArcadeApp.verdicts).
    const home0 = readouts.find((r) => r.kind === 'dock');
    const dud = this.arcade && this.app.fallsBack(ship, readouts) && (!home0 || a.verdictOn('dud', home0.step));
    const col = dud ? L.color.dud : b && b.kind === Kind.Ship ? this.robotColor(ship) : a.look(ship).color;
    const dim = dud ? L.path.dud : 1;
    const pts: number[] = [];
    // A path aimed into the home body goes behind it: from where it enters the body's disc until it
    // leaves it again, its dots are hidden.
    const home = a.homeOf(ship);
    const hb = home >= 0 ? a.world.body(home) : undefined;
    const ht = hb ? p.tracks.get(home) : undefined;
    const hid = new Uint8Array(end + 1);
    if (hb && ht && end >= 1) {
      const dist = (k: number) => Math.hypot(tr[2 * k] - ht[2 * k], tr[2 * k + 1] - ht[2 * k + 1]);
      if (dist(1) < dist(0)) {
        const R = a.drawRadius(hb) / a.zoom;
        let entered = false;
        for (let k = 0; k <= end; k++) {
          const inside = dist(k) < R;
          if (inside) { entered = true; hid[k] = 1; } else if (entered) break;
        }
      }
    }
    for (let k = 0; k <= end; k++) {
      const [ox, oy] = a.originAt(p.steps[k], lookup);
      const [x, y] = this.V(tr[2 * k], tr[2 * k + 1], ox, oy);
      pts.push(x, y);
    }
    // Dotted: one dot every ~7 px of screen distance, fading along the path; one fill per fade step.
    let acc = 0;
    const n = pts.length / 2;
    const dr = this.arcade ? (aiming ? L.path.dotAim : L.path.dotCoast) : aiming ? 1.6 : 1.3;
    const gap = this.arcade ? L.path.gap : 7;
    // The shift view while aiming: each dot in the ramp colour of its moment (shift.ts), not faded by index.
    const A = a.settings.arcade;
    const ramp = this.arcade && !!A?.shift && (aiming ? a.shiftK > 0 : a.shiftCoast) ? A : null;
    const nb = ramp ? Math.max(1, Math.round(ramp.shiftBands)) : DOT_BANDS;
    const bands: (Path2D | null)[] = new Array(nb).fill(null);
    const psteps = p.steps;
    for (let i = 1; i < n; i++) {
      const dx = pts[2 * i] - pts[2 * i - 2], dy = pts[2 * i + 1] - pts[2 * i - 1];
      acc += Math.hypot(dx, dy);
      if (acc < gap) continue;
      acc = 0;
      if (hid[i]) continue;
      const x = pts[2 * i], y = pts[2 * i + 1];
      if (x < -dr || y < -dr || x > a.W + dr || y > a.H + dr) continue;
      const q = ramp ? shiftBand(secFrom(a.world.step, psteps[i]), nb, ramp.shiftMaxSec) : Math.min(DOT_BANDS - 1, Math.floor((i / n) * DOT_BANDS));
      const p = bands[q] ?? (bands[q] = new Path2D());
      p.moveTo(x + dr, y); p.arc(x, y, dr, 0, Math.PI * 2);
    }
    for (let q = 0; q < nb; q++) {
      const p = bands[q];
      if (!p) continue;
      if (ramp) {
        g.fillStyle = css(bandColor(q, nb, L.shift.stops, this.rampRGB), L.shift.dotA * this.farFade(q, nb));
        g.fill(p);
        continue;
      }
      const f = 1 - (q + 0.5) / DOT_BANDS;
      const a0 = this.arcade ? (aiming ? L.path.aAim : L.path.aCoast) : aiming ? 0.95 : 0.7;
      g.fillStyle = css(col, dim * a0 * (0.25 + 0.75 * f));
      g.fill(p);
    }
    // Target's predicted path, dashed.
    const tgt = a.targetOf(ship);
    const tt = tgt >= 0 ? p.tracks.get(tgt) : undefined;
    if (tt && a.world.body(tgt)?.kind !== Kind.Massive) {
      g.setLineDash([2, 6]);
      g.strokeStyle = css(GOLD, 0.35);
      g.lineWidth = 1;
      g.beginPath();
      for (let k = 0; k <= end; k++) {
        const [ox, oy] = a.originAt(p.steps[k], lookup);
        const [x, y] = this.V(tt[2 * k], tt[2 * k + 1], ox, oy);
        if (k === 0) g.moveTo(x, y); else g.lineTo(x, y);
      }
      g.stroke();
      g.setLineDash([]);
    }
    if (this.arcade) {
      this.arcadeTethers(aiming, lookup);
      this.arcadeMarkers(p, ship, tr, readouts, lookup, every, dud);
      return;
    }
    // Markers.
    g.font = '11px ui-sans-serif, system-ui';
    for (const r of readouts) {
      const k = Math.max(0, Math.min(p.steps.length - 1, Math.round((r.step - p.steps[0]) / every)));
      const [ox, oy] = a.originAt(p.steps[k], lookup);
      const [x, y] = this.V(tr[2 * k], tr[2 * k + 1], ox, oy);
      const name = a.look(r.body).name;
      const tsec = ((r.step - a.world.step) / STEPS_PER_SEC).toFixed(1);
      if (r.kind === 'collision') {
        g.strokeStyle = css(RED, 0.95); g.lineWidth = 2;
        const e = 5;
        g.beginPath(); g.moveTo(x - e, y - e); g.lineTo(x + e, y + e); g.moveTo(x + e, y - e); g.lineTo(x - e, y + e); g.stroke();
        this.tag(x, y, `crash · ${name} · ${tsec}s`, RED);
      } else if (r.kind === 'dock') {
        g.strokeStyle = css(GREEN, 0.95); g.lineWidth = 2;
        g.beginPath(); g.arc(x, y, 7, 0, Math.PI * 2); g.stroke();
        this.tag(x, y, dockLabel(name, r, tsec), GREEN);
      } else if (r.kind === 'dockFail') {
        g.strokeStyle = css(AMBER, 0.9); g.lineWidth = 1.5;
        g.beginPath(); g.arc(x, y, 6, 0, Math.PI * 2); g.stroke();
        this.tag(x, y, r.extra ? `too fast to dock · ${r.value.toFixed(1)} over gravity` : `not enough fuel to brake · need ${r.value.toFixed(1)}`, AMBER);
      } else if (r.kind === 'approach') {
        g.fillStyle = css(WHITE, 0.8);
        g.beginPath(); g.arc(x, y, 2.5, 0, Math.PI * 2); g.fill();
        this.tag(x, y, `${name} · ${r.value.toFixed(1)} radii`, mix(a.look(r.body).color, WHITE, 0.5));
      } else if (r.kind === 'miss' && tt) {
        const [tx, ty] = this.V(tt[2 * k], tt[2 * k + 1], ox, oy);
        g.strokeStyle = css(GOLD, 0.7); g.lineWidth = 1;
        g.setLineDash([2, 3]);
        g.beginPath(); g.moveTo(x, y); g.lineTo(tx, ty); g.stroke();
        g.setLineDash([]);
        this.tag((x + tx) / 2, (y + ty) / 2, `miss ${r.value.toFixed(1)} · rel ${r.extra.toFixed(1)} u/s`, GOLD);
      }
    }
  }

  /**
   * Ghost marker for the selected waiting robot: a hollow outline where its
   * destination will be when the launch window opens, and a fainter one where
   * its start will be. The card's phase dial shows the same alignment.
   */
  private ghost() {
    const a = this.app;
    const gh = a.launchGhost();
    if (!gh) return;
    const g = this.ctx;
    const to = a.world.body(gh.route.to), from = a.world.body(gh.route.from);
    if (!to || !from || !Number.isFinite(gh.to[0])) return;
    const ring = (v: [number, number], b: Body, alpha: number, dash: number[]) => {
      const [x, y] = a.toScreen(v[0], v[1]);
      const r = a.drawRadius(b) + 6;
      g.setLineDash(dash);
      g.strokeStyle = css(a.look(b.id).color, alpha);
      g.lineWidth = 1.5;
      g.beginPath(); g.arc(x, y, r, 0, Math.PI * 2); g.stroke();
      g.setLineDash([]);
      return [x, y, r] as const;
    };
    // The start's ghost only when it will have moved visibly.
    const [sx, sy] = a.toScreen(gh.from[0], gh.from[1]);
    const [nx, ny] = a.bodyScreen(from.id);
    if (Math.hypot(sx - nx, sy - ny) > 14) ring(gh.from, from, 0.35, [2, 4]);
    const [x, y, r] = ring(gh.to, to, 0.8, [4, 3]);
    this.tag(x + r - 6, y + 8, `${a.look(to.id).name} here at launch · ~${fmtEta(gh.window)}`, a.look(to.id).color);
  }

  private tag(x: number, y: number, text: string, c: RGB) {
    const g = this.ctx;
    g.font = '11px ui-sans-serif, system-ui';
    const w = g.measureText(text).width + 10;
    const tx = Math.min(Math.max(x + 10, 4), this.app.W - w - 4), ty = Math.min(Math.max(y - 22, 4), this.app.H - 20);
    g.fillStyle = 'rgba(8,12,22,0.72)';
    g.beginPath(); g.roundRect(tx, ty, w, 17, 5); g.fill();
    g.strokeStyle = css(c, 0.35); g.lineWidth = 1; g.stroke();
    g.fillStyle = css(c, 0.95);
    g.textAlign = 'left';
    g.textBaseline = 'middle';
    g.fillText(text, tx + 5, ty + 9);
    g.textBaseline = 'alphabetic';
  }

  private selection() {
    const a = this.app;
    const g = this.ctx;
    const t = a.realTime;
    if (a.selected >= 0 && a.world.body(a.selected)) {
      const b = a.world.body(a.selected)!;
      const [x, y] = a.bodyScreen(b.id);
      const r = a.drawRadius(b) + 9 + Math.sin(t * 3) * 1.5;
      g.strokeStyle = 'rgba(255,255,255,0.75)';
      g.lineWidth = 1.5;
      for (let i = 0; i < 4; i++) {
        const an = (i * Math.PI) / 2 + Math.PI / 4;
        g.beginPath(); g.arc(x, y, r, an - 0.35, an + 0.35); g.stroke();
      }
      if (b.kind === Kind.Ship) {
        const tgt = a.targetOf(b.id);
        const tb = tgt >= 0 ? a.world.body(tgt) : null;
        if (tb) {
          const [tx, ty] = a.bodyScreen(tgt);
          const rr = a.drawRadius(tb) + 10;
          g.save(); g.translate(tx, ty); g.rotate(t * 0.8);
          g.strokeStyle = css(GOLD, 0.9); g.lineWidth = 1.5;
          for (let i = 0; i < 4; i++) {
            g.rotate(Math.PI / 2);
            g.beginPath(); g.moveTo(rr, 0); g.lineTo(rr + 6, -4); g.moveTo(rr, 0); g.lineTo(rr + 6, 4); g.stroke();
          }
          g.restore();
          if (a.t.captureZones) {
            const cap = a.world.captureRadius(tb) * a.zoom;
            if (cap > rr) {
              g.setLineDash([1, 4]);
              g.strokeStyle = css(GOLD, 0.45);
              g.beginPath(); g.arc(tx, ty, cap, 0, Math.PI * 2); g.stroke();
              g.setLineDash([]);
            }
          }
        }
      }
    }
    if (a.hovered >= 0 && a.hovered !== a.selected && a.world.body(a.hovered)) {
      const b = a.world.body(a.hovered)!;
      const [x, y] = a.bodyScreen(b.id);
      g.strokeStyle = 'rgba(255,255,255,0.3)';
      g.lineWidth = 1;
      g.beginPath(); g.arc(x, y, a.drawRadius(b) + 7, 0, Math.PI * 2); g.stroke();
    }
  }

  private aim() {
    const a = this.app;
    const g = this.ctx;
    const am = a.aim!;
    const [x, y] = a.bodyScreen(am.ship);
    const T = a.t;
    if (this.arcade) { this.arcadeAim(x, y); return; }
    // Dead zone.
    g.strokeStyle = 'rgba(255,255,255,0.18)';
    g.lineWidth = 1;
    g.beginPath(); g.arc(x, y, T.deadZone, 0, Math.PI * 2); g.stroke();
    // Rubber band from the ship to the finger.
    const dx = am.x - am.sx, dy = am.y - am.sy;
    const len = Math.hypot(dx, dy);
    g.setLineDash([3, 4]);
    g.strokeStyle = 'rgba(255,255,255,0.35)';
    g.beginPath(); g.moveTo(x, y); g.lineTo(x + dx, y + dy); g.stroke();
    g.setLineDash([]);
    const dv = Math.hypot(am.dvx, am.dvy);
    if (dv > 0) {
      const ux = am.dvx / dv, uy = -am.dvy / dv;
      const arrow = 18 + (dv / T.maxDv) * 70;
      const col = shipColor(am.ship);
      g.strokeStyle = css(col, 0.95);
      g.fillStyle = css(col, 0.95);
      g.lineWidth = 2.5;
      g.beginPath(); g.moveTo(x, y); g.lineTo(x + ux * arrow, y + uy * arrow); g.stroke();
      const hx = x + ux * (arrow + 6), hy = y + uy * (arrow + 6);
      g.beginPath();
      g.moveTo(hx, hy);
      g.lineTo(hx - ux * 9 - uy * 5, hy - uy * 9 + ux * 5);
      g.lineTo(hx - ux * 9 + uy * 5, hy - uy * 9 - ux * 5);
      g.closePath(); g.fill();
      const b = a.world.body(am.ship);
      const fuel = b ? b.fuel : 0;
      const dur = T.burnMode === 'finite' ? ` · ${(dv / T.accel).toFixed(2)} s burn` : '';
      const fuelTxt = Number.isFinite(fuel) ? ` · fuel ${fuel.toFixed(0)}→${Math.max(0, fuel - dv).toFixed(0)}` : '';
      this.tag(x + dx, y + dy + 30, `Δv ${dv.toFixed(1)}${dur}${fuelTxt}`, dv > fuel ? RED : WHITE);
    } else if (len < T.deadZone) {
      this.tag(x, y + 30, 'drag to aim · release on ship to cancel', WHITE);
    }
  }

  // -------------------------------------------------------------- arcade

  /**
   * Arcade aim: the rubber band to your finger (ambient) and the burn as a SELF
   * arrow with an open chevron head (ACT), its length the burn's size.
   */
  private arcadeAim(x: number, y: number) {
    const a = this.app;
    const g = this.ctx;
    const am = a.aim!;
    const dx = am.x - am.sx, dy = am.y - am.sy;
    g.setLineDash([2, 4]);
    g.beginPath(); g.moveTo(x, y); g.lineTo(x + dx, y + dy);
    this.stroke(L.color.self, L.ambient, 1.2);
    g.setLineDash([]);
    this.burnArrow(x, y, am.dvx, am.dvy, L.fuel.px * 0.5, this.robotColor(am.ship), L.act);
  }

  /** A burn as an arrow from (x, y), its length the burn's size. Returns where its head is. */
  private burnArrow(x: number, y: number, dvx: number, dvy: number, r0: number, col: RGB, tier: Tier): [number, number] {
    const a = this.app;
    const g = this.ctx;
    const dv = Math.hypot(dvx, dvy);
    if (!(dv > 0)) return [x, y];
    const ux = dvx / dv, uy = -dvy / dv;
    const len = r0 + 12 + (dv / a.t.maxDv) * 64;
    const hx = x + ux * len, hy = y + uy * len, hs = 7;
    g.lineCap = 'round';
    g.lineJoin = 'round';
    g.beginPath();
    g.moveTo(x + ux * r0, y + uy * r0); g.lineTo(hx, hy);
    g.moveTo(hx - ux * hs - uy * hs * 0.7, hy - uy * hs + ux * hs * 0.7);
    g.lineTo(hx, hy);
    g.lineTo(hx - ux * hs + uy * hs * 0.7, hy - uy * hs - ux * hs * 0.7);
    this.stroke(col, tier);
    g.lineCap = 'butt';
    g.lineJoin = 'miter';
    return [hx + ux * 6, hy + uy * 6];
  }

  // ---- the draft editor's marks (draft.ts)

  /** A number beside a mark (LabSettings.numbers). */
  private number(x: number, y: number, v: number, c: RGB, align: CanvasTextAlign = 'center', sign = '') {
    const g = this.ctx;
    g.font = `600 ${L.draft.text}px ui-sans-serif, system-ui, sans-serif`;
    g.textAlign = align;
    g.textBaseline = 'middle';
    const s = sign + (v < 9.95 ? v.toFixed(1) : String(Math.round(v)));
    g.lineWidth = 3;
    g.strokeStyle = 'rgba(4,6,12,0.85)';
    g.strokeText(s, x, y);
    g.fillStyle = css(c, 0.95);
    g.fillText(s, x, y);
    g.textAlign = 'left';
    g.textBaseline = 'alphabetic';
  }

  /** The path without the later burn, faint: what sliding that burn runs along. */
  private basePath(p: Prediction, ship: number) {
    const g = this.ctx;
    let end = Infinity;
    for (const e of p.events) if ((e.type === 'docked' && e.ship === ship) || (e.type === 'collision' && e.body === ship)) end = Math.min(end, e.step);
    const pts = this.app.pathScreen(p, ship, end);
    g.beginPath();
    for (let i = 0; i < pts.length; i += 2) if (i === 0) g.moveTo(pts[0], pts[1]); else g.lineTo(pts[i], pts[i + 1]);
    g.strokeStyle = css(L.color.self, L.draft.baseA);
    g.lineWidth = 1;
    g.setLineDash([1, 5]);
    g.stroke();
    g.setLineDash([]);
  }

  /** What is left in the tank after the landing the path ends in, beside it: FUEL, or WARN with a notch under the reserve. */
  private landing(p: Prediction | null, ship: number) {
    const a = this.app, X = a.settings.lab;
    if (!p || !X?.numbers) return;
    const at = a.landingFuel();
    const b = at ? a.world.body(at.body) : undefined;
    if (!at || !b || a.fallsBack(ship, a.draft ? a.aimReadouts : a.coastReadouts)) return;
    const pts = a.pathScreen(p, ship, at.step), g = this.ctx;
    if (pts.length < 2) return;
    const low = a.settings.rules.sortie && at.fuel < a.settings.rules.reserve;
    const right = pts[pts.length - 2] < a.W - 60;
    const x = Math.max(14, Math.min(a.W - 14, pts[pts.length - 2] + (right ? 18 : -18))), y = Math.max(14, Math.min(a.H - 14, pts[pts.length - 1] - 16));
    this.number(x, y, at.fuel, low ? L.color.warn : L.color.fuel, right ? 'left' : 'right');
    if (low) this.notch(x + (right ? 14 : -14), y + 13);
    // Under it, by a little house: the least that has brought anyone home from there (App.homeCost).
    const home = a.homeCost(at.body);
    if (home === null) return;
    const hy = y + 17, hx = x + (right ? 5 : -5), c = at.fuel < home ? L.color.warn : L.color.self;
    g.beginPath(); g.moveTo(hx - 5, hy); g.lineTo(hx, hy - 5); g.lineTo(hx + 5, hy); g.moveTo(hx - 3.5, hy - 1); g.lineTo(hx - 3.5, hy + 4.5); g.lineTo(hx + 3.5, hy + 4.5); g.lineTo(hx + 3.5, hy - 1);
    this.stroke(c, L.status, 1);
    this.number(hx + (right ? 9 : -9), hy, home, c, right ? 'left' : 'right');
  }

  /** The reserve's mark: a small filled triangle. */
  private notch(x: number, y: number) {
    const g = this.ctx, n = L.draft.notch;
    g.fillStyle = css(L.color.warn, 0.9);
    g.beginPath(); g.moveTo(x - n, y - n * 0.8); g.lineTo(x + n, y - n * 0.8); g.lineTo(x, y + n); g.closePath(); g.fill();
  }

  /** Trips by time: the way home the plan counts on, dashed; for a view that stands still about the star. */
  private wayHome() {
    const a = this.app, p = a.desk.homePath, g = this.ctx;
    if (!TripDesk.on(a) || p.length < 4 || (a.frame >= 0 && !a.world.body(a.frame)?.pinned)) return;
    g.beginPath();
    for (let i = 0; i < p.length; i += 2) { const [x, y] = a.toScreen(p[i], p[i + 1]); if (i === 0) g.moveTo(x, y); else g.lineTo(x, y); }
    g.setLineDash([2, 7]);
    this.stroke(L.color.cargo, L.status, 0.6);
    g.setLineDash([]);
  }

  /** The draft: the body meant to catch the robot (or the ones that could), both burns as arrows, and the later burn's handle on the path. */
  private draftMarks() {
    const a = this.app, g = this.ctx, d = a.draft!, D = L.draft;
    for (const b of a.world.bodies) {
      if (!a.canTarget(b.id) || (d.target >= 0 && b.id !== d.target)) continue;
      const [x, y] = a.bodyScreen(b.id);
      this.brackets(x, y, a.drawRadius(b) + D.targetGap, 5);
      if (d.target >= 0) this.stroke(L.color.self, L.status, 1.2); else this.stroke(L.color.self, L.ambient, D.offerK);
    }
    const [x, y] = a.bodyScreen(d.ship);
    const col = this.robotColor(d.ship);
    const first = d.sel === 'burn' || !d.node;
    const num = (at: [number, number], v: { x: number; y: number }) => {
      const dv = Math.hypot(v.x, v.y);
      if (a.settings.lab?.numbers && dv > 0) this.number(at[0] + (v.x / dv) * 14, at[1] - (v.y / dv) * 14, dv, col);
    };
    // Leaving home: what its launcher adds for nothing, dashed, under the burn that is paid for.
    const push = a.driverPush(), way = Math.hypot(d.burn.x, d.burn.y) > 0 ? d.burn : d.node;
    if (push > 0 && way) {
      const k = 1 / Math.hypot(way.x, way.y);
      g.setLineDash([2, 4]);
      const end = this.burnArrow(x, y, way.x * k * push, way.y * k * push, L.fuel.px * 0.5, L.color.self, L.status);
      g.setLineDash([]);
      if (a.settings.lab?.numbers) this.number(end[0] + way.x * k * 14, end[1] - way.y * k * 14, push, L.color.self, 'center', '+');
    }
    const h = this.burnArrow(x, y, d.burn.x, d.burn.y, L.fuel.px * 0.5, col, first ? L.act : L.status);
    if (first) num(h, d.burn);
    const n = d.node ? a.nodeScreen() : null;
    if (!d.node || !n) return;
    const bad = a.draftFlaw !== null;
    const c = bad ? L.color.danger : col;
    const k = this.burnArrow(n[0], n[1], d.node.x, d.node.y, D.node, c, first ? L.status : L.act);
    if (!first) num(k, d.node);
    g.beginPath(); g.arc(n[0], n[1], D.node, 0, Math.PI * 2);
    g.fillStyle = css(first ? BLACK : c, first ? 0.7 : 0.9);
    g.fill();
    this.stroke(c, L.status, 1.3);
    if (!first) { g.beginPath(); g.arc(n[0], n[1], D.nodeOn, 0, Math.PI * 2); this.stroke(c, L.ambient, 2.5); }
    if (bad) {
      const e = 4;
      g.beginPath(); g.moveTo(n[0] - e, n[1] - e); g.lineTo(n[0] + e, n[1] + e); g.moveTo(n[0] + e, n[1] - e); g.lineTo(n[0] - e, n[1] + e);
      this.stroke(L.color.danger, L.act);
    }
  }

  /**
   * Fuel as a gauge around the robot: a disc whose area is the fuel left
   * (radius ∝ √fuel), FUEL coloured, turning WARN when low and DANGER near
   * empty, with four ticks at the full-tank radius for scale. While aiming the
   * disc shows what the burn would leave, the present tank a dashed outline.
   */
  private fuelRing(b: Body, x: number, y: number) {
    const a = this.app;
    const g = this.ctx;
    const tank = a.settings.rules.tank;
    if (!Number.isFinite(b.fuel) || !(tank > 0)) return;
    const R0 = L.fuel.px;
    const now = Math.max(0, Math.min(1, b.fuel / tank));
    const ed = a.editing, aiming = !!ed && ed.ship === b.id;
    const node = aiming ? a.draft?.node : null;
    const dv = aiming ? Math.hypot(ed!.dvx, ed!.dvy) + (node ? Math.hypot(node.x, node.y) : 0) : 0;
    const over = !TripDesk.on(a) && dv > b.fuel + 1e-9;
    // A draft that lands: what the whole trip leaves, the landing paid. Otherwise what the burns leave.
    const land = aiming && a.draft ? a.landingFuel() : null;
    const after = aiming ? Math.max(0, (land ? land.fuel : b.fuel - dv) / tank) : now;
    if (a.settings.rules.sortie && a.settings.rules.reserve > 0) {
      const rr = R0 * Math.sqrt(Math.min(1, a.settings.rules.reserve / tank));
      for (const s of [-1, 1]) this.notch(x + s * rr, y);
    }
    const col = fuelColor(after, fuelAfter);
    // Full-scale ticks.
    g.beginPath();
    for (let i = 0; i < 4; i++) {
      const cx = i === 0 ? 1 : i === 2 ? -1 : 0, cy = i === 1 ? 1 : i === 3 ? -1 : 0;
      g.moveTo(x + cx * (R0 - 2), y + cy * (R0 - 2)); g.lineTo(x + cx * (R0 + 3), y + cy * (R0 + 3));
    }
    g.strokeStyle = css(col, L.fuel.tickA);
    g.lineWidth = L.ambient.w;
    g.stroke();
    if (aiming && dv > 0) {
      g.setLineDash([2, 3]);
      g.beginPath(); g.arc(x, y, R0 * Math.sqrt(now), 0, Math.PI * 2);
      g.strokeStyle = css(fuelColor(now, fuelNow), L.ambient.a * 1.5);
      g.lineWidth = L.ambient.w;
      g.stroke();
      g.setLineDash([]);
    }
    const r = R0 * Math.sqrt(after);
    if (r > 0.5) {
      g.beginPath(); g.arc(x, y, r, 0, Math.PI * 2);
      g.fillStyle = css(col, L.fuel.fillA);
      g.fill();
      // Quiet while it's just standing info; lit (halo) while a burn is being weighed against it.
      this.stroke(col, L.status, aiming ? 1.2 : L.fuel.idleK, !!aiming);
    }
    if (over) {
      // Asking for more than the tank holds: the empty tank throbs DANGER.
      const u = pulse(a.realTime, L.alarmHz);
      g.beginPath(); g.arc(x, y, 7 + 3 * u, 0, Math.PI * 2);
      this.stroke(L.color.danger, L.act, 0.5 + 0.5 * u);
    }
  }

  /** Every robot being built (GameState.builds): a ring round its base, the next one at the same base outside it. */
  private buildRings() {
    const a = this.app, builds = a.game.builds;
    const now = a.world.step + Math.min(1, a.alpha);
    for (let i = 0; i < builds.length; i++) {
      const bd = builds[i];
      let k = 0;
      for (let j = 0; j < i; j++) if (builds[j].market === bd.market) k++;
      const u = Math.min(1, Math.max(0, (now - bd.start) / Math.max(1, bd.due - bd.start)));
      this.buildRing(bd.market, u, k);
    }
  }

  /**
   * A new robot building at a base: a SELF ring (it's yours) filling clockwise
   * from the top over a faint track, with a pulse in the lit head. `k`: how many rings sit inside it.
   */
  private buildRing(base: number, u: number, k: number) {
    const a = this.app;
    const g = this.ctx;
    const b = a.world.body(base);
    if (!b) return;
    const [x, y] = a.bodyScreen(base);
    const R = a.drawRadius(b) + L.build.gap * (1 + k);
    const top = -Math.PI / 2;
    g.beginPath(); g.arc(x, y, R, 0, Math.PI * 2);
    this.stroke(L.color.self, L.ambient, L.build.trackK);
    if (u <= 0) return;
    g.beginPath(); g.arc(x, y, R, top, top + u * Math.PI * 2);
    this.stroke(L.color.self, L.status, 0.8 + 0.2 * pulse(a.realTime, L.pulseHz));
    const hx = x + Math.cos(top + u * Math.PI * 2) * R, hy = y + Math.sin(top + u * Math.PI * 2) * R;
    g.fillStyle = css(L.color.self, L.act.a);
    g.beginPath(); g.arc(hx, hy, L.act.w, 0, Math.PI * 2); g.fill();
  }

  /** Every base's capture ring, faint (ambient); the one the path docks in lights up SAFE (status). */
  private captureRings(dockAt: number, dimK = 1) {
    const a = this.app;
    const g = this.ctx;
    const w = a.world;
    const t = a.realTime;
    for (const k of w.massive) {
      const b = w.bodies[k];
      const rock = a.look(b.id).role === 'rock';
      if (!b.base && !rock && b.id !== (a.draft?.target ?? -1)) continue;
      const [x, y] = a.bodyScreen(b.id);
      const R = w.captureRadius(b) * a.zoom;
      if (R < a.drawRadius(b) + 3) continue;
      const hot = b.id === dockAt;
      g.beginPath(); g.arc(x, y, R, 0, Math.PI * 2);
      if (hot) {
        g.fillStyle = css(L.color.safe, L.capture.hotFillA);
        g.fill();
        this.stroke(L.color.safe, L.status, 0.7 + 0.3 * pulse(t, L.pulseHz));
      } else {
        g.save();
        g.setLineDash([2, 6]);
        g.lineDashOffset = -t * 6;
        g.strokeStyle = css(mix(a.look(b.id).color, WHITE, 0.3), dimK * (rock ? L.capture.rockA : L.capture.baseA));
        g.lineWidth = L.ambient.w;
        g.stroke();
        g.restore();
      }
    }
  }

  /**
   * Miss tethers (App.aimTethers / coastTethers, tether.ts): for each near miss, a SELF dot on the
   * path at the closest approach, a SELF line from it to a dashed ghost of the body where the body
   * will be then, and an AMBIENT ghost of its capture ring: how far off the catch is, and which way.
   * Brighter the closer the miss (AMBIENT at the reach, STATUS grazing the ring); dimmer while coasting.
   */
  private arcadeTethers(aiming: boolean, lookup: (id: number, step: number) => [number, number] | null) {
    const a = this.app;
    const A = a.settings.arcade;
    if (!A?.tether) return;
    const list = aiming ? a.aimTethers : a.coastTethers;
    if (!list.length) return;
    const g = this.ctx;
    const T = L.tether;
    const kc = aiming ? 1 : T.coastK;
    const n = Math.min(list.length, A.tetherMax);
    for (let i = 0; i < n; i++) {
      const t = list[i];
      if (t.step < a.world.step) continue;
      const b = a.world.body(t.body);
      if (!b) continue;
      const [ox, oy] = a.originAt(t.at, lookup);
      const [sx, sy] = this.V(t.sx, t.sy, ox, oy);
      const [bx, by] = this.V(t.bx, t.by, ox, oy);
      const rb = a.drawRadius(b);
      const rc = Math.max(rb, a.world.captureRadius(b) * a.zoom);
      const near = Math.max(0, Math.min(1, (A.tetherReach - t.ratio) / Math.max(1e-6, A.tetherReach - 1)));
      const alpha = kc * (L.ambient.a + (L.status.a - L.ambient.a) * near);
      // The line stops at the body ghost's edge (or at the dot, inside it).
      const dx = bx - sx, dy = by - sy, d = Math.hypot(dx, dy);
      if (d > rb + T.dot) {
        const ex = bx - (dx / d) * rb, ey = by - (dy / d) * rb;
        g.beginPath(); g.moveTo(sx, sy); g.lineTo(ex, ey);
        g.strokeStyle = css(L.color.self, alpha);
        g.lineWidth = T.w;
        g.stroke();
      }
      g.setLineDash(T.dash);
      g.lineWidth = L.ambient.w;
      g.beginPath(); g.arc(bx, by, rb, 0, Math.PI * 2);
      g.strokeStyle = css(L.color.self, kc * T.ghostA);
      g.stroke();
      g.beginPath(); g.arc(bx, by, rc, 0, Math.PI * 2);
      g.strokeStyle = css(L.color.self, kc * L.ambient.a * T.ringK);
      g.stroke();
      g.setLineDash([]);
      g.fillStyle = css(L.color.self, alpha);
      g.beginPath(); g.arc(sx, sy, T.dot, 0, Math.PI * 2); g.fill();
    }
  }

  /**
   * Arcade path marks, without words: slingshots that pay fuel back (FUEL
   * sparks); where it docks (SAFE lock-on brackets closing in, and the body's
   * dashed ghost where it will be then: the snap); where it crashes (a DANGER
   * X); where it comes in too fast to be caught (a WARN diamond); a shot that
   * only falls back home (a small DUD ring).
   */
  private arcadeMarkers(p: Prediction, ship: number, tr: Float64Array, readouts: Readout[], lookup: (id: number, step: number) => [number, number] | null, every: number, dud: boolean) {
    const a = this.app;
    const g = this.ctx;
    const t = a.realTime;
    const M = L.marker;
    // `dud` is whether it is drawn as one; whether it is one is fallsBack (its ring may be hidden).
    const fellBack = dud || a.fallsBack(ship, readouts);
    // Slingshots ahead (Rules.grazeFuel): a spark where a pass will pay fuel back, bigger for more.
    if (!fellBack) {
      let end = Infinity;
      for (const r of readouts) if (r.kind === 'dock' || r.kind === 'collision') end = Math.min(end, r.step);
      const sb = a.world.body(ship), st = a.rules.ship(a.game, ship);
      const seen = sb?.attach ? [sb.attach.host] : (st?.grazed ?? []).slice();
      g.fillStyle = css(L.color.fuel, L.act.a);
      g.beginPath();
      for (const e of p.events) {
        if (e.type !== 'closestApproach' || e.ship !== ship || e.step >= end || seen.includes(e.body)) continue;
        const gain = a.rules.grazeGain(p.final, e.body, e.distance);
        if (gain <= 0) continue;
        seen.push(e.body);
        const k = Math.max(0, Math.min(p.steps.length - 1, Math.round((e.step - p.steps[0]) / every)));
        const [ox, oy] = a.originAt(p.steps[k], lookup);
        const [x, y] = this.V(tr[2 * k], tr[2 * k + 1], ox, oy);
        const s = M.spark + M.sparkGain * Math.min(1, gain / a.settings.rules.grazeFuel);
        const n = s * 0.3;
        // Four-point star: one closed outline.
        g.moveTo(x, y - s); g.lineTo(x + n, y - n); g.lineTo(x + s, y); g.lineTo(x + n, y + n);
        g.lineTo(x, y + s); g.lineTo(x - n, y + n); g.lineTo(x - s, y); g.lineTo(x - n, y - n); g.closePath();
      }
      g.fill();
    }
    for (const r of readouts) {
      // Verdicts show only when ArcadeApp.verdicts says (the crash X always does while aiming).
      const kind = r.kind === 'collision' ? 'crash' : r.kind === 'dock' ? (fellBack ? 'dud' : 'dock') : r.kind === 'dockFail' ? (r.extra ? 'warn' : 'fuel') : null;
      if (!kind || !a.verdictOn(kind, r.step)) continue;
      const k = Math.max(0, Math.min(p.steps.length - 1, Math.round((r.step - p.steps[0]) / every)));
      const [ox, oy] = a.originAt(p.steps[k], lookup);
      const [x, y] = this.V(tr[2 * k], tr[2 * k + 1], ox, oy);
      if (r.kind === 'collision') {
        const e = M.crash;
        g.beginPath(); g.moveTo(x - e, y - e); g.lineTo(x + e, y + e); g.moveTo(x + e, y - e); g.lineTo(x - e, y + e);
        g.lineCap = 'round';
        this.stroke(L.color.danger, L.act);
        g.lineCap = 'butt';
      } else if (r.kind === 'dock' && fellBack) {
        // Falls back home: a small grey ring, no ghost, no pulse.
        g.beginPath(); g.arc(x, y, M.dud, 0, Math.PI * 2);
        this.stroke(L.color.dud, L.ambient, 3);
      } else if (r.kind === 'dock') {
        const hb = a.world.body(r.body);
        const ht = p.tracks.get(r.body);
        if (hb && ht) {
          const [hx, hy] = this.V(ht[2 * k], ht[2 * k + 1], ox, oy);
          g.setLineDash([3, 4]);
          g.beginPath(); g.arc(hx, hy, a.drawRadius(hb), 0, Math.PI * 2);
          g.strokeStyle = css(L.color.safe, M.ghostA);
          g.lineWidth = L.ambient.w;
          g.stroke();
          g.setLineDash([]);
        }
        // Lock-on: brackets close in once a pulse and hold.
        const u = (t * L.pulseHz) % 1;
        const ease = 1 - (1 - Math.min(1, u * 2)) ** 3;
        this.brackets(x, y, M.lock + M.lockIn * (1 - ease), 4);
        this.stroke(L.color.safe, L.act, 0.55 + 0.45 * ease);
        g.fillStyle = css(L.color.safe, L.act.a);
        g.beginPath(); g.arc(x, y, 1.75, 0, Math.PI * 2); g.fill();
      } else if (r.kind === 'dockFail' && r.extra) {
        const e = M.warn;
        g.beginPath(); g.moveTo(x, y - e); g.lineTo(x + e, y); g.lineTo(x, y + e); g.lineTo(x - e, y); g.closePath();
        this.stroke(L.color.warn, L.act, 0.85);
      } else if (r.kind === 'dockFail') {
        // Reaches the ring, but the tank can't pay for the landing: the diamond in FUEL's empty colour, a dot inside.
        const e = M.warn;
        g.beginPath(); g.moveTo(x, y - e); g.lineTo(x + e, y); g.lineTo(x, y + e); g.lineTo(x - e, y); g.closePath();
        this.stroke(L.color.danger, L.act, 0.85);
        g.fillStyle = css(L.color.danger, L.act.a);
        g.beginPath(); g.arc(x, y, 1.75, 0, Math.PI * 2); g.fill();
      }
    }
  }

  // ------------------------------------------------------- shift view

  /** Scratch colour for the ramp (no allocation per band). */
  private rampRGB: RGB = [0, 0, 0];
  /** Streak bodies, rebuilt when the world's massive bodies change. */
  private streakSet: { from: unknown; list: StreakBody[]; speed: Map<number, number> } | null = null;
  /** 'near' streaks: each body's pieces this frame, and the streak bodies by id. */
  private streakWins = new Map<number, number[]>();
  private streakById = new Map<number, StreakBody>();

  /** How far the shift view is in (App.shiftK), smoothed; 0 off arcade or with the view off. */
  private shiftEase(): number {
    const k = this.arcade && this.app.settings.arcade?.shift ? this.app.shiftK : 0;
    return k * k * (3 - 2 * k);
  }

  /** Alpha factor of band q of n: 1 at the near end down to farK at the far end. */
  private farFade(q: number, n: number): number {
    return 1 - (1 - L.shift.farK) * (n > 1 ? q / (n - 1) : 0);
  }

  /** The drawing step for "now": between the last two steps, as bodies are drawn. */
  private nowStep(): number {
    const a = this.app;
    return a.prev.size ? a.world.step - 1 + a.alpha : a.world.step;
  }

  /** Where a body is at a step for the shift view: its rail, else the aim path. */
  private shiftLookup = (id: number, step: number): [number, number] | null => {
    const a = this.app;
    return railAt(a.world, id, step) ?? (a.aimPred ? pathAt(a.aimPred, id, step) : null);
  };

  /**
   * Streaks (docs/core-loop.md, 1.5b): every rail body's path from now to the aim's horizon, in the
   * ramp's time bands. One path per band for all planets (and the moon) and one for all rocks: two
   * strokes a band, never one per body. Around a pinned host in the star's frame a piece is a circular
   * arc; otherwise (the moon, or a followed frame) a short polyline. Pieces off screen are skipped.
   */
  private shiftStreaks(k: number) {
    const a = this.app, A = a.settings.arcade!, S = L.shift, g = this.ctx, w = a.world;
    const steps = a.shiftSteps;
    if (!(steps > 0)) return;
    const nb = Math.max(1, Math.round(A.shiftBands));
    const now = this.nowStep();
    const H = steps / STEPS_PER_SEC;
    if (!this.streakSet || this.streakSet.from !== w.massive) {
      const list = streakBodies(w, (id) => a.look(id).role === 'rock');
      // Fastest a body can move (u/s): its rail's speed plus its hosts'; sets a polyline's point count.
      const speed = new Map<number, number>();
      const sp = (id: number): number => {
        const b = w.body(id);
        if (!b?.rail) return 0;
        const v = Math.abs(b.rail.w) * b.rail.r + (b.rail.host >= 0 ? sp(b.rail.host) : 0);
        return v;
      };
      for (const s of list) speed.set(s.id, sp(s.id));
      this.streakSet = { from: w.massive, list, speed };
    }
    const { list, speed } = this.streakSet;
    const plain = a.frame < 0 && !a.ease;
    const dt = w.config.dt;
    const z = a.zoom, W = a.W, Hh = a.H;
    const [c0x, c0y] = a.toScreen(0, 0);
    // 'near': each body's streak only around where the aim path crosses its orbit. Per body, the
    // pieces as [from, to] seconds from now, flat; a piece runs nearPx (plus the meeting's width) either side.
    const near = A.streaks === 'near';
    const wins = this.streakWins;
    if (near) {
      wins.clear();
      const byId = this.streakById;
      if (byId.size !== list.length) { byId.clear(); for (const s of list) byId.set(s.id, s); }
      for (const c of a.aimCrossings) {
        const s = byId.get(c.body);
        const v = speed.get(c.body) ?? 0;
        if (!s || !(v > 0)) continue;
        const half = (S.nearPx / z + c.hw) / v;
        const ta = secFrom(now, c.step);
        let arr = wins.get(c.body);
        if (!arr) { arr = []; wins.set(c.body, arr); }
        // From where the body is now to just past its ghost (fromNow), or only around the ghost.
        arr.push(S.fromNow ? 0 : ta - half, ta + half);
      }
    }
    const whole = [0, Infinity];
    g.lineCap = 'round';
    for (let pass = 0; pass < 2; pass++) {
      const rocks = pass === 1;
      const lw = rocks ? S.rockW : S.planetW, la = (rocks ? (near ? S.nearRockA : S.rockA) : S.planetA) * k;
      for (let i = 0; i < nb; i++) {
        const t0 = bandStartSec(i, nb, A.shiftMaxSec);
        if (t0 >= H) break;
        const t1 = Math.min(H, bandStartSec(i + 1, nb, A.shiftMaxSec));
        g.beginPath();
        let any = false;
        for (const s of list) {
          if (s.rock !== rocks) continue;
          // One lap at most (lapSec).
          const lap = lapSec(s.w);
          if (t0 >= lap) continue;
          const ws = near ? wins.get(s.id) : whole;
          if (!ws) continue;
          for (let wi = 0; wi < ws.length; wi += 2) {
          const ta = Math.max(t0, ws[wi]), tb = Math.min(t1, lap, ws[wi + 1]);
          if (!(tb > ta)) continue;
          const sa = now + ta * STEPS_PER_SEC, sb = now + tb * STEPS_PER_SEC;
          if (plain && s.fixed) {
            const R = s.r * z;
            if (R < 0.5) continue;
            const cx = c0x + s.hx * z, cy = c0y - s.hy * z;
            // Off screen: the ring misses the view, or the view sits inside it.
            if (cx + R < 0 || cx - R > W || cy + R < 0 || cy - R > Hh) continue;
            const far = Math.max(Math.hypot(cx, cy), Math.hypot(cx - W, cy), Math.hypot(cx, cy - Hh), Math.hypot(cx - W, cy - Hh));
            if (far < R - lw) continue;
            const th0 = s.phase + s.w * (sa * dt), th1 = s.phase + s.w * (sb * dt);
            const sweep = th1 - th0;
            g.moveTo(cx + R * Math.cos(-th0), cy + R * Math.sin(-th0));
            if (Math.abs(sweep) >= 2 * Math.PI) g.arc(cx, cy, R, 0, 2 * Math.PI);
            else g.arc(cx, cy, R, -th0, -th1, sweep > 0);
            any = true;
            continue;
          }
          const px = (speed.get(s.id) ?? 0) * ((sb - sa) / STEPS_PER_SEC) * z;
          const n = Math.max(2, Math.min(32, Math.ceil(px / S.segPx)));
          let first = true;
          for (let j = 0; j <= n; j++) {
            const st = sa + ((sb - sa) * j) / n;
            const q = railAt(w, s.id, st);
            if (!q) break;
            const [ox, oy] = plain ? [0, 0] : a.originAt(st, this.shiftLookup);
            const [x, y] = this.V(q[0], q[1], ox, oy);
            if (first) { g.moveTo(x, y); first = false; } else g.lineTo(x, y);
          }
          any = true;
          }
        }
        if (!any) continue;
        g.strokeStyle = css(bandColor(i, nb, S.stops, this.rampRGB), la * this.farFade(i, nb));
        g.lineWidth = lw;
        g.stroke();
      }
    }
    g.lineCap = 'butt';
    // The body itself at each crossing: its disc in its own colour, ringed in the colour of the moment it is there.
    if (near) {
      for (const c of a.aimCrossings) {
        const b = w.body(c.body);
        const sec = secFrom(now, c.step);
        if (!b || !(sec >= 0)) continue;
        const [ox, oy] = plain ? [0, 0] : a.originAt(c.step, this.shiftLookup);
        const [x, y] = this.V(c.bx, c.by, ox, oy);
        const rb = Math.max(a.drawRadius(b), 2);
        if (x + rb < 0 || y + rb < 0 || x - rb > W || y - rb > Hh) continue;
        g.beginPath(); g.arc(x, y, rb, 0, Math.PI * 2);
        g.fillStyle = css(a.look(c.body).color as RGB, S.crossA * k);
        g.fill();
        if (S.crossRingA > 0) {
          g.strokeStyle = css(timeColor(sec, nb, A.shiftMaxSec, S.stops, this.rampRGB), S.crossRingA * k);
          g.lineWidth = L.status.w;
          g.stroke();
        }
      }
    }
  }

  /**
   * Where a body stands now is the past of the shot: while aiming, every moving body's present disc is
   * dimmed toward the background (in flight, only those with a ghost on the path), so the ghosts
   * (where they will be) read as the ones that count.
   */
  private shiftPast(k: number) {
    const a = this.app, g = this.ctx, S = L.shift;
    if (!(S.pastDim > 0) || a.settings.arcade?.streaks !== 'near') return;
    g.fillStyle = `rgba(5,7,14,${Math.min(1, S.pastDim * k)})`;
    g.beginPath();
    const dim = (b: Body) => {
      const [x, y] = a.bodyScreen(b.id);
      const r = a.drawRadius(b) + 1;
      if (x + r < 0 || y + r < 0 || x - r > a.W || y - r > a.H) return;
      g.moveTo(x + r, y); g.arc(x, y, r, 0, Math.PI * 2);
    };
    if (a.editing) {
      // While aiming, every moving body: the whole present sky is the past of the shot.
      const w = a.world;
      for (const i of w.massive) { const b = w.bodies[i]; if (b.rail && !b.pinned) dim(b); }
    } else {
      let last = -1;
      for (const c of a.aimCrossings) {
        const b = a.world.body(c.body);
        if (!b || c.body === last || c.step <= a.world.step) continue;
        last = c.body;
        dim(b);
      }
    }
    g.fill();
  }

  /**
   * The ribbon (1.5c): the span between the aim's two side paths, filled faintly in the ramp's time
   * bands (one fill per band). It ends where either side ends.
   */
  private shiftRibbon(k: number) {
    const a = this.app, A = a.settings.arcade!, rb = a.ribbon!, g = this.ctx;
    const nb = Math.max(1, Math.round(A.shiftBands));
    const n = rb.steps.length;
    const now = a.world.step;
    const L0: number[] = [], R0: number[] = [];
    const plain = a.frame < 0 && !a.ease;
    for (let j = 0; j < n; j++) {
      const [ox, oy] = plain ? [0, 0] : a.originAt(rb.steps[j], this.shiftLookup);
      const [lx, ly] = this.V(rb.l[2 * j], rb.l[2 * j + 1], ox, oy);
      const [rx, ry] = this.V(rb.r[2 * j], rb.r[2 * j + 1], ox, oy);
      L0.push(lx, ly); R0.push(rx, ry);
    }
    // Runs of samples in the same band, each closed as left forward then right back.
    let j = 0;
    while (j < n - 1) {
      const q = shiftBand(secFrom(now, (rb.steps[j] + rb.steps[j + 1]) / 2), nb, A.shiftMaxSec);
      let e = j + 1;
      while (e < n - 1 && shiftBand(secFrom(now, (rb.steps[e] + rb.steps[e + 1]) / 2), nb, A.shiftMaxSec) === q) e++;
      g.beginPath();
      g.moveTo(L0[2 * j], L0[2 * j + 1]);
      for (let m = j + 1; m <= e; m++) g.lineTo(L0[2 * m], L0[2 * m + 1]);
      for (let m = e; m >= j; m--) g.lineTo(R0[2 * m], R0[2 * m + 1]);
      g.closePath();
      g.fillStyle = css(bandColor(q, nb, L.shift.stops, this.rampRGB), L.shift.ribbonA * k * this.farFade(q, nb));
      g.fill();
      j = e;
    }
  }

  /**
   * Ghosts in the ribbon (1.5d, App.aimGhosts): each body's dashed disc and capture ring where it will
   * be when the robot passes, in the ramp colour of that moment. No line to the path.
   */
  private shiftGhosts(k: number) {
    const a = this.app, A = a.settings.arcade!, g = this.ctx, S = L.shift;
    if (!a.aimGhosts.length) return;
    const nb = Math.max(1, Math.round(A.shiftBands));
    const plain = a.frame < 0 && !a.ease;
    g.setLineDash(S.ghostDash);
    g.lineWidth = L.ambient.w;
    for (const gh of a.aimGhosts) {
      if (gh.step < a.world.step) continue;
      const b = a.world.body(gh.body);
      if (!b) continue;
      const sec = secFrom(a.world.step, gh.step);
      const c = timeColor(sec, nb, A.shiftMaxSec, S.stops, this.rampRGB);
      const [ox, oy] = plain ? [0, 0] : a.originAt(gh.step, this.shiftLookup);
      const [x, y] = this.V(gh.bx, gh.by, ox, oy);
      const rb = a.drawRadius(b);
      const rc = Math.max(rb, gh.cap * a.zoom);
      if (x + rc < 0 || y + rc < 0 || x - rc > a.W || y - rc > a.H) continue;
      g.beginPath(); g.arc(x, y, rb, 0, Math.PI * 2);
      g.strokeStyle = css(c, S.ghostA * k);
      g.stroke();
      if (rc > rb + 2) {
        g.beginPath(); g.arc(x, y, rc, 0, Math.PI * 2);
        g.strokeStyle = css(c, S.ghostRingA * k);
        g.stroke();
      }
    }
    g.setLineDash([]);
  }

  // ------------------------------------------------------------- effects

  addFx(f: Fx) { this.fx.push(f); if (this.fx.length > 60) this.fx.shift(); }

  private effects() {
    const a = this.app;
    const g = this.ctx;
    const [ox, oy] = a.originNow();
    const now = a.realTime;
    const life = this.arcade ? L.fxSec : 1.6;
    this.fx = this.fx.filter((f) => now - f.t0 < life);
    for (const f of this.fx) {
      const u = (now - f.t0) / life;
      const [x, y] = this.V(f.x, f.y, ox, oy);
      if (this.arcade) this.arcadeFx(f, x, y, u);
      else if (f.kind === 'crash') {
        for (let i = 0; i < 14; i++) {
          const an = i * 2.399 + f.t0;
          const d = 4 + u * 40 * (0.6 + 0.4 * Math.sin(i * 7.1));
          g.fillStyle = css(mix([1, 0.9, 0.6], RED, u), 1 - u);
          g.fillRect(x + Math.cos(an) * d, y + Math.sin(an) * d, 2, 2);
        }
        g.strokeStyle = css(RED, 0.6 * (1 - u));
        g.lineWidth = 2;
        g.beginPath(); g.arc(x, y, 6 + u * 30, 0, Math.PI * 2); g.stroke();
      } else {
        const c = f.color;
        g.strokeStyle = css(c, 0.8 * (1 - u));
        g.lineWidth = 2;
        g.beginPath(); g.arc(x, y, 5 + u * 26, 0, Math.PI * 2); g.stroke();
      }
      if (f.text) {
        g.font = 'bold 12px ui-sans-serif, system-ui';
        g.textAlign = 'center';
        g.fillStyle = css(f.color, 1 - u);
        g.fillText(f.text, x, y - 16 - u * 24);
      }
    }
  }

  /**
   * Arcade flashes, coloured by what happened (not by the caller): crash
   * DANGER (debris and a ring), dock SAFE (brackets snapping shut on the robot),
   * launch SELF, fuel paid back FUEL (a ring going out). `u` runs 0..1.
   */
  private arcadeFx(f: Fx, x: number, y: number, u: number) {
    const g = this.ctx;
    const C = L.color;
    const out = 1 - (1 - u) ** 3; // ease-out
    const k = 1 - u;
    if (f.kind === 'crash') {
      g.fillStyle = css(C.danger, k);
      g.beginPath();
      for (let i = 0; i < 12; i++) {
        const an = i * 2.399 + f.t0;
        const d = 4 + out * 36 * (0.6 + 0.4 * Math.sin(i * 7.1));
        g.rect(x + Math.cos(an) * d - 1, y + Math.sin(an) * d - 1, 2, 2);
      }
      g.fill();
      g.beginPath(); g.arc(x, y, 6 + out * 26, 0, Math.PI * 2);
      this.stroke(C.danger, L.act, k);
    } else if (f.kind === 'dock') {
      this.brackets(x, y, 7 + 18 * (1 - out), 5);
      this.stroke(C.safe, L.act, k);
      g.beginPath(); g.arc(x, y, 6 + out * 22, 0, Math.PI * 2);
      this.stroke(C.safe, L.status, k * 0.6);
    } else {
      const c = f.kind === 'launch' ? C.self : f.kind === 'burn' ? C.fuel : C.cargo;
      g.beginPath(); g.arc(x, y, 5 + out * 22, 0, Math.PI * 2);
      this.stroke(c, L.status, k);
    }
  }

  private labels() {
    const a = this.app;
    const g = this.ctx;
    g.font = '600 10px ui-sans-serif, system-ui';
    g.textAlign = 'center';
    const w = a.world;
    for (const k of w.massive) {
      const b = w.bodies[k];
      const look = a.look(b.id);
      if (look.role === 'star') continue;
      if (look.role === 'moon' && a.zoom < 1.5 && a.selected !== b.id) continue;
      const [x, y] = a.bodyScreen(b.id);
      if (x < 0 || y < 0 || x > a.W || y > a.H) continue;
      const r = a.drawRadius(b);
      g.fillStyle = css(mix(look.color, WHITE, 0.5), 0.75);
      const mk = a.rules.market(a.game, b.id);
      g.fillText(mk ? `${look.name.toUpperCase()} · $${mk.price}` : look.name.toUpperCase(), x, y + r + 14);
    }
    for (const k of w.ships) {
      const b = w.bodies[k];
      const s = a.rules.ship(a.game, b.id);
      const [x, y] = a.bodyScreen(b.id);
      if (x < 0 || y < 0 || x > a.W || y > a.H) continue;
      g.fillStyle = css(shipColor(b.id), 0.85);
      g.fillText(s?.name ?? a.look(b.id).name, x, y - 14);
    }
    // Selected deposit rock name.
    if (a.selected >= 0) {
      const b = w.body(a.selected);
      if (b && b.kind === Kind.Rock) {
        const [x, y] = a.bodyScreen(b.id);
        g.fillStyle = css(GOLD, 0.9);
        g.fillText(a.look(b.id).name, x, y - 10);
      }
    }
    void CYAN;
  }
}
