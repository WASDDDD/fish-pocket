import Foundation

/// Everything the virtual screen calls a failure, with the sentence the model reads.
struct VScreenError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// What a virtual screen can do — the one list.
///
/// The engine builds its `vscreen` command, and the tool behind it, from this (`describe`); the
/// dispatcher refuses any operation this does not name; and the arguments are checked here too
/// (`check`), against the same entries. A new screen ability is written here and in
/// `VScreenPage`, and nowhere else.
enum VScreenCatalog {
    struct Action {
        let name: String
        let does: String
        var takes: [String] = []
        var needs: [String] = []
        /// Answers with a picture, which the engine puts in its attachment store.
        var image = false
    }

    struct Param {
        let name: String
        let type: String
        let description: String
        var values: [String]? = nil
    }

    static let description = """
    The conversation's virtual screen: a display this app renders, which you fill with HTML you \
    write, then read, measure, click, type into and photograph. It is not a browser and cannot \
    become one — nothing in it is signed in to anything, its storage is thrown away with the \
    screen, and a link that would leave it is refused — so it is for what you build yourself: a \
    form, a chart, a small interface, a page laid out for a screenshot. Each conversation has its \
    own screen, kept until the conversation ends, and the user can watch it under Workbench → \
    虚拟屏 while you work.

    The screen is laid out in CSS pixels, the same on every phone: 393 x 852 unless `show` gives \
    another size, and `x`/`y` are always in those pixels, measured from the screen's top left. \
    Write a fragment or a whole document; either way it lands in a page that already sets the \
    viewport and a base style (system font, no body margin, box-sizing: border-box). Scripts in \
    it run, so a screen can be interactive, and `eval` runs yours in the same document.
    """

    static let actions: [Action] = [
        Action(name: "show",
               does: "Put HTML on the screen, replacing everything that was there. Answers with the size it laid out at.",
               takes: ["html", "width", "height", "background"], needs: ["html"]),
        Action(name: "read",
               does: "The screen's text, in document order, with its title and size. The cheap way to see what you drew.",
               takes: ["selector"]),
        Action(name: "inspect",
               does: "Measure what matched a CSS selector: box, visibility, text, and the computed styles you name. "
                 + "For why something is the wrong size or in the wrong place.",
               takes: ["selector", "styles"], needs: ["selector"]),
        Action(name: "click",
               does: "Click at a point in CSS pixels, or on the first element a selector matches. Answers with what was clicked.",
               takes: ["x", "y", "selector"]),
        Action(name: "type",
               does: "Type into a field: the one a selector names, or the one you focused by clicking. Sends input and "
                 + "change, and can press Return to submit.",
               takes: ["text", "selector", "enter", "replace"], needs: ["text"]),
        Action(name: "eval",
               does: "Run JavaScript in the screen and answer with what it returns. The script is the body of an async "
                 + "function: `arg` holds what you passed, and `await` works. For anything the other actions do not cover.",
               takes: ["script", "argument"], needs: ["script"]),
        Action(name: "screenshot",
               does: "A picture of the screen as it looks now, which you can see. `fullPage` lays it out at its whole "
                 + "height first, so what is below the fold is in the picture.",
               takes: ["fullPage"], image: true),
        Action(name: "clear",
               does: "Empty the screen and stop whatever it was doing."),
    ]

    static let params: [Param] = [
        Param(name: "html", type: "string",
              description: "The HTML to put on the screen: a fragment, or a whole document."),
        Param(name: "width", type: "integer",
              description: "How wide to lay the screen out, in CSS pixels. It stays that wide for later calls."),
        Param(name: "height", type: "integer",
              description: "How tall to lay the screen out, in CSS pixels. It stays that tall for later calls."),
        Param(name: "background", type: "string",
              description: "A CSS colour behind the document, #FFFFFF by default."),
        Param(name: "selector", type: "string",
              description: "A CSS selector. The first match is used, except in `inspect`, which reports up to 20."),
        Param(name: "styles", type: "strings",
              description: "The CSS properties `inspect` should report. Display, colour, background, font, padding, "
                + "margin, border and position by default."),
        Param(name: "x", type: "integer",
              description: "CSS pixels from the left of the screen."),
        Param(name: "y", type: "integer",
              description: "CSS pixels from the top of the screen."),
        Param(name: "text", type: "string",
              description: "What to type."),
        Param(name: "enter", type: "boolean",
              description: "Press Return after typing, which submits the form the field is in."),
        Param(name: "replace", type: "boolean",
              description: "Replace what the field holds instead of adding to the end."),
        Param(name: "script", type: "string",
              description: "JavaScript: the body of an async function. `return` a JSON-serialisable value."),
        Param(name: "argument", type: "object",
              description: "Plain JSON the script finds in `arg`."),
        Param(name: "fullPage", type: "boolean",
              description: "Photograph the whole document, not just the part that fits the screen."),
    ]

