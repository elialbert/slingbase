import { describe, expect, it } from 'vitest';
import { flyLeg, HOME, labSession, ROUTES, SHIP, ship, DUNE, courseOf, SEC, NEAR } from './labroutes';
import type { SimEvent } from '../src/sim/world';

/** The ship just outside home, falling in at `v`, with `fuel`. */
function arrive(free: boolean, v: number, fuel: number, d = 40, miss = 0) {
  const { s } = labSession('sortie', (q) => { q.config.baseBrakeFree = free; });
  const h = s.world.body(HOME)!, b = ship(s);
  b.attach = null; b.departing = -1; b.target = HOME; b.targetLock = true; b.fuel = fuel;
  b.x = h.x + d; b.y = h.y + miss; b.vx = h.vx - v; b.vy = h.vy;
  const evs: SimEvent[] = [];
  let low = Infinity;
  for (let k = 0; k < 20 * SEC && !evs.some((e) => e.type === 'docked' || (e.type === 'collision' && e.body === SHIP)); k++) { s.world.stepOnce(evs); low = Math.min(low, ship(s).fuel); }
  return { evs, left: ship(s).fuel, low, docked: evs.find((e) => e.type === 'docked') as (SimEvent & { cost: number }) | undefined };
}

describe('paid landings at home (Config.baseBrakeFree)', () => {
  it('the same arrival is free as before, and paid once when home does not brake for you', () => {
    const free = arrive(true, 12, 40), paid = arrive(false, 12, 40);
    expect(free.docked && paid.docked).toBeTruthy();
    expect(free.left).toBe(40);
    expect(paid.left).toBeLessThan(28.1); // at least the arrival speed
    expect(paid.docked!.cost).toBeCloseTo(40 - paid.left, 6); // what is reported is what was charged
  });

  it('a tank that cannot stop the ship is refused, and never goes below empty', () => {
    const r = arrive(false, 12, 3);
    expect(r.docked).toBeUndefined();
    expect(r.evs.some((e) => e.type === 'dockFailed' && e.reason === 'fuel')).toBe(true);
    expect(r.low).toBeGreaterThanOrEqual(0);
    expect(arrive(true, 12, 3).docked).toBeTruthy();
  });

  it('touching down gently is paid too', () => {
    const at = (free: boolean) => {
      const { s } = labSession('sortie', (q) => { q.config.baseBrakeFree = free; });
      const r = s.world.body(HOME)!.radius + ship(s).radius;
      return arrive(free, 1, 40, r + 0.05);
    };
    expect(at(true).left).toBe(40);
    const paid = at(false);
    expect(paid.docked).toBeTruthy();
    expect(paid.left).toBeLessThan(40);
    expect(paid.docked!.cost).toBeCloseTo(40 - paid.left, 6);
  });

  it('home refuels through the engine, elsewhere nothing does', () => {
    const { s } = labSession();
    flyLeg(s, ROUTES.near[0], 5 * SEC);
    expect(ship(s).fuel).toBeLessThan(36);
    flyLeg(s, ROUTES.near[1]);
    expect(ship(s).attach!.host).toBe(HOME);
    s.advance(20 * SEC);
    expect(ship(s).fuel).toBeCloseTo(40, 6);
  });
});

describe('only a chosen body catches', () => {
  /** Drops the ship on a slow pass of Dune, inside its ring, with `target` set. */
  const pass = (target: number, miss: number) => {
    const { s } = labSession();
    const d = s.world.body(DUNE)!, b = ship(s), ring = s.world.captureRadius(d);
    b.attach = null; b.departing = -1; b.fuel = 40;
    b.x = d.x + ring * 1.5; b.y = d.y + ring * miss; b.vx = d.vx - 14; b.vy = d.vy;
    s.commitAction({ kind: 'course', ship: SHIP, inputs: courseOf({ target, ang: 0, dv: 0 }, s.step) });
    return { evs: s.advance(8 * SEC) };
  };

  it('passes through the ring of a body it was not meant for, and docks when it is', () => {
    const by = pass(NEAR, 0.75), at = pass(DUNE, 0.75);
    expect(by.evs.some((e) => e.type === 'encounterBegan' && e.body === DUNE)).toBe(true);
    expect(by.evs.some((e) => e.type === 'docked' || e.type === 'dockBraking')).toBe(false);
    expect(at.evs.some((e) => e.type === 'docked' && e.body === DUNE)).toBe(true);
  });

  it('is still solid', () => {
    expect(pass(NEAR, 0).evs.some((e) => e.type === 'collision' && e.body === SHIP)).toBe(true);
  });
});
