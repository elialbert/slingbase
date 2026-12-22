// Play notes of 2026-12-18 on the shift view: streaks only near where the path
// crosses an orbit, the fuel marker while aiming, and tap-to-select before aiming.

import { describe, expect, it } from 'vitest';
import { App } from '../src/app/app';
import { arcadeSettings, RobotWatch } from '../src/app/arcadeplay';
import { findCrossings, railAt, verdictShows } from '../src/app/shift';
import { arcade, arcadeConfig, arcadeRules } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { defaultRules } from '../src/game/rules';
import type { Prediction } from '../src/sim/predict';

const PILOT = 100, DUNE = 4;

function world() {
  return arcade(arcadeConfig(defaultConfig()), arcadeRules(defaultRules())).world;
}

/** A straight path for a pretend ship from (x0, y0) to (x1, y1), one sample a step. */
function line(w: ReturnType<typeof world>, x0: number, y0: number, x1: number, y1: number, n = 400): Prediction {
  const tr = new Float64Array(2 * n), steps = new Float64Array(n);
  for (let k = 0; k < n; k++) {
    const u = k / (n - 1);
    tr[2 * k] = x0 + (x1 - x0) * u; tr[2 * k + 1] = y0 + (y1 - y0) * u; steps[k] = w.step + k;
  }
  // Dune's track too, as an aim forecast carries every massive body's.
  const dune = new Float64Array(2 * n);
  for (let k = 0; k < n; k++) { const q = railAt(w, DUNE, w.step + k)!; dune[2 * k] = q[0]; dune[2 * k + 1] = q[1]; }
  return { steps, tracks: new Map([[PILOT, tr], [DUNE, dune]]), events: [], final: w };
}

describe('streak crossings', () => {
  const opts = { max: 16, leave: -1, leaveSteps: 0, end: Infinity, skip: [] };

  it('reports a body that is near the path when the robot is there, with that moment', () => {
    const w = world();
    // Where Dune will be in 2 s; the pretend ship passes 10 units to one side of it at that step.
    const at = railAt(w, DUNE, w.step + 240)!;
    const p = line(w, at[0] - 240 * 0.2, at[1] + 10, at[0] + 159 * 0.2, at[1] + 10);
    const cs = findCrossings(p, w, PILOT, () => 0, 0, opts).filter((c) => c.body === DUNE);
    expect(cs.length).toBe(1);
    // The closest pass is near step 240 (Dune moves ~33 u/s, the ship 24 u/s: the minimum of their
    // distance is within a second of the moment they are abreast).
    expect(Math.abs(cs[0].step - (w.step + 240))).toBeLessThan(120);
    // The ghost is Dune where it is at that step, exactly (the rail's closed form).
    const g = railAt(w, DUNE, cs[0].step)!;
    expect(cs[0].bx).toBeCloseTo(g[0], 6);
    expect(cs[0].by).toBeCloseTo(g[1], 6);
  });

  it('does not report an orbit the path crosses while the body is elsewhere', () => {
    const w = world();
    // Across Dune's orbit (r = 252) on the far side of the star from Dune.
    const d = railAt(w, DUNE, w.step)!;
    const ux = -d[0] / 252, uy = -d[1] / 252;
    const p = line(w, ux * 200, uy * 200, ux * 300, uy * 300);
    expect(findCrossings(p, w, PILOT, () => 0, 0, opts).filter((c) => c.body === DUNE)).toEqual([]);
    // Nor with a generous reach of 50 units: Dune is ~500 away for the whole 3.3 s path.
    expect(findCrossings(p, w, PILOT, () => 0, 50, opts).filter((c) => c.body === DUNE)).toEqual([]);
  });

  it('a wider reach takes in a pass that just misses the meeting’s width', () => {
    const w = world();
    const cap = w.captureRadius(w.body(DUNE)!);
    const at = railAt(w, DUNE, w.step + 240)!;
    // Abreast of Dune at step 240, but 20 units outside its capture ring.
    const off = cap + 20;
    const r = Math.hypot(at[0], at[1]), ox = (at[0] / r) * off, oy = (at[1] / r) * off;
    const tx = -at[1] / r, ty = at[0] / r; // along Dune's motion: the ship keeps pace beside it
    const v = 0.27; // units a step, about Dune's 33 u/s
    const p = line(w, at[0] + ox - tx * v * 240, at[1] + oy - ty * v * 240, at[0] + ox + tx * v * 159, at[1] + oy + ty * v * 159);
    expect(findCrossings(p, w, PILOT, () => 0, 0, opts).filter((c) => c.body === DUNE)).toEqual([]);
    expect(findCrossings(p, w, PILOT, () => 0, 40, opts).filter((c) => c.body === DUNE).length).toBe(1);
  });
});

describe('the fuel marker', () => {
  it('shows while aiming and coasting in every verdict mode', () => {
    for (const mode of ['always', 'late', 'never'] as const) {
      expect(verdictShows('fuel', true, mode, 50, 6)).toBe(true);
      expect(verdictShows('fuel', false, mode, 50, 6)).toBe(true);
    }
    expect(verdictShows('warn', true, 'late', 1, 6)).toBe(false);
  });
});

describe('tap first', () => {
  function play(tapFirst: boolean) {
    const settings = arcadeSettings();
    settings.rules.buildTime = 0;
    const app = new App(settings);
    const watch = new RobotWatch(app, { respawnDelay: 1.2, strandedDelay: 3, emptyFuel: 0.25, lostExtents: 3, tapFirst });
    let t = 1000;
    const run = (sec: number) => { for (let k = 0; k < Math.round(sec * 60); k++) { t += 1000 / 60; app.tick(t); watch.update(); } };
    run(0.2);
    return { app, watch, run };
  }

  it('starts with no robot selected, and a tap on the robot selects it', () => {
    const { app, watch, run } = play(true);
    expect(app.selected).toBe(-1);
    watch.tapped(PILOT);
    run(0.1);
    expect(app.selected).toBe(PILOT);
    watch.tapped(-1);
    run(0.1);
    expect(app.selected).toBe(-1);
  });

  it('off: the robot is selected from the start, as before', () => {
    const { app } = play(false);
    expect(app.selected).toBe(PILOT);
  });
});
