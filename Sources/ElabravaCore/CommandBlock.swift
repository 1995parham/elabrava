import Foundation

/// A finished command as a block of rows that the person can act on: its
/// prompt row through the last row of its output (`CommandLog.blocks`).
/// Only the drawing marks a block; the program's grid never changes.
public struct CommandBlock: Sendable, Equatable {
    /// Which command: the same while the log keeps it, whatever came after
    /// (`CommandLog.index(of:)`).
    public var id: Int
    /// Its rows in the whole screen, the history included (row 0 is the
    /// oldest row the terminal keeps).
    public var rows: ClosedRange<Int>
    /// Nil when the shell did not send it.
    public var exitCode: Int32?

    public init(id: Int, rows: ClosedRange<Int>, exitCode: Int32?) {
        self.id = id
        self.rows = rows
        self.exitCode = exitCode
    }

    /// Whether it failed: an exit status that is not 0.
    public var failed: Bool { (exitCode ?? 0) != 0 }

    /// The rows of a block from its places in the whole screen: its prompt
    /// row, where its output starts (C) and ends (D, `endWrapped` when the
    /// cursor waited to wrap there), and the next command's prompt. It
    /// starts at the prompt row, or, when the prompt is gone, where the
    /// output starts, or at row 0 when that is gone too. It ends on the row
    /// of its last cell (the cell before the end cursor), and before the
    /// next prompt. Nil when the end is gone. A place that is not after
    /// the prompt is gone: with no history, the library moves the cells of
    /// rows that scroll away to the top left.
    public static func rows(
        prompt: GridPoint?, outputStart: GridPoint?, outputEnd: GridPoint?, endWrapped: Bool, nextPrompt: GridPoint?
    ) -> ClosedRange<Int>? {
        let after = { (point: GridPoint?) in point.flatMap { point in prompt.map { point > $0 } ?? true } ?? false }
        guard let end = outputEnd, after(end) else { return nil }
        let promptShown =
            prompt != nil && (outputStart.map { after($0) } ?? true) && (nextPrompt.map { after($0) } ?? true)
        let first = promptShown ? prompt!.row : after(outputStart) ? outputStart!.row : 0
        let lastCell = endWrapped || end.column > 0 ? end.row : end.row - 1
        var last = max(first, lastCell)
        if let next = nextPrompt, after(next), next.row <= last { last = max(first, next.row - 1) }
        return first...last
    }

    /// The block that row `row` of the whole screen is in; a later block
    /// wins where two meet.
    public static func at(row: Int, in blocks: [CommandBlock]) -> CommandBlock? {
        blocks.last { $0.rows.contains(row) }
    }

    /// Its rows in a viewport whose top is row `top` of the whole screen
    /// and that has `count` rows, from 0 at the viewport's top; nil when
    /// none shows.
    public func shown(top: Int, count: Int) -> ClosedRange<Int>? {
        let first = max(rows.lowerBound - top, 0)
        let last = min(rows.upperBound - top, count - 1)
        return first <= last ? first...last : nil
    }

    /// Whether the shell waits at its prompt with nothing typed: no command
    /// runs, the alternate screen does not show, and the cursor is where
    /// the input starts (OSC 133 B). Run Again types only then.
    public static func atPrompt(running: Bool, alternateScreen: Bool, inputStart: GridPoint?, cursor: GridPoint?)
        -> Bool
    {
        guard !running, !alternateScreen, let inputStart, let cursor else { return false }
        return inputStart == cursor
    }

    /// The bytes Run Again types: the command line as a paste (`paste`
    /// encodes it as the shell asked, bracketed or not), then Return. Nil
    /// for an empty line, or one with a control character other than a
    /// line break or a tab: a program can send any command line in OSC 133
    /// C, and Run Again must not type keys it hides.
    public static func runAgain(_ command: String, paste: (String) -> Data) -> Data? {
        let line = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        for scalar in line.unicodeScalars where scalar.properties.generalCategory == .control {
            guard scalar == "\n" || scalar == "\t" else { return nil }
        }
        return paste(line) + Data("\r".utf8)
    }

    /// The most characters of a command that Run Again asks about.
    static let askedLength = 2000

    /// What Run Again asks before it types: the whole command, because a
    /// program's output can hold the marks of a command that never ran
    /// (OSC 133), and a hidden character as its code. A command too long
    /// to show says so.
    public static func runQuestion(_ command: String) -> PasteProtection.Question {
        let line = command.trimmingCharacters(in: .whitespacesAndNewlines)
        var shown = ""
        for scalar in line.prefix(askedLength).unicodeScalars {
            let hidden = scalar.properties.generalCategory == .format && scalar != "\u{200C}" && scalar != "\u{200D}"
            shown += hidden ? "<U+\(String(scalar.value, radix: 16, uppercase: true))>" : String(scalar)
        }
        let cut = line.count > askedLength
        return PasteProtection.Question(
            title: "Run this command again?",
            message: "A program’s output can name a command that you did not run. Read it first."
                + (cut ? " It is too long to show whole: \(line.count) characters." : ""),
            preview: shown + (cut ? "…" : ""), lines: line.split(separator: "\n").count)
    }

    /// The colour of a block's bar under the pointer: the theme's green
    /// (palette 2) when it succeeded, its red (palette 1) when it failed;
    /// the foreground for a palette too short.
    public static func color(failed: Bool, palette: [RGB], foreground: RGB) -> RGB {
        let index = failed ? 1 : 2
        return palette.count > index ? palette[index] : foreground
    }
}

/// The text of a block for the clipboard and for an agent: the command
/// line, its output, both, and Markdown with how it ended.
public enum CommandBlockText {
    /// The most lines of output that Markdown keeps: the last ones.
    public static let lineLimit = 200
    /// The most characters of output that Markdown keeps.
    public static let characterLimit = 16_000
    /// The most characters of a command line that Markdown keeps.
    public static let commandLimit = 2_000

