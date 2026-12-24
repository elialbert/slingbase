// The breathe toy's page (?x=breathe, docs/toy-orbit-breathing.md): one ship under the thumb, its orbit
// swelling and shrinking as you push. Rules are in game/breathe.ts, pictures in breatherender.ts.

import { BREATHE, breatheConfig, breatheSession, moteAt, SHIP, solarRate, thrustInput, TIDE, type BreatheConfig, type BreatheEvent, type BreatheSession } from '../game/breathe';
import { trackAt } from '../game/toysystem';
import { elementsOf, sampleOrbit } from '../sim/osculating';
import { predict, type Prediction } from '../sim/predict';
import { drawBreathe, moteGlow, type Ring } from './breatherender';
import { Glow, Particles } from './particles';
import { detent, pull } from './toyaim';
import { Trail } from './toydraw';
import { linkedKnobs, ToyClock, type ToyShell } from './toyshell';
import { ToySound } from './toysound';

const STICK = { dead: 10, full: 75, power: 1.4, osmosDead: 14, osmosFull: 170, /** Touch-behind waits this long, s: a tap isn't a push. */ osmosWait: 0.09 };
const RING = 96, TRAIL_EVERY = 6, BEND_SAMPLE = 10;
/** A planet's pull against the star's: the bend starts to show, and is all there. */
const BEND = [0.03, 0.08];

interface Thumb { x0: number; y0: number; x: number; y: number; since: number; moved: boolean }

export class BreatheToy {
  readonly cfg: BreatheConfig;
  session: BreatheSession;
  readonly sound = new ToySound();
  readonly sparks: Particles;
  thumb: Thumb | null = null;
  thrust: { x: number; y: number; power: number; locked: boolean } | null = null;
  ring: Ring = this.newRing();
  private after: Ring = this.newRing();
  bend: Prediction | null = null;
  bendK = 0;
  private clock = new ToyClock();
  private trail = new Trail(260);
  private nextBurn = 0;
  private swell = 0;
  private glow = { bank: 0, surge: 0 };
  private moteIn: Float32Array;
  private at = { x: 0, y: 0 };
  private wind = 0;

  constructor(readonly shell: ToyShell) {
    this.cfg = linkedKnobs(breatheConfig(), new URLSearchParams(location.search).get('t'));
    if (this.cfg.controlStyle !== 'osmos') this.cfg.controlStyle = 'joystick';
    this.session = breatheSession(this.cfg);
    this.moteIn = new Float32Array(this.session.state.motes.length).fill(1);
    this.sparks = new Particles((id, out) => this.place(id, out));
    shell.minScale = 0.15;
    shell.panel('breathe', 'Breathe tuning', this.cfg, breatheConfig(), {
      Thumb: [['controlStyle', ['joystick', 'osmos']], ['progradeSnapDeg', 0, 30, 1], ['maxThrustAccel', 3, 40, 1], ['thrustTimeScale', 0.2, 1, 0.05], ['speed', 0.25, 3, 0.05]],
      Plasma: [['maxPlasma', 5, 100, 1], ['ambientRecharge', 0, 5, 0.05], ['solarRadius', 60, 200, 5], ['solarMaxRate', 0, 40, 1], ['surgeMin', 0, 30, 1], ['surgeMax', 1, 40, 1], ['tideRecharge', 0, 30, 1]],
      Motes: [['sweepRadius', 5, 50, 1], ['flowGap', 0.5, 6, 0.1], ['moteReturn', 5, 180, 5], ['deliveryRadius', 15, 90, 1], ['bankRate', 2, 60, 1]],
      View: [['localBendSec', 2, 25, 1], ['autoFrame']],
    }, () => this.restart());
    shell.gui.add(this.sound, 'enabled').name('sound (M)').onChange((on: boolean) => this.sound.setVolume(on, 0.5)).listen();
    shell.canvas.addEventListener('pointerup', () => this.sound.unlock());
    shell.resize();
    shell.view.scale = Math.min(shell.view.W, shell.view.H) / 2 / 215;
    shell.start({
      grab: (x, y) => { this.thumb = { x0: x, y0: y, x, y, since: shell.time, moved: false }; return true; },
      drag: (x, y) => { const t = this.thumb; if (t) { t.x = x; t.y = y; if (Math.hypot(x - t.x0, y - t.y0) > 8) t.moved = true; } },
      release: () => this.lift(), abort: () => this.lift(),
      tap: () => { /* nothing: lifting the thumb is all it takes to glide */ },
      doubleTap: (x, y) => this.doubleTap(x, y),
      key: (k) => {
        if (k === 'm' || k === 'M') { this.sound.setVolume(!this.sound.enabled, 0.5); return true; }
        if (k === 'o' || k === 'O') { this.cfg.controlStyle = this.cfg.controlStyle === 'osmos' ? 'joystick' : 'osmos'; shell.gui.controllersRecursive().forEach((c) => c.updateDisplay()); return true; }
        return false;
      },
      frame: (dt, g) => this.frame(dt, g),
    });
  }

