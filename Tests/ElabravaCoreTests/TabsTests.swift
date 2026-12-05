import Testing

@testable import ElabravaCore

@Suite struct TabsTests {
    @Test func nextAndPreviousGoRound() {
        #expect(Tabs.next(after: 0, count: 3) == 1)
        #expect(Tabs.next(after: 2, count: 3) == 0)
        #expect(Tabs.previous(before: 0, count: 3) == 2)
        #expect(Tabs.previous(before: 2, count: 3) == 1)
        #expect(Tabs.next(after: 0, count: 1) == 0)
        #expect(Tabs.previous(before: 0, count: 1) == 0)
    }

    @Test func aPlaceOutsideTheWindowHasNoNeighbour() {
        #expect(Tabs.next(after: 0, count: 0) == nil)
        #expect(Tabs.next(after: 3, count: 3) == nil)
        #expect(Tabs.previous(before: -1, count: 3) == nil)
    }

    @Test func numbersOneToEightPickThatTabAndNinePicksTheLast() {
        #expect(Tabs.numbered(1, count: 3) == 0)
        #expect(Tabs.numbered(3, count: 3) == 2)
        #expect(Tabs.numbered(4, count: 3) == nil)
        #expect(Tabs.numbered(9, count: 3) == 2)
        #expect(Tabs.numbered(9, count: 12) == 11)
        #expect(Tabs.numbered(8, count: 12) == 7)
        #expect(Tabs.numbered(9, count: 1) == 0)
        #expect(Tabs.numbered(0, count: 3) == nil)
        #expect(Tabs.numbered(10, count: 12) == nil)
        #expect(Tabs.numbered(1, count: 0) == nil)
    }

    @Test func aTabWithNoTitleIsNamedForTheApp() {
        #expect(Tabs.title("") == "Elabrava")
        #expect(Tabs.title("vim notes.md") == "vim notes.md")
    }

    /// A program's title loses control and format characters, and a lock
    /// in front, so the title cannot claim secure input that does not hold.
    @Test func aProgramsTitleIsCleaned() {
        #expect(Tabs.title("a\u{7}b\u{202E}c\u{9B}d") == "a bc d")
        #expect(Tabs.title("ک\u{200C}ار") == "ک\u{200C}ار")
        #expect(Tabs.title("🔒 sudo") == "sudo")
        #expect(Tabs.title("\u{200B}🔒\u{FE0F}🔒  sudo") == "sudo")
        #expect(Tabs.title("🔒") == "Elabrava")
        #expect(Tabs.title("vim 🔒") == "vim 🔒")
    }

    @Test func theCostaBravaBackgroundIsDark() {
        #expect(Settings.defaults.background.isDark)
        #expect(RGB(red: 0, green: 0, blue: 0).isDark)
        #expect(!RGB(red: 255, green: 255, blue: 255).isDark)
        #expect(!RGB(red: 0xfd, green: 0xf6, blue: 0xe3).isDark)
    }
}
