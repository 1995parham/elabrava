import AppKit
import ElabravaCore
import Foundation
import Testing

@testable import ElabravaUI

/// Copy with Colours, Save History As… and the control socket's `history`
/// in the view: a pasteboard of the test's own, a recorder for the save
/// panel and synthetic text written to the terminal; no window comes
/// forward and no panel shows.
@MainActor @Suite(.serialized) struct TerminalViewExportTests {
    init() {
        TerminalFonts.register()
        _ = NSApplication.shared
    }

    private func view() -> TerminalView {
        let view = TerminalView(settings: .standard, environment: [:])
        let padding = CGFloat(Settings.standard.padding)
        view.setFrameSize(NSSize(width: 30 * view.cell.width + 2 * padding, height: 6 * view.cell.height + 2 * padding))
        view.clipboard.pasteboard = NSPasteboard(name: NSPasteboard.Name("elabrava-test-\(UUID().uuidString)"))
        return view
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "elabrava-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func items(_ menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { $0.submenu.map(items) ?? [$0] }
    }

    @Test func copyWithColoursPutsHTMLThenRTFThenText() throws {
        let view = view()
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.terminal.write("\u{1b}[1;31mrojo\u{1b}[0m سلام <b>")
        let item = NSMenuItem(title: "", action: #selector(TerminalView.copyWithColors(_:)), keyEquivalent: "")
        #expect(!view.validateMenuItem(item))
        view.terminal.selectAll()
        #expect(view.validateMenuItem(item))
        view.copyWithColors(item)
        let pasteboard = view.clipboard.pasteboard
        // The pasteboard adds a UTF-16 copy of the text of its own.
        let types = pasteboard.pasteboardItems?.first?.types ?? []
        #expect(Array(types.prefix(2)) == [.html, .rtf])
        #expect(types.firstIndex(of: .string) ?? 0 > 1)
        let html = try #require(pasteboard.string(forType: .html))
        #expect(html.contains("font-weight: bold;"))
        #expect(html.contains("&lt;b&gt;"))
        #expect(html.contains("font-family: '\(Settings.standard.fontFamily)'"))
        #expect(pasteboard.string(forType: .string) == "rojo سلام <b>")
        // The RTF keeps the text, the bold and the red of the theme.
        let rtf = try #require(pasteboard.data(forType: .rtf))
        let text = try NSAttributedString(
            data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        #expect(text.string.contains("rojo سلام <b>"))
        let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(font?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        let red = try #require((text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)?.usingColorSpace(.sRGB))
        let theme = Settings.standard.palette[1]
        #expect(abs(red.redComponent * 255 - Double(theme.red)) < 2)
        #expect(abs(red.greenComponent * 255 - Double(theme.green)) < 2)
    }

    @Test func aBlocksCopyWithColoursCopiesItsOutput() throws {
        let view = view()
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.terminal.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}ls\r\n\u{1b}]133;C;cmdline_url=ls\u{07}")
        view.terminal.write("\u{1b}[34mdir\u{1b}[0m\r\nfile\r\n\u{1b}]133;D;0\u{07}\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}")
        let block = try #require(view.commandLog.blocks(in: view.terminal).first)
        let menu = try #require(view.blockMenu(block))
        let item = try #require(menu.items.first { $0.title == "Copy with Colours" })
        let titles = menu.items.map(\.title)
        #expect(titles.firstIndex(of: "Copy with Colours") == titles.firstIndex(of: "Copy Output")! + 1)
        #expect(view.validateMenuItem(item))
        view.copyWithColors(item)
        #expect(view.clipboard.pasteboard.string(forType: .string) == "dir\nfile")
        let html = try #require(view.clipboard.pasteboard.string(forType: .html))
        let blue = Settings.standard.palette[4]
        #expect(html.contains(String(format: "color: #%02x%02x%02x;", blue.red, blue.green, blue.blue)))
        #expect(!html.contains("ls"))
    }

    @Test func saveHistoryAsksThenWritesTheFormatChosen() async throws {
        let view = view()
        defer { view.clipboard.pasteboard.releaseGlobally() }
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        view.terminal.write((0..<12).map { "\u{1b}[32mline \($0)\u{1b}[0m" }.joined(separator: "\r\n"))
        var names: [String] = []
        for (format, name) in [(Export.Format.plain, "h.txt"), (.html, "h.html")] {
            let url = folder.appending(path: name)
            view.history.ask = { name, answer in
                names.append(name)
                answer(url, format)
            }
            let result: (URL, String?) = await withCheckedContinuation { done in
                view.history.done = { done.resume(returning: ($0, $1)) }
                view.saveHistory(nil)
            }
            #expect(result.0 == url)
            #expect(result.1 == nil)
        }
        #expect(names == ["History.txt", "History.txt"])
        let plain = try String(contentsOf: folder.appending(path: "h.txt"), encoding: .utf8)
        #expect(plain == (0..<12).map { "line \($0)" }.joined(separator: "\n") + "\n")
        let html = try String(contentsOf: folder.appending(path: "h.html"), encoding: .utf8)
        #expect(html.hasPrefix("<!DOCTYPE html>"))
        #expect(html.contains(">line 0</div>"))
        #expect(html.contains(">line 11</div>"))

        // A cancel writes nothing; a folder that is not there says why.
        view.history.ask = { _, answer in answer(nil, .plain) }
        view.history.done = { _, _ in Issue.record("saved after a cancel") }
        view.saveHistory(nil)
        let missing = folder.appending(path: "none/h.txt")
        view.history.ask = { _, answer in answer(missing, .plain) }
        let failure: String? = await withCheckedContinuation { done in
            view.history.done = { done.resume(returning: $1) }
            view.saveHistory(nil)
        }
        #expect(failure?.hasPrefix("Cannot write in ") == true)
    }

    @Test func theFormatPickerChangesTheTypeAndTheExtension() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "History.txt"
        let picker = HistoryFormatPicker(panel: panel)
        picker.choose(.html)
        #expect(picker.format == .html)
        #expect(panel.nameFieldStringValue == "History.html")
        #expect(panel.allowedContentTypes == [.html])
        picker.choose(.plain)
        #expect(panel.nameFieldStringValue == "History.txt")
        #expect(panel.allowedContentTypes == [.plainText])
    }

