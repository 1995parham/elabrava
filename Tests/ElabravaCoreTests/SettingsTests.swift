import Foundation
import Testing

@testable import ElabravaCore

@Suite struct SettingsTests {
    @Test func theTemplateIsTheDefaults() {
        var standard = Settings(config: ConfigFile(text: ConfigFile.template))
        standard.shell = Settings.defaults.shell
        #expect(standard == Settings.defaults)
        #expect(standard.refused.isEmpty)
        // An empty file is the defaults too.
        #expect(Settings(config: ConfigFile(text: "")) == Settings.defaults)
    }

    @Test func aValidValueIsTaken() {
        let config = ConfigFile(
            text: """
                [font]
                family = "Vazir Code"
                size = 15.5

                [window]
                padding = 4

                [theme]
                background = "#FFFFFF"
                """)
        let settings = Settings(config: config)
        #expect(settings.fontFamily == "Vazir Code")
        #expect(settings.fontSize == 15.5)
        #expect(settings.padding == 4)
        #expect(!Settings(config: ConfigFile(text: "[agent]\nsocket = false\n")).agentSocket)
        #expect(!Settings(config: ConfigFile(text: "[folders]\nask_again = false\n")).askAgain)
        #expect(Settings(config: ConfigFile(text: "[keyboard]\noption_as_alt = \"both\"\n")).optionAsAlt == .both)
        #expect(settings.background == RGB(red: 255, green: 255, blue: 255))
        #expect(settings.refused.isEmpty)
    }

    @Test func aBrokenValueIsRefusedByName() {
        let config = ConfigFile(
            text: """
                [font]
                size = 500
                [theme]
                cursor = "orange"
                palette = ["#000000"]
                [notifications]
                desktop = "yes"
                [agent]
                socket = 1
                [keyboard]
                option_as_alt = "meta"
                """)
        let settings = Settings(config: config)
        #expect(settings.fontSize == Settings.defaults.fontSize)
        #expect(settings.cursor == Settings.defaults.cursor)
        #expect(settings.palette == Settings.defaults.palette)
        #expect(settings.desktopNotifications)
        #expect(settings.agentSocket)
        #expect(
            settings.refused == [
                "font.size", "notifications.desktop", "agent.socket", "keyboard.option_as_alt", "theme.cursor",
                "theme.palette",
            ])
        #expect(settings.optionAsAlt == .left)
    }

    @Test func theShellComesFromTheEnvironment() {
        let empty = ConfigFile(text: "")
        #expect(Settings(config: empty, environment: ["SHELL": "/opt/homebrew/bin/fish"]).shell == "/opt/homebrew/bin/fish")
        #expect(Settings(config: empty, environment: [:]).shell == "/bin/zsh")
        let own = ConfigFile(text: "[shell]\ncommand = \"/bin/bash\"\n")
        #expect(Settings(config: own, environment: ["SHELL": "/bin/zsh"]).shell == "/bin/bash")
    }

    @Test func theFileIsUnderXDGConfigHome() {
        #expect(ConfigFile.url(environment: ["XDG_CONFIG_HOME": "/tmp/x"]).path == "/tmp/x/elabrava/config.toml")
        #expect(ConfigFile.url(environment: [:]).path.hasSuffix("/.config/elabrava/config.toml"))
    }

    @Test func aChangeKeepsTheComments() {
        var config = ConfigFile(text: "# mine\n[font]\nsize = 14.0 # small\n")
        config.set("font.size", .double(16.5))
        #expect(config.text == "# mine\n[font]\nsize = 16.5 # small\n")
    }
}
