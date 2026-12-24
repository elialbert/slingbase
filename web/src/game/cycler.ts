// The game, "cycler" (docs/toy-cycler-skimming.md): probes that never stop. They skim ore off rocks they pass, and
// beam it home and recharge whenever they swing through Tide's aura. Everything here sits on top of
// World.step and never touches a probe's motion.
//
// Rocks are not engine bodies: they ride closed-form tracks. They would pull on nothing you could see
// (0.05 against the star's 270,000), a probe can't crash into the thing it is meant to brush past, and a
// preview can ask where a rock will be without simulating it.
//
// The system changes as it is played (all of it rules, so all of it replays): comets pass through trailing rich
// dust, a probe that keeps coming home untouched attunes, a slingshot overdrives the skim for a while, and
// what Tide has banked wakes things up in stages (`CYCLER.stages`): a wider aura, relay buoys at Dune's and
// Atlas's L4 that take ore and recharge far from home, and heavy probes.

import type { Prediction } from '../sim/predict';
import { makeShip, World, type Body, type SimEvent } from '../sim/world';
import { buildWorld, orbitRate, prng, ToySession, trackAt, without, type PlanetSpec, type ToyRules, type Track } from './toysystem';

export const TIDE = 2, DUNE = 3, ATLAS = 4;
/** Relay buoys: places to deliver that are not engine bodies. */
export const RELAY_DUNE = 10, RELAY_ATLAS = 11;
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
  /** Comets pass through, about this many seconds apart; the first comes after `cometFirst`. */
  comets: boolean;
  cometEvery: number;
  cometFirst: number;
  /** Deliveries in a row with no nudge between that attune a probe, and how much further it then skims. */
  attuneAfter: number;
  attuneReach: number;
  /** After a slingshot: skimming is `overdriveBoost` times faster for this long, s. */
  overdriveSec: number;
  overdriveBoost: number;
  /** Scales what Tide must bank for each stage (`CYCLER.stages`); 0: no stages. */
  stageScale: number;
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
    comets: true, cometEvery: 62, cometFirst: 38,
    attuneAfter: 3, attuneReach: 1.2, overdriveSec: 15, overdriveBoost: 2, stageScale: 1,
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
  /** A heavy probe's: slower to turn, a hold three times the size, a wider halo. */
  heavyAccel: 24,
  heavyHold: 3,
  heavyReach: 1.5,
  /**
   * All Tide has ever banked that starts each stage: 1 a wider aura, 2 the relay at Dune's L4 wakes, 3 every
   * fourth slot flies a heavy probe, 4 the relay among Atlas's leading trojans wakes.
   */
  stages: [120, 400, 900, 1800],
  /** Tide's aura from stage 1. */
  auraGrow: 1.25,
  relays: [
    { id: RELAY_DUNE, planet: DUNE, stage: 2, radius: 40 },
    { id: RELAY_ATLAS, planet: ATLAS, stage: 4, radius: 40 },
  ],
  /** A comet: dust motes behind the head, this far apart in time (s); ore in the head and in each mote; how much further its dust reaches than a rock's. */
  comet: { motes: 10, lag: 0.2, head: 16, ore: 8, reach: 1.5 },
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
  heavy: boolean;
  /** Deliveries in a row with no nudge between. */
  streak: number;
  /** Ore handed over during the pass it is in. */
  gave: number;
  /** Step its overdrive ends. */
  over: number;
  /** All it has ever handed over, as worth. */
  brought: number;
}

export function newProbe(id: number, born: number, heavy = false): Probe {
  return { id, born, cargo: 0, worth: 0, near: SLINGERS.map(() => Infinity), slung: SLINGERS.map(() => false), heavy, streak: 0, gave: 0, over: -1, brought: 0 };
}

export const attuned = (p: Probe, c: CyclerConfig) => p.streak >= c.attuneAfter;
export const holdOf = (p: { heavy: boolean }, c: CyclerConfig) => c.cargoCap * (p.heavy ? CYCLER.heavyHold : 1);
/**
 * Does a hold take ore of this grade? Always while there is room. Full, only richer ore than it holds on
 * average: that much of what it had is thrown out for it, so a full probe still gains from a rich rock or a comet.
 */
