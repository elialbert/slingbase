// The trips preset played without a page: a stand-in player opens rocks (cheapest trip out, cheapest trip home),
// then only the fleet flies. Prints what it brings home, how much of the time robots spend flying, and any
// robot that crashed, was stranded or found no trip.
//
//   npx tsx scripts/fleet-run.ts [minutes=15] [rocks=1002,1003]

import { experimentSettings } from '../src/app/experiments';
import { Game } from '../src/game/rules';
import { build } from '../src/game/scenarios';
import { Session } from '../src/game/session';
import { aim, roughTrip, Sky, startOf, STEPS, tripInputs } from '../src/game/trips';
import type { SimEvent } from '../src/sim/world';

const mins = Number(process.argv[2] ?? 15), rocks = (process.argv[3] ?? '1002,1003').split(',').map(Number);
const S = experimentSettings('trips'), B = build(S.scenario, S.config, S.params, S.rules);
const s = new Session(B.world, B.game, new Game(S.rules));
const me = 100, HOME = 3, evs: SimEvent[] = [];

function fly(to: number, longest: number): void {
  const w = s.world, sky = new Sky(w), st = startOf(w, me)!;
  const cs = [];
  for (let d = 1; d < 45; d += 1.5) for (let f = 10; f <= longest; f += 2) { const c = roughTrip(sky, st, to, w.step + d * STEPS, w.step + (d + f) * STEPS); if (c) cs.push(c); }
  cs.sort((a, b) => a.fuel - b.fuel);
  for (const c of cs) {
    const t = aim(sky, st, to, c.dep, c.arr, S.rules.accel);
    if (!t || t.fuel > w.body(me)!.fuel - 1) continue;
    if (to !== HOME) s.commitAction({ kind: 'load', ship: me, load: t.fuel + 14 }); // enough for a cheap way back
    s.commitAction({ kind: 'course', ship: me, inputs: tripInputs(me, t, S.rules.accel, true) });
    while (w.step < t.dep + 5 || !s.world.body(me)!.attach) s.advance(1, evs);
    console.log(`you: to ${to} in ${((t.arr - t.dep) / STEPS).toFixed(0)} s, fuel ${t.fuel.toFixed(1)}`);
    return;
  }
  throw new Error(`no trip to ${to}`);
}
for (const r of rocks) { fly(r, 40); s.advance(5 * STEPS); fly(HOME, 40); s.advance(3 * STEPS); }

let slow = 0, plan = 0, flying = 0, robots = 0;
const from = s.step, waits: number[] = [];
for (let m = 0; m < mins; m++) {
  const had = s.game.markets[0].delivered ?? 0;
  for (let k = 0; k < 60 * STEPS; k++) {
    if (k % 2 === 0) { const t = performance.now(); s.rules.work(s.game, 7); plan += performance.now() - t; }
    const t = performance.now(); s.advance(1, evs); slow = Math.max(slow, performance.now() - t);
    if (k % 60 === 0) for (const r of s.game.ships) if (r.id !== me) { robots++; if (!s.world.body(r.id)?.attach) flying++; if (r.run?.misses) waits.push(r.run.misses); }
  }
  const g = s.game;
  console.log(`${m + 1} min: ${g.ships.length - 1} robots, worth ${(g.markets[0].delivered ?? 0).toFixed(0)} (+${((g.markets[0].delivered ?? 0) - had).toFixed(0)}), left ${g.deposits.map((d) => Math.round(d.ore)).join(' ')}, lanes ${g.routes.filter((r) => r.from === HOME).map((r) => `${r.to}:${g.ships.filter((q) => q.run?.lane === r.id).length}@${s.rules.lanePace(r, s.step).toFixed(0)}/min`).join(' ')}`);
}
const n = (f: (e: SimEvent) => boolean) => evs.filter(f).length;
console.log({ flying: `${((flying / robots) * 100).toFixed(0)}%`, crashes: n((e) => e.type === 'collision'), refused: n((e) => e.type === 'dockFailed'), landings: n((e) => e.type === 'docked'), noTrip: `${((waits.length / robots) * 100).toFixed(1)}%`, most: Math.max(0, ...waits), slowestStepMs: slow.toFixed(1), planMsPerSec: (plan / ((s.step - from) / STEPS)).toFixed(0) });
