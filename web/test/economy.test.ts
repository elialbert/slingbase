import { describe, expect, it } from 'vitest';
import { build, defaultParams, MARKETS } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { AttachMode } from '../src/sim/world';

const SHIP = 100;
const TIDE = 3, ATLAS = 5, MOON = 6, PELL = 8, DUNE = 4;

/** First haul with Ada moved to dock at `host`, carrying `cargo` and `fuel`. */
function docked(host: number, cargo: number, fuel: number, key = 'haul') {
  const rules = defaultRules();
  const b = build(key, defaultConfig(), defaultParams(), rules);
  const s = b.world.body(SHIP)!, h = b.world.body(host)!;
  s.attach = { host, mode: AttachMode.Dock, step: b.world.step, ox: h.radius * 1.6, oy: 0 };
  s.x = h.x + h.radius * 1.6; s.y = h.y; s.vx = h.vx; s.vy = h.vy; s.fuel = fuel;
  const game = new Game(rules);
  game.ship(b.game, SHIP)!.cargo = cargo;
  return { w: b.world, g: b.game, game, rules };
}

describe('money', () => {
  it('only inhabited planets buy ore; the moon makes Atlas pay least', () => {
    const bodies = MARKETS.map((m) => m.body);
    expect(bodies).toEqual([2, 3, 5, 7]);
    for (const mine of [DUNE, MOON, PELL]) expect(bodies).not.toContain(mine);
    const price = (id: number) => MARKETS.find((m) => m.body === id)!.price;
    for (const m of MARKETS) if (m.body !== ATLAS) expect(price(ATLAS)).toBeLessThan(m.price);
  });

  it('a robot docked at a market sells its whole cargo at that price in one step', () => {
    for (const [host, price] of [[TIDE, 10], [ATLAS, 6]]) {
      const { w, g, game } = docked(host, 20, defaultRules().tank);
      const cash0 = g.cash;
      game.postStep(g, w, [], 0);
      expect(game.ship(g, SHIP)!.cargo).toBe(0);
      expect(g.cash - cash0).toBeCloseTo(20 * price, 9);
      expect(g.earned).toBeCloseTo(20 * price, 9);
      expect(g.delivered).toBeCloseTo(20, 9);
    }
  });

  it('an uninhabited body with ore is mined, never paid for', () => {
    const { w, g, game } = docked(MOON, 0, 60);
    const cash0 = g.cash;
    for (let i = 0; i < 120; i++) game.postStep(g, w, [], 0);
    expect(game.ship(g, SHIP)!.cargo).toBeGreaterThan(0);
    expect(g.cash).toBe(cash0);
    expect(g.earned).toBe(0);
  });

  it('refuelling at a market costs fuelPrice per Δv, and stops when the cash runs out', () => {
    const { w, g, game, rules } = docked(TIDE, 0, 10);
    const out = game.postStep(g, w, [], 0);
    const fuel = out.find((i) => i.kind === 'fuel');
    expect(fuel).toBeDefined();
    const got = rules.refuelRate * w.config.dt;
    expect(fuel!.kind === 'fuel' && fuel!.fuel).toBeCloseTo(10 + got, 9);
    expect(g.cash).toBeCloseTo(defaultParams().startCash - got * rules.fuelPrice, 9);

    g.cash = 0.003;
    const broke = game.postStep(g, w, [], 0).find((i) => i.kind === 'fuel');
    expect(broke!.kind === 'fuel' && broke!.fuel).toBeCloseTo(10 + 0.003 / rules.fuelPrice, 9);
    expect(g.cash).toBe(0);
    expect(game.postStep(g, w, [], 0).some((i) => i.kind === 'fuel')).toBe(false);
  });

  it('the haul goal is dollars earned', () => {
    const { w, g, game } = docked(TIDE, 20, 60);
    g.goal = { earn: 150, time: 0 };
    game.postStep(g, w, [], 0);
    expect(g.doneStep).toBe(w.step);
  });

  it('puzzles have no markets', () => {
    const { w, g, game } = docked(TIDE, 20, 5, 'p-pell');
    expect(g.markets).toEqual([]);
    expect(game.postStep(g, w, [], 0).some((i) => i.kind === 'fuel')).toBe(false);
    expect(g.cash).toBe(0);
  });
});
