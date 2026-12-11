import SwiftUI
import WebKit

/// One conversation's device screen: the picture coming from the host, and the gestures going back.
///
/// The picture is the host's MJPEG stream in a plain `<img>` — no plugin, no WebRTC — and taps are
/// converted from where the finger landed on the stage to the device's own pixels. That conversion
/// is the whole reason the stage is sized to the device's aspect: a click has to mean the same
/// point on both ends.
@MainActor
@Observable
final class DeviceScreen {
    enum Phase: Equatable {
        case idle
        case connecting
        case live
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// The device's pixels, as `state`/`/health` reports them.
    private(set) var size: CGSize = CGSize(width: 1080, height: 2400)
    private(set) var foreground: String = ""

    let webView: WKWebView
    private var generation = 0

    init() {
        let configuration = WKWebViewConfiguration()
        // The device's cookies are the device's; this web view only ever shows one <img>.
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.isInspectable = true
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
    }

    var host: VScreenHost { VScreenSettings.shared.host }

    var live: Bool { phase == .live }

    /// Ask the host what it is, then start the picture. Safe to call again: it restarts the stream.
    func connect() async {
        guard host.configured else {
            phase = .failed("还没有设置宿主。点齿轮填上它的地址，虚拟屏才有画面。")
            return
        }
        if case .live = phase {} else { phase = .connecting }
        do {
            let answer = try await VScreenLink.health(host)
            if let width = Self.number(answer["width"]), let height = Self.number(answer["height"]),
               width > 0, height > 0 {
                size = CGSize(width: width, height: height)
            }
            foreground = answer["foreground"] as? String ?? ""
            play()
            phase = .live
        } catch {
            phase = .failed(Self.message(error))
        }
    }

    /// Reload the `<img>`: the host ends a stream every three minutes, and after a network change.
    func play() {
        guard host.configured, let stream = VScreenLink.stream(host) else { return }
        generation += 1
        webView.loadHTMLString(Self.document(stream), baseURL: nil)
    }

    func tap(x: Double, y: Double) async {
        let host = self.host
        guard host.configured else { return }
        do {
            _ = try await VScreenLink.op(host, "tap", ["x": Int(x.rounded()), "y": Int(y.rounded())])
        } catch {
            phase = .failed(Self.message(error))
        }
    }

    func swipe(from: CGPoint, to: CGPoint) async {
        let host = self.host
        guard host.configured else { return }
        let duration = 240 + Int(hypot(to.x - from.x, to.y - from.y) / 3)
        do {
            _ = try await VScreenLink.op(host, "swipe", [
                "x": Int(from.x.rounded()), "y": Int(from.y.rounded()),
                "x2": Int(to.x.rounded()), "y2": Int(to.y.rounded()),
                "duration": min(max(duration, 120), 1200),
            ])
        } catch {
            phase = .failed(Self.message(error))
        }
    }

    /// A key press from the bar: home, back, recents.
    func key(_ name: String) async {
        let host = self.host
        guard host.configured else { return }
        do {
            _ = try await VScreenLink.op(host, name, [:])
        } catch {
            phase = .failed(Self.message(error))
        }
    }

    private static func document(_ stream: URL) -> String {
        """
        <!doctype html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
        <style>
          html, body { margin: 0; padding: 0; height: 100%; background: #000; overflow: hidden; }
          img { width: 100%; height: 100%; object-fit: fill; display: block; }
        </style>
        </head>
        <body><img src="\(stream.absoluteString)" alt=""></body>
        </html>
        """
    }

    static func number(_ value: Any?) -> Double? {
        if value is Bool { return nil }
        guard let number = value as? NSNumber else { return nil }
        return number.doubleValue
    }

    static func message(_ error: Error) -> String {
        if let error = error as? VScreenError { return error.message }
        return error.localizedDescription
    }
}

/// One device screen per conversation, kept outside the view: switching tabs must not restart the
/// stream, and the agent has to be able to tap a screen nobody is looking at.
@MainActor
@Observable
final class VScreenDeviceStore {
    static let shared = VScreenDeviceStore()
    private(set) var screens: [String: DeviceScreen] = [:]

