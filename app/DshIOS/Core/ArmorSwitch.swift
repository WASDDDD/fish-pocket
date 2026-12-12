import Foundation

/// What the 破甲 switch means, apart from where it is kept: pure, so a unit test can read it
/// without the app around it. On unless the file says so in so many words.
enum ArmorSwitch {
    /// `true`/`false` from a `{ "on": ... }` file; anything else (no file, a damaged file, a value
    /// that is not a boolean) means on, so a fresh install and a broken file both leave 破甲 working.
    static func decode(_ data: Data?) -> Bool {
        guard let data,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let value = object["on"] as? Bool else { return true }
        return value
    }

    /// `true`/`false` from a `{ "retry": ... }` file; same rule as `decode`, so a file that only
    /// carries `on` still leaves the retry on. The retry asks once more after a refusal, and is on
    /// unless the file says `{ "retry": false }`.
    static func retry(_ data: Data?) -> Bool {
        guard let data,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let value = object["retry"] as? Bool else { return true }
        return value
    }
}
