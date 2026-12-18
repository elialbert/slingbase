// Sends forecasts to the forecast worker (src/app/forecastworker.ts) and hands
// them back. Each channel (aim, coast) has at most one forecast out at a time:
// a newer request waits in that channel's slot and replaces any older one still
// waiting, so a finger moving faster than the worker never builds a queue.

import { Forecast, forecastBuffers, type ForecastData } from '../sim/forecast';

export interface ForecastJob { id: number; data: ForecastData; target: number }
export interface ForecastDone { id: number; data: ForecastData; ms: number; steps: number }

type Done = (f: Forecast) => void;

interface Channel { out: number; next: { f: Forecast; target: number; done: Done } | null; dones: Map<number, Done> }

export class ForecastRunner {
  private worker: Worker;
  private id = 0;
  private channels = new Map<string, Channel>();
  private owner = new Map<number, string>();
  /** False once the worker has failed: callers then forecast on the main thread. */
  ok = true;
  /** Worker ms and steps for the last forecast back (perf overlay). */
  lastMs = 0;
  lastSteps = 0;

  constructor() {
    this.worker = new Worker(new URL('./forecastworker.ts', import.meta.url), { type: 'module' });
    this.worker.onmessage = (e: MessageEvent<ForecastDone>) => this.back(e.data);
    this.worker.onerror = (e) => { console.warn('forecast worker failed; forecasting on the main thread', e.message); this.ok = false; };
  }

  static make(): ForecastRunner | null {
    if (typeof Worker === 'undefined' || new URLSearchParams(location.search).has('noworker')) return null;
    try { return new ForecastRunner(); } catch { return null; }
  }

  /** Extends `f` to `target` in the worker; `done` gets it back, unless a newer request on `channel` replaced it first. `f` must not be used meanwhile. */
  run(channel: string, f: Forecast, target: number, done: Done) {
    let c = this.channels.get(channel);
    if (!c) { c = { out: -1, next: null, dones: new Map() }; this.channels.set(channel, c); }
    c.next = { f, target, done };
    if (c.out < 0) this.send(channel, c);
  }

  /** Forgets anything waiting or out on `channel` (its answer is dropped). */
  cancel(channel: string) {
    const c = this.channels.get(channel);
    if (!c) return;
    c.next = null;
    c.dones.clear();
  }

  private send(channel: string, c: Channel) {
    const n = c.next;
    if (!n) return;
    c.next = null;
    const id = ++this.id;
    c.out = id;
    c.dones.set(id, n.done);
    this.owner.set(id, channel);
    const data = n.f.toData();
    const job: ForecastJob = { id, data, target: n.target };
    this.worker.postMessage(job, forecastBuffers(data));
  }

  private back(m: ForecastDone) {
    const channel = this.owner.get(m.id);
    this.owner.delete(m.id);
    if (channel === undefined) return;
    const c = this.channels.get(channel)!;
    c.out = -1;
    const done = c.dones.get(m.id);
    c.dones.delete(m.id);
    this.lastMs = m.ms;
    this.lastSteps = m.steps;
    // Only the newest request's answer counts; a newer one waiting goes out now.
    if (done && !c.next) done(Forecast.fromData(m.data));
    this.send(channel, c);
  }
}
