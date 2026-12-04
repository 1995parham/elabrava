import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// A tab whose shell is on a server (OSC 7 with another host), with windows
/// that are never shown and terminals that run no shell: `list` names the
/// host, and nothing that opens a local shell takes the server's folder.
@MainActor @Suite struct TerminalsRemoteFolderTests {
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

    private func list(_ terminals: Terminals) throws -> JSON {
        var answer: Control.Response?
        let request = try Control.parse(#"{"id":1,"method":"list"}"#).get()
        terminals.handle(request) { answer = $0 }
        let result = try #require(answer.map(\.outcome))
        return try #require(try result.get()["tabs"]?.array?.first)
    }

    @Test func aFolderOnAServerIsShownWithItsHostAndOpensNothingHere() throws {
        let terminals = terminals()
        let keeper = SessionKeeper(url: nil, terminals: terminals)
        let (_, window, view) = try #require(terminals.open())
        defer { window.close() }
        // /tmp is a folder on this Mac too: it must not be taken for one.
        view.terminal.write("\u{1b}]7;file://web1/tmp\u{07}")
        window.title = "web1: mysql"
        let tab = try list(terminals)
        #expect(tab["folder"] == "web1:/tmp")
        #expect(tab["host"] == "web1")
        #expect(terminals.folder(of: window) == nil)
        #expect(keeper.capture().windows.first?.tabs.first?.folder == nil)
        #expect(keeper.capture().windows.first?.tabs.first?.title == "")

        // Back on this Mac (ssh ended): the folder is local again.
        view.terminal.write("\u{1b}]7;file://localhost/tmp\u{07}")
        #expect(try list(terminals)["folder"] == "/tmp")
        #expect(try list(terminals)["host"] == .null)
        #expect(terminals.folder(of: window) == "/tmp")
    }
}
