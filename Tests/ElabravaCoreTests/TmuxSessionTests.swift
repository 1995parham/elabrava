import Foundation
import Testing

@testable import ElabravaCore

/// The session's state machine, with the replies tmux gives in the order
/// it gives them (the lines are from `TmuxRecordings`).
@Suite struct TmuxSessionTests {
    private func reply(_ number: Int, _ lines: [String] = [], ok: Bool = true) -> TmuxMessage {
        .reply(TmuxReply(number: number, succeeded: ok, lines: lines.map { Data($0.utf8) }))
    }

    private let split = TmuxLayout("eb8f,100x30,0,0{50x30,0,0,1,49x30,51,0,2}")!
    private let single = TmuxLayout("a87d,100x30,0,0,0")!
    private var windows: [String] {
        ["@0 0 0 %0 a87d,100x30,0,0,0 bash", "@1 1 1 %2 eb8f,100x30,0,0{50x30,0,0,1,49x30,51,0,2} bash"]
    }

    /// A session attached to the recorded windows, every pane live.
    private func attached() -> TmuxSession {
        var session = TmuxSession()
        _ = session.receive(reply(1))
        _ = session.receive(.sessionChanged(id: 0, name: "t"))
        _ = session.receive(reply(2, windows))
        // tmux answers the three panes' infos, then their screens.
        for pane in [0, 1, 2] { _ = session.receive(reply(3, ["%\(pane) 2 0 0 1 0 0 0 0 0 0 0 30 0"])) }
        for _ in [0, 1, 2] { _ = session.receive(reply(4, ["$ "])) }
        return session
    }

