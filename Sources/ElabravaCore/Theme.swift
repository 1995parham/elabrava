import Foundation

/// The colours of a terminal: the default background, text and cursor, the
/// colour over selected text and the 16 colours programs ask for by number.
public struct Theme: Sendable, Equatable {
    public var background: RGB
    public var foreground: RGB
    public var cursor: RGB
    /// Drawn over the selected cells, under their text.
    public var selection: RGBA
    /// Black, red, green, yellow, blue, magenta, cyan, white, then the bright eight.
    public var palette: [RGB]

    public init(background: RGB, foreground: RGB, cursor: RGB, selection: RGBA, palette: [RGB]) {
        self.background = background
        self.foreground = foreground
        self.cursor = cursor
        self.selection = selection
        self.palette = palette
    }

    /// "Costa Brava Night": sand on a night sea, the colours of the logo.
    public static let night = Theme(
        background: RGB(hex: "#0b1a24")!, foreground: RGB(hex: "#e8e1d3")!, cursor: RGB(hex: "#f2a65a")!,
        selection: RGBA(hex: "#e8d5a859")!,
        palette: [
            "#132835", "#e0605a", "#7cc28a", "#f2c46d", "#4fa3d9", "#c983c9", "#5cc8c0", "#d9d2c5",
            "#2e4a5c", "#ff7b6e", "#9be0a6", "#ffd98a", "#7cc0f0", "#e6a3e6", "#86e3da", "#fbf7ee",
        ].map { RGB(hex: $0)! })

    /// "Costa Brava Day": the deep sea on warm sand, with a terracotta
    /// cursor that the sand of the letter under it reads on. Each colour programs use for text reads
    /// on the sand (a test holds the contrast).
    public static let day = Theme(
        background: RGB(hex: "#f4ead5")!, foreground: RGB(hex: "#0b3a53")!, cursor: RGB(hex: "#b4532f")!,
        selection: RGBA(hex: "#4fa3d950")!,
        palette: [
            "#0b1a24", "#b2382f", "#2b7238", "#875f00", "#1d5f9e", "#8e3f8e", "#16706b", "#6b6255",
            "#4a5a66", "#ad3229", "#286c35", "#7f5900", "#2766a8", "#9c429b", "#146a65", "#857a6c",
        ].map { RGB(hex: $0)! })

    /// The theme with the colours a config table sets: `section.background`,
    /// `section.foreground`, `section.cursor`, `section.selection` and
    /// `section.palette`. A value that is not valid keeps the colour, and
    /// `refused` gets its key.
    func overridden(by config: ConfigFile, section: String, refused: inout [String]) -> Theme {
        var theme = self
        func take<T>(_ name: String, _ read: (String) -> T?, _ valid: (T) -> Bool = { _ in true }, into value: inout T) {
            let key = section + "." + name
            guard config[key] != nil else { return }
            if let found = read(key), valid(found) { value = found } else { refused.append(key) }
        }
        let color = { (key: String) in config.string(key).flatMap(RGB.init(hex:)) }
        take("background", color, into: &theme.background)
        take("foreground", color, into: &theme.foreground)
        take("cursor", color, into: &theme.cursor)
        take("selection", { config.string($0).flatMap(RGBA.init(hex:)) }, into: &theme.selection)
        take("palette", { config.strings($0)?.compactMap(RGB.init(hex:)) }, { $0.count == 16 }, into: &theme.palette)
        return theme
    }
}

/// Which theme a window shows (`[theme] mode`): the one of the macOS
/// appearance, or always the light or the dark one.
public enum ThemeMode: String, Sendable, Equatable {
    case system
    case light
    case dark

    /// Whether the dark theme shows, with macOS in the dark appearance or not.
    public func isDark(systemIsDark: Bool) -> Bool {
        switch self {
        case .system: systemIsDark
        case .light: false
        case .dark: true
        }
    }
}

extension RGB {
    /// The relative luminance of WCAG 2: 0 for black, 1 for white.
    public var luminance: Double {
        func linear(_ channel: UInt8) -> Double {
            let value = Double(channel) / 255
            return value <= 0.039_28 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// The contrast ratio of WCAG 2 between two colours, from 1 to 21.
    public func contrast(with other: RGB) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
