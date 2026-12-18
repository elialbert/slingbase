// Plays the whole logistics loop headlessly: fly Tide→trojan and save it as a
// route, mine, fly trojan→Tide and save it (found by search + Newton corrections), autopilot, and reports
// what the robot achieves on its own. Usage: npx tsx scripts/loop.ts [trojanId]
import { build, defaultParams } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { Session } from '../src/game/session';
import { predict } from '../src/sim/predict';
import type { World } from '../src/sim/world';

const T = Number(process.argv[2] ?? 1001);
const rules = defaultRules();
const b = build('haul', defaultConfig(), defaultParams(), rules);
const game = new Game(rules);
const S = new Session(b.world, b.game, game);
const SHIP = 100, HOME = 3;
const log = (...a: unknown[]) => console.log(`[${(S.step / 120).toFixed(1)}s]`, ...a);

/** Finds a burn now-or-later (wait ≤ 60 s) to `target` that docks after ≤2 corrections. Returns the plan. */
function plan(target: number) {
  let best: { wait: number; dir: number; dv: number; cost: number } | null = null;
  for (let wait = 0; wait <= 60 * 120; wait += 120) {
    for (const dir of [1, -1]) for (const dv of [3, 4, 5, 6, 7, 8, 9, 10]) {
      const w = S.world.reduced([SHIP, target]); // rocks are massless: the ship and target evolve as in the full world
      w.advance(wait);
      const s = w.body(SHIP)!;
      const h = w.body(s.attach!.host)!;
      // prograde of the host around the Sun (velocity direction)
      const l = Math.hypot(h.vx, h.vy);
      w.schedule({ kind: 'target', ship: SHIP, step: w.step, target });
      const split = process.env.SPLIT && target !== HOME ? 0.6 : 1;
      w.schedule({ kind: 'burn', ship: SHIP, step: w.step, dx: dir * h.vx / l, dy: dir * h.vy / l, dv: dv * split, accel: 10 });
      if (split < 1) w.schedule({ kind: 'burn', ship: SHIP, step: w.step + 360, dx: dir * h.vx / l, dy: dir * h.vy / l, dv: dv * (1 - split), accel: 10 });
      const r = fly(w, target, wait);
      if (r !== null && (!best || dv + r < best.dv + best.cost)) best = { wait, dir, dv, cost: r };
    }
  }
  return best;
}
/** Coast with up to two corrections; returns spent+dock cost or null. */
function fly(w: World, target: number, t0: number): number | null {
  const p = predict(w, [], 70 * 120, 20, [SHIP, target]);
  const a = p.tracks.get(SHIP)!, t = p.tracks.get(target)!;
  let near = Infinity, kn = 0;
  for (let k = 30; k < p.steps.length; k++) { const d = Math.hypot(a[2 * k] - t[2 * k], a[2 * k + 1] - t[2 * k + 1]); if (d < near) { near = d; kn = k; } }
  if (near > 40) return null;
  const tca = p.steps[kn] - w.step;
  let spent = 0;
  for (const f of [0.35, 0.7]) {
    w.advance(Math.round(tca * f) - (w.step - t0));
    if (w.body(SHIP)!.attach) break;
    const fix = game.correction(w, SHIP, target, tca + 1200, 6 - spent);
    if (fix) { spent += fix.dv; w.schedule(fix); }
  }
  const q = predict(w, [], tca + 1200, 20, [SHIP, target]);
  const d = q.events.find((e) => e.type === 'docked' && e.ship === SHIP);
  return d && d.type === 'docked' ? spent + d.cost : null;
}
function execute(target: number) {
  // PLANS='[out, back]' (JSON plans as logged): skip the search (tests).
  const given = process.env.PLANS ? JSON.parse(process.env.PLANS)[target === HOME ? 1 : 0] : null;
  const p = given ?? plan(target);
  if (!p) { log('no plan to', target); process.exit(1); }
  log('plan', JSON.stringify(p));
  S.advance(p.wait);
  const h = S.world.body(S.world.body(SHIP)!.attach!.host)!;
  const l = Math.hypot(h.vx, h.vy);
  S.commitInput({ kind: 'target', ship: SHIP, step: S.step, target });
  // SPLIT=1: teach the outbound launch as two burns (60% now, 40% 3 s later,
  // same direction), like a player feeling their way out: a multi-burn route.
  const split = process.env.SPLIT && target !== HOME ? 0.6 : 1;
  S.commitInput({ kind: 'burn', ship: SHIP, step: S.step, dx: p.dir * h.vx / l, dy: p.dir * h.vy / l, dv: p.dv * split, accel: 10 });
  S.advance(1);
  if (split < 1) {
    S.advance(359);
    S.commitInput({ kind: 'burn', ship: SHIP, step: S.step, dx: p.dir * h.vx / l, dy: p.dir * h.vy / l, dv: p.dv * (1 - split), accel: 10 });
    S.advance(1);
  }
  const pr = predict(S.world, [], 70 * 120, 20, [SHIP, target]);
  const a = pr.tracks.get(SHIP)!, t = pr.tracks.get(target)!;
  let near = Infinity, kn = 0;
  for (let k = 30; k < pr.steps.length; k++) { const d = Math.hypot(a[2 * k] - t[2 * k], a[2 * k + 1] - t[2 * k + 1]); if (d < near) { near = d; kn = k; } }
  const tca = pr.steps[kn] - S.step, t0 = S.step;
  let spent = 0;
  for (const f of [0.35, 0.7]) {
    S.advance(Math.max(0, Math.round(tca * f) - (S.step - t0)));
    if (S.world.body(SHIP)!.attach) break;
    const fix = game.correction(S.world, SHIP, target, tca + 1200, 6 - spent);
    if (fix) { spent += fix.dv; S.commitInput(fix); }
  }
  for (let i = 0; i < 120 * 60 && !S.world.body(SHIP)!.attach; i++) S.advance(1);
  // Every hand-flown trip is recorded; save this one as a route.
  S.commitAction({ kind: 'saveTrip', ship: SHIP });
  S.advance(1);
  const s = S.world.body(SHIP)!;
  log('arrived', JSON.stringify(s.attach), 'fuel', s.fuel.toFixed(1), 'routes', S.game.routes.length, 'notes', S.game.notes.map((n) => n.text).join(' | '));
  S.game.notes.length = 0;
}

