import { describe, expect, it } from 'vitest';
import { App } from '../src/app/app';
import { arcadeSettings, RobotWatch, type RobotKnobs } from '../src/app/arcadeplay';
import { arcade, arcadeConfig, arcadeRules } from '../src/game/scenarios';
import { defaultConfig } from '../src/sim/config';
import { Game, defaultRules } from '../src/game/rules';
import { Session } from '../src/game/session';
import { AttachMode } from '../src/sim/world';

const PILOT = 100, TIDE = 3, ROCK = 1000;

/** The arcade app and its robot watch, driven by a fake 60 fps frame clock. */
function play() {
  const app = new App(arcadeSettings());
  const knobs: RobotKnobs = { respawnDelay: 1.2, buildDelay: 0, strandedDelay: 3, emptyFuel: 0.25, lostExtents: 3 };
  const wrote: number[] = [], respawned: number[] = [];
  const watch = new RobotWatch(app, knobs, { wroteOff: (b) => wrote.push(b.id), respawned: (b) => respawned.push(b.id) });
  app.listeners.onEvents = (evs) => watch.events(evs);
  let t = 1000;
  const run = (sec: number) => {
    for (let k = 0; k < Math.round(sec * 60); k++) { t += 1000 / 60; app.tick(t); watch.update(); }
  };
  run(0.1);
  /** Parks robot `id` on a belt rock (no base, no refuelling) with an empty tank. */
  const strand = (id: number) => {
    const w = app.world, rock = w.body(ROCK)!, b = w.body(id)!;
    b.attach = { host: ROCK, mode: AttachMode.Dock, step: w.step, ox: rock.radius * 1.6, oy: 0 };
    b.x = rock.x + rock.radius * 1.6; b.y = rock.y; b.vx = rock.vx; b.vy = rock.vy;
    b.fuel = 0;
  };
  return { app, watch, run, knobs, wrote, respawned, strand };
}

