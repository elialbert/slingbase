// Canvas2D renderer. Everything is drawn in "view" coordinates: world
// position minus the (blended) frame origin at the same step, then scaled.

import { hill, elements } from '../sim/kepler';
import { AttachMode, Kind, type Body } from '../sim/world';
import type { Prediction } from '../sim/predict';
import type { App, Readout } from './app';
import { STEPS_PER_SEC } from './app';
import { fmtEta } from './fmt';

type RGB = [number, number, number];

const css = (c: RGB, a = 1) => `rgba(${Math.round(c[0] * 255)},${Math.round(c[1] * 255)},${Math.round(c[2] * 255)},${a})`;
const mix = (a: RGB, b: RGB, t: number): RGB => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];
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

interface Star { x: number; y: number; r: number; a: number; d: number; tw: number; c: RGB }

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
  nebula: HTMLCanvasElement | null = null;
  fx: Fx[] = [];

  constructor(public canvas: HTMLCanvasElement, public app: App) {
    this.ctx = canvas.getContext('2d')!;
    const rnd = (() => { let s = 1234567; return () => ((s = (s * 16807) % 2147483647) / 2147483647); })();
    for (let i = 0; i < 900; i++) {
      const d = rnd();
      const hue = rnd();
      const c: RGB = hue < 0.15 ? [1, 0.85, 0.7] : hue < 0.3 ? [0.75, 0.85, 1] : [1, 1, 1];
      this.stars.push({ x: rnd() * 4096, y: rnd() * 4096, r: 0.35 + d * d * 1.3, a: 0.15 + rnd() * 0.6 * (0.4 + d), d: 0.01 + d * 0.05, tw: rnd() * 6.28, c });
    }
  }

  resize() {
    const a = this.app;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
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
    const a = this.app;
    const g = this.ctx;
    a.updateCamera();
    g.setTransform(a.dpr, 0, 0, a.dpr, 0, 0);
    this.background();
    const T = a.t;
    if (T.pullZones) this.pullZones();
    if (T.showFutures) this.futures();
    this.trails();
    this.markers();
    this.ghost();
    this.bodies();
    const pred = a.aim ? a.aimPred : a.coastPred;
    if (pred) this.prediction(pred, a.aim ? a.aim.ship : a.selected, a.aim ? a.aimReadouts : a.coastReadouts, !!a.aim);
    this.selection();
    if (a.aim) this.aim();
    this.effects();
    if (T.labels) this.labels();
  }

  private V(x: number, y: number, ox: number, oy: number): [number, number] {
    return this.app.toScreen(x - ox, y - oy);
  }

  private background() {
    const a = this.app;
    const g = this.ctx;
    const bg = g.createLinearGradient(0, 0, 0, a.H);
    bg.addColorStop(0, '#04060c');
    bg.addColorStop(1, '#070a14');
    g.fillStyle = bg;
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
    for (const st of this.stars) {
      let x = (st.x - cxp * st.d) % 4096; if (x < 0) x += 4096;
      let y = (st.y + cyp * st.d) % 4096; if (y < 0) y += 4096;
      if (x > a.W || y > a.H) continue;
      const tw = 0.75 + 0.25 * Math.sin(tt * 1.3 + st.tw);
      g.fillStyle = css(st.c, st.a * tw * Math.min(1, s));
      g.fillRect(x, y, st.r * 1.4, st.r * 1.4);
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
  private futures() {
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
      if (look.role === 'moon' && a.zoom < 2) continue;
      const chunks = 8;
      const span = (n - k0) / chunks;
      for (let c = 0; c < chunks; c++) {
        const s0 = k0 + Math.floor(c * span), s1 = Math.min(n - 1, k0 + Math.floor((c + 1) * span));
        g.strokeStyle = css(look.color, 0.32 * (1 - c / chunks));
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
      if (!b || b.pinned || r.count < 2) continue;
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
      const chunks = Math.min(24, m - 1);
      const col = b.kind === Kind.Ship ? shipColor(id) : look.color;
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

  /** Depots and deposits. */
  private markers() {
    const a = this.app;
    const g = this.ctx;
    const game = a.game;
    const [ox, oy] = a.originNow();
    const t = a.realTime;
    for (const id of game.depots) {
      const b = a.world.body(id);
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
    for (const k of w.rocks) {
      const b = w.bodies[k];
      const [x, y] = this.V(...a.posOf(b), ox, oy);
      if (x < -10 || y < -10 || x > a.W + 10 || y > a.H + 10) continue;
      const f = dep.get(b.id) ?? 0;
      const r = Math.max(b.radius * a.zoom, 1.3 + f * 0.9);
      g.fillStyle = f > 0 ? css(mix([0.55, 0.52, 0.5], GOLD, 0.35 + 0.65 * f), 0.95) : 'rgba(150,145,140,0.6)';
      g.beginPath(); g.arc(x, y, r, 0, Math.PI * 2); g.fill();
      if (f > 0.5 && r < 4) {
        g.fillStyle = css(GOLD, 0.15);
        g.beginPath(); g.arc(x, y, r * 2.6, 0, Math.PI * 2); g.fill();
      }
    }
    for (const k of w.massive) {
      const b = w.bodies[k];
      const look = a.look(b.id);
      const [px, py] = a.posOf(b);
      const [x, y] = this.V(px, py, ox, oy);
      const r = a.drawRadius(b);
      if (x < -r * 8 - 50 || y < -r * 8 - 50 || x > a.W + r * 8 + 50 || y > a.H + r * 8 + 50) continue;
      if (look.role === 'star') this.star(x, y, r, look.color);
      else this.planet(x, y, r, look, Math.atan2(sty - py, stx - px), b);
    }
    for (const k of w.ships) this.ship(w.bodies[k], ox, oy);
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
    const halo = g.createRadialGradient(x, y, r * 0.8, x, y, hr);
    halo.addColorStop(0, css(c, 0.22));
    halo.addColorStop(1, css(c, 0));
    g.fillStyle = halo;
    g.beginPath(); g.arc(x, y, hr, 0, Math.PI * 2); g.fill();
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
    if (a.aim && a.aim.ship === b.id && (a.aim.dvx || a.aim.dvy)) return Math.atan2(a.aim.dvy, a.aim.dvx);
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
    const [x, y] = this.V(...a.posOf(b), ox, oy);
    if (x < -40 || y < -40 || x > a.W + 40 || y > a.H + 40) return;
    const crashed = b.attach?.mode === AttachMode.Crash;
    const col = crashed ? [0.45, 0.45, 0.48] as RGB : shipColor(b.id);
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
      g.strokeStyle = css(AMBER, 0.55 + 0.3 * Math.sin(t * 18));
      g.lineWidth = 1.5;
      g.setLineDash([3, 3]);
      g.lineDashOffset = -t * 30;
      g.beginPath(); g.moveTo(hx, hy); g.lineTo(x, y); g.stroke();
      g.restore();
    }
    g.save();
    g.translate(x, y);
    // Glow.
    const gl = g.createRadialGradient(0, 0, 0, 0, 0, s * 3.2);
    gl.addColorStop(0, css(col, crashed ? 0.1 : 0.35));
    gl.addColorStop(1, css(col, 0));
    g.fillStyle = gl;
    g.beginPath(); g.arc(0, 0, s * 3.2, 0, Math.PI * 2); g.fill();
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
      const f = Math.min(1, st.cargo / a.settings.rules.cargoCap);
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
    const col = b && b.kind === Kind.Ship ? shipColor(ship) : a.look(ship).color;
    const pts: number[] = [];
    for (let k = 0; k <= end; k++) {
      const [ox, oy] = a.originAt(p.steps[k], lookup);
      const [x, y] = this.V(tr[2 * k], tr[2 * k + 1], ox, oy);
      pts.push(x, y);
    }
    // Dotted: one dot every ~7 px of screen distance.
    let acc = 0;
    const n = pts.length / 2;
    for (let i = 1; i < n; i++) {
      const dx = pts[2 * i] - pts[2 * i - 2], dy = pts[2 * i + 1] - pts[2 * i - 1];
      acc += Math.hypot(dx, dy);
      if (acc < 7) continue;
      acc = 0;
      const f = 1 - i / n;
      g.fillStyle = css(col, (aiming ? 0.95 : 0.7) * (0.25 + 0.75 * f));
      g.beginPath(); g.arc(pts[2 * i], pts[2 * i + 1], aiming ? 1.6 : 1.3, 0, Math.PI * 2); g.fill();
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
      const L = 18 + (dv / T.maxDv) * 70;
      const col = shipColor(am.ship);
      g.strokeStyle = css(col, 0.95);
      g.fillStyle = css(col, 0.95);
      g.lineWidth = 2.5;
      g.beginPath(); g.moveTo(x, y); g.lineTo(x + ux * L, y + uy * L); g.stroke();
      const hx = x + ux * (L + 6), hy = y + uy * (L + 6);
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

  // ------------------------------------------------------------- effects

  addFx(f: Fx) { this.fx.push(f); if (this.fx.length > 60) this.fx.shift(); }

  private effects() {
    const a = this.app;
    const g = this.ctx;
    const [ox, oy] = a.originNow();
    const now = a.realTime;
    this.fx = this.fx.filter((f) => now - f.t0 < 1.6);
    for (const f of this.fx) {
      const u = (now - f.t0) / 1.6;
      const [x, y] = this.V(f.x, f.y, ox, oy);
      if (f.kind === 'crash') {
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
      g.fillText(look.name.toUpperCase(), x, y + r + 14);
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
