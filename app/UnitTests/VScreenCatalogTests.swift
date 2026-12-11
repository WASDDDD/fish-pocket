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

        // The catalog itself: one list, so the counts are part of the contract. Nine actions work
        // with nothing set up; nine more need a phone running Agent-VScreen.
        expect(VScreenCatalog.actions.count, 18, "eighteen actions")
        expect(VScreenCatalog.actions.filter { $0.image }.map(\.name), ["screenshot", "look"],
               "a screenshot of this screen, a look at the other one")
        expect(VScreenCatalog.params.count, 15, "fifteen parameters")
        expect(VScreenCatalog.description.contains("phone-sized screen inside this app"), true,
               "the screen on this phone is described first")
        expect(VScreenCatalog.description.contains("other phone's real screen"), true,
               "and the other phone after it")
        let named = Set(VScreenCatalog.params.map(\.name))
        expect(VScreenCatalog.actions.allSatisfy { $0.takes.allSatisfy(named.contains) }, true,
               "every parameter an action takes is declared")

        // The whole surface, by name, so an action cannot quietly disappear.
        expect(VScreenActions.web.map(\.name),
               ["open", "read", "tap", "type", "scroll", "keys", "back", "home", "screenshot"],
               "the nine actions of the screen on this phone")
        expect(VScreenActions.host.map(\.name),
               ["launch", "act", "look", "collect", "tasks", "handoff", "ask", "status", "codes"],
               "the nine actions of the screen on another phone")
        expect(VScreenActions.isWeb("open"), true, "open is this phone's")
        expect(VScreenActions.isHost("launch"), true, "launch is the other phone's")
        expect(VScreenActions.isWeb("launch"), false, "and the halves do not overlap")

        // What it accepts, this phone's half.
        accepts("open", ["app": "小红书"], "open an app by name")
        accepts("open", ["url": "https://example.com"], "open an address")
        accepts("read", [:], "read the screen")
        accepts("tap", ["index": 3], "tap a numbered element")
        accepts("tap", ["x": 120, "y": 640], "tap a point")
        accepts("type", ["text": "蓝牙耳机"], "type where the keyboard is")
        accepts("type", ["text": "x", "index": 2], "type into a numbered field")
        accepts("scroll", ["way": "down", "pages": 2], "scroll two pages down")
        accepts("keys", ["key": "enter"], "press enter")
        accepts("back", [:], "go back")
        accepts("home", [:], "clear the screen")
        accepts("screenshot", [:], "a picture of the screen")

        // What it accepts, the other phone's half.
        accepts("launch", ["app": "设置"], "launch by name")
        accepts("launch", ["app": "com.android.settings", "reuse": true], "launch by package, reusing the task")
        accepts("act", ["steps": "tap 搜索; type 蓝牙; key enter"], "a sequence of steps")
        accepts("act", ["steps": "tap #3", "stop": "text:到货", "watch": "notify"], "with a stop condition")
        accepts("look", [:], "look with nothing")
        accepts("look", ["region": "0,0,540,1200"], "look at one region")
        accepts("collect", ["pages": 3], "collect three pages")
        accepts("handoff", ["direction": "out"], "handing the app to the user")
        accepts("ask", ["text": "点哪个"], "asking the user to point")

        // What it refuses.
        refuses("inspect", [:], mentioning: "no action", "an action that was the old canvas's")
        refuses("open", [:], mentioning: "url", "open with nothing to open")
        refuses("tap", [:], mentioning: "index", "tap with no element and no point")
        refuses("tap", ["x": 10], mentioning: "x", "tap without a y")
        refuses("type", [:], mentioning: "text", "type without anything to type")
        refuses("type", ["text": "x", "index": "two"], mentioning: "index", "an index that is not a number")
        refuses("scroll", ["way": "sideways"], mentioning: "one of", "a way that is neither up nor down")
        refuses("keys", ["key": "ctrl"], mentioning: "one of", "a key that is not one of the six")
        refuses("launch", [:], mentioning: "app", "launch without an app")
        refuses("launch", ["app": "设置", "x": 1], mentioning: "x", "a parameter launch does not take")
        refuses("act", ["steps": "  "], mentioning: "steps", "an empty sequence")
        refuses("handoff", ["direction": "sideways"], mentioning: "one of", "a direction that is not one of the four")
        refuses("collect", ["pages": 99], mentioning: "pages", "more pages than the cap")
        refuses("collect", ["pages": "three"], mentioning: "pages", "a page count that is not a number")
        refuses("look", ["region": 1], mentioning: "region", "a region that is not a string")

        // The command line a host action becomes: quoting is ours, so it is worth pinning down.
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
