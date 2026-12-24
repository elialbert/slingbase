// The cycler toy's page (?x=cycler, docs/toy-cycler-skimming.md): fling probes from Tide, bend the ones in
// flight, watch. Rules are in game/cycler.ts, pictures in cyclerrender.ts.

import { crashIn, CYCLER, cyclerConfig, cyclerSession, FIRST_PROBE, probeBody, readPath, slotsReady, TIDE, type CyclerConfig, type CyclerEvent, type CyclerSession } from '../game/cycler';
import { trackAt } from '../game/toysystem';
import { Forecast } from '../sim/forecast';
import type { Input } from '../sim/world';
import { drawCycler, type AimView, type ShownPath } from './cyclerrender';
import { Glow, Particles } from './particles';
import { ForecastRunner } from './runner';
import { detent, pull } from './toyaim';
import { Trail } from './toydraw';
import { linkedKnobs, ToyClock, type ToyShell } from './toyshell';
import { ToySound } from './toysound';

/** Fingers: how near (css px) counts as on it, where a pull starts and where it is all the way. */
const TOUCH = {
  /** On it; `far`: a tap with nothing nearer; `home`: a tap on Tide itself. */
  on: 56, far: 84, home: 30,
  /** A finger lands where a probe was this long ago, seconds. */
  late: 0.25,
  dead: 16, full: 130, nudgeFull: 160, power: 1.45, detentDeg: 6, holdFrom: 0.5, holdFor: 1.3,
};
/** The picked probe's road is worked out again this often, game seconds. */
const LOOK_EVERY = 8;
/** A throw is planned to leave this many steps from now, so what is let go of is exactly what was shown. */
const LEAD = 12;
const SAMPLE = 8;
const TRAIL_EVERY = 12;

interface Throw { kind: 'launch' | 'nudge'; id: number; dx: number; dy: number; dv: number; step: number }
interface Aim extends AimView { kind: 'launch' | 'nudge'; left: boolean; /** The finger is on the body itself, not steering from elsewhere. */ on: boolean; since: number; want: { dx: number; dy: number; dv: number } | null; asked: { dx: number; dy: number; dv: number; step: number; id: number } | null; shown: (ShownPath & { t: Throw }) | null; beads: number }

export class CyclerToy {
  readonly cfg: CyclerConfig;
  session: CyclerSession;
  readonly sound = new ToySound();
  readonly sparks: Particles;
  readonly trails = new Map<number, Trail>();
  aim: Aim | null = null;
  /** The road shown: the picked probe's as long as it is picked, or for a while one just thrown. */
  look: { p: ShownPath; until: number } | null = null;
  private lookFor = -1;
  /** What a pull anywhere acts on: a probe, TIDE (the next launch), or -1. And when it was picked: a ring closes on it, wide enough to see round a thumb. */
  picked = { id: -1, at: -1 };
  /** This finger has picked already, so its lift is not a tap on something else. */
  private hasPicked = false;
  /** What was picked before this finger came down, for a pinch to give back. */
  private before = -1;
  /** What a tap here would pick, as things were when the finger landed. */
  private near = -1;
  private lookAsked = 0;
  private clock = new ToyClock();
  private runner = ForecastRunner.make();
  private glow = { home: 0, slot: 0, empty: 0 };
  private at = { x: 0, y: 0 };
  private rings = new Map<number, number>();

