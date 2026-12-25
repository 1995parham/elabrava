import AppKit
import ElabravaCore
import Foundation
import Testing

@testable import ElabravaUI

/// Command blocks in the view, with events made in the test: no window, no
/// shell (the shell's marks are written to the terminal), a pasteboard of
/// the test's own, and recorders for the menu, Run Again's keys and Ask
/// Agent's tab.
@MainActor @Suite struct TerminalViewCommandBlocksTests {
    init() {
        TerminalFonts.register()
        _ = NSApplication.shared
    }

    @MainActor final class Recorder {
        var menus: [NSMenu] = []
        var typed = Data()
        var agents: [CommandBlockAgent.Launch] = []
        var program = Data()
    }

    /// A view of 30 by 8 cells that ran `ls` (rows 0 to 2, exit 0) and
    /// `false` (row 3, exit 1), and shows a third prompt on row 4; its
    /// window is in front when `inFront`.
    private func view(settings: Settings = .standard, inFront: Bool = true) -> (TerminalView, Recorder) {
        let view = TerminalView(settings: settings, environment: [:])
        let padding = CGFloat(settings.padding)
        view.setFrameSize(NSSize(width: 30 * view.cell.width + 2 * padding, height: 8 * view.cell.height + 2 * padding))
        for (command, output, exit) in [("ls", "a.txt\r\nسلام.txt\r\n", 0), ("false", "", 1)] {
            view.terminal.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}\(command)\r\n\u{1b}]133;C;cmdline_url=\(command)\u{07}")
            view.terminal.write(output + "\u{1b}]133;D;\(exit)\u{07}")
        }
        view.terminal.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}")
        let recorder = Recorder()
        view.pointerShapes.inFront = { _ in inFront }
        view.pointerShapes.show = { _ in }
        view.blocks.showMenu = { menu, _, _ in recorder.menus.append(menu) }
        view.blocks.input = { recorder.typed.append($0) }
        view.blocks.openAgent = { recorder.agents.append($0) }
        view.pointer.output = { recorder.program.append($0) }
        return (view, recorder)
    }

    /// A point of the view at row `row`, `x` points from its left edge.
    private func point(_ view: TerminalView, x: CGFloat, row: Int) -> NSPoint {
        NSPoint(x: x, y: CGFloat(view.settings.padding) + (CGFloat(row) + 0.5) * view.cell.height)
    }

    /// The left padding, where the bar is.
    private func gutter(_ view: TerminalView) -> CGFloat {
        CGFloat(view.settings.padding) - PromptMarkStyle.gap - BlockBarStyle.width / 2
    }

    /// A mouse event of `type` at `point` of the view, which is in no window.
    private func event(_ type: NSEvent.EventType, _ view: TerminalView, at point: NSPoint, flags: NSEvent.ModifierFlags = [])
        -> NSEvent
    {
        NSEvent.mouseEvent(
            with: type, location: NSPoint(x: point.x, y: view.bounds.height - point.y), modifierFlags: flags, timestamp: 1,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func picture(_ view: TerminalView) -> NSBitmapImageRep {
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    /// The colour at `point` of the view, as (red, green, blue).
    private func color(_ rep: NSBitmapImageRep, _ view: TerminalView, at point: NSPoint) -> [Double] {
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        let color = rep.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))!.usingColorSpace(.sRGB)!
        return [Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent)]
    }

    @Test func thePointerOverABlockDrawsItsBarByItsStatus() {
        let (view, _) = view()
        let plain = color(picture(view), view, at: point(view, x: gutter(view), row: 1))
        view.mouseMoved(with: event(.mouseMoved, view, at: point(view, x: 100, row: 1)))
        #expect(view.blocks.hovered == view.commandLog.blocks(in: view.terminal)[0].id)
        #expect(view.blocks.drawnRows == 0...2)
        let drawn = picture(view)
        // Green beside every row of `ls`, from its prompt to its last line.
        for row in 0...2 {
            let green = color(drawn, view, at: point(view, x: gutter(view), row: row))
            #expect(green[1] > green[0] + 0.2, "row \(row)")
        }
        #expect(color(drawn, view, at: point(view, x: gutter(view), row: 5)) == plain)
        // `false` failed: red.
        view.mouseMoved(with: event(.mouseMoved, view, at: point(view, x: 100, row: 3)))
        let red = color(picture(view), view, at: point(view, x: gutter(view), row: 3))
        #expect(red[0] > red[1] + 0.25)
        // Below the last block, and out of the view, there is none.
        view.mouseMoved(with: event(.mouseMoved, view, at: point(view, x: 100, row: 6)))
        #expect(view.blocks.hovered == nil)
        view.mouseMoved(with: event(.mouseMoved, view, at: point(view, x: 100, row: 1)))
        view.mouseExited(with: event(.mouseMoved, view, at: .zero))
        #expect(view.blocks.hovered == nil)
        #expect(color(picture(view), view, at: point(view, x: gutter(view), row: 1)) == plain)
    }

    @Test func theBarShowsOnlyInFrontOnThePrimaryScreenWithBlocksOn() {
        let (behind, _) = view(inFront: false)
        behind.mouseMoved(with: event(.mouseMoved, behind, at: point(behind, x: 100, row: 1)))
        #expect(behind.blocks.hovered == nil)

        var off = Settings.standard
        off.commandBlocks = false
        let (plain, _) = view(settings: off)
        plain.mouseMoved(with: event(.mouseMoved, plain, at: point(plain, x: 100, row: 1)))
        #expect(plain.blocks.hovered == nil)

        let (view, _) = view()
        view.mouseMoved(with: event(.mouseMoved, view, at: point(view, x: 100, row: 1)))
        #expect(view.blocks.hovered != nil)
        // A full-screen program: its output takes the bar away.
        view.output(Data("less\r\n\u{1b}]133;C;cmdline_url=less\u{07}\u{1b}[?1049hthe pager".utf8))
        #expect(view.blocks.hovered == nil)
        view.mouseMoved(with: event(.mouseMoved, view, at: point(view, x: 100, row: 1)))
        #expect(view.blocks.hovered == nil)

        // Over the find bar there is none.
        let (found, _) = self.view()
        found.showFindBar(nil)
        let bar = try! #require(found.findBar)
        found.mouseMoved(with: event(.mouseMoved, found, at: NSPoint(x: bar.frame.midX, y: bar.frame.midY)))
        #expect(found.blocks.hovered == nil)
    }

    /// The picture after drawing only the bar's strips equals a full drawing.
    @Test func theBarRedrawsOnlyItsStripAndMatchesAFullDrawing() {
        let (view, _) = view()
        let before = picture(view)
        view.mouseMoved(with: event(.mouseMoved, view, at: point(view, x: 100, row: 1)))
        let rows = try! #require(view.blocks.drawnRows)
        let strip = view.blockBarRect(rows)
        #expect(strip.maxX < CGFloat(view.settings.padding))
        paint(view, strip, onto: before)
        #expect(differences(before, picture(view)) == 0)
        view.mouseExited(with: event(.mouseMoved, view, at: .zero))
        paint(view, strip, onto: before)
        #expect(differences(before, picture(view)) == 0)
    }

    /// Draws only `rect` of `view` onto `picture` at its place.
    private func paint(_ view: TerminalView, _ rect: CGRect, onto picture: NSBitmapImageRep) {
        let part = view.bitmapImageRepForCachingDisplay(in: rect)!
        view.cacheDisplay(in: rect, to: part)
        let scale = CGFloat(picture.pixelsWide) / view.bounds.width
        let left = Int((rect.minX * scale).rounded()), top = Int((rect.minY * scale).rounded())
        for y in 0..<part.pixelsHigh where top + y < picture.pixelsHigh {
            for x in 0..<part.pixelsWide where left + x < picture.pixelsWide {
                picture.setColor(part.colorAt(x: x, y: y)!, atX: left + x, y: top + y)
            }
        }
    }

    private func differences(_ one: NSBitmapImageRep, _ other: NSBitmapImageRep) -> Int {
        var count = 0
        for y in 0..<other.pixelsHigh {
            for x in 0..<other.pixelsWide where one.colorAt(x: x, y: y) != other.colorAt(x: x, y: y) { count += 1 }
        }
        return count
    }

    @Test func aClickOnTheBarOrARightClickInTheBlockShowsItsMenu() throws {
        let (view, recorder) = view()
        view.mouseDown(with: event(.leftMouseDown, view, at: point(view, x: gutter(view), row: 2)))
        view.mouseUp(with: event(.leftMouseUp, view, at: point(view, x: gutter(view), row: 2)))
        let menu = try #require(recorder.menus.last)
        #expect(menu.items[1].title.hasPrefix("Exit status 0 · "))
        #expect(
            menu.items.map(\.title).filter { $0 != menu.items[1].title } == [
                "ls", "", "Copy Command", "Copy Output", "Copy with Colours", "Copy Command and Output", "Copy as Markdown", "",
                "Select Output", "Run Again",
            ])
        #expect(!menu.items[0].isEnabled)
        #expect(menu.items.compactMap { $0.representedObject as? Int }.allSatisfy { $0 == view.finishedBlock(0).id })
        // The click selected nothing.
        #expect(view.terminal.selectionRange == nil)

        // A right click anywhere in `false`'s row.
        view.rightMouseDown(with: event(.rightMouseDown, view, at: point(view, x: 150, row: 3)))
        #expect(recorder.menus.count == 2)
        #expect(recorder.menus.last?.items.first?.title == "false")
        #expect(recorder.menus.last?.items[1].title.hasPrefix("Exit status 1") == true)
        // Not on the prompt that waits, and not in the text with a left click.
        view.rightMouseDown(with: event(.rightMouseDown, view, at: point(view, x: 150, row: 4)))
        view.mouseDown(with: event(.leftMouseDown, view, at: point(view, x: 150, row: 1)))
        view.mouseUp(with: event(.leftMouseUp, view, at: point(view, x: 150, row: 1)))
        #expect(recorder.menus.count == 2)
    }

    @Test func aProgramThatAskedForTheMouseGetsTheClicks() {
        let (view, recorder) = view()
        view.terminal.write("\u{1b}[?1000h")
        view.rightMouseDown(with: event(.rightMouseDown, view, at: point(view, x: 150, row: 1)))
        view.mouseDown(with: event(.leftMouseDown, view, at: point(view, x: gutter(view), row: 1)))
        #expect(recorder.menus.isEmpty)
        #expect(!recorder.program.isEmpty)
        // Option keeps the click for the app, as for a selection.
        view.rightMouseDown(with: event(.rightMouseDown, view, at: point(view, x: 150, row: 1), flags: .option))
        #expect(recorder.menus.count == 1)
    }

    @Test func theMenusItemsActOnTheirBlock() throws {
        let (view, recorder) = view()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("elabrava-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        view.clipboard.pasteboard = pasteboard
        let menu = try #require(view.blockMenu(view.finishedBlock(0)))
        let run = { (title: String) in
            let item = menu.items.first { $0.title == title }!
            #expect(view.validateMenuItem(item), "\(title)")
            _ = (item.target as AnyObject).perform(item.action, with: item)
            return pasteboard.string(forType: .string)
        }
        #expect(run("Copy Command") == "ls")
        #expect(run("Copy Output") == "a.txt\nسلام.txt")
        #expect(run("Copy Command and Output") == "ls\na.txt\nسلام.txt")
        #expect(run("Copy as Markdown")?.hasSuffix("```text\na.txt\nسلام.txt\n```\n") == true)
        _ = run("Select Output")
        #expect(view.terminal.selectedText == "a.txt\nسلام.txt")
        // Run Again shows the command first; a no types nothing.
        var asked: [String] = []
        var agrees = false
        view.pasteGuard.ask = { question, answer in
            asked.append(question.preview)
            answer(agrees)
        }
        _ = run("Run Again")
        #expect(asked == ["ls"])
        #expect(recorder.typed.isEmpty)
        agrees = true
        _ = run("Run Again")
        #expect(recorder.typed == Data("ls\r".utf8))
        // Something typed while the question shows: nothing runs.
        view.pasteGuard.ask = { _, answer in
            view.terminal.write("y")
            answer(true)
            view.terminal.write("\u{8} \u{8}")
        }
        _ = run("Run Again")
        #expect(recorder.typed == Data("ls\r".utf8))

        // With something typed at the prompt, Run Again is off.
        view.terminal.write("x")
        let again = menu.items.first { $0.title == "Run Again" }!
        #expect(!view.validateMenuItem(again))
        view.runCommandAgain(again)
        #expect(recorder.typed == Data("ls\r".utf8))
        // `false` printed nothing: no output to copy.
        let quiet = try #require(view.blockMenu(view.finishedBlock(1)))
        #expect(!view.validateMenuItem(quiet.items.first { $0.title == "Copy Output" }!))
        #expect(view.validateMenuItem(quiet.items.first { $0.title == "Copy Command" }!))
    }

    @Test func askAgentOpensATabWithTheBlock() throws {
        var settings = Settings.standard
        settings.commandAgent = "claude"
        let (view, recorder) = view(settings: settings)
        let menu = try #require(view.blockMenu(view.finishedBlock(1)))
        #expect(menu.items.map(\.title).suffix(2) == ["", "Ask Agent"])
        let ask = menu.items.last!
        #expect(view.validateMenuItem(ask))
        view.askAgentAboutCommand(ask)
        let launch = try #require(recorder.agents.first)
        #expect(launch.command == #"env -u ELABRAVA_AGENT_PROMPT claude "$ELABRAVA_AGENT_PROMPT""#)
        let prompt = try #require(launch.environment[CommandBlockAgent.variable])
        #expect(prompt.contains("exit status 1"))
        #expect(prompt.contains("```sh\nfalse\n```"))
        // The Edit menu's item asks about the last command, `false`.
        view.askAgentAboutCommand(nil)
        #expect(recorder.agents.last == launch)

        // With no agent there is no item, and the Edit menu's is off.
        let (plain, _) = self.view()
        #expect(!(plain.blockMenu(plain.finishedBlock(0))?.items.map(\.title).contains("Ask Agent") ?? true))
        let item = NSMenuItem(title: "", action: #selector(TerminalView.askAgentAboutCommand(_:)), keyEquivalent: "")
        #expect(!plain.validateMenuItem(item))
    }

    @Test func theEditMenuHasTheLastCommandsItems() {
        let edit = NSMenu(title: "Edit")
        ElabravaApp.addCommandOutputItems(to: edit)
        #expect(
            edit.items.map(\.title) == [
                "Copy Output of Last Command", "Select Output of Last Command", "Copy Last Command",
                "Copy Last Command and Output", "Copy Last Command as Markdown", "Run Last Command Again",
                "Ask Agent About Last Command",
            ])
        let main = NSMenu()
        let holder = NSMenuItem()
        holder.submenu = edit
        main.addItem(holder)
        ElabravaApp.showAgentItem(.standard, in: main)
        #expect(edit.items.last?.isHidden == true)
        var settings = Settings.standard
        settings.commandAgent = "claude"
        ElabravaApp.showAgentItem(settings, in: main)
        #expect(edit.items.last?.isHidden == false)
    }
}

extension TerminalView {
    /// The finished command `index` from the oldest, as a block.
    fileprivate func finishedBlock(_ index: Int) -> CommandBlock { commandLog.blocks(in: terminal)[index] }
}
