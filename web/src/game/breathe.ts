// Toy 2, "breathe" (docs/toy-orbit-breathing.md): one ship, flown in real time. The rules here sit on top of
// World.step: plasma that comes back near the star, at a slingshot and at home; streams of motes swept up in
// flow; the haul banked by passing Tide. Thrust is the engine's own burn inputs (`thrustInput`), a slice at a time.

import { trueFromMean } from '../sim/kepler';
import { makeShip, type Body, type Input } from '../sim/world';
import { buildWorld, orbitRate, prng, ToySession, without, type PlanetSpec, type ToyRules } from './toysystem';

export const EMBER = 2, TIDE = 3, DUNE = 4, ATLAS = 5;
/** The one ship: always this id, before and after a crash. */
export const SHIP = 100;

export interface BreatheConfig {
  /** joystick: drag anywhere, thrust goes that way. osmos: thrust goes away from the finger. */
  controlStyle: 'joystick' | 'osmos';
  /** Within this many degrees of straight ahead or back, the thrust leans onto it. 0 = off. */
  progradeSnapDeg: number;
  /** Full thrust, u/s². */
  maxThrustAccel: number;
  /** Steps per logged slice of thrust. */
  thrustCadence: number;
  /** Clock rate while thrusting, and with the thumb up. */
  thrustTimeScale: number;
  speed: number;
  /** Δv the plasma ring holds. */
  maxPlasma: number;
  /** Δv a second that comes back anywhere. */
  ambientRecharge: number;
  /** Inside this distance the star refills it, up to `solarMaxRate` Δv a second. */
  solarRadius: number;
  solarMaxRate: number;
  /** Δv from a slingshot: at the edge of the zone and at its closest. */
  surgeMin: number;
  surgeMax: number;
  /** Δv a second near Tide. */
  tideRecharge: number;
  /** How far the magnet reaches; a long flow widens it by up to a third. */
  sweepRadius: number;
  /** Motes this close together in time keep the flow going, s. */
  flowGap: number;
  /** A swept mote is back after this long, s. */
  moteReturn: number;
  deliveryRadius: number;
  /** Motes a second streaming home. */
  bankRate: number;
  /** How far ahead the bend past planets is worked out, s. */
  localBendSec: number;
  /** The camera keeps the orbit in view by itself. */
  autoFrame: boolean;
}

export function breatheConfig(): BreatheConfig {
  return {
    controlStyle: 'joystick', progradeSnapDeg: 12, maxThrustAccel: 14, thrustCadence: 6, thrustTimeScale: 0.55, speed: 1,
    maxPlasma: 30, ambientRecharge: 0.35, solarRadius: 120, solarMaxRate: 12, surgeMin: 6, surgeMax: 12, tideRecharge: 8,
    sweepRadius: 20, flowGap: 2.2, moteReturn: 45, deliveryRadius: 42, bankRate: 14, localBendSec: 10, autoFrame: true,
  };
}

export const BREATHE = {
  star: { mass: 270_000, radius: 18 },
  extent: 545,
  /** Past this the ship is gone, and comes back at home. */
  lost: 1000,
  homeRadius: 180,
  /** s before a lost ship is back. */
  respawn: 1.6,
  slingZone: 6,
  /** s a slingshot's plasma takes to come in. */
  surgeSec: 0.8,
  /** Flow this long widens the magnet all the way. */
  fullFlow: 8,
  flowReach: 0.35,
  drawn: { [EMBER]: 7, [TIDE]: 10, [DUNE]: 10, [ATLAS]: 14 } as Record<number, number>,
  /**
   * Lighter than the spec's and solid only at the core (`radius`; drawn at `drawn`): with the spec's masses a ship
   * left alone was lost in about 30 s, and gliding for minutes is the point. With these most last over five
   * minutes, and a close pass of Dune still turns the ship right round. (scripts/breathe-probe.ts)
   */
  planets: [
    { id: EMBER, name: 'Ember', r: 110, mass: 500, radius: 4, phase: 2.0, color: [255, 122, 84] },
    { id: TIDE, name: 'Tide', r: 180, mass: 1, radius: 0.5, phase: -0.4, color: [92, 170, 255] },
    { id: DUNE, name: 'Dune', r: 275, mass: 2000, radius: 5, phase: 1.3, color: [240, 176, 92] },
    { id: ATLAS, name: 'Atlas', r: 410, mass: 6000, radius: 8, phase: 3.6, color: [132, 122, 235] },
  ] as PlanetSpec[],
};

const SLINGERS = [EMBER, DUNE, ATLAS];

export interface Stream { a: number; e: number; peri: number; w: number; value: number; color: [number, number, number] }

