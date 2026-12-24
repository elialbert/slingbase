// The slow-approach catch (Config.slowCatch): a rock's ring grows as the ship
// slows, and a ship inside the grown ring is turned onto the rock, paid from its tank.

import { describe, expect, it } from 'vitest';
import { arcade, arcadeConfig, arcadeRules } from '../src/game/scenarios';
import { defaultConfig, type Config } from '../src/sim/config';
import { defaultRules } from '../src/game/rules';
import type { SimEvent } from '../src/sim/world';

const PILOT = 100, ROCK = 1000, TIDE = 3;

/**
 * The arcade world with the pilot set free beside belt rock 1000: `off` units to one side of the
 * rock's path, 12 behind it (close, so the star has no time to bend the pass), closing along the rock's motion at relative speed `v`. Left alone it
 * passes the rock `off` away.
 */
function pass(off: number, v: number, cfg: Partial<Config> = {}, fuel = 60) {
  const b = arcade({ ...arcadeConfig(defaultConfig()), ...cfg }, arcadeRules(defaultRules()));
  const w = b.world;
  w.advanceTo(2); // rails placed, velocities set
  const r = w.body(ROCK)!, s = w.body(PILOT)!;
  const sp = Math.hypot(r.vx, r.vy), tx = r.vx / sp, ty = r.vy / sp;
  s.attach = null; s.departing = -1;
  s.x = r.x - tx * 12 - ty * off; s.y = r.y - ty * 12 + tx * off;
  s.vx = r.vx + tx * v; s.vy = r.vy + ty * v;
  s.fuel = fuel;
  const evs: SimEvent[] = [];
  for (let k = 0; k < 120 * 20 && !w.body(PILOT)!.attach; k++) w.advance(1, evs);
  return { w, evs, s: w.body(PILOT)! };
}

describe('slow-approach catch', () => {
  it('the plain ring is 8 around a belt rock, and a pass 14 away misses with the rule off', () => {
    const { w, s, evs } = pass(14, 6, { slowCatch: 0 });
    expect(w.captureRadius(w.body(ROCK)!)).toBe(8);
    expect(s.attach).toBeNull();
    expect(evs.some((e) => e.type === 'dockSteer')).toBe(false);
  });

  it('a slow pass 14 away is turned in and docks, and pays for the turn and the brake', () => {
    // At 6 u/s the ring reaches 8·(1 + 2·(1 − 6/25)) = 20.2: 14 is inside it.
    const { s, evs } = pass(14, 6);
    expect(s.attach?.host).toBe(ROCK);
    const steer = evs.find((e) => e.type === 'dockSteer');
    expect(steer && steer.type === 'dockSteer' && steer.body).toBe(ROCK);
    // The turn keeps the speed, so it costs less than twice it; the brake costs about the speed.
    // Together under 3 × 6, and more than the brake alone.
    expect(60 - s.fuel).toBeGreaterThan(6);
    expect(60 - s.fuel).toBeLessThan(18);
  });

  it('a fast pass at the same distance is not caught', () => {
    // At 24 u/s the ring reaches 8·(1 + 2·(1/25)) = 8.6.
    const { s, evs } = pass(14, 24);
    expect(s.attach).toBeNull();
    expect(evs.some((e) => e.type === 'dockSteer')).toBe(false);
  });

  it('nor one beyond the grown ring, however slow', () => {
    // The ring never reaches past 8·3 = 24.
    expect(pass(30, 2).s.attach).toBeNull();
  });

  it('a tank that cannot pay for the turn and the brake is left alone', () => {
    const { s, evs } = pass(14, 6, {}, 5);
    expect(s.attach).toBeNull();
    expect(evs.some((e) => e.type === 'dockSteer')).toBe(false);
    expect(s.fuel).toBe(5);
  });

  it('bases keep their plain ring', () => {
    const w = arcade(arcadeConfig(defaultConfig()), arcadeRules(defaultRules())).world;
    const tide = w.body(TIDE)!;
    expect(w.slowCatchMax(tide)).toBe(w.captureRadius(tide));
    expect(w.slowCatchRadius(tide, w.captureRadius(tide), 0)).toBe(w.captureRadius(tide));
  });
});
