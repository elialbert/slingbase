import { describe, expect, it } from 'vitest';
import { build, defaultParams } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules, localFrame as frame, phaseOf, wrap, SKIP_COOLDOWN, type Route } from '../src/game/rules';
import { Session } from '../src/game/session';
import { AttachMode, type SimEvent } from '../src/sim/world';

const SHIP = 100, A = 1000, B = 1002;

/** First haul, Ada parked on trojan L4-1 with a hop to L4-2 in her orders (found by search, then pinned). */
function trojanHop() {
  const rules = defaultRules();
  const b = build('haul', defaultConfig(), defaultParams(), rules);
  const s = b.world.body(SHIP)!, h = b.world.body(A)!;
  s.attach = { host: A, mode: AttachMode.Dock, step: b.world.step, ox: 0.6, oy: 0 };
  s.x = h.x + 0.6; s.y = h.y; s.vx = h.vx; s.vy = h.vy; s.fuel = 1e6;
  const route: Route = {
    id: 1, from: A, to: B, phase: 0.03328506269560784,
    legs: [{ at: 0, pro: -0.195, rad: 0.981 }, { at: 7260, pro: 0.031, rad: -0.076 }],
    flight: 20702, dv: 2.23, flown: 0, skipped: 0, pad: { ang: 1.3749205080560731, r: 0.6 },
  };
  b.game.routes.push(route);
  b.game.nextRouteId = 2;
  const game = new Game(rules);
  const S = new Session(b.world, b.game, game);
  game.ship(S.game, SHIP)!.orders = [route.id];
  return { S, game, rules };
}

describe('autopilot between rocks that share an orbit', () => {
  it('never leaves the scan window, so a skipped window must expire on its own', () => {
    const { S, game, rules } = trojanHop();
    // The premise: two L4 trojans drift only a few degrees apart, well inside ±scanDeg.
    let worst = 0;
    const w = S.world.clone();
    const route = S.game.routes[0];
    for (let k = 0; k < 60; k++) {
      w.advance(1200);
      worst = Math.max(worst, Math.abs(wrap(phaseOf(w, w.body(A)!, w.body(B)!) - route.phase)));
    }
    expect((worst * 180) / Math.PI).toBeLessThan(rules.scanDeg);

    // A robot that just skipped a window scans again after the cooldown and flies.
    S.commitAction({ kind: 'auto', ship: SHIP, on: true });
    S.advance(1);
    const s = game.ship(S.game, SHIP)!;
    s.skipWindow = true;
    s.skipAt = S.step;
    let launched = -1;
    for (let k = 0; k < 120 * 40 && launched < 0; k += 30) {
      S.advance(30);
      if (s.fly) launched = S.step;
    }
    expect(launched).toBeGreaterThanOrEqual(S.snaps[0].step + SKIP_COOLDOWN);
    expect(launched).toBeLessThan(S.snaps[0].step + SKIP_COOLDOWN + 120 * 30);
  }, 60_000);

  it('fits a launch at nearly every good moment as the two rocks drift', () => {
    const { S, game, rules } = trojanHop();
    const route = S.game.routes[0];
    const w = S.world.clone();
    const pad = route.pad!;
    // Keep the ship on the taught pad as A turns, as the autopilot's pad move does.
    const onPad = () => {
      const b = w.body(SHIP)!, h = w.body(A)!;
      const an = Math.atan2(h.vy, h.vx) + pad.ang;
      b.attach!.ox = Math.cos(an) * pad.r; b.attach!.oy = Math.sin(an) * pad.r;
      b.x = h.x + b.attach!.ox; b.y = h.y + b.attach!.oy; b.vx = h.vx; b.vy = h.vy;
    };
    // Every 5 s where the taught burns alone miss (but by less than
    // launchMiss, so the autopilot would try), the launch nudge must fit them.
    let tried = 0, fitted = 0;
    const sink: SimEvent[] = [];
    for (let k = 0; k < 10 * 12; k++) {
      for (let j = 0; j < 600; j++) { w.stepOnce(sink); sink.length = 0; onPad(); }
      const sc = game.simulateRoute(w, SHIP, route);
      if (sc > 0 && sc < rules.launchMiss) {
        tried++;
        if (game.planLaunch(w, SHIP, route)) fitted++;
      }
    }
    // Deterministic, so these counts are exact: the closest-approach nudge
    // fits 57 of 65 here (it jumps between passes of a target with no gravity);
    // aiming at the taught arrival fits 63. 95% sits between the two.
    expect(tried).toBeGreaterThan(40);
    expect(fitted / tried).toBeGreaterThan(0.95);
  }, 240_000);

  it('keeps flying the hop, window after window, without skipping', () => {
    const { S } = trojanHop();
    const route = S.game.routes[0];
    const home = () => {
      const b = S.world.body(SHIP)!, h = S.world.body(A)!;
      b.attach = { host: A, mode: AttachMode.Dock, step: S.world.step, ox: 0.6, oy: 0 };
      b.x = h.x + 0.6; b.y = h.y; b.vx = h.vx; b.vy = h.vy; b.target = -1;
    };
    S.commitAction({ kind: 'auto', ship: SHIP, on: true });
    const spent: number[] = [];
    const skips: string[] = [];
    let fuel0 = -1;
    for (let k = 0; k < 120 * 60 * 20 && spent.length < 5; k++) {
      S.advance(1);
      for (const n of S.game.notes) if (n.text.includes('skipped')) skips.push(n.text);
      S.game.notes.length = 0;
      const b = S.world.body(SHIP)!;
      if (fuel0 < 0 && !b.attach) fuel0 = b.fuel;
      // Fuel is above the tank, so nothing refuels: the drop is the trip's Δv, braking included.
      if (b.attach?.host === B) { spent.push(fuel0 - b.fuel); fuel0 = -1; home(); }
    }
    expect(skips).toEqual([]);
    expect(spent.length).toBe(5);
    for (const dv of spent) expect(dv).toBeLessThan(route.dv);
  }, 120_000);
});