export interface Mote {
  stream: number;
  /** Mean anomaly at step 0, and how far off the stream's line it rides. */
  m0: number;
  off: number;
  /** Step it was swept up at, or -1 while it is out there. */
  taken: number;
}

export interface BreatheState {
  cfg: BreatheConfig;
  streams: Stream[];
  motes: Mote[];
  /** What is trailing behind the ship, oldest first: the value of each. */
  tail: number[];
  /** Fraction of a mote already streamed home. */
  owed: number;
  flow: number;
  lastMote: number;
  /** Δv still to come in from a slingshot. */
  surge: number;
  near: number[];
  slung: boolean[];
  /** Step the lost ship is back at, or -1 while it flies. */
  backAt: number;
  banked: number;
}

/** Nothing but thrust is the player's here, and that is engine inputs. */
export type BreatheAction = never;

export type BreatheEvent =
  | { type: 'mote'; mote: number; value: number; flow: number }
  | { type: 'slingshot'; planet: number; closeness: number }
  | { type: 'bank'; value: number; left: number }
  | { type: 'lost'; why: 'crash' | 'escape'; x: number; y: number; vx: number; vy: number }
  | { type: 'back' };

export const cloneBreathe = (s: BreatheState): BreatheState =>
  ({ ...s, motes: s.motes.map((m) => ({ ...m })), tail: s.tail.slice(), near: s.near.slice(), slung: s.slung.slice() });

/** Where a mote is at `step` (fractions allowed). */
export function moteAt(s: BreatheState, m: Mote, step: number, dt: number, out: { x: number; y: number }) {
  const q = s.streams[m.stream], M = m.m0 + q.w * (step * dt);
  if (q.e === 0) { const r = q.a + m.off; out.x = r * Math.cos(M); out.y = r * Math.sin(M); return; }
  const nu = trueFromMean(M, q.e), r = (q.a * (1 - q.e * q.e)) / (1 + q.e * Math.cos(nu)) + m.off;
  out.x = r * Math.cos(q.peri + nu);
  out.y = r * Math.sin(q.peri + nu);
}

/** How far the magnet reaches now. */
export const reachOf = (s: BreatheState) => s.cfg.sweepRadius * (1 + BREATHE.flowReach * Math.min(1, Math.max(0, s.flow - 1) / (BREATHE.fullFlow - 1)));

/** Plasma a second from the star at distance r. */
export function solarRate(c: BreatheConfig, r: number): number {
  if (r >= c.solarRadius) return 0;
  const k = Math.min(1, (c.solarRadius - r) / (c.solarRadius - 45));
  return c.solarMaxRate * k * k;
}

/** One slice of thrust: exactly as long as the gap to the next, so held thrust is seamless. */
export function thrustInput(c: BreatheConfig, dt: number, step: number, dx: number, dy: number, throttle: number): Input {
  const accel = c.maxThrustAccel * throttle;
  return { kind: 'burn', ship: SHIP, step, dx, dy, dv: accel * c.thrustCadence * dt, accel };
}

/** The ship on a clean circle at home's distance, a good way ahead of Tide. */
function freshShip(tidePhase: number, plasma: number): Body {
  const r = BREATHE.homeRadius, v = Math.sqrt(BREATHE.star.mass / r), a = tidePhase + 1.1;
  return makeShip(SHIP, r * Math.cos(a), r * Math.sin(a), -v * Math.sin(a), v * Math.cos(a), 1, plasma);
}

const at = { x: 0, y: 0 };

