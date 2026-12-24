// Planning a trip by its arrival (LabSettings.editor 'draft' with Rules.trips):
// the player picks a body and slides the moment to be there, and this finds the
// departure and burn. It owns no plan of its own: what it finds goes into the
// app's draft, and is flown whole by the app's forecast before it can be launched.
//
// Work goes a slice a frame: a rough answer for every arrival at once, then
// each worked out in full, the one asked for first. No DOM, no canvas.

import type { App } from './app';
import type { Draft } from './draft';
import { payloadFor } from '../game/lanevariants';
import { aim, roughTrip, Sky, startOf, STEPS, type Cell, type Start, type Trip } from '../game/trips';
import type { SimEvent } from '../sim/world';

/** Arrivals offered, s after now, one a second. */
export const FIRST = 6, LAST = 90;
/** Shortest and longest flights looked at, s; and between departures. */
const FLY_MIN = 5, FLY_MAX = 60, DEP_EVERY = 1.5;
/** Ways home are looked for this long after the robot is loaded, s, one departure for each `HOME_EVERY`. */
const HOME_WAIT = 45, HOME_EVERY = 3;
/** Rough departures worked out in full for each arrival. */
const TRY = 2;

export interface Option {
  arr: number;
  /** Rough departures, cheapest first. */
  rough: Cell[];
  /** undefined: not worked out yet. null: there is no such trip. */
  trip: Trip | null | undefined;
}

export interface Verdict {
  /** Fuel the trip takes, and the cheapest way home from there soon after (0 when it is home; null: none known). */
  fuel: number;
  home: number | null;
  /** Out from home: ore there is room for beside the fuel. Otherwise what is left in the tank once landed (and, on a rock, kept back for the way home). */
  room: number;
  ok: boolean;
}

export class TripDesk {
  /** From the draft: who, where to, from when. */
  private key = '';
  private sky!: Sky;
  private start: Start | null = null;
  private pad!: Start;
  private soonest = 0;
  options: Option[] = [];
  /** Ways home by departure, cheapest found for each; undefined: not worked out yet. */
  private homes: { rough: Cell; trip: Trip | null | undefined }[] = [];
  private queue: Option[] = [];
  /** The arrival asked for, a step. -1: not yet. */
  arr = -1;
  /** The player has chosen; until then the best trip known is shown. */
  touched = false;
  /** Leave at once, not at the best moment. */
  leaveNow = false;
  /** What is in the draft. */
  trip: Trip | null = null;
  /** The way home from it, drawn: x, y by the star. */
  homePath: number[] = [];
  private homeFor = '';
  /** Bumped whenever something shown changes. */
  version = 0;

  constructor(private app: App) {}

  static on(app: App): boolean { return app.settings.rules.trips && app.settings.lab?.editor === 'draft'; }

  /** The tank it will leave with. */
  private get tank(): number {
    const a = this.app, b = a.world.body(a.draft!.ship)!;
    return this.outbound ? a.settings.rules.tank : b.fuel;
  }
  /** Leaving a market, where fuel and hold are chosen. */
  get outbound(): boolean { return !!this.start && this.start.host >= 0 && !!this.app.rules.market(this.app.game, this.start.host); }
  private isHome(id: number): boolean { return !!this.app.rules.market(this.app.game, id); }
  private get home(): number { return this.app.game.markets[0]?.body ?? -1; }

