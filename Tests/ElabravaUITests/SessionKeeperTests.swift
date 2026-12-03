import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The session's keeper on windows that are never shown, with terminals
/// that run no shell: what it reads into a session and what a closed tab
/// leaves for ⇧⌘T. Opening a session again shows windows, so the real
/// check does that.
@MainActor @Suite struct SessionKeeperTests {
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

    @Test func aWindowIsReadWithItsFolderAndTitle() throws {
        let terminals = terminals()
        let keeper = SessionKeeper(url: nil, terminals: terminals)
        let (_, window, view) = try #require(terminals.open())
        view.terminal.write("\u{1b}]7;file:///tmp\u{07}")
        // The lock of a password prompt does not stay in the session.
        window.title = SecureInput.title("a title", secure: true)
        let session = keeper.capture()
        #expect(session.windows.count == 1)
        #expect(session.windows.first?.tabs == [Session.Tab(folder: "/tmp", title: "a title")])
        #expect(session.windows.first?.selected == 0)
        #expect(session.windows.first?.frame.rect.size == window.frame.size)
        window.close()
    }

    @Test func aClosedTabIsKeptForReopening() throws {
        let terminals = terminals()
        let keeper = SessionKeeper(url: nil, terminals: terminals)
        terminals.onClosing = { [keeper] window, view in keeper.closing(window, view: view) }
        let (_, window, view) = try #require(terminals.open())
        view.terminal.write("\u{1b}]7;file:///tmp\u{07}")
        window.title = SecureInput.title("closed", secure: true)
        window.close()
        #expect(terminals.view(of: window) == nil)
        let entry = try #require(keeper.closed.entries.last)
        #expect(entry.folder == "/tmp")
        #expect(entry.title == "closed")
        #expect(entry.place.frame == window.frame)
    }

    @Test func noFileIsWrittenWithoutAPlace() {
        let keeper = SessionKeeper(url: nil, terminals: terminals())
        keeper.save(restore: true)
        #expect(keeper.restore() == nil)
    }
}
