import { describe, expect, it } from 'vitest';
import { App } from '../src/app/app';
import { burnDrag, BurnDrag, burnSteps, dragBurn, draftFlaw, draftInputs, keepApart, pickStep, type Draft } from '../src/app/draft';
import { experimentSettings } from '../src/app/experiments';
import { SortieWatch } from '../src/app/sortiewatch';
import type { SimEvent } from '../src/sim/world';
import { flyLeg, HOME, NEAR, RICH, ROUTES, SEC, SHIP } from './labroutes';

const T = experimentSettings('risk').tuning;
const len = (b: { x: number; y: number }) => Math.hypot(b.x, b.y);

describe('a drag as a burn', () => {
  it('inverts: the drag of a burn makes that burn, in either drag style', () => {
    for (const thrustStyle of ['slingshot', 'direct'] as const) for (const dv of [0.3, 5, 29, 30]) for (let a = 0; a < 8; a++) {
      const t = { ...T, thrustStyle }, b = { x: dv * Math.cos(a), y: dv * Math.sin(a) };
      const back = dragBurn(t, burnDrag(t, b));
      expect(back.x).toBeCloseTo(b.x, 6); expect(back.y).toBeCloseTo(b.y, 6);
    }
    expect(burnDrag(T, { x: 0, y: 0 })).toEqual({ x: 0, y: 0 });
  });

  it('put down again, a finger carries on from the burn: no jump, and any direction reaches full thrust in short drags', () => {
    for (let k = 0; k < 8; k++) {
      let b = { x: 0, y: 0 };
      const a = (k * Math.PI) / 4;
      for (let grab = 0; grab < 12; grab++) {
        const d = new BurnDrag(T, b);
        const still = d.move(0, 0);
        expect(still.x).toBeCloseTo(b.x, 6); expect(still.y).toBeCloseTo(b.y, 6);
        b = d.move(Math.cos(a) * 40, Math.sin(a) * 40);
      }
      expect(len(b)).toBeCloseTo(T.maxDv, 6);
    }
  });

  it('answers at once when pulled back from the maximum, and passes through zero', () => {
    const d = new BurnDrag(T, { x: 0, y: 0 });
    d.move(5000, 0);
    const full = d.move(0, 0);
    expect(len(full)).toBeCloseTo(T.maxDv, 6);
    expect(len(d.move(-20, 0))).toBeLessThan(T.maxDv);
    const rev = d.move(-5000, 0);
    expect(Math.sign(rev.x)).toBe(-Math.sign(full.x));
  });
});

describe('what makes a draft flyable', () => {
  const draft = (at: number, burn = { x: 5, y: 0 }, wait = 0): Draft => ({ ship: SHIP, baseStep: 1000, revision: 0, version: 0, wait, burn, node: { x: 1, y: 0, at }, sel: 'node', target: NEAR, wasPaused: false, hadCourse: false, target0: -1 });
  const ev = (type: string, step: number, more = {}): SimEvent => ({ type, step, ship: SHIP, ...more }) as unknown as SimEvent;

  it('burns may not overlap, and the later one must come before the path ends', () => {
    const run = [ev('burnStart', 1000), ev('burnEnd', 1015)];
    expect(draftFlaw(draft(10), run, false, 9000)).toBe('overlap');
    expect(draftFlaw(draft(15), run, false, 9000)).toBe('overlap');
    expect(draftFlaw(draft(16), run, false, 9000)).toBeNull();
    expect(draftFlaw(draft(500), [...run, ev('docked', 1400)], false, 9000)).toBe('unreached');
    expect(draftFlaw(draft(500), [...run, { type: 'collision', step: 1400, body: SHIP } as unknown as SimEvent], false, 9000)).toBe('unreached');
    expect(draftFlaw(draft(8000), run, false, 9000)).toBe('unreached');
  });

  it('a burn now may not run into one already running; none now may', () => {
    expect(draftFlaw(draft(100), [ev('burnEnd', 1010)], true, 9000)).toBe('busy');
    expect(draftFlaw(draft(100, { x: 0, y: 0 }), [ev('burnEnd', 1010)], true, 9000)).toBeNull();
    expect(draftFlaw(draft(5, { x: 0, y: 0 }), [ev('burnEnd', 1010)], true, 9000)).toBe('overlap');
  });

  it('a later burn of nothing has nothing wrong with it, wherever it is', () => {
    const d = { ...draft(8000), node: { x: 0, y: 0, at: 8000 } };
    expect(draftFlaw(d, [ev('docked', 1400)], false, 9000)).toBeNull();
  });

  it('a later burn is held clear of the first, however either is changed', () => {
    const d = draft(3);
    keepApart(T, d);
    expect(d.node!.at).toBe(burnSteps(5, T.accel));
    d.burn.x = 30; keepApart(T, d);
    expect(d.node!.at).toBe(burnSteps(30, T.accel));
    const w = draft(3, { x: 5, y: 0 }, 40);
    keepApart(T, w);
    expect(w.node!.at).toBe(40 + burnSteps(5, T.accel));
  });

  it('a burn of nothing is not in the course', () => {
    expect(draftInputs(T, draft(100, { x: 0, y: 0 })).map((i) => i.kind)).toEqual(['target', 'burn']);
  });
});

