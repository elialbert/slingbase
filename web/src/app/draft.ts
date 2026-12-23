// The draft editor's pure half (docs/web-gameplay-build-plan.md, stages 1
// and 3): a player's plan being drawn up while the clock stands still. A burn
// now, at most one burn later, and the body meant to catch the robot. Burns
// are world vectors, times are whole steps after the frozen one; everything on
// screen is worked out from these, so panning or zooming can't change a plan.
// No canvas, no DOM, no session: app.ts owns the live draft.

import type { CourseInput } from '../game/course';
import type { SimEvent } from '../sim/world';
import { thrustCurve, type Tuning } from './tuning';

export interface Vec { x: number; y: number }

/** A burn as world Δv. */
export type Burn = Vec;

export interface DraftNode extends Burn {
  /** Steps after the draft's base step. */
  at: number;
}

export interface Draft {
  ship: number;
  /** The step the clock is frozen at: where the first burn goes. */
  baseStep: number;
  /** Session.revision when it was opened: a rewound or restored session drops it. */
  revision: number;
  /** Bumped by every change; a forecast belongs to one version. */
  version: number;
  burn: Burn;
  /** Steps until a burn already running is over: the first burn starts then, not on top of it. */
  wait: number;
  node: DraftNode | null;
  /** Which of the two a drag edits. */
  sel: 'burn' | 'node';
  /** The body meant to catch the robot, or -1: fly past everything. */
  target: number;
  /** The clock was paused before editing. */
  wasPaused: boolean;
  /** It replaces a course still being flown (so an empty draft is a change too). */
  hadCourse: boolean;
  /** The target when it was opened. */
  target0: number;
  /** Trips by time (tripdesk.ts): the docked robot rides round to face this way (world angle) before it goes. */
  pad?: number;
  /** ...and the fuel it leaves home with (0 or unset: as it is). */
  load?: number;
}

// ---- a drag as a burn

/** Screen y runs down; pulling back like a slingshot points the burn the other way. */
const sign = (t: Tuning) => (t.thrustStyle === 'slingshot' ? -1 : 1);

/** The burn for a drag of (x, y) CSS px. */
export function dragBurn(t: Tuning, d: Vec): Burn {
  const len = Math.hypot(d.x, d.y), f = thrustCurve(t, len);
  if (!(f > 0)) return { x: 0, y: 0 };
  const k = (sign(t) * t.maxDv * f) / len;
  return { x: d.x * k, y: -d.y * k };
}

/** The drag that makes a burn: dragBurn inverted. A burn over the maximum is a full drag; none is no drag. */
export function burnDrag(t: Tuning, b: Burn): Vec {
  const dv = Math.hypot(b.x, b.y);
  if (!(dv > 0)) return { x: 0, y: 0 };
  const len = t.deadZone + t.fullScale * Math.pow(Math.min(1, dv / t.maxDv), 1 / t.exponent);
  const k = (sign(t) * len) / dv;
  return { x: b.x * k, y: -b.y * k };
}

/**
 * One finger's adjustment of a burn. The drag is virtual: it starts at the drag that would have made
 * the burn and adds the finger's movement, so a finger put down anywhere carries on from the burn
 * as it was, and the drag may run past the screen's edge where the finger can't. It is held to a full
 * drag's length, so pulling back from the maximum answers at once.
 */
export class BurnDrag {
  private d: Vec;
  constructor(private t: Tuning, readonly from: Burn) { this.d = burnDrag(t, from); }
  move(dx: number, dy: number): Burn {
    this.d.x += dx; this.d.y += dy;
    const len = Math.hypot(this.d.x, this.d.y), max = this.t.deadZone + this.t.fullScale;
    if (len > max) { this.d.x *= max / len; this.d.y *= max / len; }
    return dragBurn(this.t, this.d);
  }
}

// ---- a draft as inputs

const burnInput = (t: Tuning, ship: number, step: number, b: Burn): CourseInput | null => {
  const dv = Math.hypot(b.x, b.y);
  if (!(dv > 0)) return null;
  if (t.burnMode === 'impulse') return { kind: 'impulse', ship, step, dvx: b.x, dvy: b.y };
  return { kind: 'burn', ship, step, dx: b.x / dv, dy: b.y / dv, dv, accel: t.accel };
};

