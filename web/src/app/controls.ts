// The experiments' few buttons: real DOM buttons over the canvas, so they
// have names, take keyboard focus and are finger-sized. Icons only, and each
// is there only while it does something. The legacy arcade shows none.

import type { App } from './app';
import { draftMoves } from './draft';
import { TripDesk } from './tripdesk';
import { payloadFor } from '../game/lanevariants';

export interface ControlHooks {
  edit(): void;
  launch(): void;
  cancel(): void;
  /** Back to the last departure, or a fresh lab when there is none (or retries are off). */
  again(): void;
  rewind(on: boolean): void;
}

const svg = (d: string) => `<svg viewBox="0 0 24 24" width="24" height="24" aria-hidden="true" focusable="false">${d}</svg>`;
const ICON = {
  edit: svg('<path d="M4 20l1-5L16 4l4 4L9 19z"/><path d="M13 7l4 4"/>'),
  launch: svg('<path d="M12 20V5"/><path d="M5 12l7-7 7 7"/>'),
  cancel: svg('<path d="M6 6l12 12M18 6L6 18"/>'),
  again: svg('<path d="M5 12a7 7 0 1 0 2.5-5.4"/><path d="M4 4v5h5"/>'),
  first: svg('<circle cx="6" cy="12" r="3" class="f"/><path d="M9 12h6" stroke-dasharray="2 2"/><circle cx="18" cy="12" r="3"/>'),
  later: svg('<circle cx="6" cy="12" r="3"/><path d="M9 12h6" stroke-dasharray="2 2"/><circle cx="18" cy="12" r="3" class="f"/>'),
  drop: svg('<circle cx="8" cy="12" r="3.5"/><path d="M15 9l6 6M21 9l-6 6"/>'),
  fast: svg('<path d="M4 6l7 6-7 6zM12 6l7 6-7 6z" class="f"/>'),
  rewind: svg('<path d="M20 6l-7 6 7 6zM12 6l-7 6 7 6z" class="f"/>'),
};

type Name = 'edit' | 'launch' | 'cancel' | 'again' | 'which' | 'drop' | 'fast' | 'rewind' | 'load';

export class Controls {
  readonly el = document.createElement('div');
  readonly status = document.createElement('div');
  private b = {} as Record<Name, HTMLButtonElement>;
  private last = '';
  private icon = 'first';

  constructor(private app: App, hooks: ControlHooks, parent: HTMLElement = document.body) {
    this.el.id = 'controls';
    const rows: Record<string, HTMLDivElement> = {};
    for (const side of ['top', 'left', 'right']) { rows[side] = document.createElement('div'); rows[side].className = `row ${side}`; this.el.append(rows[side]); }
    const add = (n: Name, side: string, icon: string, label: string, click?: () => void) => {
      const b = document.createElement('button');
      b.type = 'button';
      b.className = n;
      b.innerHTML = icon;
      b.setAttribute('aria-label', label);
      b.title = label;
      b.hidden = true;
      if (click) {
        b.addEventListener('click', click);
        // A finger's lift is the press, not the click after it: browsers make no click for a touch that
        // follows a quick drag (they take it for stopping a scroll), nor with another finger on the screen.
        let held = -1;
        b.addEventListener('pointerdown', (e) => { if (e.pointerType !== 'mouse') held = e.pointerId; });
        b.addEventListener('pointercancel', () => { held = -1; });
        b.addEventListener('pointerup', (e) => {
          if (e.pointerId !== held) return;
          held = -1;
          const r = b.getBoundingClientRect();
          if (e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom) click();
        });
        // And no click after it: by then another button may be in this one's place.
        b.addEventListener('touchend', (e) => { if (e.cancelable) e.preventDefault(); });
      }
      rows[side].append(b);
      this.b[n] = b;
    };
    add('again', 'top', ICON.again, 'Try this trip again', () => hooks.again());
    add('rewind', 'top', ICON.rewind, 'Rewind (hold)');
    add('cancel', 'left', ICON.cancel, 'Discard the plan', () => hooks.cancel());
    add('drop', 'left', ICON.drop, 'Remove the later burn', () => app.editDraft((d) => { d.node = null; d.sel = 'burn'; }));
    add('which', 'right', ICON.first, 'Edit the later burn', () => app.editDraft((d) => { if (d.node) d.sel = d.sel === 'node' ? 'burn' : 'node'; }));
    add('load', 'left', '', 'Fuel to leave with', () => {
      const R = app.settings.rules, s = app.rules.ship(app.game, app.game.pilot);
      if (!s) return;
      const now = app.rules.fuelGoal(s), step = R.tank / 4;
      app.action({ kind: 'load', ship: s.id, load: now - step >= step ? now - step : R.tank });
    });
    add('fast', 'right', ICON.fast, 'Fast coast to the next event', () => { app.fast = !app.fast; });
    add('edit', 'right', ICON.edit, 'Plan a burn', () => hooks.edit());
    add('launch', 'right', ICON.launch, 'Launch', () => hooks.launch());
    const r = this.b.rewind;
    for (const ev of ['pointerdown', 'pointerup', 'pointercancel', 'pointerleave']) r.addEventListener(ev, () => hooks.rewind(ev === 'pointerdown'));
    r.addEventListener('keydown', (e) => { if (e.key === 'Enter' || e.key === ' ') hooks.rewind(true); });
    r.addEventListener('keyup', () => hooks.rewind(false));
    r.addEventListener('blur', () => hooks.rewind(false));
    // Spoken always; seen only when something keeps the launch off (`why`): the rest is read off the path.
    this.status.id = 'status';
    this.status.setAttribute('role', 'status');
    this.el.append(this.status);
    parent.append(this.el);
  }