  private newRing(): Ring { return { o: elementsOf(1, 0, 0, 1, 1), pts: new Float64Array(2 * RING), n: RING, closed: true }; }
  private get dt() { return this.session.world.config.dt; }
  private get now() { return this.session.step - 1 + this.clock.part; }

  restart() {
    this.session = breatheSession(this.cfg);
    this.trail.clear();
    this.moteIn.fill(1);
    this.nextBurn = 0;
    this.lift();
  }

  private lift() { this.thumb = null; this.thrust = null; }

  private place(id: number, out: { x: number; y: number }): boolean {
    const w = this.session.world, i = w.index(id);
    if (i < 0) return false;
    const b = w.bodies[i], k = this.clock.part;
    if (b.rail) trackAt(b.rail, this.now, this.dt, out);
    else { out.x = w.startX[i] + (b.x - w.startX[i]) * k; out.y = w.startY[i] + (b.y - w.startY[i]) * k; }
    return true;
  }

  screenOf(id: number): [number, number] { this.place(id, this.at); return [this.shell.view.sx(this.at.x), this.shell.view.sy(this.at.y)]; }

  private doubleTap(x: number, y: number) {
    let id = -1, best = 40;
    for (const q of [SHIP, ...BREATHE.planets.map((p) => p.id)]) {
      if (!this.session.world.body(q)) continue;
      const [sx, sy] = this.screenOf(q), d = Math.hypot(sx - x, sy - y);
      if (d < best) { best = d; id = q; }
    }
    if (id < 0 || id === this.shell.focus) { this.shell.setFocus(-1, 0, 0); return; }
    this.place(id, this.at);
    this.shell.setFocus(id, this.at.x, this.at.y);
  }

  /** What the thumb asks for now, as a push in the world. */
  private readThumb() {
    const t = this.thumb, b = this.session.world.body(SHIP), was = this.thrust?.locked;
    this.thrust = null;
    if (!t || !b) return;
    let px = t.x - t.x0, py = t.y - t.y0, power: number;
    if (this.cfg.controlStyle === 'osmos') {
      if (!t.moved && this.shell.time - t.since < STICK.osmosWait) return;
      const [sx, sy] = this.screenOf(SHIP);
      px = sx - t.x; py = sy - t.y;
      power = pull(Math.hypot(px, py), STICK.osmosDead, STICK.osmosFull, 1);
    } else power = pull(Math.hypot(px, py), STICK.dead, STICK.full, STICK.power);
    if (power <= 0) return;
    const d = detent(Math.atan2(-py, px), Math.atan2(b.vy, b.vx), this.cfg.progradeSnapDeg);
    if (d.locked && !was) this.sound.detent();
    this.thrust = { x: Math.cos(d.angle), y: Math.sin(d.angle), power, locked: d.locked };
  }

  private step() {
    const s = this.session, T = this.thrust;
    // Thrust is a run of logged burns, each as long as the gap to the next.
    if (T && s.step >= this.nextBurn && s.world.body(SHIP)) {
      s.commitInput(thrustInput(this.cfg, this.dt, s.step, T.x, T.y, T.power));
      this.nextBurn = s.step + this.cfg.thrustCadence;
    }
    s.stepOnce();
    if (s.step % TRAIL_EVERY) return;
    const b = s.world.body(SHIP);
    if (b) this.trail.push(s.step, b.x, b.y, Math.hypot(b.vx, b.vy));
  }

