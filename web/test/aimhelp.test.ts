// Miss tethers and the release snap (docs/core-loop.md, Part 1): the tether
// maths and filtering (tether.ts), the snap solver (snap.ts), and the aim's
// use of both in App: what is previewed is what is committed.

import { describe, expect, it } from 'vitest';
import { App, type Aim } from '../src/app/app';
import { arcadeSettings } from '../src/app/arcadeplay';
import { findTethers, type Tether, type TetherOptions } from '../src/app/tether';
import { snapNow, type SnapProblem } from '../src/app/snap';
import { arcade, arcadeConfig, arcadeRules } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { Session } from '../src/game/session';
import { Forecast } from '../src/sim/forecast';
import type { Prediction } from '../src/sim/predict';
import { Kind, type Input, type SimEvent } from '../src/sim/world';

const PILOT = 100, STAR = 1, TIDE = 3, P5 = 5, ROCK = 1000, ROCK7 = 1007;
/** The hand-loop launch off Tide (arcade.test.ts): Δv 4 this way docks on a belt rock. */
const LOOP = Math.atan2(-0.2092459424958849, 0.9778630453949106);
const deg = (a: number) => LOOP + (a * Math.PI) / 180;
const HORIZON = 3000;
const LEAVE = 4 * 120;

/** The arcade at step 60, the pilot docked at Tide, and aim-preview-style forecasts of a launch from there. */
function launchPad(autoDock = true) {
  const rules = arcadeRules(defaultRules());
  rules.accel = 40;
  // Part 1 as built: the plain ring (rocks' rings didn't yet grow for a slow ship).
  const cfg = { ...arcadeConfig(defaultConfig()), slowCatch: 0 };
  cfg.autoDock = autoDock;
  const b = arcade(cfg, rules);
  const S = new Session(b.world, b.game, new Game(rules));
  S.advance(60);
  const burn = (dvx: number, dvy: number): Input => {
    const dv = Math.hypot(dvx, dvy);
    return { kind: 'burn', ship: PILOT, step: S.world.step, dx: dvx / dv, dy: dvy / dv, dv, accel: 40 };
  };
  const made: Forecast[] = [];
  /** The aim preview's factory: all massive bodies tracked, stopped one sample after the pilot docks or crashes. */
  const make = (dvx: number, dvy: number, every = 4) => {
    const f = new Forecast(S.world, [burn(dvx, dvy)], every, [PILOT], true, PILOT);
    made.push(f);
    return { f, until: S.world.step + HORIZON };
  };
  const path = (a: number, mag = 4, every = 4) => {
    const dvx = mag * Math.cos(deg(a)), dvy = mag * Math.sin(deg(a));
    const m = make(dvx, dvy, every);
    m.f.extend(m.until, 1e9);
    return { dvx, dvy, p: m.f.prediction() };
  };
  return { S, burn, make, made, path };
}

/** How a path ends for the pilot: its first dock, crash or refused catch. */
type Ending = Extract<SimEvent, { type: 'docked' | 'dockFailed' | 'collision' }>;
const ending = (evs: readonly SimEvent[]) => evs.find((e): e is Ending =>
  (e.type === 'docked' && e.ship === PILOT) || (e.type === 'dockFailed' && e.ship === PILOT) || (e.type === 'collision' && e.body === PILOT));

/** The tethers the app would show for a launch path (no hysteresis). */
function tethersOf(S: Session, p: Prediction, o: Partial<TetherOptions> = {}): Tether[] {
  const end = ending(p.events);
  const skip = !end ? [] : [end.type === 'collision' ? end.with : end.body];
  return findTethers(p, S.world, PILOT, { reach: 6, max: 3, leave: TIDE, leaveSteps: LEAVE, end: end ? end.step : Infinity, skip, prev: [], margin: 0.15, ...o });
}

