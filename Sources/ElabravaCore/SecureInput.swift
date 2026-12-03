import Darwin
import Foundation

/// Secure keyboard entry: while it is on, macOS gives the keys to this app
/// only, and no other process can watch them with an event tap. It is on
/// when the person turned it on (Elabrava › Secure Keyboard Entry,
/// `[security] secure_input`) or, with `auto_secure_input`, while the tab in
/// front asks for a password; and only while the app is active, as in
/// Terminal.
public struct SecureInput: Sendable, Equatable {
    /// `[security]`.
    public struct Options: Sendable, Equatable {
        /// Secure keyboard entry at launch (`secure_input`); the menu item
        /// changes it until the app quits.
        public var manual: Bool
        /// On while the tab in front asks for a password (`auto_secure_input`).
        public var automatic: Bool

        public init(manual: Bool, automatic: Bool) {
            self.manual = manual
            self.automatic = automatic
        }
    }

    /// What to tell macOS.
    public enum Change: Sendable, Equatable {
        case enable, disable
    }

    /// Whether this app has secure input on now: at most one
    /// `EnableSecureEventInput` is outstanding.
    public private(set) var isOn = false

    public init() {}

    /// Whether the terminal's local modes (`c_lflag`) are a password
    /// prompt's: no echo, but still line by line (canonical). sudo, ssh,
    /// gopass and the shell's `read -s` read a password so; a full-screen
    /// program and the shell's line editor turn off canonical mode too.
    public static func isPasswordPrompt(localModes: tcflag_t) -> Bool {
        localModes & tcflag_t(ECHO) == 0 && localModes & tcflag_t(ICANON) != 0
    }

    /// Whether a tab wants secure input: when the person turned it on and
    /// the tab has the keys (`hasKeys`: the tab in front, or the one that
    /// had them last while the app is behind), and in any tab while it asks
    /// for a password and `automatic` is on. A tab behind gets no keys, so
    /// the person's choice alone does not lock it.
    public static func wanted(manual: Bool, hasKeys: Bool, automatic: Bool, passwordPrompt: Bool) -> Bool {
        (manual && hasKeys) || (automatic && passwordPrompt)
    }

    /// Follows the front tab's wish while the app is active; the change to
    /// make, when there is one. An inactive app never holds it.
    public mutating func update(wanted: Bool, appActive: Bool) -> Change? {
        let on = wanted && appActive
        guard on != isOn else { return nil }
        isOn = on
        return on ? .enable : .disable
    }

    /// The app quits: let it go, when it is held.
    public mutating func stop() -> Change? {
        update(wanted: false, appActive: false)
    }

    /// How long after the line of a password prompt goes to the program
    /// its modes are read again. The program turns echo back on soon after
    /// it reads the line (0.3 ms for the `read -s` of zsh and bash, about
    /// 4 ms for `stty echo`), so a read at once is too early; the poll
    /// stays the fallback.
    public static let checksAfterLine: [TimeInterval] = [0.01, 0.1]

    /// Whether input to a password prompt ends its line (Return, or a
    /// newline that a paste or `ctl send` carries), after which the prompt
    /// is likely over.
    public static func endsLine(_ input: Data) -> Bool {
        input.contains(13) || input.contains(10)
    }

    /// A tab's title with the lock in front while it wants secure input.
    public static func title(_ title: String, secure: Bool) -> String {
        secure ? lock + " " + title : title
    }

    /// A window's title without the lock, as a session or a closed tab
    /// keeps it: the lock tells what holds now, and a tab opened again does
    /// not read a password yet.
    public static func withoutLock(_ title: String) -> String {
        title.hasPrefix(lock + " ") ? String(title.dropFirst(lock.count + 1)) : title
    }

    /// The mark in the title of a tab that wants secure input.
    public static let lock = "🔒"
}
