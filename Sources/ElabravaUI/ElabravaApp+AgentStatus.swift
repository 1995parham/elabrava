import AppKit
import ElabravaCore

/// The app's side of the program status reports: the Dock's badge, the
/// menu bar's item and Window › Agents… (`AgentsController`).
extension ElabravaApp {
    /// The Dock icon's badge: how many tabs have a program blocked on the
    /// person (OSC 7501); none when no tab has.
    static func showBlocked(in terminals: Terminals) {
        let blocked = terminals.all.filter { $0.view.status.agent.current?.state == .blocked }.count
        NSApp.dockTile.badgeLabel = blocked > 0 ? String(blocked) : nil
    }

    /// Counts the blocked tabs and the agents again after each window
    /// closes, so a closed tab leaves the badge and the menu bar.
    static func watchBlocked(in terminals: Terminals, agents: AgentsController) {
        _ = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) {
            [weak terminals, weak agents] _ in
            // After the close, so the window's tab is gone.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let terminals { showBlocked(in: terminals) }
                    agents?.refresh()
                }
            }
        }
    }

    /// Window › Agents… (⌥⌘A): every program's status in the command
    /// palette's view over the terminal that has the keys, else over the
    /// tab in front.
    @objc func showAgents(_ sender: Any?) {
        let tabs = terminals.tabs
        let key = tabs.first { $0.window === keyWindow() }
        guard let tab = key ?? tabs.first(where: { $0.window === terminals.frontWindow }) else { return }
        agents.show(over: tab.view)
    }
}
