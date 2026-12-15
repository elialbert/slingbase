// The app: owns the session, the clock, camera/frames, selection, aiming and
// predictions. Rendering (render.ts), gestures (input.ts), DOM (hud.ts) and
// sound (audio.ts) read from it; only the session mutates the simulation.

import { Game, type GameAction, type Route } from '../game/rules';
import { build, type Built, type Look } from '../game/scenarios';
import { Session } from '../game/session';
import { predict, type Prediction } from '../sim/predict';
import { AttachMode, Kind, type Body, type Input, type SimEvent } from '../sim/world';
import { Trails } from './trails';
import { thrustCurve, type Settings } from './tuning';

export const SPEEDS = [0.25, 0.5, 1, 2, 4, 8, 16, 32, 64];
/** Skip to launch: wall time spent stepping per frame, ms (keeps the page responsive). */
const SKIP_FRAME_MS = 12;
/** Skip to launch: give up after this many game seconds. */
const SKIP_MAX = 1800;
export const STEPS_PER_SEC = 120;

export interface Aim {
  ship: number;
  /** Drag start and current, CSS px. */
  sx: number; sy: number;
  x: number; y: number;
  dvx: number; dvy: number;
  /** Candidate input shown by the current preview (null if below the dead zone). */
  candidate: Input | null;
}

export interface Ease {
  fromFrame: number;
  toFrame: number;
  t0: number;
  dur: number;
  fromCx: number; fromCy: number;
  toCx: number; toCy: number;
}

export interface Readout {
  kind: 'approach' | 'collision' | 'dock' | 'dockFail' | 'miss';
  step: number;
  body: number;
  value: number;
  /** Relative speed at the point (miss), or fuel need. */
  extra: number;
  /** dock: how it went in — a base's catch or the ship's own brake, arrival speed over gravity and the limit. */
  arrival?: { caught: boolean; excess: number; limit: number };
}

export class App {
  settings: Settings;
  built!: Built;
  session!: Session;
  rules!: Game;
  trails = new Trails();

  // Clock.
  paused = false;
  speedIdx = 2;
  acc = 0;
  alpha = 1;
  rewinding = false;
  /** Skip to launch: fast-forward until this robot launches (-1 = off). */
  skipShip = -1;
  /** ...but no further than this step. */
  skipUntil = 0;
  lastT = 0;
  realTime = 0;
  /** Positions before the latest step, by id (for interpolation). */
  prev = new Map<number, [number, number]>();

  // View.
  W = 800; H = 600; dpr = 1;
  cx = 0; cy = 0; zoom = 1;
  frame = -1; // body id; -1 = absolute (pinned star)
  ease: Ease | null = null;

  selected = -1;
  hovered = -1;
  aim: Aim | null = null;
  aimPred: Prediction | null = null;
  aimReadouts: Readout[] = [];
  coastPred: Prediction | null = null;
  coastReadouts: Readout[] = [];
  coastAt = -1e9;
  coastKey = '';
  sysPred: Prediction | null = null;
  sysAt = -1e9;
  lastRevision = -1;

  /** Events from live steps this frame (for sound/toasts). */
  frameEvents: SimEvent[] = [];
  listeners: { onEvents?: (ev: SimEvent[]) => void; onReset?: () => void; onToast?: (t: string, kind?: string) => void } = {};
  predMs = 0;
  frameMs = 0;

  constructor(settings: Settings) {
    this.settings = settings;
    this.load();
  }

  get t() { return this.settings.tuning; }
  get world() { return this.session.world; }
  get game() { return this.session.game; }
  get speed() { return SPEEDS[this.speedIdx]; }

  load() {
    const s = this.settings;
    s.rules.accel = s.tuning.accel;
    this.rules = new Game(s.rules);
    this.built = build(s.scenario, s.config, s.params, s.rules);
    this.session = new Session(this.built.world, this.built.game, this.rules);
    this.trails.clear();
    this.prev.clear();
    this.selected = -1;
    this.aim = null;
    this.aimPred = null;
    this.coastPred = null;
    this.sysPred = null;
    this.frame = -1;
    this.ease = null;
    this.acc = 0;
    this.lastRevision = -1;
    this.fitView(this.built.startExtent);
    const f = this.built.focus;
    if (f !== 1) {
      const b = this.world.body(f);
      if (b) { this.frame = f; this.cx = 0; this.cy = 0; }
    }
    if (this.built.mode === 'logistics') {
      const first = this.game.ships[0];
      if (first) this.selected = first.id;
    }
    this.recordTrails();
    this.listeners.onReset?.();
  }

