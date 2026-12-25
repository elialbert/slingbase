import CoreHaptics
import os

/// One stretch of a buzz.
struct BuzzSegment: Equatable, Sendable {
    /// Seconds from the start of the pattern.
    var at: Double
    var length: Double
    var intensity: Double
    /// A tap rather than a hum: too short to be felt as one.
    var tap: Bool
}

extension Buzz {
    /// The longest stretch played as a tap, ms.
    static let longestTap = 12

    /// The "on" stretches (every other entry), with the gaps kept.
    var segments: [BuzzSegment] {
        var at = 0.0, out: [BuzzSegment] = []
        for (i, ms) in ms.enumerated() {
            if i % 2 == 0 {
                let tap = ms <= Self.longestTap
                out.append(BuzzSegment(at: at, length: Double(ms) / 1000,
                                       intensity: levels.indices.contains(i / 2) ? levels[i / 2] : tap ? min(1, 0.25 + Double(ms) * 0.05) : 0.8, tap: tap))
            }
            at += Double(ms) / 1000
        }
        return out
    }
}

/// The web's `buzz` on Core Haptics. A player is made once for each pattern and
/// kept (`Buzz.all` bounds them). Nothing on hardware without a Taptic Engine.
@MainActor
final class CyclerHaptics {
    private static let log = Logger(subsystem: "com.elialbert.slingbase", category: "haptics")

    private var engine: CHHapticEngine?
    private var players: [Buzz: any CHHapticPatternPlayer] = [:]
    private var running = false

    func start() {
        guard !running, CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            if engine == nil {
                let made = try CHHapticEngine()
                // Leaves the audio session to the sound.
                made.playsHapticsOnly = true
                made.stoppedHandler = { @Sendable [weak self] _ in Task { @MainActor in self?.stopped() } }
                made.resetHandler = { @Sendable [weak self] in Task { @MainActor in self?.reset() } }
                engine = made
            }
            try engine?.start()
            running = true
        } catch {
            Self.log.error("no haptics: \(error.localizedDescription, privacy: .public)")
        }
    }

    func stop() {
        engine?.stop()
        running = false
    }

    private func stopped() { running = false }

    /// The haptic server restarted: players are dead.
    private func reset() {
        players = [:]
        running = false
        start()
    }

    func play(_ buzz: Buzz) {
        guard running, let engine else { return }
        do {
            let player: any CHHapticPatternPlayer
            if let kept = players[buzz] {
                player = kept
            } else {
                player = try engine.makePlayer(with: Self.pattern(buzz))
                players[buzz] = player
            }
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            running = false
        }
    }

    static func pattern(_ buzz: Buzz) throws -> CHHapticPattern {
        try CHHapticPattern(events: buzz.segments.map { segment in
            let parameters = [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(segment.intensity)),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5),
            ]
            return segment.tap
                ? CHHapticEvent(eventType: .hapticTransient, parameters: parameters, relativeTime: segment.at)
                : CHHapticEvent(eventType: .hapticContinuous, parameters: parameters, relativeTime: segment.at, duration: segment.length)
        }, parameters: [])
    }
}
