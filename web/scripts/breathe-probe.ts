// How long a ship can coast in the breathe toy with nobody at the thumb (docs/toy-orbit-breathing.md §1).
//   npx tsx scripts/breathe-probe.ts [seconds=300]     env MASS=ember,tide,dune,atlas  RADII=…
// One short push at the start, all round and at several strengths, then hands off.
import { BREATHE, breatheConfig, breatheSession, SHIP, thrustInput } from '../src/game/breathe';

const secs = Number(process.argv[2] ?? 300);
if (process.env.MASS) process.env.MASS.split(',').forEach((m, k) => { BREATHE.planets[k].mass = Number(m); });
if (process.env.RADII) process.env.RADII.split(',').forEach((m, k) => { BREATHE.planets[k].radius = Number(m); });
const cfg = breatheConfig();
console.log(`masses ${BREATHE.planets.map((p) => p.mass)}, cores ${BREATHE.planets.map((p) => p.radius)}`);
for (const push of [0, 2, 4, 6, 8]) {
  const lasted: number[] = [];
  let motes = 0, slings = 0, banks = 0;
  for (let k = 0; k < 16; k++) {
    const s = breatheSession(cfg), a = (k / 16) * 2 * Math.PI;
    s.advance(k * 200);
    const slices = Math.round(push / (cfg.maxThrustAccel * 0.05));
    if (s.state.backAt >= 0) { lasted.push(0); continue; }
    for (let i = 0; i < slices; i++) s.commitInput(thrustInput(cfg, 1 / 120, s.step + i * 6, Math.cos(a), Math.sin(a), 1));
    let t = 0;
    for (; t < secs * 120 && s.state.backAt < 0; t++) s.stepOnce();
    lasted.push(t / 120);
    for (const e of s.events) { if (e.type === 'mote') motes++; if (e.type === 'slingshot') slings++; if (e.type === 'bank') banks++; }
    if (!s.world.body(SHIP) && s.state.backAt < 0) throw new Error('ship missing');
  }
  lasted.sort((a, b) => a - b);
  console.log(`push ${push}: lasts median ${lasted[8].toFixed(0)} s, worst ${lasted[0].toFixed(0)} s, ${lasted.filter((t) => t >= secs - 1).length}/16 all the way; per flight ${(motes / 16).toFixed(0)} motes, ${(slings / 16).toFixed(1)} slings, ${(banks / 16).toFixed(0)} banked`);
}
