import Foundation
import Testing

@testable import ElabravaCore

/// Light and dark reports: the answer to `CSI ? 996 n` and the report of a
/// change to a program that set mode 2031.
@Suite struct ColorSchemeTests {
    private let dark = "\u{1b}[?997;1n"
    private let light = "\u{1b}[?997;2n"

    private func terminal(_ scheme: ColorScheme) -> (Terminal, () -> String) {
        var settings = Settings.standard
        settings.theme = scheme == .dark ? .night : .day
        let terminal = Terminal(columns: 20, rows: 2, settings: settings)
        var replies = Data()
        terminal.onReply = { replies.append($0) }
        /// The replies since the last call.
        func taken() -> String {
            defer { replies = Data() }
            return String(decoding: replies, as: UTF8.self)
        }
        return (terminal, taken)
    }

    @Test func aQueryIsAnsweredWithTheScheme() {
        let (terminal, replies) = terminal(.dark)
        terminal.write("\u{1b}[?996n")
        #expect(replies() == dark)
        terminal.apply(ColorScheme.light)
        #expect(replies() == "")
        terminal.write("\u{1b}[?996n")
        #expect(replies() == light)
    }

    @Test func theSettingsGiveTheFirstScheme() {
        let (terminal, replies) = terminal(.light)
        #expect(terminal.colorScheme == .light)
        terminal.write("\u{1b}[?996n")
        #expect(replies() == light)
    }

    @Test func mode2031HearsOfEachChange() {
        let (terminal, replies) = terminal(.dark)
        terminal.write("\u{1b}[?2031h")
        #expect(replies() == "")
        terminal.apply(ColorScheme.light)
        #expect(replies() == light)
        terminal.apply(ColorScheme.light)
        #expect(replies() == "")
        terminal.apply(ColorScheme.dark)
        #expect(replies() == dark)
    }

    @Test func noReportWithoutMode2031() {
        let (terminal, replies) = terminal(.dark)
        terminal.apply(ColorScheme.light)
        terminal.write("\u{1b}[?2031h\u{1b}[?2031l")
        terminal.apply(ColorScheme.dark)
        #expect(replies() == "")
        #expect(terminal.colorScheme == .dark)
    }

    @Test func theModeFollowsTheAppearance() {
        let settings = Settings(config: ConfigFile(text: "[theme]\nmode = \"system\"\n"))
        #expect(settings.colorScheme == .dark)
        #expect(settings.appearance(systemIsDark: false).colorScheme == .light)
        #expect(settings.appearance(systemIsDark: true).colorScheme == .dark)
        let fixed = Settings(config: ConfigFile(text: "[theme]\nmode = \"light\"\n"))
        #expect(fixed.colorScheme == .light)
        #expect(fixed.appearance(systemIsDark: true).colorScheme == .light)
        #expect(
            Settings(config: ConfigFile(text: "[theme]\nmode = \"dark\"\n")).appearance(systemIsDark: false)
                .colorScheme == .dark)
    }

    @Test func theBackgroundDecidesAsForTheWindow() {
        // A light theme of the person's own with a dark background is dark,
        // as the window's look is, and a dark one with a light background
        // is light.
        let own = Settings(
            config: ConfigFile(
                text: "[theme]\nmode = \"system\"\n[theme.light]\nbackground = \"#101010\"\n"
                    + "[theme.dark]\nbackground = \"#fafafa\"\n"))
        let light = own.appearance(systemIsDark: false)
        #expect(light.background.isDark)
        #expect(light.colorScheme == .dark)
        let dark = own.appearance(systemIsDark: true)
        #expect(!dark.background.isDark)
        #expect(dark.colorScheme == .light)
        #expect(Theme.night.colorScheme == .dark)
        #expect(Theme.day.colorScheme == .light)
    }
}
