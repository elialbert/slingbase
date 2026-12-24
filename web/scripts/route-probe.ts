// Offline route search in the lab, with the lab's real settings
// (docs/web-gameplay-build-plan.md, stage 0). It prints the best plans it
// found and how much it searched; a search is coarse, so "none found" is not
// "impossible", and a flight still going at the horizon is counted as unknown.
//
//   npx tsx scripts/route-probe.ts [preset=risk] [--json] [--node]
//
// Departures: waits of 0-24 s in 3 s steps, burns every 10° and 2-30 Δv in
// steps of 2; candidates that dock or come near are refined locally. --node
// adds a bounded set of one-node plans around the best one-burn ones.

import { experimentSettings } from '../src/app/experiments';
import { cloneGame, Game } from '../src/game/rules';
import { build, LAB } from '../src/game/scenarios';
import { Session } from '../src/game/session';
import { AttachMode, type Input, type SimEvent, type World } from '../src/sim/world';

const SEC = 120, SHIP = 100, HOME = LAB.home.id, NEAR = LAB.near.id, RICH = LAB.rich.id;
/** As far as the draft preview looks for an inner trip, so a plan found here can be seen by a player. */
const HORIZON = 60 * SEC;

export interface Burn { ang: number; dv: number }
export interface Plan extends Burn { wait: number; node?: { at: number } & Burn }
export interface Flight { target: number; plan: Plan; end: 'dock' | 'crash' | 'refused' | 'unknown'; steps: number; commanded: number; fuel: number; left: number; miss: number }

export const count = { flights: 0, unknown: 0 };

const burn = (step: number, b: Burn, accel: number): Input => ({ kind: 'burn', ship: SHIP, step, dx: Math.cos(b.ang), dy: Math.sin(b.ang), dv: b.dv, accel });

/** Inputs of a plan started at `step` (after its wait). */
export function planInputs(p: Plan, target: number, step: number, accel: number): Input[] {
  const out: Input[] = [{ kind: 'target', ship: SHIP, step, target, lock: true }];
  if (p.dv > 0) out.push(burn(step, p, accel));
  if (p.node && p.node.dv > 0) out.push(burn(step + p.node.at, p.node, accel));
  return out;
}

/** Flies a plan from `w0` (already at its departure step) on a reduced copy, to its first dock or crash. */
export function fly(w0: World, p: Plan, target: number, accel: number): Flight {
  count.flights++;
  const w = w0.reduced([SHIP, target]);
  const f0 = w.body(SHIP)!.fuel, s0 = w.step;
  for (const i of planInputs(p, target, s0, accel)) w.schedule(i);
  const evs: SimEvent[] = [];
  let miss = Infinity, end: Flight['end'] = 'unknown';
  const lastBurn = p.node ? p.node.at : 0;
  while (w.step - s0 < HORIZON) {
    w.stepOnce(evs);
    const b = w.body(SHIP)!, t = w.body(target)!;
    if (w.step - s0 > 120) miss = Math.min(miss, Math.hypot(b.x - t.x, b.y - t.y));
    let over = false;
    for (const e of evs) {
      if (e.type === 'docked') { end = 'dock'; over = true; }
      else if (e.type === 'collision' && e.body === SHIP) { end = 'crash'; over = true; }
      else if (e.type === 'dockFailed') end = 'refused';
    }
    evs.length = 0;
    if (over) break;
    // Far outside and coasting: nothing more to learn.
    if (w.step - s0 > lastBurn && Math.hypot(b.x, b.y) > LAB.extent * 2.5) break;
  }
  if (end === 'unknown') count.unknown++;
  const left = w.body(SHIP)!.fuel;
  return { target, plan: p, end, steps: w.step - s0, commanded: p.dv + (p.node?.dv ?? 0), fuel: f0 - left, left, miss };
}

/** The world `sec` later, the ship docked (refuelling at home as the rules do). */
function later(s: Session, sec: number): Session {
  const c = new Session(s.world.clone(), cloneGame(s.game), s.rules);
  c.advance(Math.round(sec * SEC));
  return c;
}

