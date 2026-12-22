// The control panel: every constant, grouped by idea from the vision doc.
// Live values apply at once; "restart" ones rebuild the scenario. The URL
// always carries the current non-default settings, so a link is a preset.
// Values and URL are relative to arcade's defaults (arcadetuning.ts).

import GUI from 'lil-gui';
import type { App } from './app';
import { arcadeSettings } from './arcadetuning';
import { encodeSettings, type Settings } from './tuning';

type Add = (f: GUI, o: object, k: string, ...args: unknown[]) => ReturnType<GUI['add']>;

/** What a layout gets to build its folders with. */
export interface PanelKit {
  gui: GUI;
  s: Settings;
  /** Add a control whose value applies at once. */
  live: Add;
  /** Add a control that rebuilds the scenario when it is let go. */
  restartOn: Add;
  /** Call after changing a value by hand (saves the URL, tells the page). */
  changed: () => void;
  restart: () => void;
}

/** A layout adds its folders and returns the ones to start closed. */
export type Layout = (k: PanelKit) => GUI[];

export interface PanelOptions {
  title?: string;
  /** The page's defaults: what "reset" goes back to and what the URL is relative to. */
  defaults?: () => Settings;
  layout?: Layout;
  /** Hidden entirely (not just collapsed) when closed: for a page with nothing else on screen. */
  hideWhenClosed?: boolean;
}

export class Panel {
  gui: GUI;
  defaults: () => Settings;
  hideWhenClosed: boolean;
  constructor(public app: App, public restart: () => void, public onChange: () => void, opts: PanelOptions = {}) {
    const s = app.settings;
    this.defaults = opts.defaults ?? arcadeSettings;
    this.hideWhenClosed = !!opts.hideWhenClosed;
    const gui = new GUI({ title: opts.title ?? 'Tuning', width: 300 });
    this.gui = gui;
    gui.domElement.id = 'gui';
    const changed = () => { this.saveUrl(); onChange(); };
    const live: Add = (f, o, k, ...args) => {
      const c = (f.add as (o: object, k: string, ...a: unknown[]) => ReturnType<GUI['add']>)(o, k, ...args);
      c.onChange(changed);
      return c;
    };
    const restartOn: Add = (f, o, k, ...args) => {
      const c = (f.add as (o: object, k: string, ...a: unknown[]) => ReturnType<GUI['add']>)(o, k, ...args);
      c.onFinishChange(() => { this.saveUrl(); restart(); });
      return c;
    };
    const closed = (opts.layout ?? arcadeLayout)({ gui, s, live, restartOn, changed, restart });

    // Presets.
    const ps = gui.addFolder('Presets');
    const P = {
      copyLink: () => { void navigator.clipboard?.writeText(location.href); },
      copyJson: () => { void navigator.clipboard?.writeText(JSON.stringify(s, null, 1)); },
      pasteJson: () => {
        const t = prompt('Paste settings JSON');
        if (!t) return;
        try { this.replace(JSON.parse(t) as Settings); } catch { alert('Not valid JSON'); }
      },
      reset: () => { this.replace(this.defaults()); },
    };
    ps.add(P, 'copyLink').name('copy link (preset URL)');
    ps.add(P, 'copyJson').name('copy JSON');
    ps.add(P, 'pasteJson').name('paste JSON…');
    ps.add(P, 'reset').name('reset all to defaults');

    for (const f of [...closed, ps]) f.close();
    gui.close();
    if (this.hideWhenClosed) gui.hide();
  }

  replace(next: Settings) {
    const s = this.app.settings;
    const d = this.defaults();
    Object.assign(s.tuning, d.tuning, next.tuning ?? {});
    Object.assign(s.config, d.config, next.config ?? {});
    Object.assign(s.rules, d.rules, next.rules ?? {});
    Object.assign(s.params, d.params, next.params ?? {});
    if (s.arcade && d.arcade) Object.assign(s.arcade, d.arcade, next.arcade ?? {});
    if (next.scenario) s.scenario = next.scenario;
    this.gui.controllersRecursive().forEach((c) => c.updateDisplay());
    this.saveUrl();
    this.restart();
  }

  /** Puts the settings in ?p= (none when all are defaults), keeping other params; ?s= is folded into p. */
  saveUrl() {
    const q = encodeSettings(this.app.settings, this.defaults());
    const keep = location.search.slice(1).split('&').filter((x) => x && !/^[ps](=|$)/.test(x));
    if (q) keep.push(`p=${q}`);
    history.replaceState(null, '', `${location.pathname}${keep.length ? `?${keep.join('&')}` : ''}${location.hash}`);
  }

