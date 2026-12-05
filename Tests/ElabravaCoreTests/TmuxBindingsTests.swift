import Darwin
import Foundation
import Testing

@testable import ElabravaCore

/// tmux's prefix bindings in the command palette.
@Suite struct TmuxBindingsTests {
    @Test func theLinesOfListKeysAreBindings() {
        let s = TmuxBindings.separator
        #expect(
            TmuxBindings.parse([
                "d\(s)Detach the current client\(s)detach-client", "f\(s)\(s)display-popup -E a\(s)b", "x", "\(s)n\(s)c",
            ])
                == [
                    TmuxBindings.Binding(key: "d", note: "Detach the current client", command: "detach-client")
                ])
    }

    @Test func aKeyIsShownWithTheMenusSymbols() {
        #expect(TmuxBindings.shown("C-Space") == "⌃Space")
        #expect(TmuxBindings.shown("M-t") == "⌥t")
        #expect(TmuxBindings.shown("M-V") == "⌥V")
        #expect(TmuxBindings.shown("C-M-Up") == "⌃⌥↑")
        #expect(TmuxBindings.shown("S-Down") == "⇧↓")
        #expect(TmuxBindings.shown("f") == "f")
        #expect(TmuxBindings.shown("-") == "-")
        #expect(TmuxBindings.shown("C--") == "⌃-")
        #expect(TmuxBindings.shown("PPage") == "⇞")
    }

    @Test func eachBindingIsALineThatNamesItsKey() {
        let items = TmuxBindings.items(
            prefix: "C-Space",
            bindings: [
                TmuxBindings.Binding(key: "d", note: "Detach the current client", command: "detach-client"),
                TmuxBindings.Binding(key: "c", note: "", command: "new-window -c /h"),
            ])
        #expect(items.map(\.title) == ["Detach the current client", "new-window -c /h"])
        #expect(items.map(\.shortcut) == ["⌃Space d", "⌃Space c"])
        #expect(items.map(\.detail) == ["tmux", "tmux"])
        #expect(items[0].keywords == ["detach-client", "tmux"])
        #expect(items.map { TmuxBindings.key($0.id) } == ["d", "c"])
        #expect(TmuxBindings.key("menu:x") == nil)
        #expect(TmuxBindings.key("tmux-key:") == nil)
        #expect(
            TmuxBindings.arguments(client: "/dev/ttys001", prefix: "C-Space", key: "f")
                == ["send-keys", "-K", "-c", "/dev/ttys001", "C-Space", "f"])
        #expect(TmuxBindings.arguments(client: "/dev/ttys001", prefix: "C-b", key: ";").last == #"\;"#)
        // tmux ends a command at any argument that ends in `;`, not only at `;`.
        #expect(
            TmuxBindings.arguments(client: "/dev/ttys001", prefix: "M-;", key: "M-;")
                == ["send-keys", "-K", "-c", "/dev/ttys001", #"M-\;"#, #"M-\;"#])
        #expect(TmuxTabs.argument("a;b") == "a;b")
    }

    @Test(.enabled(if: TmuxTabsTests.tmux != nil)) func aRealServerGivesItsPrefixAndBindings() throws {
        let tmux = try #require(TmuxTabsTests.tmux)
        let server = "elabrava-test-\(getpid())-keys"
        #expect(TmuxBindings.read(tmux: tmux, environment: [:], server: server) == nil)
        func run(_ arguments: String...) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server, "-f", "/dev/null"] + arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
        }
        try run("new-session", "-d", "-s", "Main", "exec cat")
        defer {
            try? run("kill-server")
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        try run("bind-key", "-N", "Open a project", "P", "display-message", "project")
        let read = try #require(TmuxBindings.read(tmux: tmux, environment: [:], server: server))
        #expect(read.prefix == "C-b")
        #expect(
            read.bindings.contains(TmuxBindings.Binding(key: "P", note: "Open a project", command: "display-message project")))
        #expect(read.bindings.contains { $0.key == "d" && $0.note == "Detach the current client" })
        // With no LANG, as from the Dock, a name that is not ASCII comes
        // back as it is (tmux -u).
        try run("new-session", "-d", "-s", "کار 🌙", "exec cat")
        #expect(TmuxTabs.sessions(tmux: tmux, environment: [:], server: server)?.contains("کار 🌙") == true)
        // prefix None: prefix2 is the prefix.
        try run("set-option", "-g", "prefix", "None")
        try run("set-option", "-g", "prefix2", "C-Space")
        #expect(TmuxBindings.read(tmux: tmux, environment: [:], server: server)?.prefix == "C-Space")
    }
}
