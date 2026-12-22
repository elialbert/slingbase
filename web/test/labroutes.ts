// The lab (docs/web-gameplay-build-plan.md) for tests: its presets' real settings, and routes measured
// with scripts/route-probe.ts. A route is an explicit plan that works, not a claim that it is the best.
import { experimentSettings } from '../src/app/experiments';
import type { CourseInput } from '../src/game/course';
import { Game } from '../src/game/rules';
import { build } from '../src/game/scenarios';
import { Session, type SessionPolicy } from '../src/game/session';
import type { SimEvent } from '../src/sim/world';

export const SHIP = 100, HOME = 3, DUNE = 4, NEAR = 1000, RICH = 1001, SEC = 120;

export interface Leg { target: number; wait: number; ang: number; dv: number; node?: { at: number; ang: number; dv: number }; steps: number; fuel: number }

/** `steps` and `fuel` are as measured: burn to dock, landing included. */
export const ROUTES = {
  near: [
    { target: NEAR, wait: 18, ang: 4.127703680966588, dv: 0.010000000000000009, steps: 2160, fuel: 4.4754 },
    { target: HOME, wait: 3, ang: 4.511676116405342, dv: 2, steps: 5540, fuel: 21.6796 },
  ],
  rich: [
    { target: RICH, wait: 21, ang: 5.45415391248228, dv: 1.2599999999999998, steps: 2716, fuel: 6.9439 },
    { target: HOME, wait: 0, ang: 4.747295565424576, dv: 1.75, steps: 4880, fuel: 20.0503 },
  ],
  /** Near, then rich with a later burn, then home. */
  both: [
    { target: NEAR, wait: 18, ang: 4.127703680966588, dv: 0.010000000000000009, steps: 2160, fuel: 4.4754 },
    { target: RICH, wait: 0, ang: 0.4974188368183839, dv: 1.034, node: { at: 766, ang: 1.6582963267948965, dv: 0.13 }, steps: 3740, fuel: 1.6203 },
    { target: HOME, wait: 16, ang: 1.7104226669544431, dv: 3.5, steps: 4534, fuel: 23.7954 },
  ],
  /** Half the flight time of the cheap way to the near rock, but it leaves less than any return found costs. */
  nearFast: [{ target: NEAR, wait: 18, ang: 4.33714319120591, dv: 6.26, steps: 1188, fuel: 19.2949 }],
  /** The same departure with one burn, and with a later one: less fuel and sooner. */
  oneBurn: [{ target: NEAR, wait: 12, ang: 0.24434609527920614, dv: 4.75, steps: 6125, fuel: 13.0937 }],
  laterBurn: [{ target: NEAR, wait: 12, ang: 0.0698131700797732, dv: 0.29749999999999965, node: { at: 974, ang: Math.PI, dv: 4 }, steps: 5669, fuel: 5.9636 }],
} satisfies Record<string, Leg[]>;

export function labSession(preset = 'risk', tweak: (s: ReturnType<typeof experimentSettings>) => void = () => {}, policy?: SessionPolicy) {
  const settings = experimentSettings(preset);
  tweak(settings);
  const b = build('lab', settings.config, settings.params, settings.rules);
  return { settings, s: new Session(b.world, b.game, new Game(settings.rules), policy) };
}

export const burnAt = (step: number, ang: number, dv: number): CourseInput => ({ kind: 'burn', ship: SHIP, step, dx: Math.cos(ang), dy: Math.sin(ang), dv, accel: 40 });

export function courseOf(l: Pick<Leg, 'target' | 'ang' | 'dv' | 'node'>, step: number): CourseInput[] {
  const out: CourseInput[] = [{ kind: 'target', ship: SHIP, step, target: l.target, lock: l.target >= 0 }];
  if (l.dv > 0) out.push(burnAt(step, l.ang, l.dv));
  if (l.node) out.push(burnAt(step + l.node.at, l.node.ang, l.node.dv));
  return out;
}

export const ship = (s: Session) => s.world.body(SHIP)!;

/** Waits, commits and flies a leg to its dock (or `steps` + 1 s, whichever is first), then stays `stay` steps. */
export function flyLeg(s: Session, l: Leg, stay = 0): { steps: number; fuel: number; events: SimEvent[] } {
  s.advance(l.wait * SEC);
  const from = s.step, fuel = ship(s).fuel, events: SimEvent[] = [];
  s.commitAction({ kind: 'course', ship: SHIP, inputs: courseOf(l, from) });
  while (s.step - from < l.steps + SEC && !events.some((e) => (e.type === 'docked' && e.ship === SHIP) || (e.type === 'collision' && e.body === SHIP))) s.advance(1, events);
  const out = { steps: s.step - from, fuel: fuel - ship(s).fuel, events };
  s.advance(stay);
  return out;
}

export const sig = (s: Session) => JSON.stringify([s.world.bodies, s.world.burns, s.game.ships.map((x) => ({ ...x, jobs: [] })), s.game.deposits, s.game.markets, s.game.courses, s.game.sorties, s.game.routes, s.game.pilot]);
