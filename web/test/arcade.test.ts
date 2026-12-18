import { describe, expect, it } from 'vitest';
import { arcade, arcadeConfig, arcadeRules } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { Session } from '../src/game/session';
import { AttachMode, type SimEvent } from '../src/sim/world';

const PILOT = 100, TIDE = 3, ROCK = 1007;

/**
 * A pilot flies Tide → belt rock → Tide by hand. These burns were found by
 * search; if the arcade layout changes they need finding again.
 */
function handLoop() {
  const rules = arcadeRules(defaultRules());
  rules.accel = 40;
  const b = arcade(arcadeConfig(defaultConfig()), rules);
  const game = new Game(rules);
  const S = new Session(b.world, b.game, game);
  const evs: SimEvent[] = [];
  S.commitInput({ kind: 'burn', ship: PILOT, step: 60, dx: 0.9778630453949106, dy: -0.2092459424958849, dv: 4, accel: 40 });
  S.advance(1727, evs);
  S.commitInput({ kind: 'burn', ship: PILOT, step: 1727, dx: -0.9525440067931732, dy: 0.3044009118291323, dv: 13, accel: 40 });
  const home = () => S.world.body(PILOT)!.attach?.host === TIDE;
  while (!home() && S.world.step < 1727 + 120 * 60) S.advance(1, evs);
  return { S, game, rules, evs };
}

describe('arcade lanes', () => {
  it('a hand-flown loop becomes two lanes, its ore builds a robot, and the robot flies the loop', () => {
    const { S, game, rules, evs } = handLoop();
    expect(evs.some((e) => e.type === 'docked' && e.body === ROCK)).toBe(true);
    expect(S.world.body(PILOT)!.attach?.host).toBe(TIDE);
    expect(S.game.routes.map((r) => [r.from, r.to])).toEqual([[TIDE, ROCK], [ROCK, TIDE]]);
    expect(S.game.markets.find((m) => m.body === TIDE)!.delivered).toBe(rules.cargoCap);
    // One load is one new robot, and an idle robot at a planet takes the loop.
    expect(S.game.ships.length).toBe(2);
    S.advance(2);
    const bot = S.game.ships[1];
    expect(bot.auto).toBe(true);
    expect(bot.orders).toEqual(S.game.routes.map((r) => r.id));
    // The pilot is never adopted, and is never "in trouble".
    const me = S.game.ships[0];
    expect(me.auto).toBe(false);
    expect(game.inTrouble(S.game, S.world, me)).toBe(false);
    // The robot delivers on its own, which builds more robots. Its windows come round slowly:
    // the first trip home took about four minutes in a search run.
    S.advance(120 * 300, evs);
    expect(bot.trips).toBeGreaterThanOrEqual(2);
    expect(S.game.ships.length).toBeGreaterThan(2);
    expect(S.game.ships.length).toBeLessThanOrEqual(rules.maxShips);
  }, 60_000);

  it('grabbing a robot makes it the pilot and stops its autopilot', () => {
    const { S, game } = handLoop();
    S.advance(2);
    const bot = S.game.ships[1];
    expect(bot.auto).toBe(true);
    S.commitAction({ kind: 'pilot', ship: bot.id });
    S.advance(1);
    expect(S.game.pilot).toBe(bot.id);
    expect(bot.auto).toBe(false);
    expect(bot.orders).toEqual([]);
    // The robot let go of is at a planet with lanes, so it picks up the loop.
    S.advance(2);
    expect(S.game.ships[0].auto).toBe(true);
    expect(game.inTrouble(S.game, S.world, bot)).toBe(false);
  });

  it('a robot stranded on a rock with no lane home shows as in trouble', () => {
    const { S, game } = handLoop();
    S.advance(2);
    const bot = S.game.ships[1];
    S.commitAction({ kind: 'pilot', ship: PILOT });
    // Drop the way home: the robot docked at the rock has nowhere to go.
    S.advance(1);
    const w = S.world, rock = w.body(ROCK)!, b = w.body(bot.id)!;
    b.attach = { host: ROCK, mode: AttachMode.Dock, step: w.step, ox: rock.radius * 1.6, oy: 0 };
    S.game.routes = S.game.routes.filter((r) => r.from !== ROCK);
    expect(game.inTrouble(S.game, w, bot)).toBe(true);
  });

  it('a close pass by a planet pays fuel back once per flight, more the closer', () => {
    const RIME = 7;
    const fly = (miss: number) => {
      const rules = arcadeRules(defaultRules());
      const b = arcade(arcadeConfig(defaultConfig()), rules);
      const S = new Session(b.world, b.game, new Game(rules));
      const w = S.world, p = w.body(RIME)!, s = w.body(PILOT)!;
      // Free, falling past Rime from 100 units "below" at well over escape speed, outside its
      // catch ring (63) and inside its pull's reach (7 radii, 126).
      s.attach = null;
      s.x = p.x + miss; s.y = p.y - 100; s.vx = p.vx; s.vy = p.vy + 40; s.fuel = 20;
      S.game.ships[0].grazed = [];
      const evs: SimEvent[] = [];
      S.advance(120 * 12, evs);
      const pass = evs.find((e) => e.type === 'closestApproach' && e.body === RIME);
      const notes = S.game.notes.filter((n) => n.kind === 'graze' && n.body === RIME);
      return { rules, S, pass, notes, fuel: S.world.body(PILOT)!.fuel };
    };
    const near = fly(85), far = fly(110), wide = fly(220);
    expect(near.pass && far.pass).toBeTruthy();
    expect(near.notes.length).toBe(1);
    expect(far.notes.length).toBe(1);
    expect(near.notes[0].value!).toBeGreaterThan(far.notes[0].value!);
    expect(near.notes[0].value!).toBeLessThanOrEqual(near.rules.grazeFuel);
    // The refund is the fuel gained: nothing else burns or refuels in free flight.
    expect(near.fuel).toBeCloseTo(20 + near.notes[0].value!, 9);
    expect(near.S.game.ships[0].grazed).toContain(RIME);
    // Out past the pull's reach there is nothing.
    expect(wide.notes.length).toBe(0);
    expect(wide.fuel).toBe(20);
  });
});
