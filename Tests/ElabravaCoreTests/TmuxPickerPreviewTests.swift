import Foundation
import Testing

@testable import ElabravaCore

/// The preview below ⌘T's list (`docs/specs/tmux-tabs.md`, What each app
/// does, 3): a running session's pane, a layout's windows from its file and
/// a host's entry in ssh's config. tmux is a fake or a private server.
@Suite struct TmuxPickerPreviewTests {
    // MARK: A session

    @Test func aSessionsTargetNamesItExactlyAndItsCurrentWindow() {
        #expect(TmuxPicker.previewTarget(session: "Main") == "=Main:")
        #expect(TmuxPicker.previewTarget(session: "Avee Health") == "=Avee Health:")
        #expect(TmuxPicker.previewTarget(session: "a.b") == "=a.b:")
        // tmux lets a name have a `:`, but no target names it: `=x:1:` is
        // window 1 of `x`.
        #expect(TmuxPicker.previewTarget(session: "x:1") == nil)
        #expect(
            AgentPreview.arguments(target: "=Main:") == ["capture-pane", "-p", "-J", "-S", "-40", "-t", "=Main:"])
        // The agents view's capture of a pane is the same command.
        #expect(AgentPreview.arguments(pane: "%3") == AgentPreview.arguments(target: "%3"))
    }

    @Test func aSessionIsCapturedOnItsServer() throws {
        let bin = try TmuxPickerTests.Folder()
        try bin.write(
            "tmux",
            "#!/bin/sh\n[ \"$*\" = '-u -L picker capture-pane -p -J -S -40 -t =Main:' ] || exit 7\n"
                + "printf '$ make\\n\\n  ok\\n'\n",
            executable: true)
        let tmux = bin.path + "/tmux"
        #expect(TmuxPicker.sessionPreview("Main", tmux: tmux, environment: [:], server: "picker") == ["$ make", "  ok"])
        #expect(TmuxPicker.sessionPreview("work", tmux: tmux, environment: [:], server: "picker") == nil)
        #expect(TmuxPicker.sessionPreview("x:1", tmux: "/nonexistent/tmux", environment: [:], server: "picker") == nil)
    }

    @Test(.enabled(if: TmuxTabsTests.tmux != nil)) func aRealSessionShowsItsCurrentWindowsActivePane() throws {
        let tmux = try #require(TmuxTabsTests.tmux)
        let server = "elabrava-test-\(getpid())-picker"
        func run(_ arguments: [String]) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server, "-f", "/dev/null"] + arguments
            process.environment = TmuxTabs.outside(ProcessInfo.processInfo.environment)
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
        run(["new-session", "-d", "-s", "Main", "-x", "80", "-y", "10", "printf 'behind\\n'; exec cat"])
        defer {
            run(["kill-server"])
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        // The new window becomes Main's current one; Mainly starts with Main.
        run(["new-window", "-t", "Main", "-n", "build", "printf 'first\\nsecond\\n'; exec cat"])
        run(["new-session", "-d", "-s", "Mainly", "printf 'other\\n'; exec cat"])
        let start = Date()
        var lines: [String]?
        repeat {
            usleep(50_000)
            lines = TmuxPicker.sessionPreview("Main", tmux: tmux, environment: [:], server: server)
        } while lines != ["first", "second"] && Date().timeIntervalSince(start) < 10
        #expect(lines == ["first", "second"])
        // `=` takes the name exactly: Mai is no session.
        #expect(TmuxPicker.sessionPreview("Mai", tmux: tmux, environment: [:], server: server) == nil)
    }

    // MARK: A layout

    @Test func aYAMLLayoutGivesItsWindowsAndTheirCommands() {
        let yaml = """
            # the company's layout
            ---
            session_name: "Avee Health" # the company
            start_directory: ~/src/avee
            windows:
            - window_name: editor
              layout: main-vertical
              panes:
                - nvim
                - shell_command:
                    - cd api
                    - cmd: just run
                - blank
                -
            - window_name: 'it''s logs'
              panes: [tail -f log, "htop"]
            - panes:
                - shell_command: |
                    make
                    make test
                - shell_command: git status # a comment
            - window_name: empty
            """
        #expect(
            TmuxPicker.layoutPreview(yaml, json: false) == [
                "editor: nvim · cd api; just run", "it's logs: tail -f log · htop", "window 3: make; make test · git status",
                "empty",
            ])
    }

    @Test func aJSONLayoutGivesItsWindowsToo() {
        let json = #"""
            {"session_name": "Learning", "windows": [
              {"window_name": "api", "panes": ["just run", {"shell_command": ["cd web", "npm start"]}, null]},
              {"window_name": "db"}]}
            """#
        #expect(TmuxPicker.layoutPreview(json, json: true) == ["api: just run · cd web; npm start", "db"])
    }

    @Test func aFileWithNoWindowsToReadGivesItsFirstLines() {
        #expect(
            TmuxPicker.layoutPreview("session_name: x\nwindows: {}\n# a comment\n\n  foo: bar\n", json: false) == [
                "session_name: x", "windows: {}", "foo: bar",
            ])
        #expect(TmuxPicker.layoutPreview("{", json: true) == ["{"])
        #expect(TmuxPicker.layoutPreview("", json: false) == [])
        // At most twelve lines.
        let many = "windows:\n" + (1...20).map { "  - window_name: w\($0)\n" }.joined()
        #expect(TmuxPicker.layoutPreview(many, json: false) == (1...12).map { "w\($0)" })
    }

    @Test func aLayoutsFileIsReadByItsPath() throws {
        let folder = try TmuxPickerTests.Folder()
        try folder.write("main.yaml", "windows:\n  - window_name: shell\n")
        try folder.write("main.json", #"{"windows": [{"window_name": "web"}]}"#)
        #expect(TmuxPicker.layoutPreview(path: folder.path + "/main.yaml") == ["shell"])
        #expect(TmuxPicker.layoutPreview(path: folder.path + "/main.json") == ["web"])
        #expect(TmuxPicker.layoutPreview(path: folder.path + "/gone.yaml") == nil)
    }

    // MARK: A host

    @Test func aHostsEntryLinesComeFromSSHsConfigWithItsIncludes() throws {
        let home = try TmuxPickerTests.Folder()
        try home.write(
            ".ssh/config",
            """
            Include conf.d/*.cfg
            Host *
                ServerAliveInterval 60
            Host death-star.home death-star
                HostName 192.168.78.4
                User=deploy   # keyword=value
                # a comment
                Port 2222
            Match host other
                User nobody
            Host blackbox
                Include extra.cfg
                User root
            Host *.lan
                User lan

            """)
        try home.write(".ssh/conf.d/a.cfg", "Host death-star\n  ProxyJump bastion\n")
        try home.write(".ssh/extra.cfg", "IdentityFile ~/.ssh/blackbox\nHost x\n  User x\n")
        #expect(
            TmuxPicker.hostPreview("death-star.home", home: home.path) == [
                "HostName 192.168.78.4", "User deploy", "Port 2222",
            ])
        #expect(
            TmuxPicker.hostPreview("death-star", home: home.path) == [
                "ProxyJump bastion", "HostName 192.168.78.4", "User deploy", "Port 2222",
            ])
        // The included file's lines before its own Host belong to the entry,
        // and the entry goes on after the include.
        #expect(TmuxPicker.hostPreview("blackbox", home: home.path) == ["IdentityFile ~/.ssh/blackbox", "User root"])
        // A pattern's entry is not the host's; a host with no entry has none.
        #expect(TmuxPicker.hostPreview("a.lan", home: home.path) == [])
        #expect(TmuxPicker.hostPreview("unknown", home: home.path) == [])
        #expect(TmuxPicker.hostPreview("death-star", home: home.path + "/none") == [])
    }
}
