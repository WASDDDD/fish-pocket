import Foundation

/// Reads from Files without occupying the main actor. File providers may need to
/// download a document before they can hand us its bytes, so coordinate that read.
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

        var errorDescription: String? {
            String(localized: "请添加单个文件，文件夹请先压缩为 ZIP")
        }
    }

    nonisolated static func read(_ url: URL, image: Bool) async throws -> Prepared {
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
                NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { source in
                    result = Result {
                        if try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                            throw ImportError.directory
                        }
                        try FileManager.default.copyItem(at: source, to: copy)
                        let bytes = try copy.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        // Read image bytes here too: doing just the copy off-main
                        // would still leave a provider read inside the picker callback.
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
}
