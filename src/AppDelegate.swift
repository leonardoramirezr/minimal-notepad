import AppKit
import Foundation

class EditorTextView: NumberedTextView {
    private var isPastingPlainText = false

    /// Rich text (from a browser, Word, Google Docs, Pages, Notes…) is pasted as its Markdown.
    override func paste(_ sender: Any?) {
        guard !isPastingPlainText, isEditable, let markdown = RichTextPaste.markdown(from: .general) else {
            super.paste(sender)
            return
        }
        insertPastedText(markdown)
    }

    /// `Edit ▸ Paste as Plain Text` pastes the text without turning its formatting into Markdown.
    override func pasteAsPlainText(_ sender: Any?) {
        isPastingPlainText = true
        defer { isPastingPlainText = false }
        super.pasteAsPlainText(sender)
    }

    private func insertPastedText(_ text: String) {
        let range = selectedRange()
        breakUndoCoalescing()
        guard let textStorage, shouldChangeText(in: range, replacementString: text) else { return }
        textStorage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: typingAttributes))
        didChangeText()
        undoManager?.setActionName("Paste")

        let caret = NSRange(location: range.location + (text as NSString).length, length: 0)
        setSelectedRange(caret)
        scrollRangeToVisible(caret)
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags
        if modifiers.contains(.option), modifiers.isDisjoint(with: [.shift, .command, .control]),
            event.keyCode == 126 || event.keyCode == 125
        {
            moveLine(up: event.keyCode == 126)
            return
        }
        super.keyDown(with: event)
    }

    private func splitTerminator(_ text: String) -> (content: String, terminator: String) {
        for term in ["\r\n", "\n", "\r"] {
            if text.hasSuffix(term) {
                return (String(text.dropLast(term.count)), term)
            }
        }
        return (text, "")
    }

    private func moveLine(up: Bool) {
        guard let textStorage = self.textStorage else { return }
        let nsString = textStorage.string as NSString
        let selectedRange = self.selectedRange()
        let lineRange = nsString.lineRange(for: selectedRange)

        if up {
            guard lineRange.location > 0 else {
                NSSound.beep()
                return
            }
            let prevLineRange = nsString.lineRange(for: NSRange(location: lineRange.location - 1, length: 0))
            let (prevContent, prevTerm) = splitTerminator(nsString.substring(with: prevLineRange))
            let (curContent, curTerm) = splitTerminator(nsString.substring(with: lineRange))
            let newBlock = curContent + prevTerm + prevContent + curTerm
            let combinedRange = NSRange(
                location: prevLineRange.location,
                length: prevLineRange.length + lineRange.length
            )

            guard shouldChangeText(in: combinedRange, replacementString: newBlock) else { return }
            textStorage.replaceCharacters(in: combinedRange, with: newBlock)
            didChangeText()

            let offsetInLine = selectedRange.location - lineRange.location
            let newRange = NSRange(location: prevLineRange.location + offsetInLine, length: selectedRange.length)
            setSelectedRange(newRange)
            scrollRangeToVisible(newRange)
        } else {
            guard lineRange.location + lineRange.length < nsString.length else {
                NSSound.beep()
                return
            }
            let nextLineRange = nsString.lineRange(
                for: NSRange(location: lineRange.location + lineRange.length, length: 0)
            )
            let (curContent, curTerm) = splitTerminator(nsString.substring(with: lineRange))
            let (nextContent, nextTerm) = splitTerminator(nsString.substring(with: nextLineRange))
            let newBlock = nextContent + curTerm + curContent + nextTerm
            let combinedRange = NSRange(
                location: lineRange.location,
                length: lineRange.length + nextLineRange.length
            )

            guard shouldChangeText(in: combinedRange, replacementString: newBlock) else { return }
            textStorage.replaceCharacters(in: combinedRange, with: newBlock)
            didChangeText()

            let offsetInLine = selectedRange.location - lineRange.location
            let prefixLength = (nextContent as NSString).length + (curTerm as NSString).length
            let newRange = NSRange(location: lineRange.location + prefixLength + offsetInLine, length: selectedRange.length)
            setSelectedRange(newRange)
            scrollRangeToVisible(newRange)
        }
    }
}

