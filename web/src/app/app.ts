// The app: owns the session, the clock, camera/frames, selection, aiming and
// predictions. Rendering (render.ts), gestures (input.ts), the panel (panel.ts) and
// sound (audio.ts) read from it; only the session mutates the simulation.

import { Game, primaryOf, type GameAction, type Route } from '../game/rules';
import { build, type Built, type Look } from '../game/scenarios';
import { Session, type Checkpoint } from '../game/session';
import { type Prediction } from '../sim/predict';
import { Forecast } from '../sim/forecast';
import { railFutures } from '../sim/rails';
import { Follower } from './follow';
import { ForecastRunner } from './runner';
import { AttachMode, Kind, type Body, type Input, type SimEvent } from '../sim/world';
import { Trails } from './trails';
import { thrustCurve, type Settings } from './tuning';
import { findTethers, missTo, type Tether } from './tether';
import { TripDesk } from './tripdesk';
import { burnDrag, burnSteps, dragBurn, draftFlaw, draftInputs, draftMoves, keepApart, pickStep, type Burn, type Draft, type Flaw } from './draft';
import { snapGen, type Snap } from './snap';
import { findCrossings, findGhosts, makeRibbon, pathAt, ribbonHalfWidth, secFrom, verdictShows, type Crossing, type Ghost, type Ribbon } from './shift';
import { ARCADE_LOOK } from './arcadelook';

export const SPEEDS = [0.25, 0.5, 1, 2, 4, 8, 16, 32, 64];
/** Skip to launch: wall time spent stepping per frame, ms (keeps the page responsive). */
const SKIP_FRAME_MS = 12;
/** Skip to launch: give up after this many game seconds. */
const SKIP_MAX = 1800;
export const STEPS_PER_SEC = 120;
/** A pass by the body a robot is leaving counts only after this many seconds of its path (readouts, tethers). */
const LEAVE_SEC = 4;
/** Tethers: a newcomer must beat an incumbent's miss ratio by this fraction to replace it (no flicker). */
const TETHER_MARGIN = 0.15;
/** Coasting tethers are rebuilt at most this often, real seconds (the coast path moves every frame). */
const COAST_TETHER_SEC = 0.25;
/** The snap search starts over once the finger has moved this many px from where it started. */
const SNAP_STILL_PX = 2;
/** Shift view: ghosts in the ribbon are worked out again at most this often, real seconds (the aim path changes every step). */
const GHOST_SEC = 0.05;
/** Shift view without a worker: once the aim path is whole, it gets this share of the aim budget; the ribbon's side paths the rest. */
const CENTRE_SHARE = 0.6;
/** The ribbon's side paths sample this many times more coarsely than the aim path. */
const SIDE_EVERY = 2;
/** The coasting ribbon's side paths are made again every this many steps. */
const COAST_RIBBON_STEPS = 120;
/** Most crossings (streak pieces with a body's ghost) at once. */
const CROSS_MAX = 16;
/** The shift view sizes the aim slice to fit this frame (ms, 60 Hz) times this share, but no less than AIM_MIN_MS (App.aimBudget). */
const FRAME_MS = 1000 / 60, FRAME_SHARE = 0.7, AIM_MIN_MS = 3;

export interface Aim {
  ship: number;
  /** Drag start and current, CSS px. */
  sx: number; sy: number;
  x: number; y: number;
  dvx: number; dvy: number;
  /** Candidate input shown by the current preview (null if below the dead zone). */
  candidate: Input | null;
  /** Snapped to a catch (ARCADE_APP.snap): while set, it is the burn shown and the one a release commits. */
  snap?: AimSnap | null;
}

export interface AimSnap {
  dvx: number; dvy: number;
  /** The screen point that maps to this burn: the snap holds while the finger stays near it. */
  x: number; y: number;
  /** The body it docks with. */
  body: number;
  candidate: Input;
  /** The world it was made for (step, revision, inputs): it lapses if that changes. */
  key: string;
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

/** A docked robot's drawn spot catching up with a jump in its real one: time constant, and the slowest it glides (rad/s). */
const DOCK_EASE_SEC = 0.12;
const DOCK_GLIDE_RAD_PER_SEC = 1.5;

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
  /**
   * Where each docked robot is drawn on its host (offset angle and distance), eased toward
   * the real spot: a robot the autopilot moves to its launch pad (Rules ridePad) slides
   * round the planet instead of jumping. Display only; the sim's offsets are untouched.
   */
  private docks = new Map<number, { host: number; ang: number; r: number }>();

  // View.
  W = 800; H = 600; dpr = 1;
  cx = 0; cy = 0; zoom = 1;
  frame = -1; // body id; -1 = absolute (pinned star)
  ease: Ease | null = null;

  selected = -1;
  hovered = -1;
  /** Arcade: any robot can be grabbed, even one flying its lane. */
  grabAny = false;
  /** Bodies not drawn or hit-tested (arcade: wrecks and abandoned robots). */
  hidden = new Set<number>();
  aim: Aim | null = null;
  /** The plan being drawn up (LabSettings.editor 'draft'); while there is one the clock stands still. */
  draft: Draft | null = null;
  /** The draft shown is this version, whole, and can be flown as drawn: the only time it may be launched. */
  draftReady = false;
  /** realTime of the draft's last change. */
  draftAt = 0;
  draftFlaw: Flaw | null = null;
  /** Trips by time (Rules.trips): finds the draft's burn from its target and arrival. */
  readonly desk = new TripDesk(this);
  /** The draft's path without its later burn, to slide that burn along. */
  draftBase: Prediction | null = null;
  private draftBaseFollow = new Follower();
  /** A run that failed (sortiewatch.ts): the clock stands still until a retry, a restart or a rewind. */
  failed: 'crash' | 'stranded' | 'lost' | null = null;
  /** Fast coast (LabSettings.fastCoast): on until the next burn, pass, dock or failure. */
  fast = false;
  /** Just before the last departure from home, for a retry. */
  checkpoint: Checkpoint | null = null;
  /** Bumped when a setting changes: forecasts made before are stale. */
  settingsV = 0;
  aimPred: Prediction | null = null;
  aimReadouts: Readout[] = [];
  coastPred: Prediction | null = null;
  coastReadouts: Readout[] = [];
  /** Nearest misses on the aim's and the coasting robot's paths (tether.ts), best first. */
  aimTethers: Tether[] = [];
  coastTethers: Tether[] = [];
  private aimTetherV = -1;
  /**
   * The shift view (docs/core-loop.md, Part 1.5; shift.ts): the ribbon between the aim's two side
   * paths, the ghosts in it, how far the view is eased in (0..1), and how far ahead it looks (steps).
   */
  ribbon: Ribbon | null = null;
  aimGhosts: Ghost[] = [];
  /** Where the aim path crosses each body's orbit (shift.ts findCrossings), with the ghosts' cadence. */
  aimCrossings: Crossing[] = [];
  shiftK = 0;
  /** The shift view's ribbon, ghosts and crossings are of the selected robot in flight (not an aim). */
  shiftCoast = false;
  shiftSteps = 0;
  private ribbonV = '';
  private ghostV = '';
  private ghostAt = -1e9;
  private coastTetherFrom: unknown = null;
  private coastTetherAt = -1e9;
  /** The snap search under way (snap.ts), for the finger near where it started. */
  private snapJob: { aim: Aim; x: number; y: number; key: string; gen: Generator<void, Snap | null>; fs: Forecast[] } | null = null;
  /** Where a search came back empty: no new one until the finger moves. */
  private snapDone: { aim: Aim; x: number; y: number; key: string } | null = null;
  /** Previews that follow the world forward instead of being recomputed (see follow.ts). */
  /** Forecast worker (Phase 4): new previews fill there; null without workers or with `?noworker`. */
  runner = ForecastRunner.make();
  // The aim path stays on this thread: it is redrawn as the finger moves, a budgeted slice a frame (see updatePredictions).
  aimFollow = new Follower();
  coastFollow = new Follower(this.runner, 'coast');
  /** The shift view's side paths (the finger moved ribbonPx either way across the drag): in the worker when there is one. */
  ribbonL = new Follower(this.runner, 'ribbonL');
  ribbonR = new Follower(this.runner, 'ribbonR');
  private aimVersion = -1;
  private coastVersion = -1;
  private coastTgt = -1;
  /** Engine steps the previews ran this frame, and their ms. */
  predSteps = 0;
  predFrameMs = 0;
  sysPred: Prediction | null = null;
  sysAt = -1e9;
  lastRevision = -1;

