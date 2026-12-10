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
