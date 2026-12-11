import Foundation

/// What the virtual screen can do — the one list the engine, the dispatcher and the arguments all
/// read.
///
/// There are two halves, because the screen has two ways to be one:
///
/// - **On this phone** (the default): a phone-sized web view the agent opens sites and web apps in,
///   reads, taps, types into, scrolls and photographs. These work with nothing set up.
/// - **On another phone** (optional): a real Android screen run by Agent-VScreen, where actual
///   native apps live. These only work once a host is configured.
///
/// iOS gives an app no second display and no way into another app's window, so a native app can
/// never be the first half's job — that is why `open` is about the web, and `launch` is about the
/// other phone.
enum VScreenActions {

    // MARK: - On this phone

    static let webDescription = """
    The conversation's virtual screen: a phone-sized screen inside this app that you open pages and \
    web apps on, and drive. It is 393 × 852 CSS pixels, so sites lay out as they do on a phone, and \
    it is not the user's own browser — what you do there does not move what they are looking at.

    `open` loads an address or an app by name (小红书, 知乎, 淘宝, github…) — a name with no known \
    site becomes a search. `read` is the one to call first and after every change: it answers with \
    the page's title and text plus every element you can act on, each with a number. `tap` takes \
    that number (or `x`/`y` for something that has none), `type` writes into a numbered field, \
    `scroll` moves a page at a time, `keys` presses enter, tab, escape, delete or an arrow, `back` \
    and `home` leave the page, and `screenshot` gives you the picture to look at.

    Numbers come from the last `read`; after the page changes they mean nothing, so read again \
    rather than reusing them. A site that needs a password or a scan code: ask the user — they can \
    touch this screen themselves at any time.
    """

    static let web: [VScreenCatalog.Action] = [
        VScreenCatalog.Action(
            name: "open",
            does: "Load a page on the virtual screen: an address, or an app by name (小红书, 知乎, 淘宝). "
                + "A name with no known site becomes a search. Answers with the page read back.",
            takes: ["url", "app"]),
        VScreenCatalog.Action(
            name: "read",
            does: "Read the screen: its title and text, and every element you can act on, each with the "
                + "number to pass to `tap` and `type`. Call this first, and again after anything changes."),
        VScreenCatalog.Action(
            name: "tap",
            does: "Tap an element by its number from `read`, or at `x`/`y` when it has no number. Answers "
                + "with the screen read back.",
            takes: ["index", "x", "y"]),
        VScreenCatalog.Action(
            name: "type",
            does: "Type into a field: `index` from `read` names it, or leave it out to type where the "
                + "keyboard already is. Answers with the screen read back.",
            takes: ["text", "index"], needs: ["text"]),
        VScreenCatalog.Action(
            name: "scroll",
            does: "Scroll the page one screen at a time, `way` up or down, as many `pages` as you say.",
            takes: ["way", "pages"]),
        VScreenCatalog.Action(
            name: "keys",
            does: "Press one key on the screen: enter (also submits a form), tab, escape, delete, up, down.",
            takes: ["key"], needs: ["key"]),
        VScreenCatalog.Action(
            name: "back",
            does: "Go back to the page before this one on the virtual screen."),
        VScreenCatalog.Action(
            name: "home",
            does: "Clear the virtual screen to a blank page, for the next thing."),
        VScreenCatalog.Action(
            name: "screenshot",
            does: "A picture of the virtual screen as it is now, which you can see.",
            image: true),
    ]

    static let webParams: [VScreenCatalog.Param] = [
        VScreenCatalog.Param(name: "url", type: "string",
                             description: "An address to open on the screen, `https://…`."),
        VScreenCatalog.Param(name: "index", type: "integer",
                             description: "An element's number, from `read`."),
        VScreenCatalog.Param(name: "x", type: "integer",
                             description: "A point on the screen, in CSS pixels from the left."),
        VScreenCatalog.Param(name: "y", type: "integer",
                             description: "A point on the screen, in CSS pixels from the top."),
        VScreenCatalog.Param(name: "way", type: "string",
                             description: "Which way to scroll.", values: ["up", "down"]),
        VScreenCatalog.Param(name: "key", type: "string",
                             description: "The key to press.",
                             values: ["enter", "tab", "escape", "delete", "up", "down"]),
    ]

    // MARK: - On another phone (Agent-VScreen)