/** Best docks found on `target` from session `s`, cheapest first. */
export function search(s: Session, target: number, accel: number, waits = [0, 3, 6, 9, 12, 15, 18, 21, 24], keep = 12): Flight[] {
  const found: Flight[] = [];
  for (const wait of waits) {
    const w = later(s, wait).world;
    const max = Math.min(30, w.body(SHIP)!.fuel);
    const near: Flight[] = [];
    for (let a = 0; a < 36; a++) for (let dv = 2; dv <= max; dv += 2) {
      const f = fly(w, { wait, ang: (a * Math.PI) / 18, dv }, target, accel);
      if (f.end === 'dock') found.push(f);
      else if (f.miss < 45) near.push(f);
    }
    // Refine the nearest misses and the cheapest docks: smaller steps in angle and size.
    near.sort((x, y) => x.miss - y.miss);
    const seeds = [...near.slice(0, 14), ...found.filter((f) => f.plan.wait === wait).sort((x, y) => x.fuel - y.fuel).slice(0, 6)];
    for (const f0 of seeds) {
      let best = f0;
      const score = (f: Flight) => (f.end === 'dock' ? f.fuel - 1000 : f.miss);
      for (const [da, dd] of [[4, 1], [2, 0.5], [1, 0.25], [0.5, 0.12]]) {
        for (let turn = 0; turn < 2; turn++) {
          let moved = false;
          for (const [i, j] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
            const p = { wait, ang: best.plan.ang + (i * da * Math.PI) / 180, dv: best.plan.dv + j * dd };
            if (p.dv <= 0 || p.dv > max) continue;
            const f = fly(w, p, target, accel);
            if (score(f) < score(best)) { best = f; moved = true; }
          }
          if (!moved) break;
        }
      }
      if (best.end === 'dock') found.push(best);
    }
  }
  return pareto(found).slice(0, keep);
}

/** Plans no other plan beats on both fuel and arrival time (wait + flight), cheapest first. */
export function pareto(fs: Flight[]): Flight[] {
  const t = (f: Flight) => f.plan.wait * SEC + f.steps;
  const s = fs.slice().sort((a, b) => a.fuel - b.fuel || t(a) - t(b));
  const out: Flight[] = [];
  let best = Infinity;
  for (const f of s) if (t(f) < best) { out.push(f); best = t(f); }
  return out;
}

/** The session after flying `f` for real (rules included) and loading `load` s at the end. */
export function after(s: Session, f: Flight, accel: number, load: number): Session | null {
  const c = later(s, f.plan.wait);
  for (const i of planInputs(f.plan, f.target, c.world.step, accel)) c.commitInput(i);
  c.advance(f.steps);
  const b = c.world.body(SHIP)!;
  if (b.attach?.mode !== AttachMode.Dock || b.attach.host !== f.target) return null;
  c.advance(Math.round(load * SEC));
  return c;
}

const deg = (a: number) => +(((a * 180) / Math.PI + 720) % 360).toFixed(2);
export const show = (f: Flight) => `wait ${f.plan.wait.toFixed(1)}s  ${deg(f.plan.ang)}° Δv ${f.plan.dv.toFixed(2)}${f.plan.node ? ` + node at ${(f.plan.node.at / SEC).toFixed(1)}s ${deg(f.plan.node.ang)}° Δv ${f.plan.node.dv.toFixed(2)}` : ''} → ${f.end} ${f.target} after ${(f.steps / SEC).toFixed(1)}s, fuel ${f.fuel.toFixed(2)} (landing ${(f.fuel - f.commanded).toFixed(2)}), left ${f.left.toFixed(2)}`;

export function start(preset = 'risk'): { s: Session; accel: number } {
  const S = experimentSettings(preset);
  const b = build('lab', S.config, S.params, S.rules);
  return { s: new Session(b.world, b.game, new Game(S.rules)), accel: S.tuning.accel };
}

