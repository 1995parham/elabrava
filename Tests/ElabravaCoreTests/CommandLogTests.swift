import Foundation
import Testing

@testable import ElabravaCore

@Suite struct CommandLogTests {
    /// A terminal whose shell steps go into a log, with a clock the test moves.
    final class Shell {
        let terminal: Terminal
        let log: CommandLog
        var time = 100.0

        init(columns: Int = 30, rows: Int = 6, scrollback: Int = 1000, limit: Int = CommandLog.limit) {
            var settings = Settings.standard
            settings.scrollback = scrollback
            terminal = Terminal(columns: columns, rows: rows, settings: settings)
            log = CommandLog(limit: limit)
            terminal.onPrompt = { [unowned self] in log.record($0, in: terminal, at: time) }
        }

        func prompt() { terminal.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}") }

        /// A prompt, the command typed, its output, its end after `seconds`.
        func run(_ command: String, output: String, exit: Int32? = 0, seconds: Double = 1) {
            prompt()
            let encoded = command.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? command
            terminal.write("\(command)\r\n\u{1b}]133;C;cmdline_url=\(encoded)\u{07}")
            terminal.write(output)
            time += seconds
            terminal.write(exit.map { "\u{1b}]133;D;\($0)\u{07}" } ?? "\u{1b}]133;D\u{07}")
        }
    }

