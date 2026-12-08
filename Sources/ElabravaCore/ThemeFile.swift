import Foundation

/// The colours of a theme file in Ghostty's format: one `key = value` a
/// line, `#` comments, `palette = N=#rrggbb`. A key the app has no use for
/// (`cursor-text`, `selection-foreground` and every other Ghostty key) is
/// left alone, so any Ghostty theme reads; a colour key with a value that
/// cannot be read is a problem, so a half-saved file is not taken.
public struct ThemeFile: Sendable, Equatable {
    public var background: RGB?
    public var foreground: RGB?
    /// `cursor-color`.
    public var cursor: RGB?
    /// `selection-background`, which covers all as Ghostty draws it.
    public var selection: RGB?
    /// The palette's colours 0 to 15 that the file sets; 16 to 255 are left out.
    public var palette: [Int: RGB] = [:]

    public init() {}

    /// The colours of the text, or the first line that cannot be read.
    public static func parse(_ text: String) -> Result<ThemeFile, ThemeFiles.Problem> {
        var file = ThemeFile()
        for (index, raw) in text.components(separatedBy: "\n").enumerated() {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let (key, value) =
                if let equals = line.firstIndex(of: "=") {
                    (
                        line[..<equals].trimmingCharacters(in: .whitespaces),
                        unquoted(line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces))
                    )
                } else {
                    (line, "")
                }
            // An empty value puts Ghostty's key back to its default: here
            // the base theme's colour.
            guard !value.isEmpty else { continue }
            guard file.take(key, value) else { return .failure(ThemeFiles.Problem("line \(index + 1): \(line)")) }
        }
        return .success(file)
    }

    /// Sets the key's colour; false for a colour key whose value cannot
    /// be read. Other keys are left alone, and so are Ghostty's
    /// `cell-foreground` and `cell-background`, which have no match here.
    private mutating func take(_ key: String, _ value: String) -> Bool {
        switch key {
        case "palette":
            guard let equals = value.firstIndex(of: "="),
                let number = Self.index(value[..<equals].trimmingCharacters(in: .whitespaces)),
                let color = Self.color(String(value[value.index(after: equals)...]))
            else { return false }
            if number < 16 { palette[number] = color }
        case "cursor-color" where Self.cellColors.contains(value),
            "selection-background" where Self.cellColors.contains(value):
            break
        case "background", "foreground", "cursor-color", "selection-background":
            guard let color = Self.color(value) else { return false }
            switch key {
            case "background": background = color
            case "foreground": foreground = color
            case "cursor-color": cursor = color
            default: selection = color
            }
        default: break
        }
        return true
    }

    /// Ghostty's colours that follow the cell, which keep the base colour.
    private static let cellColors: Set<String> = ["cell-foreground", "cell-background"]

    /// The theme with the file's colours over it.
    public func applied(to theme: Theme) -> Theme {
        var theme = theme
        if let background { theme.background = background }
        if let foreground { theme.foreground = foreground }
        if let cursor { theme.cursor = cursor }
        if let selection { theme.selection = RGBA(color: selection, alpha: 255) }
        for (index, color) in palette { theme.palette[index] = color }
        return theme
    }

    /// `#rrggbb`, `rrggbb`, `#rgb` or `rgb`, case ignored, as Ghostty
    /// writes its themes; nil for anything else.
    static func color(_ text: String) -> RGB? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard hex.allSatisfy(\.isHexDigit), hex.allSatisfy(\.isASCII) else { return nil }
        switch hex.count {
        case 6: return RGB(hex: "#" + hex)
        case 3: return RGB(hex: "#" + hex.map { "\($0)\($0)" }.joined())
        default: return nil
        }
    }

    /// A palette index from 0 to 255, as Zig's `parseInt` with base 0 reads
    /// it: decimal, or `0x`, `0o` and `0b` with their bases.
    static func index(_ text: String) -> Int? {
        let lower = text.lowercased()
        let (digits, radix) =
            switch lower.prefix(2) {
            case "0x": (lower.dropFirst(2), 16)
            case "0o": (lower.dropFirst(2), 8)
            case "0b": (lower.dropFirst(2), 2)
            default: (Substring(lower), 10)
            }
        guard !digits.isEmpty, let number = Int(digits.replacingOccurrences(of: "_", with: ""), radix: radix),
            (0...255).contains(number)
        else { return nil }
        return number
    }

    private static func unquoted(_ value: String) -> String {
        value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\"") ? String(value.dropFirst().dropLast()) : value
    }
}