  constructor(readonly shell: ToyShell) {
    this.cfg = linkedKnobs(cyclerConfig(), new URLSearchParams(location.search).get('t'));
    this.session = cyclerSession(this.cfg);
    this.sparks = new Particles((id, out) => {
      if (id < 0) { const r = this.session.state.rocks[-id - 1]; if (!r) return false; trackAt(r, this.now, this.dt, out); return true; }
      return this.place(id, out);
    });
    shell.panel('cycler', 'Cycler tuning', this.cfg, cyclerConfig(), {
      Skimming: [['skimRadius', 8, 50, 1], ['skimRate', 2, 60, 1], ['skimPace', 15, 120, 1], ['cargoCap', 10, 120, 5], ['renewal', ['slow-regen', 'finite']], ['regenRate', 0, 2, 0.05]],
      Home: [['deliveryRadius', 20, 90, 1], ['beamRate', 5, 120, 5], ['rechargeRate', 2, 60, 1], ['slotGoal', 20, 400, 10], ['slotGrow', 1, 2, 0.05], ['startProbes', 1, 10, 1], ['maxProbes', 3, 16, 1]],
      Throwing: [['slingshotDrag'], ['maxLaunchDv', 6, 24, 0.5], ['maxNudgeDv', 2, 20, 0.5], ['probeTank', 5, 60, 1], ['slingshotCharge', 0, 12, 1], ['previewSec', 30, 150, 5]],
      Time: [['speed', 0.25, 3, 0.05], ['aimTimeScale', 0, 1, 0.05], ['nudgeTimeScale', 0, 1, 0.05]],
    }, () => this.restart());
    shell.gui.add(this.sound, 'enabled').name('sound (M)').onChange((on: boolean) => this.sound.setVolume(on, 0.5)).listen();
    this.fit();
    shell.tapSlip = TOUCH.dead; shell.tapFor = 450;
    shell.canvas.addEventListener('pointerup', () => this.sound.unlock());
    shell.start({
      grab: (x, y) => this.grab(x, y), drag: (x, y) => this.drag(x, y), release: () => this.release(), abort: () => this.abort(),
      tap: () => this.tap(), doubleTap: (x, y) => this.doubleTap(x, y),
      key: (k) => {
        if (k === 'm' || k === 'M') { this.sound.setVolume(!this.sound.enabled, 0.5); return true; }
        if (k === 'Escape') { if (this.aim) this.abort(); else this.unpick(); return true; }
        return false;
      },
      frame: (dt, g) => this.frame(dt, g),
    });
  }

  private get dt() { return this.session.world.config.dt; }
  /** The moment on screen: between the last two steps. */
  private get now() { return this.session.step - 1 + this.clock.part; }

  restart() {
    this.session = cyclerSession(this.cfg);
    this.trails.clear(); this.rings.clear();
    this.aim = null; this.look = null; this.lookFor = -1; this.picked = { id: -1, at: -1 };
    this.runner?.cancel('aim'); this.runner?.cancel('look');
    if (this.shell.focus >= 100) this.shell.setFocus(-1, 0, 0);
  }

  /** Belt and Dune across the width of a phone; the outer ring above and below, or a pinch away. */
  private fit() { const v = this.shell.view; v.W = window.innerWidth; v.H = window.innerHeight; v.scale = Math.min(v.W / 2 / 285, v.H / 2 / 420); }

  /** Where a body is on screen's moment, world units. */
  private place(id: number, out: { x: number; y: number }): boolean {
    const w = this.session.world, i = w.index(id);
    if (i < 0) return false;
    const b = w.bodies[i], k = this.clock.part;
    if (b.rail) trackAt(b.rail, this.now, this.dt, out);
    else { out.x = w.startX[i] + (b.x - w.startX[i]) * k; out.y = w.startY[i] + (b.y - w.startY[i]) * k; }
    return true;
  }

  /** css position of a body (scripts and touches). */
  screenOf(id: number): [number, number] { this.place(id, this.at); return [this.shell.view.sx(this.at.x), this.shell.view.sy(this.at.y)]; }

  private away(id: number, x: number, y: number) { const [sx, sy] = this.screenOf(id); return Math.hypot(sx - x, sy - y); }

  /** How far a finger is from a probe, or from where it was a moment ago: a thumb is always a little late. */
  private miss(id: number, x: number, y: number) {
    const w = this.session.world, b = w.body(id)!, mid = this.shell.focus >= 0 ? w.body(this.shell.focus) : undefined;
    const [sx, sy] = this.screenOf(id), k = this.shell.view.scale * TOUCH.late * this.clock.rate;
    const bx = -(b.vx - (mid?.vx ?? 0)) * k, by = (b.vy - (mid?.vy ?? 0)) * k, L = bx * bx + by * by;
    const t = L > 0 ? Math.max(0, Math.min(1, ((x - sx) * bx + (y - sy) * by) / L)) : 0;
    return Math.hypot(sx + bx * t - x, sy + by * t - y);
  }

