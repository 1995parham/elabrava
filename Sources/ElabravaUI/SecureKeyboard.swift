import AppKit
import Carbon
import ElabravaCore

/// Secure keyboard entry for the whole app: the one owner of Carbon's
/// `EnableSecureEventInput`. macOS counts the enables of a process, so a
/// second owner or an enable with no disable would leave it on; `SecureInput`
/// (core) keeps at most one, and `stop` gives it back when the app quits.
/// It follows the terminal with the keys: on while that tab wants it
/// (`TerminalView.wantsSecureInput`) and the app has the keys, off when the
/// app goes behind, as in Terminal.
@MainActor
final class SecureKeyboard {
    /// How often the tab with the keys is asked whether it reads a
    /// password, while one has the keys: one `tcgetattr` each time.
    static let interval: TimeInterval = 0.25

    /// Elabrava › Secure Keyboard Entry: `[security] secure_input` at
    /// launch and when the file changes it; the menu item until the app quits.
    private(set) var manual: Bool
    private(set) var options: SecureInput.Options
    private var state = SecureInput()
    /// Whether this app holds secure input now.
    var isOn: Bool { state.isOn }

    /// The terminal with the keys, if a terminal has them.
    var front: () -> TerminalView?
    /// The terminal that has the keys, or had them last while none has:
    /// the person's choice locks only its title, as only it gets the keys.
    /// Before any terminal had them (the app started behind), the one
    /// that gets them next (`next`).
    private(set) weak var keyed: TerminalView?
    /// The selected tab of the terminal window in front, which gets the
    /// keys when the app comes to the front.
    var next: () -> TerminalView? = { nil }
    /// Every terminal, whose title may show the lock.
    var views: () -> [TerminalView]
    /// What macOS is told; a test records instead.
    var enable: () -> Void = { _ = EnableSecureEventInput() }
    var disable: () -> Void = { _ = DisableSecureEventInput() }

    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(options: SecureInput.Options, front: @escaping () -> TerminalView?, views: @escaping () -> [TerminalView]) {
        self.options = options
        manual = options.manual
        self.front = front
        self.views = views
    }

    /// Follows the app and its windows: the keys move with the key window,
    /// and an app that is not active has no key window.
    func start() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
            NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
        ]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    /// The app quits: secure input goes with it.
    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        timer?.invalidate()
        timer = nil
        perform(state.stop())
    }

    /// The menu item: turns it on or off for every tab.
    func toggle() {
        manual.toggle()
        changed()
    }

    /// The settings changed: a new `secure_input` value in the file sets
    /// the menu's state; the same value leaves the menu's choice alone.
    func apply(_ options: SecureInput.Options) {
        if options.manual != self.options.manual { manual = options.manual }
        self.options = options
        changed()
    }

    /// Reads the front tab again and turns secure input on or off.
    func refresh() {
        let view = front()
        if let target = view ?? (keyed == nil ? next() : nil), target !== keyed {
            let last = keyed
            keyed = target
            last?.showTitle()
            target.showTitle()
        }
        view?.checkPasswordPrompt()
        view?.checkForeground()
        perform(state.update(wanted: view?.wantsSecureInput ?? false, appActive: view != nil))
        // Poll only while a terminal has the keys and a prompt can matter.
        let polls = view != nil && options.automatic && !manual
        if polls, timer == nil {
            let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            // The common modes: it fires during a menu's tracking and a live resize too.
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !polls {
            timer?.invalidate()
            timer = nil
        }
    }

    private func changed() {
        for view in views() { view.showTitle() }
        refresh()
    }

    private func perform(_ change: SecureInput.Change?) {
        switch change {
        case .enable: enable()
        case .disable: disable()
        case nil: break
        }
    }
}
