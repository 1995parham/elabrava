import AppKit
import Carbon.HIToolbox
import ElabravaCore

/// What the shell reports through its integration (`ShellIntegration`):
/// the commands it runs, for the notification when a long one ends, its
/// folder, for a new tab and the control socket, and its prompts, for ⌘↑
/// and ⌘↓.
extension TerminalView {
    /// The shell's folder on this Mac (OSC 7); nil before it said one, and
    /// while it is on another host.
    var folder: String? { terminal.folder }

    /// The shell's folder and its host; nil before it said one.
    var shellFolder: ShellFolder? { terminal.shellFolder }

    /// From `init`: the terminal's reports of the shell's steps.
    func connectShell() {
        terminal.onPrompt = { [weak self] step in self?.shellStepped(step) }
    }

    private func shellStepped(_ step: Terminal.PromptEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        commandLog.record(step, in: terminal, at: now)
        switch step {
        case .commandStart(let command):
            commands.started(command, at: now)
            failedCommand = nil
            tabColorChanged()
        case .commandEnd(let exitCode):
            if let finished = commands.ended(exitCode: exitCode, at: now) { onCommandFinished?(finished) }
            failedCommand = exitCode.flatMap { $0 == 0 ? nil : $0 }
            progressEnded()
            tabColorChanged()
        case .promptStart:
            agentPromptStarted()
        case .inputStart:
            break
        }
    }

    /// ⌘↑ and ⌘↓: the viewport goes to the previous or the next prompt the
    /// shell marked. True when the key was one of them; on the alternate
    /// screen it is not, and the key goes on to the menus.
    func promptKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
        guard flags == .command else { return false }
        let prompts: Int
        switch Int(event.keyCode) {
        case kVK_UpArrow: prompts = -1
        case kVK_DownArrow: prompts = 1
        default: return false
        }
        guard terminal.scroll(prompts: prompts) else { return false }
        needsDisplay = true
        return true
    }
}
