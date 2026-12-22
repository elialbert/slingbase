// Arcade: the gravity toy with no controls and no words on screen.
// One fixed speed; time stops while you pull back to aim; fuel is the disc
// around the robot; you dock with whatever capture ring your path reaches.
// Pan, pinch-zoom and double-tap-to-follow stay. A crashed or stranded robot
// is replaced at the last base it docked at.

import './style.css';
import { App } from './app/app';
import { Renderer } from './app/render';
import { Gestures } from './app/input';
import { Sound } from './app/audio';
import { decodeSettings } from './app/tuning';
import { arcadeSettings } from './app/arcadetuning';
import { RobotWatch } from './app/arcadeplay';
import { arcadeLayout, Panel } from './app/panel';
import { Kind } from './sim/world';
import { installDebugLog } from './app/debuglog';
import { installArcadeLog } from './app/arcadelog';
import { PerfHud } from './app/perfhud';

// Dev server only: a phone drops Vite's socket while the tab is in the background, and when the
// socket comes back Vite reloads the page, which restarts the game. Vite waits for this listener
// before it reloads, and the listener never finishes, so there is no reload. After a disconnect,
// edits need a manual refresh.
if (import.meta.hot) import.meta.hot.on('vite:ws:disconnect', () => new Promise<never>(() => {}));

const canvas = document.getElementById('c') as HTMLCanvasElement;
// Arcade's defaults, with any changes the URL carries (?p=, written by the panel).
const settings = decodeSettings(new URLSearchParams(location.search).get('p'), arcadeSettings);
settings.scenario = 'arcade';
/** Arcade knobs (app side; defaults in app/arcadetuning.ts). The panel edits them in place. */
const ARCADE_APP = settings.arcade!;
const app = new App(settings);
// `?perf` turns the frame-time overlay on (the panel's View › perf overlay is the same switch).
if (PerfHud.wanted()) settings.arcade!.perf = true;
/** The frame-time overlay (docs/performance-plan.md), while it is on. */
let perf: PerfHud | null = null;
app.grabAny = true;
// Console telemetry: every engine event (slingDebug), and flight expectations vs outcomes (arcadeDebug).
const dbg = installDebugLog(app);
const alog = installArcadeLog(app);
const renderer = new Renderer(canvas, app);
renderer.arcade = true;
const sound = new Sound();
/** Values the page copies out of settings: applied at start and on every panel change. */
let gestures: Gestures | undefined;
const applyLive = () => {
  sound.setVolume(settings.tuning.sound, settings.tuning.volume);
  app.aimCancelPx = ARCADE_APP.cancelPx;
  if (gestures) gestures.tapFirst = ARCADE_APP.tapFirst;
  if (ARCADE_APP.perf && !perf) perf = new PerfHud(app);
  else if (!ARCADE_APP.perf && perf) { perf.remove(); perf = null; }
};
applyLive();
/** Restart the whole arcade (the panel's ↺): a fresh system; listeners.onReset below starts a fresh robot watch. */
const restart = () => app.load();
// The tuning panel: hidden (nothing on screen) until `g`, or a three-finger tap on a touch screen.
const panel = new Panel(app, restart, applyLive, { title: 'Arcade tuning', defaults: arcadeSettings, layout: arcadeLayout, hideWhenClosed: true });
panel.gui.domElement.classList.add('arcade');
canvas.addEventListener('touchstart', (e) => { if (e.touches.length === 3) panel.toggle(); }, { passive: true });

const newWatch = () => new RobotWatch(app, ARCADE_APP, {
  wroteOff: (b) => { renderer.addFx({ kind: 'crash', x: b.x, y: b.y, t0: app.realTime, color: [1, 0.6, 0.3] }); sound.fail(); },
  respawned: (b) => renderer.addFx({ kind: 'launch', x: b.x, y: b.y, t0: app.realTime, color: [0.45, 1, 0.66] }),
});
let robots = newWatch();
/** The robot being aimed (app.aim is cleared by the time the release is reported). */
let aimed = -1;

