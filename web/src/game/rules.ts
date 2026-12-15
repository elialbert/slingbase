// Orbital logistics rules (vision §6), layered on top of the engine.
// Deterministic: runs once per fixed step after the engine step, iterates
// arrays in id order, no clock or randomness. Everything that changes physics
// (robot burns, refuelling, new ships) goes to the engine as inputs.

import { AttachMode, Kind, makeShip, type Body, type Input, type SimEvent, type World } from '../sim/world';
import { predict } from '../sim/predict';

export interface Rules {
  /** Ore mined per game second while docked at an ore body. */
  mineRate: number;
  /** Ore a ship can carry. */
  cargoCap: number;
  /** Ore unloaded per game second at a depot. */
  unloadRate: number;
  /** Ship tank, Δv (u/s). */
  tank: number;
  /** Refuel speed at a depot, Δv per game second. */
  refuelRate: number;
  /** Ore spent per unit of Δv refuelled ("moving ships requires energy"). */
  orePerDv: number;
  /** Ore to build a ship at a depot. */
  shipCost: number;
  /** Ore (carried as cargo) to set up a depot on another body. */
  depotCost: number;
  /** Robots launch when the phase is within this many degrees of the taught one... */
  windowDeg: number;
  /** ...or immediately if the window is ignored. */
  ignoreWindows: boolean;
  /** Robots simulate the taught burns inside a wide window and launch at the smallest predicted miss. */
  simulateLaunch: boolean;
  /** ...within ±this many degrees of the taught alignment. */
  scanDeg: number;
  /** ...and only if that miss is under this distance (corrections fix the rest). */
  launchMiss: number;
  /** Robot course correction: max Δv it will spend fixing a drifting replay. */
  correctionBudget: number;
  /**
   * Launch adjustment: before leaving, a robot nudges its first taught burn
   * (Newton steps from the taught burn, checked by simulation) so the route
   * docks in today's sky. It never adds more than this much Δv to that burn;
   * if nudging doesn't converge it skips the window instead of flying blind.
   */
  launchAdjust: number;
  /** Thrust cap the robots use, u/s² (copied from the app thrust settings). */
  accel: number;
}

export function defaultRules(): Rules {
  return {
    mineRate: 4,
    cargoCap: 20,
    unloadRate: 10,
    tank: 60,
    refuelRate: 10,
    orePerDv: 0.15,
    shipCost: 40,
    depotCost: 20,
    windowDeg: 1.5,
    ignoreWindows: false,
    simulateLaunch: true,
    scanDeg: 25,
    launchMiss: 30,
    correctionBudget: 6,
    launchAdjust: 6,
    accel: 10,
  };
}

/** One burn of a taught route, in the ship's local frame at the time. */
export interface Leg {
  /** Steps after the route's launch. */
  at: number;
  /** Δv along prograde (ship velocity relative to the star) and radial-out. */
  pro: number;
  rad: number;
}

export interface Route {
  id: number;
  from: number;
  to: number;
  /** Relative longitude of `to` from `from` around the primary at launch (phaseOf), radians. */
  phase: number;
  legs: Leg[];
  /** Flight time when taught, steps. */
  flight: number;
  /** Fuel the taught flight used (burns + docking). */
  dv: number;
  /** Windows robots flew this route in, and windows they skipped (too far off it to nudge). */
  flown: number;
  skipped: number;
  /**
   * Launch pad: where on the host the ship sat when taught, as an angle from
   * the host's prograde and a distance. Robots ride to it before launching, so
   * every launch starts from the same spot in the host's well.
   */
  pad?: { ang: number; r: number };
}

export interface ShipState {
  id: number;
  name: string;
  cargo: number;
  /** Taught route ids this ship cycles through. */
  orders: number[];
  /** Index into orders of the next route to fly. */
  orderIdx: number;
  /** Autopilot on (follows orders). */
  auto: boolean;
  /** Recording a route: from body and launch step (-1 = not yet launched). */
  rec: { from: number; launch: number; legs: Leg[]; dv0: number; phases: number[]; pad?: { ang: number; r: number } } | null;
  /**
   * Flying a route: route id, launch step, next leg index, the legs as flown
   * (the taught ones with the launch adjustment applied) and that adjustment's size.
   */
  fly: { route: number; launch: number; leg: number; fixes: number; spent: number; legs: Leg[]; adj: number } | null;
  /** This window was skipped: don't scan again until the phase leaves the scan range. */
  skipWindow: boolean;
  /** Why the last window was skipped ('' if it wasn't), for the robot's card. */
  lastSkip: string;
  /** Previous wrapped phase error while waiting for a window (for crossing detection). */
  prevPhaseErr: number;
  /** Launch scan: last simulated miss (NaN when not scanning). */
  prevMiss: number;
  /** Lifetime stats. */
  delivered: number;
  trips: number;
  dvUsed: number;
}

/** A waiting robot's next launch, from Game.nextLaunch. */
export interface LaunchInfo {
  ready: number;
  window: number;
  open: boolean;
  route: Route;
  err: number;
  drift: number;
  scan: number;
}

export interface Deposit {
  body: number;
  ore: number;
  initial: number;
}

export interface Goal {
  ore: number;
  /** Optional time limit in game seconds (0 = none). */
  time: number;
}

