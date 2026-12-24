import { describe, expect, it } from 'vitest';
import { elliptical } from '../src/sim/kepler';
import { elementsOf, sampleOrbit } from '../src/sim/osculating';
import { makeMassive, makeShip, World } from '../src/sim/world';

const M = 270_000;
const sun = () => makeMassive(1, 0, 0, 0, 0, M, 1, true);
const finite = (a: Float64Array) => a.every((v) => Number.isFinite(v));

describe('the orbit a body is on right now', () => {
  it('gives back the shape it was built from, for circles through hyperbolas, both ways round', () => {
    for (const dir of [1, -1]) for (const e of [0, 1e-9, 0.2, 0.5, 0.9, 0.999, 1.4]) for (const nu of [0, 0.7, 2, -1.2]) {
      const rp = 80, a = rp / (1 - e), s = elliptical(sun(), a, e, 0.6, nu, dir);
      const o = elementsOf(s.x, s.y, s.vx, s.vy, M);
      // Closed form both ways: only rounding, which e near 1 magnifies by 1/(1 − e).
      expect(o.e).toBeCloseTo(e, 9);
      expect(o.rp / rp).toBeCloseTo(1, 7);
      if (e < 1) expect(o.ra / (a * (1 + e))).toBeCloseTo(1, 7);
      else { expect(o.ra).toBe(Infinity); expect(o.period).toBe(Infinity); }
      expect(Math.sign(o.h)).toBe(dir);
      if (e > 0.1) expect(Math.cos(o.omega - 0.6)).toBeCloseTo(1, 9);
    }
  });

  it('matches where a simulated two-body orbit really goes', () => {
    for (const e of [0, 0.3, 0.5]) {
      const s = elliptical(sun(), 200, e, 0, 1);
      const w = new World([sun(), makeShip(2, s.x, s.y, s.vx, s.vy, 0)]);
      const o = elementsOf(s.x, s.y, s.vx, s.vy, M);
      let lo = Infinity, hi = 0;
      for (let i = 0; i < o.period * 120; i++) { w.advance(1); const b = w.body(2)!, r = Math.hypot(b.x, b.y); lo = Math.min(lo, r); hi = Math.max(hi, r); }
      // 1e-4: leapfrog at dt = 1/120 wobbles in energy by about (dt·n)² and we only look once a step.
      expect(Math.abs(lo / o.rp - 1)).toBeLessThan(1e-4);
      expect(Math.abs(hi / o.ra - 1)).toBeLessThan(1e-4);
    }
  });

  it('never makes a NaN: straight falls, straight climbs, escape speed, all sampled', () => {
    const vEsc = Math.sqrt((2 * M) / 150);
    const states = [[150, 0, 0, 0], [150, 0, 20, 0], [150, 0, -20, 0], [0, 150, 0, vEsc * 1.2], [0, 150, 0, -vEsc * 1.2], [150, 0, 0, vEsc], [150, 0, 0, vEsc * 0.9999], [90, 120, 1e-9, 3]];
    for (const [x, y, vx, vy] of states) {
      const o = elementsOf(x, y, vx, vy, M), out = new Float64Array(192);
      for (const v of [o.e, o.omega, o.rp, o.h, o.energy]) expect(Number.isFinite(v)).toBe(true);
      expect(Number.isNaN(o.a) || Number.isNaN(o.ra) || Number.isNaN(o.period)).toBe(false);
      sampleOrbit(o, x, y, vx, vy, 96, 600, out);
      expect(finite(out)).toBe(true);
      expect(Math.hypot(out[0] - x, out[1] - y)).toBeLessThan(0.01);
    }
  });

  it('samples a closed loop that starts at the body, goes its way, and stays on the orbit', () => {
    for (const dir of [1, -1]) {
      const s = elliptical(sun(), 200, 0.4, 1, 2, dir), o = elementsOf(s.x, s.y, s.vx, s.vy, M), out = new Float64Array(192);
      expect(sampleOrbit(o, s.x, s.y, s.vx, s.vy, 96, 600, out)).toBe(true);
      expect(Math.hypot(out[190] - out[0], out[191] - out[1])).toBeLessThan(1e-6);
      expect((out[2] - out[0]) * s.vx + (out[3] - out[1]) * s.vy).toBeGreaterThan(0);
      let lo = Infinity, hi = 0;
      for (let i = 0; i < 96; i++) { const r = Math.hypot(out[2 * i], out[2 * i + 1]); lo = Math.min(lo, r); hi = Math.max(hi, r); }
      expect(lo).toBeGreaterThan(o.rp * (1 - 1e-9));
      expect(hi).toBeLessThan(o.ra * (1 + 1e-9));
    }
  });

  it('stops an open orbit where it leaves the view', () => {
    const s = elliptical(sun(), 80 / (1 - 1.4), 1.4, 0, 0.3), o = elementsOf(s.x, s.y, s.vx, s.vy, M), out = new Float64Array(192);
    expect(sampleOrbit(o, s.x, s.y, s.vx, s.vy, 96, 600, out)).toBe(false);
    expect(Math.hypot(out[190], out[191])).toBeCloseTo(600, 3);
  });
});
