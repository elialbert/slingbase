// Arcade's defaults: main's settings with the arcade overrides on top, plus
// the arcade page's own knobs. The arcade panel and its URL (?p=) are
// relative to these, so an untouched arcade link stays bare.

import { arcadeConfig, arcadeRules } from '../game/scenarios';
import { defaultSettings, type ArcadeApp, type LabSettings, type Settings } from './tuning';

/** Arcade knobs (app side). Engine and rules knobs are arcadeConfig / arcadeRules in scenarios.ts. */
export const ARCADE_APP: Readonly<ArcadeApp> = {
  /** Real seconds after a crash before the wreck fades. */
  respawnDelay: 1.2,
  /** Real seconds (clock running) a robot may sit stuck, or drift empty with no catch ahead, before it is written off. */
  strandedDelay: 3,
  /** A tank holding less than this (Δv) counts as empty. */
  emptyFuel: 0.25,
  /** A free robot further than this many system extents from the star is lost. */
  lostExtents: 3,
  /** Let go within this many px of the robot (about its fuel disc) to cancel the aim. */
  cancelPx: 28,
  /**
   * The clock runs faster zoomed out: rate = (view radius / start view radius)^zoomTimePow, from 1×
   * up to zoomTimeMax. Outer trips take a minute or more of game time; seen whole, they pass in ~30 s.
   */
  zoomTimePow: 0.6,
  zoomTimeMax: 2.5,
  /** Real seconds for the clock rate to settle (63%) on a new zoom's, so a pinch doesn't jerk it. */
  zoomTimeEase: 0.2,
  /** The frame-time overlay (docs/performance-plan.md): sim, prediction and draw ms per frame. `?perf` turns it on too. */
  perf: false,
  /** Miss tethers: mark the nearest misses on the aim's path (and the coasting robot's), each joined to where the body will be then. */
  tether: true,
  /** Show a miss within this many capture radii of the body. */
  tetherReach: 6,
  /** Most tethers at once. */
  tetherMax: 2,
  /** Release snap: a finger that pauses near a catch takes it (the aim becomes the catching burn; a release commits it). Off: the shift view guides instead. */
  snap: false,
  /** The finger must be within this many px of the catching burn's point on screen for the aim to snap to it. */
  snapPx: 14,
  /** A snap lets go once the finger is more than this many px from that point (more than snapPx, so it doesn't chatter). */
  snapHoldPx: 22,
  /** Newton steps the snap solver tries (each one is a full prediction). */
  snapIters: 3,
  /** The shift view while aiming: every rail body's future as a streak, the robot's path as a widening ribbon, ghosts in it, all coloured by time. */
  shift: true,
  /** Time bands the ramp is drawn in (one stroke per band for all the streaks). */
  shiftBands: 16,
  /** Longest look ahead for the streaks and the ramp's far end, game seconds. */
  shiftMaxSec: 100,
  /** The ribbon's side paths: the finger moved this many px either way across the drag. */
  ribbonPx: 6,
  /** Most ghosts in the ribbon at once (nearest first). */
  ghostMax: 0,
  /** While aiming, also ghost the body the path will dock with, at the catch point (a hint that it is a catch). */
  dockGhost: false,
  /** A selected robot in flight shows the ribbon too: the span of a nudge of this much Δv either way across its motion. 0: no ribbon in flight. */
  coastRibbonDv: 0.6,
  /** Streaks: 'near' draws each body's future only around where the robot's path crosses its orbit; 'all', the whole of it. */
  streaks: 'near',
  /** While coasting, a miss tether shows only within this many capture radii (tetherReach while aiming), and not at all on a path that docks. */
  tetherCoastReach: 2.5,
  /** A robot must be tapped (selected) before a drag on it aims; a drag on an unselected robot pans. Off: any robot can be grabbed. */
  tapFirst: true,
  /** When path-end verdicts show: 'always' (Part 1), 'late' (coasting, within verdictSec; while aiming only the crash X), 'never'. */
  verdicts: 'late',
  /** 'late': a verdict shows once its event is within this many game seconds. */
  verdictSec: 6,
};

/** The arcade as it was before the route experiments: every experiment switch off. */
export const LEGACY_LAB: Readonly<LabSettings> = {
  preset: 'legacy', editor: 'release', nodes: 0, oneShip: false, retry: false, rewind: false, numbers: false, fastCoast: 0, lightWorth: 0,
};

export function arcadeSettings(): Settings {
  const s = defaultSettings();
  s.scenario = 'arcade';
  s.config = arcadeConfig(s.config);
  s.rules = arcadeRules(s.rules);
  s.arcade = { ...ARCADE_APP };
  s.lab = { ...LEGACY_LAB };
  Object.assign(s.tuning, {
    aimTimeScale: 0.15, // time runs slow while aiming (0: it stops)
    maxDv: 30,
    accel: 40,
    horizonSec: 36, // inner trips take up to ~30 s...
    horizonMaxSec: 100, // ...outer ones over a minute: look further ahead on long orbits
    stopAtDock: true, // and stop at the catch, so a long look costs nothing on a short trip
    futureSec: 20,
    labels: false,
    coach: false,
    assist: false,
    pullZones: false,
    captureZones: true,
    minPlanetPx: 6,
    minMoonPx: 4,
  });
  s.rules.buildTime = 3; // a new robot builds for 3 game seconds (a ring fills round the base), then appears
  s.rules.accel = s.tuning.accel; // App.load copies it too; set here so the defaults compare equal
  return s;
}