/** A daily-puzzle objective (vision §8), built from existing mechanics only. */
export interface Puzzle {
  /** reach: dock at every target (any order). escape: get farther than `radius` from the star. */
  kind: 'reach' | 'escape';
  targets: number[];
  radius: number;
  /** Δv used for gold / silver / bronze (lower is better). */
  medals: [number, number, number];
  /** One-line brief shown on start. */
  brief: string;
}

export interface GameState {
  stock: number;
  delivered: number;
  depots: number[];
  deposits: Deposit[];
  ships: ShipState[];
  routes: Route[];
  nextRouteId: number;
  nextShipId: number;
  fuelBought: number;
  goal: Goal | null;
  doneStep: number;
  puzzle: Puzzle | null;
  /** Puzzle targets docked at so far (ids, in order). */
  visited: number[];
  /** Sum of the ships' starting fuel (puzzle score = fuel spent). */
  fuel0: number;
  /** Puzzle score, set when solved. */
  score: number;
  /** Things to show/hear (not part of rules). Cleared by the app each frame. */
  notes: { step: number; text: string; kind: 'dock' | 'deliver' | 'build' | 'route' | 'goal' | 'info' }[];
}

export type GameAction =
  | { kind: 'build'; depot: number }
  | { kind: 'depot'; ship: number }
  | { kind: 'teach'; ship: number }
  | { kind: 'cancelTeach'; ship: number }
  | { kind: 'auto'; ship: number; on: boolean }
  | { kind: 'clearOrders'; ship: number }
  | { kind: 'addOrder'; ship: number; route: number }
  | { kind: 'deleteRoute'; route: number };

export function cloneGame(g: GameState): GameState {
  return {
    stock: g.stock,
    delivered: g.delivered,
    depots: g.depots.slice(),
    deposits: g.deposits.map((d) => ({ ...d })),
    ships: g.ships.map((s) => ({
      ...s,
      orders: s.orders.slice(),
      rec: s.rec ? { ...s.rec, legs: s.rec.legs.map((l) => ({ ...l })), phases: s.rec.phases.slice(), pad: s.rec.pad ? { ...s.rec.pad } : undefined } : null,
      fly: s.fly ? { ...s.fly, legs: s.fly.legs.map((l) => ({ ...l })) } : null,
    })),
    routes: g.routes.map((r) => ({ ...r, legs: r.legs.map((l) => ({ ...l })), pad: r.pad ? { ...r.pad } : undefined })),
    nextRouteId: g.nextRouteId,
    nextShipId: g.nextShipId,
    fuelBought: g.fuelBought,
    goal: g.goal ? { ...g.goal } : null,
    doneStep: g.doneStep,
    puzzle: g.puzzle,
    visited: g.visited.slice(),
    fuel0: g.fuel0,
    score: g.score,
    notes: [],
  };
}

export function newShipState(id: number, name: string): ShipState {
  return { id, name, cargo: 0, orders: [], orderIdx: 0, auto: false, rec: null, fly: null, prevPhaseErr: NaN, prevMiss: NaN, skipWindow: false, lastSkip: '', delivered: 0, trips: 0, dvUsed: 0 };
}

const ROBOT_NAMES = ['Ada', 'Bolt', 'Cog', 'Dot', 'Echo', 'Flux', 'Gizmo', 'Hex', 'Ion', 'Jolt', 'Kip', 'Lumen', 'Mote', 'Nib', 'Ohm', 'Pip', 'Quill', 'Rivet', 'Sprocket', 'Tock', 'Unit', 'Volt', 'Widget', 'Xeno', 'Yoke', 'Zap'];
export function robotName(n: number): string {
  const base = ROBOT_NAMES[n % ROBOT_NAMES.length];
  const gen = Math.floor(n / ROBOT_NAMES.length);
  return gen ? `${base}-${gen + 1}` : base;
}

// ---- geometry helpers ----

/** The system's primary: the most massive body (ties: lowest id). */
export function primaryOf(w: World): Body {
  let best = w.bodies[w.massive[0]];
  for (const i of w.massive) if (w.bodies[i].mass > best.mass) best = w.bodies[i];
  return best;
}

/** Unit prograde (velocity relative to the primary) and radial-out vectors of a body. */
export function localFrame(w: World, b: Body): { px: number; py: number; rx: number; ry: number } {
  const p = primaryOf(w);
  let vx = b.vx - p.vx, vy = b.vy - p.vy;
  let rx = b.x - p.x, ry = b.y - p.y;
  const rl = Math.hypot(rx, ry) || 1;
  rx /= rl; ry /= rl;
  const vl = Math.hypot(vx, vy);
  if (vl > 1e-9) { vx /= vl; vy /= vl; } else { vx = -ry; vy = rx; }
  // Radial axis: outward, made perpendicular to prograde (left or right of it).
  const cross = vx * ry - vy * rx;
  const ox = cross >= 0 ? -vy : vy, oy = cross >= 0 ? vx : -vx;
  return { px: vx, py: vy, rx: ox, ry: oy };
}

/**
 * Alignment of `to` relative to `from`: the angle between them as seen from
 * the primary (relative longitude, the quantity transfer windows depend on).
 * Bodies orbiting a planet use their planet's longitude plus a small share of
 * their own phase around it, so moons still repeat with their planet.
 */
export function phaseOf(w: World, from: Body, to: Body): number {
  const p = primaryOf(w);
  const ax = from.x - p.x, ay = from.y - p.y;
  const bx = to.x - p.x, by = to.y - p.y;
  return Math.atan2(ax * by - ay * bx, ax * bx + ay * by);
}

