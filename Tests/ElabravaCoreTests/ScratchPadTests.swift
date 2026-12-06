import Darwin
import Foundation
import Testing

@testable import ElabravaCore

/// `[quick_terminal] per_project`: the scratch pad's session for the tab in
/// front, the tmux arguments, and a real server whose panel client moves.
@Suite struct ScratchPadTests {
    @Test func theSessionFollowsTheTabsSession() {
        #expect(ScratchPad.session(base: "scratch", front: "hatchup", folder: "/Users/p/x") == "scratch-hatchup")
        #expect(ScratchPad.session(base: " scratch ", front: "Main", folder: nil) == "scratch-Main")
        // A tab that shows a scratch session already keeps it.
        #expect(ScratchPad.session(base: "scratch", front: "scratch", folder: nil) == "scratch")
        #expect(ScratchPad.session(base: "scratch", front: "scratch-hatchup", folder: nil) == "scratch-hatchup")
        #expect(ScratchPad.session(base: "scratch", front: "scratchy", folder: nil) == "scratch-scratchy")
        // An empty front session is no session.
        #expect(ScratchPad.session(base: "scratch", front: " ", folder: "/Users/p/elabrava") == "scratch-elabrava")
    }

    @Test func aTabWithNoTmuxGivesItsFoldersName() {
        #expect(ScratchPad.session(base: "scratch", front: nil, folder: "/Users/p/elabrava") == "scratch-elabrava")
        #expect(ScratchPad.session(base: "scratch", front: nil, folder: "/Users/p/elabrava/") == "scratch-elabrava")
        #expect(ScratchPad.session(base: "scratch", front: nil, folder: "/Users/p/پروژه 🚀") == "scratch-پروژه 🚀")
        // tmux reads `.` and `:` in a target as a window and a pane.
        #expect(ScratchPad.session(base: "scratch", front: nil, folder: "/srv/api.v2:beta") == "scratch-api_v2_beta")
        #expect(ScratchPad.session(base: "scratch", front: "a.b:c", folder: nil) == "scratch-a_b_c")
        // Nothing to name a project by: the plain session.
        #expect(ScratchPad.session(base: "scratch", front: nil, folder: "/") == "scratch")
        #expect(ScratchPad.session(base: "scratch", front: nil, folder: "") == "scratch")
        #expect(ScratchPad.session(base: "scratch", front: nil, folder: nil) == "scratch")
        // No tmux_session, no tmux.
        #expect(ScratchPad.session(base: "", front: "hatchup", folder: "/Users/p/x") == "")
        #expect(ScratchPad.session(base: "  ", front: nil, folder: nil) == "")
    }

