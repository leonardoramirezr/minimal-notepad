import AppKit

/// A text view that can show line numbers in a gutter left of its text, as code
/// editors do.
///
/// The editor numbers its lines. The Markdown preview shows, beside each rendered
/// paragraph, the number of the Markdown line it came from, so a number points at the
/// same text in both views.
///
/// The numbers are drawn by a view of their own over the scroll view rather than by
/// the text view, so they show however AppKit draws and scrolls the text.
class NumberedTextView: NSTextView {
    enum Numbering {
        /// Every line of the text, as the editor shows it. A wrapped line has one number.
        case lines
        /// The Markdown line each rendered paragraph came from, as
        /// `MarkdownRenderer.sourceLineAttribute` records it.
        case markdownSource
    }

    var numbering: Numbering = .lines {
        didSet { lineNumbersChanged() }
    }

    var showsLineNumbers = false {
        didSet {
            guard showsLineNumbers != oldValue else { return }
            lineNumbersChanged()
        }
    }

    var lineNumberFontSize: CGFloat = 12 {
        didSet {
            guard lineNumberFontSize != oldValue else { return }
            lineNumbersChanged()
        }
    }

    /// The space left of the numbers.
    private let gutterLeading: CGFloat = 8
    /// The space between the numbers and the text.
    private let gutterGap: CGFloat = 10

    /// The margins without line numbers. With them the side margins widen when the
    /// numbers don't fit on the left; text container insets are the same on both sides.
    private var baseMargins = NSSize.zero

    /// Where each line starts, as UTF-16 offsets, while numbering lines.
    private var lineStarts = [0]
    /// The highest Markdown line number in the preview.
    private var largestSourceLine = 0
    private var countsAreStale = true
    private weak var observedStorage: NSTextStorage?
    private var marginUpdateIsPending = false
    private let gutter = LineNumberGutter(frame: .zero)
    private weak var observedClipView: NSClipView?

    /// Sets the space around the text, which line numbers widen as they need.
    func setMargins(_ margins: NSSize) {
        baseMargins = margins
        applyMargins()
    }

