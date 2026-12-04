import Foundation
import Testing

@testable import ElabravaCore

/// tmux control mode: the stream, the messages, the layouts and the
/// commands, mostly read from real tmux output (`TmuxRecordings`).
@Suite struct TmuxStreamTests {
    private func events(_ text: String) -> [TmuxStream.Event] {
        var stream = TmuxStream()
        return stream.feed(Data(text.utf8))
    }

    private func messages(_ events: [TmuxStream.Event]) -> [TmuxMessage] {
        events.compactMap { if case .message(let message) = $0 { message } else { nil } }
    }

    @Test func aRecordedAttachStartsReadsAndEnds() {
        let events = events(TmuxRecordings.attach)
        #expect(events.first == .started)
        #expect(events.last == .ended(cleanly: true))
        let messages = messages(events)
        #expect(messages.first == .reply(TmuxReply(number: 322, client: false, succeeded: true, lines: [])))
        #expect(messages[1] == .sessionChanged(id: 0, name: "t"))
        #expect(messages.last == .exit(reason: nil))
        let layout = TmuxLayout("eb8f,100x30,0,0{50x30,0,0,1,49x30,51,0,2}")
        #expect(messages.contains(.layoutChange(window: 1, layout: layout, visible: layout, flags: "*")))
        #expect(messages.contains(.output(pane: 1, data: Data("\r\u{1b}[K$ ".utf8))))
        #expect(messages.contains(.windowAdd(2)))
        #expect(messages.contains(.windowRenamed(2, name: "renamed")))
        #expect(messages.contains(.sessionWindowChanged(session: 0, window: 1)))
        #expect(messages.contains(.windowClose(2)))
        #expect(messages.contains(.windowPaneChanged(window: 0, pane: 4)))
        #expect(messages.contains(.unlinkedWindowAdd(3)))
        #expect(messages.contains(.unlinkedWindowRenamed(3, name: "lonely")))
        #expect(messages.contains(.unlinkedWindowClose(3)))
        #expect(messages.contains(.sessionsChanged))
        // `pause-after` turns `%output` into `%extended-output`.
        #expect(messages.contains(.output(pane: 0, data: Data("ho x\r\n".utf8))))
    }

