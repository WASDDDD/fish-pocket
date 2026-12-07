import SwiftUI
import UIKit

/// Text picked out in place (#366): a double tap on a message turns its text into text views,
/// the word under the finger selected, as a double tap does in any text on the phone; the
/// selection's menu offers 「引用」. Not in a Bot's chat or a group: a member's word is answered
/// whole there, from its long press (`ConversationView` gives them no `InlineSelection`).
/// One message at a time: every other one stays drawn as `Text`, so a long conversation costs
/// what it did before. A tap outside, or a tap that leaves nothing selected, turns it back.
///
/// A message is a group (a turn, a bubble, a member's reply); a group has blocks of text
/// (`MarkdownView`s) and is watched through its own slot, so picking in one redraws that one
/// message and no other.
@MainActor
final class InlineSelection {
    @MainActor @Observable
    final class Slot {
        /// The block whose text is picked from; nil when the message is drawn as usual.
        fileprivate(set) var block: String?
    }

    /// What to select once the text views are laid out: the word under the double tap, or, from
    /// `PickProbe`, given words.
    enum Target {
        case tap
        case words(String)
    }

    private var slots: [String: Slot] = [:]
    private var group: String?
    private var pending: Target?
    /// Where the last tap on the timeline was, in the window: the double tap on a message only says
    /// which message (`doubleTapToPick`).
    private var lastTap: CGPoint?
    private var views: [Weak] = []

    private struct Weak { weak var view: PickingTextView? }

    /// A message is being picked from: its text view is the first responder, and a tap that
    /// would put the keyboard away leaves it be.
    var isActive: Bool { group != nil }

    func slot(_ group: String) -> Slot {
        if let slot = slots[group] { return slot }
        let slot = Slot()
        slots[group] = slot
        return slot
    }

    /// A double tap on a block.
    func activate(group: String, block: String, target: Target) {
        // Already picking there: the text view takes the double tap itself.
        if self.group == group, slots[group]?.block == block { return }
        clear()
        self.group = group
        pending = target
        slot(group).block = block
        // A double tap off the text (on a code block, between paragraphs): nothing to select there.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.group == group, self.pending != nil else { return }
            self.clear()
        }
    }

    func clear() {
        guard let group else { return }
        slots[group]?.block = nil
        for view in views.compactMap(\.view) where view.isFirstResponder { view.resignFirstResponder() }
        self.group = nil
        pending = nil
        views = []
    }

    /// A tap on the timeline: outside the text picked from, it lets go.
    func tapped(at point: CGPoint) {
        lastTap = point
        // The second tap of the double tap that started it.
        guard group != nil, pending == nil else { return }
        if views.contains(where: { $0.view.map { $0.bounds.contains($0.convert(point, from: nil)) } ?? false }) { return }
        clear()
    }

    func register(_ view: PickingTextView) {
        views.removeAll { $0.view == nil }
        views.append(Weak(view: view))
    }

    /// Laid out: the view under the double tap selects the word there.
    func laidOut(_ view: PickingTextView) {
        guard let pending, view.window != nil, !view.bounds.isEmpty else { return }
        switch pending {
        case .tap:
            guard let point = lastTap else { return }
            let local = view.convert(point, from: nil)
            // A tap lands a little off the glyphs it was meant for: at the edge of a line, in a bubble's padding.
            guard view.bounds.insetBy(dx: -10, dy: -10).contains(local) else { return }
            self.pending = nil
            view.selectWord(at: CGPoint(x: min(max(local.x, 0), view.bounds.maxX - 1), y: min(max(local.y, 0), view.bounds.maxY - 1)))
        case .words(let words):
            let range = (view.text as NSString).range(of: words)
            guard range.location != NSNotFound else { return }
            self.pending = nil
            view.selectCharacters(range)
        }
    }

    /// A view's selection went empty: the message lets go once none of its views has one.
    func emptied() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.group != nil, self.pending == nil else { return }
            if !self.views.contains(where: { ($0.view?.selectedRange.length ?? 0) > 0 }) { self.clear() }
        }
    }
}

