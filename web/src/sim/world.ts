// The authoritative simulation: a port of SlingCore's World (Swift) plus the
// Phase 2 web experiments (finite burns, fuel, targets/docking, massless rocks).
//
// Step n → n+1 (kick–drift–kick leapfrog), same order as SlingCore:
//   0. A free ship already touching a massive body crashes now (reported at n).
//   1. Inputs due at step n are applied in schedule order (impulses apply at
//      once; burns become active and then apply one per-step slice each step).
//   2. Half kick v += a·dt/2, drift x += v·dt, for every free body.
//   3. Accelerations recomputed, summed over massive bodies in ascending id order.
//   4. Half kick.
//   5. Attached ships follow their host. Ship collisions are swept across the
//      step (earliest contact wins, ties to lower id). Target docking is checked:
//      a ship whose path crosses its target's capture zone starts a brake (a
//      finite burn against the relative velocity, paid in fuel) just early
//      enough to stop at the target, and latches on once it has stopped.
//
// No clock, no randomness, no unordered iteration, no Float32 state.
// Nothing in here touches the DOM.

import { Config, defaultConfig } from './config';

export const enum Kind {
  Massive = 0,
  Ship = 1,
  /** Massless, collisionless, can't burn: asteroids. Can be a dock target. */
  Rock = 2,
}

export const enum AttachMode {
  Crash = 0,
  Dock = 1,
}

export interface Attach {
  host: number; // body id
  mode: AttachMode;
  step: number;
  ox: number;
  oy: number;
}

export interface Body {
  id: number;
  kind: Kind;
  x: number;
  y: number;
  vx: number;
  vy: number;
  /** G·m with G = 1; 0 for ships and rocks. */
  mass: number;
  radius: number;
  pinned: boolean;
  attach: Attach | null;
  /** Ships: Δv budget left (u/s). Infinity = unlimited. */
  fuel: number;
  /** Ships: dock target id, or -1. */
  target: number;
  /** Ships: body just launched from; collisions/docking with it are ignored until clear. */
  departing: number;
  /** Ships: docking with the target. 0 idle, 1 braking, 2 refused on this pass (until receding). */
  dockState: number;
  /** Ships: fuel spent braking on the current docking. */
  brakeSpent: number;
  /** Has a base: a catcher that brakes arriving ships for free and a mass driver that launches them. */
  base: boolean;
}

export type Input =
  | { kind: 'impulse'; ship: number; step: number; dvx: number; dvy: number }
  /** Constant-acceleration burn of total |Δv| = dv along unit (dx, dy), fixed in space. */
  | { kind: 'burn'; ship: number; step: number; dx: number; dy: number; dv: number; accel: number }
  | { kind: 'target'; ship: number; step: number; target: number }
  | { kind: 'spawn'; step: number; body: Body }
  /** Sets a ship's fuel (refuelling is a game rule; it goes through the engine so replay sees it). */
  | { kind: 'fuel'; ship: number; step: number; fuel: number }
  /** Builds (or removes) a base on any body. */
  | { kind: 'base'; body: number; step: number; on: boolean };

export interface ActiveBurn {
  ship: number;
  dx: number;
  dy: number;
  remaining: number;
  accel: number;
  /** A docking brake against this target id: direction follows the relative velocity each step. */
  brake?: number;
  /** The brake is a base's catcher: no fuel. */
  free?: boolean;
}

export type SimEvent =
  | { step: number; type: 'collision'; body: number; with: number }
  | { step: number; type: 'encounterBegan'; ship: number; body: number; distance: number }
  | { step: number; type: 'closestApproach'; ship: number; body: number; distance: number }
  | { step: number; type: 'encounterEnded'; ship: number; body: number }
  | { step: number; type: 'docked'; ship: number; body: number; cost: number }
  /** reason fast: need = excess arrival speed (vs config.dockSpeed). fuel: need = Δv to stop. */
  | { step: number; type: 'dockFailed'; ship: number; body: number; need: number; reason: 'fast' | 'fuel' }
  /** excess: arrival speed beyond the target's escape speed; limit: the most it accepts there. */
  | { step: number; type: 'dockBraking'; ship: number; body: number; caught: boolean; excess: number; limit: number }
  | { step: number; type: 'launched'; ship: number; body: number }
  | { step: number; type: 'burnStart'; ship: number }
  | { step: number; type: 'burnEnd'; ship: number }
  | { step: number; type: 'outOfFuel'; ship: number }
  | { step: number; type: 'inputDiscarded'; ship: number };

