import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// A tmux session's tabs and panes, with tmux's messages made in the test
/// and the commands read back: no tmux, no window on the screen.
@MainActor @Suite struct TmuxControllerTests {
    init() { TerminalFonts.register() }

    private final class Recorder {
        var lines: [String] = []
        var asked: [String] = []
    }

    private func reply(_ number: Int, _ lines: [String] = [], ok: Bool = true, client: Bool = true) -> TmuxMessage {
        .reply(TmuxReply(number: number, client: client, succeeded: ok, lines: lines.map { Data($0.utf8) }))
    }

    private func host(_ terminals: Terminals, _ recorder: Recorder, answer: Bool) -> TmuxHost {
        let host = TmuxHost(
            terminals: terminals, settings: { .standard },
            makeView: { TerminalView(settings: .standard, environment: [:]) })
        host.orderFront = { _ in }
        host.ask = { _, name, reply in
            recorder.asked.append(name)
            reply(answer)
        }
        return host
    }

    /// A controller attached to a session of one window split left and
    /// right, both panes drawn from their captures.
    private func attached(answer: Bool = false, killWait: TimeInterval = 5) -> (TmuxController, Recorder, Terminals) {
        let terminals = Terminals()
        let recorder = Recorder()
        let host = host(terminals, recorder, answer: answer)
        host.killWait = killWait
        let gateway = TerminalView(settings: .standard, environment: [:])
        let controller = host.start(gateway)
        controller.write = { recorder.lines.append($0) }
        // The reply to the attach, which tmux ran itself.
        controller.receive(reply(0, client: false))
        controller.receive(.sessionChanged(id: 0, name: "t"))
        // tmux answers every command in the order it came, as itself would.
        var answered = 0
        while answered < recorder.lines.count {
            let line = recorder.lines[answered]
            answered += 1
            let pane = line.split(separator: "%").dropFirst().first.map { String($0.prefix { $0.isNumber }) } ?? ""
            if line == TmuxCommand.listWindows {
                controller.receive(reply(answered, ["@1 0 1 %2 eb8f,81x24,0,0{40x24,0,0,1,40x24,41,0,2} work"]))
            } else if line.hasPrefix("display-message") {
                controller.receive(reply(answered, ["%\(pane) 2 1 0 1 0 0 0 0 0 0 0 24 0"]))
            } else if line.hasPrefix("capture-pane") {
                controller.receive(reply(answered, [pane == "1" ? "left" : "right", "$ "]))
            } else {
                controller.receive(reply(answered))
            }
        }
        return (controller, recorder, terminals)
    }

    @Test func aWindowIsATabAndItsPanesSitWhereTmuxPutsThem() throws {
        let (controller, recorder, terminals) = attached()
        let window = try #require(controller.windows.first as? TmuxTabWindow)
        #expect(window.title == "work")
        #expect(controller.windows.count == 1)
        let panes = controller.panes(of: 1)
        #expect(panes.count == 2)
        let (left, right) = (panes[0], panes[1])
        #expect(left.terminal.screen().lines.prefix(2) == ["left", "$"])
        #expect(right.terminal.screen().lines.prefix(2) == ["right", "$"])
        #expect(left.columns == 40 && right.columns == 40 && left.rows == 24)
        // One column between them, for the divider.
        #expect(abs(right.frame.minX - left.frame.maxX - left.cell.width) < 0.5)
        #expect(left.frame.minY == right.frame.minY)
        // The control socket reads the active pane.
        #expect(terminals.view(of: window) === right)
        #expect(recorder.lines.contains(TmuxCommand.listWindows))
        window.close()
    }

    @Test func keysInAPaneGoToItsPaneAsHex() throws {
        let (controller, recorder, _) = attached()
        let left = controller.panes(of: 1)[0]
        recorder.lines = []
        left.send("ls\r")
        #expect(recorder.lines == ["send-keys -H -t %1 6c 73 0d"])
        controller.receive(.output(pane: 1, data: Data("\r\nfile\r\n".utf8)))
        #expect(left.terminal.screen().lines.contains("file"))
        controller.windows.first?.close()
    }

