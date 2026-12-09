import Foundation

/// `NameCheck`: only a plain answer that a text cannot be used stops it; no account, an error or no
/// answer lets it through. A text being saved is asked about every time; its answer is kept by a
/// hash, and holds when the service cannot be asked. A group whose own name cannot be used is named
/// after its members again, each name asked about once.
@main
enum NameCheckTests {
    /// The service stand-in: what it answers for each name, and every name it was asked about.
    actor Service {
        var answers: [String: NameCheck.Answer]
        private(set) var asked: [String] = []
        init(_ answers: [String: NameCheck.Answer]) { self.answers = answers }
        func ask(_ kind: NameCheck.Kind, _ name: String) -> NameCheck.Answer {
            asked.append("\(kind.rawValue):\(name)")
            return answers[name] ?? .usable(true)
        }
        func set(_ name: String, _ answer: NameCheck.Answer) { answers[name] = answer }
    }

    final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_000_000)
    }

    /// `precondition` takes no `await`: this does, and names the line that failed.
    static func expect(_ holds: Bool, line: Int = #line) {
        if !holds { fatalError("NameCheckTests: line \(line)") }
    }

    static func main() async {
        let folder = FileManager.default.temporaryDirectory.appending(path: "name-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "name-checks.json")
        let clock = Clock()
        let service = Service([
            "坏名字": .usable(false),
            "没账号": .unavailable,
            "出错了": .failed,
        ])
        func checker() -> NameCheck {
            NameCheck(file: file, now: { clock.now }) { kind, name in await service.ask(kind, name) }
        }
        let check = checker()

        // Let through: no account, a failed call, an empty name (not asked at all).
        expect(await check.usable("没账号", kind: .group))
        expect(await check.usable("出错了", kind: .group))
        expect(await check.usable("  ", kind: .group))
        expect(await service.asked == ["group:没账号", "group:出错了"])
        // What was not answered is asked again the next time.
        expect(await check.usable("出错了", kind: .group))
        expect(await service.asked.filter { $0 == "group:出错了" }.count == 2)

        // A plain no stops the name. Saving asks every time.
        expect(await !check.usable("坏名字", kind: .group))
        expect(await !check.usable(" 坏名字\n", kind: .group))
        expect(await check.usable("好名字", kind: .bot))
        expect(await check.usable("好名字", kind: .bot))
        expect(await service.asked.filter { $0 == "group:坏名字" }.count == 2)
        expect(await service.asked.filter { $0 == "bot:好名字" }.count == 2)
        // A group's answer is not a Bot's.
        _ = await check.usable("坏名字", kind: .bot)
        expect(await service.asked.contains("bot:坏名字"))
        // The other texts are asked about by their own kind.
        expect(await !check.usable("坏名字", kind: .botInstructions))
        expect(await service.asked.contains("bot_instructions:坏名字"))
        expect(NameCheck.Kind.bot.isName && NameCheck.Kind.group.isName && !NameCheck.Kind.groupNotice.isName)

        // Kept on this device by a hash only, and read back by a new checker: what the service said
        // holds when it cannot be asked.
        let stored = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        expect(!stored.isEmpty && !stored.contains("坏名字") && !stored.contains("好名字"))
        let offline = checker()
        await service.set("坏名字", .failed)
        await service.set("好名字", .unavailable)
        expect(await !offline.usable("坏名字", kind: .group))
        expect(await offline.usable("好名字", kind: .bot))
        await service.set("坏名字", .usable(false))
        // What it says now wins: a review switched on there holds at once.
        let reopened = checker()
        await service.set("好名字", .usable(false))
        expect(await !reopened.usable("好名字", kind: .bot))
        await service.set("好名字", .usable(true))
        expect(await reopened.usable("好名字", kind: .bot))

        // In passing: a group with a name that cannot be used is to be renamed; one named after its
        // members is not asked about; a known name is not asked about again.
        let groups: [(id: String, name: String, named: Bool)] = [
            (id: "g1", name: "坏名字", named: true),
            (id: "g2", name: "大肥鱼、研究员", named: false),
            (id: "g3", name: "好群名", named: true),
            (id: "g4", name: "没账号", named: true),
        ]
        expect(await reopened.groupsToRename(groups) == ["g1"])
        expect(await !service.asked.contains("group:大肥鱼、研究员"))
        let afterFirstPass = await service.asked.count
        expect(await reopened.groupsToRename(groups) == ["g1"])
        // Only the name with no account behind it is asked about again: no answer was kept for it.
        expect(await Array(service.asked.dropFirst(afterFirstPass)) == ["group:没账号"])

        // A failed call in passing: the next names wait a while, then are asked.
        let pass = checker()
        await service.set("新群名", .usable(false))
        expect(await pass.groupsToRename([(id: "g5", name: "出错了", named: true)]).isEmpty)
        let paused = await service.asked.count
        expect(await pass.groupsToRename([(id: "g6", name: "新群名", named: true)]).isEmpty)
        expect(await service.asked.count == paused)
        // A name the user is saving is asked about all the same.
        expect(await !pass.usable("新群名", kind: .group))
        await service.set("又一个", .usable(false))
        clock.now = clock.now.addingTimeInterval(NameCheck.pause + 1)
        expect(await pass.groupsToRename([(id: "g7", name: "又一个", named: true)]) == ["g7"])

        // A save that failed: the name went through, and the pass right after does not ask again.
        let saved = checker()
        expect(await saved.usable("出错了", kind: .group))
        let afterSave = await service.asked.count
        expect(await saved.groupsToRename([(id: "g8", name: "出错了", named: true)]).isEmpty)
        expect(await service.asked.count == afterSave)

        print("let through, a plain no, asked on every save, kept by hash, groups to rename, waiting after a failure passed")
    }
}