export const takes = (cargo: number, worth: number, hold: number, grade: number) => cargo < hold || grade > worth / cargo + 1e-9;
/** How far a probe skims from. */
export const reachOf = (heavy: boolean, tuned: boolean, c: CyclerConfig) => c.skimRadius * (heavy ? CYCLER.heavyReach : 1) * (tuned ? c.attuneReach : 1);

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
  /** How many of `CYCLER.stages` have begun. */
  stage: number;
  /** The comet last seen (-1: none yet) and the ore left in its head and motes. */
  comet: { n: number; ore: number[] };
}

export type CyclerAction =
  /** (dx, dy): unit direction; dv: speed left once clear of Tide. */
  | { kind: 'launch'; dx: number; dy: number; dv: number }
  | { kind: 'retire'; probe: number };

export type CyclerEvent =
  /** `rock`: its index, or -1 - j for mote j of the comet. */
  | { type: 'skim'; probe: number; rock: number; amount: number; grade: number }
  /** `at`: TIDE or a relay. */
  | { type: 'deliver'; probe: number; amount: number; worth: number; at: number }
  | { type: 'slingshot'; probe: number; planet: number; closeness: number }
  | { type: 'launch'; probe: number; heavy: boolean }
  | { type: 'attune'; probe: number }
  | { type: 'detune'; probe: number }
  | { type: 'stage'; stage: number }
  | { type: 'comet'; n: number }
  | { type: 'lost'; probe: number; why: 'crash' | 'escape' | 'retire'; x: number; y: number; vx: number; vy: number }
  | { type: 'slot'; slots: number };

/** Steps between one probe's skim and deliver events: a stream of sparks, not one a step. */
export const EVENT_EVERY = 12;

export function cloneCycler(s: CyclerState): CyclerState {
  return {
    ...s, rocks: s.rocks.map((r) => ({ ...r })), cooling: s.cooling.slice(), comet: { n: s.comet.n, ore: s.comet.ore.slice() },
    probes: s.probes.map((p) => ({ ...p, near: p.near.slice(), slung: p.slung.slice() })),
  };
}

export const slotsReady = (s: CyclerState) => s.slots - s.probes.length - s.cooling.length;

/** From stage 3 every fourth slot is a heavy probe's: is the next launch one? */
export function nextHeavy(s: CyclerState): boolean {
  if (s.stage < 3) return false;
  let n = 0;
  for (const p of s.probes) if (p.heavy) n++;
  return n < Math.floor(s.slots / 4);
}

/** Tide's aura: wider from stage 1. */
export const auraOf = (s: CyclerState) => s.cfg.deliveryRadius * (s.stage >= 1 ? CYCLER.auraGrow : 1);

/** A relay's track: 60° ahead of its planet, at its L4. */
export function relayTrack(k: number): Track {
  const p = CYCLER.planets.find((q) => q.id === CYCLER.relays[k].planet)!;
  return (relayTracks[k] ??= { r: p.r, w: orbitRate(CYCLER.star.mass, p.r), phase: p.phase + Math.PI / 3 });
}
const relayTracks: Track[] = [];

/** Ore a second a probe takes from a rock at distance `d` and relative speed `v`. Matched speeds take four times a fast crossing's. */
export function skimFlow(c: CyclerConfig, d: number, v: number, reach = c.skimRadius): number {
  if (d >= reach) return 0;
  return c.skimRate * (1 - d / reach) * Math.min(1, Math.max(0.25, 1.2 - v / c.skimPace));
}

// ---- comets ----
//
// A comet is a pure function of its number: when it comes, and on what parabola (closed form, Barker's
// equation). Only what has been skimmed off it is state.

export interface CometPath { n: number; /** Periapsis: time (s), distance, direction from the star. */ t0: number; q: number; w: number; /** 1 with the planets, -1 against. */ dir: number; grade: number; /** Seconds either side of periapsis it is in the system. */ span: number }

let lastComet: (CometPath & { every: number; first: number }) | null = null;