    @Test func theRepliesCarryTheirLinesAndErrors() {
        let replies = messages(events(TmuxRecordings.attach)).compactMap { if case .reply(let reply) = $0 { reply } else { nil } }
        let windows = replies.first { $0.number == 325 }
        #expect(windows?.client == true)
        #expect(
            windows?.text == [
                "@0 0 0 a87d,100x30,0,0,0 bash", "@1 1 1 eb8f,100x30,0,0{50x30,0,0,1,49x30,51,0,2} bash",
            ])
        let wrong = replies.first { $0.number == 343 }
        #expect(wrong?.succeeded == false)
        #expect(wrong?.text == ["parse error: unknown command: bogus-command"])
        #expect(replies.first { $0.number == 344 }?.text == ["a\\b"])
        // The capture of 30 rows: the screen's lines, empty ones too.
        let capture = replies.first { $0.number == 328 }
        #expect(capture?.lines.count == 30)
        #expect(capture?.text.first?.hasPrefix("$ echo  'a\\b'") == true)
    }

    @Test func theScreenGetsWhatIsBeforeTheStartAndAfterTheEnd() {
        let events = events("$ tmux -CC\r\n" + TmuxRecordings.nosuch + "\r\n$ ")
        #expect(events.first == .terminal(Data("$ tmux -CC\r\n".utf8)))
        #expect(events[1] == .started)
        #expect(
            messages(events) == [
                .reply(TmuxReply(number: 360, client: false, succeeded: false, lines: [Data("can't find session: nosuch".utf8)])),
                .exit(reason: nil),
            ])
        #expect(events.suffix(2) == [.ended(cleanly: true), .terminal(Data("\r\n$ ".utf8))])
    }

    @Test func anyChunkingGivesTheSameMessages() {
        let whole = messages(events(TmuxRecordings.killed))
        var stream = TmuxStream()
        var events: [TmuxStream.Event] = []
        for byte in Data(TmuxRecordings.killed.utf8) { events += stream.feed(Data([byte])) }
        #expect(messages(events) == whole)
        #expect(events.first == .started)
        #expect(events.last == .ended(cleanly: true))
        #expect(!stream.active)
    }

    @Test func aStartSplitBetweenReadsIsFoundAndAnEscapeIsNotLost() {
        var stream = TmuxStream()
        #expect(stream.feed(Data("ab\u{1b}P10".utf8)) == [.terminal(Data("ab".utf8))])
        #expect(
            stream.feed(Data("00p%exit\r\n\u{1b}\\".utf8)) == [.started, .message(.exit(reason: nil)), .ended(cleanly: true)])
        // An escape at the end of a read reaches the screen with the next one.
        #expect(stream.feed(Data("x\u{1b}".utf8)) == [.terminal(Data("x".utf8))])
        #expect(stream.feed(Data("[31m".utf8)) == [.terminal(Data("\u{1b}[31m".utf8))])
    }

    @Test func aClientThatDiesWithNoExitGivesTheScreenBack() {
        let events = events("\u{1b}P1000p%begin 1 2 0\r\n%end 1 2 0\r\n$ ")
        #expect(events.suffix(2) == [.ended(cleanly: false), .terminal(Data("$ ".utf8))])
    }

    @Test func aReplyLineLikeAnEndOfAnotherCommandStaysALine() {
        let events = events("\u{1b}P1000p%begin 1 7 1\r\n%end 1 6 1\r\n%end 1 7 1\r\n")
        #expect(
            messages(events) == [.reply(TmuxReply(number: 7, client: true, succeeded: true, lines: [Data("%end 1 6 1".utf8)]))])
    }

    @Test func outputDecodesTheOctalEscapes() {
        let messages = messages(events(TmuxRecordings.killed))
        let output = messages.compactMap { if case .output(11, let data) = $0 { data } else { nil } }.reduce(Data(), +)
        let text = String(decoding: output, as: UTF8.self)
        // The command line, its escapes split between notifications, and its output.
        #expect(text.hasPrefix("printf '\\330\\263\\331\\204"))
        #expect(text.contains("سلام \u{1b}[31mred\u{1b}[0m\r\n$ "))
        #expect(TmuxStream.unescape(Array("a\\134b\\033[0m\\0".utf8)) == Data("a\\b\u{1b}[0m\\0".utf8))
    }

    @Test func notificationsWithArgumentsAndUnknownOnes() {
        func one(_ line: String) -> TmuxMessage { TmuxStream.notification(Array(line.utf8)) }
        #expect(one("%window-renamed @3 my window") == .windowRenamed(3, name: "my window"))
        #expect(one("%session-renamed new name") == .sessionRenamed("new name"))
        #expect(one("%exit detached (from session t)") == .exit(reason: "detached (from session t)"))
        #expect(one("%pause %4") == .pause(pane: 4))
        #expect(one("%continue %4") == .resume(pane: 4))
        #expect(
            one("%client-session-changed /dev/ttys004 $1 work")
                == .clientSessionChanged(client: "/dev/ttys004", session: 1, name: "work"))
        #expect(one("%extended-output %2 120 future : a : b") == .output(pane: 2, data: Data("a : b".utf8)))
        #expect(one("%message hello there") == .message("hello there"))
        #expect(one("%subscription-changed x $0 @1 1 %2 : v") == .unknown("%subscription-changed x $0 @1 1 %2 : v"))
        #expect(one("%output nonsense") == .unknown("%output nonsense"))
    }
}

