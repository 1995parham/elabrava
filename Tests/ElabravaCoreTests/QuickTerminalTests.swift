import CoreGraphics
import Foundation
import Testing

@testable import ElabravaCore

@Suite struct QuickTerminalTests {
    /// A 1512 by 982 screen with a 33 point menu bar and the Dock at the
    /// bottom, 70 points tall.
    private let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let laptopVisible = CGRect(x: 0, y: 70, width: 1512, height: 879)

    @Test func thePanelHangsFromTheMenuBar() {
        let frame = QuickTerminal.shown(screen: laptop, visible: laptopVisible, height: 0.4)
        // 0.4 of the screen's 982 points, its top at the menu bar's bottom edge.
        #expect(frame == CGRect(x: 0, y: 949 - 393, width: 1512, height: 393))
        #expect(frame.maxY == laptopVisible.maxY)
        #expect(frame.maxY < laptop.maxY)
        // It slides in from just above: its bottom at the menu bar.
        let hidden = QuickTerminal.hidden(shown: frame)
        #expect(hidden == CGRect(x: 0, y: 949, width: 1512, height: 393))
    }

    @Test func theHeightIsAShareOfTheScreenAndFitsTheVisibleFrame() {
        let half = QuickTerminal.shown(screen: laptop, visible: laptopVisible, height: 0.5)
        #expect(half.height == 491)
        // All of the screen is more than the menu bar and the Dock leave.
        let all = QuickTerminal.shown(screen: laptop, visible: laptopVisible, height: 1)
        #expect(all == laptopVisible)
        // A share out of range is held to it.
        #expect(QuickTerminal.shown(screen: laptop, visible: laptopVisible, height: 0.01).height == 98)
        #expect(QuickTerminal.shown(screen: laptop, visible: laptopVisible, height: 3) == laptopVisible)
    }

    @Test func aSecondScreenAndASideDockKeepThePanelInside() {
        // A screen to the right of the main one and above its bottom, with
        // the Dock on its left side and no menu bar of its own.
        let screen = CGRect(x: 1512, y: 200, width: 2560, height: 1440)
        let visible = CGRect(x: 1600, y: 200, width: 2472, height: 1440)
        let frame = QuickTerminal.shown(screen: screen, visible: visible, height: 0.25)
        #expect(frame == CGRect(x: 1600, y: 1640 - 360, width: 2472, height: 360))
        #expect(screen.contains(frame))
    }

    @Test func thePointerChoosesTheScreen() {
        let frames = [laptop, CGRect(x: 1512, y: 0, width: 1920, height: 1080)]
        #expect(QuickTerminal.screen(containing: CGPoint(x: 100, y: 100), in: frames) == 0)
        #expect(QuickTerminal.screen(containing: CGPoint(x: 2000, y: 1000), in: frames) == 1)
        // The shared edge belongs to the right screen; the very top is in.
        #expect(QuickTerminal.screen(containing: CGPoint(x: 1512, y: 10), in: frames) == 1)
        #expect(QuickTerminal.screen(containing: CGPoint(x: 10, y: 982), in: frames) == 0)
        #expect(QuickTerminal.screen(containing: CGPoint(x: 10, y: 2000), in: frames) == nil)
    }

    @Test func theSettingsComeFromTheirOwnSection() throws {
        #expect(Settings.standard.quickTerminal == Settings.quickDefaults)
        #expect(!Settings.standard.quickTerminal.enabled)
        let mine = Settings(
            config: ConfigFile(
                text: """
                    [quick_terminal]
                    enabled = true
                    hotkey = "cmd+shift+space"
                    height = 0.6
                    hide_on_blur = false
                    tmux_session = " quick "
                    """))
        #expect(
            mine.quickTerminal
                == QuickTerminal.Options(
                    enabled: true, hotkey: try Hotkey("cmd+shift+space"), height: 0.6, hideOnBlur: false,
                    tmuxSession: "quick"))
        #expect(mine.refused.isEmpty)
        let broken = Settings(
            config: ConfigFile(text: "[quick_terminal]\nenabled = 1\nhotkey = \"q\"\nheight = 0\nhide_on_blur = \"no\"\n"))
        #expect(broken.quickTerminal == Settings.quickDefaults)
        #expect(
            broken.refused == [
                "quick_terminal.enabled", "quick_terminal.hotkey", "quick_terminal.height", "quick_terminal.hide_on_blur",
            ])
    }

    @Test func theControlSocketAsksForIt() throws {
        let status = try Control.parse(#"{"id":1,"method":"quick"}"#).get()
        #expect(status.call == .quick(.status))
        #expect(status.call.tab == nil)
        let toggle = try Control.parse(#"{"id":2,"method":"quick","params":{"action":"toggle"}}"#).get()
        #expect(toggle.call == .quick(.toggle))
        guard case .failure(let bad) = Control.parse(#"{"id":3,"method":"quick","params":{"action":"dance"}}"#) else {
            Issue.record("`dance` is not an action")
            return
        }
        #expect(bad.line.contains("bad_request"))
        guard case .success(let line) = ControlCommand.request(["quick", "action=hide"], environment: ["ELABRAVA_TAB": "4"])
        else {
            Issue.record("`ctl quick` is a request")
            return
        }
        #expect(JSON(line: line)?["params"] == ["action": "hide"])
        let answer = QuickTerminal.Status(
            enabled: false, hotkey: try Hotkey("ctrl+`"), registered: false, visible: false, tab: nil)
        #expect(answer.json.line == #"{"enabled":false,"hotkey":"ctrl+`","registered":false,"tab":null,"visible":false}"#)
    }
}
