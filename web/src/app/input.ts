// Pointer, touch, wheel and keyboard. One finger / mouse: drag on your ship
// to aim a burn, drag elsewhere to pan, tap to select or target, double-tap
// to follow. Two fingers: pinch-zoom and pan. Wheel: zoom at the cursor.

import type { App } from './app';
import { Kind } from '../sim/world';

interface Ptr { id: number; x: number; y: number; x0: number; y0: number; t0: number }

export interface InputHooks {
  /** A tap (arcade: with the body under it, -1 for empty space). */
  onTap?: (hit?: number) => void;
  onAimStart?: () => void;
  onAimRelease?: (committed: boolean) => void;
  onKey?: (k: string, e: KeyboardEvent) => boolean;
}

export class Gestures {
  ptrs = new Map<number, Ptr>();
  mode: 'none' | 'aim' | 'pan' | 'pinch' = 'none';
  lastTap = { t: 0, x: 0, y: 0, id: -2 };
  pinch0 = { d: 0, mx: 0, my: 0 };
  rewindKey = false;
  /** Arcade: no targeting or selecting by tap (double-tap still follows a body), no time keys, a bigger grab radius. */
  arcade = false;
  /** Arcade: a robot must be the selected one before a drag on it aims (ArcadeApp.tapFirst); a tap selects it. */
  tapFirst = false;

  constructor(public el: HTMLElement, public app: App, public hooks: InputHooks = {}) {
    el.addEventListener('pointerdown', (e) => this.down(e));
    el.addEventListener('pointermove', (e) => this.move(e));
    el.addEventListener('pointerup', (e) => this.up(e));
    el.addEventListener('pointercancel', (e) => this.up(e, true));
    el.addEventListener('pointerleave', () => { if (!this.ptrs.size) app.hovered = -1; });
    el.addEventListener('wheel', (e) => this.wheel(e), { passive: false });
    el.addEventListener('contextmenu', (e) => { e.preventDefault(); this.context(e); });
    window.addEventListener('keydown', (e) => this.key(e, true));
    window.addEventListener('keyup', (e) => this.key(e, false));
  }

  private local(e: PointerEvent | WheelEvent | MouseEvent): [number, number] {
    const r = this.el.getBoundingClientRect();
    return [e.clientX - r.left, e.clientY - r.top];
  }

  private down(e: PointerEvent) {
    const [x, y] = this.local(e);
    this.el.setPointerCapture(e.pointerId);
    this.ptrs.set(e.pointerId, { id: e.pointerId, x, y, x0: x, y0: y, t0: performance.now() });
    const a = this.app;
    if (this.ptrs.size === 2) {
      if (this.mode === 'aim') { a.aim = null; a.aimPred = null; }
      this.mode = 'pinch';
      this.startPinch();
      return;
    }
    if (this.ptrs.size > 2) return;
    if (e.button === 2) return;
    const hit = a.hit(x, y, this.arcade ? 44 : 22);
    if (hit >= 0 && a.canAim(hit) && (a.selected === hit || (!this.tapFirst && a.world.body(hit)?.kind === Kind.Ship))) {
      const [sx, sy] = a.bodyScreen(hit);
      this.mode = 'aim';
      a.selected = hit;
      a.aim = { ship: hit, sx, sy, x: sx + (x - sx), y: sy + (y - sy), dvx: 0, dvy: 0, candidate: null };
      // Measure the drag from where the finger went down (not the ship centre),
      // so a press slightly off-centre doesn't start with thrust.
      a.aim.sx = x; a.aim.sy = y;
      this.hooks.onAimStart?.();
    } else {
      this.mode = 'pan';
    }
  }

  private move(e: PointerEvent) {
    const [x, y] = this.local(e);
    const a = this.app;
    const p = this.ptrs.get(e.pointerId);
    if (!p) {
      if (e.pointerType === 'mouse') a.hovered = a.hit(x, y);
      return;
    }
    const dx = x - p.x, dy = y - p.y;
    p.x = x; p.y = y;
    if (this.mode === 'aim' && a.aim) {
      a.aim.x = x; a.aim.y = y;
    } else if (this.mode === 'pan') {
      a.pan(dx, dy);
    } else if (this.mode === 'pinch') {
      this.doPinch();
    }
  }

  private up(e: PointerEvent, cancel = false) {
    const a = this.app;
    const p = this.ptrs.get(e.pointerId);
    this.ptrs.delete(e.pointerId);
    if (!p) return;
    const moved = Math.hypot(p.x - p.x0, p.y - p.y0);
    const quick = performance.now() - p.t0 < 350;
    if (this.mode === 'pinch') {
      if (this.ptrs.size === 1) { this.mode = 'pan'; const q = [...this.ptrs.values()][0]; q.x0 = q.x; q.y0 = q.y; }
      else if (this.ptrs.size === 0) this.mode = 'none';
      else this.startPinch();
      return;
    }
    if (this.mode === 'aim') {
      this.mode = 'none';
      if (cancel || !a.aim) { a.aim = null; a.aimPred = null; return; }
      if (moved < 6 && quick) {
        // A tap on the ship: select it, no burn. It was hit with the grab radius, which can be wider than a tap's.
        const ship = a.aim.ship;
        a.aim = null; a.aimPred = null;
        this.tap(p.x, p.y, ship);
        return;
      }
      const committed = a.releaseAim();
      this.hooks.onAimRelease?.(committed);
      return;
    }
    this.mode = 'none';
    if (!cancel && moved < 6 && quick) {
      // Tap first: a tap near a robot (the grab radius, wider than a tap's) selects it, unless it lands on another body.
      const exact = a.hit(p.x, p.y);
      const wide = this.arcade && this.tapFirst && exact < 0 ? a.hit(p.x, p.y, 44) : -1;
      this.tap(p.x, p.y, wide >= 0 && a.world.body(wide)?.kind === Kind.Ship ? wide : exact);
    }
  }

