// The game's sounds, on top of the arcade's synth: pentatonic plucks for skimming, chords for home, a whoosh for
// a slingshot, a harp run for a comet's dust.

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
  private run = 0;
  private lastSurf = -1;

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

  /** A comet's dust: a harp run that climbs for as long as the probe stays in the tail, and starts over after a rest. */
  surf() {
    const t = this.ctx?.currentTime ?? 0;
    if (t - this.lastSurf < 0.075) return;
    if (t - this.lastSurf > 1.2) this.run = 0;
    this.lastSurf = t;
    const i = this.run++ % (2 * HARP.length - 2), hz = HARP[i < HARP.length ? i : 2 * HARP.length - 2 - i];
    this.pluck(hz, 0.085);
    this.tone(hz * 2, 0.7, 'triangle', 0.025, 0.03);
    this.tone(hz * 1.5, 0.5, 'sine', 0.02, 0.06);
    buzz(4);
  }

  /** A comet is in the system: glass, far off. */
  comet() {
    this.hiss(2.2, 5200, 2400, 0.035);
    [1975.53, 1567.98, 2349.32, 1760].forEach((f, i) => this.tone(f, 1.4, 'sine', 0.022, i * 0.16));
  }

  /** Cargo arriving; `k` 0..1 how much. `rich`: from an attuned probe, a fuller chord. `far`: at a relay, a fifth up. */
  home(k: number, rich = false, far = false) {
    const up = far ? 1.5 : 1;
    [293.66, 440, 587.33, 880].forEach((f, i) => this.tone(f * up, 0.9 + 0.4 * k, 'triangle', 0.05 + 0.04 * k, i * 0.09));
    if (rich) [739.99, 1108.73, 1479.98, 2217.46].forEach((f, i) => this.tone(f * up, 1.5, 'sine', 0.03, 0.05 + i * 0.09));
    buzz([6, 40, 6]);
  }
  sling(k: number) {
    this.hiss(0.9, 180, 1800 + 1200 * k, 0.14 + 0.16 * k);
    this.tone(55, 0.9, 'sine', 0.25 + 0.2 * k, 0, 1.6);
    [440, 880].forEach((f, i) => this.tone(f, 0.8, 'sine', 0.05 + 0.03 * k, 0.12 + i * 0.08));
    // The overdrive coming on.
    this.tone(220, 1.1, 'sawtooth', 0.018, 0.1, 3);
    buzz(24);
  }
  /** A second or third pass home lit up on the preview. */
  resonance(n: number) { this.pluck([1174.66, 1567.98, 1760, 2093][Math.min(3, Math.max(0, n - 2))], 0.08); buzz(8); }
  slot() { [587.33, 739.99, 880, 1174.66, 1479.98].forEach((f, i) => this.tone(f, 0.9, 'triangle', 0.08, i * 0.1)); buzz([15, 40, 25]); }
  /** A probe has attuned: a bell with its octaves. */
  attune() {
    [587.33, 880, 1174.66, 1479.98, 1760, 2349.32].forEach((f, i) => { this.tone(f, 2.2 - 0.2 * i, 'sine', 0.06, i * 0.07); this.tone(f * 2.005, 1.2, 'sine', 0.015, i * 0.07); });
    buzz([10, 30, 10, 30, 20]);
  }
  detune() { this.tone(880, 0.5, 'sine', 0.04, 0, 0.7); }
  /** The system has woken a little more. */
  stage(n: number) {
    this.tone(73.42, 2.6, 'sine', 0.3, 0, 1);
    [146.83, 220, 293.66, 369.99, 440, 587.33, 739.99, 880 * (1 + 0.125 * n)].forEach((f, i) => this.tone(f, 2.4, i % 2 ? 'triangle' : 'sine', 0.06, 0.12 * i));
    this.hiss(1.8, 600, 5000, 0.06, 0.2);
    buzz([20, 50, 20, 50, 40]);
  }
  fling(k: number) { this.hiss(0.45, 250, 1200 + 1600 * k, 0.12 + 0.1 * k); this.tone(140, 0.35, 'sine', 0.16, 0, 1.9); buzz(12); }
  dissolve() { this.hiss(0.5, 2400, 400, 0.08); this.tone(880, 0.4, 'sine', 0.04, 0, 0.5); }
  thud() { this.hiss(0.5, 700, 70, 0.22); this.tone(62, 0.55, 'sine', 0.35, 0, 0.6); buzz([25, 25, 35]); }
  detent() { this.tone(2100, 0.03, 'sine', 0.035); buzz(5); }
}
