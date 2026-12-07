import CryptoKit
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Pictures the image tools (dsh-image-gen) made, as they leave the app other than through the
/// conversation's picture viewer: the agent's `device photos save` and `device files export`
/// (DshMadePictureBridge.h), 分享 and 快速查看 on the Files page, and a Mini App's `photos.save`. In the
/// mainland edition each goes out with 「AI生成」 drawn on it (`AIMark.stamped`), as the viewer shares
/// it, unless its maker drew a mark of its own (`marksItself`). Everything else goes out as it is.
///
/// A picture is known by its bytes: the engine lists the SHA-256 of every picture the tools make,
/// with who made it (`engine/plugins/ios-host/generated-pictures.mjs`), so a copy the agent made
/// elsewhere, under another name, is known too. A file with no line (made before the list was
/// kept, or by the web version's Studio) is still known by where the plugin saves pictures, a
/// `dsh-image-gen` folder and a name like `image-0a1b2c3d.png`; its maker is then unknown, so it is
/// labelled, as the viewer labels such a picture. Bytes that match neither, such as a picture drawn
/// again or re-encoded, cannot be told from the user's own and go out as they are. An SVG is not
/// drawn on: it is markup, and the label would not stay put.
enum MadePictures {
    /// Whether a picture made by `provider` (with `channel`, for an OpenAI-compatible one) already
    /// shows a mark its maker drew: Seedream when its watermark was asked for, Zhipu always (the
    /// plugin never asks it not to), and the Fish Pocket channel, whose service always adds one.
    static func marksItself(provider: String?, channel: String?, seedreamWatermark: Bool) -> Bool {
        switch provider {
        case ImageGenProvider.seedream.rawValue: return seedreamWatermark
        case ImageGenProvider.zhipu.rawValue: return true
        case ImageGenProvider.openaiCompat.rawValue: return channel == fishPocketChannel
        default: return false
        }
    }

    /// `FishPocketImageGen.channelID`, read where its main-actor home is not.
    private static let fishPocketChannel = "fishpocket"

    /// Where the plugin saves its pictures in a workspace, unless its settings name another folder.
    static let folder = "dsh-image-gen"

    /// Whether `data`, a picture going out from the file at `url` (nil when it is not a file),
    /// leaves with the label: one the image tools made whose maker drew no mark, in the mainland edition.
    static func labels(_ data: Data, at url: URL?) -> Bool {
        guard Edition.isMainland else { return false }
        if let maker = registry.maker(of: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()) {
            return !marksItself(provider: maker.provider, channel: maker.channel, seedreamWatermark: maker.watermark ?? true)
        }
        return url.map(savedByPlugin) ?? false
    }

