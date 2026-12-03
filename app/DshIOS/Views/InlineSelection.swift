import SwiftUI
import UIKit

/// Text picked out in place (#366): a double tap on a message turns its text into text views,
/// the word under the finger selected, as a double tap does in any text on the phone; the
/// selection's menu offers 「引用」 (and in a Bot's chat 「批注」, as ds-bot's own window does).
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
    func pickedOver(_ text: NSAttributedString, lineLimit: Int? = nil, tint: UIColor? = nil) -> some View {
        hidden().overlay(alignment: .topLeading) { PickableText(text: text, lineLimit: lineLimit, tint: tint) }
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

/// Text that can be picked from, in the frame of the `Text` it stands in for (`pickedOver`).
struct PickableText: UIViewRepresentable {
    let text: NSAttributedString
    /// A folded message's lines, cut off as its `Text` was.
    var lineLimit: Int?
    var tint: UIColor?
    @Environment(\.inlineSelection) private var selection
    @Environment(\.conversationActions) private var actions
    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PickingTextView {
        // TextKit 1: it keeps to the line height given; TextKit 2 sets a line with Chinese in it
        // as tall as the fallback font's line, and the lines would drift from the `Text` below.
        let view = PickingTextView(usingTextLayoutManager: false)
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
        view.textContainer.maximumNumberOfLines = lineLimit ?? 0
        view.textContainer.lineBreakMode = lineLimit == nil ? .byWordWrapping : .byTruncatingTail
        view.tintColor = tint
        view.selection = selection
        selection?.register(view)
        return view
    }

    func updateUIView(_ view: PickingTextView, context: Context) {
        context.coordinator.actions = actions
        context.coordinator.openURL = openURL
        view.selection = selection
        // Set again only when the words change: each pass makes the text anew (its pictures new
        // objects), and setting it would take away what the reader has selected.
        if context.coordinator.shown != text.string {
            view.attributedText = text
            context.coordinator.shown = text.string
        }
        view.textContainer.maximumNumberOfLines = lineLimit ?? 0
        view.textContainer.lineBreakMode = lineLimit == nil ? .byWordWrapping : .byTruncatingTail
    }

    /// The frame of the `Text` under it, and taller where its own lines need it: a text view
    /// leaves the line spacing under its last line too, and a line that does not fit is not drawn.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PickingTextView, context: Context) -> CGSize? {
        let width = proposal.width.map { $0.isFinite ? $0 : CGFloat.greatestFiniteMagnitude } ?? .greatestFiniteMagnitude
        let fitted = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        guard width < .greatestFiniteMagnitude, let height = proposal.height, height.isFinite else { return fitted }
        return CGSize(width: width, height: max(height, ceil(fitted.height)))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var shown = ""
        var actions = ConversationActions()
        var openURL: OpenURLAction?

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let view = textView as? PickingTextView else { return nil }
            return UIMenu(children: view.quoteActions(quote: actions.quote, annotate: actions.annotate) + suggestedActions)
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

/// A text view whose copy and quote give the text as written (`RenderedText.written`).
final class PickingTextView: UITextView, UIEditMenuInteractionDelegate {
    weak var selection: InlineSelection?
    private var menu: UIEditMenuInteraction?

    var writtenSelection: String { RenderedText.written(attributedText, range: selectedRange) }

    override func layoutSubviews() {
        super.layoutSubviews()
        selection?.laidOut(self)
    }

    override func copy(_ sender: Any?) {
        UIPasteboard.general.string = writtenSelection
    }

    /// 「引用」 and 「批注」 for what is selected; each lets the message go back to drawn text.
    func quoteActions(quote: ((String) -> Void)?, annotate: ((String) -> Void)?) -> [UIMenuElement] {
        let text = writtenSelection
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var items: [UIMenuElement] = []
        if let quote {
            items.append(UIAction(title: String(localized: "引用"), image: UIImage(systemName: "quote.opening")) { [weak self] _ in
                quote(text)
                self?.selection?.clear()
            })
        }
        if let annotate {
            items.append(UIAction(title: String(localized: "批注"), image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
                annotate(text)
                self?.selection?.clear()
            })
        }
        return items
    }

    /// The word at `point` selected, with its menu, as a double tap in text does.
    func selectWord(at point: CGPoint) {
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
        return UIMenu(children: quoteActions(quote: actions?.quote, annotate: actions?.annotate) + suggestedActions)
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        selectedTextRange.map { firstRect(for: $0) } ?? .null
    }
}