/// Holds the editor or the Markdown preview, with the find bar floating over its top-right corner.
final class BodyView: NSView {
    weak var findBar: FindBarView?

    private let findBarTopMargin: CGFloat = 8
    /// Leaves room for the scroller.
    private let findBarRightMargin: CGFloat = 20

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutFindBar()
    }

    /// Pins the bar to the top-right corner, narrowing it when the editor is narrow.
    /// It grows downwards when its replace row is shown.
    func layoutFindBar() {
        guard let findBar, findBar.superview === self else { return }
        let width = min(FindBarView.preferredWidth, max(bounds.width - 2 * findBarRightMargin, 0))
        let height = findBar.preferredHeight
        findBar.frame = NSRect(
            x: bounds.width - findBarRightMargin - width,
            y: bounds.height - findBarTopMargin - height,
            width: width,
            height: height
        )
    }
}

class AppDelegate: NSObject, NSApplicationDelegate, NSSplitViewDelegate, NSMenuItemValidation {
    var window: NSWindow!
    let defaults = UserDefaults.standard
    let key = "scratchText"

    /// Holds the optional LLM Responds panel on the left and the editor on the right.
    var splitView: NSSplitView!
    var llmPanel: LLMRespondsView?
    let llmPanelWidthKey = "llmPanelWidth"
    let minEditorWidth: CGFloat = 320

    var isLLMPanelVisible: Bool { llmPanel?.superview != nil }

    var editScrollView: NSScrollView!
    var textView: EditorTextView!

    var previewScrollView: NSScrollView!
    var previewTextView: NumberedTextView!

    var markdownSwitch: NSSwitch!
    var centerSwitch: NSSwitch!
    var lineNumbersSwitch: NSSwitch!

    let lineNumbersKey = "showsLineNumbers"
    var showsLineNumbers = false
    var bodyContainer: BodyView!

    var findBar: FindBarView?
    var isFindBarVisible: Bool { findBar?.superview != nil }

    /// Whichever of the editor and the Markdown preview is showing.
    var visibleTextView: NSTextView {
        if markdownSwitch.state == .on {
            return previewTextView
        }
        return textView
    }

    let topBarHeight: CGFloat = 32

    var isCentered = false
    let pageWidth: CGFloat = 1000
    let centerMinMargin: CGFloat = 24

    let editBaseInset = NSSize(width: 20, height: 20)
    let previewBaseInset = NSSize(width: 32, height: 24)

    let fontSizeKey = "editorFontSize"
    var fontSize = SettingsWindowController.defaultFontSize
    let typefaceKey = "markdownTypeface"
    var typeface: Typeface = .serif
    var settingsWindowController: SettingsWindowController?

    /// The Markdown preview reads one point larger than the editor,
    /// keeping the proportion the app shipped with.
    var previewBaseSize: CGFloat { fontSize + 1 }

    func applicationDidFinishLaunching(_ notification: Notification) {
        registerBundledFonts()
        fontSize = storedFontSize()
        typeface = defaults.string(forKey: typefaceKey).flatMap(Typeface.init(rawValue:)) ?? .serif
        showsLineNumbers = defaults.bool(forKey: lineNumbersKey)

        let windowWidth: CGFloat = 600
        let windowHeight: CGFloat = 432

        let container = NSView(frame: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight))
        container.autoresizesSubviews = true

        let topBar = makeTopBar(width: windowWidth, containerHeight: windowHeight)
        container.addSubview(topBar)

