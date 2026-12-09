import Foundation
import Testing

@testable import ElabravaCore

/// ⌘T's list with `[tmux] tabs`: tmuxp's layouts, ssh's hosts, the lines
/// and their ranking, and the commands, run in `/bin/sh` with fake
/// programs that write down what they get.
@Suite struct TmuxPickerTests {
    /// A new empty folder, removed by `done`.
    final class Folder {
        let path: String

        init() throws {
            path =
                FileManager.default.temporaryDirectory
                .appendingPathComponent("elabrava-picker-\(UUID().uuidString)").path
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        }

        func write(_ name: String, _ text: String, executable: Bool = false) throws {
            let file = (path as NSString).appendingPathComponent(name)
            try FileManager.default.createDirectory(
                atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: file, atomically: true, encoding: .utf8)
            if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file) }
        }

        func read(_ name: String) -> String {
            (try? String(contentsOfFile: (path as NSString).appendingPathComponent(name), encoding: .utf8)) ?? ""
        }

        deinit { try? FileManager.default.removeItem(atPath: path) }
    }

    /// Runs `command` with `/bin/sh -c`, as a tab's shell does, with
    /// `folder` first in `PATH`; its output.
    func run(_ command: String, in folder: Folder, environment: [String: String] = [:]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = ["PATH": "\(folder.path):/usr/bin:/bin", "HOME": folder.path].merging(environment) { $1 }
        let output = Pipe()
        process.standardOutput = output
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: tmuxp

    @Test func tmuxpsFolderIsTheFirstThatExists() {
        let there: Set = ["/c/tmuxp", "/h/.tmuxp", "/x/tmuxp"]
        let exists = { there.contains($0) }
        #expect(TmuxLayouts.folder(environment: ["TMUXP_CONFIGDIR": "/x/tmuxp"], home: "/h", exists: exists) == "/x/tmuxp")
        #expect(TmuxLayouts.folder(environment: ["XDG_CONFIG_HOME": "/c"], home: "/h", exists: exists) == "/c/tmuxp")
        // No XDG_CONFIG_HOME is ~/.config, which is not there here.
        #expect(TmuxLayouts.folder(environment: [:], home: "/h", exists: exists) == "/h/.tmuxp")
        #expect(TmuxLayouts.folder(environment: [:], home: "/none", exists: exists) == nil)
    }

    @Test func aLayoutsSessionIsItsTopLevelSessionName() {
        #expect(TmuxLayouts.yamlSession("---\nsession_name: Main\nwindows:\n  - session_name: no\n") == "Main")
        #expect(TmuxLayouts.yamlSession("session_name: \"Hatchup IO\" # the company\n") == "Hatchup IO")
        #expect(TmuxLayouts.yamlSession("session_name: 'it''s'\n") == "it's")
        #expect(TmuxLayouts.yamlSession("session_name: \"open\n") == nil)
        #expect(TmuxLayouts.yamlSession("session_name: Raha Cloud # work\n") == "Raha Cloud")
        #expect(TmuxLayouts.yamlSession("session_names: x\n") == nil)
        // tmuxp expands a $; the name is then not known before it loads.
        #expect(TmuxLayouts.yamlSession("session_name: ${USER}\n") == nil)
        #expect(TmuxLayouts.yamlSession("windows: []\n") == nil)
        #expect(TmuxLayouts.jsonSession(#"{"session_name": "Learning", "windows": []}"#) == "Learning")
        #expect(TmuxLayouts.jsonSession("[]") == nil)
    }

    @Test func theLayoutsAreTheFilesOfTmuxpsFolderByName() throws {
        let home = try Folder()
        try home.write(".config/tmuxp/main.yaml", "session_name: Main\n")
        try home.write(".config/tmuxp/avee.yml", "session_name: Avee Health\n")
        try home.write(".config/tmuxp/learning.json", #"{"session_name": "Learning"}"#)
        try home.write(".config/tmuxp/notes.txt", "session_name: no\n")
        try home.write(".config/tmuxp/.hidden.yaml", "session_name: no\n")
        let folder = "\(home.path)/.config/tmuxp"
        #expect(
            TmuxLayouts.find(environment: [:], home: home.path) == [
                TmuxLayouts.Layout(name: "avee", path: "\(folder)/avee.yml", session: "Avee Health"),
                TmuxLayouts.Layout(name: "learning", path: "\(folder)/learning.json", session: "Learning"),
                TmuxLayouts.Layout(name: "main", path: "\(folder)/main.yaml", session: "Main"),
            ])
        #expect(TmuxLayouts.find(environment: [:], home: "\(home.path)/none").isEmpty)
    }

    @Test func thisMacsLayoutIsNamedAfterItsHost() throws {
        let home = try Folder()
        try home.write(".config/tmuxp/main.yaml", "session_name: Main\n")
        try home.write(".config/tmuxp/hosts/nobinobi.yaml", "session_name: Main\n")
        try home.write(".config/tmuxp/hosts/_default.yaml", "session_name: Main\n")
        try home.write(".config/tmuxp/ellie.yaml", "session_name: Ellie\n")
        let folder = "\(home.path)/.config/tmuxp"
        let main = TmuxLayouts.Layout(name: "main", path: "\(folder)/main.yaml", session: "Main")
        let ellie = TmuxLayouts.Layout(name: "ellie", path: "\(folder)/ellie.yaml", session: "Ellie")
        // In hosts/: added to the list, the case of the name ignored.
        var nobinobi = TmuxLayouts.Layout(name: "nobinobi", path: "\(folder)/hosts/nobinobi.yaml", session: "Main")
        nobinobi.forHost = true
        #expect(TmuxLayouts.find(environment: [:], home: home.path, host: "NobiNobi") == [ellie, main, nobinobi])
        // In the folder itself: marked.
        var ellieHere = ellie
        ellieHere.forHost = true
        #expect(TmuxLayouts.find(environment: [:], home: home.path, host: "ellie") == [ellieHere, main])
        // No file for the host, or no host: nothing is marked.
        #expect(TmuxLayouts.find(environment: [:], home: home.path, host: "millennium-falcon") == [ellie, main])
        #expect(TmuxLayouts.find(environment: [:], home: home.path, host: "") == [ellie, main])
        // A layout of the folder that links to the host's file shows once, marked.
        try FileManager.default.removeItem(atPath: "\(folder)/main.yaml")
        try FileManager.default.createSymbolicLink(atPath: "\(folder)/main.yaml", withDestinationPath: "hosts/nobinobi.yaml")
        var linked = main
        linked.forHost = true
        #expect(TmuxLayouts.find(environment: [:], home: home.path, host: "nobinobi") == [ellie, linked])
    }

    @Test func theShortHostNameEndsAtTheFirstDot() {
        #expect(TmuxLayouts.shortName("millennium-falcon.local") == "millennium-falcon")
        #expect(TmuxLayouts.shortName("nobinobi") == "nobinobi")
        #expect(!TmuxLayouts.hostName().contains("."))
    }

    @Test func aLayoutLoadsOnlyWhenItsSessionDoesNotRunThenAttaches() throws {
        let bin = try Folder()
        // has-session fails while the file `running` is not there.
        try bin.write(
            "tmux", "#!/bin/sh\necho \"tmux $*\" >> \"$0.log\"\n[ \"$1\" != has-session ] || [ -e \"$0.running\" ]\n",
            executable: true)
        try bin.write("tmuxp", "#!/bin/sh\necho \"tmuxp $*\" >> \"$0.log\"\n", executable: true)
        let layout = TmuxLayouts.Layout(name: "avee", path: "/l/it's.yaml", session: "Avee Health")
        let command = TmuxLayouts.command(tmux: "\(bin.path)/tmux", tmuxp: "\(bin.path)/tmuxp", layout: layout)
        _ = try run(command, in: bin)
        #expect(bin.read("tmux.log") == "tmux has-session -t =Avee Health\ntmux new-session -A -s Avee Health\n")
        #expect(bin.read("tmuxp.log") == "tmuxp load -y -d /l/it's.yaml\n")

        try bin.write("tmux.running", "")
        try bin.write("tmux.log", "")
        try bin.write("tmuxp.log", "")
        _ = try run(command, in: bin)
        #expect(bin.read("tmux.log") == "tmux has-session -t =Avee Health\ntmux new-session -A -s Avee Health\n")
        #expect(bin.read("tmuxp.log").isEmpty)

        // A name tmuxp expands: tmuxp loads and attaches itself.
        let unnamed = TmuxLayouts.Layout(name: "me", path: "/l/me.yaml", session: nil)
        #expect(TmuxLayouts.command(tmux: "/t", tmuxp: "/p", layout: unnamed) == "exec '/p' load -y '/l/me.yaml'")
    }

    // MARK: ssh

    @Test func theHostsAreTheNamesOfHostLinesWithTheirIncludes() throws {
        let home = try Folder()
        try home.write(
            ".ssh/config",
            """
            # the person's
            Include ./work.cfg
            Include conf.d/*.cfg
            Host *
                ServerAliveInterval 60
            host=death-star.home death-star 192.168.78.4
            Host = blackbox
            Host *.lan 192.168.80.* !bad
            Host "with space" # a comment
            Host death-star

            """)
        try home.write(".ssh/work.cfg", "Host server-1.hatchup.io\n  User root\nHOST server-2.hatchup.io\n")
        try home.write(".ssh/conf.d/b.cfg", "Host b\n")
        try home.write(".ssh/conf.d/a.cfg", "Host a\nInclude ~/.ssh/config\n")
        #expect(
            SSHHosts.read(home: home.path) == [
                SSHHosts.Host(name: "server-1.hatchup.io"),
                SSHHosts.Host(name: "server-2.hatchup.io"),
                SSHHosts.Host(name: "a"),
                // a.cfg includes the config again; the second time adds no
                // name, and the chain stops at ssh's depth.
                SSHHosts.Host(name: "b"),
                SSHHosts.Host(name: "death-star.home", aliases: ["death-star", "192.168.78.4"]),
                SSHHosts.Host(name: "blackbox"),
                SSHHosts.Host(name: "with space"),
            ])
        #expect(SSHHosts.read(home: "\(home.path)/none").isEmpty)
    }

    @Test func anSSHTabRunsTmuxOnTheHostAsItsLoginShellFindsIt() throws {
        let bin = try Folder()
        // The fake ssh writes its TERM and its arguments, then runs the
        // remote command as sshd would, with the person's shell.
        try bin.write(
            "ssh", "#!/bin/sh\necho \"TERM=$TERM\"\nfor a; do echo \"[$a]\"; last=$a; done\nexec /bin/sh -c \"$last\"\n",
            executable: true)
        try bin.write("tmux", "#!/bin/sh\necho \"tmux $*\"\n", executable: true)
        // The host's shell, as a fake: a real login shell runs macOS's
        // path_helper, which could find the real tmux and its server.
        try bin.write("shell", "#!/bin/sh\n[ \"$1\" = -lc ] || exit 9\nexec /bin/sh -c \"$2\"\n", executable: true)
        let command = SSHHosts.command(host: "death-star.home", session: "it's Main")
        let output = try run(command, in: bin, environment: ["TERM": "xterm-elabrava", "SHELL": "\(bin.path)/shell"])
        let lines = output.split(separator: "\n").map(String.init)
        #expect(Array(lines.prefix(4)) == ["TERM=xterm-256color", "[-t]", "[--]", "[death-star.home]"])
        #expect(lines.last == "tmux new-session -A -s it's Main")
        // With a ControlPath the tab's ssh is the master of a shared
        // connection, so the app can run tmux on the host.
        let shared = SSHHosts.command(host: "death-star.home", session: "Main", controlPath: "/s/ssh/%C")
        let sharedLines = try run(shared, in: bin, environment: ["SHELL": "\(bin.path)/shell"])
            .split(separator: "\n").map(String.init)
        #expect(sharedLines.last == "tmux new-session -A -s Main")
        #expect(
            Array(sharedLines.prefix(10)) == [
                "TERM=xterm-256color", "[-o]", "[ControlMaster=auto]", "[-o]", "[ControlPath=/s/ssh/%C]", "[-o]",
                "[ControlPersist=no]", "[-t]", "[--]", "[death-star.home]",
            ])
    }

    // MARK: The control socket

    @Test func sessionNamesOneSessionLayoutOrHost() throws {
        func call(_ params: String) -> Control.Call? {
            try? Control.parse(#"{"id":1,"method":"session","params":\#(params)}"#).get().call
        }
        #expect(call(#"{"name":"Main"}"#) == .session(.name("Main")))
        #expect(call(#"{"layout":"avee"}"#) == .session(.layout("avee")))
        #expect(call(#"{"host":"death-star.home"}"#) == .session(.host("death-star.home")))
        #expect(call(#"{}"#) == nil)
        #expect(call(#"{"name":"Main","host":"h"}"#) == nil)
        #expect(call(#"{"name":"  "}"#) == nil)
        #expect(call(#"{"name":1}"#) == nil)
        // It names no tab, so a shell in a tab does not give its own.
        let line = try ControlCommand.request(["session", "name=Main"], environment: ["ELABRAVA_TAB": "3"]).get()
        #expect(JSON(line: line)?["params"] == ["name": "Main"])
    }

    @Test func eachClientShowsASession() {
        #expect(
            TmuxTabs.clients([
                "4242 /dev/ttys001 /dev/ttys005 Main", "77 /dev/ttys002 /dev/ttys006 Hatchup  IO",
                "78 /dev/ttys007  Main", "x /dev/ttys3 /dev/ttys4 Main", "9 /dev/ttys4 /dev/ttys5", "10 /dev/ttys4 /dev/ttys5 ",
            ])
                == [
                    4242: TmuxTabs.Client(name: "/dev/ttys001", session: "Main", paneTTY: "/dev/ttys005"),
                    77: TmuxTabs.Client(name: "/dev/ttys002", session: "Hatchup  IO", paneTTY: "/dev/ttys006"),
                    78: TmuxTabs.Client(name: "/dev/ttys007", session: "Main"),
                ])
    }

    // MARK: The list

    @Test func theListHasTheSessionsTheLayoutsTheHostsAndTheShell() {
        let items = TmuxPicker.items(
            sessions: ["Main", "work"],
            layouts: [
                TmuxLayouts.Layout(name: "main", path: "/l/main.yaml", session: "Main"),
                TmuxLayouts.Layout(name: "avee", path: "/l/avee.yaml", session: "Avee Health"),
                TmuxLayouts.Layout(name: "me", path: "/l/me.yaml", session: nil),
            ],
            hosts: [SSHHosts.Host(name: "death-star.home", aliases: ["192.168.78.4"])])
        #expect(
            items.map(\.id) == [
                "session:Main", "session:work", "layout:/l/main.yaml", "layout:/l/avee.yaml", "layout:/l/me.yaml",
                "host:death-star.home", "shell",
            ])
        #expect(items.map(\.shortcut) == ["Session", "Session", "tmuxp", "tmuxp", "tmuxp", "ssh", ""])
        #expect(items[2].detail == "Main, attach")
        #expect(items[3].detail == "Avee Health")
        #expect(items[3].keywords == ["Avee Health"])
        #expect(items[5].keywords == ["192.168.78.4"])
        #expect(
            items.map { TmuxPicker.target($0.id) } == [
                .session("Main"), .session("work"), .layout(path: "/l/main.yaml"), .layout(path: "/l/avee.yaml"),
                .layout(path: "/l/me.yaml"), .host("death-star.home"), .shell,
            ])
        #expect(TmuxPicker.target("session:") == nil)
        #expect(TmuxPicker.target("menu:x") == nil)
    }

    @Test func aQueryThatNamesNoSessionOffersToMakeIt() {
        let items = TmuxPicker.items(
            sessions: ["Main"], layouts: [], hosts: [SSHHosts.Host(name: "death-star.home")])
        // An empty query: every line, in order.
        #expect(
            TmuxPicker.rank(items, query: "", recent: []).map(\.item.id) == ["session:Main", "host:death-star.home", "shell"])
        // The recently opened first.
        #expect(TmuxPicker.rank(items, query: "", recent: ["shell"]).first?.item.id == "shell")
        // A match, then the new session, last.
        let rows = TmuxPicker.rank(items, query: "dea", recent: [])
        #expect(rows.map(\.item.id) == ["host:death-star.home", "session:dea"])
        #expect(rows.last?.item.title == "New Session “dea”")
        // Nothing else matches: the new session alone, selected.
        #expect(TmuxPicker.rank(items, query: " notes ", recent: []).map(\.item.id) == ["session:notes"])
        // The name of a running session finds it, and offers no new one.
        #expect(TmuxPicker.rank(items, query: "Main", recent: []).map(\.item.id) == ["session:Main"])
    }

    // MARK: The look

    @Test func anIconIsAPathASymbolOrText() {
        #expect(PaletteIcon("~/Pictures/logo.png") == .image(path: "~/Pictures/logo.png"))
        #expect(PaletteIcon("/l/logo.svg") == .image(path: "/l/logo.svg"))
        #expect(PaletteIcon("server.rack") == .symbol("server.rack"))
        #expect(PaletteIcon("house.fill") == .symbol("house.fill"))
        #expect(PaletteIcon("🏠") == .text("🏠"))
        #expect(PaletteIcon("Main") == .text("Main"))
        #expect(PaletteIcon(" ") == nil)
    }

    @Test func aRuleIsKindPatternIconAndAColourOrNot() throws {
        #expect(
            try TmuxPicker.Rule("host:prod-* server.rack red")
                == TmuxPicker.Rule(kind: .host, pattern: "prod-*", icon: .symbol("server.rack"), color: .palette(1)))
        #expect(try TmuxPicker.Rule("layout:main 🏠") == TmuxPicker.Rule(kind: .layout, pattern: "main", icon: .text("🏠")))
        // A pattern with a space.
        #expect(
            try TmuxPicker.Rule("session:Avee Health 🩺 #0a0")
                == TmuxPicker.Rule(
                    kind: .session, pattern: "Avee Health", icon: .text("🩺"),
                    color: .rgb(RGB(red: 0, green: 0xaa, blue: 0))))
        #expect(
            TmuxPicker.rules(["shell:* apple.terminal", "hots:x y"])
                == .failure(TabColors.Problem("rule 2, \"hots:x y\": the kind is session, layout, host or shell")))
        #expect(throws: TabColors.Problem.self) { try TmuxPicker.Rule("layout:main") }
        #expect(throws: TabColors.Problem.self) { try TmuxPicker.Rule("main 🏠") }
        #expect(throws: TabColors.Problem.self) { try TmuxPicker.Rule("layout: 🏠") }
    }

    // The folder rule never colours a line: a line has no folder.
    @Test func eachLineHasItsKindsLookUnlessARuleOrItsTabsColourSays() throws {
        var mine = TmuxLayouts.Layout(name: "nobinobi", path: "/l/hosts/nobinobi.yaml", session: "Main")
        mine.forHost = true
        let style = TmuxPicker.Style(
            rules: try TmuxPicker.rules(["layout:Avee* 🩺", "host:prod-* server.rack red"]).get(),
            tabColors: try TabColors.rules(["session:Main #f80", "host:prod-* blue", "folder:~ green"]).get())
        let items = TmuxPicker.items(
            sessions: ["Main", "work"],
            layouts: [TmuxLayouts.Layout(name: "avee", path: "/l/avee.yaml", session: "Avee Health"), mine],
            hosts: [SSHHosts.Host(name: "prod-1"), SSHHosts.Host(name: "dev")], style: style)
        // This Mac's layout first among the layouts, marked.
        #expect(
            items.map(\.id) == [
                "session:Main", "session:work", "layout:/l/hosts/nobinobi.yaml", "layout:/l/avee.yaml", "host:prod-1",
                "host:dev", "shell",
            ])
        #expect(items[2].detail == "this Mac, Main, attach")
        #expect(
            items.map(\.icon) == [
                .symbol("terminal.fill"), .symbol("terminal.fill"), .symbol("desktopcomputer"), .text("🩺"),
                .symbol("server.rack"), .symbol("network"), .symbol("apple.terminal"),
            ])
        // Main's tab colour reaches its session and its layout; the rule's colour wins over the tab's.
        let orange = TabColors.Color("#f80")
        #expect(items[0].tint == orange)
        #expect(items[2].tint == orange)
        #expect(items[1].tint == .palette(2))
        #expect(items[3].tint == .palette(3))
        #expect(items[4].tint == .palette(1))
        #expect(items[5].tint == .palette(4))
        // A new session's line.
        let made = TmuxPicker.rank(items, query: "notes", recent: []).last?.item
        #expect(made?.icon == .symbol("plus.circle.fill"))
    }
}
