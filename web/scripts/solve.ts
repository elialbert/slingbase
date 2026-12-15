// Search single-burn transfers (near prograde) from the docked ship to a target body.
import { build, defaultParams } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { defaultRules } from '../src/game/rules';
import { predict } from '../src/sim/predict';

const target = Number(process.argv[2] ?? 6);
const scen = process.argv[3] ?? 'haul';
const b = build(scen, defaultConfig(), defaultParams(), defaultRules());
const w0 = b.world;
const ship = b.game.ships[0].id;
const t0 = Date.now();
let best: { wait: number; ang: number; dv: number; cost: number; t: number } | null = null;
let near = Infinity;
for (let wait = 0; wait <= 60 * 120; wait += 60) {
  const w = w0.clone();
  w.advance(wait);
  const s = w.body(ship)!;
  const pro = Math.atan2(s.vy, s.vx);
  for (let da = -30; da <= 30; da += 6) {
    for (let dv = 3; dv <= 9; dv += 0.5) {
      const r = pro + (da * Math.PI) / 180;
      const p = predict(w, [
        { kind: 'target', ship, step: w.step, target },
        { kind: 'burn', ship, step: w.step, dx: Math.cos(r), dy: Math.sin(r), dv, accel: 10 },
      ], 70 * 120, 30, [ship, target]);
      const d = p.events.find((e) => e.type === 'docked' && e.ship === ship);
      const a = p.tracks.get(ship)!, t = p.tracks.get(target)!;
      for (let k = 0; k < p.steps.length; k++) near = Math.min(near, Math.hypot(a[2 * k] - t[2 * k], a[2 * k + 1] - t[2 * k + 1]));
      if (d && d.type === 'docked') {
        if (!best || dv + d.cost < best.dv + best.cost) best = { wait: wait / 120, ang: da, dv, cost: d.cost, t: (d.step - w.step) / 120 };
      }
    }
  }
}
console.log('best', JSON.stringify(best), 'nearest sample', near.toFixed(2), 'secs', (Date.now() - t0) / 1000);
