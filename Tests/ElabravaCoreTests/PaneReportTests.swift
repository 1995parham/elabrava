import Foundation
import Testing

@testable import ElabravaCore

/// OSC 7502, the pane of the next program status report
/// (`docs/specs/remote-program-status.md`), and tmux on an ssh host over
/// the host's shared connection (`RemoteTmux`).
@Suite struct PaneReportTests {
    @Test func theSequenceNamesATmuxPane() {
        #expect(PaneReport.pane(ofSequence: "7502;pane=%3") == "%3")
        #expect(PaneReport.pane(ofSequence: "7502;pane=%123456789") == "%123456789")
        // Other keys wait for a later revision; the last pane wins.
        #expect(PaneReport.pane(ofSequence: "7502;session=Main:pane=%1:pane=%7") == "%7")
        for wrong in [
            "7502;pane=3", "7502;pane=%", "7502;pane=%3a", "7502;pane=%1234567890", "7502;pane=%٣", "7502;",
            "7502", "75021;pane=%3", "6;1;bg;red;brightness;255", "7501;state=done",
        ] {
            #expect(PaneReport.pane(ofSequence: wrong) == nil, "\(wrong)")
        }
    }

    @Test func aNamedPaneWaitsOneSecondForOneReport() {
        var pending = PaneReport.Pending()
        #expect(pending.take(at: 0) == nil)
        pending.name("%3", at: 10)
        #expect(pending.take(at: 10.5) == "%3")
        // Used up by the report that took it.
        #expect(pending.take(at: 10.6) == nil)
        pending.name("%3", at: 20)
        pending.name("%4", at: 20.2)
        #expect(pending.take(at: 21.2) == "%4")
        pending.name("%5", at: 30)
        #expect(pending.take(at: 31.01) == nil)
        // A clock that went back is no match either.
        pending.name("%6", at: 40)
        #expect(pending.take(at: 39) == nil)
    }

    // MARK: tmux on a host

    @Test func theControlPathIsShortAndInTheStateFolder() throws {
        let folder = try #require(RemoteTmux.controlFolder(environment: ["ELABRAVA_STATE": "/s/elabrava"]))
        #expect(RemoteTmux.controlPath(folder: folder) == "/s/elabrava/ssh/%C")
        #expect(
            RemoteTmux.masterOptions(controlPath: "/s/ssh/%C") == [
                "-o", "ControlMaster=auto", "-o", "ControlPath=/s/ssh/%C", "-o", "ControlPersist=no",
            ])
    }

    @Test func aFolderIsMadeForTheSockets() throws {
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("elabrava-ssh-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: state) }
        let path = try #require(RemoteTmux.preparedControlPath(environment: ["ELABRAVA_STATE": state.path]))
        #expect(path == state.path + "/ssh/%C")
        let attributes = try FileManager.default.attributesOfItem(atPath: state.path + "/ssh")
        #expect((attributes[.posixPermissions] as? Int) == 0o700)
    }

    @Test func tmuxRunsOnTheHostOverTheSharedConnection() throws {
        let arguments = RemoteTmux.arguments(
            host: "death-star", controlPath: "/s/ssh/%C", tmux: ["select-window", "-t", "=it's Main:2", ";", "select-pane"])
        #expect(
            Array(arguments.dropLast()) == [
                "-o", "ControlMaster=no", "-o", "ControlPath=/s/ssh/%C", "-o", "BatchMode=yes", "-T", "--", "death-star",
            ])
        // The remote command, run as sshd would with a fake login shell and
        // tmux, gives tmux each argument whole, the `;` bare.
        let bin = try TmuxPickerTests.Folder()
        try bin.write("shell", "#!/bin/sh\n[ \"$1\" = -lc ] || exit 9\nexec /bin/sh -c \"$2\"\n", executable: true)
        try bin.write("tmux", "#!/bin/sh\nfor a; do echo \"[$a]\"; done\n", executable: true)
        let output = try TmuxPickerTests().run(
            try #require(arguments.last), in: bin, environment: ["SHELL": bin.path + "/shell"])
        #expect(output == "[-u]\n[select-window]\n[-t]\n[=it's Main:2]\n[;]\n[select-pane]\n")
    }

    @Test func theHostsPanesAreReadThroughFakeSSH() throws {
        let bin = try TmuxPickerTests.Folder()
        // The fake ssh runs its last argument as sshd would; the host's
        // shell and tmux are fakes too, so no real server is asked.
        try bin.write("ssh", "#!/bin/sh\nfor a; do last=$a; done\nexec /bin/sh -c \"$last\"\n", executable: true)
        try bin.write("shell", "#!/bin/sh\n[ \"$1\" = -lc ] || exit 9\nexec /bin/sh -c \"$2\"\n", executable: true)
        let separator = TmuxBindings.separator
        // %3's agent keeps its record in the pane's options; %9 has none.
        let options = ["", "working", "", "claude-code", "elabrava", "tests", "1700000000", "node"].joined(
            separator: separator)
        let none = String(repeating: separator, count: 7)
        try bin.write(
            "tmux",
            "#!/bin/sh\n[ \"$1 $2 $3\" = '-u list-panes -a' ] || exit 7\n"
                + "printf '%%3\(separator)Main\(separator)2\(separator)claude\(options)\\n"
                + "%%9\(separator)Work\(separator)0\(separator)zsh\(none)\\n'\n",
            executable: true)
        let panes = try #require(
            RemoteTmux.panes(
                host: "death-star", controlPath: "/s/%C", ssh: bin.path + "/ssh",
                environment: ["PATH": "\(bin.path):/usr/bin:/bin", "SHELL": bin.path + "/shell"]))
        #expect(panes.map(\.pane) == ["%3", "%9"])
        #expect(panes.map(\.window.title) == ["Main: 2 claude", "Work: 0 zsh"])
        #expect(panes.map(\.agent?.report.state) == [.working, nil])
        #expect(panes.first?.agent?.since == 1_700_000_000)
        #expect(RemoteTmux.panes(host: "h", controlPath: "/s/%C", ssh: "/nonexistent/ssh", environment: [:]) == nil)
    }
}
