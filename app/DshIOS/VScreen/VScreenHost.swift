import Foundation
import Observation
import Security

/// Where the screen actually is: an Android phone running Agent-VScreen, which owns the hidden
/// display, the apps on it, and the taps into it.
///
/// This app is only the client. Everything the screen can do travels over that host's HTTP API —
/// `POST /v2/run` for commands, `GET /v2/shot/<name>` for pictures — so the address and the token
/// are the whole configuration.
struct VScreenHost: Codable, Equatable {
    var url: String = ""
    var token: String = ""

    static let none = VScreenHost()

    /// The address with a scheme and no trailing slash, or nil when it is not one.
    var base: URL? {
        var text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let parsed = URL(string: text), let scheme = parsed.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = parsed.host, !host.isEmpty
        else { return nil }
        return parsed
    }

    var configured: Bool { base != nil }

    /// What the settings page shows back: `192.168.1.20:18765`, without the scheme.
    var shown: String {
        guard let base, let host = base.host else { return url }
        let port = base.port.map { ":\($0)" } ?? ""
        return host + port
    }

    /// Requests to the loopback and to Tailscale's own range are already encrypted and
    /// authenticated by the transport, so those use the token alone; anything else has to sign.
    var needsSignature: Bool {
        guard let host = base?.host else { return true }
        if host == "localhost" || host == "127.0.0.1" || host == "::1" { return false }
        return !host.hasPrefix("100.")
    }
}

/// The settings of this app: one host, one token, kept where a token belongs.
@MainActor
@Observable
final class VScreenSettings {
    static let shared = VScreenSettings()

    private static let address = "dsh.vscreen.host"

    var host: VScreenHost {
        didSet { save() }
    }

    private init() {
        host = VScreenHost(url: UserDefaults.standard.string(forKey: Self.address) ?? "",
                           token: VScreenKeychain.token ?? "")
    }

    private func save() {
        UserDefaults.standard.set(host.url, forKey: Self.address)
        VScreenKeychain.token = host.token
    }
}

/// The token in the keychain, under this app's own service: not in UserDefaults, not in a log,
/// not in a backup of the preferences file.
enum VScreenKeychain {
    private static let service = "dsh.vscreen"
    private static let account = "token"

    static var token: String? {
        get {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
                  let data = item as? Data, let text = String(data: data, encoding: .utf8)
            else { return nil }
            return text
        }
        set {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            SecItemDelete(query as CFDictionary)
            let text = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty, let data = text.data(using: .utf8) else { return }
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
