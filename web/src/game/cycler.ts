// Toy 1, "cycler" (docs/toy-cycler-skimming.md): probes that never stop. They skim ore off rocks they pass, and
// beam it home and recharge whenever they swing through Tide's aura. Everything here sits on top of
// World.step and never touches a probe's motion.
//
// Rocks are not engine bodies: they ride closed-form tracks. They would pull on nothing you could see
// (0.05 against the star's 270,000), a probe can't crash into the thing it is meant to brush past, and a
// preview can ask where a rock will be without simulating it.

import type { Prediction } from '../sim/predict';
import { makeShip, World, type Body, type SimEvent } from '../sim/world';
import { buildWorld, orbitRate, prng, ToySession, trackAt, without, type PlanetSpec, type ToyRules, type Track } from './toysystem';

export const TIDE = 2, DUNE = 3, ATLAS = 4;
export const FIRST_PROBE = 100;

export interface CyclerConfig {
  /** How far a rock's skim halo reaches, game units. */
  skimRadius: number;
  /** Ore a second at the centre of a halo, at a matched speed. */
  skimRate: number;
  /** Relative speed at which skimming falls to nothing extra (its floor is a quarter), u/s. */
  skimPace: number;
  /** Most ore a probe holds. */
  cargoCap: number;
  /** Tide's aura: beaming and recharging happen inside it. */
  deliveryRadius: number;
  /** Ore a second beamed home inside the aura. */
  beamRate: number;
  /** Nudge Δv a second regained inside the aura. */
  rechargeRate: number;
  /** Nudge Δv a probe holds. */
  probeTank: number;
  /** Fastest launch, as speed left once clear of Tide. */
  maxLaunchDv: number;
  /** Biggest single nudge. */
  maxNudgeDv: number;
  /** Clock rate while a finger is down on a launch / on a nudge. */
  aimTimeScale: number;
  nudgeTimeScale: number;
  /** How far ahead the preview looks, game seconds. */
  previewSec: number;
  startProbes: number;
  maxProbes: number;
  /** Worth that lights the first extra slot, and how much more each next one takes. */
  slotGoal: number;
  slotGrow: number;
  /** Nudge Δv from a slingshot at Dune or Atlas. */
  slingshotCharge: number;
  /** Rocks left alone for a minute grow back this much ore a second; 'finite': they don't. */
  renewal: 'slow-regen' | 'finite';
  regenRate: number;
  /** Clock rate with no finger down. */
  speed: number;
  /** Pull back like a slingshot (true) or drag where you want to go. */
  slingshotDrag: boolean;
}

export function cyclerConfig(): CyclerConfig {
  return {
    skimRadius: 24, skimRate: 18, skimPace: 45, cargoCap: 40,
    deliveryRadius: 50, beamRate: 45, rechargeRate: 18,
    probeTank: 20, maxLaunchDv: 14, maxNudgeDv: 10,
    aimTimeScale: 0.2, nudgeTimeScale: 0.15, previewSec: 90,
    startProbes: 3, maxProbes: 10, slotGoal: 70, slotGrow: 1.35,
    slingshotCharge: 2, renewal: 'slow-regen', regenRate: 0.15,
    speed: 1, slingshotDrag: true,
  };
}

