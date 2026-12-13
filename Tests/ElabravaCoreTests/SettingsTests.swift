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
                style = "Medium"
                line_height = 1.1
                features = ["calt", "cv04=1"]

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
        #expect(settings.fontStyle == "Medium")
        #expect(settings.lineHeight == 1.1)
        #expect(settings.fontFeatures == [FontFeature(tag: "calt", value: 1), FontFeature(tag: "cv04", value: 1)])
        let wrong = Settings(config: ConfigFile(text: "[font]\nline_height = 0.9\nfeatures = [\"calt\", \"x\"]\n"))
        #expect(wrong.lineHeight == 1)
        #expect(wrong.fontFeatures.isEmpty)
        #expect(wrong.refused == ["font.line_height", "font.features"])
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
        #expect(Settings.defaults.tmuxTabs == TmuxTabs.Options(enabled: false, session: "Main"))
        let tmux = Settings(config: ConfigFile(text: "[tmux]\ntabs = true\nsession = \"work\"\nlayout = \" main \"\n")).tmuxTabs
        #expect(tmux == TmuxTabs.Options(enabled: true, session: "work", layout: "main"))
        #expect(Settings.defaults.tmuxTabs.follow && Settings.defaults.tmuxTabs.notify)
        #expect(Settings.defaults.tmuxTabs.reconnect == .ask)
        for mode in ReconnectMode.allCases {
            let config = ConfigFile(text: "[tmux]\nreconnect = \"\(mode.rawValue)\"\n")
            #expect(Settings(config: config).tmuxTabs.reconnect == mode)
        }
        let always = Settings(config: ConfigFile(text: "[tmux]\nreconnect = \"always\"\n"))
        #expect(always.tmuxTabs.reconnect == .ask)
        #expect(always.refused == ["tmux.reconnect"])
        #expect(Settings(config: ConfigFile(text: "[tmux]\nreconnect = true\n")).refused == ["tmux.reconnect"])
        let quiet = Settings(config: ConfigFile(text: "[tmux]\nfollow = false\nnotify = false\n")).tmuxTabs
        #expect(!quiet.follow && !quiet.notify)
        // An empty session keeps the default.
        #expect(Settings(config: ConfigFile(text: "[tmux]\nsession = \" \"\n")).tmuxTabs.session == "Main")
        // This Mac's layout is on by default; ⌘T's rules are read, a broken one refused with why.
        #expect(Settings.defaults.tmuxTabs.hostLayout && Settings.defaults.tmuxTabs.picker.isEmpty)
        #expect(!Settings(config: ConfigFile(text: "[tmux]\nhost_layout = false\n")).tmuxTabs.hostLayout)
        let picker = Settings(config: ConfigFile(text: "[tmux]\npicker = [\"layout:main house.fill\"]\n")).tmuxTabs.picker
        #expect(picker == [TmuxPicker.Rule(kind: .layout, pattern: "main", icon: .symbol("house.fill"))])
        #expect(
            Settings(config: ConfigFile(text: "[tmux]\npicker = [\"main\"]\n")).refused == [
                "tmux.picker (rule 1, \"main\": a rule is \"kind:pattern icon\" or \"kind:pattern icon colour\")"
            ])
        #expect(Settings(config: ConfigFile(text: "[tmux]\npicker = \"x\"\n")).refused == ["tmux.picker"])
        #expect(!Settings(config: ConfigFile(text: "[mouse]\nhide_while_typing = false\n")).hideWhileTyping)
        #expect(Settings.defaults.hideWhileTyping)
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

    @Test func theScrollbarIsAutoByDefaultAndTakesItsThreeModes() {
        #expect(Settings.defaults.scrollbar == .auto)
        for mode in ["auto", "always", "never"] {
            let settings = Settings(config: ConfigFile(text: "[window]\nscrollbar = \"\(mode)\"\n"))
            #expect(settings.scrollbar.rawValue == mode)
            #expect(settings.refused.isEmpty)
        }
        let wrong = Settings(config: ConfigFile(text: "[window]\nscrollbar = true\n"))
        #expect(wrong.scrollbar == .auto)
        #expect(wrong.refused == ["window.scrollbar"])
        #expect(Settings(config: ConfigFile(text: "[window]\nscrollbar = \"hidden\"\n")).refused == ["window.scrollbar"])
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
}
