// DOM overlay: top stats, selection card (logistics actions), time bar,
// toasts, help and the goal screen. Cards are rebuilt only when their
// structure changes; live numbers update in place every frame.

import { elements, hill, period } from '../sim/kepler';
import { AttachMode, Kind, type Body } from '../sim/world';
import { SCENARIOS } from '../game/scenarios';
import { primaryOf, type Route, type ShipState } from '../game/rules';
import { dialLabel, phaseDial } from './dial';
import { fmtEta, fmtTime } from './fmt';
import { type App, SPEEDS, STEPS_PER_SEC } from './app';
import { shipColor } from './render';

const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]!);
const rgb = (c: number[]) => `rgb(${c.map((v) => Math.round(v * 255)).join(',')})`;

export interface HudHooks {
  onScenario?: (key: string) => void;
  onRestart?: () => void;
  onPanel?: () => void;
  onSound?: () => void;
}

export class Hud {
  root: HTMLElement;
  top: HTMLElement;
  card: HTMLElement;
  bar: HTMLElement;
  toasts: HTMLElement;
  overlay: HTMLElement;
  hintEl: HTMLElement;
  coachEl: HTMLElement;
  cardKey = '';
  barKey = '';
  topKey = '';
  goalShown = -1;
  values = new Map<string, string>();

  constructor(public app: App, public hooks: HudHooks = {}) {
    this.root = document.getElementById('hud')!;
    this.root.innerHTML = `
      <div id="top" class="glass"></div>
      <div id="topright">
        <button class="icon" data-act="help" title="Help (?)">?</button>
        <button class="icon" data-act="sound" title="Sound (M)">♪</button>
        <button class="icon" data-act="panel" title="Tuning panel (G)">⚙</button>
      </div>
      <div id="card" class="glass hidden"></div>
      <div id="bar" class="glass"></div>
      <div id="toasts"></div>
      <div id="hint" class="hidden"></div>
      <div id="coach" class="hidden"></div>
      <div id="overlay" class="hidden"></div>`;
    this.top = this.root.querySelector('#top')!;
    this.card = this.root.querySelector('#card')!;
    this.bar = this.root.querySelector('#bar')!;
    this.toasts = this.root.querySelector('#toasts')!;
    this.overlay = this.root.querySelector('#overlay')!;
    this.hintEl = this.root.querySelector('#hint')!;
    this.coachEl = this.root.querySelector('#coach')!;
    this.root.addEventListener('click', (e) => this.click(e));
    this.root.addEventListener('change', (e) => this.change(e));
    // Hold-to-rewind button.
    this.bar.addEventListener('pointerdown', (e) => {
      const t = (e.target as HTMLElement).closest('[data-hold]');
      if (t) { app.rewinding = true; (t as HTMLElement).setPointerCapture(e.pointerId); }
    });
    const stop = () => { app.rewinding = false; };
    this.bar.addEventListener('pointerup', stop);
    this.bar.addEventListener('pointercancel', stop);
  }

  reset() {
    this.cardKey = ''; this.barKey = ''; this.topKey = '';
    this.goalShown = -1;
    this.overlay.classList.add('hidden');
    const hint = this.app.built.hint;
    if (hint) this.hint(hint, 9);
  }

  hint(text: string, secs = 5) {
    this.hintEl.textContent = text;
    this.hintEl.classList.remove('hidden');
    clearTimeout((this.hintEl as unknown as { _t: number })._t);
    (this.hintEl as unknown as { _t: number })._t = window.setTimeout(() => this.hintEl.classList.add('hidden'), secs * 1000);
  }

  toast(text: string, kind = 'info', color?: string) {
    const el = document.createElement('div');
    el.className = `toast ${kind}`;
    if (color) el.style.borderLeftColor = color;
    el.textContent = text;
    this.toasts.appendChild(el);
    while (this.toasts.children.length > 5) this.toasts.firstChild!.remove();
    setTimeout(() => el.classList.add('out'), 3800);
    setTimeout(() => el.remove(), 4400);
  }

  // --------------------------------------------------------------- update

  update() {
    this.updateTop();
    this.updateCard();
    this.updateBar();
    this.updateGoal();
    this.updateCoach();
    for (const el of this.root.querySelectorAll<HTMLElement>('[data-v]')) {
      const v = this.values.get(el.dataset.v!);
      if (v !== undefined && el.textContent !== v) el.textContent = v;
    }
    for (const el of this.root.querySelectorAll<HTMLElement>('[data-w]')) {
      const v = this.values.get(el.dataset.w!);
      if (v !== undefined) el.style.width = v;
    }
  }

  private set(k: string, v: string) { this.values.set(k, v); }

  /** Fleet list (under the ROBOTS stat): open, and the structure it was built for. */
  private fleetOpen = false;
  private fleetKey = '';