    /// The screen has two halves now — a device somewhere else (`VScreenDeviceCatalog`) and this
    /// canvas — and both are offered by the same `vscreen` capability, so the engine builds one
    /// tool and one command out of the union. Names never collide: the device's words are
    /// `tap`/`swipe`/`launch`, the canvas keeps `click`/`type`/`show`.
    static var everything: [Action] { VScreenDeviceCatalog.actions + actions }
    static var allParams: [Param] { params + VScreenDeviceCatalog.params }

    static var fullDescription: String { VScreenDeviceCatalog.description + "\n\n" + description }

    /// What the engine reads to build its command and tool, and what the dispatcher reads to
    /// decide that an operation exists.
    static let dictionary: [String: Any] = [
        "description": fullDescription,
        "actions": everything.map { action -> [String: Any] in
            [
                "name": action.name,
                "does": action.does,
                "takes": action.takes,
                "needs": action.needs,
                "image": action.image,
            ]
        },
        "params": allParams.map { param -> [String: Any] in
            ["name": param.name, "schema": schema(param)]
        },
    ]

    /// Refuse a call before it reaches the screen: the operation has to be one of ours, the
    /// arguments have to be ones it takes, and each has to be the right kind of thing.
    static func check(_ op: String, _ args: [String: Any]) throws {
        let all = everything
        guard let action = all.first(where: { $0.name == op }) else {
            throw VScreenError("vscreen has no action '\(op)'. Actions: \(all.map(\.name).joined(separator: ", "))")
        }
        for key in args.keys where key != "session" && key != "action" {
            guard action.takes.contains(key) else {
                let home = all.filter { $0.takes.contains(key) }.map(\.name)
                let hint = home.isEmpty ? "" : " `\(key)` goes with \(home.joined(separator: ", ")), not \(op)."
                throw VScreenError("vscreen \(op) does not take '\(key)'.\(hint)")
            }
        }
        for need in action.needs {
            // A device's `x`/`y` are numbers, so "needed" means present and not empty, not
            // "a non-empty string".
            let value = args[need]
            if value == nil || value is NSNull {
                throw VScreenError("vscreen \(op) needs `\(need)`")
            }
            if let text = value as? String, text.isEmpty {
                throw VScreenError("vscreen \(op) needs `\(need)`")
            }
        }
        if op == "click", args["selector"] == nil || args["selector"] is NSNull {
            guard args["x"] != nil, args["y"] != nil else {
                throw VScreenError("vscreen click needs a point (`x` and `y`) or a `selector`")
            }
        }
        for (key, value) in args where key != "session" && key != "action" {
            guard let param = allParams.first(where: { $0.name == key }) else { continue }
            if let problem = mismatch(value, param) {
                throw VScreenError("vscreen \(op): `\(key)` \(problem)")
            }
        }
    }

    private static func schema(_ param: Param) -> [String: Any] {
        var schema: [String: Any] = ["description": param.description]
        switch param.type {
        case "strings":
            schema["type"] = "array"
            schema["items"] = ["type": "string"]
        case "object":
            schema["type"] = "object"
            schema["additionalProperties"] = true
        default:
            schema["type"] = param.type
        }
        if let values = param.values { schema["enum"] = values }
        return schema
    }

    private static func mismatch(_ value: Any, _ param: Param) -> String? {
        if value is NSNull { return nil }
        switch param.type {
        case "string":
            return value is String ? nil : "needs to be a string"
        case "integer":
            if value is Bool { return "needs to be a whole number" }
            guard let number = value as? NSNumber else { return "needs to be a whole number" }
            let double = number.doubleValue
            guard double == double.rounded(), double >= 0 else { return "needs to be a whole number, 0 or more" }
            return nil
        case "boolean":
            return value is Bool ? nil : "needs to be true or false"
        case "strings":
            guard let list = value as? [Any] else { return "needs to be a list of strings" }
            return list.allSatisfy { $0 is String } ? nil : "needs to be a list of strings"
        case "object":
            return value is [String: Any] ? nil : "needs to be an object"
        default:
            return nil
        }
    }
}