describe('miss tethers', () => {
  it('match a brute-force step-by-step closest approach', () => {
    const { S, path } = launchPad();
    // 1° left of the loop: misses rock 1007 by about one capture radius, and planet 5 and the moon wider.
    const coarse = path(-1);
    const fine = path(-1, 4, 1);
    const ts = tethersOf(S, coarse.p, { max: 5 });
    expect(ts.map((t) => t.body)).toEqual([ROCK7, P5, 6]);
    const tr = fine.p.tracks.get(PILOT)!;
    for (const t of ts) {
      const bt = fine.p.tracks.get(t.body)!;
      let best = Infinity, at = -1;
      for (let k = 0; k < fine.p.steps.length; k++) {
        const d = Math.hypot(tr[2 * k] - bt[2 * k], tr[2 * k + 1] - bt[2 * k + 1]);
        if (d < best) { best = d; at = fine.p.steps[k]; }
      }
      // Between whole steps the true minimum is at most a little below the best step's: relative speed
      // here is under 60 u/s, so half a step (1/240 s) moves under 0.25 u, and the minimum
      // sqrt(d² + 0.25²) − d is far below 0.01 u at these misses (≥ 20 u). The parabola through
      // 4-step samples is exact for straight relative motion; curvature over 8 steps is tiny.
      expect(t.dist).toBeLessThanOrEqual(best + 1e-3 * t.cap);
      expect(t.dist).toBeGreaterThan(best - 1e-2);
      // The refined step lies within one sample of the brute-force step.
      expect(Math.abs(t.step - at)).toBeLessThanOrEqual(4);
      expect(t.ratio).toBeCloseTo(t.dist / t.cap, 12);
    }
  });

  it('a straight pass between samples is found exactly (no sample-sized jumps)', () => {
    const { S } = launchPad();
    const cap = S.world.captureRadius(S.world.body(P5)!);
    // Ship at 10 u a sample along y = 0; planet 5 still at x = 1003 (between samples 100 and 101).
    const synthetic = synth(S, { [P5]: [1003, 1.5 * cap] });
    const [t] = findTethers(synthetic, S.world, PILOT, opts());
    expect(t.body).toBe(P5);
    expect(t.dist).toBeCloseTo(1.5 * cap, 9);
    expect(t.step).toBeCloseTo(100.3 * 4, 9);
    expect(t.sx).toBeCloseTo(1003, 9);
  });

  it('skip the star, home just after launch, the body docked with, misses beyond reach, and keep at most tetherMax', () => {
    const { S } = launchPad();
    const W = S.world;
    const cap = (id: number) => W.captureRadius(W.body(id)!);
    const p = synth(S, {
      [STAR]: [500, 0],             // straight through the star: never a tether
      [TIDE]: [100, 0.5 * cap(TIDE)], // home, passed at step 40: still leaving it
      [P5]: [1000, 1.0 * cap(P5)],
      [ROCK]: [1500, 7 * cap(ROCK)], // beyond reach 6
      [ROCK7]: [1200, 2 * cap(ROCK7)],
    });
    const ids = (o: Partial<TetherOptions> = {}) => findTethers(p, W, PILOT, opts(o)).map((t) => t.body);
    expect(ids()).toEqual([P5, ROCK7]);
    // Home counts once the leaving window is over; a wider reach takes the far rock.
    expect(ids({ leaveSteps: 0 })).toEqual([TIDE, P5, ROCK7]);
    expect(ids({ reach: 8 })).toEqual([P5, ROCK7, ROCK]);
    // The body the path docks with has its own marker; samples after the path's end don't count.
    expect(ids({ skip: [P5] })).toEqual([ROCK7]);
    expect(ids({ end: 1100 * 4 / 10 })).toEqual([P5]);
    // At most `max`, best first.
    expect(ids({ max: 1 })).toEqual([P5]);
    expect(ids({ max: 0 })).toEqual([]);
  });

  it('keep an incumbent unless a newcomer beats it by the margin', () => {
    const { S } = launchPad();
    const W = S.world;
    const c5 = W.captureRadius(W.body(P5)!), c7 = W.captureRadius(W.body(ROCK7)!);
    const at = (r7: number) => synth(S, { [P5]: [1000, 1.1 * c5], [ROCK7]: [1200, r7 * c7] });
    const prev = findTethers(at(3), W, PILOT, opts({ max: 1 }));
    expect(prev.map((t) => t.body)).toEqual([P5]);
    // 1.0 doesn't beat 1.1 by 15% (1.1 / 1.15 ≈ 0.957): planet 5 stays.
    expect(findTethers(at(1.0), W, PILOT, opts({ max: 1, prev })).map((t) => t.body)).toEqual([P5]);
    // 0.9 does.
    expect(findTethers(at(0.9), W, PILOT, opts({ max: 1, prev })).map((t) => t.body)).toEqual([ROCK7]);
  });
});

