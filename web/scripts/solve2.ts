// Finds a hand-flyable transfer: one prograde burn, then up to two Newton
// course corrections (Game.correction), as a player could do with small drags.
import { build, defaultParams } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { predict } from '../src/sim/predict';

const target = Number(process.argv[2] ?? 6);
const scen = process.argv[3] ?? 'haul';
const rules = defaultRules();
const b = build(scen, defaultConfig(), defaultParams(), rules);
const game = new Game(rules);
const ship = b.game.ships[0].id;
const t0 = Date.now();
const results: string[] = [];
for (let wait = 0; wait <= 55 * 120; wait += 120) {
  for (const dv of [5, 6, 7, 8, 9, 10]) {
    const w = b.world.clone();
    w.advance(wait);
    const s = w.body(ship)!;
    const h = w.body(s.attach!.host)!;
    const vx = s.vx - 0, vy = s.vy - 0;
    const l = Math.hypot(vx, vy);
    w.schedule({ kind: 'target', ship, step: w.step, target });
    w.schedule({ kind: 'burn', ship, step: w.step, dx: vx / l, dy: vy / l, dv, accel: 10 });
    void h;
    // Coarse check: closest approach on the uncorrected path.
    const p = predict(w, [], 60 * 120, 20, [ship, target]);
    const a = p.tracks.get(ship)!, t = p.tracks.get(target)!;
    let near = Infinity, kn = 0;
    for (let k = 30; k < p.steps.length; k++) { const d = Math.hypot(a[2 * k] - t[2 * k], a[2 * k + 1] - t[2 * k + 1]); if (d < near) { near = d; kn = k; } }
    if (process.env.V) console.log(wait / 120, dv, near.toFixed(1), ((p.steps[kn] - w.step) / 120).toFixed(1));
    if (near > 40) continue;
    const tca = p.steps[kn] - w.step;
    let spent = 0;
    for (const f of [0.35, 0.7]) {
      w.advance(Math.round(tca * f) - (w.step - wait));
      if (w.body(ship)!.attach) break;
      const fix = game.correction(w, ship, target, tca + 1200 - (w.step - wait), 6 - spent);
      if (fix) { spent += fix.dv; w.schedule(fix); }
    }
    const q = predict(w, [], tca + 1200, 20, [ship, target]);
    const d = q.events.find((e) => e.type === 'docked' && e.ship === ship);
    if (d && d.type === 'docked') results.push(`wait ${(wait / 120).toFixed(0)}s dv ${dv} near0 ${near.toFixed(1)} fix ${spent.toFixed(2)} dockcost ${d.cost.toFixed(2)} t ${((d.step - wait) / 120).toFixed(1)}s total ${(dv + spent + d.cost).toFixed(2)}`);
  }
}
results.sort((x, y) => Number(x.split('total ')[1]) - Number(y.split('total ')[1]));
console.log(results.slice(0, 8).join('\n') || 'none', '\nsecs', (Date.now() - t0) / 1000);
