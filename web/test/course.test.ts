import { describe, expect, it } from 'vitest';
import { AttachMode, type SimEvent } from '../src/sim/world';
import { validCourse } from '../src/game/course';
import { burnAt, courseOf, flyLeg, HOME, labSession, NEAR, RICH, ROUTES, SEC, SHIP, ship, sig } from './labroutes';

const L = ROUTES.laterBurn[0];
const commit = (s: ReturnType<typeof labSession>['s'], l = L) => s.commitAction({ kind: 'course', ship: SHIP, inputs: courseOf(l, s.step) });
const burns = (evs: SimEvent[]) => evs.filter((e) => e.type === 'burnStart' && e.ship === SHIP).map((e) => e.step);

describe('courses', () => {
  it('fly both burns at their steps, once each, however the steps are batched, and are recorded as flown', () => {
    const run = (batch: number) => {
      const { s } = labSession();
      s.advance(12 * SEC);
      commit(s);
      const evs: SimEvent[] = [];
      for (let n = 0; n < L.steps; n += batch) s.advance(Math.min(batch, L.steps - n), evs);
      return { s, evs };
    };
    const a = run(1), b = run(500);
    expect(sig(a.s)).toBe(sig(b.s));
    const at = burns(a.evs);
    expect(at).toContain(12 * SEC + L.node!.at);
    expect(ship(a.s).attach?.host).toBe(NEAR);
    expect(a.s.game.courses).toEqual([]);
    // The lane learned from it holds both burns at their own times.
    const { s } = labSession('lanes');
    flyLeg(s, L, 2 * SEC);
    expect(s.game.routes.map((r) => r.legs.map((x) => x.at))).toEqual([[0, L.node!.at]]);
  });

  it('rewinding into a course and playing on flies each remaining burn once', () => {
    const { s } = labSession();
    s.advance(12 * SEC);
    commit(s);
    s.advance(L.steps);
    const ref = sig(s);
    for (const back of [12 * SEC, 12 * SEC + 300, 12 * SEC + L.node!.at, 12 * SEC + L.node!.at + 1]) {
      s.rewindTo(back);
      s.advance(12 * SEC + L.steps - back);
      expect(sig(s)).toBe(ref);
    }
  });

  it('a new commit after rewinding past one leaves nothing of it', () => {
    const { s } = labSession(), clean = labSession().s;
    s.advance(12 * SEC); commit(s); s.advance(2000);
    s.rewindTo(6 * SEC);
    clean.advance(6 * SEC);
    const other = { target: RICH, ang: 1, dv: 3 };
    for (const q of [s, clean]) { q.commitAction({ kind: 'course', ship: SHIP, inputs: courseOf(other, q.step) }); q.advance(4000); }
    expect(sig(s)).toBe(sig(clean));
  });

  it('a course replaced in flight never makes its later burn; fuel already spent stays spent', () => {
    const { s } = labSession();
    s.advance(12 * SEC); commit(s); s.advance(400);
    const fuel = ship(s).fuel;
    s.commitAction({ kind: 'course', ship: SHIP, inputs: [{ kind: 'target', ship: SHIP, step: s.step, target: RICH, lock: true }, burnAt(s.step + 900, 0, 1)] });
    expect(s.futureInputs().filter((i) => i.kind === 'burn')).toHaveLength(1);
    const evs = s.advance(1500);
    expect(burns(evs)).toEqual([12 * SEC + 400 + 900]);
    expect(ship(s).fuel).toBeCloseTo(fuel - 1, 6);
  });

  it('cancelling drops what is left', () => {
    const { s } = labSession();
    s.advance(12 * SEC); commit(s); s.advance(400);
    s.commitAction({ kind: 'cancelCourse', ship: SHIP });
    expect(burns(s.advance(2000))).toEqual([]);
    expect(s.futureInputs()).toEqual([]);
  });

  it('docking first drops the later burn: no launch by itself afterwards', () => {
    const { s } = labSession();
    const near = ROUTES.near[0];
    s.advance(18 * SEC);
    s.commitAction({ kind: 'course', ship: SHIP, inputs: [...courseOf(near, s.step), burnAt(s.step + near.steps + 200, 0, 5)] });
    s.advance(near.steps + 1000);
    expect(ship(s).attach).toMatchObject({ host: NEAR, mode: AttachMode.Dock });
    expect(s.game.courses).toEqual([]);
  });

  it('a crash drops it too', () => {
    const { s } = labSession();
    // Backwards out of home at full tilt: into the star.
    const v = Math.atan2(ship(s).vy, ship(s).vx);
    s.commitAction({ kind: 'course', ship: SHIP, inputs: [...courseOf({ target: -1, ang: v + Math.PI, dv: 30 }, s.step), burnAt(s.step + 50 * SEC, 0, 5)] });
    const evs = s.advance(60 * SEC);
    expect(evs.some((e) => e.type === 'collision' && e.body === SHIP)).toBe(true);
    expect(s.game.courses).toEqual([]);
    expect(burns(evs).length).toBeLessThanOrEqual(1);
  });

  it('malformed courses are refused', () => {
    const ok = courseOf(L, 100);
    expect(validCourse(ok, SHIP, 100)).toBe(true);
    expect(validCourse(ok, 7, 100)).toBe(false);
    expect(validCourse(ok, SHIP, 101)).toBe(false);
    expect(validCourse([...ok].reverse(), SHIP, 0)).toBe(false);
    expect(validCourse([burnAt(100, NaN, 1)], SHIP, 0)).toBe(false);
    expect(validCourse([burnAt(100, 0, 0)], SHIP, 0)).toBe(false);
  });
});