extension EnvironmentValues {
    /// The timeline's, where messages can be picked from in place; nil elsewhere.
    @Entry var inlineSelection: InlineSelection?
    /// The message the text below belongs to (`InlineSelection`).
    @Entry var selectionGroup: String?
}

/// Whether the message this view belongs to is being picked from: its long-press menu steps
/// aside meanwhile, the long press being the text view's.
@MainActor
struct PickingState {
    let selection: InlineSelection?
    let group: String?

    var active: Bool {
        guard let selection, let group else { return false }
        return selection.slot(group).block != nil
    }

    func block(_ id: String?) -> Bool {
        guard let selection, let group, let id else { return false }
        return selection.slot(group).block == id
    }
}

extension View {
    /// A double tap on the text of a message starts picking from it; where in it, the timeline's
    /// own tap says (`InlineSelection.tapped`). Every message of a long conversation has one, so it
    /// is the lightest there is: always there, switched off where there is nothing to pick from (a
    /// choice between being there or not costs frames when it scrolls, and so does a tap that
    /// tracks where it is).
    func doubleTapToPick(_ selection: InlineSelection?, group: String?, block: String?) -> some View {
        simultaneousGesture(TapGesture(count: 2).onEnded {
            guard let selection, let group, let block else { return }
            selection.activate(group: group, block: block, target: .tap)
        }, including: selection != nil && group != nil && block != nil ? .all : .subviews)
    }

    /// Text picked from in place: the `Text` stays where it was, unseen, and the same words in a
    /// text view lie over it, so the message neither moves nor changes size. (Laid out on its own,
    /// a text view sets Chinese in taller lines and breaks lines around a formula differently.)
    /// `tint`: the selection's colour where the app's ink would not show (a Bot's coloured bubble).
    /// `byAI`: a reply's text, copied with 「内容由 AI 生成」 after it (`AIMark.copied`).
    func pickedOver(_ text: NSAttributedString, lineLimit: Int? = nil, tint: UIColor? = nil, byAI: Bool = false) -> some View {
        PickedOver(content: self, text: text, lineLimit: lineLimit, tint: tint, byAI: byAI)
    }

    /// Text that may be picked from in place (`pickedOver`), set in lines before it is picked as it
    /// is while picked. Picked, the `Text` is drawn by a `TextRenderer` to learn where its lines are,
    /// and laid out for a renderer, text in more than one font (inline code, a bold word, a link's
    /// icon) breaks its lines otherwise than plain `Text` does (iOS 18 to 26: a word or a comma further
    /// on, or back). Drawn so from the start, no line of a reply moves when a word in it is picked.
    /// On iOS 27 plain `Text` keeps its own lines, and the text view sets its lines as TextKit 2
    /// does (`PickingTextView.balancedStarts`); before iOS 18 there is no renderer.
    @ViewBuilder
    func setAsPicked(_ pickable: Bool) -> some View {
        if #available(iOS 27, *) {
            self
        } else if #available(iOS 18, *), pickable {
            textRenderer(PlainLines())
        } else {
            self
        }
    }
}

/// Draws the lines as `Text` would: only so that they are set as a renderer sets them (`setAsPicked`).
@available(iOS 18, *)
private struct PlainLines: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout { context.draw(line) }
    }
}

#if DEBUG
/// `-dshPick <words>`: a few seconds after launch, the first message with these words has them
/// picked out as a double tap would, for the simulators a script can't double-tap on (before iOS 27).
@MainActor
enum PickProbe {
    static let words = UserDefaults.standard.string(forKey: "dshPick")
    private static var armed = false

    /// From the body of text that can be picked from.
    static func offer(_ text: String, selection: InlineSelection?, group: String?, block: String?) {
        guard let words, !armed, let selection, let group, let block, text.contains(words) else { return }
        armed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { selection.activate(group: group, block: block, target: .words(words)) }
    }
}
#endif