export function makeMassive(id: number, x: number, y: number, vx: number, vy: number, mass: number, radius: number, pinned = false): Body {
  return { id, kind: Kind.Massive, x, y, vx: pinned ? 0 : vx, vy: pinned ? 0 : vy, mass, radius, pinned, attach: null, fuel: 0, target: -1, departing: -1, dockState: 0, brakeSpent: 0, base: false };
}

export function makeShip(id: number, x: number, y: number, vx: number, vy: number, radius: number, fuel = Infinity): Body {
  return { id, kind: Kind.Ship, x, y, vx, vy, mass: 0, radius, pinned: false, attach: null, fuel, target: -1, departing: -1, dockState: 0, brakeSpent: 0, base: false };
}

export function makeRock(id: number, x: number, y: number, vx: number, vy: number, radius: number): Body {
  return { id, kind: Kind.Rock, x, y, vx, vy, mass: 0, radius, pinned: false, attach: null, fuel: 0, target: -1, departing: -1, dockState: 0, brakeSpent: 0, base: false };
}

function cloneBody(b: Body): Body {
  return {
    id: b.id, kind: b.kind, x: b.x, y: b.y, vx: b.vx, vy: b.vy, mass: b.mass, radius: b.radius, pinned: b.pinned,
    attach: b.attach ? { ...b.attach } : null, fuel: b.fuel, target: b.target, departing: b.departing, dockState: b.dockState, brakeSpent: b.brakeSpent, base: b.base,
  };
}

function cloneInput(i: Input): Input {
  return i.kind === 'spawn' ? { ...i, body: cloneBody(i.body) } : { ...i };
}

export class SimError extends Error {}

interface EncounterState {
  distance: number;
  receding: boolean;
}

export class World {
  config: Config;
  step: number;
  /** Ascending id order. */
  bodies: Body[];
  /** Scheduled inputs not yet applied, in application order. */
  pending: Input[] = [];
  /** Burns in progress, in activation order. */
  burns: ActiveBurn[] = [];

  acc: Float64Array;
  startX: Float64Array;
  startY: Float64Array;
  massive: number[] = [];
  ships: number[] = [];
  rocks: number[] = [];
  encounters: EncounterState[] = [];
  contacts: boolean[] = [];

  constructor(bodies: Body[], config: Config = defaultConfig(), step = 0, skipInit = false) {
    this.config = config;
    this.step = step;
    const sorted = bodies.map(cloneBody).sort((a, b) => a.id - b.id);
    for (let i = 1; i < sorted.length; i++) if (sorted[i - 1].id === sorted[i].id) throw new SimError(`duplicate body ${sorted[i].id}`);
    for (const b of sorted) {
      const fin = Number.isFinite(b.x) && Number.isFinite(b.y) && Number.isFinite(b.vx) && Number.isFinite(b.vy);
      if (!fin || !(b.mass >= 0) || !(b.radius >= 0) || !Number.isFinite(b.mass) || !Number.isFinite(b.radius)) throw new SimError(`invalid body ${b.id}`);
    }
    this.bodies = sorted;
    this.acc = new Float64Array(0);
    this.startX = new Float64Array(0);
    this.startY = new Float64Array(0);
    if (!skipInit) {
      this.reindex();
      this.computeAccelerations();
      this.updateMassiveContacts([]);
    }
  }

  /** Rebuilds index lists and per-body arrays after the body list changes.
   *  `oldShipIds` carries encounter state over by ship id. */
  private reindex(oldShipIds: number[] | null = null) {
    const bs = this.bodies;
    const oldM = this.massive.length, oldEnc = this.encounters;
    this.massive = [];
    this.ships = [];
    this.rocks = [];
    for (let i = 0; i < bs.length; i++) {
      if (bs[i].kind === Kind.Massive) this.massive.push(i);
      else if (bs[i].kind === Kind.Ship) this.ships.push(i);
      else this.rocks.push(i);
    }
    this.acc = new Float64Array(bs.length * 2);
    this.startX = new Float64Array(bs.length);
    this.startY = new Float64Array(bs.length);
    const m = this.massive.length;
    const enc: EncounterState[] = [];
    for (let r = 0; r < this.ships.length; r++) {
      const or = oldShipIds && oldM === m ? oldShipIds.indexOf(bs[this.ships[r]].id) : -1;
      for (let c = 0; c < m; c++) enc.push(or >= 0 ? { ...oldEnc[or * m + c] } : { distance: Infinity, receding: false });
    }
    this.encounters = enc;
    if (this.contacts.length !== m * m) this.contacts = new Array(m * m).fill(false);
  }

