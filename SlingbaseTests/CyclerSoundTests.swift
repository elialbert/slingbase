@testable import CyclerCore
import SlingCore
import Testing
@testable import Slingbase

/// What a `CyclerSound` asks for, written down.
@MainActor
private final class Heard {
    var notes: [SynthNote] = [], buzzes: [Buzz] = [], pads: [Double] = []

    func sound() -> CyclerSound {
        CyclerSound(note: { self.notes.append($0) }, buzz: { self.buzzes.append($0) }, pad: { self.pads.append($0) })
    }
}

@MainActor
struct CyclerSoundTests {
    private static let probe = BodyID(1000), station = StationID(slot: 0)

    /// Every kind of event there is, and what it is to sound like.
    private static var events: [(CyclerEvent, CyclerCue)] {
        let probe = probe, station = station, at = Vec2(0, 0)
        return [
            (.skim(probe: probe, source: .rock(1), amount: 1, grade: 3), .skim(grade: 3)),
            (.skim(probe: probe, source: .mote(1), amount: 1, grade: 3), .surf),
            (.deliver(probe: probe, amount: 1, worth: 4, at: .tide), .home(probe: probe, step: 0, worth: 1, rich: false, far: false, flow: 0)),
            (.deliver(probe: probe, amount: 1, worth: 0.5, at: .relay(station)), .home(probe: probe, step: 0, worth: 0.5, rich: false, far: true, flow: 0)),
            (.slingshot(probe: probe, planet: BodyID(2), closeness: 0.4), .slingshot(closeness: 0.4)),
            (.launch(probe: probe, load: .light), .fling(push: 0)),
            (.deploy(probe: probe, station: station, seed: .gate, snap: nil, position: at), .deploy(gate: true, snapped: false)),
            (.reclaim(station: station, seed: .relay, position: at), .dissolve),
            (.gate(probe: probe, station: station), .gate),
            (.seedReady(.relay), .chip(on: true)),
            (.attune(probe: probe), .attune),
            (.detune(probe: probe), .detune),
            (.stage(2), .stage(2)),
            (.comet(1), .comet),
            (.lost(probe: probe, reason: .crash, position: at, velocity: at), .thud),
            (.lost(probe: probe, reason: .retired, position: at, velocity: at), .dissolve),
            (.lost(probe: probe, reason: .escape, position: at, velocity: at), .escaped),
            (.slot(1), .slot),
            (.builderReady, .builderReady),
            (.convert(probe: probe, planet: BodyID(3), position: at), .unfoldPlanet),
            (.ringClosed(BodyID(3)), .ringClosed),
            (.homeRing, .homeRing),
            (.finished, .finished),
        ]
    }

    @Test func everyEventHasItsOneCueAndItsVoices() {
        let game = CyclerGame(config: CyclerConfig())
        for (event, expected) in Self.events {
            let cue = CyclerCue(event, state: game.state, world: game.session.world)
            #expect(cue == expected, "\(event)")
            let heard = Heard()
            var sound = heard.sound()
            sound.play(cue, at: 10)
            // (the web says nothing for a probe gone over the edge)
            #expect(heard.notes.isEmpty == (cue == .escaped || cue == .finished), "\(event)")
            #expect(heard.buzzes.count <= 1)
        }
    }

