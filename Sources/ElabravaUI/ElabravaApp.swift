import AppKit
import ElabravaCore

/// The application: windows of terminals in native tabs. ⌘T and the
/// control socket's `open` add a tab to the window in front; ⌘N opens a
/// new window.
@MainActor
public final class ElabravaApp: NSObject, NSApplicationDelegate {
    let notifier = Notifier()
    /// Every notice goes through it (`ElabravaApp+Notifications.swift`).
    lazy var notices = Notices(notifier: notifier, environment: ProcessInfo.processInfo.environment) { [weak self] in
        self?.live?.settings ?? .standard
    }
    /// The banner that says notifications are off, once a launch.
    var notificationAdvice = NotificationAdvice()
    /// Opens System Settings for Elabrava › Turn On Notifications… and the
    /// banner; a test records it.
    var openSettings: (URL) -> Void = { NSWorkspace.shared.open($0) }
    private let folderGuard = FolderGuard()
    /// The launch agent that runs tmux's default server (`[tmux] launch_agent`).
    let tmuxServer = TmuxServerAgent()
    private var snapshotSignal: DispatchSourceSignal?
    let terminals = Terminals()
    /// The command palette (⇧⌘P), with its recently used items.
    lazy var palette = CommandPaletteController(
        terminals: terminals, configURL: ConfigFile.url(environment: ProcessInfo.processInfo.environment))
    /// The window with the keys, for ⇧⌘P; a test gives a window it never
    /// orders in.
    var keyWindow: () -> NSWindow? = { NSApp.keyWindow }
    private(set) var control: ControlServer?
    /// Makes the tabs' views and windows; set at launch.
    private var factory: TerminalFactory?
    var live: LiveConfig?
    private var quick: QuickTerminalController?
    let dock = DockProgress()
    /// Every program status record in one place (Window › Agents…, the
    /// menu bar, `ctl agents`).
    lazy var agents = AgentsController(terminals: terminals)
    /// Elabrava › Install Claude Code Plugin….
    lazy var claudePlugin = ClaudePluginInstaller(environment: ProcessInfo.processInfo.environment)
    /// The session across launches and the closed tabs (`ElabravaApp+Session.swift`).
    var session: SessionKeeper?
    /// The secret panel's rules and the login keychain (`ElabravaApp+Secrets.swift`).
    lazy var secretBroker = SecretBroker(store: KeychainStore(), check: DeviceOwnerCheck(), keychain: true)
    /// Secure keyboard entry (`ElabravaApp+SecureInput.swift`).
    var secureKeyboard: SecureKeyboard?
    /// The lines of ⌘T's tmux list that were opened, the latest first
    /// (`ElabravaApp+TmuxTabs.swift`).
    var tmuxPicks = PaletteHistory()
    /// The host of each ssh tab that ⌘T or `ctl session` opened, by tab id:
    /// tmux on the host cannot say which tab shows it.
    var tmuxHostTabs: [Int: String] = [:]
    /// The network and the wake, for the ssh tabs that wait to connect
    /// again; made with the first host's tab.
    var connectionWatch: ConnectionWatch?
    /// The images of the tmux sessions, kept across a restart.
    lazy var tmuxImages = TmuxImageStore(
        folder: Session.stateFolder(
            environment: ProcessInfo.processInfo.environment,
            ignoresPersistence: Session.ignoresPersistence(arguments: ProcessInfo.processInfo.arguments)
        )?.appending(path: "images", directoryHint: .isDirectory))
    /// A save of `tmuxImages` is on its way.
    var tmuxImagesSaving = false
    /// `[tmux] follow` and `[tmux] notify`: the server at the last look,
    /// the timer of the looks, and whether a look is under way.
    var tmuxWatch = TmuxWatch.State()
    var tmuxWatchTimer: Timer?
    var tmuxLooking = false
    /// A look at the tabs' tmux sessions runs (`lookAtTabSessions`).
    var tabSessionsLooking = false
    /// The session the scratch pad's panel shows with `[quick_terminal]
    /// per_project`, for a panel made after it (`ScratchPad`); nil for
    /// `tmux_session` itself.
    var scratchSession: String?
    /// The pid of the tmux server that keeps the app's ssh agent
    /// (`keepSSHAgent`), and whether a look runs.
    var sshAgentServer: SSHAgent.Server?
    var sshAgentKeeping = false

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
        // gpg-agent's pinentry and sudo's and ssh's askpass, through the
        // scripts in Contents/Resources/bin (`docs/specs/secrets.md`).
        if arguments.first == "pinentry" {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
            exit(
                PinentryCommand.run(
                    arguments: Array(arguments.dropFirst()), environment: ProcessInfo.processInfo.environment,
                    version: version))
        }
        if arguments.first == "askpass" {
            exit(AskpassCommand.run(arguments: Array(arguments.dropFirst()), environment: ProcessInfo.processInfo.environment))
        }
        // The launch agent of `[tmux] launch_agent` runs the binary in this mode.
        if arguments.first == TmuxServer.mode { exit(runTmuxServer()) }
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
        let live = LiveConfig(environment: environment)
        self.live = live
        let settings = live.settings
        // Before the first tab, whose command starts the agent's server.
        tmuxServer.apply(on: Self.wantsTmuxAgent(settings))
        startNotifications()
        if settings.desktopNotifications { notifier.prepare() }
        if settings.agentSocket { listen(environment: environment) }
        let secure = startSecureKeyboard(settings)
        // A password prompt in a pane of the default tmux server, for a tab
        // whose program in front is one of its clients.
        let paneModes = TmuxPaneModes(environment: environment)
        let factory = TerminalFactory(
            app: self, live: live, environment: environment, notices: notices, folderGuard: folderGuard,
            secure: secure, paneModes: paneModes, paneSights: TmuxPaneSights(environment: environment))
        self.factory = factory
        terminals.makeWindow = { factory.window(tab: $0, command: $1, directory: $2) }
        dock.source = { [terminals] in Self.progress(of: terminals) }
        Self.watchBlocked(in: terminals, agents: agents)
        agents.apply(settings.agentStatus)
        terminals.onAgents = { [weak self] reply in
            guard let self else { return reply([:]) }
            agents.handle(reply: reply)
        }
        terminals.onReply = { [weak self] pane, host, text, done in
            guard let self else { return done(.failure(Control.Failure(.notSent, "Elabrava is closing."))) }
            agents.reply(pane: pane, host: host, text: text, then: done)
        }
        notifier.onOpen = { [weak self] place in self?.agents.show(tab: place.tab, pane: place.pane) }
        // Allow, Always Allow and Deny on a permission request's notice, or `none` for
        // the notice itself, its dismissal or a notice the system refused.
        notifier.onDecide = { [weak self] place, ask, decision in
            self?.terminals.view(ofTab: place.tab)?.decide(ask, decision)
        }
        terminals.reload = { [live] in live.reload(again: true) }
        terminals.onPalette = { [weak self] view, text, show, reply in
            guard let self else { return reply([:]) }
            palette.handle(view, text: text, show: show, reply: reply)
        }
        terminals.onHelp = { [weak self] view in self?.palette.showHelp(in: view, focus: true) }
        palette.showTmuxWindow = { [weak self] in self?.tmuxWindowShower() }
        terminals.tabOfPane = { [weak self] pane, then in
            guard let self else { return then(nil) }
            tab(ofPane: pane, then: then)
        }
        startSecrets()
        Self.showAgentItem(settings, in: NSApp.mainMenu)
        live.onChange = { [weak self] settings in self?.apply(settings, environment: environment) }
        live.onProblem = { [terminals] problem in (terminals.frontWindow as? TerminalWindow)?.showBanner(problem) }
        live.start()
        // `[quick_terminal] tmux_session`: the panel's terminal is a tmux client.
        startQuickTerminal(
            settings,
            makeView: { [live, weak self] in
                let command = Self.quickCommand(live.settings, session: self?.scratchSession)
                if command != nil { self?.keepSSHAgent() }
                return factory.view(tab: $0, command: command, directory: nil)
            })
        let session = startSession(environment: environment, terminals: terminals)
        self.session = session
        terminals.onSession = { [weak self] target, then in
            guard let self else { return then(.failure(Control.Failure(.badRequest, "Elabrava is quitting."))) }
            showTmuxSession(target, then: then)
        }
        let sessions = openTmuxSessions()
        startTmuxWatch()
        guard let window = sessions ?? (settings.restoreSession ? session.restore() : nil) ?? terminals.open()?.window
        else { return }
        window.makeKeyAndOrderFront(nil)
        if settings.tmuxTabs.enabled, sessions == nil { (window as? TerminalWindow)?.showBanner(Self.noTmux) }
        if let tmux = TmuxTabs.program(environment: environment) {
            checkTmuxServer(on: window, tmux: tmux, environment: environment)
        }
        NSApp.activate()
        // Started behind (`open -g`): the lock of `secure_input = true`
        // shows on the tab that gets the keys.
        secure.refresh()
        startSnapshots(environment: environment)
        if let problem = live.launchProblem {
            let alert = NSAlert()
            alert.messageText = "Some settings were not taken"
            alert.informativeText = problem
            alert.beginSheetModal(for: window)
        }
    }

    /// A change of the config file or of the system's appearance, for
    /// every tab, the control socket, secure input and the quick terminal.
    private func apply(_ settings: Settings, environment: [String: String]) {
        if settings.desktopNotifications { notifier.prepare() }
        follow(socket: settings.agentSocket, environment: environment)
        Self.showAgentItem(settings, in: NSApp.mainMenu)
        for (window, view) in terminals.all {
            (window as? TerminalWindow)?.apply(settings)
            view.apply(settings)
        }
        secureKeyboard?.apply(settings.security)
        agents.apply(settings.agentStatus)
        quick?.apply(settings)
        tmuxServer.apply(on: Self.wantsTmuxAgent(settings))
    }

    /// A check of the drawing with no screen recording permission: the
    /// window in front, its title bar and tab bar too, drawn to a PNG two
    /// seconds after launch and again on each SIGUSR1 (`kill -USR1 <pid>`).
    private func startSnapshots(environment: [String: String]) {
        guard let path = environment["ELABRAVA_SNAPSHOT"], !path.isEmpty else { return }
        let url = URL(filePath: path)
        // The selected tab of the window in front: a tab behind it has no tab bar.
        let snapshot = { [terminals] in
            let front = terminals.frontWindow
            ((front?.tabGroup?.selectedWindow ?? front) as? TerminalWindow)?.snapshot(to: url)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { snapshot() }
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { snapshot() } }
        source.resume()
        snapshotSignal = source
    }

    /// With the quick terminal on, the app keeps running for its hotkey.
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        quick?.options.enabled != true
    }

    /// A click on the Dock icon with no window open opens one.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if terminals.frontWindow == nil {
            if let window = openTmuxSessions() { window.makeKeyAndOrderFront(nil) } else { newWindow(sender) }
        }
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        session?.save(restore: live?.settings.restoreSession ?? true)
        tmuxImages.save(waiting: true)
        control?.stop()
        quick?.stop()
        secureKeyboard?.stop()
    }

    /// The quick terminal: its hotkey when it is on, and the control
    /// socket's `quick` either way, so an agent can ask for its status.
    private func startQuickTerminal(_ settings: Settings, makeView: @escaping (Int) -> TerminalView) {
        let quick = QuickTerminalController(
            options: settings.quickTerminal, terminals: terminals, background: NSColor(settings.background),
            appearance: QuickTerminalController.appearance(settings), makeView: makeView)
        quick.beforeShow = { [weak self] panel, show in
            guard let self else { return show() }
            followProject(panel: panel, then: show)
        }
        quick.start()
        terminals.onQuick = { [weak quick] in quick?.handle($0) ?? .failure(Control.Failure(.badRequest, "No quick terminal.")) }
        self.quick = quick
    }

    /// ⌘T: a new tab beside the tab in front, with the shell in that tab's
    /// folder (when its shell reported one), else in the home folder. With
    /// `[tmux] tabs` it lists the tmux sessions, layouts and hosts first.
    @objc func newTab(_ sender: Any?) {
        let front = terminals.frontWindow
        if pickTmuxTab(beside: front) { return }
        openShellTab(beside: front)
    }

    /// A tab with the shell, in the folder of `front`'s shell.
    func openShellTab(beside front: NSWindow?) {
        guard let (_, window, _) = terminals.open(directory: terminals.folder(of: front), beside: front) else { return }
        window.makeKeyAndOrderFront(nil)
    }

    /// Ask Agent: a tab beside `window` (else the tab in front) that runs
    /// the agent on a command's block, in the command's folder, else in
    /// the folder of `window`'s shell, as ⌘T opens.
    func openAgentTab(_ launch: CommandBlockAgent.Launch, beside window: NSWindow?) {
        guard let factory else { return }
        let front = window is TerminalWindow ? window : terminals.frontWindow
        let directory = launch.directory ?? terminals.folder(of: front)
        guard
            let (_, tab, _) = terminals.open(
                command: launch.command, directory: directory, beside: front,
                make: { factory.window(tab: $0, command: $1, directory: $2, extra: launch.environment) })
        else { return }
        tab.makeKeyAndOrderFront(nil)
    }

    /// The tab bar's + button.
    @objc func newWindowForTab(_ sender: Any?) { newTab(sender) }

    /// ⌘N: a new window with one tab, the shell in the home folder, the size
    /// of the window in front and a step below it.
    @objc func newWindow(_ sender: Any?) {
        let front = terminals.frontWindow
        guard let (_, window, _) = terminals.open() else { return }
        if let front { Terminals.cascade(window, from: front) }
        window.makeKeyAndOrderFront(nil)
    }

    /// Window › Scratch Pad (⌥⌘S): shows or hides the quick terminal's
    /// panel, also with its global hotkey off (`[quick_terminal] enabled`
    /// registers only the hotkey). With `tmux_session` the panel is a client
    /// of that tmux session, or of the project's with `per_project`.
    @objc func toggleScratchPad(_ sender: Any?) {
        quick?.toggleFollowing()
    }

    /// The menu's: installs the Claude Code plugin `elabrava-status`.
    @objc func installClaudeCodePlugin(_ sender: Any?) {
        claudePlugin.install()
    }

    /// The menu's: asks macOS again for every folder it says no to.
    @objc func askForFolders(_ sender: Any?) {
        folderGuard.check(from: NSApp.keyWindow, again: true)
    }

    /// ⇧⌘,: reads the config file again, and says its problem even when it said it before.
    @objc func reloadConfiguration(_ sender: Any?) {
        live?.reload(again: true)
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

    /// Starts or stops the control socket when `[agent] socket` changes.
    /// The stop waits for the main queue's next turn, so a `reload` over the
    /// socket that turns it off still gets its answer.
    private func follow(socket: Bool, environment: [String: String]) {
        if socket, control == nil { listen(environment: environment) }
        if !socket, let control {
            self.control = nil
            DispatchQueue.main.async { control.stop() }
        }
    }

    static func menu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(
            withTitle: "About Elabrava", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        let reload = app.addItem(
            withTitle: "Reload Configuration", action: #selector(reloadConfiguration(_:)), keyEquivalent: ",")
        reload.keyEquivalentModifierMask = [.command, .shift]
        app.addItem(
            withTitle: "Ask for Folder Access Again", action: #selector(askForFolders(_:)), keyEquivalent: "")
        addNotificationsItem(to: app)
        app.addItem(.separator())
        app.addItem(
            withTitle: "Secure Keyboard Entry", action: #selector(toggleSecureKeyboardEntry(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(
            withTitle: "Install Claude Code Plugin…", action: #selector(installClaudeCodePlugin(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Elabrava", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Elabrava", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let shell = NSMenu(title: "Shell")
        shell.addItem(withTitle: "New Tab", action: #selector(newTab(_:)), keyEquivalent: "t")
        shell.addItem(withTitle: "New Window", action: #selector(newWindow(_:)), keyEquivalent: "n")
        shell.addItem(withTitle: "Reopen Closed Tab", action: #selector(reopenClosedTab(_:)), keyEquivalent: "T")
        shell.addItem(.separator())
        shell.addItem(withTitle: "Save History As…", action: #selector(TerminalView.saveHistory(_:)), keyEquivalent: "S")
        shell.addItem(.separator())
        shell.addItem(withTitle: "Close Tab", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        shell.addItem(withTitle: "Close Window", action: #selector(TerminalWindow.closeWindow(_:)), keyEquivalent: "W")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(TerminalView.copy(_:)), keyEquivalent: "c")
        let colors = edit.addItem(
            withTitle: "Copy with Colours", action: #selector(TerminalView.copyWithColors(_:)), keyEquivalent: "C")
        colors.keyEquivalentModifierMask = [.command, .option]
        edit.addItem(withTitle: "Paste", action: #selector(TerminalView.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(TerminalView.selectAll(_:)), keyEquivalent: "a")
        addCommandOutputItems(to: edit)
        edit.addItem(.separator())
        edit.addItem(withTitle: "Find…", action: #selector(TerminalView.showFindBar(_:)), keyEquivalent: "f")
        edit.addItem(withTitle: "Find Next", action: #selector(TerminalView.findNext(_:)), keyEquivalent: "g")
        edit.addItem(withTitle: "Find Previous", action: #selector(TerminalView.findPrevious(_:)), keyEquivalent: "G")
        edit.addItem(withTitle: "Hints", action: #selector(TerminalView.showHints(_:)), keyEquivalent: "H")
        let fill = edit.addItem(
            withTitle: "Fill Password…", action: #selector(TerminalView.fillPassword(_:)), keyEquivalent: "f")
        fill.keyEquivalentModifierMask = [.command, .option]
        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Bigger", action: #selector(TerminalView.increaseFontSize(_:)), keyEquivalent: "+")
        // ⌘= is ⌘+ without Shift, as in Safari and Terminal.
        let bigger = view.addItem(
            withTitle: "Bigger", action: #selector(TerminalView.increaseFontSize(_:)), keyEquivalent: "=")
        bigger.isHidden = true
        bigger.allowsKeyEquivalentWhenHidden = true
        view.addItem(withTitle: "Smaller", action: #selector(TerminalView.decreaseFontSize(_:)), keyEquivalent: "-")
        view.addItem(withTitle: "Actual Size", action: #selector(TerminalView.resetFontSize(_:)), keyEquivalent: "0")
        view.addItem(.separator())
        view.addItem(withTitle: "Command Palette…", action: #selector(showCommandPalette(_:)), keyEquivalent: "P")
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
        // AppKit's own actions; it disables Move Tab to New Window for a tab
        // alone in its window. With these selectors in the menu AppKit adds
        // no second pair, and the command palette finds them.
        window.addItem(
            withTitle: "Move Tab to New Window", action: #selector(NSWindow.moveTabToNewWindow(_:)), keyEquivalent: "")
        window.addItem(withTitle: "Merge All Windows", action: #selector(NSWindow.mergeAllWindows(_:)), keyEquivalent: "")
        let broadcast = window.addItem(
            withTitle: "Broadcast Input", action: #selector(TerminalWindow.toggleBroadcast(_:)), keyEquivalent: "i")
        broadcast.keyEquivalentModifierMask = [.command, .option]
        window.addItem(.separator())
        let agents = window.addItem(
            withTitle: AgentsController.menuTitle, action: #selector(showAgents(_:)), keyEquivalent: "a")
        agents.keyEquivalentModifierMask = [.command, .option]
        let scratch = window.addItem(
            withTitle: "Scratch Pad", action: #selector(toggleScratchPad(_:)), keyEquivalent: "s")
        scratch.keyEquivalentModifierMask = [.command, .option]
        // ⌘← and ⌘→ too, as in Ghostty's binding of previous_tab and
        // next_tab: hidden items whose keys still work.
        for (title, action, arrow) in [
            ("Show Previous Tab", #selector(NSWindow.selectPreviousTab(_:)), NSLeftArrowFunctionKey),
            ("Show Next Tab", #selector(NSWindow.selectNextTab(_:)), NSRightArrowFunctionKey),
        ] {
            let item = window.addItem(withTitle: title, action: action, keyEquivalent: String(UnicodeScalar(arrow)!))
            item.keyEquivalentModifierMask = .command
            item.isHidden = true
            item.allowsKeyEquivalentWhenHidden = true
        }
        let help = NSMenu(title: "Help")
        help.addItem(withTitle: "Keyboard Shortcuts", action: #selector(showKeyboardShortcuts(_:)), keyEquivalent: "/")
        for submenu in [app, shell, edit, view, window, help] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
        return main
    }
}

extension NSColor {
    convenience init(_ color: RGB) {
        self.init(
            srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255, blue: CGFloat(color.blue) / 255, alpha: 1)
    }
}
