import Foundation
import Synchronization

/// One voice to be sounded: an oscillator (or noise through a band-pass) under
/// the web's envelope (`tone` and `hiss` in web/src/app/audio.ts). A plain
/// value: handing one to the synth allocates nothing.
struct SynthNote: Equatable, Sendable {
    enum Wave: Sendable { case sine, triangle, square, sawtooth, noise }

    var wave: Wave
    /// Pitch; for noise, where the band-pass starts.
    var hz: Double
    /// Seconds.
    var length: Double
    var level: Double
    var delay = 0.0
    /// The pitch glides to `hz × glide` over the note; 1 stays.
    var glide = 1.0
    /// Seconds a tone takes to come in.
    var attack = 0.01
}

/// The sound itself: a fixed pool of `voices` voices, the ambient bed and the
/// pad, mixed to mono. Notes are posted from the main actor into a fixed inbox
/// and picked up by the render thread, which never waits and never allocates.
final class CyclerSynth: Sendable {
    /// The most that sound (or wait to) at once; past it the one nearest its end is taken.
    static let voices = 96
    /// The most notes that can wait for the next buffer; more are dropped.
    static let inboxSize = 128
    static let sampleRate = 48_000.0

    private struct Inbox {
        var notes = [SynthNote](repeating: SynthNote(wave: .sine, hz: 0, length: 0, level: 0), count: inboxSize)
        var count = 0
        var pad = 0.0
        /// Drop everything sounding (coming back from the background).
        var hush = false
        var isBedOff = false
    }

    private let inbox = Mutex(Inbox())
    /// Only the render thread takes this one (and tests), so it is never fought over.
    private let bank = Mutex(VoiceBank())

    func post(_ note: SynthNote) {
        inbox.withLock { box in
            guard box.count < Self.inboxSize else { return }
            box.notes[box.count] = note
            box.count += 1
        }
    }

    /// The pad's level, which it eases to.
    func setPad(_ level: Double) { inbox.withLock { $0.pad = level } }

    /// The end of a game (0030): silence, the bed too; false brings the bed back.
    func cut(_ isOff: Bool) {
        if isOff { hush() }
        inbox.withLock { $0.isBedOff = isOff }
    }

    func hush() {
        inbox.withLock {
            $0.hush = true
            $0.count = 0
        }
    }

    /// The next `out.count` samples.
    func render(into out: UnsafeMutableBufferPointer<Float>) {
        bank.withLock { bank in
            // (if a note is being posted this very moment, it waits one buffer)
            _ = inbox.withLockIfAvailable { box in
                if box.hush {
                    bank.hush()
                    box.hush = false
                }
                for i in 0..<box.count { bank.start(box.notes[i]) }
                box.count = 0
                bank.padTarget = box.pad
                bank.isBedOff = box.isBedOff
            }
            bank.render(into: out)
        }
    }

    #if DEBUG
    /// Tests only: nothing in the app may make the render thread wait for `bank`.
    /// Voices sounding or waiting to.
    var activeVoices: Int { bank.withLock { $0.active } }
    var padLevel: Double { bank.withLock { $0.padGain } }
    #endif
}

/// A two-pole filter that stays true however its cutoff moves (Simper's SVF).
private struct Filter {
    private var a1 = 0.0, a2 = 0.0, a3 = 0.0, s1 = 0.0, s2 = 0.0
    private(set) var k = 1.0

    mutating func tune(_ hz: Double, q: Double) {
        let g = tan(.pi * min(hz, CyclerSynth.sampleRate * 0.45) / CyclerSynth.sampleRate)
        k = 1 / q
        a1 = 1 / (1 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
    }

    /// The band (scaled to unit gain at the middle) and the low pass.
    mutating func run(_ x: Double) -> (band: Double, low: Double) {
        let v3 = x - s2, v1 = a1 * s1 + a2 * v3, v2 = s2 + a2 * s1 + a3 * v3
        s1 = 2 * v1 - s1
        s2 = 2 * v2 - s2
        return (k * v1, v2)
    }
}

/// Rounds off a saw's or square's jump (PolyBLEP), so high notes don't alias.
private func blep(_ phase: Double, _ step: Double) -> Double {
    if phase < step {
        let t = phase / step
        return t + t - t * t - 1
    }
    if phase > 1 - step {
        let t = (phase - 1) / step
        return t * t + t + t + 1
    }
    return 0
}

private func saw(_ phase: Double, _ step: Double) -> Double { 2 * phase - 1 - blep(phase, step) }

private struct Voice {
    var on = false
    var wave = SynthNote.Wave.sine
    var wait = 0, left = 0, age = 0, attack = 0
    var phase = 0.0
    /// Cycles a sample (noise: the cutoff, Hz), and what it is times each sample.
    var step = 0.0, glide = 1.0
    var level = 0.0, envelope = 0.0, decay = 1.0
    var filter = Filter()
    var seed: UInt32 = 1

    /// Where an exponential fade ends, as the web's does.
    static let floor = 0.0001

    init() {}

    init(_ note: SynthNote, seed: UInt32) {
        let rate = CyclerSynth.sampleRate
        on = true
        wave = note.wave
        wait = Int(note.delay * rate)
        left = max(1, Int(note.length * rate))
        // Noise comes in at once; a tone over its attack, 10 ms if not said.
        attack = note.wave == .noise ? 0 : min(left - 1, Int(note.attack * rate))
        level = note.level
        envelope = note.level
        decay = pow(Self.floor / max(Self.floor, note.level), 1 / Double(max(1, left - attack)))
        let target = note.wave == .noise ? note.hz * note.glide : max(20, note.hz * note.glide)
        glide = note.glide == 1 ? 1 : pow(target / note.hz, 1 / Double(left))
        step = note.wave == .noise ? note.hz : note.hz / rate
        self.seed = seed
    }

