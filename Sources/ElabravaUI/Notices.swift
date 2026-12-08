import AppKit
import CoreGraphics
import ElabravaCore
import os

/// Every notice the app would show goes through here (`post`): the macOS
/// notification with `[notifications] desktop`, `[notifications] command`
/// when the person is away (or always), and one bounce of the Dock icon
/// for a program status notice that macOS refused. The rules are in
/// `docs/specs/notifications.md`.
@MainActor
final class Notices {
    nonisolated private static let log = Logger(subsystem: "me.parham1995.elabrava", category: "notifications")

    let notifier: Notifier
    /// The settings now.
    private let settings: () -> Settings
    /// The app's environment, which the command's starts from.
    private let environment: [String: String]
    /// Runs `[notifications] command`; a test gives one that records.
    var runner = NoticeRunner { kind, outcome in Notices.logged(kind, outcome) }
    /// Seconds since the last input and whether the screen is locked; a
    /// test gives its own.
    var away: () -> (idle: TimeInterval, locked: Bool) = Notices.away
    /// One bounce of the Dock icon; a test records it.
    var attention: () -> Void = { _ = NSApp.requestUserAttention(.informationalRequest) }
    /// A notice that macOS refused, or that had no notification center.
    var onRefused: (() -> Void)?

    init(notifier: Notifier, environment: [String: String], settings: @escaping () -> Settings) {
        self.notifier = notifier
        self.environment = environment
        self.settings = settings
        notifier.onRefused = { [weak self] kind in self?.refused(kind) }
    }

    /// A notice the app would show. True when a macOS notification is on
    /// its way (a permission request's Allow and Deny need one); `ask` and
    /// `offersAlways` as `Notifier.show` takes them.
    @discardableResult
    func post(_ notice: DesktopNotice, ask: String? = nil, offersAlways: Bool = false) -> Bool {
        let settings = settings()
        command(notice, settings.noticeCommand)
        guard settings.desktopNotifications else { return false }
        guard notifier.canShow else {
            refused(notice.kind)
            return false
        }
        let place = notice.kind.isStatus ? notice.tab.map { Agents.Place(tab: $0, pane: notice.pane, ask: ask) } : nil
        notifier.show(title: notice.title, body: notice.body, kind: notice.kind, place: place, offersAlways: offersAlways)
        return true
    }

    /// A notice that could not go: a program status bounces the Dock icon once.
    private func refused(_ kind: DesktopNotice.Kind) {
        if kind.isStatus { attention() }
        onRefused?()
    }

    private func command(_ notice: DesktopNotice, _ options: NoticeCommand.Options) {
        guard options.enabled else { return }
        let (idle, locked) = options.when == .always ? (0, false) : away()
        guard NoticeCommand.runs(options, idle: idle, locked: locked) else { return }
        runner.run(
            options.command, kind: notice.kind, environment: NoticeCommand.environment(for: notice, base: environment),
            directory: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// The seconds since the last keyboard, mouse or trackpad input of the
    /// session (`kCGAnyInputEventType`), and whether the screen is locked.
    nonisolated static func away() -> (idle: TimeInterval, locked: Bool) {
        let any = CGEventType(rawValue: ~0) ?? .null
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return (idle, session?["CGSSessionScreenIsLocked"] as? Bool ?? false)
    }

    nonisolated private static func logged(_ kind: DesktopNotice.Kind, _ outcome: NoticeRunner.Outcome) {
        switch outcome {
        case .exited(0): log.info("the notice command ran for a \(kind.rawValue, privacy: .public) notice")
        case .exited(let status):
            log.error(
                "the notice command exited with \(status, privacy: .public) for a \(kind.rawValue, privacy: .public) notice")
        case .timedOut: log.error("the notice command took longer than 10 s and was killed")
        case .failed(let reason): log.error("the notice command could not start: \(reason, privacy: .public)")
        case .dropped: log.info("a newer \(kind.rawValue, privacy: .public) notice took the waiting one's place")
        }
    }
}
