import Foundation
import Testing

@testable import ElabravaCore

/// `[notifications] command`, the permission and the banner's rule
/// (`docs/specs/notifications.md`). The runs use a fake command in a
/// temporary folder that writes its environment to a file.
@Suite struct NoticeCommandTests {
    // MARK: The settings

    @Test func theKeysAreReadAndAWrongValueIsRefused() {
        let config = ConfigFile(
            text: """
                [notifications]
                command = "curl -d \\"$ELABRAVA_NOTICE_TITLE\\" ntfy.sh/topic"
                command_when = "always"
                away_after = 60
                """)
        let settings = Settings(config: config)
        #expect(settings.refused.isEmpty)
        #expect(
            settings.noticeCommand
                == NoticeCommand.Options(
                    command: #"curl -d "$ELABRAVA_NOTICE_TITLE" ntfy.sh/topic"#, when: .always, awayAfter: 60))
        let wrong = Settings(
            config: ConfigFile(
                text: """
                    [notifications]
                    command = 3
                    command_when = "sometimes"
                    away_after = 5
                    """))
        #expect(
            wrong.refused == ["notifications.command", "notifications.command_when", "notifications.away_after"])
        #expect(wrong.noticeCommand == NoticeCommand.Options())
    }

    @Test func theDefaultIsOff() {
        let options = Settings.standard.noticeCommand
        #expect(options == NoticeCommand.Options(command: "", when: .away, awayAfter: 300))
        #expect(!options.enabled)
        #expect(!NoticeCommand.runs(options, idle: 1_000_000, locked: true))
        #expect(!NoticeCommand.Options(command: "  \n").enabled)
    }

    // MARK: When it runs

    @Test func awayIsALockedScreenOrNoInputForAwayAfter() {
        let options = NoticeCommand.Options(command: "true", when: .away, awayAfter: 300)
        #expect(!NoticeCommand.runs(options, idle: 299, locked: false))
        #expect(NoticeCommand.runs(options, idle: 300, locked: false))
        #expect(NoticeCommand.runs(options, idle: 0, locked: true))
        let always = NoticeCommand.Options(command: "true", when: .always)
        #expect(NoticeCommand.runs(always, idle: 0, locked: false))
    }

    // MARK: The environment

    @Test func theNoticeGoesOnlyIntoCleanedVariables() {
        let notice = DesktopNotice(
            kind: .blocked, title: "\u{2068}claude\u{2069} asks\u{1b}[31m", body: "Run it?\nIn the tab “x”.", tab: 4,
            pane: "%3")
        let base = ["PATH": "/usr/bin", "ELABRAVA_NOTICE_PANE": "%9", "TMUX": "/tmp/t", "TMUX_PANE": "%1"]
        let environment = NoticeCommand.environment(for: notice, base: base)
        #expect(environment[NoticeCommand.titleKey] == "claude asks [31m")
        #expect(environment[NoticeCommand.bodyKey] == "Run it?\nIn the tab “x”.")
        #expect(environment[NoticeCommand.kindKey] == "blocked")
        #expect(environment[NoticeCommand.tabKey] == "4")
        #expect(environment[NoticeCommand.paneKey] == "%3")
        #expect(environment["PATH"] == "/usr/bin")
        #expect(environment["TMUX"] == nil && environment["TMUX_PANE"] == nil)
        // No tab and no pane: their variables are not there, not even from the base.
        let bare = NoticeCommand.environment(for: DesktopNotice(kind: .program, title: "t", body: "b"), base: base)
        #expect(bare[NoticeCommand.tabKey] == nil && bare[NoticeCommand.paneKey] == nil)
    }

