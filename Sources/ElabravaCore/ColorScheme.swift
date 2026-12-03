import Foundation

/// Whether the terminal shows a light or a dark theme. A program asks with
/// `CSI ? 996 n`, or sets mode 2031 to hear of each change, and picks its
/// own colours to match (`Terminal+ColorScheme`).
public enum ColorScheme: Sendable, Equatable {
    case light
    case dark
}

extension ThemeMode {
    /// The scheme of the theme that shows, with macOS in the dark
    /// appearance or not.
    public func colorScheme(systemIsDark: Bool) -> ColorScheme {
        isDark(systemIsDark: systemIsDark) ? .dark : .light
    }
}
