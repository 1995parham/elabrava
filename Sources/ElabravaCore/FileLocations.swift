import Foundation

/// A file that a program's output names, with the line and the column
/// when it gives them: `src/a.rs:12:5`, `a.cs(12,5)`, Python's
/// `File "x.py", line 12`, or a path alone.
public struct FileLocation: Sendable, Equatable {
    /// The path as the text shows it: absolute, under `~`, or relative to
    /// the shell's folder.
    public var path: String
    public var line: Int?
    public var column: Int?

    public init(path: String, line: Int? = nil, column: Int? = nil) {
        self.path = path
        self.line = line
        self.column = column
    }

    /// The absolute path on this Mac: `~` is `home`, and a relative path
    /// needs `folder`, the shell's folder on this Mac; nil without it. `.`
    /// and `..` are taken out, so the path never starts with `-`.
    public func resolved(folder: String?, home: String) -> String? {
        var path = self.path
        if path == "~" || path.hasPrefix("~/") { path = home + path.dropFirst() }
        if path.hasPrefix("/") { return URL(filePath: path).standardized.path(percentEncoded: false) }
        guard let folder, folder.hasPrefix("/") else { return nil }
        return URL(filePath: folder, directoryHint: .isDirectory).appending(path: path).standardized
            .path(percentEncoded: false)
    }

    /// What a click on this file, or a hint's pick with Shift, does: with a
    /// line and an editor (`[links] editor`), the editor opens the file at
    /// the line; else the Finder shows the file. Nil when the path is not
    /// a file or a folder of this Mac that is there: a program's text
    /// decides the path, so nothing else opens.
    public func action(
        editor: EditorCommand?, folder: String?, home: String = NSHomeDirectory(),
        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Action? {
        guard let file = resolved(folder: folder, home: home), exists(file) else { return nil }
        if let line, let editor {
            let place = folder ?? (file as NSString).deletingLastPathComponent
            return .edit(arguments: editor.arguments(file: file, line: line, column: column ?? 1), folder: place)
        }
        return .reveal(URL(filePath: file))
    }

    /// What `action` does.
    public enum Action: Sendable, Equatable {
        /// The editor's words, the placeholders filled, run in `folder`.
        case edit(arguments: [String], folder: String)
        /// The Finder shows the file, selected.
        case reveal(URL)
    }
}

/// A logical line's characters as one string, for a regular expression,
/// and the way back from a match to the characters.
struct LineText {
    let glyphs: [Links.Glyph]
    let string: NSString
    /// The UTF-16 offset of each character, and the string's length last.
    private let starts: [Int]

    init(_ glyphs: [Links.Glyph]) {
        self.glyphs = glyphs
        var text = ""
        var starts: [Int] = []
        var offset = 0
        for glyph in glyphs {
            starts.append(offset)
            text.append(glyph.text)
            offset += glyph.text.utf16.count
        }
        starts.append(offset)
        self.starts = starts
        string = text as NSString
    }

    /// The characters of a match; nil for an empty one.
    func characters(of range: NSRange) -> ClosedRange<Int>? {
        guard range.location != NSNotFound, range.length > 0 else { return nil }
        guard let first = starts.firstIndex(where: { $0 >= range.location }),
            let last = starts.lastIndex(where: { $0 < range.location + range.length }), first <= last,
            last < glyphs.count
        else { return nil }
        return first...last
    }

    func text(of characters: ClosedRange<Int>) -> String {
        String(glyphs[characters].map(\.text))
    }

    func matches(_ expression: NSRegularExpression) -> [NSTextCheckingResult] {
        expression.matches(in: string as String, range: NSRange(location: 0, length: string.length))
    }
}

/// Finds files in a line of text: a file with a line, as compilers,
/// `rg -n`, Swift, Go, Rust and Python print them, and, for hints, a path
/// alone.
enum FileLocations {
    struct Found {
        var glyphs: ClosedRange<Int>
        /// What the cells show.
        var text: String
        var location: FileLocation
        /// What a hint copies: the text, but `path:line` for a traceback,
        /// whose cells show only the path.
        var copied: String
    }

