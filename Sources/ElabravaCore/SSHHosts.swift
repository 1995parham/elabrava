import Foundation

/// The hosts of ssh's config for `[tmux] tabs`: ⌘T lists them, and a tab
/// for one runs ssh there and attaches to tmux on the host.
public enum SSHHosts {
    /// One `Host` line: the first name that is not a pattern, and the
    /// others it lists, which find it too.
    public struct Host: Sendable, Equatable {
        public var name: String
        public var aliases: [String]

        public init(name: String, aliases: [String] = []) {
            self.name = name
            self.aliases = aliases
        }
    }

    /// The most `Include` files in a chain, as ssh's own limit.
    static let depth = 16

    /// The hosts of the person's `~/.ssh/config` and the files it
    /// includes, in the order ssh reads them. A pattern (`*`, `?`, `!`) is
    /// no host; a line of patterns only gives none. A name comes once.
    public static func read(home: String) -> [Host] {
        var seen = Set<String>()
        return read(file: "\(home)/.ssh/config", home: home, level: 0).compactMap { names in
            let fresh = names.filter { seen.insert($0).inserted }
            guard let first = fresh.first else { return nil }
            return Host(name: first, aliases: Array(fresh.dropFirst()))
        }
    }

    /// The names of each `Host` line of `file`, with its includes in place.
    private static func read(file: String, home: String, level: Int) -> [[String]] {
        guard level < depth, let data = FileManager.default.contents(atPath: file) else { return [] }
        return parse(String(decoding: data, as: UTF8.self)).flatMap { line -> [[String]] in
            switch line {
            case .host(let names): [names]
            case .include(let patterns):
                patterns.flatMap { files(matching: $0, home: home) }.flatMap {
                    read(file: $0, home: home, level: level + 1)
                }
            }
        }
    }

    enum Line: Equatable {
        case host([String])
        case include([String])
    }

    /// The `Host` and `Include` lines of a config: the keyword in any case,
    /// then spaces or `=`, then the words, a word in double quotes kept
    /// whole. A `Host` line keeps only its names that are no pattern.
    static func parse(_ text: String) -> [Line] {
        text.split(whereSeparator: \.isNewline).compactMap { line -> Line? in
            let words = self.words(line.trimmingCharacters(in: .whitespaces))
            guard let keyword = words.first?.lowercased() else { return nil }
            // "Host = name": the = alone between the keyword and its words.
            let rest = Array(words.dropFirst().drop { $0 == "=" })
            switch keyword {
            case "host":
                let names = rest.filter { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") }
                return names.isEmpty ? nil : .host(names)
            case "include": return rest.isEmpty ? nil : .include(rest)
            default: return nil
            }
        }
    }

    /// A line's words; a `#` that starts a word starts a comment, and the
    /// first `=` may part the keyword from its words.
    static func words(_ line: String) -> [String] {
        var words: [String] = []
        var word = ""
        var quoted = false
        var started = false
        for character in line {
            if character == "\"" {
                quoted.toggle()
                started = true
            } else if !quoted, character == " " || character == "\t" || (character == "=" && words.isEmpty) {
                if started { words.append(word) }
                word = ""
                started = false
            } else if !quoted, character == "#", !started {
                break
            } else {
                word.append(character)
                started = true
            }
        }
        if started { words.append(word) }
        return words
    }

    /// The files an `Include` pattern names: `~` is the home folder, and a
    /// path that is not absolute is in `~/.ssh`, as for the person's config.
    static func files(matching pattern: String, home: String) -> [String] {
        let expanded = pattern.hasPrefix("~/") ? home + pattern.dropFirst() : pattern
        let path = expanded.hasPrefix("/") ? expanded : "\(home)/.ssh/\(expanded)"
        var found = glob_t()
        defer { globfree(&found) }
        guard glob(path, 0, nil, &found) == 0 else { return [] }
        return (0..<Int(found.gl_pathc)).compactMap { found.gl_pathv[$0].map { String(cString: $0) } }
    }

    /// The command a tab's shell runs for `host`: ssh with a terminal, and
    /// on the host the login shell runs tmux, attached to `session` or
    /// making it; a host without tmux gives its login shell. `TERM` is
    /// xterm-256color, which a host knows without Elabrava's entry (the
    /// zsh integration's `ssh` does the same, but a tab's command runs in
    /// a shell that has not read it).
    public static func command(host: String, session: String) -> String {
        let tmux = "command -v tmux >/dev/null 2>&1 && exec tmux new-session -A -s \(TmuxTabs.quoted(session))"
        let shell = "\"${SHELL:-/bin/sh}\""
        let remote = "exec \(shell) -lc \(TmuxTabs.quoted("\(tmux) || exec \(shell) -l"))"
        return "export TERM=xterm-256color; exec ssh -t -- \(TmuxTabs.quoted(host)) \(TmuxTabs.quoted(remote))"
    }
}
