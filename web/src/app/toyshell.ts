// The page around a toy: canvas and pixel ratio, camera, fingers, clock and the tuning panel. The
// toy (cyclertoy.ts) says what a touch means and what to draw.

import GUI from 'lil-gui';
import { trackAt } from '../game/toysystem';
import type { World } from '../sim/world';

/** World units (y up) to css px (y down). */
export class View {
  W = 1;
  H = 1;
  cx = 0;
  cy = 0;
  /** css px per world unit. */
  scale = 1;
  sx(x: number) { return this.W / 2 + (x - this.cx) * this.scale; }
  sy(y: number) { return this.H / 2 - (y - this.cy) * this.scale; }
  wx(px: number) { return this.cx + (px - this.W / 2) / this.scale; }
  wy(py: number) { return this.cy - (py - this.H / 2) / this.scale; }
}

export interface ToyHooks {
  /** A finger came down: true takes it (drag, release or abort follow), false leaves it to the camera. */
  grab(x: number, y: number): boolean;
  drag(x: number, y: number): void;
  release(): void;
  /** The finger turned into something else (a second finger, the page hidden): undo, don't commit. */
  abort(): void;
  tap(x: number, y: number): void;
  doubleTap(x: number, y: number): void;
  key?(k: string): boolean;
  /** Everything for one frame: advance, then draw. `dt`: real seconds, never more than a tenth. */
  frame(dt: number, g: CanvasRenderingContext2D): void;
}

/** A knob in the panel: key, lowest, highest, step. Booleans and choices need only the key (and the choices). */
export type Knob<C> = [keyof C & string, number, number, number] | [keyof C & string, string[]] | [keyof C & string];

const LONG_FRAME = 1 / 10;

export class ToyShell {
  readonly view = new View();
  readonly g: CanvasRenderingContext2D;
  /** Real seconds since the start. */
  time = 0;
  /** The camera was moved by hand since `handled` was last cleared. */
  handled = false;
  /** Widest and closest view, css px per unit. */
  minScale = 0.2;
  maxScale = 5;
  /** A tap: how far a finger may slip (css px) and how long it may stay (ms). */
  /** The strip at the bottom a phone keeps for itself (its home bar), css px. */
  safeBottom = 0;
  tapSlip = 8;
  tapFor = 280;
  gui!: GUI;
  private hooks!: ToyHooks;
  private dpr = 1;
  private slow = 0;
  private last = 0;
  private fingers = new Map<number, { x: number; y: number }>();
  private mode: 'none' | 'grab' | 'pan' | 'pinch' = 'none';
  private downX = 0;
  private downY = 0;
  private downAt = 0;
  private moved = false;
  /** Furthest this finger has been from where it came down. */
  private slip = 0;
  private tapAt = -1;
  private tapX = 0;
  private tapY = 0;
  private span = 0;

  constructor(readonly canvas: HTMLCanvasElement) {
    this.g = canvas.getContext('2d', { alpha: false })!;
  }