  toggle() {
    const g = this.gui;
    if (this.hideWhenClosed) {
      if (g._hidden || g._closed) { g.show(); g.open(); } else g.hide();
    } else if (g._closed) g.open(); else g.close();
  }
}

/**
 * The knobs arcade plays on (arcadetuning.ts, arcadeConfig / arcadeRules). All apply
 * at once except those marked ↺, which take effect on a restart.
 */
export function arcadeLayout({ gui, s, live, changed, restart }: PanelKit): GUI[] {
  const A = s.arcade!;
  gui.add({ restart }, 'restart').name('↺ restart arcade');

  // Robots (arcade.ts): when one is written off, and the clock.
  const ro = gui.addFolder('Robots');
  live(ro, A, 'respawnDelay', 0, 5, 0.1).name('wreck clears after s');
  live(ro, A, 'strandedDelay', 0, 15, 0.5).name('stranded write-off s');
  live(ro, A, 'emptyFuel', 0, 2, 0.05).name('empty tank below Δv');
  live(ro, A, 'lostExtents', 1, 6, 0.1).name('lost beyond × system');
  live(ro, A, 'zoomTimePow', 0, 1.5, 0.05).name('zoomed-out clock power');
  live(ro, A, 'zoomTimeMax', 1, 6, 0.1).name('zoomed-out clock max ×');
  live(ro, A, 'zoomTimeEase', 0, 2, 0.05).name('clock ease s');

  // Aim: the drag, and the burn it makes.
  const th = gui.addFolder('Aim and thrust');
  live(th, s.tuning, 'maxDv', 2, 120, 1).name('max Δv per drag');
  live(th, s.tuning, 'accel', 0.5, 100, 0.5).name('thrust accel (u/s²)').onChange(() => { s.rules.accel = s.tuning.accel; changed(); });
  live(th, s.tuning, 'deadZone', 0, 60, 1).name('dead zone px');
  live(th, s.tuning, 'fullScale', 50, 600, 10).name('full drag px');
  live(th, s.tuning, 'exponent', 1, 3, 0.05).name('curve exponent');
  live(th, A, 'cancelPx', 0, 80, 1).name('cancel within px');
  live(th, s.tuning, 'aimTimeScale', 0, 1, 0.05).name('time while aiming');
  live(th, s.config, 'launchEscape').name('base launch pays the climb');
  live(th, A, 'tether').name('miss tethers');
  live(th, A, 'tetherReach', 1, 15, 0.5).name('tether reach × ring');
  live(th, A, 'tetherMax', 0, 6, 1).name('tethers at most');
  live(th, A, 'tetherCoastReach', 0, 15, 0.5).name('coasting tether reach × ring');
  live(th, A, 'tapFirst').name('tap a robot before aiming');
  live(th, A, 'snap').name('snap to a near catch');
  live(th, A, 'snapPx', 0, 60, 1).name('snap within px');
  live(th, A, 'snapHoldPx', 0, 100, 1).name('snap lets go beyond px');
  live(th, A, 'snapIters', 1, 8, 1).name('snap Newton steps');

  // The shift view while aiming (docs/core-loop.md, Part 1.5).
  const sh = gui.addFolder('Shift view');
  live(sh, A, 'shift').name('shift view while aiming');
  live(sh, A, 'shiftBands', 2, 32, 1).name('time bands');
  live(sh, A, 'shiftMaxSec', 10, 300, 5).name('look ahead at most s');
  live(sh, A, 'ribbonPx', 0, 30, 0.5).name('ribbon ± finger px');
  live(sh, A, 'ghostMax', 0, 20, 1).name('ghosts at most');
  live(sh, A, 'dockGhost').name('ghost the catch');
  live(sh, A, 'coastRibbonDv', 0, 5, 0.1).name('ribbon in flight ± Δv');
  live(sh, A, 'streaks', ['near', 'all']).name('streaks');
  live(sh, A, 'verdicts', ['always', 'late', 'never']).name('verdicts');
  live(sh, A, 'verdictSec', 0, 60, 0.5).name('late verdict within s');

  // Prediction.
  const pr = gui.addFolder('Prediction');
  live(pr, s.tuning, 'horizonSec', 5, 240, 1).name('horizon s');
  live(pr, s.tuning, 'horizonMaxSec', 0, 300, 5).name('long-orbit horizon s');
  live(pr, s.tuning, 'stopAtDock').name('stop path at catch');
  live(pr, s.tuning, 'futureSec', 0, 120, 1).name('planet future s');
  live(pr, s.tuning, 'showFutures').name('planet futures');
  live(pr, s.tuning, 'predictBudgetMs', 1, 50, 1).name('budget ms/frame');
  live(pr, s.tuning, 'aimBudgetMs', 1, 50, 1).name('aim budget ms/frame');

  // Docking: the capture rings and catches (engine config).
  const dk = gui.addFolder('Docking');
  live(dk, s.config, 'captureFactor', 1, 10, 0.1).name('ring × radius');
  live(dk, s.config, 'captureMin', 0, 30, 0.5).name('ring min');
  live(dk, s.config, 'baseDockSpeed', 0, 100, 1).name('base: max arrival over gravity');
  live(dk, s.config, 'baseCatchAccel', 1, 150, 1).name('base: catcher pull (u/s²)');
  live(dk, s.config, 'dockSpeed', 0, 60, 0.5).name('rock: max arrival over gravity');
  live(dk, s.config, 'slowCatch', 0, 6, 0.25).name('rock: ring grows × when slow');
  live(dk, s.config, 'slowCatchSpeed', 1, 60, 1).name('rock: … below speed');
  live(dk, s.config, 'dockAccel', 1, 120, 1).name('rock: brake accel (u/s²)');
  live(dk, s.config, 'landSpeed', 0, 20, 0.1).name('soft landing speed');

  // Fuel: the tank, refuelling and the slingshot bonus (rules).
  const fu = gui.addFolder('Fuel');
  live(fu, s.rules, 'tank', 5, 200, 1).name('tank Δv');
  live(fu, s.rules, 'refuelRate', 1, 100, 1).name('refuel Δv/s');
  live(fu, s.rules, 'grazeFuel', 0, 60, 0.5).name('slingshot bonus Δv');
  live(fu, s.rules, 'grazeReach', 1, 12, 0.5).name('slingshot reach × radius');
  live(fu, s.config, 'closeEncounterFactor', 1, 16, 0.5).name('pass events out to × radius');

  // Lanes: robots that fly the player's trips (rules).
  const ln = gui.addFolder('Lanes');
  live(ln, s.rules, 'lanes').name('trips become lanes');
  live(ln, s.rules, 'buildEvery', 0, 200, 1).name('ore per new robot');
  live(ln, s.rules, 'maxShips', 1, 40, 1).name('max robots');
  live(ln, s.rules, 'buildTime', 0, 15, 0.5).name('new robot build s');
  live(ln, s.rules, 'mineRate', 0.5, 50, 0.5).name('mine rate /s');
  live(ln, s.rules, 'cargoCap', 1, 200, 1).name('cargo cap');
  live(ln, s.rules, 'launchMiss', 1, 150, 1).name('launch if miss <');
  live(ln, s.rules, 'launchAdjust', 0, 30, 0.5).name('launch nudge Δv');
  live(ln, s.rules, 'correctionBudget', 0, 30, 0.5).name('in-flight correction Δv');
  live(ln, s.rules, 'planLatency', 0, 600, 10).name('plan ahead steps');
  live(ln, s.tuning, 'planBudgetMs', 0, 20, 0.5).name('plans ms/frame');

  // View.
  const vw = gui.addFolder('View');
  live(vw, s.tuning, 'captureZones').name('capture rings');
  live(vw, s.tuning, 'pullZones').name('pull zones');
  live(vw, s.tuning, 'minPlanetPx', 1, 20, 0.5).name('min planet px');
  live(vw, s.tuning, 'minMoonPx', 1, 20, 0.5).name('min moon px');
  live(vw, s.tuning, 'trailScale', 0, 5, 0.1).name('trail length ×');
  live(vw, s.tuning, 'starGlow', 0, 3, 0.05).name('star glow');
  live(vw, s.tuning, 'starfield', 0, 2, 0.05).name('starfield');
  live(vw, s.tuning, 'maxStepsPerFrame', 16, 2048, 16).name('max steps/frame');
  live(vw, A, 'perf').name('perf overlay');

  // Sound.
  const sn = gui.addFolder('Sound');
  live(sn, s.tuning, 'sound').name('sound');
  live(sn, s.tuning, 'volume', 0, 1, 0.05).name('volume');

  return [th, sh, pr, dk, fu, ln, vw, sn];
}
