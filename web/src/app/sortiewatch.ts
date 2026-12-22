// The one robot of the single-ship experiments (LabSettings.oneShip). Unlike
// RobotWatch nothing is written off or rebuilt: a crash, an empty tank with
// nowhere to land, or a robot lost in the dark stops the clock and leaves
// the retry button to the player.

import type { App } from './app';
import type { RobotKnobs } from './arcadeplay';
import { AttachMode, Kind, type SimEvent } from '../sim/world';

export class SortieWatch {
  player: number;
  /** The player tapped empty space: no path or fuel path shown until they tap the robot. */
  deselected = false;
  looking = -1;
  private stranded = 0;
  private lastT: number;

  constructor(private app: App, private knobs: RobotKnobs, private onFail: (why: 'crash' | 'stranded' | 'lost') => void = () => {}) {
    this.player = app.game.pilot;
    this.lastT = app.realTime;
    app.selected = this.player;
  }

  takeOver(_id: number) { this.deselected = false; }

  tapped(hit: number) {
    if (hit < 0) { this.deselected = true; this.app.selected = -1; }
    else if (this.app.world.body(hit)?.kind === Kind.Ship) { this.deselected = false; this.app.selected = hit; }
  }

  events(_evs: SimEvent[]) {}

  /** Once a frame, after app.tick. */
  update() {
    const app = this.app, K = this.knobs, dt = app.realTime - this.lastT;
    this.lastT = app.realTime;
    const b = app.world.body(this.player);
    // The clock stands still while a plan is drawn up: nothing new can have gone wrong.
    if (!b || app.draft) return;
    const crashed = b.attach?.mode === AttachMode.Crash;
    if (app.failed) {
      // Rewound to before it went wrong.
      if (app.failed === 'crash' && !crashed) app.failed = null;
      return;
    }
    if (crashed) { this.fail('crash'); return; }
    if (!this.deselected && app.selected !== this.player) app.selected = this.player;
    if (!b.attach && Math.hypot(b.x, b.y) > app.built.extent * K.lostExtents) { this.fail('lost'); return; }
    let stuck = false;
    if (b.fuel < K.emptyFuel) {
      const host = b.attach ? app.world.body(b.attach.host) : undefined;
      if (host) stuck = !app.rules.market(app.game, host.id);
      else {
        // Adrift: its own path (shown again, to judge it by) reaches nothing.
        this.deselected = false;
        stuck = app.selected === this.player && !!app.coastPred && app.coastFollow.complete
          && !app.coastReadouts.some((r) => r.kind === 'dock' || r.kind === 'collision');
      }
    }
    if (!stuck) { this.stranded = 0; return; }
    if (!app.paused) this.stranded += dt;
    if (this.stranded > K.strandedDelay) this.fail('stranded');
  }

  private fail(why: 'crash' | 'stranded' | 'lost') {
    this.stranded = 0;
    this.app.failed = why;
    this.app.fast = false;
    this.onFail(why);
  }
}