@Suite struct TmuxLayoutTests {
    @Test func theClassicFormIsATreeOfCells() {
        #expect(TmuxLayout("a87d,100x30,0,0,0") == TmuxLayout(width: 100, height: 30, x: 0, y: 0, content: .pane(0)))
        let split = TmuxLayout("408c,100x30,0,0[100x15,0,0,0,100x14,0,16,4]")
        #expect(
            split
                == TmuxLayout(
                    width: 100, height: 30, x: 0, y: 0,
                    content: .topBottom([
                        TmuxLayout(width: 100, height: 15, x: 0, y: 0, content: .pane(0)),
                        TmuxLayout(width: 100, height: 14, x: 0, y: 16, content: .pane(4)),
                    ])))
        #expect(split?.dividers == [TmuxLayout.Divider(vertical: false, x: 0, y: 15, length: 100)])
    }

    @Test func theJSONFormGivesTheSameTree() {
        let json =
            #"{"V":2,"L":{"t":"v","w":100,"h":30,"x":0,"y":0,"c":[{"t":"h","w":100,"h":15,"x":0,"y":0,"c":[{"t":"p","w":50,"h":15,"x":0,"y":0,"l":1,"i":0,"I":"%0"},{"t":"p","w":49,"h":15,"x":51,"y":0,"a":true,"i":1,"I":"%6"}]},{"t":"p","w":100,"h":14,"x":0,"y":16,"l":0,"i":2,"I":"%4"}]}}"#
        let classic = TmuxLayout("c0de,100x30,0,0[100x15,0,0{50x15,0,0,0,49x15,51,0,6},100x14,0,16,4]")
        #expect(TmuxLayout(json) != nil)
        #expect(TmuxLayout(json) == classic)
        let layout = TmuxLayout(json)!
        #expect(
            layout.panes == [
                TmuxLayout.Place(pane: 0, x: 0, y: 0, width: 50, height: 15),
                TmuxLayout.Place(pane: 6, x: 51, y: 0, width: 49, height: 15),
                TmuxLayout.Place(pane: 4, x: 0, y: 16, width: 100, height: 14),
            ])
        #expect(
            layout.dividers == [
                TmuxLayout.Divider(vertical: false, x: 0, y: 15, length: 100),
                TmuxLayout.Divider(vertical: true, x: 50, y: 0, length: 15),
            ])
    }

    @Test func textThatIsNoLayoutIsNil() {
        for text in ["", "a87d", "a87d,100x30,0,0", "a87d,100x30,0,0{50x30,0,0,1", "a87d,100x30,0,0,0x", "{\"V\":2}", "{"] {
            #expect(TmuxLayout(text) == nil, "\(text)")
        }
    }
}

@Suite struct TmuxCommandTests {
    @Test func keysGoAsHexInCommandsOfAtMostTheirSize() {
        #expect(TmuxCommand.sendKeys(Data("ls\r".utf8), pane: 3) == ["send-keys -H -t %3 6c 73 0d"])
        #expect(TmuxCommand.sendKeys(Data("س".utf8), pane: 0) == ["send-keys -H -t %0 d8 b3"])
        let long = TmuxCommand.sendKeys(Data(repeating: 0x41, count: TmuxCommand.keysPerCommand + 1), pane: 1)
        #expect(long.count == 2)
        #expect(long[1] == "send-keys -H -t %1 41")
        #expect(TmuxCommand.sendKeys(Data(), pane: 1).isEmpty)
    }

    @Test func theCommandsNameTheirTargetsByID() {
        #expect(TmuxCommand.size(columns: 100, rows: 30) == "refresh-client -C 100x30")
        #expect(TmuxCommand.size(columns: 0, rows: -2) == "refresh-client -C 1x1")
        #expect(TmuxCommand.killWindow(2) == "kill-window -t @2")
        #expect(TmuxCommand.history(5) == "capture-pane -p -e -J -t %5 -S - -E -1")
        #expect(TmuxCommand.screen(5) == "capture-pane -p -e -N -t %5 -S 0")
        #expect(TmuxCommand.paneInfo(5).hasPrefix("display-message -p -t %5 \"#{pane_id} "))
    }

