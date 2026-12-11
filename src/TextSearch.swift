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

    private static func regexMatches(of pattern: String, in text: String) throws -> [NSRange] {
        // `^` and `$` match at every line break, as in other editors.
        let regex = try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        let length = (text as NSString).length
        // Empty matches, from patterns such as `^` or `a*`, have nothing to highlight.
        return regex.matches(in: text, range: NSRange(location: 0, length: length))
            .map(\.range)
            .filter { $0.length > 0 }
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
