import SwiftUI
import UIKit
import WebKit

/// One conversation's virtual screen: a phone-sized web view the agent drives, and the user
/// watches (and can take over) under Workbench → 虚拟屏.
///
/// It is a real browser engine — the same `PageController.js` the workbench's own browser uses —
/// laid out at 393 × 852 CSS pixels so mobile sites look like the apps they stand for. Read the
/// page, the agent gets every element numbered; tap by number, type into a number, scroll, press
/// keys, and take a picture of what it looks at.
///
/// What it is not: a way to run a native app. iOS gives an app no second display and no way into
/// another app's window, so a native app can only live on an Android host — that is what
/// `AgentScreen` and the "another phone" mode are for.
@MainActor
@Observable
final class VScreenScreen: NSObject {
    /// The CSS-pixel layout: what the page lays out in, and what a pinch of the workbench scales.
    let size = CGSize(width: 393, height: 852)

    private(set) var url: URL?
    private(set) var title: String?
    /// Bumped whenever the screen may look different, so a view showing it redraws.
    private(set) var revision = 0
    private(set) var loading = false
    private(set) var failure: String?

    @ObservationIgnored let webView: WKWebView
    /// What the workbench shows, and what the window holds while the workbench is not looking:
    /// a page off screen still has to lay out and run its scripts for the agent to read it.
    @ObservationIgnored let holder: UIView
    /// The agent's operations, one after another: two at once would read, or click, a page the
    /// other is changing.
    @ObservationIgnored private var tail: Task<Void, Never>?

    /// The world the page controller lives in, apart from the page's own: a page cannot see
    /// `__dshBrowser`, and cannot shadow it either.
    static let world = WKContentWorld.world(name: "dsh-vscreen")

    static let home = "about:blank"

    override init() {
        let configuration = WKWebViewConfiguration()
        // The same cookie store the workbench browser uses, so a site signed in to there is
        // signed in to here — which is most of what makes the screen useful on the first try.
        configuration.websiteDataStore = BrowserPage.store
        configuration.allowsInlineMediaPlayback = true
        configuration.ignoresViewportScaleLimits = true
        configuration.applicationNameForUserAgent = Self.phoneUserAgent
        configuration.defaultWebpagePreferences.preferredContentMode = .mobile
        let controller = WKUserContentController()
        if let script = Self.controllerScript { controller.addUserScript(script) }
        configuration.userContentController = controller
        webView = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        holder = UIView(frame: CGRect(origin: .zero, size: size))
        super.init()
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.isInspectable = true
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = self
        holder.addSubview(webView)
        webView.load(URLRequest(url: URL(string: Self.home)!))
    }