function lookupPhase(pairs: number[], id: number): number {
  for (let i = 0; i < pairs.length; i += 2) if (pairs[i] === id) return pairs[i + 1];
  return 0;
}

/** A docked ship's spot on its host: angle from the host's prograde (velocity) and distance. */
export function padOf(b: Body, host: Body): { ang: number; r: number } | undefined {
  if (!b.attach) return undefined;
  return { ang: wrap(Math.atan2(b.attach.oy, b.attach.ox) - Math.atan2(host.vy, host.vx)), r: Math.hypot(b.attach.ox, b.attach.oy) };
}

export function wrap(a: number): number {
  while (a > Math.PI) a -= 2 * Math.PI;
  while (a < -Math.PI) a += 2 * Math.PI;
  return a;
}

// ---- rules ----

/** Robots check their predicted arrival this often in flight, steps. */
const FIX_EVERY = 360;
/** Launch scan cadence, steps. */
const SCAN_EVERY = 30;

/** Longest look-ahead for a route's next alignment, steps (10 game minutes). */
const WINDOW_HORIZON = 120 * 600;

export class Game {
  constructor(public rules: Rules) {}

  /**
   * Alignment times already found per route (steps where its phase error
   * crosses zero, searched over [from, to]). Derived from the massive bodies
   * alone, whose motion ships can't change, so it stays valid; a cache only,
   * never part of the game state.
   */
  private alignments = new WeakMap<Route, { from: number; to: number; at: number[] }>();

  /**
   * The first step at or after `after` where the route's alignment comes
   * round (phase error crosses zero), found by running the route's two
   * bodies and the massive ones forward on a reduced clone. -1 if not within
   * WINDOW_HORIZON of now.
   */
  alignmentAfter(w: World, route: Route, after: number): number {
    const m = this.alignments.get(route);
    if (m && m.from <= Math.max(after, w.step)) {
      const c = m.at.find((x) => x >= after);
      if (c !== undefined) return c;
      if (m.to >= w.step + WINDOW_HORIZON) return -1;
    }
    const sw = w.reduced([route.from, route.to]);
    const from = sw.body(route.from), to = sw.body(route.to);
    if (!from || !to) return -1;
    const at: number[] = [];
    const sink: SimEvent[] = [];
    const end = w.step + WINDOW_HORIZON;
    let prev = wrap(phaseOf(sw, from, to) - route.phase);
    while (sw.step < end) {
      for (let k = 0; k < 4; k++) { sw.stepOnce(sink); sink.length = 0; }
      const e = wrap(phaseOf(sw, sw.body(route.from)!, sw.body(route.to)!) - route.phase);
      // A sign change through zero, not the wrap at ±π.
      if (Math.sign(e) !== Math.sign(prev) && Math.abs(e - prev) < 1) at.push(sw.step);
      prev = e;
    }
    this.alignments.set(route, { from: w.step, to: end, at });
    return at.find((x) => x >= after) ?? -1;
  }

  ship(g: GameState, id: number): ShipState | undefined {
    for (const s of g.ships) if (s.id === id) return s;
    return undefined;
  }

  deposit(g: GameState, body: number): Deposit | undefined {
    for (const d of g.deposits) if (d.body === body) return d;
    return undefined;
  }

  isDepot(g: GameState, body: number): boolean {
    return g.depots.includes(body);
  }

  /** A player action, at world.step (logged and replayed by the session). Returns engine inputs to schedule now. */
  apply(g: GameState, w: World, a: GameAction): Input[] {
    const out: Input[] = [];
    const R = this.rules;
    switch (a.kind) {
      case 'build': {
        if (!this.isDepot(g, a.depot) || g.stock < R.shipCost) break;
        const host = w.body(a.depot);
        if (!host) break;
        g.stock -= R.shipCost;
        const id = g.nextShipId++;
        const n = g.ships.length;
        // Parked on the depot body at a slot angle that depends only on count.
        const ang = n * 2.39996;
        const dist = Math.max(host.radius * 1.6, 1.5);
        const ox = Math.cos(ang) * dist, oy = Math.sin(ang) * dist;
        const b = makeShip(id, host.x + ox, host.y + oy, host.vx, host.vy, 0.2, R.tank);
        b.attach = { host: host.id, mode: AttachMode.Dock, step: w.step, ox, oy };
        out.push({ kind: 'spawn', step: w.step, body: b });
        g.ships.push(newShipState(id, robotName(n)));
        g.ships.sort((x, y) => x.id - y.id);
        g.notes.push({ step: w.step, text: `${robotName(n)} built`, kind: 'build' });
        break;
      }
      case 'depot': {
        const s = this.ship(g, a.ship);
        const b = w.body(a.ship);
        if (!s || !b?.attach || b.attach.mode !== AttachMode.Dock) break;
        if (s.cargo < R.depotCost || this.isDepot(g, b.attach.host)) break;
        s.cargo -= R.depotCost;
        // A depot comes with a base (catcher + mass driver) if the body has none.
        if (!w.body(b.attach.host)?.base) out.push({ kind: 'base', body: b.attach.host, step: w.step, on: true });
        g.depots.push(b.attach.host);
        g.depots.sort((x, y) => x - y);
        g.notes.push({ step: w.step, text: `Depot set up`, kind: 'build' });
        break;
      }
      case 'teach': {
        const s = this.ship(g, a.ship);
        const b = w.body(a.ship);
        if (!s || !b?.attach || b.attach.mode !== AttachMode.Dock) break;
        s.rec = { from: b.attach.host, launch: -1, legs: [], dv0: b.fuel, phases: [] };
        s.auto = false;
        s.fly = null;
        break;
      }
      case 'cancelTeach': {
        const s = this.ship(g, a.ship);
        if (s) s.rec = null;
        break;
      }
      case 'auto': {
        const s = this.ship(g, a.ship);
        if (s) {
          s.auto = a.on && s.orders.length > 0;
          s.prevPhaseErr = NaN;
          s.prevMiss = NaN;
          if (!s.auto) s.fly = null;
        }
        break;
      }
      case 'clearOrders': {
        const s = this.ship(g, a.ship);
        if (s) { s.orders = []; s.orderIdx = 0; s.auto = false; s.fly = null; }
        break;
      }
      case 'addOrder': {
        const s = this.ship(g, a.ship);
        if (s && g.routes.some((r) => r.id === a.route)) s.orders.push(a.route);
        break;
      }
      case 'deleteRoute': {
        g.routes = g.routes.filter((r) => r.id !== a.route);
        for (const s of g.ships) {
          s.orders = s.orders.filter((r) => r !== a.route);
          if (s.orderIdx >= s.orders.length) s.orderIdx = 0;
          if (s.fly?.route === a.route) s.fly = null;
          if (!s.orders.length) s.auto = false;
        }
        break;
      }
    }
    return out;
  }