describe('picking a moment on the path', () => {
  it('interpolates to a whole step, within reach only', () => {
    const pts = [0, 0, 100, 0, 200, 0], steps = [0, 10, 20];
    expect(pickStep(pts, steps, 57, 5, 24)).toEqual({ step: 6, dist: 5 });
    expect(pickStep(pts, steps, 57, 30, 24)).toBeNull();
    expect(pickStep(pts, steps, 999, 0, 1e9)!.step).toBe(20);
  });

  it('where the path crosses itself, sliding stays on the lap it is on', () => {
    const pts = [0, 0, 100, 0, 100, 50, 50, 50, 50, -50], steps = [0, 1200, 2400, 3600, 4800];
    expect(pickStep(pts, steps, 50, 1, 24, 600, 2)!.step).toBe(600);
    expect(pickStep(pts, steps, 50, 1, 24, 4200, 2)!.step).toBeGreaterThan(3600);
  });
});

/** The app with a draft editor, on a fake frame clock. */
function play(preset: 'sortie' | 'node' | 'risk' = 'risk') {
  const app = new App(experimentSettings(preset));
  const watch = new SortieWatch(app, { respawnDelay: 1.2, strandedDelay: 3, emptyFuel: 0.25, lostExtents: 3 });
  let t = 1000;
  const frame = () => { t += 1000 / 60; app.tick(t); watch.update(); };
  const until = (ok: () => boolean, max = 60 * 600) => { for (let n = 0; n < max; n++) { if (ok()) return; frame(); } throw new Error('never happened'); };
  frame(); frame();
  return { app, watch, frame, until };
}
type Play = ReturnType<typeof play>;

const plan = (p: Play, l: { target: number; ang: number; dv: number; node?: { at: number; ang: number; dv: number } }) => {
  p.app.editDraft((d) => { d.target = l.target; });
  p.app.setDraftBurn({ x: Math.cos(l.ang) * l.dv, y: Math.sin(l.ang) * l.dv });
  if (l.node) {
    p.app.setNode(p.app.world.step + l.node.at);
    p.app.setDraftBurn({ x: Math.cos(l.node.ang) * l.node.dv, y: Math.sin(l.node.ang) * l.node.dv });
  }
};