describe('arcade robot watch', () => {
  it('a crashed robot is cleared and replaced at the last base after respawnDelay of real time', () => {
    const { app, watch, run, respawned, wrote } = play();
    const b = app.world.body(PILOT)!;
    // Free, falling straight into the star (not a base, so nothing catches it).
    b.attach = null; b.departing = -1;
    b.x = 30; b.y = 0; b.vx = -60; b.vy = 0;
    run(0.5);
    expect(app.world.body(PILOT)!.attach?.mode).toBe(AttachMode.Crash);
    expect(app.hidden.has(PILOT)).toBe(false);
    run(1);
    expect(app.hidden.has(PILOT)).toBe(true);
    // The wreck leaves the fleet; a new robot is the pilot, docked at Tide.
    expect(app.game.ships.some((s) => s.id === PILOT)).toBe(false);
    const id = app.game.pilot;
    expect(id).not.toBe(PILOT);
    expect(app.world.body(id)!.attach?.host).toBe(TIDE);
    expect(watch.player).toBe(id);
    expect(app.selected).toBe(id);
    expect(respawned).toEqual([id]);
    expect(wrote).toEqual([]);
  });

  it('a robot stuck on a rock with an empty tank is written off after strandedDelay, not before', () => {
    const { app, run, strand, wrote, respawned } = play();
    strand(PILOT);
    run(2);
    expect(app.hidden.has(PILOT)).toBe(false);
    run(1.5);
    expect(app.hidden.has(PILOT)).toBe(true);
    expect(wrote).toEqual([PILOT]);
    expect(app.game.pilot).not.toBe(PILOT);
    expect(respawned).toEqual([app.game.pilot]);
  });

  it('the stranded count stops while aiming (the clock is stopped)', () => {
    const { app, run, strand } = play();
    strand(PILOT);
    run(2);
    app.aim = { ship: PILOT, sx: 0, sy: 0, x: 0, y: 0, dvx: 0, dvy: 0, candidate: null };
    run(5);
    expect(app.hidden.has(PILOT)).toBe(false);
    app.aim = null;
    run(1.5);
    expect(app.hidden.has(PILOT)).toBe(true);
  });

  it('grabbing another robot while time is stopped holds off judging the old one until the take-over lands', () => {
    const { app, watch, run, strand, wrote, respawned } = play();
    app.action({ kind: 'build', market: TIDE });
    run(0.2);
    const other = app.game.ships.find((s) => s.id !== PILOT)!.id;
    strand(PILOT);
    // Grab the other robot: time stands still while aiming, so the take-over waits.
    app.aim = { ship: other, sx: 0, sy: 0, x: 0, y: 0, dvx: 0, dvy: 0, candidate: null };
    watch.takeOver(other);
    expect(watch.pilot).toBe(other);
    run(5);
    expect(app.game.pilot).toBe(PILOT);
    expect(app.hidden.has(PILOT)).toBe(false);
    app.aim = null;
    run(0.2);
    expect(app.game.pilot).toBe(other);
    expect(watch.player).toBe(other);
    // Let go of, the old robot is just a robot in trouble: only the player's robot is written off.
    run(5);
    expect(app.hidden.has(PILOT)).toBe(false);
    expect(wrote).toEqual([]);
    expect(respawned).toEqual([]);
  });

  it('a replacement builds for buildDelay at the base before it appears, and the build pauses while aiming', () => {
    const { app, watch, run, knobs, strand, respawned } = play();
    knobs.buildDelay = 3;
    strand(PILOT);
    run(3.5); // written off after strandedDelay
    expect(app.hidden.has(PILOT)).toBe(true);
    expect(watch.building?.base).toBe(TIDE);
    run(1);
    const u = watch.building!.u;
    expect(u).toBeGreaterThan(0);
    expect(u).toBeLessThan(1);
    expect(respawned).toEqual([]);
    // Aiming stops the clock, and the build with it.
    app.aim = { ship: PILOT, sx: 0, sy: 0, x: 0, y: 0, dvx: 0, dvy: 0, candidate: null };
    run(5);
    expect(watch.building!.u).toBe(u);
    app.aim = null;
    run(3);
    expect(watch.building).toBeNull();
    expect(respawned).toEqual([app.game.pilot]);
    expect(app.world.body(app.game.pilot)!.attach?.host).toBe(TIDE);
  });

  it('taking over another robot while a replacement builds cancels the build', () => {
    const { app, watch, run, knobs, strand, respawned } = play();
    knobs.buildDelay = 3;
    app.action({ kind: 'build', market: TIDE });
    run(0.2);
    const other = app.game.ships.find((s) => s.id !== PILOT)!.id;
    strand(PILOT);
    run(3.5);
    expect(watch.building).not.toBeNull();
    watch.takeOver(other);
    expect(watch.building).toBeNull();
    run(5);
    expect(app.game.pilot).toBe(other);
    expect(respawned).toEqual([]);
  });

  it('grabbing the pilot back before a take-over lands keeps the pilot', () => {
    const { app, watch, run } = play();
    app.action({ kind: 'build', market: TIDE });
    run(0.2);
    const other = app.game.ships.find((s) => s.id !== PILOT)!.id;
    app.aim = { ship: other, sx: 0, sy: 0, x: 0, y: 0, dvx: 0, dvy: 0, candidate: null };
    watch.takeOver(other);
    app.aim = { ship: PILOT, sx: 0, sy: 0, x: 0, y: 0, dvx: 0, dvy: 0, candidate: null };
    watch.takeOver(PILOT);
    app.aim = null;
    run(0.2);
    expect(app.game.pilot).toBe(PILOT);
    expect(watch.player).toBe(PILOT);
  });
});

describe('arcade scrap', () => {
  it('a scrapped robot leaves the fleet and frees its place for a new one', () => {
    const rules = arcadeRules(defaultRules());
    const b = arcade(arcadeConfig(defaultConfig()), rules);
    const S = new Session(b.world, b.game, new Game(rules));
    for (let k = 1; k < rules.maxShips; k++) S.commitAction({ kind: 'build', market: TIDE });
    S.advance(1);
    expect(S.game.ships.length).toBe(rules.maxShips);
    /** The pilot, docked at Tide, sells a load: one load builds one robot while there's room. */
    const deliver = () => { S.game.ships.find((s) => s.id === PILOT)!.cargo = rules.buildEvery; S.advance(2); };
    deliver();
    expect(S.game.ships.length).toBe(rules.maxShips);
    S.commitAction({ kind: 'scrap', ship: 101 });
    S.advance(1);
    expect(S.game.ships.length).toBe(rules.maxShips - 1);
    deliver();
    expect(S.game.ships.length).toBe(rules.maxShips);
    const names = S.game.ships.map((s) => s.name);
    expect(new Set(names).size).toBe(names.length);
  });

  it('scrapping the pilot leaves no pilot until a new one is built', () => {
    const rules = arcadeRules(defaultRules());
    const b = arcade(arcadeConfig(defaultConfig()), rules);
    const S = new Session(b.world, b.game, new Game(rules));
    S.commitAction({ kind: 'scrap', ship: PILOT });
    S.advance(1);
    expect(S.game.pilot).toBe(-1);
    S.commitAction({ kind: 'build', market: TIDE, pilot: true });
    S.advance(1);
    expect(S.game.pilot).toBeGreaterThan(PILOT);
  });
});
