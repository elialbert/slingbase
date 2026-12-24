/** Engine tuning. All engine constants live here (mirrors SlingCore Config + web experiments). */
export interface Config {
  /** Gravitational constant; with G = 1 a body's mass is its GM. */
  G: number;
  /** Fixed timestep, game seconds. 1/120 like iOS. Never varied with frame rate. */
  dt: number;
  /** Plummer softening length; 0 = exact Newtonian. */
  softening: number;
  /** Close-encounter zone as a multiple of a massive body's radius (events only). */
  closeEncounterFactor: number;
  /** Guards the force law against division by zero; far below any radius. */
  minForceDistance: number;
  /** Bodies lighter than this pull on nothing (0 = all pull). Skipping the belt's rocks makes each
   *  ship step cheaper, but ships no longer feel them: a design choice, so it is off by default. */
  minPullMass: number;
  /** Ships whose path crosses their target's capture zone brake against it (finite thrust, paid in fuel) and dock. */
  docking: boolean;
  /** Arcade: a free ship targets whichever capture zone it is inside (the smallest, if nested; never a
   *  pinned body), so docking needs no target. The engine owns `target` while this is on, except
   *  for a target set with `lock` (the autopilot's), which stays until the ship docks. */
  autoDock: boolean;
  /** Capture zone radius as a multiple of the target's radius. */
  captureFactor: number;
  /** Minimum capture zone radius, game units (asteroids are tiny). */
  captureMin: number;
  /** Fastest arrival a ship may dock from, as speed beyond what the target's own gravity adds
   *  (√(v² − v_esc²) at the ship's distance), u/s. Heavier targets accept faster raw arrivals. */
  dockSpeed: number;
  /**
   * A rock's ring grows as the ship slows: by this fraction of its radius for a ship at rest beside
   * it, shrinking evenly to nothing at `slowCatchSpeed` (relative speed, u/s). A ship inside the
   * grown ring that would pass outside the plain one turns onto the rock, paid from its tank.
   * Bases are not affected. 0 = off.
   */
  slowCatch: number;
  slowCatchSpeed: number;
  /** Docking brake thrust, u/s². The brake starts just early enough to stop at the target. */
  dockAccel: number;
  /** Relative speed at which a braking ship latches on, u/s. */
  dockSettle: number;
  /** A ship touching its target's surface slower than this lands (docks) instead of crashing, u/s. */
  landSpeed: number;
  /** A burn from a ship docked at a base starts with up to this much Δv as an instant push (the base's
   *  mass driver). From anywhere else it burns at its thrust. 0 = off. */
  launchImpulse: number;
  /** Arcade: a mass-driver launch also pays the climb out of the host's gravity for free, so the
   *  launch's Δv (and its fuel) is the speed the ship keeps once clear of the host. Heavy planets
   *  then cost no more to leave than light ones. */
  launchEscape: boolean;
  /** A base's launcher gives this much speed (u/s) for nothing: a launch burn's Δv is then the speed it
   *  leaves the pad with, and the tank pays only what is over this. Takes launchEscape's place. 0 = off. */
  launchFree: number;
  /** At a base: fastest arrival (beyond the target's escape speed) its catcher can take, u/s. */
  baseDockSpeed: number;
  /** At a base: the catcher's pull, u/s². It brakes the ship for free (no fuel) while baseBrakeFree is on. */
  baseCatchAccel: number;
  /**
   * Whether a base's catcher brakes arrivals for free. Off: every landing is paid from the ship's
   * tank, at a base as at a rock, and a gentle touchdown (landSpeed) pays its last speed too, so
   * no arrival is free. Separate from `base` and launchEscape: a base can keep its launch driver.
   */
  baseBrakeFree: boolean;
}

export function defaultConfig(): Config {
  return {
    G: 1,
    dt: 1 / 120,
    softening: 0,
    closeEncounterFactor: 4,
    minForceDistance: 1e-6,
    minPullMass: 0,
    docking: true,
    autoDock: false,
    captureFactor: 4,
    captureMin: 3,
    dockSpeed: 8,
    slowCatch: 0,
    slowCatchSpeed: 20,
    dockAccel: 10,
    dockSettle: 0.3,
    landSpeed: 1.5,
    launchImpulse: 1e9,
    launchEscape: false,
    launchFree: 0,
    baseDockSpeed: 20,
    baseCatchAccel: 20,
    baseBrakeFree: true,
  };
}
