import Foundation

// What the virtual screen takes and refuses (`app/DshIOS/VScreen/VScreenCatalog.swift`): the same
// list the engine builds its `vscreen` command from, so a mistake here is a mistake in the tool.
// Run with `scripts/test-swift-units.sh`.

@main
enum VScreenCatalogTests {
    static func main() {
        var failures = 0
        func expect<T: Equatable>(_ value: T, _ wanted: T, _ what: String) {
            if value == wanted { print("ok   \(what)") } else { failures += 1; print("FAIL \(what): \(value) ≠ \(wanted)") }
        }
        func accepts(_ op: String, _ args: [String: Any], _ what: String) {
            do {
                try VScreenCatalog.check(op, args)
                print("ok   \(what)")
            } catch {
                failures += 1
                print("FAIL \(what): \((error as? VScreenError)?.message ?? "\(error)")")
            }
        }
        func refuses(_ op: String, _ args: [String: Any], mentioning phrase: String, _ what: String) {
            do {
                try VScreenCatalog.check(op, args)
                failures += 1
                print("FAIL \(what): accepted")
            } catch {
                let message = (error as? VScreenError)?.message ?? "\(error)"
                if message.localizedCaseInsensitiveContains(phrase) { print("ok   \(what)") }
                else { failures += 1; print("FAIL \(what): said \"\(message)\"") }
            }
        }

        // The catalog itself: one list, so the counts are part of the contract.
        expect(VScreenCatalog.actions.count, 9, "nine actions")
        expect(VScreenCatalog.actions.filter { $0.image }.map(\.name), ["look"], "only a look is a picture")
        expect(VScreenCatalog.params.count, 9, "nine parameters")
        expect(VScreenCatalog.description.contains("second Android screen"), true, "the screen is described as another phone's")
        let named = Set(VScreenCatalog.params.map(\.name))
        expect(VScreenCatalog.actions.allSatisfy { $0.takes.allSatisfy(named.contains) }, true,
               "every parameter an action takes is declared")

        // The whole surface, by name, so an action cannot quietly disappear.
        expect(Set(VScreenCatalog.actions.map(\.name)),
               ["launch", "act", "look", "collect", "tasks", "handoff", "ask", "status", "codes"],
               "the nine action names")

        // What it accepts.
        accepts("launch", ["app": "设置"], "launch by name")
        accepts("launch", ["app": "com.android.settings", "reuse": true], "launch by package, reusing the task")
        accepts("act", ["steps": "tap 搜索; type 蓝牙; key enter"], "a sequence of steps")
        accepts("act", ["steps": "tap #3", "stop": "text:到货", "watch": "notify"], "with a stop condition")
        accepts("look", [:], "look with nothing")
        accepts("look", ["region": "0,0,540,1200"], "look at one region")
        accepts("collect", ["pages": 3], "collect three pages")
        accepts("tasks", [:], "the open tasks")
        accepts("handoff", ["direction": "out"], "handing the app to the user")
        accepts("ask", ["text": "点哪个"], "asking the user to point")
        accepts("status", [:], "status")
        accepts("codes", [:], "the codes table")

        // What it refuses.
        refuses("screenshot", [:], mentioning: "no action", "an action that is the old canvas's")
        refuses("launch", [:], mentioning: "app", "launch without an app")
        refuses("launch", ["app": "设置", "x": 1], mentioning: "x", "a parameter launch does not take")
        refuses("act", ["steps": "  "], mentioning: "steps", "an empty sequence")
        refuses("handoff", ["direction": "sideways"], mentioning: "sideways", "a direction that is not one of the four")
        refuses("collect", ["pages": 99], mentioning: "pages", "more pages than the cap")
        refuses("collect", ["pages": "three"], mentioning: "pages", "a page count that is not a number")
        refuses("look", ["region": 1], mentioning: "region", "a region that is not a string")

        // The command line each action becomes: quoting is ours, so it is worth pinning down.
        expect(VScreenActions.command("launch", ["app": "设置"]), "launch \"设置\"", "launch is quoted")
        expect(VScreenActions.command("launch", ["app": "微信", "reuse": true]), "launch \"微信\" --keep",
               "reuse adds --keep")
        expect(VScreenActions.command("act", ["steps": "tap 搜索"]), "act \"tap 搜索\"", "steps travel as one quoted argument")
        expect(VScreenActions.command("act", ["steps": "tap \"a\"", "watch": "wake"]),
               "act \"tap \\\"a\\\"\" --keep wake", "inner quotes are escaped")
        expect(VScreenActions.command("look", [:]), "look", "look alone")
        expect(VScreenActions.command("look", ["region": "0,0,10,10"]), "look --region \"0,0,10,10\"",
               "a region becomes --region")
        expect(VScreenActions.command("collect", ["pages": 2]), "collect --pages 2", "pages become --pages")
        expect(VScreenActions.command("handoff", ["direction": "park"]), "handoff park", "the direction is bare")
        expect(VScreenActions.command("status", [:]), "status", "status is itself")

        if failures == 0 { print("\nall checks passed") } else { print("\n\(failures) failure(s)") }
        exit(failures == 0 ? 0 : 1)
    }
}
