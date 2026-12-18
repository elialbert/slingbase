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
import { arcadeLayout, Panel } from './app/panel';
import { AttachMode, Kind } from './sim/world';
import { installDebugLog } from './app/debuglog';
import { installArcadeLog } from './app/arcadelog';
import { PerfHud } from './app/perfhud';

const canvas = document.getElementById('c') as HTMLCanvasElement;
// Arcade's defaults, with any changes the URL carries (?p=, written by the panel).
const settings = decodeSettings(new URLSearchParams(location.search).get('p'), arcadeSettings);
settings.scenario = 'arcade';
/** Arcade knobs (app side; defaults in app/arcadetuning.ts). The panel edits them in place. */
const ARCADE_APP = settings.arcade!;
const app = new App(settings);
/** `?perf`: frame-time overlay (docs/performance-plan.md). */
const perf = PerfHud.wanted() ? new PerfHud(app) : null;
app.grabAny = true;
// Console telemetry: every engine event (slingDebug), and flight expectations vs outcomes (arcadeDebug).
const dbg = installDebugLog(app);
const alog = installArcadeLog(app);
const renderer = new Renderer(canvas, app);
renderer.arcade = true;
const sound = new Sound();
/** Values the page copies out of settings: applied at start and on every panel change. */
const applyLive = () => {
  sound.setVolume(settings.tuning.sound, settings.tuning.volume);
  app.aimCancelPx = ARCADE_APP.cancelPx;
};
applyLive();
/** Restart the whole arcade (the panel's ↺): a fresh system; listeners.onReset clears the robot state below. */
const restart = () => app.load();
// The tuning panel: hidden (nothing on screen) until `g`, or a three-finger tap on a touch screen.
const panel = new Panel(app, restart, applyLive, { title: 'Arcade tuning', defaults: arcadeSettings, layout: arcadeLayout, hideWhenClosed: true });
panel.gui.domElement.classList.add('arcade');
canvas.addEventListener('touchstart', (e) => { if (e.touches.length === 3) panel.toggle(); }, { passive: true });

const gestures = new Gestures(canvas, app, {
  onAimStart: () => { sound.unlock(); sound.aim(); deselected = false; if (app.aim) takeOver(app.aim.ship); },
  onAimRelease: (ok) => { if (ok) sound.tick(); alog.aimed(ok, app.aimReadouts); },
  onTap: (hit) => {
    sound.unlock();
    // A tap in empty space puts the robot down (no disc, no path); tapping it or aiming picks it up again.
    if (hit === undefined) return;
    if (hit < 0) { deselected = true; app.selected = -1; } else if (hit === player) deselected = false;
  },
  onKey: (k) => {
    if (k === 'g' || k === 'G') { panel.toggle(); return true; }
    if (k === 'm' || k === 'M') { settings.tuning.sound = !settings.tuning.sound; applyLive(); panel.gui.controllersRecursive().forEach((c) => c.updateDisplay()); return true; }
    return false;
  },
});
gestures.arcade = true;

// ------------------------------------------------------------------ the robots

/** The robot the player flies is the game's pilot; every other robot works the lanes. */
let player = app.game.pilot;
/** The player tapped empty space: leave the robot unselected until they touch it again. */
let deselected = false;
let lastBase = 3;
let respawnAt = -1;
let strandedSince = -1;
let respawning = false;
/** Bumped by a restart, so a wreck's delayed hide from before it can't hide a new robot with a reused id. */
let generation = 0;

app.listeners.onReset = () => {
  player = app.game.pilot;
  app.selected = player;
  deselected = false;
  lastBase = 3;
  respawnAt = -1;
  strandedSince = -1;
  respawning = false;
  generation++;
  renderer.fx.length = 0;
};

function writeOff(id: number) {
  const b = app.world.body(id);
  if (b && b.attach?.mode !== AttachMode.Crash) {
    renderer.addFx({ kind: 'crash', x: b.x, y: b.y, t0: app.realTime, color: [1, 0.6, 0.3] });
    sound.fail();
  }
  app.hidden.add(id);
  app.selected = -1;
  if (app.world.body(lastBase)) {
    respawning = true;
    app.action({ kind: 'build', market: lastBase, pilot: true });
  }
}

/** Grabbing any robot makes it the pilot; the one you let go of joins the lanes. */
function takeOver(id: number) {
  if (id === app.game.pilot) return;
  app.action({ kind: 'pilot', ship: id }); // watchRobots picks it up once it applies
  strandedSince = -1;
  respawnAt = -1;
}