/// The `Text` unseen and the text view over it (`pickedOver`).
private struct PickedOver<Content: View>: View {
    let content: Content
    let text: NSAttributedString
    let lineLimit: Int?
    let tint: UIColor?
    let byAI: Bool
    @State private var lines = TextLines()

    var body: some View {
        Group {
            if #available(iOS 18, *) {
                // Drawn by a renderer that draws nothing, only to learn where its lines are.
                content.textRenderer(TextLineReader(lines: lines)).accessibilityHidden(true)
            } else {
                content.hidden()
            }
        }
        .overlay(alignment: .topLeading) {
            PickableText(text: text, lineLimit: lineLimit, tint: tint, lines: lines, byAI: byAI)
        }
    }
}

/// Where the `Text` under a text view set its lines: where in the text each starts, its baseline
/// and its height. The text view sets its lines the same, and the words stay where they were.
/// TextKit would set them otherwise: it fills each line in turn, where `Text` evens out a
/// paragraph's lines (on iOS 27 it ends a Chinese line a word early rather than leave a short
/// last line), and it makes a line with a formula's picture in it less tall than `Text` does.
/// Before iOS 18 nothing reads them: the text view breaks its lines as it would, and makes each
/// as high as `Text` makes it (`PickingTextView.textHeights`).
@MainActor
final class TextLines {
    /// Where a line starts and ends is counted from the start of its paragraph, as `Text.Layout`
    /// counts it: after a line break in the text it counts from 0 again (`PickingTextView.fromStart`).
    struct Line: Equatable {
        var start: Int
        /// Just past the last character drawn on it.
        var end: Int
        var baseline: CGFloat
        var ascent: CGFloat
        var descent: CGFloat
    }

    private(set) var lines: [Line]?
    private weak var view: PickingTextView?

    /// The lines are where they will stay: known, or not to be known (no word to wait for).
    var ready: Bool {
        guard #available(iOS 18, *) else { return true }
        return lines != nil
    }

    func update(_ new: [Line]) {
        guard new != lines else { return }
        lines = new
        view?.textLinesChanged()
    }

    /// A text view in place: if `Text` hasn't said by then (drawn before, and not again), it sets its lines as it would.
    func attach(_ view: PickingTextView) {
        self.view = view
        if lines != nil {
            view.textLinesChanged()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.lines == nil else { return }
            self.update([])
        }
    }
}

@available(iOS 18, *)
private struct TextLineReader: TextRenderer {
    let lines: TextLines

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var found: [TextLines.Line] = []
        var first: Text.Layout.CharacterIndex?
        for line in layout {
            let indices = line.flatMap(\.characterIndices)
            guard let start = indices.min(), let last = indices.max() else { continue }
            if first == nil { first = start }
            guard let first else { continue }
            let bounds = line.typographicBounds
            found.append(.init(start: first.distance(to: start), end: first.distance(to: last) + 1,
                               baseline: bounds.origin.y, ascent: bounds.ascent, descent: bounds.descent))
        }
        let lines = self.lines, settled = found
        if Thread.isMainThread {
            MainActor.assumeIsolated { lines.update(settled) }
        } else {
            DispatchQueue.main.async { lines.update(settled) }
        }
    }
}