export const CYCLER = {
  star: { mass: 270_000, radius: 16 },
  /** The radius that shows everything. */
  extent: 410,
  /** Past this a probe is gone. */
  lost: 410 * 1.4,
  /** A probe starts this far from Tide's middle. */
  pad: 18,
  /** No delivery this soon after launch, s. */
  launchGrace: 3,
  /** A slot lights again this long after its probe is lost, s. */
  cooldown: 2,
  /** A slingshot counts inside this many planet radii. */
  slingZone: 5.5,
  /** How big each planet is drawn. */
  drawn: { [TIDE]: 10, [DUNE]: 9, [ATLAS]: 13 } as Record<number, number>,
  /** A rock regrows after being left alone this long, s. */
  regenAfter: 60,
  /** Thrust of a nudge, u/s². */
  nudgeAccel: 60,
  innerRocks: 14,
  belt: [205, 30],
  /**
   * Lighter than the spec's, and solid only at the core (`radius`; they are drawn at `drawn`). With the spec's
   * masses 98 in 100 launches were lost within five minutes: planets at 2-5% of the star's mass undo any loop in
   * a lap or two, and a loop that comes home comes slowly, so a heavy Tide pulls it in. Tide is a net, not a
   * well: loops through it stay closed. (scripts/cycler-probe.ts)
   */
  planets: [
    { id: TIDE, name: 'Tide', r: 165, mass: 1, radius: 0.5, phase: -1.2, color: [92, 170, 255] },
    { id: DUNE, name: 'Dune', r: 265, mass: 2000, radius: 5, phase: 0.6, color: [240, 176, 92] },
    { id: ATLAS, name: 'Atlas', r: 390, mass: 6000, radius: 8, phase: 2.4, color: [132, 122, 235] },
  ] as PlanetSpec[],
};

const SLINGERS = [DUNE, ATLAS];

export interface Rock extends Track { radius: number; grade: number; cap: number; ore: number; /** Step it was last skimmed at. */ touched: number }

export interface Probe {
  id: number;
  born: number;
  cargo: number;
  /** What the cargo is worth (ore × grade). */
  worth: number;
  /** Per slinger: distance a step ago while inside its zone (Infinity outside), and whether this pass has counted. */
  near: number[];
  slung: boolean[];
}

export interface CyclerState {
  cfg: CyclerConfig;
  rocks: Rock[];
  probes: Probe[];
  slots: number;
  /** Steps at which lost probes' slots light again. */
  cooling: number[];
  nextId: number;
  /** Worth toward the next slot, what it takes, and all ever brought home. */
  banked: number;
  goal: number;
  total: number;
}

export type CyclerAction =
  /** (dx, dy): unit direction; dv: speed left once clear of Tide. */
  | { kind: 'launch'; dx: number; dy: number; dv: number }
  | { kind: 'retire'; probe: number };

export type CyclerEvent =
  | { type: 'skim'; probe: number; rock: number; amount: number; grade: number }
  | { type: 'deliver'; probe: number; amount: number; worth: number }
  | { type: 'slingshot'; probe: number; planet: number; closeness: number }
  | { type: 'launch'; probe: number }
  | { type: 'lost'; probe: number; why: 'crash' | 'escape' | 'retire'; x: number; y: number; vx: number; vy: number }
  | { type: 'slot'; slots: number };

/** Steps between one probe's skim and deliver events: a stream of sparks, not one a step. */
export const EVENT_EVERY = 12;

export function cloneCycler(s: CyclerState): CyclerState {
  return {
    ...s, rocks: s.rocks.map((r) => ({ ...r })), cooling: s.cooling.slice(),
    probes: s.probes.map((p) => ({ ...p, near: p.near.slice(), slung: p.slung.slice() })),
  };
}

export const slotsReady = (s: CyclerState) => s.slots - s.probes.length - s.cooling.length;

/** Ore a second a probe takes from a rock at distance `d` and relative speed `v`. Matched speeds take four times a fast crossing's. */
export function skimFlow(c: CyclerConfig, d: number, v: number): number {
  if (d >= c.skimRadius) return 0;
  return c.skimRate * (1 - d / c.skimRadius) * Math.min(1, Math.max(0.25, 1.2 - v / c.skimPace));
}

/** The probe a launch at `step` makes: just off Tide, its launcher having paid the climb out. */
export function probeBody(w: World, c: CyclerConfig, id: number, step: number, dx: number, dy: number, dv: number): Body {
  const t = w.body(TIDE)!, rail = t.rail!, at = { x: 0, y: 0 };
  trackAt(rail, step, w.config.dt, at);
  const d = CYCLER.pad;
  // The climb is only as far as Tide's pull reaches (its Hill radius): paid to infinity, a light Tide would throw too hard.
  const reach = rail.r * Math.cbrt(t.mass / (3 * CYCLER.star.mass));
  const v = Math.sqrt(dv * dv + 2 * w.config.G * t.mass * Math.max(0, 1 / d - 1 / Math.max(d, reach)));
  const b = makeShip(id, at.x + dx * d, at.y + dy * d, -rail.w * at.y + dx * v, rail.w * at.x + dy * v, 0.5, c.probeTank);
  b.departing = TIDE;
  return b;
}

