import Foundation

/// What the config file holds when the app reads it.
public enum ConfigText: Sendable, Equatable {
    /// No file: every setting at its default.
    case missing
    case text(String)
    /// A file that is there and is not UTF-8 text; it is never written over.
    case notText

    public static func read(_ url: URL) -> ConfigText {
        guard let data = FileManager.default.contents(atPath: url.path) else {
            return FileManager.default.fileExists(atPath: url.path) ? .notText : .missing
        }
        return String(data: data, encoding: .utf8).map(ConfigText.text) ?? .notText
    }
}

/// The settings from the config file, at launch and after each change. At
/// launch a key that is not valid takes its default; a later change with a
/// problem is not taken at all, so a half-saved file never breaks the
/// windows, and the same problem is said once, not at every save. A file
/// that went away or became empty after launch is such a problem too: a
/// checkout that leaves a link dangling, or a tool that truncates the file
/// before it writes it again, must not put every window at its defaults.
public struct ConfigState: Sendable {
    /// What a reload did.
    public enum Change: Sendable, Equatable {
        /// The file gives other settings, now in `settings`.
        case applied
        /// The file gives the settings the app has.
        case unchanged
        /// The file has a problem, and the app keeps its settings. `show` is
        /// false when the app said the same problem last time.
        case refused(problem: String, show: Bool)
    }

    /// The settings as the file gives them, the dark theme showing; the app
    /// picks the theme with `Settings.appearance(systemIsDark:)`.
    public private(set) var settings: Settings
    /// The problem the app said last; nil after a file without one.
    public private(set) var problem: String?
    /// The theme files of the last read, also a refused one, for the watch:
    /// a change that names a file not there yet is taken when it comes.
    public private(set) var themePaths: [String]
    private let path: String
    private let environment: [String: String]
    private let themes: ThemeFiles?

    /// `themes` finds the theme files; nil takes the folders of `environment`.
    public init(_ contents: ConfigText, path: String, environment: [String: String], themes: ThemeFiles? = nil) {
        self.path = path
        self.environment = environment
        self.themes = themes
        let (settings, problems) = Self.read(contents, environment: environment, themes: themes)
        self.settings = settings
        themePaths = settings.themePaths
        if problems.isEmpty {
            problem = nil
        } else if contents == .notText {
            problem = "\(path) is not UTF-8 text, so Elabrava uses its defaults."
        } else {
            problem = "Elabrava uses the defaults of these lines and keys in \(path): \(problems.joined(separator: "; "))."
        }
    }

    /// Reads the file again. `again` is a reload the person or an agent asked
    /// for, which says a problem even when it was said before.
    public mutating func reload(_ contents: ConfigText, again: Bool = false) -> Change {
        let (read, problems) = Self.read(contents, environment: environment, themes: themes)
        themePaths = read.themePaths
        let gone: String? =
            switch contents {
            case .missing: "\(path) is gone"
            case .text(let text) where text.allSatisfy(\.isWhitespace): "\(path) is empty"
            default: nil
            }
        guard problems.isEmpty, gone == nil else {
            let text =
                if let gone {
                    "\(gone), so Elabrava keeps the settings it has. Write a comment in it to go back to the defaults."
                } else if contents == .notText {
                    "\(path) is not UTF-8 text, so Elabrava keeps the settings it has."
                } else {
                    "Elabrava keeps the settings it has, because of these lines and keys in \(path): \(problems.joined(separator: "; "))."
                }
            let show = again || text != problem
            problem = text
            return .refused(problem: text, show: show)
        }
        problem = nil
        guard read != settings else { return .unchanged }
        settings = read
        return .applied
    }

    /// The settings and what is wrong with the file: its unreadable lines,
    /// then the keys with a value that is not valid.
    private static func read(_ contents: ConfigText, environment: [String: String], themes: ThemeFiles?) -> (
        Settings, [String]
    ) {
        let config: ConfigFile
        switch contents {
        case .missing: config = ConfigFile(text: "")
        case .text(let text): config = ConfigFile(text: text)
        case .notText:
            return (Settings(config: ConfigFile(text: ""), environment: environment, themes: themes), ["not UTF-8 text"])
        }
        let settings = Settings(config: config, environment: environment, themes: themes)
        return (settings, config.unreadable + settings.refused)
    }
}
