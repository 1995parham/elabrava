import AppKit
import ElabravaCore

/// The application: a window with a terminal, and one more for each `open`
/// on the control socket. Tabs come next.
@MainActor
public final class ElabravaApp: NSObject, NSApplicationDelegate {
    private let notifier = Notifier()
    private let folderGuard = FolderGuard()
    private var snapshotSignal: DispatchSourceSignal?
    private let terminals = Terminals()
    private var control: ControlServer?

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
        terminals.makeWindow = { [notifier, control, folderGuard] tab, command, directory in
            var environment = environment
            if let control {
                environment["ELABRAVA_SOCKET"] = control.path
                environment["ELABRAVA_TAB"] = String(tab)
            }
            let view = TerminalView(settings: settings, environment: environment, command: command, directory: directory)
            view.onNotification = { [notifier] title, body in
                if settings.desktopNotifications { notifier.show(title: title, body: body) }
            }
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 560),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.tabbingMode = .disallowed
            window.titlebarAppearsTransparent = true
            window.title = "Elabrava"
            window.backgroundColor = NSColor(settings.background)
            window.contentView = view
            window.center()
            if tab == 1 { window.setFrameAutosaveName("Elabrava") }
            view.onDenial = { [weak window] in folderGuard.check(from: window) }
            view.onTitle = { [weak window] in window?.title = $0.isEmpty ? "Elabrava" : $0 }
            // The last window to close quits the app.
            view.onExit = { [weak window] in window?.close() }
            window.makeFirstResponder(view)
            return (window, view)
        }
        guard let (_, window, view) = terminals.open() else { return }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()

        // A check of the drawing with no screen recording permission: the
        // window's view, drawn to a PNG two seconds after launch and again
        // on each SIGUSR1 (`kill -USR1 <pid>`).
        if let path = environment["ELABRAVA_SNAPSHOT"], !path.isEmpty {
            let url = URL(filePath: path)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { view.snapshot(to: url) }
            signal(SIGUSR1, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { view.snapshot(to: url) } }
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

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    public func applicationWillTerminate(_ notification: Notification) {
        control?.stop()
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
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(TerminalView.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(TerminalView.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(TerminalView.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        for submenu in [app, edit, window] {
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
