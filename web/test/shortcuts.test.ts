import { describe, expect, it } from 'vitest';
import { arcade, arcadeConfig, arcadeRules } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { Session } from '../src/game/session';
import { World, type SimEvent } from '../src/sim/world';
import { Ephemeris, EPH_BLOCK } from '../src/sim/ephemeris';

const PILOT = 100;

/** The arcade hand loop (see arcade.test.ts), then robots flying it for a while. */
function run(minutes: number) {
  const rules = arcadeRules(defaultRules());
  rules.accel = 40;
  const b = arcade(arcadeConfig(defaultConfig()), rules);
  const S = new Session(b.world, b.game, new Game(rules));
  const evs: SimEvent[] = [];
  S.commitInput({ kind: 'burn', ship: PILOT, step: 60, dx: 0.9778630453949106, dy: -0.2092459424958849, dv: 4, accel: 40 });
  S.advance(1727, evs);
  S.commitInput({ kind: 'burn', ship: PILOT, step: 1727, dx: -0.9525440067931732, dy: 0.3044009118291323, dv: 13, accel: 40 });
  S.advance(120 * 60 * minutes, evs);
  const bodies = S.world.bodies.map((x) => [x.id, x.x, x.y, x.vx, x.vy, x.fuel, x.attach?.host ?? -1, x.target]);
  return { bodies, evs, ships: S.game.ships.length };
}

describe('engine shortcuts', () => {
  it('the arcade with robots runs bit-identically with and without them', () => {
    const fast = run(3);
    World.noShortcuts = true;
    let slow;
    try { slow = run(3); } finally { World.noShortcuts = false; }
    expect(fast.ships).toBeGreaterThan(1); // robots flew (and planned trial flights)
    expect(fast.evs.some((e) => e.type === 'docked')).toBe(true);
    expect(fast.bodies).toEqual(slow.bodies);
    expect(fast.evs).toEqual(slow.evs);
  }, 120_000);

  it('the rail table keeps at most cap blocks and refills one it dropped identically', () => {
    const e = new Ephemeris(Float64Array.from([0.3, 2]), Float64Array.from([0.01, -0.2]), 1 / 120);
    e.cap = 2;
    const first = e.block(5).slice();
    e.block(EPH_BLOCK * 3);
    e.block(EPH_BLOCK * 9);
    expect(e.fills).toBe(3);
    expect(e.block(7)).toEqual(first); // dropped, made again
    expect(e.fills).toBe(4);
    const o = 2 * 2 * 5;
    expect(first[o + 2]).toBe(Math.cos(2 + -0.2 * (5 * (1 / 120))));
  });
});
