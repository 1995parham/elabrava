import AppKit
import Carbon.HIToolbox
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The view's side of the shell integration, with the shell's marks
/// written to the terminal and keys made in the test: no window, no shell.
@MainActor @Suite struct TerminalViewShellTests {
    init() { TerminalFonts.register() }

    /// A view of 20 by 4 cells with three commands of six lines each, and a
    /// fourth prompt at the bottom.
    private func view() -> TerminalView {
        let view = TerminalView(settings: .standard, environment: [:])
        let padding = CGFloat(Settings.standard.padding)
        view.setFrameSize(NSSize(width: 20 * view.cell.width + 2 * padding, height: 4 * view.cell.height + 2 * padding))
        for command in 1...3 {
            view.terminal.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}cmd\(command)\r\n\u{1b}]133;C\u{07}")
            for line in 1...6 { view.terminal.write("out\(command).\(line)\r\n") }
            view.terminal.write("\u{1b}]133;D;0\u{07}")
        }
        view.terminal.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}")
        return view
    }

    private func key(_ code: Int, flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags.union([.numericPad, .function]), timestamp: 1,
            windowNumber: 0, context: nil, characters: "\u{F700}", charactersIgnoringModifiers: "\u{F700}", isARepeat: false,
            keyCode: UInt16(code))!
    }

    @Test func commandArrowsGoFromPromptToPrompt() {
        let view = view()
        #expect(view.promptKey(key(kVK_UpArrow, flags: .command)))
        #expect(view.terminal.screen().lines.first == "$ cmd3")
        #expect(view.promptKey(key(kVK_UpArrow, flags: .command)))
        #expect(view.terminal.screen().lines.first == "$ cmd2")
        #expect(view.promptKey(key(kVK_DownArrow, flags: .command)))
        #expect(view.terminal.screen().lines.first == "$ cmd3")
        // Caps Lock does not count as a key held.
        #expect(view.promptKey(key(kVK_UpArrow, flags: [.command, .capsLock])))
        #expect(view.terminal.screen().lines.first == "$ cmd2")
        // An arrow with another key held is not for the prompts.
        #expect(!view.promptKey(key(kVK_UpArrow, flags: [.command, .shift])))
        #expect(!view.promptKey(key(kVK_UpArrow, flags: [])))
    }

    @Test func aCommandThatEndsIsReported() {
        let view = TerminalView(settings: .standard, environment: [:])
        var finished: [CommandWatch.Finished] = []
        view.onCommandFinished = { finished.append($0) }
        view.terminal.write("\u{1b}]133;C;cmdline_url=make%20test\u{07}")
        view.terminal.write("\u{1b}]133;D;2\u{07}")
        #expect(finished.map(\.command) == ["make test"])
        #expect(finished.first?.exitCode == 2)
        #expect(view.folder == nil)
        view.terminal.write("\u{1b}]7;file://localhost/tmp\u{07}")
        #expect(view.folder == "/tmp")
    }
}
