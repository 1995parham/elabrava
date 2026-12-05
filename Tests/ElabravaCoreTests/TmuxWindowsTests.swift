import Darwin
import Foundation
import Testing

@testable import ElabravaCore

/// tmux's windows in the command palette.
@Suite struct TmuxWindowsTests {
    @Test func theLinesOfListWindowsAreWindows() {
        let s = TmuxBindings.separator
        #expect(
            TmuxWindows.parse([
                "Main\(s)0\(s)zsh\(s)/Users/e", "Hatchup IO\(s)2\(s)nvim\(s)", "x\(s)y\(s)z\(s)w", "\(s)1\(s)a\(s)b", "a",
            ])
                == [
                    TmuxWindows.Window(session: "Main", index: 0, name: "zsh", folder: "/Users/e"),
                    TmuxWindows.Window(session: "Hatchup IO", index: 2, name: "nvim", folder: ""),
                ])
    }

    @Test func eachWindowIsALineThatNamesItsSessionAndIndex() {
        let windows = [
            TmuxWindows.Window(session: "Main", index: 2, name: "nvim", folder: "/Users/e/src"),
            TmuxWindows.Window(session: "a:b", index: 10, name: "logs", folder: ""),
        ]
        let items = TmuxWindows.items(windows, home: "/Users/e")
        #expect(items.map(\.title) == ["Main: 2 nvim", "a:b: 10 logs"])
        #expect(items.map(\.detail) == ["~/src", "tmux window"])
        #expect(items.compactMap { TmuxWindows.window($0.id)?.session } == ["Main", "a:b"])
        #expect(items.compactMap { TmuxWindows.window($0.id)?.index } == [2, 10])
        #expect(windows.map(\.target) == ["=Main:2", "=a:b:10"])
        #expect(TmuxWindows.window("tmux-key:f") == nil)
        #expect(TmuxWindows.window("tmux-window:2:") == nil)
        #expect(TmuxWindows.window("tmux-window:x:Main") == nil)
    }

    @Test(.enabled(if: TmuxTabsTests.tmux != nil)) func aRealServerGivesEverySessionsWindows() throws {
        let tmux = try #require(TmuxTabsTests.tmux)
        let server = "elabrava-test-\(getpid())-windows"
        func run(_ arguments: String...) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server, "-f", "/dev/null"] + arguments
            process.environment = TmuxTabs.outside(ProcessInfo.processInfo.environment)
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
        #expect(TmuxWindows.read(tmux: tmux, environment: [:], server: server).isEmpty)
        run("new-session", "-d", "-s", "Main", "-n", "first", "-c", "/tmp", "exec cat")
        defer {
            run("kill-server")
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        run("new-window", "-t", "Main", "-n", "second", "exec cat")
        run("new-session", "-d", "-s", "کار 🌙", "-n", "one", "exec cat")
        let windows = TmuxWindows.read(tmux: tmux, environment: [:], server: server)
        #expect(windows.map { "\($0.session):\($0.index) \($0.name)" } == ["Main:0 first", "Main:1 second", "کار 🌙:0 one"])
        #expect(windows.first?.folder.hasSuffix("/tmp") == true)
    }
}