    private var lineNumberFont: NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: lineNumberFontSize, weight: .regular)
    }

    private func lineNumbersChanged() {
        observeTextStorage()
        countsAreStale = true
        applyMargins()
    }

    private func applyMargins() {
        let inset = NSSize(width: max(baseMargins.width, gutterWidth), height: baseMargins.height)
        if textContainerInset != inset {
            textContainerInset = inset
        }
        layoutGutter()
    }

    /// Wide enough for the largest number, with at least two digits so it doesn't grow
    /// at the tenth line.
    private var gutterWidth: CGFloat {
        guard showsLineNumbers else { return 0 }
        updateCountsIfNeeded()
        let largest = numbering == .lines ? lineStarts.count : largestSourceLine
        let digits = max(2, String(largest).count)
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: lineNumberFont]).width
        return ceil(gutterLeading + CGFloat(digits) * digitWidth + gutterGap)
    }

    // MARK: - The gutter

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        installGutter()
    }

    /// Puts the gutter over the scroll view, beside the clip view the text scrolls in.
    private func installGutter() {
        guard let scrollView = enclosingScrollView else { return }
        if gutter.superview !== scrollView {
            gutter.removeFromSuperview()
            gutter.textView = self
            if #available(macOS 14, *) {
                gutter.clipsToBounds = true
            }
            let clipView = scrollView.contentView
            scrollView.addSubview(gutter, positioned: .above, relativeTo: clipView)

            // The numbers follow the text as it scrolls, and the gutter the clip view's size.
            clipView.postsBoundsChangedNotifications = true
            clipView.postsFrameChangedNotifications = true
            let center = NotificationCenter.default
            if let observedClipView {
                center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: observedClipView)
                center.removeObserver(self, name: NSView.frameDidChangeNotification, object: observedClipView)
            }
            observedClipView = clipView
            center.addObserver(
                self,
                selector: #selector(clipViewMoved(_:)),
                name: NSView.boundsDidChangeNotification,
                object: clipView
            )
            center.addObserver(
                self,
                selector: #selector(clipViewMoved(_:)),
                name: NSView.frameDidChangeNotification,
                object: clipView
            )
        }
        layoutGutter()
    }

    @objc private func clipViewMoved(_ notification: Notification) {
        layoutGutter()
    }

    /// Places the gutter just left of the text, over the text view's left margin, and
    /// as tall as the part of the text on screen.
    private func layoutGutter() {
        guard let scrollView = enclosingScrollView, gutter.superview === scrollView else { return }
        gutter.isHidden = !showsLineNumbers
        guard showsLineNumbers else { return }

        let clip = scrollView.contentView.frame
        let textLeft = scrollView.convert(NSPoint(x: textContainerOrigin.x, y: 0), from: self).x
        let left = max(clip.minX, textLeft - gutterWidth)
        let frame = NSRect(x: left, y: clip.minY, width: max(textLeft - left, 0), height: clip.height)
        if gutter.frame != frame {
            gutter.frame = frame
        }
        gutter.needsDisplay = true
    }

    // MARK: - Following the text

    private func observeTextStorage() {
        guard let textStorage, textStorage !== observedStorage else { return }
        let center = NotificationCenter.default
        if let observedStorage {
            center.removeObserver(self, name: NSTextStorage.didProcessEditingNotification, object: observedStorage)
        }
        center.addObserver(
            self,
            selector: #selector(textStorageFinishedEditing(_:)),
            name: NSTextStorage.didProcessEditingNotification,
            object: textStorage
        )
        observedStorage = textStorage
    }

    @objc private func textStorageFinishedEditing(_ notification: Notification) {
        countsAreStale = true
        guard showsLineNumbers else { return }
        // The lines after an edit may have moved, so the numbers are drawn again.
        gutter.needsDisplay = true

        // The margin widens once the numbers need another digit. Insets aren't changed
        // while the text storage is still processing the edit.
        guard !marginUpdateIsPending else { return }
        marginUpdateIsPending = true
        Task { [weak self] in
            guard let self else { return }
            self.marginUpdateIsPending = false
            self.applyMargins()
        }
    }

    /// The number of the cursor's line is drawn brighter, so it moves with the cursor.
    override func setSelectedRanges(
        _ ranges: [NSValue],
        affinity: NSSelectionAffinity,
        stillSelecting stillSelectingFlag: Bool
    ) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        if showsLineNumbers, numbering == .lines {
            gutter.needsDisplay = true
        }
    }

    private func updateCountsIfNeeded() {
        guard countsAreStale else { return }
        countsAreStale = false
        switch numbering {
        case .lines:
            lineStarts = Self.lineStarts(in: string as NSString)
        case .markdownSource:
            var largest = 0
            if let textStorage {
                let range = NSRange(location: 0, length: textStorage.length)
                textStorage.enumerateAttribute(MarkdownRenderer.sourceLineAttribute, in: range) { value, _, _ in
                    if let line = value as? Int {
                        largest = max(largest, line)
                    }
                }
            }
            largestSourceLine = largest
        }
    }

    /// Where each line starts. A line break at the very end starts one more, empty line.
    private static func lineStarts(in string: NSString) -> [Int] {
        var starts = [0]
        let length = string.length
        var location = 0
        while location < length {
            var end = 0
            var contentsEnd = 0
            string.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            guard contentsEnd < end else { break }
            starts.append(end)
            location = end
        }
        return starts
    }

    // MARK: - Drawing

    /// Draws the numbers of the lines on screen into the gutter.
    fileprivate func drawLineNumbers(in gutter: LineNumberGutter) {
        guard showsLineNumbers, let layoutManager, let textContainer else { return }
        updateCountsIfNeeded()

        let origin = textContainerOrigin
        let right = gutter.bounds.maxX - gutterGap
        let text = string as NSString
        let font = lineNumberFont
        let currentLine = numbering == .lines ? currentLineNumber() : nil
        // Both views are flipped and only scroll apart vertically: a line's place in the
        // gutter is its place in the text view moved by this much.
        let offset = gutter.convert(NSPoint.zero, from: self).y

        // The line fragments of the text on screen.
        let visible = visibleRect
        let area = NSRect(
            x: 0,
            y: visible.minY - origin.y,
            width: textContainer.size.width,
            height: visible.height
        )
        let glyphs = layoutManager.glyphRange(forBoundingRect: area, in: textContainer)
        // Table cells side by side share a number: it's drawn once, by the first cell.
        var lastNumber: Int?
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, fragmentGlyphs, _ in
            let index = layoutManager.characterIndexForGlyph(at: fragmentGlyphs.location)
            guard let number = self.lineNumber(startingAt: index, in: text), number != lastNumber else { return }
            lastNumber = number
            let baseline = origin.y + fragment.minY + layoutManager.location(forGlyphAt: fragmentGlyphs.location).y
            self.drawLineNumber(number, baseline: baseline + offset, right: right, font: font, isCurrent: number == currentLine)
        }

        // The empty line after a final line break, or in an empty text, has no glyphs.
        if numbering == .lines, layoutManager.extraLineFragmentTextContainer === textContainer {
            let fragment = layoutManager.extraLineFragmentRect
            let typingFont = (typingAttributes[.font] as? NSFont) ?? self.font ?? font
            let baseline = origin.y + fragment.minY + layoutManager.defaultBaselineOffset(for: typingFont)
            let number = lineStarts.count
            drawLineNumber(number, baseline: baseline + offset, right: right, font: font, isCurrent: number == currentLine)
        }
    }

    private func drawLineNumber(_ number: Int, baseline: CGFloat, right: CGFloat, font: NSFont, isCurrent: Bool) {
        let label = NSAttributedString(string: String(number), attributes: [
            .font: font,
            .foregroundColor: isCurrent ? NSColor.labelColor : NSColor.secondaryLabelColor,
        ])
        let width = label.size().width
        label.draw(at: NSPoint(x: right - width, y: baseline - font.ascender))
    }

    /// The number beside a line fragment that starts at `index`, or `nil` when the
    /// fragment continues a wrapped line or has no number.
    private func lineNumber(startingAt index: Int, in text: NSString) -> Int? {
        switch numbering {
        case .lines:
            let line = Self.firstIndex(atOrAfter: index, in: lineStarts)
            guard line < lineStarts.count, lineStarts[line] == index else { return nil }
            return line + 1
        case .markdownSource:
            guard index < text.length, isParagraphStart(index, in: text) else { return nil }
            return textStorage?.attribute(MarkdownRenderer.sourceLineAttribute, at: index, effectiveRange: nil) as? Int
        }
    }

    private func isParagraphStart(_ index: Int, in text: NSString) -> Bool {
        guard index > 0 else { return true }
        switch text.character(at: index - 1) {
        case 0x0A, 0x0D, 0x2029:
            return true
        default:
            return false
        }
    }

    /// The line the cursor, or the start of the selection, is on.
    private func currentLineNumber() -> Int {
        // The number of lines that start at or before the cursor.
        Self.firstIndex(atOrAfter: selectedRange().location + 1, in: lineStarts)
    }

    /// The index of the first value at or after `value` in `sorted`, or `sorted.count`.
    private static func firstIndex(atOrAfter value: Int, in sorted: [Int]) -> Int {
        var low = 0
        var high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle] < value {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }
}

/// The column of line numbers beside a `NumberedTextView`. It stays in place over the
/// scroll view while the text scrolls, and lets clicks through to the text view.
private final class LineNumberGutter: NSView {
    weak var textView: NumberedTextView?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        textView?.drawLineNumbers(in: self)
    }
}
