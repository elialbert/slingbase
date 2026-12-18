// The control panel: every constant, grouped by idea from the vision doc.
// Live values apply at once; "restart" ones rebuild the scenario. The URL
// always carries the current non-default settings, so a link is a preset.
// One Panel class serves both pages: main uses mainLayout against main's
// defaults, arcade uses arcadeLayout against arcade's (arcadetuning.ts).

import GUI from 'lil-gui';
import { SCENARIOS } from '../game/scenarios';
import type { App } from './app';
import { defaultSettings, encodeSettings, type Settings } from './tuning';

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
    this.defaults = opts.defaults ?? defaultSettings;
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
    const closed = (opts.layout ?? mainLayout)({ gui, s, live, restartOn, changed, restart });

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

/** Main page: every scenario and every constant. */
export function mainLayout({ gui, s, live, restartOn, changed, restart }: PanelKit): GUI[] {
  // Scenario.
  const sc = gui.addFolder('Scenario');
  const keys = Object.fromEntries(SCENARIOS.map((x) => [x.label, x.key]));
  restartOn(sc, s, 'scenario', keys).name('scenario');
  restartOn(sc, s.params, 'planetScale', 0.3, 4, 0.1).name('planet size ×');
  restartOn(sc, s.params, 'beltCount', 0, 600, 10).name('belt rocks');
  restartOn(sc, s.params, 'trojanCount', 0, 80, 2).name('trojan rocks');
  restartOn(sc, s.params, 'startCash', 0, 5000, 50).name('starting cash $');
  restartOn(sc, s.params, 'goalEarn', 100, 20000, 100).name('goal $ earned (haul)');
  restartOn(sc, s.params, 'goalTime', 0, 7200, 60).name('time limit s (haul)');
  sc.add({ restart }, 'restart').name('↺ restart scenario');

  // Thrust and burns (vision §4 impulse gesture; Eli: finite burns).
  const th = gui.addFolder('Thrust');
  live(th, s.tuning, 'thrustStyle', ['slingshot', 'direct']).name('gesture');
  live(th, s.tuning, 'burnMode', ['finite', 'impulse']).name('burn');
  live(th, s.tuning, 'accel', 0.5, 100, 0.5).name('thrust accel (u/s²)').onChange(() => { s.rules.accel = s.tuning.accel; changed(); });
  live(th, s.tuning, 'maxDv', 2, 120, 1).name('max Δv per drag');
  live(th, s.tuning, 'deadZone', 0, 60, 1).name('dead zone px');
  live(th, s.tuning, 'fullScale', 50, 600, 10).name('full drag px');
  live(th, s.tuning, 'exponent', 1, 3, 0.05).name('curve exponent');
  live(th, s.tuning, 'aimTimeScale', 0, 1, 0.05).name('time while aiming');
  live(th, s.config, 'launchImpulse').name('base launch: instant Δv up to');

  // Prediction (§4: preview hypothetical futures).
  const pr = gui.addFolder('Prediction');
  live(pr, s.tuning, 'horizonSec', 5, 240, 5).name('horizon s');
  live(pr, s.tuning, 'sampleEvery', 1, 16, 1).name('sample every n steps');
  live(pr, s.tuning, 'leadSec', 0, 0.5, 0.01).name('release lead s');
  live(pr, s.tuning, 'predictBudgetMs', 1, 50, 1).name('budget ms/frame');
  live(pr, s.tuning, 'planBudgetMs', 0, 20, 0.5).name('robot plans ms/frame');
  live(pr, s.tuning, 'showFutures').name('planet futures');
  live(pr, s.tuning, 'futureSec', 5, 300, 5).name('planet future s');

  // Docking (open question: landing/docking).
  const dk = gui.addFolder('Docking');
  live(dk, s.config, 'docking').name('docking on');
  live(dk, s.config, 'captureFactor', 1, 20, 0.5).name('capture × radius');
  live(dk, s.config, 'captureMin', 0, 30, 0.5).name('capture min');
  live(dk, s.config, 'dockSpeed', 0, 40, 0.5).name('max arrival over gravity');
  live(dk, s.config, 'dockAccel', 1, 60, 0.5).name('brake accel (u/s²)');
  live(dk, s.config, 'landSpeed', 0, 10, 0.1).name('soft landing speed');
  live(dk, s.config, 'baseDockSpeed', 0, 80, 1).name('base: max arrival over gravity');
  live(dk, s.config, 'baseCatchAccel', 1, 100, 1).name('base: catcher pull (u/s²)');
  live(dk, s.tuning, 'captureZones').name('show capture ring');

  // Economy (§6 minimal rules).
  const ec = gui.addFolder('Economy');
  live(ec, s.rules, 'tank', 5, 400, 5).name('fuel tank Δv');
  live(ec, s.rules, 'cargoCap', 1, 200, 1).name('cargo cap');
  live(ec, s.rules, 'mineRate', 0.5, 50, 0.5).name('mine rate /s');
  live(ec, s.rules, 'refuelRate', 1, 100, 1).name('refuel Δv /s');
  live(ec, s.rules, 'fuelPrice', 0, 20, 0.1).name('fuel $ per Δv');
  live(ec, s.rules, 'shipCost', 0, 3000, 50).name('robot cost $');

  // Autopilot (§6 automation).
  const au = gui.addFolder('Autopilot');
  live(au, s.rules, 'windowDeg', 0.1, 20, 0.1).name('launch window °');
  live(au, s.rules, 'ignoreWindows').name('ignore alignment');
  live(au, s.rules, 'simulateLaunch').name('simulate before launch');
  live(au, s.rules, 'scanDeg', 1, 90, 1).name('scan window ±°');
  live(au, s.rules, 'launchMiss', 1, 120, 1).name('launch if miss <');
  live(au, s.rules, 'correctionBudget', 0, 30, 0.5).name('in-flight correction Δv');

  // View (§5, reference frames).
  const vw = gui.addFolder('View');
  live(vw, s.tuning, 'frameEase', 0, 3, 0.05).name('frame ease s');
  live(vw, s.tuning, 'trailScale', 0, 5, 0.1).name('trail length ×');
  live(vw, s.tuning, 'pullZones').name('pull zones');
  live(vw, s.tuning, 'labels').name('labels');
  live(vw, s.tuning, 'coach').name('coach hints');
  live(vw, s.tuning, 'assist').name('course-correct assist');
  live(vw, s.tuning, 'minPlanetPx', 1, 20, 0.5).name('min planet px');
  live(vw, s.tuning, 'minMoonPx', 1, 20, 0.5).name('min moon px');
  live(vw, s.tuning, 'starGlow', 0, 3, 0.05).name('star glow');
  live(vw, s.tuning, 'starfield', 0, 2, 0.05).name('starfield');

  // Time.
  const tm = gui.addFolder('Time');
  live(tm, s.tuning, 'rewindSpeed', 1, 16, 1).name('rewind ×');
  live(tm, s.tuning, 'maxStepsPerFrame', 16, 2048, 16).name('max steps/frame');

  // Sound.
  const sn = gui.addFolder('Sound');
  live(sn, s.tuning, 'sound').name('sound');
  live(sn, s.tuning, 'volume', 0, 1, 0.05).name('volume');

  return [pr, dk, ec, au, vw, tm, sn];
}

