import CryptoKit
import Foundation

/// Whether a name for a group chat or a Bot can be used, as the Fish Pocket service says
/// (`POST /v1/names/check` with `{kind, name}`, answered `200 {ok}`). Only the mainland edition asks.
///
/// Only a plain `{ok: false}` stops a name. Anything else lets it through: no Fish Pocket account,
/// a service that does not know the call, an error, no answer within a few seconds. Nobody is held
/// up by it.
///
/// Answers are kept on this device, by a hash of the kind and the name, so a name is asked about
/// once. After a call that failed, saving or in passing, the checks made in passing
/// (`groupsToRename`) wait a while before asking again; a name the user is saving is always asked
/// about.
actor NameCheck {
    enum Kind: String, Sendable { case group, bot }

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

    /// Before saving a name the user typed: false only when the service said it cannot be used.
    func usable(_ name: String, kind: Kind) async -> Bool {
        let name = Self.clean(name)
        guard !name.isEmpty else { return true }
        let key = Self.key(name, kind: kind)
        if let known = known[key] { return known }
        switch await ask(kind, name) {
        case .usable(let usable):
            remember(key, usable)
            return usable
        case .unavailable:
            return true
        case .failed:
            quietUntil = now().addingTimeInterval(Self.pause)
            return true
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
