import Foundation
import Testing

@testable import ElabravaCore

/// `[tmux] launch_agent` (`TmuxServer`, `docs/specs/tmux-tabs.md` 18): the
/// agent's plist, its child and the starter of a tab's command. The runs
/// use fake programs in a temporary folder, never tmux or launchctl.
@Suite struct TmuxServerTests {
    /// A temporary folder with executable scripts in it.
    struct Folder {
        let url = FileManager.default.temporaryDirectory.appending(path: "tmux-server-\(UUID().uuidString)")

        init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }

        func path(_ name: String) -> String { url.appending(path: name).path(percentEncoded: false) }

        @discardableResult
        func script(_ name: String, _ body: String) throws -> String {
            let path = path(name)
            try ("#!/bin/sh\n" + body).write(toFile: path, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            return path
        }

        func read(_ name: String) -> String { (try? String(contentsOfFile: path(name), encoding: .utf8)) ?? "" }

        func remove() { try? FileManager.default.removeItem(at: url) }
    }

    /// Runs `text` with `/bin/sh -c` and gives its exit code.
    func shell(_ text: String) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", text]
        process.standardInput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    // MARK: The settings and the plist

    @Test func theKeyIsOnByDefaultAndCanBeTurnedOff() {
        #expect(Settings.standard.tmuxTabs.launchAgent)
        let off = Settings(config: ConfigFile(text: "[tmux]\nlaunch_agent = false\n"))
        #expect(off.refused.isEmpty)
        #expect(!off.tmuxTabs.launchAgent)
        #expect(Settings(config: ConfigFile(text: "[tmux]\nlaunch_agent = 1\n")).refused == ["tmux.launch_agent"])
    }

