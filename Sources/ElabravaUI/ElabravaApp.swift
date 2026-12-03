import AppKit
import ElabravaCore

/// The application: windows of terminals in native tabs. ⌘T and the
/// control socket's `open` add a tab to the window in front; ⌘N opens a
/// new window.
@MainActor
public final class ElabravaApp: NSObject, NSApplicationDelegate {
    private let notifier = Notifier()
    private let folderGuard = FolderGuard()
    private var snapshotSignal: DispatchSourceSignal?
    private let terminals = Terminals()
    private var control: ControlServer?
    private var quick: QuickTerminalController?

    public static func main() {
        // `--print-config` writes the config file's template, every setting at
        // its default, so `elabrava --print-config > ~/.config/elabrava/config.toml` starts one.
        if CommandLine.arguments.dropFirst().contains("--print-config") {
            print(ConfigFile.template, terminator: "")
            return
        }
        // `ctl` and `mcp` talk to a running app over its control socket.
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "ctl" {
            exit(ControlCommand.run(Array(arguments.dropFirst()), environment: ProcessInfo.processInfo.environment))
        }
        if arguments.first == "mcp" {
            exit(MCPServer.run(environment: ProcessInfo.processInfo.environment))
        }
        let app = NSApplication.shared
        let delegate = ElabravaApp()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.mainMenu = menu()
        app.run()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        TerminalFonts.register()
        let environment = ProcessInfo.processInfo.environment
        let url = ConfigFile.url(environment: environment)
        // A file that is there and cannot be read is said, never written over.
        var problem: String?
        var text = ""
        if FileManager.default.fileExists(atPath: url.path) {
            if let read = try? String(contentsOf: url, encoding: .utf8) {
                text = read
            } else {
                problem = "\(url.path) is not UTF-8 text, so Elabrava uses its defaults."
            }
        }
        let settings = Settings(config: ConfigFile(text: text), environment: environment)
        if settings.desktopNotifications { notifier.prepare() }
        if problem == nil, !settings.refused.isEmpty {
            problem =
                "These settings in \(url.path) are not valid, so Elabrava uses their defaults: \(settings.refused.joined(separator: ", "))."
        }

        if settings.agentSocket { listen(environment: environment) }
        let makeView = { [notifier, control, folderGuard] (tab: Int, command: String?, directory: String?) in
            var environment = environment
            if let control {
                environment["ELABRAVA_SOCKET"] = control.path
                environment["ELABRAVA_TAB"] = String(tab)
            }
            let view = TerminalView(settings: settings, environment: environment, command: command, directory: directory)
            view.onNotification = { [notifier] title, body in
                if settings.desktopNotifications { notifier.show(title: title, body: body) }
            }
            view.onDenial = { [weak view] in folderGuard.check(from: view?.window) }
            return view
        }
        terminals.makeWindow = { tab, command, directory in
            let view = makeView(tab, command, directory)
            let window = TerminalWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 560),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.tabbingIdentifier = TerminalWindow.tabbing
            window.tabbingMode = .automatic
            window.titlebarAppearsTransparent = true
            window.title = "Elabrava"
            window.backgroundColor = NSColor(settings.background)
            window.appearance = NSAppearance(named: settings.background.isDark ? .darkAqua : .aqua)
            window.contentView = view
            window.center()
            if tab == 1 { window.setFrameAutosaveName("Elabrava") }
            view.onTitle = { [weak window] in window?.title = Tabs.title($0) }
            // The last tab of the last window to close quits the app.
            view.onExit = { [weak window] in window?.close() }
            window.makeFirstResponder(view)
            return (window, view)
        }
        startQuickTerminal(settings, makeView: { makeView($0, nil, nil) })
        guard let (_, window, _) = terminals.open() else { return }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()

        // A check of the drawing with no screen recording permission: the
        // window in front, its title bar and tab bar too, drawn to a PNG two
        // seconds after launch and again on each SIGUSR1 (`kill -USR1 <pid>`).
        if let path = environment["ELABRAVA_SNAPSHOT"], !path.isEmpty {
            let url = URL(filePath: path)
            let snapshot = { [terminals] in (terminals.frontWindow as? TerminalWindow)?.snapshot(to: url) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { snapshot() }
            signal(SIGUSR1, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { snapshot() } }
            source.resume()
            snapshotSignal = source
        }

        if let problem {
            let alert = NSAlert()
            alert.messageText = "Some settings were not taken"
            alert.informativeText = problem
            alert.beginSheetModal(for: window)
        }
    }

