import AppKit
import ElabravaCore
import Foundation
import Testing

@testable import ElabravaUI

/// The output of the commands in the view: the Edit menu's items, a
/// pasteboard of the test's own, and the prompt marks drawn into a bitmap.
/// No window, no shell: the shell's marks are written to the terminal.
@MainActor @Suite struct TerminalViewCommandOutputTests {
    init() { TerminalFonts.register() }

    /// A view of 20 by 6 cells that ran `ls` (exit 0) and `false` (exit 1),
    /// and shows a third prompt.
    private func view(settings: Settings = .standard) -> TerminalView {
        let view = TerminalView(settings: settings, environment: [:])
        let padding = CGFloat(settings.padding)
        view.setFrameSize(NSSize(width: 20 * view.cell.width + 2 * padding, height: 6 * view.cell.height + 2 * padding))
        for (command, output, exit) in [("ls", "a.txt\r\nسلام.txt\r\n", 0), ("false", "", 1)] {
            view.terminal.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}\(command)\r\n\u{1b}]133;C;cmdline_url=\(command)\u{07}")
            view.terminal.write(output + "\u{1b}]133;D;\(exit)\u{07}")
        }
        view.terminal.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}")
        return view
    }

    private func item(_ action: Selector) -> NSMenuItem { NSMenuItem(title: "", action: action, keyEquivalent: "") }

    @Test func theLastCommandsOutputIsCopiedAndSelected() {
        let view = view()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("elabrava-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        view.clipboard.pasteboard = pasteboard
        // `false` printed nothing: there is nothing to copy or select.
        let copy = item(#selector(TerminalView.copyCommandOutput(_:)))
        #expect(view.validateCommandOutput(copy) == false)
        view.copyCommandOutput(copy)
        #expect(pasteboard.string(forType: .string) == nil)
        // A block's item names its command by the block's id.
        copy.representedObject = view.commandLog.blocks(in: view.terminal)[0].id
        #expect(view.validateCommandOutput(copy) == true)
        view.copyCommandOutput(copy)
        #expect(pasteboard.string(forType: .string) == "a.txt\nسلام.txt")
        #expect(view.validateCommandOutput(item(#selector(TerminalView.copy(_:)))) == nil)

        view.terminal.write("echo hola\r\n\u{1b}]133;C;cmdline_url=echo%20hola\u{07}hola\r\n\u{1b}]133;D;0\u{07}")
        #expect(view.validateMenuItem(item(#selector(TerminalView.selectCommandOutput(_:)))))
        view.selectCommandOutput(nil)
        #expect(view.terminal.selectedText == "hola")
    }

    @Test func theSocketReadsTheCommands() {
        let view = view()
        #expect((try? view.commandOutput(1, tab: 0).get())?.command == "ls")
        #expect((try? view.commandOutput(0, tab: 0).get())?.exitCode == 1)
        #expect((try? view.commandOutput(2, tab: 0).get()) == nil)
        #expect(view.commandList["commands"]?.array?.compactMap { $0["command"]?.string } == ["false", "ls"])
        #expect(view.commandList["running"] == .null)
    }

    /// The colour in the middle of the mark at `row`, as (red, green, blue).
    private func mark(_ view: TerminalView, row: Int) -> [Double] {
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let x = (CGFloat(view.settings.padding) - PromptMarkStyle.gap - PromptMarkStyle.width / 2) * scale
        let y = (CGFloat(view.settings.padding) + (CGFloat(row) + 0.5) * view.cell.height) * scale
        let color = bitmap.colorAt(x: Int(x), y: Int(y))!.usingColorSpace(.sRGB)!
        return [Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent)]
    }

    @Test func aFailedCommandsPromptHasARedMark() {
        let view = view()
        let background = Settings.standard.background
        let plain = [Double(background.red), Double(background.green), Double(background.blue)].map { $0 / 255 }
        let succeeded = mark(view, row: 0)
        let failed = mark(view, row: 3)
        let empty = mark(view, row: 5)
        // The mark of `ls` is lighter than the background, and not red.
        #expect(succeeded[0] > plain[0] + 0.05)
        #expect(abs(succeeded[0] - succeeded[1]) < 0.2)
        // The mark of `false` is red; a row with no prompt has no mark.
        #expect(failed[0] > failed[1] + 0.25)
        #expect(zip(empty, plain).allSatisfy { abs($0 - $1) < 0.02 })

        var off = Settings.standard
        off.promptMarks = false
        #expect(zip(mark(self.view(settings: off), row: 3), plain).allSatisfy { abs($0 - $1) < 0.02 })
    }
}
