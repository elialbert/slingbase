// Arcade play, without the page: the watch over the
// player's robot (take-overs, crashes, write-offs and respawns). arcade.ts
// wires these to the canvas, sound and effects; tests drive them directly.

import type { App } from './app';

export { arcadeSettings } from './arcadetuning';
import { AttachMode, Kind, type Body, type SimEvent } from '../sim/world';

/** The knobs RobotWatch reads (live, so a tuning panel can change them). */
export interface RobotKnobs {
  /** Real seconds after a crash before the wreck goes and (for the player's) a new robot starts building. */
  respawnDelay: number;
  /** Real seconds (clock running) a new robot takes to build at the base before it appears. */
  buildDelay: number;
  /** Real seconds (clock running) a robot may sit stuck, or drift empty with no catch ahead, before it is written off. */
  strandedDelay: number;
  /** A tank holding less than this (Δv) is empty. */
  emptyFuel: number;
  /** A free robot further than this many system extents from the star is lost. */
  lostExtents: number;
}

export interface RobotHooks {
  /** A whole robot (not a wreck) is written off: stranded or lost. Called before it is hidden. */
  wroteOff?: (b: Body) => void;
  /** The player's replacement robot has appeared. */
  respawned?: (b: Body) => void;
}

/**
 * The player's robot in arcade. Grabbing any robot makes it the pilot; a
 * crashed, stuck or lost one is written off (hidden and scrapped) and
 * replaced at the last base the player docked at. Game actions apply on the
 * next step, and time stands still while aiming, so a take-over or a respawn
 * can be pending for a while: the watch holds off judging the robot until it
 * lands. Call `events` with each frame's engine events and `update` once a
 * frame, after `app.tick`.
 */
export class RobotWatch {
  /** The robot the player flies, as last seen applied. */
  player: number;
  /** The player tapped empty space: leave the robot unselected until they touch it again. */
  deselected = false;
  /** Where a new robot appears: the last base the player docked at. */
  lastBase: number;
  /** A take-over committed at `step`, not yet applied. */
  private pending: { ship: number; step: number } | null = null;
  /** A respawn (build) committed at `step`, not yet applied. */
  private respawn: { step: number } | null = null;
  /** A new robot building at `base`: `done` of `buildDelay` real seconds, counted while the clock runs. */
  private build: { base: number; done: number } | null = null;
  /** app.realTime at which the crashed player's robot is replaced (-1: none due). */
  private respawnAt = -1;
  /** Real seconds the player's robot has been stranded, counted while the clock runs. */
  private stranded = 0;
  /** Wrecks to clear: id → app.realTime they go. */
  private wrecks = new Map<number, number>();
  private lastT: number;

  constructor(private app: App, private knobs: RobotKnobs, private hooks: RobotHooks = {}) {
    this.player = app.game.pilot;
    this.lastBase = app.world.body(this.player)?.attach?.host ?? -1;
    this.lastT = app.realTime;
  }

  /** The replacement robot being built: at which base, and how far along (0..1). Null when none is. */
  get building(): { base: number; u: number } | null {
    const b = this.build;
    return b ? { base: b.base, u: Math.min(1, b.done / Math.max(1e-6, this.knobs.buildDelay)) } : null;
  }

  /** The robot that is, or is about to be, the pilot. */
  get pilot(): number { return this.pending?.ship ?? this.app.game.pilot; }

  /** Grabbing a robot makes it the pilot; the one let go of joins the lanes. */
  takeOver(id: number) {
    if (id === this.pilot) return;
    this.app.action({ kind: 'pilot', ship: id });
    this.pending = { ship: id, step: this.app.world.step };
    this.stranded = 0;
    // A crashed robot let go of before its replacement came: no replacement (its wreck still clears).
    this.respawnAt = -1;
    this.build = null;
  }

  /** A tap: on empty space (-1) puts the robot down (no disc, no path); on the robot picks it up again. */
  tapped(hit: number) {
    if (hit < 0) { this.deselected = true; this.app.selected = -1; }
    else if (hit === this.player) this.deselected = false;
  }

  /** Engine events of one frame. */
  events(evs: SimEvent[]) {
    const app = this.app;
    for (const e of evs) {
      if (e.type === 'collision') {
        if (app.world.body(e.body)?.kind !== Kind.Ship) continue;
        const at = app.realTime + this.knobs.respawnDelay;
        if (!app.hidden.has(e.body)) this.wrecks.set(e.body, at);
        if (e.body === app.game.pilot) this.respawnAt = at;
      } else if (e.type === 'docked') {
        if (e.ship === app.game.pilot && app.world.body(e.body)?.base) this.lastBase = e.body;
      }
    }
  }