const at = { x: 0, y: 0 };

function lose(s: CyclerState, w: World, p: Probe, why: 'crash' | 'escape' | 'retire', out: CyclerEvent[]) {
  const b = w.body(p.id)!;
  out.push({ type: 'lost', probe: p.id, why, x: b.x, y: b.y, vx: b.vx, vy: b.vy });
  s.cooling.push(w.step + Math.round(CYCLER.cooldown / w.config.dt));
}

export const cyclerRules: ToyRules<CyclerState, CyclerAction, CyclerEvent> = {
  clone: cloneCycler,

  apply(s, w, a, out) {
    if (a.kind === 'launch') {
      if (slotsReady(s) <= 0) return w;
      const id = s.nextId++;
      w.schedule({ kind: 'spawn', step: w.step, body: probeBody(w, s.cfg, id, w.step, a.dx, a.dy, a.dv) });
      s.probes.push({ id, born: w.step, cargo: 0, worth: 0, near: SLINGERS.map(() => Infinity), slung: SLINGERS.map(() => false) });
      out.push({ type: 'launch', probe: id });
      return w;
    }
    const p = s.probes.find((q) => q.id === a.probe);
    if (!p || !w.body(p.id)) return w;
    lose(s, w, p, 'retire', out);
    s.probes = s.probes.filter((q) => q !== p);
    return without(w, [p.id]);
  },

  postStep(s, w, _events, out) {
    const c = s.cfg, dt = w.config.dt, step = w.step;
    while (s.cooling.length && s.cooling[0] <= step) s.cooling.shift();
    const tide = w.body(TIDE)!;
    let gone: number[] | null = null;
    for (const p of s.probes) {
      const b = w.body(p.id)!;
      const r = Math.hypot(b.x, b.y);
      if (b.attach || r > CYCLER.lost) {
        lose(s, w, p, b.attach ? 'crash' : 'escape', out);
        (gone ??= []).push(p.id);
        continue;
      }
      const tell = (step + p.id) % EVENT_EVERY === 0;

      // Skim: every rock in reach gives, nearer and slower gives more.
      if (p.cargo < c.cargoCap) {
        for (let k = 0; k < s.rocks.length; k++) {
          const q = s.rocks[k];
          if (!(q.ore > 0) || Math.abs(q.r - r) >= c.skimRadius) continue;
          trackAt(q, step, dt, at);
          const d = Math.hypot(b.x - at.x, b.y - at.y);
          if (d >= c.skimRadius) continue;
          const v = Math.hypot(b.vx + q.w * at.y, b.vy - q.w * at.x);
          const take = Math.min(q.ore, c.cargoCap - p.cargo, skimFlow(c, d, v) * dt);
          q.ore -= take;
          q.touched = step;
          p.cargo += take;
          p.worth += take * q.grade;
          if (tell && take > 0) out.push({ type: 'skim', probe: p.id, rock: k, amount: take * EVENT_EVERY, grade: q.grade });
        }
      }

      // Home: beam and recharge while passing.
      const dT = Math.hypot(b.x - tide.x, b.y - tide.y);
      if (dT < c.deliveryRadius && (step - p.born) * dt > CYCLER.launchGrace) {
        if (p.cargo > 0) {
          const amount = Math.min(p.cargo, c.beamRate * dt);
          const worth = amount >= p.cargo ? p.worth : (p.worth * amount) / p.cargo;
          p.cargo -= amount;
          p.worth -= worth;
          s.banked += worth;
          s.total += worth;
          if (tell || p.cargo === 0) out.push({ type: 'deliver', probe: p.id, amount, worth });
        }
        if (b.fuel < c.probeTank) w.schedule({ kind: 'fuel', ship: p.id, step, fuel: Math.min(c.probeTank, b.fuel + c.rechargeRate * dt) });
      }

      for (let k = 0; k < SLINGERS.length; k++) {
        const g = w.body(SLINGERS[k])!, zone = CYCLER.drawn[g.id] * CYCLER.slingZone;
        const d = Math.hypot(b.x - g.x, b.y - g.y);
        if (d >= zone) { p.near[k] = Infinity; p.slung[k] = false; continue; }
        if (d > p.near[k] && !p.slung[k]) {
          p.slung[k] = true;
          out.push({ type: 'slingshot', probe: p.id, planet: SLINGERS[k], closeness: 1 - p.near[k] / zone });
          if (c.slingshotCharge > 0 && b.fuel < c.probeTank) w.schedule({ kind: 'fuel', ship: p.id, step, fuel: Math.min(c.probeTank, b.fuel + c.slingshotCharge) });
        }
        p.near[k] = d;
      }
    }
    if (gone) {
      const ids = gone;
      s.probes = s.probes.filter((p) => !ids.includes(p.id));
      w = without(w, ids);
    }
    while (s.banked >= s.goal) {
      s.banked -= s.goal;
      s.goal *= c.slotGrow;
      if (s.slots < c.maxProbes) s.slots++;
      out.push({ type: 'slot', slots: s.slots });
    }
    if (c.renewal === 'slow-regen' && step % EVENT_EVERY === 0) {
      const add = c.regenRate * dt * EVENT_EVERY, wait = CYCLER.regenAfter / dt;
      for (const q of s.rocks) if (q.ore < q.cap && step - q.touched > wait) q.ore = Math.min(q.cap, q.ore + add);
    }
    return w;
  },
};