  private happened(e: BreatheEvent) {
    const s = this.session, w = s.world, P = this.sparks, b = w.body(SHIP);
    switch (e.type) {
      case 'mote': {
        const m = s.state.motes[e.mote], q = s.state.streams[m.stream];
        moteAt(s.state, m, s.step, this.dt, this.at);
        P.draw_in(this.at.x, this.at.y, -q.w * this.at.y, q.w * this.at.x, SHIP, 0.34, 9, moteGlow(e.value), 0.35);
        for (let i = 0; i < 3; i++) P.draw_in(this.at.x, this.at.y, -q.w * this.at.y, q.w * this.at.x, SHIP, 0.4 + 0.15 * i, 4, Glow.White, -0.3 + 0.3 * i);
        this.moteIn[e.mote] = 0;
        this.sound.mote(e.flow, e.value);
        break;
      }
      case 'slingshot':
        this.glow.surge = 1;
        if (b) { P.ring(b.x, b.y, 4, 40 + 40 * e.closeness, 1, Glow.Cyan, SHIP); P.ring(b.x, b.y, 2, 24 + 20 * e.closeness, 0.7, Glow.White, SHIP); P.jet(22, b.x, b.y, b.vx, b.vy, -b.vx, -b.vy, 30, 1, 0.8, 7, Glow.Cyan); }
        this.sound.sling(e.closeness);
        break;
      case 'bank':
        if (b) for (let i = 0; i < 3; i++) P.draw_in(b.x, b.y, b.vx, b.vy, TIDE, 0.45 + 0.3 * Math.random(), 8 - 2 * i, i ? Glow.Gold : moteGlow(e.value), 0.6 * (Math.random() - 0.3));
        if (this.glow.bank <= 0) { this.place(TIDE, this.at); P.ring(this.at.x, this.at.y, 10, this.cfg.deliveryRadius * 1.3, 1.2, Glow.Gold, TIDE); this.sound.home(0.5); }
        this.glow.bank = 1;
        this.sound.bank(e.left);
        break;
      case 'lost':
        P.jet(46, e.x, e.y, e.vx * 0.2, e.vy * 0.2, 1, 0, 40, Math.PI, 1, 9, e.why === 'crash' ? Glow.Amber : Glow.Violet);
        P.ring(e.x, e.y, 3, 46, 0.9, Glow.Crimson);
        this.trail.clear();
        if (this.shell.focus === SHIP) this.shell.setFocus(-1, 0, 0);
        this.sound.thud();
        break;
      case 'back':
        // The new ship appears with the next step; the ring opens where it will be.
        this.sound.dissolve();
        this.trail.clear();
        break;
    }
  }

  /** The orbit of this instant, and near a planet the real road for the next few seconds and the orbit after it. */
  private ahead() {
    const w = this.session.world, b = w.body(SHIP), mu = BREATHE.star.mass;
    this.bendK = 0;
    if (!b) { this.bend = null; return; }
    const R = this.ring, energy = R.o.energy;
    this.place(SHIP, this.at);
    R.o = elementsOf(this.at.x, this.at.y, b.vx, b.vy, mu);
    R.closed = sampleOrbit(R.o, this.at.x, this.at.y, b.vx, b.vy, R.n, BREATHE.lost, R.pts);
    const push = this.thrust && b.fuel > 0.05 ? Math.max(-1, Math.min(1, (R.o.energy - energy) / 5)) : 0;
    this.swell += (push - this.swell) * 0.2;
    const r2 = b.x * b.x + b.y * b.y;
    let most = 0;
    for (const p of BREATHE.planets) { const q = w.body(p.id)!; most = Math.max(most, (q.mass * r2) / (mu * ((q.x - b.x) ** 2 + (q.y - b.y) ** 2))); }
    this.bendK = Math.max(0, Math.min(1, (most - BEND[0]) / (BEND[1] - BEND[0])));
    if (this.bendK <= 0) { this.bend = null; return; }
    this.bend = predict(w, [], Math.round(this.cfg.localBendSec / this.dt), BEND_SAMPLE, [SHIP], false, SHIP);
    const e = this.bend.final.body(SHIP);
    if (e && !e.attach) { this.after.o = elementsOf(e.x, e.y, e.vx, e.vy, mu); this.after.closed = sampleOrbit(this.after.o, e.x, e.y, e.vx, e.vy, RING, BREATHE.lost, this.after.pts); } else this.after.o.e = NaN;
  }