    /// The characters a path holds; the rest end it: white space, quotes,
    /// brackets, `:` `;` `,` `|` and Persian's comma, semicolon and
    /// question mark.
    private static let pathCharacter = #"[^\s:;,'"`()\[\]{}<>|«»،؛؟\\]"#
    private static let notAfterPath = #"(?<!"# + pathCharacter + ")"

    /// Python's traceback: `File "x.py", line 12`.
    nonisolated(unsafe) private static let traceback = try! NSRegularExpression(pattern: #"File "([^"\n]+)", line (\d+)"#)
    /// `path:12`, `path:12:5`, `path(12)` and `path(12,5)`.
    nonisolated(unsafe) private static let located = try! NSRegularExpression(
        pattern: notAfterPath + "(" + pathCharacter + #"+)(?::(\d+)(?::(\d+))?|\((\d+)(?:,\s*(\d+))?\))"#)
    /// A path with a slash in it.
    nonisolated(unsafe) private static let path = try! NSRegularExpression(
        pattern: notAfterPath + "(" + pathCharacter + "*/" + pathCharacter + "*)")

    /// Characters that end a sentence, not a path.
    private static let trailing: Set<Character> = [".", "!", "?", "…"]

    /// The files of `line` whose characters are not `taken` (by a URL), in
    /// reading order; paths alone too when `plain`.
    static func find(in line: LineText, taken: [Bool], plain: Bool) -> [Found] {
        var taken = taken
        var found: [Found] = []
        func keep(_ glyphs: ClosedRange<Int>, _ location: FileLocation, copied: String? = nil) {
            guard !glyphs.contains(where: { taken[$0] }) else { return }
            for index in glyphs { taken[index] = true }
            let text = line.text(of: glyphs)
            found.append(Found(glyphs: glyphs, text: text, location: location, copied: copied ?? text))
        }
        for match in line.matches(traceback) {
            guard let glyphs = line.characters(of: match.range(at: 1)),
                let number = Int(line.string.substring(with: match.range(at: 2))), number > 0
            else { continue }
            let path = line.text(of: glyphs)
            keep(glyphs, FileLocation(path: path, line: number), copied: "\(path):\(number)")
        }
        for match in line.matches(located) {
            guard let path = line.characters(of: match.range(at: 1)), let glyphs = line.characters(of: match.range)
            else { continue }
            let text = line.text(of: path)
            guard isPath(text) else { continue }
            let number = [2, 4].lazy.compactMap { line.number(match.range(at: $0)) }.first
            let column = [3, 5].lazy.compactMap { line.number(match.range(at: $0)) }.first
            guard let number, number > 0 else { continue }
            keep(glyphs, FileLocation(path: text, line: number, column: column.flatMap { $0 > 0 ? $0 : nil }))
        }
        if plain {
            for match in line.matches(path) {
                guard var glyphs = line.characters(of: match.range(at: 1)) else { continue }
                while glyphs.count > 1, trailing.contains(line.glyphs[glyphs.upperBound].text) {
                    glyphs = glyphs.lowerBound...(glyphs.upperBound - 1)
                }
                let text = line.text(of: glyphs)
                guard text.contains("/"), text.contains(where: \.isLetter), !text.hasPrefix("//") else { continue }
                keep(glyphs, FileLocation(path: text))
            }
        }
        return found.sorted { $0.glyphs.lowerBound < $1.glyphs.lowerBound }
    }

    /// A path of a file with a line has a letter and a dot or a slash:
    /// `error:12` and `12:30:45` are not files.
    private static func isPath(_ text: String) -> Bool {
        text.contains(where: \.isLetter) && (text.contains(".") || text.contains("/")) && !text.hasPrefix("//")
    }
}

extension LineText {
    /// The number a group matched; nil when it matched nothing.
    fileprivate func number(_ range: NSRange) -> Int? {
        guard range.location != NSNotFound, range.length > 0, range.length < 10 else { return nil }
        return Int(string.substring(with: range))
    }
}
