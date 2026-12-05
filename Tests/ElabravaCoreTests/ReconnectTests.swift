import Foundation
import Testing

@testable import ElabravaCore

/// `[tmux] reconnect`: what an ssh tab does when ssh ends, by the exit
/// status, the mode, the keys, the clock and the network.
@Suite struct ReconnectTests {
    /// A tab whose ssh started at 0 and ran for an hour before it ended.
    private func lost(_ mode: ReconnectMode, status: Int32? = 255) -> (Reconnect, Reconnect.Action) {
        var watch = Reconnect(host: "web1", mode: mode, at: 0)
        let action = watch.ended(status: status, at: 3600)
        return (watch, action)
    }

    @Test func onlySshsOwnErrorKeepsTheTab() {
        for status: Int32? in [0, 1, 127, 130, 254, nil] {
            let (watch, action) = lost(.ask, status: status)
            #expect(action == .close)
            #expect(watch.state == .closed)
        }
        for mode in [ReconnectMode.ask, .auto] {
            #expect(lost(mode).1 == .show)
        }
        // Off: the tab closes, as any tab whose program ended.
        #expect(lost(.off).1 == .close)
    }

    @Test func askWaitsForReturnOrEscape() {
        var (watch, _) = lost(.ask)
        #expect(watch.state == .lost)
        #expect(watch.waits)
        #expect(watch.mark == "⚠︎")
        #expect(watch.connection == "lost")
        #expect(
            watch.message(at: 3600)
                == "[Elabrava] Connection to web1 lost (exit 255). Return: connect again · Escape or ⌘W: close")
        // No other key goes anywhere, and the clock and the network change nothing.
        #expect(watch.key(.other, at: 3601) == .swallow)
        #expect(watch.tick(at: 9999) == .nothing)
        #expect(watch.networkReturned(at: 9999) == .nothing)
        #expect(watch.state == .lost)
        #expect(watch.key(.return, at: 3700) == .connect)
        #expect(watch.state == .connected(since: 3700))
        #expect(!watch.waits)
        #expect(watch.mark == nil)
        #expect(watch.connection == "connected")
        #expect(watch.message(at: 3700) == nil)
        // While ssh runs, every key is the program's.
        #expect(watch.key(.escape, at: 3701) == .pass)
        #expect(watch.key(.return, at: 3701) == .pass)

