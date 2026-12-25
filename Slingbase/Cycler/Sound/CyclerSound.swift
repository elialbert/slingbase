import SlingCore

/// A vibration as the web asks for it: milliseconds on, off, on, …
struct Buzz: Hashable, Sendable {
    let ms: [Int]
    /// How strong each pulse is, 0...1. Empty: by how long it is.
    var levels: [Double] = []

    static let surf = Buzz(ms: [4]), detent = Buzz(ms: [5]), chip = Buzz(ms: [8]), resonance = Buzz(ms: [8])
    static let turn = Buzz(ms: [10]), fling = Buzz(ms: [12]), slingshot = Buzz(ms: [24])
    static let home = Buzz(ms: [6, 40, 6]), deny = Buzz(ms: [12, 30, 12]), gate = Buzz(ms: [30, 20, 10])
    static let slot = Buzz(ms: [15, 40, 25]), thud = Buzz(ms: [25, 25, 35])
    static let attune = Buzz(ms: [10, 30, 10, 30, 20])
    static let deploy = Buzz(ms: [12, 40, 12, 40, 30]), stage = Buzz(ms: [20, 50, 20, 50, 40])
    // The endgame (0030).
    static let builderReady = Buzz(ms: [10, 60, 16]), builderLaunch = Buzz(ms: [45]), unfoldPlanet = Buzz(ms: [20, 40, 30, 40, 60])
    static let ringClosed = Buzz(ms: [15, 40, 15, 40, 45]), homeRing = Buzz(ms: [30, 60, 30, 60, 90])
    /// A run that rises through the power-up; one sharp tap at the wink; a long soft roll as the black grows.
    static let rise = Buzz(ms: [120, 260, 140, 220, 180, 180, 240, 140, 320, 100, 420], levels: [0.2, 0.3, 0.42, 0.55, 0.7, 0.85])
    static let wink = Buzz(ms: [10], levels: [1])
    static let roll = Buzz(ms: [2000], levels: [0.35])

    /// Every pattern there is: the most haptic players ever kept.
    static let all: [Buzz] = [surf, detent, chip, turn, fling, slingshot, home, deny, gate, slot, thud, attune, deploy, stage,
                              builderReady, builderLaunch, unfoldPlanet, ringClosed, homeRing, rise, wink, roll]
}

/// What each cue is made of (web/src/app/toysound.ts): notes and a buzz. It
/// holds only what rations them. No audio or haptic hardware here.
struct CyclerSound {
    /// At most this many plucks a second while skimming.
    static let plucks = 6.0
    /// A comet's harp: seconds between notes, and the rest after which the run starts over.
    static let harpGap = 0.075, harpRest = 1.2
    /// Deliveries of a probe closer than this in steps are the same pass.
    static let passSteps = 360
    /// With every ring working many deliveries come at once: no more chords than this in a second.
    static let homesPerSecond = 6
    /// The pad starts at this much of `Cycler.flowFull` and is at `padLevel` when there.
    static let padFrom = 0.45, padLevel = 0.05

    /// D major pentatonic from D5.
    private static let penta = [587.33, 659.26, 739.99, 880, 987.77, 1174.66, 1318.51]
    private static let harp = [523.25, 587.33, 659.26, 783.99, 880, 987.77, 1046.5, 1174.66, 1318.51, 1567.98, 1760, 1975.53, 2093]
    private static let endingChord = [73.42, 146.83, 220, 293.66, 440, 587.33, 739.99]
    private static let walkSteps = [1, 2, -1, 3, -2, 1]

    var note: (SynthNote) -> Void
    var buzz: (Buzz) -> Void
    /// The level the pad is to ease to.
    var pad: (Double) -> Void
    /// Everything that sounds stops, and the bed under it too (true); or the bed comes back (false).
    var cut: (Bool) -> Void
    /// The black hole is there: nothing sounds but what it is given, until the next game.
    private(set) var isCut = false
    private var homes: [Double] = []

    private var lastPluck = -Double.infinity
    private var walk = 0
    private var run = 0
    private var lastSurf = -Double.infinity
    private var lastDelivery: [BodyID: Int] = [:]
    private var padAt = 0.0

