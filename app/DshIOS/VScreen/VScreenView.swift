import SwiftUI

/// Workbench → 虚拟屏: the screen the agent draws on, at its own size, and the place the user
/// watches it.
///
/// The stage is live rather than a picture of one: a tap in it is the user's own, so a form the
/// agent put up can be filled in by hand as well, and what the agent does next is worked out
/// against the document as it stands.
@MainActor
struct WorkbenchVScreen: View {
    let session: String

    private var store: VScreenStore { VScreenAgent.screens }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Divider()
            stage
        }
        .background(Color(.systemBackground))
        .onAppear { store.watch(session) }
        .onDisappear {
            store.watch(nil)
            // Back behind the window, where it keeps working while the tab is closed.
            store.existing(session)?.attach()
        }
    }

    private var page: VScreenPage? { store.existing(session) }

    private var title: String {
        guard let title = page?.title, !title.isEmpty else { return "虚拟屏" }
        return title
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
                Label("虚拟屏", systemImage: "rectangle.on.rectangle")
            } description: {
                Text("还没有画面。让智能体往这块屏上写点什么，这里就会显示。")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
