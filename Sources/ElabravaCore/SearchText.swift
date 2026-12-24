import Foundation

/// What find looks for: a text, or a regular expression with the find
/// bar's `.*` on. Both compare folded text, as the command palette does
/// (`Fuzzy.fold`): diacritics, the Arabic harakat, width, the zero-width
/// joiners and the tatweel go, and the Arabic ي and ك count as the Persian
/// ی and ک. Case counts only when the query has an upper-case letter
/// (smart case).
public struct SearchQuery: Sendable {
    /// The text as typed.
    public let text: String
    /// Whether `text` is a regular expression.
    public let regex: Bool
    /// Smart case: whether the case of a letter counts.
    public let caseSensitive: Bool
    /// Why a regular expression finds nothing: too long, or it does not
    /// compile. Nil for a query that can find.
    public let problem: String?
    /// The folded text, for a query that is not a regular expression.
    let needle: [UInt16]
    /// The compiled expression, from the pattern folded with its case kept.
    let expression: NSRegularExpression?

    public init(_ text: String, regex: Bool = false) {
        self.text = text
        self.regex = regex
        guard regex else {
            caseSensitive = Search.isCaseSensitive(text)
            needle = Array(SearchText.fold(text, keepingCase: caseSensitive).utf16)
            problem = nil
            expression = nil
            return
        }
        needle = []
        caseSensitive = Search.isCaseSensitive(pattern: text)
        guard text.count <= Control.Pattern.longestRegex else {
            problem = "A regular expression is at most \(Control.Pattern.longestRegex) characters."
            expression = nil
            return
        }
        // The pattern is folded as the text is, with its case kept: a
        // lower-case escape such as \d must not become \D.
        let options: NSRegularExpression.Options = caseSensitive ? [.anchorsMatchLines] : [.anchorsMatchLines, .caseInsensitive]
        expression =
            text.isEmpty ? nil : try? NSRegularExpression(pattern: SearchText.fold(text, keepingCase: true), options: options)
        problem = text.isEmpty || expression != nil ? nil : "Not a regular expression."
    }

    /// Whether it can find nothing: empty, or a regular expression with a
    /// problem.
    var findsNothing: Bool { regex ? expression == nil : needle.isEmpty }
}

/// A place in the text of the rows: a row and a Unicode scalar of the text
/// the row holds, counted from 0.
public struct TextPlace: Sendable, Equatable {
    public var row: Int
    public var scalar: Int

    public init(row: Int, scalar: Int) {
        self.row = row
        self.scalar = scalar
    }
}

/// A match in the text of the rows, from its first scalar to its last,
/// both included.
public struct TextMatch: Sendable, Equatable {
    public var start: TextPlace
    public var end: TextPlace

    public init(start: TextPlace, end: TextPlace) {
        self.start = start
        self.end = end
    }
}

/// The search of the rows' text, which the library's search cannot do: it
/// folds the text, and it runs regular expressions. The rows are read as
/// logical lines (a row that wraps joins the next), and a match never goes
/// past the end of a line. `Terminal` turns its places into cells.
public enum SearchText {
    /// The most UTF-16 units one regular expression call reads; the lines
    /// are read in pieces of about this size, the newest first, so a look
    /// that runs out of time has found the newest matches.
    static let regexPiece = 1 << 16

    /// The folded text of `text`, one grapheme at a time.
    public static func fold(_ text: String, keepingCase: Bool) -> String {
        text.map { Fuzzy.fold($0, keepingCase: keepingCase) }.joined()
    }

    /// The matches of `query` in rows of UTF-8 text, the newest first: from
    /// the last row up, and from the end of a row to its start. `wraps[r]`
    /// says that row `r` goes on in the next row. A regular expression
    /// stops when `budget` seconds have passed, with the matches of the
    /// pieces of lines it finished (`regexPiece`); `complete` is false then.
    public static func find(
        _ query: SearchQuery, rows: [String], wraps: [Bool], budget: Double = Control.Pattern.regexBudget
    ) -> (matches: [TextMatch], complete: Bool) {
        var bytes: [UInt8] = []
        var ranges: [Range<Int>] = []
        for row in rows {
            let start = bytes.count
            bytes.append(contentsOf: row.utf8)
            ranges.append(start..<bytes.count)
        }
        return bytes.withUnsafeBufferPointer { find(query, text: $0, rows: ranges, wraps: wraps, budget: budget) }
    }

