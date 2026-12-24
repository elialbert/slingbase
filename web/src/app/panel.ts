// The control panel: every constant, grouped by idea from the vision doc.
// Live values apply at once; "restart" ones rebuild the scenario. The URL
// always carries the current non-default settings, so a link is a preset.
// Values and URL are relative to arcade's defaults (arcadetuning.ts).

import GUI from 'lil-gui';
import type { App } from './app';
import { encodeSettings, type Experiment, type Settings } from './tuning';
import { EXPERIMENT_LABELS, EXPERIMENTS, experimentSettings } from './experiments';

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
  /** Go over to a named preset: its settings, whole, and a restart. */
  preset: (name: Experiment) => void;
}

/** A layout adds its folders and returns the ones to start closed. */
export type Layout = (k: PanelKit) => GUI[];

export interface PanelOptions {
  title?: string;
  /** The page's defaults: what "reset" goes back to and what the URL is relative to. */
  defaults?: (experiment?: string) => Settings;
  layout?: Layout;
  /** Hidden entirely (not just collapsed) when closed: for a page with nothing else on screen. */
  hideWhenClosed?: boolean;
}

export class Panel {
  gui: GUI;
  defaults: (experiment?: string) => Settings;
  hideWhenClosed: boolean;
  constructor(public app: App, public restart: () => void, public onChange: () => void, opts: PanelOptions = {}) {
    const s = app.settings;
    this.defaults = opts.defaults ?? experimentSettings;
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
    const closed = (opts.layout ?? arcadeLayout)({ gui, s, live, restartOn, changed, restart, preset: (name) => this.replace(this.defaults(name)) });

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
      reset: () => { this.replace(this.defaults(s.lab?.preset)); },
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
    const d = this.defaults(next.lab?.preset);
    Object.assign(s.tuning, d.tuning, next.tuning ?? {});
    Object.assign(s.config, d.config, next.config ?? {});
    Object.assign(s.rules, d.rules, next.rules ?? {});
    Object.assign(s.params, d.params, next.params ?? {});
    if (s.arcade && d.arcade) Object.assign(s.arcade, d.arcade, next.arcade ?? {});
    if (s.lab && d.lab) Object.assign(s.lab, d.lab, next.lab ?? {});
    s.scenario = next.scenario ?? d.scenario;
    this.onChange();
    this.gui.controllersRecursive().forEach((c) => c.updateDisplay());
    this.saveUrl();
    this.restart();
  }

  /** Puts the settings in ?p= (none when all are defaults), keeping other params; ?s= is folded into p. */
  saveUrl() {
    const q = encodeSettings(this.app.settings, this.defaults(this.app.settings.lab?.preset));
    const keep = location.search.slice(1).split('&').filter((x) => x && !/^[psx](=|$)/.test(x));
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
export function arcadeLayout({ gui, s, live, restartOn, changed, restart, preset }: PanelKit): GUI[] {
  const A = s.arcade!, X = s.lab!;
  gui.add({ restart }, 'restart').name('↺ restart');

  // The route experiments (docs/web-gameplay-build-plan.md). A preset button replaces every setting and restarts.
  const ex = gui.addFolder('Experiments');
  for (const n of EXPERIMENTS) {
    const c = ex.add({ go: () => preset(n) }, 'go').name(EXPERIMENT_LABELS[n]);
    const mark = () => { c.name(`${X.preset === n ? '● ' : ''}${EXPERIMENT_LABELS[n]}`); return c; };
    c.updateDisplay = mark;
    mark();
  }

  // The two toys are pages of their own (boot.ts).
  for (const [x, label] of [['cycler', 'toy: cyclers that never stop'], ['breathe', 'toy: fly it, orbit breathing']]) ex.add({ go: () => { location.search = `?x=${x}`; } }, 'go').name(label);

  // Things to try inside an experiment. ↺ restarts.
  const tr = gui.addFolder('Try');
  restartOn(tr, s, 'scenario', { 'small lab': 'lab', 'the works': 'works', 'whole arcade': 'arcade' }).name('↺ system');
  live(tr, X, 'editor', { 'draft, then launch': 'draft', 'let go to fire': 'release' }).name('burn editor');
  live(tr, X, 'nodes', { none: 0, one: 1 }).name('later burns');
  live(tr, s.tuning, 'thrustStyle', { 'pull back': 'slingshot', 'push forward': 'direct' }).name('drag to');
  live(tr, A, 'shift').name('shift view');
  live(tr, A, 'verdicts', ['always', 'late', 'never']).name('landing marks');
  live(tr, X, 'numbers').name('fuel numbers');
  restartOn(tr, s.rules, 'tank', { '30': 30, '40': 40, '50': 50, '60': 60 }).name('↺ tank');
  restartOn(tr, s.config, 'baseBrakeFree').name('↺ home lands you free');
  restartOn(tr, s.config, 'autoDock').name('↺ any ring catches');
  restartOn(tr, s.rules, 'grazeFuel', { off: 0, 'up to 5': 5, 'up to 10': 10 }).name('↺ slingshot fuel');
  live(tr, s.tuning, 'maxDv', { '12': 12, '15': 15, '20': 20, '30': 30 }).name('biggest burn');
  live(tr, X, 'retry').name('retry from last departure');
  live(tr, X, 'rewind').name('rewind button');
  live(tr, X, 'fastCoast', { off: 0, '2×': 2, '4×': 4, '8×': 8 }).name('fast coast');
  live(tr, s.rules, 'reserve', 0, 15, 1).name('reserve mark Δv');
  restartOn(tr, s.params, 'nearOre', 0, 400, 5).name('↺ near ore');
  restartOn(tr, s.params, 'richOre', 0, 400, 5).name('↺ rich ore');
  restartOn(tr, s.params, 'nearGrade', 1, 5, 0.5).name('↺ near worth ×');
  restartOn(tr, s.params, 'richGrade', 1, 5, 0.5).name('↺ rich worth ×');
  restartOn(tr, s.rules, 'bayUnits', 10, 60, 1).name('↺ launch bay (lanes)');
  restartOn(tr, s.rules, 'fuelSpace', 0, 1.5, 0.05).name('↺ bay per fuel (lanes)');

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
  live(fu, s.config, 'launchFree', 0, 40, 1).name('free launch speed (trips)');
  live(fu, s.rules, 'grazeFuel', 0, 60, 0.5).name('slingshot bonus Δv');
  live(fu, s.rules, 'grazeReach', 1, 12, 0.5).name('slingshot reach × radius');
  live(fu, s.config, 'closeEncounterFactor', 1, 16, 0.5).name('pass events out to × radius');

  // Lanes: robots that fly the player's trips (rules).
  const ln = gui.addFolder('Lanes');
  live(ln, s.rules, 'lanes').name('trips become lanes');
  live(ln, s.rules, 'buildEvery', 0, 200, 1).name('ore per new robot');
  live(ln, s.rules, 'buildGrow', 0, 2, 0.1).name('each one dearer ×');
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

  return [tr, ro, th, sh, pr, dk, fu, ln, vw, sn];
}
