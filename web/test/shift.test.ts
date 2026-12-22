// The shift view (docs/core-loop.md, Part 1.5): streaks in closed form, the
// time-to-colour ramp, the ribbon between the side paths, ghosts in the
// ribbon, verdict gating, and committing a burn while time runs slow.

import { describe, expect, it } from 'vitest';
import { App, type Aim } from '../src/app/app';
import { arcadeSettings } from '../src/app/arcadeplay';
import { ARCADE_LOOK } from '../src/app/arcadelook';
import { bandColor, findGhosts, railAt, rampColor, shiftBand, streakBodies, timeColor, verdictShows } from '../src/app/shift';
import { findTethers } from '../src/app/tether';
import { arcade, arcadeConfig, arcadeRules } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { defaultRules } from '../src/game/rules';
import { Forecast } from '../src/sim/forecast';
import type { Input } from '../src/sim/world';

const PILOT = 100, TIDE = 3;
/** The hand-loop launch off Tide (arcade.test.ts, aimhelp.test.ts). */
const LOOP = Math.atan2(-0.2092459424958849, 0.9778630453949106);
const deg = (a: number) => LOOP + (a * Math.PI) / 180;
const S = ARCADE_LOOK.shift;

function world() {
  const rules = arcadeRules(defaultRules());
  return arcade(arcadeConfig(defaultConfig()), rules).world;
}

/** Hue (degrees, 0..360) and relative luminance of an RGB in 0..1. */
function hue([r, g, b]: readonly number[]) {
  const mx = Math.max(r, g, b), mn = Math.min(r, g, b), d = mx - mn;
  let h = mx === r ? ((g - b) / d) % 6 : mx === g ? (b - r) / d + 2 : (r - g) / d + 4;
  h *= 60;
  return h < 0 ? h + 360 : h;
}
const lum = ([r, g, b]: readonly number[]) => 0.2126 * r + 0.7152 * g + 0.0722 * b;

describe('streaks', () => {
  it('sample every rail body exactly where the stepped world puts it', () => {
    const w = world();
    const bodies = streakBodies(w, (id) => id >= 1000);
    expect(bodies.length).toBeGreaterThan(40); // planets, moon and rocks
    const s0 = w.step;
    const at = [s0 + 1, s0 + 37, s0 + 500, s0 + 1234];
    // Asked for before stepping: a closed form, not a prediction.
    const want = at.map((s) => bodies.map((b) => railAt(w, b.id, s)!));
    for (let k = 0; k < at.length; k++) {
      w.advanceTo(at[k]);
      bodies.forEach((b, j) => {
        const body = w.body(b.id)!;
        expect([body.x, body.y]).toEqual(want[k][j]); // bit-for-bit
      });
    }
  });
});

describe('the time ramp', () => {
  it('redshifts: bluish white now, then ever redder and darker, with no green or violet', () => {
    // Redder = less blue, then less green, relative to red; darker = lower luminance. Each runs one way.
    let b0 = Infinity, g0 = Infinity, l0 = Infinity;
    for (let i = 0; i <= 200; i++) {
      const c = rampColor(i / 200, S.stops);
      const [r, g, b] = c;
      expect(b / r).toBeLessThanOrEqual(b0 + 1e-12);
      expect(g / r).toBeLessThanOrEqual(g0 + 1e-12);
      expect(lum(c)).toBeLessThanOrEqual(l0 + 1e-12);
      if (i > 0) expect(g).toBeLessThanOrEqual(Math.max(r, b)); // never green
      b0 = b / r; g0 = g / r; l0 = lum(c);
    }
    const now = rampColor(0, S.stops), far = rampColor(1, S.stops);
    expect(now[2]).toBeGreaterThanOrEqual(now[0]); // a blue cast
    expect(lum(now)).toBeGreaterThan(0.85); // white-hot
    expect(hue(far) > 345 || hue(far) < 10).toBe(true); // red
    expect(lum(far)).toBeLessThan(0.1); // nearly the dark background
    // Never as bright as DANGER's red (the crash X), anywhere red.
    expect(lum(far)).toBeLessThan(lum(ARCADE_LOOK.color.danger) / 3);
  });

  it('gives the same colour for a time whether it is drawn as a band (streaks, ribbon, dots) or a ghost', () => {
    const n = 16, max = 100;
    for (let sec = 0; sec <= 120; sec += 0.37) {
      expect(timeColor(sec, n, max, S.stops)).toEqual(bandColor(shiftBand(sec, n, max), n, S.stops));
    }
    // Later is never earlier in the ramp.
    for (let sec = 0; sec < 120; sec += 0.5) expect(shiftBand(sec + 0.5, n, max)).toBeGreaterThanOrEqual(shiftBand(sec, n, max));
  });
});