        let body = BodyView(frame: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight - topBarHeight))
        body.autoresizingMask = [.width, .height]
        body.autoresizesSubviews = true
        container.addSubview(body)
        self.bodyContainer = body

        setUpEditView(in: body)
        setUpPreviewView()
        applyLineNumberFontSize()
        setLineNumbersVisible(showsLineNumbers)

        let splitView = NSSplitView(frame: container.frame)
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.addSubview(container)
        self.splitView = splitView

        // A single-window app: keeps AppKit from adding tab items to the View menu.
        NSWindow.allowsAutomaticWindowTabbing = false

        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings(_:)),
            keyEquivalent: ","
        )
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(NSMenuItem.separator())

        let servicesMenu = NSMenu()
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        servicesItem.submenu = servicesMenu
        appMenu.addItem(servicesItem)
        NSApplication.shared.servicesMenu = servicesMenu

        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(
            withTitle: "Quit Scratchpad",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        fileMenuItem.submenu = fileMenu

        fileMenu.addItem(
            withTitle: "Close Window",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu

        let undoItem = NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        undoItem.target = nil
        editMenu.addItem(undoItem)

        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.target = nil
        editMenu.addItem(redoItem)

        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: Selector(("cut:")), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: Selector(("copy:")), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: Selector(("paste:")), keyEquivalent: "v")
        let plainPasteItem = NSMenuItem(
            title: "Paste as Plain Text",
            action: Selector(("pasteAsPlainText:")),
            keyEquivalent: "v"
        )
        plainPasteItem.keyEquivalentModifierMask = [.command, .option, .shift]
        editMenu.addItem(plainPasteItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Select All", action: Selector(("selectAll:")), keyEquivalent: "a")
        editMenu.addItem(NSMenuItem.separator())

        let findMenuItem = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        editMenu.addItem(findMenuItem)
        let findMenu = NSMenu(title: "Find")
        findMenuItem.submenu = findMenu

        let findItems: [(title: String, action: Selector, key: String, modifiers: NSEvent.ModifierFlags)] = [
            ("Find…", #selector(showFindBar(_:)), "f", [.command]),
            ("Find and Replace…", #selector(showFindAndReplace(_:)), "f", [.command, .option]),
            ("Find Next", #selector(findNextMatch(_:)), "g", [.command]),
            ("Find Previous", #selector(findPreviousMatch(_:)), "g", [.command, .shift]),
            ("Use Selection for Find", #selector(useSelectionForFind(_:)), "e", [.command]),
        ]
        for entry in findItems {
            let item = NSMenuItem(title: entry.title, action: entry.action, keyEquivalent: entry.key)
            item.keyEquivalentModifierMask = entry.modifiers
            item.target = self
            findMenu.addItem(item)
        }

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenuItem.submenu = viewMenu

        let lineNumbersItem = NSMenuItem(
            title: "Show Line Numbers",
            action: #selector(toggleLineNumbers(_:)),
            keyEquivalent: ""
        )
        lineNumbersItem.target = self
        viewMenu.addItem(lineNumbersItem)

        let llmPanelItem = NSMenuItem(
            title: "Show LLM Responds",
            action: #selector(toggleLLMPanel(_:)),
            keyEquivalent: "L"
        )
        llmPanelItem.target = self
        viewMenu.addItem(llmPanelItem)
        viewMenu.addItem(NSMenuItem.separator())

        let respondItem = NSMenuItem(
            title: "Get Response",
            action: #selector(requestLLMResponse(_:)),
            keyEquivalent: "\r"
        )
        respondItem.target = self
        viewMenu.addItem(respondItem)

        let stopItem = NSMenuItem(
            title: "Stop Response",
            action: #selector(stopLLMResponse(_:)),
            keyEquivalent: "."
        )
        stopItem.target = self
        viewMenu.addItem(stopItem)

        NSApplication.shared.mainMenu = mainMenu

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Scratchpad"
        window.contentView = splitView
        window.center()
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.makeKeyAndOrderFront(nil)
        window.toggleFullScreen(nil)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidResize(_:)),
            name: NSWindow.didResizeNotification,
            object: window
        )
    }

    private func makeTopBar(width: CGFloat, containerHeight: CGFloat) -> NSView {
        let topBar = NSView(frame: NSRect(x: 0, y: containerHeight - topBarHeight, width: width, height: topBarHeight))
        topBar.autoresizingMask = [.width, .minYMargin]
        topBar.autoresizesSubviews = true

        let margin: CGFloat = 16
        let spacing: CGFloat = 6
        let groupSpacing: CGFloat = 18

        func makeToggleGroup(title: String, action: Selector) -> (NSSwitch, NSTextField) {
            let toggle = NSSwitch()
            toggle.frame.size = toggle.intrinsicContentSize
            toggle.target = self
            toggle.action = action

            let label = NSTextField(labelWithString: title)
            label.font = NSFont.systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.sizeToFit()

            return (toggle, label)
        }

        let (markdownToggle, markdownLabel) = makeToggleGroup(
            title: "Markdown",
            action: #selector(toggleMarkdownPreview(_:))
        )
        self.markdownSwitch = markdownToggle

        markdownToggle.frame.origin = NSPoint(
            x: width - margin - markdownToggle.frame.width,
            y: (topBarHeight - markdownToggle.frame.height) / 2
        )
        markdownToggle.autoresizingMask = [.minXMargin]

        markdownLabel.frame.origin = NSPoint(
            x: markdownToggle.frame.minX - spacing - markdownLabel.frame.width,
            y: (topBarHeight - markdownLabel.frame.height) / 2
        )
        markdownLabel.autoresizingMask = [.minXMargin]

        let (centerToggle, centerLabel) = makeToggleGroup(
            title: "Center",
            action: #selector(toggleCenteredLayout(_:))
        )
        self.centerSwitch = centerToggle

        centerToggle.frame.origin = NSPoint(
            x: markdownLabel.frame.minX - groupSpacing - centerToggle.frame.width,
            y: (topBarHeight - centerToggle.frame.height) / 2
        )
        centerToggle.autoresizingMask = [.minXMargin]

        centerLabel.frame.origin = NSPoint(
            x: centerToggle.frame.minX - spacing - centerLabel.frame.width,
            y: (topBarHeight - centerLabel.frame.height) / 2
        )
        centerLabel.autoresizingMask = [.minXMargin]

        let (lineNumbersToggle, lineNumbersLabel) = makeToggleGroup(
            title: "Line numbers",
            action: #selector(toggleLineNumbers(_:))
        )
        self.lineNumbersSwitch = lineNumbersToggle

        lineNumbersToggle.frame.origin = NSPoint(
            x: centerLabel.frame.minX - groupSpacing - lineNumbersToggle.frame.width,
            y: (topBarHeight - lineNumbersToggle.frame.height) / 2
        )
        lineNumbersToggle.autoresizingMask = [.minXMargin]

        lineNumbersLabel.frame.origin = NSPoint(
            x: lineNumbersToggle.frame.minX - spacing - lineNumbersLabel.frame.width,
            y: (topBarHeight - lineNumbersLabel.frame.height) / 2
        )
        lineNumbersLabel.autoresizingMask = [.minXMargin]

        topBar.addSubview(markdownLabel)
        topBar.addSubview(markdownToggle)
        topBar.addSubview(centerLabel)
        topBar.addSubview(centerToggle)
        topBar.addSubview(lineNumbersLabel)
        topBar.addSubview(lineNumbersToggle)

        return topBar
    }

    private func setUpEditView(in body: NSView) {
        let scrollView = NSScrollView(frame: body.bounds)
        scrollView.hasVerticalScroller = true
        scrollView.autoresizingMask = [.width, .height]

        // TextKit 1, like the preview: the find bar highlights matches with temporary
        // attributes, which TextKit 2 text views don't reliably draw.
        let textView = EditorTextView(usingTextLayoutManager: false)
        textView.frame = scrollView.bounds
        textView.textContainer?.containerSize = NSSize(
            width: scrollView.bounds.width,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = true
        textView.isRichText = false
        textView.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        textView.setMargins(editBaseInset)
        textView.string = defaults.string(forKey: key) ?? ""
        textView.autoresizingMask = [.width, .height]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.allowsUndo = true

        scrollView.documentView = textView
        self.editScrollView = scrollView
        self.textView = textView

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(textDidChange(_:)),
            name: NSText.didChangeNotification,
            object: textView
        )

        body.addSubview(scrollView)
    }

    private func setUpPreviewView() {
        let scrollView = NSScrollView(frame: bodyContainer.bounds)
        scrollView.hasVerticalScroller = true
        scrollView.autoresizingMask = [.width, .height]

        // TextKit 1, which tables need anyway, so the find bar can highlight matches.
        let textView = NumberedTextView(usingTextLayoutManager: false)
        // Beside each paragraph, the number of the Markdown line it came from.
        textView.numbering = .markdownSource
        textView.frame = scrollView.bounds
        textView.textContainer?.containerSize = NSSize(
            width: scrollView.bounds.width,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = true
        textView.isRichText = true
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = true
        textView.setMargins(previewBaseInset)
        textView.autoresizingMask = [.width, .height]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )

        scrollView.documentView = textView
        self.previewScrollView = scrollView
        self.previewTextView = textView
    }

    @objc func toggleMarkdownPreview(_ sender: NSSwitch) {
        if sender.state == .on {
            renderPreview()
            editScrollView.removeFromSuperview()
            previewScrollView.frame = bodyContainer.bounds
            // Below the find bar, if it's open.
            bodyContainer.addSubview(previewScrollView, positioned: .below, relativeTo: nil)
        } else {
            previewScrollView.removeFromSuperview()
            editScrollView.frame = bodyContainer.bounds
            bodyContainer.addSubview(editScrollView, positioned: .below, relativeTo: nil)
            window.makeFirstResponder(textView)
        }
        updateCenteringInsets()
        if isFindBarVisible {
            findBar?.target = visibleTextView
        }
    }

    @objc func toggleCenteredLayout(_ sender: NSSwitch) {
        isCentered = sender.state == .on
        updateCenteringInsets()
    }

    @objc func windowDidResize(_ notification: Notification) {
        guard isCentered else { return }
        updateCenteringInsets()
    }

    private func updateCenteringInsets() {
        applyCentering(to: textView, baseInset: editBaseInset)
        applyCentering(to: previewTextView, baseInset: previewBaseInset)
    }

    private func applyCentering(to textView: NumberedTextView, baseInset: NSSize) {
        guard let clipWidth = textView.enclosingScrollView?.contentView.bounds.width, clipWidth > 0 else { return }

        if isCentered {
            let inset = max((clipWidth - pageWidth) / 2, centerMinMargin)
            textView.setMargins(NSSize(width: inset, height: baseInset.height))
        } else {
            textView.setMargins(baseInset)
        }
    }

    // MARK: - Line numbers

    @objc func toggleLineNumbers(_ sender: Any?) {
        if let toggle = sender as? NSSwitch {
            setLineNumbersVisible(toggle.state == .on)
        } else {
            setLineNumbersVisible(!showsLineNumbers)
        }
    }

    /// Line numbers show in the editor and in the Markdown preview, and are remembered.
    private func setLineNumbersVisible(_ visible: Bool) {
        showsLineNumbers = visible
        defaults.set(visible, forKey: lineNumbersKey)
        lineNumbersSwitch.state = visible ? .on : .off
        textView.showsLineNumbers = visible
        previewTextView.showsLineNumbers = visible
    }

    /// The numbers are a little smaller than the text beside them.
    private func applyLineNumberFontSize() {
        textView.lineNumberFontSize = max((fontSize * 0.8).rounded(), 9)
        previewTextView.lineNumberFontSize = max((previewBaseSize * 0.8).rounded(), 9)
    }

    // MARK: - Settings

    @objc func openSettings(_ sender: Any?) {
        let controller: SettingsWindowController
        if let existing = settingsWindowController {
            controller = existing
        } else {
            controller = SettingsWindowController(fontSize: fontSize, typeface: typeface)
            controller.onFontSizeChange = { [weak self] size in
                self?.applyFontSize(size)
            }
            controller.onTypefaceChange = { [weak self] typeface in
                self?.applyTypeface(typeface)
            }
            settingsWindowController = controller
        }

        controller.showFontSize(fontSize)
        controller.showTypeface(typeface)
        if controller.window?.isVisible != true {
            controller.window?.center()
        }
        controller.showWindow(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func storedFontSize() -> CGFloat {
        let stored = CGFloat(defaults.double(forKey: fontSizeKey))
        guard stored > 0 else { return SettingsWindowController.defaultFontSize }
        return min(max(stored, SettingsWindowController.minFontSize), SettingsWindowController.maxFontSize)
    }

    private func applyFontSize(_ size: CGFloat) {
        guard size != fontSize else { return }
        fontSize = size
        defaults.set(Double(size), forKey: fontSizeKey)

        textView.font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        applyLineNumberFontSize()
        if markdownSwitch.state == .on {
            renderPreview()
        }
        llmPanel?.fontSize = size
    }

    private func applyTypeface(_ newTypeface: Typeface) {
        guard newTypeface != typeface else { return }
        typeface = newTypeface
        defaults.set(newTypeface.rawValue, forKey: typefaceKey)

        if markdownSwitch.state == .on {
            renderPreview()
        }
        llmPanel?.typeface = newTypeface
    }

    private func renderPreview() {
        previewTextView.textStorage?.setAttributedString(
            MarkdownRenderer.render(textView.string, baseSize: previewBaseSize, typeface: typeface)
        )
        findBar?.textDidChange(in: previewTextView)
    }

    // MARK: - Find

    /// `⌘F` from the editor searches for the selected text, if it's short enough.
    @objc func showFindBar(_ sender: Any?) {
        let bar = presentFindBar()
        if let selection = selectedTextForFind() {
            bar.useQuery(selection)
        }
        bar.focusField()
    }

    /// `⌥⌘F` also shows the replace row and puts the cursor in it.
    @objc func showFindAndReplace(_ sender: Any?) {
        let bar = presentFindBar()
        if let selection = selectedTextForFind() {
            bar.useQuery(selection)
        }
        bar.beginReplacing()
    }

    @objc func findNextMatch(_ sender: Any?) {
        presentFindBar().findNext()
    }

    @objc func findPreviousMatch(_ sender: Any?) {
        presentFindBar().findPrevious()
    }

    /// Searches for the selected text without leaving the editor.
    @objc func useSelectionForFind(_ sender: Any?) {
        guard let selection = selectedTextForFind() else {
            NSSound.beep()
            return
        }
        presentFindBar().useQuery(selection)
    }

    /// The selection in the text being searched, while that text has the focus and the
    /// selection is short enough to search for: one line, up to 1,000 characters.
    private func selectedTextForFind() -> String? {
        let view = visibleTextView
        guard window.firstResponder === view else { return nil }
        let range = view.selectedRange()
        guard range.length > 0, range.length <= 1000 else { return nil }
        let text = (view.string as NSString).substring(with: range)
        guard !text.contains(where: \.isNewline) else { return nil }
        return text
    }

    /// Shows the find bar, if it isn't showing yet, without moving the focus.
    private func presentFindBar() -> FindBarView {
        let bar = findBar ?? makeFindBar()
        if bar.superview == nil {
            bodyContainer.addSubview(bar)
            bodyContainer.layoutFindBar()
            bar.target = visibleTextView
        }
        return bar
    }

    private func makeFindBar() -> FindBarView {
        let bar = FindBarView(frame: .zero)
        bar.onClose = { [weak self] in
            self?.hideFindBar()
        }
        bar.onHeightChange = { [weak self] in
            self?.bodyContainer.layoutFindBar()
        }
        bodyContainer.findBar = bar
        findBar = bar
        return bar
    }

    /// Removes the highlights and goes back to the text, with the current match selected.
    private func hideFindBar() {
        guard let bar = findBar, bar.superview != nil else { return }
        bar.target = nil
        bar.removeFromSuperview()
        window.makeFirstResponder(visibleTextView)
    }

    // MARK: - LLM Responds

    @objc func toggleLLMPanel(_ sender: Any?) {
        if isLLMPanelVisible {
            hideLLMPanel()
        } else {
            showLLMPanel()
        }
    }

    @objc func requestLLMResponse(_ sender: Any?) {
        if !isLLMPanelVisible {
            showLLMPanel()
        }
        llmPanel?.respond()
    }

    @objc func stopLLMResponse(_ sender: Any?) {
        llmPanel?.stop()
    }

    private func showLLMPanel() {
        let panel = llmPanel ?? makeLLMPanel()
        let storedWidth = CGFloat(defaults.double(forKey: llmPanelWidthKey))
        let preferredWidth = storedWidth > 0 ? storedWidth : LLMRespondsView.defaultWidth
        let width = min(max(preferredWidth, LLMRespondsView.minWidth), maxLLMPanelWidth)

        panel.frame = NSRect(x: 0, y: 0, width: width, height: splitView.bounds.height)
        splitView.insertArrangedSubview(panel, at: 0)
        splitView.adjustSubviews()
        splitView.setPosition(width, ofDividerAt: 0)
        updateCenteringInsets()
        panel.focusMissingInput()
    }

    private func hideLLMPanel() {
        guard let panel = llmPanel else { return }
        saveLLMPanelState()
        if let responder = window.firstResponder as? NSView, responder.isDescendant(of: panel) {
            window.makeFirstResponder(visibleTextView)
        }
        panel.removeFromSuperview()
        splitView.adjustSubviews()
        updateCenteringInsets()
    }

    private func makeLLMPanel() -> LLMRespondsView {
        let panel = LLMRespondsView(fontSize: fontSize, typeface: typeface)
        panel.noteProvider = { [weak self] in
            self?.textView.string ?? ""
        }
        llmPanel = panel
        return panel
    }

    private func saveLLMPanelState() {
        guard let panel = llmPanel else { return }
        panel.commitConnectionFields()
        if isLLMPanelVisible {
            defaults.set(Double(panel.frame.width), forKey: llmPanelWidthKey)
        }
    }

    private var maxLLMPanelWidth: CGFloat {
        max(min(LLMRespondsView.maxWidth, splitView.bounds.width - minEditorWidth), LLMRespondsView.minWidth)
    }

    func splitView(
        _ splitView: NSSplitView,
        constrainMinCoordinate proposedMinimumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        max(proposedMinimumPosition, LLMRespondsView.minWidth)
    }

    func splitView(
        _ splitView: NSSplitView,
        constrainMaxCoordinate proposedMaximumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        min(proposedMaximumPosition, maxLLMPanelWidth)
    }

    /// When the window resizes, the editor takes up the difference and the panel keeps its width.
    func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool {
        view !== llmPanel
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard isCentered else { return }
        updateCenteringInsets()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleLLMPanel(_:)):
            menuItem.title = isLLMPanelVisible ? "Hide LLM Responds" : "Show LLM Responds"
            return true
        case #selector(toggleLineNumbers(_:)):
            menuItem.title = showsLineNumbers ? "Hide Line Numbers" : "Show Line Numbers"
            return true
        case #selector(requestLLMResponse(_:)):
            return llmPanel?.isResponding != true
        case #selector(stopLLMResponse(_:)):
            return llmPanel?.isResponding == true
        case #selector(useSelectionForFind(_:)):
            return selectedTextForFind() != nil
        default:
            return true
        }
    }

    @objc func textDidChange(_ notification: Notification) {
        if let textView = notification.object as? NSTextView {
            defaults.set(textView.string, forKey: key)
            defaults.synchronize()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        defaults.set(textView.string, forKey: key)
        saveLLMPanelState()
        defaults.synchronize()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}
