import { describe, expect, it } from 'vitest';
import { arcade, arcadeConfig, arcadeRules } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { Session } from '../src/game/session';
import { Forecast } from '../src/sim/forecast';
import { predict, type Prediction } from '../src/sim/predict';
import { railFutures } from '../src/sim/rails';
import { Follower } from '../src/app/follow';

const PILOT = 100;

/** The arcade with the pilot launched off Tide and coasting. */
function coasting() {
  const rules = arcadeRules(defaultRules());
  rules.accel = 40;
  const b = arcade(arcadeConfig(defaultConfig()), rules);
  const S = new Session(b.world, b.game, new Game(rules));
  S.commitInput({ kind: 'burn', ship: PILOT, step: 60, dx: 0.9778630453949106, dy: -0.2092459424958849, dv: 4, accel: 40 });
  S.advance(200);
  return S;
}

/** Same samples (on the steps both hold) and same events from `from` on, bit for bit. */
function expectSame(a: Prediction, b: Prediction, from: number) {
  const at = new Map<number, number>();
  for (let k = 0; k < b.steps.length; k++) at.set(b.steps[k], k);
  let common = 0;
  for (let ka = 0; ka < a.steps.length; ka++) {
    const kb = at.get(a.steps[ka]);
    if (a.steps[ka] < from || kb === undefined) continue;
    common++;
    for (const [id, ta] of a.tracks) {
      const tb = b.tracks.get(id)!;
      if (ta[2 * ka] !== tb[2 * kb] || ta[2 * ka + 1] !== tb[2 * kb + 1]) expect([id, a.steps[ka], ta[2 * ka], ta[2 * ka + 1]]).toEqual([id, a.steps[ka], tb[2 * kb], tb[2 * kb + 1]]);
    }
  }
  expect(common).toBeGreaterThan(10);
  const last = Math.min(a.steps[a.steps.length - 1], b.steps[b.steps.length - 1]);
  const ev = (p: Prediction) => p.events.filter((e) => e.step <= last - 1);
  expect(ev(a)).toEqual(ev(b));
}

