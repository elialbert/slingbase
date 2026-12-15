import { describe, expect, it } from 'vitest';
import { defaultConfig } from '../src/sim/config';
import { circular, elements } from '../src/sim/kepler';
import { predict } from '../src/sim/predict';
import { AttachMode, makeMassive, makeRock, makeShip, World, type Input, type SimEvent } from '../src/sim/world';
import { phase1 } from '../src/game/scenarios';

function fixture(fuel = Infinity) {
  const sun = makeMassive(1, 0, 0, 0, 0, 100_000, 10, true);
  const p = circular(sun, 150, 0.3);
  const planet = makeMassive(2, p.x, p.y, p.vx, p.vy, 50, 1);
  const s = circular(sun, 120, 2);
  const s2 = circular(sun, 200, 4, -1);
  const r = circular(sun, 260, 1);
  return new World([sun, planet, makeShip(10, s.x, s.y, s.vx, s.vy, 0.2, fuel), makeShip(11, s2.x, s2.y, s2.vx, s2.vy, 0.2, fuel), makeRock(20, r.x, r.y, r.vx, r.vy, 0.3)]);
}

const inputs: Input[] = [
  { kind: 'impulse', ship: 10, step: 50, dvx: 0.3, dvy: -0.1 },
  { kind: 'burn', ship: 11, step: 400, dx: 0.6, dy: 0.8, dv: 5, accel: 8 },
  { kind: 'impulse', ship: 10, step: 900, dvx: 0.05, dvy: 0.05 },
  { kind: 'impulse', ship: 10, step: 900, dvx: -0.1, dvy: 0 },
];

function state(w: World) {
  return w.bodies.map((b) => [b.id, b.x, b.y, b.vx, b.vy, b.fuel, b.attach?.host ?? -1]);
}

