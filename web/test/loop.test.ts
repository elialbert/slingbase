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
});
