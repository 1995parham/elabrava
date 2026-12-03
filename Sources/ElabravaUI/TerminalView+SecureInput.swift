import AppKit
import ElabravaCore

/// Whether this tab wants secure keyboard entry (`SecureKeyboard`): the
/// person turned it on, or its program reads a password (no echo, canonical
/// mode), which the pty's termios tells after each output and on the
/// owner's poll.
extension TerminalView {
    /// The tab wants secure input now, from what was last read.
    var wantsSecureInput: Bool {
        SecureInput.wanted(
            manual: secureManual(), automatic: settings.security.automatic, passwordPrompt: passwordPrompt)
    }

    /// Reads the pty's local modes; a change redraws the title's lock.
    func checkPasswordPrompt() {
        let prompt = pty?.localModes.map(SecureInput.isPasswordPrompt) ?? false
        guard prompt != passwordPrompt else { return }
        passwordPrompt = prompt
        showTitle()
    }
}
