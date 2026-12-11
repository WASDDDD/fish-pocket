import Foundation

/// What a virtual screen *is* now: a real Android somewhere else, not a canvas here.
///
/// iOS cannot run another app's interface inside this app — there is no `VirtualDisplay` and no
/// accessibility injection, and the store would not allow it — so "a screen that is not your
/// screen" has to mean "a screen somewhere else": a headless Android on a Linux box (redroid), or
/// a spare phone on a charger. `host/vscreen/` in the repository is that end; this is its catalog.
///
/// The list is the one source of truth, like the canvas half in `VScreenCatalog`: the engine
/// builds its `vscreen` tool and command from it, the dispatcher refuses anything it does not
/// name, and the arguments are checked against the same entries.
enum VScreenDeviceCatalog {
    typealias Action = VScreenCatalog.Action
    typealias Param = VScreenCatalog.Param

    static let description = """
    A second phone's screen, running somewhere else — a headless Android on a server, or a spare \
    phone on a charger — shown in the app and driven from here. It is not the user's phone: \
    nothing you do on it appears on the device in their hand, and that is what makes it usable \
    while they do something else. Real apps run on it (social apps, browsers, shops), because it \
    is a real Android.

    Coordinates are the device's own pixels, from its top left: `state` reports the width and \
    height to work in, and they are the size `capture` photographs. `tap` and `swipe` land where \
    the pixels are, so read the screen first — `capture` gives you a picture you can see, `state` \
    tells you which app is in front. There is no accessibility tree on the other end, so find \
    what you want by looking.

    The host has to be reachable and set up by the user (虚拟屏 → 齿轮); until it is, every action \
    but `connect` answers with that, rather than pretending.
    """

    static let actions: [Action] = [
        Action(name: "connect",
               does: "Point the screen at a host and check it answers. Settings given here are remembered, "
                 + "so later calls need no address.",
               takes: ["url", "token"]),
        Action(name: "state",
               does: "What is on the screen: the device, its pixel size, the app in front, whether a picture "
                 + "is streaming. The first thing to call on a screen you have not used yet."),
        Action(name: "tap",
               does: "Tap a point, in the device's pixels.",
               takes: ["x", "y"], needs: ["x", "y"]),
        Action(name: "swipe",
               does: "Drag from one point to another: scrolling, sliders, pull-to-refresh. `duration` is "
                 + "milliseconds, 300 by default.",
               takes: ["x", "y", "x2", "y2", "duration"], needs: ["x", "y", "x2", "y2"]),
        Action(name: "text",
               does: "Type into whatever field has focus. Tap the field first.",
               takes: ["text"], needs: ["text"]),
        Action(name: "key",
               does: "Press a hardware key: home, back, recents, enter, delete, tab, escape, the arrows, "
                 + "power, volume_up, volume_down.",
               takes: ["key"], needs: ["key"]),
        Action(name: "launch",
               does: "Open an app by package name, the way tapping its icon would. `apps` lists what is "
                 + "installed.",
               takes: ["package", "activity"], needs: ["package"]),
        Action(name: "apps",
               does: "The apps installed on the device, newest-looking first, optionally filtered by `query`.",
               takes: ["query"]),
        Action(name: "capture",
               does: "A picture of the screen as it is now, at the device's own resolution, which you can see.",
               image: true),
        Action(name: "home",
               does: "Go to the home screen."),
        Action(name: "back",
               does: "Press Back."),
        Action(name: "recents",
               does: "Open the recent apps switcher."),
    ]

    /// Only the parameters the canvas half does not already declare: `x`, `y`, `text` are shared,
    /// and the engine's schema would list them twice otherwise.
    static let params: [Param] = [
        Param(name: "url", type: "string",
              description: "Where the host is: http://192.168.1.20:8787, or an https address."),
        Param(name: "token", type: "string",
              description: "The host's shared secret, if it was started with one."),
        Param(name: "x2", type: "integer",
              description: "The x a swipe ends at, in the device's pixels."),
        Param(name: "y2", type: "integer",
              description: "The y a swipe ends at, in the device's pixels."),
        Param(name: "duration", type: "integer",
              description: "How long a swipe takes, in milliseconds."),
        Param(name: "key", type: "string",
              description: "Which key to press.",
              values: ["home", "back", "recents", "enter", "delete", "tab", "escape",
                       "up", "down", "left", "right", "power", "volume_up", "volume_down"]),
        Param(name: "package", type: "string",
              description: "An Android package name, like com.xingin.xhs."),
        Param(name: "activity", type: "string",
              description: "An activity to open instead of the launcher's, as `package/.Activity`."),
        Param(name: "query", type: "string",
              description: "Only apps whose package name contains this."),
    ]

    /// The actions that are about the device rather than the canvas, for the dispatcher to route.
    static let names: Set<String> = Set(actions.map(\.name))

    static func has(_ op: String) -> Bool { names.contains(op) }
}
