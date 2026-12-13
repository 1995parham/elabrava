import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The find bar and the matches it draws, with direct calls: no window, no
/// shell, no keyboard.
@MainActor @Suite struct TerminalViewFindTests {
    init() { TerminalFonts.register() }

    /// A view of 60 by 6 cells with `text` written to it.
    private func view(_ text: String) -> TerminalView {
        let view = TerminalView(settings: .standard, environment: [:])
        let padding = CGFloat(Settings.standard.padding)
        view.setFrameSize(NSSize(width: 60 * view.cell.width + 2 * padding, height: 6 * view.cell.height + 2 * padding))
        view.terminal.write(text)
        return view
    }

    /// Whether the pixel near the top left of a cell is the orange of the
    /// current match over the night-sea background, not the background.
    private func isCurrent(_ rep: NSBitmapImageRep, _ view: TerminalView, column: Int, row: Int) -> Bool {
        let padding = CGFloat(Settings.standard.padding)
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        let x = (padding + (CGFloat(column) + 0.15) * view.cell.width) * scale
        let y = (padding + (CGFloat(row) + 0.1) * view.cell.height) * scale
        let color = rep.colorAt(x: Int(x), y: Int(y))!
        return color.redComponent - color.blueComponent > 0.3
    }

    @Test func aPersianMatchIsHighlightedWhereItsLettersShow() {
        // Row 4, below the bar: "دنیا" is in columns 10 to 13 of the
        // program and shows in columns 5 to 8, mirrored in its run.
        let view = view("\r\n\r\n\r\n\r\nhola سلام دنیا")
        view.showFind("دنیا")
        let bar = try! #require(view.findBar)
        #expect(bar.count.stringValue == "1 of 1")
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        for column in 5...8 { #expect(isCurrent(rep, view, column: column, row: 4), "column \(column)") }
        for column in [4, 9, 10, 13] { #expect(!isCurrent(rep, view, column: column, row: 4), "column \(column)") }
    }

    @Test func returnMovesShiftReturnGoesBackAndEscapeCloses() {
        let view = view((1...20).map { "mark \($0)" }.joined(separator: "\r\n"))
        view.showFindBar(nil)
        let bar = try! #require(view.findBar)
        bar.field.stringValue = "Mark 1"
        bar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        // Smart case: "Mark" has an upper-case letter, so nothing matches.
        #expect(bar.count.stringValue == "No matches")
        bar.find("mark 1")
        // mark 1 and mark 10 to mark 19.
        #expect(bar.count.stringValue == "1 of 11")
        #expect(bar.perform(#selector(NSResponder.insertNewline(_:)), shift: false))
        #expect(bar.count.stringValue == "2 of 11")
        #expect(bar.perform(#selector(NSResponder.insertNewline(_:)), shift: true))
        #expect(bar.perform(#selector(NSResponder.insertNewline(_:)), shift: true))
        #expect(bar.count.stringValue == "11 of 11")
        // The oldest, "mark 1", scrolled into view.
        #expect(view.terminal.screen().lines.contains("mark 1"))
        view.findNext(nil)
        #expect(bar.count.stringValue == "1 of 11")
        #expect(!bar.perform(#selector(NSResponder.moveLeft(_:)), shift: false))
        let next = NSMenuItem(title: "Find Next", action: #selector(TerminalView.findNext(_:)), keyEquivalent: "g")
        #expect(view.validateMenuItem(next))
        #expect(bar.perform(#selector(NSResponder.cancelOperation(_:)), shift: false))
        #expect(view.findBar == nil)
        // With the bar closed, ⌘G has nothing to move.
        #expect(!view.validateMenuItem(next))
    }

    @Test func theBarSitsAtTheTopRight() {
        let view = view("hola")
        view.showFind("hola")
        let bar = try! #require(view.findBar)
        #expect(abs(bar.frame.maxX - (view.bounds.width - 6)) < 0.5)
        #expect(bar.frame.minY == 6)
    }

    @Test func aMatchUnderTheBarScrollsOutFromUnderIt() {
        // 30 lines on 6 rows: line 25, at the top of the screen, ends in
        // "needle" at columns 54 to 59, under the bar.
        let lines = (1...30).map { $0 == 25 ? String(repeating: "-", count: 54) + "needle" : "line \($0)" }
        let view = view(lines.joined(separator: "\r\n"))
        #expect(view.terminal.screen().lines.first?.hasSuffix("needle") == true)
        view.showFind("needle")
        #expect(view.findBar?.search.cover?.rows ?? 0 > 0)
        // Scrolled to the middle of the screen, below the bar.
        #expect(view.terminal.screen().lines[3].hasSuffix("needle"))
    }

    @Test func aClickOnTheBarStaysOnTheBar() {
        let view = view("costa brava")
        view.terminal.selectAll()
        view.showFind("costa")
        let bar = try! #require(view.findBar)
        // Between the field and the count. Without a window, the event is in
        // the view's space, from the bottom.
        let point = bar.convert(NSPoint(x: bar.count.frame.minX - 4, y: FindBar.size.height / 2), to: view)
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: point.x, y: view.bounds.height - point.y), modifierFlags: [],
            timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        bar.mouseDown(with: event)
        bar.mouseUp(with: event)
        bar.rightMouseDown(with: event)
        // The click did not reach the terminal, which kept its selection.
        #expect(view.terminal.selectedText == "costa brava")
    }

    @Test func theBarIsOnInteractiveGlassWithConcentricCorners() {
        let view = view("hola")
        view.showFind("hola")
        let bar = try! #require(view.findBar)
        #expect(bar.glass.superview === bar)
        #expect(bar.glass.contentView === bar.content)
        #expect(bar.glass.frame == bar.bounds)
        #expect(bar.content.frame == bar.bounds)
        #expect(bar.field.superview === bar.content)
        #expect(bar.count.superview === bar.content)
        #expect(bar.glass.cornerRadius >= FindBar.radius)
        #expect(bar.glass.effectIsInteractive)
        #expect(bar.cornerConfiguration != nil)
    }

    @Test func aClickOnTheGlassBesideTheControlsStaysOnTheBar() {
        let view = view("costa brava")
        view.terminal.selectAll()
        view.showFind("costa")
        let bar = try! #require(view.findBar)
        // Between the field and the count, on the glass: the view that the
        // hit test finds is inside the bar, and its click goes up the chain
        // to the bar, not to the terminal.
        let point = bar.convert(NSPoint(x: bar.count.frame.minX - 4, y: FindBar.size.height / 2), to: view)
        let hit = try! #require(view.hitTest(view.convert(point, to: view.superview)))
        #expect(hit !== view)
        #expect(hit.isDescendant(of: bar))
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: point.x, y: view.bounds.height - point.y), modifierFlags: [],
            timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        hit.mouseDown(with: event)
        hit.mouseUp(with: event)
        hit.rightMouseDown(with: event)
        hit.otherMouseDown(with: event)
        #expect(view.terminal.selectedText == "costa brava")
    }

    @Test func theRegexToggleSearchesThePatternAndShowsABrokenOne() {
        let view = view("error 12\r\nerror x\r\nerror 345")
        view.showFind("error \\d+")
        let bar = try! #require(view.findBar)
        // Off by default: the text is searched as it is.
        #expect(bar.regexButton.state == .off)
        #expect(bar.regexButton.toolTip?.contains("⌥⌘R") == true)
        #expect(bar.count.stringValue == "No matches")
        bar.regexButton.performClick(nil)
        #expect(bar.regexButton.state == .on)
        #expect(bar.search.regex)
        #expect(bar.count.stringValue == "1 of 2")
        // A pattern that does not compile: no matches, a red field, no crash.
        bar.field.stringValue = "error ("
        bar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        #expect(bar.count.stringValue == "Not valid")
        #expect(bar.field.textColor == .systemRed)
        #expect(bar.field.toolTip != nil)
        bar.regexButton.performClick(nil)
        #expect(bar.count.stringValue == "No matches")
        #expect(bar.field.textColor == .controlTextColor)
    }

    @Test func persianTextIsFoundWithTheArabicLetters() {
        let view = view("\r\n\r\n\r\n\r\nhola كتاب مُحَمَّد")
        view.showFind("کتاب")
        #expect(view.findBar?.count.stringValue == "1 of 1")
        view.showFind("محمد")
        #expect(view.findBar?.count.stringValue == "1 of 1")
        // The control socket's `search` with `regex` turns the toggle on.
        view.showFind("ك.اب", regex: true)
        #expect(view.findBar?.regexButton.state == .on)
        #expect(view.findBar?.count.stringValue == "1 of 1")
    }

    @Test func optionCommandRTogglesTheRegexWhileTheBarHasTheKeys() {
        let view = view("error 12")
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = view
        view.showFindBar(nil)
        let bar = try! #require(view.findBar)
        bar.find("\\d+")
        #expect(bar.count.stringValue == "No matches")
        func key(_ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1, windowNumber: 0, context: nil,
                characters: "®", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: FindBar.regexKeyCode)!
        }
        #expect(bar.hasKeys)
        // The view hands the key to its subviews, the bar among them.
        #expect(view.performKeyEquivalent(with: key([.command, .option])))
        #expect(bar.regexButton.state == .on)
        #expect(bar.count.stringValue == "1 of 1")
        // Other modifiers, or the bar without the keys, leave it.
        #expect(!bar.performKeyEquivalent(with: key([.command])))
        window.makeFirstResponder(view)
        #expect(!bar.performKeyEquivalent(with: key([.command, .option])))
        #expect(bar.regexButton.state == .on)
    }

    @Test func noMenuItemHasOptionCommandR() {
        _ = NSApplication.shared
        func items(_ menu: NSMenu) -> [NSMenuItem] { menu.items.flatMap { $0.submenu.map(items) ?? [$0] } }
        let taken = items(ElabravaApp.menu()).filter {
            $0.keyEquivalent.lowercased() == "r" && $0.keyEquivalentModifierMask.contains(.command)
        }
        #expect(taken.isEmpty)
    }
}