    static let hostDescription = """
    If the user has pointed this app at a phone running Agent-VScreen, the virtual screen can instead \
    be that other phone's real screen, and then real native apps live on it: `launch` opens an app \
    there, `act` runs a run of steps (`tap 搜索; type 蓝牙; key enter`), `look` asks for a picture, \
    `collect` pages through a long list, `handoff` moves an app between that hidden screen and the \
    user's own, `status` says whether it is ready. These fail until a host is set; the actions above \
    never need one.
    """

    static let host: [VScreenCatalog.Action] = [
        VScreenCatalog.Action(
            name: "launch",
            does: "Open a native app on the Android host's hidden screen and answer with a picture of it "
                + "plus the elements it found. Needs a host.",
            takes: ["app", "reuse"], needs: ["app"]),
        VScreenCatalog.Action(
            name: "act",
            does: "Do a run of steps on the host's screen in one call: `tap 搜索; type 蓝牙; key enter`. "
                + "Needs a host.",
            takes: ["steps", "stop", "watch"], needs: ["steps"]),
        VScreenCatalog.Action(
            name: "look",
            does: "A picture of the Android host's screen as it is now. Needs a host.",
            takes: ["region"], image: true),
        VScreenCatalog.Action(
            name: "collect",
            does: "Page through a long list on the host's screen and answer with every row. Needs a host.",
            takes: ["pages"]),
        VScreenCatalog.Action(
            name: "tasks",
            does: "The apps open on the Android host's screen. Needs a host."),
        VScreenCatalog.Action(
            name: "handoff",
            does: "Move an app between the host's hidden screen and the user's own: `out`, `in`, `park`, "
                + "`unpark`. Needs a host.",
            takes: ["direction"], needs: ["direction"]),
        VScreenCatalog.Action(
            name: "ask",
            does: "Ask the user to point at something in the host's picture. Needs a host.",
            takes: ["text"], needs: ["text"]),
        VScreenCatalog.Action(
            name: "status",
            does: "Whether the Android host is ready. Needs a host."),
        VScreenCatalog.Action(
            name: "codes",
            does: "The host's table of error codes and what each one suggests. Needs a host."),
    ]

    static let hostParams: [VScreenCatalog.Param] = [
        VScreenCatalog.Param(name: "app", type: "string",
                             description: "An app by the name the user says it (小红书, 设置, 微信), or by "
                               + "package name when the screen is another phone's."),
        VScreenCatalog.Param(name: "reuse", type: "boolean",
                             description: "In another-phone mode: bring the app's existing task forward "
                               + "instead of starting it again."),
        VScreenCatalog.Param(name: "pages", type: "integer",
                             description: "How many pages to move or turn, 1 to 50."),
        VScreenCatalog.Param(name: "steps", type: "string",
                             description: "In another-phone mode: steps separated by `;` — `tap <text|#n|x y>`, "
                               + "`type <text>`, `swipe <方向>`, `key <back|home|recents|enter>`, `wait <时长>`."),
        VScreenCatalog.Param(name: "stop", type: "string",
                             description: "In another-phone mode: keep watching until this appears — "
                               + "`text:到货`, `app:com.x`, `idle:5s`."),
        VScreenCatalog.Param(name: "watch", type: "string",
                             description: "In another-phone mode: what to do when `stop` sees it.",
                             values: ["notify", "wake"]),
        VScreenCatalog.Param(name: "region", type: "string",
                             description: "In another-phone mode: zoom the picture into `x,y,width,height`."),
        VScreenCatalog.Param(name: "direction", type: "string",
                             description: "In another-phone mode: which way to move the app.",
                             values: ["in", "out", "park", "unpark"]),
        VScreenCatalog.Param(name: "text", type: "string",
                             description: "What to type, or what to ask the user to point at."),
    ]

    // MARK: - Lookups

    static let webNames = Set(web.map(\.name))
    static let hostNames = Set(host.map(\.name))

    static func isWeb(_ op: String) -> Bool { webNames.contains(op) }
    static func isHost(_ op: String) -> Bool { hostNames.contains(op) }

    /// The one line the Android host will run. Quoting is ours: the host's parser splits on `;` and
    /// takes the rest of the line as the argument, so anything with a space travels in quotes.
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

    static func text(_ value: Any?) -> String {
        switch value {
        case let text as String: return text
        case let number as NSNumber: return number.stringValue
        default: return ""
        }
    }

    static func quoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + escaped + "\""
    }
}
