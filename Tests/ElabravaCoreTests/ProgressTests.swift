import Foundation
import Testing

@testable import ElabravaCore

@Suite struct ProgressTests {
    /// The reports a terminal gives for what a program writes.
    private func reports(_ text: String) -> [ProgressReport] {
        let terminal = Terminal(columns: 20, rows: 4)
        var reports: [ProgressReport] = []
        terminal.onProgress = { reports.append($0) }
        terminal.write(text)
        return reports
    }

    @Test func theTerminalReportsEachState() {
        #expect(reports("\u{1b}]9;4;1;42\u{07}") == [ProgressReport(.set, percent: 42)])
        #expect(reports("\u{1b}]9;4;1\u{07}") == [ProgressReport(.set, percent: 0)])
        #expect(reports("\u{1b}]9;4;2\u{07}") == [ProgressReport(.error)])
        #expect(reports("\u{1b}]9;4;2;70\u{1b}\\") == [ProgressReport(.error, percent: 70)])
        #expect(reports("\u{1b}]9;4;3\u{07}") == [ProgressReport(.indeterminate)])
        #expect(reports("\u{1b}]9;4;4;10\u{07}") == [ProgressReport(.pause, percent: 10)])
        #expect(reports("\u{1b}]9;4;0\u{07}") == [ProgressReport(.remove)])
        // The library clamps the percent.
        #expect(reports("\u{1b}]9;4;1;250\u{07}") == [ProgressReport(.set, percent: 100)])
        // A full reset removes the progress.
        #expect(reports("\u{1b}]9;4;1;5\u{07}\u{1b}c").last == ProgressReport(.remove))
    }

    @Test func aProgressReportIsNoNotification() {
        let terminal = Terminal(columns: 20, rows: 4)
        var notified = false
        terminal.onNotification = { _, _ in notified = true }
        terminal.write("\u{1b}]9;4;1;42\u{07}")
        #expect(!notified)
    }

    @Test func theBarAndTheBadgeFollowTheState() {
        #expect(ProgressReport(.set, percent: 42).fraction == 0.42)
        #expect(ProgressReport(.set).fraction == 0)
        #expect(ProgressReport(.error).fraction == 1)
        #expect(ProgressReport(.pause).fraction == 1)
        #expect(ProgressReport(.indeterminate).fraction == nil)
        #expect(ProgressReport(.set, percent: 42).badge == "42%")
        #expect(ProgressReport(.error, percent: 42).badge == "⚠ 42%")
        #expect(ProgressReport(.error).badge == "⚠")
        #expect(ProgressReport(.pause, percent: 7).badge == "⏸ 7%")
        #expect(ProgressReport(.indeterminate).badge == "⋯")
        #expect(ProgressReport(.set, percent: -3).percent == 0)
        #expect(ProgressReport(.pause).json == ["state": "pause", "percent": nil])
    }

    @Test func aRemoveOrTheCommandsEndClearsTheProgress() {
        var watch = ProgressWatch()
        let step1 = watch.receive(ProgressReport(.set, percent: 10), at: 1)
        #expect(step1)
        #expect(watch.report == ProgressReport(.set, percent: 10))
        // The same report again changes nothing that shows.
        let step2 = watch.receive(ProgressReport(.set, percent: 10), at: 2)
        #expect(!step2)
        let step3 = watch.receive(ProgressReport(.remove), at: 3)
        #expect(step3)
        #expect(watch.report == nil)
        let step4 = watch.receive(ProgressReport(.remove), at: 4)
        #expect(!step4)
        watch.receive(ProgressReport(.indeterminate), at: 5)
        let step5 = watch.commandEnded()
        #expect(step5)
        #expect(watch.report == nil)
        let step6 = watch.commandEnded()
        #expect(!step6)
    }

    @Test func aReportGoesAfterFifteenSecondsWithNoOther() {
        var watch = ProgressWatch()
        #expect(watch.deadline == nil)
        let step7 = watch.expire(at: 100)
        #expect(!step7)
        watch.receive(ProgressReport(.set, percent: 10), at: 100)
        #expect(watch.deadline == 115)
        // Each report moves the deadline, also one that repeats the last.
        watch.receive(ProgressReport(.set, percent: 10), at: 110)
        let step8 = watch.expire(at: 115)
        #expect(!step8)
        #expect(watch.report != nil)
        let step9 = watch.expire(at: 125)
        #expect(step9)
        #expect(watch.report == nil)
        #expect(watch.deadline == nil)
    }

