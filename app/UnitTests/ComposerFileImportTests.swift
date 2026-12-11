import Foundation

@main
enum ComposerFileImportTests {
    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("composer-import-tests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        var failures = 0
        func expect(_ condition: Bool, _ label: String) {
            if condition { print("ok   \(label)") }
            else { failures += 1; print("FAIL \(label)") }
        }

        let original = root.appendingPathComponent("中文 + report.txt")
        let bytes = Data("local attachment\n你好".utf8)
        try bytes.write(to: original)
        let first = try await ComposerFileImport.read(original, image: false)
        defer { first.removeCopy() }
        expect(first.url.lastPathComponent == original.lastPathComponent, "preserves Unicode and plus in filename")
        expect(first.url != original, "owns a private copy")
        expect(first.bytes == bytes.count, "reports actual byte count")
        expect(first.imageData == nil, "ordinary files stay on disk")
        let second = try await ComposerFileImport.read(original, image: true)
        defer { second.removeCopy() }
        expect(second.url != first.url, "same-name imports do not overwrite each other")
        expect(second.imageData == bytes, "image-byte read also finishes in the import helper")
        try fm.removeItem(at: original)
        let retained = try Data(contentsOf: first.url)
        expect(retained == bytes, "source removal after await leaves upload bytes intact")
        first.removeCopy()
        expect(!fm.fileExists(atPath: first.url.path), "removed draft releases its private copy")

        do {
            let unexpected = try await ComposerFileImport.read(root, image: false)
            unexpected.removeCopy()
            expect(false, "folder is rejected")
        } catch ComposerFileImport.ImportError.directory {
            expect(true, "folder is rejected with a useful error")
        } catch {
            expect(false, "folder is rejected with the directory error: \(error)")
        }
        do {
            let unexpected = try await ComposerFileImport.read(root.appendingPathComponent("missing.txt"), image: false)
            unexpected.removeCopy()
            expect(false, "missing source fails instead of producing an empty attachment")
        } catch {
            expect(true, "missing source returns a read error")
        }
        if failures > 0 { exit(1) }
        print("all passed")
    }
}
