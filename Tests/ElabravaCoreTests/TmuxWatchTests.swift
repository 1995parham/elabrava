import Darwin
import Foundation
import Testing

@testable import ElabravaCore

/// `[tmux] follow` and `[tmux] notify`: what changed on the server.
@Suite struct TmuxWatchTests {
    private typealias Window = TmuxWatch.Window

    @Test func theLinesOfListWindowsAreWindows() {
        let s = TmuxBindings.separator
        #expect(
            TmuxWatch.parse([
                "Main\(s)0\(s)zsh\(s)1\(s)0\(s)0\(s)0", "کار 🌙\(s)2\(s)nvim\(s)0\(s)1\(s)1\(s)0",
                "x\(s)y\(s)z\(s)0\(s)0\(s)0\(s)0",
                "a\(s)1",
            ])
                == [
                    Window(session: "Main", index: 0, name: "zsh", attached: true),
                    Window(session: "کار 🌙", index: 2, name: "nvim", attached: false, alerts: [.bell, .activity]),
                ])
    }

    @Test func theFirstLookOnlyLearns() {
        var state = TmuxWatch.State()
        let changes = state.look([
            Window(session: "Main", index: 0, name: "zsh", attached: true),
            Window(session: "Old", index: 1, name: "logs", attached: false, alerts: [.bell]),
        ])
        #expect(changes == TmuxWatch.Changes())
    }

    @Test func aNewSessionThatNoClientShowsGetsATabAtTheNextLook() {
        var state = TmuxWatch.State()
        let main = Window(session: "Main", index: 0, name: "zsh", attached: true)
        _ = state.look([main])
        let made = [main, Window(session: "build", index: 0, name: "make", attached: false)]
        #expect(state.look(made).sessions.isEmpty)
        #expect(state.look(made).sessions == ["build"])
        // Once only.
        #expect(state.look(made).sessions.isEmpty)
    }

    @Test func aSessionThatAClientShowsGetsNoTab() {
        var state = TmuxWatch.State()
        let main = Window(session: "Main", index: 0, name: "zsh", attached: true)
        _ = state.look([main])
        // ⌘T's tab attaches a moment after the session is made.
        #expect(state.look([main, Window(session: "work", index: 0, name: "zsh", attached: false)]).sessions.isEmpty)
        #expect(state.look([main, Window(session: "work", index: 0, name: "zsh", attached: true)]).sessions.isEmpty)
        // Its tab closed: the session stays without a tab.
        #expect(state.look([main, Window(session: "work", index: 0, name: "zsh", attached: false)]).sessions.isEmpty)
        // Made in a client at once.
        #expect(state.look([main, Window(session: "new", index: 0, name: "zsh", attached: true)]).sessions.isEmpty)
        // One that ends before the next look gets none.
        _ = state.look([main, Window(session: "gone", index: 0, name: "zsh", attached: false)])
        #expect(state.look([main]).sessions.isEmpty)
    }

    @Test func aFlagThatComesOnIsAnAlertOnce() {
        var state = TmuxWatch.State()
        let quiet = Window(session: "Main", index: 2, name: "nvim", attached: true)
        var rang = quiet
        rang.alerts = [.bell]
        _ = state.look([quiet])
        let changes = state.look([rang])
        #expect(changes.alerts.map(\.window.title) == ["Main: 2 nvim"])
        #expect(changes.alerts.map(\.alert) == [.bell])
        #expect(state.look([rang]).alerts.isEmpty)
        var more = rang
        more.alerts = [.bell, .silence]
        #expect(state.look([more]).alerts.map(\.alert) == [.silence])
        // Shown, then again.
        _ = state.look([quiet])
        #expect(state.look([rang]).alerts.map(\.alert) == [.bell])
    }

    @Test(.enabled(if: TmuxTabsTests.tmux != nil)) func aRealServerGivesTheSessionsAndTheBell() throws {
        let tmux = try #require(TmuxTabsTests.tmux)
        let server = "elabrava-test-\(getpid())-watch"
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
        #expect(TmuxWatch.read(tmux: tmux, environment: [:], server: server).isEmpty)
        run("new-session", "-d", "-s", "Main", "-n", "first", "exec cat")
        defer {
            run("kill-server")
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        var state = TmuxWatch.State()
        #expect(state.look(TmuxWatch.read(tmux: tmux, environment: [:], server: server)) == TmuxWatch.Changes())
        // A window behind the current one rings.
        run("new-window", "-d", "-t", "Main", "-n", "ring", "printf '\\a'; exec cat")
        let start = Date()
        var windows: [Window] = []
        repeat {
            usleep(50_000)
            windows = TmuxWatch.read(tmux: tmux, environment: [:], server: server)
        } while !windows.contains(where: { $0.alerts.contains(.bell) }) && Date().timeIntervalSince(start) < 10
        #expect(windows.map(\.title) == ["Main: 0 first", "Main: 1 ring"])
        #expect(windows.allSatisfy { !$0.attached })
        #expect(state.look(windows).alerts.map { "\($0.window.title) \($0.alert)" } == ["Main: 1 ring bell"])
    }
}