describe('verdicts', () => {
  it("'late' hides a dock 20 s out and shows it at 5 s, while coasting", () => {
    expect(verdictShows('dock', false, 'late', 20, 6)).toBe(false);
    expect(verdictShows('dock', false, 'late', 5, 6)).toBe(true);
    expect(verdictShows('dud', false, 'late', 20, 6)).toBe(false);
  });
  it("'always' shows everything, 'never' nothing, while coasting", () => {
    for (const k of ['dock', 'warn', 'dud', 'crash'] as const) {
      expect(verdictShows(k, false, 'always', 50, 6)).toBe(true);
      expect(verdictShows(k, false, 'never', 1, 6)).toBe(false);
    }
  });
  it('shows a crash X while aiming in every mode, and other verdicts only with always', () => {
    for (const m of ['always', 'late', 'never'] as const) {
      expect(verdictShows('crash', true, m, 60, 6)).toBe(true);
      expect(verdictShows('dock', true, m, 1, 6)).toBe(m === 'always');
    }
  });
});

describe('ghosts', () => {
  /** A launch path off Tide (as the aim previews it) and the ghosts it would have for a ribbon of half-width h. */
  function launch(a: number, mag: number) {
    const w = world();
    const dvx = mag * Math.cos(deg(a)), dvy = mag * Math.sin(deg(a));
    const dv = Math.hypot(dvx, dvy);
    const burn: Input = { kind: 'burn', ship: PILOT, step: w.step, dx: dvx / dv, dy: dvy / dv, dv, accel: 40 };
    const f = new Forecast(w, [burn], 4, [PILOT], true, PILOT);
    f.extend(w.step + 3000, 1e9);
    const p = f.prediction();
    const o = { max: Infinity, leave: TIDE, leaveSteps: 480, end: Infinity, skip: [] as number[] };
    return { w, p, o };
  }

  it('reports a body inside the ribbon (with its time), not one outside it, and keeps at most ghostMax', () => {
    const { w, p, o } = launch(-6, 4);
    // Every closest pass, any distance: the ground truth the ghosts are picked from.
    const all = findTethers(p, w, PILOT, { reach: Infinity, max: Infinity, leave: o.leave, leaveSteps: o.leaveSteps, end: o.end, skip: o.skip, prev: [], margin: 0 });
    expect(all.length).toBeGreaterThan(3);
    // A ribbon half-width between two passes' gaps: the nearer one is in, the farther one out.
    const byGap = [...all].sort((x, y) => (x.dist - x.cap) - (y.dist - y.cap));
    const inside = byGap[0], outside = byGap[byGap.length - 1];
    const half = ((inside.dist - inside.cap) + (outside.dist - outside.cap)) / 2;
    const gs = findGhosts(p, w, PILOT, () => half, o);
    const g = gs.find((x) => x.body === inside.body)!;
    expect(g).toBeTruthy();
    expect(g.step).toBe(inside.step);
    expect(g.step).toBeGreaterThan(w.step);
    expect(gs.some((x) => x.body === outside.body)).toBe(false);
    for (const x of gs) expect(x.dist).toBeLessThanOrEqual(half + x.cap);
    // ghostMax holds, nearest first.
    const wide = findGhosts(p, w, PILOT, () => 1e9, { ...o, max: 2 });
    expect(wide.length).toBe(2);
    expect(wide[0].dist).toBeLessThanOrEqual(wide[1].dist);
    expect(findGhosts(p, w, PILOT, () => 1e9, { ...o, max: 0 })).toEqual([]);
  });
});