        var closing = lost(.ask).0
        #expect(closing.key(.escape, at: 3601) == .close)
        #expect(closing.state == .closed)
        #expect(closing.key(.return, at: 3602) == .swallow)
    }

    @Test func theKeysByTheirCodes() {
        #expect(Reconnect.Key(keyCode: 0x24) == .return)
        #expect(Reconnect.Key(keyCode: 0x4C) == .return)
        #expect(Reconnect.Key(keyCode: 0x35) == .escape)
        #expect(Reconnect.Key(keyCode: 0x00) == .other)
    }

    @Test func autoRetriesOnASchedule() {
        var (watch, _) = lost(.auto)
        #expect(watch.state == .retrying(at: 3602))
        #expect(watch.mark == "↻")
        #expect(watch.connection == "reconnecting")
        #expect(
            watch.message(at: 3600)
                == "[Elabrava] Connection to web1 lost (exit 255). Reconnecting in 2 s… Return: now · Escape or ⌘W: close")
        #expect(watch.message(at: 3601.2)?.contains("Reconnecting in 1 s…") == true)
        // Each second moves the countdown; the clock, not the count of ticks, starts the attempt.
        #expect(watch.tick(at: 3601) == .show)
        #expect(watch.tick(at: 3602) == .connect)
        #expect(watch.state == .connected(since: 3602))
        #expect(watch.attemptMessage == "[Elabrava] Connecting to web1 again…")

        // Attempts that fail before reaching the host wait longer each time.
        var now: TimeInterval = 3602
        for (failures, delay) in [(1, 5.0), (2, 10), (3, 30), (4, 60), (5, 60), (6, 60)] {
            now += 1
            #expect(watch.ended(status: 255, at: now) == .show)
            #expect(watch.failures == failures)
            #expect(watch.state == .retrying(at: now + delay))
            #expect(watch.message(at: now)?.hasPrefix("[Elabrava] Could not connect to web1 (exit 255).") == true)
            now += delay
            #expect(watch.tick(at: now) == .connect)
            #expect(watch.attemptMessage == "[Elabrava] Connecting to web1 again (attempt \(failures + 1))…")
        }

        // An attempt that lasted reached the host: its end is a new loss, from the first delay.
        #expect(watch.ended(status: 255, at: now + Reconnect.reached) == .show)
        #expect(watch.failures == 0)
        #expect(watch.state == .retrying(at: now + Reconnect.reached + 2))
    }

    @Test func aTimerThatFiredLateConnectsAtOnce() {
        var (watch, _) = lost(.auto)
        // The Mac slept through the countdown.
        #expect(watch.tick(at: 9000) == .connect)
        #expect(watch.state == .connected(since: 9000))
    }

    @Test func theNetworkOrAWakeRetriesAtOnce() {
        var (watch, _) = lost(.auto)
        #expect(watch.networkReturned(at: 3600.5) == .connect)
        #expect(watch.state == .connected(since: 3600.5))
        // While ssh runs it changes nothing.
        #expect(watch.networkReturned(at: 3601) == .nothing)
    }

    @Test func autoGivesUpAfterTheLimitAndWaitsAsAsk() {
        var (watch, _) = lost(.auto)
        var now: TimeInterval = 3600
        var attempts = 0
        while case .retrying(let at) = watch.state {
            now = at
            #expect(watch.tick(at: now) == .connect)
            now += 1
            _ = watch.ended(status: 255, at: now)
            attempts += 1
        }
        #expect(watch.state == .lost)
        #expect(watch.gaveUp)
        #expect(now - 3600 <= Reconnect.limit)
        #expect(attempts > 4)
        #expect(watch.message(at: now)?.contains("Gave up after 30 minutes.") == true)
        #expect(watch.mark == "⚠︎")
        // Return starts the limit again; its attempt that fails is the first failure.
        #expect(watch.key(.return, at: now) == .connect)
        #expect(watch.ended(status: 255, at: now + 1) == .show)
        #expect(watch.state == .retrying(at: now + 1 + 5))
        #expect(!watch.gaveUp)
    }

    @Test func aFirstConnectionThatFailsWaitsToo() {
        var watch = Reconnect(host: "web1", mode: .ask, at: 0)
        #expect(watch.ended(status: 255, at: 1) == .show)
        #expect(watch.message(at: 1)?.hasPrefix("[Elabrava] Could not connect to web1 (exit 255).") == true)
    }

    @Test func aNewModeReachesAWaitingTab() {
        var (watch, _) = lost(.ask)
        #expect(watch.apply(.auto, at: 3700) == .show)
        #expect(watch.state == .retrying(at: 3702))
        #expect(watch.apply(.auto, at: 3700) == .nothing)
        #expect(watch.apply(.ask, at: 3701) == .show)
        #expect(watch.state == .lost)
        // Off does not close a tab under the person: it waits as in ask.
        #expect(watch.apply(.off, at: 3702) == .show)
        #expect(watch.state == .lost)
        #expect(watch.mode == .off)

        // While ssh runs, the mode decides at its end.
        var running = Reconnect(host: "web1", mode: .ask, at: 0)
        #expect(running.apply(.off, at: 10) == .nothing)
        #expect(running.ended(status: 255, at: 3600) == .close)
    }

    @Test func theTitleHasTheMarkFirst() {
        #expect(Tabs.title("web1", progress: nil, bell: false, agent: nil, connection: nil) == "web1")
        #expect(Tabs.title("web1", progress: nil, bell: true, agent: nil, connection: "⚠︎") == "⚠︎ \(Tabs.bellMark) web1")
        // A program's lock is dropped as before; the app's lock goes first.
        let title = Tabs.title("🔒 web1", progress: nil, bell: false, agent: nil, connection: "↻")
        #expect(title == "↻ web1")
        #expect(SecureInput.title(title, secure: true) == "🔒 ↻ web1")
    }

    /// The modes a lost program left on are off when the command runs
    /// again, and the history stays.
    @Test func freshModesStartTheTerminalAgain() {
        let terminal = Terminal(columns: 20, rows: 3)
        terminal.write("kept\r\n")
        terminal.write("\u{1b}[?1049h\u{1b}[?1003h\u{1b}[?1006h\u{1b}[?2004h\u{1b}[?1004h\u{1b}[?1h")
        #expect(terminal.isAlternateScreen)
        terminal.write(Reconnect.freshModes(alternate: terminal.isAlternateScreen))
        #expect(!terminal.isAlternateScreen)
        for mode: UInt16 in [1, 1000, 1002, 1003, 1006, 1004, 2004] {
            #expect(!terminal.mode(mode), "mode \(mode)")
        }
        #expect(terminal.screen().lines.first == "kept")
    }

    /// On the primary screen the cursor stays below the history.
    @Test func freshModesOnThePrimaryScreenKeepTheCursor() throws {
        let terminal = Terminal(columns: 20, rows: 4)
        terminal.write("one\r\ntwo\r\n\u{1b}[?2004h")
        terminal.write(Reconnect.freshModes(alternate: terminal.isAlternateScreen) + "three")
        #expect(!terminal.mode(2004))
        #expect(Array(terminal.screen().lines.prefix(3)) == ["one", "two", "three"])
    }
}
