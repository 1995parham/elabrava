import Foundation
import GhosttyVt

/// What a shell reports about itself (`ShellIntegration`): libghostty-vt
/// parses OSC 133 and OSC 7, keeps the prompts' rows and the folder, and
/// calls back during `write`.
extension Terminal {
    /// A step of a command, as the shell reports it with OSC 133.
    public enum PromptEvent: Sendable, Equatable {
        /// A, or P: the shell draws a prompt. Only a primary prompt is
        /// reported, not the other lines of one (`P;k=s`) or a right prompt.
        case promptStart
        /// B: the prompt is drawn and the person types.
        case inputStart
        /// C: the command runs; its command line, empty when the shell did
        /// not send one.
        case commandStart(String)
        /// D: the command ended, with its exit status when the shell sent it.
        case commandEnd(exitCode: Int32?)
    }

    /// The shell's folder on this Mac, from its last OSC 7 (or OSC 9;9 or
    /// OSC 1337 CurrentDir); nil before it sent one, and while the last
    /// report is from another host.
    public var folder: String? { shellFolder?.local }

    /// The shell's folder and its host, from its last report; nil before
    /// it sent one.
    public var shellFolder: ShellFolder? {
        var text = GhosttyString()
        guard ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_PWD, &text) == GHOSTTY_SUCCESS else { return nil }
        return ShellIntegration.shellFolder(fromReport: String(text))
    }

    /// Moves the viewport by `prompts` prompts from its top: -1 to the
    /// prompt above, 1 to the one below. False when there is nothing to move
    /// through: the alternate screen, or no prompt marks.
    @discardableResult
    public func scroll(prompts: Int) -> Bool {
        guard prompts != 0, !isAlternateScreen else { return false }
        var behavior = GhosttyTerminalScrollViewport()
        behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA_PROMPT
        behavior.value.delta_prompt = prompts
        return ghostty_terminal_scroll_viewport(terminal, behavior) == GHOSTTY_SUCCESS
    }

    /// After ssh ends, or its connection drops, the local shell reports a
    /// folder of this Mac again. A title that names the server the folder
    /// was on (`host:` at its start, as the script for a server writes it)
    /// goes then, so a local tab does not keep a server's name. Behind tmux
    /// a pane's own title comes before its folder, and it stays.
    func folderChanged() {
        guard let folder = shellFolder else { return }
        if folder.host == nil, let host = serverHost, !titleLeft, programTitle.hasPrefix("\(host):") {
            titleLeft = true
            onTitle?(title)
        }
        serverHost = folder.host
    }

    /// The library's callbacks for the shell's reports, from `connect`.
    func connectShell() {
        let prompt: GhosttyTerminalSemanticPromptFn = { _, userdata, event in
            guard let userdata, let event else { return }
            let terminal = Unmanaged<Terminal>.fromOpaque(userdata).takeUnretainedValue()
            let step: PromptEvent? =
                switch event.pointee.kind {
                case GHOSTTY_SEMANTIC_PROMPT_PROMPT_START:
                    event.pointee.prompt_kind == GHOSTTY_SEMANTIC_PROMPT_PROMPT_PRIMARY ? .promptStart : nil
                case GHOSTTY_SEMANTIC_PROMPT_INPUT_START: .inputStart
                case GHOSTTY_SEMANTIC_PROMPT_OUTPUT_START: .commandStart(String(event.pointee.command))
                case GHOSTTY_SEMANTIC_PROMPT_COMMAND_END:
                    .commandEnd(exitCode: event.pointee.has_exit_code ? event.pointee.exit_code : nil)
                default: nil
                }
            if let step { terminal.onPrompt?(step) }
        }
        let folder: GhosttyTerminalPwdChangedFn = { _, userdata in
            guard let userdata else { return }
            let terminal = Unmanaged<Terminal>.fromOpaque(userdata).takeUnretainedValue()
            terminal.folderChanged()
            terminal.onFolder?(terminal.folder)
        }
        ghostty_terminal_set(
            terminal, GHOSTTY_TERMINAL_OPT_SEMANTIC_PROMPT, unsafeBitCast(prompt, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_PWD_CHANGED, unsafeBitCast(folder, to: UnsafeRawPointer.self))
    }
}
