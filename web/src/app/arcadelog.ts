// Console telemetry for arcade, alongside debuglog.ts (which logs every
// engine event). This one checks expectations: whenever a flight starts (the
// player lets go of an aim, or a robot launches on its lane) it predicts where
// the flight ends, and when it does end it logs whether that matched, with a
// state dump if not. It also logs robots going red / clearing, pilot
// changes, lanes learned, deliveries and builds, and crashes into the body a
// robot just left. `arcadeDebug.flights` / `arcadeDebug.history` hold the
// recent records; `arcadeDebug.dump(id)` prints a robot's state.
// Read-only: never mutates the world or the game.

import type { App, Readout } from './app';
import { STEPS_PER_SEC } from './app';
import { predict } from '../sim/predict';
import { AttachMode, Kind, type SimEvent } from '../sim/world';

/** How far ahead (game seconds) a flight's outcome is predicted. */
const HORIZON_SEC = 40;
/** Records kept for arcadeDebug.history. */
const HISTORY = 300;

interface Outcome { kind: 'docked' | 'collision' | 'none'; body: number; step: number }

interface Flight {
  ship: number;
  /** 'aim': the player let go of an aim; 'auto': a robot launched on its lane. */
  by: 'aim' | 'auto';
  from: number;
  at: number;
  /** What the engine expects, predicted when the flight started. */
  expect: Outcome;
  /** For an aim: what the preview showed on the last frame before letting go. */
  shown?: Outcome;
  /** Docks refused along the predicted path. */
  refusals: string[];
  input?: unknown;
}

