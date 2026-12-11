import SwiftUI
import UIKit

/// The workbench page: the picture the host sent, and the fingers going back.
///
/// Everything here is a view over `AgentScreen`; the screen itself lives on the Android phone.
@MainActor
struct WorkbenchVScreen: View {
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
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(.secondarySystemBackground))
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
                Text(screen.app.isEmpty ? String(localized: "虚拟屏") : screen.app)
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
                Label(String(localized: "连不上虚拟屏"), systemImage: "wifi.exclamationmark")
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