  /** The probe nearest a finger here, within `reach` css px, or -1. */
  private under(x: number, y: number, reach: number): number {
    let best = -1;
    for (const p of this.session.state.probes) if (this.session.world.body(p.id)) { const d = this.miss(p.id, x, y); if (d < reach) { reach = d; best = p.id; } }
    return best;
  }

  // ---- fingers ----

  private pullFrom(id: number, x: number, y: number, on: boolean) {
    this.aim = { kind: id === TIDE ? 'launch' : 'nudge', from: id, x0: x, y0: y, x, y, power: 0, locked: false, letGo: 0, left: false, on, since: this.shell.time, want: null, asked: null, shown: null, beads: 0 };
  }

  private grab(x: number, y: number): boolean {
    const s = this.session, ready = slotsReady(s.state) > 0, sel = this.picked.id;
    this.before = sel;
    this.hasPicked = false;
    const home = this.away(TIDE, x, y);
    this.near = this.under(x, y, TOUCH.far);
    if (ready && home < TOUCH.home && (this.near < 0 || home < this.miss(this.near, x, y))) this.near = TIDE;

    let id = this.under(x, y, TOUCH.on);
    if (ready && home < TOUCH.on && (id < 0 || home < this.miss(id, x, y))) id = TIDE;
    if (id < 0 && sel < 0) {
      if (!ready && home < TOUCH.on) { this.glow.empty = 1; this.sound.detent(); }
      return false;
    }
    this.pullFrom(id < 0 ? sel : id, x, y, id >= 0);
    // Picked as the finger lands, not as it lifts: however long or shaky the tap, it has worked.
    if (id >= 0 && id !== TIDE && id !== sel) this.pick(id);
    return true;
  }

  /** From now on a pull anywhere is for this one, and its road stays up. */
  private pick(id: number) {
    this.hasPicked = true;
    this.picked = { id, at: this.shell.time };
    if (this.look?.p.id !== id) this.look = null;
    this.lookFor = id === TIDE ? -1 : id;
    this.lookAsked = this.session.step;
    this.sound.detent();
  }

  private unpick() {
    if (this.look && this.look.p.id === this.picked.id) this.look.until = this.shell.time + 0.8;
    this.picked = { id: -1, at: -1 };
    this.lookFor = -1;
    this.runner?.cancel('look');
  }

  private abort() {
    this.aim = null;
    this.runner?.cancel('aim');
    if (this.picked.id === this.before) return;
    if (this.before === TIDE || this.session.world.body(this.before)) this.pick(this.before); else this.unpick();
  }

  private drag(x: number, y: number) {
    const a = this.aim;
    if (!a) return;
    a.x = x; a.y = y;
    const px = x - a.x0, py = y - a.y0, len = Math.hypot(px, py), b = this.session.world.body(a.from);
    if (len > TOUCH.dead) a.left = true;
    a.power = b ? pull(len, TOUCH.dead, a.kind === 'launch' ? TOUCH.full : TOUCH.nudgeFull, TOUCH.power) : 0;
    const most = a.kind === 'launch' ? this.cfg.maxLaunchDv : Math.min(this.cfg.maxNudgeDv, b?.fuel ?? 0);
    if (!b || a.power <= 0 || most < 0.05) { a.want = null; a.locked = false; return; }
    const way = this.cfg.slingshotDrag ? -1 : 1, was = a.locked;
    const d = detent(Math.atan2(-py * way, px * way), Math.atan2(b.vy, b.vx), TOUCH.detentDeg);
    a.locked = d.locked;
    if (d.locked && !was) this.sound.detent();
    a.want = { dx: Math.cos(d.angle), dy: Math.sin(d.angle), dv: a.power * most };
  }