    @Test func theMenusHaveTheItemsWithKeysNoOtherItemHas() throws {
        let all = Self.items(ElabravaApp.menu())
        let colors = try #require(all.first { $0.action == #selector(TerminalView.copyWithColors(_:)) })
        #expect(colors.title == "Copy with Colours")
        #expect(colors.keyEquivalent == "C")
        #expect(colors.keyEquivalentModifierMask == [.command, .option])
        let save = try #require(all.first { $0.action == #selector(TerminalView.saveHistory(_:)) })
        #expect(save.title == "Save History As…")
        #expect(save.keyEquivalent == "S")
        #expect(save.keyEquivalentModifierMask == .command)
        /// An item's key as the keyboard presses it: an upper-case key is Shift.
        func chord(_ item: NSMenuItem) -> String {
            var mask = item.keyEquivalentModifierMask
            if item.keyEquivalent != item.keyEquivalent.lowercased() { mask.insert(.shift) }
            return item.keyEquivalent.lowercased() + String(mask.rawValue)
        }
        for item in [colors, save] {
            #expect(all.filter { !$0.keyEquivalent.isEmpty && chord($0) == chord(item) }.count == 1, "\(item.title)")
        }
    }

    @Test func theControlSocketGivesTheHistoryOrWritesIt() async throws {
        let terminals = Terminals()
        let view = view()
        defer { view.clipboard.pasteboard.releaseGlobally() }
        terminals.makeWindow = { _, _, _ in
            let window = TerminalWindow(
                contentRect: NSRect(x: 40, y: 400, width: 500, height: 300), styleMask: [.titled, .closable],
                backing: .buffered, defer: true)
            window.contentView = view
            return (window, view)
        }
        terminals.orderIn = { _, _ in }
        var opened: Control.Response?
        terminals.handle(try Control.parse(#"{"id":1,"method":"open","params":{"window":true}}"#).get()) { opened = $0 }
        let tab = try #require(try opened?.outcome.get()["tab"]?["id"]?.int)
        defer { terminals.handle(try! Control.parse(#"{"id":9,"method":"close","params":{"tab":\#(tab)}}"#).get()) { _ in } }
        view.terminal.write("\r\n\u{1b}[2J\u{1b}[H\u{1b}[31mhola\u{1b}[0m سلام")
        func ask(_ params: String) async throws -> Control.Response {
            let request = try Control.parse(#"{"id":2,"method":"history","params":{"tab":\#(tab)\#(params)}}"#).get()
            return await withCheckedContinuation { done in terminals.handle(request) { done.resume(returning: $0) } }
        }
        let plain = try await ask("").outcome.get()
        #expect(plain["format"] == "plain")
        #expect(plain["text"]?.string?.hasSuffix("hola سلام\n") == true)
        let vt = try await ask(#","format":"vt""#).outcome.get()
        #expect(vt["text"]?.string?.contains("\u{1b}[38;5;1mhola\u{1b}[0m سلام") == true)

        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "h.html").path
        let file = try await ask(#","format":"html","path":"\#(path)""#).outcome.get()
        #expect(file["path"] == .string(path))
        #expect(file["text"] == nil)
        let html = try String(contentsOfFile: path, encoding: .utf8)
        #expect(html.contains("&#1587;&#1604;&#1575;&#1605;"))
        #expect(file["bytes"]?.int == html.utf8.count)
    }
}

extension TerminalViewExportTests {
    /// A view whose history holds `rows` coloured rows with Persian, all selected.
    private func longView(_ rows: Int) -> TerminalView {
        var settings = Settings.standard
        settings.scrollback = 200_000
        let view = TerminalView(settings: settings, environment: [:])
        view.clipboard.pasteboard = NSPasteboard(name: NSPasteboard.Name("elabrava-test-\(UUID().uuidString)"))
        var text = ""
        for row in 0..<rows {
            text += "\u{1b}[3\(row % 8)m\(row)\u{1b}[0m the quick brown fox \u{1b}[1mjumps\u{1b}[0m over سلام دنیا 0123456789\r\n"
        }
        view.terminal.write(text)
        view.terminal.selectAll()
        return view
    }

    @Test func aCopyTooLargeForRTFHasHTMLAndText() {
        let view = longView(12_000)
        defer { view.clipboard.pasteboard.releaseGlobally() }
        view.copyWithColors(nil)
        let types = view.clipboard.pasteboard.pasteboardItems?.first?.types ?? []
        #expect(types.first == .html)
        #expect(!types.contains(.rtf))
        #expect(
            view.clipboard.pasteboard.string(forType: .string)?.hasSuffix(
                "11999 the quick brown fox jumps over سلام دنیا 0123456789") == true)
    }

    /// `ELABRAVA_SPEED=1` prints how long Copy with Colours takes on the
    /// main thread, and how long the RTF takes when an app pastes it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ELABRAVA_SPEED"] != nil))
    func theSpeedOfCopyWithColours() {
        for rows in [1000, 10_000, 100_000] {
            let view = longView(rows)
            defer { view.clipboard.pasteboard.releaseGlobally() }
            let start = ContinuousClock.now
            view.copyWithColors(nil)
            let copied = ContinuousClock.now
            let rtf = view.clipboard.pasteboard.data(forType: .rtf)
            let pasted = ContinuousClock.now
            let html = view.clipboard.pasteboard.data(forType: .html)?.count ?? 0
            print("rows \(rows): HTML \(html) bytes, copy \(copied - start), RTF \(rtf?.count ?? 0) bytes in \(pasted - copied)")
        }
    }
}
