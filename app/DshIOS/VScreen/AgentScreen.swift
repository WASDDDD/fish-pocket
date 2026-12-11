import SwiftUI
import UIKit

/// One conversation's view of the remote screen: the latest picture, and the taps going back.
///
/// The screen itself is an Android phone running Agent-VScreen; this holds nothing but the last
/// frame and a timer that asks for the next one. Taps travel as `act "tap x y"` in the host's own
/// pixels, which is why the picture is laid out at the device's aspect ratio: a point has to mean
/// the same thing on both ends.
@MainActor
@Observable
final class AgentScreen {
    enum Phase: Equatable {
        case idle
        case live
        case failed(String)
    }

    let session: String

    private(set) var phase: Phase = .idle
    private(set) var picture: UIImage?
    private(set) var app: String = ""
    private(set) var caption: String = ""
    /// The device's pixels, as the host reports them.
    private(set) var size: CGSize = CGSize(width: 1080, height: 2400)
    private(set) var busy = false

    private var poll: Task<Void, Never>?

    init(session: String) {
        self.session = session
    }

    var live: Bool { phase == .live }

    func start() {
        guard poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                try? await Task.sleep(for: .milliseconds(1200))
            }
        }
    }

    func stop() {
        poll?.cancel()
        poll = nil
    }

    /// Ask the host for a picture. Also the only way this page learns the app and the size.
    func refresh() async {
        do {
            let (answer, data, _) = try await VScreenAgent.look(session)
            if let data, let image = UIImage(data: data) { picture = image }
            if let screen = answer.screen {
                app = screen.app ?? app
                if let width = screen.width, let height = screen.height, width > 0, height > 0 {
                    size = CGSize(width: width, height: height)
                }
            }
            caption = answer.text
            phase = .live
        } catch let error as VScreenError {
            phase = .failed(error.message)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func tap(x: Double, y: Double) async {
        await send("act \"tap \(Int(x.rounded())) \(Int(y.rounded()))\"")
    }

    /// A drag becomes the direction it went in: the host takes compass words, not endpoints.
    func swipe(from: CGPoint, to: CGPoint) async {
        let dx = to.x - from.x
        let dy = to.y - from.y
        guard max(abs(dx), abs(dy)) >= 12 else {
            await tap(x: from.x, y: from.y)
            return
        }
        let direction = abs(dx) > abs(dy) ? (dx > 0 ? "right" : "left") : (dy > 0 ? "down" : "up")
        await send("act \"swipe \(direction)\"")
    }

    func key(_ name: String) async {
        await send("act \"key \(name)\"")
    }

    func type(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await send("act \"type \(trimmed.replacingOccurrences(of: "\"", with: "\\\""))\"")
    }

    func handoff(_ direction: String) async {
        await send("handoff \(direction)")
    }

    /// Anything the page cannot express in a gesture still goes through the same door: one command
    /// line, one run, one picture back.
    func send(_ command: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let host = VScreenSettings.shared.host
            let answer = try await VScreenLink.run(host, command, session)
            if !answer.ok { caption = answer.text.isEmpty ? (answer.code ?? "") : answer.text }
            await refresh()
        } catch let error as VScreenError {
            phase = .failed(error.message)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

/// One screen per conversation, kept while the app is open, so switching tabs does not restart the
/// stream or lose the last frame.
@MainActor
@Observable
final class AgentScreenStore {
    static let shared = AgentScreenStore()

    private(set) var screens: [String: AgentScreen] = [:]

    func screen(for session: String) -> AgentScreen {
        if let existing = screens[session] { return existing }
        let screen = AgentScreen(session: session)
        screens[session] = screen
        if screens.count > 2, let stale = screens.keys.first(where: { $0 != session }) {
            screens[stale]?.stop()
            screens.removeValue(forKey: stale)
        }
        return screen
    }

    func existing(_ session: String) -> AgentScreen? { screens[session] }
}
