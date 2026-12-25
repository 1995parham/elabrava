import AppKit
import ElabravaCore

/// The commands the shell ran and their output (`CommandLog`): the Edit
/// menu's items for the last command, which a block's menu
/// (`TerminalView+CommandBlocks`) runs on its own command, the marks at the
/// prompts, and what the control socket's `output` and `commands` read.
extension TerminalView {
    /// Edit › Copy Output of Last Command (⌥⌘C), and a block's Copy Output.
    @objc func copyCommandOutput(_ sender: Any?) {
        guard let text = commandIndex(sender).flatMap({ commandLog.command($0, in: terminal)?.output }), !text.isEmpty
        else { return }
        put(text)
    }

    /// Edit › Select Output of Last Command, and a block's Select Output:
    /// the selection covers it, and the viewport goes to its first row when
    /// that is out of view.
    @objc func selectCommandOutput(_ sender: Any?) {
        guard let index = commandIndex(sender) else { return }
        if terminal.selectOutput(index, in: commandLog) { needsDisplay = true }
    }

    /// Edit › Copy Last Command, and a block's Copy Command: the command line.
    @objc func copyCommandLine(_ sender: Any?) {
        guard let command = commandIndex(sender).flatMap({ commandLog.command($0, in: terminal) }),
            !command.command.isEmpty
        else { return }
        put(command.command)
    }

    /// Edit › Copy Last Command and Output, and a block's Copy Command and
    /// Output: the command line, then its output.
    @objc func copyCommandAndOutput(_ sender: Any?) {
        guard let command = readableCommand(sender) else { return }
        put(CommandBlockText.commandAndOutput(command))
    }

    /// Edit › Copy Last Command as Markdown, and a block's Copy as Markdown.
    @objc func copyCommandAsMarkdown(_ sender: Any?) {
        guard let command = readableCommand(sender) else { return }
        put(CommandBlockText.markdown(command))
    }

    /// Edit › Run Last Command Again, and a block's Run Again: types its
    /// command line and Return, only while the shell waits at its prompt
    /// with nothing typed, and after the person saw the command and agreed.
    @objc func runCommandAgain(_ sender: Any?) {
        guard !pasteGuard.asking, runAgainData(sender) != nil,
            let command = commandIndex(sender).flatMap({ commandLog.command($0, in: terminal) })?.command
        else { return }
        askToPaste(CommandBlock.runQuestion(command), button: "Run") { [weak self] in
            // The command that was shown, and only if the prompt still waits.
            guard let self, commandLog.atPrompt(in: terminal),
                let data = CommandBlock.runAgain(command, paste: terminal.pasteData)
            else { return }
            if let input = blocks.input { input(data) } else { send(data) }
        }
    }

    /// Edit › Ask Agent About Last Command, and a block's Ask Agent: a new
    /// tab beside this one runs `[command_output] agent` with a question
    /// about the command (`CommandBlockAgent`).
    @objc func askAgentAboutCommand(_ sender: Any?) {
        guard let command = readableCommand(sender),
            let launch = CommandBlockAgent.launch(agent: settings.commandAgent, block: command)
        else { return }
        blocks.openAgent?(launch)
    }

    /// The command an item acts on: a block's menu names its block
    /// (`representedObject`, the block's id), the Edit menu's items the
    /// last command. Nil when the log no longer keeps it.
    func commandIndex(_ sender: Any?) -> Int? {
        guard let id = (sender as? NSMenuItem)?.representedObject as? Int else { return 0 }
        return commandLog.index(of: id)
    }

    /// The command an item acts on, with its output, while the output can
    /// be read: not while the alternate screen shows.
    private func readableCommand(_ sender: Any?) -> CommandOutput? {
        guard !terminal.isAlternateScreen else { return nil }
        return commandIndex(sender).flatMap { commandLog.command($0, in: terminal) }
    }

    /// What Run Again types for an item, or nil when it cannot type now.
    private func runAgainData(_ sender: Any?) -> Data? {
        guard commandLog.atPrompt(in: terminal),
            let command = commandIndex(sender).flatMap({ commandLog.command($0, in: terminal) })
        else { return nil }
        return CommandBlock.runAgain(command.command, paste: terminal.pasteData)
    }

