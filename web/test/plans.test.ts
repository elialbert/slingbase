import { describe, expect, it } from 'vitest';
import { arcade, arcadeConfig, arcadeRules } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { Session } from '../src/game/session';
import type { SimEvent } from '../src/sim/world';

const PILOT = 100;

/**
 * The arcade hand loop (see arcade.test.ts) and the robots it builds, with robot plans asked for
 * Rules.planLatency steps ahead. `work(S, game, i)` runs between steps (the app's frames).
 */
function run(steps: number, work?: (S: Session, game: Game, i: number) => void) {
  const rules = arcadeRules(defaultRules());
  rules.accel = 40;
  const b = arcade(arcadeConfig(defaultConfig()), rules);
  const game = new Game(rules);
  const S = new Session(b.world, b.game, game);
  const evs: SimEvent[] = [];
  S.commitInput({ kind: 'burn', ship: PILOT, step: 60, dx: 0.9778630453949106, dy: -0.2092459424958849, dv: 4, accel: 40 });
  S.advance(1727, evs);
  S.commitInput({ kind: 'burn', ship: PILOT, step: 1727, dx: -0.9525440067931732, dy: 0.3044009118291323, dv: 13, accel: 40 });
  for (let i = 0; i < steps; i++) {
    S.advance(1, evs);
    work?.(S, game, i);
  }
  return { S, evs, state: state(S) };
}

const state = (S: Session) => ({
  step: S.world.step,
  bodies: S.world.bodies.map((x) => [x.id, x.x, x.y, x.vx, x.vy, x.fuel, x.attach?.host ?? -1]),
  ships: S.game.ships.map((s) => [s.id, s.trips, s.fly?.launch ?? -1, s.fly?.adj ?? 0, s.prevMiss, s.lastSkip, s.cargo]),
});

describe('robot plans asked for ahead (Rules.planLatency)', () => {
  it('the arcade asks for plans ahead', () => {
    expect(arcadeRules(defaultRules()).planLatency).toBeGreaterThan(0);
  });

  it('give the same game whether worked out between steps, in any slices, or on the spot', () => {
    const N = 120 * 300;
    const spot = run(N);
    // A fake clock: each reading is one tick, so a budget of k ticks is a few generator slices.
    let clock = 0;
    const tick = () => clock++;
    let worked = 0;
    const sliced = run(N, (S, game, i) => { if (i % 2) worked += game.work(S.game, 1 + (i % 7), tick) >= 0 ? 1 : 0; });
    expect(worked).toBeGreaterThan(0);
    expect(spot.state.ships.some((s) => (s[1] as number) >= 1)).toBe(true); // a robot flew
    expect(sliced.state).toEqual(spot.state);
    expect(sliced.evs).toEqual(spot.evs);
  }, 120_000);

  it('a rewind replays plans in progress to the same future', () => {
    const { S } = run(120 * 260, (S, game) => game.work(S.game, 2));
    const at = S.world.step;
    // Somewhere with a robot waiting on plans.
    expect(S.game.ships.some((s) => s.jobs.length > 0 || s.fly)).toBe(true);
    S.advance(120 * 40);
    const ahead = state(S);
    S.rewindTo(at - 300);
    S.advance(at + 120 * 40 - S.world.step);
    expect(state(S)).toEqual(ahead);
  }, 120_000);
});