  clone(): World {
    const w = new World([], this.config, this.step, true);
    w.bodies = this.bodies.map(cloneBody);
    w.pending = this.pending.map(cloneInput);
    w.burns = this.burns.map((b) => ({ ...b }));
    w.acc = this.acc.slice();
    w.startX = this.startX.slice();
    w.startY = this.startY.slice();
    w.massive = this.massive.slice();
    w.ships = this.ships.slice();
    w.rocks = this.rocks.slice();
    w.encounters = this.encounters.map((e) => ({ ...e }));
    w.contacts = this.contacts.slice();
    return w;
  }

  /**
   * A copy keeping only massive bodies plus `keep` (and their hosts/targets).
   * Massless bodies don't pull on anything, so the kept bodies evolve
   * bit-identically to the full world. Used by prediction.
   */
  reduced(keep: number[]): World {
    const want = new Set<number>(keep);
    for (const id of keep) {
      const b = this.body(id);
      if (!b) continue;
      if (b.attach) want.add(b.attach.host);
      if (b.target >= 0) want.add(b.target);
    }
    for (const inp of this.pending) if (inp.kind === 'target' && want.has(inp.ship)) want.add(inp.target);
    // (A pending base on a body dropped here can't matter: only targets use bases.)
    const w = new World([], this.config, this.step, true);
    const keepIdx: number[] = [];
    for (let i = 0; i < this.bodies.length; i++) {
      const b = this.bodies[i];
      if (b.kind === Kind.Massive || want.has(b.id)) keepIdx.push(i);
    }
    w.bodies = keepIdx.map((i) => cloneBody(this.bodies[i]));
    w.pending = this.pending.filter((p) => p.kind === 'spawn' ? false : want.has(p.kind === 'base' ? p.body : p.ship)).map(cloneInput);
    w.burns = this.burns.filter((b) => want.has(b.ship)).map((b) => ({ ...b }));
    w.acc = new Float64Array(w.bodies.length * 2);
    keepIdx.forEach((i, k) => { w.acc[2 * k] = this.acc[2 * i]; w.acc[2 * k + 1] = this.acc[2 * i + 1]; });
    w.startX = new Float64Array(w.bodies.length);
    w.startY = new Float64Array(w.bodies.length);
    for (let k = 0; k < w.bodies.length; k++) {
      const b = w.bodies[k];
      if (b.kind === Kind.Massive) w.massive.push(k);
      else if (b.kind === Kind.Ship) w.ships.push(k);
      else w.rocks.push(k);
    }
    const m = this.massive.length;
    for (const k of w.ships) {
      const row = this.ships.indexOf(keepIdx[k]);
      for (let c = 0; c < m; c++) w.encounters.push({ ...this.encounters[row * m + c] });
    }
    w.contacts = this.contacts.slice();
    return w;
  }

  // ---- lookup ----

  index(id: number): number {
    let lo = 0, hi = this.bodies.length;
    while (lo < hi) {
      const mid = (lo + hi) >> 1;
      if (this.bodies[mid].id < id) lo = mid + 1;
      else hi = mid;
    }
    return lo < this.bodies.length && this.bodies[lo].id === id ? lo : -1;
  }

  body(id: number): Body | undefined {
    const i = this.index(id);
    return i >= 0 ? this.bodies[i] : undefined;
  }

  nextId(): number {
    return this.bodies.length ? this.bodies[this.bodies.length - 1].id + 1 : 1;
  }

  // ---- inputs ----

  schedule(input: Input) {
    if (!(input.step >= this.step)) throw new SimError(`step ${input.step} in past (now ${this.step})`);
    if (input.kind === 'base') {
      if (this.index(input.body) < 0) throw new SimError(`unknown body ${input.body}`);
    } else if (input.kind !== 'spawn') {
      const i = this.index(input.ship);
      if (i < 0) {
        // A ship spawned by an earlier pending input is fine.
        const spawned = this.pending.some((p) => p.kind === 'spawn' && p.body.id === input.ship && p.step <= input.step);
        if (!spawned) throw new SimError(`unknown body ${input.ship}`);
      } else if (this.bodies[i].kind !== Kind.Ship) throw new SimError(`${input.ship} is not a ship`);
    }
    if (input.kind === 'impulse' && !(Number.isFinite(input.dvx) && Number.isFinite(input.dvy))) throw new SimError('non-finite impulse');
    if (input.kind === 'burn' && !(Number.isFinite(input.dx) && Number.isFinite(input.dy) && Number.isFinite(input.dv) && input.accel > 0)) throw new SimError('bad burn');
    let at = this.pending.length;
    while (at > 0 && this.pending[at - 1].step > input.step) at--;
    this.pending.splice(at, 0, cloneInput(input));
  }

