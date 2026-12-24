import CyclerCore
import Foundation
import os
import UIKit

/// Keeps the game on disk (0026). The scene tells it of every frame, and it
/// takes a copy of the game (a value, so that is all the main thread does)
/// after every action the player commits, every few seconds of play, and when
/// the app leaves the screen. Writing it is another queue's work.
@MainActor
final class CyclerKeeper {
    nonisolated static let log = Logger(subsystem: "com.elialbert.slingbase", category: "save")
    /// Seconds of play between saves when the player does nothing: the most a crash can lose.
    static let every = 5.0

    let files: CyclerSaveFiles
    /// Seconds played since the last save.
    private var since = 0.0
    /// One at a time, in the order asked.
    private let queue = DispatchQueue(label: "cycler.save", qos: .userInitiated)
    /// Saves taken. For tests.
    private(set) var count = 0

    init(files: CyclerSaveFiles) { self.files = files }

    // MARK: Opening

    /// The game on disk, if there is one, and what is to keep it from now on
    /// (nil: this launch leaves the disk alone).
    static func open() -> (save: CyclerSave?, keeper: CyclerKeeper?) {
        guard keepsGame else { return (nil, nil) }
        #if DEBUG
        startOver
        #endif
        return open(.standard)
    }

    /// If there is a game that can't be read here and now, neither: a fresh one
    /// is played and not kept, and the one on disk is there for the next launch.
    static func open(_ files: CyclerSaveFiles) -> (save: CyclerSave?, keeper: CyclerKeeper?) {
        do { return (try files.load(), CyclerKeeper(files: files)) } catch {
            log.fault("there is a game that can't be read now, so it is left alone and this one isn't kept: \(error, privacy: .public)")
            return (nil, nil)
        }
    }

    /// Unit tests, and launches with a `-SB…` argument (demos, screenshots),
    /// neither load nor save, unless `-SBSave YES` asks for it. `-SBFresh` by itself is a real game.
    private static var keepsGame: Bool {
        #if DEBUG
        let process = ProcessInfo.processInfo
        return keepsGame(arguments: process.arguments, isTesting: process.environment["XCTestConfigurationFilePath"] != nil)
        #else
        true
        #endif
    }

    #if DEBUG
    static func keepsGame(arguments: [String], isTesting: Bool) -> Bool {
        if isTesting { return false }
        if let k = arguments.firstIndex(of: "-SBSave"), k + 1 < arguments.count { return (arguments[k + 1] as NSString).boolValue }
        return !arguments.contains { $0.hasPrefix("-SB") && $0 != "-SBFresh" }
    }

    /// `-SBFresh YES`: the game there is is moved aside. (Once: SwiftUI may make its views again.)
    private static let startOver: Void = {
        guard UserDefaults.standard.bool(forKey: "SBFresh") else { return }
        do { try CyclerSaveFiles.standard.setAside(as: "replaced") } catch { log.error("can't start over: \(error, privacy: .public)") }
    }()
    #endif

    // MARK: Keeping

    /// A frame of `seconds` has been played; `hasActed`: with something in it the player committed.
    func frame(_ seconds: Double, hasActed: Bool, _ save: () -> CyclerSave) {
        since += seconds
        if hasActed || since >= Self.every { keep(save()) }
    }

    /// Writes `save`, soon.
    func keep(_ save: CyclerSave, then done: (@Sendable () -> Void)? = nil) {
        since = 0
        count += 1
        queue.async { [files] in
            do { try files.write(save) } catch { Self.log.error("not saved: \(error, privacy: .public)") }
            done?()
        }
    }

    /// `old` is over, and `new` is the game from now on: on disk at once, with `old` kept beside it as the last one.
    func startOver(leaving old: CyclerSave, with new: CyclerSave) {
        since = 0
        count += 1
        let assertion = Assertion()
        queue.async { [files] in
            // (as it was at the very end; if that can't be written, as it was a few seconds before)
            do { try files.write(old) } catch { Self.log.error("the end of a game isn't saved: \(error, privacy: .public)") }
            do { try files.startOver(with: new) } catch { Self.log.error("not started over on disk: \(error, privacy: .public)") }
            Task { @MainActor in assertion.end() }
        }
    }

    /// The app is leaving the screen, and may never be back: it isn't suspended before `save` is written.
    func keepBeforeLeaving(_ save: CyclerSave) {
        let assertion = Assertion()
        keep(save) { Task { @MainActor in assertion.end() } }
    }

    /// Waits for what has been asked for so far. For tests.
    func settle() { queue.sync {} }

    /// Time asked of the system to finish in.
    @MainActor
    private final class Assertion {
        private var id = UIBackgroundTaskIdentifier.invalid

        init() {
            id = UIApplication.shared.beginBackgroundTask(withName: "cycler.save") { [weak self] in
                MainActor.assumeIsolated { self?.end() }
            }
        }

        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }
}