/** An arcade app with its default settings (shift view on), the pilot docked at Tide and an aim held. */
function aiming(a: number, mag: number) {
  const settings = arcadeSettings();
  settings.tuning.aimBudgetMs = 1e9;
  const app = new App(settings);
  let t = 1000;
  const tick = (n = 1) => { for (let i = 0; i < n; i++) { t += 1000 / 60; app.tick(t); } };
  tick(6);
  const aim: Aim = { ship: PILOT, sx: 200, sy: 200, x: 200, y: 200, dvx: 0, dvy: 0, candidate: null };
  app.aim = aim;
  const to = (dvx: number, dvy: number) => { const [x, y] = app.dvToScreen(aim, dvx, dvy)!; aim.x = x; aim.y = y; };
  if (mag > 0) to(mag * Math.cos(deg(a)), mag * Math.sin(deg(a)));
  return { app, aim, tick };
}

describe('the ribbon', () => {
  it('widens along a typical shot', () => {
    const { app, tick } = aiming(-6, 3);
    tick(4);
    const rb = app.ribbon!;
    expect(rb).toBeTruthy();
    const n = rb.steps.length;
    expect(n).toBeGreaterThan(20);
    const half = (k: number) => Math.hypot(rb.l[2 * k] - rb.r[2 * k], rb.l[2 * k + 1] - rb.r[2 * k + 1]) / 2;
    // Spread grows with time: the first few seconds are narrower than later on, which are narrower still.
    const q = (f: number) => half(Math.floor((n - 1) * f));
    expect(q(0.05)).toBeLessThan(q(0.3));
    expect(q(0.3)).toBeLessThan(q(0.6));
    expect(half(0)).toBeLessThan(1);
  });

  it('is absent for a zero-length drag and for a burn past the tank, without failing', () => {
    const still = aiming(0, 0);
    expect(() => still.tick(3)).not.toThrow();
    expect(still.app.sideBurns(still.aim)).toBeNull();
    expect(still.app.ribbon).toBeNull();

    const big = aiming(-6, 3);
    const ship = big.app.world.body(PILOT)!;
    ship.fuel = 1; // less than the 3 the drag asks for
    expect(() => big.tick(3)).not.toThrow();
    expect(big.app.sideBurns(big.aim)).toBeNull();
    expect(big.app.ribbon).toBeNull();
  });
});

describe('slow time while aiming', () => {
  const lastInput = (app: App) => { const e = app.session.log[app.session.log.length - 1]; return e?.type === 'input' ? e.input : null; };

  it('runs the clock slowly and commits the finger’s burn at the release step', () => {
    const { app, aim, tick } = aiming(-6, 3);
    expect(app.t.aimTimeScale).toBe(0.15);
    expect(app.settings.arcade!.snap).toBe(false);
    const s0 = app.world.step;
    tick(60); // ~1 s of real time
    const ran = app.world.step - s0;
    // 0.15 × 120 steps/s × 1 s = 18 steps (±1 for where the frame boundaries fall).
    expect(Math.abs(ran - 18)).toBeLessThanOrEqual(1);
    // The finger moves on: release commits what it holds now, not an earlier preview or a stale candidate.
    const dvx = 2.5 * Math.cos(deg(-4)), dvy = 2.5 * Math.sin(deg(-4));
    const [x, y] = app.dvToScreen(aim, dvx, dvy)!;
    aim.x = x; aim.y = y;
    const at = app.world.step + app.leadSteps();
    expect(app.releaseAim()).toBe(true);
    const c = lastInput(app)!;
    expect(c.kind).toBe('burn');
    if (c.kind !== 'burn') return;
    expect(c.step).toBe(at);
    const [wx, wy] = app.dragToDv(x - aim.sx, y - aim.sy);
    expect(c.dv).toBe(Math.hypot(wx, wy));
    expect(c.dx).toBe(wx / c.dv);
    expect(c.dy).toBe(wy / c.dv);
    expect(app.ribbon).toBeNull();
  });

  it('stops the clock with the old setting (aimTimeScale 0)', () => {
    const settings = arcadeSettings();
    settings.tuning.aimTimeScale = 0;
    const app = new App(settings);
    let t = 1000;
    for (let i = 0; i < 6; i++) { t += 1000 / 60; app.tick(t); }
    app.aim = { ship: PILOT, sx: 200, sy: 200, x: 260, y: 230, dvx: 0, dvy: 0, candidate: null };
    const s0 = app.world.step;
    for (let i = 0; i < 60; i++) { t += 1000 / 60; app.tick(t); }
    expect(app.world.step).toBe(s0);
    expect(app.leadSteps()).toBe(0);
  });
});