  fitView(extent: number) {
    this.cx = 0; this.cy = 0;
    this.zoom = (Math.min(this.W, this.H) * 0.5) / extent;
  }

  look(id: number): Look {
    const l = this.built.looks.get(id);
    if (l) return l;
    const s = this.rules.ship(this.game, id);
    return { name: s?.name ?? `#${id}`, role: 'ship', color: [0.72, 0.96, 1.0], trail: 16 };
  }

  // ---------------------------------------------------------------- clock

  tick(now: number) {
    const t0 = performance.now();
    const realDt = this.lastT ? Math.min(Math.max((now - this.lastT) / 1000, 0), 0.1) : 0;
    this.lastT = now;
    this.realTime += realDt;
    this.frameEvents = [];
    const T = this.t;

    if (this.rewinding) this.skipShip = -1;
    if (this.skipShip >= 0) {
      this.runSkip();
    } else if (this.rewinding) {
      const back = Math.max(1, Math.round(T.rewindSpeed * STEPS_PER_SEC * realDt * Math.max(1, this.speed)));
      const target = Math.max(this.session.earliest, this.world.step - back);
      if (target < this.world.step) {
        this.session.rewindTo(target);
        this.trails.truncate(this.world.step);
        this.prev.clear();
      } else this.rewinding = false;
      this.alpha = 1;
      this.acc = 0;
    } else if (!this.paused) {
      const rate = this.speed * (this.aim ? T.aimTimeScale : 1);
      this.acc += realDt * STEPS_PER_SEC * rate;
      let n = Math.floor(this.acc);
      if (n > T.maxStepsPerFrame) { n = T.maxStepsPerFrame; this.acc = n + 0.999; }
      this.acc -= n;
      for (let k = 0; k < n; k++) {
        if (k === n - 1) this.capturePrev();
        this.session.advance(1, this.frameEvents);
        this.recordTrails();
      }
      this.alpha = n > 0 || this.prev.size ? this.acc : 1;
    } else {
      this.alpha = 1;
    }
    if (this.session.revision !== this.lastRevision) {
      this.lastRevision = this.session.revision;
      this.coastAt = -1e9;
      this.sysAt = -1e9;
    }
    if (this.selected >= 0 && !this.world.body(this.selected)) this.selected = -1;
    if (this.frame >= 0 && !this.world.body(this.frame)) { this.frame = -1; this.ease = null; }

    this.updatePredictions();
    if (this.frameEvents.length) this.listeners.onEvents?.(this.frameEvents);
    this.frameMs = performance.now() - t0;
  }

  private capturePrev() {
    this.prev.clear();
    for (const b of this.world.bodies) if (b.kind !== Kind.Rock || this.zoom > 0) this.prev.set(b.id, [b.x, b.y]);
  }

  private recordTrails() {
    const w = this.world;
    if (w.step % this.trails.every !== 0) return;
    for (const b of w.bodies) {
      if (b.kind === Kind.Rock) continue;
      this.trails.record(w.step, b.id, b.x, b.y);
    }
  }

  /** Interpolated position of a body now. */
  pos(id: number): [number, number] {
    const b = this.world.body(id);
    if (!b) return [0, 0];
    return this.posOf(b);
  }

  posOf(b: Body): [number, number] {
    if (b.attach) {
      const [hx, hy] = this.pos(b.attach.host);
      return [hx + b.attach.ox, hy + b.attach.oy];
    }
    const p = this.prev.get(b.id);
    if (!p || this.alpha >= 1) return [b.x, b.y];
    const a = this.alpha;
    return [p[0] + (b.x - p[0]) * a, p[1] + (b.y - p[1]) * a];
  }

  togglePause() { this.skipShip = -1; this.paused = !this.paused; }
  faster() { this.skipShip = -1; this.speedIdx = Math.min(SPEEDS.length - 1, this.speedIdx + 1); }
  slower() { this.skipShip = -1; this.speedIdx = Math.max(0, this.speedIdx - 1); }

  /** Start (or stop) fast-forwarding until robot `id` launches; at most SKIP_MAX game seconds. */
  skipToLaunch(id: number) {
    if (this.skipShip === id) { this.skipShip = -1; return; }
    this.skipShip = id;
    this.skipUntil = this.world.step + SKIP_MAX * STEPS_PER_SEC;
    this.paused = false;
  }

