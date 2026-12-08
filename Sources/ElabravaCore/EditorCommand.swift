import Foundation

/// The editor of `[links] editor`, which a click on a file with a line, or
/// a hint's pick with Shift, opens: a command line such as
/// `nvim +{line} {file}` or `code --goto {file}:{line}:{column}`.
///
/// The line is split into words first, and the placeholders are filled in
/// each word after, so a file's name is always part of one word: it can
/// never add a word, an option or a command, whatever it holds. The words
/// never go through a shell as code (`launch`, `TmuxEditor`).
public struct EditorCommand: Sendable, Equatable {
    /// The words, the placeholders not filled yet.
    public let words: [String]

    /// The placeholders.
    public static let file = "{file}"
    public static let line = "{line}"
    public static let column = "{column}"

    /// The words of `text` as `words(_:)` splits it. Nil for an empty line;
    /// a line it cannot take throws: an open quote, a first word (the
    /// program) with a placeholder in it, or no `{file}` in a later word.
    public init?(_ text: String) throws(Problem) {
        let words = try Self.words(text)
        guard let program = words.first else { return nil }
        guard ![Self.file, Self.line, Self.column].contains(where: program.contains) else { throw .placeholderInProgram }
        guard words.dropFirst().contains(where: { $0.contains(Self.file) }) else { throw .noFile }
        self.words = words
    }

    /// Why a line is refused.
    public enum Problem: Error, Sendable, Equatable {
        case openQuote
        case placeholderInProgram
        case noFile

        public var message: String {
            switch self {
            case .openQuote: "a quote is not closed"
            case .placeholderInProgram: "the first word is the program, with no placeholder"
            case .noFile: "no word has {file}"
            }
        }
    }

    /// Splits a line into words as a shell does, with no expansion: white
    /// space parts the words; inside `'…'` every character is itself;
    /// inside `"…"` a backslash keeps the next `"` or `\`; outside quotes
    /// a backslash keeps the next character. `''` and `""` are an empty
    /// word. `$`, a backquote, `;`, `|`, `&`, `*` and `~` are plain
    /// characters: nothing expands.
    public static func words(_ text: String) throws(Problem) -> [String] {
        var words: [String] = []
        var word = ""
        var inWord = false
        var quote: Character?
        var escaped = false
        for character in text {
            if escaped {
                if quote == "\"", character != "\"", character != "\\" { word.append("\\") }
                word.append(character)
                escaped = false
            } else if quote == "'" {
                if character == "'" { quote = nil } else { word.append(character) }
            } else if quote == "\"" {
                if character == "\"" { quote = nil } else if character == "\\" { escaped = true } else { word.append(character) }
            } else if character == " " || character == "\t" {
                if inWord { words.append(word) }
                word = ""
                inWord = false
            } else {
                inWord = true
                switch character {
                case "'", "\"": quote = character
                case "\\": escaped = true
                default: word.append(character)
                }
            }
        }
        guard quote == nil, !escaped else { throw .openQuote }
        if inWord { words.append(word) }
        return words
    }

    /// The words with the placeholders filled, in one pass over each word,
    /// so a file whose name holds `{line}` stays as it is.
    public func arguments(file: String, line: Int, column: Int) -> [String] {
        let values = [Self.file: file, Self.line: String(line), Self.column: String(column)]
        return words.map { word in
            var out = ""
            var rest = Substring(word)
            while let open = rest.firstIndex(of: "{") {
                out += rest[..<open]
                let tail = rest[open...]
                if let (name, value) = values.first(where: { tail.hasPrefix($0.key) }) {
                    out += value
                    rest = tail.dropFirst(name.count)
                } else {
                    out += "{"
                    rest = tail.dropFirst()
                }
            }
            return out + rest
        }
    }

    /// The prefix of the environment variables that carry the words to a
    /// new tab's shell.
    public static let variable = "ELABRAVA_EDIT_"

    /// A new tab that runs `arguments` in `folder`. The tab's shell runs a
    /// command line of variables only (`"$ELABRAVA_EDIT_0" …`), which sh,
    /// bash, zsh and fish each expand to one word, and `env -u` takes them
    /// out of the editor's environment, as Ask Agent does with its question.
    public static func launch(_ arguments: [String], folder: String) -> CommandBlockAgent.Launch {
        let names = arguments.indices.map { "\(variable)\($0)" }
        let unset = names.map { "-u \($0)" }.joined(separator: " ")
        let words = names.map { "\"$\($0)\"" }.joined(separator: " ")
        return CommandBlockAgent.Launch(
            command: "env \(unset) \(words)", environment: Dictionary(uniqueKeysWithValues: zip(names, arguments)),
            directory: folder)
    }
}

/// The editor in a tmux tab: a new window of the session that the tab's
/// client shows, made by the client's own server.
public enum TmuxEditor {
    /// What `display-message -c <tty>` prints: the client's terminal and
    /// its session's id.
    static let format = "#{client_tty}\t#{session_id}"

    /// The arguments of the new window: the session's next index, the
    /// folder (a format for tmux, so each `#` is written `##`) and the
    /// editor's words, more than one, so tmux runs them with no shell.
    /// `--` ends the options, and a word that ends in `;` is escaped.
    public static func newWindow(session: String, folder: String, arguments: [String]) -> [String] {
        ["new-window", "-t", session + ":", "-c", TmuxTabs.argument(folder.replacingOccurrences(of: "#", with: "##")), "--"]
            + arguments.map(TmuxTabs.argument)
    }

    /// Opens `arguments` in a new window of the session of the client on
    /// `tty`: asks the client's server for the session, then makes the
    /// window. True when tmux made it. Runs tmux twice; call it off the
    /// main thread (`TmuxTabs.ask`).
    public static func open(
        _ arguments: [String], folder: String, client: TmuxClient, tty: String, environment: [String: String],
        timeout: TimeInterval = 2
    ) -> Bool {
        let server = ["-u", "-S", client.socket]
        guard
            let line = TmuxTabs.lines(
                running: client.executable, server + ["display-message", "-p", "-c", tty, format],
                environment: environment, timeout: timeout)?.first
        else { return false }
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == 2, fields[0] == tty, fields[1].hasPrefix("$") else { return false }
        return TmuxTabs.lines(
            running: client.executable, server + newWindow(session: String(fields[1]), folder: folder, arguments: arguments),
            environment: environment, timeout: timeout) != nil
    }
}
