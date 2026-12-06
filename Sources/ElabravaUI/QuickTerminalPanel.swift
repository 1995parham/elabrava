import AppKit
import ElabravaCore

/// The quick terminal's window: a panel with no title bar that floats above
/// the other windows, comes to the Space in front, and is left out of the
/// Window menu, the Dock's window list and ⌘`. It takes the keys without
/// making Elabrava the active app, so the app in front stays where it was.
@MainActor
final class QuickTerminalPanel: NSPanel {
    init(content: NSView, frame: NSRect, background: NSColor, appearance: NSAppearance?) {
        super.init(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        hidesOnDeactivate = false
        tabbingMode = .disallowed
        hasShadow = true
        // The slide is the panel's own; AppKit's zoom on order front is not.
        animationBehavior = .none
        backgroundColor = background
        self.appearance = appearance
        title = "Quick Terminal"
        contentView = content
    }

    // A borderless window takes no keys unless it says so.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// ⌘W ends the panel's shell: a borderless window has no close button
    /// for `performClose` to press, so it would only beep.
    override func performClose(_ sender: Any?) { close() }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(performClose(_:)) || super.validateMenuItem(item)
    }
}

/// The quick terminal (`[quick_terminal]`): the global hotkey, and the panel
/// it shows and hides with one terminal in it. The panel is made the first
/// time it shows and keeps its shell while it is hidden; when the shell
/// ends, the panel closes and the next show starts a new one. Its terminal
/// is a tab of `Terminals`, so the control socket reaches it as any other.
@MainActor
final class QuickTerminalController {
    private(set) var options: QuickTerminal.Options
    private let terminals: Terminals
    private let makeView: (Int) -> TerminalView
    private var background: NSColor
    private var appearance: NSAppearance?
    private var hotkey: GlobalHotkey?
    private(set) var panel: QuickTerminalPanel?
    private var tab: Int?
    /// Whether the panel is shown or sliding in; false as soon as it starts
    /// to slide out.
    private(set) var shown = false
    /// The frame the panel last slid down to; it slides back up from there.
    private var place = NSRect.zero
    private var observers: [NSObjectProtocol] = []
    /// Runs before the hotkey or Window › Scratch Pad shows the panel, with
    /// the pid of the panel's program (nil before the panel is made), and
    /// calls its second argument to show it: `[quick_terminal] per_project`
    /// moves the panel's tmux client to the project of the tab in front.
    var beforeShow: ((Int32?, @escaping @MainActor () -> Void) -> Void)?
    /// `beforeShow` runs; another press waits for it.
    private var preparing = false

    /// `makeView` makes the terminal for a tab id, its callbacks set.
    init(
        options: QuickTerminal.Options, terminals: Terminals, background: NSColor, appearance: NSAppearance?,
        makeView: @escaping (Int) -> TerminalView
    ) {
        self.options = options
        self.terminals = terminals
        self.background = background
        self.appearance = appearance
        self.makeView = makeView
    }

    /// Registers the hotkey when the quick terminal is on.
    func start() {
        guard options.enabled, hotkey == nil else { return }
        hotkey = GlobalHotkey(options.hotkey) { [weak self] in self?.toggleFollowing() }
        if hotkey == nil { NSLog("Elabrava: macOS did not give the quick terminal the hotkey %@", options.hotkey.description) }
    }

    func stop() {
        hotkey?.unregister()
        hotkey = nil
    }

    /// A change of the config file or of the system's appearance. The
    /// panel takes the new look at once (its terminal is a tab of
    /// `Terminals`, which the app delegate applies to); the height and
    /// `hide_on_blur` apply at the next show; a new hotkey, or the quick
    /// terminal turned on or off, registers the hotkey again or gives it
    /// back, and an off quick terminal hides its panel.
    func apply(_ settings: Settings) {
        let old = options
        options = settings.quickTerminal
        background = NSColor(settings.background)
        appearance = Self.appearance(settings)
        panel?.backgroundColor = background
        panel?.appearance = appearance
        guard options.enabled != old.enabled || options.hotkey != old.hotkey else { return }
        stop()
        if options.enabled { start() } else { hide() }
    }

