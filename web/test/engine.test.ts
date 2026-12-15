import { describe, expect, it } from 'vitest';
import { defaultConfig } from '../src/sim/config';
import { circular, elements } from '../src/sim/kepler';
import { predict } from '../src/sim/predict';
import { AttachMode, makeMassive, makeRock, makeShip, World, type Input } from '../src/sim/world';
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

  it('docks with a target rock at closest approach, paying relative speed', () => {
    const sun = makeMassive(1, 0, 0, 0, 0, 0, 1, true);
    const w = new World([sun, makeShip(10, -10, 51, 2, 0, 0.2, 10), makeRock(20, 0, 50, 0.5, 0, 0.3)]);
    w.schedule({ kind: 'target', ship: 10, step: 0, target: 20 });
    const ev = w.advance(1200);
    const d = ev.find((e) => e.type === 'docked');
    expect(d).toBeTruthy();
    const s = w.body(10)!;
    expect(s.attach?.host).toBe(20);
    expect(s.fuel).toBeCloseTo(10 - 1.5, 9);
    // Rides along.
    expect(s.vx).toBe(w.body(20)!.vx);
  });

  it('a docked ship launches with a burn and does not re-dock or crash on its host', () => {
    const sun = makeMassive(1, 0, 0, 0, 0, 100_000, 6, true);
    const p = circular(sun, 150, 0);
    const pl = makeMassive(2, p.x, p.y, p.vx, p.vy, 60, 1.1);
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