/**
 * Arcade page: the knobs arcade plays on (arcadetuning.ts, arcadeConfig / arcadeRules). All apply
 * at once except those marked ↺, which take effect on a restart.
 */
export function arcadeLayout({ gui, s, live, changed, restart }: PanelKit): GUI[] {
  const A = s.arcade!;
  gui.add({ restart }, 'restart').name('↺ restart arcade');

  // Robots (arcade.ts): when one is written off, and the clock.
  const ro = gui.addFolder('Robots');
  live(ro, A, 'respawnDelay', 0, 5, 0.1).name('respawn after crash s');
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

  // Prediction.
  const pr = gui.addFolder('Prediction');
  live(pr, s.tuning, 'horizonSec', 5, 240, 1).name('horizon s');
  live(pr, s.tuning, 'horizonMaxSec', 0, 300, 5).name('long-orbit horizon s');
  live(pr, s.tuning, 'stopAtDock').name('stop path at catch');
  live(pr, s.tuning, 'futureSec', 0, 120, 1).name('planet future s');
  live(pr, s.tuning, 'showFutures').name('planet futures');
  live(pr, s.tuning, 'predictBudgetMs', 1, 50, 1).name('budget ms/frame');

  // Docking: the capture rings and catches (engine config).
  const dk = gui.addFolder('Docking');
  live(dk, s.config, 'captureFactor', 1, 10, 0.1).name('ring × radius');
  live(dk, s.config, 'captureMin', 0, 30, 0.5).name('ring min');
  live(dk, s.config, 'baseDockSpeed', 0, 100, 1).name('base: max arrival over gravity');
  live(dk, s.config, 'baseCatchAccel', 1, 150, 1).name('base: catcher pull (u/s²)');
  live(dk, s.config, 'dockSpeed', 0, 60, 0.5).name('rock: max arrival over gravity');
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

  // Sound.
  const sn = gui.addFolder('Sound');
  live(sn, s.tuning, 'sound').name('sound');
  live(sn, s.tuning, 'volume', 0, 1, 0.05).name('volume');

  return [th, pr, dk, fu, ln, vw, sn];
}