    mutating func next() -> Double {
        if wait > 0 {
            wait -= 1
            return 0
        }
        let gain: Double
        if age < attack {
            gain = level * Double(age) / Double(attack)
        } else {
            gain = envelope
            envelope *= decay
        }
        let sample: Double
        switch wave {
        case .sine: sample = sin(2 * .pi * phase)
        case .triangle: sample = 1 - 4 * abs((phase + 0.25).truncatingRemainder(dividingBy: 1) - 0.5)
        case .square: sample = (phase < 0.5 ? 1 : -1) + blep(phase, step) - blep((phase + 0.5).truncatingRemainder(dividingBy: 1), step)
        case .sawtooth: sample = saw(phase, step)
        case .noise:
            if age % 32 == 0 { filter.tune(step, q: 1.2) }
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            sample = filter.run(Double(seed) / Double(UInt32.max) * 2 - 1).band
        }
        if wave != .noise {
            phase += step
            if phase >= 1 { phase -= phase.rounded(.down) }
        }
        step *= glide
        age += 1
        left -= 1
        if left <= 0 { on = false }
        return sample * gain
    }
}

/// Everything the render thread owns.
private struct VoiceBank {
    static let master = 0.5
    /// The ambient bed: three low saws (Hz, level) through a low-pass that drifts.
    private static let bedLevel = 0.05, bedFadeSeconds = 1.5
    static let padEaseSeconds = 0.8

    var voices = [Voice](repeating: Voice(), count: CyclerSynth.voices)
    /// The pad's four voices: D major high up (Hz, how fast each wavers). Held here, not
    /// as statics, which would be made on the render thread when first read.
    private let padHz = [587.33, 880, 1479.98, 1174.66], padWaver = [0.13, 0.19, 0.11, 0.07]
    var padTarget = 0.0
    var isBedOff = false
    private var bedGain = 1.0
    private(set) var padGain = 0.0
    private var seed: UInt32 = 0x9E37_79B9
    private var samples = 0
    private var bedPhase = (0.0, 0.0, 0.0), bedFilter = Filter(), bedFade = 0.0, cutoffPhase = 0.0
    private var padPhase = [Double](repeating: 0, count: 4), waverPhase = [Double](repeating: 0, count: 4)

    var active: Int { voices.count { $0.on } }

    mutating func hush() {
        for i in voices.indices { voices[i].on = false }
    }

    mutating func start(_ note: SynthNote) {
        guard note.length > 0, note.hz > 0, note.level > 0 else { return }
        var slot = 0, soonest = Int.max
        for i in voices.indices {
            guard voices[i].on else {
                slot = i
                break
            }
            let ends = voices[i].wait + voices[i].left
            if ends < soonest { (slot, soonest) = (i, ends) }
        }
        seed = seed &* 1_664_525 &+ 1_013_904_223
        voices[slot] = Voice(note, seed: seed | 1)
    }

    mutating func render(into out: UnsafeMutableBufferPointer<Float>) {
        for i in out.indices { out[i] = 0 }
        voices.withUnsafeMutableBufferPointer { voices in
            for v in voices.indices where voices[v].on {
                for i in out.indices {
                    out[i] += Float(voices[v].next())
                    if !voices[v].on { break }
                }
            }
        }
        let rate = CyclerSynth.sampleRate
        let ease = 1 - exp(-1 / (Self.padEaseSeconds * rate))
        for i in out.indices {
            // The bed.
            if samples % 64 == 0 { bedFilter.tune(300 + 150 * sin(2 * .pi * cutoffPhase), q: 1.12) }
            samples &+= 1
            cutoffPhase = (cutoffPhase + 0.05 / rate).truncatingRemainder(dividingBy: 1)
            bedFade = min(1, bedFade + 1 / (Self.bedFadeSeconds * rate))
            let raw = 0.5 * saw(bedPhase.0, 55 / rate) + 0.5 * saw(bedPhase.1, 55.4 / rate) + 0.25 * saw(bedPhase.2, 82.5 / rate)
            bedPhase.0 = (bedPhase.0 + 55 / rate).truncatingRemainder(dividingBy: 1)
            bedPhase.1 = (bedPhase.1 + 55.4 / rate).truncatingRemainder(dividingBy: 1)
            bedPhase.2 = (bedPhase.2 + 82.5 / rate).truncatingRemainder(dividingBy: 1)
            // (cut at once, back over a second or so)
            bedGain += ((isBedOff ? 0 : 1) - bedGain) * (isBedOff ? 0.002 : 0.00003)
            var mix = Double(out[i]) + bedFilter.run(raw).low * Self.bedLevel * bedFade * bedGain

            // The pad: only ever fades.
            padGain += (padTarget - padGain) * (isBedOff ? 0.002 : ease)
            if padGain > 1e-6 {
                var pad = 0.0
                for k in 0..<4 {
                    let n = Double(k), depth = 0.3 / (1 + n)
                    pad += sin(2 * .pi * padPhase[k]) * (0.5 / (1 + n) + depth * sin(2 * .pi * waverPhase[k]))
                    padPhase[k] = (padPhase[k] + padHz[k] * (1 + 0.002 * (n - 1.5)) / rate).truncatingRemainder(dividingBy: 1)
                    waverPhase[k] = (waverPhase[k] + padWaver[k] / rate).truncatingRemainder(dividingBy: 1)
                }
                mix += pad * padGain
            }

            // Loud moments are rounded off rather than clipped.
            mix *= Self.master
            let over = abs(mix) - 0.8
            if over > 0 { mix = (mix < 0 ? -1 : 1) * (0.8 + 0.2 * tanh(over / 0.2)) }
            out[i] = Float(mix)
        }
    }
}