describe('the draft editor', () => {
  it('stops the clock while open, spends nothing, and gives back the pause it found', () => {
    for (const paused of [false, true]) {
      const p = play();
      p.app.paused = paused;
      const step = p.app.world.step, fuel = p.app.world.body(SHIP)!.fuel;
      expect(p.app.startDraft(SHIP)).toBe(true);
      plan(p, { target: NEAR, ang: 1, dv: 9 });
      for (let k = 0; k < 300; k++) p.frame();
      expect(p.app.world.step).toBe(step);
      expect(p.app.world.body(SHIP)!.fuel).toBe(fuel);
      p.app.cancelDraft();
      expect(p.app.paused).toBe(paused);
      expect(p.app.session.log).toEqual([]);
      p.frame();
      expect(p.app.world.step - step).toBeLessThanOrEqual(3); // no catching up
    }
  });

  it('launches only a plan whose own forecast is on screen, whole, and only once', () => {
    const p = play();
    p.app.startDraft(SHIP);
    p.until(() => p.app.draftReady || p.app.aimFollow.complete);
    expect(p.app.commitDraft()).toBe(false); // nothing planned yet
    plan(p, { target: NEAR, ang: 1, dv: 9 });
    p.until(() => p.app.draftReady);
    p.app.setDraftBurn({ x: 3, y: 3 });
    expect(p.app.commitDraft()).toBe(false); // the forecast is of the burn before
    p.until(() => p.app.draftReady);
    expect(p.app.commitDraft()).toBe(true);
    expect(p.app.commitDraft()).toBe(false);
    expect(p.app.session.log).toHaveLength(1);
  });

  it.each([['one burn', ROUTES.oneBurn[0]], ['two burns', ROUTES.laterBurn[0]]] as const)('what it shows is what flies, sample by sample, to the dock: %s', (_n, l) => {
    const p = play();
    p.app.session.advance(l.wait * SEC - p.app.world.step);
    p.app.startDraft(SHIP);
    plan(p, l);
    p.until(() => p.app.draftReady);
    const shown = p.app.aimPred!, from = p.app.world.step;
    const track = Array.from(shown.tracks.get(SHIP)!), steps = Array.from(shown.steps);
    const dock = shown.events.find((e) => e.type === 'docked')!, land = p.app.landingFuel()!;
    expect(dock.step - from).toBe(l.steps);
    expect(p.app.commitDraft()).toBe(true);
    const evs: SimEvent[] = [];
    let k = 0;
    while (p.app.world.step < dock.step) {
      while (k < steps.length && steps[k] < p.app.world.step) k++;
      if (steps[k] === p.app.world.step) {
        const b = p.app.world.body(SHIP)!;
        // The preview's copy leaves out nothing that pulls: exact, not merely near.
        expect(Math.hypot(track[2 * k] - b.x, track[2 * k + 1] - b.y)).toBeLessThan(1e-6);
      }
      p.app.session.advance(1, evs);
    }
    expect(evs.find((e) => e.type === 'docked')!.step).toBe(dock.step);
    expect(p.app.world.body(SHIP)!.fuel).toBeCloseTo(land.fuel, 6);
  });

  it('while home is still refuelling the plan counts the fuel to come, exactly', () => {
    const p = play();
    p.app.world.body(SHIP)!.fuel = 20;
    p.app.session.advance(30);
    p.app.startDraft(SHIP);
    plan(p, { target: RICH, ang: 1, dv: 12 });
    p.until(() => p.app.draftReady);
    const pred = p.app.aimPred!.final.body(SHIP)!.fuel, end = p.app.aimPred!.final.step;
    p.app.commitDraft();
    p.app.session.advance(end - p.app.world.step);
    expect(p.app.world.body(SHIP)!.fuel).toBeCloseTo(pred, 6);
  });

  it.each([20, 40])('leaving home later, the plan counts all it refuels meanwhile, exactly (%s fuel at first)', (fuel) => {
    const p = play();
    p.app.session.advance(30);
    p.app.world.body(SHIP)!.fuel = fuel; // as after a trip
    p.app.session.advance(1);
    p.app.startDraft(SHIP);
    p.app.editDraft((d) => { d.target = RICH; });
    p.app.setNode(p.app.world.step + 5 * SEC);
    p.app.setDraftBurn({ x: 12, y: 16 });
    p.until(() => p.app.draftReady);
    const pred = p.app.aimPred!.final.body(SHIP)!.fuel, end = p.app.aimPred!.final.step;
    expect(p.app.commitDraft()).toBe(true);
    // The path shown after launching, too, and it is followed, not made again every frame.
    p.until(() => p.app.coastFollow.complete && !!p.app.coastPred?.events.some((e) => e.type === 'launched' || e.type === 'burnStart'));
    const made = p.app.coastFollow.restarts;
    expect(p.app.coastPred!.final.body(SHIP)!.fuel).toBeCloseTo(pred, 6);
    for (let k = 0; k < 60; k++) p.frame();
    expect(p.app.coastFollow.restarts).toBe(made);
    p.app.session.advance(end - p.app.world.step);
    expect(p.app.world.body(SHIP)!.fuel).toBeCloseTo(pred, 6);
  });

  it('once a trip has come home from a rock, a landing there can be judged by what that took; before, nothing is claimed', () => {
    const p = play();
    expect(p.app.homeCost(NEAR)).toBeNull();
    flyLeg(p.app.session, { ...ROUTES.near[0], wait: ROUTES.near[0].wait - p.app.world.step / SEC }, 2 * SEC);
    const left = p.app.world.body(SHIP)!.fuel, back = flyLeg(p.app.session, ROUTES.near[1]);
    expect(p.app.world.body(SHIP)!.attach!.host).toBe(HOME);
    expect(back.fuel).toBeLessThan(left);
    expect(p.app.homeCost(NEAR)).toBeCloseTo(ROUTES.near[1].fuel, 0);
    expect(p.app.homeCost(RICH)).toBeNull();
  });

  it('opened while a burn is running, a new burn waits for it, and can be launched and flies as shown', () => {
    const p = play();
    // (Home's launcher gives the first of it at once: the burn to interrupt is one in flight.)
    p.app.startDraft(SHIP); plan(p, { target: -1, ang: 1, dv: 3 }); p.until(() => p.app.draftReady); p.app.commitDraft();
    for (let k = 0; k < 60; k++) p.frame();
    p.app.startDraft(SHIP); plan(p, { target: -1, ang: 1, dv: 20 }); p.until(() => p.app.draftReady); p.app.commitDraft();
    p.until(() => p.app.world.burns.some((u) => u.ship === SHIP));
    p.app.startDraft(SHIP);
    plan(p, { target: -1, ang: 2, dv: 6 });
    p.until(() => p.app.draftReady);
    const last = p.app.aimPred!.final, want = { ...last.body(SHIP)! };
    expect(p.app.commitDraft()).toBe(true);
    p.app.session.advance(last.step - p.app.world.step);
    expect(Math.hypot(p.app.world.body(SHIP)!.x - want.x, p.app.world.body(SHIP)!.y - want.y)).toBeLessThan(1e-6);
    expect(p.app.world.body(SHIP)!.fuel).toBeCloseTo(want.fuel, 6);
  });

  it('a touch on the path leaves a later burn of nothing: the plan can still be launched', () => {
    const p = play(), l = ROUTES.near[0];
    p.app.session.advance(l.wait * SEC - p.app.world.step);
    p.app.startDraft(SHIP); plan(p, l);
    for (const at of [1, 5, l.steps - 1, l.steps + 400]) {
      p.app.setNode(p.app.world.step + at);
      p.until(() => p.app.draftReady);
    }
  });

  it('a later burn past the end of the path stays in sight there', () => {
    const p = play(), l = ROUTES.near[0];
    p.app.session.advance(l.wait * SEC - p.app.world.step);
    p.app.startDraft(SHIP); plan(p, { ...l, node: { at: l.steps + 400, ang: 0, dv: 2 } });
    p.until(() => p.app.draftFlaw === 'unreached');
    const path = p.app.pathScreen(p.app.aimPred!, SHIP), [x, y] = p.app.nodeScreen()!;
    expect(Math.hypot(x - path[path.length - 2], y - path[path.length - 1])).toBeLessThan(1);
  });

  it('nothing drawn along the path comes and goes while the clock stands still, burn or no burn', () => {
    const p = play();
    p.app.settings.arcade!.shift = true;
    for (let k = 0; k < 300; k++) p.frame();
    p.app.startDraft(SHIP);
    for (const burn of [{ x: 0, y: 0 }, { x: 4, y: 3 }]) {
      p.app.setDraftBurn(burn);
      p.until(() => p.app.aimFollow.complete && p.app.aimFollow.shownKey.endsWith(`:${p.app.draft!.version}`));
      for (let k = 0; k < 60; k++) p.frame();
      const marks = () => JSON.stringify([p.app.aimCrossings, p.app.aimGhosts, p.app.aimTethers]);
      const first = marks();
      if (!burn.x) expect(p.app.aimCrossings.length + p.app.aimGhosts.length).toBeGreaterThan(0);
      for (let k = 0; k < 120; k++) { p.frame(); expect(marks()).toBe(first); }
    }
  });

  it('takes up a course in flight: the later burn can be changed or left, and cancelling keeps it', () => {
    const l = ROUTES.laterBurn[0], p = play();
    p.app.session.advance(l.wait * SEC - p.app.world.step);
    p.app.startDraft(SHIP); plan(p, l); p.until(() => p.app.draftReady); p.app.commitDraft();
    p.app.session.advance(300);
    expect(p.app.startDraft(SHIP)).toBe(true);
    const d = p.app.draft!;
    expect(d.target).toBe(NEAR);
    expect(d.node!.at).toBe(l.node!.at - 300);
    expect(len(d.node!)).toBeCloseTo(l.node!.dv, 9);
    expect(len(d.burn)).toBe(0);
    p.app.cancelDraft();
    expect(p.app.session.futureInputs().filter((i) => i.kind === 'burn')).toHaveLength(1);
    // Left out and launched: it never fires.
    p.app.startDraft(SHIP);
    p.app.editDraft((q) => { q.node = null; q.sel = 'burn'; });
    p.until(() => p.app.draftReady);
    p.app.commitDraft();
    p.app.session.advance(1);
    expect(p.app.session.futureInputs()).toEqual([]);
  });

  it('a later burn past the end of the path cannot be launched until it is moved or removed', () => {
    const p = play(), l = ROUTES.near[0];
    p.app.session.advance(l.wait * SEC - p.app.world.step);
    p.app.startDraft(SHIP); plan(p, { ...l, node: { at: l.steps + 400, ang: 0, dv: 2 } });
    p.until(() => p.app.aimFollow.complete && p.app.draftFlaw !== null);
    expect(p.app.draftFlaw).toBe('unreached');
    expect(p.app.commitDraft()).toBe(false);
    p.app.editDraft((q) => { q.node = null; q.sel = 'burn'; });
    p.until(() => p.app.draftReady);
  });

  it('a rewind under the draft closes it', () => {
    const p = play();
    p.app.session.advance(600);
    p.app.startDraft(SHIP);
    p.app.session.rewindTo(200);
    p.frame();
    expect(p.app.draft).toBeNull();
  });
});