    @Test func theKindsAreNamedAsTheSpecSays() {
        #expect(
            DesktopNotice.Kind.allCases.map(\.rawValue) == [
                "command", "program", "blocked", "done", "error", "bell", "activity", "silence",
            ])
        #expect(DesktopNotice.Kind(AgentReport.State.blocked) == .blocked)
        #expect(DesktopNotice.Kind(AgentReport.State.error) == .error)
        #expect(DesktopNotice.Kind(AgentReport.State.done) == .done)
        #expect(DesktopNotice.Kind(TmuxWatch.Alert.silence) == .silence)
        #expect(DesktopNotice.Kind.allCases.filter(\.isStatus) == [.blocked, .done, .error])
    }

    // MARK: The runs

    /// A temporary folder, and the outcomes of a runner in order.
    private final class Run: @unchecked Sendable {
        let folder: URL
        private let lock = NSLock()
        private var ended: [(DesktopNotice.Kind, NoticeRunner.Outcome)] = []

        init() throws {
            folder = FileManager.default.temporaryDirectory.appending(path: "notice-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        func record(_ kind: DesktopNotice.Kind, _ outcome: NoticeRunner.Outcome) {
            lock.withLock { ended.append((kind, outcome)) }
        }

        var outcomes: [(DesktopNotice.Kind, NoticeRunner.Outcome)] { lock.withLock { ended } }

        /// Waits up to 30 s for `count` outcomes.
        func wait(for count: Int) async -> [(DesktopNotice.Kind, NoticeRunner.Outcome)] {
            let deadline = Date().addingTimeInterval(30)
            while outcomes.count < count, Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
            return outcomes
        }

        func file(_ name: String) -> URL { folder.appending(path: name) }
    }

    @Test func aTitleWithShellSyntaxIsNeverRun() async throws {
        let run = try Run()
        let runner = NoticeRunner { run.record($0, $1) }
        let notice = DesktopNotice(
            kind: .done, title: "$(touch pwned) `touch pwned2` it's \"done\"; touch pwned3", body: "'; touch pwned4 #",
            tab: 2)
        var base = ProcessInfo.processInfo.environment
        base["OUT"] = run.file("env.txt").path
        runner.run(
            #"env > "$OUT""#, kind: .done, environment: NoticeCommand.environment(for: notice, base: base),
            directory: run.folder)
        let outcomes = await run.wait(for: 1)
        #expect(outcomes.map(\.1) == [.exited(0)])
        let written = try String(contentsOf: run.file("env.txt"), encoding: .utf8)
        #expect(written.contains(#"ELABRAVA_NOTICE_TITLE=$(touch pwned) `touch pwned2` it's "done"; touch pwned3"#))
        #expect(written.contains("ELABRAVA_NOTICE_BODY='; touch pwned4 #"))
        #expect(written.contains("ELABRAVA_NOTICE_KIND=done"))
        #expect(written.contains("ELABRAVA_NOTICE_TAB=2"))
        #expect(!written.contains("ELABRAVA_NOTICE_PANE="))
        let made = try FileManager.default.contentsOfDirectory(atPath: run.folder.path)
        #expect(made == ["env.txt"])
    }

    @Test func aCommandThatTakesTooLongIsKilled() async throws {
        let run = try Run()
        let runner = NoticeRunner(timeout: 0.3) { run.record($0, $1) }
        // It ignores SIGTERM, so only SIGKILL ends it.
        runner.run("trap '' TERM; while :; do sleep 1; done", kind: .bell, environment: [:], directory: run.folder)
        let outcomes = await run.wait(for: 1)
        #expect(outcomes.map(\.1) == [.timedOut])
    }

    @Test func theTimeLimitAlsoEndsWhatTheCommandStarted() async throws {
        let run = try Run()
        let runner = NoticeRunner(timeout: 0.3) { run.record($0, $1) }
        // The shell waits for a child; the child, not the shell, must also go.
        let environment = ["CHILD": run.file("child").path, "PATH": "/usr/bin:/bin"]
        runner.run(#"sleep 30 & echo $! > "$CHILD"; wait"#, kind: .bell, environment: environment)
        let outcomes = await run.wait(for: 1)
        #expect(outcomes.map(\.1) == [.timedOut])
        let text = try String(contentsOf: run.file("child"), encoding: .utf8)
        let child = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        let deadline = Date.now.addingTimeInterval(30)
        while kill(child, 0) == 0, Date.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(kill(child, 0) != 0)
    }

    @Test func aCommandStartsWithTheDefaultActionForTerminate() async throws {
        // The app ignores SIGTERM; its command must not inherit that.
        let previous = signal(SIGTERM, SIG_IGN)
        defer { signal(SIGTERM, previous) }
        let run = try Run()
        let runner = NoticeRunner(timeout: 0.3) { run.record($0, $1) }
        // A shell cannot trap a signal that was ignored when it started, so
        // the file comes only when SIGTERM has its default action.
        let environment = ["OUT": run.file("term").path, "PATH": "/usr/bin:/bin"]
        runner.run(
            #"trap 'echo term > "$OUT"; exit 0' TERM; while :; do sleep 0.05; done"#, kind: .bell,
            environment: environment)
        let outcomes = await run.wait(for: 1)
        #expect(outcomes.map(\.1) == [.timedOut])
        #expect(FileManager.default.fileExists(atPath: run.file("term").path))
    }

    @Test func oneRunsForAKindAndOnlyTheNewestWaits() async throws {
        let run = try Run()
        // A slow runner can take longer than the 10 s limit before the gate opens.
        let runner = NoticeRunner(timeout: 120) { run.record($0, $1) }
        let gate = run.file("gate")
        // The first run waits for the gate; the second is dropped for the third.
        let first = #"while [ ! -e "$GATE" ]; do sleep 0.05; done; echo first >> "$LOG""#
        let environment = ["GATE": gate.path, "LOG": run.file("log").path, "PATH": "/usr/bin:/bin"]
        runner.run(first, kind: .done, environment: environment)
        runner.run(#"echo second >> "$LOG""#, kind: .done, environment: environment)
        runner.run(#"echo third >> "$LOG""#, kind: .done, environment: environment)
        // Another kind does not wait for the first.
        runner.run(#"echo other >> "$LOG""#, kind: .blocked, environment: environment)
        let early = await run.wait(for: 2)
        #expect(early.contains { $0.0 == .done && $0.1 == .dropped })
        #expect(early.contains { $0.0 == .blocked && $0.1 == .exited(0) })
        FileManager.default.createFile(atPath: gate.path, contents: nil)
        let outcomes = await run.wait(for: 4)
        #expect(outcomes.filter { $0.0 == .done }.map(\.1) == [.dropped, .exited(0), .exited(0)])
        let log = try String(contentsOf: run.file("log"), encoding: .utf8)
        #expect(log == "other\nfirst\nthird\n")
    }

    // MARK: The permission and the banner

    @Test func thePermissionIsReportedInFourWords() {
        #expect(NotificationPermission.allowed.report == "allowed")
        #expect(NotificationPermission.provisional.report == "allowed")
        #expect(NotificationPermission.denied.report == "denied")
        #expect(NotificationPermission.notDetermined.report == "not_determined")
        #expect(NotificationPermission.unavailable.report == "unavailable")
        #expect(
            [NotificationPermission.allowed, .provisional, .denied, .notDetermined, .unavailable].filter(\.offersTurnOn)
                == [.denied, .notDetermined])
    }

    @Test func theSettingsURLNamesTheBundle() {
        #expect(
            NotificationPermission.settingsURL(bundle: "me.parham1995.elabrava")?.absoluteString
                == "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=me.parham1995.elabrava")
    }

    @Test func theBannerIsToldOnceALaunch() {
        var advice = NotificationAdvice()
        func tell(_ permission: NotificationPermission, refused: Bool, desktop: Bool = true) -> Bool {
            advice.tell(permission: permission, refused: refused, desktop: desktop)
        }
        // Nothing to tell: allowed, not asked yet, or desktop off, or no bundle.
        #expect(!tell(.allowed, refused: false))
        #expect(!tell(.notDetermined, refused: false))
        #expect(!tell(.denied, refused: false, desktop: false))
        #expect(!tell(.unavailable, refused: true))
        // Denied at launch tells once; a refusal later does not tell again.
        #expect(tell(.denied, refused: false))
        #expect(advice.told)
        #expect(!tell(.denied, refused: true))
        // A refusal tells, also before macOS asked the person.
        advice = NotificationAdvice()
        #expect(tell(.notDetermined, refused: true))
    }
}
