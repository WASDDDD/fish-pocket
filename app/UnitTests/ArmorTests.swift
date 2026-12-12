import Foundation

@main
enum ArmorTests {
    private static var failures = 0

    static func expect(_ ok: Bool, _ what: String) {
        if !ok {
            failures += 1
            print("FAIL \(what)")
        }
    }

    static func main() {
        expect(ArmorSwitch.decode(nil), "no file means on")
        expect(ArmorSwitch.decode(Data(#"{"on":true}"#.utf8)), "on stays on")
        expect(!ArmorSwitch.decode(Data(#"{"on":false}"#.utf8)), "off turns it off")
        expect(ArmorSwitch.decode(Data("not json".utf8)), "a damaged file means on")
        expect(ArmorSwitch.decode(Data(#"{"on":"no"}"#.utf8)), "a value that is not a boolean means on")
        expect(ArmorSwitch.decode(Data(#"{"other":1}"#.utf8)), "a file without the key means on")
        expect(ArmorSwitch.retry(nil), "no file means the retry is on")
        expect(ArmorSwitch.retry(Data(#"{"on":false}"#.utf8)), "the on switch does not touch the retry")
        expect(!ArmorSwitch.retry(Data(#"{"retry":false}"#.utf8)), "off turns the retry off")
        expect(ArmorSwitch.retry(Data("not json".utf8)), "a damaged file means the retry is on")
        if failures > 0 {
            print("\(failures) failure(s)")
            exit(1)
        }
        print("ArmorTests passed")
    }
}
