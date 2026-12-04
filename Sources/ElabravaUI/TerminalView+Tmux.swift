import AppKit
import ElabravaCore

/// A view's part in tmux control mode. A tab whose program starts `tmux
/// -CC` becomes the gateway of that session: its output goes through a
/// `TmuxStream`, and a `TmuxController` turns tmux's windows into tabs.
/// Each pane of those windows is a `TerminalView` of its own with no pty:
/// tmux's `%output` is its output, and its input goes to tmux.
struct TmuxLink {
    /// Splits this tab's output between the screen and tmux.
    var stream = TmuxStream()
    /// While tmux runs in control mode in this tab: its session's controller.
    var controller: TmuxController?
    /// Makes the controller when control mode starts; nil leaves the
    /// output alone (the tests, a view the app did not make).
    var start: ((TerminalView) -> TmuxController?)?
    /// The tmux pane this view shows, when it is one.
    var pane: TmuxPaneLink?
}

/// The tmux pane a view shows: its id, its size in tmux's layout, and the
/// controller its input goes to.
struct TmuxPaneLink {
    let id: Int
    weak var controller: TmuxController?
    var columns: Int
    var rows: Int
}

extension TerminalView {
    /// The padding around the grid: a tmux pane has none, its window's
    /// view (`TmuxWindowView`) keeps the padding around all of them.
    var gridPadding: CGFloat { tmux.pane == nil ? CGFloat(settings.padding) : 0 }

    /// The part of the program's output that is for the screen: tmux's
    /// control mode lines go to the controller. Nil when nothing is left.
    func takeTmux(_ data: Data) -> Data? {
        guard tmux.pane == nil, tmux.start != nil else { return data }
        // Most output has nothing of tmux's: no escape, nothing held.
        if tmux.stream.idle, !data.contains(0x1b) { return data }
        var screen = Data()
        for event in tmux.stream.feed(data) {
            switch event {
            case .terminal(let bytes):
                screen.append(bytes)
            case .started:
                // What came before the start reaches the screen first.
                if !screen.isEmpty { terminal.write(screen) }
                screen = Data()
                tmux.controller = tmux.start?(self)
            case .message(let message):
                tmux.controller?.receive(message)
            case .ended(let cleanly):
                tmux.controller?.ended(cleanly: cleanly)
                tmux.controller = nil
            }
        }
        if tmux.stream.active, screen.isEmpty { needsDisplay = true }
        return screen.isEmpty ? nil : screen
    }

    /// Bytes for the program: the pty's, a tmux pane's through tmux, or,
    /// in a tab where tmux runs in control mode, keys for the gateway.
    func toProgram(_ data: Data) {
        if let pane = tmux.pane {
            pane.controller?.input(data, pane: pane.id)
        } else if let controller = tmux.controller {
            controller.gatewayInput(data)
        } else {
            pty?.write(data)
        }
    }

    /// A tmux pane gets the size of its place in tmux's layout.
    func setPaneSize(columns: Int, rows: Int, frame: NSRect) {
        tmux.pane?.columns = columns
        tmux.pane?.rows = rows
        setFrameOrigin(frame.origin)
        setFrameSize(frame.size)
    }

    /// A tmux pane that gets the keys is tmux's active pane too.
    func tmuxFocused() {
        guard let pane = tmux.pane else { return }
        pane.controller?.focused(pane: pane.id)
    }

    /// The tab closes: tmux detaches, and its session goes on.
    func tmuxHangUp() {
        tmux.controller?.gatewayClosed()
        tmux.controller = nil
    }
}
