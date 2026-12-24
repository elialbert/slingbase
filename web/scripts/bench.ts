// Performance bench (docs/performance-plan.md, Phase 0): the hand-flown arcade
// loop from test/arcade.test.ts, then N game minutes with the robots it builds.
// Prints µs per engine step, prediction cost per horizon, the worst game steps
// and planner time per call. Run from web/:  npx tsx scripts/bench.ts [minutes]
// Desktop numbers; a phone is roughly 4× slower.

import { arcade, arcadeConfig, arcadeRules } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { Session } from '../src/game/session';
import { predict } from '../src/sim/predict';
import { Forecast } from '../src/sim/forecast';
import type { SimEvent } from '../src/sim/world';

const minutes = Number(process.argv[2] ?? 5);
const PILOT = 100, TIDE = 3;

const rules = arcadeRules(defaultRules());
rules.accel = 40;
const b = arcade(arcadeConfig(defaultConfig()), rules);
const game = new Game(rules);
// Planner timing: wrap the autopilot's search functions.
const stats: Record<string, number[]> = {};
const G = game as unknown as Record<string, (...a: unknown[]) => unknown>;
for (const name of ['alignmentAfter', 'finish', 'work', 'laneOdds', 'inTrouble']) {
  const f = G[name];
  if (typeof f !== 'function') continue;
  G[name] = function (this: unknown, ...a: unknown[]) {
    const t = performance.now();
    const r = f.apply(this, a);
    (stats[name] ??= []).push(performance.now() - t);
    return r;
  };
}
const S = new Session(b.world, b.game, game);
const evs: SimEvent[] = [];
S.commitInput({ kind: 'burn', ship: PILOT, step: 60, dx: 0.9778630453949106, dy: -0.2092459424958849, dv: 4, accel: 40 });
S.advance(1727, evs);
S.commitInput({ kind: 'burn', ship: PILOT, step: 1727, dx: -0.9525440067931732, dy: 0.3044009118291323, dv: 13, accel: 40 });
while (S.world.body(PILOT)!.attach?.host !== TIDE && S.world.step < 1727 + 120 * 60) S.advance(1, evs);
const w0 = S.world;
console.log(`bodies ${w0.bodies.length}, massive ${w0.massive.length}, at step ${w0.step}`);

// Bare engine step: a reduced world (massive bodies + ships), as predictions use.
const sink: SimEvent[] = [];
const bare = (w: ReturnType<typeof w0.clone>, n: number) => {
  const t = performance.now();
  for (let i = 0; i < n; i++) { w.stepOnce(sink); sink.length = 0; }
  return ((performance.now() - t) / n) * 1000;
};
bare(w0.reduced([PILOT]), 2000); // warm up
const out: Record<string, number> = {};
out.stepUs = bare(w0.reduced([PILOT]), 12000);
console.log(`engine step (${w0.massive.length} massive + pilot): ${out.stepUs.toFixed(2)} µs`);
for (const sec of [36, 100]) {
  const t = performance.now();
  predict(w0, [], 120 * sec, 4, [PILOT], true);
  out[`predict${sec}Ms`] = performance.now() - t;
  console.log(`predict ${sec} s (every 4, all massive tracked): ${out[`predict${sec}Ms`].toFixed(1)} ms`);
}
// A followed coast path: steps per 60 fps frame once filled.
{
  const C = S.world.clone();
  const f = new Forecast(C, [], 4, [PILOT], true);
  f.extend(C.step + 120 * 100);
  const t = performance.now();
  for (let i = 0; i < 600; i++) { C.advance(2); f.dropBefore(C.step); f.extend(C.step + 120 * 100); }
  out.followFrameUs = ((performance.now() - t) / 600) * 1000;
  console.log(`followed coast path, per 60 fps frame: ${out.followFrameUs.toFixed(1)} µs`);
}

// The game: real steps with rules and robots, two steps per 60 fps frame. Between frames the app
// gives robot plans (Rules.planLatency) WORK_MS of work; a plan not done by its step is finished
// inside the step ('finish' above includes those and the instant ones).
const WORK_MS = Number(process.env.WORK_MS ?? 3);
for (const k in stats) stats[k] = [];
const times: number[] = [];
const N = Math.round(120 * 60 * minutes);
const t0 = performance.now();
let maxShips = 0;
const frames: number[] = [];
let frameMs = 0;
for (let i = 0; i < N; i++) {
  const a = performance.now();
  S.advance(1, evs);
  const d = performance.now() - a;
  times.push(d);
  frameMs += d;
  if (i % 2 === 1) {
    const c = performance.now();
    if (WORK_MS > 0) game.work(S.game, WORK_MS);
    frames.push(frameMs + performance.now() - c);
    frameMs = 0;
  }
  maxShips = Math.max(maxShips, S.game.ships.length);
}
const tot = performance.now() - t0;
const sorted = times.slice().sort((x, y) => y - x);
out.gameUsPerStep = (tot / N) * 1000;
out.worstStepMs = sorted[0];
out.stepsOver4ms = sorted.filter((x) => x > 4).length;
console.log(`${minutes} game min: ${tot.toFixed(0)} ms, ${out.gameUsPerStep.toFixed(1)} µs/step mean, ships ${S.game.ships.length} (max ${maxShips})`);
console.log(`worst steps ms: ${sorted.slice(0, 8).map((x) => x.toFixed(1)).join(' ')}; steps over 4 ms: ${out.stepsOver4ms}`);
const fs = frames.slice().sort((x, y) => y - x);
out.worstFrameMs = fs[0];
out.framesOver8ms = fs.filter((x) => x > 8).length;
console.log(`frames (2 steps + plan work ≤ ${WORK_MS} ms): worst ${fs.slice(0, 5).map((x) => x.toFixed(1)).join(' ')}; over 8 ms: ${out.framesOver8ms} of ${fs.length}`);
for (const [k, v] of Object.entries(stats)) {
  if (!v.length) continue;
  v.sort((x, y) => y - x);
  const sum = v.reduce((x, y) => x + y, 0);
  console.log(`  ${k.padEnd(15)} calls ${String(v.length).padStart(5)}  total ${sum.toFixed(0).padStart(6)} ms  max ${v[0].toFixed(1)} ms`);
}
let flown = 0, docked = 0, crashed = 0;
for (const e of evs) {
  if (e.type === 'docked' && e.ship !== PILOT) docked++;
  if (e.type === 'collision' && e.body >= 100 && e.body !== PILOT) crashed++;
}
for (const s of S.game.ships) flown += s.trips ?? 0;
console.log(`robot trips ${flown}, robot dockings ${docked}, robot crashes ${crashed}`);
console.log('JSON ' + JSON.stringify(out));
