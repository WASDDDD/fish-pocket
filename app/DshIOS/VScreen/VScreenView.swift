import SwiftUI

/// Workbench → 虚拟屏: a phone screen that is not this phone.
///
/// Two things answer to the name, and the picker says which is on:
///
/// - **设备**: a real Android running somewhere else (`host/vscreen/`) — real apps, real taps, and
///   none of it on the iPhone's own display. This is the virtual screen proper.
/// - **画布**: an HTML stage this app renders itself. Cheap, instant, good for a form or a chart
///   the agent wants to show, but it is not a phone and cannot run one.
@MainActor
struct WorkbenchVScreen: View {
    let session: String

    @AppStorage("dsh.vscreen.mode") private var mode = VScreenMode.device.rawValue
    private var store: VScreenStore { VScreenAgent.screens }

    var body: some View {
        VStack(spacing: 0) {
            picker
            Divider()
            switch VScreenMode(rawValue: mode) ?? .device {
            case .device:
                DeviceScreenView(session: session)
            case .canvas:
                canvas
            }
        }
        .background(Color(.systemBackground))
        .onAppear { store.watch(session) }
        .onDisappear {
            store.watch(nil)
            // Back behind the window, where it keeps working while the tab is closed.
            store.existing(session)?.attach()
        }
    }

    private var picker: some View {
        Picker("虚拟屏", selection: $mode) {
            ForEach(VScreenMode.allCases) { item in
                Text(item.title).tag(item.rawValue)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: - Canvas

    private var page: VScreenPage? { store.existing(session) }

    private var title: String {
        guard let title = page?.title, !title.isEmpty else { return "画布" }
        return title
    }

    private var canvas: some View {
        VStack(spacing: 0) {
            bar
            Divider()
            stage
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.on.rectangle")
                .foregroundStyle(.secondary)
            Text(title)
                .font(.callout)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let page {
                Text("\(Int(page.size.width)) × \(Int(page.size.height))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Button {
                    Task { _ = try? await page.clear() }
                } label: {
                    Image(systemName: "eraser")
                }
                .buttonStyle(.borderless)
                .disabled(page.empty)
                .accessibilityLabel("清空")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var stage: some View {
        if let page {
            ScrollView([.horizontal, .vertical]) {
                VScreenStage(page: page)
                    .frame(width: page.size.width, height: page.size.height)
                    .shadow(radius: 2)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.secondarySystemBackground))
        } else {
            ContentUnavailableView {
                Label("画布", systemImage: "rectangle.on.rectangle")
            } description: {
                Text("还没有画面。让智能体往这块画布上写点什么，这里就会显示。")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

enum VScreenMode: String, CaseIterable, Identifiable {
    case device
    case canvas

    var id: String { rawValue }

    var title: String {
        switch self {
        case .device: "设备"
        case .canvas: "画布"
        }
    }
}

/// The holder the web view lives in, sized the way the document was laid out: a screen wider or
/// taller than the phone can be panned rather than scaled, so a click lands where the agent
/// measured it.
@MainActor
private struct VScreenStage: UIViewRepresentable {
    let page: VScreenPage

    func makeUIView(context: Context) -> UIView { page.holder }

    func updateUIView(_ view: UIView, context: Context) {
        page.webView.frame = view.bounds
    }
}