  /** Eases the view round the star and the whole orbit; slower while pushing, so the ring is seen to grow. */
  private frameView(dt: number) {
    const sh = this.shell, v = sh.view, f = sh.focus, b = this.session.world.body(SHIP);
    if (f >= 0 && this.place(f, this.at)) { sh.followTo(this.at.x, this.at.y, dt); return; }
    if (!this.cfg.autoFrame || !b) { sh.followTo(0, 0, dt, v.cx, v.cy); return; }
    const o = this.ring.o, c = Math.cos(o.omega), s = Math.sin(o.omega);
    // Around the star at least, the ship always, and the ring when it closes.
    let x0 = Math.min(-90, b.x - 40), x1 = Math.max(90, b.x + 40), y0 = Math.min(-90, b.y - 40), y1 = Math.max(90, b.y + 40);
    if (this.ring.closed) {
      const A = o.a, B = Math.sqrt(Math.max(0, o.rp * o.ra)), hx = Math.hypot(A * c, B * s), hy = Math.hypot(A * s, B * c), mx = -A * o.e * c, my = -A * o.e * s;
      x0 = Math.min(x0, mx - hx); x1 = Math.max(x1, mx + hx); y0 = Math.min(y0, my - hy); y1 = Math.max(y1, my + hy);
    }
    const ease = this.thrust ? 1.6 : 0.8, want = Math.max(0.2, Math.min(1.5, 0.88 * Math.min(v.W / (x1 - x0), v.H / (y1 - y0))));
    if (!sh.handled) v.scale *= (want / v.scale) ** (1 - Math.exp(-dt / ease));
    sh.followTo(0, 0, dt, (x0 + x1) / 2, (y0 + y1) / 2, ease);
  }

  private frame(dt: number, g: CanvasRenderingContext2D) {
    const s = this.session;
    this.readThumb();
    const game = this.clock.run(dt, this.thrust ? this.cfg.thrustTimeScale : this.cfg.speed, 0.15, this.dt, () => this.step());
    for (const e of s.events) this.happened(e);
    s.events.length = 0;
    this.ahead();
    this.frameView(dt);

    const w = s.world, b = w.body(SHIP), T = this.thrust, P = this.sparks;
    if (b) {
      const r = Math.hypot(b.x, b.y), sun = Math.min(1, solarRate(this.cfg, r) / 5), burning = T && b.fuel > 0.05;
      this.place(SHIP, this.at);
      if (burning) P.jet(T.power > 0.5 ? 2 : 1, this.at.x - T.x * 5, this.at.y - T.y * 5, b.vx, b.vy, -T.x, -T.y, 26 + 34 * T.power, 0.24, 0.7, 5.5, Math.random() < 0.6 ? Glow.Cyan : Glow.Amber);
      // Solar wind washing past, some of it caught.
      this.wind += sun * game * 26;
      for (; this.wind >= 1; this.wind--) {
        const ox = (Math.random() - 0.5) * 34, oy = (Math.random() - 0.5) * 34, k = 0.72;
        if (Math.random() < 0.5) P.draw_in(this.at.x * k + ox, this.at.y * k + oy, b.vx * 0.6, b.vy * 0.6, SHIP, 0.5, 5, Glow.Gold, (Math.random() - 0.5) * 0.5);
        else P.spark(this.at.x * 0.85 + ox, this.at.y * 0.85 + oy, (b.x / r) * 55 + b.vx * 0.5, (b.y / r) * 55 + b.vy * 0.5, 0.8, 4, Glow.Amber);
      }
      this.sound.thrust(burning ? T.power : 0, Math.max(0, Math.min(1, (200 - r) / 140)));
      this.sound.sun(sun);
    } else { this.sound.thrust(0, 0); this.sound.sun(0); this.wind = 0; }

    for (let k = 0; k < this.moteIn.length; k++) this.moteIn[k] = s.state.motes[k].taken >= 0 ? 0 : Math.min(1, this.moteIn[k] + game / 1.5);
    this.glow.bank = Math.max(0, this.glow.bank - dt * 1.3);
    this.glow.surge = Math.max(0, this.glow.surge - dt * 0.9);
    drawBreathe(g, {
      s, shell: this.shell, now: this.now, part: this.clock.part, time: this.shell.time, game, trail: this.trail, sparks: P,
      ring: b ? this.ring : null, after: this.bend && this.after.o.e === this.after.o.e ? this.after : null, bend: this.bend, bendK: this.bendK,
      thrust: T, thumb: this.thumb, swell: this.swell, glow: this.glow, moteIn: this.moteIn,
    });
  }
}
