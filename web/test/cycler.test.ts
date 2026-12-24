import { describe, expect, it } from 'vitest';
import { crashIn, CYCLER, cyclerConfig, cyclerRules, cyclerSession, probeBody, readPath, skimFlow, slotsReady, TIDE, type CyclerSession } from '../src/game/cycler';
import { ToySession, trackAt, without } from '../src/game/toysystem';
import { predict } from '../src/sim/predict';
import { makeShip } from '../src/sim/world';

/** The direction `rel` radians round from where Tide is heading. */
function heading(s: CyclerSession, rel: number) {
  const t = s.world.body(TIDE)!, a = Math.atan2(t.vy, t.vx) + rel;
  return { dx: Math.cos(a), dy: Math.sin(a) };
}
const launch = (s: CyclerSession, rel: number, dv: number) => s.commitAction({ kind: 'launch', ...heading(s, rel), dv });
const same = (a: CyclerSession, b: CyclerSession) => { expect(b.world.bodies).toEqual(a.world.bodies); expect(b.state).toEqual(a.state); };

describe('cycler: probes that never stop', () => {
  it('replays bit for bit from a checkpoint and the log, through skims, deliveries, a nudge and a retirement', () => {
    const s = cyclerSession();
    launch(s, 1.6, 6);
    s.advance(700);
    launch(s, 2.4, 3.5);
    const c = s.checkpoint();
    s.advance(1500);
    s.commitInput({ kind: 'burn', ship: 100, step: s.step + 12, dx: 0.6, dy: 0.8, dv: 3, accel: CYCLER.nudgeAccel });
    s.advance(4000);
    launch(s, 0.4, 14);
    s.commitAction({ kind: 'retire', probe: 101 }, s.step + 300);
    s.advance(6000);
    expect(s.state.total).toBeGreaterThan(0);
    const r = ToySession.replay(c, s.log, cyclerRules);
    r.advance(s.step - r.step);
    same(s, r);
  });

  it('flies the previewed path exactly, launch and nudge', () => {
    const s = cyclerSession(), h = heading(s, 1.2), step = s.step + 12;
    const f = predict(s.world, [{ kind: 'spawn', step, body: probeBody(s.world, s.state.cfg, 100, step, h.dx, h.dy, 5) }], 3000, 8, [100]);
    s.commitAction({ kind: 'launch', ...h, dv: 5 }, step);
    const check = (g: typeof f) => { for (let i = 0; i < g.steps.length; i++) { if (g.steps[i] <= step) continue; s.advance(g.steps[i] - s.step); const b = s.world.body(100)!; expect([b.x, b.y]).toEqual([g.tracks.get(100)![2 * i], g.tracks.get(100)![2 * i + 1]]); } };
    check(f);
    const burn = { kind: 'burn', ship: 100, step: s.step + 12, dx: -0.8, dy: 0.6, dv: 4, accel: CYCLER.nudgeAccel } as const;
    const g = predict(s.world, [burn], 3000, 8, [100]);
    s.commitInput(burn);
    check(g);
  });

  it('delivers where the preview lights a bead', () => {
    let tried = 0;
    for (let k = 0; k < 20 && tried < 4; k++) {
      const s = cyclerSession(), h = heading(s, k * 0.314), step = s.step;
      const f = predict(s.world, [{ kind: 'spawn', step, body: probeBody(s.world, s.state.cfg, 100, step, h.dx, h.dy, 6) }], 90 * 120, 8, [100], false, 100);
      const r = readPath(s.state, s.world, f, 100, 1, step, 0);
      // One that has ore aboard by the time it is home.
      const i = r.returns.find((q) => r.glow.subarray(0, q).some((v) => v > 0));
      if (i === undefined || crashIn(f, 100)) continue;
      tried++;
      s.commitAction({ kind: 'launch', ...h, dv: 6 });
      s.advance(f.steps[i] - step);
      const b = s.world.body(100)!, t = s.world.body(TIDE)!;
      expect(Math.hypot(b.x - t.x, b.y - t.y)).toBeLessThan(s.state.cfg.deliveryRadius);
      // The bead is the nearest sample, 8 steps apart: delivery has begun by the next one.
      s.advance(8);
      expect(s.state.total).toBeGreaterThan(0);
    }
    expect(tried).toBe(4);
  });

  it('skims more going with the belt than against it, at the same distance', () => {
    const pass = (dir: 1 | -1) => {
      const s = cyclerSession(), w = s.world, r = 220, v = Math.sqrt(CYCLER.star.mass / r);
      // Far from any planet the whole way; two seconds either way.
      const at = { x: 0, y: 0 };
      let a = 0, far = 0;
      for (let q = 0; q < 24; q++) { const th = (q / 24) * 6.283; let d = Infinity; for (const p of CYCLER.planets) { trackAt(w.body(p.id)!.rail!, 0, 1 / 120, at); d = Math.min(d, Math.hypot(at.x - r * Math.cos(th), at.y - r * Math.sin(th))); } if (d > far) { far = d; a = th; } }
      w.schedule({ kind: 'spawn', step: 0, body: makeShip(100, r * Math.cos(a), r * Math.sin(a), -dir * v * Math.sin(a), dir * v * Math.cos(a), 0.5, 20) });
      s.state.probes.push({ id: 100, born: 0, cargo: 0, worth: 0, near: [Infinity, Infinity], slung: [false, false] });
      s.advance(240);
      return s.state.probes[0].cargo;
    };
    expect(pass(1)).toBeGreaterThan(pass(-1));
    const c = cyclerConfig();
    expect(skimFlow(c, 5, 5) / skimFlow(c, 5, 80)).toBeGreaterThanOrEqual(3);
    expect(skimFlow(c, c.skimRadius, 0)).toBe(0);
  });

  it('never touches a probe: skimming and beaming leave it in pure free fall', () => {
    const s = cyclerSession();
    launch(s, 2, 5);
    s.advance(1);
    const alone = s.world.clone();
    s.advance(9000);
    alone.advance(9000);
    const a = s.world.body(100)!, b = alone.body(100)!;
    expect(s.state.total).toBeGreaterThan(0);
    expect([a.x, a.y, a.vx, a.vy, a.attach]).toEqual([b.x, b.y, b.vx, b.vy, null]);
  });

  it('taking a probe away leaves the others bit for bit as they were', () => {
    const s = cyclerSession();
    launch(s, 1, 6); launch(s, 2, 4);
    s.advance(900);
    s.world.schedule({ kind: 'burn', ship: 101, step: s.step, dx: 1, dy: 0, dv: 5, accel: 60 });
    s.advance(3);
    const w = s.world.clone(), v = without(s.world, [100]);
    w.advance(2000); v.advance(2000);
    expect(v.body(100)).toBeUndefined();
    expect(v.body(101)).toEqual(w.body(101));
  });

  it('gives a lost probe\'s slot back after a moment, and never launches more than there are slots', () => {
    const s = cyclerSession();
    for (let k = 0; k < 5; k++) launch(s, k, 5);
    s.advance(1);
    expect(s.state.probes.length).toBe(3);
    expect(slotsReady(s.state)).toBe(0);
    s.commitAction({ kind: 'retire', probe: 100 });
    s.advance(1);
    expect(s.world.body(100)).toBeUndefined();
    expect(slotsReady(s.state)).toBe(0);
    s.advance(CYCLER.cooldown * 120);
    expect(slotsReady(s.state)).toBe(1);
  });

  it('lights new slots as worth comes home, up to the most there are', () => {
    const s = cyclerSession({ ...cyclerConfig(), maxProbes: 5 });
    s.state.banked = 1e4;
    s.advance(1);
    expect(s.state.slots).toBe(5);
    expect(s.state.banked).toBeLessThan(s.state.goal);
  });
});