/** The course a draft stands for: its target, then its burns. With `node` false, only up to the first burn. */
export function draftInputs(t: Tuning, d: Draft, node = true): CourseInput[] {
  const out: CourseInput[] = [{ kind: 'target', ship: d.ship, step: d.baseStep, target: d.target, lock: d.target >= 0 }];
  const b = burnInput(t, d.ship, d.baseStep + d.wait, d.burn);
  if (b && d.pad !== undefined) out.push({ kind: 'pad', ship: d.ship, step: b.step, ang: d.pad });
  if (b) out.push(b);
  const n = node && d.node ? burnInput(t, d.ship, d.baseStep + d.node.at, d.node) : null;
  if (n) out.push(n);
  return out;
}

/** Whole steps a burn of `dv` takes, with one over so the next can't touch it. */
export const burnSteps = (dv: number, accel: number): number => (dv > 0 ? Math.ceil((dv / accel) * 120 - 1e-9) + 1 : 0);

/** Holds the later burn clear of the first: a first burn that grew into it pushes it on, by a moment at most. */
export function keepApart(t: Tuning, d: Draft) {
  if (!d.node) return;
  const first = t.burnMode === 'impulse' ? 1 : burnSteps(Math.hypot(d.burn.x, d.burn.y), t.accel);
  d.node.at = Math.max(1, d.wait + first, Math.round(d.node.at));
}

/** Whether launching would do anything. `docked`: the robot sits on a body, where a target alone changes nothing. */
export function draftMoves(d: Draft, docked: boolean): boolean {
  const some = (b: Burn | null) => !!b && Math.hypot(b.x, b.y) > 0;
  return some(d.burn) || some(d.node) || d.hadCourse || (!docked && d.target !== d.target0);
}

export type Flaw =
  /** The burn now would run into one still running. */
  | 'busy'
  /** The later burn would start while another is running. */
  | 'overlap'
  /** The robot docks, crashes or is out of sight before the later burn. */
  | 'unreached';

/**
 * What stops a draft being flown as drawn, from its own forecast's events: burns may not overlap,
 * and the later one must come before the path ends. `burning`: a burn is running on the robot at the
 * base step. `head`: the last step forecast.
 */
export function draftFlaw(d: Draft, events: readonly SimEvent[], burning: boolean, head: number): Flaw | null {
  if (burning && d.wait <= 0 && Math.hypot(d.burn.x, d.burn.y) > 0) return 'busy';
  // A later burn of nothing never fires, so nothing can be wrong with it.
  if (!d.node || !(Math.hypot(d.node.x, d.node.y) > 0)) return null;
  const at = d.baseStep + d.node.at;
  if (d.node.at <= 0 || at >= head) return 'unreached';
  let on = burning;
  for (const e of events) {
    if (e.type === 'docked' && e.ship === d.ship && e.step <= at) return 'unreached';
    if (e.type === 'collision' && e.body === d.ship && e.step <= at) return 'unreached';
    // A burn that ends while stepping from s ends at event step s: it is over by s + 1.
    if (e.step >= at) continue;
    if (e.type === 'burnStart' && e.ship === d.ship) on = true;
    else if (e.type === 'burnEnd' && e.ship === d.ship) on = false;
  }
  return on ? 'overlap' : null;
}

// ---- picking a moment on the path

/**
 * The moment on a drawn path nearest a screen point. `pts` holds x, y per sample, `steps` their steps.
 * Among near-equal places (a path that crosses itself) one close in time to `near` wins: each second
 * away counts as `pxPerSec` more. Null when nothing is within `within` px.
 */
export function pickStep(pts: ArrayLike<number>, steps: ArrayLike<number>, x: number, y: number, within: number, near = -1, pxPerSec = 0): { step: number; dist: number } | null {
  let best: { step: number; dist: number } | null = null, bestCost = Infinity;
  const n = Math.min(pts.length >> 1, steps.length);
  for (let k = 0; k + 1 < n; k++) {
    const ax = pts[2 * k], ay = pts[2 * k + 1], dx = pts[2 * k + 2] - ax, dy = pts[2 * k + 3] - ay;
    const l2 = dx * dx + dy * dy;
    const u = l2 > 0 ? Math.max(0, Math.min(1, ((x - ax) * dx + (y - ay) * dy) / l2)) : 0;
    const dist = Math.hypot(ax + dx * u - x, ay + dy * u - y);
    if (dist > within) continue;
    const step = steps[k] + (steps[k + 1] - steps[k]) * u;
    const cost = dist + (near >= 0 ? (Math.abs(step - near) / 120) * pxPerSec : 0);
    if (cost < bestCost) { bestCost = cost; best = { step: Math.round(step), dist }; }
  }
  return best;
}
