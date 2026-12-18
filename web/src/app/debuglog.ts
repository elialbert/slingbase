// Console diagnostics for chasing the "stuck burning at a trojan" bug.
// Logs every ship engine event with the ship's state, and warns (once per
// burn) when a free ship has been burning for over STUCK_SEC game seconds,
// with a full dump. `slingDebug.dump(id)` in the console prints the same
// dump on demand; `slingDebug.app` is the App.
// Read-only: never mutates the world or the game.

import type { App } from './app';
import { STEPS_PER_SEC } from './app';
import { Kind, type SimEvent } from '../sim/world';

/** A burn running longer than this (game seconds) gets a full dump. */
const STUCK_SEC = 8;

const SHIP_EVENTS = new Set(['launched', 'burnStart', 'burnEnd', 'dockBraking', 'dockFailed', 'docked', 'outOfFuel', 'inputDiscarded']);

export function installDebugLog(app: App) {
  /** Ship id → step its current burn streak began. */
  const burnSince = new Map<number, number>();
  const warned = new Set<number>();
  const name = (id: number) => (id >= 0 ? `${app.look(id).name}#${id}` : '-');

  function shipState(id: number) {
    const w = app.world;
    const b = w.body(id);
    if (!b) return { id, gone: true };
    const host = b.attach ? w.body(b.attach.host) : undefined;
    const dep = b.departing >= 0 ? w.body(b.departing) : undefined;
    const tgt = b.target >= 0 ? w.body(b.target) : undefined;
    const rel = (o: typeof b | undefined) => o && { d: +Math.hypot(b.x - o.x, b.y - o.y).toFixed(4), v: +Math.hypot(b.vx - o.vx, b.vy - o.vy).toFixed(4), capture: +w.captureRadius(o).toFixed(3), radius: o.radius, mass: o.mass, base: o.base, attach: o.attach };
    return {
      step: w.step,
      ship: name(id),
      attach: b.attach && { ...b.attach, host: name(b.attach.host) },
      target: name(b.target), toTarget: rel(tgt),
      departing: name(b.departing), toDeparting: rel(dep),
      host: host && name(host.id),
      dockState: b.dockState, brakeSpent: b.brakeSpent, fuel: b.fuel,
      pos: [b.x, b.y], vel: [b.vx, b.vy],
      burns: w.burns.filter((u) => u.ship === id).map((u) => ({ ...u, brake: u.brake !== undefined ? name(u.brake) : undefined })),
      game: app.rules.ship(app.game, id),
    };
  }

  function dump(id: number) {
    const w = app.world;
    console.log('[sling] dump', shipState(id));
    console.log('[sling] pending engine inputs', w.pending.filter((p) => !('ship' in p) || p.ship === id).map((p) => ({ ...p })));
    console.log('[sling] last player log entries', app.session.log.slice(-12));
  }

  (window as unknown as { slingDebug: unknown }).slingDebug = { app, dump, state: shipState };

  return {
    /** Engine events of one frame. */
    events(evs: SimEvent[]) {
      for (const e of evs) {
        if (SHIP_EVENTS.has(e.type) && 'ship' in e) {
          const extra = 'body' in e ? ` ${name(e.body)}` : '';
          console.log(`[sling] ${e.type}${extra} @${e.step}`, e, shipState(e.ship));
        } else if (e.type === 'collision' && app.world.body(e.body)?.kind !== Kind.Massive) {
          console.log(`[sling] collision ${name(e.body)} → ${name(e.with)} @${e.step}`, e);
        }
      }
    },
    /** Once per frame: watchdog for burns that never end. */
    frame() {
      const w = app.world;
      const step = w.step;
      for (const s of app.game.ships) {
        const burning = w.isBurning(s.id);
        if (!burning) { burnSince.delete(s.id); warned.delete(s.id); continue; }
        const since = burnSince.get(s.id);
        if (since === undefined || since > step) { burnSince.set(s.id, step); warned.delete(s.id); continue; }
        if (!warned.has(s.id) && step - since > STUCK_SEC * STEPS_PER_SEC) {
          warned.add(s.id);
          console.warn(`[sling] ${name(s.id)} has been burning for ${((step - since) / STEPS_PER_SEC).toFixed(1)} s`);
          dump(s.id);
        }
      }
    },
  };
}