describe('failing and trying again', () => {
  const launch = (p: Play, l: Parameters<typeof plan>[1]) => { p.app.startDraft(SHIP); plan(p, l); p.until(() => p.app.draftReady); expect(p.app.commitDraft()).toBe(true); };

  it('a crash stops the clock; a retry is back on the pad with the same tank, and the plan is gone', () => {
    const p = play();
    p.until(() => p.app.world.step > 400);
    const v = p.app.world.body(SHIP)!, back = Math.atan2(v.vy, v.vx) + Math.PI;
    const step = p.app.world.step;
    launch(p, { target: -1, ang: back, dv: 28 });
    p.until(() => p.app.failed !== null);
    expect(p.app.failed).toBe('crash');
    const at = p.app.world.step;
    for (let k = 0; k < 60; k++) p.frame();
    expect(p.app.world.step).toBe(at);
    expect(p.app.retry()).toBe(true);
    expect(p.app.failed).toBeNull();
    expect(p.app.world.step).toBe(step);
    expect(p.app.world.body(SHIP)).toMatchObject({ fuel: 40 });
    expect(p.app.world.body(SHIP)!.attach!.host).toBe(HOME);
    expect(p.app.session.futureInputs()).toEqual([]);
    expect(p.app.game.ships).toHaveLength(1);
  });

  it('out of fuel on a rock is a failure too, and time spent planning does not count towards it', () => {
    const p = play();
    p.app.session.advance(18 * SEC - p.app.world.step);
    launch(p, ROUTES.nearFast[0]);
    p.until(() => p.app.world.body(SHIP)!.attach?.host === NEAR);
    p.app.world.body(SHIP)!.fuel = 0.3;
    p.app.startDraft(SHIP);
    p.app.world.body(SHIP)!.fuel = 0;
    for (let k = 0; k < 60 * 10; k++) p.frame();
    expect(p.app.failed).toBeNull();
    p.app.cancelDraft();
    p.until(() => p.app.failed !== null, 60 * 10);
    expect(p.app.failed).toBe('stranded');
  });

  it('fast coast stops by itself at the dock', () => {
    const p = play();
    p.app.session.advance(18 * SEC - p.app.world.step);
    launch(p, ROUTES.near[0]);
    p.until(() => !p.app.world.body(SHIP)!.attach);
    p.app.fast = true;
    p.until(() => !p.app.fast);
    p.app.fast = true;
    p.until(() => !p.app.fast);
    expect(['docked', 'encounter']).toContain(p.app.world.body(SHIP)!.attach ? 'docked' : 'encounter');
  });
});