export function installArcadeLog(app: App) {
  const name = (id: number) => (id >= 0 ? `${app.look(id).name}#${id}` : '-');
  const flights = new Map<number, Flight>();
  const history: unknown[] = [];
  const red = new Map<number, boolean>();
  let pilot = app.game.pilot;

  const keep = (r: unknown) => { history.push(r); if (history.length > HISTORY) history.shift(); };
  const log = (msg: string, ...rest: unknown[]) => { console.log(`[arcade] ${msg}`, ...rest); keep({ step: app.world.step, msg, rest }); };
  const fmt = (o: Outcome) => o.kind === 'none' ? `nothing in ${HORIZON_SEC}s` : `${o.kind === 'docked' ? 'dock at' : 'crash into'} ${name(o.body)} @${o.step}`;

  function state(id: number) {
    const w = app.world;
    const b = w.body(id);
    if (!b) return { id, gone: true };
    const s = app.rules.ship(app.game, id);
    const near = w.massive.map((k) => w.bodies[k])
      .map((o) => ({ body: name(o.id), d: +Math.hypot(b.x - o.x, b.y - o.y).toFixed(2), v: +Math.hypot(b.vx - o.vx, b.vy - o.vy).toFixed(2), capture: +w.captureRadius(o).toFixed(2), radius: o.radius, base: o.base }))
      .sort((p, q) => p.d - q.d).slice(0, 3);
    return {
      step: w.step, ship: name(id), pilot: id === app.game.pilot,
      attach: b.attach && { host: name(b.attach.host), mode: b.attach.mode === AttachMode.Crash ? 'crash' : 'dock' },
      departing: name(b.departing), dockState: b.dockState, fuel: +b.fuel.toFixed(2),
      pos: [b.x, b.y], vel: [b.vx, b.vy], near,
      burns: w.burns.filter((u) => u.ship === id).map((u) => ({ ...u })),
      game: s && { auto: s.auto, fly: s.fly, orders: s.orders, orderIdx: s.orderIdx, cargo: s.cargo, trips: s.trips, lastSkip: s.lastSkip, rec: !!s.rec },
      inTrouble: s ? app.rules.inTrouble(app.game, w, s) : undefined,
    };
  }

  function dump(id: number) {
    console.log('[arcade] dump', state(id));
    console.log('[arcade] pending engine inputs', app.world.pending.filter((p) => !('ship' in p) || p.ship === id).map((p) => ({ ...p })));
    console.log('[arcade] flight', flights.get(id));
  }

  /** Where the engine expects `ship`'s flight to end, given every input logged so far. */
  function expect(ship: number): { outcome: Outcome; refusals: string[] } {
    const w = app.world;
    const p = predict(w, app.session.futureInputs(), Math.round(HORIZON_SEC * STEPS_PER_SEC), 60, [ship]);
    const refusals: string[] = [];
    for (const e of p.events) {
      if (e.type === 'dockFailed' && e.ship === ship) refusals.push(`${name(e.body)} ${e.reason} need ${e.need.toFixed(1)} @${e.step}`);
      if (e.type === 'docked' && e.ship === ship) return { outcome: { kind: 'docked', body: e.body, step: e.step }, refusals };
      if (e.type === 'collision' && e.body === ship) return { outcome: { kind: 'collision', body: e.with, step: e.step }, refusals };
    }
    return { outcome: { kind: 'none', body: -1, step: -1 }, refusals };
  }

  function shownOf(rs: Readout[]): Outcome {
    const r = rs.find((x) => x.kind === 'dock' || x.kind === 'collision');
    return r ? { kind: r.kind === 'dock' ? 'docked' : 'collision', body: r.body, step: r.step } : { kind: 'none', body: -1, step: -1 };
  }

  function start(ship: number, by: 'aim' | 'auto', from: number, extra: Partial<Flight> = {}) {
    const { outcome, refusals } = expect(ship);
    const f: Flight = { ship, by, from, at: app.world.step, expect: outcome, refusals, ...extra };
    flights.set(ship, f);
    const shown = f.shown && (f.shown.kind !== outcome.kind || f.shown.body !== outcome.body) ? ` (preview showed ${fmt(f.shown)}!)` : '';
    log(`${name(ship)} ${by === 'aim' ? 'aimed' : 'launched on its lane'} from ${name(from)}: expect ${fmt(outcome)}${shown}`, f);
    if (f.shown && shown) dump(ship);
  }

  function end(ship: number, got: Outcome) {
    const f = flights.get(ship);
    flights.delete(ship);
    const home = got.kind === 'collision' && f && got.body === f.from ? ' — into the body it just left' : '';
    if (!f) { log(`${name(ship)} ${fmt(got)} (no flight on record)${home}`, state(ship)); return; }
    const same = f.expect.kind === got.kind && f.expect.body === got.body;
    if (same) log(`${name(ship)} ✓ ${fmt(got)} as expected${home}`);
    else {
      console.warn(`[arcade] ${name(ship)} ✗ ${fmt(got)}, expected ${fmt(f.expect)}${home}`, f);
      keep({ step: app.world.step, mismatch: f, got });
      dump(ship);
    }
  }

  (window as unknown as { arcadeDebug: unknown }).arcadeDebug = { app, dump, state, flights, history };

  return {
    /**
     * Call after the player lets go of an aim at robot `id` (the input is already committed). Not
     * app.game.pilot: grabbing another robot makes it the pilot only once the clock runs again.
     */
    aimed(id: number, committed: boolean, shown: Readout[]) {
      if (!committed) { log(`${name(id)} aim cancelled`); return; }
      const b = app.world.body(id);
      const log0 = app.session.log.filter((e) => e.type === 'input');
      start(id, 'aim', b?.attach?.host ?? flights.get(id)?.from ?? b?.departing ?? -1, { shown: shownOf(shown), input: log0[log0.length - 1]?.input });
    },
    /** Engine events of one frame. */
    events(evs: SimEvent[]) {
      for (const e of evs) {
        if (e.type === 'launched' && e.ship !== app.game.pilot) start(e.ship, 'auto', e.body);
        else if (e.type === 'docked') end(e.ship, { kind: 'docked', body: e.body, step: e.step });
        else if (e.type === 'collision' && app.world.body(e.body)?.kind === Kind.Ship) end(e.body, { kind: 'collision', body: e.with, step: e.step });
        else if (e.type === 'dockFailed') log(`${name(e.ship)} refused at ${name(e.body)}: ${e.reason}, need ${e.need.toFixed(1)}`);
        else if (e.type === 'outOfFuel') log(`${name(e.ship)} out of fuel`, state(e.ship));
      }
    },
    /** Once per frame, before notes are cleared. */
    frame() {
      const g = app.game;
      if (g.pilot !== pilot) { log(`pilot ${name(pilot)} → ${name(g.pilot)}`); pilot = g.pilot; }
      for (const n of g.notes) log(`note ${n.kind}`, n);
      for (const s of g.ships) {
        const now = app.rules.inTrouble(g, app.world, s);
        if (now !== (red.get(s.id) ?? false)) {
          red.set(s.id, now);
          if (now) { console.warn(`[arcade] ${name(s.id)} went red`, state(s.id)); keep({ step: app.world.step, red: s.id }); }
          else log(`${name(s.id)} cleared`);
        }
      }
    },
  };
}
