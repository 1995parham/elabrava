import Foundation

/// Text out of a tab with its colours: Edit › Copy with Colours, Shell ›
/// Save History As… and the control socket's `history`. libghostty-vt's
/// formatter makes the text, the VT sequences or the HTML
/// (`Terminal+Export`); this turns the library's HTML into a fragment or a
/// page with the colours that show, and writes a file.
public enum Export {
    /// What the formatter emits.
    public enum Format: String, Sendable, CaseIterable {
        /// The text, as Copy gives it.
        case plain
        /// A page with each cell's colours and styles inline.
        case html
        /// The text with SGR sequences, for `cat` in another terminal.
        case vt

        /// The file name's extension Save History As… gives it.
        public var fileExtension: String {
            switch self {
            case .plain: "txt"
            case .html: "html"
            case .vt: "ans"
            }
        }
    }

    /// The colours that show and the font, for the HTML.
    public struct Look: Sendable, Equatable {
        public var foreground: RGB
        public var background: RGB
        /// The 256 colours of the palette; a program's OSC 4 included.
        public var palette: [RGB]
        /// `[font] family`, first in the font stack.
        public var fontFamily: String

        public init(foreground: RGB, background: RGB, palette: [RGB], fontFamily: String) {
            self.foreground = foreground
            self.background = background
            self.palette = palette
            self.fontFamily = fontFamily
        }
    }

    /// Copy with Colours' representations, the richest first; the UI adds
    /// RTF made from the HTML.
    public struct ColoredText: Sendable, Equatable {
        /// A fragment: one `<div>` with the colours and the font.
        public var html: Data
        /// The text as Copy gives it.
        public var plain: String

        public init(html: Data, plain: String) {
            self.html = html
            self.plain = plain
        }
    }

    /// The most bytes the control socket's `history` gives in its answer:
    /// below the socket's 64 MiB of waiting answers even when JSON makes
    /// each control byte of VT output six bytes. A larger history goes to
    /// a file with `path`.
    public static let maxAnswerBytes = 8 << 20

    /// The most HTML Copy with Colours makes RTF of: AppKit's HTML reader
    /// takes about a second for 2 MiB (10,000 rows). A larger copy has
    /// HTML and text only.
    public static let maxRTFSource = 2 << 20

    /// The fonts after `[font] family`: the system's monospaced ones.
    static let fontStack = "ui-monospace, 'SF Mono', Menlo, Consolas, monospace"