  /** The player committed an engine input (for route recording). Called when it applies. */
  onPlayerInput(g: GameState, w: World, inp: Input) {
    if (inp.kind !== 'burn' && inp.kind !== 'impulse') return;
    const s = this.ship(g, inp.ship);
    const b = w.body(inp.ship);
    if (!s?.rec || !b) return;
    if (s.rec.launch < 0) {
      if (!b.attach) { s.rec = null; return; } // drifted off somehow
      s.rec.launch = w.step;
      // Every body's phase in the launch body's frame (id, phase pairs, id order);
      // the destination is only known on arrival.
      const from = w.body(s.rec.from);
      if (from) s.rec.pad = padOf(b, from);
      if (from) for (const o of w.bodies) if (o.kind !== Kind.Ship && o.id !== from.id) s.rec.phases.push(o.id, phaseOf(w, from, o));
    }
    const f = localFrame(w, b);
    const dvx = inp.kind === 'burn' ? inp.dx * inp.dv : inp.dvx;
    const dvy = inp.kind === 'burn' ? inp.dy * inp.dv : inp.dvy;
    s.rec.legs.push({ at: w.step - s.rec.launch, pro: dvx * f.px + dvy * f.py, rad: dvx * f.rx + dvy * f.ry });
  }

  /** Before the engine step: robot decisions. Returns inputs to schedule at w.step. */
  preStep(g: GameState, w: World): Input[] {
    const out: Input[] = [];
    const R = this.rules;
    for (const s of g.ships) {
      const b = w.body(s.id);
      if (!b || (b.attach && b.attach.mode === AttachMode.Crash)) continue;
      if (s.fly) {
        const route = g.routes.find((r) => r.id === s.fly!.route);
        if (!route) { s.fly = null; continue; }
        const legs = s.fly.legs;
        // Execute legs due now.
        while (s.fly.leg < legs.length && legs[s.fly.leg].at <= w.step - s.fly.launch) {
          const leg = legs[s.fly.leg++];
          const f = localFrame(w, b);
          const dvx = leg.pro * f.px + leg.rad * f.rx, dvy = leg.pro * f.py + leg.rad * f.ry;
          const dv = Math.hypot(dvx, dvy);
          if (dv > 0) out.push({ kind: 'burn', ship: s.id, step: w.step, dx: dvx / dv, dy: dvy / dv, dv, accel: R.accel });
        }
        const el = w.step - s.fly.launch;
        // Closed-loop course corrections, only once every taught burn has
        // fired: a prediction can't see burns still to come, so trimming
        // earlier would aim the ship without them and the later burns would
        // then throw it off. (The launch adjustment already fits the whole route.)
        if (!b.attach && el > 0 && el % FIX_EVERY === 0 && s.fly.leg >= legs.length && R.correctionBudget - s.fly.spent > 0.01) {
          s.fly.fixes++;
          if (!w.burns.some((u) => u.ship === s.id)) {
            const fix = this.correction(w, s.id, route.to, Math.max(240, route.flight - el + 240), R.correctionBudget - s.fly.spent);
            if (fix) {
              s.fly.spent += fix.dv;
              out.push(fix);
            }
          }
        }
        // Lost: well past the taught flight time without docking.
        if (!b.attach && el > route.flight * 1.6 + 600) {
          const why = R.correctionBudget - s.fly.spent <= 0.01 ? ' (out of correction fuel)' : '';
          s.fly = null;
          s.auto = false;
          g.notes.push({ step: w.step, text: `${s.name} missed the target${why} and is drifting`, kind: 'info' });
        }
        continue;
      }
      if (!s.auto || !b.attach || s.orders.length === 0 || s.rec) continue;
      // Docked, on autopilot: ready to leave?
      const route = g.routes.find((r) => r.id === s.orders[s.orderIdx % s.orders.length]);
      if (!route) continue;
      if (b.attach.host !== route.from) {
        // Not where this order starts: try the next order that starts here.
        const k = s.orders.findIndex((rid) => g.routes.find((r) => r.id === rid)?.from === b.attach!.host);
        if (k >= 0) s.orderIdx = k;
        continue;
      }
      if (!this.readyToLeave(g, w, s, b)) { s.prevPhaseErr = NaN; continue; }
      // Ride to the route's launch pad (same spot relative to the host's prograde as when taught).
      if (route.pad) {
        const h = w.body(b.attach.host);
        if (h) {
          const a = Math.atan2(h.vy, h.vx) + route.pad.ang;
          b.attach.ox = Math.cos(a) * route.pad.r;
          b.attach.oy = Math.sin(a) * route.pad.r;
          b.x = h.x + b.attach.ox; b.y = h.y + b.attach.oy;
        }
      }
      if (b.fuel < route.dv * 1.02 + 0.5) continue; // wait for fuel
      const from = w.body(route.from), to = w.body(route.to);
      if (!from || !to) continue;
      const dest = this.deposit(g, route.to);
      if (dest && dest.ore <= 1e-9 && !this.isDepot(g, route.to) && s.cargo <= 1e-9) {
        s.auto = false;
        g.notes.push({ step: w.step, text: `${s.name}: destination mined out — autopilot off. Teach a new route.`, kind: 'info' });
        continue;
      }
      const err = wrap(phaseOf(w, from, to) - route.phase);
      let legs = route.legs, adj = 0;
      let go: boolean;
      if (R.ignoreWindows) go = true;
      else if (R.simulateLaunch) {
        // Inside the wide window, simulate the taught burns every SCAN_EVERY
        // steps; at the smallest predicted miss (seen one scan late), nudge
        // the first burn until the route docks, or skip the window.
        if (Math.abs(err) > (R.scanDeg * Math.PI) / 180) {
          if (Number.isFinite(s.prevMiss) && !s.skipWindow) this.skip(g, w, s, route, 'too far off your route');
          s.prevMiss = NaN;
          s.skipWindow = false;
          continue;
        }
        if (s.skipWindow) continue;
        // Coarse cadence while far off, fine near the minimum.
        const cadence = Number.isFinite(s.prevMiss) && s.prevMiss < 3 * R.launchMiss ? SCAN_EVERY : SCAN_EVERY * 6;
        if (w.step % cadence !== 0) continue;
        const miss = this.simulateRoute(w, s.id, route);
        const prev = s.prevMiss;
        s.prevMiss = miss;
        go = Number.isFinite(prev) && miss > prev && prev < R.launchMiss;
        if (go) {
          const plan = this.planLaunch(w, s.id, route);
          if (!plan) { this.skip(g, w, s, route, 'too far off your route to nudge'); continue; }
          if (b.fuel < route.dv * 1.02 + plan.adj + 0.5) { this.skip(g, w, s, route, 'not enough fuel for this window'); continue; }
          legs = plan.legs;
          adj = plan.adj;
        }
      } else {
        go = Math.abs(err) < (R.windowDeg * Math.PI) / 180 ||
          (Number.isFinite(s.prevPhaseErr) && Math.sign(err) !== Math.sign(s.prevPhaseErr) && Math.abs(err - s.prevPhaseErr) < 1);
      }
      s.prevPhaseErr = err;
      if (!go) continue;
      s.prevMiss = NaN;
      s.lastSkip = '';
      route.flown++;
      s.fly = { route: route.id, launch: w.step, leg: 0, fixes: 0, spent: 0, legs: legs.map((l) => ({ ...l })), adj };
      s.prevPhaseErr = NaN;
      s.orderIdx = (s.orderIdx + 1) % s.orders.length;
      // Legs at offset 0 fire right now.
      const f = localFrame(w, b);
      while (s.fly.leg < legs.length && legs[s.fly.leg].at === 0) {
        const leg = legs[s.fly.leg++];
        const dvx = leg.pro * f.px + leg.rad * f.rx, dvy = leg.pro * f.py + leg.rad * f.ry;
        const dv = Math.hypot(dvx, dvy);
        if (dv > 0) out.push({ kind: 'burn', ship: s.id, step: w.step, dx: dvx / dv, dy: dvy / dv, dv, accel: R.accel });
      }
      out.push({ kind: 'target', ship: s.id, step: w.step, target: route.to });
    }
    return out;
  }