    /// A file the plugin saved, by its folder and name (`image-` and the first 8 or more hex
    /// digits of the picture's id). engine/test/generated-pictures.test.mjs checks the plugin
    /// still saves them so.
    static func savedByPlugin(_ url: URL) -> Bool {
        url.deletingLastPathComponent().lastPathComponent == folder
            && url.lastPathComponent.range(of: #"^image-[0-9a-f]{8,}\.(png|jpe?g|webp|gif)$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// `data` with the label drawn on, in its own format where ImageIO can write it (each frame of
    /// an animated GIF labelled, its timing kept), else PNG; its metadata kept, and the field that
    /// says it was made by AI added when the maker wrote none. Nil when it cannot be decoded.
    static func labelled(_ data: Data) -> (data: Data, type: UTType)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let sourceType = CGImageSourceGetType(source) as String? else { return nil }
        let writable = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        let type = writable.contains(sourceType) && sourceType != UTType.svg.identifier ? sourceType : UTType.png.identifier
        let frames = type == UTType.gif.identifier ? CGImageSourceGetCount(source) : 1
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type as CFString, frames, nil) else { return nil }
        if frames > 1 {
            // An animated GIF: its loop count, then each frame labelled with its own delay.
            if let properties = CGImageSourceCopyProperties(source, nil) { CGImageDestinationSetProperties(destination, properties) }
            for index in 0..<frames {
                guard let frame = CGImageSourceCreateImageAtIndex(source, index, nil),
                      let drawn = AIMark.stamped(UIImage(cgImage: frame)).cgImage else { return nil }
                let timing = (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary]
                CGImageDestinationAddImage(destination, drawn, timing.map { [kCGImagePropertyGIFDictionary: $0] as CFDictionary })
            }
        } else {
            guard let frame = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let orientation = (properties?[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init) ?? .up
            // Drawn upright, so the label sits in the corner as the picture is seen.
            guard let drawn = AIMark.stamped(UIImage(cgImage: frame, scale: 1, orientation: UIImage.Orientation(orientation))).cgImage else { return nil }
            CGImageDestinationAddImageAndMetadata(destination, drawn, metadata(of: source), [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination), let made = UTType(type) else { return nil }
        return (output as Data, made)
    }

    /// The picture's own metadata, upright, with the AI field (`AIMark.field`) when it has none.
    private static func metadata(of source: CGImageSource) -> CGImageMetadata {
        let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil).flatMap { CGImageMetadataCreateMutableCopy($0) } ?? CGImageMetadataCreateMutable()
        CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation, 1 as CFNumber)
        let namespace = "http://www.tc260.org.cn/ns/AIGC/1.0/" as CFString
        if CGImageMetadataRegisterNamespaceForPrefix(metadata, namespace, "TC260" as CFString, nil),
           CGImageMetadataCopyTagWithPath(metadata, nil, "TC260:AIGC" as CFString) == nil {
            CGImageMetadataSetValueWithPath(metadata, nil, "TC260:AIGC" as CFString, AIMark.field(id: UUID().uuidString) as CFString)
        }
        return metadata
    }

    // MARK: Files going out

    /// The file or folder at `url` as it should go out: a copy in a directory of its own under the
    /// temporary directory, the same name, with each picture in it the label is for drawn on (a
    /// format that cannot be written back becomes PNG, and its extension with it). Nil when nothing
    /// in it is labelled, and it goes out as it is. Reads and redraws pictures: not on the main thread.
    static func labelledCopy(of url: URL) -> URL? {
        guard Edition.isMainland else { return nil }
        let directory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        let pictures = directory ? picturesInside(url) : [(url, "")]
        var drawn: [(relative: String, data: Data, type: UTType)] = []
        for (picture, relative) in pictures {
            guard picture.pathExtension.lowercased() != "svg",
                  UTType(filenameExtension: picture.pathExtension)?.conforms(to: .image) == true,
                  let size = try? picture.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= sizeLimit,
                  let data = try? Data(contentsOf: picture), labels(data, at: picture),
                  let made = labelled(data) else { continue }
            drawn.append((relative, made.data, made.type))
        }
        guard !drawn.isEmpty else { return nil }
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("labelled-pictures/\(UUID().uuidString)", isDirectory: true)
        var copy = home.appendingPathComponent(url.lastPathComponent, isDirectory: directory)
        do {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            if directory { try FileManager.default.copyItem(at: url, to: copy) }
            for picture in drawn {
                var target = directory ? copy.appendingPathComponent(picture.relative) : copy
                if !picture.type.tags[.filenameExtension, default: []].contains(target.pathExtension.lowercased()) {
                    try? FileManager.default.removeItem(at: target)
                    target = target.deletingPathExtension().appendingPathExtension(picture.type.preferredFilenameExtension ?? "png")
                    if !directory { copy = target }
                }
                try picture.data.write(to: target)
            }
            return copy
        } catch {
            try? FileManager.default.removeItem(at: home)
            return nil
        }
    }

    /// A picture bigger than this is no picture the tools made.
    private static let sizeLimit = 64 * 1024 * 1024

    /// The regular files in a folder, at any depth, each with its path inside the folder.
    private static func picturesInside(_ folder: URL) -> [(URL, String)] {
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        return walk.compactMap { item -> (URL, String)? in
            guard let file = item as? URL, (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
            let path = file.standardizedFileURL.resolvingSymlinksInPath().path
            return path.hasPrefix(base) ? (file, String(path.dropFirst(base.count))) : nil
        }
    }

    // MARK: The list the engine keeps

    struct Maker: Decodable {
        let sha256: String
        let provider: String?
        let channel: String?
        let watermark: Bool?
    }

    private static let registry = Registry()

    /// `<DSH_IOS_DATA>/generated-pictures.jsonl`, read again whenever it has changed.
    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var read: (size: Int, modified: Date)?
        private var makers: [String: Maker] = [:]
        private let file = EnginePaths.real(EnginePaths.shared).appendingPathComponent("generated-pictures.jsonl")

        func maker(of sha256: String) -> Maker? {
            lock.lock()
            defer { lock.unlock() }
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let now = values.map { (size: $0.fileSize ?? 0, modified: $0.contentModificationDate ?? .distantPast) }
            if now?.size != read?.size || now?.modified != read?.modified {
                read = now
                makers = [:]
                let decoder = JSONDecoder()
                for line in ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n") {
                    if let maker = try? decoder.decode(Maker.self, from: Data(line.utf8)) { makers[maker.sha256.lowercased()] = maker }
                }
            }
            return makers[sha256]
        }
    }
}

/// The app's side of DshMadePictureBridge.h, for `photos save` and `files export`.
@objc final class MadePictureProvider: NSObject, DshMadePictureProviding {
    @objc static let shared = MadePictureProvider()

    private override init() { super.init() }

    /// Registered at launch with the other providers, before the engine starts.
    @objc static func install() {
        DshMadePictureSetProvider(shared)
    }

    func labelledCopyOfItem(at url: URL) -> URL? {
        MadePictures.labelledCopy(of: url)
    }
}

private extension UIImage.Orientation {
    init(_ orientation: CGImagePropertyOrientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        }
    }
}
