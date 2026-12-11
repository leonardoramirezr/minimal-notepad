import AppKit

/// A text view that can show line numbers in its left margin.
///
/// The editor numbers its lines. The Markdown preview shows, beside each rendered
/// paragraph, the number of the Markdown line it came from, so a number points at the
/// same text in both views.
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
        needsDisplay = true
    }

    private func applyMargins() {
        let inset = NSSize(width: max(baseMargins.width, gutterWidth), height: baseMargins.height)
        if textContainerInset != inset {
            textContainerInset = inset
        }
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

    /// The strip left of the text that is on screen.
    private var gutterRect: NSRect {
        let visible = visibleRect
        return NSRect(x: 0, y: visible.minY, width: textContainerOrigin.x, height: visible.height)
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
            selector: #selector(textStorageDidProcessEditing(_:)),
            name: NSTextStorage.didProcessEditingNotification,
            object: textStorage
        )
        observedStorage = textStorage
    }

    @objc private func textStorageDidProcessEditing(_ notification: Notification) {
        countsAreStale = true
        guard showsLineNumbers else { return }
        // The lines after an edit may have moved, and the text views only redraw the
        // text itself, so the numbers on screen are drawn again too.
        setNeedsDisplay(gutterRect)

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
            setNeedsDisplay(gutterRect)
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

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawLineNumbers(in: dirtyRect)
    }

    private func drawLineNumbers(in dirtyRect: NSRect) {
        guard showsLineNumbers, let layoutManager, let textContainer else { return }
        let origin = textContainerOrigin
        let right = origin.x - gutterGap
        guard dirtyRect.minX < right else { return }
        updateCountsIfNeeded()

        let text = string as NSString
        let font = lineNumberFont
        let currentLine = numbering == .lines ? currentLineNumber() : nil

        // The line fragments that cross the area being drawn.
        let area = NSRect(
            x: 0,
            y: dirtyRect.minY - origin.y,
            width: textContainer.size.width,
            height: dirtyRect.height
        )
        let glyphs = layoutManager.glyphRange(forBoundingRect: area, in: textContainer)
        // Table cells side by side share a number: it's drawn once, by the first cell.
        var lastNumber: Int?
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, fragmentGlyphs, _ in
            let index = layoutManager.characterIndexForGlyph(at: fragmentGlyphs.location)
            guard let number = self.lineNumber(startingAt: index, in: text), number != lastNumber else { return }
            lastNumber = number
            let baseline = origin.y + fragment.minY + layoutManager.location(forGlyphAt: fragmentGlyphs.location).y
            self.drawLineNumber(number, baseline: baseline, right: right, font: font, isCurrent: number == currentLine)
        }

        // The empty line after a final line break has no glyphs of its own.
        if numbering == .lines, layoutManager.extraLineFragmentTextContainer === textContainer {
            let fragment = layoutManager.extraLineFragmentRect.offsetBy(dx: 0, dy: origin.y)
            if fragment.maxY >= dirtyRect.minY, fragment.minY <= dirtyRect.maxY {
                let number = lineStarts.count
                let ascender = (typingAttributes[.font] as? NSFont)?.ascender ?? font.ascender
                drawLineNumber(number, baseline: fragment.minY + ascender, right: right, font: font, isCurrent: number == currentLine)
            }
        }
    }

    private func drawLineNumber(_ number: Int, baseline: CGFloat, right: CGFloat, font: NSFont, isCurrent: Bool) {
        let label = NSAttributedString(string: String(number), attributes: [
            .font: font,
            .foregroundColor: isCurrent ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor,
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
