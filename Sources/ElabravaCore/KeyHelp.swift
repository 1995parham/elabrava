import Foundation

/// Help › Keyboard Shortcuts (⌘/): the command palette's view with only
/// the lines that have a key. The person's `[keybindings]` come first,
/// then the menu's items with a key equivalent, then, over a tmux client,
/// tmux's prefix bindings (`TmuxBindings`). A pick runs the line as the
/// palette does. `docs/specs/keybindings.md` has the rules.
public enum KeyHelp {
    public static let placeholder = "Find a key or what it does"

    /// The prefix of a binding's line id.
    static let idPrefix = "binding:"

    /// A line for each binding of `[keybindings]`, in the file's order.
    public static func items(_ bindings: KeyBindings) -> [PaletteItem] {
        bindings.lines.map { line in
            PaletteItem(
                id: idPrefix + line.chord.description, title: title(line.action), detail: "Your Keys",
                shortcut: shown(line.chord), keywords: [line.action, line.chord.description])
        }
    }

    /// The chord of a binding's line id; nil for another line.
    public static func chord(_ id: String) -> String? {
        guard id.hasPrefix(idPrefix) else { return nil }
        let chord = String(id.dropFirst(idPrefix.count))
        return chord.isEmpty ? nil : chord
    }

    /// What a binding's line says: its action as the file writes it, or,
    /// for `none`, that the program gets the key.
    static func title(_ action: String) -> String {
        action.lowercased() == "none" ? "Give the Key to the Program" : action
    }

    /// The lines of the help: `bindings`, then each of `others` that has a
    /// key and whose key no binding takes (a binding of ⌘D hides the menu
    /// item of ⌘D, which the key no longer runs).
    public static func lines(bindings: [PaletteItem], others: [PaletteItem]) -> [PaletteItem] {
        let taken = Set(bindings.map(\.shortcut))
        return bindings + others.filter { !$0.shortcut.isEmpty && !taken.contains($0.shortcut) }
    }

    /// A chord as a menu shows a key: the modifiers in the order ⌃⌥⇧⌘,
    /// then the key, so a binding and a menu item of the same key have the
    /// same text.
    public static func shown(_ chord: KeyBindings.Chord) -> String {
        var text = ""
        if chord.mods.contains(.control) { text += "⌃" }
        if chord.mods.contains(.option) { text += "⌥" }
        if chord.mods.contains(.shift) { text += "⇧" }
        if chord.mods.contains(.command) { text += "⌘" }
        return text + name(chord.key)
    }

    static func name(_ key: String) -> String {
        let names = [
            "enter": "↩", "return": "↩", "tab": "⇥", "escape": "⎋", "esc": "⎋", "backspace": "⌫", "delete": "⌦",
            "up": "↑", "down": "↓", "left": "←", "right": "→", "home": "↖", "end": "↘", "pageup": "⇞",
            "pagedown": "⇟", "space": "Space", "insert": "Insert",
        ]
        return names[key] ?? key.uppercased()
    }
}
