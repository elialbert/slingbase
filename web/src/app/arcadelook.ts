// Arcade look: the robot's instrument overlay. Every in-world indicator the
// arcade draws (it has no text) takes its colour, weight, glow and timing from
// here, so the whole overlay can be retuned in one place (and bound to a panel:
// colours are [r, g, b] in 0..1, lil-gui's addColor(obj, key, 1) edits them).
//
// The language:
// - Colour is meaning, one each: SELF (you: your robot, its path, its aim),
//   SAFE (a catch / dock), DANGER (a crash), WARN (too fast to be caught),
//   FUEL (your tank and fuel paid back), CARGO (ore, cargo, lanes, deliveries),
//   DUD (a shot that goes nowhere). Planets keep their own colours.
// - Loudness is a three-tier hierarchy: ACT (what your finger is doing right
//   now) > STATUS (state you should notice) > AMBIENT (the world's standing
//   info). Each tier is a line width and an alpha; ACT and STATUS get a halo
//   (a wider, faint stroke under the line: no shadowBlur).
// - Shapes are crisp geometry: brackets lock onto a catch, an X marks a crash,
//   a diamond marks too fast, ticks mark a gauge's full scale.
// - Two pulses only: PULSE (calm, "live") and ALARM (twice as fast, "act now").

export type RGB = [number, number, number];

export interface Tier {
  /** Line width, CSS px. */
  w: number;
  /** Stroke alpha. */
  a: number;
}

