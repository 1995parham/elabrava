import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// A tab's icon in the tab bar (`[tab_colors] icons`): the look, the
/// state over it, the dimming of a tab behind, and the title beside it.
@MainActor @Suite struct TerminalViewTabIconTests {
    init() { TerminalFonts.register() }

    private let red = RGB(hex: "#e5484d")!

    /// A view with these settings, and the icons it gives.
    private func view(_ change: (inout Settings) throws -> Void = { _ in }) rethrows -> (TerminalView, () -> [TabIcon?]) {
        var settings = Settings.standard
        try change(&settings)
        let view = TerminalView(settings: settings, environment: [:])
        view.setFrameSize(NSSize(width: 400, height: 200))
        var icons: [TabIcon?] = []
        view.onTabIcon = { icon, _ in icons.append(icon) }
        return (view, { icons })
    }

    /// Two tabs of one window, made as the factory makes them, not on the screen.
    private func tabs() -> [(window: TerminalWindow, view: TerminalView)] {
        let tabs = (0..<2).map { _ -> (window: TerminalWindow, view: TerminalView) in
            let view = TerminalView(settings: .standard, environment: [:])
            let window = TerminalWindow(
                contentRect: NSRect(x: 40, y: 400, width: 500, height: 300), styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.tabbingIdentifier = TerminalWindow.tabbing
            window.contentView = view
            window.terminal = view
            view.onTitle = { [weak window] in window?.title = $0 }
            view.onTabIcon = { [weak window] in window?.showTabIcon($0, tooltip: $1) }
            return (window, view)
        }
        tabs[0].window.addTabbedWindow(tabs[1].window, ordered: .above)
        return tabs
    }

    /// Lets the main queue run until `done`, at most 3 seconds: the tabs
    /// follow the tab bar a turn of the main queue later.
    private func settle(until done: () -> Bool) async throws {
        for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(10)) }
    }

    private func osc(_ body: String) -> String { "\u{1b}]7501;\(body)\u{07}" }

    @Test func theIconFollowsTheTabsLookAndState() throws {
        let rules = try TmuxPicker.rules(["session:Main house.fill"]).get()
        let (view, icons) = view { $0.tmuxTabs.picker = rules }
        let theme = Settings.standard.theme
        view.terminal.write("\u{1b}]2;zsh\u{07}")
        #expect(icons().last == TabIcon.look(of: .shell, rules: rules, color: nil, theme: theme))
        view.showsSession("Main")
        let session = TabIcon.look(of: .session("Main"), rules: rules, color: nil, theme: theme)
        #expect(icons().last == session)
        #expect(icons().last??.picture == .icon(.symbol("house.fill")))
        view.terminal.write("\u{1b}]9;4;1;42\u{07}")
        #expect(icons().last??.picture == .ring(0.42))
        view.terminal.write("\u{1b}]9;4;0\u{07}" + osc("state=blocked:kind=question"))
        #expect(icons().last??.picture == .icon(.symbol("questionmark.circle.fill")))
        #expect(icons().last??.motion == .bounce)
    }

    @Test func aTabColourTintsTheIcon() throws {
        let (view, icons) = try view { $0.tabColors = TabColors.Options(rules: try TabColors.rules(["title:* #e5484d"]).get()) }
        view.terminal.write("\u{1b}]2;zsh\u{07}")
        #expect(icons().last??.tint == red)
    }

    @Test func noIconsWithTheKeyOff() {
        let (view, icons) = view { $0.tabColors.icons = false }
        view.terminal.write("\u{1b}]2;zsh\u{07}")
        #expect(!icons().isEmpty)
        #expect(icons().allSatisfy { $0 == nil })
    }

    @Test func eachTabShowsItsIconAndATabBehindIsDimmed() async throws {
        let tabs = tabs()
        defer { tabs.forEach { $0.window.close() } }
        for tab in tabs { tab.view.showTitle() }
        tabs[0].window.tabBarChanged()
        try await settle { tabs[1].window.tabIcon.dimmed }
        for tab in tabs { #expect(tab.window.tab.accessoryView === tab.window.tabIcon) }
        let selected = try #require(tabs[0].window.tabGroup?.selectedWindow)
        for tab in tabs { #expect(tab.window.tabIcon.dimmed == (tab.window !== selected)) }
        #expect(tabs[0].window.tabIcon.alphaValue == (tabs[0].window === selected ? 1 : TabIconView.dimmedAlpha))
        // Another tab selected: the dimming follows.
        let other = tabs.first { $0.window !== selected }!.window
        other.tabGroup?.selectedWindow = other
        try await settle { !other.tabIcon.dimmed }
        #expect(!other.tabIcon.dimmed)
        #expect((selected as? TerminalWindow)?.tabIcon.dimmed == true)
    }

    @Test func besideTheIconTheTitleHasNoMarksTheIconShows() async throws {
        let tabs = tabs()
        defer { tabs.forEach { $0.window.close() } }
        let window = tabs[0].window
        tabs[0].view.terminal.write("\u{1b}]2;make\u{07}\u{1b}]9;4;1;42\u{07}")
        try await settle { window.title == "make" }
        #expect(window.showsTabBar)
        #expect(window.title == "make")
        // Alone in its window the tab bar goes, and the marks come back.
        // With no display (CI) AppKit may keep the tab bar a while, so the
        // title must follow what the tab bar does, whichever it is.
        tabs[1].window.close()
        try await settle { !window.showsTabBar }
        let alone = window.showsTabBar ? "make" : "42% make"
        try await settle { window.title == alone }
        #expect(window.title == alone)
    }

    @Test func aTabWithNoTabBarKeepsItsMarks() {
        let window = TerminalWindow(
            contentRect: NSRect(x: 40, y: 400, width: 500, height: 300), styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = TerminalView(settings: .standard, environment: [:])
        window.contentView = view
        window.terminal = view
        view.onTitle = { [weak window] in window?.title = $0 }
        view.onTabIcon = { [weak window] in window?.showTabIcon($0, tooltip: $1) }
        view.terminal.write("\u{1b}]2;make\u{07}\u{1b}]9;4;1;42\u{07}")
        #expect(!window.showsTabBar)
        #expect(window.title == "42% make")
        #expect(window.tab.accessoryView === window.tabIcon)
    }

    @Test func withTheKeyOffTheIconGoes() {
        let tabs = tabs()
        defer { tabs.forEach { $0.window.close() } }
        tabs[0].view.showTitle()
        #expect(tabs[0].window.tab.accessoryView != nil)
        var settings = Settings.standard
        settings.tabColors.icons = false
        tabs[0].view.apply(settings)
        #expect(tabs[0].window.tab.accessoryView == nil)
    }

    @Test func theRingIsDrawnInItsColour() throws {
        let icon = TabIconView()
        icon.show(TabIcon(.ring(0.5), tint: red))
        let picture = try #require(icon.bitmapImageRepForCachingDisplay(in: icon.bounds))
        icon.cacheDisplay(in: icon.bounds, to: picture)
        // The right half is full, the left half is the faint track.
        let size = Int(TabIconView.size)
        let full = try #require(picture.colorAt(x: picture.pixelsWide - 2 * picture.pixelsWide / size, y: picture.pixelsHigh / 2))
        let track = try #require(picture.colorAt(x: 2 * picture.pixelsWide / size - 1, y: picture.pixelsHigh / 2))
        #expect(full.alphaComponent > 0.9)
        #expect(full.redComponent > 0.8)
        #expect(track.alphaComponent < 0.5)
    }

    @Test func aFailedCommandIsARedDotUntilTheNextCommand() {
        let (view, icons) = view { _ in }
        let red = TabColors.Color.palette(1).resolved(in: Settings.standard.theme)
        view.terminal.write("\u{1b}]133;C\u{07}\u{1b}]133;D;2\u{07}")
        #expect(icons().last??.badge == .dot(red))
        view.terminal.write("\u{1b}]133;C\u{07}")
        #expect(icons().last??.badge == nil)
        view.terminal.write("\u{1b}]133;D;0\u{07}")
        #expect(icons().last??.badge == nil)
    }

    @Test func outputInATabBehindIsADotUntilItIsSelected() async throws {
        let tabs = tabs()
        defer { tabs.forEach { $0.window.close() } }
        tabs[0].window.tabBarChanged()
        let selected = try #require(tabs[0].window.tabGroup?.selectedWindow)
        let behind = try #require(tabs.first { $0.window !== selected })
        // What a view shows at its start is drawn already.
        _ = behind.view.terminal.screen()
        // A status bar's clock on the last row is no new output.
        let rows = behind.view.terminal.rowCount
        behind.view.output(Data("\u{1b}[\(rows);1H12:00".utf8))
        #expect(!behind.view.newOutput)
        behind.view.output(Data("\u{1b}[3;1Hdone".utf8))
        #expect(behind.view.newOutput)
        #expect(behind.window.tabIcon.icon?.badge == .dot(Settings.standard.theme.foreground))
        #expect(behind.window.tab.toolTip?.contains("New output") == true)
        // Selected, the tab's output has been seen.
        behind.window.tabGroup?.selectedWindow = behind.window
        try await settle { !behind.view.newOutput }
        #expect(!behind.view.newOutput)
        #expect(behind.window.tabIcon.icon?.badge == nil)
        // Output in the tab in front is no new output.
        behind.view.output(Data("\u{1b}[5;1Hmore".utf8))
        #expect(!behind.view.newOutput)
    }

    @Test func twoWaitingPanesShowTheirCount() {
        let (view, icons) = view { _ in }
        view.receiveStatus("state=done", pane: "%1")
        #expect(icons().last??.badge == nil)
        view.receiveStatus("state=blocked:kind=question", pane: "%2")
        let red = TabColors.Color.palette(1).resolved(in: Settings.standard.theme)
        #expect(icons().last??.badge == .count(2, red))
        #expect(icons().last??.picture == .icon(.symbol("questionmark.circle.fill")))
    }

    @Test func aBlockedIconAnswersItsAskInAPopover() throws {
        let tabs = tabs()
        defer { tabs.forEach { $0.window.close() } }
        let (window, view) = tabs[0]
        var ended: [String] = []
        var answers: [PermissionAsks.Decision] = []
        view.onAgentNotification = { _, _, _, _, _, _ in true }
        view.onAskEnded = { ended.append($0) }
        var shown: [TabAskPopover] = []
        window.presentAsk = { popover, _ in shown.append(popover) }
        #expect(!window.tabIcon.clickable)
        view.ask(
            "state=blocked:kind=permission:app=claude-code:msg=UnVuIG5wbSB0ZXN0Pw==", pane: "%2", id: "",
            always: "Bash(npm test:*)", timeout: 25000
        ) {
            answers.append($0)
        }
        #expect(window.tabIcon.clickable)
        #expect(window.tabIcon.hitTest(NSPoint(x: window.tabIcon.frame.midX, y: window.tabIcon.frame.midY)) === window.tabIcon)
        window.tabIcon.mouseDown(with: try #require(Self.click()))
        let popover = try #require(shown.first)
        popover.loadView()
        #expect(popover.buttons.map(\.title) == ["Deny", "Always Allow", "Allow"])
        popover.choose(popover.buttons[2])
        #expect(answers == [.allow])
        #expect(ended.count == 1)
        #expect(!window.tabIcon.clickable)
        // A second click on the same popover answers nothing.
        popover.choose(popover.buttons[0])
        #expect(answers == [.allow])
    }

    private static func click() -> NSEvent? {
        NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1)
    }

    @Test func aMenusPictureHasTheIconAndItsBadge() throws {
        let red = RGB(hex: "#ff0000")!
        let picture = TabIconView.picture(of: TabIcon(.ring(1), tint: RGB(hex: "#00ff00")!, badge: .dot(red)))
        let bitmap = try #require(picture.cgImage(forProposedRect: nil, context: nil, hints: nil).map(NSBitmapImageRep.init))
        let corner = try #require(bitmap.colorAt(x: bitmap.pixelsWide - 2, y: 1))
        #expect(corner.redComponent > 0.8 && corner.greenComponent < 0.3)
        let ring = try #require(bitmap.colorAt(x: 2, y: bitmap.pixelsHigh / 2))
        #expect(ring.greenComponent > 0.8)
    }
}
