import AppKit

/// Floats over the top-right corner of the editor, or the Markdown preview, to search it,
/// and to replace what it finds in the editor.
///
/// It searches as you type, highlights every match and selects the current one. Four
/// toggles, lit while they're on, choose how the query matches: case, whole words,
/// diacritics, or a regular expression used exactly as written, which turns the other
/// three off for as long as it is on. A second row, shown with the disclosure button on
/// the left, replaces the current match or all of them.
final class FindBarView: NSView, NSTextFieldDelegate {
    static let preferredWidth: CGFloat = 470

    /// The text view being searched: the editor, or the Markdown preview while it's shown.
    /// Setting it moves the highlights there; `nil` removes them.
    var target: NSTextView? {
        didSet {
            guard target !== oldValue else { return }
            let center = NotificationCenter.default
            if let oldValue {
                removeHighlights(from: oldValue)
                center.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: oldValue)
                center.removeObserver(self, name: NSText.didChangeNotification, object: oldValue)
            }
            if let target {
                center.addObserver(
                    self,
                    selector: #selector(targetSelectionDidChange(_:)),
                    name: NSTextView.didChangeSelectionNotification,
                    object: target
                )
                center.addObserver(
                    self,
                    selector: #selector(targetTextDidChange(_:)),
                    name: NSText.didChangeNotification,
                    object: target
                )
            }
            search(revealing: false)
        }
    }

    /// Called when the bar asks to be closed, with Escape or its close button.
    var onClose: (() -> Void)?

    /// Called when the replace row is shown or hidden, so the bar can be given its new height.
    var onHeightChange: (() -> Void)?

    /// One row, or two while the replace row is showing.
    var preferredHeight: CGFloat {
        2 * verticalPadding + rowHeight * (showsReplace ? 2 : 1)
    }

    private(set) var showsReplace = false

    private let defaults = UserDefaults.standard
    private let matchesCaseKey = "findMatchesCase"
    private let matchesWholeWordsKey = "findMatchesWholeWords"
    private let matchesDiacriticsKey = "findMatchesDiacritics"
    private let usesRegexKey = "findUsesRegex"

    private let padding: CGFloat = 6
    private let verticalPadding: CGFloat = 4
    private let rowHeight: CGFloat = 28
    private let disclosureSize = NSSize(width: 16, height: 22)
    private let toggleSize = NSSize(width: 24, height: 22)
    private let iconButtonSize = NSSize(width: 22, height: 22)
    private let minFieldWidth: CGFloat = 80
    private let minCountWidth: CGFloat = 56
    private let highlightColor = NSColor.systemYellow.withAlphaComponent(0.35)

    private var background: NSBox!
    private var disclosureButton: NSButton!
    private var field: NSTextField!
    private var caseButton: FindOptionButton!
    private var wordButton: FindOptionButton!
    private var diacriticsButton: FindOptionButton!
    private var regexButton: FindOptionButton!
    private var countLabel: NSTextField!
    private var previousButton: NSButton!
    private var nextButton: NSButton!
    private var closeButton: NSButton!
    private var replaceField: NSTextField!
    private var replaceButton: NSButton!
    private var replaceAllButton: NSButton!

    private var options = SearchOptions()
    /// Every match in the target, in order and without overlaps.
    private var matches: [NSRange] = []
    /// Why the query doesn't compile as a regular expression, when it doesn't.
    private var patternError: String?
    /// Shown instead of the match count, such as "Replaced 12", until the next search.
    private var notice: String?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        options = SearchOptions(
            matchesCase: defaults.bool(forKey: matchesCaseKey),
            matchesWholeWords: defaults.bool(forKey: matchesWholeWordsKey),
            matchesDiacritics: defaults.bool(forKey: matchesDiacriticsKey),
            usesRegex: defaults.bool(forKey: usesRegexKey)
        )
        buildContent()
        updateOptionButtons()
        updateReplaceRow()
        updateCount()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Content

    private func buildContent() {
        wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.2)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        self.shadow = shadow

        let background = NSBox()
        background.boxType = .custom
        background.titlePosition = .noTitle
        background.cornerRadius = 7
        background.borderWidth = 1
        background.borderColor = .separatorColor
        background.fillColor = .windowBackgroundColor
        addSubview(background)
        self.background = background

        disclosureButton = addIconButton("chevron.right", description: "Show Replace", action: #selector(disclosureClicked(_:)))
        disclosureButton.frame.size = disclosureSize

        field = addField(placeholder: "Find")
        field.toolTip = "Return finds the next match, Shift-Return the previous one"

        caseButton = addOptionButton(
            "Aa",
            font: NSFont.systemFont(ofSize: 12, weight: .medium),
            name: "Match Case"
        )
        wordButton = addOptionButton(
            "ab",
            font: NSFont.systemFont(ofSize: 12, weight: .medium),
            bracketed: true,
            name: "Match Whole Words"
        )
        diacriticsButton = addOptionButton(
            "á",
            font: NSFont.systemFont(ofSize: 13, weight: .medium),
            name: "Match Diacritics (a ≠ á, n ≠ ñ)"
        )
        regexButton = addOptionButton(
            ".*",
            font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
            name: "Use Regular Expression"
        )
        regexButton.toolTip = "Use Regular Expression, exactly as written: the other options don't apply. Start it with (?i) to ignore case."

        let count = NSTextField(labelWithString: "0 of 0")
        count.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.textColor = .secondaryLabelColor
        count.alignment = .center
        count.lineBreakMode = .byClipping
        count.sizeToFit()
        count.stringValue = ""
        addSubview(count)
        self.countLabel = count

        previousButton = addIconButton("chevron.up", description: "Previous Match", action: #selector(previousClicked(_:)))
        previousButton.toolTip = "Previous Match (⇧⌘G)"
        nextButton = addIconButton("chevron.down", description: "Next Match", action: #selector(nextClicked(_:)))
        nextButton.toolTip = "Next Match (⌘G)"
        closeButton = addIconButton("xmark", description: "Close", action: #selector(closeClicked(_:)))
        closeButton.toolTip = "Close (Esc)"

        replaceField = addField(placeholder: "Replace")
        replaceButton = addTextButton("Replace", action: #selector(replaceClicked(_:)))
        replaceButton.toolTip = "Replace this match and go to the next one (Return in the replace field)"
        replaceAllButton = addTextButton("Replace All", action: #selector(replaceAllClicked(_:)))
        replaceAllButton.toolTip = "Replace every match (Option-Return in the replace field)"

        // Tab goes between the two fields; a hidden replace field is skipped.
        field.nextKeyView = replaceField
        replaceField.nextKeyView = field

        // Over the bar the pointer is an arrow, not the I-beam of the text underneath.
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))

        layoutContent()
    }

    private func addField(placeholder: String) -> NSTextField {
        let field = NSTextField()
        field.placeholderString = placeholder
        field.font = NSFont.systemFont(ofSize: 13)
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel(placeholder)
        field.sizeToFit()
        addSubview(field)
        return field
    }

    private func addOptionButton(_ glyph: String, font: NSFont, bracketed: Bool = false, name: String) -> FindOptionButton {
        let button = FindOptionButton(glyph: glyph, font: font, bracketed: bracketed, name: name)
        button.frame.size = toggleSize
        button.target = self
        button.action = #selector(optionClicked(_:))
        addSubview(button)
        return button
    }

    private func addIconButton(_ symbolName: String, description: String, action: Selector) -> NSButton {
        let button = NSButton(title: "", target: self, action: action)
        setSymbol(symbolName, description: description, of: button)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.frame.size = iconButtonSize
        addSubview(button)
        return button
    }

    private func setSymbol(_ symbolName: String, description: String, of button: NSButton) {
        let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: description)?
            .withSymbolConfiguration(configuration)
    }

    private func addTextButton(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.controlSize = .small
        button.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        button.sizeToFit()
        addSubview(button)
        return button
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        layoutContent()
    }

    /// Lays the first row out from the right; the find field takes whatever width is
    /// left. The replace row lines up under it: its field under the find field, its
    /// buttons under the toggles.
    private func layoutContent() {
        background.frame = bounds

        func place(_ view: NSView, x: CGFloat, width: CGFloat, row: Int) {
            let height = view.frame.height
            let middle = verticalPadding + rowHeight * (CGFloat(row) + 0.5)
            view.frame = NSRect(x: x, y: (middle - height / 2).rounded(), width: width, height: height)
        }

        // The disclosure button sits on the left, in the middle of both rows.
        disclosureButton.frame = NSRect(
            x: 4,
            y: ((bounds.height - disclosureSize.height) / 2).rounded(),
            width: disclosureSize.width,
            height: disclosureSize.height
        )
        let fieldX = disclosureButton.frame.maxX + 2

        var x = bounds.width - padding
        for button in [closeButton!, nextButton!, previousButton!] {
            x -= iconButtonSize.width
            place(button, x: x, width: iconButtonSize.width, row: 0)
        }

        let countWidth = max(minCountWidth, ceil(countLabel.attributedStringValue.size().width) + 4)
        x -= 4 + countWidth
        place(countLabel, x: x, width: countWidth, row: 0)
        x -= 4

        for button in [regexButton!, diacriticsButton!, wordButton!, caseButton!] {
            x -= toggleSize.width
            place(button, x: x, width: toggleSize.width, row: 0)
        }
        let togglesX = x
        x -= 6

        let fieldWidth = max(x - fieldX, minFieldWidth)
        place(field, x: fieldX, width: fieldWidth, row: 0)

        place(replaceField, x: fieldX, width: fieldWidth, row: 1)
        place(replaceButton, x: togglesX, width: replaceButton.frame.width, row: 1)
        place(replaceAllButton, x: replaceButton.frame.maxX + 4, width: replaceAllButton.frame.width, row: 1)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    /// Scrolling over the bar scrolls the text underneath it.
    override func scrollWheel(with event: NSEvent) {
        target?.enclosingScrollView?.scrollWheel(with: event)
    }

    // MARK: - Using the bar

    /// Puts the cursor in the find field, with its text selected so typing replaces it.
    func focusField() {
        focus(field)
    }

    /// Shows the replace row and puts the cursor in it, or in the find field while
    /// there's nothing to find yet.
    func beginReplacing() {
        setReplaceVisible(true)
        focus(field.stringValue.isEmpty ? field! : replaceField!)
    }

    func setReplaceVisible(_ visible: Bool) {
        guard visible != showsReplace else { return }
        if !visible, replaceField.currentEditor() != nil {
            window?.makeFirstResponder(field)
        }
        showsReplace = visible
        updateReplaceRow()
        onHeightChange?()
        layoutContent()
    }

    private func focus(_ textField: NSTextField) {
        window?.makeFirstResponder(textField)
        textField.currentEditor()?.selectAll(nil)
    }

    /// Searches for `text` from the selection on. In regular expression mode the text is
    /// escaped, so it is still found as written.
    func useQuery(_ text: String) {
        field.stringValue = options.usesRegex ? NSRegularExpression.escapedPattern(for: text) : text
        search(revealing: true)
    }

    /// Selects the first match after the selection, going back to the top after the last one.
    func findNext() {
        step(forward: true)
    }

    /// Selects the last match before the selection, going round to the end before the first one.
    func findPrevious() {
        step(forward: false)
    }

    /// Searches again after the text of `textView` was replaced without a change
    /// notification, as when the preview is rendered again.
    func textDidChange(in textView: NSTextView) {
        guard textView === target else { return }
        search(revealing: false)
    }

    // MARK: - Searching

    /// Finds every match in the target and highlights them. With `revealing`, the first
    /// match from the start of the selection on is selected and scrolled to.
    private func search(revealing: Bool) {
        matches = []
        patternError = nil
        notice = nil
        if let target {
            do {
                matches = try TextSearch.matches(of: field.stringValue, in: target.string, options: options)
            } catch {
                patternError = error.localizedDescription
            }
            highlightMatches(in: target)
        }

        if revealing, let target, !matches.isEmpty {
            let index = firstMatch(startingAtOrAfter: target.selectedRange().location)
            selectMatch(index < matches.count ? index : 0)
        } else {
            updateCount()
        }
    }

    private func step(forward: Bool) {
        guard !field.stringValue.isEmpty else {
            focusField()
            return
        }
        guard let target, !matches.isEmpty else {
            NSSound.beep()
            return
        }

        notice = nil
        let selection = target.selectedRange()
        let index: Int
        if forward {
            let next = firstMatch(startingAtOrAfter: NSMaxRange(selection))
            index = next < matches.count ? next : 0
        } else {
            let previous = firstMatch(startingAtOrAfter: selection.location) - 1
            index = previous >= 0 ? previous : matches.count - 1
        }
        selectMatch(index)
    }

    /// The index of the first match that starts at or after `location`, or `matches.count`.
    private func firstMatch(startingAtOrAfter location: Int) -> Int {
        var low = 0
        var high = matches.count
        while low < high {
            let middle = (low + high) / 2
            if matches[middle].location < location {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }

    /// The match that is selected in the target, if one is.
    private var currentIndex: Int? {
        guard let target, !matches.isEmpty else { return nil }
        let selection = target.selectedRange()
        let index = firstMatch(startingAtOrAfter: selection.location)
        guard index < matches.count, NSEqualRanges(matches[index], selection) else { return nil }
        return index
    }

    private func selectMatch(_ index: Int) {
        guard let target else { return }
        let range = matches[index]
        target.setSelectedRange(range)
        target.scrollRangeToVisible(range)
        scrollOutFromUnderBar(range, in: target)
        target.showFindIndicator(for: range)
        updateCount()
    }

    /// Scrolls a little further when the match would end up hidden behind the bar.
    private func scrollOutFromUnderBar(_ range: NSRange, in textView: NSTextView) {
        guard window != nil,
              let layoutManager = textView.layoutManager,
              let container = textView.textContainer
        else { return }

        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let origin = textView.textContainerOrigin
        let matchRect = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: origin.x, dy: origin.y)
        let barRect = convert(bounds, to: textView)
        guard matchRect.intersects(barRect) else { return }

        // Text views are flipped: bring the match down to just below the bar.
        let visible = textView.visibleRect
        let y = max(visible.minY - (barRect.maxY - matchRect.minY) - 8, 0)
        textView.scroll(NSPoint(x: visible.minX, y: y))
    }

    /// Temporary attributes only change how the text is drawn: they aren't saved, copied or undone.
    private func highlightMatches(in textView: NSTextView) {
        removeHighlights(from: textView)
        guard let layoutManager = textView.layoutManager else { return }
        for range in matches {
            layoutManager.addTemporaryAttribute(.backgroundColor, value: highlightColor, forCharacterRange: range)
        }
    }

    private func removeHighlights(from textView: NSTextView) {
        guard let layoutManager = textView.layoutManager else { return }
        let length = (textView.string as NSString).length
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
    }

    @objc private func targetSelectionDidChange(_ notification: Notification) {
        updateCount()
    }

    /// The text was edited, by typing or by a replacement: search again without moving
    /// the selection.
    @objc private func targetTextDidChange(_ notification: Notification) {
        search(revealing: false)
    }

    /// Shows "2 of 5" while a match is selected, or how many there are.
    private func updateCount() {
        let text: String
        if patternError != nil {
            text = "Invalid regex"
        } else if let notice {
            text = notice
        } else if field.stringValue.isEmpty {
            text = ""
        } else if matches.isEmpty {
            text = "No results"
        } else if let currentIndex {
            text = "\(currentIndex + 1) of \(matches.count)"
        } else {
            text = matches.count == 1 ? "1 match" : "\(matches.count) matches"
        }

        countLabel.textColor = patternError != nil ? .systemRed : .secondaryLabelColor
        countLabel.toolTip = patternError
        previousButton.isEnabled = !matches.isEmpty
        nextButton.isEnabled = !matches.isEmpty
        updateReplaceRow()
        if countLabel.stringValue != text {
            countLabel.stringValue = text
            layoutContent()
        }
    }

    // MARK: - Replacing

    /// Only the editor can be changed: the Markdown preview is rendered from it.
    private var canReplace: Bool {
        target?.isEditable == true
    }

    private func updateReplaceRow() {
        let replaceRow: [NSView] = [replaceField, replaceButton, replaceAllButton]
        for view in replaceRow {
            view.isHidden = !showsReplace
        }
        replaceField.isEnabled = canReplace
        replaceField.toolTip = canReplace
            ? (options.usesRegex
                ? "$1, $2… insert the groups the expression captured, \\n a line break and \\t a tab"
                : nil)
            : "The Markdown preview can't be changed: turn Markdown off to replace"
        replaceButton.isEnabled = canReplace && !matches.isEmpty
        replaceAllButton.isEnabled = canReplace && !matches.isEmpty

        let symbol = showsReplace ? "chevron.down" : "chevron.right"
        let description = showsReplace ? "Hide Replace" : "Show Replace"
        if disclosureButton.toolTip != description {
            setSymbol(symbol, description: description, of: disclosureButton)
            disclosureButton.toolTip = description
        }
    }

    /// Replaces the selected match and selects the next one. With no match selected
    /// yet, it only selects the next one, so you see what is about to change.
    private func replaceCurrent() {
        guard let target, canReplace, let textStorage = target.textStorage, !matches.isEmpty else {
            NSSound.beep()
            return
        }
        guard let index = currentIndex else {
            findNext()
            return
        }

        let range = matches[index]
        let replacement: String
        do {
            guard let text = try TextSearch.replacement(
                forMatchAt: range,
                of: field.stringValue,
                in: target.string,
                options: options,
                template: replaceField.stringValue
            ) else {
                findNext()
                return
            }
            replacement = text
        } catch {
            NSSound.beep()
            return
        }

        target.breakUndoCoalescing()
        guard target.shouldChangeText(in: range, replacementString: replacement) else { return }
        textStorage.replaceCharacters(in: range, with: replacement)
        // Posts the change notification, which searches again.
        target.didChangeText()
        target.undoManager?.setActionName("Replace")

        // Carry on from the end of the new text, so it is never matched again.
        let end = range.location + (replacement as NSString).length
        target.setSelectedRange(NSRange(location: end, length: 0))
        if matches.isEmpty {
            target.scrollRangeToVisible(NSRange(location: end, length: 0))
        } else {
            findNext()
        }
    }

    /// Replaces every match at once, as one change that a single Undo takes back.
    private func replaceAll() {
        guard let target, canReplace, let textStorage = target.textStorage else {
            NSSound.beep()
            return
        }

        let edits: [(range: NSRange, text: String)]
        do {
            edits = try TextSearch.replacements(
                of: field.stringValue,
                in: target.string,
                options: options,
                template: replaceField.stringValue
            )
        } catch {
            NSSound.beep()
            return
        }
        guard !edits.isEmpty else {
            NSSound.beep()
            return
        }

        target.breakUndoCoalescing()
        guard target.shouldChangeText(
            inRanges: edits.map { NSValue(range: $0.range) },
            replacementStrings: edits.map { $0.text }
        ) else { return }
        textStorage.beginEditing()
        // From the end, so the ranges still ahead keep their places.
        for edit in edits.reversed() {
            textStorage.replaceCharacters(in: edit.range, with: edit.text)
        }
        textStorage.endEditing()
        target.didChangeText()
        target.undoManager?.setActionName("Replace All")

        notice = "Replaced \(edits.count)"
        updateCount()
    }

    // MARK: - Options

    /// The three options that a regular expression overrides are shown off, and can't
    /// be changed, while it is on; they come back as they were when it's turned off.
    private func updateOptionButtons() {
        let regex = options.usesRegex
        caseButton.state = options.matchesCase && !regex ? .on : .off
        wordButton.state = options.matchesWholeWords && !regex ? .on : .off
        diacriticsButton.state = options.matchesDiacritics && !regex ? .on : .off
        regexButton.state = regex ? .on : .off
        for button in [caseButton!, wordButton!, diacriticsButton!] {
            button.isEnabled = !regex
        }
    }

    @objc private func optionClicked(_ sender: FindOptionButton) {
        let isOn = sender.state == .on
        if sender === caseButton {
            options.matchesCase = isOn
        } else if sender === wordButton {
            options.matchesWholeWords = isOn
        } else if sender === diacriticsButton {
            options.matchesDiacritics = isOn
        } else if sender === regexButton {
            options.usesRegex = isOn
        }

        defaults.set(options.matchesCase, forKey: matchesCaseKey)
        defaults.set(options.matchesWholeWords, forKey: matchesWholeWordsKey)
        defaults.set(options.matchesDiacritics, forKey: matchesDiacriticsKey)
        defaults.set(options.usesRegex, forKey: usesRegexKey)
        updateOptionButtons()
        search(revealing: true)
    }

    // MARK: - Buttons

    @objc private func disclosureClicked(_ sender: Any?) {
        setReplaceVisible(!showsReplace)
    }

    @objc private func previousClicked(_ sender: Any?) {
        findPrevious()
    }

    @objc private func nextClicked(_ sender: Any?) {
        findNext()
    }

    @objc private func closeClicked(_ sender: Any?) {
        onClose?()
    }

    @objc private func replaceClicked(_ sender: Any?) {
        replaceCurrent()
    }

    @objc private func replaceAllClicked(_ sender: Any?) {
        replaceAll()
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as? NSTextField === field else { return }
        search(revealing: true)
    }

    /// In the find field Return finds the next match and Shift-Return the previous one;
    /// in the replace field Return replaces and Option-Return replaces all. Escape
    /// closes the bar from either.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            if control === replaceField {
                replaceCurrent()
            } else if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                findPrevious()
            } else {
                findNext()
            }
            return true
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            guard control === replaceField else { return false }
            replaceAll()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?()
            return true
        default:
            return false
        }
    }
}