  /** A robot passes on this window (it stays docked and waits for the next one). */
  private skip(g: GameState, w: World, s: ShipState, route: Route, why: string) {
    s.skipWindow = true;
    s.prevMiss = NaN;
    s.lastSkip = why;
    route.skipped++;
    g.notes.push({ step: w.step, text: `${s.name} skipped a window: ${why}`, kind: 'info' });
  }

  /**
   * A small burn that moves the predicted closest approach to `target` onto
   * it: one Newton step on the miss vector at the baseline closest-approach
   * time, with a finite-difference Jacobian (3 predictions), checked by a 4th.
   * Deterministic (prediction is). Returns null if nothing helps.
   */
  correction(w: World, ship: number, target: number, horizon: number, budget: number, atStep = -1): (Input & { dv: number }) | null {
    if (budget <= 0.01) return null;
    const every = 4;
    const R = this.rules;
    const run = (dvx: number, dvy: number) => {
      const dv = Math.hypot(dvx, dvy);
      const extra: Input[] = dv > 0 ? [{ kind: 'burn', ship, step: w.step, dx: dvx / dv, dy: dvy / dv, dv, accel: R.accel }] : [];
      // Docking would stop the ship (and end the track): turn it off to see the miss.
      const p = predict(w, extra, horizon, every, [ship, target]);
      const a = p.tracks.get(ship)!, t = p.tracks.get(target)!;
      const docked = p.events.some((e) => e.type === 'docked' && e.ship === ship);
      const crashed = p.events.some((e) => e.type === 'collision' && e.body === ship);
      return { a, t, docked, crashed, n: p.steps.length };
    };
    const base = run(0, 0);
    if (base.docked) return null;
    let k = 0, best = Infinity;
    const distAt = (r: { a: Float64Array; t: Float64Array }, i: number) => Math.hypot(r.a[2 * i] - r.t[2 * i], r.a[2 * i + 1] - r.t[2 * i + 1]);
    if (atStep > w.step) {
      // Rendezvous at a fixed time (robots: the taught arrival).
      k = Math.min(base.n - 1, Math.round((atStep - w.step) / every));
      best = distAt(base, k);
    } else {
      for (let i = 0; i < base.n; i++) {
        const d = distAt(base, i);
        if (d < best) { best = d; k = i; }
      }
    }
    if (k < 3) return null;
    const rel = (r: { a: Float64Array; t: Float64Array }) => [r.a[2 * k] - r.t[2 * k], r.a[2 * k + 1] - r.t[2 * k + 1]];
    const r0 = rel(base);
    const eps = 0.05;
    const rx = rel(run(eps, 0)), ry = rel(run(0, eps));
    const j11 = (rx[0] - r0[0]) / eps, j21 = (rx[1] - r0[1]) / eps;
    const j12 = (ry[0] - r0[0]) / eps, j22 = (ry[1] - r0[1]) / eps;
    const det = j11 * j22 - j12 * j21;
    if (!(Math.abs(det) > 1e-9)) return null;
    let dvx = -(j22 * r0[0] - j12 * r0[1]) / det;
    let dvy = -(-j21 * r0[0] + j11 * r0[1]) / det;
    const dv = Math.hypot(dvx, dvy);
    if (dv < 1e-4) return null;
    if (dv > budget) { dvx *= budget / dv; dvy *= budget / dv; }
    const check = run(dvx, dvy);
    const after = atStep > w.step ? distAt(check, k) : Math.min(...Array.from({ length: check.n }, (_, i) => distAt(check, i)));
    if (!check.docked && (check.crashed || after >= best)) return null;
    const m = Math.hypot(dvx, dvy);
    return { kind: 'burn', ship, step: w.step, dx: dvx / m, dy: dvy / m, dv: m, accel: R.accel };
  }


