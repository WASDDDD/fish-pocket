import Foundation
import SwiftUI

/// Where the virtual screen's device lives, and how to reach it.
///
/// The screen is not rendered here — it is rendered on the host (`host/vscreen/`), which is an
/// Android with no phone in front of it: redroid on a Linux box, or a spare phone on a charger.
/// This app sends it taps and shows its picture; nothing about it occupies the iPhone's own
/// display, which is the whole point of calling it virtual.
struct VScreenHost: Codable, Equatable {
    /// `http://192.168.1.20:8787`, or an https address behind a proxy.
    var url: String
    /// The shared secret the host was started with (`VS_HOST_TOKEN`); empty means "no auth".
    var token: String

    static let none = VScreenHost(url: "", token: "")

    var address: URL? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let parsed = URL(string: trimmed), parsed.host != nil else { return nil }
        guard let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return parsed
    }

    var configured: Bool { address != nil }

    /// The address as the bar shows it: without a trailing slash, so paths append cleanly.
    var base: String {
        var text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }
}

/// The one host this app talks to, remembered across launches.
///
/// Kept in the app's defaults rather than the keychain: the token protects a throwaway Android,
/// not anything of the user's, and `BrowserPreviewSetting` sets the same precedent.
@MainActor
@Observable
final class VScreenSettings {
    static let shared = VScreenSettings()
    private static let key = "dsh.vscreen.host"

    var host: VScreenHost {
        didSet { save() }
    }

    private init() {
        host = Self.load()
    }

    private static func load() -> VScreenHost {
        guard let data = UserDefaults.standard.data(forKey: key),
              let host = try? JSONDecoder().decode(VScreenHost.self, from: data) else { return .none }
        return host
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(host) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }
}

/// The HTTP side of the virtual screen: three endpoints, JSON in and out.
///
/// Deliberately dumb — the host does the work (`adb`), this only carries the request. Errors come
/// back as the host's own sentence, because "the device is not attached" is more useful to the
/// model than a status code.
enum VScreenLink {
    static let timeout: TimeInterval = 20

    static func health(_ host: VScreenHost) async throws -> [String: Any] {
        guard let address = host.address else {
            throw VScreenError("the virtual screen has no host yet. Ask the user to set one under 虚拟屏 → 齿轮.")
        }
        // /health is the one endpoint that does not need the token, so "测试连接" can say whether
        // the address is right before the token is.
        return try await get(address, "/health", token: "")
    }

    static func op(_ host: VScreenHost, _ name: String, _ args: [String: Any]) async throws -> [String: Any] {
        guard let address = host.address else {
            throw VScreenError("the virtual screen has no host yet. Ask the user to set one under 虚拟屏 → 齿轮.")
        }
        var body = args
        body["op"] = name
        var request = URLRequest(url: url(address, "/op"))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !host.token.isEmpty { request.setValue(host.token, forHTTPHeaderField: "X-VScreen-Token") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request)
    }

    /// One picture of the device, in the shape the engine's attachment store wants.
    static func capture(_ host: VScreenHost) async throws -> [String: Any] {
        guard let address = host.address else {
            throw VScreenError("the virtual screen has no host yet. Ask the user to set one under 虚拟屏 → 齿轮.")
        }
        var request = URLRequest(url: url(address, "/screenshot"))
        request.timeoutInterval = timeout
        if !host.token.isEmpty { request.setValue(host.token, forHTTPHeaderField: "X-VScreen-Token") }
        let answer = try await send(request)
        guard let image = answer["image"] as? [String: Any], image["data"] is String else {
            throw VScreenError("the host answered without a picture")
        }
        return ["image": image]
    }

    /// The MJPEG the device is streaming, for the view to put in an `<img>`.
    static func stream(_ host: VScreenHost, fps: Int = 8, width: Int = 540) -> URL? {
        guard let address = host.address else { return nil }
        var parts = URLComponents(url: url(address, "/stream"), resolvingAgainstBaseURL: false)
        parts?.queryItems = [
            URLQueryItem(name: "fps", value: String(fps)),
            URLQueryItem(name: "width", value: String(width)),
            URLQueryItem(name: "token", value: host.token),
        ]
        return parts?.url
    }

    private static func url(_ address: URL, _ path: String) -> URL {
        var base = address.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        return URL(string: base + path) ?? address
    }

    private static func get(_ address: URL, _ path: String, token: String) async throws -> [String: Any] {
        var request = URLRequest(url: url(address, path))
        request.timeoutInterval = timeout
        if !token.isEmpty { request.setValue(token, forHTTPHeaderField: "X-VScreen-Token") }
        return try await send(request)
    }

    private static func send(_ request: URLRequest) async throws -> [String: Any] {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw VScreenError("could not reach the virtual screen's host: \(error.localizedDescription)")
        }
        let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status >= 400 || value["ok"] as? Bool == false {
            let message = value["error"] as? String ?? "the host answered \(status)"
            throw VScreenError(message)
        }
        return value
    }
}
