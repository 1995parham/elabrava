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
    public var padding: Int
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
    public var background: RGB
    public var foreground: RGB
    public var cursor: RGB
    /// Drawn over the selected cells, under their text.
    public var selection: RGBA
    public var palette: [RGB]
    /// The find bar's matches (`[search] match`), drawn under their text.
    public var searchMatch: RGBA
    /// The match that Return moves from (`[search] current`).
    public var searchCurrent: RGBA
    /// Start zsh with the shell integration (`[shell_integration] enabled`).
    public var shellIntegration = true
    /// A command that ran longer than this, in seconds, gives a notification
    /// when it ends behind (`[shell_integration] notify_after`); 0 never.
    public var notifyAfter = 10.0
    public private(set) var refused: [String] = []

    public static let standard = Settings(config: ConfigFile(text: ConfigFile.template))

    public init(config: ConfigFile, environment: [String: String] = [:]) {
        let fallback = Self.defaults
        var refused: [String] = []

        func take<T>(_ key: String, _ read: (String) -> T?, _ valid: (T) -> Bool = { _ in true }, else value: T) -> T {
            guard config[key] != nil else { return value }
            if let found = read(key), valid(found) { return found }
            refused.append(key)
            return value
        }
        func color(_ key: String, else value: RGB) -> RGB {
            take(key, { config.string($0).flatMap(RGB.init(hex:)) }, else: value)
        }

        fontFamily = take("font.family", config.string, else: fallback.fontFamily)
        fontSize = take("font.size", config.double, { (6...72).contains($0) }, else: fallback.fontSize)
        padding = take("window.padding", config.int, { (0...200).contains($0) }, else: fallback.padding)
        scrollback = take("terminal.scrollback", config.int, { (0...1_000_000).contains($0) }, else: fallback.scrollback)
        let command = take("shell.command", config.string, else: "")
        shell = command.isEmpty ? (environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh") : command
        desktopNotifications = take("notifications.desktop", config.bool, else: fallback.desktopNotifications)
        agentSocket = take("agent.socket", config.bool, else: fallback.agentSocket)
        askAgain = take("folders.ask_again", config.bool, else: fallback.askAgain)
        optionAsAlt = take(
            "keyboard.option_as_alt", { config.string($0).flatMap(OptionAsAlt.init(rawValue:)) }, else: fallback.optionAsAlt)
        links = take("links.enabled", config.bool, else: fallback.links)
        background = color("theme.background", else: fallback.background)
        foreground = color("theme.foreground", else: fallback.foreground)
        cursor = color("theme.cursor", else: fallback.cursor)
        selection = take("theme.selection", { config.string($0).flatMap(RGBA.init(hex:)) }, else: fallback.selection)
        palette = take(
            "theme.palette", { config.strings($0)?.compactMap(RGB.init(hex:)) }, { $0.count == 16 }, else: fallback.palette)
        searchMatch = take("search.match", { config.string($0).flatMap(RGBA.init(hex:)) }, else: fallback.searchMatch)
        searchCurrent = take(
            "search.current", { config.string($0).flatMap(RGBA.init(hex:)) }, else: fallback.searchCurrent)
        shellIntegration = take("shell_integration.enabled", config.bool, else: fallback.shellIntegration)
        notifyAfter = take(
            "shell_integration.notify_after", config.double, { (0...86_400).contains($0) }, else: fallback.notifyAfter)
        self.refused = refused
    }

    private init(
        fontFamily: String, fontSize: Double, padding: Int, scrollback: Int, desktopNotifications: Bool,
        agentSocket: Bool, askAgain: Bool, optionAsAlt: OptionAsAlt, links: Bool, background: RGB, foreground: RGB,
        cursor: RGB, selection: RGBA, palette: [RGB], searchMatch: RGBA, searchCurrent: RGBA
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
        self.background = background
        self.foreground = foreground
        self.cursor = cursor
        self.selection = selection
        self.palette = palette
        self.searchMatch = searchMatch
        self.searchCurrent = searchCurrent
    }

    /// The values a missing or broken key falls back to; the template says
    /// the same, and a test holds the two together.
    static let defaults = Settings(
        fontFamily: Typeface.defaultFamily, fontSize: 14, padding: 12, scrollback: 10_000, desktopNotifications: true,
        agentSocket: true, askAgain: true, optionAsAlt: .left, links: true, background: RGB(hex: "#0b1a24")!,
        foreground: RGB(hex: "#e8e1d3")!, cursor: RGB(hex: "#f2a65a")!, selection: RGBA(hex: "#e8d5a859")!,
        palette: [
            "#132835", "#e0605a", "#7cc28a", "#f2c46d", "#4fa3d9", "#c983c9", "#5cc8c0", "#d9d2c5",
            "#2e4a5c", "#ff7b6e", "#9be0a6", "#ffd98a", "#7cc0f0", "#e6a3e6", "#86e3da", "#fbf7ee",
        ].map { RGB(hex: $0)! },
        searchMatch: RGBA(hex: "#f2c46d4d")!, searchCurrent: RGBA(hex: "#f2a65ab3")!
    )
}