  /**
   * One line per robot: where it is, what it's doing, and when it next
   * leaves or arrives. Tapping a line selects the robot. Hidden until the
   * ROBOTS stat is tapped (vision §5: no dashboards by default).
   */
  private updateFleet() {
    const a = this.app;
    const el = this.top.querySelector<HTMLElement>('[data-fleet]');
    if (!el) return;
    const ships = a.game.ships.filter((s) => a.world.body(s.id));
    const key = ships.map((s) => s.id).join(',') + '|' + a.selected;
    if (key !== this.fleetKey) {
      this.fleetKey = key;
      el.innerHTML = ships.length
        ? ships.map((s) => `<button class="fl ${s.id === a.selected ? 'sel' : ''}" data-act="pick" data-id="${s.id}"><span class="dot" style="background:${rgb(shipColor(s.id))}"></span><span class="nm">${esc(s.name)}</span><span class="what" data-v="fl-w-${s.id}"></span><span class="eta" data-v="fl-t-${s.id}"></span></button>`).join('')
        : `<div class="dim">No robots yet.</div>`;
    }
    for (const s of ships) {
      const [what, eta] = this.fleetLine(s);
      this.set(`fl-w-${s.id}`, what);
      this.set(`fl-t-${s.id}`, eta);
    }
  }

  /** A robot's fleet line: [where / what, when]. */
  private fleetLine(s: ShipState): [string, string] {
    const a = this.app;
    const b = a.world.body(s.id)!;
    if (b.attach?.mode === AttachMode.Crash) return [`crashed on ${a.look(b.attach.host).name}`, ''];
    if (s.fly) {
      const r = a.game.routes.find((x) => x.id === s.fly!.route);
      // No arrival time here: the taught flight time is off by the launch
      // nudge and fixes; the card's prediction has the real one.
      return [r ? `→ ${a.look(r.to).name}` : 'flying', 'en route'];
    }
    if (b.attach) {
      const at = a.look(b.attach.host).name;
      if (!s.auto) return [`at ${at}`, s.orders.length ? 'autopilot off' : 'no orders'];
      const n = a.rules.nextLaunch(a.game, a.world, s);
      if (!n) return [`at ${at}`, 'waiting'];
      const to = a.look(n.route.to).name;
      if (!Number.isFinite(n.ready)) return [`at ${at}`, 'low fuel'];
      if (n.open) return [`at ${at}, for ${to}`, 'leaving now'];
      return [`at ${at}, for ${to}`, Number.isFinite(n.window) ? `leaves ~${fmtEta(n.window)}` : 'waiting'];
    }
    if (a.world.burns.some((u) => u.ship === b.id)) return ['burning', ''];
    return ['coasting', a.targetOf(b.id) >= 0 ? `→ ${a.look(a.targetOf(b.id)).name}` : ''];
  }

  /** Last phase dial drawn (so unchanged frames skip the DOM). */
  private dialSvg = '';

  private updateTop() {
    const a = this.app;
    const g = a.game;
    const logistics = a.built.mode === 'logistics';
    const key = `${a.settings.scenario}:${logistics}:${!!g.goal}:${g.goal?.time ?? 0}:${!!g.puzzle}:${this.fleetOpen}`;
    if (key !== this.topKey) {
      this.topKey = key;
      const opts = SCENARIOS.map((s) => `<option value="${s.key}" ${s.key === a.settings.scenario ? 'selected' : ''}>${esc(s.label)}</option>`).join('');
      this.top.innerHTML = `
        <div class="brand">slingbase <span class="sub">web</span></div>
        <select data-act="scenario">${opts}</select>
        <button class="small" data-act="restart" title="Restart scenario">↺</button>
        <div class="stats">
          ${g.puzzle ? `<div class="stat"><span class="k">Δv spent</span><span class="v gold" data-v="spent"></span></div>
          <div class="stat"><span class="k">medals</span><span class="v medals">🥇 ${g.puzzle.medals[0]} · 🥈 ${g.puzzle.medals[1]} · 🥉 ${g.puzzle.medals[2]}</span></div>
          ${g.puzzle.targets.length > 1 ? `<div class="stat"><span class="k">reached</span><span class="v" data-v="visited"></span></div>` : ''}` : logistics ? `<div class="stat"><span class="k">ore</span><span class="v gold" data-v="stock"></span></div>
          <div class="stat"><span class="k">delivered</span><span class="v" data-v="delivered"></span></div>
          <button class="stat fleetbtn ${this.fleetOpen ? 'open' : ''}" data-act="fleet" title="Show every robot: where it is and when it leaves" aria-expanded="${this.fleetOpen}"><span class="k">robots ${this.fleetOpen ? '▴' : '▾'}</span><span class="v" data-v="robots"></span></button>` : ''}
          <div class="stat"><span class="k">time</span><span class="v" data-v="time"></span></div>
        </div>
        ${g.goal ? `<div class="goalbar"><div class="fill" data-w="goalw"></div></div>` : ''}
        ${logistics && !g.puzzle && this.fleetOpen ? `<div class="fleet" data-fleet></div>` : ''}`;
      this.fleetKey = '';
    }
    if (logistics && !g.puzzle && this.fleetOpen) this.updateFleet();
    // Desktop: the card sits under the top bar, which grows with the fleet list.
    this.card.style.top = this.fleetOpen && logistics && window.innerWidth > 700 ? `${this.top.offsetTop + this.top.offsetHeight + 10}px` : '';
    this.root.classList.toggle('fleet-open', this.fleetOpen && logistics && !g.puzzle);
    const t = a.world.step / STEPS_PER_SEC;
    if (g.puzzle) {
      this.set('spent', (g.doneStep >= 0 ? g.score : a.rules.fuelSpent(g, a.world)).toFixed(1));
      this.set('visited', `${g.visited.length} / ${g.puzzle.targets.length}`);
    }
    this.set('stock', g.stock.toFixed(0));
    this.set('delivered', g.goal ? `${g.delivered.toFixed(0)} / ${g.goal.ore}` : g.delivered.toFixed(0));
    this.set('robots', String(a.world.ships.length));
    this.set('time', g.goal && g.goal.time ? `${fmtTime(t)} / ${fmtTime(g.goal.time)}` : fmtTime(t));
    if (g.goal) this.set('goalw', `${Math.min(100, (g.delivered / g.goal.ore) * 100).toFixed(1)}%`);
  }

