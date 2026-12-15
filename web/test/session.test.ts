import { describe, expect, it } from 'vitest';
import { build, defaultParams } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { Session } from '../src/game/session';
import type { World } from '../src/sim/world';

function fresh(key = 'haul', stock = 30) {
  const rules = defaultRules();
  const b = build(key, defaultConfig(), { ...defaultParams(), startStock: stock }, rules);
  return new Session(b.world, b.game, new Game(rules), { interval: 60, maxSnapshots: 400 });
}

function sig(w: World): string {
  return w.bodies.map((b) => `${b.id}:${b.x}:${b.y}:${b.vx}:${b.vy}:${b.fuel}`).join('|');
}

const burn = (step: number, dv = 6) => ({ kind: 'burn' as const, ship: 100, step, dx: 0.6, dy: 0.8, dv, accel: 10 });

describe('session', () => {
  it('rewind then replay is bit-identical', () => {
    const a = fresh();
    a.commitAction({ kind: 'teach', ship: 100 });
    a.advance(50);
    a.commitInput(burn(100));
    a.advance(550);
    const ref = sig(a.world);
    a.rewindTo(130);
    expect(a.world.step).toBe(130);
    a.advance(470);
    expect(sig(a.world)).toBe(ref);
    a.rewindTo(0);
    a.advance(600);
    expect(sig(a.world)).toBe(ref);
  });

  it('undo removes the last burn exactly', () => {
    const a = fresh();
    a.advance(100);
    const b = fresh();
    b.advance(100);
    b.commitInput(burn(110));
    b.advance(300);
    expect(b.undo()).toBe(true);
    expect(b.world.step).toBe(110);
    b.advance(290);
    a.advance(300);
    expect(sig(b.world)).toBe(sig(a.world));
  });

  it('committing after a rewind drops the abandoned future', () => {
    const a = fresh();
    a.advance(10);
    a.commitInput(burn(20));
    a.advance(200);
    a.commitInput(burn(220, 3));
    a.advance(100);
    a.rewindTo(150);
    a.commitInput(burn(160, 2));
    expect(a.log.length).toBe(2);
    expect(a.log.some((e) => e.step === 220)).toBe(false);
    a.advance(200);
    const b = fresh();
    b.advance(10);
    b.commitInput(burn(20));
    b.advance(140);
    b.commitInput(burn(160, 2));
    b.advance(200);
    expect(sig(a.world)).toBe(sig(b.world));
  });

  it('building a robot spawns it docked at the depot, deterministically', () => {
    const a = fresh('haul', 100);
    a.commitAction({ kind: 'build', depot: 3 });
    a.advance(240);
    expect(a.world.ships.length).toBe(2);
    const s = a.world.body(101)!;
    expect(s.attach?.host).toBe(3);
    expect(a.game.stock).toBeCloseTo(60, 6);
    const ref = sig(a.world);
    a.rewindTo(0);
    expect(a.world.ships.length).toBe(1);
    a.advance(240);
    expect(sig(a.world)).toBe(ref);
  });
});