  private release() {
    const a = this.aim;
    this.aim = null;
    this.runner?.cancel('aim');
    if (!a?.want || !this.session.world.body(a.from)) return;
    // A road asked for before this doesn't have this throw in it.
    this.runner?.cancel('look');
    this.lookFor = -1;
    // What was on screen is what flies, to the bit, as long as its moment hasn't passed.
    const s = this.session, good = a.shown && a.shown.t.step >= s.step && (a.kind === 'nudge' || a.shown.t.id === s.state.nextId);
    const t: Throw = good ? a.shown!.t : { kind: a.kind, id: a.kind === 'launch' ? s.state.nextId : a.from, ...a.want, step: s.step };
    if (t.kind === 'launch') s.commitAction({ kind: 'launch', dx: t.dx, dy: t.dy, dv: t.dv }, t.step);
    else {
      s.commitInput({ kind: 'burn', ship: t.id, step: t.step, dx: t.dx, dy: t.dy, dv: t.dv, accel: CYCLER.nudgeAccel });
      const b = s.world.body(t.id)!;
      this.sparks.jet(26, b.x, b.y, b.vx, b.vy, -t.dx, -t.dy, 34 + 5 * t.dv, 0.42, 0.75, 7, Glow.Amber);
      this.sound.fling(t.dv / this.cfg.maxNudgeDv);
    }
    this.lookAsked = s.step;
    if (a.shown && t === a.shown.t) this.look = { p: a.shown, until: this.shell.time + 5 };
    else this.lookFor = t.id;
  }

  private tap() {
    if (this.hasPicked) return;
    const { near } = this, sel = this.picked.id;
    if (near >= 0 && near !== sel) this.pick(near);
    else if (near < 0 && sel >= 0) this.unpick();
  }

  private doubleTap(x: number, y: number) {
    let id = this.under(x, y, TOUCH.on);
    if (id < 0) for (const p of CYCLER.planets) if (this.away(p.id, x, y) < 40) id = p.id;
    if (id < 0 || id === this.shell.focus) this.shell.setFocus(-1, 0, 0);
    else { this.place(id, this.at); this.shell.setFocus(id, this.at.x, this.at.y); }
  }

  // ---- looking ahead ----

  private forecast(channel: string, id: number, extra: Input[], done: (f: Forecast) => void) {
    const n = Math.round(this.cfg.previewSec / this.dt);
    const f = new Forecast(this.session.world, [...this.session.coming(id), ...extra], SAMPLE, [id], false, id, Math.floor(n / SAMPLE) + 2, false), to = this.session.step + n;
    if (this.runner?.ok) this.runner.run(channel, f, to, done);
    else { f.extend(to); done(f); }
  }

  private shownPath(f: Forecast, id: number, from: number, born: number): ShownPath {
    const pred = f.prediction(), p = this.session.state.probes.find((q) => q.id === id);
    return { id, pred, from, crashed: !!crashIn(pred, id), read: readPath(this.session.state, this.session.world, pred, id, from, born, p?.cargo ?? 0) };
  }

