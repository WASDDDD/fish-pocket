import CryptoKit
import Foundation

/// The signed-request variant of the API, for hosts reached over a private network that is not
/// Tailscale's: no token on the wire, only a digest of it and a signature over the request.
///
/// `K = sha256hex(令牌的密钥部分)`, and the signature covers the time, a nonce, the method, the path
/// with its query, and the body — so a captured request cannot be replayed or edited.
enum VScreenSignature {
    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The token's secret half: `avs_<id>_<secret>` signs with `<secret>` and names itself with
    /// `<id>`; anything else is the main token, which signs with itself and travels as `main`.
    static func parts(of token: String) -> (id: String, secret: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("avs_") else { return ("main", trimmed) }
        let rest = String(trimmed.dropFirst(4))
        guard let cut = rest.lastIndex(of: "_") else { return ("main", trimmed) }
        let id = String(rest[rest.startIndex..<cut])
        let secret = String(rest[rest.index(after: cut)...])
        guard !id.isEmpty, !secret.isEmpty else { return ("main", trimmed) }
        return (id, secret)
    }

    static func key(_ token: String) -> String {
        digest(parts(of: token).secret)
    }

    static func headers(token raw: String, signed: Bool, method: String, path: String, body: Data,
                        time: Int = Int(Date().timeIntervalSince1970),
                        nonce: String = UUID().uuidString.replacingOccurrences(of: "-", with: "")) -> [String: String] {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return [:] }
        guard signed else { return ["Authorization": "Bearer " + token] }
        let (id, _) = parts(of: token)
        let k = key(token)
        let bodyDigest = digest(String(decoding: body, as: UTF8.self))
        let sign = digest([k, "\(time)", nonce, method.uppercased(), path, bodyDigest, k].joined(separator: "\n"))
        return [
            "X-VScreen-Key": id,
            "X-VScreen-Time": "\(time)",
            "X-VScreen-Nonce": nonce,
            "X-VScreen-Sign": sign,
        ]
    }
}
