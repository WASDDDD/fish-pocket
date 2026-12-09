import Foundation

extension NameCheck {
    /// The app's own: asks the Fish Pocket service with this device's runtime key, in the mainland
    /// edition only. Kept in Application Support, not UserDefaults (writing it redraws every view).
    static let shared = NameCheck(file: URL.applicationSupportDirectory.appending(path: "name-checks.json")) { kind, name in
        guard Edition.isMainland, let base = FishPocketAPI.baseURL, let key = runtimeKey else { return .unavailable }
        do {
            let body: JSON = ["kind": .string(kind.rawValue), kind.isName ? "name" : "text": .string(name)]
            let path = kind.isName ? "v1/names/check" : "v1/texts/check"
            let reply = try await FishPocketHTTP(base: base).send("POST", path, body: body, bearer: key, timeout: 3)
            return reply["ok"].bool.map(Answer.usable) ?? .failed
        } catch {
            return .failed
        }
    }

    /// Debug builds take `-dshNameCheckKey <key>` in place of a signed-in account's, to try the check
    /// against a stand-in service on this Mac.
    private static var runtimeKey: String? {
        #if DEBUG
        if let key = UserDefaults.standard.string(forKey: "dshNameCheckKey") { return key }
        #endif
        return FishPocketAccount.storedRuntimeKey
    }
}
