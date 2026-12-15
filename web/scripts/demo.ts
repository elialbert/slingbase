// Runs the "Running company" demo headlessly and reports what the robots achieve.
// Usage: npx tsx scripts/demo.ts [minutes]
import { build, defaultParams } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { Session } from '../src/game/session';

const mins = Number(process.argv[2] ?? 20);
const rules = defaultRules();
if (process.env.LM) rules.launchMiss = Number(process.env.LM);
if (process.env.CB) rules.correctionBudget = Number(process.env.CB);
const b = build('demo', defaultConfig(), defaultParams(), rules);
const S = new Session(b.world, b.game, new Game(rules));
const t0 = Date.now();
let worst = 0;
for (let i = 0; i < mins * 60; i++) {
  const t = performance.now();
  S.advance(120);
  worst = Math.max(worst, performance.now() - t);
  for (const n of S.game.notes) if (n.text) console.log(`[${(n.step / 120).toFixed(0)}s]`, n.text);
  S.game.notes.length = 0;
}
console.log('delivered', S.game.delivered.toFixed(0), 'stock', S.game.stock.toFixed(0), 'trips', S.game.ships.map((s) => s.trips).join(','),
  'fuel', S.game.ships.map((s) => S.world.body(s.id)!.fuel.toFixed(0)).join(','), 'wall', (Date.now() - t0) / 1000, 's; worst 1 game-second', worst.toFixed(0), 'ms');
