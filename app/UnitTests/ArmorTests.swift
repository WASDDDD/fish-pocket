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
        let card = ArmorStatus.decode(Data(#"{"at":"2026-01-01T00:00:00Z","on":true,"installed":true,"retry":false,"kernel":"dsh-purge-community","version":"1.8.2","ownText":false,"chars":9120,"bake":{"version":"1.8.2","hits":57,"minimum":40}}"#.utf8))
        expect(card?.installed == true, "an installed card says so")
        expect(card?.kernel == "dsh-purge-community", "the kernel name survives")
        expect(card?.version == "1.8.2", "the kernel version survives")
        expect(card?.bake?.hits == 57, "the bake receipt survives")
        expect(card?.chars == 9120, "the wording length survives")
        expect(card?.retry == false, "the retry switch survives")
        expect(ArmorStatus.decode(Data(#"{"on":false,"installed":false}"#.utf8))?.installed == false, "an off card decodes")
        expect(ArmorStatus.decode(Data(#"{"bake":null}"#.utf8))?.bake == nil, "no receipt is not an error")
        expect(ArmorStatus.decode(nil) == nil, "no file means no card")
        expect(ArmorStatus.decode(Data("not json".utf8)) == nil, "a damaged card reads as no card")
        if failures > 0 {
            print("\(failures) failure(s)")
            exit(1)
        }
        print("ArmorTests passed")
    }
}
