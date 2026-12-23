// The trips preset's screen furniture: the arrival slider over a chart of what
// each arrival is worth, a card for a tapped rock (its lane, its share of the
// fleet), and one line about the whole fleet. Plain DOM over the canvas; touches
// it only when something changed.

import type { App } from './app';
import { FIRST, LAST, TripDesk } from './tripdesk';
import { STEPS } from '../game/trips';

const el = (tag: string, cls: string, parent: HTMLElement, text = '') => { const e = document.createElement(tag); e.className = cls; e.textContent = text; parent.append(e); return e; };

export class TripBar {
  readonly el = document.createElement('div');
  private head: HTMLElement;
  private facts: HTMLElement;
  private leave: HTMLButtonElement;
  private chart = document.createElement('canvas');
  private bar: HTMLElement;
  private card: HTMLElement;
  private cardText: HTMLElement;
  private fleet: HTMLElement;
  private less: HTMLButtonElement;
  private more: HTMLButtonElement;
  private go: HTMLButtonElement;
  /** The rock whose card is up, or -1. */
  rock = -1;
  private drawn = '';
  private said = '';
  private idleAt = 0;

  /** `plan`: open a plan to a body. */
  constructor(private app: App, private plan: (body: number) => void, parent: HTMLElement = document.body) {
    this.el.id = 'trips';
    this.fleet = el('div', 'fleet', this.el);
    this.fleet.setAttribute('role', 'status');
    this.bar = el('div', 'bar', this.el);
    const top = el('div', 'top', this.bar);
    this.head = el('div', 'head', top);
    this.leave = this.button(top, 'leave', '', () => { const k = app.desk; k.leaveNow = !k.leaveNow; });
    this.bar.append(this.chart);
    this.facts = el('div', 'facts', this.bar);
    this.card = el('div', 'card', this.el);
    this.cardText = el('div', 'text', this.card);
    this.less = this.button(this.card, 'step', '−', () => this.share(-1), 'Fewer robots here');
    this.more = this.button(this.card, 'step', '+', () => this.share(1), 'More robots here');
    this.go = this.button(this.card, 'go', 'Plan trip', () => { const r = this.rock; if (r >= 0) this.plan(r); });
    const c = this.chart;
    c.tabIndex = 0;
    c.setAttribute('role', 'slider');
    c.setAttribute('aria-label', 'When to arrive');
    c.setAttribute('aria-valuemin', String(FIRST)); c.setAttribute('aria-valuemax', String(LAST));
    let held = -1;
    const at = (e: PointerEvent) => { const r = c.getBoundingClientRect(); app.desk.setArrival(((e.clientX - r.left) / r.width) * LAST); };
    c.addEventListener('pointerdown', (e) => { held = e.pointerId; c.setPointerCapture(e.pointerId); at(e); });
    c.addEventListener('pointermove', (e) => { if (e.pointerId === held) at(e); });
    for (const ev of ['pointerup', 'pointercancel'] as const) c.addEventListener(ev, () => { held = -1; });
    c.addEventListener('keydown', (e) => {
      const d = e.key === 'ArrowLeft' ? -1 : e.key === 'ArrowRight' ? 1 : 0;
      if (d) { app.desk.setArrival(app.desk.arrival + d * (e.shiftKey ? 5 : 0.5)); e.preventDefault(); e.stopPropagation(); }
    });
    parent.append(this.el);
  }

  private button(parent: HTMLElement, cls: string, text: string, press: () => void, label = text): HTMLButtonElement {
    const b = document.createElement('button');
    b.type = 'button'; b.className = cls; b.textContent = text;
    if (label) b.setAttribute('aria-label', label);
    // On the lift, not the click after it: browsers drop that after a quick drag (controls.ts).
    let held = -1;
    b.addEventListener('pointerdown', (e) => { if (e.pointerType !== 'mouse') held = e.pointerId; });
    b.addEventListener('pointercancel', () => { held = -1; });
    b.addEventListener('pointerup', (e) => { if (e.pointerId !== held) return; held = -1; const r = b.getBoundingClientRect(); if (e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom) press(); });
    b.addEventListener('touchend', (e) => { if (e.cancelable) e.preventDefault(); });
    b.addEventListener('click', press);
    parent.append(b);
    return b;
  }

  private lane() { const g = this.app.game; return g.routes.find((r) => r.to === this.rock && !!this.app.rules.market(g, r.from)); }

  private share(by: number) {
    const r = this.lane();
    if (r) this.app.action({ kind: 'share', route: r.id, share: Math.max(0, Math.min(9, (r.share ?? 1) + by)) });
  }

  /** A tap on the map with no plan open: a rock shows its card, anything else puts it away. */
  tapped(body: number) { this.rock = body >= 0 && this.app.rules.deposit(this.app.game, body) ? body : -1; }

  update() {
    const a = this.app, on = TripDesk.on(a);
    this.el.hidden = !on;
    if (!on) return;
    const d = a.draft, k = a.desk;
    if (d) this.rock = -1;
    this.bar.hidden = !d || d.target < 0 || !k.options.length;
    if (!this.bar.hidden) this.plot();
    this.card.hidden = this.rock < 0;
    if (a.realTime - this.idleAt < 0.2 && !d) return;
    this.idleAt = a.realTime;
    this.words();
  }