  /** True once the skipping robot has launched, stopped waiting, or the cap is reached. */
  private skipDone(): boolean {
    const s = this.rules.ship(this.game, this.skipShip);
    const b = this.world.body(this.skipShip);
    return !s || !b || !b.attach || !s.auto || !!s.fly || this.world.step >= this.skipUntil;
  }

  /** One frame of skipping: as many steps as fit in SKIP_FRAME_MS of wall time. */
  private runSkip() {
    const t0 = performance.now();
    let done = this.skipDone();
    while (!done && performance.now() - t0 < SKIP_FRAME_MS) {
      for (let k = 0; k < 16 && !done; k++) {
        this.session.advance(1, this.frameEvents);
        this.recordTrails();
        done = this.skipDone();
      }
    }
    this.prev.clear();
    this.alpha = 1;
    this.acc = 0;
    if (done) this.skipShip = -1;
  }

  /**
   * The map's ghost marker: where the selected robot's destination (and its
   * start) will stand when its launch window opens, in view coordinates of
   * the current frame at that moment. Only for the selected robot waiting on
   * autopilot with a known window; null otherwise. The massive bodies' motion
   * doesn't depend on ships, so the positions are cached per route, window
   * step and frame (rewinding or a rebuilt world don't change them).
   */
  launchGhost(): { ship: number; route: Route; window: number; to: [number, number]; from: [number, number] } | null {
    const s = this.selected >= 0 ? this.rules.ship(this.game, this.selected) : undefined;
    const n = s?.auto ? this.rules.nextLaunch(this.game, this.world, s) : null;
    if (!s || !n || n.open || !Number.isFinite(n.window) || n.window < 0.5) return null;
    const at = this.world.step + Math.round(n.window * STEPS_PER_SEC);
    const frame = this.frame;
    const c = this.ghostCache;
    if (!c || c.route !== n.route || c.at !== at || c.frame !== frame) {
      const keep = [n.route.from, n.route.to];
      if (frame >= 0) keep.push(frame);
      const w = this.world.reduced(keep);
      const sink: SimEvent[] = [];
      while (w.step < at) { w.stepOnce(sink); sink.length = 0; }
      const p = (id: number): [number, number] => { const b = w.body(id); return b ? [b.x, b.y] : [NaN, NaN]; };
      const [ox, oy] = frame >= 0 ? p(frame) : [0, 0];
      const [tx, ty] = p(n.route.to), [fx, fy] = p(n.route.from);
      this.ghostCache = { route: n.route, at, frame, to: [tx - ox, ty - oy], from: [fx - ox, fy - oy] };
    }
    const g = this.ghostCache!;
    return { ship: s.id, route: n.route, window: n.window, to: g.to, from: g.from };
  }

  private ghostCache: { route: Route; at: number; frame: number; to: [number, number]; from: [number, number] } | null = null;

  undo() {
    this.skipShip = -1;
    if (this.session.undo()) {
      this.trails.truncate(this.world.step);
      this.prev.clear();
      this.listeners.onToast?.('Undo', 'info');
    }
  }

  // ---------------------------------------------------------------- frames
  //
  // The view origin blends between the old and new frame body over
  // frameEase seconds: origin(s) = (1−e)·O_from(s) + e·O_to(s), for "now" and
  // for every trail/prediction sample, so paths glide into the new frame.

  /** Position of a frame body now (interpolated); absolute frame = 0,0. */
  frameNow(frame: number): [number, number] {
    if (frame < 0) return [0, 0];
    return this.pos(frame);
  }

  /** Eased weight of the new frame (1 when no transition). */
  easeT(): number {
    if (!this.ease) return 1;
    const u = Math.min(1, (this.realTime - this.ease.t0) / this.ease.dur);
    return u * u * (3 - 2 * u);
  }

  /** Blended origin now. */
  originNow(): [number, number] {
    const [tx, ty] = this.frameNow(this.frame);
    if (!this.ease) return [tx, ty];
    const e = this.easeT();
    const [fx, fy] = this.frameNow(this.ease.fromFrame);
    return [fx + (tx - fx) * e, fy + (ty - fy) * e];
  }

  /**
   * Blended origin at a step, given a lookup of a body's position at that
   * step (falls back to the body's current position when unknown).
   */
  originAt(step: number, lookup: (id: number, step: number) => [number, number] | null): [number, number] {
    const one = (f: number): [number, number] => (f < 0 ? [0, 0] : lookup(f, step) ?? this.frameNow(f));
    const [tx, ty] = one(this.frame);
    if (!this.ease) return [tx, ty];
    const e = this.easeT();
    const [fx, fy] = one(this.ease.fromFrame);
    return [fx + (tx - fx) * e, fy + (ty - fy) * e];
  }

