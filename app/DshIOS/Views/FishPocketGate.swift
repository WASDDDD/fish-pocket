import SwiftUI
import UIKit

/// What the mainland edition does only with a Fish Pocket account: reporting what the AI made, and
/// naming a Bot or a group, writing its other texts or giving one a photo (all checked by the Fish
/// Pocket service first).
/// Signed out, a card says why, and 登录 opens the Fish Pocket page over whatever is on screen; it
/// closes by itself once the account is in (and its number bound, when the service asks for one).
@MainActor
enum FishPocketGate {
    enum Reason {
        case report, name, text, avatar

        var title: String {
            switch self {
            case .report: String(localized: "登录后才能举报")
            case .name: String(localized: "登录后才能保存名字")
            case .text: String(localized: "登录后才能保存")
            case .avatar: String(localized: "登录后才能使用照片")
            }
        }

        var line: String {
            switch self {
            case .report: String(localized: "举报需要登录 Fish Pocket 账号，方便我们核实情况，并把处理结果告诉你。")
            case .name: String(localized: "Bot 和群聊的名字要先经过 Fish Pocket 的内容审核，需要登录 Fish Pocket 账号。")
            case .text: String(localized: "Bot 和群聊的资料要先经过 Fish Pocket 的内容审核，需要登录 Fish Pocket 账号。")
            case .avatar: String(localized: "照片头像要先经过 Fish Pocket 的内容审核，需要登录 Fish Pocket 账号。")
            }
        }
    }

    /// Whether to go on: signed in already, nothing asks for it (the other edition, a build without
    /// the service), or signed in just now. False when the user leaves it.
    static func signedIn(_ app: AppModel, for reason: Reason) async -> Bool {
        let account = app.fishPocket
        guard Edition.isMainland, account.available, !account.signedIn else { return true }
        guard await NoticeCard.ask(
            title: reason.title,
            points: [.init(symbol: "person.crop.circle", text: reason.line)],
            confirm: String(localized: "登录")) else { return false }
        await signIn(app)
        return account.signedIn
    }

    /// The Fish Pocket page, until it is closed.
    private static func signIn(_ app: AppModel) async {
        guard let top = Wellbeing.topController() else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let host = ClosingHost(rootView: AnyView(EmptyView()))
            host.closed = { continuation.resume() }
            host.rootView = AnyView(FishPocketGateSheet { [weak host] in host?.dismiss(animated: true) }.environment(app))
            host.modalPresentationStyle = .pageSheet
            top.present(host, animated: true)
        }
    }

    /// Tells once that it has gone, however it went (✕, a swipe, signed in).
    private final class ClosingHost: UIHostingController<AnyView> {
        var closed: (() -> Void)?

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            guard isBeingDismissed || presentingViewController == nil else { return }
            closed?()
            closed = nil
        }
    }
}

extension NameCheck.Kind {
    /// Why saving a text of this kind asks for the account.
    @MainActor var gate: FishPocketGate.Reason { isName ? .name : .text }

    /// What is said under a text of this kind the service turned down.
    var refusal: LocalizedStringKey {
        switch self {
        case .group, .bot: "这个名字不能用，换一个吧"
        case .botRole: "这个角色不能用，换一个吧"
        case .botInstructions, .botBrief, .groupNotice: "这段文字不能用，改一下吧"
        }
    }
}

/// The Fish Pocket page as `FishPocketGate` shows it: it closes itself once the account can be
/// used, so the user is back where they were.
private struct FishPocketGateSheet: View {
    @Environment(AppModel.self) private var app
    let close: () -> Void

    private var ready: Bool { app.fishPocket.signedIn && !app.fishPocket.phoneRequired }

    var body: some View {
        NavigationStack {
            FishPocketPage().closeButton(action: close)
        }
        .inkTint()
        .sheetNotices()
        .task(id: ready) {
            guard ready else { return }
            // A moment to see the account come in.
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            close()
        }
    }
}
