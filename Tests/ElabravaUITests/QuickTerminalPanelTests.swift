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

    /// `per_project`: the hotkey and the menu ask `beforeShow` first, with
    /// no panel yet, and a press while it runs does nothing. `show` is never
    /// called, so no panel is made.
    @Test func aShowAsksBeforeShowOnceAtATime() {
        let controller = QuickTerminalController(
            options: Settings.standard.quickTerminal, terminals: Terminals(), background: .black, appearance: nil,
            makeView: { _ in TerminalView(settings: .standard, environment: [:]) })
        var asked: [Int32?] = []
        controller.beforeShow = { panel, _ in asked.append(panel) }
        controller.toggleFollowing()
        controller.toggleFollowing()
        #expect(asked == [nil])
        #expect(controller.panel == nil)
        #expect(!controller.shown)
    }

    @Test func aChangeOfTheConfigReachesTheQuickTerminal() throws {
        let controller = QuickTerminalController(
            options: Settings.standard.quickTerminal, terminals: Terminals(), background: .black, appearance: nil,
            makeView: { _ in TerminalView(settings: .standard, environment: [:]) })
        // Still off, with another hotkey and height: nothing registers.
        let settings = Settings(
            config: ConfigFile(text: "[quick_terminal]\nhotkey = \"cmd+shift+t\"\nheight = 0.6\nhide_on_blur = false\n"))
        controller.apply(settings)
        #expect(controller.options == settings.quickTerminal)
        #expect(controller.options.height == 0.6)
        #expect(!controller.options.hideOnBlur)
        let status = try controller.handle(.status).get()
        let hotkey = settings.quickTerminal.hotkey
        #expect(hotkey != Settings.standard.quickTerminal.hotkey)
        #expect(
            status == [
                "enabled": false, "hotkey": .string(hotkey.description), "registered": false, "visible": false, "tab": nil,
            ])
        #expect(controller.panel == nil)
    }

    @Test func thePanelLooksLikeTheThemeThatShows() {
        #expect(QuickTerminalController.appearance(.standard)?.name == .darkAqua)
        let light = Settings(config: ConfigFile(text: "[theme]\nmode = \"light\"\n"))
        #expect(QuickTerminalController.appearance(light.appearance(systemIsDark: false))?.name == .aqua)
    }

    @Test func theHotkeyGetsCarbonsModifiers() {
        #expect(GlobalHotkey.carbonModifiers(.control) == UInt32(controlKey))
        #expect(GlobalHotkey.carbonModifiers([.command, .shift]) == UInt32(cmdKey | shiftKey))
        #expect(GlobalHotkey.carbonModifiers([.option]) == UInt32(optionKey))
        #expect(GlobalHotkey.carbonModifiers([]) == 0)
    }
}
