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

    /// The lines of each `Host` entry that names `host` (not by a pattern)
    /// in the person's `~/.ssh/config` and the files it includes, for ⌘T's
    /// preview: each line as its keyword and its words, from the entry's
    /// `Host` line to the next `Host` or `Match` line. An `Include` is read
    /// in its place; inside the entry, the included file's lines before its
    /// own first `Host` belong to the entry, as ssh reads them. Nothing
    /// connects to the host.
    public static func entry(of host: String, home: String) -> [String] {
        entry(of: host, file: "\(home)/.ssh/config", home: home, inside: false, level: 0)
    }

    private static func entry(of host: String, file: String, home: String, inside: Bool, level: Int) -> [String] {
        guard level < depth, let data = FileManager.default.contents(atPath: file) else { return [] }
        var inside = inside
        var lines: [String] = []
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let words = self.words(line.trimmingCharacters(in: .whitespaces))
            guard let keyword = words.first else { continue }
            let rest = Array(words.dropFirst().drop { $0 == "=" })
            switch keyword.lowercased() {
            case "host": inside = rest.contains(host)
            case "match": inside = false
            case "include":
                lines += rest.flatMap { files(matching: $0, home: home) }.flatMap {
                    entry(of: host, file: $0, home: home, inside: inside, level: level + 1)
                }
            default: if inside { lines.append(([keyword] + rest).joined(separator: " ")) }
            }
        }
        return lines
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

    /// The host of an ssh command line, as the shell integration reports
    /// it (OSC 133 C): `ssh -p 2222 deploy@prod-1 uptime` is `prod-1`. Words
    /// before `ssh` that set a variable (`TERM=xterm ssh …`) are skipped;
    /// the options that take a value are OpenSSH's. Nil for any other
    /// command.
    public static func destination(ofCommand command: String) -> String? {
        var words = shellWords(command)[...]
        while let first = words.first, first.contains("="), !first.hasPrefix("-") { words = words.dropFirst() }
        guard let program = words.first, program == "ssh" || program.hasSuffix("/ssh") else { return nil }
        words = words.dropFirst()
        let takesValue = Set("BbcDEeFIiJLlmOoPpQRSWw")
        while let word = words.first {
            words = words.dropFirst()
            if word == "--" { return words.first.flatMap(host) }
            guard word.hasPrefix("-"), word.count > 1 else { return host(word) }
            // `-tt`, `-p22` and `-p 22`: the first letter that takes a value
            // takes the rest of the word, or the next word when it is last.
            for (offset, letter) in word.dropFirst().enumerated() where takesValue.contains(letter) {
                if offset == word.count - 2 { words = words.dropFirst() }
                break
            }
        }
        return nil
    }

    /// The host of a destination: `user@host`, `ssh://user@host:port`.
    private static func host(_ destination: String) -> String? {
        var host = Substring(destination)
        let url = host.hasPrefix("ssh://")
        if url { host = host.dropFirst(6) }
        if let at = host.lastIndex(of: "@") { host = host[host.index(after: at)...] }
        if url {
            if host.hasPrefix("["), let end = host.firstIndex(of: "]") {
                host = host[host.index(after: host.startIndex)..<end]
            } else if let colon = host.firstIndex(of: ":") {
                host = host[..<colon]
            }
        }
        return host.isEmpty ? nil : String(host)
    }

    /// A command line's words as a shell splits them, with single and
    /// double quotes and backslashes; nothing is expanded.
    static func shellWords(_ line: String) -> [String] {
        var words: [String] = []
        var word = ""
        var started = false
        var quote: Character?
        var escaped = false
        for character in line {
            if escaped {
                word.append(character)
                escaped = false
            } else if let open = quote {
                if character == open {
                    quote = nil
                } else if character == "\\" && open == "\"" {
                    escaped = true
                } else {
                    word.append(character)
                }
            } else if character == "\\" {
                escaped = true
                started = true
            } else if character == "'" || character == "\"" {
                quote = character
                started = true
            } else if character.isWhitespace {
                if started { words.append(word) }
                word = ""
                started = false
            } else {
                word.append(character)
                started = true
            }
        }
        if started { words.append(word) }
        return words
    }

    /// The command a tab's shell runs for `host`: ssh with a terminal, and
    /// on the host the login shell runs tmux, attached to `session` or
    /// making it; a host without tmux gives its login shell. `TERM` is
    /// xterm-256color, which a host knows without Elabrava's entry (the
    /// zsh integration's `ssh` does the same, but a tab's command runs in
    /// a shell that has not read it). With `controlPath`, ssh is the master
    /// of a connection the app shares to run tmux on the host
    /// (`RemoteTmux.masterOptions`). With `agent` (`[tmux] ssh_agent`), a
    /// forwarded agent reaches the session through a link that each
    /// connection points again (`SSHAgent.remote`).
    public static func command(host: String, session: String, controlPath: String? = nil, agent: Bool = false) -> String {
        let attach = "exec tmux new-session -A -s \(TmuxTabs.quoted(session))"
        let keep = agent ? SSHAgent.remote(session: session) : nil
        let tmux =
            "command -v tmux >/dev/null 2>&1 && "
            + (keep.map { "{ \($0.before)\(attach)\($0.after); }" } ?? attach)
        let shell = "\"${SHELL:-/bin/sh}\""
        let remote = "exec \(shell) -lc \(TmuxTabs.quoted("\(tmux) || exec \(shell) -l"))"
        let shared = controlPath.map { RemoteTmux.masterOptions(controlPath: $0).map(TmuxTabs.quoted) } ?? []
        let options = (shared + ["-t"]).joined(separator: " ")
        return "export TERM=xterm-256color; exec ssh \(options) -- \(TmuxTabs.quoted(host)) \(TmuxTabs.quoted(remote))"
    }
}