  private updateBar() {
    const a = this.app;
    const frame = a.frame >= 0 ? a.look(a.frame).name : 'Sun';
    const key = `${a.paused}:${a.speedIdx}:${frame}:${a.session.log.length > 0}`;
    if (key !== this.barKey) {
      this.barKey = key;
      const sp = SPEEDS[a.speedIdx];
      this.bar.innerHTML = `
        <button class="tb" data-hold="1" title="Hold to rewind (R)">⟲</button>
        <button class="tb" data-act="slower" title="Slower ([)">−</button>
        <button class="tb play" data-act="pause" title="Pause (space)">${a.paused ? '▶' : '❚❚'}</button>
        <button class="tb" data-act="faster" title="Faster (])">+</button>
        <span class="speed">${sp < 1 ? `¼½`[sp === 0.25 ? 0 : 1] : sp}×</span>
        <button class="tb" data-act="undo" title="Undo last burn/action (Z)" ${a.session.log.length ? '' : 'disabled'}>↶</button>
        <span class="sep"></span>
        <button class="chip" data-act="frame" title="Reference frame — double-tap a body to follow it; click to return to the Sun">◎ ${esc(frame)}</button>`;
    }
  }

  private status(b: Body, s: ShipState | undefined): string {
    const a = this.app;
    if (b.attach) {
      const host = a.look(b.attach.host).name;
      if (b.attach.mode === AttachMode.Crash) return `Crashed on ${host}`;
      const g = a.game;
      let what = '';
      if (s) {
        if (a.rules.isDepot(g, b.attach.host)) what = s.cargo > 0 ? ' · unloading' : b.fuel < a.settings.rules.tank - 0.01 && g.stock > 0 ? ' · refuelling' : '';
        else { const d = a.rules.deposit(g, b.attach.host); if (d && d.ore > 0 && s.cargo < a.settings.rules.cargoCap) what = ' · mining'; }
        if (s.auto) what += this.launchStatus(s, what !== '');
      }
      return `Docked at ${host}${what}`;
    }
    if (a.world.burns.some((u) => u.ship === b.id)) return 'Burning';
    if (s?.fly) {
      const r = a.game.routes.find((x) => x.id === s.fly!.route);
      return r ? `Autopilot → ${a.look(r.to).name}` : 'Autopilot';
    }
    return 'Coasting';
  }

  /**
   * Autopilot countdown for a docked robot: when it'll be ready, when its
   * window comes round, or that it's in the window choosing its moment.
   * `busy`: a mining/unloading/refuelling note is already shown.
   */
  private launchStatus(s: ShipState, busy: boolean): string {
    const a = this.app;
    const n = a.rules.nextLaunch(a.game, a.world, s);
    if (!n) return busy ? '' : ' · waiting for window';
    const skipped = s.lastSkip ? ` (skipped the last one: ${s.lastSkip})` : '';
    if (!Number.isFinite(n.ready)) return ' · not enough fuel for this route';
    if (n.open) return ' · in the launch window, picking its moment';
    const ready = n.ready > 0 ? `, ready in ${fmtEta(n.ready)}` : '';
    if (!Number.isFinite(n.window)) return `${ready} · waiting for window${skipped}`;
    return `${ready} · launch window in ~${fmtEta(n.window)}${skipped}`;
  }

  /** The phase dial beside a waiting autopilot robot's status (hidden otherwise). */
  private updateDial(s: ShipState | undefined) {
    const el = this.card.querySelector<HTMLElement>('[data-dial]');
    if (!el) return;
    const a = this.app;
    const n = s?.auto ? a.rules.nextLaunch(a.game, a.world, s) : null;
    const from = n && a.world.body(n.route.from), to = n && a.world.body(n.route.to);
    if (!n || !from || !to) {
      if (this.dialSvg !== '') { this.dialSvg = ''; el.classList.add('hidden'); el.innerHTML = ''; }
      return;
    }
    const p = primaryOf(a.world);
    const svg = phaseDial({
      phase: n.route.phase, err: n.err, drift: n.drift, scan: n.scan,
      rFrom: Math.hypot(from.x - p.x, from.y - p.y), rTo: Math.hypot(to.x - p.x, to.y - p.y),
      fromColor: rgb(a.look(from.id).color), toColor: rgb(a.look(to.id).color),
      open: n.open, skipped: !!s?.skipWindow && Math.abs(n.err) <= n.scan, stuck: !Number.isFinite(n.ready),
    });
    if (svg === this.dialSvg) return;
    this.dialSvg = svg;
    el.innerHTML = svg;
    el.classList.remove('hidden');
    const label = dialLabel(a.look(to.id).name, n.err, n.scan, n.open);
    el.setAttribute('aria-label', label);
    el.title = label;
  }