    @Test func attachingListsTheWindowsAndOpensATabForEach() {
        var session = TmuxSession()
        // The reply to the command that started control mode says nothing.
        #expect(session.receive(reply(1)).isEmpty)
        #expect(
            session.receive(.sessionChanged(id: 0, name: "t")) == [.session(name: "t"), .send(TmuxCommand.listWindows)])
        #expect(
            session.receive(reply(2, windows)) == [
                .open(TmuxWindow(id: 0, index: 0, activePane: 0, layout: single, name: "bash"), after: nil),
                .send(TmuxCommand.paneInfo(0)),
                .open(TmuxWindow(id: 1, index: 1, active: true, activePane: 2, layout: split, name: "bash"), after: 0),
                .send(TmuxCommand.paneInfo(1)),
                .send(TmuxCommand.paneInfo(2)),
                .activeWindow(1),
            ])
        #expect(session.ordered.map(\.id) == [0, 1])
        #expect(session.window(of: 2) == 1)
        #expect(session.sessionName == "t")
    }

    @Test func aPaneStartsFromItsCaptureAndDropsTheOutputBeforeIt() {
        var session = TmuxSession()
        _ = session.receive(reply(1))
        _ = session.receive(.sessionChanged(id: 0, name: "t"))
        _ = session.receive(reply(2, [windows[0]]))
        // In the capture already.
        #expect(session.receive(.output(pane: 0, data: Data("early".utf8))).isEmpty)
        // A pane with history asks for it before its screen.
        #expect(
            session.receive(reply(3, ["%0 2 1 0 1 1 0 0 0 0 0 0 2 5"]))
                == [.send(TmuxCommand.history(0)), .send(TmuxCommand.screen(0))])
        #expect(session.receive(.output(pane: 0, data: Data("still in it".utf8))).isEmpty)
        #expect(session.receive(reply(4, ["old"])).isEmpty)
        let info = TmuxPaneInfo(pane: 0, cursorX: 2, cursorY: 1, applicationCursor: true, height: 2, historySize: 5)
        let rows = [Data("$ a".utf8), Data("$ ".utf8)]
        #expect(
            session.receive(reply(5, ["$ a", "$ "])) == [.screen(pane: 0, info.screen(history: [Data("old".utf8)], rows: rows))])
        #expect(session.receive(.output(pane: 0, data: Data("b".utf8))) == [.output(pane: 0, Data("b".utf8))])
        // A pane no window holds gets nothing.
        #expect(session.receive(.output(pane: 9, data: Data("b".utf8))).isEmpty)
    }

    @Test func aPaneWithNoHistoryAsksOnlyForItsScreen() {
        var session = TmuxSession()
        _ = session.receive(reply(1))
        _ = session.receive(.sessionChanged(id: 0, name: "t"))
        _ = session.receive(reply(2, [windows[0]]))
        #expect(session.receive(reply(3, ["%0 2 0 0 1 0 0 0 0 0 0 0 30 0"])) == [.send(TmuxCommand.screen(0))])
    }

    @Test func aFailedCaptureStillGivesThePaneItsCursor() {
        var session = TmuxSession()
        _ = session.receive(reply(1))
        _ = session.receive(.sessionChanged(id: 0, name: "t"))
        _ = session.receive(reply(2, [windows[0]]))
        _ = session.receive(reply(3, ["no such pane"], ok: false))
        #expect(
            session.receive(reply(4, ["no such pane"], ok: false)) == [.screen(pane: 0, TmuxPaneInfo(pane: 0).screen(rows: []))])
    }

    @Test func aWindowFromElsewhereOpensInItsPlace() {
        var session = attached()
        #expect(session.receive(.windowAdd(5)) == [.send(TmuxCommand.listWindows)])
        let listed = [
            windows[0], "@5 1 0 %7 a87d,100x30,0,0,7 new", "@1 2 1 %2 eb8f,100x30,0,0{50x30,0,0,1,49x30,51,0,2} bash",
        ]
        #expect(
            session.receive(reply(9, listed)) == [
                .open(
                    TmuxWindow(id: 5, index: 1, activePane: 7, layout: TmuxLayout("a87d,100x30,0,0,7")!, name: "new"),
                    after: 0),
                .send(TmuxCommand.paneInfo(7)),
                .activeWindow(1),
            ])
        #expect(session.ordered.map(\.id) == [0, 5, 1])
    }

    @Test func renamesClosesAndTheActiveWindow() {
        var session = attached()
        #expect(session.receive(.windowRenamed(1, name: "logs")) == [.rename(window: 1, name: "logs")])
        #expect(session.windows[1]?.name == "logs")
        #expect(session.receive(.windowRenamed(9, name: "elsewhere")).isEmpty)
        #expect(session.receive(.sessionWindowChanged(session: 0, window: 0)) == [.activeWindow(0)])
        #expect(session.receive(.sessionWindowChanged(session: 3, window: 0)).isEmpty)
        #expect(session.receive(.windowPaneChanged(window: 1, pane: 1)) == [.activePane(window: 1, pane: 1)])
        #expect(session.receive(.windowClose(1)) == [.close(window: 1)])
        #expect(session.receive(.output(pane: 2, data: Data("x".utf8))).isEmpty)
        #expect(session.receive(.windowClose(1)).isEmpty)
        // A window of another session closing is not this session's.
        #expect(session.receive(.unlinkedWindowClose(7)).isEmpty)
    }

    @Test func aSplitSyncsTheNewPaneAndAClosedPaneIsGone() {
        var session = attached()
        let three = TmuxLayout("408c,100x30,0,0[100x15,0,0,0,100x14,0,16,4]")!
        #expect(
            session.receive(.layoutChange(window: 0, layout: three, visible: three, flags: "*"))
                == [.layout(window: 0, three), .send(TmuxCommand.paneInfo(4))])
        #expect(session.receive(.output(pane: 4, data: Data("$ ".utf8))).isEmpty)
        #expect(
            session.receive(.layoutChange(window: 0, layout: single, visible: single, flags: "*")) == [.layout(window: 0, single)]
        )
        #expect(session.window(of: 4) == nil)
        // A layout of a window not listed yet waits for the list.
        #expect(session.receive(.layoutChange(window: 8, layout: single, visible: nil, flags: "")).isEmpty)
    }

    @Test func anotherSessionClosesEveryTabAndListsAgain() {
        var session = attached()
        #expect(
            session.receive(.sessionChanged(id: 2, name: "work")) == [
                .close(window: 0), .close(window: 1), .session(name: "work"), .send(TmuxCommand.listWindows),
            ])
        #expect(session.windows.isEmpty)
        #expect(session.receive(.sessionRenamed("job")) == [.session(name: "job")])
    }

    @Test func aPausedPaneContinuesFromANewCapture() {
        var session = attached()
        #expect(session.receive(.pause(pane: 1)) == [.send(TmuxCommand.resume(1)), .send(TmuxCommand.paneInfo(1))])
        #expect(session.receive(.output(pane: 1, data: Data("x".utf8))).isEmpty)
        #expect(session.receive(.pause(pane: 9)).isEmpty)
    }

    @Test func theSizeIsSentOnlyWhenItChanges() {
        var session = TmuxSession()
        #expect(session.resize(columns: 100, rows: 30) == [.send("refresh-client -C 100x30")])
        #expect(session.resize(columns: 100, rows: 30).isEmpty)
        #expect(session.resize(columns: 90, rows: 30) == [.send("refresh-client -C 90x30")])
    }

    @Test func keysAndCommandsGetTheirRepliesInOrder() {
        var session = attached()
        #expect(session.input(Data("ls\r".utf8), pane: 2) == [.send("send-keys -H -t %2 6c 73 0d")])
        #expect(session.command(TmuxCommand.killWindow(1)) == [.send("kill-window -t @1")])
        // The replies of both say nothing, unless one fails.
        #expect(session.receive(reply(20)).isEmpty)
        #expect(session.receive(reply(21, ["can't find window: @1"], ok: false)) == [.error("can't find window: @1")])
        #expect(session.receive(.exit(reason: "detached")) == [.exit(reason: "detached")])
    }

    /// A recorded new session that ends: its tab opens with nothing in it
    /// and the session is left with no window.
    @Test func aRecordedSessionToItsEnd() {
        var stream = TmuxStream()
        var session = TmuxSession()
        var open: Set<Int> = []
        for case .message(let message) in stream.feed(Data(TmuxRecordings.newsess.utf8)) {
            for effect in session.receive(message) {
                switch effect {
                case .open(let window, _): open.insert(window.id)
                case .close(let window): open.remove(window)
                default: break
                }
            }
        }
        #expect(session.sessionName == "fresh")
        #expect(session.windows.isEmpty)
        #expect(open.isEmpty)
    }
}
