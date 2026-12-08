import AppKit
import ElabravaCore
import os

/// The app's side of the shell integration (`ShellIntegration`): where the
/// app carries it, and the notification when a long command ends behind.
extension ElabravaApp {
    private static let log = Logger(subsystem: "me.parham1995.elabrava", category: "shell")

    /// `Contents/Resources/shell-integration`, which `just app` copies from
    /// `Support/shell-integration`.
    static var shellIntegration: URL? { Bundle.main.resourceURL?.appending(path: "shell-integration") }

    /// A command in `window`'s tab `tab` ended: a notice when it ran longer than `[shell_integration] notify_after`
    /// and its tab was not in front: the bell's rule (`BellWatch.inFront`,
    /// which counts the quick terminal's panel with the keys) and the
    /// selected tab of its group.
    static func commandFinished(
        _ finished: CommandWatch.Finished, tab: Int, in window: NSWindow?, settings: Settings, notices: Notices
    ) {
        guard let window else { return }
        let inFront =
            BellWatch.inFront(
                appActive: NSApp.isActive, windowKey: window.isKeyWindow, miniaturized: window.isMiniaturized,
                takesKeysWithoutActivating: window.styleMask.contains(.nonactivatingPanel))
            && (window.tabGroup?.selectedWindow ?? window) === window
        guard finished.notifies(after: settings.notifyAfter, inFront: inFront) else { return }
        log.info(
            "a command ended behind after \(finished.seconds, format: .fixed(precision: 1), privacy: .public) s, exit status \(finished.exitCode.map(String.init) ?? "none", privacy: .public)"
        )
        notices.post(DesktopNotice(kind: .command, title: finished.title, body: finished.body, tab: tab))
    }
}
