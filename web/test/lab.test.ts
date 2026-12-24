import { describe, expect, it } from 'vitest';
import { EXPERIMENTS, experimentSettings, PAGE_SCENARIOS } from '../src/app/experiments';
import { arcadeSettings } from '../src/app/arcadetuning';
import { decodeSettings, encodeSettings } from '../src/app/tuning';
import { AttachMode } from '../src/sim/world';
import { DUNE, flyLeg, HOME, labSession, NEAR, RICH, ROUTES, SEC, SHIP, ship, sig, type Leg } from './labroutes';

describe('experiment presets and their links', () => {
  it('each preset round trips, alone and with changes, and names itself in the link', () => {
    for (const n of EXPERIMENTS) {
      expect(decodeSettings(encodeSettings(experimentSettings(n), experimentSettings(n)), experimentSettings)).toEqual(experimentSettings(n));
      const s = experimentSettings(n);
      s.rules.tank = 33;
      s.lab!.fastCoast = 8;
      s.params.richOre = 55;
      expect(decodeSettings(encodeSettings(s, experimentSettings(n)), experimentSettings)).toEqual(s);
    }
  });

  it('a bare page, an old link and a broken link are the arcade as before', () => {
    expect(experimentSettings()).toEqual(arcadeSettings());
    expect(experimentSettings('nonsense')).toEqual(arcadeSettings());
    expect(decodeSettings('%7Bnot json', experimentSettings)).toEqual(arcadeSettings());
    const old = decodeSettings(encodeURIComponent(JSON.stringify({ r: { grazeFuel: 0 } })), experimentSettings);
    expect(old.scenario).toBe('arcade');
    expect(old.lab!.editor).toBe('release');
    expect(old.rules.grazeFuel).toBe(0);
    expect(old.rules.tank).toBe(arcadeSettings().rules.tank);
  });

  it('a preset is a fresh copy every time', () => {
    experimentSettings('risk').rules.tank = 1;
    expect(experimentSettings('risk').rules.tank).toBe(40);
    for (const n of EXPERIMENTS) expect(PAGE_SCENARIOS).toContain(experimentSettings(n).scenario);
  });
});

describe('the lab', () => {
  it('two builds are identical and stay so', () => {
    const a = labSession().s, b = labSession().s;
    expect(sig(a)).toBe(sig(b));
    a.advance(3000); b.advance(3000);
    expect(sig(a)).toBe(sig(b));
  });

  it('has one ship, one market at home, two graded deposits and an assist body that is neither', () => {
    const { s } = labSession();
    expect(s.game.ships.map((x) => x.id)).toEqual([SHIP]);
    expect(s.game.markets.map((m) => m.body)).toEqual([HOME]);
    expect(s.game.deposits.map((d) => [d.body, d.ore, d.grade])).toEqual([[NEAR, 10, 1], [RICH, 10, 2]]);
    expect(s.world.bodies.filter((b) => b.base).map((b) => b.id)).toEqual([HOME]);
    expect(s.world.body(DUNE)!.base).toBe(false);
    s.advance(120 * SEC);
    expect(s.game.ships).toHaveLength(1); // nothing is built
  });
});

