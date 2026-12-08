import AppKit
import ElabravaCore

/// Broadcast input (`Broadcast`, core; `Broadcaster`): what the person
/// types or pastes in the tab with the keys goes to the other tabs of its
/// window too, while the window broadcasts. Each tab encodes a key with its
/// own terminal, so application cursor keys, the kitty flags and bracketed
/// paste follow each program. The mouse, the wheel, focus reports and the
/// control socket's `send` and `keys` never go to other tabs.
extension TerminalView {
    /// Whether this tab is in a broadcast now.
    var inBroadcast: Bool { broadcaster?.includes(self) ?? false }

    /// The tabs that get a copy of what is typed here now; none while this
    /// tab or a receiver reads a password.
    func broadcastReceivers() -> [TerminalView] { broadcaster?.receivers(of: self) ?? [] }

    /// Text typed here (an input method's or a dead key's), and in the
    /// other tabs of a broadcast.
    func typeText(_ text: String) {
        send(text)
        for view in broadcastReceivers() { view.send(text) }
    }

    /// The release of a key whose press went to the other tabs of a
    /// broadcast: each tab that got the press gets it, also one that reads
    /// a password since.
    func broadcastRelease(_ release: KeyPress) {
        for view in broadcaster?.members(of: self) ?? [] where view.pressedKeys.remove(release.keyCode) != nil {
            view.write(view.terminal.encode(release, optionAsAlt: view.settings.optionAsAlt))
        }
    }

    /// A paste (⌘V, a drop) in a broadcast of this tab and `receivers`
    /// others. It asks once, here, as for a program without bracketed
    /// paste (`Broadcast.pasteDecision`), and the answer goes for every tab;
    /// each tab then encodes the paste with its own modes.
    func broadcastPaste(_ text: String, receivers: Int) {
        guard settings.clipboard.pasteProtection, case .ask(let reasons) = Broadcast.pasteDecision(text) else {
            return sendBroadcastPaste(text)
        }
        guard !pasteGuard.asking else { return }
        askToPaste(Broadcast.question(for: text, reasons: reasons, tabs: receivers + 1)) { [weak self] in
            self?.sendBroadcastPaste(text)
        }
    }

    /// The paste here and in the tabs that receive now, not in one that
    /// started to read a password while the sheet was up.
    private func sendBroadcastPaste(_ text: String) {
        sendPaste(text)
        for view in broadcastReceivers() { view.sendPaste(text) }
    }
}