export type CyclerSession = ToySession<CyclerState, CyclerAction, CyclerEvent>;

export function cyclerSession(cfg: CyclerConfig = cyclerConfig()): CyclerSession {
  const M = CYCLER.star.mass, rnd = prng(20261), rocks: Rock[] = [];
  const rock = (r: number, phase: number, radius: number, grade: number, ore: number, w = orbitRate(M, r)) =>
    rocks.push({ r, w, phase, radius, grade, cap: ore, ore, touched: -1e9 });
  // Belts go all the way round, in gentle clumps: any orbit that crosses one meets something.
  for (let k = 0; k < CYCLER.innerRocks; k++) rock(112 + 18 * rnd(), ((k + 0.35 * Math.sin(k * 1.8) + 0.3 * rnd()) / CYCLER.innerRocks) * 2 * Math.PI, 1.8 + 0.8 * rnd(), 1, 60);
  for (let k = 0; k < 28; k++) rock(CYCLER.belt[0] + CYCLER.belt[1] * rnd(), ((k + 0.35 * Math.sin(k * 1.8) + 0.3 * rnd()) / 28) * 2 * Math.PI, 2 + rnd(), 1, 80);
  for (let k = 0; k < 24; k++) rock(315 + 45 * rnd(), ((k + 0.5 * Math.sin(k * 1.3) + 0.3 * rnd()) / 24) * 2 * Math.PI, 2.5 + 1.5 * rnd(), 3, 140);
  const atlas = CYCLER.planets.find((p) => p.id === ATLAS)!;
  for (const side of [1, -1]) {
    for (let k = 0; k < 6; k++) rock(atlas.r - 14 + 28 * rnd(), atlas.phase + side * (Math.PI / 3) + (k - 2.5) * 0.055, 3 + rnd(), 5, 200, orbitRate(M, atlas.r));
  }
  const state: CyclerState = { cfg, rocks, probes: [], slots: cfg.startProbes, cooling: [], nextId: FIRST_PROBE, banked: 0, goal: cfg.slotGoal, total: 0 };
  return new ToySession(buildWorld(CYCLER.star, CYCLER.planets), state, cyclerRules);
}

