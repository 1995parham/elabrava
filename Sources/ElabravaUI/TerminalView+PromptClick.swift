import AppKit
import ElabravaCore

/// A click on the input of the prompt that waits now moves the shell's
/// cursor there (`[shell_integration] click_moves_cursor`): the core
/// decides (`PromptClick`, `Terminal.promptClick`), the view sends the
/// arrows. The rules are in `docs/specs/shell-integration.md`.
extension TerminalView {
    /// The button went up at `location` after a single click with no
    /// modifier (`pointer.click`): when it did not move to another cell and
    /// selected nothing, and the click is on the prompt's input, the arrows
    /// go to the shell. They never broadcast.
    func clickedPrompt(at location: GridLocation) {
        guard let press = pointer.click else { return }
        pointer.click = nil
        let cell = { (place: GridLocation) in place.cell(columns: self.terminal.columns, rows: self.terminal.rowCount) }
        guard cell(press) == cell(location), terminal.selectionRange == nil,
            PromptClick.applies(
                enabled: settings.clickMovesCursor, waiting: commandLog.waitingInput(in: terminal) != nil,
                alternateScreen: terminal.isAlternateScreen, reportsMouse: terminal.reportsMouse,
                tmux: pty?.foregroundGroup.map(TmuxPaneModes.isTmux) ?? false),
            let moves = terminal.promptClick(at: location, in: commandLog), moves != 0
        else { return }
        write(terminal.arrowKeys(moves))
    }
}
