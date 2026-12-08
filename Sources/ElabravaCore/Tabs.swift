/// The arithmetic of a window's tabs, by their place from the left (0 is
/// the first tab). macOS keeps the order, which the person can change by
/// dragging; the menu's keys only ask which place to go to.
public enum Tabs {
    /// The tab after `index`; after the last one comes the first.
    public static func next(after index: Int, count: Int) -> Int? {
        guard count > 0, (0..<count).contains(index) else { return nil }
        return (index + 1) % count
    }

    /// The tab before `index`; before the first one comes the last.
    public static func previous(before index: Int, count: Int) -> Int? {
        guard count > 0, (0..<count).contains(index) else { return nil }
        return (index + count - 1) % count
    }

    /// The tab that ⌘1 to ⌘9 selects: `number` 1 to 8 is that tab when the
    /// window has it, and 9 is always the last tab, as in Safari and Terminal.
    public static func numbered(_ number: Int, count: Int) -> Int? {
        guard count > 0, (1...9).contains(number) else { return nil }
        if number == 9 { return count - 1 }
        return number <= count ? number - 1 : nil
    }

    /// The title of a tab and of its window: the program's title (OSC 0 or
    /// OSC 2), cleaned (`ProgramText.cleaned`) and without a lock or a
    /// broadcast's mark in front, so only `SecureInput.title` and
    /// `Broadcast.title` put them there; or the app's name while the
    /// program has set none.
    public static func title(_ programTitle: String) -> String {
        let marks = [SecureInput.lock.unicodeScalars, Broadcast.mark.unicodeScalars]
        var title = Substring(ProgramText.cleaned(programTitle)).unicodeScalars
        while let mark = marks.first(where: { title.starts(with: $0) }) {
            title = title.dropFirst(mark.count).drop { $0.properties.isWhitespace || $0.properties.isVariationSelector }
        }
        return title.isEmpty ? "Elabrava" : String(title)
    }
}

extension RGB {
    /// Whether the colour is dark (its luma below the middle), so the title
    /// bar and the tab bar over it take the dark look whatever the macOS
    /// appearance is.
    public var isDark: Bool {
        0.2126 * Double(red) + 0.7152 * Double(green) + 0.0722 * Double(blue) < 128
    }
}