  private routeName(r: Route) {
    return `${this.app.look(r.from).name} → ${this.app.look(r.to).name}`;
  }

  private updateCard() {
    const a = this.app;
    const id = a.selected;
    const b = id >= 0 ? a.world.body(id) : undefined;
    if (!b) {
      if (this.cardKey !== '') { this.cardKey = ''; this.card.classList.add('hidden'); }
      return;
    }
    this.card.classList.remove('hidden');
    if (b.kind === Kind.Ship) this.shipCard(b);
    else this.bodyCard(b);
  }

  private shipCard(b: Body) {
    const a = this.app;
    const g = a.game;
    const R = a.settings.rules;
    const s = a.rules.ship(g, b.id);
    const logistics = a.built.mode === 'logistics' && !!s && !g.puzzle;
    const docked = !!b.attach && b.attach.mode === AttachMode.Dock;
    const crashed = b.attach?.mode === AttachMode.Crash;
    const host = docked ? b.attach!.host : -1;
    const tgt = a.targetOf(b.id);
    const finiteFuel = Number.isFinite(b.fuel);
    const canDepot = logistics && docked && s!.cargo >= R.depotCost - 1e-9 && !a.rules.isDepot(g, host);
    const routes = g.routes;
    const key = [b.id, docked, crashed, host, tgt, finiteFuel, logistics, s?.rec ? (s.rec.launch >= 0 ? 'f' : 'r') : '', s?.auto, s?.orders.join(','), s?.fly?.route ?? '', a.skipShip === b.id, routes.map((r) => r.id).join(','), canDepot, a.frame === b.id].join('|');
    if (key !== this.cardKey) {
      this.cardKey = key;
      const name = s?.name ?? a.look(b.id).name;
      const col = rgb(shipColor(b.id));
      let html = `<div class="ch"><span class="dot" style="background:${col}"></span><span class="title">${esc(name)}</span><span class="tag">robot</span>
        <button class="small" data-act="follow" data-id="${b.id}">${a.frame === b.id ? 'unfollow' : 'follow'}</button></div>
        <div class="statusrow"><span class="dial hidden" data-dial role="img"></span><div class="status" data-v="status"></div></div>`;
      if (finiteFuel) html += `<div class="meter"><span class="k">fuel Δv</span><div class="track"><div class="fill fuel" data-w="fuelw"></div></div><span class="v" data-v="fuel"></span></div>`;
      if (logistics) html += `<div class="meter"><span class="k">cargo</span><div class="track"><div class="fill cargo" data-w="cargow"></div></div><span class="v" data-v="cargo"></span></div>`;
      html += `<div class="row"><span class="k">target</span>${tgt >= 0 ? `<span class="v gold">${esc(a.look(tgt).name)}</span> <button class="small" data-act="untarget">clear</button>` : `<span class="v dim">tap a body to target it</span>`}</div>`;
      html += `<div class="row read" data-v="readout"></div>`;
      if (!crashed && !b.attach && tgt >= 0 && a.t.assist) html += `<button class="wide" data-act="correct" title="Spend a little fuel to aim the closest approach at the target (C)">⌖ Correct course</button>`;
      if (crashed) {
        html += `<div class="hintline">Crashed. Hold ⟲ to rewind or ↶ to undo the last burn.</div>`;
      } else if (logistics) {
        const S = s!;
        html += `<div class="sect">Routes</div>`;
        if (S.rec) {
          html += `<div class="rec"><span class="recdot"></span>${S.rec.launch < 0 ? `Teaching from <b>${esc(a.look(S.rec.from).name)}</b> — drag to launch, then fly and dock somewhere.` : `Recording… dock to finish the route.`}
            <button class="small" data-act="cancelTeach">cancel</button></div>`;
        } else if (docked) {
          html += `<button class="wide" data-act="teach">● Teach a route from ${esc(a.look(host).name)}</button>`;
        }
        if (S.orders.length) {
          html += `<div class="orders">${S.orders.map((rid, i) => {
            const r = routes.find((x) => x.id === rid);
            return r ? `<div class="order ${i === S.orderIdx % S.orders.length ? 'next' : ''}">${i + 1}. ${esc(this.routeName(r))} <span class="dim">Δv ${r.dv.toFixed(0)} · ${(r.flight / STEPS_PER_SEC).toFixed(0)}s${r.skipped ? ` · flew ${r.flown} of ${r.flown + r.skipped} windows` : ''}</span></div>` : '';
          }).join('')}</div>
          <div class="btns"><button class="${S.auto ? 'on' : ''}" data-act="auto">${S.auto ? '◉ autopilot on' : '○ autopilot off'}</button><button class="small" data-act="clearOrders">clear orders</button></div>`;
          if (S.auto && docked && !S.fly) html += `<button class="wide" data-act="skipLaunch" title="Fast-forward until this robot launches">${a.skipShip === b.id ? '■ stop skipping' : '⏩ Skip to launch'}</button>`;
        }
        const others = routes.filter((r) => !S.orders.includes(r.id) || true);
        if (others.length) {
          html += `<div class="sect">Known routes</div><div class="routes">${others.map((r) => `<div class="route"><span>${esc(this.routeName(r))}</span> <span class="dim">Δv ${r.dv.toFixed(0)} · ${(r.flight / STEPS_PER_SEC).toFixed(0)}s</span>
            <button class="small" data-act="addOrder" data-id="${r.id}" title="Add to this robot's orders">+ order</button><button class="small ghost" data-act="deleteRoute" data-id="${r.id}" title="Forget route">✕</button></div>`).join('')}</div>`;
        }
        if (docked && !a.rules.isDepot(g, host)) {
          html += `<button class="wide ${canDepot ? '' : 'disabled'}" data-act="depot" ${canDepot ? '' : 'disabled'}>⬡ Set up a depot here (${R.depotCost} ore cargo)</button>`;
        }
      }
      this.card.innerHTML = html;
      this.dialSvg = '';
    }
    this.set('status', this.status(b, s));
    this.updateDial(s);
    if (finiteFuel) {
      const tank = g.puzzle ? g.fuel0 : logistics ? R.tank : Math.max(R.tank * 3, b.fuel);
      this.set('fuel', b.fuel.toFixed(1));
      this.set('fuelw', `${Math.min(100, (b.fuel / tank) * 100).toFixed(1)}%`);
    }
    if (s) {
      this.set('cargo', `${s.cargo.toFixed(1)} / ${R.cargoCap}`);
      this.set('cargow', `${Math.min(100, (s.cargo / R.cargoCap) * 100).toFixed(1)}%`);
    }
    // Prediction readout, in words.
    const rs = a.aim ? a.aimReadouts : a.coastReadouts;
    let txt = '';
    const dock = rs.find((r) => r.kind === 'dock');
    const crash = rs.find((r) => r.kind === 'collision');
    const miss = rs.find((r) => r.kind === 'miss');
    if (dock) {
      const n = a.look(dock.body).name, t = ((dock.step - a.world.step) / STEPS_PER_SEC).toFixed(1), A = dock.arrival;
      const sp = A ? `arriving ${A.excess.toFixed(1)} of max ${A.limit}` : '';
      txt = A?.caught ? `✓ ${n} catches you in ${t}s (${sp}), free` : A ? `✓ docks at ${n} in ${t}s (${sp}), braking costs Δv ${dock.value.toFixed(1)}` : `✓ lands on ${n} in ${t}s`;
    }
    else if (crash) txt = `✕ hits ${a.look(crash.body).name} in ${((crash.step - a.world.step) / STEPS_PER_SEC).toFixed(1)}s`;
    else if (miss) txt = `misses ${a.look(miss.body).name} by ${miss.value.toFixed(1)} (rel ${miss.extra.toFixed(1)} u/s)`;
    else if (b.attach) txt = '';
    else txt = 'no encounter in the preview';
    this.set('readout', txt);
  }

