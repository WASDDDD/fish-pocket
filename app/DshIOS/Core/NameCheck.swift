import CryptoKit
import Foundation

/// Whether a text for a group or a Bot can be used, as the Fish Pocket service says: a name
/// (`POST /v1/names/check` with `{kind, name}`), or another text the user writes for one, its role,
/// instructions, first brief or a group's notice (`POST /v1/texts/check` with `{kind, text}`), both
/// answered `200 {ok}`. Only the mainland edition asks.
///
/// Only a plain `{ok: false}` stops a text. Anything else lets it through: no Fish Pocket account,
/// a service that does not know the call, an error, no answer within a few seconds. Nobody is held
/// up by it.
///
/// A text being saved is asked about every time: the service keeps its verdicts, so asking again
/// costs it nothing, and a review switched on or a rule changed there holds at once. The answers
/// are also kept on this device, by a hash of the kind and the text, for the checks made in passing
/// (`groupsToRename`, which ask about a name once) and for a save when the service cannot be
/// asked. After a call that failed, saving or in passing, the checks made in passing wait a while
/// before asking again.
actor NameCheck {
    enum Kind: String, Sendable {
        /// Names.
        case group, bot
        /// The other texts: a Bot's role, its instructions, the brief a new Bot starts from, a group's notice.
        case botRole = "bot_role", botInstructions = "bot_instructions", botBrief = "bot_brief", groupNotice = "group_notice"

        var isName: Bool { self == .group || self == .bot }
    }

    /// What asking the service came to.
    enum Answer: Sendable, Equatable {
        /// The service answered: whether the name can be used.
        case usable(Bool)
        /// Nothing to ask: no account here, or not this edition.
        case unavailable
        /// The call failed or answered something else.
        case failed
    }

    typealias Ask = @Sendable (Kind, String) async -> Answer

    /// How long the checks in passing wait after a call that failed.
    static let pause: TimeInterval = 30 * 60

    private let ask: Ask
    private let file: URL?
    private let now: @Sendable () -> Date
    private var known: [String: Bool]
    private var quietUntil: Date?

    init(file: URL?, now: @escaping @Sendable () -> Date = { Date() }, ask: @escaping Ask) {
        self.ask = ask
        self.file = file
        self.now = now
        let stored = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        known = stored?.known ?? [:]
    }

    /// Before saving a text the user typed: false only when the service says it cannot be used, or
    /// cannot be asked now and said so before.
    func usable(_ name: String, kind: Kind) async -> Bool {
        let name = Self.clean(name)
        guard !name.isEmpty else { return true }
        let key = Self.key(name, kind: kind)
        switch await ask(kind, name) {
        case .usable(let usable):
            remember(key, usable)
            return usable
        case .unavailable:
            return known[key] ?? true
        case .failed:
            quietUntil = now().addingTimeInterval(Self.pause)
            return known[key] ?? true
        }
    }

    /// Before saving several texts together: the kinds the service turns down, asked about at once.
    func refused(_ texts: [(kind: Kind, text: String)]) async -> Set<Kind> {
        await withTaskGroup(of: Kind?.self) { group in
            for item in texts {
                group.addTask { await self.usable(item.text, kind: item.kind) ? nil : item.kind }
            }
            var refused: Set<Kind> = []
            for await kind in group { if let kind { refused.insert(kind) } }
            return refused
        }
    }

    /// In passing: what is known about a name, asking once if nothing is. nil: not known, and
    /// not asked this time.
    func verdict(_ name: String, kind: Kind) async -> Bool? {
        let name = Self.clean(name)
        guard !name.isEmpty else { return true }
        let key = Self.key(name, kind: kind)
        if let known = known[key] { return known }
        if let quietUntil, now() < quietUntil { return nil }
        switch await ask(kind, name) {
        case .usable(let usable):
            remember(key, usable)
            return usable
        case .unavailable:
            return nil
        case .failed:
            quietUntil = now().addingTimeInterval(Self.pause)
            return nil
        }
    }

    /// The groups with a name of their own that cannot be used: they are to be named after their
    /// members again. Groups named after their members are not asked about.
    func groupsToRename(_ groups: [(id: String, name: String, named: Bool)]) async -> [String] {
        var rename: [String] = []
        for group in groups where group.named {
            if await verdict(group.name, kind: .group) == false { rename.append(group.id) }
        }
        return rename
    }

    // MARK: Kept on this device

    private struct Stored: Codable {
        var known: [String: Bool]
    }

    private func remember(_ key: String, _ usable: Bool) {
        known[key] = usable
        guard let file, let data = try? JSONEncoder().encode(Stored(known: known)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    static func clean(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The name is not kept, only this.
    static func key(_ name: String, kind: Kind) -> String {
        SHA256.hash(data: Data("\(kind.rawValue)\n\(name)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
