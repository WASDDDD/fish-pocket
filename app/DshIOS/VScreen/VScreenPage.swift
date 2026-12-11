import SwiftUI
import WebKit

/// One conversation's virtual screen: the WKWebView the agent draws on, and the one the user
/// watches under Workbench → 虚拟屏.
///
/// It is not a browser and has no way to become one. The only document it ever loads is the HTML
/// handed to `show`, its store is non-persistent, and a navigation away from that document is
/// refused — which is what makes it safe to leave running for the agent while the user is
/// elsewhere in the app.
@MainActor
@Observable
final class VScreenPage: NSObject {
    /// The layout size in CSS pixels: what `width` and `height` mean, and what the document's
    /// own `100vw` is.
    private(set) var size: CGSize
    private(set) var title: String?
    /// Bumped whenever the screen may look different, so a view showing it redraws.
    private(set) var revision = 0
    /// True until something has been drawn on it.
    private(set) var empty = true

    @ObservationIgnored let webView: WKWebView
    /// What the workbench shows, and what the window holds while the workbench is not looking:
    /// a page off screen still has to lay out and run its scripts for the agent to read it.
    @ObservationIgnored let holder: UIView
    /// The agent's operations, one after another: two at once would read, or click, a screen
    /// that the other is changing.
    @ObservationIgnored private var tail: Task<Void, Never>?

    /// The world the helper and the agent's scripts share, apart from the page's own: a document
    /// cannot see `__vscreen`, and cannot shadow it either.
    static let world = WKContentWorld.world(name: "dsh-vscreen")
    // `nonisolated` so it can be a default argument: a default is evaluated outside the actor.
    nonisolated static let defaultSize = CGSize(width: 393, height: 852)

