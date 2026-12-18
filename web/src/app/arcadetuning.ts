// Arcade's defaults: main's settings with the arcade overrides on top, plus
// the arcade page's own knobs. The arcade panel and its URL (?p=) are
// relative to these, so an untouched arcade link stays bare.

import { arcadeConfig, arcadeRules } from '../game/scenarios';
import { defaultSettings, type ArcadeApp, type Settings } from './tuning';

/** Arcade knobs (app side). Engine and rules knobs are arcadeConfig / arcadeRules in scenarios.ts. */
export const ARCADE_APP: Readonly<ArcadeApp> = {
  /** Real seconds after a crash before the wreck fades and a new robot appears. */
  respawnDelay: 1.2,
  /** Real seconds a replacement robot takes to build at the base (a ring fills around it), then it appears. */
  buildDelay: 3,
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
};

export function arcadeSettings(): Settings {
  const s = defaultSettings();
  s.scenario = 'arcade';
  s.config = arcadeConfig(s.config);
  s.rules = arcadeRules(s.rules);
  s.arcade = { ...ARCADE_APP };
  Object.assign(s.tuning, {
    aimTimeScale: 0, // time stops while aiming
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
  s.rules.accel = s.tuning.accel; // App.load copies it too; set here so the defaults compare equal
  return s;
}