  private tap(x: number, y: number, hit = this.app.hit(x, y)) {
    const a = this.app;
    const now = performance.now();
    const dbl = now - this.lastTap.t < 320 && Math.hypot(x - this.lastTap.x, y - this.lastTap.y) < 24;
    this.lastTap = { t: dbl ? 0 : now, x, y, id: hit };
    if (this.arcade) {
      if (dbl) a.setFrame(hit);
      this.hooks.onTap?.(hit);
      return;
    }
    if (dbl) {
      a.setFrame(hit);
      if (hit >= 0 && a.world.body(hit)?.kind !== Kind.Ship && this.prevSelected >= 0 && a.world.body(this.prevSelected)?.kind === Kind.Ship) {
        // Undo the target toggle the first tap of the double tap made.
        a.setTarget(this.prevSelected, this.prevTarget);
        a.selected = this.prevSelected;
      }
      return;
    }
    this.prevSelected = a.selected;
    this.prevTarget = a.selected >= 0 ? a.targetOf(a.selected) : -1;
    const sel = a.selected >= 0 ? a.world.body(a.selected) : undefined;
    if (hit < 0) {
      a.selected = -1;
    } else if (sel && sel.kind === Kind.Ship && hit !== sel.id && a.world.body(hit)?.kind !== Kind.Ship && a.canAim(sel.id)) {
      // With your ship selected, tapping a body targets it.
      a.setTarget(sel.id, hit);
    } else {
      a.selected = hit;
    }
    this.hooks.onTap?.();
  }
  prevSelected = -1;
  prevTarget = -1;

  private context(e: MouseEvent) {
    const a = this.app;
    if (this.arcade) return;
    const [x, y] = this.local(e);
    const hit = a.hit(x, y);
    const sel = a.selected >= 0 ? a.world.body(a.selected) : undefined;
    if (sel && sel.kind === Kind.Ship && hit >= 0 && hit !== sel.id) a.setTarget(sel.id, hit);
    else if (hit >= 0) a.selected = hit;
    this.hooks.onTap?.();
  }

  private startPinch() {
    const [p, q] = [...this.ptrs.values()];
    this.pinch0 = { d: Math.hypot(p.x - q.x, p.y - q.y), mx: (p.x + q.x) / 2, my: (p.y + q.y) / 2 };
  }

  private doPinch() {
    const [p, q] = [...this.ptrs.values()];
    if (!p || !q) return;
    const d = Math.hypot(p.x - q.x, p.y - q.y);
    const mx = (p.x + q.x) / 2, my = (p.y + q.y) / 2;
    const a = this.app;
    a.pan(mx - this.pinch0.mx, my - this.pinch0.my);
    if (this.pinch0.d > 0) a.zoomAt(mx, my, d / this.pinch0.d);
    this.pinch0 = { d, mx, my };
  }

  private wheel(e: WheelEvent) {
    e.preventDefault();
    const [x, y] = this.local(e);
    const k = e.deltaMode === 1 ? 0.05 : 0.0015;
    const f = Math.exp(-e.deltaY * k * (e.ctrlKey ? 3 : 1));
    this.app.zoomAt(x, y, f);
  }

  private key(e: KeyboardEvent, down: boolean) {
    const t = e.target as HTMLElement | null;
    if (t && (t.tagName === 'INPUT' || t.tagName === 'SELECT' || t.tagName === 'TEXTAREA')) return;
    const a = this.app;
    const k = e.key;
    if (this.arcade && !['h', 'H', '0', 'f', 'F', 'Escape'].includes(k)) {
      if (down) this.hooks.onKey?.(k, e);
      return;
    }
    if (k === 'r' || k === 'R' || k === 'Backspace') {
      if (down && !e.repeat) { a.rewinding = true; e.preventDefault(); }
      if (!down) a.rewinding = false;
      return;
    }
    if (!down) return;
    if (this.hooks.onKey?.(k, e)) { e.preventDefault(); return; }
    switch (k) {
      case ' ': a.togglePause(); break;
      case ']': case '=': case '+': case '.': a.faster(); break;
      case '[': case '-': case ',': a.slower(); break;
      case 'z': case 'Z': a.undo(); break;
      case 'f': case 'F': a.setFrame(a.selected); break;
      case 'h': case 'H': case '0': a.setFrame(-1); a.fitView(a.built.extent); a.cx = 0; a.cy = 0; if (a.ease) { a.ease.toCx = 0; a.ease.toCy = 0; } break;
      case 'Escape': if (a.aim) { a.aim = null; a.aimPred = null; this.mode = 'none'; } else a.selected = -1; break;
      case 'Tab': {
        const ships = a.world.ships.map((i) => a.world.bodies[i].id);
        if (!ships.length) break;
        const i = ships.indexOf(a.selected);
        a.selected = ships[(i + (e.shiftKey ? ships.length - 1 : 1)) % ships.length];
        break;
      }
      default: return;
    }
    e.preventDefault();
  }
}
