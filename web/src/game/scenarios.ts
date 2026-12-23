// Scenario presets. Each builds an engine World, a GameState and the looks
// (names, colours, trails). Setup code may use trig and a seeded PRNG; the
// step never does.

import { defaultConfig, type Config } from '../sim/config';
import { circular, elliptical, trueFromMean } from '../sim/kepler';
import { AttachMode, Kind, makeMassive, makeRock, makeShip, World, type Body } from '../sim/world';
import { emptyExtras, FIRST_SHIP_ID, newShipState, robotName, type GameState, type Market, type Puzzle, type Route, type Rules } from './rules';

export type Role = 'star' | 'planet' | 'moon' | 'ship' | 'rock';

export interface Look {
  name: string;
  role: Role;
  color: [number, number, number];
  /** Game seconds of fading past trail (0 = none). */
  trail: number;
  /** Visual style hints. */
  bands?: boolean;
  ring?: boolean;
}

export interface Built {
  world: World;
  game: GameState;
  looks: Map<number, Look>;
  /** Radius the "whole system" view frames. */
  extent: number;
  /** Initial camera zoom extent (radius) and focus id. */
  startExtent: number;
  focus: number;
  /** Text shown once at the start (short, optional). */
  hint: string;
  mode: 'sandbox' | 'logistics' | 'arcade';
}

export interface ScenarioParams {
  /** System v2 tuning (exposed in the panel). */
  planetScale: number;
  beltCount: number;
  trojanCount: number;
  /** Dollars at the start (logistics). */
  startCash: number;
  /** Dollars of ore sales to win "First haul". */
  goalEarn: number;
  goalTime: number;
  /** The lab's two deposits: ore in each, and what a unit is worth when delivered (Deposit.grade). */
  nearOre: number;
  nearGrade: number;
  richOre: number;
  richGrade: number;
}

export function defaultParams(): ScenarioParams {
  return { planetScale: 1, beltCount: 180, trojanCount: 24, startCash: 300, goalEarn: 600, goalTime: 0, nearOre: 10, nearGrade: 1, richOre: 10, richGrade: 2 };
}

/** Mulberry32: a seeded PRNG for setup only. */
function prng(seed: number) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** Every planet and moon starts with a base (catcher + mass driver); the star, barycentres and rocks don't. */
function withBases(bodies: Body[]) {
  for (const b of bodies) if (b.kind === Kind.Massive && !b.pinned && b.radius > 0) b.base = true;
}

function emptyGame(): GameState {
  return { cash: 0, earned: 0, delivered: 0, markets: [], deposits: [], ships: [], routes: [], nextRouteId: 1, nextShipId: 100, fuelBought: 0, goal: null, doneStep: -1, puzzle: null, visited: [], fuel0: 0, score: 0, pilot: -1, builds: [], ...emptyExtras(), notes: [] };
}

/**
 * System v2's inhabited planets and what they pay per ore. Tide is home; Ember
 * sits deep in the star's well and Vesper far out, so they pay more; Atlas has
 * its Moon to supply it, so it pays least. Dune, Pell and the Moon are
 * uninhabited mining worlds.
 */
export const MARKETS: Market[] = [
  { body: 2, price: 14 }, // Ember
  { body: 3, price: 10 }, // Tide
  { body: 5, price: 6 }, // Atlas (has a moon)
  { body: 7, price: 16 }, // Vesper
];

// ---------------------------------------------------------------- Phase 1