  private words() {
    const a = this.app, g = a.game, R = a.settings.rules;
    const fleet = g.ships.filter((s) => s.id !== g.pilot);
    const idle = fleet.filter((s) => s.run && s.run.lane < 0 && !!a.world.body(s.id)?.attach && !!a.rules.market(g, a.world.body(s.id)!.attach!.host)).length;
    const got = g.markets.reduce((n, m) => n + (m.delivered ?? 0), 0), built = a.rules.robotsFor(got);
    let next = got; while (a.rules.robotsFor(next) <= built) next += 1;
    const pace = g.routes.reduce((n, r) => n + a.rules.lanePace(r, a.world.step), 0);
    const bits = [`${g.ships.length} robot${g.ships.length === 1 ? '' : 's'}`];
    if (pace > 0) bits.push(`${Math.round(pace)} a minute`);
    if (idle) bits.push(`${idle} idle: open another rock`);
    else if (g.ships.length + g.builds.length < R.maxShips) bits.push(`next robot in ${Math.ceil(next - got)}`);
    const r = this.lane(), dep = this.rock >= 0 ? a.rules.deposit(g, this.rock) : undefined;
    let card = '';
    if (dep) {
      const n = r ? fleet.filter((s) => s.run?.lane === r.id).length : 0, sh = r?.share ?? 1;
      card = `${a.look(dep.body).name}\n${Math.round(dep.ore)} ore${(dep.grade ?? 1) > 1 ? `, worth ×${dep.grade}` : ''}\n${!r ? 'Fly there once and robots follow' : dep.ore < 1 ? 'Mined out' : `${n} robot${n === 1 ? '' : 's'}, share ${sh}`}`;
    }
    const all = `${bits.join(' · ')}|${card}`;
    if (all === this.said) return;
    this.said = all;
    this.fleet.textContent = bits.join(' · ');
    this.cardText.textContent = card;
    this.less.hidden = this.more.hidden = !r;
    this.go.hidden = !dep || dep.ore < 1;
  }

  private plot() {
    const a = this.app, k = a.desk, d = a.draft!, c = this.chart;
    const W = c.clientWidth, H = c.clientHeight, dpr = Math.min(3, window.devicePixelRatio || 1);
    const key = `${k.version}:${W}:${H}:${dpr}:${k.arr}:${d.version}:${a.draftReady}`;
    if (key === this.drawn || !W) return;
    this.drawn = key;
    if (c.width !== Math.round(W * dpr)) { c.width = Math.round(W * dpr); c.height = Math.round(H * dpr); }
    const g = c.getContext('2d')!, R = a.settings.rules, now = a.world.step;
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    g.clearRect(0, 0, W, H);
    const base = H - 16, X = (s: number) => (s / LAST) * W, most = k.outbound ? R.cargoCap : Math.max(1, a.world.body(d.ship)!.fuel), w = W / LAST;
    const good = k.outbound ? '255,199,89' : '92,199,255';
    for (const o of k.options) {
      const t = k.known(o);
      if (!t) continue;
      const v = k.verdict(t), x = X((o.arr - now) / STEPS), sure = o.trip !== undefined;
      const h = v.ok ? 4 + (Math.min(v.room, most) / most) * (base - 10) : 3;
      g.fillStyle = v.ok ? `rgba(${good},${sure ? 0.75 : 0.28})` : `rgba(255,120,90,${sure ? 0.55 : 0.2})`;
      g.fillRect(x - w / 2 + 0.5, base - h, Math.max(1, w - 1), h);
    }
    g.fillStyle = 'rgba(220,235,255,0.55)';
    g.font = '500 11px ui-sans-serif, system-ui, sans-serif';
    g.textAlign = 'center'; g.textBaseline = 'alphabetic';
    for (let s = 15; s < LAST; s += 15) g.fillText(`${s}s`, X(s), H - 3);
    if (k.arr >= 0) {
      const x = X(k.arrival);
      if (k.found) { const x0 = X((k.trip!.dep - now) / STEPS); g.fillStyle = 'rgba(220,235,255,0.85)'; g.fillRect(x0, base, Math.max(1, x - x0), 2); g.fillRect(x0 - 1, base - 4, 2, 8); }
      g.fillStyle = '#dcebff';
      g.fillRect(x - 1, 2, 2, base - 2);
      g.beginPath(); g.arc(x, 8, 7, 0, Math.PI * 2); g.fill();
    }
    const name = a.look(d.target).name, sec = (s: number) => `${Math.max(0, s).toFixed(s < 9.95 ? 1 : 0)} s`;
    const v = k.found ? k.verdict(k.trip!) : null;
    this.head.textContent = k.arr < 0 ? `To ${name}` : `At ${name} in ${sec(k.arrival)}`;
    this.leave.textContent = k.leaveNow ? 'Leave: now' : 'Leave: best time';
    this.leave.hidden = !a.world.body(d.ship)?.attach;
    this.facts.textContent = !v ? '' : [
      `${k.trip!.dep - now > 60 ? `leaves in ${sec((k.trip!.dep - now) / STEPS)}` : 'leaves now'}, flies ${sec((k.trip!.arr - k.trip!.dep) / STEPS)}`,
      `fuel ${Math.round(v.fuel)}${v.home ? ` + ${Math.round(v.home)} home` : ''}`,
      k.outbound ? `carries ${Math.round(v.room)} ore` : `${Math.round(v.room)} fuel to spare`,
    ].join(' · ');
    c.setAttribute('aria-valuenow', k.arrival.toFixed(0));
    c.setAttribute('aria-valuetext', `${this.head.textContent}. ${this.facts.textContent}`);
  }
}