describe('trips', () => {
  it('a hand-flown trip is recorded without arming anything and saves as a route', () => {
    const { S, game } = trojanHop();
    const route = S.game.routes[0];
    S.game.routes = [];
    game.ship(S.game, SHIP)!.orders = [];
    // Fly the pinned hop by hand: the same burns, from the same pad, at a moment the hop docks.
    const s0 = game.ship(S.game, SHIP)!;
    let at = -1;
    for (let k = 0; k < 120 * 60 && at < 0; k += 60) {
      S.advance(60);
      const w = S.world;
      const b = w.body(SHIP)!, h = w.body(A)!;
      const a = Math.atan2(h.vy, h.vx) + route.pad!.ang;
      b.attach!.ox = Math.cos(a) * route.pad!.r; b.attach!.oy = Math.sin(a) * route.pad!.r;
      b.x = h.x + b.attach!.ox; b.y = h.y + b.attach!.oy;
      if (game.simulateRoute(w, SHIP, route) === 0) at = w.step;
    }
    expect(at).toBeGreaterThan(0);
    const plan = game.planLaunch(S.world, SHIP, route)!;
    S.commitInput({ kind: 'target', ship: SHIP, step: S.step, target: B });
    for (const leg of plan.legs) {
      while (S.step < at + leg.at) S.advance(1);
      const b = S.world.body(SHIP)!;
      const f = frame(S.world, b);
      const dvx = leg.pro * f.px + leg.rad * f.rx, dvy = leg.pro * f.py + leg.rad * f.ry, dv = Math.hypot(dvx, dvy);
      S.commitInput({ kind: 'burn', ship: SHIP, step: S.step, dx: dvx / dv, dy: dvy / dv, dv, accel: 10 });
      S.advance(1);
      expect(s0.rec).not.toBeNull();
    }
    for (let k = 0; k < route.flight * 2 && !S.world.body(SHIP)!.attach; k++) S.advance(1);
    expect(S.world.body(SHIP)!.attach?.host).toBe(B);
    expect(s0.rec).toBeNull();
    expect(s0.trip?.from).toBe(A);
    expect(s0.trip?.to).toBe(B);
    expect(s0.trip?.legs.length).toBe(2);
    S.commitAction({ kind: 'saveTrip', ship: SHIP });
    S.advance(1);
    expect(S.game.routes.length).toBe(1);
    expect(s0.orders).toEqual([S.game.routes[0].id]);
    expect(s0.trip).toBeNull();
  }, 60_000);
});


describe('autopilot between a planet and its moon', () => {
  // Atlas's Moon is ~8 units out on an ~11 s month, while Atlas's year is
  // minutes long: a trip between them repeats with the month, so it's taught
  // and flown relative to Atlas (legs, pad, alignment), not to the star.
  it('repeats a taught Moon ↔ Atlas round trip on every month, without skipping', () => {
    const MOON = 6, ATLAS = 5;
    const rules = defaultRules();
    const b = build('haul', defaultConfig(), defaultParams(), rules);
    const s = b.world.body(SHIP)!, h = b.world.body(MOON)!;
    s.attach = { host: MOON, mode: AttachMode.Dock, step: 0, ox: 0.8, oy: 0 };
    s.x = h.x + 0.8; s.y = h.y; s.vx = h.vx; s.vy = h.vy; s.fuel = 60;
    const game = new Game(rules);
    const S = new Session(b.world, b.game, game);
    const st = game.ship(S.game, SHIP)!;
    st.cargo = 20;
    // Fly one leg by hand (one burn, absolute angle in degrees) and save it.
    const teach = (to: number, deg: number, dv: number) => {
      const a = (deg * Math.PI) / 180;
      S.commitInput({ kind: 'target', ship: SHIP, step: S.world.step, target: to });
      S.commitInput({ kind: 'burn', ship: SHIP, step: S.world.step, dx: Math.cos(a), dy: Math.sin(a), dv, accel: rules.accel });
      for (let i = 0; i < 120 * 200 && !(i > 30 && S.world.body(SHIP)!.attach); i += 10) S.advance(10);
      S.advance(1);
      expect(S.world.body(SHIP)!.attach?.host).toBe(to);
      S.commitAction({ kind: 'saveTrip', ship: SHIP });
      S.advance(1);
    };
    // Burns found by search for this setup, then pinned.
    teach(ATLAS, 10, 2);
    S.advance(120 * 10);
    teach(MOON, 160, 5);
    const [out, back] = S.game.routes;
    expect([out.from, out.to, out.ref]).toEqual([MOON, ATLAS, ATLAS]);
    expect([back.from, back.to, back.ref]).toEqual([ATLAS, MOON, ATLAS]);
    S.commitAction({ kind: 'auto', ship: SHIP, on: true });
    const notes: string[] = [];
    for (let t = 0; t < 120 * 300; t += 60) {
      S.advance(60);
      for (const n of S.game.notes.splice(0)) if (/skipped|missed/.test(n.text)) notes.push(n.text);
    }
    expect(notes).toEqual([]);
    expect(st.auto).toBe(true);
    // Each leg flown about every other month (mining and selling take the rest).
    expect(out.flown).toBeGreaterThanOrEqual(5);
    expect(back.flown).toBeGreaterThanOrEqual(5);
    expect(out.skipped + back.skipped).toBe(0);
  });
});