/** The iOS Phase 1 demo system, number for number (Slingbase/Sim/DemoSystem.swift). */
export function phase1(cfg: Config = defaultConfig()): Built {
  const sun = makeMassive(1, 0, 0, 0, 0, 100_000, 10, true);
  const planet = (id: number, r: number, m: number, rad: number, ang: number) => {
    const o = circular(sun, r, ang);
    return makeMassive(id, o.x, o.y, o.vx, o.vy, m, rad);
  };
  const atlasMass = 250, moonMass = 2, total = atlasMass + moonMass;
  const n = 11 / (2 * Math.PI);
  const moonR = Math.cbrt(total * n * n);
  const bary = circular(sun, 345, 2.3);
  const pair = makeMassive(0, 0, 0, 0, 0, total, 0, true);
  const rel = circular(pair, moonR, 0.6);
  const atlas = makeMassive(5, bary.x - rel.x * (moonMass / total), bary.y - rel.y * (moonMass / total), bary.vx - rel.vx * (moonMass / total), bary.vy - rel.vy * (moonMass / total), atlasMass, 5.2);
  const moon = makeMassive(6, bary.x + rel.x * (atlasMass / total), bary.y + rel.y * (atlasMass / total), bary.vx + rel.vx * (atlasMass / total), bary.vy + rel.vy * (atlasMass / total), moonMass, 1.3);
  const s1 = circular(sun, 120, 4.0);
  const s2 = circular(sun, 245, 5.4, -1);
  const bodies: Body[] = [
    sun,
    planet(2, 90, 5, 2.8, 0.4),
    planet(3, 150, 20, 4.0, 3.6),
    planet(4, 205, 15, 3.6, 1.2),
    atlas,
    moon,
    makeShip(10, s1.x, s1.y, s1.vx, s1.vy, 0.2),
    makeShip(11, s2.x, s2.y, s2.vx, s2.vy, 0.2),
  ];
  const looks = new Map<number, Look>([
    [1, { name: 'Star', role: 'star', color: [1.0, 0.86, 0.58], trail: 0 }],
    [2, { name: 'Ember', role: 'planet', color: [0.92, 0.52, 0.36], trail: 6 }],
    [3, { name: 'Tide', role: 'planet', color: [0.42, 0.74, 0.86], trail: 12 }],
    [4, { name: 'Dune', role: 'planet', color: [0.86, 0.74, 0.52], trail: 20 }],
    [5, { name: 'Atlas', role: 'planet', color: [0.56, 0.62, 0.98], trail: 40, bands: true }],
    [6, { name: 'Moon', role: 'moon', color: [0.78, 0.78, 0.8], trail: 6 }],
    [10, { name: 'Ship 1', role: 'ship', color: [0.72, 0.96, 1.0], trail: 9 }],
    [11, { name: 'Ship 2', role: 'ship', color: [0.72, 0.96, 1.0], trail: 24 }],
  ]);
  const game = emptyGame();
  game.ships.push(newShipState(10, 'Ship 1'), newShipState(11, 'Ship 2'));
  withBases(bodies);
  return { world: new World(bodies, cfg), game, looks, extent: 375, startExtent: 375, focus: 1, hint: '', mode: 'sandbox' };
}

// ---------------------------------------------------------------- System v2

/**
 * System v2 (ticket 0009 shape, web numbers). Collision radii ~3–4× smaller
 * than Phase 1, small planets heavier so each Hill radius is several radii:
 *
 *   body     a      e     mass   radius  r_H (periapsis)  r_H/radius
 *   Ember    90     0.08  40     0.8     4.2               5.3
 *   Tide     150    0     40     1.1     7.7               7.0
 *   Dune     207    0.10  25     1.0     8.1               8.1
 *   Atlas    345    0     150    1.8     27.4              15
 *   Vesper   680    0.02  200    2.4     58                24
 *   Pell     891    0.25  4      0.6     7.4               12    (3:2 with Vesper)
 *
 * Findings (for iOS 0009): Atlas 300 / Vesper 600 at a=600 scatter each
 * other after ~7000 game s. Dune at 215 with e=0.18 (or anywhere near a 2:1
 * with Tide, a≈230) goes unstable against a 60-mass Tide. Dune's period ratio
 * to Tide is now ~1.6 and to Atlas ~2.2. These numbers hold for 20 000 s
 * (system2.test.ts).
 *
 * Pell's orbit crosses Vesper's; the 3:2 resonance keeps them apart (Pell is
 * at perihelion when Vesper is ~90° away). Atlas has trojan swarms at L4/L5
 * and a Kuiper-like belt of massless rocks lies at 960–1120.
 */
