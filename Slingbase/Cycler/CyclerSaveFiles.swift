import CyclerCore
import Foundation

/// Where the one game is kept: `game.sav`, with the save before it beside it as
/// `game.sav.prev`. In Application Support, so it is in the phone's backups and
/// nobody clears it away.
///
/// At every moment there is a whole save on disk: a new one is written out in
/// full under another name, and then takes the place of the last in one move.
/// One whose contents are bad is moved aside under a name with the date, and one that
/// may be good, but can't be read here and now, isn't touched at all. A game the
/// player leaves for another is kept as `game.sav.last`, where the one left before it was.
///
/// A value that holds only where it is: use it from any one queue.
struct CyclerSaveFiles: Sendable {
    let folder: URL
    /// What is done to a file, by itself.
    enum Step: Sendable { case write(URL), copy(URL, to: URL), move(URL, to: URL), remove(URL) }
    /// Before each step. For tests, which wait in it, or throw.
    var onStep: (@Sendable (Step) throws -> Void)?

    init(folder: URL) { self.folder = folder }

    /// The app's own.
    static let standard = CyclerSaveFiles(folder: URL.applicationSupportDirectory.appending(path: "cycler", directoryHint: .isDirectory))

    var newest: URL { folder.appending(path: "game.sav") }
    var previous: URL { folder.appending(path: "game.sav.prev") }
    /// The game that was left when this one was begun.
    var last: URL { folder.appending(path: "game.sav.last") }
    private var unfinished: URL { folder.appending(path: "game.sav.new") }
    private var nextPrevious: URL { folder.appending(path: "game.sav.prev.new") }
    private var nextLast: URL { folder.appending(path: "game.sav.last.new") }

    private var disk: FileManager { .default }

    /// No save is anywhere near this big: a file that is isn't read.
    private static let mostBytes = 4 << 20

    enum Problem: Error { case notOpenable, tooBig }

    // MARK: Writing

    /// Makes `save` the newest, and the newest until now the previous one. If
    /// anything goes wrong what was there is still there.
    func write(_ save: CyclerSave) throws {
        try writeUnfinished(save)
        if disk.fileExists(atPath: newest.path) {
            // A copy, and not the file itself moved, so that there is never no `game.sav`.
            // (Going without a new previous one is better than going without the newest.)
            do { try keepNewest(as: previous, by: nextPrevious) } catch {
                CyclerKeeper.log.error("the previous save is an older one: \(error, privacy: .public)")
            }
        }
        try move(unfinished, onto: newest)
    }

    /// `old`, the game there is, is left for `new`: that is the newest and the previous one
    /// from now on, and `old` as it was at its very end is the last game, the only one there is of that.
    ///
    /// There is one moment, the move of `new` onto `game.sav`. Whatever fails before it throws, and `old` is the newest
    /// still, and the last game the one it was. After it nothing is undone and nothing throws: `new` is the game,
    /// and if `old` can't be put in its place it stays, whole, as `game.sav.last.new`, until `load` or the next
    /// start-over puts it there. So too if it is stopped anywhere on the way.
    func startOver(leaving old: CyclerSave, with new: CyclerSave) throws {
        try write(old)
        // (one left over is put away before its name is used again)
        try finishStartOver(to: old)
        do {
            try writeUnfinished(new)
            try copyNewest(to: nextLast)
            // This is the moment.
            try move(unfinished, onto: newest)
        } catch {
            // (`old` is the newest: this is only a copy of it)
            for draft in [unfinished, nextLast] { try? remove(draft) }
            throw error
        }
        do { try move(nextLast, onto: last) } catch {
            CyclerKeeper.log.error("the game that was left isn't in its place yet: \(error, privacy: .public)")
        }
        // (or, should the new one ever turn out bad, the game that was left would come back in its place)
        do { try keepNewest(as: previous, by: nextPrevious) } catch {
            CyclerKeeper.log.error("the previous save is of the game that was left: \(error, privacy: .public)")
        }
        flush()
    }

    /// Puts what is left of an earlier start-over away, `now` being the game that is the newest.
    /// Another game than that was left for it, and still has to become the last; the same one
    /// is a copy, from a start-over that never came to its moment.
    private func finishStartOver(to now: CyclerSave) throws {
        do {
            guard let left = try open(nextLast) else { return }
            if left.session.state.system != now.session.state.system { return try move(nextLast, onto: last) }
        } catch where Self.isBad(error) { return try moveAside(nextLast, as: "unreadable") }
        try remove(nextLast)
    }

