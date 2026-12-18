import './style.css';
import { App, STEPS_PER_SEC } from './app/app';
import { Renderer, shipColor } from './app/render';
import { Gestures } from './app/input';
import { Hud } from './app/hud';
import { Panel } from './app/panel';
import { Sound } from './app/audio';
import { decodeSettings } from './app/tuning';
import { Kind } from './sim/world';
import { installDebugLog } from './app/debuglog';
import { PerfHud } from './app/perfhud';

const canvas = document.getElementById('c') as HTMLCanvasElement;
const query = new URLSearchParams(location.search);
const settings = decodeSettings(query.get('p'));
// ?s=<scenario key> — short links (e.g. ?s=p-escape for a puzzle).
if (query.get('s')) settings.scenario = query.get('s')!;
const app = new App(settings);
/** `?perf`: frame-time overlay (docs/performance-plan.md). */
const perf = PerfHud.wanted() ? new PerfHud(app) : null;
const renderer = new Renderer(canvas, app);
const sound = new Sound();
const rgb = (c: number[]) => `rgb(${c.map((v) => Math.round(v * 255)).join(',')})`;

const restart = () => {
  app.load();
  hud.reset();
};

const hud = new Hud(app, {
  onScenario: (key) => { settings.scenario = key; panel.gui.controllersRecursive().forEach((c) => c.updateDisplay()); panel.saveUrl(); restart(); },
  onRestart: restart,
  onPanel: () => panel.toggle(),
  onSound: () => { settings.tuning.sound = !settings.tuning.sound; sound.unlock(); applySound(); hud.toast(settings.tuning.sound ? 'Sound on' : 'Sound off'); },
});
const panel = new Panel(app, restart, () => applySound());
const applySound = () => sound.setVolume(settings.tuning.sound, settings.tuning.volume);

new Gestures(canvas, app, {
  onAimStart: () => { sound.unlock(); sound.aim(); },
  onAimRelease: (ok) => { if (ok) sound.tick(); },
  onTap: () => { sound.unlock(); hud.cardKey = ''; },
  onKey: (k) => {
    sound.unlock();
    if (k === 'g' || k === 'G') { panel.toggle(); return true; }
    if (k === 'm' || k === 'M') { settings.tuning.sound = !settings.tuning.sound; applySound(); return true; }
    if (k === '?') { hud.showHelp(); return true; }
    if (k === 't' || k === 'T') {
      const s = app.rules.ship(app.game, app.selected);
      if (s?.trip) app.action({ kind: 'saveTrip', ship: s.id });
      return true;
    }
    if ((k === 'c' || k === 'C') && settings.tuning.assist) { hud.correct(); return true; }
    if (k === 'a' || k === 'A') {
      const s = app.rules.ship(app.game, app.selected);
      if (s) app.action({ kind: 'auto', ship: s.id, on: !s.auto });
      return true;
    }
    return false;
  },
});

app.listeners.onToast = (t, kind) => hud.toast(t, kind);
const dbg = installDebugLog(app);
app.listeners.onEvents = (evs) => {
  if (!app.rewinding) dbg.events(evs);
  for (const e of evs) {
    if (e.type === 'collision') {
      const b = app.world.body(e.body);
      if (b?.kind === Kind.Ship) {
        renderer.addFx({ kind: 'crash', x: b.x, y: b.y, t0: app.realTime, color: [1, 0.4, 0.3] });
        sound.crash();
        const s = app.rules.ship(app.game, b.id);
        hud.toast(`${s?.name ?? 'Robot'} crashed on ${app.look(e.with).name}`, 'bad');
      }
    } else if (e.type === 'docked') {
      const b = app.world.body(e.ship);
      if (b) renderer.addFx({ kind: 'dock', x: b.x, y: b.y, t0: app.realTime, color: [0.45, 1, 0.66] });
      sound.dock();
    } else if (e.type === 'launched') {
      sound.launch();
    } else if (e.type === 'outOfFuel') {
      const s = app.rules.ship(app.game, e.ship);
      hud.toast(`${s?.name ?? 'Robot'} is out of fuel`, 'bad');
      sound.fail();
    } else if (e.type === 'dockFailed') {
      hud.toast(e.reason === 'fast' ? `Too fast to dock at ${app.look(e.body).name} (${e.need.toFixed(1)} over gravity, limit ${app.world.body(e.body)?.base ? app.settings.config.baseDockSpeed : app.settings.config.dockSpeed})` : `Not enough fuel to brake at ${app.look(e.body).name}`, 'bad');
    }
  }
};

function drainNotes() {
  const g = app.game;
  if (!g.notes.length) return;
  for (const n of g.notes) {
    if (n.kind === 'build') { hud.toast(n.text, 'good'); sound.build(); }
    else if (n.kind === 'route') { hud.toast('Route learned — the robot can now repeat it on autopilot', 'good'); sound.route(); }
    else if (n.kind === 'deliver') { if (n.text) hud.toast(n.text, 'good'); sound.deliver(); }
    else if (n.kind === 'goal') { sound.goal(); }
    else if (n.kind === 'info' && n.text) hud.toast(n.text);
  }
  g.notes.length = 0;
}

let prevStep = 0;
function frame(now: number) {
  const before = app.world.step;
  app.tick(now);
  if (app.world.step < before || app.rewinding) app.game.notes.length = 0; // replayed, not new
  drainNotes();
  if (!app.rewinding) dbg.frame();
  prevStep = app.world.step;
  // Burn hiss follows the player's ships burning.
  const burning = app.world.burns.length > 0 && !app.paused && !app.rewinding ? 1 : 0;
  sound.burning(burning);
  perf?.drawStart();
  renderer.draw();
  perf?.drawEnd();
  perf?.frame(now);
  hud.update();
  requestAnimationFrame(frame);
}

function resize() { renderer.resize(); }
window.addEventListener('resize', resize);
resize();
app.fitView(app.built.startExtent);
hud.reset();
applySound();
requestAnimationFrame(frame);

// Debug handle for scripts and the console.
Object.assign(window, { app, renderer, hud, STEPS_PER_SEC, shipColor, rgb, prevStep });