    /// The `<div>` the library opens for each page of rows: its font is
    /// `monospace`, which would hide the font stack, and it has no rule for
    /// right-to-left lines. The library writes it with no colours, since
    /// the app sets none in the formatter.
    static let pageOpen = Array(#"<div style="font-family: monospace; white-space: pre;">"#.utf8)
    /// What each page's `<div>` becomes: each line takes its direction from
    /// its own first strong letter, so a Persian line reads right to left.
    static let pageOpenReplaced = Array(#"<div style="white-space: pre; unicode-bidi: plaintext;">"#.utf8)
    /// A palette colour in the library's HTML, `var(--vt-palette-N)`.
    static let paletteVariable = Array("var(--vt-palette-".utf8)

    /// The library's HTML in one `<div>` with the default colours and the
    /// font, each palette colour made its `#rrggbb`, so the fragment needs
    /// no `<style>` (Mail and Notes drop one).
    public static func fragment(_ html: Data, look: Look) -> Data {
        var out = Data()
        out.reserveCapacity(html.count + 512)
        out.append(contentsOf: Array(opening(look).utf8))
        out.append(resolved(html, palette: look.palette))
        out.append(contentsOf: Array("</div>".utf8))
        return out
    }

    /// A whole page for Save History As…: the fragment in a body of the
    /// background's colour, with a UTF-8 charset and `title`.
    public static func page(_ html: Data, look: Look, title: String) -> Data {
        let head =
            "<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n<title>\(escaped(title))</title>\n</head>\n"
            + "<body style=\"margin: 0; background-color: \(hex(look.background));\">\n"
        var out = Data(head.utf8)
        out.append(fragment(html, look: look))
        out.append(contentsOf: Array("\n</body>\n</html>\n".utf8))
        return out
    }

    /// The fragment's opening tag: `dir="auto"`, the colours and the font stack.
    static func opening(_ look: Look) -> String {
        let family = cssFamily(look.fontFamily)
        let fonts = family.isEmpty ? fontStack : "'\(family)', \(fontStack)"
        return "<div dir=\"auto\" style=\"font-family: \(fonts); background-color: \(hex(look.background)); "
            + "color: \(hex(look.foreground)); padding: 8px;\">"
    }

    /// A font family's name safe inside single quotes in a `style`
    /// attribute: only letters, digits, spaces, `-`, `_` and `.` stay.
    static func cssFamily(_ name: String) -> String {
        String(
            name.unicodeScalars.filter {
                $0.properties.isAlphabetic || $0.properties.numericType != nil || " -_.".unicodeScalars.contains($0)
            }
        )
        .trimmingCharacters(in: .whitespaces)
    }

    static func hex(_ color: RGB) -> String {
        String(format: "#%02x%02x%02x", color.red, color.green, color.blue)
    }

    /// Text for an HTML element: `<`, `>`, `&` and `"` as entities.
    static func escaped(_ text: String) -> String {
        var out = ""
        for character in ProgramText.cleaned(text) {
            switch character {
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "&": out += "&amp;"
            case "\"": out += "&quot;"
            default: out.append(character)
            }
        }
        return out
    }

    /// The library's HTML with each page's `<div>` replaced and each
    /// `var(--vt-palette-N)` made the palette's `#rrggbb`, in one pass over
    /// the bytes: a long history is tens of megabytes.
    static func resolved(_ html: Data, palette: [RGB]) -> Data {
        let colors = palette.map { Array(hex($0).utf8) }
        return html.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Data in
            guard let base = source.baseAddress else { return Data() }
            let count = source.count
            var out = Data(capacity: count)
            /// Where `needle` comes next at or after `from`, else `count`.
            func next(_ needle: [UInt8], from: Int) -> Int {
                guard from < count else { return count }
                let found = needle.withUnsafeBytes { memmem(base + from, count - from, $0.baseAddress, needle.count) }
                return found.map { base.distance(to: UnsafeRawPointer($0)) } ?? count
            }
            var index = 0
            var page = next(pageOpen, from: 0)
            var variable = next(paletteVariable, from: 0)
            while index < count {
                let at = min(page, variable)
                out.append(base.assumingMemoryBound(to: UInt8.self) + index, count: at - index)
                guard at < count else { break }
                if at == page {
                    out.append(contentsOf: pageOpenReplaced)
                    index = at + pageOpen.count
                    page = next(pageOpen, from: index)
                    continue
                }
                // `var(--vt-palette-N)`: up to three digits and `)`.
                var end = at + paletteVariable.count
                var number = 0
                while end < count, end - at - paletteVariable.count < 3,
                    case let digit = source[end], (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(digit)
                {
                    number = number * 10 + Int(digit - UInt8(ascii: "0"))
                    end += 1
                }
                if end > at + paletteVariable.count, end < count, source[end] == UInt8(ascii: ")"),
                    colors.indices.contains(number)
                {
                    out.append(contentsOf: colors[number])
                    index = end + 1
                } else {
                    out.append(contentsOf: paletteVariable)
                    index = at + paletteVariable.count
                }
                variable = next(paletteVariable, from: index)
            }
            return out
        }
    }

    /// The name Save History As… suggests: the tab's title without the
    /// characters a file name cannot have, else "History".
    public static func fileName(title: String, format: Format) -> String {
        let cleaned = ProgramText.cleaned(title).unicodeScalars.map { "/:\\".unicodeScalars.contains($0) ? "-" : Character($0) }
        var name = String(cleaned).trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.count > 100 { name = String(name.prefix(100)) }
        return (name.isEmpty ? "History" : name) + "." + format.fileExtension
    }

    /// Writes `data` to `url` at once or not at all: a temporary file in
    /// the same folder, made 0600 (a history can hold secrets), then
    /// renamed over the name. The error's text, or nil when it was written.
    public static func write(_ data: Data, to url: URL) -> String? {
        let path = url.path
        let folder = (path as NSString).deletingLastPathComponent
        let temporary = (folder as NSString).appendingPathComponent(
            ".\((path as NSString).lastPathComponent).\(UUID().uuidString.prefix(8)).tmp")
        let fd = Darwin.open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return "Cannot write in \(folder): \(String(cString: strerror(errno)))." }
        var problem: String?
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    problem = "Cannot write \(path): \(String(cString: strerror(errno)))."
                    return
                }
                offset += written
            }
        }
        if problem == nil, fsync(fd) != 0 { problem = "Cannot write \(path): \(String(cString: strerror(errno)))." }
        close(fd)
        if problem == nil, rename(temporary, path) != 0 {
            problem = "Cannot write \(path): \(String(cString: strerror(errno)))."
        }
        if problem != nil { unlink(temporary) }
        return problem
    }

    /// `write` off the main thread; `then` gets its answer on the main actor.
    public static func write(
        _ data: Data, to url: URL, then: @escaping @Sendable @MainActor (String?) -> Void
    ) {
        Task.detached(priority: .userInitiated) {
            let failure = write(data, to: url)
            await then(failure)
        }
    }
}

extension Control {
    /// The control socket's `history` answer for the tab's `data`: the
    /// text in the answer, or with `path` the file written off the main
    /// thread. `then` gets it on the main actor.
    @MainActor public static func history(
        _ data: Data?, format: Export.Format, path: String?,
        then: @escaping @MainActor (Result<JSON, Failure>) -> Void
    ) {
        guard let data else { return then(.failure(Failure(.badRequest, "The history could not be read."))) }
        let summary: [String: JSON] = ["format": .string(format.rawValue), "bytes": .int(data.count)]
        guard let path else {
            guard data.count <= Export.maxAnswerBytes else {
                return then(
                    .failure(
                        Failure(
                            .tooLarge,
                            "The history is \(data.count) bytes, more than an answer holds (\(Export.maxAnswerBytes)). Give `path` to write it to a file."
                        )))
            }
            return then(.success(.object(summary.merging(["text": .string(String(decoding: data, as: UTF8.self))]) { $1 })))
        }
        Export.write(data, to: URL(filePath: path)) { failure in
            if let failure { return then(.failure(Failure(.notWritten, failure))) }
            then(.success(.object(summary.merging(["path": .string(path)]) { $1 })))
        }
    }
}