  /** Once a frame. Touches the DOM only when something changed. */
  update() {
    const a = this.app, X = a.settings.lab, d = a.draft;
    const on = X?.editor === 'draft';
    const me = a.world.body(a.game.pilot), s = a.rules.ship(a.game, a.game.pilot);
    const atHome = !!me?.attach && !!a.rules.market(a.game, me.attach.host);
    const trips = TripDesk.on(a);
    const loads = !!on && !trips && a.settings.rules.fuelLoads && atHome && !d && !!s && (a.selected < 0 || a.selected === s.id);
    const goal = s ? a.rules.fuelGoal(s) : 0;
    const show: Record<Name, boolean> = {
      edit: !!on && !d && !a.failed && !a.rewinding && a.editable() >= 0,
      launch: !!d, cancel: !!d, which: !!d?.node, drop: !!d?.node,
      again: !!X?.oneShip && !d && (!!a.failed || !atHome || a.game.deposits.every((q) => q.ore <= 1e-9)),
      fast: !!on && (X?.fastCoast ?? 0) > 0 && !d && !a.failed && (trips || !me?.attach || a.game.courses.some((c) => c.ship === me.id)),
      rewind: !!X?.rewind && !d,
      load: loads,
    };
    const state = `${Object.values(show).map(Number).join('')}|${a.draftReady}|${d?.sel}|${a.failed}|${a.fast}|${loads ? goal : ''}|${this.words()}|${!!this.why()}`;
    if (state === this.last) return;
    this.last = state;
    for (const n of Object.keys(show) as Name[]) this.b[n].hidden = !show[n];
    // aria-disabled, not disabled: focus stays put while a forecast fills in.
    this.b.launch.setAttribute('aria-disabled', String(!a.draftReady));
    this.b.fast.setAttribute('aria-pressed', String(a.fast));
    this.b.again.classList.toggle('call', !!a.failed);
    // Only when it changes: a button whose insides are replaced under a finger loses the press.
    const which = d?.sel === 'node' ? 'later' : 'first';
    if (this.icon !== which) { this.icon = which; this.b.which.innerHTML = ICON[which]; }
    this.b.which.setAttribute('aria-label', d?.sel === 'node' ? 'Editing the later burn; switch to the first' : 'Editing the first burn; switch to the later');
    if (loads) {
      const cap = payloadFor(a.settings.rules, goal);
      this.b.load.innerHTML = `<span class="fuel">${Math.round(goal)}</span><span class="cargo">${cap}</span>`;
      this.b.load.setAttribute('aria-label', `Leaves home with ${Math.round(goal)} fuel and room for ${cap} ore. Press to change`);
    }
    this.status.textContent = this.words();
    this.status.classList.toggle('seen', !!this.why());
    this.status.classList.toggle('trips', trips && !!d && d.target >= 0);
  }

  /** What keeps the launch off, for the player to see; '' when it is on, or will be in a moment. */
  private why(): string {
    const a = this.app, d = a.draft;
    if (!d || a.draftReady) return '';
    if (TripDesk.on(a)) {
      const w = a.desk.why();
      if (w || a.realTime - a.draftAt < 0.6) return w;
      return a.aimFollow.complete ? 'Something is in the way: try another moment' : 'Working out the path…';
    }
    if (a.draftFlaw === 'unreached') return 'The path ends before the later burn: move it, or remove it';
    if (a.draftFlaw) return 'The two burns overlap: move the later one';
    if (!draftMoves(d, !!a.world.body(d.ship)?.attach)) return d.target >= 0 ? 'Drag to set a burn' : 'Drag to set a burn, tap a body to land on';
    return a.realTime - a.draftAt > 0.6 ? 'Working out the path…' : '';
  }

  private words(): string {
    const a = this.app;
    if (a.failed) return a.failed === 'crash' ? 'Crashed' : a.failed === 'lost' ? 'Lost' : 'Out of fuel';
    const d = a.draft;
    if (!d) return '';
    if (!a.draftReady) return this.why();
    const land = a.landingFuel();
    if (land) return `Lands on ${a.look(land.body).name} with ${Math.round(land.fuel)} fuel left`;
    const bad = a.aimReadouts.find((r) => r.kind === 'collision' || r.kind === 'dockFail');
    if (bad) return bad.kind === 'collision' ? `Crashes into ${a.look(bad.body).name}` : bad.extra ? `Too fast for ${a.look(bad.body).name}` : `Not enough fuel to land on ${a.look(bad.body).name}`;
    return d.target >= 0 ? `Misses ${a.look(d.target).name}` : 'No landing chosen';
  }
}
