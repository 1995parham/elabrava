import AppKit
import ElabravaCore

/// The app's side of the progress reports: the tabs for the Dock icon.
extension ElabravaApp {
    /// Each tab's progress by its window, and the window in front.
    static func progress(of terminals: Terminals) -> (
        tabs: [(tab: ObjectIdentifier, watch: ProgressWatch)], front: ObjectIdentifier?
    ) {
        (
            terminals.all.map { (tab: ObjectIdentifier($0.window), watch: $0.view.status.progress) },
            terminals.frontWindow.map(ObjectIdentifier.init)
        )
    }
}