    func screen(for session: String) -> DeviceScreen {
        if let screen = screens[session] { return screen }
        let screen = DeviceScreen()
        screens[session] = screen
        evict(keeping: session)
        return screen
    }

    func existing(_ session: String) -> DeviceScreen? { screens[session] }

    func remove(_ session: String) {
        screens.removeValue(forKey: session)
    }

    private func evict(keeping session: String) {
        guard screens.count > 2, let victim = screens.keys.first(where: { $0 != session }) else { return }
        remove(victim)
    }
}

/// Workbench → 虚拟屏 → 设备: the stage, at the device's aspect, with the phone's own gestures.
@MainActor
struct DeviceScreenView: View {
    let session: String

    /// Filled by `.task` rather than during `body`: the store inserts on first use, and mutating
    /// it while SwiftUI is laying out is how an attribute-graph cycle starts.
    @State private var screen: DeviceScreen?
    @State private var editing = false

    var body: some View {
        Group {
            if let screen {
                stage(screen)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(.secondarySystemBackground))
        .task {
            let live = screen ?? VScreenDeviceStore.shared.screen(for: session)
            if screen == nil { screen = live }
            await live.connect()
        }
        .sheet(isPresented: $editing) {
            VScreenHostEditor {
                if let screen { Task { await screen.connect() } }
            }
        }
    }

    private func stage(_ screen: DeviceScreen) -> some View {
        GeometryReader { proxy in
            let fitted = fit(screen.size, in: proxy.size)
            ZStack {
                Color(.secondarySystemBackground)
                    .ignoresSafeArea()
                DeviceStage(webView: screen.webView)
                    .frame(width: fitted.width, height: fitted.height)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                    .gesture(gesture(screen, fitted: fitted))
                    .overlay(alignment: .top) { notice(screen) }
            }
        }
        .overlay(alignment: .bottom) { bar(screen) }
    }

    private func bar(_ screen: DeviceScreen) -> some View {
        HStack(spacing: 18) {
            Button { Task { await screen.key("back") } } label: { Image(systemName: "arrow.uturn.backward") }
            Button { Task { await screen.key("home") } } label: { Image(systemName: "house") }
            Button { Task { await screen.key("recents") } } label: { Image(systemName: "square.on.square") }
            Spacer(minLength: 0)
            Button { editing = true } label: { Image(systemName: "gearshape") }
        }
        .font(.system(size: 17, weight: .medium))
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(.thinMaterial, in: Capsule())
        .padding(.bottom, 10)
        .opacity(screen.live ? 1 : 0.4)
        .disabled(!screen.live)
    }

    @ViewBuilder
    private func notice(_ screen: DeviceScreen) -> some View {
        if case .failed(let message) = screen.phase {
            VStack(spacing: 8) {
                Text(message)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("重连") { Task { await screen.connect() } }
                    Button("设置") { editing = true }
                }
                .font(.footnote.weight(.semibold))
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(16)
        } else if case .connecting = screen.phase {
            ProgressView().padding(16)
        }
    }

    private func gesture(_ screen: DeviceScreen, fitted: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onEnded { value in
                let width = max(fitted.width, 1)
                let height = max(fitted.height, 1)
                let start = CGPoint(x: value.startLocation.x / width * screen.size.width,
                                    y: value.startLocation.y / height * screen.size.height)
                let end = CGPoint(x: value.location.x / width * screen.size.width,
                                  y: value.location.y / height * screen.size.height)
                let moved = hypot(value.translation.width, value.translation.height)
                Task {
                    if moved < 12 {
                        await screen.tap(x: start.x, y: start.y)
                    } else {
                        await screen.swipe(from: start, to: end)
                    }
                }
            }
    }

    /// The device's pixels at the largest size that fits, so the stage and the picture agree.
    private func fit(_ size: CGSize, in space: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, space.width > 0, space.height > 0 else { return space }
        let scale = min(space.width / size.width, space.height / size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }
}

@MainActor
private struct DeviceStage: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
