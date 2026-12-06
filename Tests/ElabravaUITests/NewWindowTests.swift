import AppKit
import ElabravaCore
import Testing

@testable import ElabravaUI

/// A tab in a window of its own: the control socket's `open` with `window`,
/// and the Window menu's Move Tab to New Window and Merge All Windows. The
/// terminals run no shell, and the socket's windows are not ordered in.
@MainActor @Suite struct NewWindowTests {
    init() {
        _ = NSApplication.shared
        TerminalFonts.register()
    }

    /// The windows the socket ordered in, each with the window in front.
    private final class Ordered {
        var windows: [(window: NSWindow, front: NSWindow?)] = []
    }

    private func terminals(_ ordered: Ordered = Ordered()) -> Terminals {
        let terminals = Terminals()
        terminals.orderIn = { ordered.windows.append(($0, $1)) }
        terminals.makeWindow = { _, _, _ in
            let view = TerminalView(settings: .standard, environment: [:])
            let window = TerminalWindow(
                contentRect: NSRect(x: 40, y: 400, width: 500, height: 300), styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: true)
            window.contentView = view
            return (window, view)
        }
        return terminals
    }

    private func open(_ terminals: Terminals, _ params: String) throws -> Int {
        var answer: Control.Response?
        let request = try Control.parse(#"{"id":1,"method":"open","params":"# + params + "}").get()
        terminals.handle(request) { answer = $0 }
        let result = try #require(try answer.map(\.outcome)?.get())
        return try #require(result["tab"]?["id"]?.int)
    }

    private static func items(_ menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { $0.submenu.map(items) ?? [$0] }
    }

    @Test func theWindowMenuShowsTheScratchPad() throws {
        let items = ElabravaApp.menu().items.compactMap(\.submenu).first { $0.title == "Window" }?.items ?? []
        let scratch = try #require(items.first { $0.action == #selector(ElabravaApp.toggleScratchPad(_:)) })
        #expect(scratch.title == "Scratch Pad")
        #expect(scratch.keyEquivalent == "s")
        #expect(scratch.keyEquivalentModifierMask == [.command, .option])
        // No other item takes ⌥⌘S.
        let all = ElabravaApp.menu().items.compactMap(\.submenu).flatMap(\.items)
        #expect(all.filter { $0.keyEquivalent == "s" && $0.keyEquivalentModifierMask == [.command, .option] }.count == 1)
    }

    @Test func theTitleBarsButtonOpensANewWindowAsCommandNDoes() throws {
        let window = TerminalWindow(
            contentRect: NSRect(x: 40, y: 400, width: 500, height: 300),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        // Terminals turns this off for the app's windows too.
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let room = window.contentLayoutRect
        window.addNewWindowButton()
        let accessory = try #require(window.titlebarAccessoryViewControllers.first)
        #expect(window.titlebarAccessoryViewControllers.count == 1)
        #expect(accessory.layoutAttribute == .trailing)
        let button = try #require(accessory.view.subviews.first as? NSButton)
        // Off the window's right edge.
        #expect(accessory.view.frame.width - button.frame.maxX == TerminalWindow.newWindowInset)
        // Up the responder chain to the app, which ⌘N's menu item also reaches.
        #expect(button.target == nil)
        #expect(button.action == #selector(ElabravaApp.newWindow(_:)))
        #expect(button.image?.isValid == true)
        #expect(button.toolTip == "New Window (⌘N)")
        // It takes no room from the terminal.
        #expect(window.contentLayoutRect == room)
    }

    @Test func openWithWindowMakesAWindowOfItsOwnBehindTheOneInFront() throws {
        let ordered = Ordered()
        let terminals = terminals(ordered)
        let first = try open(terminals, "{}")
        let tab = try open(terminals, #"{"window":false}"#)
        let alone = try open(terminals, #"{"window":true}"#)
        let windows = Dictionary(uniqueKeysWithValues: terminals.tabs.map { ($0.id, $0.window) })
        defer { windows.values.forEach { $0.close() } }
        let (front, beside, own) = try (#require(windows[first]), #require(windows[tab]), #require(windows[alone]))

        #expect(beside.tabGroup === front.tabGroup)
        #expect(own.tabGroup !== front.tabGroup)
        #expect(own.tabbedWindows == nil || own.tabbedWindows?.count == 1)
        // The size of the window in front, a step below it and to its right.
        #expect(own.frame.size == front.frame.size)
        #expect(own.frame.minX > front.frame.minX)
        #expect(own.frame.maxY < front.frame.maxY)
        // The first window comes in with nothing in front; a tab beside it
        // is not ordered; the new window goes behind the window in front.
        #expect(ordered.windows.map(\.window) == [front, own])
        #expect(ordered.windows.map(\.front) == [nil, front])
    }

    @Test func theWindowMenuMovesATabOutAndMergesTheWindows() throws {
        let items = Self.items(ElabravaApp.menu())
        for action in [#selector(NSWindow.moveTabToNewWindow(_:)), #selector(NSWindow.mergeAllWindows(_:))] {
            #expect(items.filter { $0.action == action }.count == 1)
        }
        let move = try #require(items.first { $0.action == #selector(NSWindow.moveTabToNewWindow(_:)) })

        let terminals = terminals()
        let (_, front, _) = try #require(terminals.open())
        defer { terminals.tabs.forEach { $0.window.close() } }
        // A tab alone in its window has nothing to move out of.
        #expect((front as? TerminalWindow)?.validateMenuItem(move) == false)
        let (_, other, _) = try #require(terminals.open(beside: front))
        #expect(front.tabGroup === other.tabGroup)
        #expect((other as? TerminalWindow)?.validateMenuItem(move) == true)

        other.moveTabToNewWindow(nil)
        #expect(front.tabGroup !== other.tabGroup)
        #expect((other as? TerminalWindow)?.validateMenuItem(move) == false)
        #expect(terminals.view(of: other) != nil)
    }
}
