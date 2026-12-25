import Foundation
import SlingCore

/// A game written down, to go on with later: everything the rules need to go on
/// bit for bit (the world, the rules' state, what was asked for and not yet
/// done), and the little of the app's own that would be missed.
///
/// ## The promise
/// A save made by any build opens in every later one. So the file says which
/// version of the format it is in, each version is a set of types of its own
/// that is never changed once it has shipped (`SaveV1` to `SaveV4`), and
/// fixtures/cycler/saves/ holds saves of every version that a test opens. What
/// is saved changes by adding a version: a new set of types, `version` one
/// higher, and a way from the one before to it (`SaveV3.upgraded`).
///
/// ## The file
/// One line, `cycler-save <version> <checksum>`, then JSON. The checksum
/// (FNV-1a, 64 bits, in hex) is of the JSON's bytes. Every number that isn't
/// whole is the sixteen hex digits of its bit pattern, so it comes back exactly.
/// This line and what its checksum is of stay the same in every version: by them an
/// older build tells a newer build's save, which it leaves alone, from a damaged one.
/// A field that the version doesn't have is an error, not ignored: it would be
/// lost at the next save.
public struct CyclerSave: Sendable {
    /// The version this build writes.
    public static let version = 4

    /// A camera, in the frame of a body.
    public struct View: Equatable, Sendable {
        public var frame: BodyID
        public var center: Vec2
        /// Points per world unit.
        public var scale: Double

        public init(frame: BodyID, center: Vec2, scale: Double) {
            self.frame = frame
            self.center = center
            self.scale = scale
        }

        /// (Further off than this there is nothing to see.)
        var isSound: Bool { abs(center.x) <= 1e5 && abs(center.y) <= 1e5 && scale.isFinite && scale > 0 }
    }

    /// What the app keeps beside the game. No rule reads it.
    public struct Table: Equatable, Sendable {
        /// The view the player last chose in the star's frame; nil: none yet.
        public var home: View?
        /// And the one chosen since, following a body.
        public var followed: View?
        /// The seed Tide flings next, if one was chosen.
        public var chosen: SeedKind?
        /// A light probe is wanted where a heavy one is due.
        public var prefersLight: Bool

        public init(home: View? = nil, followed: View? = nil, chosen: SeedKind? = nil, prefersLight: Bool = false) {
            self.home = home
            self.followed = followed
            self.chosen = chosen
            self.prefersLight = prefersLight
        }
    }

    public var session: CyclerSession
    public var table: Table

    public init(session: CyclerSession, table: Table = Table()) {
        self.session = session
        self.table = table
    }

    // MARK: To and from a file's bytes

    private static let magic = "cycler-save"

    private static func header(version: Int, body: some Sequence<UInt8>) -> String {
        "\(magic) \(version) \(SaveBits.hex(checksum(body)))\n"
    }

    public func encoded() throws -> Data {
        let body = try SaveV4(self).json()
        return Data(Self.header(version: Self.version, body: body).utf8) + body
    }

    /// Whatever is in `data`, this gives a game that can be played on, or throws.
    public init(data: Data) throws(CyclerSaveError) {
        // (a header is some forty bytes: no need to look for its end in a file that has none)
        guard let end = data.prefix(80).firstIndex(of: UInt8(ascii: "\n")),
              let line = String(data: data[data.startIndex...end], encoding: .utf8)
        else { throw .notASave }
        let words = line.dropLast().split(separator: " ")
        guard words.count == 3, words[0] == Self.magic, let version = Int(words[1]), version > 0 else { throw .notASave }
        let body = Data(data[(end + 1)...])
        guard line == Self.header(version: version, body: body) else { throw .damaged }
        switch version {
        case 1: self = try SaveV1.read(body).upgraded.upgraded.upgraded().save()
        case 2: self = try SaveV2.read(body).upgraded.upgraded().save()
        case 3: self = try SaveV3.read(body).upgraded().save()
        case 4: self = try SaveV4.read(body).save()
        default: throw .newer(version: version)
        }
    }

    /// FNV-1a, 64 bits. Any one byte changed changes it.
    static func checksum(_ bytes: some Sequence<UInt8>) -> UInt64 {
        bytes.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}

/// What the JSON of one version says, as types of its own.
protocol SaveForm: Codable {
    static var version: Int { get }
}

extension SaveForm {
    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func read(_ body: Data) throws(CyclerSaveError) -> Self {
        do {
            let form = try JSONDecoder().decode(Self.self, from: body)
            // Is all of it there again? Compared as values, not as text, which is the library's affair.
            let was = try JSONSerialization.jsonObject(with: body) as? NSDictionary
            let now = try JSONSerialization.jsonObject(with: form.json()) as? NSDictionary
            guard let was, was == now else { throw CyclerSaveError.invalid("there is something in it that version \(version) doesn't have") }
            return form
        } catch let error as CyclerSaveError {
            throw error
        } catch {
            throw .invalid("\(error)")
        }
    }
}

/// Why a save can't be opened.
public enum CyclerSaveError: Error, Equatable, Sendable {
    /// It doesn't begin as one does.
    case notASave
    /// Its bytes aren't those that were written.
    case damaged
    /// A later build wrote it.
    case newer(version: Int)
    /// It is whole, but what it says is not a game: what is wrong.
    case invalid(String)
}

/// A `Double` as its bit pattern, in sixteen hex digits. (Decimal text would do
/// for most numbers, but not say so for infinity or -0, and what it promises is a library's to change.)
struct SaveBits: Codable, Equatable {
    var value: Double

    init(_ value: Double) { self.value = value }

    static func hex(_ bits: UInt64) -> String {
        let digits = String(bits, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer(), text = try box.decode(String.self)
        guard text.utf8.count == 16, let bits = UInt64(text, radix: 16) else {
            throw DecodingError.dataCorruptedError(in: box, debugDescription: "not sixteen hex digits")
        }
        value = Double(bitPattern: bits)
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(Self.hex(value.bitPattern))
    }
}
