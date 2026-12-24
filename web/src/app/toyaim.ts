// Thumb → direction and size, shared by the toys: pure, so tests can hold it still.

/** Leans `angle` onto `ref` when within `width` radians: no jump at the edge, dead on in the middle. */
export function lean(angle: number, ref: number, width: number): { angle: number; locked: boolean } {
  let d = angle - ref;
  d -= 2 * Math.PI * Math.round(d / (2 * Math.PI));
  if (!(width > 0) || Math.abs(d) >= width) return { angle, locked: false };
  const k = Math.abs(d) / width;
  return { angle: ref + d * k * k, locked: k < 0.75 };
}

/** The same, onto the nearer of straight ahead and straight back. `ahead`: the way it is moving. */
export function detent(angle: number, ahead: number, widthDeg: number): { angle: number; locked: boolean } {
  const w = (widthDeg * Math.PI) / 180, a = lean(angle, ahead, w);
  return a.locked || a.angle !== angle ? a : lean(angle, ahead + Math.PI, w);
}

/** How hard a pull of `px` is, 0..1: nothing inside `dead`, all of it at `full`, fine control at the start. */
export function pull(px: number, dead: number, full: number, power: number): number {
  if (px <= dead) return 0;
  return Math.min(1, (px - dead) / (full - dead)) ** power;
}
