import AppKit
import Carbon.HIToolbox
import ElabravaCore
import Foundation
import Testing

@testable import ElabravaUI

/// The command palette with made events and direct calls: its windows are
/// never ordered in, so nothing shows on the screen and no key is taken.
@MainActor @Suite struct CommandPaletteTests {
    /// Records what the palette's own actions would open.
    final class Recorder: PaletteOpening {
        var opened: [URL] = []
        var revealed: [URL] = []
        func open(_ url: URL) { opened.append(url) }
        func reveal(_ url: URL) { revealed.append(url) }
    }

    let terminals = Terminals()
    let controller: CommandPaletteController
    let recorder = Recorder()
    let folder: URL

    init() {
        _ = NSApplication.shared
        TerminalFonts.register()
        folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-palette-\(UUID().uuidString)")
        controller = CommandPaletteController(terminals: terminals, configURL: folder.appending(path: "elabrava/config.toml"))
        controller.opener = recorder
        let menu = ElabravaApp.menu()
        controller.menu = { menu }
        terminals.makeWindow = { _, _, _ in
            let view = TerminalView(settings: .standard, environment: [:])
            let window = TerminalWindow(
                contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: true)
            window.setTerminal(view, settings: .standard)
            window.makeFirstResponder(view)
            return (window, view)
        }
    }

    private func open(title: String? = nil) -> (NSWindow, TerminalView) {
        let (_, window, view) = terminals.open()!
        if let title { view.terminal.write("\u{1b}]2;\(title)\u{07}") }
        return (window, view)
    }