  // ---- advance ----

  advance(steps: number, events: SimEvent[] = []): SimEvent[] {
    for (let n = 0; n < steps; n++) this.stepOnce(events);
    return events;
  }

  advanceTo(target: number, events: SimEvent[] = []): SimEvent[] {
    if (target < this.step) throw new SimError('advanceTo past');
    return this.advance(target - this.step, events);
  }

  stepOnce(events: SimEvent[]) {
    this.resolveOverlaps(events);
    this.applyDueInputs(events);
    this.applyBurns(events);
    const bs = this.bodies;
    const n = bs.length;
    for (let i = 0; i < n; i++) {
      this.startX[i] = bs[i].x;
      this.startY[i] = bs[i].y;
    }
    const dt = this.config.dt;
    const h = dt * 0.5;
    const acc = this.acc;
    for (let i = 0; i < n; i++) {
      const b = bs[i];
      if (b.pinned || b.attach) continue;
      b.vx = b.vx + acc[2 * i] * h;
      b.vy = b.vy + acc[2 * i + 1] * h;
      b.x = b.x + b.vx * dt;
      b.y = b.y + b.vy * dt;
    }
    this.computeAccelerations();
    for (let i = 0; i < n; i++) {
      const b = bs[i];
      if (b.pinned || b.attach) continue;
      b.vx = b.vx + acc[2 * i] * h;
      b.vy = b.vy + acc[2 * i + 1] * h;
    }
    this.step += 1;
    this.followHosts();
    this.detectShipEvents(events);
    this.updateMassiveContacts(events);
  }

  private applyDueInputs(events: SimEvent[]) {
    let applied = 0;
    while (applied < this.pending.length && this.pending[applied].step === this.step) {
      const inp = this.pending[applied++];
      if (inp.kind === 'spawn') {
        this.addBody(inp.body);
        continue;
      }
      if (inp.kind === 'base') {
        const b = this.body(inp.body);
        if (b) b.base = inp.on;
        continue;
      }
      const i = this.index(inp.ship);
      if (i < 0) continue;
      const s = this.bodies[i];
      if (inp.kind === 'target') {
        this.cancelBrake(s);
        s.target = inp.target;
        s.dockState = 0;
        continue;
      }
      if (inp.kind === 'fuel') {
        s.fuel = inp.fuel;
        continue;
      }
      if (s.attach && s.attach.mode === AttachMode.Crash) {
        events.push({ step: this.step, type: 'inputDiscarded', ship: s.id });
        continue;
      }
      // Steering by hand takes over from a docking brake.
      if (s.dockState === 1) { this.cancelBrake(s); s.dockState = 0; }
      if (inp.kind === 'impulse') {
        const want = Math.hypot(inp.dvx, inp.dvy);
        if (want === 0) continue;
        const k = this.spend(s, want, events) / want;
        if (k === 0) continue;
        this.launchIfDocked(s, events);
        s.vx = s.vx + inp.dvx * k;
        s.vy = s.vy + inp.dvy * k;
      } else {
        // A burn from a ship docked at a base: the first launchImpulse of it
        // is an instant push (the base's mass driver: no thrust cap can lift
        // off a heavy planet), the rest burns at the cap.
        let rem = inp.dv;
        const host = s.attach ? this.body(s.attach.host) : undefined;
        if (host && host.base && this.config.launchImpulse > 0) {
          const first = Math.min(rem, this.config.launchImpulse);
          const got = this.spend(s, first, events);
          if (got > 0) {
            this.launchIfDocked(s, events);
            s.vx = s.vx + inp.dx * got;
            s.vy = s.vy + inp.dy * got;
          }
          rem -= got;
          if (got < first) rem = 0;
        }
        if (rem > 0) {
          this.burns.push({ ship: s.id, dx: inp.dx, dy: inp.dy, remaining: rem, accel: inp.accel });
          events.push({ step: this.step, type: 'burnStart', ship: s.id });
        }
      }
    }
    if (applied > 0) this.pending.splice(0, applied);
  }