describe('forecast', () => {
  it('a forecast stepped on with the world equals a fresh prediction, bit for bit', () => {
    const S = coasting();
    const H = 120 * 30, every = 4;
    const f = new Forecast(S.world, [], every, [PILOT], true);
    f.extend(S.world.step + H);
    for (const passed of [8, 3, 40, 1, 120]) {
      S.advance(passed);
      expect(f.matches(S.world)).toBe(true);
      f.dropBefore(S.world.step);
      f.extend(S.world.step + H);
      // Sampled every step, so it shares the forecast's grid whatever passed.
      const fresh = predict(S.world, [], H, 1, [PILOT], true);
      expectSame(f.prediction(), fresh, S.world.step);
      // On the shared grid the extended one starts within a sample of now.
      expect(f.prediction().steps[0] - S.world.step).toBeLessThan(every);
    }
  });

  it('predict is a forecast run to its horizon (stop at the catch included)', () => {
    const S = coasting();
    const a = predict(S.world, [], 120 * 60, 4, [PILOT], true, PILOT);
    const f = new Forecast(S.world, [], 4, [PILOT], true, PILOT);
    while (f.extend(S.world.step + 120 * 60, 7) > 0);
    expectSame(f.prediction(), a, S.world.step);
    expect(f.prediction().steps.length).toBe(a.steps.length);
  });

  it('notices an input it did not foresee', () => {
    const S = coasting();
    const f = new Forecast(S.world, [], 4, [PILOT], true);
    f.extend(S.world.step + 600);
    S.advance(10);
    expect(f.matches(S.world)).toBe(true);
    // Scheduled ahead: seen before it changes anything.
    S.world.schedule({ kind: 'impulse', ship: PILOT, step: S.world.step + 50, dvx: 1, dvy: 0 });
    expect(f.matches(S.world)).toBe(false);
    // Applied at once (as a rule's input would be): seen a step later.
    const S2 = coasting();
    const f2 = new Forecast(S2.world, [], 4, [PILOT], true);
    f2.extend(S2.world.step + 600);
    S2.world.schedule({ kind: 'fuel', ship: PILOT, step: S2.world.step, fuel: 99 });
    S2.advance(1);
    expect(f2.matches(S2.world)).toBe(false);
    // Past its head it can't vouch for anything.
    S.advance(1000);
    expect(new Forecast(S.world, [], 4, [PILOT]).matches(S.world)).toBe(true);
    expect(f.matches(S.world)).toBe(false);
  });

  it('rail futures are computed, and equal the simulated ones', () => {
    const S = coasting();
    const sim = predict(S.world, [], 120 * 20, 8, [], true);
    const calc = railFutures(S.world, 120 * 20, 8);
    expect(Array.from(calc.steps)).toEqual(Array.from(sim.steps));
    for (const [id, t] of sim.tracks) expect(Array.from(calc.tracks.get(id)!)).toEqual(Array.from(t));
  });

  it('a followed coast path costs only the steps that passed', () => {
    const S = coasting();
    const fol = new Follower();
    const H = 120 * 100;
    const make = () => new Forecast(S.world, [], 4, [PILOT], true, PILOT);
    fol.update(S.world, 'k', H, make);
    expect(fol.lastSteps).toBeGreaterThan(1000);
    let worst = 0;
    for (let frame = 0; frame < 300; frame++) {
      S.advance(2); // 60 fps at 120 steps/s
      fol.update(S.world, 'k', H, make);
      worst = Math.max(worst, fol.lastSteps);
    }
    expect(fol.restarts).toBe(1);
    expect(worst).toBeLessThanOrEqual(10);
    // A new key starts over; while it fills, the old path stays shown.
    const old = fol.shown;
    let budget = 1;
    fol.update(S.world, 'k2', H, make, () => --budget > 0);
    expect(fol.restarts).toBe(2);
    expect(fol.shown).toBe(old);
  });

  it('finish (the aim path): a new key waits for the path under way, so the path shown is always whole', () => {
    const S = coasting();
    const fol = new Follower();
    const H = 120 * 30;
    const makeFor = (dv: number) => () => new Forecast(S.world, [{ kind: 'burn', ship: PILOT, step: S.world.step, dx: 1, dy: 0, dv, accel: 40 }], 4, [PILOT], true, PILOT);
    /** A small budget a frame: a few slices. */
    const frame = (key: string, dv: number) => { let n = 3; return fol.update(S.world, key, H, makeFor(dv), () => --n > 0, true, true); };
    // The first path shows while it fills (nothing else to show).
    frame('a', 1);
    expect(fol.restarts).toBe(1);
    // The finger keeps moving: 'a' is finished first, never thrown away half done.
    let shownA = null;
    for (let k = 0; k < 200 && fol.restarts === 1; k++) { frame(`b${k}`, 1 + k * 0.01); shownA = fol.shown; }
    expect(fol.restarts).toBe(2);
    const ref = makeFor(1)();
    ref.extend(S.world.step + H);
    expect(shownA!.steps.length).toBe(ref.prediction().steps.length);
    // The next one doesn't replace it until it too is whole.
    const whole = fol.shown;
    frame('c', 2);
    expect(fol.shown).toBe(whole);
    // Hold still: the latest key's path ends up shown, whole.
    for (let k = 0; k < 400; k++) frame('c', 2);
    const refC = makeFor(2)();
    refC.extend(S.world.step + H);
    expect(fol.shown!.steps.length).toBe(refC.prediction().steps.length);
  });

  it('a forecast sent to a worker and back (structured clone, in halves) goes on bit for bit', () => {
    const S = coasting();
    const w = S.world, start = w.step, H = 120 * 30;
    const track = [PILOT, 3];
    const here = new Forecast(w, [], 4, track, true, PILOT);
    here.extend(start + H);
    // As the runner does: out as data, extended there, back as data; then followed here.
    let f = new Forecast(w, [], 4, track, true, PILOT);
    f = Forecast.fromData(structuredClone(f.toData()));
    f.extend(start + H / 2);
    f = Forecast.fromData(structuredClone(f.toData()));
    S.advance(300);
    expect(f.matches(S.world)).toBe(true);
    f.dropBefore(S.world.step);
    f.extend(start + H);
    expect(f.head).toBe(here.head);
    expectSame(f.prediction(), here.prediction(), S.world.step);
    const a = f.prediction().final.body(PILOT)!, b = here.prediction().final.body(PILOT)!;
    expect([a.x, a.y, a.vx, a.vy, a.fuel]).toEqual([b.x, b.y, b.vx, b.vy, b.fuel]);
  });

  it('with a worker, a follower keeps the old path up until the new one comes back, then follows it', () => {
    const S = coasting();
    // A stand-in runner: answers when told to, through structured clones, like the worker.
    const out: { f: Forecast; target: number; done: (f: Forecast) => void }[] = [];
    const runner = { ok: true, run: (_c: string, f: Forecast, target: number, done: (f: Forecast) => void) => { out.push({ f, target, done }); }, cancel: () => { out.length = 0; } };
    const answer = () => {
      for (const j of out.splice(0)) {
        const f = Forecast.fromData(structuredClone(j.f.toData()));
        f.extend(j.target);
        j.done(Forecast.fromData(structuredClone(f.toData())));
      }
    };
    const fol = new Follower(runner as never, 'coast');
    const ref = new Follower();
    const H = 120 * 30;
    const make = () => new Forecast(S.world, [], 4, [PILOT], true, PILOT);
    expect(fol.update(S.world, 'k', H, make)).toBe(null);
    expect(fol.lastSteps).toBe(0);
    S.advance(2);
    fol.update(S.world, 'k', H, make);
    expect(out.length).toBe(1); // the same key isn't asked for twice
    answer();
    S.advance(2);
    const p = fol.update(S.world, 'k', H, make)!;
    expect(fol.lastSteps).toBe(0); // the worker went past the horizon
    expectSame(p, ref.update(S.world, 'k', H, make)!, S.world.step);
    // A new key: the old path stays up until the answer.
    fol.update(S.world, 'k2', H, make);
    expect(fol.shown).toBe(p);
    answer();
    expect(fol.update(S.world, 'k2', H, make)).not.toBe(p);
    expect(fol.restarts).toBe(2);
  });
});
