import AVFAudio
import os

/// The synth on the phone's speaker: one source node into the mixer, made once.
/// The session is ambient: the silent switch mutes it and other audio plays on.
@MainActor
final class CyclerSpeaker {
    static let log = Logger(subsystem: "com.elialbert.slingbase", category: "sound")

    let synth = CyclerSynth()
    /// Built at the first use: SwiftUI may make speakers it never keeps.
    private(set) lazy var engine = Self.graph(synth)
    private var observers: [any NSObjectProtocol] = []
    private var wanted = false

    init() {
        // A call ending, or headphones coming or going, stops the engine.
        for name in [AVAudioSession.interruptionNotification, .AVAudioEngineConfigurationChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.run() }
            })
        }
    }

    private static func graph(_ synth: CyclerSynth) -> AVAudioEngine {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: CyclerSynth.sampleRate, channels: 1)!
        let node = source(synth, format)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        return engine
    }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Nonisolated: the block runs on the audio thread.
    private nonisolated static func source(_ synth: CyclerSynth, _ format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { @Sendable _, _, frames, list in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard let data = buffers.first?.mData else { return noErr }
            synth.render(into: UnsafeMutableBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(frames)))
            return noErr
        }
    }

    /// From the first touch on. Cheap when already running.
    func start() {
        wanted = true
        run()
    }

    /// The app is leaving the screen.
    func pause() {
        // (a route change while away must not start it again)
        if wanted { engine.pause() }
        wanted = false
        synth.hush()
    }

    private func run() {
        guard wanted, !engine.isRunning else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient)
            try session.setActive(true)
            // Whatever was posted while it was stopped is old news.
            synth.hush()
            try engine.start()
            Self.log.debug("sound on")
        } catch {
            // (a call in progress, say: the next touch tries again)
            Self.log.error("no sound: \(error.localizedDescription, privacy: .public)")
        }
    }
}
