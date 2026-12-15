// Scenario presets. Each builds an engine World, a GameState and the looks
// (names, colours, trails). Setup code may use trig and a seeded PRNG; the
// step never does.

import { defaultConfig, type Config } from '../sim/config';
import { circular, elliptical, trueFromMean } from '../sim/kepler';
import { AttachMode, Kind, makeMassive, makeRock, makeShip, World, type Body } from '../sim/world';
import { newShipState, robotName, type GameState, type Puzzle, type Route, type Rules } from './rules';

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
  mode: 'sandbox' | 'logistics';
}

export interface ScenarioParams {
  /** System v2 tuning (exposed in the panel). */
  planetScale: number;
  beltCount: number;
  trojanCount: number;
  startStock: number;
  goalOre: number;
  goalTime: number;
}

export function defaultParams(): ScenarioParams {
  return { planetScale: 1, beltCount: 180, trojanCount: 24, startStock: 30, goalOre: 60, goalTime: 0 };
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
  return { stock: 0, delivered: 0, depots: [], deposits: [], ships: [], routes: [], nextRouteId: 1, nextShipId: 100, fuelBought: 0, goal: null, doneStep: -1, puzzle: null, visited: [], fuel0: 0, score: 0, notes: [] };
}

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
    // Logistics: one robot parked at the Tide depot.
    const puzzle = PUZZLES[level];
    if (!puzzle) game.depots.push(3);
    game.stock = p.startStock;
    const ang = 0.8, dist = 1.1 * k * 1.6;
    const ox = Math.cos(ang) * dist, oy = Math.sin(ang) * dist;
    const ship = makeShip(100, tide.x + ox, tide.y + oy, tide.vx, tide.vy, 0.2, rules.tank);
    ship.attach = { host: 3, mode: AttachMode.Dock, step: 0, ox, oy };
    bodies.push(ship);
    game.ships.push(newShipState(100, robotName(0)));
    game.nextShipId = 101;
    startExtent = 230;
    if (puzzle) {
      game.stock = 0;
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
      game.stock = 20;
      hint = 'A running company: robots fly taught routes on autopilot. Speed time up and watch — or build more.';
    } else if (level === 'haul') {
      game.goal = { ore: p.goalOre, time: p.goalTime };
      hint = 'Fly to the Moon or a trojan, mine, bring the ore home to Tide.';
    } else if (level === 'company') {
      game.goal = { ore: 1000, time: 3600 };
      game.stock = Math.max(p.startStock, 60);
      hint = 'Deliver 1000 ore within an hour. Teach routes; build robots.';
    } else {
      hint = '';
    }
  }
  void M;
  withBases(bodies);
  return { world: new World(bodies, cfg), game, looks, extent: 1150, startExtent, focus, hint, mode };
}

/** Routes learned by scripts/loop.ts (DUMP=1 npx tsx scripts/loop.ts <trojan>). */
const DEMO_ROUTES: Omit<Route, 'flown' | 'skipped'>[] = [
  { id: 1, from: 3, to: 1001, phase: 1.1273363773191967, legs: [{ at: 0, pro: 9.000000000000002, rad: 0 }, { at: 2311, pro: -0.5477539263051289, rad: -0.026593981955925924 }], flight: 6601, dv: 15.391955660411128, pad: { ang: -2.0674541202285472, r: 1.76 } },
  { id: 2, from: 1001, to: 3, phase: 2.668329504211083, legs: [{ at: 0, pro: -3.999999999999999, rad: 0 }], flight: 4768, dv: 11.439005911112943, pad: { ang: -0.4042948417423351, r: 0.6631197181585978 } },
  { id: 3, from: 3, to: 1003, phase: 1.6175928217885147, legs: [{ at: 0, pro: 8, rad: 0 }, { at: 1303, pro: 1.456907944336523, rad: -2.1658218615035914 }], flight: 3681, dv: 16.421869224729193, pad: { ang: -1.3715766282685058, r: 1.76 } },
  { id: 4, from: 1003, to: 3, phase: 2.8021754378068593, legs: [{ at: 0, pro: -4.000000000000002, rad: 0 }], flight: 4724, dv: 11.443441975517331, pad: { ang: 1.748114289831184, r: 0.06311300494217333 } },
];

/** Daily-puzzle levels (vision §8): same system, one robot at Tide, a fixed tank, no depots. */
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