  setFrame(id: number) {
    const [ox, oy] = this.originNow();
    // Absolute: blend the origin to 0 while the centre moves by the old
    // origin, so the picture starts still.
    // Body: glide the centre onto it.
    const toCx = id < 0 ? this.cx + ox : 0;
    const toCy = id < 0 ? this.cy + oy : 0;
    const from = this.ease && this.easeT() < 0.5 ? this.ease.fromFrame : this.frame;
    this.ease = { fromFrame: from, toFrame: id, t0: this.realTime, dur: Math.max(0.01, this.t.frameEase), fromCx: this.cx, fromCy: this.cy, toCx, toCy };
    this.frame = id;
  }

  /** Called each render: advances camera easing (centre). */
  updateCamera() {
    if (!this.ease) return;
    const e = this.easeT();
    this.cx = this.ease.fromCx + (this.ease.toCx - this.ease.fromCx) * e;
    this.cy = this.ease.fromCy + (this.ease.toCy - this.ease.fromCy) * e;
    if (e >= 1) this.ease = null;
  }

  // ------------------------------------------------- screen <-> world (now)

  toScreen(vx: number, vy: number): [number, number] {
    return [(vx - this.cx) * this.zoom + this.W / 2, -(vy - this.cy) * this.zoom + this.H / 2];
  }

  /** Screen → view coordinates (frame-relative). */
  toView(sx: number, sy: number): [number, number] {
    return [(sx - this.W / 2) / this.zoom + this.cx, -(sy - this.H / 2) / this.zoom + this.cy];
  }

  /** Screen position of body now. */
  bodyScreen(id: number): [number, number] {
    const [x, y] = this.pos(id);
    const [ox, oy] = this.originNow();
    return this.toScreen(x - ox, y - oy);
  }

  zoomAt(sx: number, sy: number, factor: number) {
    const [vx, vy] = this.toView(sx, sy);
    this.zoom = Math.min(Math.max(this.zoom * factor, 0.05), 4000);
    const [nx, ny] = this.toView(sx, sy);
    this.cx += vx - nx;
    this.cy += vy - ny;
    if (this.ease) { this.ease.toCx += vx - nx; this.ease.toCy += vy - ny; this.ease.fromCx += vx - nx; this.ease.fromCy += vy - ny; }
  }

  pan(dx: number, dy: number) {
    this.cx -= dx / this.zoom;
    this.cy += dy / this.zoom;
    if (this.ease) { this.ease.toCx -= dx / this.zoom; this.ease.toCy += dy / this.zoom; this.ease.fromCx -= dx / this.zoom; this.ease.fromCy += dy / this.zoom; }
  }

  drawRadius(b: Body): number {
    const role = this.look(b.id).role;
    const T = this.t;
    const min = role === 'star' ? 9 : role === 'planet' ? T.minPlanetPx : role === 'moon' ? T.minMoonPx : role === 'rock' ? 1.2 : 3;
    return Math.max(b.radius * this.zoom, min);
  }

  /** Body under a screen point (ships first, then by distance), or -1. */
  hit(sx: number, sy: number, slop = 22): number {
    let best = -1, bestD = Infinity, bestShip = false;
    for (const b of this.world.bodies) {
      const [x, y] = this.bodyScreen(b.id);
      const d = Math.hypot(x - sx, y - sy);
      const r = Math.max(this.drawRadius(b), b.kind === Kind.Rock ? 8 : slop);
      if (d > r) continue;
      const ship = b.kind === Kind.Ship;
      if ((ship && !bestShip) || (ship === bestShip && d < bestD)) { best = b.id; bestD = d; bestShip = ship; }
    }
    return best;
  }

  // ---------------------------------------------------------------- aiming

  leadSteps(): number {
    if (this.paused) return 0;
    const rate = this.speed * this.t.aimTimeScale;
    if (rate <= 0) return 0;
    return Math.max(1, Math.ceil(this.t.leadSec * STEPS_PER_SEC * rate));
  }

  /** Δv for a drag (CSS px, screen y down). */
  dragToDv(dx: number, dy: number): [number, number] {
    const len = Math.hypot(dx, dy);
    const f = thrustCurve(this.t, len);
    if (f <= 0) return [0, 0];
    const mag = this.t.maxDv * f;
    const ux = dx / len, uy = -dy / len; // world y up
    const s = this.t.thrustStyle === 'slingshot' ? -1 : 1;
    return [ux * mag * s, uy * mag * s];
  }