    init(size: CGSize = defaultSize) {
        let target = size.width > 0 && size.height > 0 ? size : Self.defaultSize
        self.size = target
        let configuration = WKWebViewConfiguration()
        // A screen is thrown away with its conversation: nothing it stores outlives it, and none
        // of the user's browsing is reachable from it.
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.helper, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: Self.world))
        configuration.userContentController = controller
        webView = WKWebView(frame: CGRect(origin: .zero, size: target), configuration: configuration)
        holder = UIView(frame: CGRect(origin: .zero, size: target))
        super.init()
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.isInspectable = true
        webView.allowsLinkPreview = false
        webView.navigationDelegate = self
        holder.addSubview(webView)
        load(Self.blank(background: "#FFFFFF"))
    }

    // MARK: - What the agent does

    func show(html: String, size requested: CGSize?, background: String) async throws -> [String: Any] {
        try await serially {
            let target = requested ?? self.size
            self.resize(to: target)
            self.empty = false
            self.load(Self.document(html, size: target, background: background))
            await self.settle()
            self.revision += 1
            return ["size": Self.box(target), "title": self.webView.title ?? "", "empty": false]
        }
    }

    func read(selector: String?) async throws -> [String: Any] {
        try await serially {
            let value = try await self.run("return window.__vscreen.read(selector);",
                                           arguments: ["selector": selector ?? NSNull()])
            guard var content = value as? [String: Any] else {
                throw VScreenError("there is nothing to read on the screen yet: call `show` first")
            }
            content["size"] = Self.box(self.size)
            content["title"] = (content["title"] as? String) ?? (self.webView.title ?? "")
            content["empty"] = self.empty
            return content
        }
    }

    func inspect(selector: String, styles: [String]) async throws -> [String: Any] {
        try await serially {
            try self.must(selector, "vscreen inspect needs a selector")
            let value = try await self.run("return window.__vscreen.inspect(selector, styles);",
                                           arguments: ["selector": selector, "styles": styles])
            guard let elements = value as? [[String: Any]] else {
                throw VScreenError("nothing matches '\(selector)' on the screen")
            }
            return ["elements": elements, "count": elements.count, "size": Self.box(self.size)]
        }
    }

    func click(x: Int?, y: Int?, selector: String?) async throws -> [String: Any] {
        try await serially {
            var options: [String: Any] = ["selector": selector ?? NSNull()]
            if let x, let y {
                options["x"] = x
                options["y"] = y
            } else {
                options["x"] = NSNull()
                options["y"] = NSNull()
            }
            let value = try await self.run("return window.__vscreen.click(x, y, selector);", arguments: options)
            guard let element = value as? [String: Any] else {
                throw VScreenError("nothing is at that point on the screen")
            }
            return ["clicked": element, "size": Self.box(self.size)]
        }
    }

    func type(text: String, selector: String?, enter: Bool, replace: Bool) async throws -> [String: Any] {
        try await serially {
            let value = try await self.run("return window.__vscreen.type(value, selector, replace, enter);",
                                           arguments: ["value": text,
                                                       "selector": selector ?? NSNull(),
                                                       "enter": enter,
                                                       "replace": replace])
            guard let element = value as? [String: Any] else {
                throw VScreenError("no field to type into: give a selector, or click one first")
            }
            return ["typed": element, "size": Self.box(self.size)]
        }
    }

    func eval(script: String, argument: Any?) async throws -> [String: Any] {
        try await serially {
            try self.must(script, "vscreen eval needs a script")
            let value = try await self.run(script, arguments: ["arg": argument ?? NSNull()], timeout: 20)
            return ["result": value ?? NSNull(), "size": Self.box(self.size)]
        }
    }

    func screenshot(fullPage: Bool) async throws -> [String: Any] {
        try await serially {
            self.attach()
            let original = self.size
            if fullPage, let measured = try? await self.measure(), measured.height > original.height {
                // Lay the document out at its whole height so what is below the fold is in the
                // picture; the screen goes back to its own size afterwards.
                self.resize(to: CGSize(width: original.width, height: measured.height))
                await self.settle()
            }
            defer { if fullPage { self.resize(to: original) } }
            let image = try await self.snapshot()
            guard let data = image.jpegData(compressionQuality: 0.8) else {
                throw VScreenError("the picture could not be encoded")
            }
            return [
                "image": [
                    "data": data.base64EncodedString(),
                    "mediaType": "image/jpeg",
                    "name": "vscreen.jpg",
                    "width": Int(image.size.width * image.scale),
                    "height": Int(image.size.height * image.scale),
                ],
                "size": Self.box(original),
                "fullPage": fullPage,
            ]
        }
    }

    func clear() async throws -> [String: Any] {
        try await serially {
            self.empty = true
            self.resize(to: self.size)
            self.load(Self.blank(background: "#FFFFFF"))
            await self.settle()
            self.revision += 1
            return ["cleared": true, "size": Self.box(self.size)]
        }
    }

    // MARK: - Where it lives

    /// A screen has to be in a window to lay out and run its scripts, which is what the agent
    /// reads; until the workbench shows it, it waits behind the window's content.
    func attach() {
        guard holder.window == nil else { return }
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return }
        holder.frame = CGRect(origin: .zero, size: size)
        window.insertSubview(holder, at: 0)
    }

    func close() {
        webView.stopLoading()
        webView.navigationDelegate = nil
        holder.removeFromSuperview()
    }

    // MARK: - Inside

    /// Run the agent's operations in the order they came.
    private func serially<T>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            return try await work()
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }

    private func run(_ body: String, arguments: [String: Any] = [:], timeout: TimeInterval = 12) async throws -> Any? {
        // WebKit answers on the main thread; exactly one of the answer and the deadline resumes
        // the continuation, and the deadline is what keeps a script that never settles from
        // holding the conversation.
        let once = VScreenOnce()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Any?, Error>) in
            webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: Self.world) { result in
                Task { @MainActor in
                    guard once.claim() else { return }
                    switch result {
                    case .success(let value): continuation.resume(returning: value)
                    case .failure(let error): continuation.resume(throwing: error)
                    }
                }
            }
            deadline(timeout) {
                guard once.claim() else { return }
                continuation.resume(throwing: VScreenError("the screen did not answer within \(Int(timeout)) seconds"))
            }
        }
    }

    private func deadline(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            work()
        }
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
                        continuation.resume(throwing: error ?? VScreenError("the screen could not be photographed"))
                    }
                }
            }
            deadline(10) {
                guard once.claim() else { return }
                continuation.resume(throwing: VScreenError("the screen did not answer within 10 seconds"))
            }
        }
    }

    private func measure() async throws -> CGSize {
        let value = try await run("return window.__vscreen.measure();") as? [String: Any]
        let width = (value?["width"] as? NSNumber)?.doubleValue ?? Double(size.width)
        let height = (value?["height"] as? NSNumber)?.doubleValue ?? Double(size.height)
        return CGSize(width: width, height: height)
    }

    private func settle() async {
        try? await Task.sleep(for: .milliseconds(120))
        var waited = 0
        while webView.isLoading && waited < 100 {
            try? await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
        try? await Task.sleep(for: .milliseconds(120))
        _ = try? await run("await document.fonts.ready; return 1;", timeout: 3)
    }

    private func resize(to target: CGSize) {
        size = target
        holder.frame = CGRect(origin: .zero, size: target)
        webView.frame = CGRect(origin: .zero, size: target)
        revision += 1
    }

    private func load(_ document: String) {
        webView.loadHTMLString(document, baseURL: nil)
    }

    private func must(_ value: String, _ message: String) throws {
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw VScreenError(message) }
    }

    private static func box(_ size: CGSize) -> [String: Any] {
        [
            "width": Int(size.width.rounded()),
            "height": Int(size.height.rounded()),
            "dpr": Double(UIScreen.main.scale),
        ]
    }

    private static func blank(background: String) -> String {
        document("", size: defaultSize, background: background)
    }

    /// A fragment or a whole document: either way it is placed in a body that already sets the
    /// viewport and a base style, so `width` means the same thing for every screen.
    private static func document(_ html: String, size: CGSize, background: String) -> String {
        let width = Int(size.width.rounded())
        return """
        <!doctype html><html><head><meta charset="utf-8">\
        <meta name="viewport" content="width=\(width), initial-scale=1, maximum-scale=1">\
        <style>html,body{margin:0;padding:0;background:\(background)}\
        body{font:16px/1.4 -apple-system,system-ui,sans-serif;color:#111;-webkit-text-size-adjust:100%}\
        *,*::before,*::after{box-sizing:border-box}</style></head><body>\(html)</body></html>
        """
    }

    /// The page-side half: what `click`, `type`, `read` and `inspect` call. It lives in the
    /// `dsh-vscreen` world, so a document cannot read or replace it.
    private static let helper = #"""
    (() => {
      if (window.__vscreen) return 'ready';
      const str = (value) => (typeof value === 'string' ? value : value == null ? '' : String(value));
      const describe = (el) => {
        if (!el) return null;
        const rect = el.getBoundingClientRect();
        const classes = typeof el.className === 'string' && el.className ? el.className : null;
        return {
          tag: (el.tagName || '').toLowerCase(),
          id: el.id || null,
          classes,
          text: str(el.innerText || el.value || '').replace(/\s+/g, ' ').trim().slice(0, 120) || null,
          rect: {
            x: Math.round(rect.x), y: Math.round(rect.y),
            width: Math.round(rect.width), height: Math.round(rect.height)
          }
        };
      };
      const mouse = (el, type, extra) => {
        const options = Object.assign({ bubbles: true, cancelable: true, composed: true, view: window }, extra || {});
        const isPointer = type.indexOf('pointer') === 0 && typeof window.PointerEvent === 'function';
        const event = isPointer
          ? new PointerEvent(type, Object.assign({ pointerId: 1, pointerType: 'mouse', isPrimary: true }, options))
          : new MouseEvent(type, options);
        el.dispatchEvent(event);
      };
      const press = (el, type, extra) => {
        el.dispatchEvent(new KeyboardEvent(type, Object.assign({ bubbles: true, cancelable: true, composed: true }, extra || {})));
      };
      window.__vscreen = {
        describe,
        measure() {
          return {
            width: Math.max(document.documentElement.scrollWidth, document.body ? document.body.scrollWidth : 0),
            height: Math.max(document.documentElement.scrollHeight, document.body ? document.body.scrollHeight : 0),
            viewport: { width: window.innerWidth, height: window.innerHeight }
          };
        },
        read(selector) {
          const root = selector ? document.querySelector(selector) : document.body;
          if (!root) return null;
          const text = str(root.innerText || root.textContent || '')
            .replace(/[ \t]+/g, ' ').replace(/\n{3,}/g, '\n\n').trim();
          return { title: document.title || null, text };
        },
        inspect(selector, styles) {
          const names = Array.isArray(styles) && styles.length
            ? styles
            : ['display', 'color', 'background-color', 'font-size', 'font-weight', 'padding', 'margin', 'border', 'position'];
          const nodes = selector ? Array.from(document.querySelectorAll(selector)) : [];
          return nodes.slice(0, 20).map((el) => {
            const computed = getComputedStyle(el);
            const picked = {};
            for (const name of names) picked[name] = computed.getPropertyValue(name);
            return Object.assign(describe(el), {
              visible: !!(el.offsetWidth || el.offsetHeight || el.getClientRects().length),
              styles: picked
            });
          });
        },
        click(x, y, selector) {
          let el = selector ? document.querySelector(selector) : null;
          if (!el) {
            if (typeof x !== 'number' || typeof y !== 'number') return null;
            el = document.elementFromPoint(x, y);
          }
          if (!el) return null;
          if (el.scrollIntoView) el.scrollIntoView({ block: 'nearest', inline: 'nearest' });
          try {
            if (el.focus) el.focus({ preventScroll: true });
          } catch (_) {
            try { if (el.focus) el.focus(); } catch (__) {}
          }
          const rect = el.getBoundingClientRect();
          const cx = typeof x === 'number' ? x : Math.round(rect.x + rect.width / 2);
          const cy = typeof y === 'number' ? y : Math.round(rect.y + rect.height / 2);
          for (const type of ['pointerover', 'pointerenter', 'pointermove', 'pointerdown',
                              'mousedown', 'pointerup', 'mouseup', 'click']) {
            const down = type === 'pointerdown' || type === 'mousedown';
            mouse(el, type, { clientX: cx, clientY: cy, button: 0, buttons: down ? 1 : 0 });
          }
          return describe(el);
        },
        type(value, selector, replace, enter) {
          let el = selector ? document.querySelector(selector) : document.activeElement;
          if (!el || el === document.body || el === document.documentElement) return null;
          try { if (el.focus) el.focus({ preventScroll: true }); } catch (_) {}
          const typed = str(value);
          if (el.isContentEditable) {
            if (replace) el.textContent = '';
            const inserted = typeof document.execCommand === 'function'
              && document.execCommand('insertText', false, typed);
            if (!inserted) el.textContent = str(el.textContent) + typed;
            el.dispatchEvent(new InputEvent('input', { bubbles: true, composed: true }));
          } else if ('value' in el) {
            const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype
              : el instanceof HTMLSelectElement ? HTMLSelectElement.prototype
              : HTMLInputElement.prototype;
            const setter = Object.getOwnPropertyDescriptor(proto, 'value');
            const next = replace ? typed : str(el.value) + typed;
            if (setter && setter.set) setter.set.call(el, next); else el.value = next;
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
          } else {
            return null;
          }
          if (enter) {
            for (const type of ['keydown', 'keypress', 'keyup']) {
              press(el, type, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13 });
            }
            const form = el.form || (el.closest ? el.closest('form') : null);
            if (form && typeof form.requestSubmit === 'function') {
              try { form.requestSubmit(); } catch (_) {}
            }
          }
          return describe(el);
        }
      };
      return 'ready';
    })()
    """#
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

extension VScreenPage: WKNavigationDelegate {
    /// The screen holds the document the agent handed it, not a page it navigated to: anything
    /// that would leave (a link, a redirect) is refused rather than followed.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        decisionHandler(scheme == "about" || scheme == "data" || scheme == "blob" ? .allow : .cancel)
    }
}
