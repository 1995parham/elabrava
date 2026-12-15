/// A colour as the config writes it, `#rrggbb`.
public struct RGB: Sendable, Equatable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `#rrggbb`, case ignored; nil for anything else.
    public init?(hex: String) {
        guard hex.count == 7, hex.first == "#", let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: UInt8(value >> 16 & 0xff), green: UInt8(value >> 8 & 0xff), blue: UInt8(value & 0xff))
    }
}

/// A colour with how much it covers, as the config writes it: `#rrggbbaa`,
/// or `#rrggbb` for a colour that covers all.
public struct RGBA: Sendable, Equatable {
    public var color: RGB
    public var alpha: UInt8

    public init(color: RGB, alpha: UInt8) {
        self.color = color
        self.alpha = alpha
    }

    /// `#rrggbbaa` or `#rrggbb`, case ignored; nil for anything else.
    public init?(hex: String) {
        if let color = RGB(hex: hex) {
            self.init(color: color, alpha: 255)
            return
        }
        guard hex.count == 9, let color = RGB(hex: String(hex.prefix(7))), let alpha = UInt8(hex.suffix(2), radix: 16)
        else { return nil }
        self.init(color: color, alpha: alpha)
    }
}

/// Every setting, resolved: the config file's value when it is valid, else
/// the default from `ConfigFile.template`. `refused` names the keys the file
/// sets to a value the app cannot take, so the app can say so.
public struct Settings: Sendable, Equatable {
    public var fontFamily: String
    public var fontSize: Double
    /// A style of the family for the regular and italic text, such as
    /// "Medium" (`[font] style`); empty is the family's Regular.
    public var fontStyle = ""
    /// The height of a line as a factor of the font's own (`[font] line_height`).
    public var lineHeight = 1.0
    /// The OpenType features of the main family (`[font] features`).
    public var fontFeatures: [FontFeature] = []
    public var padding: Int
    /// How much the window's background covers (`[window] opacity`), 0 to 1;
    /// the text, the cursor and the selection always cover all.
    public var opacity = 1.0
    /// Blur what is under a translucent window (`[window] blur`).
    public var blur = false
    /// When the scroll indicator at the right edge shows (`[window] scrollbar`).
    public var scrollbar = ScrollbarMode.auto
    /// The lines of history a terminal keeps (`[terminal] scrollback`); 0 keeps none.
    public var scrollback: Int
    public var shell: String
    public var desktopNotifications: Bool
    /// The control socket for agents (`[agent] socket`).
    public var agentSocket: Bool
    /// Ask macOS again for a folder it says no to (`[folders] ask_again`).
    public var askAgain: Bool
    /// Which Option key types as Alt (`[keyboard] option_as_alt`).
    public var optionAsAlt: OptionAsAlt
    /// ⌘ over a link underlines it and ⌘-click opens it (`[links] enabled`).
    public var links: Bool
    /// The find bar's matches (`[search] match`), drawn under their text.
    public var searchMatch: RGBA
    /// The match that Return moves from (`[search] current`).
    public var searchCurrent: RGBA
    /// Start zsh, bash and fish with the shell integration (`[shell_integration] enabled`).
    public var shellIntegration = true
    /// A command that ran longer than this, in seconds, gives a notification
    /// when it ends behind (`[shell_integration] notify_after`); 0 never.
    public var notifyAfter = 10.0
    /// ssh installs Elabrava's terminfo entry on a host that lacks it, so
    /// the host gets `TERM=xterm-elabrava` (`[shell_integration]
    /// ssh_terminfo`); off, the host gets xterm-256color.
    public var sshTerminfo = false
    /// A click on the input of the prompt that waits now moves the shell's
    /// cursor there (`[shell_integration] click_moves_cursor`, `PromptClick`).
    public var clickMovesCursor = true
    /// A mark in the left padding at each prompt, red when its command
    /// failed (`[command_output] marks`).
    public var promptMarks = true
    /// Each finished command is a block: a bar beside it under the pointer,
    /// and a menu of its actions (`[command_output] blocks`).
    public var commandBlocks = true
    /// The command line of the agent that Ask Agent runs in a new tab;
    /// empty hides the item (`[command_output] agent`).
    public var commandAgent = ""
    /// Which theme shows (`[theme] mode`).
    public var themeMode: ThemeMode
    /// Costa Brava Day with the colours of `[theme.light]`'s theme file,
    /// then of its keys.
    public var lightTheme: Theme
    /// Costa Brava Night with the colours of `[theme]`'s or `[theme.dark]`'s
    /// theme file, then of their keys.
    public var darkTheme: Theme
    /// The theme files these settings read, or every place a theme's name
    /// was looked for, so the config's watch follows them too.
    public var themePaths: [String] = []
    /// The theme that shows now: the dark one until `appearance(systemIsDark:)`
    /// says what macOS shows.
    public var theme: Theme
    /// Whether `theme` is light or dark, which a program hears of
    /// (`Terminal+ColorScheme`): its background decides, as for the window.
    public var colorScheme: ColorScheme { theme.colorScheme }
    public var background: RGB { theme.background }
    public var foreground: RGB { theme.foreground }
    public var cursor: RGB { theme.cursor }
    /// Drawn over the selected cells, under their text.
    public var selection: RGBA { theme.selection }
    public var palette: [RGB] { theme.palette }
    /// The drop-down terminal of the global hotkey (`[quick_terminal]`).
    public var quickTerminal = Settings.quickDefaults
    /// What the bell does (`[bell]`).
    public var bell = Settings.bellDefaults
    /// A program's use of the clipboard and copy on select (`[clipboard]`).
    public var clipboard = Settings.clipboardDefaults
    /// Open the windows and tabs of the last quit again at launch (`[session] restore`).
    public var restoreSession = true
    /// A tab for each tmux session (`[tmux]`).
    public var tmuxTabs = Settings.tmuxDefaults
    /// The kitty graphics protocol (`[images]`).
    public var images = Settings.imageDefaults
    /// The cursor's shape and blink until a program sets its own (`[cursor]`).
    public var cursorOptions = Settings.cursorDefaults
    /// A program's status reports, OSC 7501 (`[agent_status]`).
    public var agentStatus = Settings.agentStatusDefaults
    /// A key typed into the terminal hides the pointer until the mouse
    /// moves (`[mouse] hide_while_typing`).
    public var hideWhileTyping = true
    /// Secure keyboard entry (`[security]`).
    public var security = Settings.securityDefaults
    /// The secret panel, the keychain and the askpass (`[secrets]`).
    public var secrets = Settings.secretsDefaults
    /// A colour for each tab, by rules (`[tab_colors]`).
    public var tabColors = TabColors.Options()
    /// A command of the person's own for every notice (`[notifications]
    /// command`, `command_when`, `away_after`).
    public var noticeCommand = NoticeCommand.Options()
    /// The person's own keys (`[keybindings]`).
    public var keyBindings = KeyBindings()
    /// The editor that a file with a line opens in (`[links] editor`); nil
    /// shows the file in the Finder.
    public var editor: EditorCommand?
    /// The labels and the extra patterns of hints (`[hints]`).
    public var hints = Hints.Options()
    /// `[links] rules` (`LinkRule`).
    public var linkRules: [LinkRule] = []
    public private(set) var refused: [String] = []