  /** Keeps the road under the thumb true: worked out again when the thumb moves, or its moment is about to pass. The last whole one stays up meanwhile. */
  private ahead() {
    const a = this.aim, s = this.session;
    if (a) {
      const w = a.want, was = a.asked;
      if (!w) { a.shown = null; a.asked = null; a.beads = 0; this.runner?.cancel('aim'); }
      else if (!was || was.dx !== w.dx || was.dy !== w.dy || was.dv !== w.dv || was.step < s.step + 3 || (a.kind === 'launch' && was.id !== s.state.nextId)) {
        const step = s.step + LEAD, id = a.kind === 'launch' ? s.state.nextId : a.from, t: Throw = { kind: a.kind, id, ...w, step };
        a.asked = { ...w, step, id };
        const input: Input = a.kind === 'launch'
          ? { kind: 'spawn', step, body: probeBody(s.world, this.cfg, id, step, w.dx, w.dy, w.dv) }
          : { kind: 'burn', ship: id, step, dx: w.dx, dy: w.dy, dv: w.dv, accel: CYCLER.nudgeAccel };
        this.forecast('aim', id, [input], (f) => {
          if (this.aim !== a || !a.want || this.session !== s) return;
          // Before a launch leaves there is no probe to sample.
          const from = a.kind === 'launch' ? Math.floor((step - f.start) / SAMPLE) + 1 : 0;
          a.shown = { ...this.shownPath(f, id, from, a.kind === 'launch' ? step : s.state.probes.find((q) => q.id === id)?.born ?? 0), t };
          const beads = a.shown.crashed ? 0 : a.shown.read.returns.length;
          if (beads > a.beads && beads >= 2) this.sound.resonance(beads);
          a.beads = beads;
        });
      }
    }
    const sel = this.picked.id;
    if (sel >= FIRST_PROBE && this.lookFor < 0 && !a?.want && s.step - this.lookAsked > (this.look ? LOOK_EVERY : 0.5) / this.dt) { this.lookFor = sel; this.lookAsked = s.step; }
    const id = this.lookFor;
    if (id >= 0 && s.world.body(id)) {
      this.lookFor = -1;
      this.forecast('look', id, [], (f) => {
        if (this.session !== s || !s.world.body(id)) return;
        this.look = { p: this.shownPath(f, id, 0, s.state.probes.find((q) => q.id === id)?.born ?? 0), until: this.shell.time + 6 };
      });
    }
    if (this.look && ((this.shell.time > this.look.until && this.look.p.id !== sel) || (this.look.p.id < s.state.nextId && this.look.p.pred.steps[this.look.p.from] < s.step && !s.world.body(this.look.p.id)))) this.look = null;
  }

  // ---- each frame ----

  private step() {
    const s = this.session;
    s.stepOnce();
    if (s.step % TRAIL_EVERY) return;
    for (const p of s.state.probes) {
      const b = s.world.body(p.id);
      if (!b) continue;
      let t = this.trails.get(p.id);
      if (!t) this.trails.set(p.id, (t = new Trail(210)));
      t.push(s.step, b.x, b.y, Math.hypot(b.vx, b.vy));
    }
  }

  private happened(e: CyclerEvent) {
    const s = this.session, w = s.world, P = this.sparks, b = 'probe' in e ? w.body(e.probe) : undefined;
    switch (e.type) {
      case 'skim': {
        const r = s.state.rocks[e.rock];
        trackAt(r, s.step, this.dt, this.at);
        const { x, y } = this.at, hue = e.grade >= 5 ? Glow.Violet : e.grade >= 3 ? Glow.Cyan : Glow.Gold;
        const n = 1 + Math.round(Math.min(3, e.amount * 2.2));
        for (let i = 0; i < n; i++) P.draw_in(x + (Math.random() - 0.5) * 4, y + (Math.random() - 0.5) * 4, -r.w * y, r.w * x, e.probe, 0.3 + 0.16 * Math.random(), 4.5 + Math.random() * 2.5, i ? hue : Glow.Gold, (Math.random() - 0.5) * 0.7);
        this.sound.skim(e.grade);
        break;
      }
      case 'deliver': {
        if (!b) break;
        for (let i = 0; i < 5; i++) P.draw_in(b.x, b.y, b.vx, b.vy, TIDE, 0.45 + 0.25 * Math.random(), 6 + 3 * Math.random(), Glow.Gold, 0.25 + 0.35 * Math.random());
        this.glow.home = 1;
        // One chord and one ripple a pass, however long the stream.
        if ((this.rings.get(e.probe) ?? -1e9) < s.step - 360) { this.sound.home(Math.min(1, e.worth)); this.place(TIDE, this.at); P.ring(this.at.x, this.at.y, 10, this.cfg.deliveryRadius * 1.15, 1.1, Glow.Gold, TIDE); }
        this.rings.set(e.probe, s.step);
        break;
      }
      case 'slingshot':
        if (b) { P.ring(b.x, b.y, 3, 30 + 34 * e.closeness, 0.9, Glow.Cyan, e.probe); P.ring(b.x, b.y, 2, 16 + 20 * e.closeness, 0.6, Glow.White, e.probe); P.jet(14, b.x, b.y, b.vx, b.vy, -b.vx, -b.vy, 22, 1.1, 0.7, 6, Glow.Cyan); }
        this.sound.sling(e.closeness);
        break;
      case 'launch': {
        const at = w.body(e.probe);
        if (at) {
          const t = w.body(TIDE)!, dx = at.vx - t.vx, dy = at.vy - t.vy, v = Math.hypot(dx, dy) || 1;
          P.jet(24, at.x, at.y, t.vx, t.vy, -dx / v, -dy / v, 30 + 2 * v, 0.5, 0.8, 7, Glow.Amber);
          P.ring(at.x, at.y, 2, 22, 0.6, Glow.White, TIDE);
          this.sound.fling(Math.min(1, v / this.cfg.maxLaunchDv));
        }
        break;
      }
      case 'lost': {
        this.trails.delete(e.probe);
        this.rings.delete(e.probe);
        if (this.aim?.from === e.probe) this.aim = null;
        if (this.picked.id === e.probe) this.unpick();
        if (this.shell.focus === e.probe) this.shell.setFocus(-1, 0, 0);
        const soft = e.why !== 'crash';
        P.jet(soft ? 16 : 36, e.x, e.y, soft ? e.vx * 0.5 : e.vx * 0.2, soft ? e.vy * 0.5 : e.vy * 0.2, 1, 0, soft ? 12 : 34, Math.PI, soft ? 1.1 : 0.8, soft ? 5 : 8, soft ? Glow.Cyan : Glow.Amber);
        if (!soft) { P.ring(e.x, e.y, 2, 26, 0.7, Glow.Crimson); this.sound.thud(); } else if (e.why === 'retire') this.sound.dissolve();
        break;
      }
      case 'slot':
        this.glow.slot = 1;
        this.place(TIDE, this.at);
        for (let i = 0; i < 3; i++) P.ring(this.at.x, this.at.y, 8 + 8 * i, 90 + 40 * i, 1.3 + 0.35 * i, Glow.Gold, TIDE);
        this.sound.slot();
        break;
    }
  }

