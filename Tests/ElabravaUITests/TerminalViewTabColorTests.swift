import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// A tab's colour in the view: the strip, the title's square, what the
/// rules look at as it changes, `ctl color` and OSC 6. No window, no shell.
@MainActor @Suite struct TerminalViewTabColorTests {
    init() { TerminalFonts.register() }

    private let red = RGB(hex: "#e5484d")!
    private let orange = RGB(hex: "#fd9720")!

    /// A view with these rules, and the titles it gives.
    private func view(_ rules: [String], style: TabColors.Style = .both) throws -> (TerminalView, () -> [String]) {
        var settings = Settings.standard
        settings.tabColors = TabColors.Options(rules: try TabColors.rules(rules).get(), style: style)
        let view = TerminalView(settings: settings, environment: [:])
        view.setFrameSize(NSSize(width: 400, height: 200))
        var titles: [String] = []
        view.onTitle = { titles.append($0) }
        return (view, { titles })
    }

    @Test func aFolderRuleColoursTheStripAndTheTitle() throws {
        let (view, titles) = try view(["folder:/tmp/work/** #e5484d"])
        #expect(view.tabColor.strip == nil)
        view.terminal.write("\u{1b}]2;zsh\u{07}\u{1b}]7;file://localhost/tmp/work/app\u{07}")
        #expect(view.tabColor.shown == red)
        let strip = try #require(view.tabColor.strip)
        #expect(!strip.isHidden)
        #expect(strip.frame == NSRect(x: 0, y: 0, width: 400, height: TabColorStrip.height))
        #expect(strip.hitTest(NSPoint(x: 10, y: 1)) == nil)
        #expect(titles().last == "🟥 zsh")
        view.terminal.write("\u{1b}]7;file://localhost/tmp\u{07}")
        #expect(view.tabColor.shown == nil)
        #expect(strip.isHidden)
        #expect(titles().last == "zsh")
    }

    @Test func theStyleSaysWhereTheColourShows() throws {
        let (strip, stripTitles) = try view(["title:* #e5484d"], style: .strip)
        strip.terminal.write("\u{1b}]2;zsh\u{07}")
        #expect(strip.tabColor.strip?.isHidden == false)
        #expect(stripTitles().last == "zsh")
        let (title, titleTitles) = try view(["title:* #e5484d"], style: .title)
        title.terminal.write("\u{1b}]2;zsh\u{07}")
        #expect(title.tabColor.strip == nil)
        #expect(titleTitles().last == "🟥 zsh")
    }

    @Test func theSquareGoesAfterTheLockAndBeforeTheOtherMarks() throws {
        let (view, titles) = try view(["title:make #3b82f6"])
        view.terminal.write("\u{1b}]2;make\u{07}\u{1b}]9;4;1;42\u{07}")
        #expect(titles().last == "🟦 42% make")
    }

    @Test func theProgressStripGoesBelowTheColour() throws {
        let (view, _) = try view(["title:* #e5484d"])
        view.terminal.write("\u{1b}]9;4;1;42\u{07}")
        #expect(view.status.strip?.frame.minY == 0)
        view.terminal.write("\u{1b}]2;make\u{07}")
        #expect(view.status.strip?.frame.minY == TabColorStrip.height)
        view.terminal.write("\u{1b}]2;\u{07}")
        #expect(view.status.strip?.frame.minY == 0)
    }

    @Test func anSSHCommandGivesItsHostUntilItEnds() throws {
        let (view, titles) = try view(["host:prod-* #e5484d"])
        view.terminal.write("\u{1b}]133;C;cmdline_url=ssh%20-p%202222%20deploy%40prod-1\u{07}")
        #expect(view.tabColor.shown == red)
        #expect(titles().last == "🟥 Elabrava")
        view.terminal.write("\u{1b}]133;D;0\u{07}")
        #expect(view.tabColor.shown == nil)
        // A shell on a server says its host with its folder.
        view.terminal.write("\u{1b}]7;file://prod-2/var/log\u{07}")
        #expect(view.tabColor.shown == red)
        // ⌘T's ssh tab knows its host from the start.
        let (other, _) = try self.view(["host:prod-* #e5484d"])
        other.tabColor.host = "prod-3"
        other.tabColorChanged()
        #expect(other.tabColor.shown == red)
    }

