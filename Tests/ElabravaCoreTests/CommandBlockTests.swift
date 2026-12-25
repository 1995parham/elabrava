import Foundation
import Testing

@testable import ElabravaCore

/// Command blocks: their rows, the hit test, the shell at its prompt, Run
/// Again's bytes, the Markdown and Ask Agent's tab.
@Suite struct CommandBlockTests {
    typealias Shell = CommandLogTests.Shell

    private func point(_ column: Int, _ row: Int) -> GridPoint { GridPoint(column: column, row: row) }

    @Test func aBlockRunsFromItsPromptToItsLastRowOfOutput() {
        let rows = { (prompt: GridPoint?, start: GridPoint?, end: GridPoint?, wrapped: Bool, next: GridPoint?) in
            CommandBlock.rows(prompt: prompt, outputStart: start, outputEnd: end, endWrapped: wrapped, nextPrompt: next)
        }
        // "$ ls" on row 2, three lines of output, the end cursor at the start of row 6.
        #expect(rows(point(0, 2), point(0, 3), point(0, 6), false, point(0, 6)) == 2...5)
        // Nothing printed: only the command line's row.
        #expect(rows(point(0, 2), point(0, 3), point(0, 3), false, point(0, 3)) == 2...2)
        // Output with no newline at its end: the end cursor's row is its last.
        #expect(rows(point(0, 2), point(0, 3), point(4, 3), false, point(0, 4)) == 2...3)
        // A full last row: the cursor waits to wrap on it.
        #expect(rows(point(0, 2), point(0, 3), point(9, 4), true, nil) == 2...4)
        // The next prompt drawn on the output's last row keeps that row.
        #expect(rows(point(0, 2), point(0, 3), point(4, 4), false, point(0, 4)) == 2...3)
        // The prompt left the history: the block starts where its output does.
        #expect(rows(nil, point(0, 3), point(0, 6), false, nil) == 3...5)
        #expect(rows(nil, nil, point(0, 6), false, nil) == 0...5)
        // With no history, the library moves the cells of rows that left
        // to the top left: the block starts at row 0.
        #expect(rows(point(0, 0), point(0, 0), point(0, 3), false, point(0, 3)) == 0...2)
        // The end left too.
        #expect(rows(point(0, 2), point(0, 3), nil, false, nil) == nil)
        #expect(rows(point(0, 2), point(0, 3), point(0, 0), false, nil) == nil)
    }

    @Test func aRowFindsItsBlock() {
        let blocks = [
            CommandBlock(id: 1, rows: 0...2, exitCode: 0), CommandBlock(id: 2, rows: 3...3, exitCode: 1),
            CommandBlock(id: 3, rows: 3...6, exitCode: nil),
        ]
        #expect(CommandBlock.at(row: 1, in: blocks)?.id == 1)
        #expect(CommandBlock.at(row: 3, in: blocks)?.id == 3)
        #expect(CommandBlock.at(row: 7, in: blocks) == nil)
        #expect(blocks[1].failed && !blocks[0].failed && !blocks[2].failed)
        #expect(blocks[2].shown(top: 5, count: 4) == 0...1)
        #expect(blocks[0].shown(top: 1, count: 4) == 0...1)
        #expect(blocks[0].shown(top: 3, count: 4) == nil)
        #expect(blocks[2].shown(top: 0, count: 4) == 3...3)
    }

    @Test func theShellIsAtItsPromptOnlyWithNothingTyped() {
        let at = { (running: Bool, alternate: Bool, input: GridPoint?, cursor: GridPoint?) in
            CommandBlock.atPrompt(running: running, alternateScreen: alternate, inputStart: input, cursor: cursor)
        }
        #expect(at(false, false, point(2, 5), point(2, 5)))
        #expect(!at(false, false, point(2, 5), point(4, 5)))
        #expect(!at(true, false, point(2, 5), point(2, 5)))
        #expect(!at(false, true, point(2, 5), point(2, 5)))
        #expect(!at(false, false, nil, point(2, 5)))
    }