  /** Events from live steps this frame (for sound/toasts). */
  frameEvents: SimEvent[] = [];
  listeners: { onEvents?: (ev: SimEvent[]) => void; onReset?: () => void; onToast?: (t: string, kind?: string) => void; onSnap?: () => void; onRetry?: () => void } = {};
  predMs = 0;
  frameMs = 0;
  /** Drawing's ms a frame (smoothed; the renderer sets it) and the rest of a tick besides previews. */
  drawMs = 0;
  restMs = 0;
  /** Real steps (engine + rules) this frame, and their ms. */
  simSteps = 0;
  simMs = 0;
  /** Robot plan work this frame (Game.work), ms, and plans still unfinished. */
  planMs = 0;
  plansLeft = 0;

  constructor(settings: Settings) {
    this.settings = settings;
    this.load();
  }

  get t() { return this.settings.tuning; }
  get world() { return this.session.world; }
  get game() { return this.session.game; }
  get speed() { return SPEEDS[this.speedIdx]; }
  /** Extra clock rate on top of speed (arcade: faster when zoomed out). */
  timeScale = 1;

  load() {
    const s = this.settings;
    s.rules.accel = s.tuning.accel;
    this.rules = new Game(s.rules);
    this.built = build(s.scenario, s.config, s.params, s.rules);
    this.session = new Session(this.built.world, this.built.game, this.rules);
    this.trails.clear();
    this.prev.clear(); this.docks.clear();
    this.selected = -1;
    this.hidden.clear();
    this.aim = null;
    this.draft = null; this.draftReady = false; this.draftFlaw = null; this.draftBase = null;
    this.draftBaseFollow.clear();
    this.failed = null; this.fast = false; this.checkpoint = null; this.rewinding = false;
    this.aimPred = null;
    this.coastPred = null;
    this.aimTethers = []; this.coastTethers = [];
    this.snapJob = null; this.snapDone = null;
    this.aimFollow.clear();
    this.coastFollow.clear();
    this.clearRibbon();
    this.shiftK = 0;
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
    if (this.built.mode !== 'sandbox') {
      const first = this.game.ships[0];
      if (first) this.selected = first.id;
    }
    this.recordTrails();
    this.listeners.onReset?.();
  }