    @Test func theOutputEndsOnTheCellBeforeTheEndCursor() {
        let cells = { (start: GridPoint, end: GridPoint, wrapped: Bool) in
            CommandOutput.cells(from: start, to: end, endWrapped: wrapped, columns: 10)
        }
        // "ab\r\n": the cursor is at the start of the next row.
        #expect(
            cells(GridPoint(column: 0, row: 3), GridPoint(column: 0, row: 4), false)
                == SelectionRange(start: GridPoint(column: 0, row: 3), end: GridPoint(column: 9, row: 3)))
        // "ab" with no newline.
        #expect(
            cells(GridPoint(column: 0, row: 3), GridPoint(column: 2, row: 3), false)
                == SelectionRange(start: GridPoint(column: 0, row: 3), end: GridPoint(column: 1, row: 3)))
        // A full row with no newline: the cursor waits on the last cell.
        #expect(
            cells(GridPoint(column: 0, row: 3), GridPoint(column: 9, row: 3), true)
                == SelectionRange(start: GridPoint(column: 0, row: 3), end: GridPoint(column: 9, row: 3)))
        // Nothing printed.
        #expect(cells(GridPoint(column: 0, row: 3), GridPoint(column: 0, row: 3), false) == nil)
        #expect(cells(GridPoint(column: 0, row: 0), GridPoint(column: 0, row: 0), false) == nil)
    }

    @Test func aFinishedCommandGivesItsOutputExitTimeAndFolder() {
        let shell = Shell()
        shell.terminal.write("\u{1b}]7;file:///tmp/work\u{07}")
        shell.run("make test", output: "one\r\ntwo  \r\n", exit: 2, seconds: 3.5)
        shell.prompt()
        #expect(shell.log.count == 1)
        let last = shell.log.command(0, in: shell.terminal)
        #expect(
            last
                == CommandOutput(
                    command: "make test", output: "one\ntwo", exitCode: 2, seconds: 3.5, folder: "/tmp/work"))
        #expect(last?.failed == true)
        #expect(shell.log.command(1, in: shell.terminal) == nil)
        #expect(shell.log.command(-1, in: shell.terminal) == nil)
    }

    @Test func theIndexCountsBackFromTheLastCommand() {
        let shell = Shell()
        shell.run("echo a", output: "a\r\n")
        shell.run("true", output: "")
        shell.run("echo c", output: "c\r\n", exit: nil)
        #expect(shell.log.commands.map(\.command) == ["echo c", "true", "echo a"])
        #expect(shell.log.command(0, in: shell.terminal)?.output == "c")
        #expect(shell.log.command(0, in: shell.terminal)?.exitCode == nil)
        #expect(shell.log.command(1, in: shell.terminal)?.output == "")
        #expect(shell.log.command(2, in: shell.terminal)?.output == "a")
    }

    @Test func aRunningCommandIsNotFinished() {
        let shell = Shell()
        shell.prompt()
        #expect(shell.log.running(at: shell.time) == nil)
        shell.terminal.write("sleep 9\r\n\u{1b}]133;C;cmdline_url=sleep%209\u{07}")
        shell.time += 2
        #expect(shell.log.running(at: shell.time)?.command == "sleep 9")
        #expect(shell.log.running(at: shell.time)?.seconds == 2)
        #expect(shell.log.count == 0)
        // An empty line: D with no C ends nothing.
        shell.terminal.write("\u{1b}]133;D;0\u{07}")
        #expect(shell.log.count == 1)
        shell.terminal.write("\u{1b}]133;D;0\u{07}")
        #expect(shell.log.count == 1)
    }

    @Test func theOutputFollowsItsRowsIntoTheHistory() {
        let shell = Shell(rows: 4)
        shell.run("seq", output: (1...3).map { "line \($0)\r\n" }.joined())
        for number in 1...10 { shell.run("echo \(number)", output: "\(number)\r\n") }
        #expect(shell.terminal.historyRows > 0)
        #expect(shell.log.command(10, in: shell.terminal)?.output == "line 1\nline 2\nline 3")
        #expect(shell.log.command(10, in: shell.terminal)?.complete == true)
    }

    @Test func aWrappedRowIsOneLine() {
        let shell = Shell(columns: 10)
        let long = String(repeating: "x", count: 25)
        shell.run("echo long", output: long + "\r\n")
        #expect(shell.log.command(0, in: shell.terminal)?.output == long)
    }

    @Test func aSecondIntegrationsMarksAreTheSameCommand() {
        let shell = Shell()
        // A prompt theme's own C and D around the integration's.
        shell.prompt()
        shell.terminal.write("make\r\n\u{1b}]133;C\u{07}\u{1b}]133;C;cmdline_url=make\u{07}built\r\n")
        shell.time += 2
        shell.terminal.write("\u{1b}]133;D;0\u{07}\u{1b}]133;D;0\u{07}")
        shell.prompt()
        shell.terminal.write("ls\r\n\u{1b}]133;C;cmdline_url=ls\u{07}\u{1b}]133;C\u{07}a\r\n\u{1b}]133;D;0\u{07}")
        #expect(shell.log.commands.map(\.command) == ["ls", "make"])
        #expect(shell.log.command(1, in: shell.terminal)?.output == "built")
        #expect(shell.log.command(1, in: shell.terminal)?.seconds == 2)
        #expect(shell.log.command(0, in: shell.terminal)?.output == "a")
    }

    @Test func outputThatLeftTheScreenWithNoHistoryIsGone() {
        let shell = Shell(rows: 3, scrollback: 0)
        shell.run("seq", output: "a\r\nb\r\nc\r\nd\r\ne\r\n")
        let partly = shell.log.command(0, in: shell.terminal)
        #expect(partly?.complete == false)
        #expect(partly?.output == "d\ne")
        shell.run("echo f", output: "f\r\n")
        #expect(
            shell.log.command(1, in: shell.terminal)
                == CommandOutput(
                    command: "seq", output: nil, complete: false, exitCode: 0, seconds: 1, folder: nil))
        #expect(shell.log.command(0, in: shell.terminal)?.output == "f")
    }

    @Test func outputThatAFullHistoryDroppedIsGone() {
        let shell = Shell(columns: 20, rows: 4, scrollback: 10)
        shell.run("echo first", output: "first\r\n")
        shell.run("seq", output: (1...6000).map { "\($0)\r\n" }.joined())
        shell.prompt()
        #expect(shell.log.command(1, in: shell.terminal)?.output == nil)
        let last = shell.log.command(0, in: shell.terminal)
        #expect(last?.complete == false)
        #expect(last?.output?.hasSuffix("5999\n6000") == true)
    }

    @Test func persianOutputComesBackInLogicalOrder() {
        let shell = Shell()
        // Logical order: the letters as the program wrote them, first to last.
        let persian = "سلام دنیا"
        shell.run("echo persian", output: "\(persian) 123\r\nabc \(persian)\r\n")
        let output = shell.log.command(0, in: shell.terminal)?.output
        #expect(output == "\(persian) 123\nabc \(persian)")
        #expect(output?.unicodeScalars.first == "س")
    }

    @Test func theLogOutlivesItsTerminal() {
        // A tab frees its terminal before its log, which frees the tracked
        // cells after the terminal is gone: the library allows that.
        var terminal: Terminal? = Terminal(columns: 30, rows: 6, settings: .standard)
        let log = CommandLog()
        terminal?.onPrompt = { [unowned log, unowned terminal = terminal!] in log.record($0, in: terminal, at: 1) }
        terminal?.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}ls\r\n\u{1b}]133;C;cmdline_url=ls\u{07}a\r\n")
        terminal?.write("\u{1b}]133;D;0\u{07}\u{1b}]133;A\u{07}$ ")
        #expect(log.count == 1)
        weak let freed = terminal
        terminal = nil
        #expect(freed == nil)
        #expect(log.commands.map(\.command) == ["ls"])
    }

    @Test func theLogKeepsItsLimit() {
        let shell = Shell(limit: 3)
        for number in 1...5 { shell.run("echo \(number)", output: "\(number)\r\n") }
        #expect(shell.log.count == 3)
        #expect(shell.log.commands.map(\.command) == ["echo 5", "echo 4", "echo 3"])
    }

    @Test func eachPromptRowHasAMark() {
        let shell = Shell(rows: 10)
        shell.run("true", output: "")
        shell.run("false", output: "", exit: 1)
        shell.prompt()
        #expect(
            shell.log.marks(in: shell.terminal) == [
                PromptMark(row: 0, state: .succeeded), PromptMark(row: 1, state: .failed),
                PromptMark(row: 2, state: .current),
            ])
        // A prompt drawn again does not add a mark.
        shell.terminal.write("\r\u{1b}[K")
        shell.prompt()
        #expect(shell.log.marks(in: shell.terminal).count == 3)
        // The alternate screen shows none.
        shell.terminal.write("\u{1b}[?1049h")
        #expect(shell.log.marks(in: shell.terminal).isEmpty)
    }

    @Test func promptsThatLeftAScreenWithNoHistoryHaveNoMark() {
        let shell = Shell(rows: 6, scrollback: 0)
        shell.run("false", output: "", exit: 1)
        shell.run("seq", output: (1...10).map { "\($0)\r\n" }.joined())
        shell.prompt()
        // Both prompts scrolled away; only the current one is on the screen.
        #expect(shell.log.marks(in: shell.terminal) == [PromptMark(row: 5, state: .current)])
        // After a clear, the prompt on the top row is a real one.
        shell.terminal.write("\u{1b}[H\u{1b}[2J")
        shell.prompt()
        #expect(shell.log.marks(in: shell.terminal) == [PromptMark(row: 0, state: .current)])
        // The prompt is drawn again where it is, as zsh does.
        shell.terminal.write("\r\u{1b}[K")
        shell.run("echo a", output: "a\r\n")
        shell.prompt()
        #expect(
            shell.log.marks(in: shell.terminal) == [
                PromptMark(row: 0, state: .succeeded), PromptMark(row: 2, state: .current),
            ])
    }

    @Test func theAlternateScreenHidesTheOutput() {
        let shell = Shell()
        shell.run("ls", output: "a\r\nb\r\nc\r\n")
        shell.prompt()
        shell.terminal.write("less\r\n\u{1b}]133;C;cmdline_url=less\u{07}\u{1b}[?1049hthe pager's text\r\n")
        // The output is on the primary screen, which cannot be read now.
        #expect(shell.log.outputCells(0, in: shell.terminal) == nil)
        #expect(!shell.terminal.selectOutput(0, in: shell.log))
        let hidden = shell.log.command(0, in: shell.terminal)
        #expect(hidden?.command == "ls")
        #expect(hidden?.output == nil)
        let code = { (index: Int) -> Control.Code? in
            if case .failure(let failure) = shell.log.output(index, tab: 1, in: shell.terminal) { return failure.code }
            return nil
        }
        #expect(code(0) == .alternateScreen)
        #expect(code(1) == .noSuchCommand)
        // Back on the primary screen it is there again.
        shell.terminal.write("\u{1b}[?1049l\u{1b}]133;D;0\u{07}")
        #expect(shell.log.command(1, in: shell.terminal)?.output == "a\nb\nc")
        #expect((try? shell.log.output(1, tab: 1, in: shell.terminal).get())?.output == "a\nb\nc")
    }

    @Test func aPromptOfManyLinesHasItsMarkWhereTheCommandIsTyped() {
        let shell = Shell(rows: 10)
        shell.terminal.write("\u{1b}]133;A\u{07}\r\n~/work\r\n\u{1b}]133;P;k=s\u{07}$ \u{1b}]133;B\u{07}")
        #expect(shell.log.marks(in: shell.terminal) == [PromptMark(row: 2, state: .current)])
        shell.terminal.write("ls\r\n\u{1b}]133;C;cmdline_url=ls\u{07}a\r\n\u{1b}]133;D;1\u{07}")
        #expect(shell.log.marks(in: shell.terminal) == [PromptMark(row: 2, state: .failed)])
        #expect(shell.log.command(0, in: shell.terminal)?.output == "a")
    }

    @Test func theOutputIsSelected() {
        let shell = Shell()
        shell.run("echo hola", output: "hola\r\n")
        shell.prompt()
        #expect(shell.terminal.selectOutput(0, in: shell.log))
        #expect(shell.terminal.selectedText == "hola")
        #expect(!shell.terminal.selectOutput(1, in: shell.log))
    }

    @Test func selectAllTakesTheLastOutputThenEverything() {
        let shell = Shell()
        shell.run("echo hola", output: "hola\r\n")
        shell.run("echo adiós", output: "adiós\r\n")
        shell.prompt()
        shell.terminal.selectAll(in: shell.log)
        #expect(shell.terminal.selectedText == "adiós")
        shell.terminal.selectAll(in: shell.log)
        #expect(shell.terminal.selectedText?.hasPrefix("$ echo hola\nhola\n") == true)
        // Another selection gives the output again.
        shell.terminal.clearSelection()
        shell.terminal.selectAll(in: shell.log)
        #expect(shell.terminal.selectedText == "adiós")
    }

    @Test func selectAllTakesEverythingWithNoOutput() {
        let shell = Shell()
        shell.prompt()
        shell.terminal.selectAll(in: shell.log)
        #expect(shell.terminal.selectedText == "$")
        let quiet = Shell()
        quiet.run("true", output: "")
        quiet.prompt()
        quiet.terminal.selectAll(in: quiet.log)
        #expect(quiet.terminal.selectedText == "$ true\n$")
    }

    @Test func selectAllTakesTheWholeAlternateScreen() {
        let shell = Shell()
        shell.run("echo hola", output: "hola\r\n")
        shell.terminal.write("\u{1b}[?1049hthe pager")
        shell.terminal.selectAll(in: shell.log)
        #expect(shell.terminal.selectedText == "the pager")
    }

    @Test func theControlSocketGivesTheOutput() {
        let command = CommandOutput(
            command: "ls", output: "a\nb", exitCode: 0, seconds: 0.123_456_7, folder: "/tmp")
        #expect(
            Control.output(command, index: 0)
                == [
                    "index": 0, "command": "ls", "output": "a\nb", "complete": true, "skipped": 0, "exit": 0,
                    "seconds": .double(0.123),
                    "folder": "/tmp",
                ])
        #expect(
            Control.commands([command], running: ("sleep 9", 2))
                == [
                    "commands": [["index": 0, "command": "ls", "exit": 0, "seconds": .double(0.123), "folder": "/tmp"]],
                    "running": ["command": "sleep 9", "seconds": .double(2)],
                ])
        #expect(Control.commands([], running: nil) == ["commands": [], "running": nil])
    }

    @Test func aLongOutputGivesItsLastLines() {
        let command = CommandOutput(command: "seq", output: "1\n2\n3\n4", exitCode: 0, seconds: 1, folder: nil)
        let tail = command.last(2)
        #expect(tail.output == "3\n4")
        #expect(tail.skipped == 2)
        #expect(Control.output(tail, index: 0)["skipped"] == 2)
        #expect(command.last(4) == command)
        #expect(command.last(nil) == command)
        var gone = command
        gone.output = nil
        #expect(gone.last(1) == gone)
    }

    @Test func theControlSocketParsesOutputAndCommands() throws {
        let last = try Control.parse(#"{"id":1,"method":"output","params":{"tab":2}}"#).get()
        #expect(last.call == .output(tab: 2, index: 0, lines: nil))
        #expect(last.call.tab == 2)
        let earlier = try Control.parse(#"{"id":2,"method":"output","params":{"tab":2,"index":3}}"#).get()
        #expect(earlier.call == .output(tab: 2, index: 3, lines: nil))
        let tail = try Control.parse(#"{"id":2,"method":"output","params":{"tab":2,"lines":50}}"#).get()
        #expect(tail.call == .output(tab: 2, index: 0, lines: 50))
        let commands = try Control.parse(#"{"id":3,"method":"commands","params":{"tab":4}}"#).get()
        #expect(commands.call == .commands(tab: 4))
        for line in [
            #"{"id":4,"method":"output","params":{"tab":2,"index":-1}}"#,
            #"{"id":4,"method":"output","params":{"tab":2,"index":"last"}}"#,
            #"{"id":4,"method":"output","params":{"tab":2,"lines":0}}"#,
            #"{"id":4,"method":"commands"}"#,
        ] {
            guard case .failure(let response) = Control.parse(line) else {
                Issue.record("\(line) was not refused")
                continue
            }
            #expect(response.line.contains(#""code":"bad_request""#))
        }
    }
}

@Suite struct CommandOutputToolTests {
    @Test func theOutputToolGivesTheTextFirst() {
        var server = MCPServer(
            version: "1",
            call: { line throws(ControlClient.Failure) in
                let request = JSON(line: line)!
                #expect(request["method"] == "output")
                #expect(request["params"] == ["tab": 1, "index": 1, "lines": .int(MCPServer.outputLines)])
                let command = CommandOutput(command: "ls", output: "a\nb", exitCode: 1, seconds: 2, folder: "/tmp")
                return Control.Response(id: request["id"]!, result: Control.output(command, index: 1)).line
            }, launch: { nil })
        let answer = server.handle(
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"elabrava_output","arguments":{"tab":1,"index":1}}}"#
        ).first.flatMap(JSON.init(line:))
        let content = answer?["result"]?["content"]?.array ?? []
        #expect(content.first == ["type": "text", "text": "a\nb"])
        let rest = content.last?["text"]?.string.flatMap(JSON.init(line:))
        #expect(rest?["exit"] == 1)
        #expect(rest?["command"] == "ls")
        #expect(rest?["output"] == nil)
    }

    @Test func theOutputToolPassesTheLinesItIsGiven() {
        var server = MCPServer(
            version: "1",
            call: { line throws(ControlClient.Failure) in
                let request = JSON(line: line)!
                #expect(request["params"] == ["tab": 1, "lines": 5])
                let command = CommandOutput(command: "ls", output: "a", exitCode: 0, seconds: 1, folder: nil)
                return Control.Response(id: request["id"]!, result: Control.output(command, index: 0)).line
            }, launch: { nil })
        let answer = server.handle(
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"elabrava_output","arguments":{"tab":1,"lines":5}}}"#
        ).first.flatMap(JSON.init(line:))
        #expect(answer?["result"]?["isError"] == false)
    }
}