  /** Takes up to `want` Δv from the ship's fuel; returns how much it got. */
  private spend(s: Body, want: number, events: SimEvent[]): number {
    if (s.fuel === Infinity) return want;
    const got = Math.min(want, s.fuel);
    s.fuel = s.fuel - got;
    if (got < want) events.push({ step: this.step, type: 'outOfFuel', ship: s.id });
    return got;
  }

  private launchIfDocked(s: Body, events: SimEvent[]) {
    if (!s.attach) return;
    const host = s.attach.host;
    s.departing = host;
    s.attach = null;
    s.dockState = 0;
    if (s.target === host) s.target = -1;
    events.push({ step: this.step, type: 'launched', ship: s.id, body: host });
  }

  private applyBurns(events: SimEvent[]) {
    if (this.burns.length === 0) return;
    const dt = this.config.dt;
    let w = 0;
    for (let r = 0; r < this.burns.length; r++) {
      const b = this.burns[r];
      const i = this.index(b.ship);
      const s = i >= 0 ? this.bodies[i] : undefined;
      if (!s || (s.attach && s.attach.mode === AttachMode.Crash)) {
        events.push({ step: this.step, type: 'burnEnd', ship: b.ship });
        continue;
      }
      if (b.brake !== undefined) {
        // Docking brake: thrust against the velocity relative to the target.
        const t = this.body(b.brake);
        if (!t || s.attach) {
          s.dockState = 0;
          events.push({ step: this.step, type: 'burnEnd', ship: b.ship });
          continue;
        }
        const rvx = s.vx - t.vx, rvy = s.vy - t.vy;
        const sp = Math.hypot(rvx, rvy);
        if (sp > 0) {
          b.dx = -rvx / sp;
          b.dy = -rvy / sp;
          const want = Math.min(b.accel * dt, sp);
          const got = b.free ? want : this.spend(s, want, events);
          s.vx = s.vx + b.dx * got;
          s.vy = s.vy + b.dy * got;
          if (!b.free) s.brakeSpent = s.brakeSpent + got;
          if (got < want) {
            s.dockState = 2;
            events.push({ step: this.step, type: 'dockFailed', ship: s.id, body: b.brake, need: sp - got, reason: 'fuel' });
            events.push({ step: this.step, type: 'burnEnd', ship: b.ship });
            continue;
          }
        }
        this.burns[w++] = b;
        continue;
      }
      const slice = Math.min(b.accel * dt, b.remaining);
      const got = this.spend(s, slice, events);
      if (got > 0) {
        this.launchIfDocked(s, events);
        s.vx = s.vx + b.dx * got;
        s.vy = s.vy + b.dy * got;
      }
      b.remaining = got < slice ? 0 : b.remaining - got;
      if (b.remaining <= 1e-12) {
        events.push({ step: this.step, type: 'burnEnd', ship: b.ship });
        continue;
      }
      this.burns[w++] = b;
    }
    this.burns.length = w;
  }

  private cancelBrake(s: Body) {
    this.burns = this.burns.filter((b) => b.ship !== s.id || b.brake === undefined);
  }

  isBurning(id: number): boolean {
    for (const b of this.burns) if (b.ship === id) return true;
    return false;
  }

  private addBody(b: Body) {
    if (this.index(b.id) >= 0) return;
    const before = this.bodies.map((x) => x.id);
    const oldShipIds = this.ships.map((i) => this.bodies[i].id);
    const nb = cloneBody(b);
    let at = this.bodies.length;
    while (at > 0 && this.bodies[at - 1].id > nb.id) at--;
    this.bodies.splice(at, 0, nb);
    const oldAcc = this.acc;
    this.reindex(oldShipIds);
    // Carry cached accelerations over by id; the new body's is computed now.
    for (let k = 0; k < this.bodies.length; k++) {
      const o = before.indexOf(this.bodies[k].id);
      if (o >= 0) {
        this.acc[2 * k] = oldAcc[2 * o];
        this.acc[2 * k + 1] = oldAcc[2 * o + 1];
      }
    }
    this.accelerationOf(at);
  }

