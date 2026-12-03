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
        settings.colorScheme = scheme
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
}
