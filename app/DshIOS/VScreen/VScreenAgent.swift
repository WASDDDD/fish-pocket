import SwiftUI

/// The virtual screen's provider: what `vscreen` in the shell reaches, by way of
/// `DshVScreenBridge.h`.
///
/// Two screens answer to the name. By default it is a phone-sized web view inside this app
/// (`VScreenScreen`) — an open page the agent reads, taps, types into and photographs, which the
/// user watches and can touch under Workbench → 虚拟屏. If the user has pointed it at a phone
/// running Agent-VScreen, the same name means that other phone's real screen instead: the action
/// becomes a line of the host's command language (`VScreenActions.command`) and the answer comes
/// back with a picture and the elements it saw.
@objc(DshVScreenAgent)
final class VScreenAgent: NSObject {
    @objc static let shared = VScreenAgent()
    private override init() { super.init() }

    /// Registered at launch, next to the browser's provider (`NodeEngine.swift`), before the
    /// engine starts looking for capabilities.
    @objc static func install() { DshVScreenSetProvider(shared) }

    /// The conversations' screens, and which one the workbench is watching.
    @MainActor static let screens = VScreenStore()

    @MainActor
    static func perform(_ op: String, _ args: [String: Any]) async throws -> [String: Any] {
        let session = args["session"] as? String ?? ""
        guard !session.isEmpty else {
            throw VScreenError("vscreen needs 'session': which conversation's screen to use")
        }
        try VScreenCatalog.check(op, args)
        if VScreenActions.isHost(op) { return try await performHost(op, args, session: session) }
        return try await performWeb(op, args, session: session)
    }

    // MARK: - The screen on this phone

    @MainActor
    private static func performWeb(_ op: String, _ args: [String: Any], session: String) async throws -> [String: Any] {
        let screen = screens.screen(for: session)
        switch op {
        case "open":
            return try await screen.open(args["url"] as? String ?? "", app: args["app"] as? String)
        case "read":
            return try await screen.read()
        case "tap":
            return try await screen.tap(index: whole(args["index"]), x: whole(args["x"]), y: whole(args["y"]))
        case "type":
            return try await screen.type(text: args["text"] as? String ?? "", index: whole(args["index"]))
        case "scroll":
            let pages = (args["pages"] as? NSNumber)?.doubleValue ?? 1
            return try await screen.scroll(way: args["way"] as? String ?? "down", pages: pages)
        case "keys":
            return try await screen.key(args["key"] as? String ?? "")
        case "back":
            return try await screen.back()
        case "home":
            return try await screen.home()
        case "screenshot":
            return try await screen.screenshot()
        default:
            throw VScreenError("vscreen has no implementation for '\(op)' in this build")
        }
    }

    // MARK: - The screen on another phone (Agent-VScreen)

    @MainActor
    private static func performHost(_ op: String, _ args: [String: Any], session: String) async throws -> [String: Any] {
        let host = VScreenSettings.shared.host
        guard host.configured else {
            throw VScreenError("this is the other-phone mode, and it has no host yet: an Android phone running "
                               + "Agent-VScreen. Open Workbench → 虚拟屏 → the gear, and give it the host's address — "
                               + "or use the screen on this phone, which needs nothing.")
        }
        let command = VScreenActions.command(op, args)
        let answer = try await VScreenLink.run(host, command, session)
        return await reported(answer, host: host)
    }

    /// The workbench page's own refresh, for the other-phone mode.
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

    /// What the model reads from the other phone: the host's words, the elements, and the picture.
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

    /// A whole number from an argument, or nothing: `true` is not one, and neither is 1.5.
    private static func whole(_ value: Any?) -> Int? {
        guard let value, !(value is Bool), let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        guard double == double.rounded() else { return nil }
        return number.intValue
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

/// Which conversation's screen the workbench is looking at, and the screens themselves — one per
/// conversation, kept a few at a time so the app does not hold every page the agent ever opened.
@MainActor
@Observable
final class VScreenStore {
    private(set) var screens: [String: VScreenScreen] = [:]
    private(set) var watched: String?

    /// How many screens keep their pages; the oldest not being watched is let go past this.
    private static let limit = 3

    func screen(for session: String) -> VScreenScreen {
        if let screen = screens[session] { return screen }
        let screen = VScreenScreen()
        screens[session] = screen
        screen.attach()
        evict(keeping: session)
        return screen
    }

    func existing(_ session: String) -> VScreenScreen? { screens[session] }

    func watch(_ session: String?) {
        watched = session
        if let session, let screen = screens[session] { screen.attach() }
    }

    func remove(_ session: String) {
        screens.removeValue(forKey: session)?.close()
    }

    private func evict(keeping session: String) {
        guard screens.count > Self.limit else { return }
        let keep = Set([session, watched].compactMap { $0 })
        for key in Array(screens.keys) where !keep.contains(key) {
            screens.removeValue(forKey: key)?.close()
            if screens.count <= Self.limit { return }
        }
    }
}
