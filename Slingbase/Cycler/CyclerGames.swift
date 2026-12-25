import CyclerCore
import Foundation
import Observation

/// The game on screen, and the one that comes after it when the player starts
/// over (0027): it makes the next system while the button is still held, puts it on
/// disk the moment the hold is done, and changes the scenes once the old one is dark.
///
/// The first game there ever is, and every one saved before there were others,
/// is in the classic system; one that is started over is in a system from a seed
/// nobody has seen.
@MainActor @Observable
final class CyclerGames {
    private(set) var scene: CyclerScene
    @ObservationIgnored private let keeper: CyclerKeeper?
    /// Nil: silent.
    @ObservationIgnored private let feedback: CyclerFeedback?
    @ObservationIgnored private let make: @Sendable () -> CyclerSave
    /// The next game, being made or waiting. (A hold let go of leaves it for the next.)
    @ObservationIgnored private var next: Task<CyclerSave, Never>?
    /// While one gives way to another: the next, once it is the one on disk, and whether the last one is dark.
    @ObservationIgnored private var change: (fresh: CyclerSave?, isDark: Bool)?

    /// `make`: a new game, made off the main thread.
    init(scene: CyclerScene, keeper: CyclerKeeper?, feedback: CyclerFeedback?, make: @escaping @Sendable () -> CyclerSave = CyclerGames.fresh) {
        (self.scene, self.keeper, self.feedback, self.make) = (scene, keeper, feedback, make)
        attach()
    }

    /// A game in a system of its own. (Where chance comes in: nothing in the rules or the generator draws a number by itself.)
    nonisolated static func fresh() -> CyclerSave {
        let system = CyclerSystem.generated(seed: .random(in: .min ... .max))
        #if DEBUG
        return CyclerSave(session: CyclerSession(config: CyclerDemo.config(), system: system))
        #else
        return CyclerSave(session: CyclerSession(system: system))
        #endif
    }

    private func attach() {
        scene.keeper = keeper
        feedback?.attach(to: scene)
        scene.onWindDown = { [weak self] in self?.prepare() }
        scene.onStartOver = { [weak self] in self?.startOver() }
        scene.onDark = { [weak self] in
            self?.change?.isDark = true
            self?.changeScenes()
        }
    }

    private func prepare() {
        if next == nil { next = Task.detached(priority: .userInitiated) { [make] in make() } }
    }

    private func startOver() {
        guard change == nil else { return }
        // (a finished game's end asks again after a failure, already in the dark)
        change = (nil, scene.isDark)
        prepare()
        guard let next else { return }
        Task {
            let fresh = await next.value
            // (nothing more of the old game is written, or it could come after the new one)
            scene.keeper = nil
            do { try await keeper?.startOver(leaving: scene.save, with: fresh) } catch {
                CyclerKeeper.log.error("not started over, since it can't be saved: \(error, privacy: .public)")
                return callOff()
            }
            // From here on this is the game there is, even if the app is gone in the next moment.
            self.next = nil
            change?.fresh = fresh
            changeScenes()
        }
    }

    /// The new game isn't on disk, so the old one goes on, on screen as there.
    private func callOff() {
        change = nil
        scene.keeper = keeper
        // (the app may have left the screen meanwhile, with nobody to save it)
        keeper?.keep(scene.save)
        scene.goOn()
    }

    /// Once there is nothing to be seen, and something to come.
    private func changeScenes() {
        guard let change, change.isDark, let fresh = change.fresh else { return }
        self.change = nil
        scene = CyclerScene(fresh, size: scene.size, isNext: true)
        attach()
        // (it unfolds)
        feedback?.play(.deploy(gate: false, snapped: true))
    }
}