    /// Whether a menu item of a command can act; nil for any other item.
    func validateCommandOutput(_ item: NSMenuItem) -> Bool? {
        guard let action = item.action else { return nil }
        switch action {
        case #selector(copyCommandOutput(_:)), #selector(selectCommandOutput(_:)):
            return commandIndex(item).flatMap { commandLog.outputCells($0, in: terminal) } != nil
        case #selector(copyCommandLine(_:)):
            return commandIndex(item).flatMap { commandLog.command($0, in: terminal) }?.command.isEmpty == false
        case #selector(copyCommandAndOutput(_:)), #selector(copyCommandAsMarkdown(_:)):
            return readableCommand(item) != nil
        case #selector(runCommandAgain(_:)):
            return runAgainData(item) != nil
        case #selector(askAgentAboutCommand(_:)):
            return !settings.commandAgent.isEmpty && blocks.openAgent != nil && readableCommand(item) != nil
        default:
            return nil
        }
    }

    /// The control socket's `output` of the command `index` back in the
    /// tab `tab`.
    func commandOutput(_ index: Int, tab: Int) -> Result<CommandOutput, Control.Failure> {
        commandLog.output(index, tab: tab, in: terminal)
    }

    /// The control socket's `commands`.
    var commandList: JSON {
        Control.commands(commandLog.commands, running: commandLog.running(at: ProcessInfo.processInfo.systemUptime))
    }

    /// A thin bar in the left padding at each prompt row in view: red when
    /// its command failed, faint for one that did not, a little stronger
    /// for the prompt the person types at (`[command_output] marks`).
    func drawPromptMarks(origin: CGPoint) {
        guard settings.promptMarks else { return }
        let width = PromptMarkStyle.width
        let left = max(origin.x - width - PromptMarkStyle.gap, 0)
        for mark in commandLog.marks(in: terminal) {
            let color: NSColor =
                switch mark.state {
                case .failed: NSColor(settings.palette.count > 1 ? settings.palette[1] : settings.foreground)
                case .succeeded: NSColor(settings.foreground).withAlphaComponent(PromptMarkStyle.faint)
                case .current: NSColor(settings.foreground).withAlphaComponent(PromptMarkStyle.current)
                }
            color.setFill()
            let top = origin.y + CGFloat(mark.row) * cell.height
            NSBezierPath(
                roundedRect: CGRect(x: left, y: top + 1, width: width, height: max(cell.height - 2, 1)), xRadius: width / 2,
                yRadius: width / 2
            ).fill()
        }
    }
}

/// The size and the strength of a prompt's mark.
enum PromptMarkStyle {
    /// Points wide.
    static let width: CGFloat = 2
    /// Points between the mark and the first column.
    static let gap: CGFloat = 3
    static let faint: CGFloat = 0.3
    static let current: CGFloat = 0.55
}

extension ElabravaApp {
    /// The items of the last command, after Select All in the Edit menu:
    /// Copy Output of Last Command (⌥⌘C) and the rest. Ask Agent About Last
    /// Command hides while `[command_output] agent` is empty (`showAgentItem`).
    static func addCommandOutputItems(to edit: NSMenu) {
        let copy = edit.addItem(
            withTitle: "Copy Output of Last Command", action: #selector(TerminalView.copyCommandOutput(_:)),
            keyEquivalent: "c")
        copy.keyEquivalentModifierMask = [.command, .option]
        for (title, action) in [
            ("Select Output of Last Command", #selector(TerminalView.selectCommandOutput(_:))),
            ("Copy Last Command", #selector(TerminalView.copyCommandLine(_:))),
            ("Copy Last Command and Output", #selector(TerminalView.copyCommandAndOutput(_:))),
            ("Copy Last Command as Markdown", #selector(TerminalView.copyCommandAsMarkdown(_:))),
            ("Run Last Command Again", #selector(TerminalView.runCommandAgain(_:))),
            ("Ask Agent About Last Command", #selector(TerminalView.askAgentAboutCommand(_:))),
        ] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: "")
        }
    }

    /// Shows Ask Agent About Last Command in `menu`'s submenus only while
    /// an agent is set; the command palette leaves hidden items out too.
    static func showAgentItem(_ settings: Settings, in menu: NSMenu?) {
        for item in menu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        where item.action == #selector(TerminalView.askAgentAboutCommand(_:)) {
            item.isHidden = settings.commandAgent.isEmpty
        }
    }
}