export const ARCADE_LOOK = {
  color: {
    /** You: the piloted robot, its trail, its predicted path and the aim arrow. */
    self: [0.86, 0.94, 1] as RGB,
    /** A safe catch: the dock target, the capture ring that will catch you, a base reeling you in, the dock flash. */
    safe: [0.42, 1, 0.68] as RGB,
    /** A crash: the X on the path, the crash flash, a robot in trouble, asking for more than the tank holds. */
    danger: [1, 0.34, 0.3] as RGB,
    /** Caution: arriving too fast to be caught; fuel getting low. */
    warn: [1, 0.7, 0.28] as RGB,
    /** Fuel: the tank gauge around your robot, slingshot sparks that pay fuel back. */
    fuel: [0.36, 0.78, 1] as RGB,
    /** Cargo and ore: ore-bearing rocks, a robot's load, lanes, delivery lights. */
    cargo: [1, 0.78, 0.35] as RGB,
    /** A shot that only falls back to where it started. */
    dud: [0.6, 0.62, 0.68] as RGB,
  },
  /** ACT tier: the aim arrow, the path while aiming, the path's end marker. */
  act: { w: 2.25, a: 0.95 } as Tier,
  /** STATUS tier: the fuel gauge, the capture ring that will catch you, cargo, trouble. */
  status: { w: 1.5, a: 0.7 } as Tier,
  /** AMBIENT tier: idle capture rings, lanes, delivery lights, the aim's rubber band. */
  ambient: { w: 1, a: 0.2 } as Tier,
  halo: {
    /** Extra width of the halo stroke under ACT/STATUS lines, px. */
    w: 4,
    /** Halo alpha as a fraction of the line's alpha. */
    a: 0.22,
  },
  /** Calm "live" pulse, Hz: the capture ring that will catch you, the dock lock-on, a robot in trouble. */
  pulseHz: 1.2,
  /** Alarm pulse, Hz: asking for more fuel than the tank holds. */
  alarmHz: 2.4,
  path: {
    /** Dot radius while aiming, and while coasting, px. */
    dotAim: 1.6,
    dotCoast: 1.25,
    /** Screen px between dots. */
    gap: 7,
    /** Dot alpha at the path's start while aiming / coasting (fades to a quarter of it at the end). */
    aAim: 0.95,
    aCoast: 0.6,
    /** A dud path's alpha, as a fraction of the above. */
    dud: 0.45,
  },
  marker: {
    /** Half-size of the dock lock-on brackets, px. */
    lock: 7,
    /** The lock-on brackets close in from this many px further out, once a pulse. */
    lockIn: 9,
    /** Half-size of the crash X, px. */
    crash: 6,
    /** Half-size of the too-fast diamond, px. */
    warn: 6,
    /** Radius of the dud's small ring, px. */
    dud: 4,
    /** Slingshot spark half-size, px: base, plus this much more at a full payback. */
    spark: 3.5,
    sparkGain: 3.5,
    /** Alpha of the dashed ghost of the body you'll dock with, where it will be then. */
    ghostA: 0.4,
  },
  fuel: {
    /** Gauge radius at a full tank, CSS px (radius ∝ √fuel: its area is the fuel). */
    px: 24,
    /** Gauge line alpha (× STATUS) when not aiming: standing info, so quieter. */
    idleK: 0.75,
    /** Fill alpha inside the gauge. */
    fillA: 0.07,
    /** Below this fraction of a tank the gauge turns WARN, and toward DANGER as it nears empty. */
    low: 0.4,
    empty: 0.1,
    /** Alpha of the four full-scale ticks at the gauge's full radius. */
    tickA: 0.35,
  },
  capture: {
    /** Idle capture ring alpha around a base, and around a rock. */
    baseA: 0.16,
    rockA: 0.08,
    /** Fill alpha inside the capture ring that will catch you. */
    hotFillA: 0.035,
  },
  lane: {
    /** Lane alpha with no robot waiting on it, and while one flies it. */
    aMin: 0.05,
    aMax: 0.4,
    /** Lane width: base, plus this much more while flown. */
    w: 1,
    wGain: 0.6,
  },
  ore: {
    /** Glow alpha around a rock at full ore (it twinkles below this). */
    glowA: 0.13,
  },
  /**
   * Miss tethers: a SELF line from a dot on the path (the closest approach) to a dashed SELF ghost
   * of the body where it will be then, inside an AMBIENT ghost of its capture ring. Never SAFE: a
   * miss must not look like a catch. The line and dot go from AMBIENT alpha (a miss at the tether's
   * reach) up to STATUS alpha (grazing the ring).
   */
  tether: {
    /** Radius of the dot on the path, px. */
    dot: 2,
    /** Tether line width, px. */
    w: 1,
    /** Alpha of the body's dashed ghost. */
    ghostA: 0.4,
    /** Alpha of the capture ring's ghost, × AMBIENT. */
    ringK: 1,
    /** Dash and gap of both ghosts, px. */
    dash: [3, 4] as [number, number],
    /** Everything × this while coasting (standing info) rather than aiming. */
    coastK: 0.6,
  },
  /**
   * The shift view while aiming (docs/core-loop.md, Part 1.5; shift.ts): time is colour, as light
   * from the future redshifted by how far ahead it is. One ramp from now (white-hot, a little blue)
   * through warm white, amber, orange and red to the far future (a deep, dim red, nearly the
   * background: never DANGER's bright red) colours
   * every rail body's streak, the robot's ribbon, its path dots and the ghosts in the ribbon. No
   * halos, no shadowBlur: streaks are thin and faint so the crash X (ACT, full brightness), the fuel
   * disc and the robot still stand out.
   */
  shift: {
    /** The ramp: [position 0..1, colour]. It reddens (less blue, then less green) and darkens all the way: no green, no violet. */
    stops: [
      [0, [0.92, 0.95, 1]], // white-hot, a blue cast
      [0.15, [1, 0.9, 0.78]], // warm white
      [0.35, [0.98, 0.68, 0.3]], // amber
      [0.55, [0.9, 0.4, 0.12]], // orange
      [0.8, [0.68, 0.12, 0.06]], // red
      [1, [0.3, 0.02, 0.015]], // deep, dim red
    ] as [number, RGB][],
    /** Real seconds to ease into the view on aim start, and out on release. */
    easeSec: 0.2,
    /** Orbit futures, lanes and idle capture rings are dimmed to (1 − this) in the view. */
    dim: 0.8,
    /** Streak width and alpha: planets and the moon, and rocks. */
    planetW: 1.4,
    planetA: 0.6,
    rockW: 0.8,
    rockA: 0.22,
    /** Alpha at the far end of the ramp, × the above (the near end is ×1). */
    farK: 0.55,
    /** Most screen px between a polyline streak's points (the moon's, and any in a followed frame). */
    segPx: 6,
    /** 'near' streaks: a piece runs this many screen px (plus the meeting's width) either side of the crossing, and rocks draw at this alpha. */
    nearPx: 34,
    /** A crossing body's streak runs from where it is now to its ghost (true), or only around the ghost. */
    fromNow: true,
    /** How far a crossing body's present disc is dimmed toward the background: it is in the past of the meeting. */
    pastDim: 0.6,
    /** A body counts as crossing the path when it passes within this many screen px of the meeting's width, at the moment the robot is there. */
    nearReachPx: 70,
    /** The body's ghost at a crossing: its disc in its own colour at this alpha, ringed in the colour of that moment. */
    crossA: 0.55,
    crossRingA: 0,
    /** How strongly the view draws for a selected robot in flight (aiming is 1). */
    coastK: 0.75,
    nearRockA: 0.5,
    /** Ribbon fill alpha. */
    ribbonA: 0.09,
    /** Path dot alpha in the view (× the dot's own fade). */
    dotA: 0.95,
    /** Ghost: the body's dashed disc alpha, its capture ring alpha, and the dash. */
    ghostA: 0.8,
    ghostRingA: 0.4,
    ghostDash: [3, 4] as [number, number],
  },
  /** The draft editor (draft.ts): the later burn's handle, the body meant to catch you, and the numbers. */
  draft: {
    /** Handle radius, and its ring while it is the one being edited, px. */
    node: 7,
    nodeOn: 12,
    /** Alpha of the path as it would be without the later burn. */
    baseA: 0.3,
    /** Gap from a chosen body's drawn edge to its brackets, px; and the same marks' strength on bodies not chosen yet. */
    targetGap: 7,
    offerK: 1.6,
    /** Number size, px. */
    text: 13,
    /** Half-size of the reserve notches on the fuel gauge, px. */
    notch: 3,
  },
  /** Arcade: delivery lights around a planet at most (one per cargo load); at this many the planet is lit. */
  lightsMax: 12,
  build: {
    /** The build ring's gap outside the base's drawn edge, px. */
    gap: 7,
    /** Alpha of the build ring's empty track (× AMBIENT). */
    trackK: 2,
  },
  /** Seconds an effect flash (crash, dock, launch, fuel spark) lasts. */
  fxSec: 1.2,
};

export type ArcadeLook = typeof ARCADE_LOOK;
