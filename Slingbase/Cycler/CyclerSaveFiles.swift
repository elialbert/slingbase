import CyclerCore
import Foundation

/// Where the one game is kept: `game.sav`, with the save before it beside it as
/// `game.sav.prev`. In Application Support, so it is in the phone's backups and
/// nobody clears it away.
///
/// At every moment there is a whole save on disk: a new one is written out in
/// full under another name, and then takes the place of the last in one move.
/// Nothing here ever deletes a game: one that can't be opened, or that another
/// is to replace, is moved aside (`setAside`) under a name with the date.
///
/// A value that holds only where it is: use it from any one queue.
struct CyclerSaveFiles: Sendable {
    let folder: URL

    /// The app's own.
    static let standard = CyclerSaveFiles(folder: URL.applicationSupportDirectory.appending(path: "cycler", directoryHint: .isDirectory))

    var newest: URL { folder.appending(path: "game.sav") }
    var previous: URL { folder.appending(path: "game.sav.prev") }
    private var unfinished: URL { folder.appending(path: "game.sav.new") }
    private var nextPrevious: URL { folder.appending(path: "game.sav.prev.new") }

    private var disk: FileManager { .default }

    /// No save is anywhere near this big: a file that is isn't read.
    private static let mostBytes = 16 << 20

    enum Problem: Error { case notOpenable, tooBig, unreadableInPlace }

    // MARK: Writing

    /// Makes `save` the newest, and the newest until now the previous one. If
    /// anything goes wrong what was there is still there.
    func write(_ save: CyclerSave) throws {
        let data = try save.encoded()
        // Read back before it takes the place of one known to be good.
        guard (try? CyclerSave(data: data)) != nil else { throw Problem.notOpenable }
        // (not readable only once the phone has been unlocked: a game that can't be read would look lost)
        try disk.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.none])
        try? disk.removeItem(at: unfinished)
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
        if disk.fileExists(atPath: newest.path) {
            // A copy, and not the file itself moved, so that there is never no `game.sav`.
            // (Going without a new previous one is better than going without the newest.)
            do { try keepNewestAsPrevious() } catch {
                CyclerKeeper.log.error("the previous save is an older one: \(error, privacy: .public)")
            }
        }
        try move(unfinished, onto: newest)
    }

    private func keepNewestAsPrevious() throws {
        try? disk.removeItem(at: nextPrevious)
        try disk.copyItem(at: newest, to: nextPrevious)
        try? disk.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: nextPrevious.path)
        try move(nextPrevious, onto: previous)
    }

    /// In one step, whatever was at `to`.
    private func move(_ from: URL, onto to: URL) throws {
        guard rename(from.path, to.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    // MARK: Reading

    /// The last game played: the newest save, or if that can't be opened the
    /// previous one. Nil if there is none. What can't be opened is moved aside.
    /// Throws only if such a file can be neither opened nor moved: then nothing
    /// may be written here, or it would be lost.
    func load() throws -> CyclerSave? {
        for file in [newest, previous] where disk.fileExists(atPath: file.path) {
            do { return try open(file) } catch {
                CyclerKeeper.log.error("can't open \(file.lastPathComponent, privacy: .public): \(error, privacy: .public)")
                guard (try? moveAside(file, as: "unreadable")) != nil else { throw Problem.unreadableInPlace }
            }
        }
        return nil
    }

    private func open(_ file: URL) throws -> CyclerSave {
        guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= Self.mostBytes else { throw Problem.tooBig }
        return try CyclerSave(data: Data(contentsOf: file))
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
        try disk.moveItem(at: file, to: to)
    }
}
