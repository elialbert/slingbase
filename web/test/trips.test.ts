import { describe, expect, it } from 'vitest';
import { App } from '../src/app/app';
import { experimentSettings } from '../src/app/experiments';
import { payloadFor } from '../src/game/lanevariants';
import { Game } from '../src/game/rules';
import { build } from '../src/game/scenarios';
import { Session } from '../src/game/session';
import { aim, lambert, roughTrip, Sky, startOf, STEPS, tripInputs, tryTrip, type Trip } from '../src/game/trips';
import type { SimEvent, World } from '../src/sim/world';

const ME = 100, HOME = 3, ROCK = 1002, FAR = 1005;

function worksSession(tweak: (s: ReturnType<typeof experimentSettings>) => void = () => {}) {
  const S = experimentSettings('trips');
  tweak(S);
  const b = build(S.scenario, S.config, S.params, S.rules);
  return { S, s: new Session(b.world, b.game, new Game(S.rules)) };
}
const drain = <T>(g: Generator<void, T>): T => { for (;;) { const r = g.next(); if (r.done) return r.value; } };

/** The cheapest trip that can be flown now, its flight between lo and hi s. */
function find(w: World, to: number, lo = 10, hi = 40): Trip {
  const sky = new Sky(w), at = startOf(w, ME)!, cs = [];
  for (let d = 1; d < 45; d += 1.5) for (let f = lo; f <= hi; f += 2) { const c = roughTrip(sky, at, to, w.step + d * STEPS, w.step + (d + f) * STEPS); if (c) cs.push(c); }
  cs.sort((a, b) => a.fuel - b.fuel);
  for (const c of cs) { const t = aim(sky, at, to, c.dep, c.arr, 40); if (t && t.fuel < w.body(ME)!.fuel - 1) return t; }
  throw new Error('no trip');
}
/** The player flies out to a rock, loads, and comes home. */
function open(s: Session, rock: number, lo = 10, hi = 40) {
  for (const to of [rock, HOME]) {
    const t = find(s.world, to, lo, hi);
    if (to !== HOME) s.commitAction({ kind: 'load', ship: ME, load: Math.min(40, t.fuel + 16) });
    s.commitAction({ kind: 'course', ship: ME, inputs: tripInputs(ME, t, 40, true) });
    for (let k = 0; k < 120 * STEPS && (s.step < t.dep + 5 || !s.world.body(ME)!.attach); k++) s.advance(1);
    expect(s.world.body(ME)!.attach?.host).toBe(to);
    s.advance(6 * STEPS);
  }
}

describe('finding a trip', () => {
  it('an orbit found for two points and a time passes through them at that time', () => {
    const mu = 270_000, v = { ax: 0, ay: 0, bx: 0, by: 0 };
    for (const r of [120, 300]) for (const deg of [40, 130, 220, 310]) for (const T of [10, 25, 50]) {
      const tx = r * Math.cos((deg * Math.PI) / 180), ty = r * Math.sin((deg * Math.PI) / 180);
      expect(lambert(mu, 171, 0, tx, ty, T, v)).toBe(true);
      let x = 171, y = 0, vx = v.ax, vy = v.ay;
      const h = 0.0005, n = Math.round(T / h);
      for (let k = 0; k < n; k++) {
        let q = -mu / Math.hypot(x, y) ** 3; vx += (q * x * h) / 2; vy += (q * y * h) / 2;
        x += vx * h; y += vy * h;
        q = -mu / Math.hypot(x, y) ** 3; vx += (q * x * h) / 2; vy += (q * y * h) / 2;
      }
      // A plain integrator this fine is good to well under a unit here; a catch ring is 8 or more.
      expect(Math.hypot(x - tx, y - ty)).toBeLessThan(0.5);
    }
  });

  it('what it works out is what the engine flies: it docks when it says, for the fuel it says', () => {
    const { s } = worksSession();
    s.advance(10);
    const sky = new Sky(s.world), at = startOf(s.world, ME)!;
    let found = 0, flown = 0;
    const errs: number[] = [];
    for (const to of [ROCK, FAR]) for (let d = 1; d < 40; d += 5) for (let f = 12; f < 40; f += 5) {
      const t = aim(sky, at, to, s.step + d * STEPS, s.step + (d + f) * STEPS, 40);
      if (!t || t.fuel > 38) continue;
      found++;
      const w = drain(tryTrip(s.world, ME, t, 40, 40));
      if (!w) continue;
      flown++;
      // The asked moment is at the centre; it is caught at the ring, that much sooner at its arrival speed (and brakes, half a second at most).
      const ring = s.world.captureRadius(s.world.body(to)!), speed = t.fuel - Math.max(0, Math.hypot(t.bx, t.by) - 16);
      expect(Math.abs(w.step - t.arr)).toBeLessThan((ring / speed + 0.5) * STEPS);
      // Between ring and centre the star's pull still changes the arrival speed: at most its tide across the ring, for that long.
      const b = s.world.body(to)!, early = (t.arr - w.step) / STEPS, tide = (2 * sky.mu * ring) / Math.hypot(b.x - sky.star.x, b.y - sky.star.y) ** 3;
      const err = Math.abs(40 - w.body(ME)!.fuel - t.fuel);
      expect(err).toBeLessThan(0.1 + tide * early);
      errs.push(err);
    }
    expect(found).toBeGreaterThan(40);
    expect(flown / found).toBeGreaterThan(0.95);
    expect(errs.sort((a, b) => a - b)[errs.length >> 1]).toBeLessThan(0.15);
  });
});

