// The toys' sounds, on top of the arcade's synth: pentatonic plucks, chords for home, whooshes for slingshots,
// and (breathe) a thruster and a warm pad that follow the flying.

import { buzz, Sound } from './audio';

/** D major pentatonic from D5. */
const PENTA = [587.33, 659.26, 739.99, 880, 987.77, 1174.66, 1318.51];
/** C Lydian-ish harp. */
const HARP = [523.25, 587.33, 659.26, 783.99, 880, 987.77, 1046.5, 1174.66, 1318.51, 1567.98, 1760, 1975.53, 2093];
/** At most this many plucks a second, whatever is going on: an aquarium should sound like a wind chime. */
const PLUCKS = 6;

export class ToySound extends Sound {
  private last = -1;
  private walk = 0;
  private roar: { g: GainNode; f: BiquadFilterNode; o: OscillatorNode } | null = null;
  private pad: GainNode | null = null;

  /** Also starts the voices that only change in loudness. */
  override unlock() {
    const fresh = !this.ctx;
    super.unlock();
    const ctx = this.ctx;
    if (!fresh || !ctx || !this.master || !this.noise) return;
    const g = ctx.createGain(), f = ctx.createBiquadFilter(), src = ctx.createBufferSource(), o = ctx.createOscillator(), og = ctx.createGain();
    g.gain.value = 0;
    f.type = 'lowpass'; f.frequency.value = 300; f.Q.value = 2;
    src.buffer = this.noise; src.loop = true;
    o.type = 'triangle'; o.frequency.value = 70; og.gain.value = 0.5;
    src.connect(f); o.connect(og).connect(f); f.connect(g).connect(this.master);
    src.start(); o.start();
    this.roar = { g, f, o };
    this.pad = ctx.createGain();
    this.pad.gain.value = 0;
    this.pad.connect(this.master);
    for (const [k, hz] of [146.83, 220, 293.66, 369.99].entries()) {
      const q = ctx.createOscillator(), qg = ctx.createGain(), lfo = ctx.createOscillator(), lg = ctx.createGain();
      q.type = 'sine'; q.frequency.value = hz; qg.gain.value = 0.22;
      lfo.frequency.value = 0.13 + 0.07 * k; lg.gain.value = 0.1;
      lfo.connect(lg).connect(qg.gain); q.connect(qg).connect(this.pad);
      q.start(); lfo.start();
    }
  }

  private pluck(hz: number, vol: number, delay = 0) {
    this.tone(hz, 0.9, 'sine', vol, delay);
    this.tone(hz * 3.01, 0.22, 'sine', vol * 0.3, delay);
  }

  /** Ore coming off a rock: richer rocks ring higher, with a glassy edge. */
  skim(grade: number) {
    const t = this.ctx?.currentTime ?? 0;
    if (t - this.last < 1 / PLUCKS) return;
    this.last = t;
    // A wandering tune, not a scale: steps of one or two, turning at the ends.
    this.walk = (this.walk + [1, 2, -1, 3, -2, 1][Math.floor(Math.random() * 6)] + PENTA.length) % PENTA.length;
    const up = grade >= 5 ? 2 : grade >= 3 ? 1.5 : 1;
    this.pluck((PENTA[this.walk] * up) / (grade >= 3 ? 1 : 2), 0.07);
    if (grade >= 3) this.tone(PENTA[this.walk] * up * 2, 0.5, 'triangle', 0.02);
  }

  /** Cargo arriving home; `k` 0..1 how much. */
  home(k: number) { [293.66, 440, 587.33, 880].forEach((f, i) => this.tone(f, 0.9 + 0.4 * k, 'triangle', 0.05 + 0.04 * k, i * 0.09)); buzz([6, 40, 6]); }
  /** One mote home: a quick fountain when there are many. */
  bank(left: number) { this.pluck(HARP[Math.min(HARP.length - 1, 3 + (left % 9))], 0.05); buzz(4); }
  sling(k: number) {
    this.hiss(0.9, 180, 1800 + 1200 * k, 0.14 + 0.16 * k);
    this.tone(55, 0.9, 'sine', 0.25 + 0.2 * k, 0, 1.6);
    [440, 880].forEach((f, i) => this.tone(f, 0.8, 'sine', 0.05 + 0.03 * k, 0.12 + i * 0.08));
    buzz(24);
  }
  /** A second or third pass home lit up on the preview. */
  resonance(n: number) { this.pluck([1174.66, 1567.98, 1760, 2093][Math.min(3, Math.max(0, n - 2))], 0.08); buzz(8); }
  slot() { [587.33, 739.99, 880, 1174.66, 1479.98].forEach((f, i) => this.tone(f, 0.9, 'triangle', 0.08, i * 0.1)); buzz([15, 40, 25]); }
  fling(k: number) { this.hiss(0.45, 250, 1200 + 1600 * k, 0.12 + 0.1 * k); this.tone(140, 0.35, 'sine', 0.16, 0, 1.9); buzz(12); }
  dissolve() { this.hiss(0.5, 2400, 400, 0.08); this.tone(880, 0.4, 'sine', 0.04, 0, 0.5); }
  thud() { this.hiss(0.5, 700, 70, 0.22); this.tone(62, 0.55, 'sine', 0.35, 0, 0.6); buzz([25, 25, 35]); }
  detent() { this.tone(2100, 0.03, 'sine', 0.035); buzz(5); }
  /** One more mote in the flow: the harp climbs. */
  mote(flow: number, value: number) {
    this.pluck(HARP[Math.min(HARP.length - 1, flow - 1)], 0.075);
    if (value >= 4) this.tone(HARP[Math.min(HARP.length - 1, flow - 1)] * 2, 0.6, 'sine', 0.02);
    buzz(5);
  }

  /** Thrust 0..1; `deep` 0..1 how far down the well: the same thrust sounds richer there. */
  thrust(k: number, deep: number) {
    const t = this.ctx?.currentTime, r = this.roar;
    if (t === undefined || !r) return;
    r.g.gain.setTargetAtTime(k > 0 ? 0.05 + 0.13 * k : 0, t, 0.05);
    r.f.frequency.setTargetAtTime(220 + 900 * k + 900 * deep * k, t, 0.06);
    r.o.frequency.setTargetAtTime(58 + 40 * k + 30 * deep, t, 0.08);
  }
  /** Sunlight on the hull 0..1. */
  sun(k: number) { if (this.ctx && this.pad) this.pad.gain.setTargetAtTime(0.16 * k, this.ctx.currentTime, 0.25); }
}