/// A find option toggle drawn as a small glyph: lit, in the accent colour on a tinted
/// background, while it's on, and dimmed while it's off.
final class FindOptionButton: NSButton {
    private let glyph: String
    private let glyphFont: NSFont
    /// Draws a bracket under the glyph, the usual sign for "whole word".
    private let bracketed: Bool

    /// `name` is the tooltip and what VoiceOver reads.
    init(glyph: String, font: NSFont, bracketed: Bool, name: String) {
        self.glyph = glyph
        self.glyphFont = font
        self.bracketed = bracketed
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 22))
        setButtonType(.pushOnPushOff)
        isBordered = false
        title = ""
        toolTip = name
        setAccessibilityLabel(name)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    /// Drawn by `draw(_:)` below, also inside the layer-backed bar.
    override var wantsUpdateLayer: Bool { false }

    override var state: NSControl.StateValue {
        didSet { needsDisplay = true }
    }

    override var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    private var shape: NSBezierPath {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 4, yRadius: 4)
    }

    override func draw(_ dirtyRect: NSRect) {
        let isOn = state == .on
        let shape = self.shape
        if isOn {
            NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
            shape.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.6).setStroke()
            shape.lineWidth = 1
            shape.stroke()
        }
        if isHighlighted {
            NSColor.labelColor.withAlphaComponent(0.12).setFill()
            shape.fill()
        }

        let color: NSColor
        if !isEnabled {
            color = .tertiaryLabelColor
        } else if isOn {
            color = .controlAccentColor
        } else {
            color = .secondaryLabelColor
        }

        let text = NSAttributedString(string: glyph, attributes: [.font: glyphFont, .foregroundColor: color])
        let size = text.size()
        let origin = NSPoint(
            x: ((bounds.width - size.width) / 2).rounded(),
            y: ((bounds.height - size.height) / 2).rounded() - (bracketed ? 1 : 0)
        )
        text.draw(at: origin)

        guard bracketed else { return }
        let baseline = origin.y + glyphFont.ascender
        let y = (baseline + 2).rounded() + 0.5
        let left = (origin.x - 1.5).rounded() + 0.5
        let right = (origin.x + size.width + 1.5).rounded() - 0.5
        let bracket = NSBezierPath()
        bracket.move(to: NSPoint(x: left, y: y - 3))
        bracket.line(to: NSPoint(x: left, y: y))
        bracket.line(to: NSPoint(x: right, y: y))
        bracket.line(to: NSPoint(x: right, y: y - 3))
        bracket.lineWidth = 1
        color.setStroke()
        bracket.stroke()
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        shape.fill()
    }
}