    init(note: @escaping (SynthNote) -> Void, buzz: @escaping (Buzz) -> Void, pad: @escaping (Double) -> Void, cut: @escaping (Bool) -> Void = { _ in }) {
        self.note = note
        self.buzz = buzz
        self.pad = pad
        self.cut = cut
    }

    /// Another game is heard from now on: its clock and its steps begin again, and what is rationed by them too.
    mutating func beginAgain() {
        (lastPluck, lastSurf) = (-.infinity, -.infinity)
        lastDelivery = [:]
        homes = []
        if isCut {
            isCut = false
            cut(false)
        }
    }

    /// All quiet, the bed too, until `beginAgain`. It needs no sound to be playing yet.
    mutating func silence() {
        isCut = true
        padAt = 0
        pad(0)
        cut(true)
    }

    private func tone(_ hz: Double, _ length: Double, _ wave: SynthNote.Wave = .sine, _ level: Double, after delay: Double = 0, glide: Double = 1) {
        note(SynthNote(wave: wave, hz: hz, length: length, level: level, delay: delay, glide: glide))
    }

    /// A tone that comes in slowly.
    private func swell(_ hz: Double, _ length: Double, attack: Double, _ wave: SynthNote.Wave, _ level: Double, after delay: Double = 0, glide: Double = 1) {
        note(SynthNote(wave: wave, hz: hz, length: length, level: level, delay: delay, glide: glide, attack: attack))
    }

    private func hiss(_ length: Double, _ from: Double, _ to: Double, _ level: Double, after delay: Double = 0) {
        note(SynthNote(wave: .noise, hz: from, length: length, level: level, delay: delay, glide: to / from))
    }

    private func pluck(_ hz: Double, _ level: Double, after delay: Double = 0) {
        tone(hz, 0.9, .sine, level, after: delay)
        tone(hz * 3.01, 0.22, .sine, level * 0.3, after: delay)
    }

    /// `level`: how much Tide is taking in, 0...1. From about half, the pad swells.
    mutating func sing(_ level: Double) {
        guard !isCut else { return }
        let want = max(0, min(1, (level - Self.padFrom) / (1 - Self.padFrom)))
        // (small changes are let by, but never the way back to silence)
        guard want != padAt, abs(want - padAt) >= 0.02 || want == 0 else { return }
        padAt = want
        pad(Self.padLevel * want)
    }