    /// With the quick terminal on, the app keeps running for its hotkey.
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        quick?.options.enabled != true
    }

    /// A click on the Dock icon with no window open opens one.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if terminals.frontWindow == nil { newWindow(sender) }
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        control?.stop()
        quick?.stop()
    }

    /// The quick terminal: its hotkey when it is on, and the control
    /// socket's `quick` either way, so an agent can ask for its status.
    private func startQuickTerminal(_ settings: Settings, makeView: @escaping (Int) -> TerminalView) {
        let quick = QuickTerminalController(
            options: settings.quickTerminal, terminals: terminals, background: NSColor(settings.background),
            appearance: NSAppearance(named: settings.background.isDark ? .darkAqua : .aqua), makeView: makeView)
        quick.start()
        terminals.onQuick = { [weak quick] in quick?.handle($0) ?? .failure(Control.Failure(.badRequest, "No quick terminal.")) }
        self.quick = quick
    }

    /// ⌘T: a new tab with the shell in the home folder, beside the tab in front.
    @objc func newTab(_ sender: Any?) {
        let front = terminals.frontWindow
        guard let (_, window, _) = terminals.open(beside: front) else { return }
        window.makeKeyAndOrderFront(nil)
    }

    /// The tab bar's + button.
    @objc func newWindowForTab(_ sender: Any?) { newTab(sender) }

    /// ⌘N: a new window with one tab, the shell in the home folder, the size
    /// of the window in front and a step below it.
    @objc func newWindow(_ sender: Any?) {
        let front = terminals.frontWindow
        guard let (_, window, _) = terminals.open() else { return }
        if let front {
            window.setFrame(front.frame, display: false)
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: front.frame.topLeft))
        }
        window.makeKeyAndOrderFront(nil)
    }

    /// The menu's: asks macOS again for every folder it says no to.
    @objc func askForFolders(_ sender: Any?) {
        folderGuard.check(from: NSApp.keyWindow, again: true)
    }

    /// The control socket for agents. When another Elabrava listens there,
    /// this one says so and goes on without a socket.
    private func listen(environment: [String: String]) {
        let path = Control.socketPath(environment: environment)
        do {
            control = try ControlServer(path: path) { [terminals] request, reply in terminals.handle(request, reply: reply) }
        } catch {
            NSLog("Elabrava: no control socket at %@: %@", path, String(describing: error))
        }
    }

    private static func menu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(
            withTitle: "About Elabrava", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(
            withTitle: "Ask for Folder Access Again", action: #selector(askForFolders(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Elabrava", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Elabrava", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let shell = NSMenu(title: "Shell")
        shell.addItem(withTitle: "New Tab", action: #selector(newTab(_:)), keyEquivalent: "t")
        shell.addItem(withTitle: "New Window", action: #selector(newWindow(_:)), keyEquivalent: "n")
        shell.addItem(.separator())
        shell.addItem(withTitle: "Close Tab", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        shell.addItem(withTitle: "Close Window", action: #selector(TerminalWindow.closeWindow(_:)), keyEquivalent: "W")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(TerminalView.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(TerminalView.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(TerminalView.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        // ⌘1 to ⌘9: hidden items, as in Terminal, whose keys still work.
        for number in 1...9 {
            let item = window.addItem(
                withTitle: "Select Tab \(number)", action: #selector(TerminalWindow.selectTabByNumber(_:)),
                keyEquivalent: String(number))
            item.tag = number
            item.isHidden = true
            item.allowsKeyEquivalentWhenHidden = true
        }
        window.addItem(withTitle: "Show Previous Tab", action: #selector(NSWindow.selectPreviousTab(_:)), keyEquivalent: "{")
        window.addItem(withTitle: "Show Next Tab", action: #selector(NSWindow.selectNextTab(_:)), keyEquivalent: "}")
        for submenu in [app, shell, edit, window] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        NSApp.windowsMenu = window
        return main
    }
}

extension NSColor {
    convenience init(_ color: RGB) {
        self.init(
            srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255, blue: CGFloat(color.blue) / 255, alpha: 1)
    }
}

extension NSRect {
    fileprivate var topLeft: NSPoint { NSPoint(x: minX, y: maxY) }
}
