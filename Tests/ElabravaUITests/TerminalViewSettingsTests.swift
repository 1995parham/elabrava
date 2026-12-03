import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// Settings that change while a terminal runs: no window, no shell.
@MainActor @Suite struct TerminalViewSettingsTests {
    init() { TerminalFonts.register() }

    private func settings(_ text: String) -> Settings { Settings(config: ConfigFile(text: text)) }

    @Test func aBiggerFontGivesFewerColumnsInTheSameView() {
        let view = TerminalView(settings: settings("[font]\nsize = 12.0\n"), environment: [:])
        view.setFrameSize(NSSize(width: 800, height: 400))
        let (columns, rows, cell) = (view.columns, view.rows, view.cell)
        view.apply(settings("[font]\nsize = 24.0\n[window]\npadding = 0\n"))
        #expect(view.cell.width > cell.width)
        #expect(view.columns < columns)
        #expect(view.rows < rows)
        #expect(view.frame.size == NSSize(width: 800, height: 400))
        #expect(view.columns == Int(800 / view.cell.width))
    }

    @Test func theThemeChangesTheColoursAndKeepsTheText() {
        let view = TerminalView(settings: settings("[theme]\nmode = \"dark\"\n"), environment: [:])
        view.setFrameSize(NSSize(width: 400, height: 200))
        view.terminal.write("hola\r\n\u{1b}[31mrojo")
        #expect(view.terminal.screen().background == Theme.night.background)
        let red = view.terminal.screen().rows[1][0].foreground
        #expect(red == Theme.night.palette[1])

        view.apply(settings("[theme]\nmode = \"light\"\n"))
        let screen = view.terminal.screen()
        #expect(screen.background == Theme.day.background)
        #expect(screen.rows[0][0].foreground == Theme.day.foreground)
        #expect(screen.rows[1][0].foreground == Theme.day.palette[1])
        #expect(screen.lines.prefix(2) == ["hola", "rojo"])
    }

    @Test func aColourAProgramSetStays() {
        let view = TerminalView(settings: settings("[theme]\nmode = \"dark\"\n"), environment: [:])
        view.setFrameSize(NSSize(width: 400, height: 200))
        // OSC 11: the program's own background.
        view.terminal.write("\u{1b}]11;rgb:12/34/56\u{1b}\\")
        view.apply(settings("[theme]\nmode = \"light\"\n"))
        #expect(view.terminal.screen().background == RGB(hex: "#123456"))
    }

    @Test func aWindowTakesTheLookOfItsTheme() {
        let window = TerminalWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.apply(settings("[theme]\nmode = \"light\"\n"))
        #expect(window.appearance?.name == .aqua)
        window.apply(settings("[theme]\nmode = \"dark\"\n"))
        #expect(window.appearance?.name == .darkAqua)
    }

    @Test func aBannerTakesThePlaceOfTheOneThatShows() {
        let window = TerminalWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = NSView()
        window.showBanner("line 2: size = 14,5")
        window.showBanner("line 2: size = 14,5")
        #expect(window.contentView?.subviews.count == 1)
    }
}
