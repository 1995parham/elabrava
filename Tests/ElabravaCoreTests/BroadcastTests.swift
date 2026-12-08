import Testing

@testable import ElabravaCore

/// Who gets a copy of the keys and the pastes of the tab with the keys
/// (`docs/specs/broadcast-input.md`). Groups are windows, named by numbers.
@Suite struct BroadcastTests {
    private typealias Tab = Broadcast.Tab<Int>

    private let tabs: [Tab] = [
        Tab(id: 1, group: 10), Tab(id: 2, group: 10), Tab(id: 3, group: 10),
        Tab(id: 4, group: 20), Tab(id: 5, group: nil, quick: true),
    ]

    @Test func theOtherTabsOfABroadcastingWindowReceive() {
        #expect(Broadcast.receivers(of: tabs[0], among: tabs, broadcasting: [10]) == [2, 3])
        #expect(Broadcast.receivers(of: tabs[1], among: tabs, broadcasting: [10]) == [1, 3])
    }

    @Test func aWindowThatDoesNotBroadcastSendsNothing() {
        #expect(Broadcast.receivers(of: tabs[0], among: tabs, broadcasting: []) == [])
        #expect(Broadcast.receivers(of: tabs[0], among: tabs, broadcasting: [20]) == [])
        // Another window's broadcast does not reach this one.
        #expect(Broadcast.receivers(of: tabs[3], among: tabs, broadcasting: [10]) == [])
        #expect(Broadcast.receivers(of: tabs[3], among: tabs, broadcasting: [10, 20]) == [])
    }

    @Test func theQuickTerminalIsNeverPartOfABroadcast() {
        let quick = Tab(id: 6, group: 10, quick: true)
        #expect(!Broadcast.includes(quick, broadcasting: [10]))
        #expect(Broadcast.receivers(of: tabs[0], among: tabs + [quick], broadcasting: [10]) == [2, 3])
        #expect(Broadcast.receivers(of: quick, among: tabs + [quick], broadcasting: [10]) == [])
        #expect(!Broadcast.includes(tabs[4], broadcasting: [10]))
    }

    @Test func aTabThatReadsAPasswordGetsNothing() {
        var tabs = tabs
        tabs[1].passwordPrompt = true
        #expect(Broadcast.receivers(of: tabs[0], among: tabs, broadcasting: [10]) == [3])
        // It is still in the broadcast: the mark stays, and a key it got
        // before the prompt gets its release.
        #expect(Broadcast.includes(tabs[1], broadcasting: [10]))
        #expect(Broadcast.members(of: tabs[0], among: tabs, broadcasting: [10]) == [2, 3])
    }

    @Test func aPasswordTypedInTheKeyTabGoesNowhereElse() {
        var tabs = tabs
        tabs[0].passwordPrompt = true
        #expect(Broadcast.receivers(of: tabs[0], among: tabs, broadcasting: [10]) == [])
    }

    @Test func aTabThatMovedToAnotherWindowLeaves() {
        var tabs = tabs
        tabs[2].group = 30
        #expect(Broadcast.receivers(of: tabs[0], among: tabs, broadcasting: [10]) == [2])
        #expect(!Broadcast.includes(tabs[2], broadcasting: [10]))
        // A tab that joins the window joins the broadcast.
        tabs[3].group = 10
        #expect(Broadcast.receivers(of: tabs[0], among: tabs, broadcasting: [10]) == [2, 4])
    }

    @Test func aPasteAsksAsForAProgramWithoutBracketedPaste() {
        #expect(Broadcast.pasteDecision("uptime") == .safe)
        #expect(Broadcast.pasteDecision("uptime\n") == .ask([.lineEnd]))
        #expect(Broadcast.pasteDecision("a\u{1}b") == .ask([.controlCharacter]))
        let question = Broadcast.question(for: "cd /\nls\n", reasons: [.lineEnd], tabs: 3)
        #expect(question.title == "Paste 2 lines into 3 tabs?")
        #expect(question.message.hasPrefix("Broadcast input sends this paste to 3 tabs of this window"))
        #expect(question.message.contains("In a tab whose program did not turn on bracketed paste, each line end"))
        #expect(question.preview == "cd /\nls")
        #expect(Broadcast.question(for: "a\u{1}", reasons: [.controlCharacter], tabs: 2).title == "Paste 1 line into 2 tabs?")
    }

    @Test func theMarkGoesInFrontAndComesOffForTheSession() {
        #expect(Broadcast.title("web1", on: true) == "📡 web1")
        #expect(Broadcast.title("web1", on: false) == "web1")
        #expect(Broadcast.withoutMark("📡 web1") == "web1")
        #expect(Broadcast.withoutMark("web1 📡") == "web1 📡")
        // A program cannot put the mark in front of its own title.
        #expect(Tabs.title("📡 ssh web1") == "ssh web1")
        #expect(Tabs.title("📡🔒 📡 sudo") == "sudo")
    }
}
