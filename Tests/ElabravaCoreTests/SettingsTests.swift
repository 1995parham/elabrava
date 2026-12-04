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

                [terminal]
                scrollback = 500

                [theme]
                background = "#FFFFFF"
                selection = "#336699"
                """)
        let settings = Settings(config: config)
        #expect(settings.fontFamily == "Vazir Code")
        #expect(settings.fontSize == 15.5)
        #expect(settings.padding == 4)
        #expect(settings.scrollback == 500)
        #expect(settings.selection == RGBA(color: RGB(red: 0x33, green: 0x66, blue: 0x99), alpha: 255))
        #expect(Settings.defaults.selection == RGBA(color: RGB(red: 0xe8, green: 0xd5, blue: 0xa8), alpha: 0x59))
        #expect(!Settings(config: ConfigFile(text: "[agent]\nsocket = false\n")).agentSocket)
        #expect(!Settings(config: ConfigFile(text: "[folders]\nask_again = false\n")).askAgain)
        #expect(Settings(config: ConfigFile(text: "[keyboard]\noption_as_alt = \"both\"\n")).optionAsAlt == .both)
        #expect(!Settings(config: ConfigFile(text: "[links]\nenabled = false\n")).links)
        #expect(Settings.defaults.links)
        #expect(!Settings(config: ConfigFile(text: "[session]\nrestore = false\n")).restoreSession)
        #expect(Settings.defaults.restoreSession)
        #expect(!Settings(config: ConfigFile(text: "[mouse]\nhide_while_typing = false\n")).hideWhileTyping)
        #expect(Settings.defaults.hideWhileTyping)
        #expect(settings.background == RGB(red: 255, green: 255, blue: 255))
        #expect(settings.refused.isEmpty)
    }

    @Test func theTitleBarColoursAreAColourOrTheMacOSLook() {
        let set = Settings(config: ConfigFile(text: "[window]\ntitlebar = \"#000000\"\ntab_accent = \"#fd9720\""))
        #expect(set.titlebar == RGB(hex: "#000000"))
        #expect(set.tabAccent == RGB(hex: "#fd9720"))
        #expect(set.refused.isEmpty)
        // Empty is the macOS look, as the template and an empty file have it.
        let empty = Settings(config: ConfigFile(text: "[window]\ntitlebar = \"\"\ntab_accent = \"\""))
        #expect(empty.titlebar == nil && empty.tabAccent == nil && empty.refused.isEmpty)
        #expect(Settings.defaults.titlebar == nil && Settings.defaults.tabAccent == nil)
        #expect(Settings.defaults.tabSelectedTitle == nil)
        // The selected tab's title alone, with no accent.
        let title = Settings(config: ConfigFile(text: "[window]\ntab_selected_title = \"#fd9720\""))
        #expect(title.tabSelectedTitle == RGB(hex: "#fd9720") && title.tabAccent == nil && title.refused.isEmpty)
        let wrong = Settings(config: ConfigFile(text: "[window]\ntab_selected_title = \"orange\""))
        #expect(wrong.tabSelectedTitle == nil && wrong.refused == ["window.tab_selected_title"])
        // A colour that is not "#rrggbb" is refused: the macOS look.
        let broken = Settings(config: ConfigFile(text: "[window]\ntitlebar = \"black\""))
        #expect(broken.titlebar == nil)
        #expect(broken.refused == ["window.titlebar"])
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
                [terminal]
                scrollback = -1
                [keyboard]
                option_as_alt = "meta"
                """)
        let settings = Settings(config: config)
        #expect(settings.fontSize == Settings.defaults.fontSize)
        #expect(settings.cursor == Settings.defaults.cursor)
        #expect(settings.palette == Settings.defaults.palette)
        #expect(settings.desktopNotifications)
        #expect(settings.agentSocket)
        #expect(settings.scrollback == Settings.defaults.scrollback)
        #expect(
            settings.refused == [
                "font.size", "terminal.scrollback", "notifications.desktop", "agent.socket", "keyboard.option_as_alt",
                "theme.cursor", "theme.palette",
            ])
        #expect(settings.optionAsAlt == .left)
        #expect(RGBA(hex: "#11223344") == RGBA(color: RGB(red: 0x11, green: 0x22, blue: 0x33), alpha: 0x44))
        #expect(RGBA(hex: "#1122334") == nil)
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