/** findTethers options for the synthetic passes. */
function opts(o: Partial<TetherOptions> = {}): TetherOptions {
  return { reach: 6, max: 5, leave: TIDE, leaveSteps: LEAVE, end: Infinity, skip: [], prev: [], margin: 0.15, ...o };
}

/**
 * A made-up prediction: the pilot moving along y = 0 at 10 u a sample (samples 4 steps apart),
 * the given bodies parked at fixed points, every other massive body far off.
 */
function synth(S: Session, at: Record<number, [number, number]>): Prediction {
  const n = 200;
  const steps = Array.from({ length: n }, (_, k) => k * 4);
  const tracks = new Map<number, Float64Array>();
  const ship = new Float64Array(2 * n);
  for (let k = 0; k < n; k++) ship[2 * k] = 10 * k;
  tracks.set(PILOT, ship);
  for (const b of S.world.bodies) {
    if (b.kind !== Kind.Massive && !(b.id in at)) continue;
    const [x, y] = at[b.id] ?? [1e7, 1e7];
    const t = new Float64Array(2 * n);
    for (let k = 0; k < n; k++) { t[2 * k] = x; t[2 * k + 1] = y; }
    tracks.set(b.id, t);
  }
  return { steps, tracks, events: [], final: S.world };
}

describe('snap solver', () => {
  /** The snap problem for a launch `a`° off the loop, toward its best tether. */
  function problem(pad: ReturnType<typeof launchPad>, a: number, o: Partial<SnapProblem> = {}): SnapProblem {
    const { dvx, dvy, p } = pad.path(a);
    const [t] = tethersOf(pad.S, p);
    return { ship: PILOT, target: t.body, leave: TIDE, dvx, dvy, at: t.at, rx: t.rx, ry: t.ry, cap: t.cap, maxDv: 30, snapDv: 1, iters: 3, make: pad.make, ...o };
  }

  it('turns a miss of about one capture radius into a nearby burn that docks', () => {
    const pad = launchPad();
    const { p } = pad.path(-1);
    expect(ending(p.events)).toBeUndefined();
    expect(tethersOf(pad.S, p)[0]).toMatchObject({ body: ROCK7 });
    expect(tethersOf(pad.S, p)[0].ratio).toBeGreaterThan(1);
    expect(tethersOf(pad.S, p)[0].ratio).toBeLessThan(1.2);
    const q = problem(pad, -1);
    const s = snapNow(q)!;
    expect(s).not.toBeNull();
    expect(s.body).toBe(ROCK7);
    expect(Math.hypot(s.dvx - q.dvx, s.dvy - q.dvy)).toBeLessThanOrEqual(q.snapDv);
    // Its forecast docks with the rock, cleanly: nothing else first.
    expect(ending(s.f.prediction().events)).toMatchObject({ type: 'docked', body: ROCK7 });
    // And the real world, given that burn, does exactly what the forecast showed.
    const pred = s.f.prediction();
    const dock = ending(pred.events)!;
    pad.S.commitInput(pad.burn(s.dvx, s.dvy));
    const tr = pred.tracks.get(PILOT)!;
    const evs: SimEvent[] = [];
    for (let k = 1; k < pred.steps.length && pad.S.world.step < dock.step; k++) {
      pad.S.advance(pred.steps[k] - pad.S.world.step, evs);
      const b = pad.S.world.body(PILOT)!;
      expect([b.x, b.y]).toEqual([tr[2 * k], tr[2 * k + 1]]);
    }
    pad.S.advance(dock.step + 1 - pad.S.world.step, evs);
    expect(ending(evs)).toMatchObject({ type: 'docked', body: ROCK7, step: dock.step });
  });

  it('refuses a miss too wide for the snap radius', () => {
    const pad = launchPad();
    // 3° off misses 1007 by about 2.2 capture radii: the catch is over 1.5 Δv away (found with snapDv 2).
    expect(snapNow(problem(pad, -3, { snapDv: 2 }))).not.toBeNull();
    expect(snapNow(problem(pad, -3, { snapDv: 1 }))).toBeNull();
  });

  it('refuses a catch that needs more than the tank', () => {
    const pad = launchPad();
    const s = snapNow(problem(pad, -1))!;
    const need = Math.hypot(s.dvx, s.dvy);
    // The same search with the tank just short of that burn: its trials are the same, so none is offered.
    expect(snapNow(problem(pad, -1, { maxDv: need - 1e-6 }))).toBeNull();
  });

  it('refuses when the only way there is a crash', () => {
    // No catching at all (autoDock off), and the aim point pulled inside the rock (a capture radius of
    // 0.9 rock radii, so the solver aims 0.63 radii out): every trial that gets there hits it.
    const pad = launchPad(false);
    const rock = pad.S.world.body(ROCK7)!;
    const q = problem(pad, -1, { cap: rock.radius * 0.9, snapDv: 5 });
    pad.made.length = 0;
    expect(snapNow(q)).toBeNull();
    expect(pad.made.some((f) => f.prediction().events.some((e) => e.type === 'collision' && e.body === PILOT && e.with === ROCK7))).toBe(true);
  });

  it('is deterministic', () => {
    const a = snapNow(problem(launchPad(), -1))!;
    const b = snapNow(problem(launchPad(), -1))!;
    expect([a.dvx, a.dvy, a.body]).toEqual([b.dvx, b.dvy, b.body]);
  });
});

