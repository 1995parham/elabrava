import Foundation
import Testing

@testable import ElabravaCore

/// A pane's status notice comes when the person does not see the pane: its
/// tab behind, or its tmux client showing another window (`TmuxPaneSight`,
/// `AgentStatusWatch.sighted`). tmux's answers are given as text.
@MainActor @Suite struct TmuxPaneSightTests {
    private static func line(_ fields: String...) -> String { fields.joined(separator: TmuxBindings.separator) }

    /// `%1` and `%2` in `Main`, `%2`'s window behind; `%3` and `%4` in a
    /// zoomed window of `Zoom`, `%3` active; `%5` in `Main`'s current window
    /// and in a window of `Work` that is not current; `%6` only in `Main`.
    private static let sight = TmuxPaneSight(lines: [
        line("%1", "Main", "1", "0", "0"),
        line("%2", "Main", "0", "0", "1"),
        line("%3", "Zoom", "1", "1", "1"),
        line("%4", "Zoom", "1", "1", "0"),
        line("%5", "Main", "1", "0", "1"),
        line("%5", "Work", "0", "0", "1"),
        line("%6", "Main", "1", "0", "1"),
        line("%7", "Main", "1", "0"),
        line("8", "Main", "1", "0", "1"),
        line("%9", "Main", "yes", "0", "1"),
    ])

    @Test func tmuxSaysWhichPanesItsClientsShow() {
        let sight = Self.sight
        #expect(sight.shows("%1", session: "Main"))
        #expect(!sight.shows("%2", session: "Main"))
        #expect(sight.shows("%3", session: "Zoom"))
        #expect(!sight.shows("%4", session: "Zoom"))
        #expect(!sight.shows("%5", session: "Work"))
        #expect(sight.shows("%5", session: "Main"))
        #expect(sight.shows("%5", session: nil))
        #expect(sight.shows("%6", session: "Other"))
        // Not listed, and the lines left out.
        #expect(!sight.shows("%10", session: nil))
        #expect(!sight.shows("%7", session: nil))
        #expect(!sight.shows("8", session: nil))
        #expect(!sight.shows("%9", session: nil))
    }

    @Test func thePersonSeesAPaneInTheTabInFrontThatItsClientShows() {
        let sight = Self.sight
        #expect(TmuxPaneSight.sees(tab: true, pane: "%1", sight: sight, session: "Main"))
        #expect(!TmuxPaneSight.sees(tab: true, pane: "%2", sight: sight, session: "Main"))
        #expect(!TmuxPaneSight.sees(tab: true, pane: "%4", sight: sight, session: "Zoom"))
        #expect(!TmuxPaneSight.sees(tab: false, pane: "%1", sight: sight, session: "Main"))
        // The tab's own record, and no answer: the tab's rule.
        #expect(TmuxPaneSight.sees(tab: true, pane: nil, sight: sight, session: "Main"))
        #expect(TmuxPaneSight.sees(tab: true, pane: "%2", sight: nil, session: "Main"))
        #expect(!TmuxPaneSight.sees(tab: false, pane: "%2", sight: nil, session: "Main"))
    }

    @Test func aPaneBehindNotifiesThoughItsTabIsInFront() {
        let blocked = AgentReport(.blocked, kind: .permission, app: "claude-code")
        let hidden = TmuxPaneSight.sees(tab: true, pane: "%2", sight: Self.sight, session: "Main")
        var watch = AgentStatusWatch()
        #expect(watch.receive(blocked, pane: "%2", at: 1, inFront: hidden, notify: true).notice?.pane == "%2")
        let shown = TmuxPaneSight.sees(tab: true, pane: "%1", sight: Self.sight, session: "Main")
        var front = AgentStatusWatch()
        #expect(front.receive(blocked, pane: "%1", at: 1, inFront: shown, notify: true).notice == nil)
        // The tab behind: a notice whatever tmux says.
        var behind = AgentStatusWatch()
        #expect(behind.receive(blocked, pane: "%1", at: 1, inFront: false, notify: true).notice != nil)
    }