export function system2(cfg: Config, p: ScenarioParams, rules: Rules, mode: 'sandbox' | 'logistics', level: string): Built {
  const rnd = prng(20261214);
  const k = p.planetScale;
  const sun = makeMassive(1, 0, 0, 0, 0, 100_000, 6, true);
  const M = sun.mass;
  const ell = (id: number, a: number, e: number, m: number, rad: number, peri: number, meanAnom: number) => {
    const o = elliptical(sun, a, e, peri, trueFromMean(meanAnom, e));
    return makeMassive(id, o.x, o.y, o.vx, o.vy, m, rad * k);
  };
  const bodies: Body[] = [sun];
  bodies.push(ell(2, 90, 0.08, 40, 0.8, 1.0, 0.4));
  const tide = ell(3, 150, 0, 40, 1.1, 0, 3.6);
  bodies.push(tide);
  bodies.push(ell(4, 207, 0.1, 25, 1.0, 2.2, 1.2));

  // Atlas + moon on a shared barycentric orbit.
  const atlasMass = 150, moonMass = 3, total = atlasMass + moonMass;
  const nn = 11 / (2 * Math.PI);
  const moonR = Math.cbrt(total * nn * nn);
  const atlasAng = 2.3;
  const bary = circular(sun, 345, atlasAng);
  const pair = makeMassive(0, 0, 0, 0, 0, total, 0, true);
  const rel = circular(pair, moonR, 0.6);
  const f1 = moonMass / total, f2 = atlasMass / total;
  bodies.push(makeMassive(5, bary.x - rel.x * f1, bary.y - rel.y * f1, bary.vx - rel.vx * f1, bary.vy - rel.vy * f1, atlasMass, 1.8 * k));
  bodies.push(makeMassive(6, bary.x + rel.x * f2, bary.y + rel.y * f2, bary.vx + rel.vx * f2, bary.vy + rel.vy * f2, moonMass, 0.5 * k));

  // Vesper and Pell in 3:2 resonance. Pell at perihelion (ϖ) with Vesper at ϖ+90°.
  const vesperA = 680;
  const pellA = vesperA * Math.pow(1.5, 2 / 3);
  const pellPeri = 4.0;
  bodies.push(ell(7, vesperA, 0.02, 200, 2.4, pellPeri + Math.PI / 2, 0));
  bodies.push(ell(8, pellA, 0.25, 4, 0.6, pellPeri, 0));

  const looks = new Map<number, Look>([
    [1, { name: 'Star', role: 'star', color: [1.0, 0.84, 0.56], trail: 0 }],
    [2, { name: 'Ember', role: 'planet', color: [0.94, 0.5, 0.32], trail: 6 }],
    [3, { name: 'Tide', role: 'planet', color: [0.4, 0.74, 0.9], trail: 12 }],
    [4, { name: 'Dune', role: 'planet', color: [0.88, 0.74, 0.5], trail: 25 }],
    [5, { name: 'Atlas', role: 'planet', color: [0.58, 0.62, 1.0], trail: 40, bands: true }],
    [6, { name: 'Moon', role: 'moon', color: [0.8, 0.8, 0.82], trail: 6 }],
    [7, { name: 'Vesper', role: 'planet', color: [0.5, 0.86, 0.78], trail: 90, bands: true, ring: true }],
    [8, { name: 'Pell', role: 'planet', color: [0.86, 0.7, 0.86], trail: 120 }],
  ]);

  const game = emptyGame();
  let id = 1000; // rocks; ships use 100–999
  // Trojans: ±60° from Atlas along its orbit.
  for (let t = 0; t < p.trojanCount; t++) {
    const side = t % 2 === 0 ? 1 : -1;
    const ang = atlasAng + side * (Math.PI / 3) + (rnd() - 0.5) * 0.25;
    const a = 345 * (1 + (rnd() - 0.5) * 0.02);
    const o = circular(sun, a, ang);
    const r = makeRock(id, o.x, o.y, o.vx, o.vy, 0.25);
    bodies.push(r);
    looks.set(id, { name: `Trojan ${side > 0 ? 'L4' : 'L5'}-${(t >> 1) + 1}`, role: 'rock', color: [0.78, 0.66, 0.5], trail: 0 });
    game.deposits.push({ body: id, ore: 60, initial: 60 });
    id++;
  }
  // Kuiper belt.
  for (let t = 0; t < p.beltCount; t++) {
    const a = 960 + rnd() * 160;
    const e = rnd() * 0.06;
    const o = elliptical(sun, a, e, rnd() * Math.PI * 2, rnd() * Math.PI * 2);
    bodies.push(makeRock(id, o.x, o.y, o.vx, o.vy, 0.3));
    const rich = rnd() < 0.3;
    looks.set(id, { name: `KB-${t + 1}`, role: 'rock', color: rich ? [0.7, 0.86, 1.0] : [0.62, 0.6, 0.58], trail: 0 });
    game.deposits.push({ body: id, ore: rich ? 120 : 40, initial: rich ? 120 : 40 });
    id++;
  }
  game.deposits.push({ body: 6, ore: 400, initial: 400 });
  game.deposits.push({ body: 4, ore: 1000, initial: 1000 });
  game.deposits.push({ body: 8, ore: 600, initial: 600 });
  game.deposits.sort((a, b) => a.body - b.body);

  let hint = '';
  let startExtent = 380;
  let focus = 1;
  if (mode === 'sandbox') {
    const s1 = circular(sun, 120, 4.0);
    const s2 = circular(sun, 270, 5.4, -1);
    bodies.push(makeShip(10, s1.x, s1.y, s1.vx, s1.vy, 0.2, rules.tank * 3));
    bodies.push(makeShip(11, s2.x, s2.y, s2.vx, s2.vy, 0.2, rules.tank * 3));
    looks.set(10, { name: 'Ada', role: 'ship', color: [0.72, 0.96, 1.0], trail: 12 });
    looks.set(11, { name: 'Bolt', role: 'ship', color: [1.0, 0.86, 0.62], trail: 30 });
    game.ships.push(newShipState(10, 'Ada'), newShipState(11, 'Bolt'));
    game.nextShipId = 100;
  } else {
    // Logistics: one robot parked at Tide.
    const puzzle = PUZZLES[level];
    if (!puzzle) game.markets = MARKETS.map((m) => ({ ...m }));
    game.cash = p.startCash;
    const ang = 0.8, dist = 1.1 * k * 1.6;
    const ox = Math.cos(ang) * dist, oy = Math.sin(ang) * dist;
    const ship = makeShip(100, tide.x + ox, tide.y + oy, tide.vx, tide.vy, 0.2, rules.tank);
    ship.attach = { host: 3, mode: AttachMode.Dock, step: 0, ox, oy };
    bodies.push(ship);
    game.ships.push(newShipState(100, robotName(0)));
    game.nextShipId = 101;
    startExtent = 230;
    if (puzzle) {
      game.cash = 0;
      game.puzzle = puzzle;
      ship.fuel = puzzle.tank;
      game.fuel0 = puzzle.tank;
      hint = puzzle.brief;
    } else if (level === 'demo') {
      // A running company (vision §6 "aquarium"): routes taught by scripts/loop.ts, robots on autopilot.
      game.routes = DEMO_ROUTES.map((r) => ({ ...r, legs: r.legs.map((l) => ({ ...l })), flown: 0, skipped: 0 }));
      game.nextRouteId = 1 + Math.max(...game.routes.map((r) => r.id));
      const crew: { from: number; orders: number[]; idx: number }[] = [
        { from: 3, orders: [1, 2], idx: 0 },
        { from: 1001, orders: [1, 2], idx: 1 },
        { from: 3, orders: [3, 4], idx: 0 },
        { from: 1003, orders: [3, 4], idx: 1 },
      ];
      game.ships.length = 0;
      bodies.pop();
      crew.forEach((c, i) => {
        const id = 100 + i;
        const host = bodies.find((x) => x.id === c.from)!;
        const hx = c.from === 3 ? ox : 1.5, hy = c.from === 3 ? oy : 0;
        const sb = makeShip(id, host.x + hx, host.y + hy, host.vx, host.vy, 0.2, rules.tank);
        sb.attach = { host: c.from, mode: AttachMode.Dock, step: 0, ox: hx, oy: hy };
        bodies.push(sb);
        const st = newShipState(id, robotName(i));
        st.orders = c.orders.slice();
        st.orderIdx = c.idx;
        st.auto = true;
        if (c.from !== 3) st.cargo = rules.cargoCap;
        game.ships.push(st);
      });
      game.nextShipId = 100 + crew.length;
      for (const d of game.deposits) if (DEMO_ROUTES.some((r) => r.to === d.body)) { d.ore = d.initial = 400; }
      game.cash = 200;
      hint = 'A running company: robots fly taught routes on autopilot. Speed time up and watch — or build more.';
    } else if (level === 'haul') {
      game.goal = { earn: p.goalEarn, time: p.goalTime };
      hint = 'Fly to the Moon or a trojan, mine, and sell the ore at an inhabited planet: Tide, Ember, Atlas or Vesper.';
    } else if (level === 'company') {
      game.goal = { earn: 10_000, time: 3600 };
      game.cash = Math.max(p.startCash, 600);
      hint = 'Earn $10,000 within an hour. Teach routes; buy robots.';
    } else {
      hint = '';
    }
  }
  void M;
  withBases(bodies);
  return { world: new World(bodies, cfg), game, looks, extent: 1150, startExtent, focus, hint, mode };
}

