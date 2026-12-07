import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The words that say content was written by AI, in what leaves the app: the same as under a
/// conversation's title (`AIContentLabel`). Text and Markdown carry them on a line of their own,
/// pictures in a corner (`AIPictureMark`) and in their metadata (`png`), a ZIP as a small file of its own.
enum AIMark {
    static var words: String { String(localized: "内容由 AI 生成") }

    /// A reply going out as text or a Markdown file: the words on their own line after it.
    static func after(_ text: String) -> String {
        var text = text
        while text.last?.isNewline == true || text.last == " " { text.removeLast() }
        return text + "\n\n" + words
    }

    /// The words' point size in a picture whose shorter side is `side` points: Chinese glyphs
    /// stand about 0.87 of the size, so this keeps them at least 5% of that side.
    static func pictureSize(shorterSide side: CGFloat) -> CGFloat {
        (side * 0.06).rounded(.up)
    }

    /// A ZIP going out: a small file beside what is in it, named with the words and holding them.
    /// False, leaving it as it was, when it is not a ZIP `ZipAppend` can add to.
    @discardableResult
    static func label(zip url: URL) -> Bool {
        ZipAppend.add(words + ".txt", contents: Data((words + "\n").utf8), to: url)
    }

    /// A picture the app drew (a conversation's long picture, a chart) as a PNG whose metadata
    /// says it was made by AI and by whom: an XMP property `TC260:AIGC` holding
    /// `{"AIGC":{"Label":"1","ContentProducer":…}}`, the field tools that read such labels look for.
    /// Nil when it cannot be encoded.
    static func png(_ image: UIImage) -> Data? {
        guard let picture = image.cgImage else { return image.pngData() }
        let metadata = CGImageMetadataCreateMutable()
        guard CGImageMetadataRegisterNamespaceForPrefix(metadata, "http://www.tc260.org.cn/ns/AIGC/1.0/" as CFString, "TC260" as CFString, nil),
              CGImageMetadataSetValueWithPath(metadata, nil, "TC260:AIGC" as CFString, field(id: UUID().uuidString) as CFString)
        else { return image.pngData() }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImageAndMetadata(destination, picture, metadata, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The field's value for one picture. The app both makes and hands on the picture, so it is
    /// named in both places, and the picture's own id in both.
    static func field(id: String) -> String {
        let made = quoted(producer), handed = quoted(propagator(of: producer)), id = quoted(id)
        return #"{"AIGC":{"Label":"1","ContentProducer":"\#(made)","ProduceID":"\#(id)","ReservedCode1":"","ContentPropagator":"\#(handed)","PropagateID":"\#(id)","ReservedCode2":""}}"#
    }

    /// The same provider as the one handing the picture on. A provider code (27 characters, "00"
    /// first) names at its 23rd which service it stands for, 1 making and 2 handing on, as image
    /// generation services write it in their pictures; a name stays as it is.
    static func propagator(of producer: String) -> String {
        var code = Array(producer)
        guard code.count == 27, producer.hasPrefix("00"), code[22] == "1" else { return producer }
        code[22] = "2"
        return String(code)
    }

    /// Who made it: the service's code, which release builds carry (`FishPocketContentProducer`
    /// in Info.plist, from `FISH_POCKET_CONTENT_PRODUCER`); builds without one name the app.
    static var producer: String {
        let code = (Bundle.main.object(forInfoDictionaryKey: "FishPocketContentProducer") as? String)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return code.isEmpty || code.hasPrefix("$(") ? "Fish Pocket" : code
    }

    private static func quoted(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

/// The AI label at an edge of a picture that leaves the app: tall enough to read at a glance,
/// at least 5% of the picture's shorter side. A language whose words run long wraps them rather
/// than shrinking them.
struct AIPictureMark: View {
    /// The picture's shorter side, in points.
    let shorterSide: CGFloat

    var body: some View {
        Text(AIMark.words)
            .font(.system(size: AIMark.pictureSize(shorterSide: shorterSide)))
            .foregroundStyle(Color(uiColor: .systemGray))
            .fixedSize(horizontal: false, vertical: true)
    }
}
