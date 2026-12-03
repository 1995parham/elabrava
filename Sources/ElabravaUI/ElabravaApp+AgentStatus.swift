import AppKit
import ElabravaCore

/// The app's side of the program status reports: the Dock's badge.
extension ElabravaApp {
    /// The Dock icon's badge: how many tabs have a program blocked on the
    /// person (OSC 7501); none when no tab has.
    static func showBlocked(in terminals: Terminals) {
        let blocked = terminals.all.filter { $0.view.status.agent.current?.state == .blocked }.count
        NSApp.dockTile.badgeLabel = blocked > 0 ? String(blocked) : nil
    }
}