  canAim(id: number): boolean {
    const b = this.world.body(id);
    if (!b || b.kind !== Kind.Ship) return false;
    if (b.attach && b.attach.mode === AttachMode.Crash) return false;
    const s = this.rules.ship(this.game, id);
    if (s?.fly) return false; // a robot flying its route
    return true;
  }

  makeCandidate(ship: number, dvx: number, dvy: number): Input | null {
    const dv = Math.hypot(dvx, dvy);
    if (dv <= 0) return null;
    const step = this.world.step + this.leadSteps();
    if (this.t.burnMode === 'impulse') return { kind: 'impulse', ship, step, dvx, dvy };
    return { kind: 'burn', ship, step, dx: dvx / dv, dy: dvy / dv, dv, accel: this.t.accel };
  }

  releaseAim() {
    const a = this.aim;
    this.aim = null;
    if (!a || !a.candidate) { this.aimPred = null; return false; }
    let c = a.candidate;
    if (c.step < this.world.step) c = this.makeCandidate(a.ship, a.dvx, a.dvy)!;
    this.session.commitInput(c);
    this.aimPred = null;
    this.coastAt = -1e9;
    return true;
  }

  setTarget(ship: number, target: number) {
    const b = this.world.body(ship);
    if (!b) return;
    const t = b.target === target ? -1 : target;
    this.session.commitInput({ kind: 'target', ship, step: this.world.step, target: t });
    // Apply at once when paused so the HUD/preview reflect it.
    this.coastAt = -1e9;
    this.pendingTarget.set(ship, t);
  }
  /** Targets committed but not yet applied by the engine (they apply on the next step). */
  pendingTarget = new Map<number, number>();

  targetOf(ship: number): number {
    const p = this.pendingTarget.get(ship);
    const b = this.world.body(ship);
    if (p !== undefined) {
      // Drop once the engine has it (or the step moved on).
      if (b && this.session.futureInputs().every((i) => !(i.kind === 'target' && i.ship === ship))) this.pendingTarget.delete(ship);
      else return p;
    }
    return b ? b.target : -1;
  }

  /**
   * Assist: commits the smallest burn (Newton step, ≤ maxDv) that puts the
   * predicted closest approach on the target. Returns its Δv, 0 if no burn helps.
   */
  correctCourse(ship: number, maxDv = 6): number {
    const b = this.world.body(ship);
    const tgt = this.targetOf(ship);
    if (!b || b.attach || tgt < 0) return 0;
    if (b.target !== tgt) this.session.advance(1, this.frameEvents); // let a pending target apply
    const budget = Math.min(maxDv, Number.isFinite(b.fuel) ? b.fuel : maxDv);
    const fix = this.rules.correction(this.world, ship, tgt, Math.round(this.t.horizonSec * STEPS_PER_SEC), budget);
    if (!fix) return 0;
    this.session.commitInput(fix);
    this.coastAt = -1e9;
    return fix.dv;
  }

  action(a: GameAction) {
    this.session.commitAction(a);
    // Actions apply on the next step; when paused, take one step so they show.
    if (this.paused) {
      this.capturePrev();
      this.session.advance(1, this.frameEvents);
      this.recordTrails();
    }
  }

  // ---------------------------------------------------------- predictions

