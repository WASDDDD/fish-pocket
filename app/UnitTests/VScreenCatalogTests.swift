import Foundation

// What a virtual screen takes and refuses (`app/DshIOS/VScreen/VScreenCatalog.swift`): the same
// list the engine builds its `vscreen` command from, so a mistake here is a mistake in the tool.
// Run with `scripts/test-swift-units.sh`.

@main
enum VScreenCatalogTests {
    static func main() {
        var failures = 0
        func expect(_ value: Bool, _ wanted: Bool, _ what: String) {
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
        expect(VScreenCatalog.actions.count, 8, "eight actions")
        expect(VScreenCatalog.actions.filter { $0.image }.map(\.name), ["screenshot"], "only a screenshot is a picture")
        expect(VScreenCatalog.params.count, 14, "fourteen parameters")
        expect(VScreenCatalog.description.contains("393 x 852"), true, "the size is stated to the model")
        let named = Set(VScreenCatalog.params.map(\.name))
        let stray = VScreenCatalog.actions.flatMap { $0.takes + $0.needs }.filter { !named.contains($0) }
        expect(stray, [], "every argument an action names is a declared parameter")
        let unreachable = VScreenCatalog.params.map(\.name)
            .filter { name in !VScreenCatalog.actions.contains { $0.takes.contains(name) } }
        expect(unreachable, [], "every parameter is taken by some action")

        // What it accepts.
        accepts("show", ["html": "<p>hi</p>"], "a fragment on the screen")
        accepts("show", ["html": "<p>hi</p>", "width": 393, "height": 852, "background": "#0b0b0b"], "a sized screen")
        accepts("show", ["html": "<p>hi</p>", "session": "s1"], "the session a command adds")
        accepts("read", [:], "the whole screen read")
        accepts("read", ["selector": "table"], "part of it read")
        accepts("inspect", ["selector": ".row", "styles": ["display", "height"]], "an element measured")
        accepts("click", ["x": 10, "y": 20], "a click at a point")
        accepts("click", ["selector": "#go"], "a click on an element")
        accepts("type", ["text": "hello", "enter": true, "replace": true], "typing that submits")
        accepts("eval", ["script": "return document.title", "argument": ["a": 1]], "a script with an argument")
        accepts("screenshot", [:], "a picture of the screen")
        accepts("screenshot", ["fullPage": true], "a picture of the whole page")
        accepts("clear", [:], "emptying it")

        // What it refuses, and how it says so.
        refuses("show", [:], mentioning: "needs `html`", "HTML is required")
        refuses("show", ["html": ""], mentioning: "needs `html`", "empty HTML is not HTML")
        refuses("show", ["html": "x", "selector": "#a"], mentioning: "goes with", "an argument for another action")
        refuses("click", [:], mentioning: "point", "a click needs a target")
        refuses("click", ["selector": NSNull()], mentioning: "point", "a null selector is no selector")
        refuses("type", [:], mentioning: "needs `text`", "typing needs text")
        refuses("inspect", ["styles": ["color"]], mentioning: "needs `selector`", "measuring needs a selector")
        refuses("eval", [:], mentioning: "needs `script`", "a script is required")
        refuses("draw", [:], mentioning: "no action", "an action this build does not have")
        refuses("show", ["html": "x", "width": 3.5], mentioning: "whole number", "a fractional width")
        refuses("show", ["html": "x", "width": -1], mentioning: "whole number", "a negative width")
        refuses("show", ["html": "x", "width": true], mentioning: "whole number", "a truth value for a number")
        refuses("type", ["text": "hi", "enter": "yes"], mentioning: "true or false", "a string for a boolean")
        refuses("inspect", ["selector": "p", "styles": "color"], mentioning: "list of strings", "a bare string for a list")
        refuses("eval", ["script": "1", "argument": [1, 2]], mentioning: "object", "an array for an object")


        // The device half (`VScreenDeviceCatalog.swift`): the same list, one screen further away.
        expect(VScreenDeviceCatalog.actions.count, 12, "twelve device actions")
        expect(VScreenDeviceCatalog.actions.filter { $0.image }.map(\.name), ["capture"], "a capture is the device's picture")
        expect(VScreenCatalog.everything.count, VScreenCatalog.actions.count + VScreenDeviceCatalog.actions.count,
               "the engine sees both halves")
        expect(VScreenCatalog.fullDescription.contains("second phone"), true, "the device half is described first")

        let canvasNames = Set(VScreenCatalog.actions.map(\.name))
        let deviceNames = Set(VScreenDeviceCatalog.actions.map(\.name))
        expect(canvasNames.isDisjoint(with: deviceNames), true, "no action name is in both halves")

        let everyParam = Set(VScreenCatalog.allParams.map(\.name))
        let deviceStray = VScreenDeviceCatalog.actions.flatMap { $0.takes + $0.needs }.filter { !everyParam.contains($0) }
        expect(deviceStray, [], "every device argument is a declared parameter")

        accepts("tap", ["x": 540, "y": 1200], "a tap at a point")
        accepts("swipe", ["x": 540, "y": 1800, "x2": 540, "y2": 600, "duration": 300], "a scroll")
        accepts("capture", ["session": "s1"], "a picture of the device")
        accepts("launch", ["package": "com.xingin.xhs"], "opening an app")
        accepts("connect", ["url": "http://192.168.1.20:8787", "token": "abc"], "pointing at a host")
        refuses("tap", ["x": 540], mentioning: "needs `y`", "a tap needs both numbers")
        refuses("swipe", ["x": 1, "y": 2, "x2": 3], mentioning: "needs `y2`", "a swipe needs both ends")
        refuses("launch", [:], mentioning: "needs `package`", "launching needs a package")
        refuses("text", [:], mentioning: "needs `text`", "typing needs something to type")
        refuses("tap", ["x": 1, "y": 2, "html": "<p>"], mentioning: "goes with", "a canvas argument on a device action")

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all passed")
    }
}