gestures = new Gestures(canvas, app, {
  onAimStart: () => {
    sound.unlock(); sound.aim();
    if (!app.aim) return;
    aimed = app.aim.ship;
    robots.deselected = false;
    robots.takeOver(aimed);
  },
  onAimRelease: (ok) => { if (ok) sound.tick(); alog.aimed(aimed, ok, app.aimReadouts); },
  onTap: (hit) => {
    sound.unlock();
    if (hit !== undefined) robots.tapped(hit);
  },
  onKey: (k) => {
    if (k === 'g' || k === 'G') { panel.toggle(); return true; }
    if (k === 'm' || k === 'M') { settings.tuning.sound = !settings.tuning.sound; applyLive(); panel.gui.controllersRecursive().forEach((c) => c.updateDisplay()); return true; }
    // Escape with no aim puts the robot down, as a tap on empty space does (with an aim, it cancels the aim).
    if (k === 'Escape' && !app.aim) { robots.tapped(-1); return true; }
    return false;
  },
});
gestures.arcade = true;
gestures.tapFirst = ARCADE_APP.tapFirst;

// A restart (the panel's ↺) is a fresh game: a fresh watch over its robot, and no old effects.
app.listeners.onReset = () => {
  robots = newWatch();
  aimed = -1;
  renderer.fx.length = 0;
};

// The aim snapped to a catch (ARCADE_APP.snap): a soft click and a haptic tick.
app.listeners.onSnap = () => sound.snap();

app.listeners.onEvents = (evs) => {
  dbg.events(evs);
  alog.events(evs);
  robots.events(evs);
  const pilot = app.game.pilot;
  for (const e of evs) {
    if (e.type === 'collision') {
      const b = app.world.body(e.body);
      if (b?.kind !== Kind.Ship || app.hidden.has(e.body)) continue;
      renderer.addFx({ kind: 'crash', x: b.x, y: b.y, t0: app.realTime, color: [1, 0.4, 0.3] });
      if (e.body === pilot) sound.crash();
    } else if (e.type === 'docked') {
      if (e.ship !== pilot) continue;
      const b = app.world.body(e.ship);
      if (b) renderer.addFx({ kind: 'dock', x: b.x, y: b.y, t0: app.realTime, color: [0.45, 1, 0.66] });
      sound.dock();
    } else if (e.type === 'dockSteer') {
      // The slow-approach catch turned the robot onto a rock: the same soft click as a lock.
      if (e.ship === pilot) sound.snap();
    } else if (e.type === 'launched') {
      if (e.ship === pilot) sound.launch();
    } else if (e.type === 'outOfFuel') {
      if (e.ship === pilot) sound.fail();
    }
  }
};

/** Eases app.timeScale toward the zoom's clock rate (ARCADE_APP.zoomTime*). */
function zoomClock(dt: number) {
  const K = ARCADE_APP;
  const view = Math.min(app.W, app.H) * 0.5 / app.zoom;
  const want = Math.min(K.zoomTimeMax, Math.max(1, (view / app.built.startExtent) ** K.zoomTimePow));
  app.timeScale += (want - app.timeScale) * (1 - Math.exp(-dt / Math.max(1e-3, K.zoomTimeEase)));
}

let lastReal = 0;

function frame(now: number) {
  app.tick(now);
  zoomClock(app.realTime - lastReal);
  lastReal = app.realTime;
  dbg.frame();
  alog.frame();
  // No words: notes become sounds only.
  for (const n of app.game.notes) {
    if (n.kind === 'deliver') sound.deliver();
    else if (n.kind === 'build') { if (n.ship !== app.game.pilot) sound.build(); } // not for a respawn
    else if (n.kind === 'route') sound.route();
    else if (n.kind === 'graze' && n.ship === app.game.pilot) {
      const b = app.world.body(n.ship);
      const k = (n.value ?? 0) / settings.rules.grazeFuel;
      if (b) renderer.addFx({ kind: 'burn', x: b.x, y: b.y, t0: app.realTime, color: [0.55, 0.92, 1] });
      sound.graze(k);
    }
  }
  app.game.notes.length = 0;
  robots.update();
  sound.burning(app.world.burns.some((u) => !u.free && u.ship === app.game.pilot) && !app.aim ? 1 : 0);
  perf?.drawStart();
  renderer.draw();
  perf?.drawEnd();
  perf?.frame(now);
  requestAnimationFrame(frame);
}

window.addEventListener('resize', () => renderer.resize());
renderer.resize();
app.fitView(app.built.startExtent);
requestAnimationFrame(frame);

Object.assign(window, { app, renderer, gestures, panel });
