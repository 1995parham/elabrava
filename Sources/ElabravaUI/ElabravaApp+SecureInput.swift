import AppKit
import ElabravaCore

/// Elabrava › Secure Keyboard Entry and the automatic secure input at a
/// password prompt, through `SecureKeyboard`.
extension ElabravaApp {
    /// From `applicationDidFinishLaunching`: the owner of secure input,
    /// following the terminal in the key window.
    func startSecureKeyboard(_ settings: Settings) -> SecureKeyboard {
        let secure = SecureKeyboard(
            options: settings.security,
            front: { [terminals] in NSApp.keyWindow.flatMap(terminals.view(of:)) },
            views: { [terminals] in terminals.all.map(\.view) })
        secure.next = { [terminals] in
            NSApp.orderedWindows.lazy.compactMap { terminals.view(of: $0.tabGroup?.selectedWindow ?? $0) }.first
        }
        secure.start()
        secureKeyboard = secure
        return secure
    }

    /// The menu item: on or off for every tab until the app quits.
    @objc func toggleSecureKeyboardEntry(_ sender: Any?) {
        secureKeyboard?.toggle()
    }

    /// The menu item's check mark is the person's choice.
    func validateSecureKeyboardEntry(_ item: NSMenuItem) -> Bool {
        item.state = secureKeyboard?.manual == true ? .on : .off
        return secureKeyboard != nil
    }
}
