import Foundation

/// Whether the terminal shows a light or a dark theme. A program asks with
/// `CSI ? 996 n`, or sets mode 2031 to hear of each change, and picks its
/// own colours to match (`Terminal+ColorScheme`).
public enum ColorScheme: Sendable, Equatable {
    case light
    case dark
}

extension Theme {
    /// Dark when the background is dark (`RGB.isDark`), the rule the
    /// window's look follows too, so a `[theme.light]` with a dark
    /// background is dark.
    public var colorScheme: ColorScheme { background.isDark ? .dark : .light }
}