    @Test func aListedWindowKeepsItsWholeName() {
        let window = TmuxWindow(line: "@1 1 1 %2 eb8f,100x30,0,0{50x30,0,0,1,49x30,51,0,2} my editor")
        #expect(window?.id == 1)
        #expect(window?.active == true)
        #expect(window?.activePane == 2)
        #expect(window?.name == "my editor")
        #expect(window?.layout.panes.map(\.pane) == [1, 2])
        #expect(TmuxWindow(line: "@0 0 0 %0 a87d,100x30,0,0,0 ")?.name == "")
        #expect(TmuxWindow(line: "%0 0 0 %0 a87d,100x30,0,0,0 x") == nil)
        #expect(TmuxWindow(line: "@0 0 0 a87d,100x30,0,0,0 x") == nil)
    }

    @Test func aPanesInfoComesBackAsItsModes() {
        let info = TmuxPaneInfo(line: "%7 2 3 1 0 1 1 1 1 0 0 1 10 0")
        #expect(
            info
                == TmuxPaneInfo(
                    pane: 7, cursorX: 2, cursorY: 3, alternate: true, cursorVisible: false, applicationCursor: true,
                    applicationKeypad: true, bracketedPaste: true, mouseStandard: true, mouseSGR: true, height: 10))
        #expect(info?.hasHistory == false)
        // An older tmux leaves a flag it does not know empty.
        let older = TmuxPaneInfo(line: "%7 2 3 0 1 0 0  0 0 0 0 10 120")
        #expect(older?.bracketedPaste == false)
        #expect(older?.hasHistory == true)
        #expect(TmuxPaneInfo(line: "%7 2 3") == nil)
    }

    @Test func aCapturedPaneDrawsTheSameOnANewTerminal() throws {
        // The recorded cursor, history and screen of a 40 by 10 pane.
        var stream = TmuxStream()
        let replies = stream.feed(Data(TmuxRecordings.killed.utf8)).compactMap {
            if case .message(.reply(let reply)) = $0 { reply } else { nil }
        }
        let info = try #require(replies.first { $0.number == 391 }?.text.first.flatMap(TmuxPaneInfo.init(line:)))
        #expect(info == TmuxPaneInfo(pane: 11, cursorX: 2, cursorY: 9, height: 10, historySize: 7))
        let history = try #require(replies.first { $0.number == 392 })
        let rows = try #require(replies.first { $0.number == 393 })
        #expect(rows.lines.count == 10)
        let terminal = Terminal(columns: 40, rows: 10)
        terminal.write(info.screen(history: history.lines, rows: rows.lines))
        let screen = terminal.screen()
        #expect(screen.lines.first == "7")
        #expect(screen.lines[6] == "$ printf '\\330\\263\\331\\204\\330\\247\\331\\2")
        #expect(screen.lines[8] == "سلام red")
        #expect(screen.lines[9] == "$")
        #expect(screen.cursor?.column == 2)
        #expect(screen.cursor?.row == 9)
        #expect(terminal.historyRows == 7)
        // The capture's colours come with it.
        #expect(screen.rows[8][5].foreground != screen.rows[8][0].foreground)
    }

    @Test func aPaneWithNoHistoryOrOnTheAlternateScreenIsNotAskedForOne() {
        #expect(!TmuxPaneInfo(pane: 1, historySize: 0).hasHistory)
        #expect(!TmuxPaneInfo(pane: 1, alternate: true, historySize: 50).hasHistory)
    }

    @Test func anAlternateScreenIsDrawnOnTheAlternateScreen() {
        let info = TmuxPaneInfo(pane: 1, cursorX: 0, cursorY: 0, alternate: true, applicationCursor: true, height: 2)
        let terminal = Terminal(columns: 10, rows: 2)
        terminal.write(info.screen(history: [Data("old".utf8)], rows: [Data("top".utf8), Data("bottom".utf8)]))
        #expect(terminal.screen().lines == ["top", "bottom"])
        terminal.write("\u{1b}[?1049l")
        #expect(terminal.screen().lines.allSatisfy { $0.isEmpty })
    }
}