  start(hooks: ToyHooks) {
    this.hooks = hooks;
    const c = this.canvas, opt = { passive: false } as const;
    c.addEventListener('pointerdown', (e) => this.down(e), opt);
    c.addEventListener('pointermove', (e) => this.move(e), opt);
    c.addEventListener('pointerup', (e) => this.up(e, false), opt);
    c.addEventListener('pointercancel', (e) => this.up(e, true), opt);
    c.addEventListener('contextmenu', (e) => e.preventDefault());
    c.addEventListener('wheel', (e) => { e.preventDefault(); this.zoomAt(e.clientX, e.clientY, Math.exp(-e.deltaY * 0.0015)); }, opt);
    c.addEventListener('touchstart', (e) => { e.preventDefault(); if (e.touches.length === 3) this.togglePanel(); }, opt);
    window.addEventListener('keydown', (e) => {
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLSelectElement || e.metaKey || e.ctrlKey || e.altKey) return;
      if (e.key === 'g' || e.key === 'G') this.togglePanel();
      else if (!hooks.key?.(e.key)) return;
      e.preventDefault();
    });
    document.addEventListener('visibilitychange', () => { if (document.hidden) this.dropFingers(); else this.last = 0; });
    window.addEventListener('resize', () => this.resize());
    this.resize();
    const loop = (now: number) => {
      const real = this.last ? (now - this.last) / 1000 : 1 / 60;
      this.last = now;
      // After a long gap (the tab was away) the toy goes on from where it was; it never races to catch up.
      const dt = Math.min(LONG_FRAME, Math.max(0, real));
      this.time += dt;
      this.adapt(real);
      // An address bar sliding away doesn't always say so.
      if (window.innerHeight !== this.view.H || window.innerWidth !== this.view.W) this.resize();
      this.g.setTransform(this.dpr, 0, 0, this.dpr, 0, 0);
      this.hooks.frame(dt, this.g);
      requestAnimationFrame(loop);
    };
    requestAnimationFrame(loop);
  }

  resize() {
    const v = this.view;
    v.W = window.innerWidth; v.H = window.innerHeight;
    if (!this.slow) {
      const pinned = Number(new URLSearchParams(location.search).get('dpr'));
      this.dpr = pinned > 0 ? pinned : Math.min(2, window.devicePixelRatio || 1);
    }
    const probe = document.createElement('div');
    probe.style.cssText = 'position:fixed;left:0;bottom:0;width:0;height:env(safe-area-inset-bottom,0px);visibility:hidden';
    document.body.append(probe);
    this.safeBottom = probe.offsetHeight;
    probe.remove();
    // Exactly what is visible: 100vh reaches behind a phone's address bar, which would stretch the picture away from the finger.
    this.canvas.style.width = `${v.W}px`;
    this.canvas.style.height = `${v.H}px`;
    this.canvas.width = Math.round(v.W * this.dpr);
    this.canvas.height = Math.round(v.H * this.dpr);
  }

  /** Drops the pixel ratio a notch when frames stay slow; glow hides it well. */
  private strain = 0;
  private adapt(real: number) {
    if (real > 0.5) return;
    this.strain = Math.max(0, this.strain + (real > 1 / 48 ? real : -real * 0.5));
    if (this.strain > 0.8 && this.dpr > 1 && !new URLSearchParams(location.search).has('dpr')) {
      this.slow++; this.strain = 0;
      this.dpr = Math.max(1, this.dpr - 0.25);
      this.resize();
    }
  }

  // ---- camera ----

  zoomAt(x: number, y: number, k: number) {
    const v = this.view, X = v.wx(x), Y = v.wy(y);
    v.scale = Math.min(this.maxScale, Math.max(this.minScale, v.scale * k));
    this.shiftView(X - v.wx(x), Y - v.wy(y));
    this.handled = true;
  }

  /** What is in the middle: a body's id (its place comes from `at`), or -1 for the star. */
  focus = -1;
  private ox = 0;
  private oy = 0;
  private fx = 0;
  private fy = 0;
  /** 0..1: how far paths have gone over from the star's frame to the focused planet's. */
  frameMix = 0;

  private shiftView(dx: number, dy: number) { this.ox += dx; this.oy += dy; this.view.cx += dx; this.view.cy += dy; }

  setFocus(id: number, x: number, y: number) {
    // Nothing jumps: what was the middle becomes an offset, which then eases away.
    this.ox = this.view.cx - x; this.oy = this.view.cy - y;
    this.fx = x; this.fy = y;
    this.focus = id;
    this.frameMix = 0;
    this.handled = false;
  }

  /** Each frame: where the focused body is now. The offset eases to (wantX, wantY) unless the camera is in hand. */
  followTo(x: number, y: number, dt: number, wantX = 0, wantY = 0, ease = 0.35) {
    this.fx = x; this.fy = y;
    if (!this.handled) {
      const k = 1 - Math.exp(-dt / ease);
      this.ox += (wantX - this.ox) * k; this.oy += (wantY - this.oy) * k;
    }
    this.view.cx = this.fx + this.ox; this.view.cy = this.fy + this.oy;
    this.frameMix = Math.min(1, this.frameMix + dt * 2);
  }

  /**
   * Paths in the frame of the focused planet (docs/vision.md §4): what to add to a point the path passes at `step`.
   * Nothing in the star's frame, or following a ship.
   */
  shift(w: World, now: number, step: number, out: { x: number; y: number }) {
    out.x = out.y = 0;
    const rail = this.focus >= 0 ? w.body(this.focus)?.rail : null;
    if (!rail) return;
    const dt = w.config.dt, k = this.frameMix * this.frameMix * (3 - 2 * this.frameMix);
    trackAt(rail, step, dt, out);
    const x = out.x, y = out.y;
    trackAt(rail, now, dt, out);
    out.x = (out.x - x) * k; out.y = (out.y - y) * k;
  }

  // ---- fingers ----

  private down(e: PointerEvent) {
    e.preventDefault();
    try { this.canvas.setPointerCapture(e.pointerId); } catch { /* a scripted pointer */ }
    this.fingers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    if (this.fingers.size === 1) {
      this.downX = e.clientX; this.downY = e.clientY; this.downAt = performance.now(); this.moved = false; this.slip = 0;
      this.mode = e.button === 0 && this.hooks.grab(e.clientX, e.clientY) ? 'grab' : 'pan';
      return;
    }
    if (this.mode === 'grab') this.hooks.abort();
    this.mode = 'pinch';
    this.moved = true;
    this.span = 0;
  }

  private move(e: PointerEvent) {
    const f = this.fingers.get(e.pointerId);
    if (!f) return;
    const px = f.x, py = f.y;
    f.x = e.clientX; f.y = e.clientY;
    this.slip = Math.max(this.slip, Math.hypot(f.x - this.downX, f.y - this.downY));
    if (this.slip > 8) this.moved = true;
    if (this.mode === 'grab') this.hooks.drag(f.x, f.y);
    else if (this.mode === 'pan' && this.moved) { this.shiftView(-(f.x - px) / this.view.scale, (f.y - py) / this.view.scale); this.handled = true; }
    else if (this.mode === 'pinch' && this.fingers.size >= 2) {
      const [a, b] = [...this.fingers.values()], span = Math.hypot(a.x - b.x, a.y - b.y), mx = (a.x + b.x) / 2, my = (a.y + b.y) / 2;
      if (this.span > 0) {
        this.shiftView(-(mx - this.mx) / this.view.scale, (my - this.my) / this.view.scale);
        this.zoomAt(mx, my, span / this.span);
      }
      this.span = span; this.mx = mx; this.my = my;
    }
  }
  private mx = 0;
  private my = 0;

  private up(e: PointerEvent, cancelled: boolean) {
    if (!this.fingers.delete(e.pointerId)) return;
    if (this.mode === 'pinch') { this.span = 0; if (this.fingers.size === 0) this.mode = 'none'; return; }
    if (this.fingers.size) return;
    const mode = this.mode;
    this.mode = 'none';
    if (cancelled) { if (mode === 'grab') this.hooks.abort(); return; }
    if (mode === 'grab') this.hooks.release();
    const now = performance.now();
    if (this.slip > this.tapSlip || now - this.downAt > this.tapFor) return;
    if (this.tapAt >= 0 && now - this.tapAt < 330 && Math.hypot(e.clientX - this.tapX, e.clientY - this.tapY) < 36) {
      this.tapAt = -1;
      this.hooks.doubleTap(e.clientX, e.clientY);
    } else {
      this.tapAt = now; this.tapX = e.clientX; this.tapY = e.clientY;
      this.hooks.tap(e.clientX, e.clientY);
    }
  }

  /** No finger is down any more, whatever the browser said last (a locked phone sends no lift). */
  dropFingers() {
    if (this.mode === 'grab') this.hooks.abort();
    this.fingers.clear();
    this.mode = 'none';
  }

  // ---- panel ----

  togglePanel() { if (this.gui._hidden) { this.gui.show(); this.gui.open(); } else this.gui.hide(); }

  /**
   * The hidden tuning panel (G, or three fingers): every knob live, kept in the address as `?t=…` when it
   * differs from the default.
   */
  panel<C extends object>(title: string, cfg: C, defaults: C, folders: Record<string, Knob<C>[]>, restart: () => void) {
    const gui = (this.gui = new GUI({ title, width: 320 }));
    gui.domElement.id = 'gui';
    gui.domElement.classList.add('arcade');
    const save = () => {
      const diff: Partial<C> = {};
      for (const k in defaults) if (cfg[k] !== defaults[k]) diff[k] = cfg[k];
      const q = new URLSearchParams(location.search);
      q.delete('x');
      if (Object.keys(diff).length) q.set('t', JSON.stringify(diff)); else q.delete('t');
      history.replaceState(null, '', `${location.pathname}${q.size ? `?${q}` : ''}`);
    };
    for (const [folder, knobs] of Object.entries(folders)) {
      const f = gui.addFolder(folder);
      for (const k of knobs) {
        const o = cfg as Record<string, number | string | boolean>, label = k[0].replace(/([A-Z])/g, ' $1').toLowerCase();
        const c = k.length === 4 ? f.add(o, k[0], k[1], k[2], k[3]) : k.length === 2 ? f.add(o, k[0], k[1]) : f.add(o, k[0]);
        c.name(label).onChange(save);
      }
    }
    gui.add({ restart }, 'restart').name('↺ restart');
    gui.add({ go: () => { Object.assign(cfg, defaults); save(); gui.controllersRecursive().forEach((c) => c.updateDisplay()); } }, 'go').name('defaults');
    gui.add({ go: () => { location.search = '?x=arcade'; } }, 'go').name('→ old arcade');
    gui.hide();
  }
}

/** The knobs a link carries (`?t=`): only ones that exist, of the right kind. */
export function linkedKnobs<C extends object>(defaults: C, text: string | null): C {
  const out = { ...defaults };
  if (!text) return out;
  try {
    const d = JSON.parse(text) as Record<string, unknown>;
    for (const k in defaults) if (typeof d[k] === typeof defaults[k] && (typeof d[k] !== 'number' || Number.isFinite(d[k]))) (out as Record<string, unknown>)[k] = d[k];
  } catch { /* a broken link is the defaults */ }
  return out;
}

/** Game time from real time: whole steps to take now, and how far into the next one we are. */
export class ToyClock {
  /** Clock rate, eased toward what is asked for. */
  rate = 1;
  private left = 0;
  /** 0..1 between the last step and the next. */
  get part() { return this.left; }

  /** Runs `step` as often as `dt` real seconds call for. Returns the game seconds that passed. */
  run(dt: number, want: number, ease: number, stepDt: number, step: () => void): number {
    this.rate += (want - this.rate) * (1 - Math.exp(-dt / ease));
    const game = dt * this.rate;
    this.left += game / stepDt;
    while (this.left >= 1) { this.left -= 1; step(); }
    return game;
  }
}