  private accelerationOf(i: number) {
    const b = this.bodies[i];
    if (b.pinned || b.attach) {
      this.acc[2 * i] = 0;
      this.acc[2 * i + 1] = 0;
      return;
    }
    const cfg = this.config;
    const eps2 = cfg.softening * cfg.softening;
    const minD2 = cfg.minForceDistance * cfg.minForceDistance;
    const G = cfg.G;
    const px = b.x, py = b.y;
    let ax = 0, ay = 0;
    const ms = this.massive;
    for (let k = 0; k < ms.length; k++) {
      const j = ms[k];
      if (j === i) continue;
      const q = this.bodies[j];
      const dx = q.x - px, dy = q.y - py;
      const raw2 = dx * dx + dy * dy;
      if (!(raw2 > 0)) continue;
      const d2 = Math.max(raw2 + eps2, minD2);
      const s = (G * q.mass) / (d2 * Math.sqrt(d2));
      ax += s * dx;
      ay += s * dy;
    }
    this.acc[2 * i] = ax;
    this.acc[2 * i + 1] = ay;
  }

  computeAccelerations() {
    for (let i = 0; i < this.bodies.length; i++) this.accelerationOf(i);
  }

  private followHosts() {
    for (let k = 0; k < this.bodies.length; k++) {
      const s = this.bodies[k];
      if (!s.attach) continue;
      const h = this.index(s.attach.host);
      if (h < 0) continue;
      const hb = this.bodies[h];
      s.x = hb.x + s.attach.ox;
      s.y = hb.y + s.attach.oy;
      s.vx = hb.vx;
      s.vy = hb.vy;
    }
  }

  private resolveOverlaps(events: SimEvent[]) {
    for (const s of this.ships) {
      const sb = this.bodies[s];
      if (sb.attach) continue;
      for (const b of this.massive) {
        const bb = this.bodies[b];
        if (bb.id === sb.departing) continue;
        const rx = sb.x - bb.x, ry = sb.y - bb.y;
        const contact = sb.radius + bb.radius;
        if (rx * rx + ry * ry <= contact * contact) {
          this.attachShip(s, b, rx, ry, contact, AttachMode.Crash);
          events.push({ step: this.step, type: 'collision', body: sb.id, with: bb.id });
          break;
        }
      }
    }
  }

  /** Earliest fraction t ∈ [0,1] at which |rel0 + (rel1−rel0)t| reaches contact, or −1. */
  private static swept(r0x: number, r0y: number, r1x: number, r1y: number, contact: number, out: { t: number; x: number; y: number }): boolean {
    const r2 = contact * contact;
    if (r0x * r0x + r0y * r0y <= r2) { out.t = 0; out.x = r0x; out.y = r0y; return true; }
    const dx = r1x - r0x, dy = r1y - r0y;
    const a = dx * dx + dy * dy;
    if (a > 0) {
      const b = 2 * (r0x * dx + r0y * dy);
      const c = r0x * r0x + r0y * r0y - r2;
      const disc = b * b - 4 * a * c;
      if (b < 0 && disc >= 0) {
        const t = (-b - Math.sqrt(disc)) / (2 * a);
        if (t >= 0 && t <= 1) { out.t = t; out.x = r0x + dx * t; out.y = r0y + dy * t; return true; }
      }
    }
    if (r1x * r1x + r1y * r1y <= r2) { out.t = 1; out.x = r1x; out.y = r1y; return true; }
    return false;
  }

  private sweepOut = { t: 0, x: 0, y: 0 };

