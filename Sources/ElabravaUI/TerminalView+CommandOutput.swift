import AppKit
import ElabravaCore

/// The commands the shell ran and their output (`CommandLog`): Copy and
/// Select Output of Last Command in the Edit menu, the marks at the prompts,
/// and what the control socket's `output` and `commands` read.
extension TerminalView {
    /// Edit › Copy Output of Last Command (⌥⌘C).
    @objc func copyLastOutput(_ sender: Any?) {
        copyOutput(0, to: .general)
    }

    /// Edit › Select Output of Last Command: the selection covers it, and
    /// the viewport goes to its first row when that is out of view.
    @objc func selectLastOutput(_ sender: Any?) {
        if terminal.selectOutput(0, in: commandLog) { needsDisplay = true }
    }

    /// Puts the output of the command `index` back on `pasteboard`; false
    /// when it has none to copy.
    @discardableResult
    func copyOutput(_ index: Int, to pasteboard: NSPasteboard) -> Bool {
        guard let text = commandLog.command(index, in: terminal)?.output, !text.isEmpty else { return false }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return true
    }

    /// Whether the menu item of a command's output can act; nil for any
    /// other item.
    func validateCommandOutput(_ item: NSMenuItem) -> Bool? {
        guard item.action == #selector(copyLastOutput(_:)) || item.action == #selector(selectLastOutput(_:)) else {
            return nil
        }
        return commandLog.outputCells(0, in: terminal) != nil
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
    /// Copy Output of Last Command (⌥⌘C) and Select Output of Last Command,
    /// after Select All in the Edit menu.
    static func addCommandOutputItems(to edit: NSMenu) {
        let copy = edit.addItem(
            withTitle: "Copy Output of Last Command", action: #selector(TerminalView.copyLastOutput(_:)), keyEquivalent: "c")
        copy.keyEquivalentModifierMask = [.command, .option]
        edit.addItem(
            withTitle: "Select Output of Last Command", action: #selector(TerminalView.selectLastOutput(_:)), keyEquivalent: "")
    }
}
