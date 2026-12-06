import Foundation

/// The preview below ⌘T's list (`docs/specs/tmux-tabs.md`, What each app
/// does, 3): what the selected line opens. A running session shows the
/// last lines of its current window's active pane, as the agents view
/// shows a pane (`AgentPreview`); a layout shows its windows and their
/// commands from its file; a host shows its entry in ssh's config. Each is
/// read off the main thread, one at a time (`AgentPreview.Turn`).
extension TmuxPicker {
    /// tmux's target for the active pane of `session`'s current window: `=`
    /// takes the name exactly (`Main` is not `Mainly`), and the `:` with no
    /// window after it names the session's current window. Nil for a name
    /// with a `:`, which tmux 3.8 lets a session have but no target can
    /// name: `=x:1:` would be window 1 of `x`.
    public static func previewTarget(session: String) -> String? {
        session.contains(":") ? nil : "=\(session):"
    }

    /// The preview of a running session on a server here; nil when tmux
    /// fails or does not answer within 2 seconds, and for a name no target
    /// can name, with no tmux run.
    public static func sessionPreview(
        _ session: String, tmux: String, environment: [String: String], server: String? = nil
    ) -> [String]? {
        guard let target = previewTarget(session: session) else { return nil }
        return AgentPreview.local(target: target, tmux: tmux, environment: environment, server: server)
    }

    /// The preview of a layout's file; nil when it cannot be read.
    public static func layoutPreview(path: String) -> [String]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return layoutPreview(String(decoding: data, as: UTF8.self), json: path.lowercased().hasSuffix(".json"))
    }

    /// A layout's windows, one line each, `name: command · command`, the
    /// first `AgentPreview.shown`; a file with no windows to read gives its
    /// first lines that are not blank or a comment.
    public static func layoutPreview(_ text: String, json: Bool) -> [String] {
        let root = json ? LayoutTree.json(text) : LayoutTree.yaml(text)
        let windows = root?["windows"]?.list ?? []
        let lines = windows.enumerated().map { number, window in
            let name = window["window_name"]?.scalar ?? window.scalar ?? "window \(number + 1)"
            let commands = (window["panes"]?.list ?? []).compactMap(paneCommand)
            return commands.isEmpty ? name : "\(name): \(commands.joined(separator: " · "))"
        }
        let shown =
            lines.isEmpty
            ? text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") } : lines
        return shown.map(ProgramText.cleaned).filter { !$0.isEmpty }.prefix(AgentPreview.shown).map(\.self)
    }

    /// A pane's commands, joined with `; `: a string is its command, else
    /// its `shell_command`, a string or a list whose items are strings or
    /// have a `cmd`. An empty pane (nothing, `blank`, `pane`) has none.
    private static func paneCommand(_ pane: LayoutTree) -> String? {
        let commands: [String]
        switch pane {
        case .scalar(let text): commands = ["blank", "pane"].contains(text) ? [] : [text]
        case .list(let items): commands = items.compactMap(\.scalar)
        case .map:
            let shell = pane["shell_command"]
            commands = shell?.scalar.map { [$0] } ?? (shell?.list ?? []).compactMap { $0.scalar ?? $0["cmd"]?.scalar }
        case .null: commands = []
        }
        // A `|` block's lines are commands of their own.
        let text = commands.flatMap { $0.split(whereSeparator: \.isNewline) }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "; ")
        return text.isEmpty ? nil : text
    }

    /// The preview of a host: its entry's lines in ssh's config
    /// (`SSHHosts.entry`), the first `AgentPreview.shown`.
    public static func hostPreview(_ host: String, home: String) -> [String] {
        Array(SSHHosts.entry(of: host, home: home).map(ProgramText.cleaned).prefix(AgentPreview.shown))
    }
}