  private detectShipEvents(events: SimEvent[]) {
    const cfg = this.config;
    const factor = cfg.closeEncounterFactor;
    const m = this.massive.length;
    const bs = this.bodies;
    for (let row = 0; row < this.ships.length; row++) {
      const s = this.ships[row];
      const sb = bs[s];
      if (sb.attach) continue;

      // Clear "departing" once outside the host's contact zone (with margin).
      if (sb.departing >= 0) {
        const h = this.index(sb.departing);
        if (h < 0) sb.departing = -1;
        else {
          const hb = bs[h];
          const d = Math.hypot(sb.x - hb.x, sb.y - hb.y);
          if (d > (hb.radius + sb.radius) * 1.5 && d > this.captureRadius(hb) * 1.05) sb.departing = -1;
          // A launch too weak to climb out falls back: once coasting inward, the host is solid again
          // (otherwise the ship would tunnel through the point mass and get flung out for free).
          else if ((sb.x - hb.x) * (sb.vx - hb.vx) + (sb.y - hb.y) * (sb.vy - hb.vy) < 0 && !this.burns.some((q) => q.ship === sb.id)) sb.departing = -1;
        }
      }

      let hitT = Infinity, hitB = -1, hx = 0, hy = 0;
      for (const b of this.massive) {
        const bb = bs[b];
        if (bb.id === sb.departing) continue;
        const contact = sb.radius + bb.radius;
        if (World.swept(this.startX[s] - this.startX[b], this.startY[s] - this.startY[b], sb.x - bb.x, sb.y - bb.y, contact, this.sweepOut) && this.sweepOut.t < hitT) {
          hitT = this.sweepOut.t; hitB = b; hx = this.sweepOut.x; hy = this.sweepOut.y;
        }
      }
      if (hitB >= 0) {
        const bb = bs[hitB];
        const contact = sb.radius + bb.radius;
        if (sb.target === bb.id && cfg.docking && Math.hypot(sb.vx - bb.vx, sb.vy - bb.vy) <= cfg.landSpeed) {
          // Touching the target gently enough: land on it.
          this.dock(s, hitB, hx, hy, contact, events);
          continue;
        }
        this.attachShip(s, hitB, hx, hy, contact, AttachMode.Crash);
        events.push({ step: this.step, type: 'collision', body: sb.id, with: bb.id });
        continue;
      }

      // Target docking: brake to a stop at the target, then latch on.
      if (sb.target >= 0 && cfg.docking && sb.target !== sb.departing) {
        const t = this.index(sb.target);
        if (t >= 0 && this.dockCheck(s, t, events)) continue;
      }

      if (!(factor > 0)) continue;
      for (let col = 0; col < m; col++) {
        const bb = bs[this.massive[col]];
        const d = Math.hypot(sb.x - bb.x, sb.y - bb.y);
        const st = this.encounters[row * m + col];
        if (d < bb.radius * factor) {
          if (st.distance === Infinity) events.push({ step: this.step, type: 'encounterBegan', ship: sb.id, body: bb.id, distance: d });
          else if (d > st.distance && !st.receding) {
            events.push({ step: this.step - 1, type: 'closestApproach', ship: sb.id, body: bb.id, distance: st.distance });
            st.receding = true;
          } else if (d < st.distance) st.receding = false;
          st.distance = d;
        } else if (st.distance !== Infinity) {
          if (!st.receding) events.push({ step: this.step - 1, type: 'closestApproach', ship: sb.id, body: bb.id, distance: st.distance });
          events.push({ step: this.step, type: 'encounterEnded', ship: sb.id, body: bb.id });
          st.distance = Infinity;
          st.receding = false;
        }
      }
    }
  }

  captureRadius(b: Body): number {
    const c = this.config;
    return Math.max(b.radius * c.captureFactor, c.captureMin);
  }

  /**
   * Docking for a free ship with a target. Returns true if it docked. The
   * brake starts when the straight-line stopping distance at the brake's net
   * deceleration reaches the distance to the stop point: the closest point of
   * the relative path, held off the surface (and out where the target's
   * gravity is at most half the brake). Arrivals faster than config.dockSpeed
   * beyond the target's own escape speed, or with too little fuel to stop,
   * are refused for the pass. At a base the catcher brakes instead: harder,
   * for free, and up to config.baseDockSpeed.
   */
  private dockCheck(s: number, t: number, events: SimEvent[]): boolean {
    const cfg = this.config;
    const sb = this.bodies[s], tb = this.bodies[t];
    const rx = sb.x - tb.x, ry = sb.y - tb.y;
    const vx = sb.vx - tb.vx, vy = sb.vy - tb.vy;
    const d = Math.hypot(rx, ry), v = Math.hypot(vx, vy);
    if (sb.dockState === 1) {
      if (v <= Math.max(cfg.dockSettle, cfg.dockAccel * cfg.dt)) {
        // The last sliver of relative speed is paid too (a catcher takes it for free).
        if (!this.burns.some((b) => b.ship === sb.id && b.free)) sb.brakeSpent = sb.brakeSpent + this.spend(sb, v, events);
        this.dock(s, t, rx, ry, d, events);
        return true;
      }
      return false;
    }
    const closing = rx * vx + ry * vy < 0;
    if (!closing) {
      sb.dockState = 0;
      return false;
    }
    if (sb.dockState !== 0 || !(v > 0) || this.isBurning(sb.id)) return false;
    const cap = this.captureRadius(tb);
    const ux = vx / v, uy = vy / v;
    const along = -(rx * ux + ry * uy);
    const miss = Math.abs(rx * uy - ry * ux);
    if (miss >= cap) return false;
    const gm = cfg.G * tb.mass;
    const accel = tb.base ? cfg.baseCatchAccel : cfg.dockAccel;
    const rs = Math.max(miss, tb.radius * 1.5 + sb.radius, Math.sqrt((2 * gm) / accel));
    if (rs > cap) return false; // can't hold station anywhere in the zone (the star)
    const toStop = along - Math.sqrt(Math.max(0, rs * rs - miss * miss));
    const decel = accel - gm / (rs * rs);
    if ((v * v) / (2 * decel) < toStop - v * cfg.dt) return false;
    const excess = Math.sqrt(Math.max(0, v * v - (2 * gm) / d));
    const limit = tb.base ? cfg.baseDockSpeed : cfg.dockSpeed;
    if (excess > limit) {
      sb.dockState = 2;
      events.push({ step: this.step, type: 'dockFailed', ship: sb.id, body: tb.id, need: excess, reason: 'fast' });
    } else if (!tb.base && sb.fuel < v) {
      sb.dockState = 2;
      events.push({ step: this.step, type: 'dockFailed', ship: sb.id, body: tb.id, need: v, reason: 'fuel' });
    } else {
      sb.dockState = 1;
      sb.brakeSpent = 0;
      this.burns.push({ ship: sb.id, dx: -ux, dy: -uy, remaining: Infinity, accel, brake: tb.id, free: tb.base });
      events.push({ step: this.step, type: 'burnStart', ship: sb.id });
      events.push({ step: this.step, type: 'dockBraking', ship: sb.id, body: tb.id, caught: tb.base, excess, limit });
    }
    return false;
  }

