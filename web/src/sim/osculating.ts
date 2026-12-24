// The orbit a body is on right now, round one centre, if nothing else pulled: pure read-only math, closed form.
// Every shape is handled without NaN: circles, ellipses, parabolas, hyperbolas and straight falls.

export interface OrbitElements {
  /** Semi-major axis: negative for a hyperbola, ±Infinity at escape speed exactly. */
  a: number;
  e: number;
  /** Direction of periapsis, rad. */
  omega: number;
  /** Nearest and farthest distance; `ra` is Infinity if it never comes back. */
  rp: number;
  ra: number;
  /** Angular momentum: positive is counter-clockwise. */
  h: number;
  energy: number;
  /** Seconds; Infinity if it never comes back. */
  period: number;
}

export function elementsOf(x: number, y: number, vx: number, vy: number, mu: number): OrbitElements {
  const r = Math.hypot(x, y), v2 = vx * vx + vy * vy;
  const energy = v2 / 2 - mu / r, h = x * vy - y * vx;
  const ex = (vy * h) / mu - x / r, ey = (-vx * h) / mu - y / r;
  // From the energy e² = 1 + 2εh²/μ²: exact at both ends where the vector's length alone rounds to the wrong side of 1.
  const e = energy < 0 ? Math.min(1, Math.hypot(ex, ey)) : Math.max(1, Math.hypot(ex, ey));
  const a = energy === 0 ? Infinity : -mu / (2 * energy);
  // rp from h, not a(1 − e): that loses its digits as e nears 1.
  const rp = (h * h) / mu / (1 + e);
  const bound = energy < 0;
  return {
    a, e, omega: ex === 0 && ey === 0 ? 0 : Math.atan2(ey, ex), rp, ra: bound ? a * (1 + e) : Infinity, h, energy,
    period: bound ? 2 * Math.PI * Math.sqrt((a * a * a) / mu) : Infinity,
  };
}

/**
 * `n` points along the orbit from the body's own position the way it is moving, as x,y pairs in `out`. A closed
 * orbit comes all the way round (last point = first). One that reaches past `rMax` is drawn only until it gets there.
 * Returns whether it is closed.
 */
export function sampleOrbit(o: OrbitElements, x: number, y: number, vx: number, vy: number, n: number, rMax: number, out: Float64Array): boolean {
  const r = Math.hypot(x, y), c = Math.cos(o.omega), s = Math.sin(o.omega), dir = o.h < 0 ? -1 : 1;
  const lim = Math.max(rMax, r * 1.05), out2 = x * vx + y * vy >= 0;
  if (o.ra <= lim) {
    // Even steps of the eccentric anomaly: dense where it bends.
    const b = Math.sqrt(Math.max(0, o.rp * o.ra));
    const px = x * c + y * s, py = (y * c - x * s) * dir;
    let E0: number;
    // Near a straight fall the short axis says nothing: take the angle from the long one, on the side it is moving.
    if (b > 1e-6 * o.a) E0 = Math.atan2(py / b, px / o.a + o.e);
    else { const k = Math.acos(Math.max(-1, Math.min(1, px / o.a + o.e))); E0 = out2 ? k : -k; }
    for (let i = 0; i < n; i++) {
      const E = E0 + (2 * Math.PI * i) / (n - 1), qx = o.a * (Math.cos(E) - o.e), qy = b * Math.sin(E) * dir;
      out[2 * i] = qx * c - qy * s;
      out[2 * i + 1] = qx * s + qy * c;
    }
    return true;
  }
  const p = o.rp * (1 + o.e);
  if (p < 1e-6 * r) {
    // Straight in or straight out.
    const to = out2 ? lim : 0;
    for (let i = 0; i < n; i++) { const k = (r + ((to - r) * i) / (n - 1)) / r; out[2 * i] = x * k; out[2 * i + 1] = y * k; }
    return false;
  }
  // Even steps of the true anomaly, from here to where it passes `lim`.
  const nu0 = Math.atan2((y * c - x * s) * dir, x * c + y * s);
  const nu1 = Math.acos(Math.max(-1, Math.min(1, (p / lim - 1) / o.e)));
  for (let i = 0; i < n; i++) {
    const nu = nu0 + ((nu1 - nu0) * i) / (n - 1), q = p / (1 + o.e * Math.cos(nu));
    const qx = q * Math.cos(nu), qy = q * Math.sin(nu) * dir;
    out[2 * i] = qx * c - qy * s;
    out[2 * i + 1] = qx * s + qy * c;
  }
  return false;
}
