import AppKit
import Testing

@testable import ElabravaUI

/// ⌘← and ⌘→ show the previous and the next tab, beside ⇧⌘[ and ⇧⌘].
@MainActor @Suite struct TabKeysTests {
    private static func items(_ menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { $0.submenu.map(items) ?? [$0] }
    }

    @Test func commandArrowsSelectTheTabBesideIt() {
        // `menu()` sets `NSApp.windowsMenu`; alone, no other test made the app.
        _ = NSApplication.shared
        let items = Self.items(ElabravaApp.menu())
        for (arrow, action) in [
            (NSLeftArrowFunctionKey, #selector(NSWindow.selectPreviousTab(_:))),
            (NSRightArrowFunctionKey, #selector(NSWindow.selectNextTab(_:))),
        ] {
            let matching = items.filter {
                $0.keyEquivalent == String(UnicodeScalar(arrow)!) && $0.keyEquivalentModifierMask == .command
            }
            #expect(matching.count == 1)
            #expect(matching.first?.action == action)
            #expect(matching.first?.allowsKeyEquivalentWhenHidden == true)
        }
    }
}
