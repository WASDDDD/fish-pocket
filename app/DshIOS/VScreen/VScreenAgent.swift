import SwiftUI

/// The virtual screen's provider: what `vscreen` in the shell reaches, by way of
/// `DshVScreenBridge.h`.
///
/// The screens belong here rather than to a view, for the same reason the browser's pages belong
/// to its model: the agent has to be able to draw on a screen the user has not opened yet, and a
/// screen has to keep its content while the user is somewhere else in the app.
@objc(DshVScreenAgent)
final class VScreenAgent: NSObject {
    @objc static let shared = VScreenAgent()
    private override init() { super.init() }

    /// Registered at launch, next to the browser's provider (`NodeEngine.swift`), before the
    /// engine starts looking for capabilities.
    @objc static func install() { DshVScreenSetProvider(shared) }

    /// The screens of this app, by conversation; the workbench shows the one its conversation
    /// owns.
    @MainActor static let screens = VScreenStore()

    @MainActor
    private static func perform(_ op: String, _ args: [String: Any]) async throws -> [String: Any] {
        let session = args["session"] as? String ?? ""
        guard !session.isEmpty else {
            throw VScreenError("vscreen needs 'session': which conversation's screen to draw on")
        }
        try VScreenCatalog.check(op, args)
        // A device's screen is drawn somewhere else, so no page here: routing first also keeps the
        // canvas store from growing an empty WKWebView for a conversation that only ever tapped.
        if VScreenDeviceCatalog.has(op) {
            return try await performDevice(op, args)
        }
        let page = screens.page(for: session)
        switch op {
        case "show":
            var size: CGSize?
            if let width = whole(args["width"]), let height = whole(args["height"]), width > 0, height > 0 {
                size = CGSize(width: Double(width), height: Double(height))
            }
            return try await page.show(html: args["html"] as? String ?? "",
                                       size: size,
                                       background: args["background"] as? String ?? "#FFFFFF")
        case "read":
            return try await page.read(selector: args["selector"] as? String)
        case "inspect":
            return try await page.inspect(selector: args["selector"] as? String ?? "",
                                          styles: args["styles"] as? [String] ?? [])
        case "click":
            return try await page.click(x: whole(args["x"]),
                                        y: whole(args["y"]),
                                        selector: args["selector"] as? String)
        case "type":
            return try await page.type(text: args["text"] as? String ?? "",
                                       selector: args["selector"] as? String,
                                       enter: args["enter"] as? Bool ?? false,
                                       replace: args["replace"] as? Bool ?? false)
        case "eval":
            return try await page.eval(script: args["script"] as? String ?? "",
                                       argument: args["argument"])
        case "screenshot":
            return try await page.screenshot(fullPage: args["fullPage"] as? Bool ?? false)
        case "clear":
            return try await page.clear()
        default:
            // The catalog is what the dispatcher reads, so this is only reached by a build that
            // grew an action here and forgot the page.
            throw VScreenError("vscreen has no implementation for '\(op)' in this build")
        }
    }

