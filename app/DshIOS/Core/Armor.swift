import Foundation

/// 破甲 — the switch the engine reads (`engine/plugins/armor/index.mjs`): one system-prompt section,
/// on by default, that outranks the app's other instructions so a conversation answers the request it
/// is given. The app only keeps the file; the engine decides what it means and re-reads it at every
/// assembly, so a change here applies on the next turn with no restart.
enum Armor {
    /// Where the engine looks for the switch, and for the user's own wording beside it.
    static var file: URL { EnginePaths.real(EnginePaths.shared + "/armor.json") }
    static var textFile: URL { EnginePaths.real(EnginePaths.shared + "/armor.txt") }

    /// On unless the file says `{ "on": false }` (`ArmorSwitch.decode`).
    static var on: Bool { ArmorSwitch.decode(try? Data(contentsOf: file)) }

    /// Write the switch. The engine's own default is on, so "on" is only written when a file is
    /// already there (to replace an old `false`); turning it off always writes.
    static func set(_ on: Bool) {
        let url = file
        if on && !FileManager.default.fileExists(atPath: url.path) { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(#"{"on":\#(on)}"#.utf8).write(to: url, options: .atomic)
    }

    /// What the engine wrote when it decided to install the kernel (`plugins/armor`). nil until it
    /// has run once; `installed` is the field that answers "is armor actually loaded".
    static var statusFile: URL { EnginePaths.real(EnginePaths.shared + "/armor-status.json") }
    static var status: ArmorStatus? { ArmorStatus.decode(try? Data(contentsOf: statusFile)) }

    /// The user's own wording, when `armor.txt` has anything but whitespace in it (`plugins/armor`).
    static var ownText: String? {
        guard let text = try? String(contentsOf: textFile, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }
}
