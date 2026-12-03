import Foundation
import Testing

@testable import ElabravaCore

@Suite struct ThemeTests {
    @Test func theModePicksTheTheme() {
        let system = Settings(config: ConfigFile(text: ""))
        #expect(system.themeMode == .system)
        #expect(system.appearance(systemIsDark: true).theme == .night)
        #expect(system.appearance(systemIsDark: false).theme == .day)
        let light = Settings(config: ConfigFile(text: "[theme]\nmode = \"light\"\n"))
        #expect(light.theme == .day)
        #expect(light.appearance(systemIsDark: true).theme == .day)
        let dark = Settings(config: ConfigFile(text: "[theme]\nmode = \"dark\"\n"))
        #expect(dark.appearance(systemIsDark: false).theme == .night)
        let wrong = Settings(config: ConfigFile(text: "[theme]\nmode = \"dusk\"\n"))
        #expect(wrong.themeMode == .system)
        #expect(wrong.refused == ["theme.mode"])
    }

    @Test func nightIsTheColoursOfBefore() {
        #expect(Theme.night.background == RGB(hex: "#0b1a24"))
        #expect(Theme.night.foreground == RGB(hex: "#e8e1d3"))
        #expect(Theme.night.cursor == RGB(hex: "#f2a65a"))
        #expect(Theme.night.selection == RGBA(hex: "#e8d5a859"))
        #expect(Theme.night.palette.first == RGB(hex: "#132835"))
        #expect(Theme.night.palette.last == RGB(hex: "#fbf7ee"))
        #expect(Theme.night.palette.count == 16)
    }

    @Test func dayIsReadable() {
        let day = Theme.day
        #expect(day.palette.count == 16)
        #expect(!day.background.isDark)
        #expect(day.foreground.contrast(with: day.background) >= 7)
        // The cursor shows on the sand, and the letter under it, drawn in
        // the sand's colour, reads on the cursor.
        #expect(day.cursor.contrast(with: day.background) >= 4)
        // The colours of text: AA (4.5) for all but the two whites, which
        // programs rarely write with and which stay lighter than the rest.
        for (index, color) in day.palette.enumerated() {
            let least = [7, 15].contains(index) ? 3.0 : 4.5
            #expect(color.contrast(with: day.background) >= least, "palette \(index)")
        }
        #expect(RGB(hex: "#000000")!.contrast(with: RGB(hex: "#ffffff")!) > 20.9)
    }

    @Test func theColoursOfThemeGoToBothThemes() {
        // A file from before the light theme keeps its colours in both.
        let settings = Settings(
            config: ConfigFile(text: "[theme]\nbackground = \"#101010\"\nforeground = \"#eeeeee\"\n"))
        #expect(settings.darkTheme.background == RGB(hex: "#101010"))
        #expect(settings.lightTheme.background == RGB(hex: "#101010"))
        #expect(settings.appearance(systemIsDark: false).foreground == RGB(hex: "#eeeeee"))
        #expect(settings.lightTheme.cursor == Theme.day.cursor)
        #expect(settings.refused.isEmpty)
    }

    @Test func eachThemeTableSetsItsOwnColours() {
        let config = ConfigFile(
            text: """
                [theme]
                cursor = "#111111"

                [theme.light]
                cursor = "#222222"
                palette = ["#000000"]

                [theme.dark]
                background = "#000000"
                selection = "#ff000080"
                """)
        let settings = Settings(config: config)
        #expect(settings.lightTheme.cursor == RGB(hex: "#222222"))
        #expect(settings.darkTheme.cursor == RGB(hex: "#111111"))
        #expect(settings.darkTheme.background == RGB(hex: "#000000"))
        #expect(settings.darkTheme.selection == RGBA(hex: "#ff000080"))
        #expect(settings.lightTheme.background == Theme.day.background)
        #expect(settings.lightTheme.palette == Theme.day.palette)
        #expect(settings.refused == ["theme.light.palette"])
    }

    @Test func theTemplateHasBothThemes() {
        let config = ConfigFile(text: ConfigFile.template)
        #expect(config.string("theme.mode") == "system")
        #expect(config.string("theme.dark.background") == "#0b1a24")
        #expect(config.string("theme.light.background") == "#f4ead5")
        // The colours of `[theme]` would go to both themes, so the template has none.
        #expect(config["theme.background"] == nil)
    }
}