    /// As `find(_:rows:wraps:budget:)`, with each row a range of `text`.
    static func find(
        _ query: SearchQuery, text: UnsafeBufferPointer<UInt8>, rows: [Range<Int>], wraps: [Bool], budget: Double
    ) -> (matches: [TextMatch], complete: Bool) {
        guard !query.findsNothing, !rows.isEmpty else { return ([], true) }
        var lines: [ClosedRange<Int>] = []
        var first = 0
        for row in rows.indices where row == rows.count - 1 || !(wraps.indices.contains(row) && wraps[row]) {
            lines.append(first...row)
            first = row + 1
        }
        let reader = LineReader(text: text, rows: rows, caseSensitive: query.caseSensitive)
        if let expression = query.expression {
            return findRegex(expression, lines: lines, reader: reader, budget: budget)
        }
        var matches: [TextMatch] = []
        var line = Folded()
        for range in lines.reversed() {
            reader.read(range, into: &line)
            var found: [TextMatch] = []
            var at = 0
            let needle = query.needle
            while at + needle.count <= line.units.count {
                if line.units[at] == needle[0], (1..<needle.count).allSatisfy({ line.units[at + $0] == needle[$0] }) {
                    found.append(line.match(at..<(at + needle.count)))
                    at += needle.count
                } else {
                    at += 1
                }
            }
            matches.append(contentsOf: found.reversed())
        }
        return (matches, true)
    }

    /// The matches of a regular expression, read a piece of lines at a
    /// time from the newest.
    private static func findRegex(
        _ expression: NSRegularExpression, lines: [ClosedRange<Int>], reader: LineReader, budget: Double
    ) -> (matches: [TextMatch], complete: Bool) {
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        var matches: [TextMatch] = []
        var end = lines.count
        while end > 0 {
            // A piece: lines start..<end, in reading order, each followed by
            // a line feed.
            var piece: [Folded] = []
            var size = 0
            var start = end
            while start > 0, size < regexPiece {
                start -= 1
                var line = Folded()
                reader.read(lines[start], into: &line)
                size += line.units.count + 1
                piece.append(line)
            }
            piece.reverse()
            var units: [UInt16] = []
            var offsets: [Int] = []
            units.reserveCapacity(size)
            for line in piece {
                offsets.append(units.count)
                units.append(contentsOf: line.units)
                units.append(0x0A)
            }
            let string = units.withUnsafeBufferPointer { NSString(characters: $0.baseAddress!, length: $0.count) }
            let text = string as String
            var found: [TextMatch] = []
            var late = false
            var crossed = false
            /// The matches in `range`; false from `take` stops.
            func search(_ range: NSRange, take: (NSRange) -> Bool) {
                expression.enumerateMatches(
                    in: text, options: [.reportProgress, .withTransparentBounds, .withoutAnchoringBounds], range: range
                ) { result, _, stop in
                    if ProcessInfo.processInfo.systemUptime > deadline {
                        late = true
                        stop.pointee = true
                    }
                    guard let range = result?.range, range.length > 0, range.location != NSNotFound else { return }
                    if !take(range) { stop.pointee = true }
                }
            }
            search(NSRange(location: 0, length: string.length)) { range in
                // The line the match starts on.
                var low = 0
                var high = offsets.count - 1
                while low < high {
                    let middle = (low + high + 1) / 2
                    if offsets[middle] <= range.location { low = middle } else { high = middle - 1 }
                }
                let local = (range.location - offsets[low])..<(NSMaxRange(range) - offsets[low])
                crossed = local.upperBound > piece[low].units.count
                if !crossed { found.append(piece[low].match(local)) }
                return !crossed
            }
            // A match went past the end of its line, which is no match, and
            // it can hide one inside a line. The piece is searched again a
            // line at a time, which costs more, so only then.
            if crossed, !late {
                found = []
                for (line, offset) in zip(piece, offsets) where !late {
                    search(NSRange(location: offset, length: line.units.count)) { range in
                        found.append(line.match((range.location - offset)..<(NSMaxRange(range) - offset)))
                        return true
                    }
                }
            }
            // A piece that ran out of time is left out, so the matches are
            // every match of the newest lines, with no gap. Within a piece
            // they come in reading order.
            if late { return (matches, false) }
            matches.append(contentsOf: found.reversed())
            end = start
        }
        return (matches, true)
    }
}

/// A logical line, folded: its UTF-16 units, and for each unit the scalars
/// of the grapheme it came from, so a match covers whole graphemes.
private struct Folded {
    var units: [UInt16] = []
    /// The first scalar and the scalar after the last, of each unit's
    /// grapheme, counted in the line; nil when every unit is its own scalar
    /// (ASCII).
    var starts: [Int32]?
    var ends: [Int32]?
    /// The first row of the line, and the scalar where each of its rows
    /// starts.
    var firstRow = 0
    var rowStarts: [Int] = []

    /// The text match of the units in `range`.
    func match(_ range: Range<Int>) -> TextMatch {
        let first = starts.map { Int($0[range.lowerBound]) } ?? range.lowerBound
        let last = (ends.map { Int($0[range.upperBound - 1]) } ?? range.upperBound) - 1
        return TextMatch(start: place(first), end: place(max(last, first)))
    }

