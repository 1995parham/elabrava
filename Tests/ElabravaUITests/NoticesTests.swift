import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// Where a notice goes (`Notices`), the banner that says notifications are
/// off, the menu item and `list`'s `notifications`. The notifier has no
/// notification center, the Dock's bounce and System Settings are
/// recorded, and no window is ever shown.
@MainActor @Suite struct NoticesTests {
    init() {
        _ = NSApplication.shared
        TerminalFonts.register()
    }

    private final class Record: @unchecked Sendable {
        var bounces = 0
        var refusals = 0
        let lock = NSLock()
        var ended: [NoticeRunner.Outcome] = []
        func end(_ outcome: NoticeRunner.Outcome) { lock.withLock { ended.append(outcome) } }
        var outcomes: [NoticeRunner.Outcome] { lock.withLock { ended } }
    }

    private func notices(_ config: String, record: Record, away: (TimeInterval, Bool) = (0, false)) -> Notices {
        let settings = Settings(config: ConfigFile(text: config))
        let notices = Notices(notifier: Notifier(system: false), environment: ["PATH": "/usr/bin:/bin"]) { settings }
        notices.attention = { record.bounces += 1 }
        notices.onRefused = { record.refusals += 1 }
        notices.away = { (idle: away.0, locked: away.1) }
        notices.runner = NoticeRunner { _, outcome in record.end(outcome) }
        return notices
    }

    @Test func aStatusNoticeThatCannotGoBouncesTheDockOnce() {
        let record = Record()
        let notices = notices("", record: record)
        #expect(!notices.post(DesktopNotice(kind: .blocked, title: "claude asks", body: "", tab: 1)))
        #expect(record.bounces == 1)
        #expect(record.refusals == 1)
        // Another kind is told about, but does not bounce.
        notices.post(DesktopNotice(kind: .command, title: "make", body: ""))
        #expect(record.bounces == 1)
        #expect(record.refusals == 2)
    }

    @Test func desktopOffShowsNothingAndBouncesNothing() {
        let record = Record()
        let notices = notices("[notifications]\ndesktop = false", record: record)
        #expect(!notices.post(DesktopNotice(kind: .done, title: "done", body: "", tab: 1)))
        #expect(record.bounces == 0)
        #expect(record.refusals == 0)
    }

    @Test func theCommandRunsOnlyWhenThePersonIsAway() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "notices-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appending(path: "log").path
        let config = """
            [notifications]
            desktop = false
            command = "echo \\"$ELABRAVA_NOTICE_KIND $ELABRAVA_NOTICE_TAB\\" >> \(log)"
            away_after = 60
            """
        let here = Record()
        notices(config, record: here, away: (59, false)).post(DesktopNotice(kind: .done, title: "x", body: "", tab: 3))
        let away = Record()
        notices(config, record: away, away: (61, false)).post(DesktopNotice(kind: .done, title: "x", body: "", tab: 3))
        let locked = Record()
        notices(config, record: locked, away: (0, true)).post(DesktopNotice(kind: .bell, title: "x", body: "", tab: 4))
        let deadline = Date().addingTimeInterval(30)
        while away.outcomes.isEmpty || locked.outcomes.isEmpty, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(here.outcomes.isEmpty)
        #expect(away.outcomes == [.exited(0)])
        #expect(locked.outcomes == [.exited(0)])
        let lines = try String(contentsOfFile: log, encoding: .utf8).split(separator: "\n").sorted()
        #expect(lines == ["bell 4", "done 3"])
    }

    @Test func theAwayReadingWorks() {
        #expect(CGEventType(rawValue: ~0) != nil)
        let (idle, _) = Notices.away()
        #expect(idle >= 0)
    }

    @Test func theBannerOpensSettingsAndCloses() throws {
        let view = TerminalView(settings: .standard, environment: [:])
        view.setFrameSize(NSSize(width: 700, height: 400))
        var opened = 0
        view.showNotificationsBanner { opened += 1 }
        let banner = try #require(view.notificationsBanner)
        #expect(banner.label.stringValue == "Notifications are off for Elabrava")
        #expect(banner.frame.maxY <= view.bounds.maxY && banner.frame.midX == view.bounds.midX)
        banner.open.performClick(nil)
        #expect(opened == 1)
        #expect(view.notificationsBanner == nil)
        view.showNotificationsBanner { opened += 1 }
        try #require(view.notificationsBanner).close.performClick(nil)
        #expect(view.notificationsBanner == nil)
        #expect(opened == 1)
    }

    @Test func theMenuItemShowsOnlyWhileNotificationsAreNotLetThrough() throws {
        let menu = ElabravaApp.menu()
        let item = try #require(
            menu.items.compactMap(\.submenu).flatMap(\.items).first {
                $0.action == #selector(ElabravaApp.turnOnNotifications(_:))
            })
        #expect(item.title == "Turn On Notifications…")
        #expect(item.isHidden)
        ElabravaApp.showNotificationsItem(.denied, in: menu)
        #expect(!item.isHidden)
        ElabravaApp.showNotificationsItem(.allowed, in: menu)
        #expect(item.isHidden)
        ElabravaApp.showNotificationsItem(.notDetermined, in: menu)
        #expect(!item.isHidden)
    }

    @Test func listSaysWhatMacOSLetsThrough() throws {
        let terminals = Terminals()
        terminals.notifications = { NotificationPermission.denied.report }
        var answer: Control.Response?
        terminals.handle(try Control.parse(#"{"id":1,"method":"list"}"#).get()) { answer = $0 }
        let result = try #require(answer.map(\.outcome)).get()
        #expect(result["notifications"] == "denied")
        #expect(result["tabs"] == [])
    }
}
