import { describe, expect, it } from 'vitest';
import { detent, lean, pull } from '../src/app/toyaim';
import { linkedKnobs } from '../src/app/toyshell';

describe('thumb to push', () => {
  it('leans onto straight ahead and straight back with no jump at the edge', () => {
    const w = 12, rad = Math.PI / 180;
    expect(detent(0.3, 0.3, w)).toEqual({ angle: 0.3, locked: true });
    expect(detent(0.3 + 3 * rad, 0.3, w).angle - 0.3).toBeLessThan(1 * rad);
    const edge = detent(0.3 + 11.999 * rad, 0.3, w);
    expect(edge.angle).toBeCloseTo(0.3 + 12 * rad, 3);
    expect(edge.locked).toBe(false);
    expect(detent(0.3 + 40 * rad, 0.3, w).angle).toBe(0.3 + 40 * rad);
    const back = detent(0.3 + Math.PI + 2 * rad, 0.3, w);
    expect(back.locked).toBe(true);
    expect(Math.cos(back.angle - 0.3)).toBeLessThan(-0.9999);
    // Either side of the ±π seam is the same place.
    expect(lean(Math.PI - 0.01, -Math.PI + 0.01, 0.2).locked).toBe(true);
    expect(detent(1, 1.01, 0).angle).toBe(1);
  });

  it('a pull is nothing in the dead zone, everything at full reach, and no more past it', () => {
    expect(pull(0, 16, 130, 1.45)).toBe(0);
    expect(pull(16, 16, 130, 1.45)).toBe(0);
    expect(pull(130, 16, 130, 1.45)).toBe(1);
    expect(pull(9999, 16, 130, 1.45)).toBe(1);
    expect(pull(73, 16, 130, 1.45)).toBeLessThan(0.5);
  });

  it('a link sets only knobs that exist, of the right kind', () => {
    const d = { a: 1, b: true, c: 'x' };
    expect(linkedKnobs(d, '{"a":5,"b":"no","c":"y","z":9}')).toEqual({ a: 5, b: true, c: 'y' });
    expect(linkedKnobs(d, 'not json')).toEqual(d);
    expect(linkedKnobs(d, null)).toEqual(d);
  });
});