    private func place(_ scalar: Int) -> TextPlace {
        // The last row that starts at or before the scalar; a long wrapped
        // line has many rows and many matches, so by halves.
        var row = 0
        var high = rowStarts.count - 1
        while row < high {
            let middle = (row + high + 1) / 2
            if rowStarts[middle] <= scalar { row = middle } else { high = middle - 1 }
        }
        return TextPlace(row: firstRow + row, scalar: scalar - rowStarts[row])
    }
}

/// Reads the logical lines of the rows' text into `Folded`, with one cache
/// of folded graphemes for all of them.
private final class LineReader {
    let text: UnsafeBufferPointer<UInt8>
    let rows: [Range<Int>]
    let caseSensitive: Bool
    private var cache: [Character: [UInt16]] = [:]
    private var scalarCache: [UInt32: [UInt16]] = [:]
    private var bytes: [UInt8] = []

    init(text: UnsafeBufferPointer<UInt8>, rows: [Range<Int>], caseSensitive: Bool) {
        self.text = text
        self.rows = rows
        self.caseSensitive = caseSensitive
    }

    func read(_ lineRows: ClosedRange<Int>, into line: inout Folded) {
        line.units.removeAll(keepingCapacity: true)
        line.rowStarts.removeAll(keepingCapacity: true)
        line.firstRow = lineRows.lowerBound
        bytes.removeAll(keepingCapacity: true)
        var ascii = true
        var scalars = 0
        for row in lineRows {
            line.rowStarts.append(scalars)
            for byte in text[rows[row]] {
                if byte >= 0x80 { ascii = false }
                // A scalar starts at every byte that does not go on one.
                if byte & 0xC0 != 0x80 { scalars += 1 }
                bytes.append(byte)
            }
        }
        if ascii {
            line.starts = nil
            line.ends = nil
            line.units.reserveCapacity(bytes.count)
            for byte in bytes {
                let upper = byte >= 0x41 && byte <= 0x5A
                line.units.append(UInt16(!caseSensitive && upper ? byte | 0x20 : byte))
            }
            return
        }
        var starts: [Int32] = []
        var ends: [Int32] = []
        var scalar: Int32 = 0
        func add(_ folded: [UInt16], scalars count: Int32) {
            line.units.append(contentsOf: folded)
            starts.append(contentsOf: repeatElement(scalar, count: folded.count))
            ends.append(contentsOf: repeatElement(scalar + count, count: folded.count))
            scalar += count
        }
        // An ASCII byte before an ASCII byte, or at the end, is a grapheme
        // of its own and is folded here; the rest goes through `Fuzzy.fold` a
        // grapheme at a time, so a mark after a Latin letter stays with it.
        var at = 0
        while at < bytes.count {
            if bytes[at] < 0x80, at + 1 == bytes.count || bytes[at + 1] < 0x80 {
                let byte = bytes[at]
                let upper = byte >= 0x41 && byte <= 0x5A
                line.units.append(UInt16(!caseSensitive && upper ? byte | 0x20 : byte))
                starts.append(scalar)
                ends.append(scalar + 1)
                scalar += 1
                at += 1
                continue
            }
            var end = at + 1
            while end < bytes.count, !(bytes[end] < 0x80 && (end + 1 == bytes.count || bytes[end + 1] < 0x80)) { end += 1 }
            for character in String(decoding: bytes[at..<end], as: UTF8.self) {
                let scalars = character.unicodeScalars
                // One scalar, the most common, is looked up by its value.
                if scalars.count == 1, let only = scalars.first {
                    if let known = scalarCache[only.value] {
                        add(known, scalars: 1)
                    } else {
                        let folded = Array(Fuzzy.fold(character, keepingCase: caseSensitive).utf16)
                        scalarCache[only.value] = folded
                        add(folded, scalars: 1)
                    }
                } else if let known = cache[character] {
                    add(known, scalars: Int32(scalars.count))
                } else {
                    let folded = Array(Fuzzy.fold(character, keepingCase: caseSensitive).utf16)
                    cache[character] = folded
                    add(folded, scalars: Int32(scalars.count))
                }
            }
            at = end
        }
        line.starts = starts
        line.ends = ends
    }
}

extension Search {
    /// Smart case for a regular expression: an upper-case letter outside
    /// an escape (`\D`, `\S`, `\W` and the rest) makes case count.
    public static func isCaseSensitive(pattern: String) -> Bool {
        var escaped = false
        for character in pattern {
            if escaped {
                escaped = false
                continue
            }
            if character == "\\" {
                escaped = true
            } else if character.isUppercase {
                return true
            }
        }
        return false
    }
}