    /// `now`: real seconds, for rationing.
    mutating func play(_ cue: CyclerCue, at now: Double) {
        switch cue {
        case let .skim(grade):
            guard now - lastPluck >= 1 / Self.plucks else { return }
            lastPluck = now
            // A wandering tune, not a scale.
            walk = (walk + Self.walkSteps.randomElement()! + Self.penta.count) % Self.penta.count
            let up = grade >= 5 ? 2.0 : grade >= 3 ? 1.5 : 1
            pluck(Self.penta[walk] * up / (grade >= 3 ? 1 : 2), 0.07)
            if grade >= 3 { tone(Self.penta[walk] * up * 2, 0.5, .triangle, 0.02) }

        case .surf:
            guard now - lastSurf >= Self.harpGap else { return }
            if now - lastSurf > Self.harpRest { run = 0 }
            lastSurf = now
            let i = run % (2 * Self.harp.count - 2)
            run += 1
            let hz = Self.harp[i < Self.harp.count ? i : 2 * Self.harp.count - 2 - i]
            pluck(hz, 0.085)
            tone(hz * 2, 0.7, .triangle, 0.025, after: 0.03)
            tone(hz * 1.5, 0.5, .sine, 0.02, after: 0.06)
            buzz(.surf)

        case .comet:
            hiss(2.2, 5200, 2400, 0.035)
            for (i, hz) in [1975.53, 1567.98, 2349.32, 1760].enumerated() { tone(hz, 1.4, .sine, 0.022, after: Double(i) * 0.16) }

        case let .home(probe, step, worth, rich, far, flow):
            let last = lastDelivery[probe]
            // (those of passes long over go, or there would be one for every probe there ever was)
            if lastDelivery.count >= 32 { lastDelivery = lastDelivery.filter { step - $0.value <= Self.passSteps } }
            lastDelivery[probe] = step
            if let last, step - last <= Self.passSteps { return }
            homes.removeAll { now - $0 >= 1 }
            guard homes.count < Self.homesPerSecond else { return }
            homes.append(now)
            let up = far ? 1.5 : 1.0
            for (i, hz) in [293.66, 440, 587.33, 880].enumerated() {
                tone(hz * up, 0.9 + 0.4 * worth, .triangle, 0.05 + 0.04 * worth, after: Double(i) * 0.09)
            }
            if rich {
                for (i, hz) in [739.99, 1108.73, 1479.98, 2217.46].enumerated() { tone(hz * up, 1.5, .sine, 0.03, after: 0.05 + Double(i) * 0.09) }
            }
            if flow > 0.2 { tone(369.99 * up, 1.3, .sine, 0.05 * min(1, (flow - 0.2) * 3), after: 0.04) }
            if flow > 0.5 { tone(659.26 * up, 1.6, .sine, 0.04 * min(1, (flow - 0.5) * 3), after: 0.2) }
            if flow > 0.8 {
                tone(1760 * up, 2, .sine, 0.02, after: 0.3)
                tone(2637 * up, 2.2, .sine, 0.012, after: 0.38)
            }
            buzz(.home)

        case let .slingshot(k):
            hiss(0.9, 180, 1800 + 1200 * k, 0.14 + 0.16 * k)
            tone(55, 0.9, .sine, 0.25 + 0.2 * k, glide: 1.6)
            for (i, hz) in [440.0, 880].enumerated() { tone(hz, 0.8, .sine, 0.05 + 0.03 * k, after: 0.12 + Double(i) * 0.08) }
            // The overdrive coming on.
            tone(220, 1.1, .sawtooth, 0.018, after: 0.1, glide: 3)
            buzz(.slingshot)

        case let .fling(k):
            hiss(0.45, 250, 1200 + 1600 * k, 0.12 + 0.1 * k)
            tone(140, 0.35, .sine, 0.16, glide: 1.9)
            buzz(.fling)

        case let .deploy(gate, snapped):
            tone(gate ? 110 : 73.42, 1.8, .sine, 0.3, glide: 1.5)
            hiss(1.2, 300, gate ? 6000 : 3200, 0.07)
            let chord = gate ? [440, 659.26, 880, 1318.51, 1760] : [293.66, 440, 587.33, 739.99, 1174.66]
            for (i, hz) in chord.enumerated() { tone(hz, 1.9, gate ? .sine : .triangle, 0.07, after: 0.08 + 0.09 * Double(i)) }
            if snapped {
                for (i, hz) in [1479.98, 2217.46].enumerated() { tone(hz, 2.4, .sine, 0.04, after: 0.6 + 0.12 * Double(i)) }
            }
            buzz(.deploy)

        case .dissolve:
            hiss(0.5, 2400, 400, 0.08)
            tone(880, 0.4, .sine, 0.04, glide: 0.5)

        case .gate:
            tone(48, 0.5, .sine, 0.4, glide: 2.6)
            tone(1760, 0.16, .square, 0.03, glide: 2.2)
            hiss(0.3, 5000, 900, 0.16)
            tone(1318.51, 0.7, .sine, 0.05, after: 0.05)
            buzz(.gate)

        case let .chip(on):
            pluck(on ? 1174.66 : 880, 0.07)
            if on { pluck(1760, 0.05, after: 0.07) }
            buzz(.chip)

        case .attune:
            for (i, hz) in [587.33, 880, 1174.66, 1479.98, 1760, 2349.32].enumerated() {
                tone(hz, 2.2 - 0.2 * Double(i), .sine, 0.06, after: Double(i) * 0.07)
                tone(hz * 2.005, 1.2, .sine, 0.015, after: Double(i) * 0.07)
            }
            buzz(.attune)

        case .detune:
            tone(880, 0.5, .sine, 0.04, glide: 0.7)

        case let .stage(n):
            tone(73.42, 2.6, .sine, 0.3)
            let chord = [146.83, 220, 293.66, 369.99, 440, 587.33, 739.99, 880 * (1 + 0.125 * Double(n))]
            for (i, hz) in chord.enumerated() { tone(hz, 2.4, i % 2 == 0 ? .sine : .triangle, 0.06, after: 0.12 * Double(i)) }
            hiss(1.8, 600, 5000, 0.06, after: 0.2)
            buzz(.stage)

        case .thud:
            hiss(0.5, 700, 70, 0.22)
            tone(62, 0.55, .sine, 0.35, glide: 0.6)
            buzz(.thud)

        case .slot:
            for (i, hz) in [587.33, 739.99, 880, 1174.66, 1479.98].enumerated() { tone(hz, 0.9, .triangle, 0.08, after: Double(i) * 0.1) }
            buzz(.slot)

        case .escaped, .finished:
            break

        case .builderReady:
            for (i, hz) in [293.66, 440, 587.33].enumerated() { tone(hz, 1.2, .triangle, 0.07, after: Double(i) * 0.14) }
            tone(73.42, 1, .sine, 0.2)
            buzz(.builderReady)

        case .builderLaunch:
            // Lower and heavier than a probe.
            hiss(1, 120, 700, 0.2)
            tone(55, 1.1, .sine, 0.42, glide: 1.5)
            tone(110, 0.8, .triangle, 0.09, glide: 1.4)
            buzz(.builderLaunch)

        case .unfoldPlanet:
            tone(73.42, 2.4, .sine, 0.32, glide: 1.25)
            hiss(1.6, 250, 3800, 0.09)
            for (i, hz) in [220, 293.66, 440, 587.33, 739.99, 880, 1174.66].enumerated() { tone(hz, 1.8, .triangle, 0.055, after: 0.1 + Double(i) * 0.11) }
            buzz(.unfoldPlanet)

        case .ringClosed:
            tone(146.83, 2.2, .sine, 0.22)
            for (i, hz) in [587.33, 880, 1174.66, 1479.98, 1760].enumerated() { tone(hz, 2.6, .sine, 0.05, after: Double(i) * 0.07) }
            hiss(0.9, 3000, 7000, 0.035, after: 0.25)
            buzz(.ringClosed)

        case .homeRing:
            tone(55, 3, .sine, 0.32)
            for (i, hz) in [220, 329.63, 440, 659.26, 880, 1318.51].enumerated() { tone(hz, 3 - 0.2 * Double(i), i % 2 == 0 ? .sine : .triangle, 0.055, after: Double(i) * 0.18) }
            hiss(2, 500, 5500, 0.05, after: 0.3)
            buzz(.homeRing)

        case .endingRise:
            // A chord that builds: each voice swells in after the one below it.
            for (i, hz) in Self.endingChord.enumerated() {
                let delay = 0.35 * Double(i)
                swell(hz, 3.5 - delay, attack: 2.7 - delay, i % 2 == 0 ? .sine : .triangle, 0.05 + 0.02 * Double(i < 2 ? 2 : 0), after: delay)
            }
            buzz(.rise)

        case .endingFall:
            // And bends down as it all falls in: loud until the wink cuts it off.
            for (i, hz) in Self.endingChord.enumerated() {
                swell(hz, 2.9, attack: 2, i % 2 == 0 ? .sine : .triangle, 0.055 + 0.02 * Double(i < 2 ? 2 : 0), glide: 0.42)
            }
            hiss(2.6, 4000, 200, 0.07)

        case .wink:
            silence()
            buzz(.wink)

        case .endingQuiet:
            silence()

        case .endingGrow:
            swell(49, 2.6, attack: 0.6, .sine, 0.45)
            swell(98, 2.2, attack: 0.6, .sine, 0.08)
            buzz(.roll)

        case .turn:
            tone(660, 0.12, .sine, 0.06, glide: 1.5)
            tone(1320, 0.3, .sine, 0.03, after: 0.06)
            buzz(.turn)

        case .deny:
            tone(196, 0.16, .triangle, 0.07, glide: 0.8)
            buzz(.deny)

        case .detent:
            tone(2100, 0.03, .sine, 0.035)
            buzz(.detent)

        case let .resonance(beads):
            pluck([1174.66, 1567.98, 1760, 2093][min(3, max(0, beads - 2))], 0.08)
            buzz(.resonance)
        }
    }
}