    /// Each page load gets the controller once. No file means `read` says it cannot read.
    static let controllerScript: WKUserScript? = {
        guard let file = Bundle.main.url(forResource: "PageController", withExtension: "js"),
              let source = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world)
    }()

    /// Safari on an iPhone, frozen: a site that keys off the user agent lays out as mobile.
    static let phoneUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    // MARK: - What the agent does

    func open(_ address: String, app: String?) async throws -> [String: Any] {
        let target = try Self.address(address, app: app)
        return try await serialized {
            self.attach()
            self.failure = nil
            self.webView.load(URLRequest(url: target))
            await self.settle()
            return try await self.readOnce()
        }
    }

    func read() async throws -> [String: Any] {
        return try await serialized { try await self.readOnce() }
    }

    private func readOnce() async throws -> [String: Any] {
        do {
            self.attach()
            if self.webView.url == nil { throw VScreenError("Nothing is open on the virtual screen yet. Use `open` with a URL first.") }
            if let failure = self.failure {
                throw VScreenError("The page did not load: \(failure)")
            }
            let value: Any?
            do {
                value = try await self.run("return await __dshBrowser.read()", timeout: 15)
            } catch {
                throw VScreenError(Self.unreadable(error))
            }
            guard var state = value as? [String: Any] else {
                throw VScreenError("The page could not be read. It may not be an HTML page.")
            }
            state["size"] = ["width": Int(self.size.width), "height": Int(self.size.height)]
            state["loading"] = self.loading
            return state
        }
    }

    func tap(index: Int?, x: Int?, y: Int?) async throws -> [String: Any] {
        return try await serialized {
            self.attach()
            let body: String
            var arguments: [String: Any] = [:]
            if let index {
                try await self.indexed()
                body = "return await __dshBrowser.click(index)"
                arguments = ["index": index]
            } else if let x, let y {
                body = Self.tapBody
                arguments = ["x": x, "y": y]
            } else {
                throw VScreenError("vscreen tap needs `index` (from `read`), or `x` and `y`")
            }
            let message = try await self.act(body, arguments: arguments, name: "tap")
            await self.settle()
            var state = try await self.readOnce()
            state["action"] = message
            return state
        }
    }

    func type(text: String, index: Int?) async throws -> [String: Any] {
        return try await serialized {
            self.attach()
            let body: String
            var arguments: [String: Any] = ["text": text]
            if let index {
                try await self.indexed()
                body = "return await __dshBrowser.type(index, text)"
                arguments["index"] = index
            } else {
                body = Self.typeBody
            }
            let message = try await self.act(body, arguments: arguments, name: "type")
            await self.settle()
            var state = try await self.readOnce()
            state["action"] = message
            return state
        }
    }

    func scroll(way: String, pages: Double) async throws -> [String: Any] {
        return try await serialized {
            self.attach()
            let down = way != "up"
            let message = try await self.act(
                "if (!__dshBrowser.indexed()) await __dshBrowser.read(); return await __dshBrowser.scroll(down, pages)",
                arguments: ["down": down, "pages": pages], name: "scroll")
            await self.settle()
            var state = try await self.readOnce()
            state["action"] = message
            return state
        }
    }

    func key(_ name: String) async throws -> [String: Any] {
        return try await serialized {
            self.attach()
            if name == "back" {
                if self.webView.canGoBack { self.webView.goBack() }
                await self.settle()
                return try await self.readOnce()
            }
            let message = try await self.act(Self.keyBody, arguments: ["name": name], name: "key \(name)")
            await self.settle()
            var state = try await self.readOnce()
            state["action"] = message
            return state
        }
    }

    func back() async throws -> [String: Any] {
        return try await serialized {
            self.attach()
            guard self.webView.canGoBack else { throw VScreenError("There is no earlier page on the virtual screen.") }
            self.webView.goBack()
            await self.settle()
            return try await self.readOnce()
        }
    }

    func home() async throws -> [String: Any] {
        return try await serialized {
            self.attach()
            self.webView.load(URLRequest(url: URL(string: Self.home)!))
            await self.settle()
            return ["cleared": true, "size": ["width": Int(self.size.width), "height": Int(self.size.height)]]
        }
    }

    func screenshot() async throws -> [String: Any] {
        return try await serialized {
            self.attach()
            let image = try await self.snapshot()
            guard let data = image.jpegData(compressionQuality: 0.8) else {
                throw VScreenError("The picture could not be turned into a JPEG.")
            }
            return [
                "image": [
                    "data": data.base64EncodedString(),
                    "mediaType": "image/jpeg",
                    "width": Int(image.size.width),
                    "height": Int(image.size.height),
                ],
                "size": ["width": Int(self.size.width), "height": Int(self.size.height)],
                "url": self.webView.url?.absoluteString ?? "",
                "title": self.webView.title ?? "",
            ]
        }
    }

    // MARK: - What the workbench shows

    /// A page off screen still has to be in a window to lay out; the workbench moves the holder
    /// into its own view when it shows it, and this puts it back when it goes away.
    func attach() {
        guard holder.window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return }
        holder.frame = CGRect(origin: .zero, size: size)
        window.insertSubview(holder, at: 0)
    }

    func close() {
        webView.stopLoading()
        webView.load(URLRequest(url: URL(string: Self.home)!))
        if holder.superview is UIWindow { holder.removeFromSuperview() }
    }

    // MARK: - Plumbing

    /// Two operations at once would read, or click, a page the other is changing. The outermost
    /// call takes the turn; the work inside it must use the `...Once` helpers, never these.
    private func serialized<T>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            return try await work()
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }

    /// One action through the page controller, its message back.
    private func act(_ body: String, arguments: [String: Any], name: String) async throws -> String {
        let before = webView.url
        do {
            let result = try await run(body, arguments: arguments, timeout: 15) as? [String: Any]
            let message = result?["message"] as? String ?? "\(name) done."
            if result?["success"] as? Bool == false { throw VScreenError(message) }
            return message
        } catch let error as VScreenError {
            throw error
        } catch {
            // A tap on a link or a submitted form replaces the page before the script answers:
            // that is the tap working, not failing.
            guard webView.isLoading || webView.url != before else { throw VScreenError(Self.unreadable(error)) }
            return "\(name) done; the page then started loading \(webView.url?.absoluteString ?? "a new page")."
        }
    }

    /// Element numbers come from the last `read`; after a new page they would point at nothing.
    private func indexed() async throws {
        let ready = (try? await run("return __dshBrowser.indexed()", timeout: 5)) as? Bool ?? false
        guard ready else {
            throw VScreenError("This page has not been read since it loaded, so its element numbers are unknown. Call `read` first and use the numbers it shows.")
        }
    }

    /// Run a script in the controller's world, at most `timeout` seconds. A page that hangs, or
    /// an app put in the background, must not hang the engine's call with it.
    private func run(_ body: String, arguments: [String: Any] = [:], timeout: TimeInterval) async throws -> Any? {
        // WebKit answers on the main thread; exactly one of the answer and the deadline resumes
        // the continuation, and the deadline is what keeps a script that never settles from
        // holding the conversation.
        let once = VScreenOnce()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Any?, Error>) in
            webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: Self.world) { result in
                Task { @MainActor in
                    guard once.claim() else { return }
                    switch result {
                    case .success(let value): continuation.resume(returning: value is NSNull ? nil : value)
                    case .failure(let error): continuation.resume(throwing: error)
                    }
                }
            }
            deadline(timeout) {
                guard once.claim() else { return }
                continuation.resume(throwing: VScreenError(
                    "The virtual screen did not answer within \(Int(timeout)) seconds. The page may be busy."))
            }
        }
    }

    private func deadline(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            work()
        }
    }

    /// Wait for the page to go quiet, with a ceiling. A navigation may start only after a tap, so
    /// give it a moment to show up; a rendered page needs a moment after `isLoading` clears.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(250))
        let until = ContinuousClock.now + .seconds(20)
        while webView.isLoading, ContinuousClock.now < until {
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(250))
        revision += 1
        url = webView.url
        title = webView.title
    }

    private func snapshot() async throws -> UIImage {
        let configuration = WKSnapshotConfiguration()
        configuration.afterScreenUpdates = true
        let once = VScreenOnce()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UIImage, Error>) in
            webView.takeSnapshot(with: configuration) { image, error in
                Task { @MainActor in
                    guard once.claim() else { return }
                    if let image {
                        continuation.resume(returning: image)
                    } else {
                        continuation.resume(throwing: VScreenError(error?.localizedDescription
                            ?? "The screen could not be photographed."))
                    }
                }
            }
            deadline(10) {
                guard once.claim() else { return }
                continuation.resume(throwing: VScreenError("The screen did not answer with a picture within 10 seconds."))
            }
        }
    }

    private static func unreadable(_ error: Error) -> String {
        let info = (error as NSError).userInfo
        if let message = info["WKJavaScriptExceptionMessage"] as? String, message.contains("__dshBrowser") {
            return "The page is not ready to be read (it may still be loading, or it is not an HTML page). Try `read` again in a moment."
        }
        return "The page could not be read: \(info["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)"
    }

    /// A bare name becomes a search; a bare address becomes https (http for a loopback dev server).
    static func address(_ input: String, app: String?) throws -> URL {
        let raw = (app ?? input).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw VScreenError("vscreen open needs `url` or `app`") }
        if let known = VScreenApps.address(raw) { return known }
        if raw.contains("://") {
            guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty else {
                throw VScreenError("`\(raw)` is not an http or https address.")
            }
            return url
        }
        let looksLikeAddress = raw.contains(".") && !raw.contains(" ")
        if looksLikeAddress {
            let loopback = raw.hasPrefix("localhost") || raw.hasPrefix("127.") || raw.hasPrefix("[::1]")
            guard let url = URL(string: (loopback ? "http://" : "https://") + raw) else {
                throw VScreenError("`\(raw)` is not an address I can open.")
            }
            return url
        }
        var components = URLComponents(string: "https://www.baidu.com/s")!
        components.queryItems = [URLQueryItem(name: "wd", value: raw)]
        guard let url = components.url else { throw VScreenError("Nothing to search for.") }
        return url
    }

    /// A tap where the finger is: the element under the point, then the pointer and mouse it wants.
    private static let tapBody = """
    const el = document.elementFromPoint(x, y);
    if (!el) return { success: false, message: 'There is nothing at ' + x + ', ' + y + '.' };
    el.scrollIntoView({ block: 'nearest', inline: 'nearest' });
    try { el.focus({ preventScroll: true }); } catch (_) {}
    const types = ['pointerover', 'pointerenter', 'pointermove', 'pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click'];
    for (const type of types) {
      const down = type === 'pointerdown' || type === 'mousedown';
      const init = { bubbles: true, cancelable: true, composed: true, view: window,
                     clientX: x, clientY: y, button: 0, buttons: down ? 1 : 0 };
      const event = type.indexOf('pointer') === 0 && typeof window.PointerEvent === 'function'
        ? new PointerEvent(type, Object.assign({ pointerId: 1, pointerType: 'touch', isPrimary: true }, init))
        : new MouseEvent(type, init);
      el.dispatchEvent(event);
    }
    const name = (el.innerText || el.value || el.tagName || '').replace(/\\s+/g, ' ').trim().slice(0, 80);
    return { success: true, message: 'Tapped ' + name + ' at ' + x + ', ' + y + '.' };
    """

    /// Typing where the focus already is, for a page whose `read` gave no usable number.
    private static let typeBody = """
    const el = document.activeElement;
    if (!el || el === document.body || el === document.documentElement) {
      return { success: false, message: 'Nothing has the keyboard on the screen. Tap a field first, or pass `index` from `read`.' };
    }
    if (el.isContentEditable) {
      const inserted = typeof document.execCommand === 'function' && document.execCommand('insertText', false, text);
      if (!inserted) el.textContent = (el.textContent || '') + text;
      el.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true }));
    } else if ('value' in el) {
      const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype
        : el instanceof HTMLSelectElement ? HTMLSelectElement.prototype : HTMLInputElement.prototype;
      const setter = Object.getOwnPropertyDescriptor(proto, 'value');
      const next = (el.value || '') + text;
      if (setter && setter.set) setter.set.call(el, next); else el.value = next;
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.dispatchEvent(new Event('change', { bubbles: true }));
    } else {
      return { success: false, message: 'That element cannot take text.' };
    }
    return { success: true, message: 'Typed ' + text + '.' };
    """

    /// The few keys a phone screen needs; `back` is history, handled in Swift.
    private static let keyBody = """
    const table = {
      enter: { key: 'Enter', code: 'Enter', keyCode: 13, which: 13 },
      tab: { key: 'Tab', code: 'Tab', keyCode: 9, which: 9 },
      escape: { key: 'Escape', code: 'Escape', keyCode: 27, which: 27 },
      delete: { key: 'Backspace', code: 'Backspace', keyCode: 8, which: 8 },
      up: { key: 'ArrowUp', code: 'ArrowUp', keyCode: 38, which: 38 },
      down: { key: 'ArrowDown', code: 'ArrowDown', keyCode: 40, which: 40 }
    };
    const key = table[name];
    if (!key) return { success: false, message: 'There is no key called ' + name + '.' };
    const el = document.activeElement || document.body;
    for (const type of ['keydown', 'keypress', 'keyup']) {
      el.dispatchEvent(new KeyboardEvent(type, Object.assign({ bubbles: true, cancelable: true, composed: true }, key)));
    }
    if (name === 'enter') {
      const form = el.form || (el.closest ? el.closest('form') : null);
      if (form && typeof form.requestSubmit === 'function') { try { form.requestSubmit(); } catch (_) {} }
    }
    return { success: true, message: 'Pressed ' + name + '.' };
    """
}

/// Answers once: whichever of WebKit's reply and the deadline arrives first resumes, and the
/// other is dropped.
@MainActor
private final class VScreenOnce {
    private var claimed = false
    func claim() -> Bool {
        if claimed { return false }
        claimed = true
        return true
    }
}

extension VScreenScreen: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true
        failure = nil
        revision += 1
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        url = webView.url
        title = webView.title
        revision += 1
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loading = false
        if (error as NSError).code != NSURLErrorCancelled { failure = error.localizedDescription }
        revision += 1
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loading = false
        if (error as NSError).code != NSURLErrorCancelled { failure = error.localizedDescription }
        revision += 1
    }

    /// Only the web travels here; a link that wants its own window opens where it is; anything
    /// that is not http, https, about or data is refused rather than handed to another app.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let scheme = navigationAction.request.url?.scheme?.lowercased() else {
            decisionHandler(.cancel)
            return
        }
        if ["http", "https", "about", "data", "blob"].contains(scheme) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    /// `target="_blank"` and `window.open` have no second window here: load it in this one.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }
}
