// A run: the engine world + game state, a log of player inputs, and periodic
// snapshots. Rewind and undo restore the nearest snapshot and replay the log
// (handoff "Timeline"). Robot inputs are not logged: the game rules regenerate
// them deterministically on replay.

import type { Input, SimEvent, World } from '../sim/world';
import { remaining, type CourseInput } from './course';
import { cloneGame, Game, type GameAction, type GameState } from './rules';

export type LogEntry =
  | { seq: number; step: number; type: 'input'; input: Input }
  | { seq: number; step: number; type: 'action'; action: GameAction };

interface Snapshot {
  step: number;
  world: World;
  game: GameState;
  carry: Input[];
}

/** A whole session at one moment, kept by the caller (Session.checkpoint): thinning the snapshots can't lose it. */
export interface Checkpoint extends Snapshot {
  log: LogEntry[];
  seq: number;
}

export interface SessionPolicy {
  /** Snapshot every this many steps (120 = 1 game s). */
  interval: number;
  /** Most snapshots kept; beyond this the older half is thinned. */
  maxSnapshots: number;
}

export class Session {
  world: World;
  game: GameState;
  log: LogEntry[] = [];
  snaps: Snapshot[] = [];
  private seq = 0;
  /** Inputs the game generated for the next step. */
  private carry: Input[] = [];
  /** Bumped on rewind/undo/restore so the app can drop cached predictions/trails. */
  revision = 0;
  /** Furthest step reached. Below it (after a rewind) logged entries ≥ now are an abandoned-to-be future. */
  horizon = 0;

  constructor(world: World, game: GameState, public rules: Game, public policy: SessionPolicy = { interval: 120, maxSnapshots: 400 }) {
    this.world = world;
    this.game = game;
    this.horizon = world.step;
    this.snaps.push({ step: world.step, world: world.clone(), game: cloneGame(game), carry: [] });
  }

  get step() { return this.world.step; }
  get earliest() { return this.snaps[0].step; }

  /** Advances `n` steps; returns the events (engine) produced. */
  advance(n: number, events: SimEvent[] = []): SimEvent[] {
    for (let k = 0; k < n; k++) {
      this.stepOnce(this.world, this.game, events);
      if (this.world.step % this.policy.interval === 0) this.snapshot();
    }
    if (this.world.step > this.horizon) this.horizon = this.world.step;
    return events;
  }

  private stepOnce(w: World, g: GameState, events: SimEvent[]) {
    // 1. Inputs the game produced last step (refuel etc).
    for (const c of this.carry) { c.step = w.step; w.schedule(c); }
    this.carry = [];
    // 2. Logged player entries due now, in commit order.
    for (const e of this.log) {
      if (e.step !== w.step) continue;
      if (e.type === 'input') {
        try { w.schedule(e.input); } catch { /* a ship that no longer exists */ }
        this.rules.onPlayerInput(g, w, e.input);
      } else {
        for (const i of this.rules.apply(g, w, e.action)) w.schedule(i);
      }
    }
    // 3. Robots.
    for (const i of this.rules.preStep(g, w)) w.schedule(i);
    // 4. Physics.
    const from = events.length;
    w.stepOnce(events);
    // 5. Rules after physics.
    this.carry = this.rules.postStep(g, w, events, from);
  }

  private snapshot() {
    const last = this.snaps[this.snaps.length - 1];
    if (last.step >= this.world.step) return;
    this.snaps.push({ step: this.world.step, world: this.world.clone(), game: cloneGame(this.game), carry: this.carry.map((c) => ({ ...c })) });
    if (this.snaps.length > this.policy.maxSnapshots) {
      // Thin the older half to every other snapshot.
      const half = this.snaps.length >> 1;
      const keep: Snapshot[] = [];
      for (let i = 0; i < this.snaps.length; i++) if (i >= half || i % 2 === 0) keep.push(this.snaps[i]);
      this.snaps = keep;
    }
  }

  /** Commits a player engine input at its step (≥ now). Later logged entries are an abandoned future and are dropped. */
  commitInput(input: Input) {
    this.truncateFuture();
    this.log.push({ seq: this.seq++, step: input.step, type: 'input', input });
    this.log.sort((a, b) => a.step - b.step || a.seq - b.seq);
  }

  commitAction(action: GameAction) {
    this.truncateFuture();
    this.log.push({ seq: this.seq++, step: this.world.step, type: 'action', action });
    this.log.sort((a, b) => a.step - b.step || a.seq - b.seq);
  }

  /** Drop logged entries after a rewind point (they'd replay into a future the player is rewriting). */
  private truncateFuture() {
    const now = this.world.step;
    if (now >= this.horizon) return;
    this.horizon = now;
    const before = this.log.length;
    this.log = this.log.filter((e) => e.step < now);
    this.dropFutureSnaps();
    if (this.log.length !== before) this.revision++;
  }