    @Test func runAgainAsksWithTheWholeCommand() {
        #expect(CommandBlock.runQuestion("make test\n").preview == "make test")
        #expect(CommandBlock.runQuestion("for x in a\ndo echo $x\ndone").lines == 3)
        // A character that hides or turns text shows as its code.
        #expect(CommandBlock.runQuestion("ls \u{202E}x\u{200B}y").preview == "ls <U+202E>x<U+200B>y")
        let long = CommandBlock.runQuestion(String(repeating: "x", count: 2001))
        #expect(long.preview.count == 2001 && long.preview.hasSuffix("…"))
        #expect(long.message.contains("2001 characters"))
    }

    @Test func runAgainTypesTheLineAsAPasteThenReturn() {
        let paste = { (text: String) in Data("[\(text)]".utf8) }
        #expect(CommandBlock.runAgain("make test", paste: paste) == Data("[make test]\r".utf8))
        #expect(
            CommandBlock.runAgain("for x in a b\ndo echo $x\ndone\n", paste: paste)
                == Data("[for x in a b\ndo echo $x\ndone]\r".utf8))
        #expect(CommandBlock.runAgain("", paste: paste) == nil)
        #expect(CommandBlock.runAgain("  \n", paste: paste) == nil)
        // A command line a program sent with keys hidden in it.
        #expect(CommandBlock.runAgain("ls\u{1b}[201~; rm -rf ~", paste: paste) == nil)
        #expect(CommandBlock.runAgain("ls\u{03}", paste: paste) == nil)
    }

    @Test func theBarIsGreenOrRedAndReadsOnBothThemes() {
        for theme in [Theme.night, Theme.day] {
            let green = CommandBlock.color(failed: false, palette: theme.palette, foreground: theme.foreground)
            let red = CommandBlock.color(failed: true, palette: theme.palette, foreground: theme.foreground)
            #expect(green == theme.palette[2])
            #expect(red == theme.palette[1])
            // A graphic object's contrast (WCAG 2, 1.4.11).
            #expect(green.contrast(with: theme.background) >= 3)
            #expect(red.contrast(with: theme.background) >= 3)
        }
        let white = RGB(hex: "#ffffff")!
        #expect(CommandBlock.color(failed: true, palette: [], foreground: white) == white)
    }

    // MARK: Text

    private let failed = CommandOutput(
        command: "make test", output: "one\ntwo", exitCode: 2, seconds: 3.5, folder: "/tmp/work")

    @Test func theCommandAndItsOutputAreOneText() {
        #expect(CommandBlockText.commandAndOutput(failed) == "make test\none\ntwo")
        var quiet = failed
        quiet.output = ""
        #expect(CommandBlockText.commandAndOutput(quiet) == "make test")
    }

    @Test func markdownSaysHowItEndedAndFencesTheOutput() {
        #expect(
            CommandBlockText.markdown(failed) == """
                Command (in `/tmp/work`, exit status 2, 3.5 s):

                ```sh
                make test
                ```

                Output:

                ```text
                one
                two
                ```

                """)
        var other = failed
        other.folder = nil
        other.exitCode = nil
        other.seconds = 0.25
        other.output = ""
        #expect(CommandBlockText.markdown(other).hasPrefix("Command (no exit status, 250 ms):\n\n```sh\nmake test\n```\n"))
        #expect(CommandBlockText.markdown(other).hasSuffix("```\n\nOutput: none.\n"))
        other.output = nil
        other.complete = false
        #expect(CommandBlockText.markdown(other).hasSuffix("```\n\nOutput: no longer kept.\n"))
    }

    @Test func markdownKeepsPersianInLogicalOrder() {
        let persian = CommandOutput(
            command: "cat سلام.txt", output: "سلام دنیا 123\nabc سلام", exitCode: 0, seconds: 65, folder: nil)
        let text = CommandBlockText.markdown(persian)
        #expect(text.contains("exit status 0, 1 min 5 s"))
        #expect(text.contains("```sh\ncat سلام.txt\n```"))
        #expect(text.contains("```text\nسلام دنیا 123\nabc سلام\n```"))
    }

    @Test func markdownSaysWhatLeftTheHistoryAndWhatItCut() {
        var long = failed
        long.output = (1...5000).map(String.init).joined(separator: "\n")
        long.complete = false
        let text = CommandBlockText.markdown(long)
        #expect(text.contains("Output (its start left the history; cut to its last 200 of 5000 lines):"))
        #expect(text.contains("```text\n4801\n"))
        #expect(text.hasSuffix("4999\n5000\n```\n"))
        // One line longer than the limit keeps its end.
        var wide = failed
        wide.output = String(repeating: "x", count: 20_000) + "END"
        let cut = CommandBlockText.markdown(wide)
        #expect(cut.contains("cut to its last 16000 characters"))
        #expect(cut.contains("END\n```"))
        // Many long lines start at a line's start.
        var lines = failed
        lines.output = (1...100).map { String(repeating: "\($0 % 10)", count: 300) }.joined(separator: "\n")
        let kept = CommandBlockText.markdown(lines)
        #expect(kept.contains("cut to its last 53 of 100 lines"))
        #expect(kept.contains("```text\n" + String(repeating: "8", count: 300) + "\n"))
    }

    @Test func aFenceIsLongerThanTheBackticksInside() {
        var ticks = failed
        ticks.command = "echo `date`"
        ticks.output = "```\ncode\n```"
        ticks.folder = "/tmp/`odd`"
        let text = CommandBlockText.markdown(ticks)
        #expect(text.contains("in `` /tmp/`odd` ``"))
        #expect(text.contains("````text\n```\ncode\n```\n````"))
        #expect(text.contains("```sh\necho `date`\n```"))
    }

    // MARK: Ask Agent

    @Test func askAgentNeedsAnAgent() {
        #expect(CommandBlockAgent.launch(agent: "", block: failed) == nil)
        #expect(CommandBlockAgent.launch(agent: "  ", block: failed) == nil)
    }

    @Test func theQuestionGoesInTheEnvironmentAndTheTabStartsInTheFolder() throws {
        let folder = FileManager.default.temporaryDirectory.path
        var block = failed
        block.folder = folder
        let launch = try #require(CommandBlockAgent.launch(agent: " claude --verbose ", block: block))
        #expect(launch.command == #"env -u ELABRAVA_AGENT_PROMPT claude --verbose "$ELABRAVA_AGENT_PROMPT""#)
        #expect(launch.environment.keys.sorted() == [CommandBlockAgent.variable])
        let prompt = try #require(launch.environment[CommandBlockAgent.variable])
        #expect(prompt.hasPrefix(CommandBlockAgent.question + "\n\nCommand (in `\(folder)`"))
        #expect(launch.directory == folder)
        // A folder on a server, or one that is gone, is not opened here.
        block.folder = "server:/srv/app"
        #expect(CommandBlockAgent.launch(agent: "claude", block: block)?.directory == nil)
        block.folder = "/no/such/folder/for/elabrava"
        #expect(CommandBlockAgent.launch(agent: "claude", block: block)?.directory == nil)
    }

    @Test func aHugeOutputStaysFarBelowTheArgumentLimit() throws {
        var huge = failed
        huge.command = String(repeating: "c", count: 100_000)
        huge.output = (1...100_000).map { "line \($0) " + String(repeating: "ی", count: 50) }.joined(separator: "\n") + "\0"
        let prompt = try #require(CommandBlockAgent.launch(agent: "claude", block: huge)?.environment.values.first)
        #expect(prompt.utf8.count < 64 * 1024)
        #expect(!prompt.contains("\0"))
    }

    /// The shell hands the question to the agent as one argument, whatever
    /// it holds: no word is split and nothing in it runs.
    @Test(arguments: ["/bin/sh", "/bin/zsh", "/bin/bash"])
    func theShellPassesTheQuestionAsOneArgument(shell: String) throws {
        var tricky = failed
        tricky.command = #"echo "$HOME" $(touch /tmp/elabrava-pwned) `id` 'quoted' ; exit 3"#
        tricky.output = "a\n\"b\"\n$PATH\n\\n"
        let launch = try #require(CommandBlockAgent.launch(agent: "printf %s", block: tricky))
        let process = Process()
        process.executableURL = URL(filePath: shell)
        process.arguments = ["-c", launch.command]
        process.environment = launch.environment.merging(["PATH": "/usr/bin:/bin"]) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(String(decoding: data, as: UTF8.self) == launch.environment[CommandBlockAgent.variable])
        #expect(!FileManager.default.fileExists(atPath: "/tmp/elabrava-pwned"))
    }

    // MARK: In a terminal

    @Test func theLogGivesEachFinishedCommandABlock() throws {
        let shell = Shell(rows: 10)
        shell.run("ls", output: "a\r\nسلام\r\n")
        shell.run("false", output: "", exit: 1)
        shell.prompt()
        let blocks = shell.log.blocks(in: shell.terminal)
        #expect(blocks.map(\.rows) == [0...2, 3...3])
        #expect(blocks.map(\.failed) == [false, true])
        #expect(shell.log.block(atViewportRow: 1, in: shell.terminal)?.id == blocks[0].id)
        #expect(shell.log.block(atViewportRow: 3, in: shell.terminal)?.id == blocks[1].id)
        // The current prompt is no block.
        #expect(shell.log.block(atViewportRow: 4, in: shell.terminal) == nil)
        #expect(shell.log.block(atViewportRow: -1, in: shell.terminal) == nil)
        #expect(shell.log.shownBlock(blocks[0].id, in: shell.terminal)?.rows == 0...2)
        // The id still names it after more commands.
        shell.run("echo x", output: "x\r\n")
        #expect(shell.log.index(of: blocks[0].id) == 2)
        #expect(shell.log.index(of: blocks[1].id) == 1)
        #expect(shell.log.index(of: 999) == nil)
        // The alternate screen shows no block.
        shell.terminal.write("\u{1b}[?1049h")
        #expect(shell.log.blocks(in: shell.terminal).isEmpty)
        #expect(shell.log.block(atViewportRow: 1, in: shell.terminal) == nil)
    }

    @Test func aBlockWhoseStartLeftTheScreenStartsAtTheTop() {
        let shell = Shell(rows: 3, scrollback: 0)
        shell.run("seq", output: "a\r\nb\r\nc\r\nd\r\ne\r\n")
        shell.prompt()
        #expect(shell.log.command(0, in: shell.terminal)?.complete == false)
        #expect(shell.log.blocks(in: shell.terminal).map(\.rows) == [0...1])
    }

    @Test func aBlockFollowsItsRowsIntoTheHistory() throws {
        let shell = Shell(rows: 4)
        shell.run("seq", output: "1\r\n2\r\n")
        for number in 1...5 { shell.run("echo \(number)", output: "\(number)\r\n") }
        let first = try #require(shell.log.blocks(in: shell.terminal).first)
        #expect(first.rows == 0...2)
        #expect(shell.log.shownBlock(first.id, in: shell.terminal) == nil)
    }

    @Test func theShellIsAtItsPromptUntilSomethingIsTyped() {
        let shell = Shell()
        #expect(!shell.log.atPrompt(in: shell.terminal))
        shell.run("ls", output: "a\r\n")
        #expect(!shell.log.atPrompt(in: shell.terminal))
        shell.prompt()
        #expect(shell.log.atPrompt(in: shell.terminal))
        shell.terminal.write("l")
        #expect(!shell.log.atPrompt(in: shell.terminal))
        shell.terminal.write("\u{08}")
        #expect(shell.log.atPrompt(in: shell.terminal))
        shell.terminal.write("sleep 9\r\n\u{1b}]133;C;cmdline_url=sleep%209\u{07}")
        #expect(!shell.log.atPrompt(in: shell.terminal))
        // A prompt with no B mark does not say where the input starts.
        shell.terminal.write("\u{1b}]133;D;0\u{07}\u{1b}]133;A\u{07}$ ")
        #expect(!shell.log.atPrompt(in: shell.terminal))
    }
}