    /// Everything so far is on the disk itself, and not only on its way there.
    private func flush() {
        guard let file = try? FileHandle(forReadingFrom: newest) else { return }
        if fcntl(file.fileDescriptor, F_FULLFSYNC) == -1 { try? file.synchronize() }
        try? file.close()
    }

    /// `save` on the disk, whole, under a name nobody reads.
    private func writeUnfinished(_ save: CyclerSave) throws {
        let data = try save.encoded()
        // Read back before it takes the place of one known to be good.
        guard (try? CyclerSave(data: data)) != nil else { throw Problem.notOpenable }
        // (not readable only once the phone has been unlocked: a game that can't be read would look lost)
        try disk.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.none])
        try? remove(unfinished)
        try onStep?(.write(unfinished))
        guard disk.createFile(atPath: unfinished.path, contents: nil, attributes: [.protectionKey: FileProtectionType.none]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let file = try FileHandle(forWritingTo: unfinished)
        do {
            defer { try? file.close() }
            try file.write(contentsOf: data)
            // On the disk itself before the move is, or a power cut could leave a new name on an empty file.
            if fcntl(file.fileDescriptor, F_BARRIERFSYNC) == -1 { try file.synchronize() }
        }
    }

    /// A copy of the newest as `place`, made whole as `draft` first.
    private func keepNewest(as place: URL, by draft: URL) throws {
        try copyNewest(to: draft)
        try move(draft, onto: place)
    }

    private func copyNewest(to draft: URL) throws {
        try? remove(draft)
        try onStep?(.copy(newest, to: draft))
        try disk.copyItem(at: newest, to: draft)
        try? disk.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: draft.path)
    }

    private func remove(_ file: URL) throws {
        try onStep?(.remove(file))
        try disk.removeItem(at: file)
    }

    /// In one step, whatever was at `to`.
    private func move(_ from: URL, onto to: URL) throws {
        try onStep?(.move(from, to: to))
        guard rename(from.path, to.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    // MARK: Reading

    /// The last game played: the newest save, or if what is in that is no game
    /// the previous one. Nil if there is none. A bad one is moved aside.
    ///
    /// Throws if one can't be read for a reason that isn't its contents: a later
    /// build wrote it, or the system won't give it (the phone hasn't been
    /// unlocked since it was started, say). It may well be a good game, so it stays
    /// where it is, and nothing may be written here until it has been read.
    func load() throws -> CyclerSave? {
        for file in [newest, previous] {
            do {
                guard let save = try open(file) else { continue }
                // (only the newest says which game was left for which)
                if file == newest { do { try finishStartOver(to: save) } catch {
                    CyclerKeeper.log.error("the game that was left isn't in its place: \(error, privacy: .public)")
                } }
                return save
            } catch where Self.isBad(error) {
                CyclerKeeper.log.error("\(file.lastPathComponent, privacy: .public) is no game: \(error, privacy: .public)")
                try moveAside(file, as: "unreadable")
            }
        }
        return nil
    }

    /// Whether a file was read, and there is no game in it for this build or any other.
    private static func isBad(_ error: any Error) -> Bool {
        switch error {
        case CyclerSaveError.newer: false
        case is CyclerSaveError, Problem.tooBig: true
        default: false
        }
    }

    /// Nil only if there is no such file. (Asked by reading it: `fileExists` also says no when it can't tell.)
    private func open(_ file: URL) throws -> CyclerSave? {
        do {
            guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= Self.mostBytes else { throw Problem.tooBig }
            return try CyclerSave(data: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    /// Puts the game there is out of the way, kept under a name with the date
    /// and `reason`, so that another can begin.
    func setAside(as reason: String) throws {
        for file in [newest, previous] where disk.fileExists(atPath: file.path) { try moveAside(file, as: reason) }
    }

    private func moveAside(_ file: URL, as reason: String) throws {
        let date = Date.now.formatted(.iso8601).replacing(":", with: ".")
        let name = "\(file.lastPathComponent).\(reason).\(date)"
        var to = folder.appending(path: name), n = 1
        while disk.fileExists(atPath: to.path) {
            n += 1
            to = folder.appending(path: "\(name)-\(n)")
        }
        try onStep?(.move(file, to: to))
        try disk.moveItem(at: file, to: to)
    }
}