    @Test func theArgumentsMakeAndMove() {
        #expect(
            ScratchPad.newArguments(session: "scratch-hatchup", folder: "/Users/p/hatchup")
                == ["new-session", "-d", "-s", "scratch-hatchup", "-c", "/Users/p/hatchup"])
        #expect(ScratchPad.newArguments(session: "scratch", folder: nil) == ["new-session", "-d", "-s", "scratch"])
        #expect(
            ScratchPad.switchArguments(client: "/dev/ttys012", session: "scratch-پروژه")
                == ["switch-client", "-c", "/dev/ttys012", "-t", "=scratch-پروژه"])
        // A last `;` would end tmux's command.
        #expect(ScratchPad.switchArguments(client: "/dev/ttys1", session: "a;").last == "=a\\;")
    }

    @Test func theScratchSessionsGetNoTab() {
        let running = ["Main", "scratch", "scratch-hatchup", "scratch-x", "scratchy", "Work"]
        #expect(
            TmuxTabs.tabSessions(running, quick: "scratch", main: "Main", perProject: true) == ["Main", "scratchy", "Work"])
        // Off, only the panel's own session goes.
        #expect(
            TmuxTabs.tabSessions(running, quick: "scratch", main: "Main")
                == ["Main", "scratch-hatchup", "scratch-x", "scratchy", "Work"])
        // `[tmux] session` keeps its tab, also when it looks like a scratch session.
        #expect(
            TmuxTabs.tabSessions(["scratch-main", "scratch-x"], quick: "scratch", main: "scratch-main", perProject: true)
                == ["scratch-main"])
        #expect(TmuxTabs.tabSessions(running, quick: "", main: "Main", perProject: true) == running)
        #expect(TmuxTabs.tabSessions(["scratch-hatchup"], quick: "scratch", main: "Main", perProject: true).isEmpty)
    }

    @Test func theSettingIsReadAndOffByDefault() {
        #expect(!Settings.standard.quickTerminal.perProject)
        let on = Settings(config: ConfigFile(text: "[quick_terminal]\ntmux_session = \"scratch\"\nper_project = true\n"))
        #expect(on.quickTerminal.perProject)
        #expect(on.quickTerminal.tmuxSession == "scratch")
        #expect(on.refused.isEmpty)
        let broken = Settings(config: ConfigFile(text: "[quick_terminal]\nper_project = \"yes\"\n"))
        #expect(!broken.quickTerminal.perProject)
        #expect(broken.refused == ["quick_terminal.per_project"])
        // The template writes it at its default.
        #expect(Settings(config: ConfigFile(text: ConfigFile.template)).quickTerminal == Settings.quickDefaults)
        #expect(ConfigFile.template.contains("per_project = false"))
    }

    /// A real server: the panel's client on a pty in `Main`, a tab's client
    /// in `hatchup`, whose pane is in a folder of its own.
    @Test(.enabled(if: TmuxTabsTests.tmux != nil)) func aRealPanelClientMovesToTheProjectsSession() throws {
        let tmux = try #require(TmuxTabsTests.tmux)
        let server = "elabrava-test-\(getpid())-scratch"
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "elabrava-scratch-\(getpid())")
        let project = base.appending(path: "hatchup").path
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        // The pane's folder as the kernel gives it: /var is /private/var.
        let real = try #require(
            realpath(project, nil).map { pointer in
                defer { free(pointer) }; return String(cString: pointer)
            })
        var environment = TmuxTabs.outside(ProcessInfo.processInfo.environment)
        environment["SHELL"] = "/bin/sh"
        let fixed = environment
        func run(_ arguments: String...) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server, "-f", "/dev/null"] + arguments
            process.environment = fixed
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
        run("new-session", "-d", "-s", "Main", "-x", "80", "-y", "24", "/bin/sh")
        defer {
            run("kill-server")
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
            try? FileManager.default.removeItem(at: base)
        }
        run("new-session", "-d", "-s", "hatchup", "-c", project, "-x", "80", "-y", "24", "/bin/sh")
        let panel = try Self.attach(tmux: tmux, server: server, session: "Main")
        defer { panel.end() }
        let tab = try Self.attach(tmux: tmux, server: server, session: "hatchup")
        defer { tab.end() }
        func clients() -> [Int32: TmuxTabs.Client] {
            TmuxTabs.clients(tmux: tmux, environment: fixed, server: server) ?? [:]
        }
        let start = Date()
        while clients().count < 2, Date().timeIntervalSince(start) < 10 { usleep(50_000) }
        try #require(clients()[panel.pid]?.session == "Main")
        func prepare(front: Int32?, folder: String?, panel: Int32?) -> String? {
            ScratchPad.prepare(
                base: "scratch", front: front, folder: folder, panel: panel, tmux: tmux, environment: fixed, server: server)
        }
        #expect(prepare(front: tab.pid, folder: nil, panel: panel.pid) == "scratch-hatchup")
        #expect(clients()[panel.pid]?.session == "scratch-hatchup")
        #expect(clients()[tab.pid]?.session == "hatchup")
        let made = TmuxTabs.lines(
            tmux: tmux, ["display-message", "-p", "-t", "=scratch-hatchup:", "#{pane_current_path}"], environment: fixed,
            server: server, timeout: 2)
        #expect(made == [real])
        // The same project again: the session and the client stay.
        #expect(prepare(front: tab.pid, folder: nil, panel: panel.pid) == "scratch-hatchup")
        #expect(clients()[panel.pid]?.session == "scratch-hatchup")
        #expect(TmuxTabs.sessions(tmux: tmux, environment: fixed, server: server) == ["Main", "hatchup", "scratch-hatchup"])
        // A tab with no tmux, and no panel yet: the session is only made, in no folder that is gone.
        #expect(prepare(front: nil, folder: "/nowhere/elabrava", panel: nil) == "scratch-elabrava")
        #expect(
            TmuxTabs.sessions(tmux: tmux, environment: fixed, server: server)
                == ["Main", "hatchup", "scratch-elabrava", "scratch-hatchup"])
        #expect(clients()[panel.pid]?.session == "scratch-hatchup")
    }

    /// A tmux client attached to `session` on a pty of its own.
    private struct Client {
        let pid: Int32
        let master: Int32

        func end() {
            kill(pid, SIGTERM)
            close(master)
            var status: Int32 = 0
            waitpid(pid, &status, 0)
        }
    }

    private static func attach(tmux: String, server: String, session: String) throws -> Client {
        var master: Int32 = -1
        var size = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        let pid = forkpty(&master, nil, nil, &size)
        if pid == 0 {
            // Spelt out: the Swift of the CI runner takes the words for C
            // pointers when `strdup` gets them straight.
            let words: [String] = [tmux, "-L", server, "-f", "/dev/null", "attach", "-t", session]
            let arguments: [UnsafeMutablePointer<CChar>?] = words.map { word in word.withCString { strdup($0) } } + [nil]
            unsetenv("TMUX")
            // tmux attaches only to a terminal that can clear; CI has no TERM.
            setenv("TERM", "xterm-256color", 1)
            execv(tmux, arguments)
            _exit(127)
        }
        try #require(pid > 0)
        return Client(pid: pid, master: master)
    }
}
