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
/// (`check`), against the same entries. The actions themselves live in `VScreenActions`, in two
/// halves: what the screen on this phone does, and what the optional Android host does.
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

    static var description: String { VScreenActions.webDescription + "\n\n" + VScreenActions.hostDescription }
    static var actions: [Action] { VScreenActions.web + VScreenActions.host }
    static var params: [Param] { merged(VScreenActions.webParams + VScreenActions.hostParams) }

    /// One entry per name: a parameter both halves use is described once.
    private static func merged(_ params: [Param]) -> [Param] {
        var seen = Set<String>()
        var out: [Param] = []
        for param in params where !seen.contains(param.name) {
            seen.insert(param.name)
            out.append(param)
        }
        return out
    }

    /// What the engine reads to build its command and tool, and what the dispatcher reads to
    /// decide that an operation exists.
    static let dictionary: [String: Any] = [
        "description": VScreenActions.webDescription + "\n\n" + VScreenActions.hostDescription,
        "actions": (VScreenActions.web + VScreenActions.host).map { action -> [String: Any] in
            [
                "name": action.name,
                "does": action.does,
                "takes": action.takes,
                "needs": action.needs,
                "image": action.image,
            ]
        },
        "params": merged(VScreenActions.webParams + VScreenActions.hostParams).map { param -> [String: Any] in
            ["name": param.name, "schema": schema(param)]
        },
    ]

    /// Refuse a call before it reaches the host: the operation has to be one of ours, the
    /// arguments have to be ones it takes, and each has to be the right kind of thing.
    static func check(_ op: String, _ args: [String: Any]) throws {
        let actions = VScreenActions.web + VScreenActions.host
        guard let action = actions.first(where: { $0.name == op }) else {
            throw VScreenError("vscreen has no action '\(op)'. Actions: \(actions.map(\.name).joined(separator: ", "))")
        }
        for key in args.keys where key != "session" && key != "action" {
            guard action.takes.contains(key) else {
                let home = actions.filter { $0.takes.contains(key) }.map(\.name)
                let hint = home.isEmpty ? "" : " `\(key)` goes with \(home.joined(separator: ", ")), not \(op)."
                throw VScreenError("vscreen \(op) does not take '\(key)'.\(hint)")
            }
        }
        for need in action.needs {
            let value = args[need]
            if value == nil || value is NSNull {
                throw VScreenError("vscreen \(op) needs `\(need)`")
            }
            if let text = value as? String, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw VScreenError("vscreen \(op) needs `\(need)`")
            }
        }
        // Two actions have a choice of arguments rather than one required one, so the choice is
        // checked here: `launch` needs an app, but `open` will take an address or a name.
        if op == "open" {
            let url = (args["url"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let app = (args["app"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            if url.isEmpty, app.isEmpty { throw VScreenError("vscreen open needs `url` or `app`") }
        }
        if op == "tap" {
            let number = supplied(args, "index")
            if !number, !(supplied(args, "x") && supplied(args, "y")) {
                throw VScreenError("vscreen tap needs `index`, or both `x` and `y`")
            }
        }
        if op == "collect", let pages = (args["pages"] as? NSNumber)?.intValue, pages > 50 {
            throw VScreenError("vscreen collect turns at most 50 pages at a time")
        }
        let params = merged(VScreenActions.webParams + VScreenActions.hostParams)
        for (key, value) in args where key != "session" && key != "action" {
            guard let param = params.first(where: { $0.name == key }) else { continue }
            if let problem = mismatch(value, param) {
                throw VScreenError("vscreen \(op): `\(key)` \(problem)")
            }
        }
    }

    private static func supplied(_ args: [String: Any], _ key: String) -> Bool {
        guard let value = args[key] else { return false }
        if value is NSNull { return false }
        return (value as? NSNumber) != nil || (value as? String) != nil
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
            guard let text = value as? String else { return "needs to be a string" }
            if let values = param.values, !values.contains(text) {
                return "needs to be one of \(values.joined(separator: ", "))"
            }
            return nil
        case "integer":
            if value is Bool { return "needs to be a whole number" }
            guard let number = value as? NSNumber else { return "needs to be a whole number" }
            let double = number.doubleValue
            guard double == double.rounded(), double >= 0 else {
                return "needs to be a whole number, 0 or more"
            }
            return nil
        case "boolean":
            return value is Bool ? nil : "needs to be true or false"
        case "object":
            guard let dictionary = value as? [String: Any] else {
                return "needs to be an object of strings"
            }
            for (_, inner) in dictionary where !(inner is String) {
                return "needs to be an object of strings"
            }
            return nil
        case "strings":
            guard let list = value as? [Any] else { return "needs to be a list of strings" }
            for item in list where !(item is String) { return "needs to be a list of strings" }
            return nil
        default:
            return nil
        }
    }
}
