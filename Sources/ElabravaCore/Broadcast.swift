/// Broadcast input (Window › Broadcast Input): what the person types in the
/// tab that has the keys goes to every tab of its window too, for example
/// the same command to several ssh hosts. The rules are in
/// `docs/specs/broadcast-input.md`. A window broadcasts as a whole: a tab
/// that joins the window joins the broadcast, and a tab that moves to
/// another window leaves it. Each tab encodes a key with its own terminal's
/// modes; the core only says who gets it.
public enum Broadcast {
    /// A tab as the broadcast sees it.
    public struct Tab<Group: Hashable>: Equatable {
        /// The tab's id (`ctl list`).
        public var id: Int
        /// The window (the tab group) the tab is in; nil for a window that
        /// takes no tabs.
        public var group: Group?
        /// The quick terminal's panel, which is never part of a broadcast.
        public var quick: Bool
        /// The program reads a password (`SecureInput.isPasswordPrompt`).
        public var passwordPrompt: Bool

        public init(id: Int, group: Group?, quick: Bool = false, passwordPrompt: Bool = false) {
            self.id = id
            self.group = group
            self.quick = quick
            self.passwordPrompt = passwordPrompt
        }
    }

    /// Whether `tab` is part of a broadcast: its window broadcasts and it is
    /// not the quick terminal. Its title shows `mark`, and `ctl list` says
    /// `broadcast: true`.
    public static func includes<Group>(_ tab: Tab<Group>, broadcasting: Set<Group>) -> Bool {
        guard !tab.quick, let group = tab.group else { return false }
        return broadcasting.contains(group)
    }

    /// The other tabs of `key`'s broadcast, which get a release of a key
    /// whose press they got.
    public static func members<Group>(of key: Tab<Group>, among tabs: [Tab<Group>], broadcasting: Set<Group>) -> [Int] {
        guard includes(key, broadcasting: broadcasting) else { return [] }
        return tabs.filter { $0.id != key.id && $0.group == key.group && includes($0, broadcasting: broadcasting) }.map(\.id)
    }

    /// The tabs that get a copy of what the person types or pastes in `key`,
    /// the tab with the keys: the other tabs of its window when the window
    /// broadcasts. A tab that reads a password gets nothing, and while `key`
    /// itself reads one nothing is sent to the others, so a password typed
    /// for one host never reaches another.
    public static func receivers<Group>(of key: Tab<Group>, among tabs: [Tab<Group>], broadcasting: Set<Group>) -> [Int] {
        guard !key.passwordPrompt else { return [] }
        let members = Set(members(of: key, among: tabs, broadcasting: broadcasting))
        return tabs.filter { members.contains($0.id) && !$0.passwordPrompt }.map(\.id)
    }

    /// Whether a paste that goes to several tabs asks first: as for a
    /// program without bracketed paste (`PasteProtection.check`), since any
    /// of the tabs may run each line as it arrives, and a tmux pane's own
    /// mode is not asked for each of them. The person answers once for all.
    public static func pasteDecision(_ text: String) -> PasteProtection.Decision {
        PasteProtection.check(text, bracketed: false)
    }

    /// The question for a paste of `text` to `tabs` tabs: "Paste 2 lines
    /// into 3 tabs?", and the reasons after a sentence that names them.
    public static func question(for text: String, reasons: [PasteProtection.Reason], tabs: Int) -> PasteProtection.Question {
        var question = PasteProtection.question(for: text, reasons: reasons)
        let lines = question.lines == 1 ? "1 line" : "\(question.lines) lines"
        question.title = "Paste \(lines) into \(tabs) tabs?"
        question.message =
            "Broadcast input sends this paste to \(tabs) tabs of this window, and any of them may run it. "
            + question.message.replacingOccurrences(
                of: "The program in this tab did not turn on bracketed paste, so each line end is a Return",
                with: "In a tab whose program did not turn on bracketed paste, each line end is a Return")
        return question
    }

    /// The mark in the title of a tab in a broadcast.
    public static let mark = "📡"

    /// A tab's title with the mark in front while it is in a broadcast.
    public static func title(_ title: String, on: Bool) -> String {
        on ? mark + " " + title : title
    }

    /// A title without the mark, as a session or a closed tab keeps it: a
    /// tab opened again is in no broadcast.
    public static func withoutMark(_ title: String) -> String {
        title.hasPrefix(mark + " ") ? String(title.dropFirst(mark.count + 1)) : title
    }
}
