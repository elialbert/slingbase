import { describe, expect, it } from 'vitest';
import { mergeLanes, payloadFor, type Metrics } from '../src/game/lanevariants';
import { AttachMode, type SimEvent } from '../src/sim/world';
import { courseOf, flyLeg, HOME, labSession, NEAR, RICH, ROUTES, SEC, sig, type Leg } from './labroutes';

const m = (id: number, dv: number, flight: number): Metrics => ({ id, dv, flight });

describe('which lanes are kept', () => {
  it('a better or equal older lane stays and the new one is dropped', () => {
    expect(mergeLanes([m(1, 10, 100)], m(2, 10, 100), 3)).toEqual([1]);
    expect(mergeLanes([m(1, 10, 100)], m(2, 11, 100), 3)).toEqual([1]);
    expect(mergeLanes([m(1, 10, 100)], m(2, 10 - 1e-9, 100), 3)).toEqual([1]); // rounding is not better
  });

  it('a new one no worse on both and better on one takes the place of all it beats', () => {
    expect(mergeLanes([m(1, 10, 100), m(2, 12, 80)], m(3, 10, 80), 3)).toEqual([3]);
    expect(mergeLanes([m(1, 10, 100), m(2, 12, 80)], m(3, 9, 90), 3)).toEqual([2, 3]);
  });

  it('of more than fit: the cheapest, the fastest, then the oldest', () => {
    const have = [m(1, 10, 100), m(2, 12, 80), m(3, 14, 60)];
    expect(mergeLanes(have, m(4, 11, 90), 3)).toEqual([1, 2, 3]);
    expect(mergeLanes(have, m(4, 16, 40), 3)).toEqual([1, 2, 4]);
    expect(mergeLanes(have, m(4, 8, 120), 3)).toEqual([1, 3, 4]);
  });

  it('less fuel leaves room for more ore, up to the hold', () => {
    const r = { bayUnits: 30, fuelSpace: 0.5, cargoCap: 20 };
    expect([40, 30, 20, 0].map((f) => payloadFor(r, f))).toEqual([10, 15, 20, 20]);
    expect(payloadFor(r, 80)).toBe(0);
  });
});

/** Teaches a loop by flying it in the lanes preset. */
const teach = (s: ReturnType<typeof labSession>['s'], legs: readonly Leg[]) => { for (const l of legs) flyLeg(s, l, 2 * SEC); };
const loop = (s: ReturnType<typeof labSession>['s']) => s.game.loops.find((l) => l.res?.ok && l.usedAt >= 0);
const until = (s: ReturnType<typeof labSession>['s'], ok: () => boolean, max: number, evs: SimEvent[] = []) => {
  for (let k = 0; k < max && !ok(); k++) s.advance(1, evs);
  expect(ok()).toBe(true);
};