    @Test func aPanesNoticeWaitsForTmuxsAnswer() {
        let blocked = AgentReport(.blocked, kind: .question, app: "claude-code")
        // Hidden: the notice comes with the answer, once.
        var hidden = AgentStatusWatch()
        let change = hidden.receive(blocked, pane: "%2", at: 1, inFront: nil, notify: true)
        #expect(change.changed && change.notice == nil)
        #expect(hidden.current == blocked)
        #expect(hidden.awaitedPanes == ["%2"])
        #expect(hidden.sighted(pane: "%2", seen: false, at: 1.1, notify: true)?.report == blocked)
        #expect(hidden.awaitedPanes.isEmpty)
        #expect(hidden.sighted(pane: "%2", seen: false, at: 1.2, notify: true) == nil)
        // Shown: none.
        var shown = AgentStatusWatch()
        _ = shown.receive(blocked, pane: "%2", at: 1, inFront: nil, notify: true)
        #expect(shown.sighted(pane: "%2", seen: true, at: 1.1, notify: true) == nil)
        // The record changed before the answer: none.
        var moved = AgentStatusWatch()
        _ = moved.receive(blocked, pane: "%2", at: 1, inFront: nil, notify: true)
        _ = moved.receive(AgentReport(.working, app: "claude-code"), pane: "%2", at: 1.05, inFront: nil, notify: true)
        #expect(moved.sighted(pane: "%2", seen: false, at: 1.1, notify: true) == nil)
        // No answer in time: the tab's rule at that moment, in front then
        // behind.
        var front = AgentStatusWatch()
        _ = front.receive(blocked, pane: "%2", at: 1, inFront: nil, notify: true)
        let stillInFront = TmuxPaneSight.sees(tab: true, pane: "%2", sight: nil, session: "Main")
        #expect(front.sighted(pane: "%2", seen: stillInFront, at: 2, notify: true) == nil)
        var behind = AgentStatusWatch()
        _ = behind.receive(blocked, pane: "%2", at: 1, inFront: nil, notify: true)
        let goneBehind = TmuxPaneSight.sees(tab: false, pane: "%2", sight: nil, session: "Main")
        #expect(behind.sighted(pane: "%2", seen: goneBehind, at: 2, notify: true)?.pane == "%2")
        // A tab's own record never waits.
        var own = AgentStatusWatch()
        _ = own.receive(blocked, at: 1, inFront: nil, notify: true)
        #expect(own.awaitedPanes.isEmpty)
    }

    @Test func aNoticeAfterTheAnswerKeepsTheLimit() {
        var watch = AgentStatusWatch()
        let done = AgentReport(.done, app: "claude-code")
        _ = watch.receive(done, pane: "%2", at: 10, inFront: nil, notify: true)
        #expect(watch.sighted(pane: "%2", seen: false, at: 10, notify: true)?.report == done)
        let again = AgentReport(.done, app: "claude-code", message: "again")
        _ = watch.receive(again, pane: "%2", at: 11, inFront: nil, notify: true)
        #expect(watch.sighted(pane: "%2", seen: false, at: 11, notify: true) == nil)
        #expect(watch.heldUntil == 13)
        #expect(watch.currentPane == "%2")
        #expect(watch.releaseHeld(at: 13, inFront: false, notify: true)?.report == again)
    }

    @Test func anAnswerIsUsedForASecondAndAskedOnceAtATime() {
        var asked: [(String?, @Sendable @MainActor (TmuxPaneSight?) -> Void)] = []
        var time: TimeInterval = 10
        let sights = TmuxPaneSights(now: { time }) { asked.append(($0, $1)) }
        var got: [TmuxPaneSight?] = []
        sights.look(server: nil) { got.append($0) }
        sights.look(server: nil) { got.append($0) }
        #expect(asked.count == 1)
        #expect(sights.sight(server: nil) == nil)
        asked[0].1(Self.sight)
        #expect(got == [Self.sight, Self.sight])
        time = 10.9
        #expect(sights.sight(server: nil) == Self.sight)
        sights.look(server: nil) { got.append($0) }
        #expect(asked.count == 1 && got.count == 3)
        time = 11
        #expect(sights.sight(server: nil) == nil)
        // A host is asked apart from the default server.
        sights.look(server: "death-star") { got.append($0) }
        #expect(asked.count == 2 && asked[1].0 == "death-star")
        // No answer is kept as none.
        asked[1].1(nil)
        #expect(got.last == .some(nil))
        #expect(sights.sight(server: "death-star") == nil)
    }
}
