import { describe, expect, it } from 'vitest';
import { BREATHE, breatheConfig, breatheRules, breatheSession, DUNE, moteAt, SHIP, thrustInput, type BreatheSession } from '../src/game/breathe';
import { ToySession } from '../src/game/toysystem';
import { elementsOf } from '../src/sim/osculating';

const MU = BREATHE.star.mass;
const ship = (s: BreatheSession) => s.world.body(SHIP)!;
/** Puts the ship on a course by hand. */
function put(s: BreatheSession, x: number, y: number, vx: number, vy: number) {
  Object.assign(ship(s), { x, y, vx, vy });
  s.world.computeAccelerations();
}
/** Holds thrust for `slices` slices along (or against) the way it is going. */
function hold(s: BreatheSession, slices: number, along: 1 | -1, throttle = 1) {
  for (let i = 0; i < slices; i++) {
    const b = ship(s), v = Math.hypot(b.vx, b.vy);
    s.commitInput(thrustInput(s.state.cfg, 1 / 120, s.step, (along * b.vx) / v, (along * b.vy) / v, throttle));
    s.advance(s.state.cfg.thrustCadence);
  }
}

describe('breathe: flying in real time', () => {
  it('replays bit for bit: held thrust, sunlight, motes, a slingshot', () => {
    const s = breatheSession();
    s.advance(100);
    const c = s.checkpoint();
    hold(s, 8, -1);
    s.advance(900);
    hold(s, 14, 1, 0.6);
    s.advance(1200);
    // In past Dune, from just outside its zone.
    const d = s.world.body(DUNE)!, k = Math.hypot(d.x, d.y);
    const c2 = s.checkpoint(), from = s.log.length;
    const ux = d.x / k, uy = d.y / k; // 25 to one side of straight in
    put(s, d.x + ux * 65 - uy * 25, d.y + uy * 65 + ux * 25, d.vx - ux * 14, d.vy - uy * 14);
    const c3 = s.checkpoint();
    hold(s, 5, 1, 0.3);
    s.advance(2500);
    const seen = new Set(s.events.map((e) => e.type));
    expect([...seen]).toEqual(expect.arrayContaining(['mote', 'slingshot']));
    const r = ToySession.replay(c3, s.log.slice(from), breatheRules);
    r.advance(s.step - r.step);
    expect(r.world.bodies).toEqual(s.world.bodies);
    expect(r.state).toEqual(s.state);
    const first = ToySession.replay(c, s.log.slice(0, from), breatheRules);
    first.advance(c2.world.step - first.step);
    expect(first.world.bodies).toEqual(c2.world.bodies);
    expect(first.state).toEqual(c2.state);
  });

  it('held thrust is seamless: every step burns the same, and it costs what it gives', () => {
    const s = breatheSession({ ...breatheConfig(), ambientRecharge: 0, solarMaxRate: 0, tideRecharge: 0 });
    const f0 = ship(s).fuel;
    for (let i = 0; i < 10; i++) s.commitInput(thrustInput(s.state.cfg, 1 / 120, i * 6, 1, 0, 0.5));
    let last = f0;
    for (let i = 0; i < 60; i++) { s.advance(1); expect(last - ship(s).fuel).toBeCloseTo((s.state.cfg.maxThrustAccel * 0.5) / 120, 9); last = ship(s).fuel; }
    s.advance(1);
    expect(ship(s).fuel).toBe(last);
    expect(s.world.burns.length).toBe(0);
  });

  it('is never stranded: empty in deep space fills by itself, and far faster by the star', () => {
    const fill = (r: number) => {
      const s = breatheSession(), v = Math.sqrt(MU / r);
      // Opposite the nearest planet's side, on a circle.
      put(s, -r, 0, 0, -v);
      ship(s).fuel = 0;
      s.advance(8 * 120);
      return ship(s)?.fuel ?? 0;
    };
    const deep = fill(520), near = fill(70);
    expect(deep).toBeGreaterThan(2);
    expect(near).toBeGreaterThan(deep * 4);
  });

  it('the same push lifts the far side more from the bottom of the orbit than from the top', () => {
    const v = (r: number, a: number) => Math.sqrt(MU * (2 / r - 1 / a)), rp = 100, ra = 260, a = (rp + ra) / 2;
    const base = elementsOf(rp, 0, 0, v(rp, a), MU), low = elementsOf(rp, 0, 0, v(rp, a) + 3, MU), high = elementsOf(-ra, 0, 0, -v(ra, a) - 3, MU);
    expect(base.ra).toBeCloseTo(ra, 6);
    expect(low.ra - base.ra).toBeGreaterThan(20);
    // At the top it lifts the bottom instead and leaves the top alone.
    expect(high.ra - base.ra).toBeLessThan(1);
    expect(low.energy).toBeGreaterThan(high.energy);
  });

  it('flying with a stream builds a flow, home banks the tail, and motes come back', () => {
    const s = breatheSession(), at = { x: 0, y: 0 };
    // In the gold stream at the back of an arc, a touch faster than it.
    const k = s.state.motes.findIndex((m) => m.stream === 1), m = s.state.motes[k];
    moteAt(s.state, m, 0, 1 / 120, at);
    const r = Math.hypot(at.x, at.y), a = Math.atan2(at.y, at.x), v = Math.sqrt(MU / r) + 5;
    put(s, r * Math.cos(a), r * Math.sin(a), -v * Math.sin(a), v * Math.cos(a));
    s.advance(600);
    const flows = s.events.flatMap((e) => (e.type === 'mote' ? [e.flow] : []));
    expect(Math.max(...flows)).toBeGreaterThanOrEqual(3);
    expect(s.state.tail.length).toBe(flows.length);
    const t = s.world.body(3)!;
    put(s, t.x + 10, t.y, t.vx, t.vy);
    const owned = s.state.tail.length;
    s.advance(240);
    expect(s.state.tail.length).toBeLessThan(owned);
    expect(s.state.banked).toBeGreaterThan(0);
    const taken = s.state.motes.findIndex((q) => q.taken >= 0), back = s.state.motes[taken].taken + s.state.cfg.moteReturn * 120;
    put(s, 0, -700, 0, 0); // well away from every stream
    s.advance(Math.max(0, back - s.step));
    expect(s.state.motes[taken].taken).toBe(-1);
  });

  it('a crash costs the tail and nothing else: the ship is back by itself', () => {
    const s = breatheSession();
    s.state.tail = [1, 2];
    put(s, 40, 0, -30, 0);
    s.advance(120);
    expect(s.world.body(SHIP)).toBeUndefined();
    expect(s.state.tail).toEqual([]);
    s.advance((BREATHE.respawn + 0.1) * 120);
    expect(Math.hypot(ship(s).x, ship(s).y)).toBeCloseTo(BREATHE.homeRadius, 0);
    expect(ship(s).fuel).toBe(s.state.cfg.maxPlasma);
  });

  it('ignores thrust sent while there is no ship', () => {
    const s = breatheSession();
    put(s, 40, 0, -30, 0);
    s.advance(100);
    s.commitInput(thrustInput(s.state.cfg, 1 / 120, s.step, 1, 0, 1));
    expect(() => s.advance(10)).not.toThrow();
  });
});