describe('a launcher that gives a speed for nothing', () => {
  const launch = (dv: number, free: number) => {
    const { s } = worksSession((S) => { S.config.launchFree = free; });
    s.advance(5);
    const w = s.world.clone(), h = w.body(HOME)!, v0 = [h.vx, h.vy], f0 = w.body(ME)!.fuel;
    w.schedule({ kind: 'pad', ship: ME, step: w.step, ang: 1 });
    w.schedule({ kind: 'burn', ship: ME, step: w.step, dx: Math.cos(1), dy: Math.sin(1), dv, accel: 40 });
    w.advance(1);
    const b = w.body(ME)!;
    return { paid: f0 - b.fuel, speed: Math.hypot(b.vx - v0[0], b.vy - v0[1]) };
  };
  it('charges only what is over it', () => {
    expect(launch(10, 16).paid).toBe(0);
    expect(launch(20, 16).paid).toBeCloseTo(4, 9);
    // One step of home's pull is under 0.2 u/s.
    expect(Math.abs(launch(10, 16).speed - 10)).toBeLessThan(0.2);
    expect(Math.abs(launch(20, 16).speed - 20)).toBeLessThan(0.2);
  });
});

describe('the fleet on trips by time', () => {
  it('flies an opened rock for minutes: never crashes, is refused, strands or repeats a burn, and stays busy', () => {
    const { s } = worksSession();
    open(s, 1003);
    const evs: SimEvent[] = [], burns = new Set<string>();
    let busy = 0, all = 0, misses = 0;
    for (let k = 0; k < 6 * 60 * 4; k++) {
      s.advance(30, evs);
      for (const r of s.game.ships) {
        if (r.id === ME) continue;
        all++;
        if (r.run && r.run.lane >= 0) busy++;
        misses = Math.max(misses, r.run?.misses ?? 0);
        expect(s.rules.inTrouble(s.game, s.world, r)).toBe(false);
      }
      for (const c of s.game.courses) for (const i of c.inputs) if (i.kind === 'burn') burns.add(`${i.step}:${i.dv.toFixed(3)}`);
    }
    expect(s.game.ships.length).toBeGreaterThan(4);
    expect(evs.filter((e) => e.type === 'collision' || e.type === 'dockFailed')).toEqual([]);
    const landings = evs.filter((e) => e.type === 'docked').length;
    expect(landings).toBeGreaterThan(20);
    expect(burns.size).toBeGreaterThan(landings * 0.8); // each run is its own
    expect(misses).toBeLessThan(3);
    expect(busy / all).toBeGreaterThan(0.9);
  });

  it('copies the length of the player’s flights', () => {
    const flights = (lo: number, hi: number) => {
      const { s } = worksSession();
      open(s, 1003, lo, hi);
      const evs: SimEvent[] = [];
      s.advance(6 * 60 * STEPS, evs);
      const taught = s.game.routes.find((r) => r.from === HOME)!.flight, up = new Map<number, number>(), got: number[] = [];
      for (const e of evs) {
        if (e.type === 'launched' && e.body === HOME && e.ship !== ME) up.set(e.ship, e.step);
        else if (e.type === 'docked' && e.body === 1003 && up.has(e.ship)) got.push(e.step - up.get(e.ship)!);
      }
      expect(got.length).toBeGreaterThan(3);
      return { taught, mean: got.reduce((a, b) => a + b, 0) / got.length };
    };
    const quick = flights(10, 14), slow = flights(28, 34);
    expect(quick.mean).toBeLessThan(quick.taught * 1.4);
    expect(slow.mean).toBeGreaterThan(slow.taught * 0.7);
    expect(slow.mean).toBeGreaterThan(quick.mean * 1.3);
  });

  it('follows the shares: none for a lane set to 0', () => {
    const { s } = worksSession();
    open(s, 1003); open(s, 1001);
    const lane = (to: number) => s.game.routes.find((r) => r.from === HOME && r.to === to)!;
    s.commitAction({ kind: 'share', route: lane(1001).id, share: 0 });
    s.advance(100 * STEPS); // those on their way finish their run
    for (let k = 0; k < 60; k++) { s.advance(STEPS); expect(s.game.ships.filter((r) => r.run?.lane === lane(1001).id)).toEqual([]); }
    expect(s.game.ships.filter((r) => r.run?.lane === lane(1003).id).length).toBeGreaterThan(0);
  });

  it('is the same every time, however the planning is spread, and after a rewind', () => {
    const run = (ahead: boolean) => {
      const { s } = worksSession();
      open(s, 1003);
      const at = s.step;
      const go = (n: number) => { for (let k = 0; k < n; k++) { if (ahead && k % 2 === 0) { let c = 0; s.rules.work(s.game, 3, () => c++); } s.advance(1); } };
      go(80 * STEPS);
      const sig = JSON.stringify([s.world.bodies, s.game.deposits, s.game.markets]);
      s.rewindTo(at + 20 * STEPS);
      go(60 * STEPS);
      expect(JSON.stringify([s.world.bodies, s.game.deposits, s.game.markets])).toBe(sig);
      return sig;
    };
    expect(run(true)).toBe(run(false));
  });
});

