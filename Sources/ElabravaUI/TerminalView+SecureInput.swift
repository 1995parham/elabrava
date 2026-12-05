import AppKit
import ElabravaCore

/// Whether this tab wants secure keyboard entry (`SecureKeyboard`): the
/// person turned it on and the tab has the keys, or its program reads a
/// password (no echo, canonical mode), which the pty's termios tells after
/// each output and on the owner's poll; in a tmux client, the termios of the
/// pane it shows.
extension TerminalView {
    /// The tab wants secure input now, from what was last read.
    var wantsSecureInput: Bool {
        SecureInput.wanted(
            manual: secureManual(), hasKeys: hasKeys(), automatic: settings.security.automatic,
            passwordPrompt: passwordPrompt)
    }

    /// Reads the pty's local modes; a change redraws the title's lock and
    /// says so.
    @discardableResult func checkPasswordPrompt() -> Bool {
        let prompt = promptModes().map(SecureInput.isPasswordPrompt) ?? false
        guard prompt != passwordPrompt else { return false }
        passwordPrompt = prompt
        showTitle()
        return true
    }

    /// Input went to the program: a line that ends a password prompt
    /// brings echo back within milliseconds, so the modes are read again
    /// then (`SecureInput.checksAfterLine`), and the lock and secure input
    /// go at once instead of at the next poll (or the next output, in a
    /// tab behind).
    func inputSent(_ input: Data) {
        guard passwordPrompt, SecureInput.endsLine(input) else { return }
        for delay in SecureInput.checksAfterLine {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated { self?.passwordMayHaveEnded() }
            }
        }
    }

    /// The pty's modes, or those of the pane a tmux client shows when the
    /// program in front is tmux: tmux keeps its own pty raw (not
    /// canonical), so only a raw pty is looked at further, and a plain
    /// shell's line editor costs one look at its process's name.
    private func promptModes() -> tcflag_t? {
        guard let pty, let modes = pty.localModes else { return nil }
        guard modes & tcflag_t(ICANON) == 0, let paneModes = tmuxPaneModes, let group = pty.foregroundGroup,
            TmuxPaneModes.isTmux(group)
        else { return modes }
        return paneModes(group) ?? modes
    }

    private func passwordMayHaveEnded() {
        guard passwordPrompt else { return }
        if checkPasswordPrompt() { onPasswordPrompt?() }
    }
}