    /// The panel's look for the theme that shows, as a terminal window's.
    static func appearance(_ settings: Settings) -> NSAppearance? {
        NSAppearance(named: settings.background.isDark ? .darkAqua : .aqua)
    }

    var status: QuickTerminal.Status {
        QuickTerminal.Status(
            enabled: options.enabled, hotkey: options.hotkey, registered: hotkey != nil, visible: shown, tab: tab)
    }

    /// The control socket's `quick`.
    func handle(_ action: QuickTerminal.Action) -> Result<JSON, Control.Failure> {
        guard options.enabled || action == .status else {
            return .failure(
                Control.Failure(.badRequest, "The quick terminal is off: set [quick_terminal] enabled = true."))
        }
        switch action {
        case .show: show()
        case .hide: hide()
        case .toggle: toggle()
        case .status: break
        }
        return .success(status.json)
    }

    func toggle() { if shown { hide() } else { show() } }

    /// The hotkey's and Window › Scratch Pad's toggle: as `toggle`, but a
    /// show runs `beforeShow` first. A press while it runs does nothing.
    func toggleFollowing() {
        guard !preparing else { return }
        guard !shown, let beforeShow else { return toggle() }
        preparing = true
        beforeShow(tab.flatMap { id in terminals.tabs.first { $0.id == id }?.view.pid }) { [weak self] in
            self?.preparing = false
            self?.show()
        }
    }

    /// Slides the panel down on the screen with the pointer and gives it the keys.
    func show() {
        guard !shown, let screen = Self.pointerScreen else { return }
        let frame = QuickTerminal.shown(screen: screen.frame, visible: screen.visibleFrame, height: options.height)
        let panel = self.panel ?? makePanel(frame: frame)
        guard let panel else { return }
        shown = true
        place = frame
        panel.setFrame(QuickTerminal.hidden(shown: frame), display: false)
        panel.makeKeyAndOrderFront(nil)
        slide(panel, to: frame) {}
    }

    /// Slides the panel up and out; its shell keeps running.
    func hide() {
        guard shown, let panel else { return }
        shown = false
        slide(panel, to: QuickTerminal.hidden(shown: place)) { [weak self, weak panel] in
            // A show while it slid out wins.
            guard let self, !self.shown else { return }
            panel?.orderOut(nil)
        }
    }

    /// The screen with the pointer, else the main screen.
    static var pointerScreen: NSScreen? {
        let screens = NSScreen.screens
        return QuickTerminal.screen(containing: NSEvent.mouseLocation, in: screens.map(\.frame)).map { screens[$0] }
            ?? NSScreen.main
    }

    private func makePanel(frame: NSRect) -> QuickTerminalPanel? {
        let opened = terminals.open { [background, appearance, makeView] id, _, _ in
            let view = makeView(id)
            let panel = QuickTerminalPanel(content: view, frame: frame, background: background, appearance: appearance)
            view.onExit = { [weak panel] in panel?.close() }
            panel.makeFirstResponder(view)
            return (panel, view)
        }
        guard let opened, let panel = opened.window as? QuickTerminalPanel else { return nil }
        tab = opened.id
        self.panel = panel
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    // A sheet on the panel (FolderGuard's alert) takes the
                    // keys; hiding would hide the sheet with the panel.
                    guard let self, self.options.hideOnBlur, self.panel?.attachedSheet == nil else { return }
                    self.hide()
                }
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.closed() }
            },
        ]
        return panel
    }

    private func closed() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        panel = nil
        tab = nil
        shown = false
    }

    /// Moves the panel to `frame`, in `QuickTerminal.slide` seconds or at
    /// once when the person asks macOS to reduce motion.
    private func slide(_ panel: NSPanel, to frame: NSRect, then done: @escaping @MainActor () -> Void) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrame(frame, display: true)
            done()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = QuickTerminal.slide
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        } completionHandler: {
            MainActor.assumeIsolated { done() }
        }
    }
}
