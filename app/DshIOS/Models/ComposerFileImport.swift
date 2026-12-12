import Foundation

/// Reads from Files without occupying the main actor. A document that still lives in
/// iCloud or in another app's container is not on this device yet: the provider has to
/// hand it over, which takes as long as it takes. That wait belongs here, off the main
/// thread, with the copy reporting how far it got.
enum ComposerFileImport {
    struct Prepared: Sendable {
        let url: URL
        let bytes: Int
        let imageData: Data?

        func removeCopy() {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
    }

    enum ImportError: LocalizedError {
        case directory
        case unreadable

        var errorDescription: String? {
            switch self {
            case .directory: String(localized: "请添加单个文件，文件夹请先压缩为 ZIP")
            case .unreadable: String(localized: "这个文件读不出内容，换一个试试")
            }
        }
    }

    /// What the last import did, kept for 设置 → 关于: a big file that never arrives has to
    /// leave a trace the user can read back, not just a spinner that stops.
    struct Record: Codable, Sendable {
        var date: Date
        var name: String
        var bytes: Int
        var seconds: Double
        /// `copied`, `uploaded`, or the reason it did not get that far.
        var outcome: String

        static let key = "dsh.composer.lastImport"

        static var last: Record? {
            guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(Record.self, from: data)
        }

        static func note(_ record: Record) {
            guard let data = try? JSONEncoder().encode(record) else { return }
            UserDefaults.standard.set(data, forKey: key)
        }

        var summary: String {
            let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            let took = String(format: "%.1f", seconds)
            return String(localized: "\(name) · \(size) · \(took) 秒 · \(outcome)")
        }
    }

    nonisolated static func read(_ url: URL, image: Bool, progress: Progress? = nil) async throws -> Prepared {
        try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("uploads/\(UUID().uuidString)", isDirectory: true)
            let copy = folder.appendingPathComponent(url.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var coordinationError: NSError?
                var result: Result<Prepared, Error>?
                // `.forUploading`: the provider hands over a copy in one piece, which is
                // what a document that is not on this device needs before its bytes exist.
                NSFileCoordinator().coordinate(readingItemAt: url, options: [.forUploading], error: &coordinationError) { source in
                    result = Result {
                        let values = try source.resourceValues(forKeys: [.isDirectoryKey])
                        if values.isDirectory == true { throw ImportError.directory }
                        try copyInSteps(from: source, to: copy, progress: progress)
                        let bytes = try copy.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        // Read image bytes here too: doing just the copy off-main would
                        // still leave a provider read inside the picker callback.
                        let data: Data?
                        if image { data = try Data(contentsOf: copy) }
                        else { data = nil }
                        return Prepared(url: copy, bytes: bytes, imageData: data)
                    }
                }
                if let coordinationError { throw coordinationError }
                guard let result else { throw CocoaError(.fileReadUnknown) }
                return try result.get()
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }.value
    }

    /// Copies in 1 MiB steps: a 120 MB document then reports progress instead of sitting
    /// on one opaque `copyItem`, and a draft the user removed stops between steps.
    private static func copyInSteps(from source: URL, to copy: URL, progress: Progress?) throws {
        let total = Int64((try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        progress?.totalUnitCount = total
        progress?.completedUnitCount = 0
        _ = FileManager.default.createFile(atPath: copy.path, contents: nil)
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: copy)
        defer { try? output.close() }
        let step = 1024 * 1024
        var written: Int64 = 0
        while true {
            if progress?.isCancelled == true { throw CancellationError() }
            guard let chunk = try input.read(upToCount: step), !chunk.isEmpty else { break }
            try output.write(contentsOf: chunk)
            written += Int64(chunk.count)
            progress?.completedUnitCount = written
        }
        if written == 0, total > 0 { throw ImportError.unreadable }
    }
}
