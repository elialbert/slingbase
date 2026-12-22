// The route experiments (docs/web-gameplay-build-plan.md): named, read-only
// starting points for the settings, one per stage. Applying one is an explicit
// restart (the panel, or a link); after that the settings are edited freely
// and nothing here is applied again. A link is written relative to the preset
// it names, so a preset plus overrides survives saving and reopening.

import { arcadeSettings } from './arcadetuning';
import type { Experiment, Settings } from './tuning';

export const EXPERIMENTS: readonly Experiment[] = ['legacy', 'draft', 'sortie', 'node', 'risk', 'lanes'];

/** What each preset is for, as the panel shows it. */
export const EXPERIMENT_LABELS: Record<Experiment, string> = {
  legacy: 'arcade (as before)',
  draft: '1 draft editor',
  sortie: '2 one tank, home to home',
  node: '3 one future burn',
  risk: '4 bank or continue',
  lanes: '5 better lanes, small fleet',
};

export const isExperiment = (x: unknown): x is Experiment => EXPERIMENTS.includes(x as Experiment);

/** A fresh copy of a preset's settings; an unknown name is the arcade. Each stage adds to the one before. */
export function experimentSettings(name?: string): Settings {
  const s = arcadeSettings();
  if (!isExperiment(name) || name === 'legacy') return s;
  const X = s.lab!, A = s.arcade!, R = s.rules, C = s.config;

  // Stage 1: the compact lab, one robot, the draft editor. Fuel and catches as in the arcade.
  X.preset = name;
  X.editor = 'draft';
  X.oneShip = true;
  X.numbers = true;
  X.fastCoast = 4;
  X.lightWorth = 10;
  s.scenario = 'lab';
  R.lanes = false;
  R.buildEvery = 0;
  R.maxShips = 1;
  // Clear verdicts and the intended target's tether instead of the shift view (still a panel switch).
  A.shift = false;
  A.verdicts = 'always';
  A.snap = false;
  s.tuning.horizonSec = 60;
  s.tuning.horizonMaxSec = 100;
  if (name === 'draft') return s;

  // Stage 2: one tank for the whole trip. Every landing is paid, and only a chosen body catches.
  R.tank = 40;
  R.sortie = true;
  R.grazeFuel = 0;
  C.baseBrakeFree = false;
  C.autoDock = false;
  if (name === 'sortie') return s;

  // Stage 3: one future burn.
  X.nodes = 1;
  if (name === 'node') return s;

  // Stage 4: quick retries from the last departure.
  X.retry = true;
  if (name === 'risk') return s;

  // Stage 5: the same geometry with a small fleet flying the best lanes.
  X.retry = false;
  X.oneShip = false;
  R.lanes = true;
  R.buildEvery = 10;
  R.maxShips = 4;
  R.laneAlternatives = 3;
  R.fuelLoads = true;
  // Robots steer for themselves and so spend more than a taught trip: measured rich loops need 40-44.
  // The bay is sized to that: 10 ore beside a full tank, 15 beside the near loop's 39, 20 from 30 down.
  R.tank = 50;
  R.bayUnits = 35;
  // Measured over 15 min on the rich loop: a robot allowed 6 Δv of launch nudge finds only loops it can't
  // afford; held to 3 the fleet brings home 394 worth (the near loop: 145).
  R.launchAdjust = 3;
  // Measured: 3,400 slices for the near loop and 20,000 for the rich one, 0.1 ms each on a desktop (1.5 at most):
  // 7 and 42 s of play, and no step held up. Most are done ahead, in what each frame has to spare.
  R.loopSlices = 4;
  s.tuning.planBudgetMs = 7;
  s.params.nearOre = 200;
  s.params.richOre = 200;
  return s;
}

/** Scenarios the page can show; anything else in a link falls back to the preset's own. */
export const PAGE_SCENARIOS = ['arcade', 'lab'];