/// A layout file as a tree, for its windows and their commands. The YAML
/// read is the subset tmuxp's layouts use: mappings and lists by
/// indentation (a list may sit at its key's indent), plain, single- and
/// double-quoted scalars, `|` and `>` blocks, flow lists of scalars and
/// comments. Anchors, aliases and tags are not read; a flow mapping stays a
/// string.
indirect enum LayoutTree: Equatable {
    case scalar(String)
    case list([LayoutTree])
    case map([(key: String, value: LayoutTree)])
    case null

    static func == (lhs: LayoutTree, rhs: LayoutTree) -> Bool {
        switch (lhs, rhs) {
        case (.scalar(let a), .scalar(let b)): a == b
        case (.list(let a), .list(let b)): a == b
        case (.map(let a), .map(let b)): a.map(\.key) == b.map(\.key) && a.map(\.value) == b.map(\.value)
        case (.null, .null): true
        default: false
        }
    }

    subscript(key: String) -> LayoutTree? {
        guard case .map(let pairs) = self else { return nil }
        return pairs.first { $0.key == key }?.value
    }

    var scalar: String? {
        guard case .scalar(let text) = self else { return nil }
        return text
    }

    var list: [LayoutTree]? {
        guard case .list(let items) = self else { return nil }
        return items
    }

    // MARK: JSON

    static func json(_ text: String) -> LayoutTree? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))).map(tree)
    }

    private static func tree(_ object: Any) -> LayoutTree {
        switch object {
        case let text as String: .scalar(text)
        case let number as NSNumber: .scalar(number.stringValue)
        case let items as [Any]: .list(items.map(tree))
        case let pairs as [String: Any]: .map(pairs.keys.sorted().map { ($0, tree(pairs[$0]!)) })
        default: .null
        }
    }

    // MARK: YAML

    /// A line of the file: its indent in spaces and its text, a comment
    /// still on it (a `|` block keeps a `#`).
    struct Line {
        var indent: Int
        var text: Substring
    }

    static func yaml(_ text: String) -> LayoutTree? {
        var lines: [Line] = []
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if raw.hasPrefix("...") { break }
            if raw.hasPrefix("---") { continue }
            let indent = raw.prefix { $0 == " " }.count
            let body = raw.dropFirst(indent)
            guard !body.trimmingCharacters(in: .whitespaces).isEmpty, !body.hasPrefix("#") else { continue }
            lines.append(Line(indent: indent, text: body))
        }
        var reader = YAMLReader(lines: lines)
        return lines.isEmpty ? nil : reader.block(indent: lines[0].indent)
    }

    /// The text before a comment: a `#` at the start or after a space,
    /// outside quotes.
    static func uncommented(_ text: Substring) -> Substring {
        var quote: Character?
        var previous: Character = " "
        for index in text.indices {
            let character = text[index]
            if let open = quote {
                if character == open { quote = nil }
            } else if character == "'" || character == "\"" {
                quote = character
            } else if character == "#", previous == " " || previous == "\t" {
                return text[..<index]
            }
            previous = character
        }
        return text
    }

    /// A scalar's value: quotes taken off (`''` in single quotes is one `'`,
    /// a backslash escape in double quotes), `~`, `null` and nothing are null,
    /// `[a, b]` a list of scalars.
    static func value(_ raw: Substring) -> LayoutTree {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.isEmpty || text == "~" || text == "null" { return .null }
        if text.hasPrefix("["), text.hasSuffix("]") {
            let inside = text.dropFirst().dropLast()
            return .list(split(inside).map { value($0) }.filter { $0 != .null })
        }
        if text.hasPrefix("'"), text.hasSuffix("'"), text.count >= 2 {
            return .scalar(text.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'"))
        }
        if text.hasPrefix("\""), text.hasSuffix("\""), text.count >= 2 {
            var result = ""
            var escaped = false
            for character in text.dropFirst().dropLast() {
                if escaped {
                    result.append(["n": "\n", "t": "\t"][character] ?? character)
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else {
                    result.append(character)
                }
            }
            return .scalar(result)
        }
        return .scalar(text)
    }

    /// The items of a flow list's inside, parted by commas outside quotes.
    private static func split(_ text: Substring) -> [Substring] {
        var items: [Substring] = []
        var start = text.startIndex
        var quote: Character?
        for index in text.indices {
            let character = text[index]
            if let open = quote {
                if character == open { quote = nil }
            } else if character == "'" || character == "\"" {
                quote = character
            } else if character == "," {
                items.append(text[start..<index])
                start = text.index(after: index)
            }
        }
        items.append(text[start...])
        return items
    }

    /// A mapping line's key and the rest after its `:`; nil when the line
    /// is no `key: value` (a `:` followed by a space or the line's end,
    /// outside quotes).
    static func pair(_ text: Substring) -> (key: String, rest: Substring)? {
        var quote: Character?
        for index in text.indices {
            let character = text[index]
            if let open = quote {
                if character == open { quote = nil }
            } else if character == "'" || character == "\"" {
                quote = character
            } else if character == ":" {
                let after = text.index(after: index)
                guard after == text.endIndex || text[after] == " " || text[after] == "\t" else { continue }
                guard let key = value(text[..<index]).scalar else { return nil }
                return (key, text[after...])
            }
        }
        return nil
    }
}

/// Reads `LayoutTree.Line`s into a tree, by their indents.
private struct YAMLReader {
    var lines: [LayoutTree.Line]
    var index = 0

    static func isItem(_ text: Substring) -> Bool { text == "-" || text.hasPrefix("- ") }

    /// The block whose first line is at `indent`.
    mutating func block(indent: Int) -> LayoutTree {
        guard index < lines.count else { return .null }
        let text = LayoutTree.uncommented(lines[index].text).trimmingCharacters(in: .whitespaces)
        if Self.isItem(Substring(text)) { return list(indent: indent) }
        if LayoutTree.pair(Substring(text)) != nil { return map(indent: indent) }
        index += 1
        return LayoutTree.value(Substring(text))
    }

    /// A list's items at `indent`: an item that holds a `key: value` or
    /// another item is read again as a block at its own column.
    private mutating func list(indent: Int) -> LayoutTree {
        var items: [LayoutTree] = []
        while index < lines.count, lines[index].indent == indent {
            let line = lines[index]
            let text = LayoutTree.uncommented(line.text)
            guard Self.isItem(text.trimmingCharacters(in: .whitespaces)[...]) else { break }
            let after = line.text.dropFirst()
            let spaces = after.prefix { $0 == " " }.count
            let rest = after.dropFirst(spaces)
            let column = indent + 1 + spaces
            let trimmed = LayoutTree.uncommented(rest).trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                index += 1
                items.append(index < lines.count && lines[index].indent > indent ? block(indent: lines[index].indent) : .null)
            } else if Self.isItem(Substring(trimmed)) || LayoutTree.pair(Substring(trimmed)) != nil {
                lines[index] = LayoutTree.Line(indent: column, text: rest)
                items.append(block(indent: column))
            } else {
                index += 1
                items.append(LayoutTree.value(Substring(trimmed)))
            }
        }
        return .list(items)
    }

    /// A mapping's pairs at `indent`; a line that is no pair is skipped.
    private mutating func map(indent: Int) -> LayoutTree {
        var pairs: [(key: String, value: LayoutTree)] = []
        while index < lines.count, lines[index].indent == indent {
            let text = lines[index].text
            guard !Self.isItem(LayoutTree.uncommented(text).trimmingCharacters(in: .whitespaces)[...]) else { break }
            index += 1
            guard let (key, raw) = LayoutTree.pair(text) else { continue }
            let rest = raw.trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("|") || rest.hasPrefix(">") {
                pairs.append((key, scalarBlock(indent: indent, folded: rest.hasPrefix(">"))))
                continue
            }
            let value = LayoutTree.uncommented(Substring(rest)).trimmingCharacters(in: .whitespaces)
            guard value.isEmpty else {
                pairs.append((key, LayoutTree.value(Substring(value))))
                continue
            }
            // A nested block: deeper, or a list at the key's own indent.
            guard index < lines.count else {
                pairs.append((key, .null))
                break
            }
            let next = lines[index]
            let nested =
                next.indent > indent
                || (next.indent == indent
                    && Self.isItem(LayoutTree.uncommented(next.text).trimmingCharacters(in: .whitespaces)[...]))
            pairs.append((key, nested ? block(indent: next.indent) : .null))
        }
        return .map(pairs)
    }

    /// A `|` or `>` block: the lines deeper than its key, `|` keeping the
    /// line breaks and `>` folding them into spaces.
    private mutating func scalarBlock(indent: Int, folded: Bool) -> LayoutTree {
        var body: [String] = []
        while index < lines.count, lines[index].indent > indent {
            body.append(lines[index].text.trimmingCharacters(in: .whitespaces))
            index += 1
        }
        return .scalar(body.joined(separator: folded ? " " : "\n"))
    }
}
