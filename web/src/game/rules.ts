// Orbital logistics rules (vision §6), layered on top of the engine.
// Robots mine ore and sell it for dollars at inhabited planets (markets),
// where they also buy fuel; robots are bought with dollars too.
// Deterministic: runs once per fixed step after the engine step, iterates
// arrays in id order, no clock or randomness. Everything that changes physics
// (robot burns, refuelling, new ships) goes to the engine as inputs.

import { AttachMode, Kind, makeShip, World, type Body, type Input, type SimEvent } from '../sim/world';
import { Forecast } from '../sim/forecast';
import { cloneCourse, validCourse, type Course, type CourseInput } from './course';
import { beginSortie, cloneSorties, endSortie, newSorties, type SortieState } from './sortie';
import { mergeLanes, payloadFor, settleLanes } from './lanevariants';
import { cloneRun, LEAD, planRun, type Run, type RunAsk, type RunPlan } from './fleet';
import { tripInputs } from './trips';

export interface Rules {
  /** Ore mined per game second while docked at an ore body. */
  mineRate: number;
  /** Ore a ship can carry. */
  cargoCap: number;
  /** Ship tank, Δv (u/s). */
  tank: number;
  /** Refuel speed at a market, Δv per game second. */
  refuelRate: number;
  /** Dollars per unit of Δv refuelled at a market ("moving ships requires energy"). */
  fuelPrice: number;
  /** Dollars to buy a robot at a market. */
  shipCost: number;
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
  /**
   * Arcade lanes: every trip the pilot flies that docks somewhere new becomes
   * a route at once (one per from→to pair; a new trip replaces the old one),
   * and robots other than the pilot that sit idle at a market take up a loop
   * (market → ore body → market) on autopilot by themselves.
   */
  lanes: boolean;
  /** Ore delivered at a market per robot it builds by itself (0: never). */
  buildEvery: number;
  /** Each robot so built costs this fraction of buildEvery more than the one before (0: all the same). */
  buildGrow: number;
  /** ...while fewer than this many robots are intact (builds under way count). */
  maxShips: number;
  /** Game seconds a new robot (a delivery's, or a bought one) takes to build before it is in the world (0: at once). */
  buildTime: number;
  /**
   * Slingshot bonus: a hand-flown robot that swings past a planet or moon (not docking, not the body
   * it launched from, once per body per flight) gets up to this much fuel back (0: off). Full at the
   * catch ring, nothing at grazeReach radii: the closer the pass, the more. Needs the engine's
   * closeEncounterFactor ≥ grazeReach (the closest-approach events it reads).
   */
  grazeFuel: number;
  /** ...counting passes closer than this many body radii... */
  grazeReach: number;
  /** ...of bodies at least this heavy (planets and moons, not rocks). */
  grazeMinMass: number;
  /**
   * Robot plans (launch-window scans, launch nudges, course corrections) are asked for at one step
   * and used this many steps later, simulated from the world as it will be then. The answer is the
   * same wherever and whenever it is worked out, so the app can do the work a slice per frame in
   * between (Game.work) instead of freezing on one step; a plan not finished in time is finished on
   * the spot. 0: worked out and used at once.
   */
  planLatency: number;
  /** Track the pilot's sorties: home to home on one tank (sortie.ts). Bookkeeping only. */
  sortie: boolean;
  /** Fuel (Δv) to keep in hand: a mark on the pilot's gauge, and the margin added to a robot's planned loop (fuelLoads). */
  reserve: number;
  /** Lanes kept per from→to pair when none beats another on both fuel and time (lanevariants.ts). 0: the latest trip replaces the last. */
  laneAlternatives: number;
  /**
   * Fuel and cargo share a launch allowance: a robot leaves home with only the fuel its loop needs,
   * and what that leaves of `bayUnits` is its hold, up to cargoCap (lanevariants.ts payloadFor).
   */
  fuelLoads: boolean;
  bayUnits: number;
  /** Bay units each Δv of fuel takes. */
  fuelSpace: number;
  /** Slices of a loop's trial flights each step carries (Game.studyLoops), whatever the machine: a study takes as many steps as it has slices for, and none ever has more to do than this. */
  loopSlices: number;
  /**
   * Trips by time (trips.ts, fleet.ts): a lane is how long its flights take, and robots plan every run of
   * their own in that style, both ways, before leaving. With lanes and fuelLoads; the machinery that
   * replays taught burns (launch windows, nudges, corrections, loop studies) is then not used.
   */
  trips: boolean;
}