/** One future burn: a bounded set of nodes on `base`'s path, refined, against the one-burn plan's fuel. */
export function nodeSearch(s: Session, base: Flight, target: number, accel: number, minFirst = 1): Flight[] {
  const w = later(s, base.plan.wait).world;
  const out: Flight[] = [];
  const score = (f: Flight) => (f.end === 'dock' ? f.fuel - 1000 : f.miss);
  const max = Math.min(30, w.body(SHIP)!.fuel);
  for (const k of [0.4, 0.55, 0.7, 0.85, 1]) for (const da of [-20, -10, 0, 10, 20]) {
    const first = { ang: base.plan.ang + (da * Math.PI) / 180, dv: base.plan.dv * k };
    if (first.dv < minFirst) continue;
    for (const at of [2, 4, 6, 9, 12]) {
      let best: Flight | null = null;
      for (let a = 0; a < 12; a++) for (const dv of [1.5, 4, 8]) {
        const f = fly(w, { wait: base.plan.wait, ...first, node: { at: at * SEC, ang: (a * Math.PI) / 6, dv } }, target, accel);
        if (!best || score(f) < score(best)) best = f;
      }
      if (!best || (best.end !== 'dock' && best.miss > 40)) continue;
      for (const g of [1, 0.5, 0.25, 0.12]) for (let turn = 0; turn < 2; turn++) {
        let moved = false;
        for (let d = 0; d < 5; d++) for (const sg of [1, -1]) {
          const p: Plan = structuredClone(best!.plan), n = p.node!;
          if (d === 0) p.ang += sg * g * 0.12; else if (d === 1) p.dv += sg * g; else if (d === 2) n.ang += sg * g * 0.35; else if (d === 3) n.dv += sg * g; else n.at += Math.round(sg * g * SEC);
          if (p.dv <= 0 || n.dv <= 0 || p.dv > max || n.at < 60) continue;
          const f: Flight = fly(w, p, target, accel);
          if (score(f) < score(best!)) { best = f; moved = true; }
        }
        if (!moved) break;
      }
      if (best.end === 'dock') out.push(best);
    }
  }
  return pareto(out);
}

function main() {
  const args = process.argv.slice(2), json = args.includes('--json'), withNode = args.includes('--node');
  const preset = args.find((a) => !a.startsWith('--')) ?? 'risk';
  const { s, accel } = start(preset);
  const t0 = Date.now();
  const log = (...x: unknown[]) => { if (!json) console.log(...x); };
  const trips: { name: string; legs: Flight[]; fuel: number; sec: number }[] = [];
  const LOAD = 2; // 10 ore at 5 a second
  const add = (name: string, legs: Flight[]) => {
    trips.push({ name, legs, fuel: legs.reduce((a, f) => a + f.fuel, 0), sec: legs.reduce((a, f) => a + f.plan.wait + f.steps / SEC, 0) + LOAD * (legs.length - 1) });
  };
  for (const [name, a, b] of [['near', NEAR, RICH], ['rich', RICH, NEAR]] as const) {
    const outs = search(s, a, accel);
    log(`\nhome → ${name}: ${outs.length} best plans`);
    for (const f of outs) log('  ', show(f));
    for (const f of outs.slice(0, 3)) {
      const at = after(s, f, accel, LOAD);
      if (!at) { log('   (the full rules disagree with the search on', show(f), ')'); continue; }
      const back = search(at, HOME, accel, [0, 3, 6, 9, 12, 16, 20]);
      log(`  ${name} → home after fuel ${f.fuel.toFixed(1)}: ${back.length}`);
      for (const g of back.slice(0, 4)) { log('    ', show(g)); add(`home-${name}-home`, [f, g]); }
      const on = search(at, b, accel, [0, 4, 8, 12, 16]);
      for (const g of on.slice(0, 2)) {
        log(`    on to the other rock:`, show(g));
        const at2 = after(at, g, accel, LOAD);
        const home = at2 ? search(at2, HOME, accel, [0, 4, 8, 12, 16]) : [];
        for (const h of home.slice(0, 3)) { log('       home:', show(h)); add(`home-${name}-other-home`, [f, g, h]); }
        if (!home.length) log('       no way home found from there with', g.left.toFixed(1), 'left');
      }
    }
    if (withNode && outs.length) {
      const ns = nodeSearch(s, outs[0], a, accel);
      log(`  one node, against ${outs[0].fuel.toFixed(2)} fuel:`);
      for (const f of ns) log('    ', show(f));
    }
  }
  trips.sort((a, b) => a.fuel - b.fuel);
  log('\nround trips, cheapest first');
  for (const t of trips.slice(0, 24)) log(`  ${t.name.padEnd(22)} fuel ${t.fuel.toFixed(1)}  ${t.sec.toFixed(0)} s`);
  const cover = { preset, flights: count.flights, unknownAtHorizon: count.unknown, seconds: (Date.now() - t0) / 1000 };
  if (json) console.log(JSON.stringify({ cover, trips }, null, 1)); else log('\nsearched', JSON.stringify(cover));
}

if (process.argv[1]?.endsWith('route-probe.ts')) main();
