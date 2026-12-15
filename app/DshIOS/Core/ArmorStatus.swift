import Foundation

/// What `engine/plugins/armor` leaves behind after deciding whether to install the kernel
/// (`armor-status.json` in the shared directory).
///
/// The settings page reads it so "is armor on" has an answer that does not depend on how a
/// model happened to reply: the plugin writes this card at install time, before any turn runs.
struct ArmorStatus: Decodable, Equatable {
    /// The build-time receipt for the engine half (`purge-bake.json` in the bundle).
    struct Bake: Decodable, Equatable {
        var version: String?
        var hits: Int?
        var minimum: Int?
    }

    var at: String?
    var on: Bool?
    var installed: Bool?
    var retry: Bool?
    var kernel: String?
    var version: String?
    var ownText: Bool?
    var chars: Int?
    var bake: Bake?
    var error: String?

    /// nil when the file is absent or unreadable — the engine has not started since it was written.
    static func decode(_ data: Data?) -> ArmorStatus? {
        guard let data, !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(ArmorStatus.self, from: data)
    }
}
