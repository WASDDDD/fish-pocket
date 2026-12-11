import SwiftUI

/// The virtual screen's provider: what `vscreen` in the shell reaches, by way of
/// `DshVScreenBridge.h`.
///
/// Nothing on this phone is drawn here. The screen belongs to an Android host running
/// Agent-VScreen, so this type is one translation: an action and its arguments become that host's
/// command line (`VScreenActions.command`), the run comes back with a picture and the elements it
/// saw, and the picture is handed to the attachment store on the way out.
@objc(DshVScreenAgent)
final class VScreenAgent: NSObject {
    @objc static let shared = VScreenAgent()
    private override init() { super.init() }

    /// Registered at launch, next to the browser's provider (`NodeEngine.swift`), before the
    /// engine starts looking for capabilities.
    @objc static func install() { DshVScreenSetProvider(shared) }

    /// Which conversation's screen the workbench is watching.
    @MainActor static let screens = VScreenStore()

    @MainActor
    static func perform(_ op: String, _ args: [String: Any]) async throws -> [String: Any] {
        let session = args["session"] as? String ?? ""
        guard !session.isEmpty else {
            throw VScreenError("vscreen needs 'session': which conversation's screen to use")
        }
        try VScreenCatalog.check(op, args)
        let host = VScreenSettings.shared.host
        guard host.configured else {
            throw VScreenError("the virtual screen has no host yet: an Android phone running Agent-VScreen. "
                               + "Open Workbench → 虚拟屏 → the gear, and give it the host's address.")
        }
        let command = VScreenActions.command(op, args)
        let answer = try await VScreenLink.run(host, command, session)
        return await reported(answer, host: host)
    }

    /// The workbench page's own refresh: the same call the model makes, minus the session check.
    @MainActor
    static func look(_ session: String) async throws -> (answer: VScreenAnswer, picture: Data?, type: String?) {
        let host = VScreenSettings.shared.host
        guard host.configured else {
            throw VScreenError("还没有设置宿主：点齿轮填上那台跑着 Agent-VScreen 的安卓手机的地址。")
        }
        let answer = try await VScreenLink.run(host, "look", session)
        guard let image = answer.screen?.image else { return (answer, nil, nil) }
        let (data, type) = try await VScreenLink.shot(host, image)
        return (answer, data, type)
    }

    /// What the model reads: the host's words, the elements on the screen, and the picture.
    @MainActor
    private static func reported(_ answer: VScreenAnswer, host: VScreenHost) async -> [String: Any] {
        var out: [String: Any] = [
            "ok": answer.ok,
            "text": answer.text,
        ]
        if let code = answer.code { out["code"] = code }
        if let next = answer.next { out["next"] = next }
        if !answer.notes.isEmpty { out["notes"] = answer.notes }
        guard let screen = answer.screen else { return out }
        if let app = screen.app { out["app"] = app }
        if let width = screen.width, let height = screen.height {
            out["size"] = ["width": width, "height": height]
        }
        if !screen.elements.isEmpty { out["elements"] = elements(screen.elements) }
        if let image = screen.image, let (data, type) = try? await VScreenLink.shot(host, image) {
            out["image"] = ["data": data.base64EncodedString(), "mediaType": type]
        }
        return out
    }

    /// A screen can hold hundreds of nodes; the model needs the ones it can act on, not the tree.
    @MainActor
    private static func elements(_ nodes: [[String: Any]]) -> [[String: Any]] {
        nodes.prefix(40).compactMap { node -> [String: Any]? in
            guard let n = (node["n"] as? NSNumber)?.intValue else { return nil }
            var out: [String: Any] = ["n": n]
            if let text = node["text"] as? String, !text.isEmpty { out["text"] = text }
            if let desc = node["desc"] as? String, !desc.isEmpty { out["desc"] = desc }
            if let x = (node["x"] as? NSNumber)?.intValue { out["x"] = x }
            if let y = (node["y"] as? NSNumber)?.intValue { out["y"] = y }
            if let clickable = node["clickable"] as? Bool { out["clickable"] = clickable }
            return out
        }
    }
}

extension VScreenAgent: DshVScreenProviding {
    func catalog() -> [String: Any] { VScreenCatalog.dictionary }

    func performOperation(_ op: String, arguments args: [String: Any],
                          completion done: @escaping ([String: Any]?, String?) -> Void) {
        Task { @MainActor in
            do {
                done(try await VScreenAgent.perform(op, args), nil)
            } catch let error as VScreenError {
                done(nil, error.message)
            } catch {
                done(nil, error.localizedDescription)
            }
        }
    }
}

/// Which conversation's screen the workbench is looking at. The screen itself is remote, so there
/// is nothing to keep alive here — only the note of who is watching, so the page and the tool agree
/// on the session.
@MainActor
@Observable
final class VScreenStore {
    private(set) var watched: String?

    func watch(_ session: String?) {
        watched = session
    }
}