  private bodyCard(b: Body) {
    const a = this.app;
    const g = a.game;
    const look = a.look(b.id);
    const isDepot = a.rules.isDepot(g, b.id);
    const dep = a.rules.deposit(g, b.id);
    const R = a.settings.rules;
    const canBuild = isDepot && g.stock >= R.shipCost;
    const key = [b.id, isDepot, !!dep, canBuild, a.frame === b.id].join('|');
    if (key !== this.cardKey) {
      this.cardKey = key;
      let html = `<div class="ch"><span class="dot" style="background:${rgb(look.color)}"></span><span class="title">${esc(look.name)}</span><span class="tag">${look.role}</span>
        <button class="small" data-act="follow" data-id="${b.id}">${a.frame === b.id ? 'unfollow' : 'follow'}</button></div>`;
      if (b.kind === Kind.Massive) html += `<div class="row"><span class="k">mass</span><span class="v">${b.mass.toLocaleString()}</span><span class="k">radius</span><span class="v">${b.radius.toFixed(1)}</span></div>`;
      html += `<div class="row" data-v="orbit"></div>`;
      if (dep) html += `<div class="meter"><span class="k">ore</span><div class="track"><div class="fill cargo" data-w="orew"></div></div><span class="v" data-v="ore"></span></div>`;
      if (isDepot) {
        html += `<div class="sect">Depot</div><div class="hintline">Robots docked here unload cargo and refuel (${R.orePerDv} ore per Δv).</div>
          <button class="wide ${canBuild ? '' : 'disabled'}" data-act="build" data-id="${b.id}" ${canBuild ? '' : 'disabled'}>⚙ Build a robot (${R.shipCost} ore)</button>`;
      } else if (dep) {
        html += `<div class="hintline">Dock a robot here to mine.</div>`;
      }
      this.card.innerHTML = html;
    }
    const star = a.world.bodies[a.world.massive[0]];
    if (star && b !== star) {
      const el = elements(a.settings.config.G * star.mass, b.x - star.x, b.y - star.y, b.vx - star.vx, b.vy - star.vy);
      if (el.a > 0 && el.e < 1) {
        const T = period(a.settings.config.G * star.mass, el.a);
        const rh = b.mass > 0 ? hill(el.a, el.e, b.mass, star.mass) : 0;
        this.set('orbit', `a ${el.a.toFixed(0)} · e ${el.e.toFixed(2)} · year ${T.toFixed(0)}s${rh ? ` · pull zone ${rh.toFixed(1)}` : ''}`);
      } else this.set('orbit', '');
    } else this.set('orbit', '');
    if (dep) {
      this.set('ore', dep.ore.toFixed(0));
      this.set('orew', `${Math.min(100, (dep.ore / Math.max(1, dep.initial)) * 100).toFixed(1)}%`);
    }
  }


