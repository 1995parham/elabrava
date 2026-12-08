import Foundation
import Testing

@testable import ElabravaCore

/// Theme files in temporary folders only: the person's own Elabrava and
/// Ghostty folders and Ghostty's app are never read.
@Suite struct ThemeFileTests {
    /// A home, a config folder and three theme folders of its own.
    final class Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: "elabrava-themes-\(UUID().uuidString)")
        var own: URL { root.appending(path: "config/elabrava/themes") }
        var ghostty: URL { root.appending(path: "config/ghostty/themes") }
        var bundled: URL { root.appending(path: "Ghostty.app/themes") }
        var themes: ThemeFiles {
            ThemeFiles(folders: [own, ghostty, bundled], home: root, configFolder: root.appending(path: "config/elabrava"))
        }

        init() throws {
            for folder in [own, ghostty, bundled] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
        }
        deinit { try? FileManager.default.removeItem(at: root) }

        func write(_ text: String, to url: URL) throws { try Data(text.utf8).write(to: url) }

        func settings(_ text: String) -> Settings { Settings(config: ConfigFile(text: text), themes: themes) }
    }

    /// A synthetic theme in Ghostty's format.
    static let sample = """
        # A comment, then the keys Ghostty's themes have.
        palette = 0=#101010
        palette = 1 = #aa0000
        palette = 0x0f=#ffffff
        palette = 200=#123456
        background = 202020
        foreground = "#E0E0E0"
        cursor-color = #fa0
        cursor-text = #000000
        selection-background = #334455
        selection-foreground = #ffffff
        window-theme = dark

        """

    @Test func aGhosttyThemeIsRead() throws {
        let file = try ThemeFile.parse(Self.sample).get()
        #expect(file.background == RGB(hex: "#202020"))
        #expect(file.foreground == RGB(hex: "#e0e0e0"))
        #expect(file.cursor == RGB(hex: "#ffaa00"))
        #expect(file.selection == RGB(hex: "#334455"))
        #expect(file.palette == [0: RGB(hex: "#101010")!, 1: RGB(hex: "#aa0000")!, 15: RGB(hex: "#ffffff")!])
        let theme = file.applied(to: .night)
        #expect(theme.background == RGB(hex: "#202020"))
        #expect(theme.selection == RGBA(hex: "#334455ff"))
        #expect(theme.palette[0] == RGB(hex: "#101010"))
        // A colour the file does not set keeps the base theme's.
        #expect(theme.palette[2] == Theme.night.palette[2])
        #expect(theme.palette.count == 16)
    }

    @Test func aBadColourIsAProblemAndOtherKeysAreNot() {
        #expect(throws: ThemeFiles.Problem("line 2: background = #12345")) {
            try ThemeFile.parse("foreground = #ffffff\nbackground = #12345\n").get()
        }
        #expect(throws: ThemeFiles.Problem("line 1: palette = 256=#000000")) {
            try ThemeFile.parse("palette = 256=#000000").get()
        }
        #expect(throws: ThemeFiles.Problem("line 1: palette = #000000")) { try ThemeFile.parse("palette = #000000").get() }
        // Ghostty's colours of the cell, an empty value (Ghostty's reset), a
        // key the app has no use for and a line with no value read as nothing.
        let file = try? ThemeFile.parse(
            "cursor-color = cell-foreground\nselection-background = cell-background\nbackground =\nfont-size = x\nbold-is-bright\n"
        ).get()
        #expect(file == ThemeFile())
        #expect(ThemeFile.index("0b11") == 3)
        #expect(ThemeFile.index("0o17") == 15)
        #expect(ThemeFile.index("-1") == nil)
        #expect(ThemeFile.color("#ABC") == RGB(hex: "#aabbcc"))
        #expect(ThemeFile.color("red") == nil)
    }

    @Test func theFileComesBetweenTheBaseAndTheKeys() throws {
        let fixture = try Fixture()
        try fixture.write(Self.sample, to: fixture.own.appending(path: "Synthetic"))
        let settings = fixture.settings(
            """
            [theme]
            name = "Synthetic"
            cursor = "#00ff00"

            [theme.dark]
            foreground = "#111111"
            """)
        #expect(settings.refused.isEmpty)
        #expect(settings.darkTheme.background == RGB(hex: "#202020"))
        #expect(settings.darkTheme.cursor == RGB(hex: "#00ff00"))
        #expect(settings.darkTheme.foreground == RGB(hex: "#111111"))
        #expect(settings.darkTheme.palette[2] == Theme.night.palette[2])
        // `[theme]`'s file is the dark theme's only.
        #expect(settings.lightTheme == Theme.day)
        #expect(settings.themePaths == fixture.themes.candidates(name: "Synthetic").map(\.path))
    }

    @Test func aNameIsLookedUpInOrder() throws {
        let fixture = try Fixture()
        try fixture.write("background = #000001\n", to: fixture.bundled.appending(path: "Sea"))
        #expect(fixture.settings("[theme.light]\nname = \"Sea\"\n").lightTheme.background == RGB(hex: "#000001"))
        try fixture.write("background = #000002\n", to: fixture.ghostty.appending(path: "Sea"))
        #expect(fixture.settings("[theme.light]\nname = \"Sea\"\n").lightTheme.background == RGB(hex: "#000002"))
        try fixture.write("background = #000003\n", to: fixture.own.appending(path: "Sea"))
        let light = fixture.settings("[theme.light]\nname = \"Sea\"\n")
        #expect(light.lightTheme.background == RGB(hex: "#000003"))
        #expect(light.darkTheme == Theme.night)
        // `[theme.dark]`'s name is over `[theme]`'s.
        try fixture.write("background = #000004\n", to: fixture.own.appending(path: "Land"))
        let dark = fixture.settings("[theme]\nname = \"Sea\"\n[theme.dark]\nname = \"Land\"\n")
        #expect(dark.darkTheme.background == RGB(hex: "#000004"))
        #expect(dark.refused.isEmpty)
    }

    @Test func aFileIsAPath() throws {
        let fixture = try Fixture()
        try fixture.write("foreground = #0000ff\n", to: fixture.root.appending(path: "mine.theme"))
        try fixture.write("foreground = #00ff00\n", to: fixture.root.appending(path: "config/elabrava/near.theme"))
        let home = fixture.settings("[theme.dark]\nfile = \"~/mine.theme\"\n")
        #expect(home.darkTheme.foreground == RGB(hex: "#0000ff"))
        #expect(home.themePaths == [fixture.root.appending(path: "mine.theme").path])
        let absolute = fixture.root.appending(path: "mine.theme").path
        #expect(fixture.settings("[theme.dark]\nfile = \"\(absolute)\"\n").darkTheme.foreground == RGB(hex: "#0000ff"))
        // A relative path is in the config file's folder.
        #expect(fixture.settings("[theme.dark]\nfile = \"near.theme\"\n").darkTheme.foreground == RGB(hex: "#00ff00"))
        // An empty file or name is no theme file.
        let none = fixture.settings("[theme.dark]\nfile = \"\"\nname = \"\"\n")
        #expect(none.darkTheme == Theme.night)
        #expect(none.themePaths.isEmpty)
        #expect(none.refused.isEmpty)
    }

    @Test func aMissingOrBrokenFileIsRefusedWithItsPath() throws {
        let fixture = try Fixture()
        let missing = fixture.settings("[theme.dark]\nfile = \"~/gone.theme\"\n")
        #expect(missing.darkTheme == Theme.night)
        #expect(missing.refused == ["theme.dark.file (\(fixture.root.appending(path: "gone.theme").path) is not there)"])
        let unknown = fixture.settings("[theme]\nname = \"Nowhere\"\n")
        #expect(unknown.refused.count == 1)
        #expect(unknown.refused.first?.hasPrefix("theme.name (no theme \"Nowhere\" in \(fixture.own.path), ") == true)
        // Each place of the name is watched, so a file that comes later is seen.
        #expect(unknown.themePaths.count == 3)
        #expect(fixture.settings("[theme]\nname = \"../x\"\n").refused == ["theme.name (a name has no /; use file for a path)"])
        let broken = fixture.root.appending(path: "broken.theme")
        try fixture.write("background = #00000g\n", to: broken)
        #expect(
            fixture.settings("[theme.light]\nfile = \"\(broken.path)\"\n").refused == [
                "theme.light.file (\(broken.path), line 1: background = #00000g)"
            ])
        try Data([0xff, 0xfe]).write(to: broken)
        #expect(
            fixture.settings("[theme.light]\nfile = \"\(broken.path)\"\n").refused == [
                "theme.light.file (\(broken.path) is not UTF-8 text)"
            ])
        // A file and a name in one table: the file is taken, the name refused.
        let both = fixture.settings("[theme.dark]\nfile = \"\(broken.path)\"\nname = \"Sea\"\n")
        #expect(both.refused.first == "theme.dark.name (theme.dark.file is set too)")
    }

    @Test func aChangeOfTheThemeFileIsAppliedOrRefusedWhole() throws {
        let fixture = try Fixture()
        let theme = fixture.own.appending(path: "Synthetic")
        try fixture.write("background = #010101\n", to: theme)
        let config = ConfigText.text("[theme]\nname = \"Synthetic\"\n")
        var state = ConfigState(config, path: "/tmp/elabrava-test/config.toml", environment: [:], themes: fixture.themes)
        #expect(state.problem == nil)
        #expect(state.settings.darkTheme.background == RGB(hex: "#010101"))
        try fixture.write("background = #020202\n", to: theme)
        #expect(state.reload(config) == .applied)
        #expect(state.settings.darkTheme.background == RGB(hex: "#020202"))
        // A half-saved theme keeps the settings, and so does a theme that went away.
        try fixture.write("background = #0303\n", to: theme)
        guard case .refused(let problem, true) = state.reload(config) else {
            Issue.record("a broken theme file was taken")
            return
        }
        #expect(problem.contains("theme.name (\(theme.path), line 1: background = #0303)"))
        try FileManager.default.removeItem(at: theme)
        guard case .refused = state.reload(config) else {
            Issue.record("a theme file that is gone was taken")
            return
        }
        #expect(state.settings.darkTheme.background == RGB(hex: "#020202"))
        // A refused change that names another theme watches its places.
        _ = state.reload(.text("[theme]\nname = \"Other\"\n"))
        #expect(state.themePaths == fixture.themes.candidates(name: "Other").map(\.path))
        // At launch a missing theme is the base theme, said once.
        let launch = ConfigState(
            .text("[theme.dark]\nname = \"Other\"\n"), path: "/tmp/elabrava-test/config.toml", environment: [:],
            themes: fixture.themes)
        #expect(launch.settings.darkTheme == Theme.night)
        #expect(launch.problem?.contains("theme.dark.name (no theme \"Other\"") == true)
    }

    @Test func theFoldersComeFromTheEnvironment() {
        let themes = ThemeFiles(environment: ["HOME": "/Users/someone", "XDG_CONFIG_HOME": "/xdg"])
        #expect(
            themes.folders.map(\.path) == [
                "/xdg/elabrava/themes", "/xdg/ghostty/themes",
                "/Applications/Ghostty.app/Contents/Resources/ghostty/themes",
            ])
        #expect(themes.configFolder.path == "/xdg/elabrava")
        #expect(themes.url(file: "~/t").path == "/Users/someone/t")
        let plain = ThemeFiles(environment: ["HOME": "/Users/someone"])
        #expect(plain.folders.first?.path == "/Users/someone/.config/elabrava/themes")
    }
}