describe('checkpoints', () => {
  it('bring back the moment before leaving, exactly, long after ordinary snapshots are thinned, again and again', () => {
    const { s } = labSession('risk', undefined, { interval: 60, maxSnapshots: 8 });
    // One delivery banked first.
    for (const l of ROUTES.near) flyLeg(s, l, 2 * SEC);
    s.advance(20 * SEC);
    const banked = s.game.markets[0].delivered!, ore = s.game.deposits.map((d) => d.ore), before = sig(s);
    expect(banked).toBeCloseTo(10, 9);
    const c = s.checkpoint();
    const go = () => { commit(s, { target: RICH, wait: 0, ang: 2, dv: 6, node: { at: 900, ang: 0, dv: 3 }, steps: 0, fuel: 0 } as never); s.advance(9000); };
    go();
    const first = sig(s);
    for (let k = 0; k < 3; k++) {
      s.restore(c);
      expect(sig(s)).toBe(before);
      expect(s.futureInputs()).toEqual([]); // the plan that failed isn't waiting to fly again
      expect(s.game.markets[0].delivered).toBe(banked);
      expect(s.game.deposits.map((d) => d.ore)).toEqual(ore);
      go();
      expect(sig(s)).toBe(first);
    }
    expect(s.game.ships).toHaveLength(1);
  });

  it('waiting after a retry is the same as never having left', () => {
    const a = labSession().s, b = labSession().s;
    a.advance(600); b.advance(600);
    const c = a.checkpoint();
    commit(a); a.advance(3000);
    a.restore(c);
    a.advance(2000); b.advance(2000);
    expect(sig(a)).toBe(sig(b));
    expect(ship(a).attach!.host).toBe(HOME);
  });

  it('cargo in a wreck is not banked', () => {
    const { s } = labSession();
    flyLeg(s, ROUTES.nearFast[0], 3 * SEC);
    expect(s.game.ships[0].cargo).toBeCloseTo(10, 9);
    // Into home itself, far too fast to be caught.
    s.commitAction({ kind: 'course', ship: SHIP, inputs: courseOf({ target: HOME, ang: (75 * Math.PI) / 180, dv: 16 }, s.step) });
    const evs = s.advance(60 * SEC);
    expect(evs.some((e) => e.type === 'collision' && e.body === SHIP)).toBe(true);
    expect(s.game.markets[0].delivered ?? 0).toBe(0);
    expect(s.game.sorties.current).toBeNull();
    expect(s.game.sorties.done.at(-1)!.result).toBe('crash');
  });
});