// ---------------------------------------------------------------- Arcade

/**
 * Arcade: big, heavy bodies on rails (fixed circular tracks: heavy planets
 * would fling each other out of the system within a minute), wide capture
 * rings. An inner system (Ember, Tide, Dune, the belt, Atlas and its moon and
 * trojans) and an outer one (the giant Rime, the Drift's big rich rocks, and
 * lonely Pell at the edge). Every planet and moon is a base that catches and
 * refuels for free; one robot starts docked at Tide. Pair with
 * arcadeConfig/arcadeRules.
 *
 * Gravity is tuned to matter: each planet's pull dominates the star's out to
 * its Hill radius r·(m/3M)^⅓, about its catch ring for the inner planets,
 * 2× it for Atlas and 2.5× for Rime, so near misses bend into slingshots.
 * A launch pays no extra for it (arcadeConfig.launchEscape).
 */
export const ARCADE = {
  /**
   * Star mass (GM) and radius. Sets the orbital periods: T = 2π√(r³/M). Orbital speed is 40 at
   * Tide, 21 at Rime, 16 at Pell; a year is 27 s at Tide, 190 s at Rime and 380 s at Pell.
   */
  starMass: 270_000,
  starRadius: 16,
  /**
   * Planets: orbit radius, mass (sets how hard they bend a pass: Hill radii 13, 31, 39, 86, 168, 120),
   * radius (the catch ring is 3.5×), start angle.
   */
  planets: [
    { id: 2, r: 99, m: 2000, rad: 6, ang: 0.6, name: 'Ember', color: [0.94, 0.5, 0.32] },
    { id: 3, r: 171, m: 5000, rad: 9, ang: 3.6, name: 'Tide', color: [0.4, 0.74, 0.9] },
    { id: 4, r: 252, m: 3000, rad: 8, ang: 1.3, name: 'Dune', color: [0.88, 0.74, 0.5] },
    { id: 5, r: 351, m: 12000, rad: 11, ang: 5.2, name: 'Atlas', color: [0.58, 0.62, 1.0] },
    { id: 7, r: 620, m: 16000, rad: 18, ang: 2.2, name: 'Rime', color: [0.55, 0.86, 0.84] },
    { id: 8, r: 1000, m: 2000, rad: 7, ang: 4.4, name: 'Pell', color: [0.92, 0.6, 0.74] },
  ],
  /** Atlas's moon: distance from Atlas (its ring clear of Atlas's), mass, radius, start angle. An 18 s month. */
  moon: { id: 6, host: 5, d: 46, m: 150, rad: 3.5, ang: 0.6 },
  /**
   * Asteroids: small, nearly weightless bodies on rails. They catch a robot like
   * any body but aren't bases: landing and leaving cost the robot its own fuel,
   * and there is no refuelling there. The belt lies between Dune and Atlas,
   * at radii r0..r1, each rock on its own circular orbit (inner ones run ahead).
   */
  belt: { count: 16, r0: 274, r1: 302, rad0: 2, rad1: 3.2, mass: 0.05, ore: 100 },
  /** Atlas's trojans: rock clusters 60° ahead of (L4) and behind (L5) Atlas, locked to its pace. */
  trojans: { perSide: 4, spreadAng: 0.12, spreadR: 11, rad0: 2.2, rad1: 3, mass: 0.05, ore: 60 },
  /**
   * The Drift: a far belt between Rime and Pell of big rocks (catch rings 14–21) with rich ore:
   * each unit delivered counts `grade` times toward new robots. Their small mass gives a slight tug.
   */
  drift: { count: 18, r0: 800, r1: 860, rad0: 4, rad1: 6, mass: 20, ore: 200, grade: 2 },
  /** Radius of the whole system (zoom-out limit and lost-robot distance are based on it). */
  extent: 1060,
  /** Framed radius at the start: Ember and Tide; zoom out for the rest. */
  startExtent: 230,
} as const;

