import { describe, expect, it } from 'vitest';
import { build, defaultParams } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { Session } from '../src/game/session';
import { AttachMode } from '../src/sim/world';

function session(key: string) {
  const rules = defaultRules();
  const b = build(key, defaultConfig(), defaultParams(), rules);
  return new Session(b.world, b.game, new Game(rules));
}

function burnPrograde(s: Session, ship: number, dv: number, turn = 0) {
  const h = s.world.body(s.world.body(ship)!.attach!.host)!;
  const r = Math.atan2(h.vy, h.vx) + turn;
  s.commitInput({ kind: 'burn', ship, step: s.world.step, dx: Math.cos(r), dy: Math.sin(r), dv, accel: 10 });
}

describe('puzzles and departures', () => {
  it('a launch too weak to leave Tide falls back and crashes (no tunnelling through the point mass)', () => {
    const s = session('p-escape');
    s.advance(720);
    burnPrograde(s, 100, 4, (40 * Math.PI) / 180);
    s.advance(120 * 30);
    const b = s.world.body(100)!;
    expect(b.attach?.mode).toBe(AttachMode.Crash);
    expect(b.attach?.host).toBe(3);
    expect(s.game.doneStep).toBe(-1);
  });

  it('escape puzzle: the searched line (wait 80 s, 9 prograde) solves for gold', () => {
    const s = session('p-escape');
    s.advance(9600);
    burnPrograde(s, 100, 9);
    for (let i = 0; i < 400 && s.game.doneStep < 0; i++) s.advance(120);
    expect(s.game.doneStep).toBeGreaterThan(0);
    expect(s.game.score).toBeCloseTo(9, 6);
    expect(s.game.score).toBeLessThanOrEqual(s.game.puzzle!.medals[0]);
  });

  it('demo company delivers ore on its own', () => {
    const s = session('demo');
    s.advance(120 * 300);
    expect(s.game.delivered).toBeGreaterThanOrEqual(60);
    expect(s.game.ships.every((x) => x.auto)).toBe(true);
  }, 60_000);
});