export function cometPath(c: CyclerConfig, n: number): CometPath {
  // (one remembered: the rules ask for the same one every step)
  const m = lastComet;
  if (m && m.n === n && m.every === c.cometEvery && m.first === c.cometFirst) return m;
  const r = prng(7919 + n * 104729);
  const t0 = c.cometFirst + n * c.cometEvery + (r() - 0.5) * 0.2 * c.cometEvery, q = 80 + 100 * r(), w = 2 * Math.PI * r(), dir = r() < 0.8 ? 1 : -1, grade = 6 + Math.floor(3 * r());
  const D = Math.sqrt(CYCLER.lost / q - 1), span = (D + (D * D * D) / 3) / (2 * Math.sqrt(CYCLER.star.mass / (8 * q * q * q)));
  lastComet = { n, t0, q, w, dir, grade, span, every: c.cometEvery, first: c.cometFirst };
  return lastComet;
}

/** The comet in the system at `t` seconds, or null. */
export function cometNow(c: CyclerConfig, t: number): CometPath | null {
  if (!c.comets || !(c.cometEvery > 0)) return null;
  const n = Math.round((t - c.cometFirst) / c.cometEvery);
  for (const k of [n, n - 1, n + 1]) {
    if (k < 0) continue;
    const p = cometPath(c, k);
    if (Math.abs(t - p.t0) < p.span) return p;
  }
  return null;
}

/** Where a comet's head is at `t` seconds. */
export function cometAt(k: CometPath, t: number, out: { x: number; y: number }) {
  const B = 3 * Math.sqrt(CYCLER.star.mass / (8 * k.q * k.q * k.q)) * (t - k.t0), z = Math.cbrt(B + Math.sqrt(B * B + 1)), D = z - 1 / z;
  const x = k.q * (1 - D * D), y = 2 * k.q * D * k.dir, cw = Math.cos(k.w), sw = Math.sin(k.w);
  out.x = x * cw - y * sw;
  out.y = x * sw + y * cw;
}

const MOTES = CYCLER.comet.motes;
/** Head and motes at one moment: x, y, vx, vy each. */
const dust = new Float64Array(4 * MOTES);

function dustAt(k: CometPath, t: number, dt: number) {
  for (let j = 0; j < MOTES; j++) {
    const tj = t - j * CYCLER.comet.lag;
    cometAt(k, tj - dt, at);
    const x0 = at.x, y0 = at.y;
    cometAt(k, tj, at);
    dust[4 * j] = at.x; dust[4 * j + 1] = at.y; dust[4 * j + 2] = (at.x - x0) / dt; dust[4 * j + 3] = (at.y - y0) / dt;
  }
}

/** Further than this from the head, nothing of a comet is in reach. */
const TAIL = 320;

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