  /**
   * Flies `legs` (a route's burns, each in the ship's local frame at its
   * time) from now on a reduced clone, aiming at the route's destination as a
   * robot does, so the clone's docking is the docking that would happen.
   * Returns whether it docked; a launch score (miss distance at the closest
   * approach after the first 5 s, plus 4 × any arrival speed over what the
   * destination accepts: the engine's own limit, beyond the destination's
   * escape speed); and the signed closest approach (distance, + when
   * passing on the left of the destination, − on the right), smooth through
   * zero, for the launch adjustment. (A straight-line miss read farther out
   * says little: near a planet the star's tidal pull bends the path more
   * than the planet's own gravity does.)
   */
  private flyLegs(w: World, ship: number, route: Route, legs: Leg[]): { docked: boolean; score: number; miss: number } {
    const sw = w.reduced([ship, route.to]);
    const R = this.rules, cfg = sw.config;
    const t0 = sw.step;
    const end = t0 + Math.round(route.flight * 1.6) + 240;
    const lo = t0 + 600;
    sw.schedule({ kind: 'target', ship, step: t0, target: route.to });
    let leg = 0, score = Infinity, near = Infinity, miss = NaN;
    const sink: SimEvent[] = [];
    while (sw.step < end) {
      while (leg < legs.length && legs[leg].at <= sw.step - t0) {
        const L = legs[leg++];
        const b = sw.body(ship)!;
        const f = localFrame(sw, b);
        const dvx = L.pro * f.px + L.rad * f.rx, dvy = L.pro * f.py + L.rad * f.ry;
        const dv = Math.hypot(dvx, dvy);
        if (dv > 0) sw.schedule({ kind: 'burn', ship, step: sw.step, dx: dvx / dv, dy: dvy / dv, dv, accel: R.accel });
      }
      sw.stepOnce(sink);
      sink.length = 0;
      if (sw.step < lo || sw.step % 4 !== 0) continue;
      const a = sw.body(ship)!, t = sw.body(route.to)!;
      if (a.attach) {
        if (a.attach.host === route.to) return { docked: true, score: 0, miss: 0 };
        break; // crashed, or never left the pad
      }
      const rx = a.x - t.x, ry = a.y - t.y, vx = a.vx - t.vx, vy = a.vy - t.vy;
      const d = Math.hypot(rx, ry), v = Math.hypot(vx, vy);
      if (d < near) { near = d; miss = rx * vy - ry * vx >= 0 ? d : -d; }
      if (d < 60) {
        const excess = Math.sqrt(Math.max(0, v * v - (2 * cfg.G * t.mass) / d));
        const limit = t.base ? cfg.baseDockSpeed : cfg.dockSpeed;
        const sc = d + 4 * Math.max(0, excess - limit);
        if (sc < score) score = sc;
      } else if (score < 60 && d > 120) break; // past the encounter
    }
    return { docked: false, score, miss };
  }

  /** Launch score for flying the taught route as taught from now (lower is better; 0 = docks). */
  simulateRoute(w: World, ship: number, route: Route): number {
    return this.flyLegs(w, ship, route, route.legs).score;
  }