    /// The command line, then its output on the lines after it.
    public static func commandAndOutput(_ command: CommandOutput) -> String {
        let output = command.output ?? ""
        return output.isEmpty ? command.command : command.command + "\n" + output
    }

    /// The command in Markdown: a fenced command line, a line that says
    /// where it ran, its exit status and how long it took, and its output
    /// in a fenced block, cut to the last `lineLimit` lines and
    /// `characterLimit` characters, with a note of what was cut.
    public static func markdown(
        _ command: CommandOutput, lineLimit: Int = Self.lineLimit, characterLimit: Int = Self.characterLimit
    ) -> String {
        var facts: [String] = []
        if let folder = command.folder { facts.append("in " + inlineCode(folder)) }
        facts.append(command.exitCode.map { "exit status \($0)" } ?? "no exit status")
        facts.append(duration(command.seconds))
        let line =
            command.command.count > commandLimit ? String(command.command.prefix(commandLimit)) + "…" : command.command
        var text = "Command (\(facts.joined(separator: ", "))):\n\n" + fenced(line, language: "sh")
        guard let output = command.output else { return text + "\nOutput: no longer kept.\n" }
        guard !output.isEmpty else {
            return text + (command.complete ? "\nOutput: none.\n" : "\nOutput: none kept.\n")
        }
        let (kept, total, cut) = Self.cut(output, lines: lineLimit, characters: characterLimit)
        var notes: [String] = []
        if !command.complete { notes.append("its start left the history") }
        if cut {
            let count = kept.split(separator: "\n", omittingEmptySubsequences: false).count
            notes.append(
                count < total ? "cut to its last \(count) of \(total) lines" : "cut to its last \(kept.count) characters")
        }
        text += "\nOutput" + (notes.isEmpty ? "" : " (\(notes.joined(separator: "; ")))") + ":\n\n"
        return text + fenced(kept, language: "text")
    }

    /// The last `lines` lines of `text`, then its last `characters`
    /// characters from a line's start (or from within its one line); with
    /// the count of its lines and whether anything was cut.
    static func cut(_ text: String, lines: Int, characters: Int) -> (text: String, total: Int, cut: Bool) {
        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
        var kept = all.suffix(max(lines, 1)).joined(separator: "\n")
        if kept.count > characters {
            let tail = kept.suffix(characters)
            // A line cut in the middle goes, unless it is the only one.
            if let newline = tail.firstIndex(of: "\n"), tail.index(after: newline) < tail.endIndex {
                kept = String(tail[tail.index(after: newline)...])
            } else {
                kept = String(tail)
            }
        }
        return (kept, all.count, kept.count < text.count)
    }

    /// `text` in a fenced code block whose fence is longer than any run of
    /// backticks in it.
    static func fenced(_ text: String, language: String) -> String {
        let fence = String(repeating: "`", count: max(3, longestBacktickRun(text) + 1))
        return fence + language + "\n" + text + "\n" + fence + "\n"
    }

    /// `text` as inline code, with as many backticks around it as it needs.
    static func inlineCode(_ text: String) -> String {
        let ticks = String(repeating: "`", count: longestBacktickRun(text) + 1)
        let padded = text.hasPrefix("`") || text.hasSuffix("`") ? " \(text) " : text
        return ticks + padded + ticks
    }

    private static func longestBacktickRun(_ text: String) -> Int {
        var longest = 0
        var run = 0
        for character in text {
            run = character == "`" ? run + 1 : 0
            longest = max(longest, run)
        }
        return longest
    }

    /// "350 ms" below a second, then "3.5 s" below a minute, then as a
    /// notification says it ("1 min 5 s").
    public static func duration(_ seconds: Double) -> String {
        if seconds < 1 { return "\(Int((seconds * 1000).rounded())) ms" }
        if seconds < 60 { return String(format: "%.1f s", (seconds * 10).rounded(.down) / 10) }
        return CommandWatch.Finished.duration(seconds)
    }
}

/// Ask Agent: a new tab that runs the agent of `[command_output] agent`
/// with a question about a block.
public enum CommandBlockAgent {
    /// The environment variable that carries the question to the tab's shell.
    public static let variable = "ELABRAVA_AGENT_PROMPT"
    /// The words before the block.
    public static let question = "Explain this command's result and what to do next:"

    /// What the new tab runs: `command` through the shell (`-c`), with
    /// `environment` added, in `directory` (nil: the tab's folder).
    public struct Launch: Sendable, Equatable {
        public var command: String
        public var environment: [String: String]
        public var directory: String?
    }

    /// The tab for `agent` (a command line of the person's config, such as
    /// "claude") on `block`: nil when `agent` is empty. The question goes
    /// in an environment variable that the shell expands inside double
    /// quotes, so it reaches the agent as one argument and the shell never
    /// reads it as a command, whatever it holds; `env -u` takes it out of
    /// the agent's own environment. Markdown's limits keep it far below
    /// `ARG_MAX`. The tab starts in the command's folder when it is a
    /// folder of this Mac that is still there.
    public static func launch(agent: String, block: CommandOutput, fileManager: FileManager = .default) -> Launch? {
        let agent = agent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !agent.isEmpty else { return nil }
        let prompt = (question + "\n\n" + CommandBlockText.markdown(block)).replacingOccurrences(of: "\0", with: "")
        let directory = block.folder.flatMap { $0.hasPrefix("/") && fileManager.isFolder(atPath: $0) ? $0 : nil }
        return Launch(
            command: "env -u \(variable) \(agent) \"$\(variable)\"", environment: [variable: prompt], directory: directory)
    }
}
