import Foundation

/// What a run said about the screen it left behind.
struct VScreenHostScreen {
    var app: String?
    var activity: String?
    var width: Int?
    var height: Int?
    /// A URL on the host for the picture this run ended on, if it took one.
    var image: String?
    var elements: [[String: Any]]
}

/// A finished run: either everything the command asked for happened, or `code`/`next` say where it
/// stopped and what to do instead.
struct VScreenAnswer {
    var ok: Bool
    var code: String?
    var next: String?
    var text: String
    var notes: [String]
    var screen: VScreenHostScreen?
}

/// The host's HTTP API, version 2: `POST /v2/run`, `GET /v2/shot/<name>`, `GET /v2/ping`,
/// `POST /v2/pair/exchange`.
///
/// One sentence of protocol per call, and no state kept here: the host decides everything.
enum VScreenLink {
    /// A run can wait on the screen ("wait until 到货 appears"), so it gets longer than a fetch.
    static let runTimeout: TimeInterval = 120
    static let shortTimeout: TimeInterval = 8

    static func ping(_ host: VScreenHost) async throws -> [String: Any] {
        let request = try make(host, path: "/v2/ping", method: "GET", body: nil, timeout: shortTimeout)
        let (data, _) = try await send(request)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    static func run(_ host: VScreenHost, _ cmd: String, _ session: String) async throws -> VScreenAnswer {
        let body: [String: Any] = [
            "cmd": cmd,
            "session": session,
            "request_id": UUID().uuidString.lowercased(),
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        let request = try make(host, path: "/v2/run", method: "POST", body: data, timeout: runTimeout)
        let (answer, _) = try await send(request)
        guard let value = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any] else {
            throw VScreenError("the host answered with something that is not JSON")
        }
        let ok = value["ok"] as? Bool ?? false
        let code = value["code"] as? String
        let next = value["next"] as? String
        let text = value["text"] as? String ?? ""
        let notes = notes(of: value)
        // A run that stopped on purpose is still a normal answer: `ok` false, plus the code and the
        // host's advice. The picture it stopped on is the most useful part, so it is not thrown away.
        return VScreenAnswer(ok: ok, code: code, next: next, text: text, notes: notes,
                             screen: screen(of: value["screen"]))
    }

    /// The picture behind `screen.image`. The host hands out loopback URLs, so a remote client
    /// re-points them at the address it actually reached the host on.
    static func shot(_ host: VScreenHost, _ address: String) async throws -> (Data, String) {
        guard let remote = URL(string: address) else {
            throw VScreenError("the host named a picture that is not a URL: \(address)")
        }
        let path = remote.path.isEmpty ? "/v2/shot" : remote.path
        let query = remote.query.map { "?" + $0 } ?? ""
        let request = try make(host, path: path + query, method: "GET", body: nil, timeout: shortTimeout)
        let (data, response) = try await send(request)
        let type = response.value(forHTTPHeaderField: "Content-Type") ?? "image/jpeg"
        return (data, type)
    }

    /// A one-time code (`avc_…`) from the host's "其它设备" page becomes a token (`avs_…`).
    static func exchange(_ host: VScreenHost, _ code: String) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["code": code])
        let request = try make(host, path: "/v2/pair/exchange", method: "POST", body: body, timeout: shortTimeout)
        let (data, _) = try await send(request)
        guard let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let token = value["token"] as? String, !token.isEmpty
        else { throw VScreenError("the host did not swap that code for a token") }
        return token
    }

    private static func make(_ host: VScreenHost, path: String, method: String,
                             body: Data?, timeout: TimeInterval) throws -> URLRequest {
        guard let base = host.base else {
            throw VScreenError("the virtual screen has no host yet. Point it at one in the settings behind the gear.")
        }
        guard let url = URL(string: base.absoluteString + path) else {
            throw VScreenError("could not build \(base.absoluteString + path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("dsh-ios", forHTTPHeaderField: "User-Agent")
        let signed = VScreenSignature.headers(token: host.token, signed: host.needsSignature,
                                             method: method, path: path, body: body ?? Data())
        for (name, value) in signed {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    private static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw VScreenError("the host did not answer over HTTP")
            }
            guard (200..<300).contains(http.statusCode) else {
                let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let code = said?["code"] as? String ?? "HTTP_\(http.statusCode)"
                let text = said?["error"] as? String ?? said?["text"] as? String
                throw VScreenError(text ?? "the host answered \(http.statusCode) (\(code))")
            }
            return (data, http)
        } catch let error as URLError {
            throw VScreenError("cannot reach the virtual screen's host: \(error.localizedDescription)")
        }
    }

    private static func notes(of value: [String: Any]) -> [String] {
        (value["notes"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
    }

    private static func screen(of value: Any?) -> VScreenHostScreen? {
        guard let value = value as? [String: Any] else { return nil }
        return VScreenHostScreen(
            app: value["app"] as? String,
            activity: value["activity"] as? String,
            width: (value["width"] as? NSNumber)?.intValue,
            height: (value["height"] as? NSNumber)?.intValue,
            image: value["image"] as? String,
            elements: value["elements"] as? [[String: Any]] ?? []
        )
    }
}
