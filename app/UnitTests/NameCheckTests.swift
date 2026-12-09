import Foundation

/// `NameCheck`: only a plain answer that a text cannot be used stops it; no account, an error or no
/// answer lets it through. A text being saved is asked about every time; its answer is kept by a
/// hash, and holds when the service cannot be asked. A group whose own name cannot be used is named
/// after its members again, each name asked about once.
@main
enum NameCheckTests {
    /// The service stand-in: what it answers for each text, every text it was asked about, and how
    /// many calls. A call fails or has no account when any of its texts does.
    enum Reply: Sendable { case ok, no, unavailable, failed }
    actor Service {
        var answers: [String: Reply]
        private(set) var asked: [String] = []
        private(set) var calls = 0
        private(set) var scenes: [ReviewScene] = []
        init(_ answers: [String: Reply]) { self.answers = answers }
        func ask(_ items: [NameCheck.Item], _ scene: ReviewScene) -> NameCheck.Answer {
            calls += 1
            scenes.append(scene)
            asked += items.map { "\($0.kind.rawValue):\($0.text)" }
            let replies = items.map { answers[$0.text] ?? .ok }
            if replies.contains(.failed) { return .failed }
            if replies.contains(.unavailable) { return .unavailable }
            return .refused(Set(zip(items, replies).filter { $0.1 == .no }.map(\.0.kind)))
        }
        func set(_ text: String, _ reply: Reply) { answers[text] = reply }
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
            "坏名字": .no,
            "没账号": .unavailable,
            "出错了": .failed,
        ])
        func checker() -> NameCheck {
            NameCheck(file: file, now: { clock.now }) { items, scene in await service.ask(items, scene) }
        }
        let check = checker()

        // Let through: no account, a failed call, an empty name (not asked at all).
        expect(await check.usable("没账号", kind: .group, scene: .botProfile))
        expect(await check.usable("出错了", kind: .group, scene: .botProfile))
        expect(await check.usable("  ", kind: .group, scene: .botProfile))
        expect(await service.asked == ["group:没账号", "group:出错了"])
        // What was not answered is asked again the next time.
        expect(await check.usable("出错了", kind: .group, scene: .botProfile))
        expect(await service.asked.filter { $0 == "group:出错了" }.count == 2)

        // A plain no stops the name. Saving asks every time.
        expect(await !check.usable("坏名字", kind: .group, scene: .botProfile))
        expect(await !check.usable(" 坏名字\n", kind: .group, scene: .botProfile))
        expect(await check.usable("好名字", kind: .bot, scene: .botProfile))
        expect(await check.usable("好名字", kind: .bot, scene: .botProfile))
        expect(await service.asked.filter { $0 == "group:坏名字" }.count == 2)
        expect(await service.asked.filter { $0 == "bot:好名字" }.count == 2)
        // A group's answer is not a Bot's.
        _ = await check.usable("坏名字", kind: .bot, scene: .botProfile)
        expect(await service.asked.contains("bot:坏名字"))
        // The other texts are asked about by their own kind.
        expect(await !check.usable("坏名字", kind: .botInstructions, scene: .botProfile))
        expect(await service.asked.contains("bot_instructions:坏名字"))
        // Scene codes: lowercase snake_case, one per place.
        let codes = ReviewScene.allCases.map(\.rawValue)
        expect(Set(codes).count == codes.count && codes.allSatisfy { $0.range(of: "^[a-z]+(_[a-z]+)*$", options: .regularExpression) != nil })
        expect(NameCheck.Kind.bot.isName && NameCheck.Kind.group.isName && !NameCheck.Kind.groupNotice.isName)
        expect(NameCheck.Kind.groupBrief.ofTeam && !NameCheck.Kind.workspaceName.ofTeam && NameCheck.Kind.workspaceName.isLabel)

        // Texts saved together: one call; the answer names the kinds turned down, and each is kept.
        let calls = await service.calls
        let refused = await check.refused([(.bot, "研究员"), (.botRole, "坏名字"), (.botInstructions, "  "), (.botBrief, "整理新闻")], scene: .botCreate)
        expect(refused == [.botRole])
        expect(await service.calls == calls + 1)
        expect(await Array(service.asked.suffix(3)) == ["bot:研究员", "bot_role:坏名字", "bot_brief:整理新闻"])
        // Each call says where it was asked from.
        expect(await service.scenes.last == .botCreate)
        expect(await check.refused([(.groupNotice, " "), (.schedulePrompt, "")], scene: .botCreate).isEmpty)
        expect(await service.calls == calls + 1)

        // Kept on this device by a hash only, and read back by a new checker: what the service said
        // holds when it cannot be asked.
        let stored = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        expect(!stored.isEmpty && !stored.contains("坏名字") && !stored.contains("好名字"))
        let offline = checker()
        await service.set("坏名字", .failed)
        await service.set("好名字", .unavailable)
        // When the service cannot be asked, what it said before about each text holds.
        expect(await offline.refused([(.bot, "研究员"), (.botRole, "坏名字")], scene: .botCreate) == [.botRole])
        expect(await !offline.usable("坏名字", kind: .group, scene: .botProfile))
        expect(await offline.usable("好名字", kind: .bot, scene: .botProfile))
        await service.set("坏名字", .no)
        // What it says now wins: a review switched on there holds at once.
        let reopened = checker()
        await service.set("好名字", .no)
        expect(await !reopened.usable("好名字", kind: .bot, scene: .botProfile))
        await service.set("好名字", .ok)
        expect(await reopened.usable("好名字", kind: .bot, scene: .botProfile))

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
        expect(await service.scenes.last == .groupNames)

        // A failed call in passing: the next names wait a while, then are asked.
        let pass = checker()
        await service.set("新群名", .no)
        expect(await pass.groupsToRename([(id: "g5", name: "出错了", named: true)]).isEmpty)
        let paused = await service.asked.count
        expect(await pass.groupsToRename([(id: "g6", name: "新群名", named: true)]).isEmpty)
        expect(await service.asked.count == paused)
        // A name the user is saving is asked about all the same.
        expect(await !pass.usable("新群名", kind: .group, scene: .botProfile))
        await service.set("又一个", .no)
        clock.now = clock.now.addingTimeInterval(NameCheck.pause + 1)
        expect(await pass.groupsToRename([(id: "g7", name: "又一个", named: true)]) == ["g7"])

        // A save that failed: the name went through, and the pass right after does not ask again.
        let saved = checker()
        expect(await saved.usable("出错了", kind: .group, scene: .botProfile))
        let afterSave = await service.asked.count
        expect(await saved.groupsToRename([(id: "g8", name: "出错了", named: true)]).isEmpty)
        expect(await service.asked.count == afterSave)

        print("let through, a plain no, texts saved together in one call, asked on every save, kept by hash, groups to rename, waiting after a failure passed")
    }
}
