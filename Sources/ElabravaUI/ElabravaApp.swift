import AppKit
import ElabravaCore

/// The application: one window with one terminal for now. Tabs come next.
@MainActor
public final class ElabravaApp: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private let notifier = Notifier()
    private var snapshotSignal: DispatchSourceSignal?

    public static func main() {
        // `--print-config` writes the config file's template, every setting at
        // its default, so `elabrava --print-config > ~/.config/elabrava/config.toml` starts one.
        if CommandLine.arguments.dropFirst().contains("--print-config") {
            print(ConfigFile.template, terminator: "")
            return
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

        let view = TerminalView(settings: settings, environment: environment)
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
        window.setFrameAutosaveName("Elabrava")
        view.onTitle = { [weak window] in window?.title = $0.isEmpty ? "Elabrava" : $0 }
        view.onExit = { NSApp.terminate(nil) }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        self.window = window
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

    private static func menu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(
            withTitle: "About Elabrava", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Elabrava", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Elabrava", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Paste", action: #selector(TerminalView.paste(_:)), keyEquivalent: "v")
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
