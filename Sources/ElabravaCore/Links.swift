import Foundation

/// A link on the screen: an OSC 8 hyperlink that a program wrote, or a URL
/// found in the text. Its cells are in the program's columns, so a link
/// inside a right-to-left run is mirrored where it shows (`Bidi`).
public struct Link: Sendable, Equatable {
    /// The cells of one row that a link covers, both ends included.
    public struct Span: Sendable, Equatable {
        public var row: Int
        public var columns: ClosedRange<Int>

        public init(row: Int, columns: ClosedRange<Int>) {
            self.row = row
            self.columns = columns
        }
    }

    /// The target: the OSC 8 URI, or the URL as the text shows it.
    public var url: String
    /// What the cells show.
    public var text: String
    /// Its cells, row by row; a link that wraps has a span on each row.
    public var spans: [Span]
    /// An OSC 8 hyperlink, whose text can differ from its target.
    public var isHyperlink: Bool
    /// A file with a line (`path:12:5`, `path(12,5)`), as compilers and
    /// tracebacks print it; its `url` is then the text. Nil for a URL.
    public var location: FileLocation?

    public init(url: String, text: String, spans: [Span], isHyperlink: Bool, location: FileLocation? = nil) {
        self.url = url
        self.text = text
        self.spans = spans
        self.isHyperlink = isHyperlink
        self.location = location
    }

    public func contains(column: Int, row: Int) -> Bool {
        spans.contains { $0.row == row && $0.columns.contains(column) }
    }

    func touches(row: Int) -> Bool {
        spans.contains { $0.row == row }
    }

    /// The target to show before a click: an OSC 8 link's, when its text is
    /// not its target, so a link cannot hide where it goes.
    public var hiddenTarget: String? {
        isHyperlink && text.trimmingCharacters(in: .whitespaces) != url ? url : nil
    }
}

/// One cell as `Links.find` reads it.
public struct LinkCell: Sendable, Equatable {
    /// The grapheme, a space for a blank cell, and empty for the second
    /// half of a wide character.
    public var text: String
    /// The OSC 8 URI of the cell; nil when it has none.
    public var hyperlink: String?

    public init(_ text: String, hyperlink: String? = nil) {
        self.text = text
        self.hyperlink = hyperlink
    }
}

/// Finds the links of a screen and says what a click on one may do.
public enum Links {
    /// The schemes a URL in the text starts with. Text with no scheme, such
    /// as `example.com/x`, is not a link.
    static let schemes = ["https://", "http://", "file://", "mailto:"]

    /// The most rows above and below the visible ones that `Terminal` reads
    /// to finish a line that wraps past an edge.
    public static let contextRows = 32

    /// The links of the rows, in reading order. `wraps[r]` says that row `r`
    /// goes on in the next row (the program's line was longer than the
    /// screen), so a URL that wraps is one link. A cell with an OSC 8 URI
    /// belongs to that hyperlink, and the text is not searched there.
    ///
    /// Only the links with a cell in `visible` are kept, with the spans in
    /// it and their rows counted from its start; the rows around it finish
    /// the lines that wrap past its edges. A URL in the text that may go on
    /// past the rows read (the last row wraps, or `continued` says that the
    /// first row goes on from a row above) is dropped, because its end or
    /// its start is not known: a cut URL can name another host. `rules`
    /// (`[links] rules`) make links of text that names no URL.
    public static func find(
        rows: [[LinkCell]], wraps: [Bool], visible: Range<Int>? = nil, continued: Bool = false, rules: [LinkRule] = []
    ) -> [Link] {
        let visible = visible ?? 0..<rows.count
        let openEnd = wraps.indices.contains(rows.count - 1) && wraps[rows.count - 1]
        var links: [Link] = []
        var row = 0
        while row < rows.count {
            var last = row
            while last + 1 < rows.count, wraps.indices.contains(last), wraps[last] { last += 1 }
            for link in find(in: characters(rows, from: row, through: last), rules: rules) {
                if !link.isHyperlink, (continued && link.touches(row: 0)) || (openEnd && link.touches(row: rows.count - 1)) {
                    continue
                }
                let spans = link.spans.filter { visible.contains($0.row) }
                    .map { Link.Span(row: $0.row - visible.lowerBound, columns: $0.columns) }
                guard !spans.isEmpty else { continue }
                links.append(
                    Link(
                        url: link.url, text: link.text, spans: spans, isHyperlink: link.isHyperlink, location: link.location))
            }
            row = last + 1
        }
        return links
    }

