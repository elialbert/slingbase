// Small synthesized sound set (no assets): ambient hum, burn hiss, dock
// chime, crash thump, launch whoosh, delivery ping, UI tick. Plus haptics.

export class Sound {
  ctx: AudioContext | null = null;
  master: GainNode | null = null;
  burnGain: GainNode | null = null;
  ambGain: GainNode | null = null;
  noise: AudioBuffer | null = null;
  enabled = true;
  volume = 0.5;

  /** Must be called from a user gesture. */
  unlock() {
    if (this.ctx) { if (this.ctx.state === 'suspended') void this.ctx.resume(); return; }
    const AC = window.AudioContext ?? (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
    if (!AC) return;
    const ctx = new AC();
    this.ctx = ctx;
    this.master = ctx.createGain();
    this.master.gain.value = this.enabled ? this.volume : 0;
    this.master.connect(ctx.destination);
    const len = ctx.sampleRate * 2;
    this.noise = ctx.createBuffer(1, len, ctx.sampleRate);
    const d = this.noise.getChannelData(0);
    let s = 1;
    for (let i = 0; i < len; i++) { s = (s * 16807) % 2147483647; d[i] = (s / 2147483647) * 2 - 1; }
    // Ambient: two detuned low tones through a slow-moving lowpass.
    this.ambGain = ctx.createGain();
    this.ambGain.gain.value = 0.05;
    const lp = ctx.createBiquadFilter();
    lp.type = 'lowpass'; lp.frequency.value = 300;
    const lfo = ctx.createOscillator(); lfo.frequency.value = 0.05;
    const lfoG = ctx.createGain(); lfoG.gain.value = 150;
    lfo.connect(lfoG).connect(lp.frequency);
    lfo.start();
    for (const f of [55, 55.4, 82.5]) {
      const o = ctx.createOscillator();
      o.type = 'sawtooth'; o.frequency.value = f;
      const g = ctx.createGain(); g.gain.value = f > 80 ? 0.25 : 0.5;
      o.connect(g).connect(lp);
      o.start();
    }
    lp.connect(this.ambGain).connect(this.master);
    // Burn: looping filtered noise, gain driven by burning().
    const src = ctx.createBufferSource();
    src.buffer = this.noise; src.loop = true;
    const bp = ctx.createBiquadFilter();
    bp.type = 'bandpass'; bp.frequency.value = 700; bp.Q.value = 0.7;
    this.burnGain = ctx.createGain(); this.burnGain.gain.value = 0;
    src.connect(bp).connect(this.burnGain).connect(this.master);
    src.start();
  }

  setVolume(enabled: boolean, v: number) {
    this.enabled = enabled; this.volume = v;
    if (this.master && this.ctx) this.master.gain.setTargetAtTime(enabled ? v : 0, this.ctx.currentTime, 0.05);
  }

  burning(level: number) {
    if (!this.ctx || !this.burnGain) return;
    this.burnGain.gain.setTargetAtTime(Math.min(0.35, level * 0.25), this.ctx.currentTime, 0.04);
  }

  protected tone(freq: number, dur: number, type: OscillatorType = 'sine', vol = 0.2, delay = 0, slide = 0) {
    const ctx = this.ctx;
    if (!ctx || !this.master) return;
    const t = ctx.currentTime + delay;
    const o = ctx.createOscillator();
    o.type = type;
    o.frequency.setValueAtTime(freq, t);
    if (slide) o.frequency.exponentialRampToValueAtTime(Math.max(20, freq * slide), t + dur);
    const g = ctx.createGain();
    g.gain.setValueAtTime(0, t);
    g.gain.linearRampToValueAtTime(vol, t + 0.01);
    g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    o.connect(g).connect(this.master);
    o.start(t); o.stop(t + dur + 0.05);
  }

  protected hiss(dur: number, f0: number, f1: number, vol = 0.3, delay = 0) {
    const ctx = this.ctx;
    if (!ctx || !this.master || !this.noise) return;
    const t = ctx.currentTime + delay;
    const s = ctx.createBufferSource(); s.buffer = this.noise;
    const f = ctx.createBiquadFilter(); f.type = 'bandpass'; f.Q.value = 1.2;
    f.frequency.setValueAtTime(f0, t);
    f.frequency.exponentialRampToValueAtTime(f1, t + dur);
    const g = ctx.createGain();
    g.gain.setValueAtTime(vol, t);
    g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    s.connect(f).connect(g).connect(this.master);
    s.start(t, Math.random()); s.stop(t + dur + 0.05);
  }

  /** Slingshot bonus: a whoosh and a rising pair, louder for a bigger refund (0..1). */
  graze(k: number) { this.hiss(0.35, 600, 3000, 0.08 + 0.1 * k); [880, 1320].forEach((f, i) => this.tone(f * (1 + 0.25 * k), 0.18, 'sine', 0.06 + 0.06 * k, 0.05 + i * 0.07)); buzz(8); }
  dock() { this.tone(660, 0.25, 'sine', 0.18); this.tone(990, 0.4, 'sine', 0.15, 0.09); this.tone(1320, 0.5, 'triangle', 0.06, 0.18); buzz(18); }
  crash() { this.hiss(0.7, 1200, 80, 0.5); this.tone(70, 0.6, 'sine', 0.4, 0, 0.5); buzz([40, 30, 60]); }
  launch() { this.hiss(0.5, 300, 2000, 0.18); buzz(10); }
  deliver() { [784, 988, 1175, 1568].forEach((f, i) => this.tone(f, 0.25, 'triangle', 0.08, i * 0.06)); buzz([8, 30, 8]); }
  build() { [392, 523, 659].forEach((f, i) => this.tone(f, 0.3, 'square', 0.04, i * 0.08)); buzz(15); }
  route() { [523, 659, 784, 1047].forEach((f, i) => this.tone(f, 0.35, 'sine', 0.1, i * 0.09)); }
  goal() { [523, 659, 784, 1047, 1319].forEach((f, i) => this.tone(f, 0.6, 'triangle', 0.1, i * 0.12)); buzz([20, 40, 20, 40, 60]); }
  tick() { this.tone(1800, 0.04, 'sine', 0.04); }
  /** The aim snapped to a catch: one soft click and one haptic tick. */
  snap() { this.tone(1320, 0.07, 'sine', 0.05); buzz(6); }
  aim() { this.tone(440, 0.06, 'sine', 0.04); buzz(5); }
  fail() { this.tone(220, 0.25, 'square', 0.05, 0, 0.7); buzz([20, 20, 20]); }
  beep(n: number) { this.tone(600 + n * 40, 0.06, 'sine', 0.05); }
}

export function buzz(p: number | number[]) {
  try { navigator.vibrate?.(p); } catch { /* not supported */ }
}
