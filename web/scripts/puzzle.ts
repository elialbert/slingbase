// Calibrates puzzle medals: best single-burn (+ up to 2 Newton corrections) solution found by search.
// Usage: npx tsx scripts/puzzle.ts p-pell|p-escape [target]
import { build, defaultParams, PUZZLES } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { predict } from '../src/sim/predict';

const key = process.argv[2] ?? 'p-escape';
const P = PUZZLES[key];
const rules = defaultRules();
const b = build(key, defaultConfig(), defaultParams(), rules);
const game = new Game(rules);
// START=<rock id>: begin docked at that body instead of Tide (to price tour hops).
if (process.env.START) {
  const h = b.world.body(Number(process.env.START))!, sh = b.world.body(100)!;
  sh.x = h.x + 1; sh.y = h.y; sh.vx = h.vx; sh.vy = h.vy;
  sh.attach = { ...sh.attach!, host: h.id, ox: 1, oy: 0 };
}
const SHIP = 100;
const t0 = Date.now();
let best: { wait: number; ang: number; dv: number; total: number } | null = null;
const target = Number(process.argv[3] ?? P.targets[0] ?? -1);
for (let wait = 0; wait <= 100 * 120; wait += 240) {
  const w0 = b.world.clone();
  w0.advance(wait);
  const s = w0.body(SHIP)!;
  const h = w0.body(s.attach!.host)!;
  const base = Math.atan2(h.vy, h.vx);
  for (const ang of [-40, -20, 0, 20, 40]) for (let dv = 4; dv <= 22; dv += 1) {
    if (best && dv >= best.total) continue;
    const r = base + (ang * Math.PI) / 180;
    const w = w0.clone();
    if (target >= 0) w.schedule({ kind: 'target', ship: SHIP, step: w.step, target });
    w.schedule({ kind: 'burn', ship: SHIP, step: w.step, dx: Math.cos(r), dy: Math.sin(r), dv, accel: 10 });
    if (P.kind === 'escape') {
      const p = predict(w, [], 300 * 120, 120, [SHIP]);
      const a = p.tracks.get(SHIP)!;
      let ok = false;
      for (let k = 0; k < p.steps.length; k++) if (Math.hypot(a[2 * k], a[2 * k + 1]) > P.radius) { ok = true; break; }
      if (p.events.some((e) => e.type === 'collision')) ok = false;
      if (ok && (!best || dv < best.total)) best = { wait, ang, dv, total: dv };
    } else {
      const p = predict(w, [], 200 * 120, 30, [SHIP, target]);
      const a = p.tracks.get(SHIP)!, t = p.tracks.get(target)!;
      let near = Infinity, kn = 0;
      for (let k = 20; k < p.steps.length; k++) { const d = Math.hypot(a[2 * k] - t[2 * k], a[2 * k + 1] - t[2 * k + 1]); if (d < near) { near = d; kn = k; } }
      if (near > 60) continue;
      const tca = p.steps[kn] - w.step, st = w.step;
      let spent = 0;
      for (const f of [0.3, 0.7]) {
        w.advance(Math.round(tca * f) - (w.step - st));
        if (w.body(SHIP)!.attach) break;
        const fix = game.correction(w, SHIP, target, tca + 1200, 8 - spent);
        if (fix) { spent += fix.dv; w.schedule(fix); }
      }
      const q = predict(w, [], tca + 1200, 30, [SHIP, target]);
      const d = q.events.find((e) => e.type === 'docked' && e.ship === SHIP);
      if (d && d.type === 'docked') {
        const total = dv + spent + d.cost;
        if (!best || total < best.total) { best = { wait, ang, dv, total }; console.log('found', JSON.stringify(best), 'flight', ((d.step - st) / 120).toFixed(0), 's'); }
      }
    }
  }
}
console.log(key, 'best', JSON.stringify(best), 'secs', (Date.now() - t0) / 1000);
