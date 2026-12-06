import Foundation
import Testing

@testable import ElabravaCore

/// The preview of the selected agent's pane in the agents view
/// (`docs/specs/program-status.md`, What each app does, 7, and
/// `docs/specs/remote-program-status.md`): the capture, the cleaning and
/// whose capture runs and is shown. tmux and ssh are fakes.
@Suite struct AgentPreviewTests {
    @Test func theCaptureReadsTheScreenAndFortyLinesAbove() {
        #expect(AgentPreview.arguments(pane: "%3") == ["capture-pane", "-p", "-J", "-S", "-40", "-t", "%3"])
    }

    @Test func aLineIsCleanedKeepsItsIndentAndBlankLinesGo() {
        let lines = AgentPreview.lines(["  a\u{1b}[1mb", "", "   ", "c\u{202E}d\u{200B} ", "\tx", "می\u{200C}خواهم"])
        #expect(lines == ["  a [1mb", "cd", " x", "می\u{200C}خواهم"])
    }

    @Test func atMostTheLastTwelveLinesAreShown() {
        let lines = AgentPreview.lines((1...20).map(String.init) + ["", ""])
        #expect(lines == (9...20).map(String.init))
        #expect(AgentPreview.lines([]) == [])
    }

    @Test func onlyAPanesRecordHasATarget() {
        let report = AgentReport(.done)
        #expect(AgentPreview.Target(Agents.Agent(tab: 1, tabTitle: "Main", report: report, since: 0)) == nil)
        #expect(
            AgentPreview.Target(Agents.Agent(tab: 1, tabTitle: "Main", pane: "%3", host: "death-star", report: report, since: 0))
                == AgentPreview.Target(pane: "%3", host: "death-star"))
    }

    @Test func aLocalPaneIsCapturedOnItsServer() throws {
        let bin = try TmuxPickerTests.Folder()
        try bin.write(
            "tmux",
            "#!/bin/sh\n[ \"$*\" = '-u -L preview capture-pane -p -J -S -40 -t %3' ] || exit 7\nprintf 'make\\n\\nok\\n'\n",
            executable: true)
        #expect(
            AgentPreview.local(pane: "%3", tmux: bin.path + "/tmux", environment: [:], server: "preview") == ["make", "ok"])
        #expect(AgentPreview.local(pane: "%4", tmux: bin.path + "/tmux", environment: [:], server: "preview") == nil)
    }

    @Test func aHostsPaneIsCapturedOverItsSharedConnection() throws {
        let bin = try TmuxPickerTests.Folder()
        // The fake ssh checks the shared connection's options, then runs
        // its last argument as sshd would, with a fake login shell and tmux.
        try bin.write(
            "ssh",
            "#!/bin/sh\n[ \"$1 $2 $3 $4\" = '-o ControlMaster=no -o ControlPath=/s/%C' ] || exit 8\n"
                + "for a; do last=$a; done\nexec /bin/sh -c \"$last\"\n",
            executable: true)
        try bin.write("shell", "#!/bin/sh\n[ \"$1\" = -lc ] || exit 9\nexec /bin/sh -c \"$2\"\n", executable: true)
        try bin.write(
            "tmux",
            "#!/bin/sh\n[ \"$*\" = '-u capture-pane -p -J -S -40 -t %3' ] || exit 7\nprintf 'deploy\\n  done\\n'\n",
            executable: true)
        let environment = ["PATH": "\(bin.path):/usr/bin:/bin", "SHELL": bin.path + "/shell"]
        #expect(
            AgentPreview.remote(
                pane: "%3", host: "death-star", controlPath: "/s/%C", ssh: bin.path + "/ssh", environment: environment)
                == ["deploy", "  done"])
        #expect(
            AgentPreview.remote(
                pane: "%3", host: "death-star", controlPath: "/s/%C", ssh: "/nonexistent/ssh", environment: [:]) == nil)
    }

    @Test func oneCaptureRunsAndTheLatestSelectionWins() {
        var turn = AgentPreview.Turn<String>()
        #expect(turn.select("%1") == "%1")
        // Moving on while %1 runs: %2 is passed over, %3 waits.
        #expect(turn.select("%2") == nil)
        #expect(turn.select("%3") == nil)
        #expect(turn.finished() == (false, "%3"))
        #expect(turn.finished() == (true, nil))
        // Back to the running line: its answer is shown, nothing more runs.
        #expect(turn.select("%1") == "%1")
        #expect(turn.select("%2") == nil)
        #expect(turn.select("%1") == nil)
        #expect(turn.finished() == (true, nil))
    }

    @Test func aLineWithNoPaneCapturesNothingAndDropsTheRunningAnswer() {
        var turn = AgentPreview.Turn<String>()
        #expect(turn.select(nil) == nil)
        #expect(turn.running == nil)
        #expect(turn.select("%1") == "%1")
        #expect(turn.select(nil) == nil)
        #expect(turn.finished() == (false, nil))
        #expect(turn.running == nil)
    }
}