export function defaultRules(): Rules {
  return {
    mineRate: 4,
    cargoCap: 20,
    tank: 60,
    refuelRate: 10,
    fuelPrice: 1.5,
    shipCost: 400,
    windowDeg: 1.5,
    ignoreWindows: false,
    simulateLaunch: true,
    scanDeg: 25,
    launchMiss: 30,
    correctionBudget: 6,
    lanes: false,
    buildEvery: 0,
    buildGrow: 0,
    maxShips: 12,
    buildTime: 0,
    launchAdjust: 6,
    accel: 10,
    grazeFuel: 0,
    grazeReach: 7,
    grazeMinMass: 100,
    planLatency: 0,
    sortie: false,
    reserve: 4,
    laneAlternatives: 0,
    fuelLoads: false,
    bayUnits: 30,
    fuelSpace: 0.5,
    loopSlices: 4,
    trips: false,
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
  /** The route's alignment at launch (phaseOf in its reference frame), radians. */
  phase: number;
  /**
   * Reference body for a trip inside one planet's system (planet ↔ its moon,
   * moon ↔ moon): legs, phase and pad are taken relative to that planet, so
   * the trip repeats with the moon's orbit around it rather than with the
   * planet's year. Unset: the system's primary.
   */
  ref?: number;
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
  /**
   * Lane alternatives: a better lane took its place. It is never changed or handed to a robot
   * again, but robots already on it finish on it; it goes once none is left.
   */
  retired?: boolean;
  /** Rules.trips: how many parts of the fleet this lane gets, against the others (unset: 1; 0: none). */
  share?: number;
  /** Rules.trips: what robots on this lane brought home lately. */
  runs?: { step: number; worth: number }[];
}

/**
 * A loop (a lane out from home and one back) and its trial flights (Rules.fuelLoads): asked for at
 * one step and flown `Rules.loopSlices` slices a step from then on, so its result comes in at a step
 * that depends only on how long the trials are, and no step ever has the whole of them to do.
 */
export interface LoopPlan {
  out: number;
  back: number;
  /** The step it was asked for. */
  at: number;
  /** Names the work in progress, the same in every copy of the game: a rewind doesn't start it over. */
  token: object;
  /** The world when asked for; never changed. Dropped once used. */
  world: World | null;
  /** The routes as they were then. */
  routes: [Route, Route];
  /** The deposit's worth per unit. */
  grade: number;
  /** Set when the result comes into use. */
  res: LoopResult | null;
  /** The step the result came into use; -1 before. */
  usedAt: number;
}

interface Study { gen: Generator<void, LoopResult>; n: number; res: LoopResult | null }

export interface LoopResult {
  ok: boolean;
  /** Trial loops flown to the end, of the departure phases tried (the taught one and 5° either side). */
  flown: number;
  tried: number;
  /** The most Δv a trial used, landings and corrections included. */
  fuel: number;
  /** Departure to next departure, s: flight, loading, both waits and refuelling. The trials' mean. */
  secs: number;
  /** What the robot leaves with: fuel (Δv) and hold (ore). */
  load: number;
  cap: number;
  /** Worth delivered per game second. */
  rate: number;
  /** Why not, for the console. */
  why: string;
}

/**
 * A hand-flown trip from inside a planet's system, also recorded relative to
 * that planet (ref) in case it ends inside the same system: burns in the
 * planet's frame, and for each body it could end at (id, value pairs) the
 * phase and the pad angle such a route would have.
 */
export interface LocalRec {
  ref: number;
  legs: Leg[];
  phases: number[];
  pads: number[];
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
  /**
   * The hand-flown trip in progress: every trip the player flies from a dock
   * is recorded (from body, launch step, burns, fuel at launch, every body's
   * phase at launch, launch pad). Null when not flying by hand.
   */
  rec: { from: number; launch: number; legs: Leg[]; dv0: number; phases: number[]; pad?: { ang: number; r: number }; local?: LocalRec } | null;
  /** The last hand-flown trip that docked somewhere new, ready to save as a route (saveTrip). */
  trip: Omit<Route, 'id' | 'flown' | 'skipped'> | null;
  /**
   * Flying a route: route id, launch step, next leg index, the legs as flown
   * (the taught ones with the launch adjustment applied) and that adjustment's size.
   */
  fly: { route: number; launch: number; leg: number; fixes: number; spent: number; legs: Leg[]; adj: number } | null;
  /**
   * This window was skipped: don't scan again until the phase leaves the scan
   * range or SKIP_COOLDOWN steps have passed since skipAt (two rocks sharing an
   * orbit never leave the range, so the cooldown is what lets them retry).
   */
  skipWindow: boolean;
  skipAt: number;
  /** Windows passed up in a row. */
  skips: number;
  /** Why the last window was skipped ('' if it wasn't), for the robot's card. */
  lastSkip: string;
  /** The autopilot missed its catch and gave up; cleared once docked again. */
  drifting: boolean;
  /** Cargo's worth toward new robots: ore × its deposit's grade (rich rocks count more). */
  haul: number;
  /** Bodies this flight has already had a slingshot bonus from (the launch host counts as one). */
  grazed: number[];
  /** Previous wrapped phase error while waiting for a window (for crossing detection). */
  prevPhaseErr: number;
  /** Launch scan: last simulated miss (NaN when not scanning). */
  prevMiss: number;
  /** Plans this robot asked for and hasn't used yet, by due step (Rules.planLatency). */
  jobs: PlanJob[];
  /** Lifetime stats. */
  delivered: number;
  trips: number;
  dvUsed: number;
  /** Rules.fuelLoads: the fuel to leave home with (0: a full tank), the hold that goes with it (0: worked out from the load), and when a loop gave it these. */
  load: number;
  cap: number;
  loadAt: number;
  /** Rules.trips: the run it is on. */
  run: Run | null;
}

/**
 * A robot plan asked for at one step and used at `due` (Rules.planLatency). Its input is `world`, a
 * reduced copy of the world when it was asked for, which is never changed: the work runs on a clone of
 * it, stepped to `due`. Its results are filled in when done.
 */
export interface PlanJob {
  /** scan: the taught route's launch score (and the launch nudge, if it would launch). fix: a course correction. */
  kind: 'scan' | 'fix';
  ship: number;
  /** The route as it was when asked for. */
  route: Route;
  due: number;
  world: World;
  /** The most Δv to spend (scan: on the launch nudge); fix: and how far ahead to look from `due`. */
  budget: number;
  horizon: number;
  done: boolean;
  /** The ship's x, y, vx, vy the plan assumed at `due`: a plan whose ship isn't there is dropped. */
  check: number[];
  miss: number;
  /**
   * scan: the previous scan's miss, which decides whether this one launches: from `after` (the scan
   * before it, still to be worked out when this one was asked for), or as known when asked for.
   */
  prev: number;
  after: PlanJob | null;
  /** scan: worked out because it would launch, assuming `prev`. */
  planned: boolean;
  plan: { legs: Leg[]; adj: number } | null;
  fix: (Input & { dv: number }) | null;
}

/** Copies a robot's plans (the copies point at each other as the originals did). */
function copyJobs(jobs: PlanJob[]): PlanJob[] {
  const out = jobs.map((j) => ({ ...j }));
  for (const j of out) if (j.after) { const k = jobs.indexOf(j.after); j.after = k >= 0 ? out[k] : null; if (k < 0) j.prev = NaN; }
  return out;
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
  /** Each unit delivered counts this many toward new robots (Rules.buildEvery). Default 1. */
  grade?: number;
}

/**
 * An inhabited planet: it buys ore at `price` dollars each (a robot sells its
 * whole cargo the step it docks), sells fuel and builds robots. Planets with
 * a moon pay less: the moon supplies them.
 */
export interface Market {
  body: number;
  price: number;
  /** Ore sold here, all time. */
  delivered?: number;
}

export interface Goal {
  /** Dollars earned from ore sales. */
  earn: number;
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
  /** Dollars on hand. */
  cash: number;
  /** Dollars earned from ore sales, all time. */
  earned: number;
  /** Ore sold, all time. */
  delivered: number;
  /** Inhabited planets, by body id. */
  markets: Market[];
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
  /** The robot the player flies (lanes: never put on a loop by itself); -1 for none. */
  pilot: number;
  /** Robots being built (Rules.buildTime): at which market, and the step each is done. */
  builds: { market: number; start: number; due: number; pilot?: boolean }[];
  /** Player courses with inputs still to fly, in the order they were committed (at most one a ship). */
  courses: Course[];
  nextCourseId: number;
  /** Rules.sortie: the pilot's trips from home and back. */
  sorties: SortieState;
  /** Rules.fuelLoads: every loop studied or under study. */
  loops: LoopPlan[];
  /** Things to show/hear (not part of rules). Cleared by the app each frame. */
  notes: { step: number; text: string; kind: 'dock' | 'deliver' | 'build' | 'route' | 'goal' | 'info' | 'graze'; ship?: number; body?: number; value?: number }[];
}

export type GameAction =
  | { kind: 'build'; market: number; pilot?: boolean }
  | { kind: 'pilot'; ship: number }
  /**
   * Arcade write-off (a wreck, or a robot stranded or lost): it leaves the fleet, so it no longer
   * holds a place under maxShips, takes up a lane or counts as the pilot. Its body stays in the world.
   */
  | { kind: 'scrap'; ship: number }
  | { kind: 'saveTrip'; ship: number }
  /** The player's plan for a ship: replaces whatever was left of its last one. Inputs carry absolute steps ≥ now. */
  | { kind: 'course'; ship: number; inputs: CourseInput[] }
  | { kind: 'cancelCourse'; ship: number }
  /** Rules.fuelLoads: the fuel the player's robot leaves home with. */
  | { kind: 'load'; ship: number; load: number }
  | { kind: 'auto'; ship: number; on: boolean }
  | { kind: 'clearOrders'; ship: number }
  | { kind: 'addOrder'; ship: number; route: number }
  | { kind: 'deleteRoute'; route: number }
  /** Rules.trips: a lane's part of the fleet. */
  | { kind: 'share'; route: number; share: number };

export function cloneGame(g: GameState): GameState {
  return {
    cash: g.cash,
    earned: g.earned,
    delivered: g.delivered,
    markets: g.markets.map((m) => ({ ...m })),
    deposits: g.deposits.map((d) => ({ ...d })),
    ships: g.ships.map((s) => ({
      ...s,
      orders: s.orders.slice(),
      grazed: s.grazed.slice(),
      rec: s.rec ? {
        ...s.rec, legs: s.rec.legs.map((l) => ({ ...l })), phases: s.rec.phases.slice(), pad: s.rec.pad ? { ...s.rec.pad } : undefined,
        local: s.rec.local ? { ...s.rec.local, legs: s.rec.local.legs.map((l) => ({ ...l })), phases: s.rec.local.phases.slice(), pads: s.rec.local.pads.slice() } : undefined,
      } : null,
      trip: s.trip ? { ...s.trip, legs: s.trip.legs.map((l) => ({ ...l })), pad: s.trip.pad ? { ...s.trip.pad } : undefined } : null,
      fly: s.fly ? { ...s.fly, legs: s.fly.legs.map((l) => ({ ...l })) } : null,
      // The input world is never changed, and results are never changed once set: shared.
      jobs: copyJobs(s.jobs),
      run: s.run && cloneRun(s.run),
    })),
    routes: g.routes.map((r) => ({ ...r, legs: r.legs.map((l) => ({ ...l })), pad: r.pad ? { ...r.pad } : undefined, ...(r.runs && { runs: r.runs.slice() }) })),
    nextRouteId: g.nextRouteId,
    nextShipId: g.nextShipId,
    fuelBought: g.fuelBought,
    goal: g.goal ? { ...g.goal } : null,
    doneStep: g.doneStep,
    puzzle: g.puzzle,
    visited: g.visited.slice(),
    fuel0: g.fuel0,
    score: g.score,
    pilot: g.pilot,
    builds: g.builds.map((b) => ({ ...b })),
    courses: g.courses.map(cloneCourse),
    nextCourseId: g.nextCourseId,
    sorties: cloneSorties(g.sorties),
    // As with jobs: a study's input world is never changed, and its result is set once.
    loops: g.loops.map((l) => ({ ...l })),
    notes: [],
  };
}

/** Robots built in play take ids from here up (to 999; rocks start at 1000). */
export const FIRST_SHIP_ID = 100;

export function newShipState(id: number, name: string): ShipState {
  return { id, name, cargo: 0, orders: [], orderIdx: 0, auto: false, rec: null, trip: null, fly: null, prevPhaseErr: NaN, prevMiss: NaN, jobs: [], skipWindow: false, skipAt: 0, skips: 0, lastSkip: '', drifting: false, haul: 0, grazed: [], delivered: 0, trips: 0, dvUsed: 0, load: 0, cap: 0, loadAt: -1, run: null };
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

/**
 * The planet whose system a body belongs to: the body itself for a planet (or
 * anything orbiting the primary directly), the planet for one of its moons
 * (inside its Hill sphere). The primary for the primary.
 */
export function systemOf(w: World, b: Body): Body {
  const P = primaryOf(w);
  if (b.id === P.id) return P;
  let best: Body | null = null, bestD = Infinity;
  for (const i of w.massive) {
    const q = w.bodies[i];
    if (q.id === P.id || q.id === b.id || q.mass <= b.mass) continue;
    const d = Math.hypot(b.x - q.x, b.y - q.y);
    const hill = Math.hypot(q.x - P.x, q.y - P.y) * Math.cbrt(q.mass / (3 * P.mass));
    if (d < hill && d < bestD) { best = q; bestD = d; }
  }
  return best ?? b;
}

/** The reference body for a trip between a and b: their planet when both are in one planet's system, else the primary. */
export function routeRef(w: World, a: Body, b: Body): Body {
  const P = primaryOf(w);
  const sa = systemOf(w, a), sb = systemOf(w, b);
  return sa.id === sb.id && sa.id !== P.id ? sa : P;
}

/** A route's reference body (refBody(w, route)): its planet for a trip inside one system, else the primary. */
export function refBody(w: World, route: { ref?: number }): Body {
  return (route.ref !== undefined && w.body(route.ref)) || primaryOf(w);
}

/**
 * Unit prograde (velocity relative to `ref`, default the primary) and
 * radial-out vectors of a body. At rest relative to ref (docked on it),
 * prograde is a quarter turn counterclockwise from radial.
 */
export function localFrame(w: World, b: Body, ref?: Body): { px: number; py: number; rx: number; ry: number } {
  const p = ref ?? primaryOf(w);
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
 * Alignment of `to` relative to `from`, seen from `ref` (default the
 * primary): the angle between them (relative longitude, the quantity
 * transfer windows depend on). When one end is ref itself (a planet and its
 * moon), it's the moon's angle around the planet from the planet's side
 * facing away from the primary: where the moon is in its month, which is
 * what such a trip repeats with.
 */
export function phaseOf(w: World, from: Body, to: Body, ref?: Body): number {
  const P = primaryOf(w);
  return phaseAt(P, ref ?? P, from, to);
}

type Pt = { id: number; x: number; y: number };

/** phaseOf on positions: primary P, reference p. */
function phaseAt(P: Pt, p: Pt, from: Pt, to: Pt): number {
  let ax = from.x - p.x, ay = from.y - p.y;
  let bx = to.x - p.x, by = to.y - p.y;
  if (from.id === p.id || to.id === p.id) {
    const m = from.id === p.id ? to : from;
    ax = p.x - P.x; ay = p.y - P.y;
    bx = m.x - p.x; by = m.y - p.y;
  }
  return Math.atan2(ax * by - ay * bx, ax * bx + ay * by);
}

/** How fast phaseOf(w, from, to, ref) runs now, radians per game second (from velocities). */
export function phaseRate(w: World, from: Body, to: Body, ref?: Body): number {
  const h = 1e-3;
  const P = primaryOf(w), p = ref ?? P;
  const ahead = (b: Body): Pt => ({ id: b.id, x: b.x + b.vx * h, y: b.y + b.vy * h });
  return wrap(phaseAt(ahead(P), ahead(p), ahead(from), ahead(to)) - phaseAt(P, p, from, to)) / h;
}

function hasPair(pairs: number[], id: number): boolean {
  for (let i = 0; i < pairs.length; i += 2) if (pairs[i] === id) return true;
  return false;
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

/**
 * The direction a route's pad angle is measured from on `host`: the host's
 * prograde for a route relative to the primary; for a trip inside a planet's
 * system (ref = the planet), the line from the planet out to the moon (the
 * host, or for a launch from the planet itself, the destination), so the pad
 * turns with the moon.
 */
export function padBase(ref: Body | null, host: Body, to: Body): number {
  if (!ref) return Math.atan2(host.vy, host.vx);
  const m = host.id === ref.id ? to : host;
  return Math.atan2(m.y - ref.y, m.x - ref.x);
}

/** A docked robot rides to its route's launch pad (same spot relative to the host's prograde, or the line out to the moon). */
export function ridePad(w: World, b: Body, route: Route) {
  if (!route.pad || !b.attach) return;
  const h = w.body(b.attach.host), dest = w.body(route.to);
  if (!h || !dest) return;
  const a = padBase(route.ref !== undefined ? refBody(w, route) : null, h, dest) + route.pad.ang;
  b.attach.ox = Math.cos(a) * route.pad.r;
  b.attach.oy = Math.sin(a) * route.pad.r;
  b.x = h.x + b.attach.ox; b.y = h.y + b.attach.oy;
}

/** The parts of a GameState the experiments added, empty (scenarios build the rest). */
export function emptyExtras(): Pick<GameState, 'courses' | 'nextCourseId' | 'sorties' | 'loops'> {
  return { courses: [], nextCourseId: 1, sorties: newSorties(), loops: [] };
}

/** Runs a plan generator to the end. */
function drain<T>(g: Generator<void, T>): T {
  for (;;) { const r = g.next(); if (r.done) return r.value; }
}

/** Trial flights yield to Game.work this often, steps. */
const SLICE = 128;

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
/** Scan cadences, steps, each a divisor of the one before (SCAN_EVERY × 6 down to every step). */
const CADENCES = [SCAN_EVERY * 6, SCAN_EVERY * 3, SCAN_EVERY, SCAN_EVERY / 2, SCAN_EVERY / 6, 1];
/** A skipped window stays skipped at most this long, steps (10 game s); then the robot scans again. */
export const SKIP_COOLDOWN = 1200;

/** Loop studies: departure phases tried, degrees off the taught one; passes to settle fuel and hold; longest trial, steps. */
const STUDY_PHASES = [0, -5, 5];
const STUDY_PASSES = 4;
const STUDY_STEPS = 120 * 240;
/** Loops whose worth per second is within this fraction of the best share the robots between them. */
const RATE_TIE = 0.02;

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
    let prev = wrap(phaseOf(sw, from, to, refBody(sw, route)) - route.phase);
    while (sw.step < end) {
      for (let k = 0; k < 4; k++) { sw.stepOnce(sink); sink.length = 0; }
      const e = wrap(phaseOf(sw, sw.body(route.from)!, sw.body(route.to)!, refBody(sw, route)) - route.phase);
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

  market(g: GameState, body: number): Market | undefined {
    for (const m of g.markets) if (m.body === body) return m;
    return undefined;
  }

  /** A player action, at world.step (logged and replayed by the session). Returns engine inputs to schedule now. */
  apply(g: GameState, w: World, a: GameAction): Input[] {
    const out: Input[] = [];
    const R = this.rules;
    switch (a.kind) {
      case 'build': {
        if (!this.market(g, a.market) || g.cash < R.shipCost) break;
        const host = w.body(a.market);
        if (!host) break;
        g.cash -= R.shipCost;
        const steps = Math.max(0, Math.round(R.buildTime / w.config.dt));
        if (steps > 0) { g.builds.push({ market: a.market, start: w.step, due: w.step + steps, pilot: a.pilot }); break; }
        const id = this.spawnShip(g, w, host, out);
        if (a.pilot) g.pilot = id;
        break;
      }
      case 'pilot': {
        // The player takes this robot: it leaves its loop and stops flying it.
        const s = this.ship(g, a.ship);
        if (!s) break;
        if (g.pilot !== s.id) g.sorties.current = null; // the trip belonged to the robot let go of
        g.pilot = s.id;
        s.auto = false;
        s.fly = null;
        s.orders = [];
        s.orderIdx = 0;
        s.lastSkip = '';
        s.skipWindow = false;
        s.skips = 0;
        s.load = 0;
        if (s.run) { s.run = null; if (!w.body(s.id)?.attach) this.dropCourse(g, s.id); }
        // Taken mid-flight: drop the autopilot's locked target so the player's catches work as usual.
        if (w.body(s.id)?.targetLock) out.push({ kind: 'target', ship: s.id, step: w.step, target: -1 });
        break;
      }
      case 'scrap': {
        g.ships = g.ships.filter((s) => s.id !== a.ship);
        this.dropCourse(g, a.ship);
        if (g.pilot === a.ship) g.pilot = -1;
        break;
      }
      case 'course': {
        // Replacing: what the old course already did (and any burn still running) stays; the rest goes.
        if (!this.ship(g, a.ship) || !validCourse(a.inputs, a.ship, w.step)) break;
        this.dropCourse(g, a.ship);
        if (a.inputs.length) g.courses.push({ id: g.nextCourseId++, ship: a.ship, inputs: a.inputs.map((i) => ({ ...i })), next: 0 });
        break;
      }
      case 'cancelCourse': {
        this.dropCourse(g, a.ship);
        break;
      }
      case 'load': {
        const s = this.ship(g, a.ship);
        if (s && R.fuelLoads && a.load > 0) s.load = Math.min(R.tank, a.load);
        break;
      }
      case 'saveTrip': {
        const s = this.ship(g, a.ship);
        if (!s?.trip) break;
        const route: Route = { ...s.trip, id: g.nextRouteId++, flown: 0, skipped: 0 };
        g.routes.push(route);
        s.orders.push(route.id);
        s.trip = null;
        g.notes.push({ step: w.step, text: `Route learned`, kind: 'route' });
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
      case 'share': {
        const route = g.routes.find((q) => q.id === a.route);
        if (route) route.share = Math.max(0, Math.min(9, Math.round(a.share)));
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

  /**
   * The player committed an engine input (for trip recording). Called when it
   * applies, before the engine step. A burn from a dock starts recording a
   * trip (and takes the robot off autopilot); burns in flight join it.
   */
  onPlayerInput(g: GameState, w: World, inp: Input) {
    if (inp.kind !== 'burn' && inp.kind !== 'impulse') return;
    const s = this.ship(g, inp.ship);
    const b = w.body(inp.ship);
    if (!s || !b || s.fly) return;
    if (b.attach) {
      // Still docked (a first burn, or one that never got off the pad): a fresh trip.
      if (b.attach.mode !== AttachMode.Dock) return;
      const from = w.body(b.attach.host);
      if (!from) return;
      s.auto = false;
      // Every body's phase in the launch body's frame (id, phase pairs, id order);
      // the destination is only known on arrival.
      // (Refuelling under way at this step lands before the burn does.)
      let dv0 = b.fuel;
      if (this.rules.sortie || this.rules.laneAlternatives > 0) for (const p of w.pending) if (p.kind === 'fuel' && p.ship === s.id && p.step === w.step) dv0 = p.fuel;
      s.rec = { from: from.id, launch: w.step, legs: [], dv0, phases: [], pad: padOf(b, from) };
      for (const o of w.bodies) if (o.kind !== Kind.Ship && o.id !== from.id) s.rec.phases.push(o.id, phaseOf(w, from, o));
      // Inside a planet's system: also in that planet's frame, for a trip that stays in it.
      const sys = systemOf(w, from);
      if (sys.id !== primaryOf(w).id) {
        const local: LocalRec = { ref: sys.id, legs: [], phases: [], pads: [] };
        const off = Math.atan2(b.attach.oy, b.attach.ox);
        for (const o of w.bodies) {
          if (o.kind === Kind.Ship || o.id === from.id || routeRef(w, from, o).id !== sys.id) continue;
          local.phases.push(o.id, phaseOf(w, from, o, sys));
          local.pads.push(o.id, wrap(off - padBase(sys, from, o)));
        }
        if (local.phases.length) s.rec.local = local;
      }
    }
    if (!s.rec) return;
    const dvx = inp.kind === 'burn' ? inp.dx * inp.dv : inp.dvx;
    const dvy = inp.kind === 'burn' ? inp.dy * inp.dv : inp.dvy;
    const leg = (f: { px: number; py: number; rx: number; ry: number }): Leg => ({ at: w.step - s.rec!.launch, pro: dvx * f.px + dvy * f.py, rad: dvx * f.rx + dvy * f.ry });
    s.rec.legs.push(leg(localFrame(w, b)));
    const ref = s.rec.local && w.body(s.rec.local.ref);
    if (ref) s.rec.local!.legs.push(leg(localFrame(w, b, ref)));
  }

  /** Fires the legs of a flight due now (burns in the route's frame). */
  private burnsDue(w: World, b: Body, route: Route, fly: { launch: number; leg: number; legs: Leg[] }, out: Input[], dueAt: (at: number) => boolean) {
    const ref = refBody(w, route);
    while (fly.leg < fly.legs.length && dueAt(fly.legs[fly.leg].at)) {
      const leg = fly.legs[fly.leg++];
      const f = localFrame(w, b, ref);
      const dvx = leg.pro * f.px + leg.rad * f.rx, dvy = leg.pro * f.py + leg.rad * f.ry;
      const dv = Math.hypot(dvx, dvy);
      if (dv > 0) out.push({ kind: 'burn', ship: b.id, step: w.step, dx: dvx / dv, dy: dvy / dv, dv, accel: this.rules.accel });
    }
  }

  /** A dock, a crash, a scrapping or a new course: the ship's remaining course inputs never fly. */
  private dropCourse(g: GameState, ship: number) {
    if (g.courses.some((c) => c.ship === ship)) g.courses = g.courses.filter((c) => c.ship !== ship);
  }

  /** Hands the engine the course inputs due now; each burn joins the trip's record as it is made. */
  private flyCourses(g: GameState, w: World, out: Input[]) {
    for (const c of g.courses) {
      while (c.next < c.inputs.length && c.inputs[c.next].step <= w.step) {
        const i = { ...c.inputs[c.next++] };
        if (!w.body(i.ship)) continue;
        out.push(i);
        if (!c.robot) this.onPlayerInput(g, w, i);
      }
    }
    if (g.courses.some((c) => c.next >= c.inputs.length)) g.courses = g.courses.filter((c) => c.next < c.inputs.length);
  }

  /** The fuel a ship fills up to at home. */
  fuelGoal(s: ShipState): number {
    return this.rules.fuelLoads && s.load > 0 ? Math.min(s.load, this.rules.tank) : this.rules.tank;
  }

  /** The most ore a ship can carry on this trip (Rules.fuelLoads: what its fuel leaves room for, fixed when it left home). */
  capOf(s: ShipState): number {
    const R = this.rules;
    if (!R.fuelLoads) return R.cargoCap;
    return s.cap > 0 ? s.cap : payloadFor(R, this.fuelGoal(s));
  }

  /** Before the engine step: robot decisions. Returns inputs to schedule at w.step. */
  preStep(g: GameState, w: World): Input[] {
    const out: Input[] = [];
    const R = this.rules;
    if (g.courses.length) this.flyCourses(g, w, out);
    if (R.trips) { if (R.lanes) this.fleet(g, w, out); return out; }
    if (R.lanes && R.fuelLoads) this.studyLoops(g, w);
    for (const s of g.ships) {
      const b = w.body(s.id);
      if (!b || (b.attach && b.attach.mode === AttachMode.Crash)) continue;
      if (b.attach) s.drifting = false;
      if (R.lanes && s.id !== g.pilot && !s.fly && !s.rec && b.attach?.mode === AttachMode.Dock && this.market(g, b.attach.host) && !g.courses.some((c) => c.ship === s.id)) this.adopt(g, s, b.attach.host);
      if (s.fly) {
        const route = g.routes.find((r) => r.id === s.fly!.route);
        if (!route) { s.fly = null; continue; }
        const legs = s.fly.legs;
        // Execute legs due now.
        const el0 = w.step - s.fly.launch;
        this.burnsDue(w, b, route, s.fly, out, (at) => at <= el0);
        const el = w.step - s.fly.launch;
        // Closed-loop course corrections, only once every taught burn has
        // fired: a prediction can't see burns still to come, so trimming
        // earlier would aim the ship without them and the later burns would
        // then throw it off. (The launch adjustment already fits the whole route.)
        if (s.jobs.length && (s.jobs[0].kind !== 'fix' || b.attach)) s.jobs = [];
        if (!b.attach && el > 0 && s.fly.leg >= legs.length && R.correctionBudget - s.fly.spent > 0.01) {
          if (!s.jobs.length && el % FIX_EVERY === 0) {
            s.fly.fixes++;
            if (!w.burns.some((u) => u.ship === s.id)) {
              const budget = R.correctionBudget - s.fly.spent, L = R.planLatency;
              // Look as far as the launch did when it found a dock (flyLegsGen), or a slower arrival that is
              // on its way in reads as a miss and gets steered off. Only with fuel loads: the arcade flies as it did.
              const flight = R.fuelLoads ? Math.round(route.flight * 1.6) : route.flight;
              s.jobs.push(this.ask(w, s.id, route, 'fix', budget, Math.max(240, flight - el - L + 240)));
            }
          }
          const job = s.jobs.length && s.jobs[0].due <= w.step ? s.jobs.shift()! : null;
          if (job) {
            const fix = this.finish(job).fix;
            if (fix && job.route.id === route.id && this.shipAsPlanned(job, b) && !w.burns.some((u) => u.ship === s.id)) {
              s.fly.spent += fix.dv;
              out.push({ ...fix });
            }
          }
        }
        // Lost: well past the taught flight time without docking.
        if (!b.attach && el > route.flight * 1.6 + 600) {
          const why = R.correctionBudget - s.fly.spent <= 0.01 ? ' (out of correction fuel)' : '';
          s.fly = null;
          s.auto = false;
          s.drifting = true;
          out.push({ kind: 'target', ship: s.id, step: w.step, target: -1 }); // drifting: any zone may catch it
          g.notes.push({ step: w.step, text: `${s.name} missed the target${why} and is drifting`, kind: 'info' });
        }
        continue;
      }
      if (s.jobs.length && (s.jobs[0].kind === 'fix' || !s.auto || !b.attach)) s.jobs = [];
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
      // Ride to the route's launch pad (same spot relative to the host's prograde,
      // or inside a planet's system to the line out to the moon, as when taught).
      ridePad(w, b, route);
      if (b.fuel < this.fuelToLeave(g, route)) { this.otherWayHome(g, s, b, route); continue; } // wait for fuel
      const from = w.body(route.from), to = w.body(route.to);
      if (!from || !to) continue;
      const dest = this.deposit(g, route.to);
      if (dest && dest.ore <= 1e-9 && !this.market(g, route.to) && s.cargo <= 1e-9) {
        s.auto = false;
        g.notes.push({ step: w.step, text: `${s.name}: destination mined out — autopilot off. Teach a new route.`, kind: 'info' });
        continue;
      }
      const ref = refBody(w, route);
      const err = wrap(phaseOf(w, from, to, ref) - route.phase);
      let legs = route.legs, adj = 0;
      let go: boolean;
      if (R.ignoreWindows) go = true;
      else if (R.simulateLaunch) {
        // Inside the wide window, simulate the taught burns every SCAN_EVERY
        // steps; at the smallest predicted miss (seen one scan late), nudge
        // the first burn until the route docks, or skip the window.
        if (Math.abs(err) > (R.scanDeg * Math.PI) / 180) {
          // With lanes (arcade) a window whose trial runs never got near (an Infinity miss) is a skip too, so the robot shows it's stuck;
          // the main game passes such windows quietly.
          const scanned = R.lanes ? !Number.isNaN(s.prevMiss) : Number.isFinite(s.prevMiss);
          if (scanned && !s.skipWindow) this.skip(g, w, s, route, Number.isFinite(s.prevMiss) ? 'too far off your route' : 'no trial run gets near');
          s.prevMiss = NaN;
          s.skipWindow = false;
          s.jobs = [];
          continue;
        }
        if (s.skipWindow) {
          if (w.step - s.skipAt < SKIP_COOLDOWN) continue;
          s.skipWindow = false;
        }
        // Coarse cadence while far off, fine near the minimum; quicker for a
        // fast alignment (a moon's month), so a scan step stays a few degrees.
        // Cadences come from a chain where each divides the one before, so a
        // rate wobbling across a threshold never skips scans.
        const perStep = Math.abs(phaseRate(w, from, to, ref)) * w.config.dt;
        const within = (deg: number, cap: number) => {
          const want = (deg * Math.PI) / 180 / Math.max(perStep, 1e-12);
          return CADENCES.find((c) => c <= cap && c <= want) ?? 1;
        };
        // Scans are asked for planLatency steps ahead (worked out in between) and used at their step,
        // in order, exactly as a scan made then; the launch nudge comes with the scan that launches.
        const L = R.planLatency;
        if (s.jobs.length && s.jobs[0].route.id !== route.id) s.jobs = [];
        while (s.jobs.length && s.jobs[0].due < w.step) s.jobs.shift(); // stale: the robot wasn't ready then
        const cadence = Number.isFinite(s.prevMiss) && s.prevMiss < 3 * R.launchMiss ? within(1, SCAN_EVERY) : within(6, SCAN_EVERY * 6);
        if ((w.step + L) % cadence === 0) {
          const last = s.jobs.length ? s.jobs[s.jobs.length - 1] : null;
          if (!last || last.due < w.step + L) s.jobs.push(this.ask(w, s.id, route, 'scan', this.nudge(g, s, route), 0, last, s.prevMiss));
        }
        if (!s.jobs.length || s.jobs[0].due !== w.step) continue;
        const job = this.finish(s.jobs.shift()!);
        if (s.jobs.length && s.jobs[0].after === job) { s.jobs[0].after = null; s.jobs[0].prev = job.miss; }
        if (!this.shipAsPlanned(job, b)) { s.prevMiss = NaN; continue; }
        let plan: { legs: Leg[]; adj: number } | null | undefined;
        const miss = job.miss;
        const prev = s.prevMiss;
        s.prevMiss = miss;
        // Go once the miss starts growing again, or right away if the taught
        // burns already dock (a miss of 0 can't shrink, so would never turn).
        go = miss <= 0 || (Number.isFinite(prev) && miss > prev && prev < R.launchMiss);
        // (The plan assumed the previous miss; if that changed, nudge now.)
        if (go && miss > 0) plan = job.planned && Object.is(job.prev, prev) ? job.plan : this.planLaunch(w, s.id, route, job.budget);
        if (plan !== undefined) {
          if (!plan) { this.skip(g, w, s, route, 'too far off your route to nudge'); continue; }
          if (b.fuel < this.fuelToLeave(g, route, plan.adj)) { this.skip(g, w, s, route, 'not enough fuel for this window'); continue; }
          legs = plan.legs;
          adj = plan.adj;
        }
      } else {
        go = Math.abs(err) < (R.windowDeg * Math.PI) / 180 ||
          (Number.isFinite(s.prevPhaseErr) && Math.sign(err) !== Math.sign(s.prevPhaseErr) && Math.abs(err - s.prevPhaseErr) < 1);
      }
      s.prevPhaseErr = err;
      if (!go) continue;
      // Leaving home on a load measured for the loop: not in a window whose landing would eat the way back.
      const back = R.fuelLoads && this.market(g, route.from) ? g.routes.find((r) => r.id === s.orders[(s.orderIdx + 1) % s.orders.length]) : undefined;
      if (back && back.from === route.to && !((this.flyLegs(w, s.id, route, legs).left ?? 0) >= back.dv * 1.02 + 0.5)) { this.skip(g, w, s, route, 'would not leave enough to get home'); continue; }
      s.prevMiss = NaN;
      s.jobs = [];
      s.lastSkip = '';
      s.skips = 0;
      route.flown++;
      s.fly = { route: route.id, launch: w.step, leg: 0, fixes: 0, spent: 0, legs: legs.map((l) => ({ ...l })), adj };
      s.prevPhaseErr = NaN;
      s.orderIdx = (s.orderIdx + 1) % s.orders.length;
      // Legs at offset 0 fire right now.
      this.burnsDue(w, b, route, s.fly, out, (at) => at === 0);
      // Locked: in arcade (autoDock) the robot flies through other zones (a crowded belt) to its own target.
      out.push({ kind: 'target', ship: s.id, step: w.step, target: route.to, lock: true });
    }
    return out;
  }

  /**
   * Fuel a robot must have to set off on a lane: what the taught trip took and a little over. Where it
   * can't refuel and landings are paid for, waiting gains nothing: its burns must be covered, and the
   * trial of the launch, flown on the fuel it has, says whether it lands.
   */
  private fuelToLeave(g: GameState, route: Route, adj = 0): number {
    if (this.rules.fuelLoads && !this.market(g, route.from)) return route.legs.reduce((n, l) => n + Math.hypot(l.pro, l.rad), 0) + adj;
    return route.dv * 1.02 + adj + 0.5;
  }

  /**
   * The most Δv a launch may add to the taught burn. Out on a rock with its own fuel, more after each window
   * passed up: the bodies' cycles repeat, so a robot that never tried harder could sit there for good.
   */
  private nudge(g: GameState, s: ShipState, route: Route): number {
    const R = this.rules;
    return R.fuelLoads && !this.market(g, route.from) ? R.launchAdjust * (1 + s.skips) : R.launchAdjust;
  }

  /** A robot out on a rock whose lane home won't do turns to another it can afford, if there is one: those robots have flown first, then the cheapest. */
  private otherWayHome(g: GameState, s: ShipState, b: Body, route: Route) {
    if (!this.rules.fuelLoads || this.market(g, route.from)) return;
    let best: Route | null = null, bestV = -Infinity;
    for (const r of g.routes) {
      if (r === route || r.retired || r.from !== route.from || r.to !== route.to || b.fuel < this.fuelToLeave(g, r)) continue;
      const v = (this.laneRate(g, r) ? 1e6 : 0) - r.dv;
      if (v > bestV) { best = r; bestV = v; }
    }
    if (!best) return;
    s.orders[s.orderIdx % s.orders.length] = best.id;
    s.prevMiss = NaN;
    s.jobs = [];
  }

  /** A new robot parked on `host` (a slot angle that depends only on the robot count). Returns its id. */
  private spawnShip(g: GameState, w: World, host: Body, out: Input[]): number {
    const id = g.nextShipId++;
    // Numbered by id as well as fleet size: scrapped robots leave the fleet, and names shouldn't repeat
    // (sandbox ships use ids below FIRST_SHIP_ID, so the fleet size can be ahead).
    const n = Math.max(g.ships.length, id - FIRST_SHIP_ID);
    const ang = n * 2.39996;
    const dist = Math.max(host.radius * 1.6, 1.5);
    const ox = Math.cos(ang) * dist, oy = Math.sin(ang) * dist;
    const b = makeShip(id, host.x + ox, host.y + oy, host.vx, host.vy, 0.2, this.rules.tank);
    b.attach = { host: host.id, mode: AttachMode.Dock, step: w.step, ox, oy };
    out.push({ kind: 'spawn', step: w.step, body: b });
    g.ships.push(newShipState(id, robotName(n)));
    g.ships.sort((x, y) => x.id - y.id);
    g.notes.push({ step: w.step, text: `${robotName(n)} built`, kind: 'build', ship: id });
    return id;
  }

  /** Lanes: a finished hand-flown trip becomes the route for its from→to pair (replacing the old one in place, so robots on it fly the new one). */
  private learnLane(g: GameState, s: ShipState, step: number) {
    const t = s.trip!;
    s.trip = null;
    if (this.rules.laneAlternatives > 0) {
      const group = g.routes.filter((r) => !r.retired && r.from === t.from && r.to === t.to && r.ref === t.ref);
      const id = g.nextRouteId;
      // Robots try a lane before it takes another's place (settle), and one they can't fly stands in nobody's way.
      const tried = this.rules.fuelLoads;
      const keep = mergeLanes(tried ? group.filter((r) => this.laneRate(g, r) !== 0) : group, { id, dv: t.dv, flight: t.flight }, this.rules.laneAlternatives);
      if (!keep.includes(id)) return;
      g.nextRouteId++;
      g.routes.push({ ...t, id, flown: 0, skipped: 0 });
      if (tried) this.settle(g);
      else {
        for (const r of group) if (!keep.includes(r.id)) r.retired = true;
        this.dropRetired(g);
      }
      g.notes.push({ step, text: 'Lane learned', kind: 'route' });
      return;
    }
    const old = g.routes.find((r) => r.from === t.from && r.to === t.to);
    if (old) {
      old.ref = t.ref;
      old.pad = t.pad;
      old.phase = t.phase;
      old.legs = t.legs;
      old.flight = t.flight;
      old.dv = t.dv;
      old.flown = 0;
      old.skipped = 0;
      if (old.ref === undefined) Reflect.deleteProperty(old, 'ref');
      if (old.pad === undefined) Reflect.deleteProperty(old, 'pad');
      this.alignments.delete(old);
    } else {
      g.routes.push({ ...t, id: g.nextRouteId++, flown: 0, skipped: 0 });
    }
    g.notes.push({ step, text: 'Lane learned', kind: 'route' });
  }

  /**
   * Lanes: a robot that isn't the pilot, docked at a market with no order
   * starting here, takes up a loop out to a body with ore and back: the one
   * with the fewest robots on it (ties: the oldest lane).
   */
  private adopt(g: GameState, s: ShipState, host: number) {
    if (this.rules.fuelLoads) { this.adoptLoop(g, s, host); return; }
    if (s.auto && s.orders.some((rid) => g.routes.find((r) => r.id === rid)?.from === host)) return;
    let best: [Route, Route] | null = null, bestN = Infinity;
    for (const out of g.routes) {
      if (out.from !== host || out.retired) continue;
      const dep = this.deposit(g, out.to);
      if (!dep || dep.ore <= 1e-9) continue;
      const back = g.routes.find((r) => !r.retired && r.from === out.to && r.to === host);
      if (!back) continue;
      let n = 0;
      for (const o of g.ships) if (o.id !== s.id && o.auto && o.orders.includes(out.id)) n++;
      if (n < bestN) { best = [out, back]; bestN = n; }
    }
    if (!best) { s.auto = false; return; }
    s.orders = [best[0].id, best[1].id];
    s.orderIdx = 0;
    s.auto = true;
    s.prevMiss = NaN;
    s.prevPhaseErr = NaN;
    s.skipWindow = false;
    s.skips = 0;
    s.lastSkip = '';
  }

  /**
   * Arcade: a robot (not the pilot) that can't get on with its loop: it
   * skipped its last window, sits on an ore body with no way on (no lane from
   * here, or too little fuel for it), sits at a planet with no loop to take
   * (lanes on), or drifts after its autopilot missed the catch.
   * Read-only.
   */
  inTrouble(g: GameState, w: World, s: ShipState): boolean {
    if (s.id === g.pilot) return false;
    if (this.rules.trips) return !!s.run && s.run.misses > 3;
    const b = w.body(s.id);
    if (!b || b.attach?.mode === AttachMode.Crash) return false;
    // In flight: only a robot whose autopilot gave up (one you let go of mid-flight may still be caught).
    if (!b.attach) return s.drifting;
    // (With measured loads a robot passes up a window or two as a matter of course.)
    if (s.lastSkip) return !this.rules.fuelLoads || s.skips > 3;
    // At a planet: fine while it has a loop to fly; with lanes on, a robot with none there is stuck too.
    if (this.market(g, b.attach.host)) return this.rules.lanes && !s.auto && !(this.rules.fuelLoads && g.loops.some((l) => l.usedAt < 0));
    const route = s.auto ? g.routes.find((r) => r.id === s.orders[s.orderIdx % s.orders.length]) : undefined;
    if (!route || route.from !== b.attach.host) return true;
    const dep = this.deposit(g, b.attach.host);
    const loading = !!dep && dep.ore > 0 && s.cargo < this.capOf(s) - 1e-9;
    return !loading && b.fuel < this.fuelToLeave(g, route);
  }

  /**
   * How likely a lane is to be flown soon, 0..1, for drawing (read-only).
   * 1: a robot is flying it. A robot docked at its start with it as the next
   * order: from about 0.1 far from the launch window, rising as the window
   * nears, then with how close its simulated trip comes to docking (prevMiss
   * vs launchMiss) once inside. 0 when no robot is waiting on it.
   */
  laneOdds(g: GameState, w: World, route: Route): number {
    const R = this.rules;
    if (R.trips) {
      const lane = g.routes.find((q) => q.from === route.to && q.to === route.from) ?? route;
      return g.ships.some((s) => s.run && (s.run.lane === route.id || s.run.lane === lane.id)) ? 1 : 0;
    }
    let best = 0;
    for (const s of g.ships) {
      if (s.id === g.pilot) continue;
      if (s.fly) { if (s.fly.route === route.id) return 1; continue; }
      if (!s.auto || s.orders.length === 0 || s.orders[s.orderIdx % s.orders.length] !== route.id) continue;
      const b = w.body(s.id);
      if (!b || b.attach?.mode !== AttachMode.Dock || b.attach.host !== route.from) continue;
      if (s.skipWindow || !this.readyToLeave(g, w, s, b) || b.fuel < this.fuelToLeave(g, route)) { best = Math.max(best, 0.08); continue; }
      const from = w.body(route.from), to = w.body(route.to);
      if (!from || !to) continue;
      const err = Math.abs(wrap(phaseOf(w, from, to, refBody(w, route)) - route.phase));
      const win = (R.scanDeg * Math.PI) / 180;
      let o: number;
      if (err > win) o = 0.1 + 0.25 * Math.max(0, 1 - (err - win) / (Math.PI - win));
      else {
        const fit = Number.isFinite(s.prevMiss) ? R.launchMiss / Math.max(s.prevMiss, R.launchMiss) : 0;
        o = 0.4 + 0.5 * fit;
      }
      best = Math.max(best, o);
    }
    return best;
  }

  /** A robot passes on this window (it stays docked and waits for the next one). */
  // ---- plans asked for now, used later (Rules.planLatency) ----

  /** The work in progress on each job (never part of the game state: a copied job starts over). */
  private gens = new WeakMap<PlanJob, Generator<void, void>>();

  /** A new plan for `ship` on `route`, due planLatency steps from now. */
  private ask(w: World, ship: number, route: Route, kind: PlanJob['kind'], budget = 0, horizon = 0, after: PlanJob | null = null, prev = NaN): PlanJob {
    return {
      kind, ship, budget, horizon, after, prev, planned: false,
      route: { ...route, legs: route.legs.map((l) => ({ ...l })), pad: route.pad ? { ...route.pad } : undefined },
      due: w.step + this.rules.planLatency,
      world: w.reduced([ship, route.to]),
      done: false, check: [], miss: NaN, plan: null, fix: null,
    };
  }

  private *jobGen(job: PlanJob): Generator<void, void> {
    const sw = job.world.clone(), ship = job.ship, route = job.route;
    const sink: SimEvent[] = [];
    // Step to `due` as the real world will (a docked robot riding to its pad).
    while (sw.step < job.due) {
      sw.stepOnce(sink);
      sink.length = 0;
      const b = sw.body(ship);
      if (b && job.kind !== 'fix') ridePad(sw, b, route);
      if (sw.step % SLICE === 0) yield;
    }
    const b = sw.body(ship);
    job.check = b ? [b.x, b.y, b.vx, b.vy] : [];
    if (job.kind === 'scan') {
      const miss = (job.miss = (yield* this.flyLegsGen(sw, ship, route, route.legs)).score);
      if (job.after) { job.prev = this.finish(job.after).miss; job.after = null; }
      const prev = job.prev, R = this.rules;
      if (miss > 0 && Number.isFinite(prev) && miss > prev && prev < R.launchMiss) {
        job.plan = yield* this.planLaunchGen(sw, ship, route, job.budget);
        job.planned = true;
      }
    } else job.fix = yield* this.correctionGen(sw, ship, route.to, job.horizon, job.budget);
    job.done = true;
  }

  // ---- trips by time (Rules.trips, fleet.ts)

  /** Plans under way or done, by what was asked. The answer depends on nothing else, so this is a memo, not state. */
  private runs = new WeakMap<RunAsk, { gen: Generator<void, RunPlan | null>; res?: RunPlan | null }>();

  private runOf(a: RunAsk) {
    let q = this.runs.get(a);
    if (!q) { q = { gen: planRun(a, this.rules) }; this.runs.set(a, q); }
    return q;
  }

  /** The lane a robot at `home` should fly next: the one furthest behind its share of the fleet, of those with ore nobody has spoken for. */
  private laneFor(g: GameState, s: ShipState, home: number): { lane: Route; ore: number } | null {
    let best: { lane: Route; ore: number } | null = null, bestV = Infinity;
    for (const lane of g.routes) {
      const share = lane.share ?? 1, dep = lane.from === home && share > 0 ? this.deposit(g, lane.to) : undefined;
      if (!dep) continue;
      let n = 0, claimed = 0;
      for (const o of g.ships) if (o !== s && o.run?.lane === lane.id) { n++; if (o.cap > 0) claimed += Math.max(0, o.cap - o.cargo); }
      const ore = dep.ore - claimed;
      if (ore < 1) continue;
      const v = (n + 1) / share;
      if (v < bestV) { best = { lane, ore }; bestV = v; }
    }
    return best;
  }

  /** Every robot but the pilot's: plans the next leg of its run when it is ready to go, and commits it as a course. `due`: what flies this step. */
  private fleet(g: GameState, w: World, due: readonly Input[]) {
    const R = this.rules;
    for (const s of g.ships) {
      const b = w.body(s.id);
      if (s.id === g.pilot || !b?.attach || b.attach.mode !== AttachMode.Dock || g.courses.some((c) => c.ship === s.id)) continue;
      if (due.some((i) => i.kind === 'burn' && i.ship === s.id)) continue; // leaving on this very step
      const host = b.attach.host, home = !!this.market(g, host);
      s.auto = true;
      const run = (s.run ??= { lane: -1, ask: null, home: null, misses: 0, again: 0 });
      if (run.ask) {
        if (w.step < run.ask.due) continue;
        const a = run.ask, q = this.runOf(a);
        if (q.res === undefined) q.res = drain(q.gen);
        run.ask = null;
        this.runs.delete(a);
        const p = q.res;
        if (!p) {
          run.misses++; run.again = w.step + 2 * 120;
          if (home) { s.cap = 0; run.lane = -1; }
          continue;
        }
        run.misses = 0;
        run.home = p.home;
        if (home) { s.load = p.load; s.cap = p.cap; }
        g.courses.push({ id: g.nextCourseId++, ship: s.id, robot: true, inputs: tripInputs(s.id, p.trip, R.accel, true), next: 0 });
        continue;
      }
      if (w.step < run.again) continue;
      if (home) {
        if (b.fuel < R.tank - 1e-9 || s.cargo > 1e-9) continue; // fills up first: how much of it to take is what the plan says
        const pick = this.laneFor(g, s, host);
        run.lane = pick?.lane.id ?? -1;
        s.orders = pick ? [pick.lane.id] : [];
        if (!pick) continue;
        const { lane, ore } = pick, back = g.routes.find((q) => q.from === lane.to && q.to === host);
        run.ask = { kind: 'out', ship: s.id, home: host, rock: lane.to, out: lane.flight, back: back?.flight ?? 0, grade: this.deposit(g, lane.to)!.grade ?? 1, ore, plan: null, far: run.misses > 0, due: w.step + LEAD.out, world: w.reduced([s.id]) };
        s.cap = Math.min(R.cargoCap, ore); // spoken for at once, so two robots don't set out for the same last load
      } else {
        const dep = this.deposit(g, host);
        if (dep && dep.ore > 1e-9 && s.cargo < this.capOf(s) - 1e-9) continue;
        const to = g.markets[0]?.body;
        if (to === undefined) continue;
        const lane = g.routes.find((q) => q.id === run.lane), back = g.routes.find((q) => q.from === host && q.to === to);
        run.ask = { kind: 'back', ship: s.id, home: to, rock: host, out: lane?.flight ?? 0, back: back?.flight ?? 0, grade: 1, ore: 0, plan: run.home, far: run.misses > 0, due: w.step + LEAD.back, world: w.reduced([s.id]) };
      }
    }
  }

  /** Robots that `worth` delivered at one market has paid for, all told. */
  robotsFor(worth: number): number {
    const { buildEvery: c, buildGrow: k } = this.rules;
    if (!(k > 0)) return Math.floor(worth / c);
    // n robots cost c·(n + k·n(n − 1)/2).
    const b = 1 - k / 2;
    return Math.floor((-b + Math.sqrt(b * b + (2 * k * worth) / c)) / k + 1e-9);
  }

  /** Worth a minute robots have brought home on a lane over the last two minutes (0 before any have). */
  lanePace(route: Route, step: number): number {
    const runs = (route.runs ?? []).filter((r) => r.step > step - 120 * 120);
    return runs.reduce((n, r) => n + r.worth, 0) / 2;
  }

  /** Works `job` out now if it isn't yet. */
  private finish(job: PlanJob): PlanJob {
    if (job.done) return job;
    let g = this.gens.get(job);
    if (!g) { g = this.jobGen(job); this.gens.set(job, g); }
    drain(g);
    this.gens.delete(job);
    return job;
  }

  /** Whether the robot is where its plan assumed. */
  private shipAsPlanned(job: PlanJob, b: Body): boolean {
    const c = job.check;
    return c.length === 4 && c[0] === b.x && c[1] === b.y && c[2] === b.vx && c[3] === b.vy;
  }

  /**
   * Works on the robots' pending plans, soonest due first, until `budgetMs` of wall time is used
   * (the clock only paces the work: results don't depend on it). Returns how many are still unfinished.
   */
  work(g: GameState, budgetMs: number, now: () => number = () => performance.now()): number {
    const jobs = g.ships.flatMap((s) => s.jobs).filter((j) => !j.done).sort((a, b) => a.due - b.due || a.ship - b.ship);
    const until = now() + budgetMs;
    let left = jobs.length;
    for (const job of jobs) {
      let gen = this.gens.get(job);
      if (!gen) { gen = this.jobGen(job); this.gens.set(job, gen); }
      while (now() < until) {
        if (gen.next().done) { this.gens.delete(job); left--; break; }
      }
      if (now() >= until) break;
    }
    // Runs being planned (Rules.trips), the soonest needed first.
    const asks = g.ships.flatMap((s) => (s.run?.ask ? [s.run.ask] : [])).sort((a, b) => a.due - b.due || a.ship - b.ship);
    for (const a of asks) {
      const q = this.runOf(a);
      while (q.res === undefined && now() < until) { const r = q.gen.next(); if (r.done) q.res = r.value; }
      if (q.res === undefined) left++;
    }
    // Loop studies get what the robots' own plans leave.
    for (const l of g.loops) {
      if (l.usedAt >= 0) continue;
      const s = this.studyOf(l);
      while (!s.res && now() < until) this.slice(s);
      if (!s.res) left++;
    }
    return left;
  }

  // ---- loops and their loads (Rules.fuelLoads) ----

  /** Studies under way or done, by LoopPlan.token: slices flown so far, and the result. The trials depend only on what the plan holds, so this is a memo, not state. */
  private studies = new WeakMap<object, Study>();

  /** The most worth per second a loop with this lane brought home in its trials; 0 when none got home, null while none has been tried. */
  private laneRate(g: GameState, r: Route): number | null {
    let best: number | null = null;
    for (const l of g.loops) if (l.usedAt >= 0 && (l.out === r.id || l.back === r.id)) best = Math.max(best ?? 0, l.res!.ok ? l.res!.rate : 0);
    return best;
  }

  /** Retires the lanes a tried one has made needless (lanevariants.ts settleLanes). */
  private settle(g: GameState) {
    const seen = new Set<string>();
    for (const a of g.routes) {
      const key = `${a.from}:${a.to}:${a.ref}`;
      if (a.retired || seen.has(key)) continue;
      seen.add(key);
      const group = g.routes.filter((r) => !r.retired && r.from === a.from && r.to === a.to && r.ref === a.ref);
      const keep = settleLanes(group.map((r) => ({ id: r.id, dv: r.dv, flight: r.flight, rate: this.laneRate(g, r) })), this.rules.laneAlternatives);
      for (const r of group) if (!keep.includes(r.id)) r.retired = true;
    }
    this.dropRetired(g);
  }

  /** Retired lanes no robot flies, has orders for or is planning with are gone, and so are studies of any retired lane. */
  private dropRetired(g: GameState) {
    if (!g.routes.some((r) => r.retired)) return;
    const used = (id: number) => g.ships.some((s) => s.fly?.route === id || s.orders.includes(id) || s.jobs.some((j) => j.route.id === id));
    g.routes = g.routes.filter((r) => !r.retired || used(r.id));
    g.loops = g.loops.filter((l) => [l.out, l.back].every((id) => g.routes.some((r) => r.id === id && !r.retired)));
  }

  /** Takes in the study that is due and asks for the next: one at a time, the most promising loop first. */
  private studyLoops(g: GameState, w: World) {
    const R = this.rules;
    for (const l of g.loops) {
      if (l.usedAt >= 0) continue;
      const slices = (w.step - l.at) * R.loopSlices;
      const r = this.study(l, slices);
      if (!r) return;
      l.res = r;
      l.usedAt = w.step;
      l.world = null;
      g.notes.push({ step: w.step, text: `loop ${l.out}+${l.back}: ${r.ok ? `fuel ${r.fuel.toFixed(1)}, leaves with ${r.load}, carries ${r.cap}, ${r.secs.toFixed(0)} s, ${r.rate.toFixed(3)} worth/s (${r.flown}/${r.tried} trials)` : r.why}`, kind: 'info' });
    }
    if (g.loops.some((l) => l.usedAt === w.step)) this.settle(g);
    let best: [Route, Route] | null = null, bestV = -1;
    for (const a of g.routes) {
      const dep = this.deposit(g, a.to);
      if (a.retired || !dep || dep.ore <= 1e-9 || !this.market(g, a.from)) continue;
      for (const b of g.routes) {
        if (b.retired || b.from !== a.to || b.to !== a.from || g.loops.some((l) => l.out === a.id && l.back === b.id)) continue;
        // A first guess from the taught trips, only to order the studies.
        const v = (payloadFor(R, a.dv + b.dv + R.reserve) * (dep.grade ?? 1)) / (a.flight + b.flight);
        if (v > bestV) { best = [a, b]; bestV = v; }
      }
    }
    if (!best) return;
    const copy = (r: Route): Route => ({ ...r, legs: r.legs.map((l) => ({ ...l })), pad: r.pad ? { ...r.pad } : undefined });
    g.loops.push({ out: best[0].id, back: best[1].id, at: w.step, token: {}, world: w.reduced([best[0].to]), routes: [copy(best[0]), copy(best[1])], grade: this.deposit(g, best[0].to)!.grade ?? 1, res: null, usedAt: -1 });
  }

  /** Brings a study up to `slices` of work; its result once it is over within that many, else null. */
  private study(l: LoopPlan, slices: number): LoopResult | null {
    const s = this.studyOf(l);
    while (!s.res && s.n < slices) this.slice(s);
    return s.n <= slices ? s.res : null;
  }

  private studyOf(l: LoopPlan): Study {
    let s = this.studies.get(l.token);
    if (!s) { s = { gen: this.loopGen(l), n: 0, res: null }; this.studies.set(l.token, s); }
    return s;
  }

  private slice(s: Study) {
    const r = s.gen.next();
    s.n++;
    if (r.done) s.res = r.value;
  }

  /**
   * A loop's trials: a robot flies it from home and back under the very rules robots fly by (launch
   * nudge, corrections, window waits, paid landings, loading), leaving at the taught phase and 5°
   * either side. The fuel and the hold depend on each other (a bigger hold loads longer, and leaves
   * at another moment), so it is flown again until a load covers what its own trials used.
   */
  private *loopGen(l: LoopPlan): Generator<void, LoopResult> {
    const R = this.rules, fail = (why: string, tried = 0): LoopResult => ({ ok: false, flown: 0, tried, fuel: NaN, secs: NaN, load: 0, cap: 0, rate: 0, why });
    let load = R.tank, cap = R.cargoCap;
    for (let pass = 0; pass < STUDY_PASSES; pass++) {
      let fuel = 0, secs = 0, flown = 0;
      for (const deg of STUDY_PHASES) {
        const t = yield* this.trialLoop(l, (deg * Math.PI) / 180, load, cap);
        if (!t) continue;
        flown++;
        fuel = Math.max(fuel, t.fuel);
        secs += t.secs;
        if (pass === 0) break; // a first estimate
      }
      if (!flown) return fail('no trial got home', STUDY_PHASES.length);
      const need = fuel + R.reserve;
      if (need > R.tank) return fail(`needs ${need.toFixed(1)} of a ${R.tank} tank`);
      if (pass > 0 && need <= load + 1e-9) {
        secs /= flown;
        return { ok: true, flown, tried: STUDY_PHASES.length, fuel, secs, load, cap, rate: (cap * l.grade) / secs, why: '' };
      }
      load = Math.min(R.tank, Math.ceil(need));
      cap = payloadFor(R, load);
      if (cap <= 0) return fail('no room for cargo beside its fuel');
    }
    return fail('fuel and hold did not settle');
  }

  /** One trial loop, leaving `off` radians from the taught phase; null if the robot doesn't make it home. */
  private *trialLoop(l: LoopPlan, off: number, load: number, cap: number): Generator<void, { fuel: number; secs: number } | null> {
    const [out, back] = l.routes, src = l.world!;
    const dt = src.config.dt, R = this.rules;
    const host = src.body(out.from)!;
    const id = src.nextId();
    const r = out.pad?.r ?? host.radius * 1.6;
    const ship = makeShip(id, host.x + r, host.y, host.vx, host.vy, 0.2, load);
    ship.attach = { host: host.id, mode: AttachMode.Dock, step: src.step, ox: r, oy: 0 };
    const w = new World([...src.bodies, ship], src.config, src.step);
    const from = this.stepsTo(w, out, off, 0);
    if (from < 0) return null;
    const evs: SimEvent[] = [];
    for (let n = 0; n < from; n++) { w.stepOnce(evs); evs.length = 0; if (n % SLICE === 0) yield; }
    ridePad(w, w.body(id)!, out);
    const plan = yield* this.planLaunchGen(w, id, out);
    if (!plan || load < out.dv * 1.02 + plan.adj + 0.5) return null;
    // A game of just this robot, already on its way out: from here on it is an ordinary robot.
    const game = new Game({ ...R, lanes: false, buildEvery: 0, sortie: false, laneAlternatives: 0 });
    const s = newShipState(id, '');
    const t0 = w.step;
    Object.assign(s, { auto: true, orders: [out.id, back.id], orderIdx: 1, load, cap, fly: { route: out.id, launch: t0, leg: 0, fixes: 0, spent: 0, legs: plan.legs, adj: plan.adj } });
    const g: GameState = {
      cash: 0, earned: 0, delivered: 0, markets: [{ body: out.from, price: 0 }], deposits: [{ body: out.to, ore: cap, initial: cap }], ships: [s],
      routes: [{ ...out }, { ...back }], nextRouteId: 0, nextShipId: 0, fuelBought: 0, goal: null, doneStep: -1, puzzle: null, visited: [], fuel0: 0, score: 0,
      pilot: -1, builds: [], ...emptyExtras(), notes: [],
    };
    w.schedule({ kind: 'target', ship: id, step: t0, target: out.to, lock: true });
    let carry: Input[] = [];
    while (w.step - t0 < STUDY_STEPS) {
      for (const j of s.jobs) if (!j.done) yield* game.jobGen(j);
      for (const c of carry) { c.step = w.step; w.schedule(c); }
      for (const i of game.preStep(g, w)) w.schedule(i);
      evs.length = 0;
      w.stepOnce(evs);
      carry = game.postStep(g, w, evs, 0);
      g.notes.length = 0;
      if ((w.step - t0) % SLICE === 0) yield;
      const b = w.body(id)!;
      if (s.drifting || b.attach?.mode === AttachMode.Crash) return null;
      if (b.attach?.host !== out.from || !(s.delivered > 0)) continue;
      // Home, unloaded: its next departure is the first taught alignment once it has refuelled.
      const fuel = load - b.fuel;
      const wait = this.stepsTo(w, out, 0, Math.ceil(fuel / R.refuelRate / dt));
      return wait < 0 ? null : { fuel, secs: (w.step + wait - t0) * dt };
    }
    return null;
  }

  /** Steps from now until `route` is next `off` radians past its taught phase, at least `after` steps on; -1 for none in sight. */
  private stepsTo(w: World, route: Route, off: number, after: number): number {
    const from = w.body(route.from)!, to = w.body(route.to)!, ref = refBody(w, route);
    if (from.rail && to.rail && from.rail.host === ref.id && to.rail.host === ref.id && from.rail.w !== to.rail.w) {
      // Two rails round one body: the phase turns evenly.
      const perStep = (to.rail.w - from.rail.w) * w.config.dt, turn = 2 * Math.PI;
      let left = (route.phase + off - phaseOf(w, from, to, ref) - perStep * after) / perStep;
      const lap = Math.abs(turn / perStep);
      left -= Math.floor(left / lap) * lap;
      return after + Math.round(left);
    }
    const at = this.alignmentAfter(w, { ...route, phase: wrap(route.phase + off) }, w.step + after);
    return at < 0 ? -1 : at - w.step;
  }

  /**
   * Gives a robot at home the loop that delivers the most worth per second, with its fuel and hold.
   * Loops as good as the best (RATE_TIE) are shared out: the least flown first, then the thriftier,
   * then the older. It is asked again only once home from a loop, or when a new study comes in.
   */
  private adoptLoop(g: GameState, s: ShipState, host: number) {
    const ready = g.loops.filter((l) => l.usedAt >= 0 && l.res?.ok && l.routes[0].from === host && (this.deposit(g, l.routes[0].to)?.ore ?? 0) > 1e-9);
    if (s.auto && s.load > 0 && !ready.some((l) => l.usedAt > s.loadAt) && s.orders.some((id) => g.routes.find((r) => r.id === id)?.from === host)) {
      const dep = this.deposit(g, g.routes.find((r) => r.id === s.orders[0])?.to ?? -1);
      if (!dep || dep.ore > 1e-9) return;
    }
    let best = -1;
    for (const l of ready) best = Math.max(best, l.res!.rate);
    let pick: LoopPlan | null = null, pickN = Infinity;
    for (const l of ready) {
      if (l.res!.rate < best * (1 - RATE_TIE)) continue;
      let n = 0;
      for (const o of g.ships) if (o.id !== s.id && o.auto && o.orders[0] === l.out && o.orders[1] === l.back) n++;
      const p = pick?.res;
      if (!pick || n < pickN || (n === pickN && (l.res!.fuel < p!.fuel - 1e-9 || (Math.abs(l.res!.fuel - p!.fuel) <= 1e-9 && (l.out < pick.out || (l.out === pick.out && l.back < pick.back)))))) { pick = l; pickN = n; }
    }
    if (!pick) { s.auto = false; s.orders = []; s.load = 0; return; }
    const same = s.auto && s.orders[0] === pick.out && s.orders[1] === pick.back;
    s.load = pick.res!.load;
    s.cap = pick.res!.cap;
    s.loadAt = g.loops.reduce((m, l) => Math.max(m, l.usedAt), 0);
    if (same) return; // the scan under way goes on
    s.orders = [pick.out, pick.back];
    s.orderIdx = 0;
    s.auto = true;
    s.prevMiss = NaN;
    s.prevPhaseErr = NaN;
    s.skipWindow = false;
    s.skips = 0;
    s.lastSkip = '';
    s.jobs = [];
    this.dropRetired(g);
  }

  private skip(g: GameState, w: World, s: ShipState, route: Route, why: string) {
    s.skipWindow = true;
    s.skipAt = w.step;
    s.skips++;
    s.prevMiss = NaN;
    s.jobs = [];
    s.lastSkip = why;
    route.skipped++;
    g.notes.push({ step: w.step, text: `${s.name} skipped a window: ${why}`, kind: 'info' });
    this.otherWayHome(g, s, w.body(s.id)!, route);
  }

  /**
   * A small burn that moves the predicted closest approach to `target` onto
   * it: one Newton step on the miss vector at the baseline closest-approach
   * time, with a finite-difference Jacobian (3 predictions), checked by a 4th.
   * Deterministic (prediction is). Returns null if nothing helps.
   */
  correction(w: World, ship: number, target: number, horizon: number, budget: number, atStep = -1): (Input & { dv: number }) | null {
    return drain(this.correctionGen(w, ship, target, horizon, budget, atStep));
  }

  private *correctionGen(w: World, ship: number, target: number, horizon: number, budget: number, atStep = -1): Generator<void, (Input & { dv: number }) | null> {
    if (budget <= 0.01) return null;
    const every = 4;
    const R = this.rules;
    const run = function* (dvx: number, dvy: number) {
      const dv = Math.hypot(dvx, dvy);
      const extra: Input[] = dv > 0 ? [{ kind: 'burn', ship, step: w.step, dx: dvx / dv, dy: dvy / dv, dv, accel: R.accel }] : [];
      // As predict(w, extra, horizon, every, [ship, target]), a slice at a time.
      const f = new Forecast(w, extra, every, [ship, target], false, -1, Math.floor(horizon / every) + 1, false);
      while (!f.stopped && f.head < w.step + horizon) { f.extend(w.step + horizon, SLICE); yield; }
      const p = f.prediction();
      const a = p.tracks.get(ship)!, t = p.tracks.get(target)!;
      const docked = p.events.some((e) => e.type === 'docked' && e.ship === ship);
      const crashed = p.events.some((e) => e.type === 'collision' && e.body === ship);
      return { a, t, docked, crashed, n: p.steps.length };
    };
    const base = yield* run(0, 0);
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
    const rx = rel(yield* run(eps, 0)), ry = rel(yield* run(0, eps));
    const j11 = (rx[0] - r0[0]) / eps, j21 = (rx[1] - r0[1]) / eps;
    const j12 = (ry[0] - r0[0]) / eps, j22 = (ry[1] - r0[1]) / eps;
    const det = j11 * j22 - j12 * j21;
    if (!(Math.abs(det) > 1e-9)) return null;
    let dvx = -(j22 * r0[0] - j12 * r0[1]) / det;
    let dvy = -(-j21 * r0[0] + j11 * r0[1]) / det;
    const dv = Math.hypot(dvx, dvy);
    if (dv < 1e-4) return null;
    if (dv > budget) { dvx *= budget / dv; dvy *= budget / dv; }
    const check = yield* run(dvx, dvy);
    const after = atStep > w.step ? distAt(check, k) : Math.min(...Array.from({ length: check.n }, (_, i) => distAt(check, i)));
    if (!check.docked && (check.crashed || after >= best)) return null;
    const m = Math.hypot(dvx, dvy);
    return { kind: 'burn', ship, step: w.step, dx: dvx / m, dy: dvy / m, dv: m, accel: R.accel };
  }


  /**
   * Flies `legs` (a route's burns, each in the ship's local frame at its
   * time) from now on a reduced clone, aiming at the route's destination as a
   * robot does, so the clone's docking is the docking that would happen.
   * Returns whether it docked, and then the fuel left; a launch score (miss distance at the closest
   * approach after the first 5 s, plus 4 × any arrival speed over what the
   * destination accepts: the engine's own limit, beyond the destination's
   * escape speed); and the signed closest approach (distance, + when
   * passing on the left of the destination, − on the right), smooth through
   * zero, for the launch adjustment. (A straight-line miss read farther out
   * says little: near a planet the star's tidal pull bends the path more
   * than the planet's own gravity does.)
   */
  private flyLegs(w: World, ship: number, route: Route, legs: Leg[]): { docked: boolean; score: number; miss: number; left?: number } {
    return drain(this.flyLegsGen(w, ship, route, legs));
  }

  private *flyLegsGen(w: World, ship: number, route: Route, legs: Leg[]): Generator<void, { docked: boolean; score: number; miss: number; left?: number }> {
    const sw = w.reduced([ship, route.to]);
    const R = this.rules, cfg = sw.config;
    const t0 = sw.step;
    const end = t0 + Math.round(route.flight * 1.6) + 240;
    const lo = t0 + 600;
    sw.schedule({ kind: 'target', ship, step: t0, target: route.to, lock: true });
    let leg = 0, score = Infinity, near = Infinity, miss = NaN;
    const sink: SimEvent[] = [];
    while (sw.step < end) {
      while (leg < legs.length && legs[leg].at <= sw.step - t0) {
        const L = legs[leg++];
        const b = sw.body(ship)!;
        const f = localFrame(sw, b, refBody(sw, route));
        const dvx = L.pro * f.px + L.rad * f.rx, dvy = L.pro * f.py + L.rad * f.ry;
        const dv = Math.hypot(dvx, dvy);
        if (dv > 0) sw.schedule({ kind: 'burn', ship, step: sw.step, dx: dvx / dv, dy: dvy / dv, dv, accel: R.accel });
      }
      sw.stepOnce(sink);
      sink.length = 0;
      if ((sw.step - t0) % SLICE === 0) yield;
      if (sw.step < lo || sw.step % 4 !== 0) continue;
      const a = sw.body(ship)!, t = sw.body(route.to)!;
      if (a.attach) {
        // Attached by a crash is no dock. (Where home catches for free the arcade still counts it, as it always has.)
        if (a.attach.host === route.to && (a.attach.mode === AttachMode.Dock || cfg.baseBrakeFree)) return { docked: true, score: 0, miss: 0, left: a.fuel };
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

  /** Both ends are massless rocks: no gravity well at either end to funnel the ship in. */
  isRockHop(w: World, route: Route): boolean {
    return w.body(route.from)?.kind === Kind.Rock && w.body(route.to)?.kind === Kind.Rock;
  }

  /**
   * The launch adjustment for rock-to-rock routes: nudges the first taught
   * burn so the ship is at the destination at the taught arrival time
   * (Newton on the 2-D offset there, finite-difference Jacobian), then checks
   * by simulation that the route docks. Between rocks the closest approach
   * that planLaunch zeroes is not smooth: with no gravity to pull the ship
   * in, the path drifts past the rock several times and the nearest pass
   * jumps from one to another as the burn changes. The offset at a fixed time
   * is smooth, and keeping the taught timing keeps the taught arrival speed.
   * Same limits as planLaunch: at most rules.launchAdjust of extra Δv, a few
   * steps; the best fit found is then flown in simulation, null if it doesn't dock.
   */
  private *planRendezvousGen(w: World, ship: number, route: Route, most: number): Generator<void, { legs: Leg[]; adj: number } | null> {
    const R = this.rules;
    const nudged = (p: number, r: number) => route.legs.map((l, i) => (i === 0 ? { ...l, pro: l.pro + p, rad: l.rad + r } : { ...l }));
    // Aim a little before the taught docking: that ended with the brake, after the closest approach.
    const arrive = Math.max(600, route.flight - 240);
    const offAt = function* (p: number, r: number): Generator<void, [number, number]> {
      // No target set: nothing brakes or docks, the ship coasts through.
      const sw = w.reduced([ship, route.to]);
      const legs = nudged(p, r);
      const t0 = sw.step, sink: SimEvent[] = [];
      let k = 0;
      while (sw.step < t0 + arrive) {
        while (k < legs.length && legs[k].at <= sw.step - t0) {
          const L = legs[k++];
          const f = localFrame(sw, sw.body(ship)!, refBody(sw, route));
          const dvx = L.pro * f.px + L.rad * f.rx, dvy = L.pro * f.py + L.rad * f.ry;
          const dv = Math.hypot(dvx, dvy);
          if (dv > 0) sw.schedule({ kind: 'burn', ship, step: sw.step, dx: dvx / dv, dy: dvy / dv, dv, accel: R.accel });
        }
        sw.stepOnce(sink);
        sink.length = 0;
        if ((sw.step - t0) % SLICE === 0) yield;
      }
      const a = sw.body(ship)!, t = sw.body(route.to)!;
      return [a.x - t.x, a.y - t.y];
    };
    const self = this;
    const result = function* (p: number, r: number) { return (yield* self.flyLegsGen(w, ship, route, nudged(p, r))).docked ? { legs: nudged(p, r), adj: Math.hypot(p, r) } : null; };
    let p = 0, r = 0;
    let off = yield* offAt(0, 0);
    const eps = 0.01;
    for (let it = 0; it < 6; it++) {
      // Close enough that the docking brake takes it from here.
      if (Math.hypot(off[0], off[1]) < 0.5) return yield* result(p, r);
      const op = yield* offAt(p + eps, r), or = yield* offAt(p, r + eps);
      const j11 = (op[0] - off[0]) / eps, j21 = (op[1] - off[1]) / eps;
      const j12 = (or[0] - off[0]) / eps, j22 = (or[1] - off[1]) / eps;
      const det = j11 * j22 - j12 * j21;
      if (!(Math.abs(det) > 1e-12)) return null;
      const sp = -(j22 * off[0] - j12 * off[1]) / det, sr = -(-j21 * off[0] + j11 * off[1]) / det;
      let moved = false;
      for (let h = 1; h >= 1 / 8; h /= 2) {
        const np = p + sp * h, nr = r + sr * h;
        if (!(Math.hypot(np, nr) <= most)) continue;
        const next = yield* offAt(np, nr);
        if (Math.hypot(next[0], next[1]) < Math.hypot(off[0], off[1])) { p = np; r = nr; off = next; moved = true; break; }
      }
      // Stalled: the best fit so far may still be inside the capture ring; the simulation decides.
      if (!moved) return yield* result(p, r);
    }
    return yield* result(p, r);
  }

  /**
   * The launch adjustment: nudges the first taught burn (prograde and radial
   * parts) until a simulation of the whole route docks. Each step is the
   * smallest nudge that zeroes the signed closest approach to first order
   * (finite-difference gradient), halved while it makes the miss worse. A nudge, not a search: it starts from the taught burn and gives up
   * after a few steps or past rules.launchAdjust, so a robot keeps the route
   * it was taught or doesn't fly. Deterministic (simulation is). Null = no fit.
   */
  planLaunch(w: World, ship: number, route: Route, most = this.rules.launchAdjust): { legs: Leg[]; adj: number } | null {
    return drain(this.planLaunchGen(w, ship, route, most));
  }

  private *planLaunchGen(w: World, ship: number, route: Route, most = this.rules.launchAdjust): Generator<void, { legs: Leg[]; adj: number } | null> {
    if (!route.legs.length) return null;
    if (this.isRockHop(w, route)) return yield* this.planRendezvousGen(w, ship, route, most);
    const nudged = (p: number, r: number) => route.legs.map((l, i) => (i === 0 ? { ...l, pro: l.pro + p, rad: l.rad + r } : { ...l }));
    const self = this;
    const fly = (p: number, r: number) => self.flyLegsGen(w, ship, route, nudged(p, r));
    const done = (p: number, r: number) => ({ legs: nudged(p, r), adj: Math.hypot(p, r) });
    let p = 0, r = 0;
    let cur = yield* fly(0, 0);
    const eps = 0.02;
    for (let it = 0; it < 6; it++) {
      if (cur.docked) return done(p, r);
      if (!Number.isFinite(cur.miss)) return null;
      const fp = yield* fly(p + eps, r);
      if (fp.docked) return done(p + eps, r);
      const fr = yield* fly(p, r + eps);
      if (fr.docked) return done(p, r + eps);
      const gp = (fp.miss - cur.miss) / eps, gr = (fr.miss - cur.miss) / eps;
      const g2 = gp * gp + gr * gr;
      if (!(g2 > 1e-12)) return null;
      const sp = (-cur.miss * gp) / g2, sr = (-cur.miss * gr) / g2;
      let moved = false;
      for (let h = 1; h >= 1 / 8; h /= 2) {
        const np = p + sp * h, nr = r + sr * h;
        if (!(Math.hypot(np, nr) <= most)) continue;
        const next = yield* fly(np, nr);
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
    if (this.market(g, host)) {
      ready = g.cash > 0 ? Math.max(0, this.fuelGoal(s) - b.fuel) / R.refuelRate : 0;
    } else {
      const dep = this.deposit(g, host);
      if (dep && dep.ore > 0 && s.cargo < this.capOf(s)) ready = Math.min(this.capOf(s) - s.cargo, dep.ore) / R.mineRate;
      if (b.fuel < this.fuelToLeave(g, route)) ready = Infinity;
    }
    const from = w.body(route.from), to = w.body(route.to);
    if (!from || !to) return null;
    const ref = refBody(w, route);
    const drift = phaseRate(w, from, to, ref);
    const err = wrap(phaseOf(w, from, to, ref) - route.phase);
    const scan = R.simulateLaunch ? (R.scanDeg * Math.PI) / 180 : (R.windowDeg * Math.PI) / 180;
    const open = ready === 0 && Math.abs(err) <= scan && !s.skipWindow;
    const dial = { err, drift, scan };
    if (open) return { ready, window: 0, open, route, ...dial };
    if (!Number.isFinite(ready)) return { ready, window: Infinity, open, route, ...dial };
    const dt = w.config.dt;
    // Inside a skipped window: it scans again once the cooldown is over.
    const after = w.step + Math.ceil(ready / dt);
    if (s.skipWindow && Math.abs(err) <= scan) return { ready, window: Math.max(ready, (s.skipAt + SKIP_COOLDOWN - w.step) * dt), open, route, ...dial };
    const at = this.alignmentAfter(w, route, after);
    return { ready, window: at >= 0 ? (at - w.step) * dt : Infinity, open, route, ...dial };
  }

  /** A docked robot leaves a mine when full (or the rock is empty), a market when sold out and fuelled (or broke). */
  readyToLeave(g: GameState, w: World, s: ShipState, b: Body): boolean {
    const host = b.attach!.host;
    const R = this.rules;
    const dep = this.deposit(g, host);
    const mk = this.market(g, host);
    if (dep && dep.ore > 0 && s.cargo < this.capOf(s) - 1e-9 && !mk) return false;
    if (mk) {
      if (s.cargo > 1e-9) return false;
      if (b.fuel < this.fuelGoal(s) - 1e-9 && g.cash >= R.fuelPrice * 0.5) return false;
    }
    void w;
    return true;
  }

  /** After the engine step: docking outcomes, mining, selling, refuelling. Returns inputs for the next step. */
  postStep(g: GameState, w: World, events: SimEvent[], from: number): Input[] {
    const out: Input[] = [];
    const R = this.rules;
    const dt = w.config.dt;
    for (let e = from; e < events.length; e++) {
      const ev = events[e];
      if (ev.type === 'docked') {
        this.dropCourse(g, ev.ship);
        const s = this.ship(g, ev.ship);
        if (!s) continue;
        const home = this.market(g, ev.body);
        const so = g.sorties.current;
        if (R.sortie && so && s.id === g.pilot) {
          if (home) endSortie(g.sorties, w.step, 'home', w.body(s.id)!.fuel, s.cargo, Math.max(s.cargo, s.haul));
          else so.stops.push({ body: ev.body, step: w.step, ore: s.cargo, fuel: w.body(ev.ship)!.fuel });
        }
        // Home again: the hold and (for a robot on a loop) the load are worked out afresh.
        if (home) { s.cap = 0; if (s.id !== g.pilot || R.trips) s.load = 0; }
        s.dvUsed += ev.cost;
        if (s.fly) {
          s.fly = null;
          s.trips++;
        }
        if (s.rec) {
          // A hand-flown trip ends: keep it, ready to save as a route (a trip
          // back to where it started isn't one).
          const b = w.body(s.id)!;
          if (ev.body !== s.rec.from) {
            const flight = w.step - s.rec.launch, dv = s.rec.dv0 - b.fuel;
            const L = s.rec.local;
            // Stayed inside the planet's system it started in: keep the planet's frame.
            const local = L && hasPair(L.phases, ev.body);
            s.trip = local
              ? { from: s.rec.from, to: ev.body, ref: L.ref, phase: lookupPhase(L.phases, ev.body), legs: L.legs, flight, dv, pad: s.rec.pad && { ang: lookupPhase(L.pads, ev.body), r: s.rec.pad.r } }
              : { from: s.rec.from, to: ev.body, phase: lookupPhase(s.rec.phases, ev.body), legs: s.rec.legs, flight, dv, pad: s.rec.pad };
          }
          s.rec = null;
          if (R.lanes && s.trip) this.learnLane(g, s, w.step);
        }
        g.notes.push({ step: w.step, text: '', kind: 'dock' });
      } else if (ev.type === 'collision') {
        this.dropCourse(g, ev.body);
        const s = this.ship(g, ev.body);
        if (s) { s.fly = null; s.rec = null; s.auto = false; }
        if (R.sortie && s && s.id === g.pilot) endSortie(g.sorties, w.step, 'crash', w.body(s.id)!.fuel, s.cargo, 0);
      } else if (ev.type === 'launched') {
        const s = this.ship(g, ev.ship);
        if (s) s.grazed = [ev.body];
        if (s && this.market(g, ev.body)) {
          const fuel = s.rec?.dv0 ?? this.fuelGoal(s);
          if (R.fuelLoads && !(s.cap > 0)) s.cap = payloadFor(R, fuel);
          if (R.sortie && s.id === g.pilot && !g.sorties.current) beginSortie(g.sorties, ev.body, ev.step, fuel);
        }
      } else if (ev.type === 'closestApproach' && R.grazeFuel > 0) {
        const s = this.ship(g, ev.ship);
        const b = w.body(ev.ship);
        if (!s || !b || b.attach || s.fly || s.grazed.includes(ev.body)) continue;
        const gain = this.grazeGain(w, ev.body, ev.distance);
        if (gain <= 0) continue;
        s.grazed.push(ev.body);
        const fuel = Math.min(R.tank, b.fuel + gain);
        if (s.rec) s.rec.dv0 += fuel - b.fuel; // the trip's Δv stays what its burns spent
        out.push({ kind: 'fuel', ship: s.id, step: w.step, fuel });
        g.notes.push({ step: w.step, text: '', kind: 'graze', ship: s.id, body: ev.body, value: gain });
      }
    }
    for (const s of g.ships) {
      const b = w.body(s.id);
      if (!b) continue;
      if (b.kind === Kind.Ship && b.attach && b.attach.mode === AttachMode.Dock) {
        const host = b.attach.host;
        const mk = this.market(g, host);
        const dep = this.deposit(g, host);
        if (mk) {
          if (s.cargo > 0) {
            // The whole cargo sells the step the robot docks.
            const pay = s.cargo * mk.price;
            const worth = Math.max(s.cargo, s.haul);
            g.cash += pay;
            g.earned += pay;
            g.delivered += s.cargo;
            s.delivered += s.cargo;
            const before = mk.delivered ?? 0;
            mk.delivered = before + worth;
            const lane = R.trips && s.run ? g.routes.find((q) => q.id === s.run!.lane) : undefined;
            if (lane) (lane.runs ??= []).push({ step: w.step, worth });
            if (lane && lane.runs!.length > 60) lane.runs!.shift();
            s.cargo = 0;
            s.haul = 0;
            g.notes.push({ step: w.step, text: `${s.name} sold ore for $${Math.round(pay)}`, kind: 'deliver' });
            // Deliveries build robots here (one per buildEvery ore), while there's room.
            const builds = R.buildEvery > 0 ? this.robotsFor(mk.delivered) - this.robotsFor(before) : 0;
            if (builds > 0) {
              let intact = 0;
              for (const o of g.ships) { const ob = w.body(o.id); if (ob && ob.attach?.mode !== AttachMode.Crash) intact++; }
              intact += g.builds.length;
              const hb = w.body(host);
              const steps = Math.max(0, Math.round(R.buildTime / dt));
              for (let k = 0; k < builds && hb && intact < R.maxShips; k++, intact++) {
                if (steps > 0) g.builds.push({ market: host, start: w.step, due: w.step + steps });
                else this.spawnShip(g, w, hb, out);
              }
            }
          }
          const full = this.fuelGoal(s);
          if (R.fuelLoads && b.fuel > full + 1e-9) out.push({ kind: 'fuel', ship: s.id, step: w.step, fuel: full }); // pumped back out at home
          else if (b.fuel < full && (g.cash > 0 || R.fuelPrice <= 0)) {
            const want = Math.min(full - b.fuel, R.refuelRate * dt);
            const got = want * R.fuelPrice <= g.cash ? want : g.cash / R.fuelPrice;
            g.cash = Math.max(0, g.cash - got * R.fuelPrice);
            g.fuelBought += got;
            out.push({ kind: 'fuel', ship: s.id, step: w.step, fuel: Math.min(full, b.fuel + got) });
          }
        } else if (dep && dep.ore > 0 && s.cargo < this.capOf(s)) {
          const m = Math.min(R.mineRate * dt, dep.ore, this.capOf(s) - s.cargo);
          dep.ore -= m;
          s.cargo += m;
          s.haul += m * (dep.grade ?? 1);
        }
      }
    }
    // Builds under way that are done: the robot appears on its market.
    if (g.builds.length && g.builds.some((b) => w.step >= b.due)) {
      for (const b of g.builds) {
        const hb = w.step >= b.due ? w.body(b.market) : null;
        if (!hb) continue;
        const id = this.spawnShip(g, w, hb, out);
        if (b.pilot) g.pilot = id;
      }
      g.builds = g.builds.filter((b) => w.step < b.due);
    }
    if (g.puzzle && g.doneStep < 0) this.checkPuzzle(g, w, events, from);
    if (g.goal && g.doneStep < 0 && g.earned >= g.goal.earn) {
      g.doneStep = w.step;
      g.notes.push({ step: w.step, text: 'Goal reached', kind: 'goal' });
    }
    return out;
  }

  /**
   * Slingshot bonus for a closest approach to `body` at `distance` (Rules.grazeFuel): full at the
   * body's catch ring or closer, falling to 0 at grazeReach radii; 0 for light bodies and the star.
   * The app marks these on a predicted path too.
   */
  grazeGain(w: World, body: number, distance: number): number {
    const R = this.rules;
    if (!(R.grazeFuel > 0)) return 0;
    const bb = w.body(body);
    if (!bb || bb.pinned || bb.mass < R.grazeMinMass) return 0;
    const reach = bb.radius * R.grazeReach, ring = w.captureRadius(bb);
    if (distance >= reach || !(reach > ring)) return 0;
    return R.grazeFuel * Math.min(1, (reach - distance) / (reach - ring));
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