/// Text that can be picked from, in the frame of the `Text` it stands in for (`pickedOver`).
struct PickableText: UIViewRepresentable {
    let text: NSAttributedString
    /// A folded message's lines, cut off as its `Text` was.
    var lineLimit: Int?
    var tint: UIColor?
    var lines: TextLines?
    var byAI = false
    @Environment(\.inlineSelection) private var selection
    @Environment(\.conversationActions) private var actions
    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PickingTextView {
        // TextKit 1: it keeps to the line height given; TextKit 2 sets a line with Chinese in it
        // as tall as the fallback font's line, and the lines would drift from the `Text` below.
        // In a container that can give each line its own width (`LineWidthsContainer`).
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = LineWidthsContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        manager.addTextContainer(container)
        let view = PickingTextView(frame: .zero, textContainer: container)
        view.delegate = context.coordinator
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        // A line or a formula a little lower than the `Text` had it still shows.
        view.clipsToBounds = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.linkTextAttributes = [.foregroundColor: UIColor(Palette.link)]
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.attributedText = text
        context.coordinator.shown = text.string
        context.coordinator.pictures = Self.pictures(text)
        view.textContainer.maximumNumberOfLines = lineLimit ?? 0
        view.textContainer.lineBreakMode = lineLimit == nil ? .byWordWrapping : .byTruncatingTail
        view.tintColor = tint
        view.byAI = byAI
        view.selection = selection
        if let lines {
            view.textLines = lines
            view.layoutManager.delegate = view
            lines.attach(view)
        }
        selection?.register(view)
        return view
    }

    func updateUIView(_ view: PickingTextView, context: Context) {
        context.coordinator.actions = actions
        context.coordinator.openURL = openURL
        view.selection = selection
        // Set again only when the words change: each pass makes the text anew (its pictures new
        // objects), and setting it would take away what the reader has selected.
        let pictures = Self.pictures(text)
        if context.coordinator.shown != text.string {
            view.attributedText = text
            context.coordinator.shown = text.string
            context.coordinator.pictures = pictures
            if view.textLines != nil { view.textLinesChanged() }
        } else if context.coordinator.pictures != pictures {
            // The same words with other pictures (a site's icon arrived in place of the globe):
            // changed where they are, and what is selected stays.
            context.coordinator.pictures = pictures
            view.textStorage.beginEditing()
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
                view.textStorage.setAttributes(attributes, range: range)
            }
            view.textStorage.endEditing()
            if view.textLines != nil { view.textLinesChanged() }
        }
        view.textContainer.maximumNumberOfLines = lineLimit ?? 0
        view.textContainer.lineBreakMode = lineLimit == nil ? .byWordWrapping : .byTruncatingTail
    }

    /// The size of each picture in the text: what tells one picture from the one it replaces.
    private static func pictures(_ text: NSAttributedString) -> [CGRect] {
        var pictures: [CGRect] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment { pictures.append(attachment.bounds) }
        }
        return pictures
    }

    /// The frame of the `Text` under it, and taller where its own lines need it: a text view
    /// leaves the line spacing under its last line too, and a line past its frame takes no touches.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PickingTextView, context: Context) -> CGSize? {
        let width = proposal.width.map { $0.isFinite ? $0 : CGFloat.greatestFiniteMagnitude } ?? .greatestFiniteMagnitude
        let fitted = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        guard width < .greatestFiniteMagnitude, let height = proposal.height, height.isFinite else { return fitted }
        return CGSize(width: width, height: max(height, ceil(fitted.height)))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var shown = ""
        var pictures: [CGRect] = []
        var actions = ConversationActions()
        var openURL: OpenURLAction?

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let view = textView as? PickingTextView else { return nil }
            return UIMenu(children: view.quoteActions(quote: actions.quote) + suggestedActions)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard let view = textView as? PickingTextView, view.selectedRange.length == 0 else { return }
            view.selection?.emptied()
        }

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content, let openURL else { return defaultAction }
            return UIAction { _ in openURL(url) }
        }
    }
}

/// A text container that gives a line the width set for the character it starts with (`widths`),
/// and itself as wide as it is to any other.
final class LineWidthsContainer: NSTextContainer {
    var widths: [Int: CGFloat] = [:]

    override var isSimpleRectangularTextContainer: Bool { widths.isEmpty && super.isSimpleRectangularTextContainer }

    override func lineFragmentRect(forProposedRect proposedRect: CGRect, at characterIndex: Int,
                                   writingDirection baseWritingDirection: NSWritingDirection,
                                   remaining remainingRect: UnsafeMutablePointer<CGRect>?) -> CGRect {
        var rect = super.lineFragmentRect(forProposedRect: proposedRect, at: characterIndex,
                                          writingDirection: baseWritingDirection, remaining: remainingRect)
        if let width = widths[characterIndex], !rect.isEmpty { rect.size.width = width }
        return rect
    }
}

