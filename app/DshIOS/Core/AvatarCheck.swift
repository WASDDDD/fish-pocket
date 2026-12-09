import CryptoKit
import Foundation

/// Whether a photo can be a Bot's or a group's picture, as the Fish Pocket service says
/// (`POST /v1/avatars/check` with `{kind, image}`, answered `200 {ok}`). Only the mainland edition
/// asks, once the user is signed in (`FishPocketGate`).
///
/// Only a plain `{ok: false}` stops a photo. Anything else lets it through: a service that does not
/// know the call, an error, no answer within a few seconds.
///
/// Answers are kept on this device, by a hash of the kind and the picture, so a photo is asked
/// about once.
actor AvatarCheck {
    enum Kind: String, Sendable { case bot, group }

    typealias Ask = @Sendable (Kind, String) async -> NameCheck.Answer

    private let ask: Ask
    private let file: URL?
    private var known: [String: Bool]

    init(file: URL?, ask: @escaping Ask) {
        self.ask = ask
        self.file = file
        let stored = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        known = stored?.known ?? [:]
    }

    /// Before saving a picture (`data:` URL, as the Bot keeps it): false only when the service said
    /// it cannot be used.
    func usable(_ picture: String, kind: Kind) async -> Bool {
        guard !picture.isEmpty else { return true }
        let key = Self.key(picture, kind: kind)
        if let known = known[key] { return known }
        guard case .usable(let usable) = await ask(kind, picture) else { return true }
        remember(key, usable)
        return usable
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

    /// The picture is not kept, only this.
    static func key(_ picture: String, kind: Kind) -> String {
        SHA256.hash(data: Data("\(kind.rawValue)\n\(picture)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