describe('engine', () => {
  it('runs twice bit-identically', () => {
    const run = () => { const w = fixture(); for (const i of inputs) w.schedule(i); w.advanceTo(6000); return state(w); };
    expect(run()).toEqual(run());
  });

  it('replays from a midway snapshot bit-identically', () => {
    const w = fixture();
    w.schedule(inputs[0]); w.schedule(inputs[1]);
    w.advanceTo(700);
    const snap = w.clone();
    for (const i of inputs.slice(2)) w.schedule(i);
    w.advanceTo(6000);
    for (const i of inputs.slice(2)) snap.schedule(i);
    snap.advanceTo(6000);
    expect(state(snap)).toEqual(state(w));
  });

  it('a committed burn follows its preview exactly', () => {
    const w = fixture(30);
    w.advanceTo(333);
    const burn: Input = { kind: 'burn', ship: 10, step: 340, dx: 0, dy: 1, dv: 6, accel: 5 };
    const pred = predict(w, [burn], 4000, 4, [10]);
    w.schedule(burn);
    const track = pred.tracks.get(10)!;
    for (let k = 1; k < pred.steps.length; k++) {
      w.advanceTo(pred.steps[k]);
      const b = w.body(10)!;
      expect(b.x).toBe(track[2 * k]);
      expect(b.y).toBe(track[2 * k + 1]);
    }
  });

  it('prediction never mutates the world', () => {
    const w = fixture();
    w.advanceTo(100);
    const before = JSON.stringify(state(w));
    predict(w, [{ kind: 'impulse', ship: 10, step: 100, dvx: 3, dvy: 0 }], 2000, 4, [10, 11]);
    expect(JSON.stringify(state(w))).toBe(before);
  });

  it('a reduced world evolves tracked bodies identically', () => {
    const w = fixture();
    const r = w.reduced([10]);
    w.advanceTo(3000); r.advanceTo(3000);
    expect([r.body(10)!.x, r.body(10)!.y]).toEqual([w.body(10)!.x, w.body(10)!.y]);
  });

  it('a finite burn delivers its Δv over dv/(accel·dt) steps and spends fuel', () => {
    const sun = makeMassive(1, 0, 0, 0, 0, 0, 1, true); // no gravity
    const w = new World([sun, makeShip(10, 100, 0, 0, 0, 0.2, 10)]);
    w.schedule({ kind: 'burn', ship: 10, step: 0, dx: 1, dy: 0, dv: 4, accel: 8 });
    const ev = w.advance(120);
    const b = w.body(10)!;
    expect(b.vx).toBeCloseTo(4, 12);
    expect(b.fuel).toBeCloseTo(6, 12);
    // 4 / (8/120) = 60 steps.
    const end = ev.find((e) => e.type === 'burnEnd')!;
    expect(end.step).toBe(59);
  });

  it('a burn stops when fuel runs out', () => {
    const sun = makeMassive(1, 0, 0, 0, 0, 0, 1, true);
    const w = new World([sun, makeShip(10, 100, 0, 0, 0, 0.2, 1.5)]);
    w.schedule({ kind: 'impulse', ship: 10, step: 0, dvx: 0, dvy: 3 });
    const ev = w.advance(5);
    expect(w.body(10)!.vy).toBeCloseTo(1.5, 12);
    expect(w.body(10)!.fuel).toBe(0);
    expect(ev.some((e) => e.type === 'outOfFuel')).toBe(true);
  });

  it('fast ships cannot tunnel through a planet', () => {
    const p = makeMassive(1, 0, 0, 0, 0, 1, 1, true);
    // 1000 u/s → 8.3 u per step, straight through a radius-1 planet.
    const w = new World([p, makeShip(10, -20, 0.5, 1000, 0, 0)]);
    const ev = w.advance(10);
    expect(ev.some((e) => e.type === 'collision')).toBe(true);
    expect(w.body(10)!.attach?.mode).toBe(AttachMode.Crash);
  });

  it('docks with a target rock by braking over time, paying the relative speed', () => {
    const sun = makeMassive(1, 0, 0, 0, 0, 0, 1, true);
    const w = new World([sun, makeShip(10, -10, 51, 2, 0, 0.2, 10), makeRock(20, 0, 50, 0.5, 0, 0.3)]);
    w.schedule({ kind: 'target', ship: 10, step: 0, target: 20 });
    const speeds: number[] = [];
    const ev: SimEvent[] = [];
    for (let i = 0; i < 1200 && !w.body(10)!.attach; i++) {
      w.stepOnce(ev);
      if (ev.some((e) => e.type === 'dockBraking')) speeds.push(Math.hypot(w.body(10)!.vx - 0.5, w.body(10)!.vy));
    }
    const brake = ev.find((e) => e.type === 'dockBraking')!;
    const d = ev.find((e) => e.type === 'docked')!;
    expect(brake && d).toBeTruthy();
    // Shedding 1.5 u/s down to the 0.3 latch speed at 10 u/s² takes 0.12 s ≈ 14 steps, not one.
    expect(d.step - brake.step).toBeGreaterThanOrEqual(14);
    for (let i = 1; i < speeds.length; i++) expect(speeds[i]).toBeLessThan(speeds[i - 1]);
    const s = w.body(10)!;
    expect(s.attach?.host).toBe(20);
    // No gravity here, so the brake spends exactly the relative speed (float rounding only).
    expect(s.fuel).toBeCloseTo(10 - 1.5, 9);
    expect(d.type === 'docked' && d.cost).toBeCloseTo(1.5, 9);
    // Stops off the rock's surface, inside its capture ring.
    const r = Math.hypot(s.attach!.ox, s.attach!.oy);
    expect(r).toBeGreaterThan(0.3);
    expect(r).toBeLessThan(w.captureRadius(w.body(20)!));
    expect(s.vx).toBe(w.body(20)!.vx);
  });

  it('refuses an arrival too fast for its target and flies past, fuel untouched', () => {
    const sun = makeMassive(1, 0, 0, 0, 0, 0, 1, true);
    const w = new World([sun, makeShip(10, -30, 51, 12, 0, 0.2, 40), makeRock(20, 0, 50, 0, 0, 0.3)]);
    w.schedule({ kind: 'target', ship: 10, step: 0, target: 20 });
    const ev = w.advance(600);
    const f = ev.filter((e) => e.type === 'dockFailed');
    expect(f.length).toBe(1);
    expect(f[0].type === 'dockFailed' && f[0].reason).toBe('fast');
    expect(ev.some((e) => e.type === 'docked' || e.type === 'dockBraking')).toBe(false);
    expect(w.body(10)!.fuel).toBe(40);
    expect(w.body(10)!.x).toBeGreaterThan(30);
  });

  it("the target's gravity is free: speed gained falling in does not count against the limit", () => {
    const cfg = { ...defaultConfig(), dockSpeed: 3 };
    // A heavy planet (Atlas-like). Fall in from 60 away at 2.5: raw speed near it is well over 3.
    const run = (mass: number, v0: number) => {
      const w = new World([makeMassive(1, 0, 0, 0, 0, mass, 1.8, true), makeShip(10, -60, 0.5, v0, 0, 0.2, 40)], cfg);
      w.schedule({ kind: 'target', ship: 10, step: 0, target: 1 });
      const ev: SimEvent[] = [];
      let raw = 0;
      for (let i = 0; i < 120 * 60 && !w.body(10)!.attach; i++) {
        w.stepOnce(ev);
        if (!raw && ev.some((e) => e.type === 'dockBraking' || e.type === 'dockFailed')) raw = Math.hypot(w.body(10)!.vx, w.body(10)!.vy);
      }
      return { w, ev, raw };
    };
    const heavy = run(150, 2.5);
    expect(heavy.raw).toBeGreaterThan(3);
    expect(heavy.ev.some((e) => e.type === 'docked')).toBe(true);
    expect(heavy.ev.some((e) => e.type === 'collision')).toBe(false);
    expect(heavy.w.body(10)!.attach?.mode).toBe(AttachMode.Dock);
    // A ship arriving that fast at something without gravity is refused.
    const light = run(0, heavy.raw);
    expect(light.ev.some((e) => e.type === 'dockFailed' && e.reason === 'fast')).toBe(true);
    expect(light.ev.some((e) => e.type === 'docked')).toBe(false);
  });

  it("a base's catcher brakes for free and takes arrivals too fast for a bare rock", () => {
    const run = (base: boolean) => {
      const sun = makeMassive(1, 0, 0, 0, 0, 0, 1, true);
      const w = new World([sun, makeShip(10, -40, 51, 12, 0, 0.2, 40), makeRock(20, 0, 50, 0, 0, 0.3)]);
      w.schedule({ kind: 'target', ship: 10, step: 0, target: 20 });
      if (base) w.schedule({ kind: 'base', body: 20, step: 0, on: true });
      return { w, ev: w.advance(1200) };
    };
    // 12 u/s is over the bare limit (8) but under a base's (20).
    const bare = run(false);
    expect(bare.ev.some((e) => e.type === 'docked')).toBe(false);
    const based = run(true);
    const d = based.ev.find((e) => e.type === 'docked');
    expect(d && d.type === 'docked' && d.cost).toBe(0);
    expect(based.ev.some((e) => e.type === 'dockBraking' && e.caught)).toBe(true);
    expect(based.w.body(10)!.fuel).toBe(40);
    expect(based.w.body(10)!.attach?.host).toBe(20);
  });

  it('launches: instant from a base, at thrust from bare ground', () => {
    const run = (base: boolean) => {
      const sun = makeMassive(1, 0, 0, 0, 0, 0, 1, true);
      const r = makeRock(20, 0, 50, 0, 0, 0.3);
      r.base = base;
      const s = makeShip(10, 1, 50, 0, 0, 0.2, 40);
      s.attach = { host: 20, mode: AttachMode.Dock, step: 0, ox: 1, oy: 0 };
      const w = new World([sun, r, s]);
      w.schedule({ kind: 'burn', ship: 10, step: 0, dx: 1, dy: 0, dv: 5, accel: 10 });
      w.advance(1);
      return w.body(10)!.vx;
    };
    expect(run(true)).toBe(5);
    // One step of 10 u/s² thrust.
    expect(run(false)).toBeCloseTo(10 / 120, 12);
  });

  it('a predicted docking is the docking that happens', () => {
    const sun = makeMassive(1, 0, 0, 0, 0, 0, 1, true);
    const w = new World([sun, makeShip(10, -10, 51, 2, 0, 0.2, 10), makeRock(20, 0, 50, 0.5, 0, 0.3)]);
    w.schedule({ kind: 'target', ship: 10, step: 0, target: 20 });
    const p = predict(w, [], 1200, 1, [10]);
    const ev = w.advance(1200);
    expect(p.events.filter((e) => e.type === 'docked')).toEqual(ev.filter((e) => e.type === 'docked'));
    const a = p.final.body(10)!, b = w.body(10)!;
    expect([a.x, a.y, a.fuel]).toEqual([b.x, b.y, b.fuel]);
  });

  it('a docked ship launches with a burn and does not re-dock or crash on its host', () => {
    const sun = makeMassive(1, 0, 0, 0, 0, 100_000, 6, true);
    const p = circular(sun, 150, 0);
    const pl = makeMassive(2, p.x, p.y, p.vx, p.vy, 60, 1.1);
    pl.base = true; // its mass driver: thrust alone (10 u/s²) can't climb out of 18 u/s² gravity here
    const s = makeShip(10, p.x + 1.8, p.y, p.vx, p.vy, 0.2, 40);
    s.attach = { host: 2, mode: AttachMode.Dock, step: 0, ox: 1.8, oy: 0 };
    const w = new World([sun, pl, s]);
    w.schedule({ kind: 'burn', ship: 10, step: 10, dx: 1, dy: 0, dv: 12, accel: 10 });
    const ev = w.advance(600);
    expect(ev.some((e) => e.type === 'launched')).toBe(true);
    expect(ev.some((e) => e.type === 'collision')).toBe(false);
    expect(w.body(10)!.attach).toBeNull();
  });

  it('phase 1 system: energy and orbits stay bounded over 10 game minutes', () => {
    const w = phase1().world;
    const e0 = w.energy();
    const a0 = [2, 3, 4].map((id) => { const b = w.body(id)!; return elements(100_000, b.x, b.y, b.vx, b.vy).a; });
    w.advance(120 * 600);
    const e1 = w.energy();
    // Energy of the planets around a pinned star with mutual perturbations:
    // leapfrog keeps it bounded; 1e-4 relative is generous for 72k steps.
    expect(Math.abs((e1 - e0) / e0)).toBeLessThan(1e-4);
    [2, 3, 4].forEach((id, k) => {
      const b = w.body(id)!;
      expect(Math.abs(elements(100_000, b.x, b.y, b.vx, b.vy).a / a0[k] - 1)).toBeLessThan(0.02);
    });
  });

  it('spawn inputs add a body deterministically', () => {
    const run = () => {
      const w = fixture();
      w.schedule({ kind: 'spawn', step: 100, body: makeShip(50, 0, 140, -26, 0, 0.2, 10) });
      w.schedule({ kind: 'impulse', ship: 50, step: 200, dvx: 1, dvy: 0 });
      w.advanceTo(2000);
      return state(w);
    };
    const a = run();
    expect(a.some((r) => r[0] === 50)).toBe(true);
    expect(a).toEqual(run());
  });

  it('config default matches iOS', () => {
    const c = defaultConfig();
    expect(c.dt).toBe(1 / 120);
    expect(c.G).toBe(1);
  });
});
