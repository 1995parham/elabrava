import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The control socket's `status` with a tmux pane and `session`: the app
/// delegate asks tmux off the main thread, so their answers come later,
/// when it gives the tab back. Windows that are never shown, terminals
/// that run no shell, and no tmux: the test gives the tab back itself.
@MainActor @Suite struct TerminalsTmuxAnswersTests {
    init() { TerminalFonts.register() }

    private func terminals() -> Terminals {
        let terminals = Terminals()
        terminals.makeWindow = { _, _, _ in
            let view = TerminalView(settings: .standard, environment: [:])
            let window = TerminalWindow(
                contentRect: NSRect(x: 40, y: 60, width: 500, height: 300), styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: true)
            window.contentView = view
            return (window, view)
        }
        return terminals
    }

    @Test func aPanesStatusIsAnsweredWhenTmuxHasNamedTheTab() throws {
        let terminals = terminals()
        let (tab, window, _) = try #require(terminals.open())
        defer { window.close() }
        var asked: [(pane: String, then: @MainActor (Int?) -> Void)] = []
        terminals.tabOfPane = { asked.append(($0, $1)) }
        var answers: [Control.Response] = []
        let request = try Control.parse(#"{"id":1,"method":"status","params":{"pane":"%3","state":"blocked"}}"#).get()
        terminals.handle(request) { answers.append($0) }
        // Nothing yet: tmux has not answered.
        #expect(answers.isEmpty)
        #expect(asked.map(\.pane) == ["%3"])
        asked[0].then(tab)
        #expect(answers.count == 1)
        #expect(try answers[0].outcome.get()["id"] == .int(tab))

        // No tab shows the pane's session.
        terminals.handle(request) { answers.append($0) }
        asked[1].then(nil)
        #expect(answers.count == 2)
        #expect(throws: (any Error).self) { try answers[1].outcome.get() }
    }

    @Test func aSessionIsAnsweredWhenItsTabShows() throws {
        let terminals = terminals()
        let (tab, window, _) = try #require(terminals.open())
        defer { window.close() }
        var asked: [@MainActor (Result<(tab: Int, opened: Bool), Control.Failure>) -> Void] = []
        terminals.onSession = { _, then in asked.append(then) }
        var answers: [Control.Response] = []
        let request = try Control.parse(#"{"id":1,"method":"session","params":{"name":"Main"}}"#).get()
        terminals.handle(request) { answers.append($0) }
        #expect(answers.isEmpty)
        asked[0](.success((tab, false)))
        #expect(answers.count == 1)
        let result = try answers[0].outcome.get()
        #expect(result["opened"] == false)
        #expect(result["tab"]?["id"] == .int(tab))
    }
}
