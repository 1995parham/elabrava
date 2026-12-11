import AppKit
import ElabravaCore

extension ElabravaApp {
    /// ⇧⌘P: opens the command palette over the terminal that has the keys
    /// (the quick terminal's too), else over the tab in front, or closes it.
    @objc func showCommandPalette(_ sender: Any?) {
        let tabs = terminals.tabs
        let key = tabs.first { $0.window === keyWindow() }
        guard let tab = key ?? tabs.first(where: { $0.window === terminals.frontWindow }) else { return }
        palette.toggle(in: tab.view)
    }

    /// ⌘/: Help › Keyboard Shortcuts over the terminal that has the keys,
    /// else over the tab in front, or closes it.
    @objc func showKeyboardShortcuts(_ sender: Any?) {
        let tabs = terminals.tabs
        let key = tabs.first { $0.window === keyWindow() }
        guard let tab = key ?? tabs.first(where: { $0.window === terminals.frontWindow }) else { return }
        palette.toggleHelp(in: tab.view)
    }
}
