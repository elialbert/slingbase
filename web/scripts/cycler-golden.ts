// Numbers for the iOS port to check itself against (docs/cycler-ios-port.md, fixtures/cycler/golden.json): what this build of the rules
// gives for the setup, comets, closed-form orbits, a launch, a gate and a scripted three-minute game.
//   npx tsx scripts/cycler-golden.ts > ../fixtures/cycler/golden.json
// Everything here is deterministic. The engine's own arithmetic (+ - * / sqrt) is the same on any IEEE machine;
// sin, cos, atan2 and cbrt are not promised to be (rails, comets, orbits use them), so a port matches these
// closely, not always to the last bit, and less closely the longer a run and the nearer a planet it passes.
import { cometAt, cometPath, CYCLER, cyclerConfig, cyclerForecast, cyclerSession, deployOrbit, flowOf, newProbe, orbitAt, probeBody, TIDE, type CyclerSession } from '../src/game/cycler';
import { prng } from '../src/game/toysystem';
import { makeShip } from '../src/sim/world';

const cfg = cyclerConfig(), dt = 1 / 120, at = { x: 0, y: 0 };
const heading = (s: CyclerSession, rel: number) => { const t = s.world.body(TIDE)!, a = Math.atan2(t.vy, t.vx) + rel; return { dx: Math.cos(a), dy: Math.sin(a) }; };
const pos = (s: CyclerSession, id: number) => { const b = s.world.body(id); return b ? [b.x, b.y, b.vx, b.vy, b.fuel] : null; };

// Setup.
const r0 = prng(20261), s0 = cyclerSession();
const setup = {
  prng20261: Array.from({ length: 6 }, () => r0()),
  planetsAtStep0: CYCLER.planets.map((p) => { const b = s0.world.body(p.id)!; return { id: p.id, x: b.x, y: b.y, vx: b.vx, vy: b.vy, w: b.rail!.w }; }),
  rocks: s0.state.rocks.map((q) => [q.r, q.w, q.phase, q.radius, q.grade, q.cap]),
};

// Comets 0..5: their paths, and where each is three seconds before and after periapsis.
const comets = Array.from({ length: 6 }, (_, n) => {
  const k = cometPath(cfg, n), at3 = [-3, 3].map((d) => { cometAt(k, k.t0 + d, at); return [at.x, at.y]; });
  return { n, t0: k.t0, q: k.q, w: k.w, dir: k.dir, grade: k.grade, span: k.span, at3 };
});

// Closed-form orbits: the track a seed in each state would settle on at step 600, and where that is later.
const orbits = [[230, 0, 0, 34.2], [-120, 200, 30, 12], [150, -90, 8, -44], [260, 40, -6, -30]].map(([x, y, vx, vy]) => {
  const d = deployOrbit(cfg, 600, dt, { x, y, vx, vy })!;
  return { state: [x, y, vx, vy], orbit: d.orbit, snap: d.snap, at: [600, 6000, 60000].map((step) => { orbitAt(d.orbit, step, dt, at); return [step, at.x, at.y]; }) };
});

// A launch: 1.2 rad round from Tide's heading, 5 u/s, leaving at step 12. Its state every second for 30 s.
const launch = (() => {
  const s = cyclerSession(), h = heading(s, 1.2);
  const body = probeBody(s.world, cfg, 100, 12, h.dx, h.dy, 5);
  s.commitAction({ kind: 'launch', ...h, dv: 5, load: 'light' }, 12);
  const samples: (number[] | null)[] = [];
  for (let k = 1; k <= 30; k++) { s.advance(k * 120 - s.step); samples.push(pos(s, 100)); }
  return { rel: 1.2, dv: 5, step: 12, dir: [h.dx, h.dy], spawn: [body.x, body.y, body.vx, body.vy], everySecond: samples, cargo: s.state.probes[0]?.cargo ?? null, worth: s.state.probes[0]?.worth ?? null };
})();

