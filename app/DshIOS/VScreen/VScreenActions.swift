import Foundation

/// What the virtual screen can do, and the `vscreen` command each action becomes.
///
/// The screen belongs to Agent-VScreen, an Android app that owns a hidden display: it opens apps
/// there, taps and types into them, and hands back a picture and the elements it found. This app
/// therefore does not draw anything — it writes one command line per action and forwards it.
///
/// The engine builds its `vscreen` command and tool from the same list (`describe`), the dispatcher
/// refuses any operation this does not name, and `VScreenCatalog.check` validates the arguments
/// against it. A new ability is one entry here and one line in `command(_:_:)`.
enum VScreenActions {
    static let description = """
    The conversation's virtual screen: a second Android screen, running on another phone somewhere \
    else, which the user does not have to look at and which does not interrupt what is on their \
    own phone. You open apps on it, tap, type, swipe, press keys, and read what the screen shows; \
    the user watches it under Workbench → 虚拟屏 and can take it over from the host's floating \
    window at any time.

    `launch` opens an app there and answers with a picture plus the elements on it. `act` runs a \
    sequence of steps in one go (`tap 搜索; type 蓝牙; key enter`) and answers with what happened to \
    each one. `look` asks for a picture again. `collect` pages through a long list and returns \
    every row, de-duplicated. `handoff` moves an app between the hidden screen and the user's own \
    screen — `out` when a step needs the user in person (password, code, face, scan), `in` to take \
    an app the user was using. `status` says whether the host is ready.

    When a run stops, the answer carries `code` and `next`: `look` means see the screen before \
    trying again, `fix_command` means the command was wrong, `ask_user` means the screen is \
    ambiguous and the user should be asked, `user_on_phone` means only the user can do this step, \
    `retry_later` means wait. Follow `next` instead of retrying blindly.
    """

    static let actions: [VScreenCatalog.Action] = [
        VScreenCatalog.Action(
            name: "launch",
            does: "Open an app on the virtual screen and answer with a picture of it plus the elements it found. "
                + "The app runs on the other phone, not on this one.",
            takes: ["app", "reuse"], needs: ["app"]),
        VScreenCatalog.Action(
            name: "act",
            does: "Do a sequence of steps on the virtual screen in one call: `tap 搜索; type 蓝牙; key enter`. "
                + "Each step is checked, and the answer says which ones happened and what changed.",
            takes: ["steps", "stop", "watch"], needs: ["steps"]),
        VScreenCatalog.Action(
            name: "look",
            does: "A picture of the virtual screen as it is now, which you can see. Use it when a run says "
                + "`next: look`, or before choosing what to tap.",
            takes: ["region"], image: true),
        VScreenCatalog.Action(
            name: "collect",
            does: "Page through a long list on the screen and answer with every row, de-duplicated — orders, "
                + "chat history, search results, comments.",
            takes: ["pages"]),
        VScreenCatalog.Action(
            name: "tasks",
            does: "The apps currently open on the virtual screen, with their package names, task ids and which "
                + "one is in front."),
        VScreenCatalog.Action(
            name: "handoff",
            does: "Move an app between the virtual screen and the user's own screen: `out` when a step needs the "
                + "user in person, `in` to bring what they were using onto the virtual screen, `park`/`unpark` "
                + "to set one aside and take it back.",
            takes: ["direction"], needs: ["direction"]),
        VScreenCatalog.Action(
            name: "ask",
            does: "Ask the user to point at the thing you mean, inside the virtual screen's own picture. For when "
                + "the screen shows several candidates and you cannot tell which one they want.",
            takes: ["text"], needs: ["text"]),
        VScreenCatalog.Action(
            name: "status",
            does: "Whether the host is ready: service running, permissions, screen built, and what it needs if not."),
        VScreenCatalog.Action(
            name: "codes",
            does: "The host's list of error codes and the `next` each one suggests, when you want the whole table."),
    ]

    static let params: [VScreenCatalog.Param] = [
        VScreenCatalog.Param(name: "app", type: "string",
                             description: "The app to open, by name as the user says it (设置, 微信) or by package name."),
        VScreenCatalog.Param(name: "reuse", type: "boolean",
                             description: "Bring the app's existing task forward instead of starting it again."),
        VScreenCatalog.Param(name: "steps", type: "string",
                             description: "Steps separated by `;`: `tap <text|#n|x y>`, `type <text>`, `swipe <方向>`, "
                               + "`key <back|home|recents|enter>`, `wait <时长>`."),
        VScreenCatalog.Param(name: "stop", type: "string",
                             description: "Keep watching after the steps until this appears: `text:到货`, `app:com.x`, "
                               + "`idle:5s`. The answer comes back when it happens or the wait times out."),
        VScreenCatalog.Param(name: "watch", type: "string",
                             description: "What the host does when `stop` sees it: `notify` the user, or `wake` you.",
                             values: ["notify", "wake"]),
        VScreenCatalog.Param(name: "region", type: "string",
                             description: "Zoom the picture into one area: `x,y,width,height` in screen pixels."),
        VScreenCatalog.Param(name: "pages", type: "integer",
                             description: "How many pages `collect` should turn, 1 to 50."),
        VScreenCatalog.Param(name: "direction", type: "string",
                             description: "Which way to move the app: onto the user's screen (`out`), onto the virtual "
                               + "screen (`in`), or set aside and back (`park`, `unpark`).",
                             values: ["in", "out", "park", "unpark"]),
        VScreenCatalog.Param(name: "text", type: "string",
                             description: "What to ask the user to point at."),
    ]

    static let names = Set(actions.map(\.name))

    static func has(_ op: String) -> Bool { names.contains(op) }

    /// The one line the host will run. Quoting is ours: the host's parser splits on `;` and takes
    /// the rest of the line as the argument, so anything with a space travels in quotes.
    static func command(_ op: String, _ args: [String: Any]) -> String {
        switch op {
        case "launch":
            let app = quoted(text(args["app"]))
            return args["reuse"] as? Bool == true ? "launch \(app) --keep" : "launch \(app)"
        case "act":
            var line = "act \(quoted(text(args["steps"])))"
            let stop = text(args["stop"])
            if !stop.isEmpty { line += " --stop \(quoted(stop))" }
            if let watch = args["watch"] as? String, !watch.isEmpty { line += " --keep \(watch)" }
            return line
        case "look":
            let region = text(args["region"])
            guard !region.isEmpty else { return "look" }
            return "look --region \(quoted(region))"
        case "collect":
            guard let pages = (args["pages"] as? NSNumber)?.intValue, pages > 0 else { return "collect" }
            return "collect --pages \(pages)"
        case "handoff":
            return "handoff \(text(args["direction"]))"
        case "ask":
            return "ask \(quoted(text(args["text"])))"
        default:
            return op
        }
    }

    private static func text(_ value: Any?) -> String {
        switch value {
        case let text as String: return text
        case let number as NSNumber: return number.stringValue
        default: return ""
        }
    }

    private static func quoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + escaped + "\""
    }
}
