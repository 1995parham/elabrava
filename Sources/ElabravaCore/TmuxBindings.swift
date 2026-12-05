import Foundation

/// The key bindings of tmux's prefix table in the command palette (⇧⌘P)
/// over a tab whose program is a tmux client: each line is a binding, by
/// its note (or its command when it has none), and runs it in that client
/// with `send-keys -K`, as the prefix and the key would.
public enum TmuxBindings {
    /// One binding of the prefix table.
    public struct Binding: Sendable, Equatable {
        /// The key as tmux names it: `f`, `C-k`, `M-t`, `"`.
        public var key: String
        /// What `bind-key -N` says it does; empty when it says nothing.
        public var note: String
        public var command: String

        public init(key: String, note: String, command: String) {
            self.key = key
            self.note = note
            self.command = command
        }
    }

    /// The separator of the fields in a line of `list-keys -F`: a
    /// character no key, note or command holds.
    static let separator = "\u{1F}"

    /// The prefix key (`prefix`, else `prefix2` when `prefix` is None) and
    /// the prefix table's bindings, in tmux's order. Nil when tmux does not
    /// answer or no server runs.
    public static func read(tmux: String, environment: [String: String], server: String? = nil) -> (
        prefix: String, bindings: [Binding]
    )? {
        let format = ["#{key_string}", "#{key_note}", "#{key_command}"].joined(separator: separator)
        let prefixes =
            TmuxTabs.lines(
                tmux: tmux, ["show-options", "-gv", "prefix", ";", "show-options", "-gv", "prefix2"],
                environment: environment, server: server, timeout: 2) ?? []
        guard let prefix = prefixes.first(where: { $0 != "None" }) else { return nil }
        let lines =
            TmuxTabs.lines(
                tmux: tmux, ["list-keys", "-T", "prefix", "-F", format], environment: environment, server: server, timeout: 2)
            ?? []
        return (prefix, parse(lines))
    }

    /// The lines of `list-keys -F` with the key, the note and the command.
    static func parse(_ lines: [String]) -> [Binding] {
        lines.compactMap { line in
            let fields = line.components(separatedBy: separator)
            guard fields.count == 3, !fields[0].isEmpty else { return nil }
            return Binding(key: fields[0], note: fields[1], command: fields[2])
        }
    }

    /// A key with the modifiers as a menu shows them: `C-Space` is ⌃Space,
    /// `M-t` ⌥t, `S-Up` ⇧↑. A letter keeps its case, which is tmux's Shift
    /// (`M-V` is ⌥V, not ⌥v).
    public static func shown(_ key: String) -> String {
        var rest = Substring(key)
        var modifiers = ""
        while rest.count > 2, let dash = rest.dropFirst().first, dash == "-",
            let symbol = ["C": "⌃", "M": "⌥", "S": "⇧"][String(rest.first!)]
        {
            modifiers += symbol
            rest = rest.dropFirst(2)
        }
        let names = [
            "Up": "↑", "Down": "↓", "Left": "←", "Right": "→", "Enter": "↩", "Escape": "⎋", "Tab": "⇥", "BSpace": "⌫",
            "PPage": "⇞", "NPage": "⇟", "Home": "↖", "End": "↘",
        ]
        return modifiers + (names[String(rest)] ?? String(rest))
    }

    /// The palette's line for each binding; its id names the key.
    public static func items(prefix: String, bindings: [Binding]) -> [PaletteItem] {
        bindings.map { binding in
            PaletteItem(
                id: "tmux-key:\(binding.key)", title: binding.note.isEmpty ? binding.command : binding.note,
                detail: "tmux", shortcut: "\(shown(prefix)) \(shown(binding.key))",
                keywords: binding.note.isEmpty ? ["tmux"] : [binding.command, "tmux"])
        }
    }

    /// The key of a line's id; nil for another line.
    public static func key(_ id: String) -> String? {
        guard id.hasPrefix("tmux-key:") else { return nil }
        let key = String(id.dropFirst("tmux-key:".count))
        return key.isEmpty ? nil : key
    }

    /// tmux's arguments that run the binding of `key` in `client`: the
    /// prefix, then the key, through the client's key table. A key that
    /// ends in `;` (`;`, `M-;`) is escaped (`TmuxTabs.argument`).
    public static func arguments(client: String, prefix: String, key: String) -> [String] {
        ["send-keys", "-K", "-c", client, TmuxTabs.argument(prefix), TmuxTabs.argument(key)]
    }
}
