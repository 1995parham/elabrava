import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The switch between light and dark as a program sees it: the live
/// settings reach the view, which tells the terminal. No window, no shell.
@MainActor @Suite struct TerminalViewColorSchemeTests {
    init() { TerminalFonts.register() }

    private let system = Settings(config: ConfigFile(text: "[theme]\nmode = \"system\"\n"))

    private func view() -> (TerminalView, () -> String) {
        let view = TerminalView(settings: system.appearance(systemIsDark: true), environment: [:])
        view.setFrameSize(NSSize(width: 400, height: 200))
        var replies = Data()
        view.terminal.onReply = { replies.append($0) }
        /// The replies since the last call.
        func taken() -> String {
            defer { replies = Data() }
            return String(decoding: replies, as: UTF8.self)
        }
        return (view, taken)
    }

    /// The colour as OSC 10 and 11 answer: `rgb:rrrr/gggg/bbbb`.
    private func osc(_ color: RGB) -> String {
        func channel(_ value: UInt8) -> String { String(format: "%02x%02x", value, value) }
        return "rgb:\(channel(color.red))/\(channel(color.green))/\(channel(color.blue))"
    }

    @Test func aProgramWithMode2031HearsTheAppearanceChange() {
        let (view, replies) = view()
        view.terminal.write("\u{1b}[?2031h")
        view.apply(system.appearance(systemIsDark: false))
        #expect(replies() == "\u{1b}[?997;2n")
        view.apply(system.appearance(systemIsDark: true))
        #expect(replies() == "\u{1b}[?997;1n")
    }

    @Test func aReloadToAFixedModeIsReported() {
        let (view, replies) = view()
        view.terminal.write("\u{1b}[?2031h")
        view.apply(Settings(config: ConfigFile(text: "[theme]\nmode = \"light\"\n")).appearance(systemIsDark: true))
        #expect(replies() == "\u{1b}[?997;2n")
        // A reload that keeps the scheme says nothing.
        view.apply(Settings(config: ConfigFile(text: "[theme]\nmode = \"light\"\n[font]\nsize = 15.0\n")))
        #expect(replies() == "")
    }

    @Test func aLightThemeWithADarkBackgroundStaysDark() {
        let (view, replies) = view()
        view.terminal.write("\u{1b}[?2031h")
        let own = Settings(
            config: ConfigFile(text: "[theme]\nmode = \"system\"\n[theme.light]\nbackground = \"#101010\"\n"))
        view.apply(own.appearance(systemIsDark: false))
        #expect(replies() == "")
        view.terminal.write("\u{1b}[?996n")
        #expect(replies() == "\u{1b}[?997;1n")
    }

    @Test func theColourQueriesAnswerTheNewTheme() {
        let (view, replies) = view()
        view.terminal.write("\u{1b}]10;?\u{1b}\\\u{1b}]11;?\u{1b}\\")
        let night = replies()
        #expect(night.contains(osc(Theme.night.foreground)))
        #expect(night.contains(osc(Theme.night.background)))
        view.apply(system.appearance(systemIsDark: false))
        view.terminal.write("\u{1b}[?996n\u{1b}]10;?\u{1b}\\\u{1b}]11;?\u{1b}\\")
        let day = replies()
        #expect(day.hasPrefix("\u{1b}[?997;2n"))
        #expect(day.contains(osc(Theme.day.foreground)))
        #expect(day.contains(osc(Theme.day.background)))
    }
}
