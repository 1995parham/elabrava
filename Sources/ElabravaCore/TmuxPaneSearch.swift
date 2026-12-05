import Foundation

/// The palette's "Search All tmux Panes": the lines of every pane of tmux's
/// default server, its screen and the end of its history, to find a line
/// in any session. The line picked shows in its pane, found in copy mode.
public enum TmuxPaneSearch {
    /// A line of a pane.
    public struct Line: Sendable, Equatable {
        public var pane: String
        public var window: TmuxWindows.Window
        public var text: String

        public init(pane: String, window: TmuxWindows.Window, text: String) {
            self.pane = pane
            self.window = window
            self.text = text
        }
    }

    /// The lines of history each pane gives, above its screen.
    public static let history = 2000
    /// The most rows a query shows.
    public static let shown = 500

    static let paneFormat = ["#{pane_id}", "#{session_name}", "#{window_index}", "#{window_name}"]
        .joined(separator: TmuxBindings.separator)

    /// Every pane's lines, the latest first, with no blank line and each
    /// text once a pane. Runs tmux once for the panes and once a pane.
    public static func read(tmux: String, environment: [String: String], server: String? = nil) -> [Line] {
        let panes = TmuxTabs.lines(
            tmux: tmux, ["list-panes", "-a", "-F", paneFormat], environment: environment, server: server, timeout: 2)
        return panes.flatMap { line -> [Line] in
            let parts = line.components(separatedBy: TmuxBindings.separator)
            guard parts.count == 4, parts[0].hasPrefix("%"), let index = Int(parts[2]) else { return [] }
            let window = TmuxWindows.Window(session: parts[1], index: index, name: parts[3], folder: "")
            // -J joins a line that wraps on the screen into one.
            let text = TmuxTabs.lines(
                tmux: tmux, ["capture-pane", "-p", "-J", "-S", "-\(history)", "-t", parts[0]], environment: environment,
                server: server, timeout: 2)
            return lines(text, pane: parts[0], window: window)
        }
    }

    /// One pane's captured text as lines, the latest first.
    static func lines(_ text: [String], pane: String, window: TmuxWindows.Window) -> [Line] {
        var seen = Set<String>()
        return text.reversed().compactMap { raw in
            let text = raw.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, seen.insert(text).inserted else { return nil }
            return Line(pane: pane, window: window, text: text)
        }
    }

    /// A palette line for each line: the text, and the window it is in.
    public static func items(_ lines: [Line]) -> [PaletteItem] {
        lines.enumerated().map { number, line in
            PaletteItem(id: "tmux-line:\(number)", title: line.text, detail: line.window.title)
        }
    }

    /// The line of an item's id.
    public static func line(_ id: String, in lines: [Line]) -> Line? {
        guard id.hasPrefix("tmux-line:"), let number = Int(id.dropFirst("tmux-line:".count)), lines.indices.contains(number)
        else { return nil }
        return lines[number]
    }

    /// The lines that hold `query`, with no regard to case, in their order
    /// (the latest first), at most `shown`. Words a fuzzy match would find
    /// scattered over a long line are not a match: the query is a piece of
    /// the line.
    public static func rank(_ items: [PaletteItem], query: String, recent: [String]) -> [Palette.Row] {
        let query = query.trimmingCharacters(in: .whitespaces)
        var rows: [Palette.Row] = []
        for item in items {
            guard rows.count < shown else { break }
            if query.isEmpty {
                rows.append(Palette.Row(item: item, score: 0, titleMatches: [], detailMatches: []))
                continue
            }
            guard let range = item.title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else {
                continue
            }
            let start = item.title.distance(from: item.title.startIndex, to: range.lowerBound)
            let count = item.title.distance(from: range.lowerBound, to: range.upperBound)
            rows.append(Palette.Row(item: item, score: 0, titleMatches: Array(start..<start + count), detailMatches: []))
        }
        return rows
    }

    /// The tmux command that shows `line`: its window and pane, then copy
    /// mode at the latest place the text is (`search-backward-text`, not a
    /// regular expression). tmux takes an argument that ends in `;` as
    /// the end of a command, unless the `;` is written `\;`.
    public static func arguments(showing line: Line) -> [String] {
        let text = line.text.hasSuffix(";") ? String(line.text.dropLast()) + "\\;" : line.text
        return [
            "select-window", "-t", line.window.target, ";", "select-pane", "-t", line.pane, ";", "copy-mode", "-t", line.pane,
            ";", "send-keys", "-t", line.pane, "-X", "search-backward-text", text,
        ]
    }
}
