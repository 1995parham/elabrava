import Foundation

/// Text that a program sends to be shown outside the terminal: a title,
/// a notification, a program status, a host name.
public enum ProgramText {
    /// The text without control characters and invisible formatting (the
    /// direction overrides and isolates, the zero-width characters), as the
    /// library asks of text shown outside the terminal, and without white
    /// space at its ends. A control character becomes a space. The
    /// zero-width non-joiner stays: Persian needs it.
    public static func cleaned(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control: scalars.append(" ")
            case .format where scalar != "\u{200C}": continue
            default: scalars.append(scalar)
            }
        }
        return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
