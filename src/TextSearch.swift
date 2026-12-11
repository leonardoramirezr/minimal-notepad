import Foundation

/// How the find bar matches its query against the text.
struct SearchOptions: Equatable {
    /// `A` only finds `A`, not `a`.
    var matchesCase = false
    /// A match must be a whole word, not part of a longer one.
    var matchesWholeWords = false
    /// `a` only finds `a`, not `á`, and `n` only finds `n`, not `ñ`.
    var matchesDiacritics = false
    /// The query is a regular expression, used exactly as written. The other options
    /// keep their values but don't apply while this one is on.
    var usesRegex = false
}

enum TextSearch {
    /// Every match of `query` in `text`, in order and without overlaps, as the UTF-16
    /// ranges text views use. Throws when the query is a regular expression that
    /// doesn't compile.
    static func matches(of query: String, in text: String, options: SearchOptions) throws -> [NSRange] {
        guard !query.isEmpty, !text.isEmpty else { return [] }
        if options.usesRegex {
            return try regexMatches(of: query, in: text)
        }
        return literalMatches(of: query, in: text, options: options)
    }

    /// What replaces every match of `query`, in order: `template` as written or, for a
    /// regular expression, with its groups and escapes filled in (see `expandingEscapes`).
    static func replacements(
        of query: String,
        in text: String,
        options: SearchOptions,
        template: String
    ) throws -> [(range: NSRange, text: String)] {
        guard !query.isEmpty, !text.isEmpty else { return [] }
        guard options.usesRegex else {
            return literalMatches(of: query, in: text, options: options).map { (range: $0, text: template) }
        }
        let regex = try makeRegex(query)
        let expanded = expandingEscapes(in: template)
        return regexResults(of: regex, in: text).map {
            (range: $0.range, text: regex.replacementString(for: $0, in: text, offset: 0, template: expanded))
        }
    }

    /// What replaces the match at `range`, one of those `matches(of:in:options:)` found,
    /// or `nil` if no match is there.
    static func replacement(
        forMatchAt range: NSRange,
        of query: String,
        in text: String,
        options: SearchOptions,
        template: String
    ) throws -> String? {
        guard options.usesRegex else { return template }
        let regex = try makeRegex(query)
        let length = (text as NSString).length
        guard range.location < length else { return nil }
        // Matched from where the match starts, but seeing the text around it, so that
        // lookbehinds and `^` work as they did when the whole text was searched.
        let result = regex.firstMatch(
            in: text,
            options: [.withTransparentBounds, .withoutAnchoringBounds],
            range: NSRange(location: range.location, length: length - range.location)
        )
        guard let result, NSEqualRanges(result.range, range) else { return nil }
        return regex.replacementString(for: result, in: text, offset: 0, template: expandingEscapes(in: template))
    }

    private static func makeRegex(_ pattern: String) throws -> NSRegularExpression {
        // `^` and `$` match at every line break, as in other editors.
        try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
    }

    /// Empty matches, from patterns such as `^` or `a*`, have nothing to highlight or replace.
    private static func regexResults(of regex: NSRegularExpression, in text: String) -> [NSTextCheckingResult] {
        let length = (text as NSString).length
        return regex.matches(in: text, range: NSRange(location: 0, length: length))
            .filter { $0.range.length > 0 }
    }

    private static func regexMatches(of pattern: String, in text: String) throws -> [NSRange] {
        regexResults(of: try makeRegex(pattern), in: text).map(\.range)
    }

    /// In a regular expression replacement `\n` is a line break and `\t` a tab, as in other
    /// editors. Every other backslash pair is left to the template, where `$1` is the
    /// first group, `\$` a dollar sign and `\\` a backslash.
    private static func expandingEscapes(in template: String) -> String {
        var result = ""
        var characters = template.makeIterator()
        while let character = characters.next() {
            guard character == "\\", let next = characters.next() else {
                result.append(character)
                continue
            }
            switch next {
            case "n":
                result.append("\n")
            case "t":
                result.append("\t")
            default:
                result.append(character)
                result.append(next)
            }
        }
        return result
    }

    private static func literalMatches(of query: String, in text: String, options: SearchOptions) -> [NSRange] {
        let string = text as NSString
        var compareOptions: NSString.CompareOptions = []
        if !options.matchesCase {
            compareOptions.insert(.caseInsensitive)
        }
        if !options.matchesDiacritics {
            compareOptions.insert(.diacriticInsensitive)
        }

        var results: [NSRange] = []
        var location = 0
        while location < string.length {
            let searchRange = NSRange(location: location, length: string.length - location)
            let found = string.range(of: query, options: compareOptions, range: searchRange)
            guard found.location != NSNotFound, found.length > 0 else { break }

            if !options.matchesWholeWords || isWholeWord(found, in: string) {
                results.append(found)
                location = NSMaxRange(found)
            } else {
                // Part of a longer word: look again from the next character, where a
                // whole word may start.
                location = NSMaxRange(string.rangeOfComposedCharacterSequence(at: found.location))
            }
        }
        return results
    }

    /// Whether `range` neither starts nor ends in the middle of a word. A match that
    /// begins or ends with a space or punctuation needs no boundary on that side.
    private static func isWholeWord(_ range: NSRange, in string: NSString) -> Bool {
        let end = NSMaxRange(range)
        if range.location > 0,
           isWordCharacter(at: range.location, in: string),
           isWordCharacter(at: range.location - 1, in: string)
        {
            return false
        }
        if end < string.length,
           isWordCharacter(at: end - 1, in: string),
           isWordCharacter(at: end, in: string)
        {
            return false
        }
        return true
    }

    /// Letters (accented or not), digits and the underscore make up words.
    private static let wordCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))

    /// Whether the character at `index` (a UTF-16 offset) is part of a word, judged by
    /// its base character so that `é`, written either way, counts as a letter.
    private static func isWordCharacter(at index: Int, in string: NSString) -> Bool {
        let character = string.substring(with: string.rangeOfComposedCharacterSequence(at: index))
        guard let scalar = character.unicodeScalars.first else { return false }
        return wordCharacters.contains(scalar)
    }
}
