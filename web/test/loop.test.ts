import { execFileSync } from 'node:child_process';
import { describe, expect, it } from 'vitest';

// The whole logistics loop, headless: teach Tide→trojan and back (found by
// search + Newton corrections, as a player would fly it), then autopilot must
// reach the First haul goal on its own. See scripts/loop.ts.
describe('logistics loop', () => {
  it('autopilot repeats taught routes until the goal', () => {
    const out = execFileSync('npx', ['tsx', 'scripts/loop.ts'], { encoding: 'utf8', timeout: 120_000 });
    expect(out).toContain('Route learned');
    expect(out).toMatch(/note goal Goal reached/);
  }, 130_000);

  // The case that used to miss: a route taught with three burns (launch, a
  // second push 3 s later, a mid-course fix). The launch adjustment fits the
  // whole route to each window's sky before leaving, and corrections wait
  // until the taught burns are done, so every trip docks and no window is
  // passed up. PLANS pins the teaching flights the search finds (saves ~100 s).
  it('autopilot flies a three-burn route Tide→Dune trip after trip', () => {
    const out = execFileSync('npx', ['tsx', 'scripts/loop.ts', '4'], {
      encoding: 'utf8',
      timeout: 120_000,
      env: { ...process.env, SPLIT: '1', PLANS: '[{"wait":960,"dir":1,"dv":10,"cost":0},{"wait":2040,"dir":-1,"dv":5,"cost":0}]' },
    });
    expect(out).toContain('taught legs 3,1');
    expect(out).toMatch(/note goal Goal reached/);
    expect(out).not.toMatch(/missed the target|skipped a window/);
    // 12 game minutes: 8 round trips (the old autopilot managed 7, paying ~1.3 Δv a trip in fixes).
    const trips = Number(/trips (\d+)/.exec(out)?.[1]);
    expect(trips).toBeGreaterThanOrEqual(8);
    // The card's "launch window in ~…" countdown, read 5–60 s ahead: the
    // alignment time is exact (planets run forward), but the robot launches
    // where the nudge works best inside the ±25° scan, up to ~11 s either side.
    const err = Number(/launch eta worst error ([\d.]+)/.exec(out)?.[1]);
    expect(err).toBeLessThan(15);
    // The card's phase dial: while a robot waits, the alignment offset runs the
    // way the dial's drift says (its wake), and an open window sits in the band.
    const dial = /dial seen (\d+) wrong-way (\d+)/.exec(out);
    expect(Number(dial?.[1])).toBeGreaterThan(100);
    expect(Number(dial?.[2])).toBe(0);
  }, 130_000);
});