/** Puts `take` ore of `grade` in a hold: into the room there is, and for the rest in place of as much of what it held. */
function stow(p: { cargo: number; worth: number }, hold: number, take: number, grade: number) {
  const fresh = Math.min(take, Math.max(0, hold - p.cargo));
  if (take > fresh && p.cargo > 0) p.worth -= (take - fresh) * (p.worth / p.cargo);
  p.cargo += fresh;
  p.worth += take * grade;
}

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
      const id = s.nextId++, heavy = nextHeavy(s);
      w.schedule({ kind: 'spawn', step: w.step, body: probeBody(w, s.cfg, id, w.step, a.dx, a.dy, a.dv) });
      s.probes.push(newProbe(id, w.step, heavy));
      out.push({ type: 'launch', probe: id, heavy });
      return w;
    }
    const p = s.probes.find((q) => q.id === a.probe);
    if (!p || !w.body(p.id)) return w;
    lose(s, w, p, 'retire', out);
    s.probes = s.probes.filter((q) => q !== p);
    return without(w, [p.id]);
  },

  postStep(s, w, events, out) {
    const c = s.cfg, dt = w.config.dt, step = w.step;
    while (s.cooling.length && s.cooling[0] <= step) s.cooling.shift();
    const tide = w.body(TIDE)!, aura = auraOf(s);
    // A hand on a probe: it has to earn its attunement again.
    for (const e of events) {
      if (e.type !== 'burnStart') continue;
      const p = s.probes.find((q) => q.id === e.ship);
      if (!p) continue;
      if (attuned(p, c)) out.push({ type: 'detune', probe: p.id });
      p.streak = 0;
    }
    const comet = cometNow(c, step * dt);
    if (comet) {
      if (s.comet.n !== comet.n) {
        s.comet.n = comet.n;
        s.comet.ore = Array.from({ length: MOTES }, (_, j) => (j ? CYCLER.comet.ore : CYCLER.comet.head));
        out.push({ type: 'comet', n: comet.n });
      }
      dustAt(comet, step * dt, dt);
    }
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
      const hold = holdOf(p, c);
      {
        const reach = reachOf(p.heavy, attuned(p, c), c), boost = p.over > step ? c.overdriveBoost : 1;
        for (let k = 0; k < s.rocks.length; k++) {
          const q = s.rocks[k];
          if (!(q.ore > 0) || Math.abs(q.r - r) >= reach || !takes(p.cargo, p.worth, hold, q.grade)) continue;
          trackAt(q, step, dt, at);
          const d = Math.hypot(b.x - at.x, b.y - at.y);
          if (d >= reach) continue;
          const v = Math.hypot(b.vx + q.w * at.y, b.vy - q.w * at.x);
          const take = Math.min(q.ore, skimFlow(c, d, v, reach) * boost * dt);
          q.ore -= take;
          q.touched = step;
          stow(p, hold, take, q.grade);
          if (tell && take > 0) out.push({ type: 'skim', probe: p.id, rock: k, amount: take * EVENT_EVERY, grade: q.grade });
        }
        // A comet's dust: the same, from further off, and worth far more.
        if (comet && Math.hypot(b.x - dust[0], b.y - dust[1]) < TAIL) {
          const far = reach * CYCLER.comet.reach;
          for (let j = 0; j < MOTES; j++) {
            if (!(s.comet.ore[j] > 0) || !takes(p.cargo, p.worth, hold, comet.grade)) continue;
            const d = Math.hypot(b.x - dust[4 * j], b.y - dust[4 * j + 1]);
            if (d >= far) continue;
            const take = Math.min(s.comet.ore[j], skimFlow(c, d, Math.hypot(b.vx - dust[4 * j + 2], b.vy - dust[4 * j + 3]), far) * boost * dt);
            s.comet.ore[j] -= take;
            stow(p, hold, take, comet.grade);
            if (tell && take > 0) out.push({ type: 'skim', probe: p.id, rock: -1 - j, amount: take * EVENT_EVERY, grade: comet.grade });
          }
        }
      }

      // Home, or a relay that is awake: beam and recharge while passing.
      let where = 0;
      if (Math.hypot(b.x - tide.x, b.y - tide.y) < aura) { if ((step - p.born) * dt > CYCLER.launchGrace) where = TIDE; }
      else for (let k = 0; k < CYCLER.relays.length; k++) {
        const y = CYCLER.relays[k];
        if (s.stage < y.stage) continue;
        trackAt(relayTrack(k), step, dt, at);
        if (Math.hypot(b.x - at.x, b.y - at.y) < y.radius) where = y.id;
      }
      if (where) {
        if (p.cargo > 0) {
          const amount = Math.min(p.cargo, c.beamRate * dt);
          const worth = amount >= p.cargo ? p.worth : (p.worth * amount) / p.cargo;
          p.cargo -= amount;
          p.worth -= worth;
          p.gave += amount;
          p.brought += worth;
          s.banked += worth;
          s.total += worth;
          if (tell || p.cargo === 0) out.push({ type: 'deliver', probe: p.id, amount, worth, at: where });
        }
        if (b.fuel < c.probeTank) w.schedule({ kind: 'fuel', ship: p.id, step, fuel: Math.min(c.probeTank, b.fuel + c.rechargeRate * dt) });
      } else if (p.gave > 0) {
        // Out the other side: a pass that brought something counts toward attuning.
        if (p.gave >= 1 && ++p.streak === c.attuneAfter) out.push({ type: 'attune', probe: p.id });
        p.gave = 0;
      }

      for (let k = 0; k < SLINGERS.length; k++) {
        const g = w.body(SLINGERS[k])!, zone = CYCLER.drawn[g.id] * CYCLER.slingZone;
        const d = Math.hypot(b.x - g.x, b.y - g.y);
        if (d >= zone) { p.near[k] = Infinity; p.slung[k] = false; continue; }
        if (d > p.near[k] && !p.slung[k]) {
          p.slung[k] = true;
          p.over = step + Math.round(c.overdriveSec / dt);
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
    while (c.stageScale > 0 && s.stage < CYCLER.stages.length && s.total >= CYCLER.stages[s.stage] * c.stageScale) out.push({ type: 'stage', stage: ++s.stage });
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
  const state: CyclerState = { cfg, rocks, probes: [], slots: cfg.startProbes, cooling: [], nextId: FIRST_PROBE, banked: 0, goal: cfg.slotGoal, total: 0, stage: 0, comet: { n: -1, ore: [] } };
  return new ToySession(buildWorld(CYCLER.star, CYCLER.planets), state, cyclerRules);
}

/** What a predicted path meets, sample by sample: what the preview ribbon is painted with. */
export interface PathReading {
  /** Ore a second skimmed at each sample. */
  glow: Float32Array;
  /** 1 where what is skimmed is a comet's dust. */
  rich: Uint8Array;
  /** The slinger whose zone each sample is in, or 0. */
  sling: Uint8Array;
  /** Each pass through Tide's aura or a relay's, at its nearest: sample index, and which (TIDE or a relay). */
  returns: number[];
  returnAt: number[];
  /** Per rock: the sample it is best skimmed at (-1: never), and how much it gives. */
  rockAt: Int32Array;
  rockOre: Float32Array;
  /** The sample at which most comet dust is skimmed, or -1. */
  cometAt: number;
}

/**
 * Reads a predicted path of one probe: rocks, Tide and relays are looked up where they will be, and a comet
 * if it is in the system now (one that has yet to arrive is not foreseen: it is a surprise). Close
 * to the real rules but sampled every few steps, so amounts are estimates; the path itself is exact. `from`:
 * the first sample that counts. `born`: launch step (deliveries wait a moment after it). `nudged`: the path
 * begins with a nudge, which undoes an attunement.
 */
export function readPath(s: CyclerState, w: World, pred: Prediction, id: number, from: number, born: number, cargo0: number, nudged = false): PathReading {
  const c = s.cfg, dt = w.config.dt, track = pred.tracks.get(id)!, n = pred.steps.length;
  const glow = new Float32Array(n), rich = new Uint8Array(n), sling = new Uint8Array(n), returns: number[] = [], returnAt: number[] = [];
  const rockAt = new Int32Array(s.rocks.length).fill(-1), rockOre = new Float32Array(s.rocks.length), best = new Float32Array(s.rocks.length);
  const tide = w.body(TIDE)!.rail!, slingers = SLINGERS.map((k) => w.body(k)!), aura = auraOf(s);
  const p = s.probes.find((q) => q.id === id), heavy = p ? p.heavy : nextHeavy(s), hold = holdOf({ heavy }, c);
  const reach = reachOf(heavy, !!p && !nudged && attuned(p, c), c), far = reach * CYCLER.comet.reach;
  // Dust already taken from the comet that is here now; a later one comes whole.
  const taken = new Float32Array(MOTES);
  let takenOf = -1, over = p ? p.over : -1;
  const load = { cargo: cargo0, worth: p && p.cargo > 0 ? (p.worth * cargo0) / p.cargo : cargo0 }, here = cometNow(c, w.step * dt);
  let inside = -1, insideD = Infinity, insideAt = 0, cometBest = 0, cometI = -1;
  for (let i = from; i < n; i++) {
    const x = track[2 * i], y = track[2 * i + 1], step = pred.steps[i], r = Math.hypot(x, y);
    const j = i + 1 < n ? i : Math.max(from, i - 1), span = (pred.steps[Math.min(n - 1, j + 1)] - pred.steps[j]) * dt;
    const vx = span > 0 ? (track[2 * (j + 1)] - track[2 * j]) / span : 0, vy = span > 0 ? (track[2 * (j + 1) + 1] - track[2 * j + 1]) / span : 0;
    const boost = over > step ? c.overdriveBoost : 1;
    {
      for (let k = 0; k < s.rocks.length; k++) {
        const q = s.rocks[k];
        if (Math.abs(q.r - r) >= reach || rockOre[k] >= q.ore || !takes(load.cargo, load.worth, hold, q.grade)) continue;
        trackAt(q, step, dt, at);
        const d = Math.hypot(x - at.x, y - at.y);
        if (d >= reach) continue;
        const flow = skimFlow(c, d, Math.hypot(vx + q.w * at.y, vy - q.w * at.x), reach) * boost, take = Math.min(q.ore - rockOre[k], flow * span);
        if (!(take > 0)) continue;
        glow[i] += flow;
        stow(load, hold, take, q.grade);
        rockOre[k] += take;
        if (flow > best[k]) { best[k] = flow; rockAt[k] = i; }
      }
      const comet = here && Math.abs(step * dt - here.t0) < here.span ? here : null;
      if (comet && takes(load.cargo, load.worth, hold, comet.grade)) {
        cometAt(comet, step * dt, at);
        if (Math.hypot(x - at.x, y - at.y) < TAIL) {
          if (takenOf !== comet.n) { takenOf = comet.n; for (let m = 0; m < MOTES; m++) taken[m] = comet.n === s.comet.n ? (m ? CYCLER.comet.ore : CYCLER.comet.head) - s.comet.ore[m] : 0; }
          dustAt(comet, step * dt, dt);
          for (let m = 0; m < MOTES; m++) {
            const left = (m ? CYCLER.comet.ore : CYCLER.comet.head) - taken[m], d = Math.hypot(x - dust[4 * m], y - dust[4 * m + 1]);
            if (!(left > 0) || d >= far) continue;
            const flow = skimFlow(c, d, Math.hypot(vx - dust[4 * m + 2], vy - dust[4 * m + 3]), far) * boost, take = Math.min(left, flow * span);
            if (!(take > 0)) continue;
            glow[i] += flow; rich[i] = 1;
            if (flow > cometBest) { cometBest = flow; cometI = i; }
            stow(load, hold, take, comet.grade);
            taken[m] += take;
          }
        }
      }
    }
    trackAt(tide, step, dt, at);
    let where = 0, dW = Math.hypot(x - at.x, y - at.y);
    if (dW < aura) { if ((step - born) * dt > CYCLER.launchGrace) where = TIDE; }
    else for (let k = 0; k < CYCLER.relays.length; k++) {
      const q = CYCLER.relays[k];
      if (s.stage < q.stage) continue;
      trackAt(relayTrack(k), step, dt, at);
      const d = Math.hypot(x - at.x, y - at.y);
      if (d < q.radius) { where = q.id; dW = d; }
    }
    if (where) {
      const left = Math.max(0, load.cargo - c.beamRate * span);
      load.worth = load.cargo > 0 ? (load.worth * left) / load.cargo : 0;
      load.cargo = left;
      if (inside < 0 || dW < insideD) { inside = i; insideD = dW; insideAt = where; }
    } else if (inside >= 0) { returns.push(inside); returnAt.push(insideAt); inside = -1; insideD = Infinity; }
    for (const g of slingers) {
      trackAt(g.rail!, step, dt, at);
      if (Math.hypot(x - at.x, y - at.y) < CYCLER.drawn[g.id] * CYCLER.slingZone) { sling[i] = g.id; over = step + Math.round(c.overdriveSec / dt); }
    }
  }
  if (inside >= 0) { returns.push(inside); returnAt.push(insideAt); }
  return { glow, rich, sling, returns, returnAt, rockAt, rockOre, cometAt: cometI };
}

/** The first collision a prediction holds for `id`. */
export function crashIn(pred: Prediction, id: number): Extract<SimEvent, { type: 'collision' }> | undefined {
  for (const e of pred.events) if (e.type === 'collision' && e.body === id) return e;
  return undefined;
}