  /**
   * The launch adjustment: nudges the first taught burn (prograde and radial
   * parts) until a simulation of the whole route docks. Each step is the
   * smallest nudge that zeroes the signed closest approach to first order
   * (finite-difference gradient), halved while it makes the miss worse. A nudge, not a search: it starts from the taught burn and gives up
   * after a few steps or past rules.launchAdjust, so a robot keeps the route
   * it was taught or doesn't fly. Deterministic (simulation is). Null = no fit.
   */
  planLaunch(w: World, ship: number, route: Route): { legs: Leg[]; adj: number } | null {
    if (!route.legs.length) return null;
    const R = this.rules;
    const nudged = (p: number, r: number) => route.legs.map((l, i) => (i === 0 ? { ...l, pro: l.pro + p, rad: l.rad + r } : { ...l }));
    const fly = (p: number, r: number) => this.flyLegs(w, ship, route, nudged(p, r));
    const done = (p: number, r: number) => ({ legs: nudged(p, r), adj: Math.hypot(p, r) });
    let p = 0, r = 0;
    let cur = fly(0, 0);
    const eps = 0.02;
    for (let it = 0; it < 6; it++) {
      if (cur.docked) return done(p, r);
      if (!Number.isFinite(cur.miss)) return null;
      const fp = fly(p + eps, r);
      if (fp.docked) return done(p + eps, r);
      const fr = fly(p, r + eps);
      if (fr.docked) return done(p, r + eps);
      const gp = (fp.miss - cur.miss) / eps, gr = (fr.miss - cur.miss) / eps;
      const g2 = gp * gp + gr * gr;
      if (!(g2 > 1e-12)) return null;
      const sp = (-cur.miss * gp) / g2, sr = (-cur.miss * gr) / g2;
      let moved = false;
      for (let h = 1; h >= 1 / 8; h /= 2) {
        const np = p + sp * h, nr = r + sr * h;
        if (!(Math.hypot(np, nr) <= R.launchAdjust)) continue;
        const next = fly(np, nr);
        if (next.docked) return done(np, nr);
        if (Math.abs(next.miss) < Math.abs(cur.miss)) { p = np; r = nr; cur = next; moved = true; break; }
      }
      if (!moved) return null;
    }
    return cur.docked ? done(p, r) : null;
  }

  /**
   * When a docked autopilot robot should next leave, for its card (not used
   * by the rules themselves). ready: game seconds until it's done loading,
   * unloading or refuelling (0 = ready; Infinity = stuck without fuel).
   * window: game seconds until its route's alignment next comes round, at or
   * after `ready`. The alignment drifts at the difference of the two bodies'
   * angular rates around the primary, measured now; orbits aren't circular,
   * so it's an estimate that firms up as the window nears. open: the robot is
   * inside the window now, choosing its moment. err: the alignment's
   * current offset from the taught phase (radians, wrapped), drift: its rate
   * now (radians per game second), scan: the window's half-width (radians);
   * these draw the card's phase dial. Null when it isn't waiting to launch
   * (not on autopilot, flying, or no order starts here).
   */
  nextLaunch(g: GameState, w: World, s: ShipState): LaunchInfo | null {
    const b = w.body(s.id);
    if (!b?.attach || b.attach.mode !== AttachMode.Dock || !s.auto || s.fly || s.rec || !s.orders.length) return null;
    const R = this.rules;
    const route = g.routes.find((r) => r.id === s.orders[s.orderIdx % s.orders.length]);
    if (!route || route.from !== b.attach.host) return null;
    const host = b.attach.host;
    let ready = 0;
    if (this.isDepot(g, host)) {
      ready = Math.max(s.cargo / R.unloadRate, g.stock > 0 ? Math.max(0, R.tank - b.fuel) / R.refuelRate : 0);
    } else {
      const dep = this.deposit(g, host);
      if (dep && dep.ore > 0 && s.cargo < R.cargoCap) ready = Math.min(R.cargoCap - s.cargo, dep.ore) / R.mineRate;
      if (b.fuel < route.dv * 1.02 + 0.5) ready = Infinity;
    }
    const from = w.body(route.from), to = w.body(route.to);
    if (!from || !to) return null;
    const p = primaryOf(w);
    const rate = (o: Body) => {
      const rx = o.x - p.x, ry = o.y - p.y;
      return (rx * (o.vy - p.vy) - ry * (o.vx - p.vx)) / (rx * rx + ry * ry || 1);
    };
    const drift = rate(to) - rate(from);
    const err = wrap(phaseOf(w, from, to) - route.phase);
    const scan = R.simulateLaunch ? (R.scanDeg * Math.PI) / 180 : (R.windowDeg * Math.PI) / 180;
    const open = ready === 0 && Math.abs(err) <= scan && !s.skipWindow;
    const dial = { err, drift, scan };
    if (open) return { ready, window: 0, open, route, ...dial };
    if (!Number.isFinite(ready)) return { ready, window: Infinity, open, route, ...dial };
    const dt = w.config.dt;
    // Inside a skipped window: look past it (half a synodic period on).
    const syn = Math.abs(drift) > 1e-9 ? (2 * Math.PI) / Math.abs(drift) : Infinity;
    let after = w.step + Math.ceil(ready / dt);
    if (s.skipWindow && Math.abs(err) <= scan) after = Math.max(after, w.step + Math.min(Math.ceil(syn / 2 / dt), WINDOW_HORIZON / 2));
    const at = this.alignmentAfter(w, route, after);
    return { ready, window: at >= 0 ? (at - w.step) * dt : Infinity, open, route, ...dial };
  }

