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
        // A file bigger than one copy step: the whole thing lands, and the card can say how far.
        let heavy = root.appendingPathComponent("heavy.bin")
        let chunk = Data(repeating: 0x41, count: 8 * 1024 * 1024)
        try chunk.write(to: heavy)
        let progress = Progress(totalUnitCount: 0)
        let big = try await ComposerFileImport.read(heavy, image: false, progress: progress)
        defer { big.removeCopy() }
        expect(big.bytes == chunk.count, "copies a file larger than one step")
        expect((try? Data(contentsOf: big.url)) == chunk, "the copy is byte for byte")
        expect(progress.totalUnitCount == Int64(chunk.count), "the copy reports the total it will move")
        expect(progress.completedUnitCount == progress.totalUnitCount, "the copy reports every byte it moved")

        // Removing the card cancels the `Progress`: nothing is left in tmp/uploads afterwards.
        let uploads = fm.temporaryDirectory.appendingPathComponent("uploads", isDirectory: true)
        let before = (try? fm.contentsOfDirectory(atPath: uploads.path).count) ?? 0
        let stopped = Progress(totalUnitCount: 0)
        stopped.cancel()
        do {
            let unexpected = try await ComposerFileImport.read(heavy, image: false, progress: stopped)
            unexpected.removeCopy()
            expect(false, "a cancelled draft stops before copying anything")
        } catch is CancellationError {
            expect(true, "a cancelled draft stops before copying anything")
        } catch {
            expect(false, "cancel surfaces as CancellationError: \(error)")
        }
        let after = (try? fm.contentsOfDirectory(atPath: uploads.path).count) ?? 0
        expect(after == before, "a cancelled read leaves no copy behind")

        // 设置 → 关于 reads this back, so a failed import is not just a spinner that stopped.
        ComposerFileImport.Record.note(ComposerFileImport.Record(date: Date(timeIntervalSince1970: 0), name: "报告.pdf",
                                                               bytes: 12_000_000, seconds: 1.25, outcome: "已读取，开始上传"))
        let kept = ComposerFileImport.Record.last
        expect(kept?.name == "报告.pdf" && kept?.bytes == 12_000_000, "the last import survives in defaults")
        expect(kept?.summary.contains("报告.pdf") == true, "the summary names the file")
        if failures > 0 { exit(1) }
        print("all passed")
    }
}