  /** Starts over when the draft is for another robot, body or moment. */
  private sync(d: Draft) {
    const key = `${d.ship}:${d.target}:${d.baseStep}:${d.revision}:${this.leaveNow}`;
    if (key === this.key) return;
    this.key = key;
    this.version++;
    this.options = []; this.homes = []; this.queue = [];
    this.trip = null; this.homePath = []; this.homeFor = '';
    const a = this.app, R = a.settings.rules, b = a.world.body(d.ship)!;
    let w = a.world;
    if (!b.attach && d.wait > 0) {
      // A burn under way: the trip starts where it leaves the robot.
      w = a.world.reduced([d.ship]);
      const sink: SimEvent[] = [];
      for (let k = 0; k < d.wait; k++) { w.stepOnce(sink); sink.length = 0; }
    }
    this.sky = new Sky(w);
    this.start = startOf(w, d.ship);
    if (!this.start || d.target < 0 || !this.sky.knows(d.target)) return;
    const docked = !this.start.free;
    // At home it fills up first; what it won't take is pumped back out before it goes.
    const fill = this.outbound ? Math.ceil((Math.max(0, R.tank - b.fuel) / R.refuelRate) * STEPS) : 0;
    this.soonest = docked ? a.world.step + Math.max(6, fill + 6) : this.start.step;
    const now = a.world.step, last = docked && !this.leaveNow ? now + (LAST - FLY_MIN) * STEPS : this.soonest;
    for (let s = FIRST; s <= LAST; s++) {
      const arr = now + s * STEPS, cs: Cell[] = [];
      for (let dep = this.soonest; dep <= last && dep <= arr - FLY_MIN * STEPS; dep += DEP_EVERY * STEPS) {
        if (arr - dep > FLY_MAX * STEPS && docked) continue;
        const c = roughTrip(this.sky, this.start, d.target, Math.round(dep), arr);
        if (c && c.fuel < this.tank + 6) cs.push(c);
      }
      cs.sort((p, q) => p.fuel - q.fuel);
      const rough: Cell[] = [];
      for (const c of cs) { if (rough.length >= TRY) break; if (rough.every((q) => Math.abs(q.dep - c.dep) > 2.5 * STEPS)) rough.push(c); }
      this.options.push({ arr, rough, trip: rough.length ? undefined : null });
    }
    if (!this.isHome(d.target)) {
      this.pad = { host: d.target, dist: this.sky.body(d.target)!.radius * 1.5, free: null, step: now };
      for (let s = FIRST; s < LAST + HOME_WAIT; s += HOME_EVERY) {
        let best: Cell | null = null;
        for (let f = 8; f <= 45; f += 2.5) {
          const c = roughTrip(this.sky, this.pad, this.home, now + s * STEPS, Math.round(now + (s + f) * STEPS));
          if (c && (!best || c.fuel < best.fuel)) best = c;
        }
        if (best) this.homes.push({ rough: best, trip: undefined });
      }
    }
    // Coarse to fine, so the whole shape is there early.
    for (const every of [8, 4, 2, 1]) this.options.forEach((o, i) => { if (o.trip === undefined && i % every === 0 && !this.queue.includes(o)) this.queue.push(o); });
    if (!this.touched || this.arr < now + FIRST * STEPS) { this.arr = -1; this.touched = false; }
  }

  /** The cheapest way home for a robot landing at `arr`: worked out in full where it has been, rough elsewhere. */
  private homeFrom(arr: number): { rough: Cell; trip: Trip | null | undefined } | null {
    const R = this.app.settings.rules, from = arr + (R.cargoCap / R.mineRate + 1) * STEPS;
    let best: { rough: Cell; trip: Trip | null | undefined } | null = null, v = Infinity;
    for (const h of this.homes) {
      if (h.trip === null || h.rough.dep < from || h.rough.dep > from + HOME_WAIT * STEPS) continue;
      const f = h.trip?.fuel ?? h.rough.fuel;
      if (f < v) { v = f; best = h; }
    }
    return best;
  }

  verdict(t: { arr: number; fuel: number }): Verdict {
    const R = this.app.settings.rules, d = this.app.draft!, tank = this.tank;
    if (this.isHome(d.target)) return { fuel: t.fuel, home: 0, room: tank - t.fuel, ok: t.fuel <= tank - 0.05 };
    const h = this.homeFrom(t.arr), home = h ? h.trip?.fuel ?? h.rough.fuel : null;
    const need = t.fuel + (home ?? Infinity) + R.reserve;
    const hold = this.outbound ? Math.min(payloadFor(R, need), this.app.rules.deposit(this.app.game, d.target)?.ore ?? 0) : tank - need;
    return { fuel: t.fuel, home, room: Math.max(0, hold), ok: need <= tank && (!this.outbound || hold >= 1) };
  }

  /** An option's trip as far as it is known. */
  known(o: Option): { dep: number; arr: number; fuel: number } | null { return o.trip === undefined ? o.rough[0] ?? null : o.trip; }

  /** Everything has been worked out in full. */
  get done(): boolean { return !this.queue.length && this.homes.every((h) => h.trip !== undefined); }

  /**
   * What is in the draft stays as it is until the player changes it: the ways home (which set the load) are all known,
   * and so is every other arrival when the choice is not the player's. Nothing can be launched before, or a
   * press on Launch could meet a plan that has just changed.
   */
  get settled(): boolean { return this.homes.every((h) => h.trip !== undefined) && (this.touched || this.queue.length <= this.options.length / 2); }

  /** Once a frame while there is a draft. `more`: time is left. */
  work(more: () => boolean) {
    const d = this.app.draft;
    if (!d) { this.key = ''; return; }
    this.sync(d);
    if (!this.start || !this.options.length) return;
    if (this.arr >= 0 && (!this.trip || this.trip.arr !== this.arr)) this.choose(this.arr);
    let did = false;
    const kept = this.settled && !this.why();
    const accel = this.app.t.accel;
    while (more()) {
      const h = this.homes.find((q) => q.trip === undefined), o = this.queue[0];
      // The first look at the arrivals, then the ways home, then the rest.
      if (o && (!h || this.queue.length > this.options.length * 0.8)) {
        this.queue.shift();
        let best: Trip | null = null;
        for (const c of o.rough) {
          const t = aim(this.sky, this.start, d.target, c.dep, c.arr, accel);
          if (t && (!best || t.fuel < best.fuel)) best = t;
        }
        o.trip = best;
      } else if (h) h.trip = aim(this.sky, this.pad, this.home, h.rough.dep, h.rough.arr, accel);
      else break;
      did = true;
    }
    if (did) this.version++;
    if (!this.touched && !kept && (did || !this.trip)) {
      // Unasked: the most ore (or, going home, the soonest that the tank covers).
      let best: Option | null = null, v = -Infinity;
      for (const o of this.options) {
        const t = o.trip;
        if (!t) continue;
        const q = this.verdict(t), n = q.ok ? (this.outbound ? q.room - (o.arr - this.app.world.step) / STEPS / 20 : -o.arr) : -1e9 - t.fuel;
        if (n > v) { v = n; best = o; }
      }
      if (best && best.arr !== this.arr) this.choose(best.arr);
    }
    // The load follows what is known of the way home.
    if (this.trip) this.setLoad();
    this.drawHome();
  }