export function arcade(cfg: Config, rules: Rules): Built {
  const A = ARCADE;
  const sun = makeMassive(1, 0, 0, 0, 0, A.starMass, A.starRadius, true);
  const bodies: Body[] = [sun];
  const looks = new Map<number, Look>([[1, { name: 'Star', role: 'star', color: [1.0, 0.84, 0.56], trail: 0 }]]);
  const railed = (id: number, host: number, hostMass: number, r: number, m: number, rad: number, ang: number) => {
    const b = makeMassive(id, 0, 0, 0, 0, m, rad);
    b.rail = { host, r, w: Math.sqrt(hostMass / (r * r * r)), phase: ang };
    return b;
  };
  for (const p of A.planets) {
    bodies.push(railed(p.id, 1, A.starMass, p.r, p.m, p.rad, p.ang));
    looks.set(p.id, { name: p.name, role: 'planet', color: [...p.color], trail: 3, bands: p.id === 5 || p.id === 7, ring: p.id === 7 });
  }
  const mo = A.moon;
  const host = A.planets.find((p) => p.id === mo.host)!;
  bodies.push(railed(mo.id, mo.host, host.m, mo.d, mo.m, mo.rad, mo.ang));
  looks.set(mo.id, { name: 'Moon', role: 'moon', color: [0.8, 0.8, 0.82], trail: 2 });

  const game = emptyGame();
  // Every planet refuels (markets with no price; arcadeRules makes fuel free).
  game.markets = [...A.planets.map((p) => p.id), mo.id].map((body) => ({ body, price: 0 }));
  withBases(bodies);
  // Asteroids (added after the bases: rocks have none). Placement is a fixed
  // low-discrepancy sequence, so the belt is the same every game.
  const rockLook = (n: number): Look => ({ name: `Rock ${n}`, role: 'rock', color: [0.66, 0.62, 0.58], trail: 0 });
  const frac = (x: number) => x - Math.floor(x);
  let rid = 1000; // ships use 100–999
  const B = A.belt;
  for (let k = 0; k < B.count; k++) {
    const r = B.r0 + (B.r1 - B.r0) * frac(k * 0.618034 + 0.3);
    const rad = B.rad0 + (B.rad1 - B.rad0) * frac(k * 0.7548777 + 0.1);
    bodies.push(railed(rid, 1, A.starMass, r, B.mass, rad, k * 2.3999632 + 0.5));
    game.deposits.push({ body: rid, ore: B.ore, initial: B.ore });
    looks.set(rid, rockLook(rid - 999)); rid++;
  }
  const atlas = A.planets.find((p) => p.id === 5)!;
  const wAtlas = Math.sqrt(A.starMass / atlas.r ** 3);
  const T = A.trojans;
  for (const side of [1, -1]) {
    for (let k = 0; k < T.perSide; k++) {
      const u = frac(k * 0.618034 + (side > 0 ? 0.2 : 0.7)) * 2 - 1, v = frac(k * 0.7548777 + 0.4) * 2 - 1;
      const b = railed(rid, 1, A.starMass, atlas.r + v * T.spreadR, T.mass, T.rad0 + (T.rad1 - T.rad0) * frac(k * 0.569840 + 0.2), atlas.ang + side * Math.PI / 3 + u * T.spreadAng);
      b.rail!.w = wAtlas; // locked to Atlas's pace, as trojans are
      bodies.push(b);
      game.deposits.push({ body: rid, ore: T.ore, initial: T.ore });
      looks.set(rid, rockLook(rid - 999)); rid++;
    }
  }
  const D = A.drift;
  for (let k = 0; k < D.count; k++) {
    const r = D.r0 + (D.r1 - D.r0) * frac(k * 0.618034 + 0.45);
    const rad = D.rad0 + (D.rad1 - D.rad0) * frac(k * 0.7548777 + 0.3);
    bodies.push(railed(rid, 1, A.starMass, r, D.mass, rad, k * 2.3999632 + 1.7));
    game.deposits.push({ body: rid, ore: D.ore, initial: D.ore, grade: D.grade });
    looks.set(rid, { ...rockLook(rid - 999), color: [0.62, 0.66, 0.74] }); rid++;
  }
  // The world places bodies on their rails; dock the robot at Tide where it stands.
  const w = new World(bodies, cfg);
  const tide = w.body(3)!;
  const ang = 0.8, dist = tide.radius * 1.6;
  const ox = Math.cos(ang) * dist, oy = Math.sin(ang) * dist;
  const ship = makeShip(100, tide.x + ox, tide.y + oy, tide.vx, tide.vy, 0.2, rules.tank);
  ship.attach = { host: 3, mode: AttachMode.Dock, step: 0, ox, oy };
  game.ships.push(newShipState(100, robotName(0)));
  game.nextShipId = 101;
  game.pilot = 100;
  return { world: new World([...w.bodies, ship], cfg), game, looks, extent: A.extent, startExtent: A.startExtent, focus: 1, hint: '', mode: 'arcade' };
}