  /** Once a frame, after app.tick and `events`. */
  update() {
    const app = this.app, K = this.knobs;
    const now = app.realTime, dt = now - this.lastT;
    this.lastT = now;
    this.sync();
    for (const [id, at] of this.wrecks) if (now >= at) { this.wrecks.delete(id); this.retire(id); }
    if (this.build) {
      // Building the replacement: the clock stands still while aiming (at another robot), so does the build.
      if (!app.aim) this.build.done += dt;
      if (this.build.done >= K.buildDelay) this.finishBuild();
    }
    // Waiting on a take-over, a build or a respawn to apply: the robot in hand may be about to change.
    if (this.pending || this.build || this.respawn) return;
    const lost = app.built.extent * K.lostExtents;
    for (const s of app.game.ships) {
      const b = app.world.body(s.id);
      if (b && s.id !== this.player && !b.attach && Math.hypot(b.x, b.y) > lost) this.retire(s.id);
    }
    if (this.respawnAt >= 0 && now >= this.respawnAt) { this.respawnAt = -1; this.writeOff(this.player); return; }
    const b = app.world.body(this.player);
    if (!b || app.hidden.has(this.player)) return;
    // An empty tank in flight brings the path back: the stranded check below reads it.
    if (this.deselected && !b.attach && b.fuel < K.emptyFuel) this.deselected = false;
    if (app.selected !== this.player && !app.aim && !this.deselected) app.selected = this.player;
    if (this.respawnAt >= 0) { this.stranded = 0; return; }
    let gone = false, stuck = false;
    if (b.attach) {
      // Sitting on a rock (no base, no refuelling) with an empty tank: stuck for good.
      const host = app.world.body(b.attach.host);
      stuck = b.attach.mode !== AttachMode.Crash && !!host && !host.base && b.fuel < K.emptyFuel;
    } else {
      gone = Math.hypot(b.x, b.y) > lost;
      // Empty, and its path (the coast preview, once it's of this robot) reaches no catch.
      stuck = b.fuel < K.emptyFuel && app.selected === this.player && !!app.coastPred
        && !app.coastReadouts.some((r) => r.kind === 'dock' || r.kind === 'collision');
    }
    if (!gone && !stuck) { this.stranded = 0; return; }
    if (!app.aim) this.stranded += dt;
    if (gone || this.stranded > K.strandedDelay) this.writeOff(this.player);
  }

  /** Picks up an applied take-over or respawn. */
  private sync() {
    const app = this.app, pilot = app.game.pilot, step = app.world.step;
    const took = this.pending !== null && pilot === this.pending.ship;
    const respawned = this.respawn !== null;
    // An action committed at step s has applied once the world is past s.
    if (this.pending && (took || step > this.pending.step)) this.pending = null;
    if (this.respawn && step > this.respawn.step) this.respawn = null;
    // -1: the pilot was scrapped and its replacement hasn't come yet.
    if (pilot < 0 || pilot === this.player) return;
    this.player = pilot;
    app.selected = pilot;
    this.deselected = false;
    this.stranded = 0;
    const b = app.world.body(pilot);
    if (respawned && !took && b) this.hooks.respawned?.(b);
  }

  /** Hides a robot for good and takes it out of the fleet. */
  private retire(id: number) {
    const app = this.app;
    if (app.hidden.has(id)) return;
    app.hidden.add(id);
    if (app.selected === id) app.selected = -1;
    app.action({ kind: 'scrap', ship: id });
  }

  /** Writes off the player's robot and starts building a new one at the last base (buildDelay later, it appears). */
  private writeOff(id: number) {
    const app = this.app;
    const b = app.world.body(id);
    if (b && !app.hidden.has(id) && b.attach?.mode !== AttachMode.Crash) this.hooks.wroteOff?.(b);
    this.wrecks.delete(id);
    this.retire(id);
    this.stranded = 0;
    if (app.world.body(this.lastBase)) this.build = { base: this.lastBase, done: 0 };
  }

  /** The build is done: the new robot goes into the world (it appears once the action applies). */
  private finishBuild() {
    const app = this.app, base = this.build!.base;
    this.build = null;
    if (!app.world.body(base)) return;
    app.action({ kind: 'build', market: base, pilot: true });
    this.respawn = { step: app.world.step };
  }
}