describe('the aim with tethers and the snap', () => {
  /**
   * The arcade app with the pilot docked at Tide and a finger aiming `a`° off the loop at Δv `mag`.
   * `budget` (ms a frame) unlimited by default, so each frame finishes the preview and the snap search.
   */
  function aiming(a: number, mag = 4, set: (s: ReturnType<typeof arcadeSettings>) => void = () => {}, budget = 1e9) {
    const settings = arcadeSettings();
    settings.tuning.aimBudgetMs = budget;
    // Part 1 as it was built: time stops while aiming, the release snap on, no shift view, every
    // verdict shown. (Part 1.5 changed these defaults; test/shift.test.ts covers the new ones.)
    settings.tuning.aimTimeScale = 0;
    settings.config.slowCatch = 0;
    Object.assign(settings.arcade!, { snap: true, shift: false, verdicts: 'always' });
    set(settings);
    const app = new App(settings);
    let t = 1000;
    const tick = (n = 1) => { for (let i = 0; i < n; i++) { t += 1000 / 60; app.tick(t); } };
    tick(6);
    const aim: Aim = { ship: PILOT, sx: 200, sy: 200, x: 200, y: 200, dvx: 0, dvy: 0, candidate: null };
    app.aim = aim;
    const to = (dvx: number, dvy: number) => { const [x, y] = app.dvToScreen(aim, dvx, dvy)!; aim.x = x; aim.y = y; };
    to(mag * Math.cos(deg(a)), mag * Math.sin(deg(a)));
    const fdvx = mag * Math.cos(deg(a)), fdvy = mag * Math.sin(deg(a));
    let snaps = 0;
    app.listeners.onSnap = () => snaps++;
    return { app, aim, tick, to, fdvx, fdvy, snaps: () => snaps };
  }
  const lastInput = (app: App) => { const e = app.session.log[app.session.log.length - 1]; return e?.type === 'input' ? e.input : null; };

  it('shows tethers for a near miss, and snaps a still finger to the catch', () => {
    const { app, aim, tick, snaps } = aiming(-3);
    tick();
    expect(aim.snap).toBeTruthy();
    expect(aim.snap!.body).toBe(ROCK7);
    expect(snaps()).toBe(1);
    // The aim is the snapped burn: candidate, Δv and the shown path (it docks, green).
    expect(aim.candidate).toBe(aim.snap!.candidate);
    expect([aim.dvx, aim.dvy]).toEqual([aim.snap!.dvx, aim.snap!.dvy]);
    expect(app.aimReadouts.some((r) => r.kind === 'dock' && r.body === ROCK7)).toBe(true);
    // Within snapPx of where the finger is.
    expect(Math.hypot(aim.snap!.x - aim.x, aim.snap!.y - aim.y)).toBeLessThanOrEqual(app.settings.arcade!.snapPx);
    tick(3);
    expect(snaps()).toBe(1);
  });

  it('a sliced search (the real frame budget) finds the same snap as an unlimited one', () => {
    const whole = aiming(-3);
    whole.tick();
    const sliced = aiming(-3, 4, () => {}, 12);
    for (let i = 0; i < 2000 && !sliced.aim.snap; i++) sliced.tick();
    expect(sliced.aim.snap).toBeTruthy();
    expect([sliced.aim.snap!.dvx, sliced.aim.snap!.dvy]).toEqual([whole.aim.snap!.dvx, whole.aim.snap!.dvy]);
  });

  it('commits exactly the snapped burn, and the world follows the snapped preview', () => {
    const { app, aim, tick } = aiming(-3);
    tick();
    const snap = aim.snap!;
    const pred = app.aimPred!;
    const dock = app.aimReadouts.find((r) => r.kind === 'dock')!;
    expect(app.releaseAim()).toBe(true);
    expect(lastInput(app)).toEqual(snap.candidate);
    const S = app.session, tr = pred.tracks.get(PILOT)!;
    const evs: SimEvent[] = [];
    for (let k = 1; k < pred.steps.length && S.world.step < dock.step; k++) {
      S.advance(pred.steps[k] - S.world.step, evs);
      const b = S.world.body(PILOT)!;
      expect([b.x, b.y]).toEqual([tr[2 * k], tr[2 * k + 1]]);
    }
    S.advance(dock.step + 1 - S.world.step, evs);
    expect(ending(evs)).toMatchObject({ type: 'docked', body: ROCK7, step: dock.step });
  });

  it('holds while the finger stays near, lets go past snapHoldPx, and cancel still cancels', () => {
    const { app, aim, tick } = aiming(-3);
    tick();
    const s = aim.snap!;
    const A = app.settings.arcade!;
    // Nudged within snapHoldPx: still snapped (no new search: the finger isn't where a search starts).
    aim.x = s.x + (A.snapHoldPx - 2); aim.y = s.y;
    tick();
    expect(aim.snap).toBe(s);
    // Past it: the aim is the finger again.
    aim.x = s.x + A.snapHoldPx + 30;
    tick();
    expect(aim.snap).not.toBe(s);
    // Back into the dead zone: a release commits nothing, snapped or not.
    const n = app.session.log.length;
    aim.x = aim.sx + 2; aim.y = aim.sy;
    tick();
    expect(aim.snap).toBeFalsy();
    expect(app.releaseAim()).toBe(false);
    expect(app.session.log.length).toBe(n);
  });

  it('a wide miss does not snap', () => {
    const { app, aim, tick } = aiming(-8);
    tick(3);
    expect(app.aimTethers.length).toBeGreaterThan(0);
    expect(aim.snap).toBeFalsy();
  });

  it('off means off: no tethers, no snap, the finger\'s burn committed as before', () => {
    const { app, aim, tick, fdvx, fdvy } = aiming(-3, 4, (s) => { s.arcade!.tether = false; s.arcade!.snap = false; });
    tick(3);
    expect(app.aimTethers).toEqual([]);
    expect(aim.snap).toBeFalsy();
    // The finger's burn (through the thrust curve and back: equal to rounding).
    expect(aim.dvx).toBeCloseTo(fdvx, 9);
    expect(aim.dvy).toBeCloseTo(fdvy, 9);
    const cand = aim.candidate;
    expect(app.releaseAim()).toBe(true);
    expect(lastInput(app)).toEqual(cand);
    expect(app.coastTethers).toEqual([]);
  });

  it('is deterministic', () => {
    const one = aiming(-3); one.tick();
    const two = aiming(-3); two.tick();
    expect(one.aim.snap!.candidate).toEqual(two.aim.snap!.candidate);
    expect(one.app.aimTethers).toEqual(two.app.aimTethers);
  });
});