// A gate (test/cycler.test.ts): a gate and a relay unfolded on a circle of 240, the gate turned to push outward, a
// probe on the same circle the other way round. Where the probe is every second for 30 s, by the game and by a preview.
const gate = (() => {
  const s = cyclerSession(), r = 240, v = Math.sqrt(CYCLER.star.mass / r);
  s.state.stage = 5;
  const put = (th: number, dir: number, seed: '' | 'relay' | 'gate', cargo = 0) => {
    const id = s.state.nextId++;
    s.world.schedule({ kind: 'spawn', step: s.step, body: makeShip(id, r * Math.cos(th), r * Math.sin(th), -dir * v * Math.sin(th), dir * v * Math.cos(th), 0.5, 20) });
    s.state.probes.push({ ...newProbe(id, -1e6, false, seed), cargo, worth: cargo });
    return id;
  };
  for (const [kind, th] of [['gate', 0.9], ['relay', 0.6]] as const) { const id = put(th, 1, kind); s.advance(1); s.commitAction({ kind: 'deploy', probe: id }); s.advance(1); }
  s.commitAction({ kind: 'aimGate', station: s.state.stations[0].id, turn: -Math.PI / 2 });
  s.advance(1);
  const id = put(1.25, -1, '', 4);
  s.advance(1);
  const from = s.step, f = cyclerForecast(s.state, s.world, id, [], 120, 40);
  f.extend(from + 3600);
  const pred = f.prediction(), game: (number[] | null)[] = [];
  s.events.length = 0;
  for (let k = 0; k <= 30; k++) { s.advance(from + k * 120 - s.step); game.push(pos(s, id)); }
  return {
    stations: s.state.stations.map((y) => ({ id: y.id, kind: y.kind, orbit: y.orbit, turn: y.turn })), probe: id, fromStep: from,
    firedAtStep: s.events.flatMap((e) => (e.type === 'gate' ? [e.station] : [])), delivered: s.state.total,
    game, preview: Array.from(pred.steps, (_, i) => [pred.tracks.get(id)![2 * i], pred.tracks.get(id)![2 * i + 1]]),
  };
})();

// A scripted game: three launches, a nudge, three minutes. What Tide has and what each probe holds at the end of each minute.
const game = (() => {
  const s = cyclerSession();
  const script = [{ step: 0, rel: 1.6, dv: 6 }, { step: 700, rel: 2.4, dv: 3.5 }, { step: 2200, rel: 0.4, dv: 9 }];
  const nudge = { step: 3000, ship: 100, dx: 0.6, dy: 0.8, dv: 3, accel: CYCLER.nudgeAccel };
  const dirs: number[][] = [], minutes = [];
  for (let m = 1; m <= 3; m++) {
    while (s.step < m * 7200) {
      for (const a of script) if (a.step === s.step) { const h = heading(s, a.rel); dirs.push([h.dx, h.dy]); s.commitAction({ kind: 'launch', ...h, dv: a.dv, load: 'light' }); }
      if (s.step === nudge.step - 12 && s.world.body(nudge.ship)) s.commitInput({ kind: 'burn', ...nudge });
      s.stepOnce();
    }
    minutes.push({ step: s.step, total: s.state.total, banked: s.state.banked, slots: s.state.slots, stage: s.state.stage, flow: flowOf(s.state), peak: s.state.flow.peak, comet: s.state.comet.n, probes: s.state.probes.map((p) => ({ id: p.id, cargo: p.cargo, worth: p.worth, streak: p.streak, brought: p.brought, at: pos(s, p.id) })), oreLeft: s.state.rocks.reduce((a, q) => a + q.ore, 0) });
  }
  return { script, dirs, nudge, minutes, events: s.events.reduce((n: Record<string, number>, e) => { n[e.type] = (n[e.type] ?? 0) + 1; return n; }, {}) };
})();

console.log(JSON.stringify({ from: 'web/scripts/cycler-golden.ts', config: cfg, constants: { ...CYCLER, planets: CYCLER.planets }, setup, comets, orbits, launch, gate, game }, null, 1));