describe('planning by arrival', () => {
  const page = () => {
    const app = new App(experimentSettings('trips'));
    app.W = 390; app.H = 844; app.grabAny = true;
    let t = 0;
    const tick = (n = 1) => { for (let k = 0; k < n; k++) app.tick((t += 1000 / 60)); };
    const until = (f: () => boolean) => { for (let k = 0; k < 6000 && !f(); k++) tick(); expect(f()).toBe(true); };
    tick(20);
    return { app, tick, until };
  };
  const plan = (p: ReturnType<typeof page>, to: number) => {
    p.app.startDraft(ME);
    p.app.editDraft((d) => { d.target = to; });
    p.tick(2);
    p.until(() => p.app.desk.done);
  };

  it('sliding the arrival changes when it is there, sooner costs more, and what is shown is what is flown', () => {
    const p = page(), { app } = p;
    plan(p, FAR);
    const ok = app.desk.options.filter((o) => o.trip && app.desk.verdict(o.trip).ok).map((o) => (o.arr - app.world.step) / STEPS);
    expect(ok.length).toBeGreaterThan(30);
    app.desk.setArrival(ok[0]);
    p.until(() => app.draftReady);
    const rush = app.desk.verdict(app.desk.trip!);
    app.desk.touched = false; app.desk.arr = -1; app.desk.trip = null;
    p.until(() => app.draftReady && app.desk.arrival > ok[0]);
    const calm = app.desk.verdict(app.desk.trip!);
    expect(rush.fuel).toBeGreaterThan(calm.fuel + 5);
    expect(calm.room).toBeGreaterThan(rush.room + 5);
    const shown = app.landingFuel()!, load = app.draft!.load!;
    expect(Math.abs(shown.step - app.desk.arr)).toBeLessThan(2 * STEPS);
    expect(app.commitDraft()).toBe(true);
    p.until(() => app.world.body(ME)!.attach?.host === FAR);
    expect(app.world.body(ME)!.attach!.step).toBe(shown.step);
    expect(app.world.body(ME)!.fuel).toBeCloseTo(shown.fuel, 9);
    // The hold is what the fuel left room for.
    p.until(() => app.game.ships[0].cargo >= app.rules.capOf(app.game.ships[0]) - 1e-9);
    expect(app.game.ships[0].cargo).toBeCloseTo(payloadFor(app.settings.rules, load), 6);
    // And there is a way home on what is left, as promised.
    app.startDraft(ME);
    p.tick(2);
    expect(app.draft!.target).toBe(HOME);
    p.until(() => app.draftReady);
  });

  it('once Launch is on, the plan stays put until the player changes it', () => {
    for (const to of [1000, ROCK, FAR]) {
      const p = page(), { app } = p;
      app.startDraft(ME);
      app.editDraft((d) => { d.target = to; });
      p.until(() => app.draftReady);
      const was = JSON.stringify(app.draft);
      for (let k = 0; k < 200; k++) { p.tick(); expect(app.draftReady).toBe(true); expect(JSON.stringify(app.draft)).toBe(was); }
      expect(app.desk.done).toBe(true);
    }
  });

  it('a robot in flight can be sent somewhere else', () => {
    const p = page(), { app } = p;
    plan(p, FAR);
    p.until(() => app.draftReady);
    app.commitDraft();
    p.until(() => !app.world.body(ME)!.attach);
    p.tick(90);
    plan(p, HOME);
    p.until(() => app.draftReady);
    expect(app.commitDraft()).toBe(true);
    p.until(() => !!app.world.body(ME)!.attach);
    expect(app.world.body(ME)!.attach!.host).toBe(HOME);
  });

  it('says why when a launch is off, and never launches a trip with no way home', () => {
    const p = page(), { app } = p;
    app.startDraft(ME); p.tick(3);
    expect(app.desk.why()).toMatch(/Tap a rock/);
    plan(p, 1007);
    for (let sec = 6; sec < 90; sec += 7) {
      app.desk.setArrival(sec);
      p.tick(40);
      if (app.draftReady) expect(app.desk.verdict(app.desk.trip!).ok).toBe(true);
      else expect(app.desk.why() !== '' || !app.aimReadouts.some((r) => r.kind === 'dock')).toBe(true);
    }
    app.cancelDraft();
    expect(app.draft).toBeNull();
    expect(app.session.log).toEqual([]);
  });
});