  private updatePredictions() {
    const T = this.t;
    const horizon = Math.round(T.horizonSec * STEPS_PER_SEC);
    const every = Math.max(1, Math.round(T.sampleEvery));
    const t0 = performance.now();
    // Aim preview, every frame.
    if (this.aim) {
      const a = this.aim;
      const [dvx, dvy] = this.dragToDv(a.x - a.sx, a.y - a.sy);
      a.dvx = dvx; a.dvy = dvy;
      a.candidate = this.makeCandidate(a.ship, dvx, dvy);
      const extra = this.session.futureInputs().filter((i) => i.step >= this.world.step && i.kind !== 'spawn');
      if (a.candidate) extra.push(a.candidate);
      const tgt = this.targetOf(a.ship);
      const track = [a.ship];
      if (tgt >= 0) track.push(tgt);
      try {
        this.aimPred = predict(this.world, extra, horizon, every, track, true);
        this.aimReadouts = this.readouts(this.aimPred, a.ship, tgt);
      } catch { this.aimPred = null; }
    }
    // Coast preview of the selection, refreshed periodically.
    const sel = this.selected;
    const key = `${sel}:${this.targetOf(sel)}:${this.session.log.length}:${horizon}:${every}`;
    if (sel >= 0 && !this.aim && (this.realTime - this.coastAt > T.coastRefresh || key !== this.coastKey)) {
      this.coastAt = this.realTime;
      this.coastKey = key;
      const b = this.world.body(sel);
      if (b) {
        const extra = this.session.futureInputs().filter((i) => i.step >= this.world.step && i.kind !== 'spawn');
        const tgt = this.targetOf(sel);
        if (b.kind === Kind.Ship && tgt !== b.target && tgt >= -1) extra.push({ kind: 'target', ship: sel, step: this.world.step, target: tgt });
        const track = [sel];
        if (tgt >= 0) track.push(tgt);
        try {
          this.coastPred = predict(this.world, extra, horizon, every, track, true);
          this.coastReadouts = b.kind === Kind.Ship ? this.readouts(this.coastPred, sel, tgt) : [];
        } catch { this.coastPred = null; }
      }
    }
    if (sel < 0) this.coastPred = null;
    // System futures (massive bodies), when nothing is selected.
    if (T.showFutures && this.realTime - this.sysAt > 0.5) {
      this.sysAt = this.realTime;
      this.sysPred = predict(this.world, [], Math.round(T.futureSec * STEPS_PER_SEC), 8, [], true);
    }
    this.predMs = this.predMs * 0.9 + (performance.now() - t0) * 0.1;
  }

  /** Closest approaches, collisions, docking and target miss distance from a prediction. */
  readouts(p: Prediction, ship: number, target: number): Readout[] {
    const out: Readout[] = [];
    let end = Infinity;
    for (const e of p.events) {
      if (e.type === 'collision' && e.body === ship) { out.push({ kind: 'collision', step: e.step, body: e.with, value: 0, extra: 0 }); end = Math.min(end, e.step); }
      else if (e.type === 'docked' && e.ship === ship) {
        let arrival: Readout['arrival'];
        for (const q of p.events) if (q.type === 'dockBraking' && q.ship === ship && q.step <= e.step) arrival = { caught: q.caught, excess: q.excess, limit: q.limit };
        out.push({ kind: 'dock', step: e.step, body: e.body, value: e.cost, extra: 0, arrival });
        end = Math.min(end, e.step);
      }
      else if (e.type === 'dockFailed' && e.ship === ship) out.push({ kind: 'dockFail', step: e.step, body: e.body, value: e.need, extra: e.reason === 'fast' ? 1 : 0 });
    }
    const sb = this.world.body(ship);
    const home = sb ? (sb.attach ? sb.attach.host : sb.departing) : -1;
    for (const e of p.events) {
      if (e.type === 'closestApproach' && e.ship === ship && e.step < end && e.body !== 1) {
        if (e.body === home && e.step - this.world.step < 4 * STEPS_PER_SEC) continue; // leaving it
        const b = p.final.body(e.body);
        if (b && out.filter((r) => r.kind === 'approach').length < 3) out.push({ kind: 'approach', step: e.step, body: e.body, value: e.distance / b.radius, extra: 0 });
      }
    }
    // Target miss distance if it doesn't dock.
    if (target >= 0 && !out.some((r) => r.kind === 'dock')) {
      const st = p.tracks.get(ship), tt = p.tracks.get(target);
      if (st && tt) {
        let best = Infinity, bk = -1;
        for (let k = 0; k < p.steps.length; k++) {
          if (p.steps[k] > end) break;
          const d = Math.hypot(st[2 * k] - tt[2 * k], st[2 * k + 1] - tt[2 * k + 1]);
          if (d < best) { best = d; bk = k; }
        }
        if (bk > 0) {
          // Relative speed at closest sample, by finite difference.
          const k2 = Math.min(bk + 1, p.steps.length - 1), k1 = Math.max(bk - 1, 0);
          const dts = (p.steps[k2] - p.steps[k1]) / STEPS_PER_SEC;
          const rvx = (st[2 * k2] - tt[2 * k2] - (st[2 * k1] - tt[2 * k1])) / dts;
          const rvy = (st[2 * k2 + 1] - tt[2 * k2 + 1] - (st[2 * k1 + 1] - tt[2 * k1 + 1])) / dts;
          out.push({ kind: 'miss', step: p.steps[bk], body: target, value: best, extra: Math.hypot(rvx, rvy) });
        }
      }
    }
    return out;
  }
}