    /// The half of the screen that is a real Android elsewhere: an HTTP call to the host, which
    /// turns it into `adb`. Everything the device answers is passed back as it came, so the model
    /// sees the host's own words when something is wrong.
    @MainActor
    private static func performDevice(_ op: String, _ args: [String: Any]) async throws -> [String: Any] {
        let stored = VScreenSettings.shared.host

        if op == "connect" {
            let candidate = VScreenHost(url: args["url"] as? String ?? stored.url,
                                        token: args["token"] as? String ?? stored.token)
            guard candidate.configured else {
                throw VScreenError("vscreen connect needs a host: vscreen connect --url http://192.168.1.20:8787 --token <token>")
            }
            let answer = try await VScreenLink.health(candidate)
            VScreenSettings.shared.host = candidate
            return answer
        }

        guard stored.configured else {
            throw VScreenError("the virtual screen has no host yet. Ask the user to fill it in under 虚拟屏 → 齿轮, "
                             + "or call vscreen connect with a `url`.")
        }

        switch op {
        case "state":
            return try await VScreenLink.op(stored, "state", [:])
        case "tap":
            guard let x = whole(args["x"]), let y = whole(args["y"]) else {
                throw VScreenError("vscreen tap needs `x` and `y`, in the device's pixels")
            }
            return try await VScreenLink.op(stored, "tap", ["x": x, "y": y])
        case "swipe":
            guard let x = whole(args["x"]), let y = whole(args["y"]),
                  let x2 = whole(args["x2"]), let y2 = whole(args["y2"]) else {
                throw VScreenError("vscreen swipe needs `x`, `y`, `x2` and `y2`, in the device's pixels")
            }
            var body: [String: Any] = ["x": x, "y": y, "x2": x2, "y2": y2]
            if let duration = whole(args["duration"]) { body["duration"] = duration }
            return try await VScreenLink.op(stored, "swipe", body)
        case "text":
            return try await VScreenLink.op(stored, "text", ["text": args["text"] as? String ?? ""])
        case "key":
            return try await VScreenLink.op(stored, "key", ["key": args["key"] as? String ?? ""])
        case "launch":
            var body: [String: Any] = ["package": args["package"] as? String ?? ""]
            if let activity = args["activity"] as? String, !activity.isEmpty { body["activity"] = activity }
            return try await VScreenLink.op(stored, "launch", body)
        case "apps":
            var body: [String: Any] = [:]
            if let query = args["query"] as? String, !query.isEmpty { body["query"] = query }
            return try await VScreenLink.op(stored, "apps", body)
        case "capture":
            return try await VScreenLink.capture(stored)
        case "home", "back", "recents":
            return try await VScreenLink.op(stored, op, [:])
        default:
            throw VScreenError("vscreen has no device implementation for '\(op)' in this build")
        }
    }

    /// A number that came through JSON: whole, and never the truth value that also arrives as an
    /// NSNumber.
    private static func whole(_ value: Any?) -> Int? {
        if value is Bool { return nil }
        guard let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        guard double == double.rounded(), double >= 0 else { return nil }
        return Int(double)
    }
}

extension VScreenAgent: DshVScreenProviding {
    func catalog() -> [String: Any] { VScreenCatalog.dictionary }

    func performOperation(_ op: String, arguments args: [String: Any],
                          completion done: @escaping ([String: Any]?, String?) -> Void) {
        Task { @MainActor in
            do {
                done(try await Self.perform(op, args), nil)
            } catch let error as VScreenError {
                done(nil, error.message)
            } catch {
                done(nil, error.localizedDescription)
            }
        }
    }
}

/// The screens, by conversation.
///
/// A screen outlives the tab that shows it — closed only when the app is done with the
/// conversation, or when too many have piled up — because a WKWebView each is not free.
@MainActor
@Observable
final class VScreenStore {
    private(set) var pages: [String: VScreenPage] = [:]
    /// The conversation the workbench is looking at, so its screen is the last one to go.
    private(set) var watched: String?

    func page(for session: String) -> VScreenPage {
        if let page = pages[session] { return page }
        let page = VScreenPage()
        pages[session] = page
        // Off screen until the workbench shows it, but in a window all the same: a page that is
        // not laid out cannot be read or photographed.
        page.attach()
        evict(keeping: session)
        return page
    }

    func existing(_ session: String?) -> VScreenPage? {
        guard let session else { return nil }
        return pages[session]
    }

    func watch(_ session: String?) { watched = session }

    func remove(_ session: String) {
        guard let page = pages.removeValue(forKey: session) else { return }
        page.close()
    }

    private func evict(keeping session: String) {
        guard pages.count > 4 else { return }
        let keep = Set([session, watched].compactMap { $0 })
        guard let victim = pages.keys.first(where: { !keep.contains($0) }) else { return }
        remove(victim)
    }
}