function watchRobots() {
  const now = app.realTime;
  const pilot = app.game.pilot;
  if (pilot !== player) {
    // A respawn (or a take-over) landed.
    player = pilot;
    app.selected = player;
    deselected = false;
    if (respawning) {
      respawning = false;
      const b = app.world.body(player);
      if (b) renderer.addFx({ kind: 'launch', x: b.x, y: b.y, t0: now, color: [0.45, 1, 0.66] });
    }
  }
  if (respawning) return;
  // Lost robots (far outside the system) are gone.
  const lost = app.built.extent * ARCADE_APP.lostExtents;
  for (const s of app.game.ships) {
    const b = app.world.body(s.id);
    if (b && s.id !== player && !b.attach && Math.hypot(b.x, b.y) > lost) app.hidden.add(s.id);
  }
  if (respawnAt >= 0 && now >= respawnAt) { respawnAt = -1; writeOff(player); return; }
  const b = app.world.body(player);
  if (!b || app.hidden.has(player)) return;
  // An empty tank in flight brings the path back: the stranded check below reads it.
  if (deselected && !b.attach && b.fuel < 0.25) deselected = false;
  if (app.selected !== player && !app.aim && !deselected) app.selected = player;
  if (respawnAt >= 0) { strandedSince = -1; return; }
  if (b.attach) {
    // Sitting on a rock (no base, no refuelling) with an empty tank: stuck for good.
    const host = app.world.body(b.attach.host);
    const stuck = b.attach.mode !== AttachMode.Crash && !!host && !host.base && b.fuel < 0.25;
    if (!stuck) { strandedSince = -1; return; }
    if (strandedSince < 0) strandedSince = now;
    if (now - strandedSince > ARCADE_APP.strandedDelay) { strandedSince = -1; writeOff(player); }
    return;
  }
  const far = Math.hypot(b.x, b.y) > lost;
  const empty = b.fuel < 0.25 && !app.coastReadouts.some((r) => r.kind === 'dock' || r.kind === 'collision');
  if (far || (empty && app.coastPred)) {
    if (strandedSince < 0) strandedSince = now;
    if (far || now - strandedSince > ARCADE_APP.strandedDelay) { strandedSince = -1; writeOff(player); }
  } else strandedSince = -1;
}

app.listeners.onEvents = (evs) => {
  dbg.events(evs);
  alog.events(evs);
  for (const e of evs) {
    if (e.type === 'collision') {
      const b = app.world.body(e.body);
      if (b?.kind !== Kind.Ship) continue;
      renderer.addFx({ kind: 'crash', x: b.x, y: b.y, t0: app.realTime, color: [1, 0.4, 0.3] });
      if (e.body === player) { sound.crash(); respawnAt = app.realTime + ARCADE_APP.respawnDelay; }
      const id = e.body, gen = generation;
      setTimeout(() => { if (gen === generation) app.hidden.add(id); }, ARCADE_APP.respawnDelay * 1000);
    } else if (e.type === 'docked') {
      const b = app.world.body(e.ship);
      if (e.ship !== player) continue;
      if (b) renderer.addFx({ kind: 'dock', x: b.x, y: b.y, t0: app.realTime, color: [0.45, 1, 0.66] });
      if (app.world.body(e.body)?.base) lastBase = e.body;
      sound.dock();
    } else if (e.type === 'launched') {
      if (e.ship === player) sound.launch();
    } else if (e.type === 'outOfFuel') {
      if (e.ship === player) sound.fail();
    }
  }
};

function frame(now: number) {
  const view = Math.min(app.W, app.H) * 0.5 / app.zoom;
  const want = Math.min(ARCADE_APP.zoomTimeMax, Math.max(1, (view / app.built.startExtent) ** ARCADE_APP.zoomTimePow));
  app.timeScale += (want - app.timeScale) * 0.08; // eased: a pinch doesn't jerk the clock
  app.tick(now);
  dbg.frame();
  alog.frame();
  // No words: notes become sounds only.
  for (const n of app.game.notes) {
    if (n.kind === 'deliver') sound.deliver();
    else if (n.kind === 'build') { if (!respawning) sound.build(); }
    else if (n.kind === 'route') sound.route();
    else if (n.kind === 'graze' && n.ship === player) {
      const b = app.world.body(player);
      const k = (n.value ?? 0) / settings.rules.grazeFuel;
      if (b) renderer.addFx({ kind: 'burn', x: b.x, y: b.y, t0: app.realTime, color: [0.55, 0.92, 1] });
      sound.graze(k);
    }
  }
  app.game.notes.length = 0;
  watchRobots();
  sound.burning(app.world.burns.some((u) => !u.free && u.ship === player) && !app.aim ? 1 : 0);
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
