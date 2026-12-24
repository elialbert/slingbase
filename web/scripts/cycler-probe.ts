// What launches from Tide lead to in the cycler toy (docs/toy-cycler-skimming.md §2.1), without a screen.
//   npx tsx scripts/cycler-probe.ts [seconds=300]      env MASS=tide,dune,atlas  DELIVERY=radius  FULL=1 (per-angle table)  AIM=1 (does aiming pay)
// For launches all round, at each speed: how far out they go, passes home, loads brought, how many still fly at the end.
import { crashIn, CYCLER, cyclerConfig, cyclerSession, probeBody, readPath, TIDE } from '../src/game/cycler';
import { predict } from '../src/sim/predict';

const secs = Number(process.argv[2] ?? 300);
if (process.env.MASS) process.env.MASS.split(',').forEach((m, k) => { CYCLER.planets[k].mass = Number(m); });
if (process.env.RADII) process.env.RADII.split(',').forEach((m, k) => { CYCLER.planets[k].radius = Number(m); });
const cfg = cyclerConfig();
if (process.env.DELIVERY) cfg.deliveryRadius = Number(process.env.DELIVERY);
const hits: Record<string, number> = {};
const nearest = (s: ReturnType<typeof cyclerSession>, x: number, y: number) => {
  // (a lost probe is reported where it hit, on the step it hit)
  let best = 'star', d = Math.hypot(x, y) - CYCLER.star.radius;
  for (const p of CYCLER.planets) if (Math.abs(Math.hypot(x, y) - p.r) - p.radius < d) { d = Math.abs(Math.hypot(x, y) - p.r) - p.radius; best = p.name; }
  return s && best;
};
const DIRS = 16, WAITS = [0, 7, 19];

console.log(`masses ${CYCLER.planets.map((p) => p.mass)}, aura ${cfg.deliveryRadius}, ${secs} s, ${DIRS * WAITS.length} launches a row`);
console.log('  dv  far-out  passes  loads   worth  slings   alive  crash escape   best worth');
const byAngle = new Map<number, number[]>();
for (const dv of [2, 3, 4, 5, 6, 8, 10, 12, 14]) {
  let far = 0, passes = 0, loads = 0, worth = 0, slings = 0, crash = 0, escape = 0, n = 0, best = 0;
  for (const wait of WAITS) for (let k = 0; k < DIRS; k++) {
    const s = cyclerSession({ ...cfg });
    s.advance(wait * 120);
    const t = s.world.body(TIDE)!, rel = (k / DIRS) * 2 * Math.PI, a = Math.atan2(t.vy, t.vx) + rel;
    s.commitAction({ kind: 'launch', dx: Math.cos(a), dy: Math.sin(a), dv });
    let ra = 0, inside = false, had = 0;
    for (let i = 0; i < secs * 120; i++) {
      s.stepOnce();
      const p = s.state.probes[0];
      if (!p) break;
      const b = s.world.body(p.id)!, tt = s.world.body(TIDE)!;
      ra = Math.max(ra, Math.hypot(b.x, b.y));
      const now = Math.hypot(b.x - tt.x, b.y - tt.y) < cfg.deliveryRadius && i > 360;
      if (now && !inside) { passes++; had = s.state.total; }
      if (!now && inside && s.state.total - had > 5) loads++;
      inside = now;
    }
    for (const e of s.events) {
      if (e.type === 'slingshot') slings++;
      if (e.type === 'lost') { if (e.why === 'crash') { crash++; const w = nearest(s, e.x, e.y); hits[w] = (hits[w] ?? 0) + 1; } else escape++; }
    }
    far += ra; worth += s.state.total; n++; best = Math.max(best, s.state.total);
    const q = byAngle.get(k) ?? [];
    q.push(s.state.total); byAngle.set(k, q);
  }
  const f = (v: number, d = 1) => (v / n).toFixed(d).padStart(7);
  console.log(`${String(dv).padStart(4)} ${f(far, 0)} ${f(passes)} ${f(loads)} ${f(worth, 0)} ${f(slings)}   ${String(n - crash - escape).padStart(3)}/${n} ${String(crash).padStart(4)} ${String(escape).padStart(4)}   ${best.toFixed(0)}`);
}
if (process.env.FULL) for (const [k, q] of byAngle) console.log(`${String(Math.round((k / DIRS) * 360)).padStart(4)}°  mean worth ${(q.reduce((a, b) => a + b, 0) / q.length).toFixed(0)}`);
console.log('crashed into', JSON.stringify(hits));

