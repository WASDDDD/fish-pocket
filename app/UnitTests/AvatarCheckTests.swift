import Foundation

/// `AvatarCheck`: only a plain answer that a photo cannot be used stops it; an error or no answer
/// lets it through and is asked again next time. A photo is asked about once per kind, and its
/// answer is kept by a hash.
@main
enum AvatarCheckTests {
    /// The service stand-in: what it answers for each picture, and every picture it was asked about.
    actor Service {
        let answers: [String: NameCheck.Answer]
        private(set) var asked: [String] = []
        init(_ answers: [String: NameCheck.Answer]) { self.answers = answers }
        func ask(_ kind: AvatarCheck.Kind, _ picture: String) -> NameCheck.Answer {
            asked.append("\(kind.rawValue):\(picture)")
            return answers[picture] ?? .usable(true)
        }
    }

    /// `precondition` takes no `await`: this does, and names the line that failed.
    static func expect(_ holds: Bool, line: Int = #line) {
        if !holds { fatalError("AvatarCheckTests: line \(line)") }
    }

    static func main() async {
        let folder = FileManager.default.temporaryDirectory.appending(path: "avatar-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "avatar-checks.json")
        let bad = "data:image/jpeg;base64,BAD", good = "data:image/jpeg;base64,GOOD"
        let service = Service([bad: .usable(false), "data:image/jpeg;base64,ERR": .failed, "data:image/jpeg;base64,NONE": .unavailable])
        func checker() -> AvatarCheck { AvatarCheck(file: file) { kind, picture in await service.ask(kind, picture) } }
        let check = checker()

        // Let through: an error, no answer (a service without the call), nothing to check.
        expect(await check.usable("data:image/jpeg;base64,ERR", kind: .bot))
        expect(await check.usable("data:image/jpeg;base64,NONE", kind: .group))
        expect(await check.usable("", kind: .bot))
        // Not kept: asked again the next time.
        expect(await check.usable("data:image/jpeg;base64,ERR", kind: .bot))
        expect(await service.asked.filter { $0 == "bot:data:image/jpeg;base64,ERR" }.count == 2)

        // A plain no stops the photo; answers are kept, per kind.
        expect(await !check.usable(bad, kind: .bot))
        expect(await !check.usable(bad, kind: .bot))
        expect(await check.usable(good, kind: .group))
        expect(await check.usable(good, kind: .group))
        expect(await service.asked.filter { $0 == "bot:\(bad)" }.count == 1)
        expect(await service.asked.filter { $0 == "group:\(good)" }.count == 1)
        _ = await check.usable(bad, kind: .group)
        expect(await service.asked.contains("group:\(bad)"))

        // Kept on this device by a hash only, and read back by a new checker.
        let stored = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        expect(!stored.isEmpty && !stored.contains("BAD") && !stored.contains("GOOD"))
        let reopened = checker()
        let before = await service.asked.count
        expect(await !reopened.usable(bad, kind: .bot))
        expect(await reopened.usable(good, kind: .group))
        expect(await service.asked.count == before)

        print("let through, a plain no, kept by hash per kind, asked once passed")
    }
}