    /// Through the scene's own hook, in a game being played: one cue for each event, in order.
    @Test func eachEventOfAGameIsSoundedOnce() async throws {
        var p = CyclerPlayer()
        let heard = Heard()
        let feedback = CyclerFeedback(speaker: CyclerSpeaker(), haptics: CyclerHaptics(), sound: heard.sound())
        feedback.attach(to: p.scene)
        var events: [CyclerEvent] = [], cues: [CyclerCue] = []
        let hook = p.scene.onEvent
        p.scene.onEvent = {
            events.append($0)
            hook?($0)
        }
        feedback.onCue = { cues.append($0) }
        p.scene.onTouch?()
        try await p.aim(CyclerSceneTests.pull)
        p.up(try #require(p.game.aim?.finger))
        p.frames(3000, every: 1.0 / 30)

        let fromEvents = cues.filter {
            switch $0 {
            case .detent, .resonance: false
            default: true
            }
        }
        #expect(!events.isEmpty)
        #expect(fromEvents.count == events.count)
    }

    @Test func pickingAProbeClicksAndANudgeWhooshes() async throws {
        var p = CyclerPlayer()
        let feedback = CyclerFeedback(speaker: CyclerSpeaker(), haptics: CyclerHaptics(), sound: Heard().sound())
        feedback.attach(to: p.scene)
        var cues: [CyclerCue] = []
        p.scene.onTouch?()
        try await p.aim(CyclerSceneTests.pull)
        p.up(try #require(p.game.aim?.finger))
        p.frames(90)
        let probe = try #require(p.game.state.probes.first?.id)

        feedback.onCue = { cues.append($0) }
        p.game.pick(.probe(probe))
        p.frames(2)
        #expect(cues.filter { $0 == .detent }.count == 1)

        p.game.beginNudge(of: probe, at: Vec2(0, 0), onIt: false)
        p.game.movePull(to: Vec2(40, 40))
        #expect(p.game.endPull() != nil)
        #expect(cues.count { if case .fling = $0 { true } else { false } } == 1)
    }

    /// A road with passes home lights its beads again each time it comes back after going away.
    @Test func theResonanceSoundsAgainWhenTheRoadComesBack() async throws {
        var p = CyclerPlayer()
        let feedback = CyclerFeedback(speaker: CyclerSpeaker(), haptics: CyclerHaptics(), sound: Heard().sound())
        feedback.attach(to: p.scene)
        var rang = 0
        feedback.onCue = { if case .resonance = $0 { rang += 1 } }
        p.scene.onTouch?()
        p.frames(20)
        // (a throw that comes home five times)
        let pull = Vec2(30.6, 25.7)
        try await p.aim(pull)
        p.frames(1, every: 0)
        #expect(rang == 1)

        // Back to where the pull began: no road. Then the same pull again.
        let finger = try #require(p.game.aim?.finger)
        p.move(finger - pull)
        p.frames(1, every: 0)
        #expect(p.game.aim?.shown == nil)
        p.move(finger)
        let game = p.game
        try await p.wait("no road again") { game.aim?.shown != nil }
        p.frames(1, every: 0)
        #expect(rang == 2)
    }

    @Test func nothingSoundsBeforeTheFirstTouch() {
        var p = CyclerPlayer()
        let heard = Heard()
        let feedback = CyclerFeedback(speaker: CyclerSpeaker(), haptics: CyclerHaptics(), sound: heard.sound())
        feedback.attach(to: p.scene)
        p.scene.onEvent?(.slot(1))
        p.frames(10)
        #expect(!feedback.started && !feedback.speaker.engine.isRunning)
        #expect(heard.notes.isEmpty && heard.buzzes.isEmpty && heard.pads.isEmpty)
    }

    /// The pluck of a skim: its first partial is the only note longer than half a second below grade 3.
    @Test func skimmingIsHeldToSixPlucksASecond() {
        let heard = Heard()
        var sound = heard.sound()
        var times: [Double] = []
        // Ten probes, every tenth of a second each, for five seconds.
        for i in 0..<500 {
            let before = heard.notes.count, now = Double(i) / 100
            sound.play(.skim(grade: 1), at: now)
            if heard.notes.count > before { times.append(now) }
        }
        #expect(times.count >= 25 && times.count <= 30)
        for (a, b) in zip(times, times.dropFirst()) { #expect(b - a >= 1.0 / 6 - 1e-9) }
        for start in times { #expect(times.count { $0 >= start && $0 < start + 0.999 } <= 6) }
    }

    @Test func theHarpRunsUpAndStartsOverAfterARest() {
        let heard = Heard()
        var sound = heard.sound()
        func pitch(at now: Double) -> Double? {
            let before = heard.notes.count
            sound.play(.surf, at: now)
            return heard.notes.count > before ? heard.notes[before].hz : nil
        }
        let first = pitch(at: 0)
        #expect(first != nil)
        #expect(pitch(at: 0.05) == nil)
        #expect(pitch(at: 0.1)! > first!)
        #expect(pitch(at: 2) == first)
    }

    @Test func aPassHomeIsOneChord() {
        let heard = Heard()
        var sound = heard.sound()
        func chord(_ probe: Int, step: Int) -> Bool {
            let before = heard.notes.count
            sound.play(.home(probe: BodyID(probe), step: step, worth: 0.5, rich: false, far: false, flow: 0), at: 0)
            return heard.notes.count > before
        }
        #expect(chord(1, step: 100))
        #expect(!chord(1, step: 112) && !chord(1, step: 400))   // the same pass, still going
        #expect(chord(2, step: 112))
        #expect(chord(1, step: 761))
    }

    @Test func thePadFollowsFlowAndIsSilentBelowItsThreshold() {
        let heard = Heard()
        var sound = heard.sound()
        for level in [0, 0.2, CyclerSound.padFrom] { sound.sing(level) }
        #expect(heard.pads.isEmpty)
        for level in [0.6, 0.8, 1.0] { sound.sing(level) }
        #expect(heard.pads == heard.pads.sorted() && heard.pads.count == 3)
        #expect(heard.pads.last == CyclerSound.padLevel)
        sound.sing(0.455)
        sound.sing(0.3)
        #expect(heard.pads.last == 0)
    }

    @Test func aFloodOfEventsMakesNoNodesAndNoMoreThanThePoolOfVoices() {
        let speaker = CyclerSpeaker(), synth = speaker.synth
        var sound = CyclerSound(note: { synth.post($0) }, buzz: { _ in }, pad: { synth.setPad($0) })
        let nodes = speaker.engine.attachedNodes.count
        var buffer = [Float](repeating: 0, count: 512)
        var most = 0, peak: Float = 0
        for i in 0..<300 {
            for (_, cue) in Self.events { sound.play(cue, at: Double(i)) }
            sound.play(.stage(1), at: Double(i))
            sound.sing(1)
            buffer.withUnsafeMutableBufferPointer { synth.render(into: $0) }
            most = max(most, synth.activeVoices)
            peak = max(peak, buffer.map(abs).max()!)
            #expect(buffer.allSatisfy { $0.isFinite })
        }
        #expect(speaker.engine.attachedNodes.count == nodes)
        #expect(most == CyclerSynth.voices)
        #expect(peak > 0.1 && peak <= 1)
    }

    @Test func aVoiceEndsAndThePadFadesAway() {
        let synth = CyclerSynth()
        var buffer = [Float](repeating: 0, count: 4800)
        func run(seconds: Double) {
            for _ in 0..<Int(seconds * 10) { buffer.withUnsafeMutableBufferPointer { synth.render(into: $0) } }
        }
        synth.post(SynthNote(wave: .sine, hz: 440, length: 0.5, level: 0.2, delay: 0.3))
        synth.setPad(0.05)
        run(seconds: 0.5)
        #expect(synth.activeVoices == 1)
        run(seconds: 4)
        #expect(synth.activeVoices == 0 && synth.padLevel > 0.049)
        synth.setPad(0)
        run(seconds: 12)
        #expect(synth.padLevel < 1e-5)
    }

    @Test func buzzesKeepTheWebsTimes() throws {
        #expect(Buzz.stage.segments.map(\.at) == [0, 0.07, 0.14])
        #expect(Buzz.stage.segments.map(\.length) == [0.02, 0.02, 0.04])
        #expect(Buzz.surf.segments.map(\.tap) == [true])
        #expect(Buzz.thud.segments.map(\.tap) == [false, false])
        for buzz in Buzz.all { _ = try CyclerHaptics.pattern(buzz) }
    }
}