  /** Works out the trip for an exact arrival and puts it in the draft. Where there is none, the draft holds none. */
  private choose(arr: number) {
    const now = this.app.world.step, d = this.app.draft!, accel = this.app.t.accel;
    this.arr = arr;
    const i = Math.round((arr - now) / STEPS) - FIRST;
    let trip: Trip | null = null;
    // From the neighbours' trips, nearest first: a small change of arrival is a small change of burn.
    const near = [i, i - 1, i + 1].map((k) => this.options[k]).filter((o): o is Option => !!o);
    for (const o of near) {
      for (const c of o.trip ? [o.trip] : o.trip === undefined ? o.rough : []) {
        const t = c.arr === arr && 'to' in c ? (c as Trip) : aim(this.sky, this.start!, d.target, c.dep, arr, accel, 'to' in c ? { x: c.bx, y: c.by } : undefined);
        if (t && (!trip || t.fuel < trip.fuel)) trip = t;
      }
      if (trip) break;
    }
    this.trip = trip ?? { from: -1, to: d.target, dep: now, arr, bx: 0, by: 0, fuel: 0 };
    this.version++;
    this.app.editDraft((q) => {
      q.burn = { x: this.trip!.bx, y: this.trip!.by };
      q.wait = trip ? trip.dep - now : q.wait;
      q.pad = trip && !this.start!.free ? Math.atan2(trip.by, trip.bx) : undefined;
      q.node = null;
      q.sel = 'burn';
    });
    this.setLoad();
  }

  /** There is a trip for the arrival asked for. */
  get found(): boolean { return !!this.trip && Math.hypot(this.trip.bx, this.trip.by) > 0; }

  private setLoad() {
    const d = this.app.draft!, R = this.app.settings.rules;
    let load = 0;
    if (this.outbound && this.found) {
      const v = this.verdict(this.trip!);
      load = Math.min(R.tank, v.fuel + (v.home ?? 0) + R.reserve);
    }
    if (Math.abs((d.load ?? 0) - load) > 0.05) this.app.editDraft((q) => { q.load = load; });
  }

  private drawHome() {
    const t = this.trip, h = t && this.found && !this.isHome(t.to) ? this.homeFrom(t.arr) : null;
    const key = h?.trip ? `${h.trip.dep}:${h.trip.arr}` : '';
    if (key === this.homeFor) return;
    this.homeFor = key;
    this.homePath = [];
    if (h?.trip) aim(this.sky, this.pad, this.home, h.trip.dep, h.trip.arr, this.app.t.accel, { x: h.trip.bx, y: h.trip.by }, this.homePath);
  }

  /** The player asks for an arrival, s from now. */
  setArrival(sec: number) {
    const now = this.app.world.step;
    if (!this.app.draft || !this.options.length) return;
    this.touched = true;
    const arr = Math.round(now + Math.max(FIRST, Math.min(LAST, sec)) * STEPS);
    if (arr !== this.arr) this.choose(arr);
  }
  /** s from now, or -1. */
  get arrival(): number { return this.arr < 0 ? -1 : (this.arr - this.app.world.step) / STEPS; }

  /** What keeps the launch off, in words; '' when nothing does. */
  why(): string {
    const a = this.app, d = a.draft;
    if (!d) return '';
    if (d.target < 0) return 'Tap a rock to go to';
    if (!this.options.length) return 'No trips from here';
    if (!this.trip) return this.done ? 'No trip there in the next minute and a half' : 'Looking for trips…';
    if (!this.settled) return 'Looking for trips…';
    const name = a.look(d.target).name;
    if (!this.found) return `No trip gets to ${name} just then`;
    const v = this.verdict(this.trip);
    if (v.fuel > this.tank) return `Not enough fuel to be at ${name} by then`;
    if (v.home === null) return `No way home found from ${name} after that`;
    if (!v.ok) return this.outbound && v.fuel + v.home + a.settings.rules.reserve <= this.tank ? 'No room left for ore' : 'Would not leave enough to get home';
    return '';
  }
}