    @Test func theDockShowsTheFrontTabElseTheLastReport() {
        var first = ProgressWatch()
        var second = ProgressWatch()
        let idle = ProgressWatch()
        first.receive(ProgressReport(.set, percent: 10), at: 1)
        second.receive(ProgressReport(.error), at: 2)
        let tabs = [(tab: 1, watch: first), (tab: 2, watch: second), (tab: 3, watch: idle)]
        #expect(ProgressWatch.dock(tabs, front: 1) == ProgressReport(.set, percent: 10))
        #expect(ProgressWatch.dock(tabs, front: 2) == ProgressReport(.error))
        // A front tab with no progress shows the last report of another.
        #expect(ProgressWatch.dock(tabs, front: 3) == ProgressReport(.error))
        #expect(ProgressWatch.dock(tabs, front: nil) == ProgressReport(.error))
        #expect(ProgressWatch.dock([(tab: 3, watch: idle)], front: 3) == nil)
    }

    @Test func theTitleCarriesTheBellAndTheProgress() {
        #expect(Tabs.title("vim", progress: nil, bell: false) == "vim")
        #expect(Tabs.title("", progress: nil, bell: false) == "Elabrava")
        #expect(Tabs.title("make", progress: ProgressReport(.set, percent: 42), bell: false) == "42% make")
        #expect(Tabs.title("make", progress: ProgressReport(.error), bell: true) == "🔔 ⚠ make")
        #expect(Tabs.title("", progress: nil, bell: true) == "🔔 Elabrava")
    }
}

@Suite struct BellTests {
    private let all = BellOptions(visual: true, sound: true, attention: true)

    @Test func aRingInFrontFlashesAndSounds() {
        var bell = BellWatch()
        let step10 = bell.ring(at: 1, inFront: true, options: all)
        #expect(step10 == [.flash, .sound])
        #expect(!bell.marked)
        let quiet = BellOptions(visual: false, sound: false, attention: true)
        let step11 = bell.ring(at: 2, inFront: true, options: quiet)
        #expect(step11 == [])
    }

    @Test func aRingBehindMarksTheTabAndBouncesOnce() {
        var bell = BellWatch()
        let step12 = bell.ring(at: 1, inFront: false, options: all)
        #expect(step12 == [.sound, .mark, .bounce])
        #expect(bell.marked)
        // While the mark stays, a ring only sounds.
        let step13 = bell.ring(at: 2, inFront: false, options: all)
        #expect(step13 == [.sound])
        let step14 = bell.shown()
        #expect(step14)
        #expect(!bell.marked)
        let step15 = bell.shown()
        #expect(!step15)
        let step16 = bell.ring(at: 3, inFront: false, options: all)
        #expect(step16 == [.sound, .mark, .bounce])
        // Without attention nothing marks.
        var plain = BellWatch()
        let step17 = plain.ring(at: 1, inFront: false, options: BellOptions(visual: true, sound: false, attention: false))
        #expect(step17 == [])
        #expect(!plain.marked)
    }

    @Test func ringsCloserThanTheIntervalAreDropped() {
        var bell = BellWatch()
        let step18 = bell.ring(at: 10, inFront: true, options: all)
        #expect(!step18.isEmpty)
        let step19 = bell.ring(at: 10.1, inFront: true, options: all)
        #expect(step19.isEmpty)
        let step20 = bell.ring(at: 10.49, inFront: false, options: all)
        #expect(step20.isEmpty)
        #expect(!bell.marked)
        let step21 = bell.ring(at: 10.5, inFront: true, options: all)
        #expect(!step21.isEmpty)
    }

    @Test func theQuickTerminalWithTheKeysIsInFrontThoughTheAppIsNot() {
        // A window: in front only with the app active, the keys, and out of the Dock.
        #expect(BellWatch.inFront(appActive: true, windowKey: true, miniaturized: false, takesKeysWithoutActivating: false))
        #expect(!BellWatch.inFront(appActive: false, windowKey: true, miniaturized: false, takesKeysWithoutActivating: false))
        #expect(!BellWatch.inFront(appActive: true, windowKey: false, miniaturized: false, takesKeysWithoutActivating: false))
        #expect(!BellWatch.inFront(appActive: true, windowKey: true, miniaturized: true, takesKeysWithoutActivating: false))
        // The quick terminal's panel takes the keys while another app stays active.
        #expect(BellWatch.inFront(appActive: false, windowKey: true, miniaturized: false, takesKeysWithoutActivating: true))
        #expect(!BellWatch.inFront(appActive: false, windowKey: false, miniaturized: false, takesKeysWithoutActivating: true))
    }

    @Test func theConfigSetsTheBell() {
        #expect(Settings.standard.bell == BellOptions(visual: true, sound: true, attention: true))
        let settings = Settings(config: ConfigFile(text: "[bell]\nvisual = false\nsound = false\nattention = \"no\"\n"))
        #expect(settings.bell == BellOptions(visual: false, sound: false, attention: true))
        #expect(settings.refused == ["bell.attention"])
    }
}
