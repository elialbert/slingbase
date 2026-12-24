// What the two toys (cycler.ts, breathe.ts) share: planets on circular rails round a pinned star, things that
// ride the same kind of closed-form track without being engine bodies (rocks, motes), and a small session.
//
// The toys don't use game/session.ts: that one is tied to the logistics rules (docking, lanes, courses). The
// contract is the same: every input goes through the engine or a logged action, at a step, so a run replays
// bit for bit from any checkpoint.

import { defaultConfig, type Config } from '../sim/config';
import { makeMassive, World, type Body, type Input, type SimEvent } from '../sim/world';

export const STAR = 1;

/** A circular track round the star: angle = phase + w·t. */
export interface Track { r: number; w: number; phase: number }

/** Where a track is at `step` (fractions allowed, for drawing), written to `out`. The engine's own arithmetic for rails. */
export function trackAt(t: Track, step: number, dt: number, out: { x: number; y: number }) {
  const th = t.phase + t.w * (step * dt);
  out.x = t.r * Math.cos(th);
  out.y = t.r * Math.sin(th);
}

export interface PlanetSpec { id: number; name: string; r: number; mass: number; radius: number; phase: number; color: [number, number, number] }

/** Angular speed of a circular orbit at `r`. */
export const orbitRate = (starMass: number, r: number, G = 1) => Math.sqrt((G * starMass) / (r * r * r));

/** The toys never dock: a ship touches a planet and it's over, everything else is a flyby. */
export function toyConfig(): Config {
  return { ...defaultConfig(), docking: false, autoDock: false, closeEncounterFactor: 0 };
}

export function buildWorld(star: { mass: number; radius: number }, planets: PlanetSpec[], extra: Body[] = []): World {
  const cfg = toyConfig();
  const bodies: Body[] = [makeMassive(STAR, 0, 0, 0, 0, star.mass, star.radius, true)];
  for (const p of planets) {
    const b = makeMassive(p.id, p.r, 0, 0, 0, p.mass, p.radius);
    b.rail = { host: STAR, r: p.r, w: orbitRate(star.mass, p.r, cfg.G), phase: p.phase };
    bodies.push(b);
  }
  return new World([...bodies, ...extra], cfg);
}

/**
 * The same world without some ships. The engine has no input for taking a body away and needs none: nothing is
 * pulled by a ship, and a body's cached acceleration is a pure function of where everything is, so a world
 * built afresh from the rest steps on bit for bit as if the ships had stayed (test/cycler.test.ts).
 */
export function without(w: World, ids: number[]): World {
  const keep = w.bodies.filter((b) => !ids.includes(b.id));
  const n = new World(keep, w.config, w.step);
  n.pending = w.pending.filter((i) => i.kind === 'spawn' || i.kind === 'base' || !ids.includes(i.ship)).map((i) => ({ ...i }));
  n.burns = w.burns.filter((b) => !ids.includes(b.ship)).map((b) => ({ ...b }));
  // Where each was a step ago: drawing goes between that and now.
  for (let k = 0; k < keep.length; k++) {
    const o = w.index(keep[k].id);
    n.startX[k] = w.startX[o];
    n.startY[k] = w.startY[o];
  }
  return n;
}

/** Mulberry32: a seeded PRNG for setup only. */
export function prng(seed: number) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** A toy's rules: pure functions of the state, the world and what the step did. */
export interface ToyRules<S, A, E> {
  clone(s: S): S;
  /** A logged action, at its step, before physics. May schedule engine inputs for this step. */
  apply(s: S, w: World, a: A, out: E[]): World;
  /** After physics. May schedule inputs for the next step; returns the world to go on with. */
  postStep(s: S, w: World, events: SimEvent[], out: E[]): World;
}

export type ToyLog<A> = { step: number; input: Input } | { step: number; action: A };

export interface ToyCheckpoint<S> { world: World; state: S }

/** World + rules state + a log of what the player did. */
export class ToySession<S, A, E> {
  /** Everything the player did, in step order. */
  log: ToyLog<A>[] = [];
  /** What happened, for sound and light; the app drains it. It is not state. */
  events: E[] = [];
  private next = 0;
  private sink: SimEvent[] = [];

  constructor(public world: World, public state: S, public rules: ToyRules<S, A, E>) {}

  get step() { return this.world.step; }

  commitInput(input: Input) { this.commit({ step: input.step, input }); }
  commitAction(action: A, step = this.world.step) { this.commit({ step, action }); }

  private commit(e: ToyLog<A>) {
    if (e.step < this.world.step) throw new Error(`step ${e.step} in the past (now ${this.world.step})`);
    let at = this.log.length;
    while (at > this.next && this.log[at - 1].step > e.step) at--;
    this.log.splice(at, 0, e);
  }

  /** What the player has committed for `ship` and hasn't happened yet: a preview has to start with these. */
  coming(ship: number): Input[] {
    return this.log.slice(this.next).flatMap((e) => ('input' in e && e.input.kind !== 'spawn' && e.input.kind !== 'base' && e.input.ship === ship ? [e.input] : []));
  }

  stepOnce() {
    let w = this.world;
    while (this.next < this.log.length && this.log[this.next].step === w.step) {
      const e = this.log[this.next++];
      if ('action' in e) { w = this.rules.apply(this.state, w, e.action, this.events); continue; }
      // A ship that is gone by now: the input falls away, here and on every replay.
      const i = e.input;
      if (i.kind !== 'spawn' && i.kind !== 'base' && !w.body(i.ship)) continue;
      w.schedule(i);
    }
    this.sink.length = 0;
    w.stepOnce(this.sink);
    this.world = this.rules.postStep(this.state, w, this.sink, this.events);
  }

  advance(n: number) { for (let k = 0; k < n; k++) this.stepOnce(); }

  checkpoint(): ToyCheckpoint<S> { return { world: this.world.clone(), state: this.rules.clone(this.state) }; }

  /** A session starting at `c` that will do again what `log` holds from there on. */
  static replay<S, A, E>(c: ToyCheckpoint<S>, log: ToyLog<A>[], rules: ToyRules<S, A, E>): ToySession<S, A, E> {
    const s = new ToySession<S, A, E>(c.world.clone(), rules.clone(c.state), rules);
    s.log = log.filter((e) => e.step >= c.world.step);
    return s;
  }
}