    @Test func aSessionRuleAndTheTitleTheAppGave() throws {
        let (view, titles) = try view(["session:Main #fd9720"])
        view.showsSession("Main")
        view.give(title: "Main")
        #expect(view.tabColor.shown == orange)
        #expect(titles().last == "🟧 Main")
        // The bell's mark keeps the name the app gave.
        _ = NSApplication.shared
        view.settings.bell.sound = false
        view.terminal.write("\u{07}")
        #expect(titles().last == "🟧 🔔 Main")
        // tmux says the client shows another session now.
        view.showsSession("work")
        #expect(view.tabColor.shown == nil)
        #expect(titles().last == "🔔 Main")
    }

    @Test func theChosenColourGoesOverTheRulesUntilItIsCleared() throws {
        let (view, titles) = try view(["title:* #e5484d"])
        view.terminal.write("\u{1b}]2;zsh\u{07}")
        view.choose(.rgb(orange))
        #expect(view.tabColor.shown == orange)
        #expect(titles().last == "🟧 zsh")
        view.choose(nil)
        #expect(view.tabColor.shown == red)
        // A theme's colour follows the theme.
        view.choose(.palette(4))
        #expect(view.tabColor.shown == view.settings.theme.palette[4])
        var light = view.settings
        light.theme = light.lightTheme
        view.apply(light)
        #expect(view.tabColor.shown == Theme.day.palette[4])
    }

    @Test func aProgramsColourShowsWhenNoRuleMatches() throws {
        let (view, _) = try view(["title:prod* #e5484d"])
        view.terminal.write("\u{1b}]6;1;bg;green;brightness;200\u{07}")
        #expect(view.tabColor.shown == RGB(red: 0, green: 200, blue: 0))
        view.terminal.write("\u{1b}]2;prod-db\u{07}")
        #expect(view.tabColor.shown == red)
        // `from_programs = false`, from the config file.
        view.terminal.write("\u{1b}]2;zsh\u{07}")
        var settings = view.settings
        settings.tabColors.fromPrograms = false
        view.apply(settings)
        #expect(view.tabColor.shown == nil)
    }

    @Test func aReloadWithNewRulesColoursAtOnce() throws {
        let (view, titles) = try view([])
        view.terminal.write("\u{1b}]2;zsh\u{07}")
        #expect(view.tabColor.shown == nil)
        var settings = view.settings
        settings.tabColors.rules = try TabColors.rules(["title:zsh green"]).get()
        view.apply(settings)
        #expect(view.tabColor.shown == settings.theme.palette[2])
        #expect(titles().last == "🟩 zsh")
    }

    /// The strip is drawn into the view's picture, under the tab bar, and
    /// the rows below it are the terminal's.
    @Test func theStripIsDrawn() throws {
        let (view, _) = try view(["title:* #e5484d"])
        view.terminal.write("\u{1b}]2;zsh\u{07}")
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        let scale = CGFloat(picture.pixelsWide) / view.bounds.width
        func color(atY y: CGFloat) throws -> NSColor {
            try #require(
                picture.colorAt(x: picture.pixelsWide / 2, y: Int(y * scale))?.usingColorSpace(.sRGB))
        }
        let top = try color(atY: 1)
        #expect(abs(top.redComponent - 0xe5 / 255.0) < 0.02)
        #expect(abs(top.greenComponent - 0x48 / 255.0) < 0.02)
        #expect(abs(top.blueComponent - 0x4d / 255.0) < 0.02)
        let below = try color(atY: TabColorStrip.height + 2)
        let background = view.settings.background
        #expect(abs(below.redComponent - Double(background.red) / 255) < 0.02)
    }
}
