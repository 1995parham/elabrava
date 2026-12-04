import AppKit
import Testing

@testable import ElabravaUI

/// ⌘T's question with `[tmux] tabs`.
@MainActor
@Suite struct TmuxTabsAlertTests {
    @Test func theQuestionNamesTheSessionsAndTakesAName() throws {
        let alert = ElabravaApp.tmuxSessionAlert(running: ["Main", "work"])
        #expect(alert.buttons.map(\.title) == ["Open", "Cancel", "Shell Tab"])
        // Return opens; NSAlert gives Escape to the button named Cancel.
        #expect(alert.buttons[0].keyEquivalent == "\r")
        #expect(alert.buttons[1].keyEquivalent == "\u{1b}")
        #expect(alert.informativeText.hasPrefix("Running: Main, work."))
        let field = try #require(alert.accessoryView as? NSTextField)
        #expect(alert.window.initialFirstResponder === field)
        #expect(ElabravaApp.tmuxSessionAlert(running: []).informativeText.hasPrefix("No session runs."))
    }
}