/// Where theme files are found: `[theme.dark] file` and `name` (and those of
/// `[theme]` and `[theme.light]`). A file's path may start with `~`, and a
/// relative one is in the config file's folder. A name is looked up in
/// `folders` in order: Elabrava's own themes, then Ghostty's user themes,
/// then the themes Ghostty's app carries. Tests give their own folders.
public struct ThemeFiles: Sendable, Equatable {
    /// What is wrong with a theme file, said after its key.
    public struct Problem: Error, Sendable, Equatable {
        public var message: String
        public init(_ message: String) { self.message = message }
    }

    public var folders: [URL]
    public var home: URL
    /// The config file's folder, for a relative path.
    public var configFolder: URL

    public init(folders: [URL], home: URL, configFolder: URL) {
        self.folders = folders
        self.home = home
        self.configFolder = configFolder
    }

    /// The folders of an environment: `$XDG_CONFIG_HOME` (else
    /// `~/.config`) `/elabrava/themes` and `/ghostty/themes`, then
    /// `/Applications/Ghostty.app`'s.
    public init(environment: [String: String]) {
        let home =
            environment["HOME"].flatMap { $0.isEmpty ? nil : URL(filePath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        let config =
            environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(filePath: $0) }
            ?? home.appending(path: ".config")
        self.init(
            folders: [
                config.appending(path: "elabrava/themes"), config.appending(path: "ghostty/themes"),
                URL(filePath: "/Applications/Ghostty.app/Contents/Resources/ghostty/themes"),
            ],
            home: home, configFolder: config.appending(path: "elabrava"))
    }

    /// The file a `file` key names.
    public func url(file: String) -> URL {
        if file == "~" { return home }
        if file.hasPrefix("~/") { return home.appending(path: String(file.dropFirst(2))) }
        if file.hasPrefix("/") { return URL(filePath: file) }
        return configFolder.appending(path: file)
    }

    /// The places a `name` key may be, in the order they are looked at.
    public func candidates(name: String) -> [URL] {
        folders.map { $0.appending(path: name) }
    }

    /// The theme file of a `file` or a `name`, read, with the paths to
    /// watch for it (the file, or every place of the name, also when none
    /// is there yet).
    public func read(file: String?, name: String?) -> (Result<ThemeFile, Problem>, watched: [String]) {
        if let file {
            let url = url(file: file)
            return (Self.read(url), [url.path])
        }
        guard let name else { return (.success(ThemeFile()), []) }
        guard !name.contains("/"), name != ".", name != ".." else {
            return (.failure(Problem("a name has no /; use file for a path")), [])
        }
        let places = candidates(name: name)
        let watched = places.map(\.path)
        guard let found = places.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            let searched = folders.map(\.path).joined(separator: ", ")
            return (.failure(Problem("no theme \"\(name)\" in \(searched)")), watched)
        }
        return (Self.read(found), watched)
    }

    private static func read(_ url: URL) -> Result<ThemeFile, Problem> {
        guard let data = FileManager.default.contents(atPath: url.path) else {
            let why = FileManager.default.fileExists(atPath: url.path) ? "cannot be read" : "is not there"
            return .failure(Problem("\(url.path) \(why)"))
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return .failure(Problem("\(url.path) is not UTF-8 text"))
        }
        return ThemeFile.parse(text).mapError { Problem("\(url.path), \($0.message)") }
    }
}