// ------------------------------------------------------------------ the lab

/**
 * The lab (docs/web-gameplay-build-plan.md, stage 0): a compact arcade system for the route
 * experiments. One robot, one home that refuels and banks, a planet in between whose pull bends
 * routes, a near deposit and a richer one further out. Everything is on rails, so a layout and its
 * phases are the same every run; scripts/route-probe.ts searches it.
 */
export const LAB = {
  starMass: ARCADE.starMass,
  starRadius: ARCADE.starRadius,
  /** The only market: refuels, banks cargo, launches with a mass driver. */
  home: { id: 3, r: 171, m: 5000, rad: 9, ang: 3.6 },
  /** The assist body: gravity only. No base, no market. */
  assist: { id: 4, r: 252, m: 3000, rad: 8, ang: 1.3 },
  near: { id: 1000, r: 282, m: 0.05, rad: 3, ang: 0.5 },
  rich: { id: 1001, r: 338, m: 0.05, rad: 4, ang: 2.0 },
  extent: 390,
  /** Framed at the start: everything, the rich deposit's orbit just inside a phone's width. */
  startExtent: 356,
} as const;

export function lab(cfg: Config, p: ScenarioParams, rules: Rules): Built {
  const A = LAB;
  const look = (id: number) => ARCADE.planets.find((q) => q.id === id)!;
  const bodies: Body[] = [makeMassive(1, 0, 0, 0, 0, A.starMass, A.starRadius, true)];
  for (const q of [A.home, A.assist, A.near, A.rich]) {
    const b = makeMassive(q.id, 0, 0, 0, 0, q.m, q.rad);
    b.rail = { host: 1, r: q.r, w: Math.sqrt(A.starMass / (q.r * q.r * q.r)), phase: q.ang };
    b.base = q.id === A.home.id;
    bodies.push(b);
  }
  const looks = new Map<number, Look>([
    [1, { name: 'Star', role: 'star', color: [1.0, 0.84, 0.56], trail: 0 }],
    [A.home.id, { name: 'Tide', role: 'planet', color: [...look(3).color], trail: 3 }],
    [A.assist.id, { name: 'Dune', role: 'planet', color: [...look(4).color], trail: 3 }],
    [A.near.id, { name: 'Near rock', role: 'rock', color: [0.66, 0.62, 0.58], trail: 0 }],
    [A.rich.id, { name: 'Rich rock', role: 'rock', color: [0.62, 0.66, 0.74], trail: 0 }],
  ]);
  const game = emptyGame();
  game.markets = [{ body: A.home.id, price: 0 }];
  game.deposits = [
    { body: A.near.id, ore: p.nearOre, initial: p.nearOre, grade: p.nearGrade },
    { body: A.rich.id, ore: p.richOre, initial: p.richOre, grade: p.richGrade },
  ];
  const w = new World(bodies, cfg);
  const home = w.body(A.home.id)!;
  const ang = 0.8, dist = home.radius * 1.6;
  const ox = Math.cos(ang) * dist, oy = Math.sin(ang) * dist;
  const ship = makeShip(FIRST_SHIP_ID, home.x + ox, home.y + oy, home.vx, home.vy, 0.2, rules.tank);
  ship.attach = { host: home.id, mode: AttachMode.Dock, step: 0, ox, oy };
  game.ships.push(newShipState(FIRST_SHIP_ID, robotName(0)));
  game.nextShipId = FIRST_SHIP_ID + 1;
  game.pilot = FIRST_SHIP_ID;
  return { world: new World([...w.bodies, ship], cfg), game, looks, extent: A.extent, startExtent: A.startExtent, focus: 1, hint: '', mode: 'arcade' };
}

