// Phase dial for a waiting robot's card: a tiny orrery in the frame of the
// route's start. The star is in the middle and the start body sits fixed at
// the top. The destination runs round its own ring toward a hollow marker:
// where it stood when the route was taught. The band around the marker is
// the launch window. Screen-handed like the map (y up, counterclockwise
// positive), so the dial turns the same way the planets do.

export interface DialInput {
  /** Taught phase and current offset from it (phaseOf; radians). */
  phase: number;
  err: number;
  /** Rate of err, radians per game second (sign = which way it runs). */
  drift: number;
  /** Window half-width, radians. */
  scan: number;
  /** Distances of start and destination from the primary (only their order matters much). */
  rFrom: number;
  rTo: number;
  fromColor: string;
  toColor: string;
  /** In the window now / this window was skipped / can't fly (no fuel). */
  open: boolean;
  skipped: boolean;
  stuck: boolean;
}

export const DIAL_SIZE = 46;

const f = (v: number) => v.toFixed(1);

/** The dial as an SVG string. Angles are rounded to half a degree so the caller can skip unchanged frames by comparing strings. */
export function phaseDial(d: DialInput): string {
  const S = DIAL_SIZE, c = S / 2;
  const outer = S / 2 - 4, inner = outer * 0.55;
  // The farther orbit gets the outer ring; equal ones still get two rings.
  const toOut = d.rTo >= d.rFrom;
  const rF = toOut ? inner : outer, rT = toOut ? outer : inner;
  const q = (a: number) => Math.round((a * 360) / Math.PI) * (Math.PI / 360);
  // Angle φ counterclockwise from the top, in SVG's y-down coordinates.
  const pt = (r: number, a: number) => [c - r * Math.sin(a), c - r * Math.cos(a)];
  const arc = (r: number, a0: number, a1: number) => {
    const n = Math.max(2, Math.ceil((Math.abs(a1 - a0) * 180) / Math.PI / 6));
    let s = '';
    for (let i = 0; i <= n; i++) {
      const [x, y] = pt(r, a0 + ((a1 - a0) * i) / n);
      s += `${i ? 'L' : 'M'}${f(x)} ${f(y)}`;
    }
    return s;
  };
  const target = q(d.phase), now = q(d.phase + d.err);
  const scan = Math.max(d.scan, Math.PI / 90);
  const band = d.skipped ? 'rgba(160,170,190,0.25)' : d.open ? 'rgba(140,235,255,0.95)' : 'rgba(255,190,90,0.55)';
  const dir = d.drift > 0 ? 1 : d.drift < 0 ? -1 : 0;
  const [tx, ty] = pt(rT, target);
  const [nx, ny] = pt(rT, now);
  const [fx, fy] = pt(rF, 0);
  let s = `<svg width="${S}" height="${S}" viewBox="0 0 ${S} ${S}" aria-hidden="true">`;
  s += `<circle cx="${c}" cy="${c}" r="${f(rF)}" fill="none" stroke="rgba(255,255,255,0.10)"/>`;
  s += `<circle cx="${c}" cy="${c}" r="${f(rT)}" fill="none" stroke="rgba(255,255,255,0.10)"/>`;
  s += `<path d="${arc(rT, target - scan, target + scan)}" fill="none" stroke="${band}" stroke-width="4" stroke-linecap="round"/>`;
  s += `<circle cx="${c}" cy="${c}" r="2.2" fill="#ffd98a"/>`;
  s += `<circle cx="${f(fx)}" cy="${f(fy)}" r="3" fill="${d.fromColor}"/>`;
  s += `<circle cx="${f(tx)}" cy="${f(ty)}" r="3.2" fill="none" stroke="rgba(255,255,255,0.75)" stroke-width="1"/>`;
  // A short wake behind the destination shows which way it is running.
  if (dir) s += `<path d="${arc(rT, now - dir * 0.6, now)}" fill="none" stroke="${d.toColor}" stroke-opacity="0.35" stroke-width="2" stroke-linecap="round"/>`;
  s += `<circle cx="${f(nx)}" cy="${f(ny)}" r="3" fill="${d.stuck ? 'rgba(255,110,100,0.8)' : d.toColor}"/>`;
  return s + '</svg>';
}

/** Words for the dial (screen readers and the hover title). */
export function dialLabel(to: string, err: number, scan: number, open: boolean): string {
  const deg = Math.round((Math.abs(err) * 180) / Math.PI);
  const w = Math.round((scan * 180) / Math.PI);
  return open
    ? `${to} is lined up, ${deg}° from the taught alignment: inside the ±${w}° launch window`
    : `${to} is ${deg}° from the alignment this route was taught at; the launch window opens within ±${w}°`;
}
