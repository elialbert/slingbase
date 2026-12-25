import CyclerCore
import Foundation
import SlingCore

/// Cycler's sound and touch, hung on the scene's and the game's hooks. It only reads the game:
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
    private var pick: CyclerThing?
    private var pressing = false
    private var aim: Int?
    private var road: Int?
    private var beads = 0

    convenience init() {
        let speaker = CyclerSpeaker(), haptics = CyclerHaptics()
        self.init(speaker: speaker, haptics: haptics, sound: CyclerSound(
            note: { [synth = speaker.synth] in synth.post($0) },
            buzz: { haptics.play($0) },
            pad: { [synth = speaker.synth] in synth.setPad($0) },
            cut: { [synth = speaker.synth] in synth.cut($0) }))
    }

    /// Tests pass their own `sound`, to hear what is asked for.
    init(speaker: CyclerSpeaker, haptics: CyclerHaptics, sound: CyclerSound) {
        self.speaker = speaker
        self.haptics = haptics
        self.sound = sound
    }

    /// From now on it is `scene` that is heard, and nothing is left of one before it.
    func attach(to scene: CyclerScene) {
        game = scene.game
        sound.beginAgain()
        (locked, empty, pick, pressing) = (false, 0, nil, false)
        (aim, road, beads) = (nil, nil, 0)
        scene.onEvent = { [weak self] in self?.happened($0) }
        scene.onHand = { [weak self] in self?.play($0) }
        scene.onTouch = { [weak self] in self?.touched() }
        scene.onFrame = { [weak self, weak scene] seconds in
            guard let self, let scene else { return }
            frame(seconds: seconds, empty: scene.flashes.empty, pressing: scene.isOnPillButton)
        }
        // (a launch is heard from its event, as it leaves; a nudge has none)
        scene.game.onCommit = { [weak self] in
            guard let self, let game, case let .nudge(nudge) = $0 else { return }
            play(.fling(push: min(1, nudge.deltaV.length / game.state.config.maxNudgeDv)))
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

    func play(_ cue: CyclerCue) {
        guard started, active, let game else {
            // (sound that starts, or comes back, after this one is to find it quiet)
            if cue.silences { sound.silence() }
            return
        }
        sound.play(cue, at: game.time)
        onCue?(cue)
    }

    private func happened(_ event: CyclerEvent) {
        guard let game else { return }
        play(CyclerCue(event, state: game.state, world: game.session.world))
    }

    private func frame(seconds: Double, empty nowEmpty: Double, pressing nowPressing: Bool) {
        guard let game else { return }
        let target = game.state.flow.rate
        flow += (target - flow) * (1 - exp(-seconds / (target > flow ? Self.rise : Self.fall)))
        if started, active { sound.sing(min(1, flow / Cycler.flowFull)) }

        // A click as the aim leans onto dead ahead or astern, or finds nothing to fling.
        let isLocked = game.aim?.locked ?? false
        if (isLocked && !locked) || nowEmpty > empty { play(.detent) }
        locked = isLocked
        empty = nowEmpty

        // And as something is picked, or a button of its pill is pressed.
        let picked = game.picked?.thing
        if (picked != nil && picked != pick) || (nowPressing && !pressing) { play(.detent) }
        pressing = nowPressing
        // (a hand on Tide lets go of what was in it, and a pinch gives it back: that is nothing picked)
        if picked != nil || game.aim == nil { pick = picked }

        // A second or third pass home lighting up on the road.
        if game.aim?.serial != aim { (aim, beads) = (game.aim?.serial, 0) }
        // (no road asked for, as in the dead zone: what comes next is new again)
        if game.aim?.want == nil { beads = 0 }
        guard let shown = game.aim?.shown, shown.serial != road else { return }
        road = shown.serial
        let count = shown.crashes ? 0 : shown.reading.returns.count
        if count > beads, count >= 2 { play(.resonance(beads: count)) }
        beads = count
    }
}
