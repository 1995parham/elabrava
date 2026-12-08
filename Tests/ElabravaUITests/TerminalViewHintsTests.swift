import AppKit
import Carbon.HIToolbox
import ElabravaCore
import Testing

@testable import ElabravaUI

/// Edit › Hints and ⌘-click on a file with a line, with keys made in the
/// test: no window, no shell, a named pasteboard, and recorders for what
/// would open a browser, the Finder or a tab.
@MainActor @Suite struct TerminalViewHintsTests {
    init() { TerminalFonts.register() }

    @MainActor final class Recorder: LinkOpening {
        var opened: [Links.Target] = []
        var tabs: [CommandBlockAgent.Launch] = []
        var pasted: [Data] = []
        func open(_ target: Links.Target) { opened.append(target) }
    }

    /// A view of 40 by 4 cells with `text` written to it.
    private func view(_ text: String, config: String = "") -> (TerminalView, Recorder) {
        let settings = Settings(config: ConfigFile(text: config))
        let view = TerminalView(settings: settings, environment: [:])
        let padding = CGFloat(settings.padding)
        view.setFrameSize(NSSize(width: 40 * view.cell.width + 2 * padding, height: 4 * view.cell.height + 2 * padding))
        view.terminal.write(text)
        let recorder = Recorder()
        view.links.opener = recorder
        view.blocks.openAgent = { recorder.tabs.append($0) }
        view.pasteGuard.output = { recorder.pasted.append($0) }
        view.clipboard.pasteboard = NSPasteboard(name: NSPasteboard.Name("elabrava-test-\(UUID().uuidString)"))
        return (view, recorder)
    }

    private func key(_ code: Int, shift: Bool = false) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: shift ? .shift : [], timestamp: 1, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(code))!
    }

    private let text = "see https://example.com/a\r\ncommit 3f2a9c1\r\nping 10.0.0.1"

    @Test func aLabelCopiesItsMatchAndLeaves() {
        let (view, recorder) = view(text)
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.showHints(nil)
        // The cursor is on the last row: its match has the first label.
        #expect(view.hints.session?.hints.map(\.label) == ["d", "s", "a"])
        view.keyDown(with: key(kVK_ANSI_S))
        #expect(view.hints.session == nil)
        #expect(view.clipboard.pasteboard.string(forType: .string) == "3f2a9c1")
        #expect(recorder.opened.isEmpty && recorder.pasted.isEmpty)
    }

    @Test func shiftOpensAURLAndPastesAHash() {
        let (view, recorder) = view(text)
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.showHints(nil)
        view.keyDown(with: key(kVK_ANSI_D, shift: true))
        #expect(recorder.opened == [.open(URL(string: "https://example.com/a")!)])
        view.showHints(nil)
        view.keyDown(with: key(kVK_ANSI_S, shift: true))
        #expect(recorder.pasted == [Data("3f2a9c1".utf8)])
        #expect(view.clipboard.pasteboard.string(forType: .string) == nil)
    }

    @Test func escapeOrAnyOtherKeyLeavesAndSendsNothing() {
        let (view, recorder) = view(text)
        view.showHints(nil)
        view.keyDown(with: key(kVK_Escape))
        #expect(view.hints.session == nil)
        view.showHints(nil)
        view.keyDown(with: key(kVK_ANSI_Q))
        #expect(view.hints.session == nil)
        #expect(recorder.pasted.isEmpty && recorder.opened.isEmpty)
        // A screen with nothing to label shows no hints.
        let (empty, _) = self.view("nothing here")
        empty.showHints(nil)
        #expect(empty.hints.session == nil)
    }

    @Test func outputThatMovesAMatchLeavesAndOtherOutputDoesNot() {
        let (view, _) = view(text)
        view.showHints(nil)
        view.output(Data("!".utf8))
        #expect(view.hints.session != nil)
        view.output(Data("\r\n\r\n".utf8))
        #expect(view.hints.session == nil)
    }

    @Test func theLabelsAndTheMatchesAreDrawn() {
        let (view, _) = view(text)
        func bitmap() -> NSBitmapImageRep {
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep
        }
        let before = bitmap()
        view.showHints(nil)
        let after = bitmap()
        let scale = CGFloat(after.pixelsWide) / view.bounds.width
        func pixel(_ rep: NSBitmapImageRep, column: Double, row: Double) -> NSColor? {
            let padding = CGFloat(view.settings.padding)
            return rep.colorAt(
                x: Int((padding + CGFloat(column) * view.cell.width) * scale),
                y: Int((padding + CGFloat(row) * view.cell.height) * scale))
        }
        // The label "a" over "ping"'s address at column 5 of row 2, in the cursor's colour.
        let label = pixel(after, column: 5.05, row: 2.05)
        #expect(label != pixel(before, column: 5.05, row: 2.05))
        #expect(label.map { NSColor(view.settings.cursor).isClose(to: $0) } == true)
        // The rest of the match is highlighted, and the text away from it is not.
        #expect(pixel(after, column: 9.05, row: 2.05) != pixel(before, column: 9.05, row: 2.05))
        #expect(pixel(after, column: 2.05, row: 2.05) == pixel(before, column: 2.05, row: 2.05))
    }

    @Test func commandClickOnAFileWithALineOpensTheEditorBeside() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-hints-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appending(path: "a.rs"))
        let report = "\u{1b}]7;file://localhost\(folder.path(percentEncoded: true))\u{1b}\\"
        let (view, recorder) = view(report + "a.rs:12:5: error", config: "[links]\neditor = \"nvim +{line} {file}\"")
        let padding = CGFloat(view.settings.padding)
        let click = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: padding + 1.5 * view.cell.width, y: view.bounds.height - padding - 0.5 * view.cell.height),
            modifierFlags: .command, timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        view.mouseDown(with: click)
        let file = folder.appending(path: "a.rs").standardized.path(percentEncoded: false)
        #expect(recorder.tabs == [EditorCommand.launch(["nvim", "+12", file], folder: view.terminal.folder ?? "")])
        // Without an editor, the Finder shows it.
        view.settings = Settings(config: ConfigFile(text: ""))
        view.mouseDown(with: click)
        #expect(recorder.opened == [.reveal(URL(filePath: file))])
        // A file that is not there does nothing.
        let (missing, nothing) = self.view(report + "b.rs:1")
        missing.mouseDown(with: click)
        #expect(nothing.tabs.isEmpty && nothing.opened.isEmpty)
    }

    @Test func shiftCommandHIsTheOnlyItemOnItsKeys() {
        _ = NSApplication.shared
        func items(_ menu: NSMenu) -> [NSMenuItem] { menu.items.flatMap { $0.submenu.map(items) ?? [$0] } }
        let hints = items(ElabravaApp.menu()).filter {
            $0.keyEquivalent.lowercased() == "h" && $0.keyEquivalentModifierMask.contains(.command)
                && ($0.keyEquivalent == "H" || $0.keyEquivalentModifierMask.contains(.shift))
        }
        #expect(hints.map(\.title) == ["Hints"])
    }
}

extension NSColor {
    fileprivate func isClose(to other: NSColor) -> Bool {
        guard let a = usingColorSpace(.sRGB), let b = other.usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.05 && abs(a.greenComponent - b.greenComponent) < 0.05
            && abs(a.blueComponent - b.blueComponent) < 0.05
    }
}