// ------------------------------------------------------------------ the works

/**
 * The works (preset 'trips'): one home, one planet in the way, and eight rocks to open, near and poor to
 * far and rich, each with enough ore to keep a few robots busy for minutes. The planets are lighter than
 * the lab's, so a small change of plan makes a small change of path.
 */
export const WORKS = {
  home: { id: 3, r: 171, m: 1500, rad: 9, ang: 3.6 },
  assist: { id: 4, r: 252, m: 1000, rad: 8, ang: 1.3 },
  rocks: [
    { r: 112, rad: 3, ang: 5.1, ore: 500, grade: 1 },
    { r: 208, rad: 3, ang: 2.2, ore: 900, grade: 1 },
    { r: 218, rad: 3, ang: 5.6, ore: 900, grade: 1 },
    { r: 292, rad: 3.5, ang: 0.4, ore: 1200, grade: 2 },
    { r: 304, rad: 3.5, ang: 3.4, ore: 1200, grade: 2 },
    { r: 345, rad: 4, ang: 1.9, ore: 1600, grade: 3 },
    { r: 358, rad: 4, ang: 4.7, ore: 1600, grade: 3 },
    { r: 396, rad: 5, ang: 0.0, ore: 2000, grade: 5 },
  ],
  extent: 440,
  startExtent: 412,
} as const;

export function works(cfg: Config, _p: ScenarioParams, rules: Rules): Built {
  const A = WORKS, star = LAB.starMass;
  const look = (id: number) => ARCADE.planets.find((q) => q.id === id)!;
  const bodies: Body[] = [makeMassive(1, 0, 0, 0, 0, star, LAB.starRadius, true)];
  const put = (id: number, r: number, m: number, rad: number, ang: number, base = false) => {
    const b = makeMassive(id, 0, 0, 0, 0, m, rad);
    b.rail = { host: 1, r, w: Math.sqrt(star / (r * r * r)), phase: ang };
    b.base = base;
    bodies.push(b);
  };
  put(A.home.id, A.home.r, A.home.m, A.home.rad, A.home.ang, true);
  put(A.assist.id, A.assist.r, A.assist.m, A.assist.rad, A.assist.ang);
  const looks = new Map<number, Look>([
    [1, { name: 'Star', role: 'star', color: [1.0, 0.84, 0.56], trail: 0 }],
    [A.home.id, { name: 'Tide', role: 'planet', color: [...look(3).color], trail: 3 }],
    [A.assist.id, { name: 'Dune', role: 'planet', color: [...look(4).color], trail: 3 }],
  ]);
  const game = emptyGame();
  game.markets = [{ body: A.home.id, price: 0 }];
  A.rocks.forEach((q, i) => {
    const id = 1000 + i;
    put(id, q.r, 0.05, q.rad, q.ang);
    looks.set(id, { name: `Rock ${i + 1}`, role: 'rock', color: [0.66 - 0.01 * q.grade, 0.62, 0.56 + 0.03 * q.grade], trail: 0 });
    game.deposits.push({ body: id, ore: q.ore, initial: q.ore, grade: q.grade });
  });
  const w = new World(bodies, cfg), home = w.body(A.home.id)!;
  const ang = 0.8, dist = home.radius * 1.6, ox = Math.cos(ang) * dist, oy = Math.sin(ang) * dist;
  const ship = makeShip(FIRST_SHIP_ID, home.x + ox, home.y + oy, home.vx, home.vy, 0.2, rules.tank);
  ship.attach = { host: home.id, mode: AttachMode.Dock, step: 0, ox, oy };
  game.ships.push(newShipState(FIRST_SHIP_ID, robotName(0)));
  game.nextShipId = FIRST_SHIP_ID + 1;
  game.pilot = FIRST_SHIP_ID;
  return { world: new World([...w.bodies, ship], cfg), game, looks, extent: A.extent, startExtent: A.startExtent, focus: 1, hint: '', mode: 'arcade' };
}

/**
 * Engine settings for arcade: no target needed, wide rings, gentle catches
 * and landings. Rocks (not bases) take arrivals up to dockSpeed 30 and brake
 * at 60, paid from the robot's own tank; the default 8 / 10 refused nearly
 * every shot that reached a rock's ring.
 */
export function arcadeConfig(c: Config): Config {
  // launchEscape: heavy planets cost nothing extra to leave. closeEncounterFactor 8: closest-approach
  // events out to 8 radii, for the slingshot bonus (arcadeRules.grazeReach).
  return { ...c, autoDock: true, captureFactor: 3.5, captureMin: 8, baseDockSpeed: 40, baseCatchAccel: 60, landSpeed: 6, dockSpeed: 30, dockAccel: 60, launchEscape: true, closeEncounterFactor: 8, slowCatch: 2, slowCatchSpeed: 25 };
}