  /** A docked robot leaves a mine when full (or the rock is empty), a depot when empty and fuelled. */
  readyToLeave(g: GameState, w: World, s: ShipState, b: Body): boolean {
    const host = b.attach!.host;
    const R = this.rules;
    const dep = this.deposit(g, host);
    if (dep && dep.ore > 0 && s.cargo < R.cargoCap - 1e-9 && !this.isDepot(g, host)) return false;
    if (this.isDepot(g, host)) {
      if (s.cargo > 1e-9) return false;
      if (b.fuel < R.tank - 1e-9 && g.stock >= R.orePerDv * 0.5) return false;
    }
    void w;
    return true;
  }

  /** After the engine step: docking outcomes, mining, unloading, refuelling. Returns inputs for the next step. */
  postStep(g: GameState, w: World, events: SimEvent[], from: number): Input[] {
    const out: Input[] = [];
    const R = this.rules;
    const dt = w.config.dt;
    for (let e = from; e < events.length; e++) {
      const ev = events[e];
      if (ev.type === 'docked') {
        const s = this.ship(g, ev.ship);
        if (!s) continue;
        s.dvUsed += ev.cost;
        if (s.fly) {
          s.fly = null;
          s.trips++;
        }
        if (s.rec && s.rec.launch >= 0) {
          const b = w.body(s.id)!;
          const route: Route = {
            id: g.nextRouteId++,
            from: s.rec.from,
            to: ev.body,
            phase: lookupPhase(s.rec.phases, ev.body),
            legs: s.rec.legs,
            flight: w.step - s.rec.launch,
            dv: s.rec.dv0 - b.fuel,
            flown: 0,
            skipped: 0,
            pad: s.rec.pad,
          };
          g.routes.push(route);
          s.orders.push(route.id);
          s.rec = null;
          g.notes.push({ step: w.step, text: `Route learned`, kind: 'route' });
        }
        g.notes.push({ step: w.step, text: '', kind: 'dock' });
      } else if (ev.type === 'collision') {
        const s = this.ship(g, ev.body);
        if (s) { s.fly = null; s.rec = null; s.auto = false; }
      }
    }
    for (const s of g.ships) {
      const b = w.body(s.id);
      if (!b) continue;
      if (b.kind === Kind.Ship && b.attach && b.attach.mode === AttachMode.Dock) {
        const host = b.attach.host;
        const isDepot = this.isDepot(g, host);
        const dep = this.deposit(g, host);
        if (isDepot) {
          if (s.cargo > 0) {
            const u = Math.min(s.cargo, R.unloadRate * dt);
            s.cargo -= u;
            if (s.cargo < 1e-9) s.cargo = 0;
            g.stock += u;
            g.delivered += u;
            s.delivered += u;
            if (s.cargo === 0) g.notes.push({ step: w.step, text: '', kind: 'deliver' });
          }
          if (b.fuel < R.tank && g.stock > 0) {
            const want = Math.min(R.tank - b.fuel, R.refuelRate * dt);
            const cost = want * R.orePerDv;
            const got = cost <= g.stock ? want : g.stock / R.orePerDv;
            g.stock -= got * R.orePerDv;
            g.fuelBought += got;
            out.push({ kind: 'fuel', ship: s.id, step: w.step, fuel: Math.min(R.tank, b.fuel + got) });
          }
        } else if (dep && dep.ore > 0 && s.cargo < R.cargoCap) {
          const m = Math.min(R.mineRate * dt, dep.ore, R.cargoCap - s.cargo);
          dep.ore -= m;
          s.cargo += m;
        }
      }
    }
    if (g.puzzle && g.doneStep < 0) this.checkPuzzle(g, w, events, from);
    if (g.goal && g.doneStep < 0 && g.delivered >= g.goal.ore) {
      g.doneStep = w.step;
      g.notes.push({ step: w.step, text: 'Goal reached', kind: 'goal' });
    }
    return out;
  }

  /** Fuel spent by all ships so far. */
  fuelSpent(g: GameState, w: World): number {
    let f = 0;
    for (const s of g.ships) { const b = w.body(s.id); if (b) f += b.fuel; }
    return g.fuel0 - f;
  }

  private checkPuzzle(g: GameState, w: World, events: SimEvent[], from: number) {
    const P = g.puzzle!;
    let solved = false;
    if (P.kind === 'reach') {
      for (let e = from; e < events.length; e++) {
        const ev = events[e];
        if (ev.type === 'docked' && P.targets.includes(ev.body) && !g.visited.includes(ev.body)) {
          g.visited.push(ev.body);
          if (g.visited.length < P.targets.length) g.notes.push({ step: w.step, text: `${g.visited.length} / ${P.targets.length} reached`, kind: 'route' });
        }
      }
      solved = P.targets.every((t) => g.visited.includes(t));
    } else {
      const p = primaryOf(w);
      for (const s of g.ships) {
        const b = w.body(s.id);
        if (b && !b.attach && Math.hypot(b.x - p.x, b.y - p.y) > P.radius) solved = true;
      }
    }
    if (solved) {
      g.doneStep = w.step;
      g.score = this.fuelSpent(g, w);
      g.notes.push({ step: w.step, text: 'Puzzle solved', kind: 'goal' });
    }
  }
}