const origOn0 = game.onPlayerInput.bind(game);
game.onPlayerInput = (g, w, i) => { if (process.env.V && i.kind === 'burn') log('player burn', JSON.stringify(i), 'shipv', w.body(SHIP)!.vx.toFixed(3), w.body(SHIP)!.vy.toFixed(3)); origOn0(g, w, i); };
execute(T);
while (game.ship(S.game, SHIP)!.cargo < rules.cargoCap - 1e-6) S.advance(60);
log('cargo full');
execute(HOME);
S.advance(120 * 4);
log('cash', S.game.cash.toFixed(1), 'delivered', S.game.delivered.toFixed(1), 'orders', JSON.stringify(game.ship(S.game, SHIP)!.orders));
if (process.env.V) for (const r of S.game.routes) log('route', JSON.stringify(r));
const origPre = game.preStep.bind(game);
game.preStep = (g, w) => { const o = origPre(g, w); for (const i of o) if (process.env.V && i.kind === 'burn') log('robot burn', JSON.stringify(i), 'shipv', w.body(SHIP)!.vx.toFixed(3), w.body(SHIP)!.vy.toFixed(3)); return o; };
const origOn = game.onPlayerInput.bind(game);
const prof: Record<string, [number, number]> = {};
for (const m of ['simulateRoute', 'correction'] as const) {
  const f = (game as any)[m].bind(game);
  (game as any)[m] = (...a: unknown[]) => { const t = performance.now(); const r = f(...a); const p = (prof[m] ??= [0, 0]); p[0]++; p[1] += performance.now() - t; return r; };
}
log('taught legs', S.game.routes.map((r) => r.legs.length).join(','));
if (process.env.DUMP) { console.log('ROUTES', JSON.stringify(S.game.routes)); process.exit(0); }
S.commitAction({ kind: 'auto', ship: SHIP, on: true });
const t0 = Date.now();
let lastNote = 0;
let wasFly: unknown = null;
// Countdown check: the card's launch ETA, taken 5–60 s before each launch, vs when it launched.
let eta: number[] = [], etaErr = 0, flying = false;
// Phase dial check: second to second, the alignment offset moves the way the
// dial's drift says, and an open window is inside the drawn band.
let dialPrev = NaN, dialWrong = 0, dialSeen = 0;
for (let k = 0; k < 120 * 60 * 12; k += 120) {
  S.advance(120);
  const sh = game.ship(S.game, SHIP)!;
  const nl = game.nextLaunch(S.game, S.world, sh);
  if (nl && !nl.open && nl.window >= 5 && nl.window <= 60) eta.push(S.step + nl.window * 120);
  if (nl && Number.isFinite(nl.ready)) {
    const d = nl.err - dialPrev;
    if (Number.isFinite(d) && Math.abs(d) < 1) { dialSeen++; if (d * nl.drift < 0) dialWrong++; }
    if (nl.open && Math.abs(nl.err) > nl.scan) dialWrong++;
    dialPrev = nl.err;
  } else dialPrev = NaN;
  if (sh.fly && !flying) { for (const e of eta) etaErr = Math.max(etaErr, Math.abs(e - sh.fly.launch) / 120); eta = []; }
  flying = !!sh.fly;
  if (sh.fly && process.env.V) {
    const r = S.game.routes.find((x) => x.id === sh.fly!.route)!;
    const pr = predict(S.world, [], 70 * 120, 20, [SHIP, r.to]);
    const a = pr.tracks.get(SHIP)!, t = pr.tracks.get(r.to)!;
    let near = Infinity;
    for (let q = 0; q < pr.steps.length; q++) near = Math.min(near, Math.hypot(a[2 * q] - t[2 * q], a[2 * q + 1] - t[2 * q + 1]));
    const dock = pr.events.some((e) => e.type === 'docked');
    log('fly', JSON.stringify(sh.fly), 'near', near.toFixed(2), dock ? 'DOCK' : '', 'fuel', S.world.body(SHIP)!.fuel.toFixed(2), 'tgt', S.world.body(SHIP)!.target);
  }
  if (process.env.CMP && sh.fly && !wasFly) {
    const r = S.game.routes.find((x) => x.id === sh.fly!.route)!;
    // replay sim from launch step using a world rewound to launch
    const S2 = S; void S2;
    log('launch at', sh.fly.launch / 120);
  }
  if (process.env.CMP && sh.fly) { const a = S.world.body(SHIP)!, t = S.world.body(1001)!; log('real d', Math.hypot(a.x - t.x, a.y - t.y).toFixed(1), 'r', Math.hypot(a.x, a.y).toFixed(1)); }
  wasFly = sh.fly;
  if (process.env.V && sh.fly && sh.fly.leg === 1 && S.step + 120 > sh.fly.launch + 2311) {
    const r = S.game.routes.find((x) => x.id === sh.fly!.route)!;
    const w = S.world.clone();
    w.advance(sh.fly.launch + 2311 - w.step);
    const b2 = w.body(SHIP)!;
    for (const withLeg of [false, true]) {
      const ww = w.clone();
      const ex: any[] = [];
      if (withLeg) { const st = ww.body(SHIP)!; const f = (await import('../src/game/rules')).localFrame(ww, st); const L = r.legs[1]; const dvx = L.pro * f.px + L.rad * f.rx, dvy = L.pro * f.py + L.rad * f.ry, d = Math.hypot(dvx, dvy); ex.push({ kind: 'burn', ship: SHIP, step: ww.step, dx: dvx / d, dy: dvy / d, dv: d, accel: 10 }); }
      const pr = predict(ww, ex, 6601 - 2311 + 600, 20, [SHIP, r.to]);
      const a = pr.tracks.get(SHIP)!, t = pr.tracks.get(r.to)!;
      let near = Infinity, kk = 0;
      for (let q = 0; q < pr.steps.length; q++) { const d = Math.hypot(a[2 * q] - t[2 * q], a[2 * q + 1] - t[2 * q + 1]); if (d < near) { near = d; kk = q; } }
      log('withLeg', withLeg, 'near', near.toFixed(2), 'at', ((pr.steps[kk] - sh.fly.launch) / 120).toFixed(1), 's after launch; docked', pr.events.some((e) => e.type === 'docked'), 'v', b2.vx.toFixed(2), b2.vy.toFixed(2));
    }
  }
  for (const n of S.game.notes.slice(lastNote)) { const bb = S.world.body(SHIP)!; const sh2 = game.ship(S.game, SHIP)!; log('note', n.kind, n.text, 'at', bb.attach?.host, 'cargo', sh2.cargo.toFixed(1), 'fuel', bb.fuel.toFixed(1), 'cash', S.game.cash.toFixed(1)); }
  S.game.notes.length = 0;
}
const sh = game.ship(S.game, SHIP)!;
log('launch eta worst error', etaErr.toFixed(1), 's');
log('dial seen', dialSeen, 'wrong-way', dialWrong);
console.log(JSON.stringify(prof)); log('after 12 min autopilot: delivered', S.game.delivered.toFixed(1), 'cash', S.game.cash.toFixed(1), 'trips', sh.trips, 'fuel', S.world.body(SHIP)!.fuel.toFixed(1), 'wall', (Date.now() - t0) / 1000, 's');