  /** One line saying what to try next, from the game state. */
  private coachText(): string {
    const a = this.app;
    if (a.built.mode !== 'logistics') {
      if (a.selected < 0 || a.world.body(a.selected)?.kind !== Kind.Ship) return 'Tap a robot, then drag from it to aim a burn. Double-tap anything to ride along with it.';
      return a.aim ? 'Release to burn · drag back onto the robot to cancel' : 'Drag from the robot to aim. Tap a planet to target it.';
    }
    const g = a.game;
    if (g.doneStep >= 0) return '';
    if (g.puzzle) return this.puzzleCoach();
    const ships = g.ships;
    if (!ships.length) return '';
    const routes = g.routes.length;
    const anyAuto = ships.some((s) => s.auto);
    const selB = a.selected >= 0 ? a.world.body(a.selected) : undefined;
    const s = selB ? a.rules.ship(g, selB.id) : undefined;
    if (!s || !selB) {
      if (anyAuto && g.stock >= a.settings.rules.shipCost) return `You have ${g.stock.toFixed(0)} ore: select Tide and build another robot.`;
      return `Tap ${ships[0].name}, your robot (Tab cycles robots).`;
    }
    if (a.aim) {
      const rs = a.aimReadouts;
      if (rs.some((r) => r.kind === 'dock')) return '✓ This burn docks — release to commit.';
      if (rs.some((r) => r.kind === 'collision')) return '✕ That path crashes. Adjust, or drag back onto the robot to cancel.';
      return 'Adjust the pull until the preview says ✓ dock (or gets close), then release.';
    }
    if (selB.attach?.mode === AttachMode.Crash) return 'Crashed. Hold ⟲ (or R) to rewind, or ↶ to undo the burn.';
    const tgt = a.targetOf(selB.id);
    const docked = !!selB.attach;
    const host = docked ? selB.attach!.host : -1;
    if (s.rec && s.rec.launch < 0) return 'Teaching: target where to go, then drag to launch. Every burn is recorded.';
    if (s.rec) return 'Recording. Dock at the destination to save the route.';
    if (s.fly) return `${s.name} is flying a learned route. Speed time up with + to watch.`;
    if (docked) {
      const dep = a.rules.deposit(g, host);
      const isDepot = a.rules.isDepot(g, host);
      if (!isDepot && dep && dep.ore > 0 && s.cargo < a.settings.rules.cargoCap - 0.01) return `Mining ${a.look(host).name}… (cargo fills on its own; + speeds time up)`;
      if (isDepot && s.cargo > 0) return 'Unloading…';
      if (s.auto) return `${s.name} is on autopilot: it rides to its launch pad and waits for the planets to line up like when you taught the route.`;
      if (!isDepot && s.cargo > 0 && tgt < 0) return 'Cargo loaded. Tap Tide (the depot) to target it, then drag to fly home.';
      if (s.orders.length >= 2) return 'Turn on autopilot: the robot repeats its orders whenever the alignment comes back.';
      if (routes === 0 && g.delivered === 0 && tgt < 0) return 'Tap the Moon (beside Atlas) or a gold trojan rock to target it. Zoom out to find them.';
      if (routes === 0 && g.delivered > 0 && tgt < 0) return `Now automate it: press “Teach a route” and fly the trip again.`;
      if (s.orders.length === 1) return `Route saved. Teach the way back from here too, then turn on autopilot.`;
      if (tgt >= 0) return `Drag from ${s.name} to aim — pull back like a slingshot. Look for ✓ dock at ${a.look(tgt).name}.`;
      return `Tap a body to target it, then drag from ${s.name} to launch.`;
    }
    const rs = a.coastReadouts;
    if (rs.some((r) => r.kind === 'dock')) return '✓ On course to dock. Press + to speed time up.';
    if (rs.some((r) => r.kind === 'collision')) return '✕ On course to crash! Drag from the robot to correct, or hold ⟲ to rewind.';
    if (tgt < 0) return 'Tap a body to target it: the preview then shows how close you pass.';
    return 'Correct course mid-flight: small drags near closest approach work best.';
  }