/// A text view whose copy and quote give the text as written (`RenderedText.written`).
final class PickingTextView: UITextView, UIEditMenuInteractionDelegate, NSLayoutManagerDelegate {
    weak var selection: InlineSelection?
    var textLines: TextLines?
    /// A reply's text: a copy carries 「内容由 AI 生成」 after it, as a copy of the whole reply does.
    var byAI = false
    /// The lines of the `Text` under it, by where they start, if they are of this text. (Optional:
    /// `init(usingTextLayoutManager:)` leaves a subclass's stored properties zeroed, not at their
    /// initial values.)
    private var placed: [Int: Placement]?
    /// Where TextKit 2 starts each line at `balancedWidth` (`balancedStarts`). (Zeroed: no width yet.)
    private var balanced: [Int]?
    private var balancedWidth: CGFloat = 0
    /// The width the lines were last set at (`textLinesChanged`). (Zeroed: no width yet.)
    private var linesWidth: CGFloat = 0
    /// How much wider than the view a line is laid out that `LineWidthsContainer` has no width for
    /// (`textLinesChanged`). (Zeroed: as wide as the view.)
    private var reach: CGFloat = 0
    private var menu: UIEditMenuInteraction?

    private struct Placement {
        var top: CGFloat
        /// Down to the next line: with the line spacing, as TextKit has it.
        var height: CGFloat
        var used: CGFloat
        var baseline: CGFloat
    }

    var writtenSelection: String { RenderedText.written(attributedText, range: selectedRange) }

    override func layoutSubviews() {
        super.layoutSubviews()
        // No height to keep to: lines where `Text` had them can end a little below its frame (`Text`
        // puts the first baseline on a whole pixel), and TextKit leaves out a line that would
        // reach past the container, as a text view that doesn't scroll makes it as high as itself.
        if textContainer.size.height != .greatestFiniteMagnitude { textContainer.size.height = .greatestFiniteMagnitude }
        fitContainer()
        // Its width known, or changed: the lines start again where `Text` starts them at that width.
        // Once for each width, whether or not the lines turn out to be of this text: setting them
        // lays the view out again, and each pass would set them again (the app hung on a double tap).
        if bounds.width > 0, bounds.width != linesWidth, textLines?.lines?.isEmpty == false, balances {
            textLinesChanged()
            return
        }
        // Not before the lines are where `Text` had them: the word to select is under the finger there.
        if textLines?.ready ?? true { selection?.laidOut(self) }
    }

    /// The container as wide as the view and `reach`; as wide as the view again when that is gone.
    private func fitContainer() {
        guard textLines != nil, bounds.width > 0 else { return }
        let width = bounds.width - textContainerInset.left - textContainerInset.right + reach
        if textContainer.size.width != width { textContainer.size.width = width }
    }

    /// Lines `Text.Layout` breaks other than `Text` does (`balancedStarts`).
    private var balances: Bool {
        guard #available(iOS 27, *) else { return false }
        return textContainer.maximumNumberOfLines == 0 && mixesFonts
    }

    /// Text in more than one font: inline code, a bold word.
    private var mixesFonts: Bool {
        var first: UIFont?, mixed = false
        textStorage.enumerateAttribute(.font, in: NSRange(location: 0, length: textStorage.length)) { value, _, stop in
            guard let font = value as? UIFont else { return }
            if let first, first != font { mixed = true; stop.pointee = true }
            if first == nil { first = font }
        }
        return mixed
    }