  /** What is being aimed, by either editor: the robot, and the burn a drag is changing. */
  get editing(): { ship: number; dvx: number; dvy: number } | null {
    if (this.aim) return this.aim;
    const d = this.draft;
    return d ? { ship: d.ship, dvx: d.burn.x, dvy: d.burn.y } : null;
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
    this.simSteps = 0;
    this.simMs = 0;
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
        this.prev.clear(); this.docks.clear();
      } else this.rewinding = false;
      this.alpha = 1;
      this.acc = 0;
    } else if (this.draft || this.failed) {
      this.alpha = 1;
      this.acc = 0;
    } else if (!this.paused) {
      const rate = this.speed * this.timeScale * (this.aim ? T.aimTimeScale : 1) * (this.fast ? Math.max(1, this.settings.lab?.fastCoast ?? 1) : 1);
      this.acc += realDt * STEPS_PER_SEC * rate;
      let n = Math.floor(this.acc);
      if (n > T.maxStepsPerFrame) { n = T.maxStepsPerFrame; this.acc = n + 0.999; }
      this.acc -= n;
      const s0 = performance.now();
      for (let k = 0; k < n; k++) {
        if (k === n - 1 || this.fast) this.capturePrev();
        const from = this.frameEvents.length;
        this.session.advance(1, this.frameEvents);
        this.recordTrails();
        if (this.fast && this.fastStops(from)) { this.fast = false; this.acc = 0; break; }
      }
      this.simMs = performance.now() - s0;
      this.simSteps = n;
      this.alpha = n > 0 || this.prev.size ? this.acc : 1;
    } else {
      this.alpha = 1;
    }
    this.easeDocks(realDt);
    // The shift view eases in on aim start and out on release (a display fade; the sim doesn't see it).
    const want = (this.aim || this.draft) && this.settings.arcade?.shift ? 1 : 0;
    const es = ARCADE_LOOK.shift.easeSec;
    this.shiftK = es > 0 ? Math.max(0, Math.min(1, this.shiftK + Math.sign(want - this.shiftK) * realDt / es)) : want;
    if (this.session.revision !== this.lastRevision) {
      this.lastRevision = this.session.revision;
      this.sysAt = -1e9;
    }
    if (this.selected >= 0 && !this.world.body(this.selected)) this.selected = -1;
    if (this.frame >= 0 && !this.world.body(this.frame)) { this.frame = -1; this.ease = null; }

    // Robot plans asked for ahead (Rules.planLatency): a slice of work per frame, so no step has to.
    const p0 = performance.now();
    this.plansLeft = this.rules.work(this.game, T.planBudgetMs);
    this.planMs = performance.now() - p0;

    this.updatePredictions();
    if (this.frameEvents.length) this.listeners.onEvents?.(this.frameEvents);
    this.frameMs = performance.now() - t0;
    this.restMs = this.restMs * 0.9 + Math.max(0, this.frameMs - this.predFrameMs) * 0.1;
  }

  /**
   * The aim's prediction slice this frame, ms. With the shift view on, drawing costs more, so the slice
   * is what a 60 Hz frame leaves after drawing and the rest of the tick (never more than aimBudgetMs,
   * never under AIM_MIN_MS): the preview fills in a little slower on a slow device instead of the
   * frame rate dropping. With the view off it is aimBudgetMs as before.
   */
  aimBudget(): number {
    const T = this.t;
    if (!this.settings.arcade?.shift) return T.aimBudgetMs;
    return Math.min(T.aimBudgetMs, Math.max(AIM_MIN_MS, FRAME_MS * FRAME_SHARE - this.drawMs - this.restMs));
  }

  /** Whether the events since `from` hold something about the pilot worth slowing down for. */
  private fastStops(from: number): boolean {
    const me = this.game.pilot, left = this.world.body(me)?.departing ?? -1;
    for (let k = from; k < this.frameEvents.length; k++) {
      const e = this.frameEvents[k];
      if (e.type === 'collision') { if (e.body === me) return true; continue; }
      if (!('ship' in e) || e.ship !== me) continue;
      if (e.type === 'encounterBegan') { if (e.body !== left) return true; }
      else if (e.type === 'docked' || e.type === 'dockFailed' || e.type === 'burnStart' || e.type === 'launched' || e.type === 'outOfFuel') return true;
    }
    return false;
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

  /** Eases each docked robot's drawn spot toward its real one (see `docks`); new or re-hosted ones snap. */
  private easeDocks(realDt: number) {
    const seen = new Set<number>();
    for (const b of this.world.bodies) {
      if (b.kind !== Kind.Ship || !b.attach) continue;
      seen.add(b.id);
      const ang = Math.atan2(b.attach.oy, b.attach.ox), r = Math.hypot(b.attach.ox, b.attach.oy);
      const d = this.docks.get(b.id);
      if (!d || d.host !== b.attach.host) { this.docks.set(b.id, { host: b.attach.host, ang, r }); continue; }
      let da = ang - d.ang;
      da -= Math.round(da / (2 * Math.PI)) * 2 * Math.PI;
      // Small moves (a pad turning with its planet) are followed exactly; a jump glides, fast then settling.
      const k = 1 - Math.exp(-realDt / DOCK_EASE_SEC);
      const step = (x: number, min: number) => Math.abs(x) <= min ? x : Math.sign(x) * Math.max(Math.abs(x) * k, Math.min(Math.abs(x), min));
      d.ang += step(da, DOCK_GLIDE_RAD_PER_SEC * realDt);
      d.r += step(r - d.r, r * DOCK_GLIDE_RAD_PER_SEC * realDt);
    }
    for (const id of this.docks.keys()) if (!seen.has(id)) this.docks.delete(id);
  }

  posOf(b: Body): [number, number] {
    if (b.attach) {
      const [hx, hy] = this.pos(b.attach.host);
      const d = b.kind === Kind.Ship ? this.docks.get(b.id) : undefined;
      if (d && d.host === b.attach.host) return [hx + Math.cos(d.ang) * d.r, hy + Math.sin(d.ang) * d.r];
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
    this.prev.clear(); this.docks.clear();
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
      this.prev.clear(); this.docks.clear();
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

  /** A ship's home body: the one it's parked on, or the one it's still leaving; -1 if none. */
  homeOf(ship: number): number {
    const b = this.world.body(ship);
    if (!b || b.kind !== Kind.Ship) return -1;
    return b.attach ? b.attach.host : b.departing;
  }

  /**
   * The body a ship's current trip started from: its host while docked, else
   * where the flight in progress launched. (Not homeOf, which is the body
   * it's parked on or still leaving.)
   */
  tripStart(ship: number): number {
    const b = this.world.body(ship);
    if (!b) return -1;
    if (b.attach && b.attach.mode !== AttachMode.Crash) return b.attach.host;
    return this.rules.ship(this.game, ship)?.rec?.from ?? -1;
  }

  /** True when the predicted path ends caught by the body it left: a shot that goes nowhere (a dud). */
  fallsBack(ship: number, readouts: Readout[]): boolean {
    const home = this.tripStart(ship);
    return home >= 0 && readouts.some((r) => r.kind === 'dock' && r.body === home);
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
      if (this.hidden.has(b.id)) continue;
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

  // ---------------------------------------------------------------- drafts

  /**
   * Opens the draft editor on a ship and freezes the clock at this step. What is left of the course it
   * is flying is taken up as the draft; the course itself stays until a launch replaces it.
   */
  startDraft(ship: number): boolean {
    if (this.draft || this.failed || this.rewinding || !this.canAim(ship)) return false;
    const b = this.world.body(ship)!, now = this.world.step;
    this.fast = false;
    this.skipShip = -1;
    this.aim = null;
    const d: Draft = {
      ship, baseStep: now, revision: this.session.revision, version: 0, burn: { x: 0, y: 0 }, node: null, sel: 'burn',
      wait: this.world.burns.reduce((n, u) => (u.ship === ship && u.brake === undefined ? Math.max(n, burnSteps(u.remaining, u.accel)) : n), 0),
      // With autoDock the engine sets targets by itself; only a locked one was anybody's choice.
      target: this.world.config.autoDock && !b.targetLock ? -1 : b.target,
      wasPaused: this.paused, hadCourse: false, target0: -1,
    };
    const mine = new Set(this.session.futureInputs(ship));
    for (const i of this.session.futureInputs()) {
      if (mine.has(i) || i.kind === 'spawn' || i.kind === 'base' || i.ship !== ship) continue;
      d.hadCourse = true;
      if (i.kind === 'target') { d.target = i.target; continue; }
      const v = i.kind === 'burn' ? { x: i.dx * i.dv, y: i.dy * i.dv } : i.kind === 'impulse' ? { x: i.dvx, y: i.dvy } : null;
      if (!v) continue;
      if (i.step <= now) d.burn = v;
      else { d.node = { ...v, at: i.step - now }; d.sel = 'node'; }
    }
    if (TripDesk.on(this)) {
      // The desk draws up the burns; a robot on a rock most likely wants to go home.
      d.burn = { x: 0, y: 0 }; d.node = null; d.sel = 'burn';
      const home = this.game.markets[0]?.body ?? -1;
      if (b.attach) d.target = b.attach.host !== home ? home : -1;
      this.desk.touched = false; this.desk.leaveNow = false; this.desk.arr = -1;
    }
    d.target0 = d.target;
    this.selected = ship;
    this.draft = d;
    this.acc = 0;
    this.alpha = 1;
    this.prev.clear();
    this.draftReady = false;
    this.draftAt = this.realTime;
    this.sysAt = -1e9; // the planets' paths from this very step, not a moment later
    return true;
  }

  /** The robot the edit button plans for: the one selected, or else the player's own; -1 when it can't be aimed. */
  editable(): number {
    const id = this.selected >= 0 && this.canAim(this.selected) ? this.selected : this.game.pilot;
    return this.canAim(id) ? id : -1;
  }

  /** Changes the draft; what is on screen for the version before can no longer be launched. */
  editDraft(f: (d: Draft) => void) {
    const d = this.draft;
    if (!d) return;
    f(d);
    keepApart(this.t, d);
    d.version++;
    this.draftReady = false;
    this.draftAt = this.realTime;
  }

  /** The burn a drag or a key edits. */
  draftBurn(): Burn | null {
    const d = this.draft;
    return d ? (d.sel === 'node' && d.node ? d.node : d.burn) : null;
  }

  setDraftBurn(v: Burn) {
    this.editDraft((d) => { const b = d.sel === 'node' && d.node ? d.node : d.burn; b.x = v.x; b.y = v.y; });
  }

  /** Bodies that can be chosen to catch the robot: anything with a ring but the one it sits on. */
  canTarget(id: number): boolean {
    const b = this.world.body(id), d = this.draft;
    if (!b || !d || b.kind === Kind.Ship || b.pinned || !(b.radius > 0) || this.hidden.has(id)) return false;
    return this.world.body(d.ship)?.attach?.host !== id;
  }

  /** Puts the later burn at `step` (moving it if there is one). It starts as no burn at all. */
  setNode(step: number) {
    if ((this.settings.lab?.nodes ?? 0) < 1) return;
    this.editDraft((d) => {
      const at = Math.max(1, Math.round(step) - d.baseStep);
      if (d.node) d.node.at = at; else d.node = { x: 0, y: 0, at };
      d.sel = 'node';
    });
  }

  /** Leaves the editor, the course (if any) as it was. */
  cancelDraft() { if (this.draft) this.closeDraft(); }

  private closeDraft() {
    this.paused = this.draft!.wasPaused;
    this.draft = null;
    this.draftReady = false;
    this.draftFlaw = null;
    this.draftBase = null;
    this.draftBaseFollow.clear();
    this.acc = 0;
    this.prev.clear();
  }

  /**
   * Commits the draft as one logged course and leaves the editor. Only ever what has been forecast and
   * shown whole (draftReady): a launch pressed sooner does nothing. Leaving home for good
   * takes a checkpoint first, before the course is in the log.
   */
  commitDraft(): boolean {
    const d = this.draft;
    if (!d || !this.draftReady) return false;
    const now = this.world.step, b = this.world.body(d.ship);
    if (this.checkpoint && this.checkpoint.step > now) this.checkpoint = null;
    if (b?.attach && this.rules.market(this.game, b.attach.host) && !d.hadCourse) this.checkpoint = this.session.checkpoint();
    if (d.load) this.session.commitAction({ kind: 'load', ship: d.ship, load: d.load });
    this.session.commitAction({ kind: 'course', ship: d.ship, inputs: draftInputs(this.t, d) });
    this.closeDraft();
    return true;
  }

  /** Back to just before the last departure from home; false if there was none. */
  retry(): boolean {
    const c = this.checkpoint;
    if (!c || c.step > this.world.step) return false;
    if (this.draft) this.closeDraft();
    this.session.restore(c);
    this.failed = null; this.fast = false; this.rewinding = false; this.paused = false;
    this.aim = null;
    this.hidden.clear();
    this.trails.truncate(this.world.step);
    this.prev.clear(); this.docks.clear();
    this.acc = 0; this.alpha = 1;
    this.aimFollow.clear(); this.coastFollow.clear(); this.clearRibbon();
    this.coastPred = null; this.coastReadouts = []; this.coastTethers = [];
    this.selected = this.game.pilot;
    this.listeners.onRetry?.();
    return true;
  }

  /** Screen points of a path's samples as they are drawn, up to `end` (a step). */
  pathScreen(p: Prediction, ship: number, end = Infinity): number[] {
    const tr = p.tracks.get(ship), out: number[] = [];
    if (!tr || p.steps.length < 2) return out;
    const every = p.steps[1] - p.steps[0];
    const at = (id: number, step: number): [number, number] | null => {
      const t = p.tracks.get(id), k = Math.round((step - p.steps[0]) / every);
      return t && k >= 0 && k < p.steps.length ? [t[2 * k], t[2 * k + 1]] : null;
    };
    for (let k = 0; k < p.steps.length && p.steps[k] <= end; k++) {
      const [ox, oy] = this.originAt(p.steps[k], at);
      out.push(...this.toScreen(tr[2 * k] - ox, tr[2 * k + 1] - oy));
    }
    return out;
  }

  /** Where the later burn sits on screen, or null for none. One the path doesn't reach sits at its end, to be seen and dragged back. */
  nodeScreen(): [number, number] | null {
    const d = this.draft, p = this.aimPred;
    if (!d?.node || !p || p.steps.length < 2) return null;
    const step = Math.min(d.baseStep + d.node.at, p.steps[p.steps.length - 1]);
    const w = pathAt(p, d.ship, step);
    if (!w) return null;
    const [ox, oy] = this.originAt(step, (id, s) => pathAt(p, id, s));
    return this.toScreen(w[0] - ox, w[1] - oy);
  }

  /**
   * The step on the draft's path under a screen point, for placing the later burn (`near` -1) or
   * sliding it (`near`: the step it is at, so a crossing doesn't swap it to another lap).
   */
  pickOnPath(x: number, y: number, within: number, near = -1): number {
    const d = this.draft, p = d?.node ? this.draftBase ?? this.aimPred : this.aimPred;
    if (!d || !p) return -1;
    let end = Infinity;
    for (const e of p.events) if ((e.type === 'docked' && e.ship === d.ship) || (e.type === 'collision' && e.body === d.ship)) end = Math.min(end, e.step - 1);
    const hit = pickStep(this.pathScreen(p, d.ship, end), p.steps, x, y, within, near, near >= 0 ? 2 : 0);
    return hit ? Math.max(d.baseStep + 1, hit.step) : -1;
  }

  /** What home's launcher adds, free, to the draft's first departure (Config.launchEscape), world Δv; 0 away from home. */
  driverPush(): number {
    const d = this.draft, c = this.world.config, s = d ? this.world.body(d.ship) : undefined;
    const host = s?.attach ? this.world.body(s.attach.host) : undefined;
    const v = d && Math.hypot(d.burn.x, d.burn.y) > 0 ? d.burn : d?.node;
    const dv = v ? Math.min(Math.hypot(v.x, v.y), c.launchImpulse, s?.fuel ?? 0) : 0;
    if (!s || !host?.base || !c.launchEscape || !(dv > 0)) return 0;
    return Math.sqrt(dv * dv + (2 * c.G * host.mass) / Math.hypot(s.x - host.x, s.y - host.y)) - dv;
  }

  /** The least fuel any trip so far took home from `body`, its last stop; null when none has. Another moment may cost more or less. */
  homeCost(body: number): number | null {
    let best: number | null = null;
    for (const t of this.game.sorties.done) {
      const last = t.stops[t.stops.length - 1];
      if (t.result !== 'home' || last?.body !== body) continue;
      const cost = last.fuel - (t.fuel0 - t.fuel);
      if (best === null || cost < best) best = cost;
    }
    return best;
  }

  /** Fuel left where a whole path ends in a dock, or null. */
  landingFuel(): { fuel: number; body: number; step: number } | null {
    const p = this.draft ? (this.aimFollow.complete ? this.aimPred : null) : this.coastPred;
    const ship = this.draft?.ship ?? this.selected;
    const r = (this.draft ? this.aimReadouts : this.coastReadouts).find((q) => q.kind === 'dock');
    const b = p && r ? p.final.body(ship) : undefined;
    return b && r && Number.isFinite(b.fuel) ? { fuel: b.fuel, body: r.body, step: r.step } : null;
  }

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
    if (s?.fly && !this.grabAny) return false; // a robot flying its route
    return true;
  }

  makeCandidate(ship: number, dvx: number, dvy: number): Input | null {
    const dv = Math.hypot(dvx, dvy);
    if (dv <= 0) return null;
    const step = this.world.step + this.leadSteps();
    if (this.t.burnMode === 'impulse') return { kind: 'impulse', ship, step, dvx, dvy };
    return { kind: 'burn', ship, step, dx: dvx / dv, dy: dvy / dv, dv, accel: this.t.accel };
  }

  /**
   * Letting go within this many px of the ship's centre cancels the aim (0:
   * off; then only the dead zone around the press point cancels). Arcade
   * grabs a ship from well off-centre, so dragging back onto the ship must
   * cancel too.
   */
  aimCancelPx = 0;

  /** Δv for the aim as the finger is now: zero in the dead zone or over the ship. */
  private aimDv(a: Aim): [number, number] {
    if (this.aimCancelPx > 0) {
      const [x, y] = this.bodyScreen(a.ship);
      if (Math.hypot(a.x - x, a.y - y) < this.aimCancelPx) return [0, 0];
    }
    return this.dragToDv(a.x - a.sx, a.y - a.sy);
  }

  /**
   * The finger position (CSS px) that maps to burn (dvx, dvy) for this aim: dragToDv inverted.
   * Null for a burn past the drag's maximum.
   */
  dvToScreen(a: Aim, dvx: number, dvy: number): [number, number] | null {
    const T = this.t;
    const mag = Math.hypot(dvx, dvy);
    if (!(mag > 0) || mag > T.maxDv) return null;
    const len = T.deadZone + Math.pow(mag / T.maxDv, 1 / T.exponent) * T.fullScale;
    const s = T.thrustStyle === 'slingshot' ? -1 : 1;
    return [a.sx + (dvx / mag) * s * len, a.sy - (dvy / mag) * s * len];
  }

  /**
   * The snap's reach in Δv (docs/core-loop.md: snapDv): `snapPx` through the thrust curve at the
   * finger's drag length, whichever way is steeper: along the drag (the curve's slope) or across it
   * (turning the burn). So the snap radius is about the same size under the finger at any drag.
   */
  snapDv(a: Aim): number {
    const T = this.t, A = this.settings.arcade;
    if (!A) return 0;
    const len = Math.hypot(a.x - a.sx, a.y - a.sy);
    if (!(len > T.deadZone)) return 0;
    const u = (len - T.deadZone) / T.fullScale;
    const along = u < 1 ? T.maxDv * T.exponent * Math.pow(u, T.exponent - 1) / T.fullScale : 0;
    const across = (T.maxDv * thrustCurve(T, len)) / len;
    return A.snapPx * Math.max(along, across);
  }

  /** What a snap was made for: it lapses when the world steps or an input is committed. */
  private snapKey(): string { return `${this.world.step}:${this.session.revision}:${this.session.log.length}`; }

  /** Drops the aim's snap once the finger leaves it (snapHoldPx), the aim is cancelled, or the world moved on. */
  private holdSnap(a: Aim, fdx: number, fdy: number) {
    const s = a.snap, A = this.settings.arcade;
    if (!s) return;
    if (!A?.snap || (fdx === 0 && fdy === 0) || s.key !== this.snapKey() || Math.hypot(a.x - s.x, a.y - s.y) > A.snapHoldPx) a.snap = null;
  }

  releaseAim() {
    const a = this.aim;
    this.aim = null;
    this.aimPred = null;
    this.snapJob = null; this.snapDone = null;
    this.clearRibbon();
    if (!a) return false;
    // Judge the release where the finger actually lifted, not the last frame's preview.
    const [dvx, dvy] = this.aimDv(a);
    // Snapped (and the finger still holds it): commit exactly the burn that was previewed.
    this.holdSnap(a, dvx, dvy);
    if (a.snap) {
      this.session.commitInput(a.snap.candidate);
      return true;
    }
    const c = this.makeCandidate(a.ship, dvx, dvy);
    if (!c) return false;
    this.session.commitInput(c);
    return true;
  }

  setTarget(ship: number, target: number) {
    const b = this.world.body(ship);
    if (!b) return;
    const t = b.target === target ? -1 : target;
    this.session.commitInput({ kind: 'target', ship, step: this.world.step, target: t });
    // Apply at once when paused so the HUD/preview reflect it.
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

  /**
   * Prediction length for a ship (with an extra Δv about to be added): horizonSec, or up to
   * horizonMaxSec for a long orbit round the star (0.6 of its period; escaping: the max). In
   * whole 5 s, so the coast preview's key doesn't change every frame.
   */
  private horizonFor(ship: number, dvx = 0, dvy = 0): number {
    const T = this.t;
    let sec = T.horizonSec;
    const b = this.world.body(ship);
    if (b && T.horizonMaxSec > T.horizonSec) {
      const p = primaryOf(this.world);
      const M = this.world.config.G * p.mass;
      const r = Math.hypot(b.x - p.x, b.y - p.y);
      const vx = b.vx + dvx - p.vx, vy = b.vy + dvy - p.vy;
      const inv = 2 / r - (vx * vx + vy * vy) / M;
      const want = inv > 0 ? 0.6 * 2 * Math.PI * Math.sqrt(1 / (inv * inv * inv * M)) : T.horizonMaxSec;
      sec = Math.min(T.horizonMaxSec, Math.max(T.horizonSec, Math.ceil(want / 5) * 5));
    }
    return Math.round(sec * STEPS_PER_SEC);
  }

  private updatePredictions() {
    const T = this.t;
    const every = Math.max(1, Math.round(T.sampleEvery));
    const t0 = performance.now();
    // Previews get a slice of each frame (a bigger one while aiming); a long one fills in over a few frames.
    const budget = this.aim || this.draft ? this.aimBudget() : T.predictBudgetMs;
    const until = t0 + budget;
    const more = () => performance.now() < until;
    let steps = 0;
    // A session that jumped under the draft (rewind, restore) leaves it meaning nothing.
    if (this.draft && (this.draft.revision !== this.session.revision || this.draft.baseStep !== this.world.step || !this.canAim(this.draft.ship))) this.closeDraft();
    if (this.draft) {
      steps += this.predictDraft(this.draft, more);
      this.snapJob = null; this.snapDone = null;
    // Aim preview: rebuilt when the finger moves, or the world steps (time runs slow while aiming).
    } else if (this.aim) {
      const a = this.aim;
      const [fdx, fdy] = this.aimDv(a);
      this.holdSnap(a, fdx, fdy);
      // Snapped: the aim is the catching burn, not the finger's.
      const [dvx, dvy] = a.snap ? [a.snap.dvx, a.snap.dvy] : [fdx, fdy];
      a.dvx = dvx; a.dvy = dvy;
      a.candidate = a.snap ? a.snap.candidate : this.makeCandidate(a.ship, dvx, dvy);
      const cand = a.candidate;
      const horizon = this.horizonFor(a.ship, dvx, dvy);
      const akey = this.aimKey(a.ship, dvx, dvy);
      const tgt = this.targetOf(a.ship);
      const A = this.settings.arcade;
      const shift = !!A?.shift;
      if (shift) this.shiftSteps = Math.min(horizon, Math.round(A!.shiftMaxSec * STEPS_PER_SEC));
      // With the clock running (slow time) the key changes every step. The aim path is never made to
      // finish at once: the last whole one stays up while the next fills in the budget (follow.ts `finish`).
      // On the main thread, once a whole path is up, the ribbon's side paths get a share of the budget.
      const sidesHere = shift && !this.runner?.ok && this.aimFollow.complete;
      const until2 = t0 + budget * CENTRE_SHARE;
      const centreMore = sidesHere ? () => performance.now() < until2 : more;
      this.aimPred = this.aimFollow.update(this.world, akey, horizon, () => this.aimForecast(a.ship, cand), centreMore, true, true);
      steps += this.aimFollow.lastSteps;
      if (this.aimFollow.version !== this.aimVersion) {
        this.aimVersion = this.aimFollow.version;
        this.aimReadouts = this.aimPred ? this.readouts(this.aimPred, a.ship, tgt) : [];
      }
      // Tethers once per whole path, never from one still filling in.
      if (this.aimFollow.complete && this.aimTetherV !== this.aimVersion) {
        this.aimTetherV = this.aimVersion;
        this.aimTethers = this.tethersFor(this.aimPred, a.ship, this.aimReadouts, this.aimTethers);
      }
      if (shift) {
        steps += this.updateRibbon(a.ship, this.sideBurns(a), this.aimReadouts, horizon, more, (x, y) => this.aimKey(a.ship, x, y));
        this.updateGhosts(a.ship, this.aimPred, this.aimReadouts, this.aimVersion);
      } else this.clearRibbon();
      this.shiftCoast = false;
      // The snap search gets what is left of the aim's budget, once the finger's own path is whole
      // (only with the clock stopped: a snap lapses when the world steps).
      const moving = !this.paused && this.speed * T.aimTimeScale > 0;
      steps += this.snapWork(a, fdx, fdy, akey, tgt, moving ? () => false : more);
    } else {
      this.aimFollow.clear();
      this.aimPred = null;
      this.aimTethers = [];
      this.snapJob = null; this.snapDone = null;
    }
    // Coast preview of the selection: follows the world forward, a few steps a frame.
    const sel = this.selected;
    const b = sel >= 0 ? this.world.body(sel) : undefined;
    if (b && !this.aim && !this.draft) {
      const horizon = this.horizonFor(sel);
      const tgt = this.targetOf(sel);
      const ship = b.kind === Kind.Ship;
      // The engine's own target changes (arcade autoDock) are foreseen by the forecast; only an
      // override, or a target that isn't massive (so not tracked anyway), starts it over.
      const tb = tgt >= 0 ? this.world.body(tgt) : undefined;
      const tkey = tgt !== b.target || (tb && tb.kind !== Kind.Massive) ? tgt : 'e';
      const key = `${sel}:${tkey}:${this.session.revision}:${this.session.log.length}:${every}:${T.stopAtDock}:${this.settingsV}`;
      this.coastPred = this.coastFollow.update(this.world, key, horizon, () => {
        const extra = this.session.futureInputs().filter((i) => i.step >= this.world.step && i.kind !== 'spawn');
        // Waiting at home to leave: it goes on refuelling until then.
        const leaves = extra.reduce((n, i) => ((i.kind === 'burn' || i.kind === 'impulse') && i.ship === sel ? Math.min(n, i.step) : n), Infinity);
        if (ship && b.attach && leaves < Infinity) extra.unshift(...this.session.refuels(sel, leaves));
        if (ship && tgt !== b.target && tgt >= -1) extra.push({ kind: 'target', ship: sel, step: this.world.step, target: tgt });
        const track = [sel];
        if (tgt >= 0) track.push(tgt);
        const home = ship ? this.homeOf(sel) : -1;
        if (home >= 0 && home !== tgt) track.push(home);
        return new Forecast(this.world, extra, every, track, true, T.stopAtDock && ship ? sel : -1);
      }, more);
      steps += this.coastFollow.lastSteps;
      if (this.coastFollow.version !== this.coastVersion || tgt !== this.coastTgt) {
        this.coastVersion = this.coastFollow.version;
        this.coastTgt = tgt;
        this.coastReadouts = ship && this.coastPred ? this.readouts(this.coastPred, sel, tgt) : [];
        // The coast path is followed forward every frame: its tethers are rebuilt for a new path, or now and then.
        const from = this.coastFollow.forecast;
        if (!ship || !this.coastPred || !this.settings.arcade?.tether) this.coastTethers = [];
        else if (this.coastFollow.complete && (from !== this.coastTetherFrom || this.realTime - this.coastTetherAt >= COAST_TETHER_SEC)) {
          this.coastTetherFrom = from;
          this.coastTetherAt = this.realTime;
          this.coastTethers = this.tethersFor(this.coastPred, sel, this.coastReadouts, this.coastTethers, false, this.settings.lab?.editor === 'draft' && (b.targetLock || !this.world.config.autoDock) ? tgt : -1);
        }
      }
      // A selected robot in flight keeps the shift view's ribbon, ghosts and crossings (ArcadeApp.coastRibbon):
      // the ribbon is what a small sideways nudge now would reach.
      const A = this.settings.arcade;
      const sides = A?.shift && ship && !b.attach && this.coastPred ? this.coastSides(b) : null;
      if (sides) {
        this.shiftCoast = true;
        this.shiftSteps = Math.min(horizon, Math.round(A!.shiftMaxSec * STEPS_PER_SEC));
        // Side paths start from now, so they are made again now and then, not every step.
        const slot = Math.floor(this.world.step / COAST_RIBBON_STEPS);
        steps += this.updateCoastRibbon(sel, sides, horizon, more, `${sel}:${slot}:${this.session.revision}:${this.session.log.length}`);
        if (this.coastFollow.complete) this.updateGhosts(sel, this.coastPred, this.coastReadouts, this.coastVersion * 4096 + (slot % 4096));
      } else { this.shiftCoast = false; this.clearRibbon(); }
    } else if (!b) {
      this.shiftCoast = false;
      if (!this.aim) this.clearRibbon();
      this.coastFollow.clear();
      this.coastPred = null;
      this.coastReadouts = [];
      this.coastTethers = [];
    }
    // System futures: rail bodies follow a formula, so their futures are computed, not simulated.
    if (T.showFutures && (this.realTime - this.sysAt > 0.5 || !this.sysPred)) {
      this.sysAt = this.realTime;
      this.sysPred = railFutures(this.world, Math.round(T.futureSec * STEPS_PER_SEC), 8);
    }
    this.predSteps = steps;
    this.predFrameMs = performance.now() - t0;
    this.predMs = this.predMs * 0.9 + this.predFrameMs * 0.1;
  }

  /**
   * The draft's forecast: every input the launch would commit, on a copy of the frozen world with
   * what is pending there, a slice a frame. The path shown is always whole; `draftReady` is set only
   * when it is this very version's.
   */
  private predictDraft(d: Draft, more: () => boolean): number {
    const desk = TripDesk.on(this) ? this.desk : null;
    if (desk) { const until = performance.now() + this.aimBudget() * 0.5; desk.work(() => performance.now() < until); }
    const T = this.t, A = this.settings.arcade;
    const world = this.world, ship = d.ship;
    let horizon = this.horizonFor(ship, d.burn.x, d.burn.y);
    if (d.node) horizon = Math.max(horizon, Math.min(d.node.at + Math.round(T.horizonSec * STEPS_PER_SEC), Math.round(Math.max(T.horizonSec, T.horizonMaxSec) * STEPS_PER_SEC)));
    const base = `d:${ship}:${world.step}:${this.session.revision}:${this.session.log.length}:${this.settingsV}`;
    const key = `${base}:${d.version}`;
    // Known already: what is carried and logged, and at home the refuelling until it leaves.
    const known = (): Input[] => {
      if (this.draftFuel?.key !== base) this.draftFuel = { key: base, inputs: this.session.refuels(ship, world.step + Math.round(Math.max(T.horizonSec, T.horizonMaxSec) * STEPS_PER_SEC), ship !== this.game.pilot) };
      const some = (v: Burn | null | undefined) => !!v && Math.hypot(v.x, v.y) > 0;
      const leaves = some(d.burn) ? d.baseStep + d.wait : some(d.node) ? d.baseStep + d.node!.at : Infinity;
      return [
        ...this.session.carried().filter((i) => i.kind !== 'spawn' && !(i.kind === 'fuel' && i.ship === ship)),
        ...this.draftFuel.inputs.filter((i) => i.step <= leaves),
        ...this.session.futureInputs(ship).filter((i) => i.kind !== 'spawn'),
      ];
    };
    const make = (extra: Input[], every: number, all = true) => {
      const track = [ship];
      if (d.target >= 0) track.push(d.target);
      const home = this.homeOf(ship);
      if (home >= 0 && home !== d.target) track.push(home);
      // Pumped out (or in) to its load before it goes.
      const load: Input[] = d.load ? [{ kind: 'fuel', ship, step: d.baseStep + d.wait, fuel: d.load }] : [];
      return new Forecast(world, [...known(), ...load, ...extra], every, track, all, ship);
    };
    const every = Math.max(1, Math.round(T.sampleEvery));
    this.aimPred = this.aimFollow.update(world, key, horizon, () => make(draftInputs(T, d), every), more, true, true);
    let steps = this.aimFollow.lastSteps;
    const whole = this.aimFollow.complete && this.aimFollow.shownKey === key;
    if (this.aimFollow.version !== this.aimVersion) {
      this.aimVersion = this.aimFollow.version;
      this.aimReadouts = this.aimPred ? this.readouts(this.aimPred, ship, d.target) : [];
    }
    if (this.aimFollow.complete && this.aimTetherV !== this.aimVersion) {
      this.aimTetherV = this.aimVersion;
      this.aimTethers = this.tethersFor(this.aimPred, ship, this.aimReadouts, this.aimTethers, true, d.target);
    }
    const burning = world.burns.some((u) => u.ship === ship && u.brake === undefined);
    if (whole) this.draftFlaw = draftFlaw(d, this.aimPred!.events, burning, this.aimFollow.forecast!.head);
    this.draftReady = whole && !this.draftFlaw && draftMoves(d, !!world.body(ship)?.attach);
    // A trip is launched only as one that gets there, and home again.
    if (desk && this.draftReady) this.draftReady = !desk.why() && this.aimReadouts.some((r) => r.kind === 'dock' && r.body === d.target);
    if (d.node) {
      const p = this.draftBaseFollow.update(world, `${base}:${d.burn.x}:${d.burn.y}:${d.target}`, horizon, () => make(draftInputs(T, d, false), every), more, true, true);
      steps += this.draftBaseFollow.lastSteps;
      this.draftBase = this.draftBaseFollow.complete ? p : null;
    } else { this.draftBase = null; this.draftBaseFollow.clear(); }
    this.shiftCoast = false;
    if (A?.shift) {
      this.shiftSteps = Math.min(horizon, Math.round(A.shiftMaxSec * STEPS_PER_SEC));
      const b = this.draftBurn()!, fuel = world.body(ship)!.fuel, dv = Math.hypot(b.x, b.y);
      let sides: [[number, number], [number, number]] | null = null;
      if (dv > 0 && dv <= fuel && A.ribbonPx > 0) {
        const g = burnDrag(T, b), len = Math.hypot(g.x, g.y), nx = (-g.y / len) * A.ribbonPx, ny = (g.x / len) * A.ribbonPx;
        const l = dragBurn(T, { x: g.x + nx, y: g.y + ny }), r = dragBurn(T, { x: g.x - nx, y: g.y - ny });
        sides = [[l.x, l.y], [r.x, r.y]];
      }
      const node = d.sel === 'node' && !!d.node;
      steps += this.updateRibbon(ship, sides, this.aimReadouts, horizon, more, (x, y) => `${key}:${node}:${x}:${y}`,
        (x, y) => [...known(), ...draftInputs(T, node ? { ...d, node: { ...d.node!, x, y } } : { ...d, burn: { x, y } })], ship);
      this.updateGhosts(ship, this.aimPred, this.aimReadouts, this.aimVersion);
    } else this.clearRibbon();
    return steps;
  }

  private aimKey(ship: number, dvx: number, dvy: number): string {
    return `${ship}:${this.world.step}:${dvx}:${dvy}:${this.session.revision}:${this.session.log.length}`;
  }

  /** A fresh aim preview for `ship` with burn `cand` (null: none): the aim path and every snap trial are made here. */
  private aimForecast(ship: number, cand: Input | null): Forecast {
    const T = this.t;
    const extra = this.session.futureInputs().filter((i) => i.step >= this.world.step && i.kind !== 'spawn');
    if (cand) extra.push(cand);
    const tgt = this.targetOf(ship);
    const track = [ship];
    if (tgt >= 0) track.push(tgt);
    // The home body too, so the renderer can tuck a launch aimed through it behind it.
    const home = this.homeOf(ship);
    if (home >= 0 && home !== tgt) track.push(home);
    return new Forecast(this.world, extra, Math.max(1, Math.round(T.sampleEvery)), track, true, T.stopAtDock ? ship : -1);
  }

  /**
   * Miss tethers on a path (tether.ts), or none: knobs off, or a dud (it falls back home). The
   * snap needs them even when they aren't drawn; then only the best one is kept.
   */
  private tethersFor(p: Prediction | null, ship: number, readouts: Readout[], prev: Tether[], aim = true, target = -1): Tether[] {
    const A = this.settings.arcade;
    // Meant for one body: only its miss is shown, however near the path passes others.
    if (p && target >= 0 && A?.tether) {
      let end = Infinity;
      for (const r of readouts) {
        if (r.kind === 'dock' && r.body === target) return [];
        if (r.kind === 'dock' || r.kind === 'collision') end = Math.min(end, r.step);
      }
      const t = missTo(p, this.world, ship, target, this.homeOf(ship), LEAVE_SEC * STEPS_PER_SEC, end);
      return t ? [t] : [];
    }
    // Tether lines show while coasting; while aiming, only without the shift view (its ghosts replace them).
    const drawn = !!A?.tether && !(aim && A.shift);
    if (!p || !A || (!drawn && !(A.snap && aim)) || this.fallsBack(ship, readouts)) return [];
    // Coasting onto a catch: the robot is spoken for, so no other body is offered.
    if (!aim && readouts.some((r) => r.kind === 'dock')) return [];
    let end = Infinity;
    const skip: number[] = [];
    for (const r of readouts) if (r.kind === 'dock' || r.kind === 'collision') { end = Math.min(end, r.step); skip.push(r.body); }
    const max = Math.max(drawn ? A.tetherMax : 0, A.snap && aim ? 1 : 0);
    return findTethers(p, this.world, ship, { reach: aim ? A.tetherReach : A.tetherCoastReach, max, leave: this.homeOf(ship), leaveSteps: LEAVE_SEC * STEPS_PER_SEC, end, skip, prev, margin: TETHER_MARGIN });
  }

  /**
   * The finger's burn moved `ribbonPx` either way across the drag: the ribbon's side burns. None for
   * no burn (a zero drag, or over the robot), or a burn over what the tank holds.
   */
  sideBurns(a: Aim): [[number, number], [number, number]] | null {
    const A = this.settings.arcade;
    const b = this.world.body(a.ship);
    if (!A || !b || !(A.ribbonPx > 0)) return null;
    const [dvx, dvy] = this.aimDv(a);
    const dv = Math.hypot(dvx, dvy);
    if (!(dv > 0) || dv > b.fuel) return null;
    const dx = a.x - a.sx, dy = a.y - a.sy, len = Math.hypot(dx, dy);
    if (!(len > 0)) return null;
    const nx = (-dy / len) * A.ribbonPx, ny = (dx / len) * A.ribbonPx;
    return [this.dragToDv(dx + nx, dy + ny), this.dragToDv(dx - nx, dy - ny)];
  }

  /** The coasting ribbon's side burns: coastRibbonDv either way across the robot's motion (relative to the star). None when it is 0. */
  private coastSides(b: Body): [[number, number], [number, number]] | null {
    const dv = this.settings.arcade?.coastRibbonDv ?? 0;
    const p = primaryOf(this.world);
    const vx = b.vx - p.vx, vy = b.vy - p.vy, v = Math.hypot(vx, vy);
    if (!(dv > 0) || !(v > 0) || dv > b.fuel) return null;
    const nx = (-vy / v) * dv, ny = (vx / v) * dv;
    return [[nx, ny], [-nx, -ny]];
  }

  /**
   * The coasting ribbon. Its side paths are what-ifs (a nudge that is never made), so they can't be
   * followed against the real world as the aim's are: each pair is run from scratch, a slice a frame
   * in the previews' budget, and shown when both are whole; the one shown stays until the next is.
   * Returns the engine steps run.
   */
  private updateCoastRibbon(ship: number, sides: [[number, number], [number, number]], horizon: number, more: () => boolean, key: string): number {
    const T = this.t;
    let job = this.coastSide;
    if (!job || (job.done && job.key !== key)) {
      const every = Math.max(1, Math.round(T.sampleEvery)) * SIDE_EVERY;
      const base = this.session.futureInputs().filter((x) => x.step >= this.world.step && x.kind !== 'spawn');
      const f = sides.map(([dvx, dvy]) => {
        const c = this.makeCandidate(ship, dvx, dvy);
        return new Forecast(this.world, c ? [...base, c] : base, every, [ship], false, T.stopAtDock ? ship : -1);
      });
      this.ribbonL.clear(); this.ribbonR.clear();
      job = this.coastSide = { key, f, target: this.world.step + horizon, done: false };
    }
    if (job.done) return 0;
    let steps = 0;
    for (const f of job.f) {
      while (!f.stopped && f.head < job.target) {
        if (!more()) return steps;
        steps += f.extend(job.target, 64);
      }
    }
    job.done = true;
    let end = Infinity;
    for (const r of this.coastReadouts) if (r.kind === 'dock' || r.kind === 'collision') end = Math.min(end, r.step);
    this.ribbon = makeRibbon(job.f[0].prediction(), job.f[1].prediction(), ship, end);
    this.ribbonV = `c:${key}`;
    return steps;
  }
  private draftFuel: { key: string; inputs: Input[] } | null = null;
  private coastSide: { key: string; f: Forecast[]; target: number; done: boolean } | null = null;

  /** The ribbon's side paths: followed like the aim path, coarser, in the worker if there is one. Returns main-thread steps. */
  private updateRibbon(ship: number, sides: [[number, number], [number, number]] | null, readouts: Readout[], horizon: number, more: () => boolean, keyOf: (dvx: number, dvy: number) => string, inputsOf?: (dvx: number, dvy: number) => Input[], without = -1): number {
    // No burn, no side paths; the ghosts and orbit pieces are the path's own and stay (updateGhosts).
    if (!sides) {
      this.ribbonL.clear(); this.ribbonR.clear();
      this.ribbon = null; this.ribbonV = '';
      return 0;
    }
    const T = this.t;
    const every = Math.max(1, Math.round(T.sampleEvery)) * SIDE_EVERY;
    const fol = [this.ribbonL, this.ribbonR];
    let steps = 0;
    const shown: (Prediction | null)[] = [];
    for (let i = 0; i < 2; i++) {
      const [dvx, dvy] = sides[i];
      const key = `${keyOf(dvx, dvy)}:${every}`;
      shown.push(fol[i].update(this.world, key, horizon, () => {
        const extra = this.session.futureInputs(without).filter((x) => x.step >= this.world.step && x.kind !== 'spawn');
        if (inputsOf) extra.push(...inputsOf(dvx, dvy));
        else {
          const c = this.makeCandidate(ship, dvx, dvy);
          if (c) extra.push(c);
        }
        return new Forecast(this.world, extra, every, [ship], false, T.stopAtDock ? ship : -1);
      }, more, false, true));
      steps += fol[i].lastSteps;
    }
    let end = Infinity;
    for (const r of readouts) if (r.kind === 'dock' || r.kind === 'collision') end = Math.min(end, r.step);
    const v = `${this.ribbonL.version}:${this.ribbonR.version}:${end}`;
    if (v !== this.ribbonV) {
      this.ribbonV = v;
      this.ribbon = makeRibbon(shown[0], shown[1], ship, end);
    }
    return steps;
  }

  private clearRibbon() {
    this.ribbonL.clear();
    this.ribbonR.clear();
    this.ribbon = null;
    this.coastSide = null;
    this.ribbonV = '';
    this.aimGhosts = [];
    this.aimCrossings = [];
    this.ghostV = '';
  }

  /**
   * Ghosts in the ribbon (shift.ts findGhosts): bodies inside it when the robot passes, and the body
   * the path docks with, where it is then. Worked out again when the path or the ribbon changes, at
   * most every GHOST_SEC.
   */
  private updateGhosts(ship: number, p: Prediction | null, readouts: Readout[], ver: number) {
    const A = this.settings.arcade!;
    if (!p) { this.aimGhosts = []; this.aimCrossings = []; return; }
    const v = `${ship}:${ver}:${Math.round(this.zoom * 64)}:${this.ribbonV}:${A.ghostMax}:${A.dockGhost}:${A.streaks}`;
    if (v === this.ghostV || this.realTime - this.ghostAt < GHOST_SEC) return;
    this.ghostV = v;
    this.ghostAt = this.realTime;
    const rb = this.ribbon;
    let end = Infinity;
    const skip: number[] = [];
    for (const r of readouts) if (r.kind === 'dock' || r.kind === 'collision') { end = Math.min(end, r.step); skip.push(r.body); }
    const out = findGhosts(p, this.world, ship, (s) => ribbonHalfWidth(rb, s) ?? 0, { max: A.ghostMax, leave: this.homeOf(ship), leaveSteps: LEAVE_SEC * STEPS_PER_SEC, end, skip });
    const dock = readouts.find((r) => r.kind === 'dock');
    if (A.dockGhost && dock && !this.fallsBack(ship, readouts)) {
      const at = pathAt(p, dock.body, Math.min(dock.step, p.steps[p.steps.length - 1]));
      const b = this.world.body(dock.body);
      if (at && b) out.unshift({ body: dock.body, step: dock.step, bx: at[0], by: at[1], dist: 0, cap: this.world.captureRadius(b) });
    }
    this.aimGhosts = out.slice(0, Math.max(0, Math.round(A.ghostMax)));
    // Where the path crosses each body's orbit: the pieces of streak drawn ('near').
    if (A.streaks === 'near') {
      // The body the path docks with is a crossing like any other (added below): no special marking.
      const reach = ARCADE_LOOK.shift.nearReachPx / Math.max(1e-9, this.zoom);
      this.aimCrossings = findCrossings(p, this.world, ship, (s) => ribbonHalfWidth(rb, s) ?? 0, reach, { max: CROSS_MAX, leave: this.homeOf(ship), leaveSteps: LEAVE_SEC * STEPS_PER_SEC, end, skip });
      if (dock && !this.fallsBack(ship, readouts)) {
        const at = pathAt(p, dock.body, Math.min(dock.step, p.steps[p.steps.length - 1]));
        const db = this.world.body(dock.body);
        if (at && db) this.aimCrossings.unshift({ body: dock.body, step: dock.step, bx: at[0], by: at[1], hw: this.world.captureRadius(db) });
      }
    } else this.aimCrossings = [];
  }

  /**
   * Whether a path-end verdict at `step` shows now (ArcadeApp.verdicts, shift.ts verdictShows). Off
   * arcade: always.
   */
  verdictOn(kind: 'crash' | 'dock' | 'warn' | 'dud' | 'fuel', step: number): boolean {
    const A = this.settings.arcade;
    if (!A) return true;
    return verdictShows(kind, !!this.aim || !!this.draft, A.verdicts, secFrom(this.world.step, step), A.verdictSec);
  }

  /**
   * The snap search (snap.ts), sliced: runs while `more()` allows and returns the engine steps it
   * took. It starts once the finger's own path is whole and shows a tether, from the finger's burn
   * toward the best-tethered body; it is dropped when the finger moves more than SNAP_STILL_PX, so
   * a finger in motion never snaps. A catch within snapPx of the finger becomes the aim's snap: its
   * verified forecast is shown as the aim path, and a release commits its burn.
   */
  private snapWork(a: Aim, fdx: number, fdy: number, akey: string, tgt: number, more: () => boolean): number {
    const A = this.settings.arcade;
    if (!A?.snap || a.snap || (fdx === 0 && fdy === 0)) { this.snapJob = null; return 0; }
    const key = this.snapKey();
    const far = (p: { aim: Aim; x: number; y: number; key: string }) => p.aim !== a || p.key !== key || Math.hypot(a.x - p.x, a.y - p.y) > SNAP_STILL_PX;
    if (this.snapJob && far(this.snapJob)) this.snapJob = null;
    if (this.snapDone && far(this.snapDone)) this.snapDone = null;
    if (!this.snapJob) {
      if (this.snapDone || !this.aimFollow.complete || this.aimFollow.shownKey !== akey) return 0;
      const t = this.aimTethers[0];
      const b = this.world.body(a.ship);
      // A finger whose own path already docks (not back home) keeps its catch: nothing to snap to.
      const catches = this.aimReadouts.some((r) => r.kind === 'dock') && !this.fallsBack(a.ship, this.aimReadouts);
      if (!t || !b || catches) { this.snapDone = { aim: a, x: a.x, y: a.y, key }; return 0; }
      const ship = a.ship;
      const fs: Forecast[] = [];
      this.snapJob = {
        aim: a, x: a.x, y: a.y, key, fs,
        gen: snapGen({
          ship, target: t.body, leave: this.homeOf(ship), dvx: fdx, dvy: fdy, at: t.at, rx: t.rx, ry: t.ry, cap: t.cap,
          maxDv: Math.min(this.t.maxDv, b.fuel), snapDv: this.snapDv(a), iters: A.snapIters,
          make: (dvx, dvy) => {
            const f = this.aimForecast(ship, this.makeCandidate(ship, dvx, dvy));
            fs.push(f);
            return { f, until: this.world.step + this.horizonFor(ship, dvx, dvy) };
          },
        }),
      };
    }
    const job = this.snapJob;
    const s0 = this.stepsIn(job);
    let r: IteratorResult<void, Snap | null> | null = null;
    while (more()) { r = job.gen.next(); if (r.done) break; }
    const took = this.stepsIn(job) - s0;
    if (!r?.done) return took;
    this.snapJob = null;
    const found = r.value;
    const pt = found ? this.dvToScreen(a, found.dvx, found.dvy) : null;
    if (!found || !pt || Math.hypot(pt[0] - a.x, pt[1] - a.y) > A.snapPx) { this.snapDone = { aim: a, x: a.x, y: a.y, key }; return took; }
    const candidate = this.makeCandidate(a.ship, found.dvx, found.dvy);
    if (!candidate) return took;
    a.snap = { dvx: found.dvx, dvy: found.dvy, x: pt[0], y: pt[1], body: found.body, candidate, key };
    a.dvx = found.dvx; a.dvy = found.dvy; a.candidate = candidate;
    // The forecast that verified the catch is the aim path now: no second prediction of it.
    this.aimFollow.adopt(this.aimKey(a.ship, found.dvx, found.dvy), found.f, found.until);
    this.aimPred = this.aimFollow.shown;
    this.aimVersion = this.aimFollow.version;
    this.aimReadouts = this.aimPred ? this.readouts(this.aimPred, a.ship, tgt) : [];
    this.aimTethers = this.tethersFor(this.aimPred, a.ship, this.aimReadouts, this.aimTethers);
    this.aimTetherV = this.aimVersion;
    this.listeners.onSnap?.();
    return took;
  }

  /** Engine steps a snap job has run (for the perf counters). */
  private stepsIn(job: { fs: Forecast[] }): number {
    let n = 0;
    for (const f of job.fs) n += f.head - f.start;
    return n;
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
        if (e.body === home && e.step - this.world.step < LEAVE_SEC * STEPS_PER_SEC) continue; // leaving it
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
