import Darwin
import Foundation
import Testing

@testable import ElabravaCore

/// `status`: a program status report for a tab, from a hook that cannot
/// write it on the screen, such as an agent's in a tmux pane.
@Suite struct ControlStatusTests {
    private func call(_ params: String) -> Control.Call? {
        try? Control.parse(#"{"id":1,"method":"status","params":\#(params)}"#).get().call
    }

    @Test func aReportForATabOrAPane() {
        #expect(
            call(#"{"tab":2,"state":"blocked","kind":"permission","app":"claude-code","msg":"Run the tests?"}"#)
                == .status(.tab(2), report: "state=blocked:kind=permission:app=claude-code:msg=UnVuIHRoZSB0ZXN0cz8="))
        #expect(
            call(#"{"pane":"%3","state":"working","progress":40,"id":"build/test","title":"کار"}"#)
                == .status(.pane("%3"), report: "state=working:progress=40:id=build/test:title=2qnYp9ix"))
        #expect(call(#"{"tab":1,"state":"clear"}"#) == .status(.tab(1), report: "state=clear"))
        #expect(call(#"{"pane":"%3","state":"done"}"#)?.tab == nil)
        #expect(call(#"{"tab":4,"state":"done"}"#)?.tab == 4)
    }

    @Test func aReportThatIsNotValidIsRefused() {
        #expect(call(#"{"tab":1}"#) == nil)
        #expect(call(#"{"tab":1,"state":"busy"}"#) == nil)
        #expect(call(#"{"tab":1,"state":"blocked","kind":"coffee"}"#) == nil)
        #expect(call(#"{"tab":1,"state":"working","progress":101}"#) == nil)
        #expect(call(#"{"tab":1,"state":"working","progress":"x"}"#) == nil)
        #expect(call(#"{"tab":1,"state":"working","app":"a:b"}"#) == nil)
        #expect(call(#"{"tab":1,"state":"working","id":"a=b"}"#) == nil)
        #expect(call(#"{"pane":"3","state":"done"}"#) == nil)
        // No control or format character: BEL, CAN, SUB and C1 end the OSC.
        for bad in ["\\u0007", "\\u0018", "\\u001a", "\\u009c", "\\u001b", "\\u202e", "\\u200b", "\\u2028"] {
            #expect(call(#"{"tab":1,"state":"working","app":"a\#(bad)b"}"#) == nil)
            #expect(call(#"{"tab":1,"state":"working","id":"a\#(bad)b"}"#) == nil)
        }
        // The zero-width non-joiner stays for a Persian name.
        #expect(call(#"{"tab":1,"state":"working","app":"می\u200cخواهم"}"#) != nil)
        #expect(call(#"{"state":"done"}"#) == nil)
    }

    @Test func ctlNamesThePaneInTmuxAndTheTabElsewhere() throws {
        let inTmux = try ControlCommand.request(
            ["status", "state=done", "msg=42"], environment: ["ELABRAVA_TAB": "3", "TMUX_PANE": "%7"]
        ).get()
        #expect(inTmux.contains(#""pane":"%7""#))
        #expect(!inTmux.contains(#""tab""#))
        #expect(inTmux.contains(#""msg":"42""#))
        let plain = try ControlCommand.request(["status", "state=done"], environment: ["ELABRAVA_TAB": "3"]).get()
        #expect(plain.contains(#""tab":3"#))
        let given = try ControlCommand.request(
            ["status", "tab=5", "state=done"], environment: ["ELABRAVA_TAB": "3", "TMUX_PANE": "%7"]
        ).get()
        #expect(given.contains(#""tab":5"#) && !given.contains("pane"))
    }

    @Test(.enabled(if: TmuxTabsTests.tmux != nil)) func aRealPaneNamesItsSession() throws {
        let tmux = try #require(TmuxTabsTests.tmux)
        let server = "elabrava-test-\(getpid())-pane"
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
        run("new-session", "-d", "-s", "کار 🌙", "exec cat")
        defer {
            run("kill-server")
            let folder = ProcessInfo.processInfo.environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        #expect(TmuxTabs.session(ofPane: "%0", tmux: tmux, environment: [:], server: server) == "کار 🌙")
        #expect(TmuxTabs.session(ofPane: "%99", tmux: tmux, environment: [:], server: server) == nil)
    }
}