  private puzzleCoach(): string {
    const a = this.app;
    const g = a.game;
    const P = g.puzzle!;
    const selB = a.selected >= 0 ? a.world.body(a.selected) : undefined;
    if (!selB || selB.kind !== Kind.Ship) return `Tap ${g.ships[0]?.name ?? 'your robot'}. ${P.brief.replace(/^Puzzle: /, '')}`;
    if (selB.attach?.mode === AttachMode.Crash) return 'Crashed. Hold ⟲ (or R) to rewind, or ↶ to undo.';
    if (a.aim) {
      const rs = a.aimReadouts;
      if (rs.some((r) => r.kind === 'dock')) return '✓ This burn docks — release to commit.';
      if (rs.some((r) => r.kind === 'collision')) return '✕ That path crashes.';
      return P.kind === 'escape' ? 'Escape is cheapest along your orbit (prograde) — and timing with a planet can help.' : 'Waiting for a better alignment (+ speeds time up) often costs less than a big burn.';
    }
    const tgt = a.targetOf(selB.id);
    if (P.kind === 'reach') {
      const left = P.targets.filter((t) => !g.visited.includes(t));
      if (left.length && !left.includes(tgt)) return `Tap ${a.look(left[0]).name} to target it, then drag from the robot to aim.`;
      if (selB.attach) return 'Drag from the robot to aim. Fewer, smaller burns score better medals.';
      const rs = a.coastReadouts;
      if (rs.some((r) => r.kind === 'dock')) return '✓ On course to dock. Press + to speed time up.';
      return 'Small corrections near closest approach are cheap. ⌖ can find one for you.';
    }
    return selB.attach ? 'Drag from the robot to aim — prograde is cheapest.' : 'Coasting outward… speed up time with + to see if you make it.';
  }

  correct() {
    const a = this.app;
    const dv = a.correctCourse(a.selected);
    if (dv > 0) this.toast(`Course corrected · Δv ${dv.toFixed(2)}`, 'good');
    else this.toast('No small burn improves the approach', 'bad');
  }

  private coachLast = '';
  private updateCoach() {
    const on = this.app.t.coach && this.overlay.classList.contains('hidden');
    const text = on ? this.coachText() : '';
    if (text === this.coachLast) return;
    this.coachLast = text;
    this.coachEl.textContent = text;
    this.coachEl.classList.toggle('hidden', !text);
    this.coachEl.classList.remove('pop'); void this.coachEl.offsetWidth; this.coachEl.classList.add('pop');
  }

  private updateGoal() {
    const a = this.app;
    const g = a.game;
    if (g.puzzle && this.goalShown !== -3) { this.updatePuzzle(); return; }
    if (!g.goal || this.goalShown === -3) return;
    const failed = g.goal.time > 0 && g.doneStep < 0 && a.world.step / STEPS_PER_SEC > g.goal.time;
    const state = g.doneStep >= 0 ? g.doneStep : failed ? -2 : -1;
    if (state === this.goalShown) return;
    this.goalShown = state;
    if (state === -1) { this.overlay.classList.add('hidden'); return; }
    const robots = g.ships.length;
    const fuel = g.fuelBought;
    this.overlay.innerHTML = state >= 0 ? `
      <div class="panel glass">
        <div class="big">Goal reached</div>
        <div class="line">${g.goal.ore} ore delivered in <b>${fmtTime(state / STEPS_PER_SEC)}</b></div>
        <div class="line dim">${robots} robot${robots === 1 ? '' : 's'} · ${g.routes.length} route${g.routes.length === 1 ? '' : 's'} · ${fuel.toFixed(0)} Δv bought</div>
        <div class="btns"><button data-act="dismiss">keep playing</button><button data-act="restart">play again</button></div>
      </div>` : `
      <div class="panel glass">
        <div class="big">Out of time</div>
        <div class="line">${g.delivered.toFixed(0)} / ${g.goal.ore} ore delivered</div>
        <div class="line dim">Hold ⟲ to rewind and try a different plan.</div>
        <div class="btns"><button data-act="dismiss">keep playing</button><button data-act="restart">restart</button></div>
      </div>`;
    this.overlay.classList.remove('hidden');
    if (state >= 0) a.paused = true;
  }

