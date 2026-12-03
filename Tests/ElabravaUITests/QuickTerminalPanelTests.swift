import AppKit
import Carbon
import ElabravaCore
import Testing

@testable import ElabravaUI

/// The quick terminal's panel and controller, made but never shown: a test
/// must not put a window in front of the person, nor register a hotkey that
/// takes their keys.
@MainActor @Suite struct QuickTerminalPanelTests {
    @Test func thePanelFloatsOnEverySpaceAndStaysOutOfTheWindowLists() {
        let content = NSView()
        let frame = NSRect(x: 0, y: 556, width: 1512, height: 393)
        let panel = QuickTerminalPanel(
            content: content, frame: frame, background: .black, appearance: NSAppearance(named: .darkAqua))
        #expect(panel.styleMask.contains(.borderless))
        #expect(!panel.styleMask.contains(.titled))
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.isFloatingPanel)
        #expect(panel.level == .floating)
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.collectionBehavior.contains(.ignoresCycle))
        #expect(panel.isExcludedFromWindowsMenu)
        #expect(!panel.hidesOnDeactivate)
        #expect(panel.tabbingMode == .disallowed)
        #expect(panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
        #expect(panel.contentView === content)
        #expect(panel.frame == frame)
        #expect(!panel.isVisible)
        // ⌘W closes it, though it has no close button.
        let close = NSMenuItem(title: "Close Tab", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        #expect(panel.validateMenuItem(close))
    }

    @Test func anOffQuickTerminalAnswersOnlyItsStatus() throws {
        let controller = QuickTerminalController(
            options: Settings.standard.quickTerminal, terminals: Terminals(), background: .black, appearance: nil,
            makeView: { _ in TerminalView(settings: .standard, environment: [:]) })
        // Off: `start` registers no hotkey.
        controller.start()
        let status = try controller.handle(.status).get()
        #expect(status == ["enabled": false, "hotkey": "ctrl+`", "registered": false, "visible": false, "tab": nil])
        for action in [QuickTerminal.Action.show, .hide, .toggle] {
            guard case .failure(let failure) = controller.handle(action) else {
                Issue.record("\(action) worked on an off quick terminal")
                continue
            }
            #expect(failure.code == .badRequest)
        }
        #expect(controller.panel == nil)
        #expect(!controller.shown)
    }

    @Test func theHotkeyGetsCarbonsModifiers() {
        #expect(GlobalHotkey.carbonModifiers(.control) == UInt32(controlKey))
        #expect(GlobalHotkey.carbonModifiers([.command, .shift]) == UInt32(cmdKey | shiftKey))
        #expect(GlobalHotkey.carbonModifiers([.option]) == UInt32(optionKey))
        #expect(GlobalHotkey.carbonModifiers([]) == 0)
    }
}