  private dock(s: number, host: number, dx: number, dy: number, dist: number, events: SimEvent[]) {
    const sb = this.bodies[s];
    const cost = sb.dockState === 1 ? sb.brakeSpent : 0;
    this.attachShip(s, host, dx, dy, dist, AttachMode.Dock);
    sb.target = -1;
    sb.dockState = 0;
    sb.brakeSpent = 0;
    // Any burn still running on a ship that has just docked is spent.
    this.burns = this.burns.filter((b) => b.ship !== sb.id);
    events.push({ step: this.step, type: 'docked', ship: sb.id, body: this.bodies[host].id, cost });
  }

  private attachShip(s: number, b: number, dx: number, dy: number, dist: number, mode: AttachMode) {
    const sb = this.bodies[s], bb = this.bodies[b];
    const len = Math.hypot(dx, dy);
    const ux = len > 0 ? dx / len : 1, uy = len > 0 ? dy / len : 0;
    const ox = ux * dist, oy = uy * dist;
    sb.attach = { host: bb.id, mode, step: this.step, ox, oy };
    sb.x = bb.x + ox;
    sb.y = bb.y + oy;
    sb.vx = bb.vx;
    sb.vy = bb.vy;
    sb.dockState = 0;
    sb.departing = -1;
    this.acc[2 * s] = 0;
    this.acc[2 * s + 1] = 0;
    if (mode === AttachMode.Crash) this.burns = this.burns.filter((x) => x.ship !== sb.id);
  }

  private updateMassiveContacts(events: SimEvent[]) {
    const m = this.massive.length;
    for (let a = 0; a < m - 1; a++) {
      for (let c = a + 1; c < m; c++) {
        const A = this.bodies[this.massive[a]], C = this.bodies[this.massive[c]];
        const touching = Math.hypot(A.x - C.x, A.y - C.y) <= A.radius + C.radius;
        if (touching && !this.contacts[a * m + c]) events.push({ step: this.step, type: 'collision', body: A.id, with: C.id });
        this.contacts[a * m + c] = touching;
      }
    }
  }

  // ---- diagnostics ----

  /** Total energy of the massive bodies (kinetic + pairwise potential), for drift tests. */
  energy(): number {
    let e = 0;
    const ms = this.massive.map((i) => this.bodies[i]);
    for (const b of ms) if (!b.pinned) e += 0.5 * b.mass * (b.vx * b.vx + b.vy * b.vy);
    for (let i = 0; i < ms.length; i++) for (let j = i + 1; j < ms.length; j++) e -= (this.config.G * ms[i].mass * ms[j].mass) / Math.hypot(ms[i].x - ms[j].x, ms[i].y - ms[j].y);
    return e;
  }
}
