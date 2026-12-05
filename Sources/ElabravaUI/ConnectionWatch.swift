import AppKit
import Network

/// When an ssh tab that retries (`[tmux] reconnect = "auto"`) should try at
/// once: the network path became usable (a new Wi-Fi, a cable, a VPN) or
/// the Mac woke. The app delegate starts it with the first host's tab.
@MainActor
final class ConnectionWatch {
    private let monitor = NWPathMonitor()
    private var wake: NSObjectProtocol?

    /// `returned` runs on the main queue at each usable path and each wake.
    init(returned: @escaping @MainActor () -> Void) {
        monitor.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            MainActor.assumeIsolated { returned() }
        }
        monitor.start(queue: .main)
        wake = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { returned() } }
    }
}
