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
  /** Ships dock with their target (spending |Δv_rel| of fuel) at closest approach in the capture zone. */
  docking: boolean;
  /** Capture zone radius as a multiple of the target's radius. */
  captureFactor: number;
  /** Minimum capture zone radius, game units (asteroids are tiny). */
  captureMin: number;
  /** A burn from a docked/landed ship starts with up to this much Δv as an instant push (mass driver). 0 = off. */
  launchImpulse: number;
}

export function defaultConfig(): Config {
  return {
    G: 1,
    dt: 1 / 120,
    softening: 0,
    closeEncounterFactor: 4,
    minForceDistance: 1e-6,
    docking: true,
    captureFactor: 4,
    captureMin: 3,
    launchImpulse: 1e9,
  };
}