export const breatheRules: ToyRules<BreatheState, BreatheAction, BreatheEvent> = {
  clone: cloneBreathe,
  apply(_s, w) { return w; },

  postStep(s, w, _events, out) {
    const c = s.cfg, dt = w.config.dt, step = w.step;
    for (const m of s.motes) if (m.taken >= 0 && step - m.taken >= c.moteReturn / dt) m.taken = -1;
    const b = w.body(SHIP);
    if (!b) {
      if (s.backAt >= 0 && step >= s.backAt) {
        const t = w.body(TIDE)!;
        w.schedule({ kind: 'spawn', step, body: freshShip(Math.atan2(t.y, t.x), c.maxPlasma) });
        s.backAt = -1;
        out.push({ type: 'back' });
      }
      return w;
    }
    const r = Math.hypot(b.x, b.y);
    if (b.attach || r > BREATHE.lost) {
      out.push({ type: 'lost', why: b.attach ? 'crash' : 'escape', x: b.x, y: b.y, vx: b.vx, vy: b.vy });
      s.backAt = step + Math.round(BREATHE.respawn / dt);
      s.tail = [];
      s.flow = s.surge = s.owed = 0;
      s.near.fill(Infinity);
      s.slung.fill(false);
      return without(w, [SHIP]);
    }

    let gain = c.ambientRecharge + solarRate(c, r);

    for (let k = 0; k < SLINGERS.length; k++) {
      const g = w.body(SLINGERS[k])!, zone = BREATHE.drawn[g.id] * BREATHE.slingZone, d = Math.hypot(b.x - g.x, b.y - g.y);
      if (d >= zone) { s.near[k] = Infinity; s.slung[k] = false; continue; }
      if (d > s.near[k] && !s.slung[k]) {
        s.slung[k] = true;
        const closeness = 1 - s.near[k] / zone;
        s.surge += c.surgeMin + (c.surgeMax - c.surgeMin) * closeness;
        out.push({ type: 'slingshot', planet: g.id, closeness });
      }
      s.near[k] = d;
    }
    if (s.surge > 0) {
      const take = Math.min(s.surge, (c.surgeMax / BREATHE.surgeSec) * dt);
      s.surge -= take;
      gain += take / dt;
    }

    if (s.flow > 0 && (step - s.lastMote) * dt > c.flowGap) s.flow = 0;
    const reach = reachOf(s);
    for (let k = 0; k < s.motes.length; k++) {
      const m = s.motes[k];
      if (m.taken >= 0) continue;
      const q = s.streams[m.stream];
      if (r < q.a * (1 - q.e) + m.off - reach || r > q.a * (1 + q.e) + m.off + reach) continue;
      moteAt(s, m, step, dt, at);
      if (Math.hypot(b.x - at.x, b.y - at.y) >= reach) continue;
      m.taken = step;
      s.flow++;
      s.lastMote = step;
      s.tail.push(q.value);
      out.push({ type: 'mote', mote: k, value: q.value, flow: s.flow });
    }

    const tide = w.body(TIDE)!;
    if (Math.hypot(b.x - tide.x, b.y - tide.y) < c.deliveryRadius) {
      gain += c.tideRecharge;
      if (s.tail.length) {
        s.owed += c.bankRate * dt;
        while (s.owed >= 1 && s.tail.length) {
          s.owed -= 1;
          const value = s.tail.pop()!;
          s.banked += value;
          out.push({ type: 'bank', value, left: s.tail.length });
        }
      } else s.owed = 0;
    }

    if (b.fuel < c.maxPlasma) w.schedule({ kind: 'fuel', ship: SHIP, step, fuel: Math.min(c.maxPlasma, b.fuel + gain * dt) });
    return w;
  },
};

export type BreatheSession = ToySession<BreatheState, BreatheAction, BreatheEvent>;

export function breatheSession(cfg: BreatheConfig = breatheConfig()): BreatheSession {
  const M = BREATHE.star.mass, rnd = prng(777), motes: Mote[] = [];
  const stream = (a: number, e: number, peri: number, value: number, color: [number, number, number]): Stream => ({ a, e, peri, w: orbitRate(M, a), value, color });
  const streams = [
    stream(145, 0, 0, 1, [255, 176, 96]), stream(230, 0, 0, 2, [255, 214, 110]),
    stream(335, 0, 0, 4, [110, 236, 255]), stream(470, 0.15, 0.9, 8, [206, 176, 255]),
  ];
  // Each stream is three or four arcs, thick in the middle. They are about as long whatever the stream (`ARC` units)
  // and dense enough that a ship matching the stream, a few u/s faster, meets the next mote before the flow ends.
  const ARC = 120, arcs = [[4, 9], [3, 11], [3, 11], [3, 10]];
  arcs.forEach(([n, per], k) => {
    const from = rnd() * 6.28;
    for (let c = 0; c < n; c++) for (let i = 0; i < per; i++) {
      const u = (i + 0.5) / per - 0.5;
      motes.push({ stream: k, m0: from + (c * 2 * Math.PI) / n + (u * (0.6 + 0.8 * Math.abs(u)) * ARC) / streams[k].a, off: (rnd() - 0.5) * 13, taken: -1 });
    }
  });
  const state: BreatheState = {
    cfg, streams, motes, tail: [], owed: 0, flow: 0, lastMote: -1e9, surge: 0,
    near: SLINGERS.map(() => Infinity), slung: SLINGERS.map(() => false), backAt: -1, banked: 0,
  };
  const tide = BREATHE.planets.find((p) => p.id === TIDE)!;
  return new ToySession(buildWorld(BREATHE.star, BREATHE.planets, [freshShip(tide.phase, cfg.maxPlasma)]), state, breatheRules);
}