/**
 * Rules for arcade: fuel and robots are free; refuelling is quick. Trips
 * become lanes, idle robots fly them, and every delivery builds a robot.
 */
export function arcadeRules(r: Rules): Rules {
  // launchMiss 60: belt rocks don't repeat a sky exactly, so a return lane's best window can miss by
  // 30-50; the launch nudge (launchAdjust) closes that, and a robot that can't make it still skips.
  // grazeFuel 10: a pass at a planet's catch ring gives a sixth of a tank back (see Rules.grazeFuel).
  // planLatency 120: robots plan a game second ahead, so the app can spread the work over frames.
  return { ...r, launchMiss: 60, tank: 60, refuelRate: 20, fuelPrice: 0, shipCost: 0, mineRate: 5, cargoCap: 20, lanes: true, buildEvery: 20, maxShips: 10, grazeFuel: 10, grazeReach: 7, grazeMinMass: 100, planLatency: 120 };
}

/** Routes learned by scripts/loop.ts (DUMP=1 npx tsx scripts/loop.ts <trojan>). */
const DEMO_ROUTES: Omit<Route, 'flown' | 'skipped'>[] = [
  { id: 1, from: 3, to: 1001, phase: 1.1273363773191967, legs: [{ at: 0, pro: 9.000000000000002, rad: 0 }, { at: 2311, pro: -0.5477539263051289, rad: -0.026593981955925924 }], flight: 6601, dv: 15.391955660411128, pad: { ang: -2.0674541202285472, r: 1.76 } },
  { id: 2, from: 1001, to: 3, phase: 2.668329504211083, legs: [{ at: 0, pro: -3.999999999999999, rad: 0 }], flight: 4768, dv: 11.439005911112943, pad: { ang: -0.4042948417423351, r: 0.6631197181585978 } },
  { id: 3, from: 3, to: 1003, phase: 1.6175928217885147, legs: [{ at: 0, pro: 8, rad: 0 }, { at: 1303, pro: 1.456907944336523, rad: -2.1658218615035914 }], flight: 3681, dv: 16.421869224729193, pad: { ang: -1.3715766282685058, r: 1.76 } },
  { id: 4, from: 1003, to: 3, phase: 2.8021754378068593, legs: [{ at: 0, pro: -4.000000000000002, rad: 0 }], flight: 4724, dv: 11.443441975517331, pad: { ang: 1.748114289831184, r: 0.06311300494217333 } },
];

/** Daily-puzzle levels (vision §8): same system, one robot at Tide, a fixed tank, no markets. */
export const PUZZLES: Record<string, Puzzle & { tank: number }> = {
  'p-pell': { kind: 'reach', targets: [8], radius: 0, tank: 40, medals: [12, 15, 20], brief: 'Puzzle: dock at Pell, the far blush-pink planet, on as little Δv as you can.' },
  'p-escape': { kind: 'escape', targets: [], radius: 1500, tank: 30, medals: [9.5, 11, 14], brief: 'Puzzle: leave the system — get 1500 units from the star — on as little Δv as you can.' },
  'p-tour': { kind: 'reach', targets: [1000, 1002, 1004], radius: 0, tank: 60, medals: [32, 38, 46], brief: 'Puzzle: dock at all three L4 trojans (ahead of Atlas), in any order.' },
};

export const SCENARIOS: { key: string; label: string }[] = [
  { key: 'haul', label: 'Logistics · First haul' },
  { key: 'company', label: 'Logistics · Company (1 h)' },
  { key: 'freeplay', label: 'Logistics · Free play' },
  { key: 'demo', label: 'Logistics · Running company (demo)' },
  { key: 'p-pell', label: 'Puzzle · Reach Pell' },
  { key: 'p-escape', label: 'Puzzle · Escape the star' },
  { key: 'p-tour', label: 'Puzzle · Trojan tour' },
  { key: 'v2', label: 'Sandbox · System v2' },
  { key: 'phase1', label: 'Sandbox · Phase 1 (iOS)' },
];

export function build(key: string, cfg: Config, p: ScenarioParams, rules: Rules): Built {
  switch (key) {
    case 'phase1': {
      const b = phase1({ ...cfg, docking: cfg.docking });
      return b;
    }
    case 'arcade':
      // The caller passes arcade settings (arcadeSettings in app/arcadetuning.ts, which applies
      // arcadeConfig / arcadeRules): the world keeps this cfg, so the arcade panel's edits reach it
      // live and survive a restart.
      return arcade(cfg, rules);
    case 'lab':
      return lab(cfg, p, rules);
    case 'works':
      return works(cfg, p, rules);
    case 'v2':
      return system2(cfg, p, rules, 'sandbox', '');
    case 'company':
    case 'freeplay':
    case 'demo':
    case 'p-pell':
    case 'p-escape':
    case 'p-tour':
    case 'haul':
    default:
      return system2(cfg, p, rules, 'logistics', key);
  }
}
