import { describe, expect, it } from 'vitest';
import { attuned, auraOf, canLaunch, cometAt, cometNow, cometPath, crashIn, CYCLER, cyclerConfig, cyclerForecast, cyclerRules, cyclerSession, deployOrbit, FIRST_STATION, flowOf, gateAxis, lagrange, newProbe, nextHeavy, orbitAt, probeBody, reachOf, readPath, seedsReady, skimFlow, slotsReady, takes, TIDE, type CyclerSession, type SeedKind } from '../src/game/cycler';
import { buildWorld, ToySession, trackAt, without } from '../src/game/toysystem';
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
      s.state.probes.push(newProbe(100, 0));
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

  /** A probe put straight onto a path: where, how fast, and what it carries. */
  const put = (s: CyclerSession, x: number, y: number, vx: number, vy: number, cargo = 0) => {
    const id = s.state.nextId++;
    s.world.schedule({ kind: 'spawn', step: s.step, body: makeShip(id, x, y, vx, vy, 0.5, 20) });
    s.state.probes.push({ ...newProbe(id, -1e6), cargo, worth: cargo });
    return id;
  };

  it('comets come on time, on a parabola round the star, and are gone between', () => {
    const c = cyclerConfig(), at = { x: 0, y: 0 }, mu = CYCLER.star.mass;
    for (let n = 0; n < 6; n++) {
      const k = cometPath(c, n);
      if (n) { const gap = k.t0 - cometPath(c, n - 1).t0; expect(gap).toBeGreaterThan(c.cometEvery * 0.8); expect(gap).toBeLessThan(c.cometEvery * 1.2); }
      cometAt(k, k.t0, at);
      expect(Math.hypot(at.x, at.y)).toBeCloseTo(k.q, 9);
      expect(cometNow(c, k.t0)?.n).toBe(n);
      expect(cometNow(c, k.t0 + k.span + 0.5)).toBeNull();
      // Escape speed everywhere (a parabola), by a centred difference; 1e-3 relative is the difference's own error.
      for (const t of [-k.span * 0.9, -3, 0.7, k.span * 0.5]) {
        const h = 1e-3, a = { x: 0, y: 0 }, b = { x: 0, y: 0 };
        cometAt(k, k.t0 + t - h, a); cometAt(k, k.t0 + t + h, b); cometAt(k, k.t0 + t, at);
        const v = Math.hypot(b.x - a.x, b.y - a.y) / (2 * h), r = Math.hypot(at.x, at.y);
        expect(v / Math.sqrt((2 * mu) / r)).toBeCloseTo(1, 3);
        expect(r).toBeLessThan(CYCLER.lost * 1.001);
      }
    }
    expect(cometNow({ ...c, comets: false }, cometPath(c, 0).t0)).toBeNull();
  });

  it('a probe riding a comet\'s tail fills with its rich dust, and it replays', () => {
    const s = cyclerSession(), c = s.state.cfg, k = cometPath(c, 0), dt = 1 / 120, a = { x: 0, y: 0 }, b = { x: 0, y: 0 };
    s.advance(Math.round((k.t0 - 2) / dt));
    expect(s.events.some((e) => e.type === 'comet')).toBe(true);
    // Beside the third mote, going its way.
    const t = s.step * dt - 2 * CYCLER.comet.lag;
    cometAt(k, t - dt, a); cometAt(k, t, b);
    const id = put(s, b.x + 3, b.y, (b.x - a.x) / dt, (b.y - a.y) / dt);
    const start = s.checkpoint();
    s.advance(180);
    const p = s.state.probes.find((q) => q.id === id)!;
    expect(p.cargo).toBeGreaterThan(5);
    expect(p.worth / p.cargo).toBeGreaterThanOrEqual(6);
    expect(s.state.comet.ore.reduce((x, y) => x + y, 0)).toBeLessThan(CYCLER.comet.head + (CYCLER.comet.motes - 1) * CYCLER.comet.ore);
    expect(s.events.some((e) => e.type === 'skim' && e.rock < 0)).toBe(true);
    const r = ToySession.replay(start, s.log, cyclerRules);
    r.advance(180);
    same(s, r);
    // The road ahead shows the comet's dust once it is here, and not before it has come.
    const road = (from: ReturnType<typeof s.checkpoint>) => {
      const w0 = from.world, f = predict(w0, [{ kind: 'spawn', step: start.world.step, body: makeShip(900, b.x + 3, b.y, (b.x - a.x) / dt, (b.y - a.y) / dt, 0.5, 20) }], start.world.step - w0.step + 180, 8, [900], false, 900);
      return readPath(from.state, w0, f, 900, Math.ceil((start.world.step - w0.step) / 8) + 1, -1e6, 0);
    };
    const seen = road(start);
    expect(seen.rich.some((v) => v === 1)).toBe(true);
    expect(seen.cometAt).toBeGreaterThan(0);
    const early = road(cyclerSession().checkpoint());
    expect(early.rich.some((v) => v === 1)).toBe(false);
    expect(early.cometAt).toBe(-1);
  });

  it('a full hold trades up: richer ore pushes out what it held, poorer ore is left alone', () => {
    const beside = (grade: number, held: number) => {
      const s = cyclerSession(), c = s.state.cfg, k = s.state.rocks.findIndex((r) => r.grade === grade), q = s.state.rocks[k], at = { x: 0, y: 0 };
      trackAt(q, 0, 1 / 120, at);
      const id = put(s, at.x * 1.01, at.y * 1.01, -q.w * at.y, q.w * at.x);
      const p = s.state.probes.find((x) => x.id === id)!;
      p.cargo = c.cargoCap; p.worth = c.cargoCap * held;
      s.advance(120);
      return { p, left: s.state.rocks[k].ore, cap: q.cap, hold: c.cargoCap, skims: s.events.filter((e) => e.type === 'skim').length };
    };
    // Full of belt ore beside a trojan: the hold is no fuller and worth more.
    const up = beside(5, 1);
    expect(up.p.cargo).toBe(up.hold);
    expect(up.p.worth).toBeGreaterThan(up.hold * 1.5);
    expect(up.p.worth).toBeLessThanOrEqual(up.hold * 5);
    expect(up.left).toBeLessThan(up.cap);
    expect(up.skims).toBeGreaterThan(0);
    // Full of trojan ore beside a belt rock: nothing happens.
    const down = beside(1, 5);
    expect(down.p.worth).toBe(down.hold * 5);
    expect(down.left).toBe(down.cap);
    expect(takes(40, 40, 40, 1)).toBe(false);
    expect(takes(39, 39 * 8, 40, 1)).toBe(true);
  });

  it('three loads home with no nudge between attune a probe; a nudge undoes it', () => {
    const s = cyclerSession(), c = s.state.cfg, r = 177, v = Math.sqrt(CYCLER.star.mass / r);
    // Round the other way just outside Tide's track, between the belts: it meets Tide twice a lap and skims nothing.
    const id = put(s, r, 0, 0, -v);
    const p = () => s.state.probes.find((q) => q.id === id)!;
    const seen: string[] = [];
    let passes = 0, was = false;
    for (let i = 0; i < 120 * 60 && passes < 3; i++) {
      s.stepOnce();
      const b = s.world.body(id)!, t = s.world.body(TIDE)!, inside = Math.hypot(b.x - t.x, b.y - t.y) < auraOf(s.state);
      if (!inside && was) { passes++; if (passes < 3) expect(attuned(p(), c)).toBe(false); }
      if (!inside) { p().cargo = 5; p().worth = 5; }
      was = inside;
    }
    for (const e of s.events) seen.push(e.type);
    expect(passes).toBe(3);
    expect(p().streak).toBe(3);
    expect(attuned(p(), c)).toBe(true);
    expect(seen.filter((e) => e === 'attune').length).toBe(1);
    expect(reachOf(false, true, c) / reachOf(false, false, c)).toBeCloseTo(c.attuneReach, 12);
    s.events.length = 0;
    // A light touch is let off (all of `gentleNudge`, whether it takes one step or five)...
    for (const dv of [0.3, c.gentleNudge]) {
      s.commitInput({ kind: 'burn', ship: id, step: s.step + 2, dx: 0, dy: 1, dv, accel: CYCLER.nudgeAccel });
      s.advance(12);
      expect(p().streak).toBe(3);
    }
    expect(s.events.some((e) => e.type === 'detune')).toBe(false);
    // ...a real push is not.
    s.commitInput({ kind: 'burn', ship: id, step: s.step + 2, dx: 0, dy: 1, dv: c.gentleNudge + 0.5, accel: CYCLER.nudgeAccel });
    s.advance(6);
    expect(p().streak).toBe(0);
    expect(s.events.some((e) => e.type === 'detune')).toBe(true);
  });

  it('a slingshot overdrives the skim: twice the ore for a while', () => {
    const pass = (over: boolean) => {
      const s = cyclerSession(), q = s.state.rocks[20], at = { x: 0, y: 0 };
      trackAt(q, 0, 1 / 120, at);
      // Beside a belt rock, going its way: the only thing that differs is the overdrive.
      const id = put(s, at.x * 1.03, at.y * 1.03, -q.w * at.y, q.w * at.x);
      if (over) s.state.probes[0].over = 1e9;
      s.advance(60);
      return s.state.probes.find((p) => p.id === id)!.cargo;
    };
    expect(pass(false)).toBeGreaterThan(0);
    expect(pass(true) / pass(false)).toBeCloseTo(cyclerConfig().overdriveBoost, 6);
    // And passing Dune is what starts it.
    const s = cyclerSession(), d = s.world.body(3)!;
    const id = put(s, d.x + 30, d.y, d.vx, d.vy + 9);
    s.advance(240);
    const sling = s.events.find((e) => e.type === 'slingshot');
    expect(sling).toBeDefined();
    expect(s.state.probes.find((p) => p.id === id)!.over).toBeGreaterThan(s.step + 120 * (s.state.cfg.overdriveSec - 3));
  });

  it('what Tide banks wakes the system in stages: a wider aura, a relay seed, heavy probes by choice, a gate seed', () => {
    const s = cyclerSession(), c = s.state.cfg;
    expect(auraOf(s.state)).toBe(c.deliveryRadius);
    expect(seedsReady(s.state, 'relay')).toBe(0);
    s.state.total = CYCLER.stages[1].total;
    s.advance(1);
    expect(s.state.stage).toBe(2);
    expect(s.events.filter((e) => e.type === 'stage').map((e) => e.type === 'stage' && e.stage)).toEqual([1, 2]);
    expect(auraOf(s.state)).toBeCloseTo(c.deliveryRadius * CYCLER.auraGrow, 12);
    expect([seedsReady(s.state, 'relay'), seedsReady(s.state, 'gate')]).toEqual([1, 0]);
    // Every fourth slot can be a heavy probe from stage 3: flown unless a light one is asked for.
    expect(nextHeavy(s.state)).toBe(false);
    expect(canLaunch(s.state, 'heavy')).toBe(false);
    s.state.total = CYCLER.stages[2].total; s.state.slots = 9;
    s.advance(1);
    expect(nextHeavy(s.state)).toBe(true);
    s.commitAction({ kind: 'launch', ...heading(s, 1), dv: 5, load: 'light' });
    launch(s, 2, 5); launch(s, 2.5, 5);
    s.commitAction({ kind: 'launch', ...heading(s, 3), dv: 5, load: 'heavy' });
    s.advance(1);
    // (two of nine slots: a third heavy one is not to be had)
    expect(s.state.probes.map((p) => p.heavy)).toEqual([false, true, true]);
    s.state.total = CYCLER.stages[4].total;
    s.advance(1);
    expect([s.state.stage, seedsReady(s.state, 'relay'), seedsReady(s.state, 'gate')]).toEqual([5, 2, 1]);
    // No stages at all with the scale at nothing.
    const q = cyclerSession({ ...cyclerConfig(), stageScale: 0 });
    q.state.total = 1e6; q.advance(1);
    expect(q.state.stage).toBe(0);
  });

  it('an orbit in closed form is the ellipse the engine flies round the star alone, either way round', () => {
    const c = cyclerConfig(), dt = 1 / 120, at = { x: 0, y: 0 };
    for (const [x, y, vx, vy] of [[230, 0, 0, 34.2], [-120, 200, 30, 12], [150, -90, 8, -44], [260, 40, -6, -30]]) {
      const w = buildWorld(CYCLER.star, []);
      w.schedule({ kind: 'spawn', step: 0, body: makeShip(100, x, y, vx, vy, 0.5, 20) });
      w.advance(1);
      const b = w.body(100)!, d = deployOrbit(c, w.step, dt, b)!;
      expect(d.snap).toBe(0);
      orbitAt(d.orbit, w.step, dt, at);
      // Where it is unfolded is where it was: rounding only.
      expect(Math.hypot(at.x - b.x, at.y - b.y)).toBeLessThan(1e-9);
      // A lap and a half on: the engine's leapfrog at this step drifts along the track by about 1e-4 of a unit
      // a lap at these speeds; 0.01 is far inside telling the two ways round apart (hundreds of units).
      w.advance(Math.round((1.5 * 2 * Math.PI) / Math.abs(d.orbit.n) / dt));
      orbitAt(d.orbit, w.step, dt, at);
      expect(Math.hypot(at.x - w.body(100)!.x, at.y - w.body(100)!.y)).toBeLessThan(0.01);
    }
    // Kepler's equation is solved to the last bits at the most stretched orbit allowed.
    const o = { a: 300, e: CYCLER.orbit.e, peri: 1, n: 0.1, m0: 0 };
    for (let k = 0; k < 400; k++) {
      orbitAt(o, k * 19, dt, at);
      const r = Math.hypot(at.x, at.y), th = Math.atan2(at.y, at.x) - o.peri;
      expect(r).toBeCloseTo((o.a * (1 - o.e * o.e)) / (1 + o.e * Math.cos(th)), 8);
    }
    // Not kept: open, through the star, out past the edge.
    expect(deployOrbit(c, 0, dt, { x: 200, y: 0, vx: 0, vy: 60 })).toBeNull();
    expect(deployOrbit(c, 0, dt, { x: 200, y: 0, vx: 0, vy: 8 })).toBeNull();
    expect(deployOrbit(c, 0, dt, { x: 500, y: 0, vx: 0, vy: 24 })).toBeNull();
  });

  /** A seed put straight onto a circle at `r`, `ahead` radians round, and unfolded there. */
  const station = (s: CyclerSession, kind: SeedKind, r: number, ahead: number) => {
    const v = Math.sqrt(CYCLER.star.mass / r), id = put(s, r * Math.cos(ahead), r * Math.sin(ahead), -v * Math.sin(ahead), v * Math.cos(ahead));
    s.state.probes.find((p) => p.id === id)!.seed = kind;
    s.advance(1);
    s.commitAction({ kind: 'deploy', probe: id });
    s.advance(1);
    return s.state.stations.at(-1)!;
  };

  it('a seed is flung, unfolds into a relay that takes ore far from home, and folds up again; all of it replays', () => {
    const s = cyclerSession(), c = s.state.cfg, at = { x: 0, y: 0 };
    s.state.stage = 2;
    const start = s.checkpoint();
    // A seed has no slot of its own to take, and there is only the one.
    s.commitAction({ kind: 'launch', ...heading(s, 0.2), dv: 9, load: 'relay' });
    s.commitAction({ kind: 'launch', ...heading(s, 0.4), dv: 9, load: 'relay' });
    s.commitAction({ kind: 'launch', ...heading(s, 0.4), dv: 9, load: 'gate' });
    s.advance(1);
    expect(s.state.probes.map((p) => p.seed)).toEqual(['relay']);
    expect([slotsReady(s.state), seedsReady(s.state, 'relay')]).toEqual([c.startProbes, 0]);
    expect(s.world.body(100)!.fuel).toBe(c.seedTank);
    // It skims nothing on the way out through the belt.
    s.advance(120 * 12);
    expect(s.state.probes[0].cargo).toBe(0);
    const b = { ...s.world.body(100)! }, want = deployOrbit(c, s.step, 1 / 120, b)!;
    s.commitAction({ kind: 'deploy', probe: 100 });
    s.advance(1);
    const y = s.state.stations[0];
    expect([y.id, y.kind, s.state.probes.length, s.world.body(100)]).toEqual([FIRST_STATION, 'relay', 0, undefined]);
    expect(y.orbit).toEqual(want.orbit);
    expect(seedsReady(s.state, 'relay')).toBe(0);
    // A loaded probe keeping it company hands over, and is topped up.
    orbitAt(y.orbit, s.step, 1 / 120, at);
    const x0 = at.x, y0 = at.y;
    orbitAt(y.orbit, s.step - 1, 1 / 120, at);
    const id = put(s, x0 + 3, y0, (x0 - at.x) * 120, (y0 - at.y) * 120, 10);
    s.advance(1);
    s.world.schedule({ kind: 'fuel', ship: id, step: s.step, fuel: 5 });
    s.advance(240);
    expect(s.state.total).toBeCloseTo(10, 9);
    expect(y.relayed).toBeCloseTo(10, 9);
    expect(s.events.some((e) => e.type === 'deliver' && e.at === y.id)).toBe(true);
    expect(s.world.body(id)!.fuel).toBeGreaterThan(15);
    // The road ahead shows the station as a place to come home to.
    s.state.probes[0].cargo = 5; s.state.probes[0].worth = 5;
    const f = predict(s.world, [], 600, 8, [id], false, id);
    expect(readPath(s.state, s.world, f, id, 0, -1e6, 5).returnAt).toContain(y.id);
    // Folded up: nothing is there, and the seed is at Tide again after a while.
    s.commitAction({ kind: 'reclaim', station: y.id });
    s.advance(2);
    expect([s.state.stations.length, seedsReady(s.state, 'relay')]).toEqual([0, 0]);
    s.advance(CYCLER.reclaimCooldown * 120);
    expect(seedsReady(s.state, 'relay')).toBe(1);
    expect(s.events.some((e) => e.type === 'seed')).toBe(true);
    // A seed called home in flight comes back too.
    s.commitAction({ kind: 'launch', ...heading(s, 1), dv: 6, load: 'relay' });
    s.advance(200);
    s.commitAction({ kind: 'retire', probe: s.state.probes.find((p) => p.seed)!.id });
    s.advance(CYCLER.seedCooldown * 120 + 2);
    expect(seedsReady(s.state, 'relay')).toBe(1);
    const r = ToySession.replay(start, s.log, cyclerRules);
    // (what the test put in by hand is not in the log: only as far as the unfolding)
    const upTo = 120 * 12 + 2;
    const again = cyclerSession();
    again.state.stage = 2;
    again.log = s.log.filter((e) => e.step < upTo);
    again.advance(upTo);
    r.log = again.log.slice();
    r.advance(upTo);
    same(again, r);
    expect(r.state.stations[0].orbit).toEqual(want.orbit);
  });

  it('a seed unfolded near a planet\'s L4 or L5 settles onto it', () => {
    const s = cyclerSession(), c = s.state.cfg, at = { x: 0, y: 0 }, l = lagrange().find((q) => q.planet === 4 && q.side === 1)!;
    s.state.stage = 2;
    orbitAt(l.orbit, 1, 1 / 120, at);
    const id = put(s, at.x + c.snapRadius * 0.6, at.y, 3, 20);
    s.state.probes[0].seed = 'relay';
    s.advance(1);
    s.commitAction({ kind: 'deploy', probe: id });
    s.advance(1);
    expect(s.state.stations[0].snap).toBe(4);
    // Sixty degrees ahead of Atlas, a lap later as now.
    s.advance(120 * 200);
    const a = s.world.body(4)!;
    orbitAt(s.state.stations[0].orbit, s.step, 1 / 120, at);
    expect(Math.hypot(at.x - a.x, at.y - a.y)).toBeCloseTo(a.rail!.r, 6);
    expect(Math.hypot(at.x, at.y)).toBeCloseTo(a.rail!.r, 9);
  });

  it('a gate pushes whatever threads it, once a pass, for nothing; the preview bends exactly as the probe will', () => {
    const s = cyclerSession(), c = s.state.cfg, dt = 1 / 120, r = 240;
    s.state.stage = 5;
    const gate = station(s, 'gate', r, 0.9), relay = station(s, 'relay', r, 0.6);
    expect([gate.kind, relay.kind, seedsReady(s.state, 'gate')]).toEqual(['gate', 'relay', 0]);
    // Turned to push outward.
    s.commitAction({ kind: 'aimGate', station: gate.id, turn: -Math.PI / 2 });
    s.advance(1);
    // A probe on the same circle the other way round: head on through the gate, then on past the relay.
    const v = Math.sqrt(CYCLER.star.mass / r), id = put(s, r * Math.cos(1.25), r * Math.sin(1.25), v * Math.sin(1.25), -v * Math.cos(1.25), 4);
    // Attuned: a gate's push is not a hand on it, and doesn't undo that.
    s.state.probes.find((p) => p.id === id)!.streak = c.attuneAfter;
    s.advance(1);
    const start = s.checkpoint(), N = 120 * 30;
    const f = cyclerForecast(s.state, s.world, id, [], 8, N / 8 + 2);
    f.extend(s.step + N);
    const pred = f.prediction(), plain = predict(s.world, [], N, 8, [id], false, id);
    const fuel = s.world.body(id)!.fuel;
    s.events.length = 0;
    let bent = 0;
    for (let i = 0; i < pred.steps.length; i++) {
      s.advance(pred.steps[i] - s.step);
      const b = s.world.body(id)!;
      expect([b.x, b.y]).toEqual([pred.tracks.get(id)![2 * i], pred.tracks.get(id)![2 * i + 1]]);
      bent = Math.max(bent, Math.hypot(b.x - plain.tracks.get(id)![2 * i], b.y - plain.tracks.get(id)![2 * i + 1]));
    }
    expect(pred.steps.length).toBe(N / 8 + 1);
    // Once, though it was inside the gate for many steps; and the push was real, outward, and free.
    const fired = s.events.filter((e) => e.type === 'gate');
    expect(fired).toEqual([{ type: 'gate', probe: id, station: gate.id }]);
    expect(bent).toBeGreaterThan(20);
    expect(s.world.body(id)!.fuel).toBeCloseTo(fuel, 9);
    expect(s.state.probes.find((p) => p.id === id)!.streak).toBeGreaterThanOrEqual(c.attuneAfter);
    expect(s.events.some((e) => e.type === 'detune')).toBe(false);
    // The road shows the gate it threads and the relay it comes home to.
    const read = readPath(start.state, start.world, pred, id, 0, -1e6, 4);
    expect(read.gateAt).toEqual([gate.id]);
    expect(read.returnAt).toContain(relay.id);
    // The push is along the gate's axis at that moment.
    const at = s.events.length, replayed = ToySession.replay(start, s.log, cyclerRules);
    replayed.advance(s.step - replayed.step);
    same(s, replayed);
    expect(at).toBeGreaterThan(0);
    const w = start.world.clone();
    let before = { vx: 0, vy: 0 }, kick: number[] | null = null;
    const inside = start.state.probes.find((p) => p.id === id)!.inGate.slice(), hook = cyclerForecast(start.state, w, id, [], 8).after!;
    expect(inside.every((q) => !q)).toBe(true);
    for (let i = 0; i < N && !kick; i++) {
      const b = w.body(id)!;
      const had = w.pending.some((q) => q.kind === 'impulse');
      before = { vx: b.vx, vy: b.vy };
      const axis = gateAxis(gate, w.step, dt);
      w.advance(1);
      if (had) kick = [w.body(id)!.vx - before.vx, w.body(id)!.vy - before.vy, axis];
      hook(w);
    }
    // (gravity over one step is in there too: about 0.04 u/s at this radius, against a push of 5)
    expect(Math.hypot(kick![0] - c.gateDv * Math.cos(kick![2]), kick![1] - c.gateDv * Math.sin(kick![2]))).toBeLessThan(0.1);
  });

  it('flow is what Tide took in over the last minute, and a high flow can begin a late stage early', () => {
    const s = cyclerSession(), r = 177, v = Math.sqrt(CYCLER.star.mass / r);
    // Meets Tide twice a lap, loaded each time.
    const id = put(s, r, 0, 0, -v), p = () => s.state.probes.find((q) => q.id === id)!;
    const start = s.checkpoint();
    let took = 0;
    const run = (q: CyclerSession, secs: number) => { for (let i = 0; i < 120 * secs; i++) { q.stepOnce(); if (q.state.probes[0].cargo === 0) { q.state.probes[0].cargo = 6; q.state.probes[0].worth = 60; } } };
    run(s, 50);
    took = s.state.total;
    expect(took).toBeGreaterThan(100);
    // Less than a minute in, everything is still in the window.
    expect(flowOf(s.state)).toBeCloseTo(took, 6);
    expect(p().id).toBe(id);
    run(s, 100);
    // Later: only the last minute, which is less than everything and not nothing.
    expect(flowOf(s.state)).toBeLessThan(s.state.total - 50);
    expect(flowOf(s.state)).toBeGreaterThan(50);
    expect(s.state.flow.peak).toBeGreaterThanOrEqual(flowOf(s.state) - 1e-6);
    expect(s.state.flow.buckets.reduce((a, b) => a + b, 0)).toBeCloseTo(flowOf(s.state), 6);
    // Left alone it runs down to nothing; the best minute is remembered.
    s.commitAction({ kind: 'retire', probe: id });
    const peak = s.state.flow.peak;
    s.advance(120 * 62);
    expect(flowOf(s.state)).toBe(0);
    expect(s.state.flow.peak).toBe(peak);
    // The same from the checkpoint.
    const again = ToySession.replay(start, s.log, cyclerRules);
    run(again, 150);
    again.advance(120 * 62);
    same(s, again);
    // Stage 4 by its best minute, long before the total would do it.
    const q = cyclerSession();
    q.state.total = CYCLER.stages[2].total;
    q.advance(1);
    expect(q.state.stage).toBe(3);
    q.state.flow.peak = CYCLER.stages[3].flow!;
    q.advance(1);
    expect(q.state.stage).toBe(4);
  });
});