    /// The host names of a `file://` link on this Mac: `localhost` and the
    /// Mac's own name (`gethostname`), whole and without its domain, as GNU
    /// `ls --hyperlink` writes it. Lowercased.
    public static let localHosts: Set<String> = {
        var hosts: Set<String> = ["localhost"]
        var name = [CChar](repeating: 0, count: Int(MAXHOSTNAMELEN) + 1)
        if gethostname(&name, name.count - 1) == 0 {
            let host = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self).lowercased()
            if !host.isEmpty {
                hosts.insert(host)
                hosts.insert(String(host.prefix { $0 != "." }))
            }
        }
        return hosts
    }()

    /// What a click on a link with this target does; nil when it does
    /// nothing. Only http, https and mailto open, and a file on this Mac
    /// (no host, or one of `localHosts`) shows in the Finder: nothing runs,
    /// and no other scheme opens.
    public static func target(_ url: String, localHosts: Set<String> = localHosts) -> Target? {
        guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https":
            guard let host = parsed.host(), !host.isEmpty else { return nil }
            return .open(parsed)
        case "mailto":
            return parsed.absoluteString.count > "mailto:".count ? .open(parsed) : nil
        case "file":
            let host = parsed.host() ?? ""
            guard host.isEmpty || localHosts.contains(host.lowercased()) else { return nil }
            let path = parsed.path(percentEncoded: false)
            guard path.hasPrefix("/") else { return nil }
            return .reveal(URL(filePath: path))
        default:
            return nil
        }
    }

    /// What a click on a link does.
    public enum Target: Sendable, Equatable {
        /// The browser or the mail app opens it.
        case open(URL)
        /// The Finder shows the file, selected; the file does not open, so
        /// an app or a script in it does not run.
        case reveal(URL)
    }

    // MARK: Finding

    /// A character of a logical line and the cells it fills.
    struct Glyph {
        var text: Character
        var row: Int
        var columns: ClosedRange<Int>
        var hyperlink: String?
    }

    /// The characters of rows `first` through `last`, one logical line. The
    /// second half of a wide character adds no character; its cell goes
    /// with the first half.
    static func characters(_ rows: [[LinkCell]], from first: Int, through last: Int) -> [Glyph] {
        var line: [Glyph] = []
        for row in first...last {
            let cells = rows[row]
            for (column, cell) in cells.enumerated() where !cell.text.isEmpty {
                let wide = column + 1 < cells.count && cells[column + 1].text.isEmpty
                let columns = column...(wide ? column + 1 : column)
                // A cell holds one grapheme; take its first, to be safe.
                guard let text = cell.text.first else { continue }
                line.append(Glyph(text: text, row: row, columns: columns, hyperlink: cell.hyperlink))
            }
        }
        return line
    }

    /// The URLs and OSC 8 links of a logical line, then the matches of
    /// `rules` in the rest of it, then the files with a line
    /// (`FileLocations`), in reading order.
    static func find(in line: [Glyph], rules: [LinkRule] = []) -> [Link] {
        let urls = urls(in: line)
        var taken = line.map { $0.hyperlink != nil }
        for found in urls { for index in found.glyphs { taken[index] = true } }
        let text = LineText(line)
        let named = ruled(text, rules: rules, taken: &taken).map(\.link)
        let files = FileLocations.find(in: text, taken: taken, plain: false).map { found in
            link(line[found.glyphs], url: found.text, isHyperlink: false, location: found.location)
        }
        return (urls.map(\.link) + named + files).sorted { first, second in
            (first.spans[0].row, first.spans[0].columns.lowerBound) < (second.spans[0].row, second.spans[0].columns.lowerBound)
        }
    }

    /// The matches of `rules` in `text` that take no character taken
    /// already, each as a link to its rule's URL, the first rule first;
    /// their characters become taken.
    static func ruled(
        _ text: LineText, rules: [LinkRule], taken: inout [Bool]
    ) -> [(glyphs: ClosedRange<Int>, link: Link)] {
        var links: [(glyphs: ClosedRange<Int>, link: Link)] = []
        for rule in rules {
            for match in text.matches(rule.expression) {
                guard let glyphs = text.characters(of: match.range), !glyphs.contains(where: { taken[$0] }) else { continue }
                for index in glyphs { taken[index] = true }
                links.append(
                    (glyphs, link(text.glyphs[glyphs], url: rule.url(for: match, in: text.string), isHyperlink: false)))
            }
        }
        return links
    }

    /// The OSC 8 links and the URLs of a line, with their characters.
    static func urls(in line: [Glyph]) -> [(glyphs: ClosedRange<Int>, link: Link)] {
        var links: [(glyphs: ClosedRange<Int>, link: Link)] = []
        var index = 0
        while index < line.count {
            if let uri = line[index].hyperlink {
                var end = index
                while end + 1 < line.count, line[end + 1].hyperlink == uri { end += 1 }
                links.append((index...end, link(line[index...end], url: uri, isHyperlink: true)))
                index = end + 1
            } else if let end = urlEnd(in: line, at: index) {
                let found = line[index...end]
                links.append((index...end, link(found, url: String(found.map(\.text)), isHyperlink: false)))
                index = end + 1
            } else {
                index += 1
            }
        }
        return links
    }

    /// The last character of a URL that starts at `start`; nil when none does.
    private static func urlEnd(in line: [Glyph], at start: Int) -> Int? {
        if start > 0, line[start - 1].hyperlink == nil, isWord(line[start - 1].text) { return nil }
        guard
            let scheme = schemes.first(where: { scheme in
                start + scheme.count <= line.count
                    && zip(scheme, line[start...]).allSatisfy { String($0) == $1.text.lowercased() }
            })
        else { return nil }
        var end = start + scheme.count
        while end < line.count, line[end].hyperlink == nil, inURL(line[end].text) { end += 1 }
        var last = end - 1
        // Punctuation at the end ends the sentence, not the URL, and a
        // closing bracket with no opening one in the URL closes the text
        // around it: "(see https://example.com/a_(b))." keeps one ")".
        while last >= start + scheme.count {
            let character = line[last].text
            if trailing.contains(character) {
                last -= 1
            } else if let opening = brackets[character] {
                let url = line[start...last].map(\.text)
                guard url.count(where: { $0 == character }) > url.count(where: { $0 == opening }) else { break }
                last -= 1
            } else {
                break
            }
        }
        return last >= start + scheme.count ? last : nil
    }

    /// Characters that end a sentence; Persian's comma, semicolon and
    /// question mark too.
    private static let trailing: Set<Character> = [".", ",", ":", ";", "!", "?", "'", "\"", "*", "…", "،", "؛", "؟"]
    /// Each closing bracket and its opening one.
    private static let brackets: [Character: Character] = [")": "(", "]": "[", "}": "{"]

    /// Characters a URL in the text cannot hold: they end it.
    private static func inURL(_ character: Character) -> Bool {
        !character.isWhitespace && !"<>\"`«»".contains(character)
            && !character.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    private static func isWord(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    static func link(
        _ characters: ArraySlice<Glyph>, url: String, isHyperlink: Bool, location: FileLocation? = nil
    ) -> Link {
        var spans: [Link.Span] = []
        for character in characters {
            if let last = spans.last, last.row == character.row, last.columns.upperBound + 1 >= character.columns.lowerBound {
                spans[spans.count - 1].columns =
                    last.columns.lowerBound...max(last.columns.upperBound, character.columns.upperBound)
            } else {
                spans.append(Link.Span(row: character.row, columns: character.columns))
            }
        }
        return Link(
            url: url, text: String(characters.map(\.text)), spans: spans, isHyperlink: isHyperlink, location: location)
    }
}