describe('measured routes', () => {
  const trip = (legs: readonly Leg[], stay = 2 * SEC) => {
    const { s } = labSession();
    return { s, legs: legs.map((l) => { const r = flyLeg(s, l, stay); return { ...r, host: ship(s).attach?.host, left: ship(s).fuel }; }) };
  };
  const matches = (legs: readonly Leg[], got: ReturnType<typeof trip>['legs']) => got.forEach((g, i) => {
    expect(g.host).toBe(legs[i].target);
    expect(g.steps).toBe(legs[i].steps);
    expect(g.fuel).toBeCloseTo(legs[i].fuel, 3);
  });

  it.each(['near', 'rich', 'both'] as const)('%s and home again fits one tank, and banks what it carried', (name) => {
    const { s, legs } = trip(ROUTES[name]);
    matches(ROUTES[name], legs);
    const worth = { near: 10, rich: 20, both: 30 }[name];
    expect(s.game.markets[0].delivered).toBeCloseTo(worth, 9);
    const done = s.game.sorties.done.at(-1)!;
    expect(done).toMatchObject({ result: 'home', worth: expect.closeTo(worth, 9), ore: expect.closeTo(name === 'both' ? 20 : 10, 9) });
    expect(done.fuel).toBeCloseTo(ROUTES[name].reduce((a, l) => a + l.fuel, 0), 2);
    expect(done.fuel).toBeLessThan(40);
  });

  it('one trip for both costs less fuel than two trips', () => {
    const sum = (l: readonly Leg[]) => l.reduce((a, x) => a + x.fuel, 0);
    expect(sum(ROUTES.both)).toBeLessThan(sum(ROUTES.near) + sum(ROUTES.rich) - 20);
  });

  it('the fast way out arrives sooner but the measured way home is then out of reach', () => {
    const { s, legs } = trip(ROUTES.nearFast);
    matches(ROUTES.nearFast, legs);
    expect(ROUTES.nearFast[0].steps).toBeLessThan(ROUTES.near[0].steps * 0.6);
    expect(legs[0].left).toBeLessThan(ROUTES.near[1].fuel);
    const back = flyLeg(s, ROUTES.near[1]);
    expect(back.events.some((e) => e.type === 'docked')).toBe(false);
    expect(s.game.markets[0].delivered ?? 0).toBe(0);
  });

  it('a later burn beats the one-burn route from the same departure on both fuel and time', () => {
    const one = trip(ROUTES.oneBurn, 0).legs, two = trip(ROUTES.laterBurn, 0).legs;
    matches(ROUTES.oneBurn, one); matches(ROUTES.laterBurn, two);
    expect(two[0].fuel).toBeLessThan(one[0].fuel - 5);
    expect(two[0].steps).toBeLessThan(one[0].steps);
  });

  it('splitting a burn into two in a row is no better (the later burn earns its keep by its timing)', () => {
    const L = ROUTES.oneBurn[0], half = L.dv / 2;
    // The second half as soon as the first is over.
    const at = Math.ceil((half / 40) * SEC) + 1;
    const split = trip([{ ...L, dv: half, node: { at, ang: L.ang, dv: half } }], 0).legs[0];
    expect(split.host === NEAR && split.fuel < L.fuel - 1).toBe(false);
  });

  it('round Dune, when a burn is made decides whether the rock is reached', () => {
    const at = 2645;
    const reached = [-120, 0, 120].map((d) => {
      const l: Leg = { target: NEAR, wait: 18, ang: (50 * Math.PI) / 180, dv: 5, node: { at: at + d, ang: (240 * Math.PI) / 180, dv: 5 }, steps: 60 * SEC, fuel: 0 };
      const { s } = labSession();
      s.advance(18 * SEC);
      const r = flyLeg(s, { ...l, wait: 0 });
      return r.events.some((e) => e.type === 'docked' && e.body === NEAR);
    });
    expect(reached).toEqual([false, true, false]);
  });

  it('a second pickup fits beside the first; leaving early takes part of it; an empty rock gives nothing', () => {
    const { s } = labSession();
    flyLeg(s, ROUTES.both[0], SEC); // 5 a second: half
    const me = s.game.ships[0];
    expect(me.cargo).toBeCloseTo(5, 1);
    s.advance(5 * SEC);
    expect(me.cargo).toBeCloseTo(10, 9);
    expect(s.game.deposits[0].ore).toBeCloseTo(0, 9);
    const fuel = ship(s).fuel;
    s.advance(5 * SEC);
    expect(s.game.ships[0].cargo).toBeCloseTo(10, 9);
    expect(ship(s).fuel).toBe(fuel); // no refuelling out here
    expect(ship(s).attach!.mode).toBe(AttachMode.Dock);
    expect(s.game.markets[0].delivered ?? 0).toBe(0);
  });
});
