// Every app-side constant, in one object the tuning panel edits and the URL
// can carry (?t=<json>). Engine constants live in Config, rules in Rules,
// scenario layout in ScenarioParams; all four are serialised together.

import { defaultConfig, type Config } from '../sim/config';
import { defaultRules, type Rules } from '../game/rules';
import { defaultParams, type ScenarioParams } from '../game/scenarios';

export interface Tuning {
  // Burn gesture (handoff: dead zone 14 pt, |Δv| = maxDv·u^1.6, u = (len−14)/200).
  thrustStyle: 'slingshot' | 'direct';
  deadZone: number;
  fullScale: number;
  exponent: number;
  maxDv: number;
  /** finite = constant-thrust burn at `accel`; impulse = instant (Phase 1). */
  burnMode: 'finite' | 'impulse';
  /** Thrust cap, u/s² (the ship's "20 g"). 10 → a 10 u/s burn takes 1 s. */
  accel: number;
  /** Time scale while aiming (1 = keep running, 0 = pause). */
  aimTimeScale: number;

  // Prediction.
  /** Above horizonSec: look ahead up to this far (s) when the robot's orbit round the star is long
   *  (0.6 of its period), so a shot to the outer system shows its catch. 0 = always horizonSec. */
  horizonMaxSec: number;
  /** Stop a robot's predicted path where it docks or crashes, so a long horizon costs nothing on short trips. */
  stopAtDock: boolean;
  horizonSec: number;
  sampleEvery: number;
  /** Lead (real seconds) between release and the burn when running. */
  leadSec: number;
  /** Real ms per frame the previews may spend extending (a new long one fills in over a few frames). */
  predictBudgetMs: number;
  /** The same while aiming: the clock usually stands still then, so the aim path can have most of the frame. */
  aimBudgetMs: number;
  /** Real ms per frame for robot plans (Rules.planLatency); one not done by its step is finished there, a hitch. */
  planBudgetMs: number;
  showFutures: boolean;
  futureSec: number;

  // Visuals.
  minPlanetPx: number;
  minMoonPx: number;
  starGlow: number;
  trailScale: number;
  pullZones: boolean;
  captureZones: boolean;
  labels: boolean;
  frameEase: number;
  starfield: number;

  // Time.
  maxStepsPerFrame: number;
  rewindSpeed: number;

  /** Contextual next-step hints. */
  coach: boolean;
  /** Show the ⌖ Correct course assist (Newton burn onto the target). */
  assist: boolean;

  // Sound.
  sound: boolean;
  volume: number;
}

export function defaultTuning(): Tuning {
  return {
    thrustStyle: 'slingshot',
    deadZone: 14,
    fullScale: 200,
    exponent: 1.6,
    maxDv: 24,
    burnMode: 'finite',
    accel: 10,
    aimTimeScale: 1,
    horizonSec: 60,
    stopAtDock: false,
    horizonMaxSec: 0,
    sampleEvery: 4,
    leadSec: 0.08,
    predictBudgetMs: 6,
    aimBudgetMs: 12,
    planBudgetMs: 3,
    showFutures: true,
    futureSec: 30,
    minPlanetPx: 5,
    minMoonPx: 3,
    starGlow: 1,
    trailScale: 1,
    pullZones: true,
    captureZones: true,
    labels: true,
    frameEase: 0.7,
    starfield: 1,
    maxStepsPerFrame: 256,
    rewindSpeed: 4,
    coach: true,
    assist: true,
    sound: true,
    volume: 0.5,
  };
}

export interface Settings {
  scenario: string;
  tuning: Tuning;
  config: Config;
  rules: Rules;
  params: ScenarioParams;
  /** The page's app-side knobs (arcadetuning.ts). */
  arcade?: ArcadeApp;
}

/** Arcade's app-side knobs; the defaults are ARCADE_APP in arcadetuning.ts. */
export interface ArcadeApp {
  respawnDelay: number;
  strandedDelay: number;
  emptyFuel: number;
  lostExtents: number;
  cancelPx: number;
  zoomTimePow: number;
  zoomTimeMax: number;
  zoomTimeEase: number;
  /** The frame-time overlay (perfhud.ts) in the corner. */
  perf: boolean;
  // Aim help (docs/core-loop.md, Part 1).
  tether: boolean;
  tetherReach: number;
  tetherMax: number;
  snap: boolean;
  snapPx: number;
  snapHoldPx: number;
  snapIters: number;
  // The shift view (docs/core-loop.md, Part 1.5).
  shift: boolean;
  shiftBands: number;
  shiftMaxSec: number;
  ribbonPx: number;
  ghostMax: number;
  dockGhost: boolean;
  coastRibbonDv: number;
  streaks: 'near' | 'all';
  tetherCoastReach: number;
  tapFirst: boolean;
  verdicts: 'always' | 'late' | 'never';
  verdictSec: number;
}

export function defaultSettings(): Settings {
  return { scenario: 'haul', tuning: defaultTuning(), config: defaultConfig(), rules: defaultRules(), params: defaultParams() };
}

/** The sections a Settings serialises, with their short URL keys. */
const SECTIONS = [['tuning', 't'], ['config', 'c'], ['rules', 'r'], ['params', 'p'], ['arcade', 'a']] as const;

/**
 * Only values that differ from `base` go into the URL (`base` is the page's own defaults: main's
 * or arcade's). The scenario is left out when it is the base's; nothing changed gives ''.
 */
export function encodeSettings(s: Settings, base: Settings = defaultSettings()): string {
  const diff = (a: Record<string, unknown>, b: Record<string, unknown> | undefined) => {
    const o: Record<string, unknown> = {};
    for (const k of Object.keys(a)) if (a[k] !== b?.[k] && !(typeof a[k] === 'number' && !Number.isFinite(a[k] as number))) o[k] = a[k];
    return o;
  };
  const out: Record<string, unknown> = {};
  if (s.scenario !== base.scenario) out.s = s.scenario;
  for (const [sec, key] of SECTIONS) {
    const v = s[sec];
    if (!v) continue;
    const d = diff(v as never, base[sec] as never);
    if (Object.keys(d).length) out[key] = d;
  }
  return Object.keys(out).length ? encodeURIComponent(JSON.stringify(out)) : '';
}

/** The inverse of encodeSettings: `base` (default: main's defaults) with the URL's changes on top. */
export function decodeSettings(q: string | null, base: () => Settings = defaultSettings): Settings {
  const s = base();
  if (!q) return s;
  try {
    const o = JSON.parse(decodeURIComponent(q));
    if (typeof o.s === 'string') s.scenario = o.s;
    for (const [sec, key] of SECTIONS) {
      const v = s[sec];
      if (v && o[key] && typeof o[key] === 'object') Object.assign(v, o[key]);
    }
  } catch { /* ignore a bad preset */ }
  return s;
}

/** Drag length (CSS px) → fraction 0…1 of maxDv. */
export function thrustCurve(t: Tuning, len: number): number {
  if (!(len > t.deadZone)) return 0;
  const u = Math.min((len - t.deadZone) / t.fullScale, 1);
  return Math.pow(u, t.exponent);
}