  private frame(dt: number, g: CanvasRenderingContext2D) {
    const s = this.session, a = this.aim, c = this.cfg;
    // A finger held still on a probe lets it go: a ring closes first, and moving calls it off.
    if (a && a.kind === 'nudge' && a.on && !a.left) {
      const held = this.shell.time - a.since - TOUCH.holdFrom;
      a.letGo = Math.max(0, held / (TOUCH.holdFor - TOUCH.holdFrom));
      if (a.letGo >= 1) { s.commitAction({ kind: 'retire', probe: a.from }); this.aim = null; }
    } else if (a) a.letGo = 0;

    if (this.picked.id === TIDE && !a && slotsReady(s.state) <= 0) this.unpick();
    const want = !a ? c.speed : a.kind === 'launch' ? c.aimTimeScale : c.nudgeTimeScale;
    const game = this.clock.run(dt, want, 0.12, this.dt, () => this.step());
    for (const e of s.events) this.happened(e);
    s.events.length = 0;
    this.ahead();

    const f = this.shell.focus;
    if (f >= 0 && this.place(f, this.at)) this.shell.followTo(this.at.x, this.at.y, dt);
    else this.shell.followTo(0, 0, dt);
    this.glow.home = Math.max(0, this.glow.home - dt * 1.6);
    this.glow.slot = Math.max(0, this.glow.slot - dt * 0.6);
    this.glow.empty = Math.max(0, this.glow.empty - dt * 2.5);

    const paths = [];
    const L = this.look;
    if (L && !(this.aim?.want && this.aim.from === L.p.id)) paths.push({ p: L.p, alpha: (L.p.id === this.picked.id ? 1 : Math.min(1, (L.until - this.shell.time) / 1.5)) * (this.aim?.want ? 0.35 : 0.85), aiming: false });
    if (this.aim?.shown) paths.push({ p: this.aim.shown, alpha: 1, aiming: true });
    drawCycler(g, { s, shell: this.shell, now: this.now, part: this.clock.part, time: this.shell.time, game, trails: this.trails, sparks: this.sparks, paths, aim: this.aim, picked: this.picked, glow: this.glow });
  }
}
