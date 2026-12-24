import CyclerCore
import Foundation

/// Cycler's sound and touch, hung on the scene's hooks. It only reads the game:
/// nothing here drives the simulation. Silent until the first touch.
@MainActor
final class CyclerFeedback {
    private(set) var sound: CyclerSound
    let speaker: CyclerSpeaker
    private let haptics: CyclerHaptics
    private(set) var started = false
    /// Each cue as it is sounded. For tests.
    var onCue: ((CyclerCue) -> Void)?
    /// The app is on screen.
    private var active = true
    private weak var game: CyclerGame?

    /// What Tide is taking in, smoothed as the web's light and pad are: up in
    /// about 1.5 s, down in 4.
    private(set) var flow = 0.0
    private static let rise = 1.5, fall = 4.0

    // What was there last frame, to hear the hand by.
    private var locked = false
    private var empty = 0.0
    private var aim: Int?
    private var road: Int?
    private var beads = 0

    convenience init() {
        let speaker = CyclerSpeaker(), haptics = CyclerHaptics()
        self.init(speaker: speaker, haptics: haptics, sound: CyclerSound(
            note: { [synth = speaker.synth] in synth.post($0) },
            buzz: { haptics.play($0) },
            pad: { [synth = speaker.synth] in synth.setPad($0) }))
    }

    /// Tests pass their own `sound`, to hear what is asked for.
    init(speaker: CyclerSpeaker, haptics: CyclerHaptics, sound: CyclerSound) {
        self.speaker = speaker
        self.haptics = haptics
        self.sound = sound
    }

    func attach(to scene: CyclerScene) {
        game = scene.game
        scene.onEvent = { [weak self] in self?.happened($0) }
        scene.onTouch = { [weak self] in self?.touched() }
        scene.onFrame = { [weak self, weak scene] seconds in
            guard let self, let scene else { return }
            frame(seconds: seconds, empty: scene.flashes.empty)
        }
    }

    /// A finger is down: from now on there is sound.
    func touched() {
        started = true
        guard active else { return }
        speaker.start()
        haptics.start()
    }

    func setActive(_ now: Bool) {
        guard now != active else { return }
        active = now
        if !now {
            speaker.pause()
            haptics.stop()
        } else if started {
            touched()
        }
    }

    /// Also how the hand is to be heard: `.turn`, `.deny`, `.chip` (0020, 0021).
    func play(_ cue: CyclerCue) {
        guard started, active, let game else { return }
        sound.play(cue, at: game.time)
        onCue?(cue)
    }

    private func happened(_ event: CyclerEvent) {
        guard let game else { return }
        play(CyclerCue(event, state: game.state, world: game.session.world))
    }

    private func frame(seconds: Double, empty nowEmpty: Double) {
        guard let game else { return }
        let target = game.state.flow.rate
        flow += (target - flow) * (1 - exp(-seconds / (target > flow ? Self.rise : Self.fall)))
        if started, active { sound.sing(min(1, flow / Cycler.flowFull)) }

        // A click as the aim leans onto dead ahead or astern, or finds nothing to fling.
        let isLocked = game.aim?.locked ?? false
        if (isLocked && !locked) || nowEmpty > empty { play(.detent) }
        locked = isLocked
        empty = nowEmpty

        // A second or third pass home lighting up on the road.
        if game.aim?.serial != aim { (aim, beads) = (game.aim?.serial, 0) }
        guard let shown = game.aim?.shown, shown.serial != road else { return }
        road = shown.serial
        let count = shown.crashes ? 0 : shown.reading.returns.count
        if count > beads, count >= 2 { play(.resonance(beads: count)) }
        beads = count
    }
}