  private updatePuzzle() {
    const a = this.app;
    const g = a.game;
    const P = g.puzzle!;
    const state = g.doneStep;
    if (state === this.goalShown) return;
    this.goalShown = state;
    if (state < 0) { this.overlay.classList.add('hidden'); return; }
    const m = P.medals;
    const medal = g.score <= m[0] ? ['🥇', 'Gold'] : g.score <= m[1] ? ['🥈', 'Silver'] : g.score <= m[2] ? ['🥉', 'Bronze'] : ['·', 'Solved'];
    const next = g.score > m[0] ? `<div class="line dim">${g.score <= m[1] ? 'Gold' : g.score <= m[2] ? 'Silver' : 'Bronze'} needs Δv ≤ ${g.score <= m[1] ? m[0] : g.score <= m[2] ? m[1] : m[2]}. Rewind and find a cheaper line.</div>` : '<div class="line dim">Nicely flown.</div>';
    this.overlay.innerHTML = `
      <div class="panel glass">
        <div class="medal">${medal[0]}</div>
        <div class="big">${medal[1]}</div>
        <div class="line">Δv spent <b>${g.score.toFixed(1)}</b> · time ${fmtTime(state / STEPS_PER_SEC)}</div>
        ${next}
        <div class="btns"><button data-act="dismiss">keep playing</button><button data-act="restart">try again</button></div>
      </div>`;
    this.overlay.classList.remove('hidden');
    a.paused = true;
  }

  showHelp() {
    this.overlay.innerHTML = `
      <div class="panel glass help">
        <div class="big">slingbase</div>
        <div class="line dim">You are the planning AI. Teach robot ships orbital routes; they repeat them for you.</div>
        <table>
          <tr><td>Drag from a robot</td><td>aim a burn (slingshot: pull back, like a catapult). The dotted line is the future. Release to commit; drag back onto the robot to cancel.</td></tr>
          <tr><td>Tap a body</td><td>with a robot selected: target it. If its path crosses the dashed capture ring slowly enough, it brakes to a stop there and docks. Every planet and moon has a base whose catcher brakes you for free and takes fast arrivals; at a bare rock you must come in slow and pay for the braking. A depot gives a rock a base.</td></tr>
          <tr><td>Double-tap</td><td>follow a body (reference frame). Double-tap space to return.</td></tr>
          <tr><td>Drag / wheel / pinch</td><td>pan and zoom</td></tr>
          <tr><td>Space · [ ] · R · Z</td><td>pause · slower/faster · hold to rewind · undo</td></tr>
          <tr><td>Tab · F · H · G</td><td>next robot · follow · home view · tuning panel</td></tr>
          <tr><td>C · T · A · M</td><td>correct course (assist) · teach route · autopilot · sound</td></tr>
        </table>
        <div class="line"><b>Logistics:</b> docked at a body with ore, robots mine. At a depot (amber ring) they unload and refuel, paid in ore. <b>Teach a route</b>: fly a robot by hand from one body to another — it remembers the burns and the planets' alignment, and on autopilot repeats the trip whenever the alignment comes round again.</div>
        <div class="btns"><button data-act="dismiss">got it</button></div>
      </div>`;
    this.overlay.classList.remove('hidden');
    this.goalShown = -3;
  }

  // ---------------------------------------------------------------- input

  private change(e: Event) {
    const t = e.target as HTMLSelectElement;
    if (t.dataset.act === 'scenario') this.hooks.onScenario?.(t.value);
  }

  private click(e: Event) {
    const t = (e.target as HTMLElement).closest<HTMLElement>('[data-act]');
    if (!t || t.tagName === 'SELECT') return;
    const a = this.app;
    const id = Number(t.dataset.id ?? -1);
    const sel = a.selected;
    switch (t.dataset.act) {
      case 'pause': a.togglePause(); break;
      case 'faster': a.faster(); break;
      case 'slower': a.slower(); break;
      case 'undo': a.undo(); break;
      case 'frame': a.setFrame(-1); break;
      case 'follow': a.setFrame(a.frame === id ? -1 : id); break;
      case 'correct': this.correct(); break;
      case 'untarget': a.setTarget(sel, a.targetOf(sel)); break;
      case 'teach': a.action({ kind: 'teach', ship: sel }); this.hint('Teaching: drag from the robot to launch. Target the destination, fly there and dock.', 7); break;
      case 'cancelTeach': a.action({ kind: 'cancelTeach', ship: sel }); break;
      case 'skipLaunch': a.skipToLaunch(sel); break;
      case 'fleet': this.fleetOpen = !this.fleetOpen; this.topKey = ''; break;
      case 'pick': a.selected = id; this.fleetKey = ''; break;
      case 'auto': { const s = a.rules.ship(a.game, sel); if (s) a.action({ kind: 'auto', ship: sel, on: !s.auto }); break; }
      case 'clearOrders': a.action({ kind: 'clearOrders', ship: sel }); break;
      case 'addOrder': a.action({ kind: 'addOrder', ship: sel, route: id }); break;
      case 'deleteRoute': a.action({ kind: 'deleteRoute', route: id }); break;
      case 'depot': a.action({ kind: 'depot', ship: sel }); break;
      case 'build': a.action({ kind: 'build', depot: id }); break;
      case 'restart': this.hooks.onRestart?.(); break;
      case 'panel': this.hooks.onPanel?.(); break;
      case 'sound': this.hooks.onSound?.(); break;
      case 'help': this.showHelp(); break;
      case 'dismiss': this.overlay.classList.add('hidden'); if (this.goalShown === -3) this.goalShown = -1; else a.paused = false; break;
      default: return;
    }
    this.cardKey = '';
    this.barKey = '';
  }
}