    @Test func thePlistRunsTheAppsModeAndKeepsTheServerWhenItStops() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Support/LaunchAgents/\(TmuxServer.plistName)")
        let plist = try #require(
            PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        #expect(plist["Label"] as? String == TmuxServer.label)
        #expect(plist["BundleProgram"] as? String == "Contents/MacOS/Elabrava")
        #expect(plist["ProgramArguments"] as? [String] == ["Elabrava", TmuxServer.mode])
        #expect(plist["AbandonProcessGroup"] as? Bool == true)
        #expect(plist["RunAtLoad"] as? Bool == true)
        // launchd waits 10 s between two starts by default: a tab after `kill-server` would wait that long.
        #expect(plist["ThrottleInterval"] as? Int == 1)
        #expect((plist["KeepAlive"] as? [String: Bool])?["SuccessfulExit"] == false)
    }

    // MARK: The agent's child

    @Test func theServersEnvironmentIsATabsOutsideTmux() {
        let environment = TmuxServer.environment(["HOME": "/home/x", "TMUX": "/tmp/s,1,0", "TMUX_PANE": "%1"])
        #expect(environment["TMUX"] == nil)
        #expect(environment["TMUX_PANE"] == nil)
        #expect(environment["COLORTERM"] == "truecolor")
        #expect(environment["TERM_PROGRAM"] == "Elabrava")
        #expect(environment["LANG"] == "en_US.UTF-8")
        #expect(TmuxServer.environment(["LANG": "fa_IR.UTF-8"])["LANG"] == "fa_IR.UTF-8")
    }

    @Test func theLoginShellRunsTmuxInTheForeground() {
        #expect(
            TmuxServer.arguments(shell: "/bin/bash", tmux: "/opt/x y/tmux") == [
                "/bin/bash", "-l", "-c", "exec '/opt/x y/tmux' -D",
            ])
        #expect(TmuxServer.arguments(shell: nil, tmux: "tmux").first == "/bin/zsh")
        #expect(TmuxServer.arguments(shell: "", tmux: "tmux").first == "/bin/zsh")
    }

    @Test func theAgentWaitsForItsChildAndGivesItsExitCode() throws {
        let folder = try Folder()
        defer { folder.remove() }
        let out = folder.path("out")
        // The fake login shell notes its arguments, folder and environment.
        let shell = try folder.script(
            "shell", "printf '%s\\n' \"$@\" > '\(out)'; pwd >> '\(out)'; echo \"$COLORTERM\" >> '\(out)'; exit 3\n")
        let outcome = TmuxServer.run(
            environment: ["SHELL": shell, "HOME": folder.path(""), "TMUX": "x"], tmux: "/fake/tmux", running: { _, _ in false })
        #expect(outcome == .ended(3))
        #expect(outcome.exitCode == 3)
        let lines = folder.read("out").split(separator: "\n").map(String.init)
        #expect(lines.prefix(3) == ["-l", "-c", "exec '/fake/tmux' -D"])
        let real = { (path: String) in (path as NSString).resolvingSymlinksInPath }
        #expect(lines.dropFirst(3).first.map(real) == real(folder.url.path(percentEncoded: false)))
        #expect(lines.last == "truecolor")
    }

    @Test func aServerThatRunsAlreadyIsLeftAlone() {
        var started = false
        let outcome = TmuxServer.run(
            environment: ["SHELL": "/nonexistent"], tmux: "/fake/tmux",
            running: { _, _ in
                started = true
                return true
            })
        #expect(started)
        #expect(outcome == .alreadyRunning)
        #expect(outcome.exitCode == 0)
        #expect(TmuxServer.Outcome.ended(0).exitCode == 0)
    }

    // MARK: The starter of a tab's command

    @Test func theStarterGoesFirstInATabsCommand() {
        let starter = TmuxServer.starter(tmux: "/t/tmux", uid: 501)
        #expect(
            TmuxTabs.command(tmux: "/t/tmux", session: "Main", starter: starter) == starter
                + "exec '/t/tmux' new-session -A -s 'Main'")
        #expect(TmuxTabs.command(tmux: "/t/tmux", session: "Main") == "exec '/t/tmux' new-session -A -s 'Main'")
        #expect(starter.contains("kickstart gui/501/me.parham1995.elabrava.tmux"))
        let layout = TmuxLayouts.Layout(name: "work", path: "/l/work.yaml", session: "work")
        #expect(TmuxLayouts.command(tmux: "/t/tmux", tmuxp: "/t/tmuxp", layout: layout, starter: starter).hasPrefix(starter))
    }

    @Test func aRunningServerNeedsNoAgent() throws {
        let folder = try Folder()
        defer { folder.remove() }
        let tmux = try folder.script("tmux", "exit 0\n")
        let launchctl = try folder.script("launchctl", "echo called >> '\(folder.path("kicked"))'\n")
        let starter = TmuxServer.starter(tmux: tmux, launchctl: launchctl)
        #expect(try shell(starter + "echo attached > '\(folder.path("attached"))'") == 0)
        #expect(folder.read("kicked").isEmpty)
        #expect(folder.read("attached") == "attached\n")
    }

    @Test func noServerStartsTheAgentAndWaitsForItsServer() throws {
        let folder = try Folder()
        defer { folder.remove() }
        let up = folder.path("up")
        // The server answers once launchctl started the agent.
        let tmux = try folder.script("tmux", "test -f '\(up)'\n")
        let launchctl = try folder.script("launchctl", "echo \"$@\" > '\(folder.path("kicked"))'; touch '\(up)'\n")
        let starter = TmuxServer.starter(tmux: tmux, uid: 501, launchctl: launchctl)
        #expect(try shell(starter + "echo attached > '\(folder.path("attached"))'") == 0)
        #expect(folder.read("kicked") == "kickstart gui/501/\(TmuxServer.label)\n")
        #expect(folder.read("attached") == "attached\n")
    }

    @Test func anAgentThatLaunchdDoesNotKnowIsNotWaitedFor() throws {
        let folder = try Folder()
        defer { folder.remove() }
        let tmux = try folder.script("tmux", "exit 1\n")
        let launchctl = try folder.script("launchctl", "exit 113\n")
        let starter = TmuxServer.starter(tmux: tmux, launchctl: launchctl)
        let start = Date()
        #expect(try shell(starter + "echo attached > '\(folder.path("attached"))'") == 0)
        #expect(Date().timeIntervalSince(start) < 2)
        #expect(folder.read("attached") == "attached\n")
    }

    // MARK: The app's own start and the server's parent

    @Test func theAppsOwnStartKicksTheAgentOnlyWithNoServer() throws {
        let folder = try Folder()
        defer { folder.remove() }
        let up = folder.path("up")
        let tmux = try folder.script("tmux", "test -f '\(up)'\n")
        let launchctl = try folder.script("launchctl", "echo \"$@\" >> '\(folder.path("kicked"))'; touch '\(up)'\n")
        TmuxServer.start(tmux: tmux, environment: [:], uid: 501, launchctl: launchctl)
        #expect(folder.read("kicked") == "kickstart gui/501/\(TmuxServer.label)\n")
        // The server answers now: no second kick.
        TmuxServer.start(tmux: tmux, environment: [:], uid: 501, launchctl: launchctl)
        #expect(folder.read("kicked") == "kickstart gui/501/\(TmuxServer.label)\n")
    }

    @Test func theAppsOwnStartDoesNotWaitForAnAgentLaunchdDoesNotKnow() throws {
        let folder = try Folder()
        defer { folder.remove() }
        let tmux = try folder.script("tmux", "exit 1\n")
        let launchctl = try folder.script("launchctl", "exit 113\n")
        let start = Date()
        TmuxServer.start(tmux: tmux, environment: [:], launchctl: launchctl)
        #expect(Date().timeIntervalSince(start) < 2)
    }

    @Test func aServerAClientStartedRunsWithoutTheAgent() throws {
        guard let tmux = TmuxTabs.program(environment: ProcessInfo.processInfo.environment) else { return }
        let name = "elabrava-test-\(getpid())-orphan"
        let environment = TmuxTabs.outside(ProcessInfo.processInfo.environment)
        #expect(TmuxServer.runsWithoutAgent(tmux: tmux, environment: environment, server: name) == nil)
        // A client's server becomes a daemon, whose parent is launchd.
        _ = TmuxTabs.lines(
            tmux: tmux, ["-f", "/dev/null", "new-session", "-d", "-s", "a"], environment: environment, server: name, timeout: 5)
        defer { _ = TmuxTabs.lines(tmux: tmux, ["kill-server"], environment: environment, server: name, timeout: 5) }
        #expect(TmuxServer.runsWithoutAgent(tmux: tmux, environment: environment, server: name) == true)
        // The agent's server is its child.
        #expect(
            TmuxServer.runsWithoutAgent(tmux: tmux, environment: environment, server: name, parent: { _ in getpid() }) == false)
    }

    @Test func aGoneProcessHasNoParent() {
        #expect(TmuxServer.parentPID(getpid()) == getppid())
        #expect(TmuxServer.parentPID(999_999) == nil)
    }
}