// Does aiming pay? Of 160 launches at a moment, the one whose preview shows the most loads coming home, flown on.
if (process.env.AIM) {
  let sum = 0, alive = 0, beads = 0;
  const STARTS = 12;
  for (let q = 0; q < STARTS; q++) {
    const s = cyclerSession({ ...cfg });
    s.advance(q * 600);
    const t = s.world.body(TIDE)!, step = s.step;
    let best = -1, pick = { dx: 1, dy: 0, dv: 4 }, n = 0;
    for (let k = 0; k < 20; k++) for (const dv of [2, 3.5, 5, 6.5, 8, 10, 12, 14]) {
      const a = Math.atan2(t.vy, t.vx) + (k / 20) * 2 * Math.PI, dx = Math.cos(a), dy = Math.sin(a);
      const f = predict(s.world, [{ kind: 'spawn', step, body: probeBody(s.world, cfg, 100, step, dx, dy, dv) }], cfg.previewSec * 120, 8, [100], false, 100);
      const r = readPath(s.state, s.world, f, 100, 1, step, 0);
      if (crashIn(f, 100)) continue;
      let ore = 0;
      for (const o of r.rockOre) ore += o;
      const score = r.returns.length * 100 + ore;
      if (score > best) { best = score; pick = { dx, dy, dv }; n = r.returns.length; }
    }
    s.commitAction({ kind: 'launch', ...pick });
    s.advance(secs * 120);
    sum += s.state.total; beads += n; alive += s.state.probes.length;
  }
  console.log(`aimed: ${(beads / STARTS).toFixed(1)} beads in the preview, worth ${(sum / STARTS).toFixed(0)} in ${secs} s, ${alive}/${STARTS} still flying`);
}

// What does Tide take in a minute (`flow`), played plainly? FLOW=1: a bot that, whenever a slot is ready, flings
// the launch whose preview brings most home (never a nudge, never a seed), for ten minutes. Every half minute:
// worth a minute now, the best minute so far, all banked, the stage, probes flying. The flow that begins the
// later stages early (CYCLER.stages) and the flow that lights Tide all the way (CYCLER.flowFull) are set against this.
if (process.env.FLOW) {
  const { flowOf, slotsReady } = await import('../src/game/cycler');
  for (const seed of [0, 1, 2]) {
    const s = cyclerSession({ ...cfg });
    s.advance(seed * 700);
    console.log(`\nbot ${seed}:   t   flow   peak  total stage probes`);
    const mins = Number(process.env.FLOW) > 1 ? Number(process.env.FLOW) : 10;
    for (let i = 0; i < mins * 60 * 120; i++) {
      if (i % 240 === 0 && slotsReady(s.state) > 0) {
        const t = s.world.body(TIDE)!, step = s.step, id = s.state.nextId;
        let best = -1, pick = { dx: 1, dy: 0, dv: 4 };
        for (let k = 0; k < 16; k++) for (const dv of [2.5, 4, 5.5, 7, 9, 11, 13]) {
          const a = Math.atan2(t.vy, t.vx) + (k / 16) * 2 * Math.PI, dx = Math.cos(a), dy = Math.sin(a);
          const f = predict(s.world, [{ kind: 'spawn', step, body: probeBody(s.world, cfg, id, step, dx, dy, dv) }], cfg.previewSec * 120, 8, [id], false, id);
          if (crashIn(f, id)) continue;
          const r = readPath(s.state, s.world, f, id, 1, step, 0);
          let ore = 0;
          for (let q = 0; q < r.rockOre.length; q++) ore += r.rockOre[q] * s.state.rocks[q].grade;
          const score = r.returns.length * 100 + ore;
          if (score > best) { best = score; pick = { dx, dy, dv }; }
        }
        if (best >= 0) s.commitAction({ kind: 'launch', ...pick });
      }
      s.stepOnce();
      s.events.length = 0;
      if ((i + 1) % (30 * 120) === 0) console.log(`      ${String((i + 1) / 120).padStart(5)} ${flowOf(s.state).toFixed(0).padStart(6)} ${s.state.flow.peak.toFixed(0).padStart(6)} ${s.state.total.toFixed(0).padStart(6)} ${String(s.state.stage).padStart(5)} ${String(s.state.probes.length).padStart(6)}`);
    }
  }
}
