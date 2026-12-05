import AppKit
import ElabravaCore

/// An ssh tab's connection (`[tmux] reconnect`, `Reconnect`): the tab of a
/// host stays when ssh ends with its own error, says so in a line of the
/// app's, and runs the same command again in the same terminal, so the
/// history stays above it.
@MainActor
struct ReconnectState {
    /// Nil for every tab but a host's.
    var watch: Reconnect?
    /// Moves the countdown of `auto` and starts the attempt when it is
    /// due; runs only while the tab retries.
    var timer: Timer?
    /// The last line of the screen is the app's waiting line, which a
    /// countdown writes again in place.
    var lineShown = false

    var waits: Bool { watch?.waits ?? false }

    mutating func stop() {
        timer?.invalidate()
        timer = nil
    }
}

extension TerminalView {
    /// Makes this tab a host's: from now on an exit 255 of its program
    /// keeps the tab. A test gives `auto` a longer `schedule`.
    func watchConnection(host: String, mode: ReconnectMode, schedule: [TimeInterval] = Reconnect.delays) {
        reconnect.watch = Reconnect(
            host: host, mode: mode, at: ProcessInfo.processInfo.systemUptime, schedule: schedule)
    }

    /// The program's end of file: a host's tab asks for the exit status
    /// first, every other tab closes.
    func programEnded() {
        guard reconnect.watch != nil, let pty else {
            onExit?()
            return
        }
        pty.exitStatus { [weak self] status in
            guard let self, var watch = reconnect.watch else { return }
            self.pty = nil
            let action = watch.ended(status: status, at: ProcessInfo.processInfo.systemUptime)
            reconnect.watch = watch
            perform(action)
        }
    }

    /// A key while the tab waits: Return connects, Escape closes, other
    /// keys go nowhere. False when the tab does not wait, and for a key
    /// with ⌘, which is the menus'.
    func reconnectKey(_ event: NSEvent) -> Bool {
        guard var watch = reconnect.watch, watch.waits, !event.modifierFlags.contains(.command) else { return false }
        let action = watch.key(Reconnect.Key(keyCode: event.keyCode), at: ProcessInfo.processInfo.systemUptime)
        reconnect.watch = watch
        perform(action)
        return true
    }

    /// The network became usable or the Mac woke.
    func connectionReturned() {
        change { $0.networkReturned(at: $1) }
    }

    /// `[tmux] reconnect` changed.
    func applyReconnect(_ mode: ReconnectMode) {
        change { $0.apply(mode, at: $1) }
    }

    /// The state for `list`: nil for a tab that is not a host's.
    var connection: String? { reconnect.watch?.connection }

    /// The mark before the title while the tab waits.
    var connectionMark: String? { reconnect.watch?.mark }

    private func change(_ step: (inout Reconnect, TimeInterval) -> Reconnect.Action) {
        guard var watch = reconnect.watch else { return }
        let action = step(&watch, ProcessInfo.processInfo.systemUptime)
        reconnect.watch = watch
        perform(action)
    }

    private func perform(_ action: Reconnect.Action) {
        switch action {
        case .close:
            reconnect.stop()
            onExit?()
            return
        case .connect:
            connectAgain()
        case .show:
            showWaiting()
        case .nothing, .pass, .swallow:
            return
        }
        showTitle()
        onChange?()
    }

    /// Writes the waiting line (in place of the last one for a
    /// countdown), and runs the timer while the tab retries.
    private func showWaiting() {
        guard let watch = reconnect.watch,
            let message = watch.message(at: ProcessInfo.processInfo.systemUptime)
        else { return }
        terminal.write((reconnect.lineShown ? "\r\u{1b}[2K" : "\r\n") + Reconnect.line(message))
        reconnect.lineShown = true
        needsDisplay = true
        guard case .retrying = watch.state else { return reconnect.stop() }
        guard reconnect.timer == nil else { return }
        // A second at a time; the clock decides when the attempt is due,
        // so a timer that fired late (a sleep) starts it at once.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.change { $0.tick(at: $1) } }
        }
        RunLoop.main.add(timer, forMode: .common)
        reconnect.timer = timer
    }

    /// The same command again, on a fresh start of the same terminal.
    private func connectAgain() {
        reconnect.stop()
        guard let watch = reconnect.watch else { return }
        terminal.write(
            Reconnect.freshModes(alternate: terminal.isAlternateScreen) + "\r\n" + Reconnect.line(watch.attemptMessage) + "\r\n")
        reconnect.lineShown = false
        status.foreground = nil
        needsDisplay = true
        startProgram()
    }
}