    public static let standard = Settings(config: ConfigFile(text: ConfigFile.template))

    /// `themes` finds the theme files; nil takes the folders of `environment`.
    public init(config: ConfigFile, environment: [String: String] = [:], themes: ThemeFiles? = nil) {
        let fallback = Self.defaults
        var refused: [String] = []

        func take<T>(_ key: String, _ read: (String) -> T?, _ valid: (T) -> Bool = { _ in true }, else value: T) -> T {
            guard config[key] != nil else { return value }
            if let found = read(key), valid(found) { return found }
            refused.append(key)
            return value
        }

        fontFamily = take("font.family", config.string, else: fallback.fontFamily)
        fontSize = take("font.size", config.double, { FontZoom.sizes.contains($0) }, else: fallback.fontSize)
        fontStyle = take("font.style", config.string, else: fallback.fontStyle)
        lineHeight = take("font.line_height", config.double, { Typeface.lineHeights.contains($0) }, else: fallback.lineHeight)
        fontFeatures = take("font.features", { config.strings($0).flatMap(FontFeature.list) }, else: fallback.fontFeatures)
        padding = take("window.padding", config.int, { (0...200).contains($0) }, else: fallback.padding)
        opacity = take("window.opacity", config.double, { (0...1).contains($0) }, else: fallback.opacity)
        blur = take("window.blur", config.bool, else: fallback.blur)
        scrollbar = take(
            "window.scrollbar", { config.string($0).flatMap(ScrollbarMode.init(rawValue:)) }, else: fallback.scrollbar)
        scrollback = take("terminal.scrollback", config.int, { (0...1_000_000).contains($0) }, else: fallback.scrollback)
        let command = take("shell.command", config.string, else: "")
        shell = command.isEmpty ? (environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh") : command
        desktopNotifications = take("notifications.desktop", config.bool, else: fallback.desktopNotifications)
        agentSocket = take("agent.socket", config.bool, else: fallback.agentSocket)
        askAgain = take("folders.ask_again", config.bool, else: fallback.askAgain)
        optionAsAlt = take(
            "keyboard.option_as_alt", { config.string($0).flatMap(OptionAsAlt.init(rawValue:)) }, else: fallback.optionAsAlt)
        links = take("links.enabled", config.bool, else: fallback.links)
        searchMatch = take("search.match", { config.string($0).flatMap(RGBA.init(hex:)) }, else: fallback.searchMatch)
        searchCurrent = take(
            "search.current", { config.string($0).flatMap(RGBA.init(hex:)) }, else: fallback.searchCurrent)
        shellIntegration = take("shell_integration.enabled", config.bool, else: fallback.shellIntegration)
        notifyAfter = take(
            "shell_integration.notify_after", config.double, { (0...86_400).contains($0) }, else: fallback.notifyAfter)
        sshTerminfo = take("shell_integration.ssh_terminfo", config.bool, else: fallback.sshTerminfo)
        clickMovesCursor = take(
            "shell_integration.click_moves_cursor", config.bool, else: fallback.clickMovesCursor)
        promptMarks = take("command_output.marks", config.bool, else: fallback.promptMarks)
        commandBlocks = take("command_output.blocks", config.bool, else: fallback.commandBlocks)
        commandAgent = take("command_output.agent", config.string, else: fallback.commandAgent)
            .trimmingCharacters(in: .whitespaces)
        themeMode = take("theme.mode", { config.string($0).flatMap(ThemeMode.init(rawValue:)) }, else: fallback.themeMode)
        // The colours of `[theme]`, which config files had before the light
        // theme, are the dark theme's: `--print-config` wrote all of Night's
        // there, so taken by both they would hide Day. Then `[theme.dark]`
        // and `[theme.light]` set their own.
        // A theme file comes between the base theme and the colour keys,
        // and `[theme.dark]`'s file or name over `[theme]`'s.
        let files = themes ?? ThemeFiles(environment: environment)
        var watched: [String] = []
        func themeFile(_ sections: [String]) -> ThemeFile {
            var source: (key: String, file: String?, name: String?)?
            for section in sections {
                let file = take(section + ".file", config.string, else: "").trimmingCharacters(in: .whitespaces)
                let name = take(section + ".name", config.string, else: "").trimmingCharacters(in: .whitespaces)
                if !file.isEmpty, !name.isEmpty { refused.append("\(section).name (\(section).file is set too)") }
                if !file.isEmpty {
                    source = (section + ".file", file, nil)
                } else if !name.isEmpty {
                    source = (section + ".name", nil, name)
                }
            }
            guard let source else { return ThemeFile() }
            let (read, paths) = files.read(file: source.file, name: source.name)
            watched += paths
            switch read {
            case .success(let file): return file
            case .failure(let problem):
                refused.append("\(source.key) (\(problem.message))")
                return ThemeFile()
            }
        }
        darkTheme = themeFile(["theme", "theme.dark"]).applied(to: fallback.darkTheme)
            .overridden(by: config, section: "theme", refused: &refused)
            .overridden(by: config, section: "theme.dark", refused: &refused)
        lightTheme = themeFile(["theme.light"]).applied(to: fallback.lightTheme)
            .overridden(by: config, section: "theme.light", refused: &refused)
        themePaths = watched
        theme = themeMode.isDark(systemIsDark: true) ? darkTheme : lightTheme
        let quick = fallback.quickTerminal
        quickTerminal = QuickTerminal.Options(
            enabled: take("quick_terminal.enabled", config.bool, else: quick.enabled),
            hotkey: take("quick_terminal.hotkey", { config.string($0).flatMap { try? Hotkey($0) } }, else: quick.hotkey),
            height: take("quick_terminal.height", config.double, { QuickTerminal.heights.contains($0) }, else: quick.height),
            hideOnBlur: take("quick_terminal.hide_on_blur", config.bool, else: quick.hideOnBlur),
            tmuxSession: take("quick_terminal.tmux_session", config.string, else: quick.tmuxSession)
                .trimmingCharacters(in: .whitespaces),
            perProject: take("quick_terminal.per_project", config.bool, else: quick.perProject))
        let bell = fallback.bell
        self.bell = BellOptions(
            visual: take("bell.visual", config.bool, else: bell.visual),
            sound: take("bell.sound", config.bool, else: bell.sound),
            attention: take("bell.attention", config.bool, else: bell.attention))
        let clip = fallback.clipboard
        clipboard = Clipboard.Options(
            write: take(
                "clipboard.write", { config.string($0).flatMap(ClipboardAccess.init(rawValue:)) }, { $0 != .ask },
                else: clip.write),
            read: take("clipboard.read", { config.string($0).flatMap(ClipboardAccess.init(rawValue:)) }, else: clip.read),
            copyOnSelect: take("clipboard.copy_on_select", config.bool, else: clip.copyOnSelect),
            notice: take("clipboard.notice", config.bool, else: clip.notice),
            pasteProtection: take("clipboard.paste_protection", config.bool, else: clip.pasteProtection))
        restoreSession = take("session.restore", config.bool, else: fallback.restoreSession)
        var picker = fallback.tmuxTabs.picker
        if config["links.rules"] != nil {
            switch config.strings("links.rules").map(LinkRule.rules) {
            case .success(let read)?: linkRules = read
            case .failure(let problem)?: refused.append("links.rules (\(problem.message))")
            case nil: refused.append("links.rules")
            }
        }
        if config["tmux.picker"] != nil {
            switch config.strings("tmux.picker").map(TmuxPicker.rules) {
            case .success(let read)?: picker = read
            case .failure(let problem)?: refused.append("tmux.picker (\(problem.message))")
            case nil: refused.append("tmux.picker")
            }
        }
        tmuxTabs = TmuxTabs.Options(
            enabled: take("tmux.tabs", config.bool, else: fallback.tmuxTabs.enabled),
            session: take(
                "tmux.session", config.string, { !$0.trimmingCharacters(in: .whitespaces).isEmpty },
                else: fallback.tmuxTabs.session),
            layout: take("tmux.layout", config.string, else: fallback.tmuxTabs.layout).trimmingCharacters(in: .whitespaces),
            follow: take("tmux.follow", config.bool, else: fallback.tmuxTabs.follow),
            notify: take("tmux.notify", config.bool, else: fallback.tmuxTabs.notify),
            reconnect: take(
                "tmux.reconnect", { config.string($0).flatMap(ReconnectMode.init(rawValue:)) },
                else: fallback.tmuxTabs.reconnect),
            hostLayout: take("tmux.host_layout", config.bool, else: fallback.tmuxTabs.hostLayout),
            picker: picker,
            launchAgent: take("tmux.launch_agent", config.bool, else: fallback.tmuxTabs.launchAgent),
            sshAgent: take("tmux.ssh_agent", config.bool, else: fallback.tmuxTabs.sshAgent))
        let pictures = fallback.images
        images = ImageOptions(
            enabled: take("images.enabled", config.bool, else: pictures.enabled),
            memoryLimit: take(
                "images.memory_limit", config.int, { ImageOptions.memoryLimits.contains($0) }, else: pictures.memoryLimit))
        let caret = fallback.cursorOptions
        cursorOptions = CursorOptions(
            style: take(
                "cursor.style", { config.string($0).flatMap(CursorShape.init(rawValue:)) },
                { CursorOptions.styles.contains($0) }, else: caret.style),
            blink: take("cursor.blink", config.bool, else: caret.blink))
        let agent = fallback.agentStatus
        agentStatus = AgentStatusOptions(
            enabled: take("agent_status.enabled", config.bool, else: agent.enabled),
            notify: take("agent_status.notify", config.bool, else: agent.notify),
            menuBar: take("agent_status.menu_bar", config.bool, else: agent.menuBar),
            remindAfter: take(
                "agent_status.remind_after", config.int,
                { $0 == 0 || AgentStatusOptions.remindAfterRange.contains($0) }, else: agent.remindAfter))
        hideWhileTyping = take("mouse.hide_while_typing", config.bool, else: fallback.hideWhileTyping)
        let secure = fallback.security
        security = SecureInput.Options(
            manual: take("security.secure_input", config.bool, else: secure.manual),
            automatic: take("security.auto_secure_input", config.bool, else: secure.automatic))
        secrets = SecretOptions(
            keychain: take("secrets.keychain", config.bool, else: fallback.secrets.keychain),
            askpass: take("secrets.askpass", config.bool, else: fallback.secrets.askpass))
        // A rule that cannot be read is named with what is wrong with it.
        var rules = fallback.tabColors.rules
        if config["tab_colors.rules"] != nil {
            switch config.strings("tab_colors.rules").map(TabColors.rules) {
            case .success(let read)?: rules = read
            case .failure(let problem)?: refused.append("tab_colors.rules (\(problem.message))")
            case nil: refused.append("tab_colors.rules")
            }
        }
        tabColors = TabColors.Options(
            rules: rules,
            style: take(
                "tab_colors.style", { config.string($0).flatMap(TabColors.Style.init(rawValue:)) },
                else: fallback.tabColors.style),
            fromPrograms: take("tab_colors.from_programs", config.bool, else: fallback.tabColors.fromPrograms),
            icons: take("tab_colors.icons", config.bool, else: fallback.tabColors.icons))
        let notice = fallback.noticeCommand
        noticeCommand = NoticeCommand.Options(
            command: take("notifications.command", config.string, else: notice.command),
            when: take(
                "notifications.command_when", { config.string($0).flatMap(NoticeCommand.When.init(rawValue:)) },
                else: notice.when),
            awayAfter: take(
                "notifications.away_after", config.int, { NoticeCommand.Options.awayAfterRange.contains($0) },
                else: notice.awayAfter))
        // Each line of `[keybindings]` is a binding; one that cannot be read
        // is named with what is wrong with it, and the others still bind.
        var bindings: [(chord: String, action: String)] = []
        var seen = Set<String>()
        for path in config.keys where path.hasPrefix("keybindings.") && seen.insert(path).inserted {
            let chord = String(path.dropFirst("keybindings.".count))
            if let action = config.string(path) {
                bindings.append((chord, action))
            } else if config[path] != nil {
                refused.append("keybindings \"\(chord)\": the action is a quoted string")
            }
        }
        let (keys, problems) = KeyBindings.read(bindings)
        keyBindings = keys
        refused += problems.map { "keybindings \($0.message)" }
        if let text = config.string("links.editor") {
            do throws(EditorCommand.Problem) {
                editor = try EditorCommand(text)
            } catch {
                refused.append("links.editor (\(error.message))")
            }
        } else if config["links.editor"] != nil {
            refused.append("links.editor")
        }
        hints = Hints.Options(
            alphabet: take("hints.alphabet", config.string, Hints.validAlphabet, else: fallback.hints.alphabet),
            patterns: take(
                "hints.patterns", config.strings, { $0.allSatisfy { Hints.pattern($0) != nil } },
                else: fallback.hints.patterns))
        self.refused = refused
    }

    private init(
        fontFamily: String, fontSize: Double, padding: Int, scrollback: Int, desktopNotifications: Bool,
        agentSocket: Bool, askAgain: Bool, optionAsAlt: OptionAsAlt, links: Bool, themeMode: ThemeMode,
        searchMatch: RGBA, searchCurrent: RGBA
    ) {
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.padding = padding
        self.scrollback = scrollback
        self.shell = "/bin/zsh"
        self.desktopNotifications = desktopNotifications
        self.agentSocket = agentSocket
        self.askAgain = askAgain
        self.optionAsAlt = optionAsAlt
        self.links = links
        self.searchMatch = searchMatch
        self.searchCurrent = searchCurrent
        self.themeMode = themeMode
        self.lightTheme = .day
        self.darkTheme = .night
        self.theme = .night
    }

    /// These settings with the theme for the macOS appearance: in
    /// `ThemeMode.system` the dark one when macOS is dark.
    public func appearance(systemIsDark: Bool) -> Settings {
        var settings = self
        settings.theme = themeMode.isDark(systemIsDark: systemIsDark) ? darkTheme : lightTheme
        return settings
    }

    /// The values a missing or broken key falls back to; the template says
    /// the same, and a test holds the two together.
    static let defaults = Settings(
        fontFamily: Typeface.defaultFamily, fontSize: 14, padding: 12, scrollback: 10_000, desktopNotifications: true,
        agentSocket: true, askAgain: true, optionAsAlt: .left, links: true, themeMode: .system,
        searchMatch: RGBA(hex: "#f2c46d4d")!, searchCurrent: RGBA(hex: "#f2a65ab3")!
    )

    /// `[quick_terminal]`'s defaults, as the template writes them.
    static let quickDefaults = QuickTerminal.Options(
        enabled: false, hotkey: try! Hotkey("ctrl+`"), height: 0.4, hideOnBlur: true)

    /// `[bell]`'s defaults, as the template writes them.
    static let bellDefaults = BellOptions(visual: true, sound: true, attention: true)
    /// `[clipboard]`'s defaults, as the template writes them.
    /// `[tmux]`'s defaults, as the template writes them.
    static let tmuxDefaults = TmuxTabs.Options(enabled: false, session: "Main")
    static let clipboardDefaults = Clipboard.Options(write: .allow, read: .deny, copyOnSelect: false, notice: false)
    /// `[images]`'s defaults, as the template writes them.
    static let imageDefaults = ImageOptions(enabled: true, memoryLimit: 320)
    /// `[cursor]`'s defaults, as the template writes them.
    static let cursorDefaults = CursorOptions(style: .block, blink: true)
    /// `[agent_status]`'s defaults, as the template writes them.
    static let agentStatusDefaults = AgentStatusOptions(enabled: true, notify: true, menuBar: false, remindAfter: 0)
    /// `[security]`'s defaults, as the template writes them.
    static let securityDefaults = SecureInput.Options(manual: false, automatic: true)
    /// `[secrets]`'s defaults, as the template writes them.
    static let secretsDefaults = SecretOptions(keychain: true, askpass: true)
}
