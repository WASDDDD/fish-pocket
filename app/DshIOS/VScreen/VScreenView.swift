import SwiftUI
import UIKit

/// The workbench page for the virtual screen.
///
/// Two screens answer to the name, and the picker at the top says which one this is:
///
/// - **本机** (the default): a phone-sized screen inside the app. The agent opens pages on it, and
///   so can the user, in the address field; touching it touches the page.
/// - **另一台手机**: the screen of a phone running Agent-VScreen, if one is set up. Native apps live
///   there; this side only shows the picture and sends the fingers back.
@MainActor
struct WorkbenchVScreen: View {
    let session: String

    @AppStorage("dsh.vscreen.mode") private var mode = VScreenMode.onThisPhone.rawValue

    var body: some View {
        VStack(spacing: 0) {
            picker
            Divider()
            switch VScreenMode(rawValue: mode) ?? .onThisPhone {
            case .onThisPhone: PhoneScreenPane(session: session)
            case .anotherPhone: AgentPhonePane(session: session)
            }
        }
        .background(Color(.secondarySystemBackground))
        .onDisappear { VScreenAgent.screens.watch(nil) }
    }

    private var picker: some View {
        Picker("", selection: $mode) {
            ForEach(VScreenMode.allCases) { item in
                Text(item.title).tag(item.rawValue)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

enum VScreenMode: String, CaseIterable, Identifiable {
    case onThisPhone
    case anotherPhone

    var id: String { rawValue }

    var title: String {
        switch self {
        case .onThisPhone: String(localized: "本机屏幕")
        case .anotherPhone: String(localized: "另一台手机")
        }
    }
}

// MARK: - The screen on this phone

@MainActor
private struct PhoneScreenPane: View {
    let session: String

    @State private var screen: VScreenScreen?
    @State private var address = ""
    @State private var working = false
    @State private var trouble: String?

    var body: some View {
        VStack(spacing: 0) {
            bar
            Divider()
            stage
            Divider()
            controls
        }
        .task { wire() }
        .onDisappear { VScreenAgent.screens.existing(session)?.attach() }
    }

    private func wire() {
        let live = screen ?? VScreenAgent.screens.screen(for: session)
        if screen !== live { screen = live }
        VScreenAgent.screens.watch(session)
        if address.isEmpty, let url = live.url, url.absoluteString != VScreenScreen.home {
            address = url.absoluteString
        }
    }

    private var bar: some View {
        HStack(spacing: 6) {
            Image(systemName: "iphone")
                .foregroundStyle(.secondary)
            TextField(String(localized: "打开一个网址"), text: $address)
                .textFieldStyle(.plain)
                .font(.footnote)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit { open(address) }
            if working { ProgressView().controlSize(.small) }
            Button { address = ""; Task { await run("home") } } label: {
                Image(systemName: "eraser")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var stage: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 393, geo.size.height / 852)
            ZStack {
                Color(.systemBackground)
                if let screen {
                    PhoneStage(screen: screen)
                        .frame(width: 393, height: 852)
                        .scaleEffect(scale)
                        .clipShape(RoundedRectangle(cornerRadius: 24 * scale, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 24 * scale, style: .continuous)
                                .strokeBorder(Color(.separator), lineWidth: 1)
                        }
                }
                if let trouble {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                        Text(trouble).font(.footnote).multilineTextAlignment(.center)
                    }
                    .padding(16)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(24)
                } else if screen?.url?.absoluteString == VScreenScreen.home || screen?.url == nil {
                    VStack(spacing: 10) {
                        Image(systemName: "iphone.gen3").font(.largeTitle).foregroundStyle(.tertiary)
                        Text(String(localized: "空的屏幕")).font(.headline)
                        Text(String(localized: "在上面填个网址，或者让智能体打开一个页面。它会在这个屏幕里操作，你可以随时接手。"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(28)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            button("chevron.backward") { await run("back") }
            button("chevron.forward") { _ = screen?.webView.goForward() }
            button("arrow.clockwise") { _ = screen?.webView.reload() }
            Spacer()
            Text("\(Int(screen?.size.width ?? 393)) × \(Int(screen?.size.height ?? 852))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func button(_ symbol: String, _ action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: symbol).font(.footnote)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private func open(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let screen else { return }
        Task { await perform { try await screen.open(trimmed, app: nil) } }
    }

    private func run(_ op: String) async {
        guard let screen else { return }
        await perform {
            switch op {
            case "back": return try await screen.back()
            case "home": return try await screen.home()
            default: return try await screen.read()
            }
        }
    }

    private func perform(_ work: @escaping () async throws -> [String: Any]) async {
        working = true
        defer { working = false }
        do {
            _ = try await work()
            trouble = nil
            if let url = screen?.url, url.absoluteString != VScreenScreen.home { address = url.absoluteString }
        } catch let error as VScreenError {
            trouble = error.message
        } catch {
            trouble = error.localizedDescription
        }
    }
}

/// The live web view, laid out at 393 × 852 and scaled by the pane; touches go straight to the page.
@MainActor
private struct PhoneStage: UIViewRepresentable {
    let screen: VScreenScreen

    func makeUIView(context: Context) -> UIView {
        screen.holder
    }

    func updateUIView(_ view: UIView, context: Context) {
        view.frame = CGRect(origin: .zero, size: screen.size)
        screen.webView.frame = view.bounds
    }
}

// MARK: - The screen on another phone

@MainActor
private struct AgentPhonePane: View {
    let session: String

    @State private var screen: AgentScreen?
    @State private var editing = false
    @State private var typing = ""

    var body: some View {
        VStack(spacing: 0) {
            if let screen {
                bar(screen)
                Divider()
                stage(screen)
                Divider()
                controls(screen)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { wire() }
        .onDisappear {
            screen?.stop()
            VScreenAgent.screens.watch(nil)
        }
        .sheet(isPresented: $editing) {
            VScreenHostEditor { screen?.start() }
        }
    }

    private func wire() {
        let live = screen ?? AgentScreenStore.shared.screen(for: session)
        if screen !== live { screen = live }
        live.start()
        VScreenAgent.screens.watch(session)
    }

    private func bar(_ screen: AgentScreen) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.on.rectangle")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(screen.app.isEmpty ? String(localized: "另一台手机") : screen.app)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                Text("\(Int(screen.size.width)) × \(Int(screen.size.height))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if screen.busy { ProgressView().controlSize(.small) }
            Button { editing = true } label: { Image(systemName: "gearshape") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func stage(_ screen: AgentScreen) -> some View {
        GeometryReader { geo in
            let box = fitted(screen.size, in: geo.size)
            ZStack {
                if let picture = screen.picture {
                    Image(uiImage: picture)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: box.width, height: box.height)
                        .gesture(gesture(screen, in: box))
                        .overlay { if screen.busy { Color.black.opacity(0.06) } }
                } else {
                    notice(screen).frame(width: box.width, height: box.height)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    @ViewBuilder
    private func notice(_ screen: AgentScreen) -> some View {
        switch screen.phase {
        case .failed(let message):
            ContentUnavailableView {
                Label(String(localized: "连不上另一台手机"), systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button(String(localized: "设置宿主")) { editing = true }
            }
        case .idle, .live:
            VStack(spacing: 8) {
                ProgressView()
                Text(String(localized: "正在向宿主取画面…"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func controls(_ screen: AgentScreen) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 14) {
                key(screen, "back", "chevron.backward")
                key(screen, "home", "house")
                key(screen, "recents", "square.on.square")
                Spacer()
                Button { Task { await screen.handoff("out") } } label: {
                    Label(String(localized: "搬回手机"), systemImage: "arrow.up.forward.app")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                TextField(String(localized: "给这台手机打字"), text: $typing)
                    .textFieldStyle(.roundedBorder)
                    .font(.footnote)
                    .submitLabel(.send)
                    .onSubmit { flush(screen) }
                Button { flush(screen) } label: {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.borderless)
                .disabled(typing.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func key(_ screen: AgentScreen, _ name: String, _ symbol: String) -> some View {
        Button {
            Task { await screen.key(name) }
        } label: {
            Image(systemName: symbol).font(.footnote)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private func flush(_ screen: AgentScreen) {
        let text = typing
        typing = ""
        Task { await screen.type(text) }
    }

    /// A drag on the picture: where the finger starts and ends, in the device's own pixels.
    private func gesture(_ screen: AgentScreen, in box: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onEnded { value in
                guard box.width > 0, box.height > 0 else { return }
                let from = point(value.startLocation, box: box, screen: screen.size)
                let to = point(value.location, box: box, screen: screen.size)
                Task {
                    if screen.size == .zero {
                        await screen.tap(x: from.x, y: from.y)
                    } else {
                        await screen.swipe(from: from, to: to)
                    }
                }
            }
    }

    private func point(_ local: CGPoint, box: CGSize, screen: CGSize) -> CGPoint {
        let x = local.x / box.width * screen.width
        let y = local.y / box.height * screen.height
        return CGPoint(x: min(max(x, 0), screen.width), y: min(max(y, 0), screen.height))
    }

    private func fitted(_ size: CGSize, in box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, box.width > 0, box.height > 0 else { return box }
        let scale = min(box.width / size.width, box.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}