    /// The lines that ask tmux, once tmux has answered.
    private func tmuxEntries(_ view: TerminalView) async -> [CommandPaletteController.Entry] {
        var entries: [CommandPaletteController.Entry] = []
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            controller.tmuxEntries(for: view) {
                entries = $0
                done.resume()
            }
        }
        return entries
    }

    /// The control socket's `palette`, once it answers.
    private func handle(_ view: TerminalView, text: String, show: Bool?) async -> JSON {
        await withCheckedContinuation { done in controller.handle(view, text: text, show: show) { done.resume(returning: $0) } }
    }

    private func key(
        _ code: Int, _ characters: String, ignoring: String? = nil, flags: NSEvent.ModifierFlags = [], in window: NSWindow
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: ignoring ?? characters, isARepeat: false,
            keyCode: UInt16(code))!
    }

    private func type(_ text: String, in window: NSWindow) {
        for character in text { window.sendEvent(key(0, String(character), in: window)) }
    }

    @Test func shiftCommandPIsTheOnlyItemOnItsKeys() {
        let items = Self.items(ElabravaApp.menu())
        let palette = items.filter {
            $0.keyEquivalent.lowercased() == "p" && $0.keyEquivalentModifierMask.contains(.command)
                && ($0.keyEquivalent == "P" || $0.keyEquivalentModifierMask.contains(.shift))
        }
        #expect(palette.map(\.title) == ["Command Palette…"])
        #expect(palette.first?.action == #selector(ElabravaApp.showCommandPalette(_:)))
    }

    private static func items(_ menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { $0.submenu.map(items) ?? [$0] }
    }

    @Test func itListsTheEnabledMenuItemsTheTabsAndItsOwn() {
        let (_, view) = open(title: "vim")
        _ = open(title: "سلام دنیا")
        let items = controller.entries(for: view).map(\.item)
        let titles = items.map(\.title)
        let bigger = items.first { $0.title == "Bigger" }
        #expect(bigger?.shortcut == "⌘+")
        #expect(bigger?.detail == "View")
        #expect(titles.filter { $0 == "Bigger" }.count == 1)
        #expect(items.first { $0.title == "Close Window" }?.shortcut == "⇧⌘W")
        #expect(titles.contains("Select All"))
        // Find Next is off while the find bar is closed; hidden ⌘1 to ⌘9 and
        // the palette itself are left out.
        #expect(!titles.contains("Find Next"))
        #expect(!titles.contains { $0.hasPrefix("Select Tab") })
        #expect(!titles.contains("Command Palette…"))
        #expect(titles.contains("Go to Tab: vim"))
        #expect(titles.contains("Go to Tab: سلام دنیا"))
        #expect(titles.contains("Open Config File"))
        #expect(titles.contains("Show Config Folder"))
        // With the find bar open, Find Next is there.
        view.terminal.write("costa brava")
        view.showFind("costa")
        #expect(controller.entries(for: view).map(\.item.title).contains("Find Next"))
    }

    @Test(
        .enabled(
            if: ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"].contains {
                FileManager.default.isExecutableFile(atPath: $0)
            })
    ) func everyTmuxWindowIsALineWhileTheTmuxTabsAreOn() async throws {
        let tmux = try #require(
            ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"].first {
                FileManager.default.isExecutableFile(atPath: $0)
            })
        let server = "elabrava-test-\(getpid())-palette-windows"
        let environment = TmuxTabs.outside(ProcessInfo.processInfo.environment)
        func run(_ arguments: String...) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tmux)
            process.arguments = ["-L", server, "-f", "/dev/null"] + arguments
            process.environment = environment
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
        run("new-session", "-d", "-s", "Main", "-n", "first", "exec cat")
        defer {
            run("kill-server")
            let folder = environment["TMUX_TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
            try? FileManager.default.removeItem(atPath: "\(folder)/tmux-\(getuid())/\(server)")
        }
        run("new-window", "-t", "Main", "-n", "second", "exec cat")
        controller.tmux = { (tmux, environment, server) }
        let (_, view) = open(title: "zsh")
        // With the tabs off there is no window line.
        #expect(await !tmuxEntries(view).contains { $0.item.id.hasPrefix("tmux-window:") })
        var shown: [String] = []
        controller.showTmuxWindow = { { shown.append($0.target) } }
        let lines = await tmuxEntries(view).filter { $0.item.id.hasPrefix("tmux-window:") }
        #expect(lines.map(\.item.title) == ["Main: 0 first", "Main: 1 second"])
        lines.last?.run()
        #expect(shown == ["=Main:1"])
        #expect(controller.entries(for: view).contains { $0.item.id == "palette:tmux-search" })
        // The palette opens at once, with no wait for tmux, and its lines
        // join it when tmux answers.
        let palette = controller.show(in: view, query: "second", focus: false)
        #expect(!palette.items.contains { $0.id.hasPrefix("tmux-window:") })
        let start = Date()
        while !palette.items.contains(where: { $0.id.hasPrefix("tmux-window:") }), Date().timeIntervalSince(start) < 30 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(palette.rows.first?.item.title == "Main: 1 second")
        #expect(palette.field.stringValue == "second")
        // The control socket's answer has them too.
        view.closePalette()
        let answer = await handle(view, text: "first", show: nil)
        #expect(answer["items"]?.array?.first?["title"] == "Main: 0 first")
    }

    @Test func commandSlashIsTheOnlyItemOnItsKeys() {
        let items = Self.items(ElabravaApp.menu()).filter {
            $0.keyEquivalent == "/" && $0.keyEquivalentModifierMask.contains(.command)
        }
        #expect(items.map(\.title) == ["Keyboard Shortcuts"])
        #expect(items.first?.action == #selector(ElabravaApp.showKeyboardShortcuts(_:)))
    }

    @Test func theKeyboardShortcutsListOnlyLinesWithAKeyTheBindingsFirst() throws {
        controller.tmux = { nil }
        let (window, view) = open()
        var settings = Settings.standard
        settings.keyBindings = KeyBindings.read([("cmd+shift+w", "text:adiós"), ("ctrl+left", "none")]).0
        view.settings = settings
        let palette = controller.showHelp(in: view, focus: true)
        #expect(window.firstResponder === palette.field.currentEditor())
        #expect(palette.field.placeholderString == KeyHelp.placeholder)
        let items = palette.items
        #expect(items.allSatisfy { !$0.shortcut.isEmpty })
        #expect(items.prefix(2).map(\.title) == ["text:adiós", "Give the Key to the Program"])
        #expect(items.prefix(2).map(\.shortcut) == ["⇧⌘W", "⌃←"])
        // The binding takes ⇧⌘W from Close Window; the hidden ⌘1 to ⌘9 and
        // ⌘= are there, the tabs are not. (The app delegate's items, such as
        // Command Palette…, need the app, which a test does not have.)
        #expect(!items.contains { $0.title == "Close Window" })
        #expect(items.contains { $0.title == "Select Tab 9" && $0.shortcut == "⌘9" })
        #expect(items.filter { $0.title == "Bigger" }.map(\.shortcut) == ["⌘+", "⌘="])
        #expect(items.contains { $0.title == "Select All" && $0.shortcut == "⌘A" })
        #expect(!items.contains { $0.id.hasPrefix("tab:") })
        // A pick runs the binding as its key would.
        var sent = Data()
        view.keyBindings.output = { sent += $0 }
        type("adiós", in: window)
        window.sendEvent(key(kVK_Return, "\r", in: window))
        #expect(view.commandPalette == nil)
        #expect(String(decoding: sent, as: UTF8.self) == "adiós")
        // ⌘/ closes the keys' view, and the palette gives way to it.
        controller.toggleHelp(in: view)
        #expect(view.commandPalette?.field.placeholderString == KeyHelp.placeholder)
        controller.toggleHelp(in: view)
        #expect(view.commandPalette == nil)
        controller.show(in: view, focus: true)
        controller.toggleHelp(in: view)
        #expect(view.commandPalette?.field.placeholderString == KeyHelp.placeholder)
    }

    @Test func typingFiltersAndReturnRunsAndGivesTheKeysBack() {
        let (window, view) = open()
        controller.toggle(in: view)
        let palette = try! #require(view.commandPalette)
        #expect(window.firstResponder === palette.field.currentEditor())
        type("zoom in", in: window)
        #expect(palette.field.stringValue == "zoom in")
        #expect(palette.rows.first?.item.title == "Bigger")
        let size = view.fontSize
        window.sendEvent(key(kVK_Return, "\r", in: window))
        #expect(view.commandPalette == nil)
        #expect(view.fontSize > size)
        #expect(window.firstResponder === view)
        // The next opening shows the last used first.
        controller.toggle(in: view)
        #expect(view.commandPalette?.rows.first?.item.title == "Bigger")
    }

    @Test func arrowsMoveRoundAndEscapeCloses() {
        let (window, view) = open()
        controller.show(in: view, focus: true)
        let palette = try! #require(view.commandPalette)
        #expect(palette.selected == 0)
        window.sendEvent(key(kVK_DownArrow, "\u{F701}", flags: [.numericPad, .function], in: window))
        window.sendEvent(key(kVK_DownArrow, "\u{F701}", flags: [.numericPad, .function], in: window))
        #expect(palette.selected == 2)
        window.sendEvent(key(kVK_UpArrow, "\u{F700}", flags: [.numericPad, .function], in: window))
        #expect(palette.selected == 1)
        for _ in 0..<2 { window.sendEvent(key(kVK_UpArrow, "\u{F700}", flags: [.numericPad, .function], in: window)) }
        #expect(palette.selected == palette.rows.count - 1)
        window.sendEvent(key(kVK_Escape, "\u{1b}", in: window))
        #expect(view.commandPalette == nil)
        #expect(window.firstResponder === view)
        // The terminal has the keys again: a letter goes to the program,
        // not to a field that is gone.
        #expect(!(window.firstResponder is NSTextView))
    }

    @Test func aClickRunsTheLineUnderIt() {
        let (window, view) = open()
        controller.show(in: view, query: "smaller", focus: true)
        let palette = try! #require(view.commandPalette)
        palette.layoutSubtreeIfNeeded()
        let size = view.fontSize
        let rect = palette.table.rect(ofRow: 0)
        let point = palette.table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        palette.table.mouseDown(with: event)
        #expect(view.commandPalette == nil)
        #expect(view.fontSize < size)
        #expect(window.firstResponder === view)
    }

    @Test func aClickBesideTheListStaysOnThePalette() {
        let (_, view) = open()
        view.terminal.write("costa brava")
        view.terminal.selectAll()
        controller.show(in: view, focus: true)
        let palette = try! #require(view.commandPalette)
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1)!
        palette.mouseDown(with: event)
        palette.mouseUp(with: event)
        #expect(view.terminal.selectedText == "costa brava")
        #expect(view.commandPalette != nil)
    }

    @Test func aPersianTabIsFoundAndHighlightedOnItsLetters() {
        let (_, view) = open(title: "vim")
        _ = open(title: "سلام دنیا")
        controller.show(in: view, query: "دنیا", focus: false)
        let palette = try! #require(view.commandPalette)
        let row = try! #require(palette.rows.first)
        #expect(row.item.title == "Go to Tab: سلام دنیا")
        let cell = try! #require(palette.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? PaletteCell)
        let title = cell.title.attributedStringValue
        let range = (title.string as NSString).range(of: "دنیا")
        var effective = NSRange()
        let color = title.attribute(.foregroundColor, at: range.location, effectiveRange: &effective) as? NSColor
        #expect(effective == range)
        #expect(color == NSColor(Settings.standard.cursor))
        // The control socket's `palette` did not take the keys.
        #expect(view.window?.firstResponder === view)
    }

    @Test func goToTabSelectsThatTab() {
        let (first, view) = open(title: "uno")
        let (second, _) = open(title: "dos")
        second.addTabbedWindow(first, ordered: .above)
        controller.show(in: view, query: "dos", focus: true)
        #expect(view.commandPalette?.rows.first?.item.id == "tab:2")
        #expect(view.commandPalette?.perform(#selector(NSResponder.insertNewline(_:))) == true)
        #expect(first.tabGroup?.selectedWindow === second)
    }

    @Test func openConfigFileWritesTheTemplateFirst() throws {
        let (_, view) = open()
        defer { try? FileManager.default.removeItem(at: folder) }
        controller.show(in: view, query: "open config", focus: false)
        #expect(view.commandPalette?.rows.first?.item.id == "palette:open-config")
        view.closePalette()
        pick("palette:show-config", in: view)
        #expect(recorder.revealed.map(\.standardizedFileURL.path) == [folder.appending(path: "elabrava").path])
        pick("palette:open-config", in: view)
        let url = folder.appending(path: "elabrava/config.toml")
        #expect(recorder.opened == [url])
        #expect(try String(contentsOf: url, encoding: .utf8) == ConfigFile.template)
        pick("palette:show-config", in: view)
        #expect(recorder.revealed.last == url)
        #expect(controller.history.ids.first == "palette:show-config")
    }

    /// Opens the palette over `view` and picks the item `id` in it.
    private func pick(_ id: String, in view: TerminalView) {
        let palette = controller.show(in: view, focus: false)
        palette.pick(palette.rows.firstIndex { $0.item.id == id } ?? -1)
    }

    @Test func eachPaletteRunsItsOwnWindowsActions() async {
        let (first, one) = open()
        let (_, two) = open()
        let size = one.fontSize
        // The person's palette in the first window, then an agent's in the
        // second: a pick in the first still zooms the first.
        controller.show(in: one, query: "bigger", focus: true)
        _ = await handle(two, text: "smaller", show: true)
        first.sendEvent(key(kVK_Return, "\r", in: first))
        #expect(one.fontSize > size)
        #expect(two.fontSize == size)
        #expect(two.commandPalette != nil)
        // And the other way: a pick in the second, now that the first opened
        // again, zooms the second.
        controller.show(in: one, query: "bigger", focus: true)
        two.commandPalette?.pick(0)
        #expect(two.fontSize < size)
        #expect(one.fontSize > size)
    }

    @Test func theWheelAndTheMotionOverThePaletteDoNotReachTheTerminal() {
        let (_, view) = open()
        view.terminal.write((1...200).map { "line \($0)" }.joined(separator: "\r\n"))
        var sent = ""
        view.pointer.output = { sent += String(decoding: $0, as: UTF8.self) }
        controller.show(in: view, focus: true)
        let palette = try! #require(view.commandPalette)
        let top = view.terminal.screen().lines.first
        let wheel = NSEvent(
            cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 5, wheel2: 0, wheel3: 0)!)!
        // The field passes the wheel up the chain, to the palette.
        palette.field.scrollWheel(with: wheel)
        #expect(view.terminal.screen().lines.first == top)
        // A program in any-event tracking gets no motion over the palette,
        // and still gets it beside the palette.
        view.terminal.write("\u{1b}[?1003h\u{1b}[?1006h")
        let over = view.convert(NSPoint(x: palette.frame.midX, y: palette.frame.midY), to: nil)
        view.mouseMoved(with: move(to: over, in: view))
        #expect(sent.isEmpty)
        let lastRow = view.rowRect(view.rows - 1)
        #expect(!palette.frame.intersects(lastRow))
        let beside = view.convert(NSPoint(x: lastRow.midX, y: lastRow.midY), to: nil)
        view.mouseMoved(with: move(to: beside, in: view))
        #expect(!sent.isEmpty)
    }

    private func move(to point: NSPoint, in view: TerminalView) -> NSEvent {
        NSEvent.mouseEvent(
            with: .mouseMoved, location: point, modifierFlags: [], timestamp: 1,
            windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
    }

    @Test func shiftCommandPOpensOverTheKeyWindowAndClosesFromTheField() {
        let app = ElabravaApp()
        let menu = ElabravaApp.menu()
        app.palette.menu = { menu }
        app.terminals.makeWindow = terminals.makeWindow
        let (_, _, one) = app.terminals.open()!
        let (_, second, two) = app.terminals.open()!
        app.keyWindow = { second }
        let previous = NSApp.delegate
        NSApp.delegate = app
        defer { NSApp.delegate = previous }
        let shiftCommandP = key(kVK_ANSI_P, "P", flags: [.command, .shift], in: second)
        #expect(menu.performKeyEquivalent(with: shiftCommandP))
        #expect(two.commandPalette != nil)
        #expect(one.commandPalette == nil)
        let palette = try! #require(two.commandPalette)
        #expect(second.firstResponder === palette.field.currentEditor())
        // The field does not take ⇧⌘P, so it reaches the menu and closes the
        // palette.
        #expect(!second.performKeyEquivalent(with: shiftCommandP))
        #expect(menu.performKeyEquivalent(with: shiftCommandP))
        #expect(two.commandPalette == nil)
        #expect(second.firstResponder === two)
    }

    @Test func controlPAndNAndThePageKeysMove() {
        let (window, view) = open()
        controller.show(in: view, focus: true)
        let palette = try! #require(view.commandPalette)
        #expect(palette.rows.count > CommandPalette.visibleRows + 1)
        window.sendEvent(key(kVK_ANSI_N, "\u{0e}", ignoring: "n", flags: .control, in: window))
        window.sendEvent(key(kVK_ANSI_N, "\u{0e}", ignoring: "n", flags: .control, in: window))
        #expect(palette.selected == 2)
        window.sendEvent(key(kVK_ANSI_P, "\u{10}", ignoring: "p", flags: .control, in: window))
        #expect(palette.selected == 1)
        window.sendEvent(key(kVK_PageDown, "\u{F72D}", flags: .function, in: window))
        #expect(palette.selected == 1 + CommandPalette.visibleRows)
        // Page Down stops at the last line.
        window.sendEvent(key(kVK_PageDown, "\u{F72D}", flags: .function, in: window))
        #expect(palette.selected == palette.rows.count - 1)
        window.sendEvent(key(kVK_PageUp, "\u{F72C}", flags: .function, in: window))
        #expect(palette.selected == palette.rows.count - 1 - CommandPalette.visibleRows)
        window.sendEvent(key(kVK_PageUp, "\u{F72C}", flags: .function, in: window))
        #expect(palette.selected == 0)
        // The field kept the keys and took no letter.
        #expect(palette.field.stringValue.isEmpty)
        #expect(window.firstResponder === palette.field.currentEditor())
    }

    @Test func theControlSocketShowsRanksAndCloses() async {
        let (_, view) = open()
        let shown = await handle(view, text: "smaller", show: true)
        #expect(shown["open"] == true)
        #expect(shown["items"]?.array?.first?["title"] == "Smaller")
        #expect(view.commandPalette?.field.stringValue == "smaller")
        #expect(view.window?.firstResponder === view)
        let closed = await handle(view, text: "actual", show: false)
        #expect(closed["open"] == false)
        #expect(closed["items"]?.array?.first?["title"] == "Actual Size")
        #expect(view.commandPalette == nil)
    }

    @Test func itIsOnInteractiveGlassWithConcentricCorners() {
        let (_, view) = open()
        controller.show(in: view, focus: true)
        let palette = try! #require(view.commandPalette)
        palette.layoutSubtreeIfNeeded()
        #expect(palette.glass.superview === palette)
        #expect(palette.glass.contentView === palette.content)
        #expect(palette.content.frame == palette.bounds)
        for item in [palette.field, palette.empty] { #expect(item.superview === palette.content) }
        #expect(palette.table.isDescendant(of: palette.content))
        #expect(palette.glass.cornerRadius >= CommandPalette.radius)
        #expect(palette.glass.effectIsInteractive)
        #expect(palette.cornerConfiguration != nil)
        // The glass takes the largest effective radius, never one under
        // the palette's own.
        palette.viewDidChangeEffectiveCornerRadii()
        let radii = try! #require(palette.effectiveCornerRadii)
        let largest = max(radii.topLeft, radii.topRight, radii.bottomLeft, radii.bottomRight)
        #expect(palette.glass.cornerRadius == largest)
        #expect(min(radii.topLeft, radii.topRight, radii.bottomLeft, radii.bottomRight) >= CommandPalette.radius)
    }

    @Test func aClickAndTheWheelOnTheGlassDoNotReachTheTerminal() {
        let (window, view) = open()
        view.terminal.write((1...200).map { "line \($0)" }.joined(separator: "\r\n"))
        view.terminal.selectAll()
        let selected = view.terminal.selectedText
        controller.show(in: view, focus: true)
        let palette = try! #require(view.commandPalette)
        palette.layoutSubtreeIfNeeded()
        let top = view.terminal.screen().lines.first
        // Left of the field, on the glass: the hit view is inside the
        // palette, and its events go up the chain to the palette.
        let point = palette.convert(NSPoint(x: 4, y: CommandPalette.header / 2), to: view)
        let hit = try! #require(view.hitTest(view.convert(point, to: view.superview)))
        #expect(hit.isDescendant(of: palette))
        let click = NSEvent.mouseEvent(
            with: .leftMouseDown, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 1,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        hit.mouseDown(with: click)
        hit.mouseUp(with: click)
        hit.rightMouseDown(with: click)
        let wheel = NSEvent(
            cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 5, wheel2: 0, wheel3: 0)!)!
        hit.scrollWheel(with: wheel)
        #expect(view.terminal.selectedText == selected)
        #expect(view.terminal.screen().lines.first == top)
        #expect(view.commandPalette != nil)
    }
}