    @Test func closingATabAsksThenKillsTheWindowAndTmuxClosesIt() throws {
        let (controller, recorder, _) = attached(answer: true)
        let window = try #require(controller.windows.first)
        recorder.lines = []
        window.performClose(nil)
        #expect(recorder.asked == ["work"])
        #expect(recorder.lines == ["kill-window -t @1"])
        #expect(window.isVisible || controller.windows.count == 1)
        controller.receive(reply(7))
        controller.receive(.windowClose(1))
        #expect(controller.windows.isEmpty)
    }

    @Test func noToTheQuestionKeepsTheWindow() throws {
        let (controller, recorder, _) = attached(answer: false)
        recorder.lines = []
        controller.windows.first?.performClose(nil)
        #expect(recorder.lines.isEmpty)
        #expect(controller.windows.count == 1)
        controller.windows.first?.close()
    }

    @Test func theGatewayDetachesWithEscapeAndItsTabsClose() {
        let (controller, recorder, _) = attached()
        recorder.lines = []
        controller.gatewayInput(Data("x".utf8))
        #expect(recorder.lines.isEmpty)
        controller.gatewayInput(Data([0x1b]))
        #expect(recorder.lines == ["detach-client"])
        controller.receive(.exit(reason: nil))
        controller.ended(cleanly: true)
        #expect(controller.windows.isEmpty)
        // The shell has the pty again: no size and no window choice reach it.
        #expect(recorder.lines == ["detach-client"])
    }

    @Test func aDroppedClientWritesNothingToTheShell() {
        let (controller, recorder, _) = attached()
        let window = controller.windows.first
        recorder.lines = []
        controller.ended(cleanly: false)
        window?.setContentSize(NSSize(width: 400, height: 300))
        controller.input(Data("x".utf8), pane: 1)
        #expect(recorder.lines.isEmpty)
        #expect(controller.windows.isEmpty)
    }

    @Test func aFailedAttachWritesNothingAndSaysSo() {
        let recorder = Recorder()
        let host = host(Terminals(), recorder, answer: false)
        let gateway = TerminalView(settings: .standard, environment: [:])
        let controller = host.start(gateway)
        controller.write = { recorder.lines.append($0) }
        controller.receive(reply(0, ["can't find session: nosuch"], ok: false, client: false))
        controller.receive(.exit(reason: nil))
        controller.ended(cleanly: true)
        #expect(recorder.lines.isEmpty)
        let screen = gateway.terminal.screen().lines
        #expect(screen.contains("tmux: can't find session: nosuch"))
        #expect(screen.contains("tmux did not attach."))
        #expect(!screen.contains("tmux detached."))
    }

    /// A tmux that does not answer the kill (a stalled ssh) cannot keep the tab open.
    @Test func aKilledWindowsTabClosesWhenTmuxDoesNotAnswer() async throws {
        let (controller, _, _) = attached(answer: true, killWait: 0.05)
        try #require(controller.windows.first).performClose(nil)
        #expect(controller.windows.count == 1)
        try await Task.sleep(for: .milliseconds(300))
        #expect(controller.windows.isEmpty)
    }

    @Test func aSplitAddsAPaneAndADividerIsDrawnBetween() throws {
        let (controller, _, _) = attached()
        let three = try #require(TmuxLayout("c0de,81x24,0,0{40x24,0,0,1,40x24,41,0[40x12,41,0,2,40x11,41,13,3]}"))
        controller.receive(.layoutChange(window: 1, layout: three, visible: three, flags: "*"))
        let panes = controller.panes(of: 1)
        #expect(panes.count == 3)
        #expect(panes[1].rows == 12 && panes[2].rows == 11)
        #expect(abs(panes[2].frame.minY - panes[1].frame.maxY - panes[1].cell.height) < 0.5)
        controller.windows.first?.close()
    }
}
