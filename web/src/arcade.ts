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
import { arcadeSettings, RobotWatch } from './app/arcadeplay';
import { Kind } from './sim/world';
import { installDebugLog } from './app/debuglog';
import { installArcadeLog } from './app/arcadelog';
import { PerfHud } from './app/perfhud';

/** Arcade knobs (app side). Engine and rules knobs are arcadeConfig / arcadeRules in scenarios.ts. */
export const ARCADE_APP = {
  /** Real seconds after a crash before the wreck fades and a new robot appears. */
  respawnDelay: 1.2,
  /** Real seconds (clock running) a robot may sit stuck, or drift empty with no catch ahead, before it is written off. */
  strandedDelay: 3,
  /** A tank holding less than this (Δv) counts as empty. */
  emptyFuel: 0.25,
  /** A free robot further than this many system extents from the star is lost. */
  lostExtents: 3,
  /** Let go within this many px of the robot (about its fuel disc) to cancel the aim. */
  cancelPx: 28,
  /**
   * The clock runs faster zoomed out: rate = (view radius / start view radius)^zoomTimePow, from 1×
   * up to zoomTimeMax. Outer trips take a minute or more of game time; seen whole, they pass in ~30 s.
   */
  zoomTimePow: 0.6,
  zoomTimeMax: 2.5,
  /** Real seconds for the clock rate to settle (63%) on a new zoom's, so a pinch doesn't jerk it. */
  zoomTimeEase: 0.2,
};

const canvas = document.getElementById('c') as HTMLCanvasElement;
const settings = arcadeSettings();
const app = new App(settings);
/** `?perf`: frame-time overlay (docs/performance-plan.md). */
const perf = PerfHud.wanted() ? new PerfHud(app) : null;
app.grabAny = true;
app.aimCancelPx = ARCADE_APP.cancelPx;
// Console telemetry: every engine event (slingDebug), and flight expectations vs outcomes (arcadeDebug).
const dbg = installDebugLog(app);
const alog = installArcadeLog(app);
const renderer = new Renderer(canvas, app);
renderer.arcade = true;
const sound = new Sound();
sound.setVolume(settings.tuning.sound, settings.tuning.volume);

const robots = new RobotWatch(app, ARCADE_APP, {
  wroteOff: (b) => { renderer.addFx({ kind: 'crash', x: b.x, y: b.y, t0: app.realTime, color: [1, 0.6, 0.3] }); sound.fail(); },
  respawned: (b) => renderer.addFx({ kind: 'launch', x: b.x, y: b.y, t0: app.realTime, color: [0.45, 1, 0.66] }),
});
/** The robot being aimed (app.aim is cleared by the time the release is reported). */
let aimed = -1;

const gestures = new Gestures(canvas, app, {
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
    if (k === 'm' || k === 'M') { settings.tuning.sound = !settings.tuning.sound; sound.setVolume(settings.tuning.sound, settings.tuning.volume); return true; }
    // Escape with no aim puts the robot down, as a tap on empty space does (with an aim, it cancels the aim).
    if (k === 'Escape' && !app.aim) { robots.tapped(-1); return true; }
    return false;
  },
});
gestures.arcade = true;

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

Object.assign(window, { app, renderer, gestures });
