import AppKit

enum MarkdownRenderer {
    /// Set on each rendered paragraph to the number (from 1) of the Markdown line it came
    /// from, so the preview can show the same line numbers as the editor.
    static let sourceLineAttribute = NSAttributedString.Key("ScratchpadSourceLine")

    static func render(_ markdown: String, baseSize: CGFloat = 15, typeface: Typeface = .serif) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let lines = markdown.components(separatedBy: "\n")
        var i = 0
        var paragraphBuffer: [(indent: Int, text: String, line: Int)] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let entries = paragraphBuffer
            paragraphBuffer.removeAll()
            let start = result.length
            appendParagraph(entries.map { (indent: $0.indent, text: $0.text) }, to: result, baseSize: baseSize, typeface: typeface)
            markSourceLines(entries.map { $0.line }, in: result, from: start)
        }

        while i < lines.count {
            let rawLine = lines[i]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            // Line numbers count from 1.
            let lineNumber = i + 1

            if isThematicBreak(trimmed) {
                flushParagraph()
                let start = result.length
                appendHorizontalRule(to: result)
                markSourceLines([lineNumber], in: result, from: start)
                i += 1
                continue
            }

            if trimmed.hasPrefix("```") {
                flushParagraph()
                let start = result.length
                var codeLines: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                i += 1
                appendCodeBlock(codeLines.joined(separator: "\n"), to: result, baseSize: baseSize)
                // Each line of code is a paragraph; an empty block takes the fence's number.
                let codeLineNumbers = codeLines.isEmpty
                    ? [lineNumber]
                    : Array((lineNumber + 1)...(lineNumber + codeLines.count))
                markSourceLines(codeLineNumbers, in: result, from: start)
                continue
            }

            if let level = headingLevel(trimmed) {
                flushParagraph()
                let start = result.length
                let text = String(trimmed.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)
                appendHeading(text, level: level, to: result, baseSize: baseSize, typeface: typeface)
                markSourceLines([lineNumber], in: result, from: start)
                i += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                let start = result.length
                var quoteLines: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    quoteLines.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                appendBlockquote(quoteLines.joined(separator: " "), to: result, baseSize: baseSize, typeface: typeface)
                // The quote's lines are joined into one paragraph, numbered by its first.
                markSourceLines([lineNumber], in: result, from: start)
                continue
            }

            if let firstItem = unorderedListItem(trimmed) {
                flushParagraph()
                let start = result.length
                var items = [(indent: leadingSpaceCount(rawLine), text: firstItem)]
                i += 1
                while i < lines.count, let item = unorderedListItem(lines[i].trimmingCharacters(in: .whitespaces)) {
                    items.append((indent: leadingSpaceCount(lines[i]), text: item))
                    i += 1
                }
                appendUnorderedList(items, to: result, baseSize: baseSize, typeface: typeface)
                markSourceLines(Array(lineNumber..<(lineNumber + items.count)), in: result, from: start)
                continue
            }

            if let firstItem = orderedListItem(trimmed) {
                flushParagraph()
                let start = result.length
                var items = [(indent: leadingSpaceCount(rawLine), number: firstItem.0, text: firstItem.1)]
                i += 1
                while i < lines.count, let item = orderedListItem(lines[i].trimmingCharacters(in: .whitespaces)) {
                    items.append((indent: leadingSpaceCount(lines[i]), number: item.0, text: item.1))
                    i += 1
                }
                appendOrderedList(items, to: result, baseSize: baseSize, typeface: typeface)
                markSourceLines(Array(lineNumber..<(lineNumber + items.count)), in: result, from: start)
                continue
            }

            if i + 1 < lines.count, let alignments = tableAlignments(header: trimmed, delimiter: lines[i + 1]) {
                flushParagraph()
                let start = result.length
                var rows = [tableCells(trimmed)]
                i += 2
                while i < lines.count, lines[i].contains("|") {
                    rows.append(tableCells(lines[i]))
                    i += 1
                }
                appendTable(rows, alignments: alignments, to: result, baseSize: baseSize, typeface: typeface)
                // Every cell is a paragraph. The header is on the first line and the rows
                // follow the delimiter line, which isn't shown.
                var cellLineNumbers: [Int] = []
                for row in rows.indices {
                    let rowLineNumber = row == 0 ? lineNumber : lineNumber + 1 + row
                    cellLineNumbers += Array(repeating: rowLineNumber, count: alignments.count)
                }
                markSourceLines(cellLineNumbers, in: result, from: start)
                continue
            }

            paragraphBuffer.append((indent: leadingSpaceCount(rawLine), text: trimmed, line: lineNumber))
            i += 1
        }
        flushParagraph()

        return result
    }

    /// Marks the paragraphs appended since `start`, in order, with the Markdown lines they
    /// came from. Paragraphs past the end of `lineNumbers`, such as the blank one after a
    /// list, get no number.
    private static func markSourceLines(_ lineNumbers: [Int], in result: NSMutableAttributedString, from start: Int) {
        guard !lineNumbers.isEmpty, start < result.length else { return }
        var paragraphs: [NSRange] = []
        result.mutableString.enumerateSubstrings(
            in: NSRange(location: start, length: result.length - start),
            options: [.byParagraphs, .substringNotRequired]
        ) { _, _, enclosingRange, stop in
            paragraphs.append(enclosingRange)
            if paragraphs.count == lineNumbers.count {
                stop.pointee = true
            }
        }
        for (range, lineNumber) in zip(paragraphs, lineNumbers) {
            result.addAttribute(sourceLineAttribute, value: lineNumber, range: range)
        }
    }

    // MARK: - Block detection

    private static func leadingSpaceCount(_ line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " { count += 1 }
            else if ch == "\t" { count += 4 }
            else { break }
        }
        return count
    }

    private static func headingLevel(_ line: String) -> Int? {
        guard line.hasPrefix("#") else { return nil }
        var level = 0
        for ch in line {
            if ch == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level) else { return nil }
        let afterHashes = line.index(line.startIndex, offsetBy: level)
        guard afterHashes < line.endIndex, line[afterHashes] == " " else { return nil }
        return level
    }

    private static func isThematicBreak(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3 else { return false }
        let chars = Set(compact)
        guard chars.count == 1, let c = chars.first else { return false }
        return c == "-" || c == "*" || c == "_"
    }

    private static func unorderedListItem(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ "] {
            if line.hasPrefix(marker) {
                return String(line.dropFirst(marker.count))
            }
        }
        return nil
    }

    private static func orderedListItem(_ line: String) -> (Int, String)? {
        guard let dotRange = line.range(of: ". ") else { return nil }
        let numberPart = line[line.startIndex..<dotRange.lowerBound]
        guard !numberPart.isEmpty, numberPart.allSatisfy(\.isNumber), let number = Int(numberPart) else {
            return nil
        }
        return (number, String(line[dotRange.upperBound...]))
    }

    /// The column alignments when `header` and `delimiter` start a GitHub-style table,
    /// such as `| Name | Size |` followed by `| :--- | ---: |`.
    private static func tableAlignments(header: String, delimiter: String) -> [NSTextAlignment]? {
        guard header.contains("|"), delimiter.contains("|") else { return nil }
        var alignments: [NSTextAlignment] = []
        for cell in tableCells(delimiter) {
            let dashes = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
            case (true, true): alignments.append(.center)
            case (false, true): alignments.append(.right)
            case (true, false): alignments.append(.left)
            case (false, false): alignments.append(.natural)
            }
        }
        // As on GitHub, the header needs exactly one cell per column.
        return tableCells(header).count == alignments.count ? alignments : nil
    }

    /// The cells of a table row. The outer pipes are optional, and `\|` is a pipe inside a cell.
    private static func tableCells(_ line: String) -> [String] {
        var row = line.trimmingCharacters(in: .whitespaces)
        if row.hasPrefix("|") {
            row.removeFirst()
        }

        var cells: [String] = []
        var cell = ""
        var escaping = false
        for ch in row {
            if escaping {
                if ch != "|" { cell.append("\\") }
                cell.append(ch)
                escaping = false
            } else if ch == "\\" {
                escaping = true
            } else if ch == "|" {
                cells.append(cell)
                cell = ""
            } else {
                cell.append(ch)
            }
        }
        if escaping { cell.append("\\") }
        // A closing pipe ends the last cell rather than starting an empty one.
        if !cell.isEmpty || cells.isEmpty {
            cells.append(cell)
        }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    // MARK: - Block rendering

    private static func appendParagraph(_ lines: [(indent: Int, text: String)], to result: NSMutableAttributedString, baseSize: CGFloat, typeface: Typeface) {
        let font = typeface.font(size: baseSize)
        for (idx, entry) in lines.enumerated() {
            let extra = CGFloat(entry.indent) * 7
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 4
            style.headIndent = extra
            style.firstLineHeadIndent = extra
            if idx == lines.count - 1 {
                style.paragraphSpacing = baseSize * 0.9
            }

            let lineAttr = inlineAttributedString(entry.text, font: font, typeface: typeface, color: .textColor)
            lineAttr.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: lineAttr.length))
            result.append(lineAttr)
            result.append(NSAttributedString(string: "\n"))
        }
    }

    private static func appendHeading(_ text: String, level: Int, to result: NSMutableAttributedString, baseSize: CGFloat, typeface: Typeface) {
        let sizes: [Int: CGFloat] = [1: 28, 2: 24, 3: 20, 4: 17, 5: 15, 6: 14]
        // Headings scale with the configured body size (15 is the reference).
        let size = (sizes[level] ?? baseSize) * (baseSize / 15)
        let font = typeface.font(size: size, bold: true)

        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = level == 1 ? 4 : baseSize * 0.8
        style.paragraphSpacing = baseSize * 0.5

        let attr = inlineAttributedString(text, font: font, typeface: typeface, color: .textColor)
        attr.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: attr.length))
        result.append(attr)
        result.append(NSAttributedString(string: "\n"))
    }

    private static func appendBlockquote(_ text: String, to result: NSMutableAttributedString, baseSize: CGFloat, typeface: Typeface) {
        let font = typeface.font(size: baseSize, italic: true)
        let style = NSMutableParagraphStyle()
        style.headIndent = 20
        style.firstLineHeadIndent = 20
        style.paragraphSpacingBefore = baseSize * 0.4
        style.paragraphSpacing = baseSize * 0.8

        let attr = inlineAttributedString(text, font: font, typeface: typeface, color: .secondaryLabelColor)
        attr.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: attr.length))
        result.append(attr)
        result.append(NSAttributedString(string: "\n"))
    }

    private static func appendCodeBlock(_ code: String, to result: NSMutableAttributedString, baseSize: CGFloat) {
        let font = NSFont.monospacedSystemFont(ofSize: baseSize - 1, weight: .regular)
        let style = NSMutableParagraphStyle()
        style.headIndent = 16
        style.firstLineHeadIndent = 16
        style.paragraphSpacingBefore = baseSize * 0.4
        style.paragraphSpacing = baseSize * 0.8

        let attr = NSAttributedString(string: code, attributes: [
            .font: font,
            .foregroundColor: NSColor.textColor,
            .backgroundColor: NSColor.textColor.withAlphaComponent(0.06),
            .paragraphStyle: style
        ])
        result.append(attr)
        result.append(NSAttributedString(string: "\n"))
    }

    private static func appendHorizontalRule(to result: NSMutableAttributedString) {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 10
        style.paragraphSpacing = 10
        let line = NSAttributedString(
            string: String(repeating: "—", count: 40) + "\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 10),
                .foregroundColor: NSColor.separatorColor,
                .paragraphStyle: style
            ]
        )
        result.append(line)
    }

    private static func appendUnorderedList(_ items: [(indent: Int, text: String)], to result: NSMutableAttributedString, baseSize: CGFloat, typeface: Typeface) {
        let font = typeface.font(size: baseSize)
        for (indent, item) in items {
            let extra = CGFloat(indent) * 7
            let style = NSMutableParagraphStyle()
            style.headIndent = 20 + extra
            style.firstLineHeadIndent = extra
            style.paragraphSpacing = baseSize * 0.3

            let line = NSMutableAttributedString(
                string: "\u{2022}  ",
                attributes: [.font: font, .foregroundColor: NSColor.textColor]
            )
            line.append(inlineAttributedString(item, font: font, typeface: typeface, color: .textColor))
            line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
            result.append(line)
            result.append(NSAttributedString(string: "\n"))
        }
        result.append(NSAttributedString(string: "\n"))
    }

    private static func appendOrderedList(_ items: [(indent: Int, number: Int, text: String)], to result: NSMutableAttributedString, baseSize: CGFloat, typeface: Typeface) {
        let font = typeface.font(size: baseSize)
        for (indent, number, text) in items {
            let extra = CGFloat(indent) * 7
            let style = NSMutableParagraphStyle()
            style.headIndent = 24 + extra
            style.firstLineHeadIndent = extra
            style.paragraphSpacing = baseSize * 0.3

            let line = NSMutableAttributedString(
                string: "\(number).  ",
                attributes: [.font: font, .foregroundColor: NSColor.textColor]
            )
            line.append(inlineAttributedString(text, font: font, typeface: typeface, color: .textColor))
            line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
            result.append(line)
            result.append(NSAttributedString(string: "\n"))
        }
        result.append(NSAttributedString(string: "\n"))
    }

    /// `<br>` is how GitHub-flavored Markdown breaks a line inside a table cell.
    private static let lineBreakTagRegex = try? NSRegularExpression(pattern: "<br\\s*/?>", options: .caseInsensitive)

    /// Lays the rows out as a real table: each cell is a paragraph whose text block is a
    /// cell of an `NSTextTable`. Text views switch to TextKit 1 to draw those.
    private static func appendTable(_ rows: [[String]], alignments: [NSTextAlignment], to result: NSMutableAttributedString, baseSize: CGFloat, typeface: Typeface) {
        let table = NSTextTable()
        table.numberOfColumns = alignments.count
        table.collapsesBorders = true
        table.hidesEmptyCells = false

        let font = typeface.font(size: baseSize)
        let headerFont = typeface.font(size: baseSize, bold: true)
        let borderColor = NSColor.textColor.withAlphaComponent(0.2)
        let headerBackground = NSColor.textColor.withAlphaComponent(0.06)

        for (row, cells) in rows.enumerated() {
            // Missing cells are left empty and extra ones dropped, as on GitHub.
            for (column, alignment) in alignments.enumerated() {
                let block = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setWidth(1, type: .absoluteValueType, for: .border)
                block.setBorderColor(borderColor)
                block.setWidth(baseSize * 0.3, type: .absoluteValueType, for: .padding)
                block.setWidth(baseSize * 0.4, type: .absoluteValueType, for: .padding, edge: .minX)
                block.setWidth(baseSize * 0.4, type: .absoluteValueType, for: .padding, edge: .maxX)
                if row == 0 {
                    block.backgroundColor = headerBackground
                }

                let style = NSMutableParagraphStyle()
                style.textBlocks = [block]
                style.alignment = alignment
                style.lineSpacing = 2

                var text = column < cells.count ? cells[column] : ""
                if let regex = lineBreakTagRegex {
                    let range = NSRange(location: 0, length: (text as NSString).length)
                    text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "\u{2028}")
                }
                let cell = inlineAttributedString(text, font: row == 0 ? headerFont : font, typeface: typeface, color: .textColor)
                // Gives empty cells the height of a line of text.
                cell.append(NSAttributedString(string: "\n", attributes: [.font: font]))
                cell.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: cell.length))
                result.append(cell)
            }
        }
        result.append(NSAttributedString(string: "\n"))
    }

    // MARK: - Inline rendering

    private static let inlineRegex = try? NSRegularExpression(
        pattern: "(?<code>`[^`]+`)"
            + "|(?<boldItalic>\\*\\*\\*[^*]+\\*\\*\\*)"
            + "|(?<bold>\\*\\*[^*]+\\*\\*|__[^_]+__)"
            + "|(?<italic>\\*[^*]+\\*|_[^_]+_)"
            + "|(?<link>\\[[^\\]]+\\]\\([^)]+\\))"
    )

    private static let linkPartsRegex = try? NSRegularExpression(pattern: "^\\[(.*)\\]\\((.*)\\)$")

    private static func inlineAttributedString(_ text: String, font: NSFont, typeface: Typeface, color: NSColor) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        guard let regex = inlineRegex else {
            return NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        }

        let nsText = text as NSString
        var lastIndex = 0
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))

        func appendPlain(_ range: NSRange) {
            guard range.length > 0 else { return }
            result.append(NSAttributedString(
                string: nsText.substring(with: range),
                attributes: [.font: font, .foregroundColor: color]
            ))
        }

        for match in matches {
            appendPlain(NSRange(location: lastIndex, length: match.range.location - lastIndex))

            if let r = Range(match.range(withName: "code"), in: text) {
                let content = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: "`"))
                let codeFont = NSFont.monospacedSystemFont(ofSize: font.pointSize - 1, weight: .regular)
                result.append(NSAttributedString(string: content, attributes: [
                    .font: codeFont,
                    .foregroundColor: color,
                    .backgroundColor: NSColor.textColor.withAlphaComponent(0.08)
                ]))
            } else if let r = Range(match.range(withName: "boldItalic"), in: text) {
                let content = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: "*"))
                result.append(NSAttributedString(string: content, attributes: [
                    .font: typeface.font(size: font.pointSize, bold: true, italic: true),
                    .foregroundColor: color
                ]))
            } else if let r = Range(match.range(withName: "bold"), in: text) {
                let content = String(String(text[r]).dropFirst(2).dropLast(2))
                result.append(NSAttributedString(string: content, attributes: [
                    .font: typeface.font(size: font.pointSize, bold: true),
                    .foregroundColor: color
                ]))
            } else if let r = Range(match.range(withName: "italic"), in: text) {
                let content = String(String(text[r]).dropFirst(1).dropLast(1))
                result.append(NSAttributedString(string: content, attributes: [
                    .font: typeface.font(size: font.pointSize, italic: true),
                    .foregroundColor: color
                ]))
            } else if let r = Range(match.range(withName: "link"), in: text) {
                let raw = String(text[r])
                if let linkRegex = linkPartsRegex,
                   let m = linkRegex.firstMatch(in: raw, range: NSRange(location: 0, length: (raw as NSString).length)),
                   let textRange = Range(m.range(at: 1), in: raw),
                   let urlRange = Range(m.range(at: 2), in: raw) {
                    let linkText = String(raw[textRange])
                    let urlString = String(raw[urlRange])
                    var attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: NSColor.linkColor,
                        .underlineStyle: NSUnderlineStyle.single.rawValue
                    ]
                    if let url = URL(string: urlString) {
                        attrs[.link] = url
                    }
                    result.append(NSAttributedString(string: linkText, attributes: attrs))
                } else {
                    appendPlain(match.range)
                }
            }

            lastIndex = match.range.location + match.range.length
        }

        appendPlain(NSRange(location: lastIndex, length: nsText.length - lastIndex))

        if result.length == 0 {
            result.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
        }

        return result
    }
}
