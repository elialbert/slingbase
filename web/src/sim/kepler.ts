// Orbit-building helpers (setup time only; may use libm trig).
import type { Body } from './world';

export interface PV { x: number; y: number; vx: number; vy: number }

/** Circular orbit around `p` (μ = G·M, plus satellite mass if p isn't pinned). dir +1 = ccw. */
export function circular(p: Body, r: number, angle: number, dir = 1, satMass = 0, G = 1): PV {
  const mu = G * (p.pinned ? p.mass : p.mass + satMass);
  const v = Math.sqrt(mu / r);
  const cx = Math.cos(angle), cy = Math.sin(angle);
  return { x: p.x + cx * r, y: p.y + cy * r, vx: p.vx - dir * cy * v, vy: p.vy + dir * cx * v };
}

/**
 * Kepler ellipse with semi-major axis a, eccentricity e, periapsis direction ϖ,
 * at true anomaly ν. dir +1 = ccw.
 */
export function elliptical(p: Body, a: number, e: number, peri: number, nu: number, dir = 1, satMass = 0, G = 1): PV {
  const mu = G * (p.pinned ? p.mass : p.mass + satMass);
  const pp = a * (1 - e * e);
  const r = pp / (1 + e * Math.cos(nu));
  const th = peri + dir * nu;
  const vr = Math.sqrt(mu / pp) * e * Math.sin(nu);
  const vt = Math.sqrt(mu / pp) * (1 + e * Math.cos(nu));
  const cx = Math.cos(th), cy = Math.sin(th);
  return {
    x: p.x + r * cx, y: p.y + r * cy,
    vx: p.vx + vr * cx - dir * vt * cy,
    vy: p.vy + vr * cy + dir * vt * cx,
  };
}

/** True anomaly from mean anomaly (Newton on Kepler's equation). */
export function trueFromMean(M: number, e: number): number {
  let E = M;
  for (let i = 0; i < 30; i++) E = E - (E - e * Math.sin(E) - M) / (1 - e * Math.cos(E));
  return 2 * Math.atan2(Math.sqrt(1 + e) * Math.sin(E / 2), Math.sqrt(1 - e) * Math.cos(E / 2));
}

export function period(mu: number, a: number): number {
  return 2 * Math.PI * Math.sqrt((a * a * a) / mu);
}

/** Osculating elements of (rel position, rel velocity) around μ. */
export function elements(mu: number, x: number, y: number, vx: number, vy: number) {
  const r = Math.hypot(x, y);
  const v2 = vx * vx + vy * vy;
  const energy = v2 / 2 - mu / r;
  const a = -mu / (2 * energy);
  const h = x * vy - y * vx;
  const ex = (vy * h) / mu - x / r;
  const ey = (-vx * h) / mu - y / r;
  const e = Math.hypot(ex, ey);
  return { a, e, h, peri: Math.atan2(ey, ex), energy };
}

/** Hill radius r_H ≈ a(1−e)·(m/3M)^(1/3) (periapsis-based). */
export function hill(a: number, e: number, m: number, M: number): number {
  return a * (1 - e) * Math.cbrt(m / (3 * M));
}