  /**
   * Player inputs still to come (for previews): logged ones for steps ≥ now, and what is left of the
   * players' courses, with courses logged but not yet applied standing in for the ones they replace.
   * `without`: a ship whose course is left out (one being drawn up again).
   */
  futureInputs(without = -1): Input[] {
    const out: Input[] = [], now = this.world.step;
    let course: CourseInput[] = remaining(this.game.courses);
    for (const e of this.log) {
      if (e.step < now) continue;
      if (e.type === 'input') out.push(e.input);
      else if (e.action.kind === 'course' || e.action.kind === 'cancelCourse') {
        const a = e.action;
        course = course.filter((i) => i.ship !== a.ship || i.step < e.step);
        if (a.kind === 'course') course.push(...a.inputs);
      }
    }
    if (without >= 0) course = course.filter((i) => i.ship !== without);
    // As the session flies them: at one step, logged inputs first, then courses.
    return course.length ? [...out, ...course].sort((a, b) => a.step - b.step) : out;
  }

  /** Inputs the rules made for the very next step (refuelling): a preview that must match a commit made now starts with these. */
  carried(): Input[] {
    return this.carry.map((c) => ({ ...c, step: this.world.step }));
  }

  /**
   * The fuel inputs a ship gets from now to `until` (a burn's step): what is carried, and while it sits at a
   * market all the refuelling to come, which a preview of a later departure needs. The rules themselves are run, on a copy holding just this ship. `taken`: it is a robot the player would take over.
   */
  refuels(ship: number, until: number, taken = false): Input[] {
    const b = this.world.body(ship), out: Input[] = [];
    if (!b?.attach || !this.rules.market(this.game, b.attach.host)) return this.carried().filter((i) => i.kind === 'fuel' && i.ship === ship);
    const g = cloneGame(this.game), w = this.world.reduced([ship]), sink: SimEvent[] = [];
    g.ships = g.ships.filter((s) => s.id === ship);
    g.builds = []; g.courses = []; g.loops = [];
    const rules = new Game({ ...this.rules.rules, lanes: false, buildEvery: 0 });
    // What is logged for this very step, and the take-over a launch would make, come before it.
    for (const e of this.log) if (e.step === w.step && e.type === 'action' && (e.action.kind === 'load' || e.action.kind === 'pilot')) rules.apply(g, w, e.action);
    if (taken) rules.apply(g, w, { kind: 'pilot', ship });
    let carry = this.carried();
    for (let idle = 0; w.step <= until && idle < 2;) {
      const mine = carry.filter((i) => i.kind === 'fuel' && i.ship === ship);
      idle = mine.length ? 0 : idle + 1; // the tank is as full as it gets
      for (const i of mine) { const c = { ...i, step: w.step }; out.push(c); w.schedule({ ...c }); }
      sink.length = 0;
      w.stepOnce(sink);
      carry = rules.postStep(g, w, sink, 0);
    }
    return out;
  }

  /** Everything needed to come back to this moment, however long the session runs on. */
  checkpoint(): Checkpoint {
    return {
      step: this.world.step, world: this.world.clone(), game: cloneGame(this.game), carry: this.carry.map((c) => ({ ...c })),
      log: this.log.filter((e) => e.step < this.world.step), seq: this.seq,
    };
  }

  /** Goes back to a checkpoint of this session: nothing committed or done since is left. */
  restore(c: Checkpoint) {
    this.world = c.world.clone();
    this.game = cloneGame(c.game);
    this.carry = c.carry.map((x) => ({ ...x }));
    this.log = c.log.slice();
    this.seq = c.seq;
    this.horizon = c.step;
    this.snaps = this.snaps.filter((s) => s.step < c.step);
    this.snaps.push({ step: c.step, world: this.world.clone(), game: cloneGame(this.game), carry: this.carry.map((x) => ({ ...x })) });
    this.revision++;
  }

  /** Restores the state at `target` (clamped to history). */
  rewindTo(target: number) {
    target = Math.max(target, this.earliest);
    if (target === this.world.step) return;
    let k = this.snaps.length - 1;
    while (k > 0 && this.snaps[k].step > target) k--;
    const s = this.snaps[k];
    this.world = s.world.clone();
    this.game = cloneGame(s.game);
    this.carry = s.carry.map((c) => ({ ...c }));
    const sink: SimEvent[] = [];
    while (this.world.step < target) {
      this.stepOnce(this.world, this.game, sink);
      sink.length = 0;
    }
    // Snapshots past the new present stay valid (same log) until a new commit truncates.
    this.revision++;
  }

  /** Drops snapshots after now (called once a new future is committed). */
  private dropFutureSnaps() {
    while (this.snaps.length > 1 && this.snaps[this.snaps.length - 1].step > this.world.step) this.snaps.pop();
  }

  /** Takes back the most recently committed entry: rewinds to its step and removes it. */
  undo(): boolean {
    if (!this.log.length) return false;
    let last = 0;
    for (let i = 1; i < this.log.length; i++) if (this.log[i].seq > this.log[last].seq) last = i;
    const e = this.log[last];
    if (e.step < this.earliest) return false;
    this.rewindTo(Math.min(e.step, this.world.step));
    this.log.splice(this.log.indexOf(e), 1);
    this.dropFutureSnaps();
    this.revision++;
    return true;
  }
}
