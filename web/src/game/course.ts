// Courses: a player's whole plan for one robot (a target, a burn now, at most
// one burn later), committed as one logged action and flown from the game
// state (docs/web-gameplay-build-plan.md, §4 "Logging a course"). The rules
// hand each input to the engine at its step (Game.preStep), so a replay does
// the same, and a dock, a crash, a scrapping or a new course drops the rest.

import type { Input } from '../sim/world';

/** What a course may contain: inputs for its own ship. */
export type CourseInput = Extract<Input, { kind: 'target' | 'burn' | 'impulse' | 'pad' }>;

export interface Course {
  /** From GameState.nextCourseId: the same on every replay. */
  id: number;
  ship: number;
  /** In step order (same step: target, then burn). */
  inputs: CourseInput[];
  /** How many have been handed to the engine. */
  next: number;
  /** A robot's own run (Rules.trips): not recorded as a trip of the player's. */
  robot?: boolean;
}

/** Whether `inputs` can be flown as a course for `ship` from step `now`: its own, finite, in order, none in the past. */
export function validCourse(inputs: readonly CourseInput[], ship: number, now: number): boolean {
  let last = now;
  for (const i of inputs) {
    if (i.ship !== ship || !Number.isInteger(i.step) || i.step < last) return false;
    last = i.step;
    if (i.kind === 'burn' && !(Number.isFinite(i.dx) && Number.isFinite(i.dy) && Number.isFinite(i.dv) && i.dv > 0 && i.accel > 0)) return false;
    if (i.kind === 'pad' && !Number.isFinite(i.ang)) return false;
    if (i.kind === 'impulse' && !(Number.isFinite(i.dvx) && Number.isFinite(i.dvy))) return false;
  }
  return true;
}

export function cloneCourse(c: Course): Course {
  return { ...c, inputs: c.inputs.map((i) => ({ ...i })) };
}

/** The inputs of `courses` still to come, in the order they will be flown. */
export function remaining(courses: readonly Course[]): CourseInput[] {
  const out: CourseInput[] = [];
  for (const c of courses) for (let k = c.next; k < c.inputs.length; k++) out.push(c.inputs[k]);
  return out;
}
