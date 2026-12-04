import Foundation

/// A command that a shell ran and the terminal kept (`CommandLog`): what it
/// was, where it ran, how it ended and what it printed, for the control
/// socket's `output` and `commands` and for Copy Output of Last Command.
public struct CommandOutput: Sendable, Equatable {
    /// The command line as typed; empty when the shell did not send it.
    public var command: String
    /// The text it printed, as the program wrote it: rows that only wrapped
    /// joined, spaces at the ends of lines dropped, right-to-left text in
    /// logical order. Nil when every row of it left the history.
    public var output: String?
    /// False when the history dropped its first rows: `output` then starts
    /// at the oldest row the history keeps.
    public var complete: Bool
    /// The lines that `last(_:)` left out at the start of `output`.
    public var skipped = 0
    /// Nil when the shell did not send it.
    public var exitCode: Int32?
    public var seconds: Double
    /// The shell's folder when it started (OSC 7), as `ShellFolder.shown`
    /// gives it (`host:path` on another host); nil before the shell said one.
    public var folder: String?

    public init(
        command: String, output: String?, complete: Bool = true, exitCode: Int32?, seconds: Double, folder: String?
    ) {
        self.command = command
        self.output = output
        self.complete = complete
        self.exitCode = exitCode
        self.seconds = seconds
        self.folder = folder
    }

    /// The same command with only the last `lines` lines of its output;
    /// all of them when `lines` is nil.
    public func last(_ lines: Int?) -> CommandOutput {
        guard let lines, let output else { return self }
        let all = output.split(separator: "\n", omittingEmptySubsequences: false)
        guard all.count > lines else { return self }
        var tail = self
        tail.output = all.suffix(max(lines, 0)).joined(separator: "\n")
        tail.skipped = skipped + all.count - max(lines, 0)
        return tail
    }

    /// Whether it failed: an exit status that is not 0. A command whose
    /// shell sent no status did not fail.
    public var failed: Bool { (exitCode ?? 0) != 0 }

    /// The output's cells in the whole screen, from the cursor where the
    /// command started (OSC 133 C) to the cursor where it ended (D). The
    /// end cursor is the cell after the output: the output ends on the cell
    /// before it, or on the last column of the row above when it is at the
    /// row's start. `endWrapped` is the cursor's pending wrap: the last
    /// printed cell is then the cursor's own. Nil when the command printed
    /// nothing.
    public static func cells(from start: GridPoint, to end: GridPoint, endWrapped: Bool, columns: Int) -> SelectionRange? {
        let last: GridPoint
        if endWrapped {
            last = end
        } else if end.column > 0 {
            last = GridPoint(column: end.column - 1, row: end.row)
        } else {
            guard end.row > 0 else { return nil }
            last = GridPoint(column: max(columns - 1, 0), row: end.row - 1)
        }
        guard start <= last else { return nil }
        return SelectionRange(start: start, end: last)
    }
}

/// A mark in the left padding at a prompt's row.
public struct PromptMark: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        /// The prompt the person types at now, or a command that runs.
        case current
        /// Its command ended with 0, or with no status.
        case succeeded
        /// Its command ended with a status that is not 0.
        case failed
    }

    /// The row in the viewport, from 0 at the top.
    public var row: Int
    public var state: State

    public init(row: Int, state: State) {
        self.row = row
        self.state = state
    }
}

extension Control {
    /// What `output` gives: the command, its output, the lines left out at
    /// its start, how it ended, how long it ran and its folder.
    public static func output(_ command: CommandOutput, index: Int) -> JSON {
        [
            "index": .int(index), "command": .string(command.command), "output": command.output.map(JSON.string) ?? .null,
            "complete": .bool(command.complete), "skipped": .int(command.skipped),
            "exit": command.exitCode.map { .int(Int($0)) } ?? .null,
            "seconds": .double(Self.rounded(command.seconds)), "folder": command.folder.map(JSON.string) ?? .null,
        ]
    }

    /// What `commands` gives: the finished commands, the last first, each
    /// with its index for `output`, and the command that runs now, if any.
    public static func commands(_ commands: [CommandOutput], running: (command: String, seconds: Double)?) -> JSON {
        [
            "commands": .array(
                commands.enumerated().map { index, command in
                    [
                        "index": .int(index), "command": .string(command.command),
                        "exit": command.exitCode.map { .int(Int($0)) } ?? .null,
                        "seconds": .double(Self.rounded(command.seconds)), "folder": command.folder.map(JSON.string) ?? .null,
                    ]
                }),
            "running": running.map { ["command": .string($0.command), "seconds": .double(Self.rounded($0.seconds))] }
                ?? .null,
        ]
    }

    /// Seconds to the millisecond, so the JSON does not carry the clock's noise.
    static func rounded(_ seconds: Double) -> Double { (seconds * 1000).rounded() / 1000 }
}
