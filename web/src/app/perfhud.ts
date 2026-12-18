// Debug perf overlay (docs/performance-plan.md, Phase 0), on from the tuning
// panel (View › perf overlay) or `?perf` in the URL. A corner readout, not part of the game's screen: frame interval, the
// app's work (sim, previews, draw), preview steps, and the worst frame in the
// last 5 s.

import type { App } from './app';

export class PerfHud {
  private el: HTMLDivElement;
  private last = 0;
  private shown = 0;
  /** [time, interval ms] of recent frames. */
  private frames: [number, number][] = [];
  private drawMs = 0;
  private sum = { frame: 0, sim: 0, pred: 0, draw: 0, plan: 0, steps: 0, sims: 0, n: 0 };

  constructor(private app: App) {
    const el = document.createElement('div');
    el.style.cssText = 'position:fixed;left:6px;bottom:6px;z-index:99;font:11px/1.35 ui-monospace,monospace;color:#9fe;background:rgba(0,0,0,.6);padding:4px 6px;border-radius:4px;pointer-events:none;white-space:pre';
    document.body.appendChild(el);
    this.el = el;
  }

  static wanted(): boolean {
    return new URLSearchParams(location.search).has('perf');
  }

  /** Takes the readout off the page. */
  remove() { this.el.remove(); }

  /** Call around the renderer's draw. */
  drawStart() { this.drawMs = performance.now(); }
  drawEnd() { this.drawMs = performance.now() - this.drawMs; }

  /** Once per frame, after drawing. */
  frame(now: number) {
    const a = this.app;
    if (this.last) {
      const iv = now - this.last;
      this.frames.push([now, iv]);
      const s = this.sum;
      s.frame += iv; s.sim += a.simMs; s.pred += a.predFrameMs; s.draw += this.drawMs; s.plan += a.planMs; s.steps += a.predSteps; s.sims += a.simSteps; s.n++;
    }
    this.last = now;
    while (this.frames.length && now - this.frames[0][0] > 5000) this.frames.shift();
    if (now - this.shown < 250 || !this.sum.n) return;
    this.shown = now;
    const s = this.sum, n = s.n;
    let worst = 0;
    for (const [, iv] of this.frames) worst = Math.max(worst, iv);
    const f = (x: number) => (x / n).toFixed(1).padStart(5);
    this.el.textContent =
      `frame ${f(s.frame)} ms  ${(1000 / (s.frame / n)).toFixed(0)} fps  worst5s ${worst.toFixed(0)}\n` +
      `sim   ${f(s.sim)} ms  ${(s.sims / n).toFixed(1)} steps\n` +
      `pred  ${f(s.pred)} ms  ${(s.steps / n).toFixed(0)} steps\n` +
      `plans ${f(s.plan)} ms  ${a.plansLeft} waiting\n` +
      `draw  ${f(s.draw)} ms  ships ${a.game.ships.length}`;
    this.sum = { frame: 0, sim: 0, pred: 0, draw: 0, plan: 0, steps: 0, sims: 0, n: 0 };
  }
}
