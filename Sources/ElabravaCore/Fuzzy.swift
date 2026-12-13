import Foundation

/// Fuzzy matching for the command palette: the letters of the query, in
/// order, anywhere in the text. A match scores higher at the start of the
/// text, at the start of a word and on letters that follow each other, and
/// lower for the letters it skips. The text is compared one grapheme at a
/// time, folded: case, diacritics (also the Arabic harakat), width, the
/// zero-width joiners of Persian, and the Arabic yeh and kaf, which count as
/// the Persian ی and ک.
public enum Fuzzy {
    /// A match: its score and the places of the matched graphemes (offsets
    /// of `Character`s in the text), in order.
    public struct Match: Sendable, Equatable {
        public var score: Int
        public var positions: [Int]

        public init(score: Int, positions: [Int]) {
            self.score = score
            self.positions = positions
        }
    }

    // The weights. A letter that matches is worth `letter`; the bonuses
    // add to it, the gaps take from it.
    static let letter = 16
    static let prefixBonus = 24
    static let wordBonus = 16
    static let consecutiveBonus = 12
    /// A gap of g skipped letters costs `gapStart` + g - 1.
    static let gapStart = 3
    /// The most the skipped letters before the first match can cost.
    static let leadingLimit = 12

    /// The best match of `query` in `text`, or nil when some letter of the
    /// query is not there in order. White space in the query is left out,
    /// so "zoom in" also finds "Zoom In" and "zoomin" does too. An empty
    /// query matches every text with a score of 0.
    public static func match(_ query: String, in text: String) -> Match? {
        let needle = query.filter { !$0.isWhitespace }.map { fold($0) }.filter { !$0.isEmpty }
        if needle.isEmpty { return Match(score: 0, positions: []) }
        let characters = Array(text)
        let haystack = characters.map { fold($0) }
        let m = needle.count
        let n = haystack.count
        guard m <= n else { return nil }
        let bonus = (0..<n).map { Self.bonus(at: $0, in: characters) }

        // score[i][j]: the best score with the query's letter i on the
        // text's grapheme j; from[i][j] the grapheme of letter i - 1.
        let none = Int.min / 2
        var score = [[Int]](repeating: [Int](repeating: none, count: n), count: m)
        var from = [[Int]](repeating: [Int](repeating: -1, count: n), count: m)
        for j in 0..<n where haystack[j] == needle[0] {
            score[0][j] = letter + bonus[j] - min(j, leadingLimit)
        }
        for i in 1..<m {
            // The best of score[i - 1][k] + k over k <= j - 2, for a gap:
            // from k, letter i on j skips j - k - 1 letters.
            var best = none
            var bestAt = -1
            for j in i..<n {
                if j >= 2, score[i - 1][j - 2] > none, score[i - 1][j - 2] + (j - 2) > best {
                    best = score[i - 1][j - 2] + (j - 2)
                    bestAt = j - 2
                }
                guard haystack[j] == needle[i] else { continue }
                var value = none
                var previous = -1
                if score[i - 1][j - 1] > none {
                    value = score[i - 1][j - 1] + consecutiveBonus
                    previous = j - 1
                }
                if best > none {
                    let gap = best - j + 2 - gapStart
                    if gap > value {
                        value = gap
                        previous = bestAt
                    }
                }
                guard previous >= 0 else { continue }
                score[i][j] = value + letter + bonus[j]
                from[i][j] = previous
            }
        }
        guard let end = (0..<n).filter({ score[m - 1][$0] > none }).max(by: { score[m - 1][$0] < score[m - 1][$1] })
        else { return nil }
        var positions = [end]
        var at = end
        for i in stride(from: m - 1, to: 0, by: -1) {
            at = from[i][at]
            positions.append(at)
        }
        return Match(score: score[m - 1][end], positions: positions.reversed())
    }

    /// The UTF-16 ranges of graphemes at `positions` in `text`, joined where
    /// they follow each other: what an attributed string highlights.
    public static func utf16Ranges(of positions: [Int], in text: String) -> [NSRange] {
        let wanted = Set(positions)
        var ranges: [NSRange] = []
        var offset = 0
        for (index, character) in text.enumerated() {
            let length = character.utf16.count
            if wanted.contains(index) {
                if let last = ranges.last, NSMaxRange(last) == offset {
                    ranges[ranges.count - 1].length += length
                } else {
                    ranges.append(NSRange(location: offset, length: length))
                }
            }
            offset += length
        }
        return ranges
    }

    /// One grapheme as it is compared; with `keepingCase`, as find compares
    /// it for a query with an upper-case letter (smart case).
    static func fold(_ character: Character, keepingCase: Bool = false) -> String {
        var folded = String(character).folding(
            options: keepingCase
                ? [.diacriticInsensitive, .widthInsensitive] : [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: nil)
        // The joiners, the tatweel and the marks that sit on a letter (the
        // harakat, which the diacritic folding leaves).
        folded.unicodeScalars.removeAll {
            $0 == "\u{200C}" || $0 == "\u{200D}" || $0 == "\u{0640}" || $0.properties.generalCategory == .nonspacingMark
        }
        return
            folded
            .replacingOccurrences(of: "\u{064A}", with: "\u{06CC}")  // ي → ی
            .replacingOccurrences(of: "\u{0649}", with: "\u{06CC}")  // ى → ی
            .replacingOccurrences(of: "\u{0643}", with: "\u{06A9}")  // ك → ک
    }

    /// The bonus of the grapheme at `index`: the start of the text, or the
    /// start of a word (after a space or a mark such as - _ / . :, or an
    /// upper-case letter after a lower-case one).
    static func bonus(at index: Int, in characters: [Character]) -> Int {
        if index == 0 { return prefixBonus }
        let previous = characters[index - 1]
        let current = characters[index]
        let separator =
            previous.isWhitespace || previous.isPunctuation || previous.isSymbol
            || previous.unicodeScalars.contains { $0 == "\u{200C}" }
        if separator, !current.isWhitespace { return wordBonus }
        if previous.isLowercase, current.isUppercase { return wordBonus }
        return 0
    }
}