describe('a small fleet on taught loops', () => {
  it('a robot leaves with the fuel its loop was measured to need, not a full tank, fills the room left, and brings it home', () => {
    const { s, settings } = labSession('lanes');
    teach(s, ROUTES.near);
    until(s, () => !!loop(s), 60 * SEC);
    const L = loop(s)!.res!;
    expect(L.load).toBeLessThan(settings.rules.tank);
    expect(L.load).toBeGreaterThanOrEqual(L.fuel + settings.rules.reserve);
    expect(L.cap).toBe(payloadFor(settings.rules, L.load));
    expect(L.cap).toBeGreaterThan(payloadFor(settings.rules, settings.rules.tank));
    until(s, () => s.game.ships.some((x) => x.auto), 60 * SEC);
    const bot = () => s.game.ships.find((x) => x.auto)!;
    const id = bot().id, b = () => s.world.body(id)!;
    until(s, () => !b().attach, 400 * SEC);
    expect(b().fuel).toBeLessThanOrEqual(L.load);
    expect(b().fuel).toBeGreaterThan(L.load - 6); // it filled up before it left
    until(s, () => b().attach?.host === NEAR, 120 * SEC);
    until(s, () => !b().attach, 600 * SEC);
    expect(bot().cargo).toBeCloseTo(L.cap, 6);
    until(s, () => (s.game.ships.find((x) => x.id === id)?.delivered ?? 0) > 0, 120 * SEC);
    expect(s.game.ships.find((x) => x.id === id)!.delivered).toBeCloseTo(L.cap, 6);
    expect(b().fuel).toBeGreaterThanOrEqual(0);
  }, 60_000);

  it('for 15 minutes nobody crashes, runs over the tank or gets stuck, and the better loop visibly earns more', () => {
    const worth = (['near', 'rich'] as const).map((n) => {
      const { s, settings } = labSession('lanes');
      teach(s, ROUTES[n]);
      const evs: SimEvent[] = [];
      let last = s.game.markets[0].delivered!, lastAt = s.step, longest = 0;
      for (let t = 0; t < 900; t++) {
        s.advance(SEC, evs);
        for (const x of s.game.ships) expect(s.world.body(x.id)?.fuel ?? 0).toBeLessThanOrEqual(settings.rules.tank + 1e-9); // (none while being built)
        const d = s.game.markets[0].delivered!;
        if (d > last) { last = d; lastAt = s.step; }
        longest = Math.max(longest, s.step - lastAt);
      }
      expect(evs.filter((e) => e.type === 'collision')).toEqual([]);
      expect(s.world.bodies.some((b) => b.attach?.mode === AttachMode.Crash)).toBe(false);
      expect(longest).toBeLessThan(400 * SEC); // windows get skipped, but it goes on
      return last;
    });
    expect(worth[0]).toBeGreaterThan(50);
    expect(worth[1]).toBeGreaterThan(worth[0] * 2);
  }, 120_000);

  it('a loop that needs more than the tank is never handed out', () => {
    const { s } = labSession('lanes', (q) => { q.rules.tank = 40; q.rules.launchAdjust = 6; });
    teach(s, ROUTES.rich);
    until(s, () => s.game.loops.some((l) => l.usedAt >= 0), 60 * SEC);
    expect(s.game.loops.every((l) => !l.res!.ok)).toBe(true);
    s.advance(120 * SEC);
    expect(s.game.ships.some((x) => x.auto || x.fly)).toBe(false);
  }, 60_000);

  it('a robot in flight finishes the lane it left on when a better one is learned, then takes the better one', () => {
    const { s } = labSession('lanes');
    teach(s, ROUTES.near);
    until(s, () => s.game.ships.some((x) => x.fly), 400 * SEC);
    const bot = s.game.ships.find((x) => x.fly)!, lane = s.game.routes.find((r) => r.id === bot.fly!.route)!;
    const legs = JSON.stringify(bot.fly!.legs);
    // A lane that beats it on both counts turns up (as the pilot's next flight would teach it).
    const { id: _id, flown: _f, skipped: _s, ...trip } = lane;
    const pilot = s.game.ships.find((x) => x.id === s.game.pilot)!;
    pilot.trip = { ...trip, dv: lane.dv - 0.5, flight: lane.flight - 60 };
    (s.rules as unknown as { learnLane(g: unknown, p: unknown, step: number): void }).learnLane(s.game, pilot, s.step);
    const now = s.game.ships.find((x) => x.id === bot.id)!;
    expect(JSON.stringify(now.fly!.legs)).toBe(legs);
    expect(now.fly!.route).toBe(lane.id);
    expect(s.game.routes.find((r) => r.id === lane.id)!.retired).toBe(true);
    until(s, () => s.world.body(bot.id)!.attach?.host === NEAR, 120 * SEC);
  }, 60_000);

  it('a replay is identical through teaching, studying, adopting and flying', () => {
    const { s } = labSession('lanes');
    teach(s, ROUTES.near);
    s.advance(150 * SEC);
    const ref = sig(s), at = s.step, res = JSON.stringify(s.game.loops.map((l) => l.res));
    s.rewindTo(Math.round(at * 0.45));
    s.advance(at - s.step);
    expect(sig(s)).toBe(ref);
    expect(JSON.stringify(s.game.loops.map((l) => l.res))).toBe(res);
  }, 60_000);

  it('the pilot choosing a smaller load gets the bigger hold it leaves room for, fixed for the trip', () => {
    const { s, settings } = labSession('lanes');
    s.commitAction({ kind: 'load', ship: 100, load: 30 });
    s.advance(SEC);
    const me = () => s.game.ships[0];
    expect(s.rules.capOf(me())).toBe(payloadFor(settings.rules, 30));
    s.commitAction({ kind: 'course', ship: 100, inputs: courseOf(ROUTES.near[0], s.step) });
    s.advance(10 * SEC);
    const cap = s.rules.capOf(me());
    s.world.body(100)!.fuel = 1; // emptier now, but the hold was packed at home
    expect(s.rules.capOf(me())).toBe(cap);
  });

  it('the arcade keeps one lane per pair and full tanks', () => {
    const { settings } = labSession('legacy');
    expect(settings.rules.laneAlternatives).toBe(0);
    expect(settings.rules.fuelLoads).toBe(false);
    expect(settings.config.baseBrakeFree).toBe(true);
    void HOME; void RICH;
  });
});