/** What a predicted path meets, sample by sample: what the preview ribbon is painted with. */
export interface PathReading {
  /** Ore a second skimmed at each sample. */
  glow: Float32Array;
  /** The slinger whose zone each sample is in, or 0. */
  sling: Uint8Array;
  /** Each pass through Tide's aura, at its nearest: sample index. */
  returns: number[];
  /** Per rock: the sample it is best skimmed at (-1: never), and how much it gives. */
  rockAt: Int32Array;
  rockOre: Float32Array;
}

/**
 * Reads a predicted path of one probe: rocks and Tide are looked up where they will be. Close to the real
 * rules but sampled every few steps, so amounts are estimates; the path itself is exact. `from`: the first
 * sample that counts. `born`: launch step (deliveries wait a moment after it).
 */
export function readPath(s: CyclerState, w: World, pred: Prediction, id: number, from: number, born: number, cargo0: number): PathReading {
  const c = s.cfg, dt = w.config.dt, track = pred.tracks.get(id)!, n = pred.steps.length;
  const glow = new Float32Array(n), sling = new Uint8Array(n), returns: number[] = [];
  const rockAt = new Int32Array(s.rocks.length).fill(-1), rockOre = new Float32Array(s.rocks.length), best = new Float32Array(s.rocks.length);
  const tide = w.body(TIDE)!.rail!, slingers = SLINGERS.map((k) => w.body(k)!);
  let cargo = cargo0, inside = -1, insideD = Infinity;
  for (let i = from; i < n; i++) {
    const x = track[2 * i], y = track[2 * i + 1], step = pred.steps[i], r = Math.hypot(x, y);
    const j = i + 1 < n ? i : Math.max(from, i - 1), span = (pred.steps[Math.min(n - 1, j + 1)] - pred.steps[j]) * dt;
    const vx = span > 0 ? (track[2 * (j + 1)] - track[2 * j]) / span : 0, vy = span > 0 ? (track[2 * (j + 1) + 1] - track[2 * j + 1]) / span : 0;
    if (cargo < c.cargoCap) {
      for (let k = 0; k < s.rocks.length; k++) {
        const q = s.rocks[k];
        if (Math.abs(q.r - r) >= c.skimRadius || rockOre[k] >= q.ore) continue;
        trackAt(q, step, dt, at);
        const d = Math.hypot(x - at.x, y - at.y);
        if (d >= c.skimRadius) continue;
        const flow = skimFlow(c, d, Math.hypot(vx + q.w * at.y, vy - q.w * at.x)), take = Math.min(q.ore - rockOre[k], c.cargoCap - cargo, flow * span);
        if (!(take > 0)) continue;
        glow[i] += flow;
        cargo += take;
        rockOre[k] += take;
        if (flow > best[k]) { best[k] = flow; rockAt[k] = i; }
      }
    }
    trackAt(tide, step, dt, at);
    const dT = Math.hypot(x - at.x, y - at.y);
    if (dT < c.deliveryRadius && (step - born) * dt > CYCLER.launchGrace) {
      cargo = Math.max(0, cargo - c.beamRate * span);
      if (inside < 0 || dT < insideD) { inside = i; insideD = dT; }
    } else if (inside >= 0) { returns.push(inside); inside = -1; insideD = Infinity; }
    for (const g of slingers) {
      trackAt(g.rail!, step, dt, at);
      if (Math.hypot(x - at.x, y - at.y) < CYCLER.drawn[g.id] * CYCLER.slingZone) sling[i] = g.id;
    }
  }
  if (inside >= 0) returns.push(inside);
  return { glow, sling, returns, rockAt, rockOre };
}

/** The first collision a prediction holds for `id`. */
export function crashIn(pred: Prediction, id: number): Extract<SimEvent, { type: 'collision' }> | undefined {
  for (const e of pred.events) if (e.type === 'collision' && e.body === id) return e;
  return undefined;
}
