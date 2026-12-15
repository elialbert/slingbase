// The control panel: every constant, grouped by idea from the vision doc.
// Live values apply at once; "restart" ones rebuild the scenario. The URL
// always carries the current non-default settings, so a link is a preset.

import GUI from 'lil-gui';
import { SCENARIOS } from '../game/scenarios';
import type { App } from './app';
import { decodeSettings, defaultSettings, encodeSettings, type Settings } from './tuning';

export class Panel {
  gui: GUI;
  constructor(public app: App, public restart: () => void, public onChange: () => void) {
    const s = app.settings;
    const gui = new GUI({ title: 'Tuning', width: 300 });
    this.gui = gui;
    gui.domElement.id = 'gui';
    const changed = () => { this.saveUrl(); onChange(); };
    const live = <T extends object>(f: GUI, o: T, k: keyof T & string, ...args: unknown[]) => {
      const c = (f.add as (o: object, k: string, ...a: unknown[]) => ReturnType<GUI['add']>)(o, k, ...args);
      c.onChange(changed);
      return c;
    };
    const restartOn = <T extends object>(f: GUI, o: T, k: keyof T & string, ...args: unknown[]) => {
      const c = (f.add as (o: object, k: string, ...a: unknown[]) => ReturnType<GUI['add']>)(o, k, ...args);
      c.onFinishChange(() => { this.saveUrl(); restart(); });
      return c;
    };

    // Scenario.
    const sc = gui.addFolder('Scenario');
    const keys = Object.fromEntries(SCENARIOS.map((x) => [x.label, x.key]));
    restartOn(sc, s, 'scenario', keys).name('scenario');
    restartOn(sc, s.params, 'planetScale', 0.3, 4, 0.1).name('planet size ×');
    restartOn(sc, s.params, 'beltCount', 0, 600, 10).name('belt rocks');
    restartOn(sc, s.params, 'trojanCount', 0, 80, 2).name('trojan rocks');
    restartOn(sc, s.params, 'startStock', 0, 500, 5).name('starting ore');
    restartOn(sc, s.params, 'goalOre', 10, 2000, 10).name('goal ore (haul)');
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
    live(pr, s.tuning, 'coastRefresh', 0.05, 2, 0.05).name('refresh s');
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
    live(ec, s.rules, 'unloadRate', 1, 100, 1).name('unload rate /s');
    live(ec, s.rules, 'refuelRate', 1, 100, 1).name('refuel Δv /s');
    live(ec, s.rules, 'orePerDv', 0, 2, 0.01).name('ore per Δv');
    live(ec, s.rules, 'shipCost', 0, 300, 5).name('robot cost');
    live(ec, s.rules, 'depotCost', 0, 200, 5).name('depot cost');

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
      reset: () => { this.replace(defaultSettings()); },
    };
    ps.add(P, 'copyLink').name('copy link (preset URL)');
    ps.add(P, 'copyJson').name('copy JSON');
    ps.add(P, 'pasteJson').name('paste JSON…');
    ps.add(P, 'reset').name('reset all to defaults');

    for (const f of [pr, dk, ec, au, vw, tm, sn, ps]) f.close();
    gui.close();
    void decodeSettings;
  }

  replace(next: Settings) {
    const s = this.app.settings;
    const d = defaultSettings();
    Object.assign(s.tuning, d.tuning, next.tuning ?? {});
    Object.assign(s.config, d.config, next.config ?? {});
    Object.assign(s.rules, d.rules, next.rules ?? {});
    Object.assign(s.params, d.params, next.params ?? {});
    if (next.scenario) s.scenario = next.scenario;
    this.gui.controllersRecursive().forEach((c) => c.updateDisplay());
    this.saveUrl();
    this.restart();
  }

  saveUrl() {
    const q = encodeSettings(this.app.settings);
    const url = `${location.pathname}?p=${q}${location.hash}`;
    history.replaceState(null, '', url);
  }

  toggle() {
    if (this.gui._closed) this.gui.open(); else this.gui.close();
  }
}