    /// Where the lines start, as `Text` draws them, when `Text.Layout` says otherwise. Since iOS 27
    /// `Text` balances its lines (a short last line takes a word or two from the line above), and so
    /// does TextKit 2; laid out for a `TextRenderer`, `Text` balances only text in one font. Nil
    /// where the two agree.
    private func balancedStarts(lines: Int) -> [Int]? {
        guard bounds.width > 0, balances else { return nil }
        if bounds.width != balancedWidth {
            balancedWidth = bounds.width
            let content = NSTextContentStorage()
            content.attributedString = NSAttributedString(attributedString: textStorage)
            let manager = NSTextLayoutManager()
            content.addTextLayoutManager(manager)
            let container = NSTextContainer(size: CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            manager.textContainer = container
            var starts: [Int] = []
            manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
                let from = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
                starts += fragment.textLineFragments.map { from + $0.characterRange.location }
                return true
            }
            balanced = starts
        }
        // The same lines, only broken elsewhere: else `Text` laid them out some other way still.
        guard let balanced, balanced.count == lines else { return nil }
        return balanced
    }

    /// Breaks only where `Text` started a line; anywhere it may when that isn't known.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt charIndex: Int) -> Bool {
        guard let placed, placed.count > 1 else { return true }
        return placed[charIndex] != nil
    }

    /// Each line as high, and its baseline as low, as `Text` had them.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<CGRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<CGRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
        guard let placement = placed?[layoutManager.characterIndexForGlyph(at: glyphRange.location)] else {
            guard #unavailable(iOS 18), textLines != nil else { return false }
            // Nothing says where `Text` set its lines: each as high as `Text` makes it.
            let (ascent, descent) = textHeights(layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil))
            let spacing = (textStorage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0
            lineFragmentRect.pointee.size.height = ascent + descent + spacing
            lineFragmentUsedRect.pointee.origin.y = lineFragmentRect.pointee.origin.y
            lineFragmentUsedRect.pointee.size.height = ascent + descent
            baselineOffset.pointee = ascent
            return true
        }
        lineFragmentRect.pointee.origin.y = placement.top
        lineFragmentRect.pointee.size.height = placement.height
        // As wide as the view: it was laid out as wide as its words (`lineWidths`), or wider
        // (`reach`), and a selection to the end of the line ends there.
        lineFragmentRect.pointee.size.width = max(bounds.width, lineFragmentUsedRect.pointee.maxX)
        lineFragmentUsedRect.pointee.origin.y = placement.top
        lineFragmentUsedRect.pointee.size.height = placement.used
        baselineOffset.pointee = placement.baseline
        return true
    }

    /// How far a line of this text reaches above and below its baseline in `Text`: as far as its
    /// fonts' lines, the Chinese in it included (TextKit would make room for the fallback font's
    /// taller line). A picture lowered below the baseline (a formula, a site icon) reaches as high
    /// above it as its whole height (TextKit counts it from where it is drawn, and sets the line
    /// higher). Below, `Text` with a link in it reaches as far down as the picture; `Text` without
    /// one reaches that much further than its font's line, and makes no room above for the pictures
    /// a line ends with when it ends between a formula's pieces (each picture before a zero-width
    /// space): those reach up into the line above.
    private func textHeights(_ range: NSRange) -> (CGFloat, CGFloat) {
        var linked = false
        textStorage.enumerateAttribute(.link, in: NSRange(location: 0, length: textStorage.length)) { value, _, stop in
            if value != nil { linked = true; stop.pointee = true }
        }
        // From here on, the pictures that end a line broken between a formula's pieces.
        var unraised = NSMaxRange(range)
        if !linked {
            let string = textStorage.string as NSString
            var index = NSMaxRange(range) - 1
            while index > range.location, string.character(at: index) == 0x200B,
                  textStorage.attribute(.attachment, at: index - 1, effectiveRange: nil) != nil {
                unraised = index - 1
                index -= 2
            }
        }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        textStorage.enumerateAttributes(in: range) { attributes, part, _ in
            let font = attributes[.font] as? UIFont
            let fontDescent = font.map { $0.lineHeight - $0.ascender } ?? 0
            if let font {
                ascent = max(ascent, font.ascender)
                descent = max(descent, fontDescent)
            }
            if let attachment = attributes[.attachment] as? NSTextAttachment {
                let bounds = attachment.bounds
                let raised = part.location < unraised
                if attributes[RenderedText.lowered] != nil {
                    if raised { ascent = max(ascent, bounds.height) }
                    descent = max(descent, linked ? -bounds.minY : fontDescent - bounds.minY)
                } else {
                    if raised { ascent = max(ascent, bounds.maxY) }
                    descent = max(descent, -bounds.minY)
                }
            }
        }
        return (ascent, descent)
    }

    /// `Text` set its lines anew (or for the first time): set them the same.
    func textLinesChanged() {
        placed = nil
        linesWidth = bounds.width
        let length = textStorage.length
        // Only lines of this very text: all of it drawn (bar a closing space or line break), or a
        // folded message's first lines.
        if let found = textLines?.lines, !found.isEmpty, let counted = fromStart(found), counted.end <= length,
           textContainer.maximumNumberOfLines > 0 || length - counted.end <= 2 {
            var lines = counted.lines
            if let starts = balancedStarts(lines: lines.count) {
                for index in lines.indices { lines[index].start = starts[index] }
            }
            let spacing = (textStorage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0
            var placed: [Int: Placement] = [:]
            for (index, line) in lines.enumerated() {
                let top = line.baseline - line.ascent
                let next = index + 1 < lines.count ? lines[index + 1].baseline - lines[index + 1].ascent : line.baseline + line.descent + spacing
                placed[line.start] = Placement(top: top, height: next - top, used: line.ascent + line.descent, baseline: line.ascent)
            }
            self.placed = placed
        }
        // Each line as wide as TextKit sets the words `Text` put in it, and half the next line's first
        // character: by its own rules TextKit can end a line short of where `Text` ended it (`Text` fits
        // a closing 「，」 in at the end, TextKit would not) or go on past it, and then breaks there
        // all the same. So wide, the next line's first character is the one that doesn't fit, and
        // the line breaks before it, as in `Text`. A paragraph's last line a little wider than the
        // view, unless it ends a folded message (cut off there): it has all the room it may need.
        var widths: [Int: CGFloat] = [:]
        if #unavailable(iOS 27), let placed, placed.count > 1 { widths = lineWidths(placed.keys.sorted()) }
        (textContainer as? LineWidthsContainer)?.widths = widths
        reach = !widths.isEmpty && textContainer.maximumNumberOfLines == 0
            ? 2 * ((textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize ?? 17) : 0
        textContainer.widthTracksTextView = reach == 0
        fitContainer()
        // As an edit of the text's attributes: invalidating the layout alone leaves the glyphs where they were.
        textStorage.beginEditing()
        textStorage.edited(.editedAttributes, range: NSRange(location: 0, length: length), changeInLength: 0)
        textStorage.endEditing()
        setNeedsLayout()
    }

    /// How wide TextKit sets each line starting at `starts` (where `Text` started its lines): up to
    /// where the next line starts, and half that line's first character more. None for the last
    /// line of a paragraph.
    private func lineWidths(_ starts: [Int]) -> [Int: CGFloat] {
        let storage = NSTextStorage(attributedString: textStorage)
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        // Each paragraph in one line.
        let container = NSTextContainer(size: CGSize(width: 1e7, height: 1e7))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        let string = storage.string as NSString
        // Where the character at `index` starts, and on which line.
        func place(_ index: Int) -> (x: CGFloat, line: CGFloat) {
            let glyph = manager.glyphIndexForCharacter(at: index)
            let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            return (line.minX + manager.location(forGlyphAt: glyph).x, line.minY)
        }
        var widths: [Int: CGFloat] = [:]
        for (start, next) in zip(starts, starts.dropFirst()) where next < string.length {
            let from = place(start), to = place(next)
            // The next line in another paragraph: this one ends where its own does.
            guard to.line == from.line, to.x > from.x else { continue }
            let after = NSMaxRange(string.rangeOfComposedCharacterSequence(at: next))
            let past: (x: CGFloat, line: CGFloat) = after < string.length ? place(after)
                : (manager.lineFragmentUsedRect(forGlyphAt: manager.glyphIndexForCharacter(at: next), effectiveRange: nil).maxX, to.line)
            widths[start] = to.x - from.x + (past.line == to.line ? max(past.x - to.x, 0) / 2 : 0)
        }
        return widths
    }

    /// The lines with their starts counted from the start of the text, and just past the last
    /// character drawn. `Text.Layout` counts from the start of each paragraph: after a line break in
    /// the text (「查看：⏎**探索** → …」 in a reply) a line starts at 0 again, not past the line before.
    /// Nil where a line can't be placed in this text.
    private func fromStart(_ lines: [TextLines.Line]) -> (lines: [TextLines.Line], end: Int)? {
        let string = textStorage.string as NSString
        var counted = lines
        var paragraph = 0, end = 0
        for index in lines.indices {
            if index > 0, lines[index].start <= lines[index - 1].start {
                // The next paragraph: past the line break (or breaks: a blank line draws nothing) after the line before.
                let previous = counted[index - 1].start
                guard previous < string.length else { return nil }
                let found = string.rangeOfCharacter(from: .newlines, options: [], range: NSRange(location: previous, length: string.length - previous))
                guard found.location != NSNotFound else { return nil }
                paragraph = NSMaxRange(found)
                while paragraph < string.length, let scalar = UnicodeScalar(string.character(at: paragraph)),
                      CharacterSet.newlines.contains(scalar) {
                    paragraph += 1
                }
            }
            counted[index].start = paragraph + lines[index].start
            end = max(end, paragraph + lines[index].end)
        }
        return (counted, end)
    }

    override func copy(_ sender: Any?) {
        UIPasteboard.general.string = AIMark.copied(writtenSelection, byAI: byAI)
    }

    /// 「引用」 for what is selected; it lets the message go back to drawn text.
    func quoteActions(quote: ((String) -> Void)?) -> [UIMenuElement] {
        let text = writtenSelection
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var items: [UIMenuElement] = []
        if let quote {
            items.append(UIAction(title: String(localized: "引用"), image: UIImage(systemName: "quote.opening")) { [weak self] _ in
                quote(text)
                self?.selection?.clear()
            })
        }
        return items
    }

    /// The word at `point` selected, with its menu, as a double tap in text does.
    func selectWord(at point: CGPoint) {
        // On a link the first of the two taps opened it already, in a sheet over the timeline:
        // picking under it would put the menu over the sheet.
        if let hit = characterRange(at: point) {
            let at = offset(from: beginningOfDocument, to: hit.start)
            if at < textStorage.length, textStorage.attribute(.link, at: at, effectiveRange: nil) != nil {
                selection?.clear()
                return
            }
        }
        guard let position = closestPosition(to: point) else { return }
        let range = tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.forward))
            ?? tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.backward))
            ?? textRange(from: position, to: self.position(from: position, offset: 1) ?? position)
        guard let range else { return }
        selectWithMenu(range)
    }

    /// These characters selected, with the menu.
    func selectCharacters(_ range: NSRange) {
        guard let start = position(from: beginningOfDocument, offset: range.location),
              let end = position(from: start, offset: range.length), let range = textRange(from: start, to: end) else { return }
        selectWithMenu(range)
    }

    private func selectWithMenu(_ range: UITextRange) {
        guard !range.isEmpty else { return }
        becomeFirstResponder()
        selectedTextRange = range
        if menu == nil {
            let menu = UIEditMenuInteraction(delegate: self)
            addInteraction(menu)
            self.menu = menu
        }
        let rect = firstRect(for: range)
        menu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: rect.midX, y: rect.minY)))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        let actions = (delegate as? PickableText.Coordinator)?.actions
        return UIMenu(children: quoteActions(quote: actions?.quote) + suggestedActions)
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        selectedTextRange.map { firstRect(for: $0) } ?? .null
    }
}
