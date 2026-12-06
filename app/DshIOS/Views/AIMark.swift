import SwiftUI

/// The words that say content was written by AI, in what leaves the app: the same as under a
/// conversation's title (`AIContentLabel`). Text and Markdown carry them on a line of their own,
/// pictures in a corner (`AIPictureMark`), a ZIP as a small file of its own.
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
}

/// The AI label at an edge of a picture that leaves the app: tall enough to read at a glance,
/// at least 5% of the picture's shorter side. A language whose words run long wraps them rather
/// than shrinking them.
struct AIPictureMark: View {
    /// The picture's shorter side, in points.
    let shorterSide: CGFloat

    var body: some View {
        Text(AIMark.words)
            .font(.system(size: AIMark.pictureSize(shorterSide: shorterSide), weight: .medium))
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
